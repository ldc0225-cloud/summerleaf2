"""The object type's zoom option round-trips through the normal Def modal."""
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))


class ZoomDetailEditor(unittest.TestCase):
    def test_def_modal_round_trip(self):
        import data
        import entity_defs
        from char_editor_ui import ObjDefModal

        with TemporaryDirectory() as tmp:
            defs_path = Path(tmp) / "object_defs.json"
            originals = entity_defs.load_object_defs()
            initial = originals["flower1"]
            defs_path.write_text(json.dumps(originals, ensure_ascii=False), encoding="utf-8")
            with patch.object(entity_defs, "OBJECT_DEFS_PATH", defs_path), patch.object(
                    data, "OBJ_ASSETS", dict(originals)), patch.object(data, "CHAR_ASSETS", dict(data.CHAR_ASSETS)):
                modal = ObjDefModal()
                modal.open("flower1")
                row = next(row for row in modal.get_rows() if row[1] == "hide_when_zoomed_out")
                self.assertEqual(row[0], "축소 시 장식 숨기기 (Godot)")
                self.assertEqual(modal.fields[row[1]], "false")
                field = row[1]
                modal.fields[field] = row[3][1][1]
                modal.on_save({})
                stored = json.loads(defs_path.read_text(encoding="utf-8"))
                self.assertIs(stored["flower1"][field], True)
                self.assertEqual(stored["flower1"]["path"], initial["path"])
                self.assertEqual(stored["tree1"], originals["tree1"])
                modal.open("flower1")
                self.assertEqual(modal.fields[field], "true")
                modal.fields[field] = row[3][0][1]
                modal.on_save({})
                self.assertNotIn(field, json.loads(defs_path.read_text(encoding="utf-8"))["flower1"])


if __name__ == "__main__":
    unittest.main()
