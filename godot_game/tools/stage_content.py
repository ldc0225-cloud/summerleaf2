"""Stage editor data and importable assets for the regular Godot project; never build an APK."""
from __future__ import annotations

import argparse
import ast
import collections
import json
from pathlib import Path
import shutil
import tempfile

PROJECT = Path(__file__).resolve().parents[1]
REPO = PROJECT.parent
DATA_FILES = ("world_data.json", "object_defs.json", "char_defs.json", "events.json", "fishing_ponds.json", "bullfrog_defaults.json", "lotus_cross_defaults.json", "swing_defaults.json", "baseball_defaults.json", "racing_defaults.json")
BASE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".ttf", ".otf", ".wav"}
STAGE_MARKER = "asset_manifest.json"


def music_aliases(repo: Path) -> dict[str, str]:
    nodes = ast.parse((repo / "data.py").read_text(encoding="utf-8-sig")).body
    collection = next(n for n in nodes if isinstance(n, ast.Assign) and
                      any(isinstance(t, ast.Name) and t.id == "MUSIC_ASSETS" for t in n.targets))
    return {key: entry["file"] for key, entry in ast.literal_eval(collection.value).items() if entry.get("file")}


def stage(repo: Path, target: Path, music: bool) -> tuple[int, int]:
    if target.exists() and not (target / STAGE_MARKER).is_file():
        raise ValueError(f"Refusing to replace unmanaged directory {target}")
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".content-stage-", dir=target.parent) as temp:
        temp_path = Path(temp)
        incoming = temp_path / "incoming"
        incoming.mkdir()
        for name in DATA_FILES:
            shutil.copy2(repo / name, incoming / name)
        ui_profiles = repo / "ui.state.json"
        if ui_profiles.is_file():
            shutil.copy2(ui_profiles, incoming / ui_profiles.name)
        # Masks are data, not color textures. The default Godot importer fills transparent
        # pixels with neighboring RGB, which changes the original collision/landing codes.
        maps = json.loads((repo / "world_data.json").read_text(encoding="utf-8-sig"))
        mask_names = {row.get("mask_img") for row in maps.values() if isinstance(row, dict)}
        mask_names.update(row["baseball"].get("mask_img") for row in maps.values()
                          if isinstance(row, dict) and isinstance(row.get("baseball"), dict))
        raw_masks = {f"images/bg/{name}" for name in mask_names if name}
        extensions = BASE_EXTS | ({".mp3", ".ogg"} if music else set())
        manifest: dict[str, list[str]] = collections.defaultdict(list)
        total = 0
        assets = repo / "assets"
        for source in sorted(assets.rglob("*")):
            if not source.is_file() or source.suffix.lower() not in extensions:
                continue
            relative = source.relative_to(assets)
            if relative.as_posix() in raw_masks:
                dest = incoming / "masks" / (relative.as_posix() + ".maskbytes")
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, dest)
                total += source.stat().st_size
                continue
            dest = incoming / "assets" / relative
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, dest)
            manifest[relative.parent.as_posix()].append(relative.name)
            total += source.stat().st_size
        (incoming / "music_alias.json").write_text(json.dumps(music_aliases(repo), ensure_ascii=False), encoding="utf-8")
        (incoming / STAGE_MARKER).write_text(json.dumps(manifest, ensure_ascii=False), encoding="utf-8")
        if target.exists():
            target.rename(temp_path / "previous")
        try:
            incoming.rename(target)
        except OSError:
            previous = temp_path / "previous"
            if previous.exists():
                previous.rename(target)
            raise
    return sum(map(len, manifest.values())), total


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full-audio", action="store_true", help="include MP3 and Ogg music assets")
    args = parser.parse_args()
    count, total = stage(REPO, PROJECT / "content", args.full_audio)
    print(f"Staged {count} assets, {total / 1_000_000:.1f} MB; APK not built")


if __name__ == "__main__":
    main()
