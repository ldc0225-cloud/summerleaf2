"""Run in a disposable copy of the project (the Studio test writes fixture JSON)."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import json
import os
import shutil
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
os.environ.setdefault("SDL_AUDIODRIVER", "dummy")
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")


class Workflow(unittest.TestCase):
    def test_studio_and_live_preview(self):
        if os.environ.get("JJANG_EDITOR_DISPOSABLE") != "1":
            self.skipTest("Set JJANG_EDITOR_DISPOSABLE=1 only in a disposable fixture.")
        import studio
        from PySide6.QtCore import QTimer
        from PySide6.QtWidgets import QApplication, QComboBox, QDialogButtonBox, QLineEdit, QPlainTextEdit
        from tools.godot_preview import preview_args, stage_assignments

        app = QApplication.instance() or QApplication([])
        window = studio.StudioWindow()
        window.show()
        app.processEvents()
        window.view_combo.setCurrentIndex(2)
        window.select_playable("ev_flower1_talk", map_hint="bg_jjangpu")
        eid, room, xy, _ = window._selected_playable()
        self.assertEqual((eid, room, xy), ("ev_flower1_talk", "bg_jjangpu", (664, 2136)))
        inputs = "progress_flower1_1=1003\nprogress_wateringcan=1002"

        def fill_modal():
            modal = app.activeModalWidget()
            modal.findChild(QLineEdit).setText("661, 2142")
            modal.findChild(QPlainTextEdit).setPlainText(inputs)
            screenshots = os.environ.get("JJANG_EDITOR_SCREENSHOT_DIR")
            if screenshots:
                self.assertTrue(modal.grab().save(str(Path(screenshots) / "studio-preview.png")))
            controls = modal.findChild(QDialogButtonBox)
            controls.button(QDialogButtonBox.StandardButton.Ok).click()

        QTimer.singleShot(0, fill_modal)
        choice = window._godot_preview_dialog(eid, room, xy, "")
        self.assertEqual(choice, (room, (661, 2142), inputs, False))
        with self.assertRaisesRegex(ValueError, "중복"):
            stage_assignments("a=1\na=2")

        # The option is offered only on a map with the actual linked box.
        def choose_box():
            modal = app.activeModalWidget()
            mode = modal.findChild(QComboBox, "godotPreviewMode")
            rooms = next(w for w in modal.findChildren(QComboBox) if w is not mode)
            self.assertEqual(mode.count(), 2)
            mode.setCurrentIndex(1)
            self.assertEqual(modal.findChild(QLineEdit).text(), "")
            rooms.setCurrentIndex(rooms.findData("bg_baseball1"))
            self.assertEqual(mode.count(), 1)
            rooms.setCurrentIndex(rooms.findData("bg_jjangpu"))
            self.assertEqual(mode.count(), 2)
            mode.setCurrentIndex(1)
            modal.findChild(QPlainTextEdit).setPlainText(inputs + "\nprogress_flower1_ground=1")
            screenshots = os.environ.get("JJANG_EDITOR_SCREENSHOT_DIR")
            if screenshots:
                self.assertTrue(modal.grab().save(str(Path(screenshots) / "studio-event-box-preview.png")))
            modal.findChild(QDialogButtonBox).button(QDialogButtonBox.StandardButton.Ok).click()

        QTimer.singleShot(0, choose_box)
        box_choice = window._godot_preview_dialog(eid, room, xy, "")
        self.assertEqual(box_choice, (room, None, inputs + "\nprogress_flower1_ground=1", True))

        # The real Godot launch gets the overrides and rejects disk progress.
        godot = shutil.which("godot")
        self.assertIsNotNone(godot)
        cases = [
            (eid, choice, ""),
            (eid, box_choice, "--probe-box-positive"),
            (eid, (room, None, inputs, True), "--probe-box-negative"),
            (eid, (room, (635, 2157), box_choice[2], True), "--probe-box-approach"),
            ("ev_baseball_play", ("bg_baseball1", None, "", True), "--probe-box-auto"),
            ("ev_flower1_4_1", ("bg_jjangpu", None, "", False), "--probe-story-music"),
        ]
        for event_id, args, probe_case in cases:
            with self.subTest(event=event_id, case=probe_case), TemporaryDirectory() as user_data:
                save = Path(user_data) / "jjang-smoke-live-preview.json"
                prefs = save.with_suffix(".json.prefs")
                sentinel = b'{"current_map":"bg_baseball1","progress_flower1_ground":1,"progress_flower1_1":9999}'
                prefs_marker = b'{"baseball_records":[{"score":8888}]}'
                save.write_bytes(sentinel)
                prefs.write_bytes(prefs_marker)
                cmd = preview_args(godot, event_id, *args)
                if probe_case:
                    cmd.append(probe_case)
                probe = ROOT / "tools" / "tests" / "preview_probe.gd"
                cmd[1:1] = ["--headless", "--script", str(probe)]
                ran = subprocess.run(cmd, env={**os.environ, "XDG_DATA_HOME": user_data,
                    "XDG_CONFIG_HOME": user_data, "XDG_CACHE_HOME": user_data,
                    "JJANG_GODOT_TEST_SAVE": str(save)}, capture_output=True, text=True, timeout=35)
                self.assertEqual(ran.returncode, 0, ran.stdout + ran.stderr)
                self.assertIn("STUDIO_PREVIEW: PASS", ran.stdout)
                self.assertEqual(save.read_bytes(), sentinel)
                self.assertEqual(prefs.read_bytes(), prefs_marker)
        with TemporaryDirectory() as user_data:
            cmd = preview_args(godot, "ev_attention01", "bg_jjangpu", trigger=True)
            cmd.insert(1, "--headless")
            invalid = subprocess.run(cmd, env={**os.environ, "XDG_DATA_HOME": user_data,
                "XDG_CONFIG_HOME": user_data, "XDG_CACHE_HOME": user_data},
                capture_output=True, text=True, timeout=35)
            self.assertEqual(invalid.returncode, 3, invalid.stdout + invalid.stderr)
            self.assertIn("No linked event box", invalid.stderr)

        # Saving edits and opening them again uses the original JSON shape.
        eid = "ev_editor_workflow_smoke"
        window.events["LOCAL"][eid] = {"title": "검수용 대사", "map_id": "bg_jjangpu",
            "steps": [{"type": "SAY", "text": "편집기 검사"}, {"type":"CALL_EVENT", "target": "__missing__"}]}
        window._mark_dirty("events")
        window.save_all()
        window.reload()
        self.assertEqual(window.events["LOCAL"][eid]["steps"][0]["text"], "편집기 검사")
        match = next(window.issues.item(i) for i in range(window.issues.count()) if "__missing__" in window.issues.item(i).text())
        window.search.setText("not visible")
        window._focus_validation_issue(match)
        self.assertEqual(window._current_event()[1], eid)

        path = ROOT / "events.json"
        external = json.loads(path.read_text(encoding="utf-8-sig"))
        external["LOCAL"][eid]["title"] = "다른 창의 최신 내용"
        path.write_text(json.dumps(external), encoding="utf-8")
        window.events["LOCAL"][eid]["title"] = "이 창의 저장 전 내용"
        window._mark_dirty("events")
        with patch.object(studio.QMessageBox, "warning") as warning:
            window.save_all()
        self.assertTrue(warning.called)
        self.assertTrue(window.dirty)
        self.assertEqual(json.loads(path.read_text())["LOCAL"][eid]["title"], "다른 창의 최신 내용")
        self.assertEqual(window.events["LOCAL"][eid]["title"], "이 창의 저장 전 내용")
        window.hide()

    def test_map_editor_help_opens(self):
        if os.environ.get("JJANG_EDITOR_DISPOSABLE") != "1":
            self.skipTest("A disposable fixture is required.")
        import pygame
        import editor

        original = editor.draw_map_help
        modes = []
        world = ROOT / "world_data.json"
        events = ROOT / "events.json"
        before_world = world.read_bytes()
        external = events.read_bytes() + b"\n"
        frames = 0

        def queue():
            nonlocal frames
            frames += 1
            if frames == 1:
                return [pygame.event.Event(pygame.KEYDOWN, key=pygame.K_F1)]
            if frames == 2:
                return [pygame.event.Event(pygame.KEYDOWN, key=pygame.K_ESCAPE)]
            if frames == 3:
                events.write_bytes(external)
                return [pygame.event.Event(pygame.KEYDOWN, key=pygame.K_s, mod=0, unicode="s")]
            return [pygame.event.Event(pygame.QUIT)]

        def draw(surface, font, title, mode):
            original(surface, font, title, mode)
            modes.append(mode)
            screenshots = os.environ.get("JJANG_EDITOR_SCREENSHOT_DIR")
            if screenshots:
                pygame.image.save(surface, str(Path(screenshots) / "map-help.png"))

        with patch.object(pygame.event, "get", side_effect=queue), patch.object(editor, "draw_map_help", side_effect=draw):
            editor.editor_main()
        self.assertEqual(modes, ["MAP"])
        self.assertEqual(before_world, world.read_bytes())
        self.assertEqual(external, events.read_bytes())


if __name__ == "__main__":
    unittest.main()
