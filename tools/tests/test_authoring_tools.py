"""Editor/Studio authoring handoff regression tests."""
import os
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
os.environ.setdefault("SDL_AUDIODRIVER", "dummy")
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from tools.editor_navigation import NavigationInbox, relay
from tools.episode_reading import dialogue_lines


class AuthoringTools(unittest.TestCase):
    def test_local_handoff_only_within_project(self):
        with TemporaryDirectory() as root, TemporaryDirectory() as other:
            inbox = NavigationInbox(root, "editor")
            try:
                self.assertFalse(relay(other, "editor", event="wrong-project"))
                self.assertTrue(relay(root, "editor", event="ev_rockie_pond_clue",
                                      instance="rockie_k@daycare_yard"))
                self.assertEqual(inbox.poll()["instance"], "rockie_k@daycare_yard")
                self.assertIsNone(inbox.poll())
            finally:
                inbox.close()
            self.assertFalse(relay(root, "editor", event="ev_rockie_pond_clue"))

    def test_reading_paths_write_original_data(self):
        steps = [
            {"type": "SAY", "text": "처음"},
            {"if": "flag", "then": [{"say": {"who": "player", "text": "분기"}}]},
            {"type": "OVERLAY_UI", "text": "배경 글씨는 제외"},
        ]
        rows = list(dialogue_lines(steps))
        self.assertEqual([p for p, _ in rows], [(0,), (1, "then", 0, "say")])
        rows[1][1]["text"] = "수정"
        self.assertEqual(steps[1]["then"][0]["say"]["text"], "수정")

    def test_npc_modal_preserves_teacher_and_rockie_dialogues(self):
        import pygame
        from char_behavior import npc_entry_from_instance
        from char_editor_ui import char_inst_modal
        from flow import GameFlow

        pygame.init()
        pygame.display.set_mode((640, 480))
        flow = GameFlow()
        wanted = ["ppiyak_a@daycare", "rockie_k@daycare_yard"]
        for instance in wanted:
            mid = next(k for k, data in flow.world_data.items()
                       if any(n.get("instance_id") == instance for n in data.get("npcs", [])))
            row = next(n for n in flow.world_data[mid]["npcs"] if n.get("instance_id") == instance)
            _mid, _, _, _, _, npcs = flow.load_map(save_data={"current_map": mid}, apply_placed=False)
            npc = next(n for n in npcs if n.instance_id == instance)
            with self.subTest(instance=instance):
                char_inst_modal.open(npc)
                char_inst_modal.fields["spawn_when"] = "progress_snack == 2"
                char_inst_modal.fields["idle_pose"] = "seat_idle"
                char_inst_modal.on_save({})
                saved = npc_entry_from_instance(npc)
                self.assertEqual(saved["spawn_when"], "progress_snack == 2")
                self.assertEqual(saved["idle_pose"], "seat_idle")
                self.assertEqual(saved["dir"], row["dir"])
                self.assertEqual(saved["interact"], row["interact"])
                char_inst_modal.open(npc)
                char_inst_modal.fields["idle_pose"] = ""
                char_inst_modal.fields["bind2_pri"] = "45"
                char_inst_modal.on_save({})
                saved = npc_entry_from_instance(npc)
                self.assertNotIn("idle_pose", saved)
                self.assertEqual(saved["interact"]["bindings"][1]["priority"], 45)
                self.assertEqual(saved["interact"]["bindings"][1]["event_id"],
                                 row["interact"]["bindings"][1]["event_id"])
                self.assertEqual(len(saved["interact"]["bindings"]), len(row["interact"]["bindings"]))
        char_inst_modal.close()
        pygame.quit()

    def test_editor_receives_rockie_and_f6_hands_same_event_back(self):
        import pygame
        import editor

        # Exercise the real map-editor loop, using a local handoff and synthetic F6.
        # Its first startup map isn't the yard: this also tests cross-map selection.
        frame = 0
        def queue():
            nonlocal frame
            frame += 1
            if frame == 1:
                self.assertTrue(relay(os.getcwd(), "editor", map="bg_jjangpu",
                                      event="ev_rockie_pond_clue", instance="rockie_k@daycare_yard"))
                return []
            if frame == 2:
                return [pygame.event.Event(pygame.KEYDOWN, key=pygame.K_F6)]
            return [pygame.event.Event(pygame.QUIT)]

        with patch.object(pygame.event, "get", side_effect=queue), patch.object(editor, "relay", return_value=True) as sent:
            editor.editor_main()
        sent.assert_called_once_with(os.getcwd(), "studio", event="ev_rockie_pond_clue", map="bg_jjangpu")

    def test_studio_can_find_rockie_and_edit_episode_text(self):
        from PySide6.QtCore import QTimer
        from PySide6.QtWidgets import QApplication, QDialogButtonBox, QPlainTextEdit, QPushButton, QTreeWidget
        import studio

        app = QApplication.instance() or QApplication([])
        window = studio.StudioWindow()
        window.show()
        window.search.setText("완전히 다른 검색어")
        self.assertTrue(window.receive_navigation({"event": "ev_rockie_pond_clue", "map": "bg_jjangpu"}))
        self.assertEqual(window._current_event()[1], "ev_rockie_pond_clue")
        with patch.object(studio, "relay", return_value=True) as sent, patch.object(studio, "launch_pc_tool") as launch:
            window.open_map_editor()
            self.assertEqual(sent.call_args.kwargs["instance"], "rockie_k@daycare_yard")
            self.assertFalse(launch.called)
        normal = window._world_boxes_for("ev_daycare_rockie_k")
        self.assertEqual(normal[0]["instance"], "rockie_k@daycare_yard")

        observed = []
        def read():
            dialog = app.activeModalWidget()
            tree = dialog.findChild(QTreeWidget)
            snack = tree.topLevelItem(2)
            observed.append(("순서 자유" in snack.text(0), snack.childCount()))
            def change():
                modal = app.activeModalWidget()
                modal.findChild(QPlainTextEdit).setPlainText("검수에서 바꾼 대사")
                modal.findChild(QDialogButtonBox).button(QDialogButtonBox.StandardButton.Ok).click()
            QTimer.singleShot(0, change)
            tree.itemDoubleClicked.emit(snack.child(0).child(0), 1)
            button = next(b for b in dialog.findChildren(QPushButton) if b.text() == "묶음 추가")
            with patch.object(studio.QInputDialog, "getText", return_value=("새 읽기 묶음", True)), patch.object(
                    studio.QInputDialog, "getItem", return_value=("자유로운 순서", True)):
                button.click()
            observed.append(tree.topLevelItem(tree.topLevelItemCount() - 1).text(0))
            dialog.reject()
        QTimer.singleShot(0, read)
        window.open_episode_reading()
        self.assertEqual(observed, [(True, 6), "새 읽기 묶음 (순서 자유)"])
        self.assertEqual(window.events["LOCAL"]["ev_snack_summer_k"]["steps"][0]["text"], "검수에서 바꾼 대사")
        self.assertTrue(window.dirty)
        window.hide()
