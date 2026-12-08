"""Bridge from the existing Studio to the native Godot preview."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
from typing import Sequence

ROOT = Path(__file__).resolve().parents[1]


def preview_args(binary: str, event: str, room: str = "", position: Sequence[int | float] | None = None, stage: str = "") -> list[str]:
    if not event:
        raise ValueError("미리 볼 이벤트가 없습니다.")
    args = [
        binary, "--path", str(ROOT / "godot_game"), "--",
        "--source-tree", "--preview", f"--event={event}",
    ]
    if room:
        args.append(f"--map={room}")
    if position is not None and len(position) >= 2:
        args.append(f"--at={int(position[0])},{int(position[1])}")
    if stage:
        args.append(f"--stage={stage}")
    return args


def launch_preview(event: str, room: str = "", position: Sequence[int | float] | None = None, stage: str = "") -> subprocess.Popen:
    binary = os.environ.get("JJANG_GODOT_BIN") or shutil.which("godot") or shutil.which("godot4")
    if not binary:
        raise FileNotFoundError("Godot 4 실행 파일을 찾지 못했습니다. JJANG_GODOT_BIN에 실행 파일 경로를 지정하세요.")
    return subprocess.Popen(preview_args(binary, event, room, position, stage), cwd=ROOT)
