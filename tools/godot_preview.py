"""Bridge from the existing Studio to the native Godot preview."""
from __future__ import annotations

import os
import re
from pathlib import Path
import shutil
import subprocess
from typing import Sequence

ROOT = Path(__file__).resolve().parents[1]


def stage_assignments(raw: str) -> list[str]:
    """One key=value per line; do not split values containing spaces/commas."""
    entries = []
    seen = set()
    for lineno, line in enumerate(raw.splitlines(), 1):
        if not line.strip():
            continue
        key, sep, value = line.partition("=")
        key, value = key.strip(), value.strip()
        if not sep or not re.fullmatch(r"[a-zA-Z_][a-zA-Z_0-9]*", key) or not value:
            raise ValueError(f"{lineno}줄: 변수=값 형식으로 쓰세요. 예: progress_bullfrog_win=2")
        if key in seen:
            raise ValueError(f"{lineno}줄: {key} 조건이 중복됐습니다.")
        if key in {"gamestart", "field_boot_ready", "player_char", "parent_char"}:
            raise ValueError(f"{lineno}줄: {key} 값은 미리보기에서 자동으로 설정됩니다.")
        seen.add(key)
        entries.append(f"{key}={value}")
    return entries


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
    args.extend(f"--stage={assignment}" for assignment in stage_assignments(stage))
    return args


def launch_preview(event: str, room: str = "", position: Sequence[int | float] | None = None, stage: str = "") -> subprocess.Popen:
    binary = os.environ.get("JJANG_GODOT_BIN") or shutil.which("godot") or shutil.which("godot4")
    if not binary:
        raise FileNotFoundError("Godot 4를 먼저 설치하세요. 이미 설치했다면 JJANG_GODOT_BIN에 Godot 실행 파일의 전체 경로를 지정한 뒤 스튜디오를 다시 여세요.")
    return subprocess.Popen(preview_args(binary, event, room, position, stage), cwd=ROOT)
