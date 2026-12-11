# -*- coding: utf-8 -*-
"""
이벤트 스튜디오 — events.json 을 직접 편집한다.

실행:
  python studio_built.py
  python studio.py

PC 전용. 안드로이드 런타임·빌드에 Qt 를 넣지 않는다.
맵은 pygame 오프스크린 서피스 → QImage. 마우스·키는 Qt 가 받는다.
월드는 editor.py, 이벤트는 events.json. F6 으로 맵 에디터, 에디터의 F6/STUDIO 로 여기.

LOCAL / GLOBAL / SYNC / FRAGMENTS 섹션의 이벤트와 steps 를 다룬다.
stories/ 폴더는 쓰지 않는다.

Jump-to-Game: python main.py --story-jump <이벤트id>
(본편 세이브 파일은 덮지 않음).
실행 예: python studio.py --select ev_flower1_talk --map bg_jjangpu
"""
from __future__ import annotations

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
os.chdir(ROOT)
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

# pygame 창을 띄우지 않고 이미지만 그린다.
os.environ.setdefault("SDL_VIDEODRIVER", "dummy")

try:
    from PySide6.QtCore import Qt, Signal, QRectF, QPointF, QTimer
    from PySide6.QtGui import (
        QAction,
        QBrush,
        QColor,
        QFont,
        QImage,
        QKeySequence,
        QPainter,
        QPen,
        QPixmap,
        QPolygonF,
    )
    from PySide6.QtWidgets import (
        QApplication,
        QMainWindow,
        QWidget,
        QSplitter,
        QTreeWidget,
        QTreeWidgetItem,
        QVBoxLayout,
        QHBoxLayout,
        QFormLayout,
        QLabel,
        QLineEdit,
        QPlainTextEdit,
        QPushButton,
        QComboBox,
        QListWidget,
        QListWidgetItem,
        QMessageBox,
        QToolBar,
        QAbstractItemView,
        QScrollArea,
        QDialog,
        QDialogButtonBox,
        QInputDialog,
        QGraphicsView,
        QGraphicsScene,
        QGraphicsRectItem,
    )
except ImportError:
    print("PySide6 가 필요합니다.  python -m pip install PySide6")
    raise

import pygame

from data import CHAR_ASSETS, OBJ_ASSETS, UI_FONT_FILES, music_track_ids
from story import consume_argv_option, launch_pc_tool
from tools.editor_guard import changed_files, take_revisions
from tools.editor_navigation import linked_event_ids, relay, start_inbox
from tools.episode_reading import dialogue_lines

SHARED_FILES = ("events.json", "studio_config.json", "world_data.json", "object_defs.json", "char_defs.json")

R_KIND = Qt.ItemDataRole.UserRole
R_OBJ = Qt.ItemDataRole.UserRole + 1
R_CH = Qt.ItemDataRole.UserRole + 2
R_LIST = Qt.ItemDataRole.UserRole + 3
R_INDEX = Qt.ItemDataRole.UserRole + 4
R_STAGE = Qt.ItemDataRole.UserRole + 5
R_BOX = Qt.ItemDataRole.UserRole + 6

ZONE_TRIGGER_OPTS = [
    "contact_player",
    "contact_confirm",
    "contact_object",
    "press_z",
    "time",
]
ZONE_OP_OPTS = ["==", "!=", "notin", "in", ">=", "<=", ">", "<"]
_ZONE_COND_SKIP = ("mainprogress", "min_laugh_point", "when", "condition", "expr")

ZONE_FILL = (40, 120, 220, 70)
ZONE_LINE = (40, 90, 200)
NPC_COL = (220, 80, 80)
OBJ_COL = (80, 180, 90)
MARK_COL = (255, 220, 40)


def _read_world_data() -> dict:
    path = os.path.join(ROOT, "world_data.json")
    with open(path, "r", encoding="utf-8-sig") as f:
        data = json.load(f)
    return data if isinstance(data, dict) else {}


def _save_world_data(data: dict):
    from flow import _compact_named_array_objects_to_single_lines

    raw_json = json.dumps(data or {}, indent=4, ensure_ascii=False)
    compact = re.sub(r"\[\s+(-?\d+\.?\d*),\s+(-?\d+\.?\d*)\s+\]", r"[\1, \2]", raw_json)
    compact = re.sub(
        r"\[\s+(-?\d+\.?\d*),\s+(-?\d+\.?\d*),\s+(-?\d+\.?\d*),\s+(-?\d+\.?\d*)\s+\]",
        r"[\1, \2, \3, \4]",
        compact,
    )
    compact = _compact_named_array_objects_to_single_lines(compact, "objects")
    compact = _compact_named_array_objects_to_single_lines(compact, "npcs")
    compact = _compact_named_array_objects_to_single_lines(compact, "bg_zones")
    compact = _compact_named_array_objects_to_single_lines(compact, "presence_zones")
    path = os.path.join(ROOT, "world_data.json")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(compact if compact.endswith("\n") else compact + "\n")


def _script_kind(node) -> str:
    if not isinstance(node, dict):
        return "item"
    if "if" in node:
        return "if"
    if "choice" in node:
        return "choice"
    if "set" in node:
        return "set"
    if "objective" in node:
        return "objective"
    if "do" in node:
        return "do"
    if "call" in node:
        return "call"
    if "say" in node:
        return "say"
    t = str(node.get("type") or "").upper()
    return t or "node"


def _short(text, n=42) -> str:
    s = " ".join(str(text or "").split())
    if len(s) <= n:
        return s
    return s[: n - 1] + "…"


def _script_label(node) -> str:
    k = _script_kind(node)
    if not isinstance(node, dict):
        return str(node)
    if k == "if":
        return "if  " + _short(node.get("if"))
    if k == "choice":
        ch = node.get("choice") if isinstance(node.get("choice"), dict) else {}
        return "choice  " + _short(ch.get("text") or ch.get("yes_text"))
    if k == "set":
        return "set  " + _short(node.get("set"))
    if k == "objective":
        return "objective  " + _short(node.get("objective"))
    if k == "do":
        return "do  " + str(node.get("do") or "")
    if k == "call":
        return "call  " + str(node.get("call") or "")
    if k == "say":
        say = node.get("say")
        if isinstance(say, dict):
            return "SAY  " + _short(say.get("text"))
        return "SAY  " + _short(say)
    if k == "SAY":
        return "SAY  " + _short(node.get("text"))
    if k:
        extra = node.get("text") or node.get("target") or node.get("who") or ""
        return k + (("  " + _short(extra)) if extra else "")
    return "node"


def _pretty_json(obj) -> str:
    """인스펙터용. 저장용 format_story_json 과 달리 항상 여러 줄."""
    return json.dumps(obj, ensure_ascii=False, indent=2)


_JSON_SKIP = object()


def _dot_get(obj, path):
    cur = obj
    for p in str(path or "").split("."):
        if not isinstance(cur, dict):
            return None
        cur = cur.get(p)
    return cur


def _dot_set(obj, path, value, *, drop_empty=True):
    parts = [p for p in str(path or "").split(".") if p]
    if not parts or not isinstance(obj, dict):
        return
    cur = obj
    for p in parts[:-1]:
        nxt = cur.get(p)
        if not isinstance(nxt, dict):
            nxt = {}
            cur[p] = nxt
        cur = nxt
    k = parts[-1]
    if drop_empty and value in ("", None):
        cur.pop(k, None)
        return
    cur[k] = value


def _uniq_opts(*groups):
    out = []
    seen = set()
    for group in groups:
        for item in group or []:
            s = str(item)
            if s in seen:
                continue
            seen.add(s)
            out.append(s)
    return out


def _who_options():
    names = ["", "player"]
    try:
        names.extend(sorted(str(k) for k in CHAR_ASSETS.keys()))
    except Exception:
        pass
    for extra in ("ally1", "ally2", "ally3", "ally4", "ally5", "flower1_", "player_parent"):
        if extra not in names:
            names.append(extra)
    return names


def _entity_options():
    names = ["", "player", "all_npcs", "ally1,ally2,ally3,ally4,ally5"]
    try:
        names.extend(sorted(str(k) for k in CHAR_ASSETS.keys()))
    except Exception:
        pass
    try:
        names.extend(sorted(str(k) for k in OBJ_ASSETS.keys()))
    except Exception:
        pass
    return _uniq_opts(names)


DIR_OPTS = ["", "left", "right", "up", "down", "player"]
BUBBLE_OPTS = ["", "^^", "ㅠㅠ", "!!!", "???", "...", "`^'", "false"]
PLACE_ACTION_OPTS = ["", "remove"]
APPEAR_OPTS = ["", "fade"]
BEHAVIOR_MODE_OPTS = ["", "idle", "randomwalk", "randomplay", "patrol", "follow", "flee", "frozen"]
CARRY_ACTION_OPTS = ["", "pick", "put"]
MOVE_ANIM_OPTS = ["", "walk", "run", "jump", "seating"]
CAM_MODE_OPTS = ["", "follow_player", "follow_entity", "fixed", "lock_here", "save_camera", "load_camera"]
FX_KIND_OPTS = ["", "cloud", "flash", "shake", "rain", "vignette", "tone"]
FX_DIR_OPTS = ["", "N", "S", "E", "W", "NE", "NW", "SE", "SW"]
ENTITY_FX_MODE_OPTS = ["", "pulse", "tint", "off"]
ENTITY_FX_ACTION_OPTS = ["", "start", "stop"]
EMOTE_ACTION_OPTS = ["", "show", "clear"]
ANIM_MODE_OPTS = ["", "once", "hold"]
OVERLAY_ACTION_OPTS = ["", "show", "remove"]
OVERLAY_CONTENT_OPTS = ["", "text", "image", "button"]
OVERLAY_ANCHOR_OPTS = ["", "center", "top_left", "top_right", "bottom_left", "bottom_right", "top", "bottom"]
OVERLAY_MODE_OPTS = ["", "fade", "scroll"]
OVERLAY_SCROLL_OPTS = ["", "left", "right", "up", "down"]
YSORT_OPTS = ["", "ground", "visual"]
EVT_STOP_OPTS = ["", "break_loop"]
DEV_CMD_OPTS = ["", "start_fishing", "start_swing_ride", "start_weeding", "start_activity"]
ANIM_RELEASE_OPTS = ["", "stop"]


def _script_form_spec_core(node) -> list:
    """
    스크립트 노드 → (key, 한글 라벨, 위젯종류).
    대사·숫자만 직접 입력. 나머지는 목록.
    """
    k = _script_kind(node)
    if k in ("SAY", "say"):
        return [
            ("who", "누가", "who"),
            ("text", "대사", "memo"),
            ("bubble", "말풍선", "bubble"),
            ("bubble_target", "말풍선 대상", "who"),
            ("val", "대기(초, 비우면 클릭)", "num"),
            ("show_name", "이름 표시", "check"),
            ("auto", "자동으로 넘김", "check"),
        ]
    if k == "WAIT":
        return [("val", "초", "num")]
    if k == "NOTICE":
        return [
            ("name", "제목", "line"),
            ("text", "내용", "memo"),
            ("auto", "자동", "check"),
            ("val", "초", "num"),
        ]
    if k == "EMOTE":
        return [
            ("action", "동작", "emote_action"),
            ("bubble", "말풍선", "bubble"),
            ("target", "대상", "entity"),
            ("val", "초", "num"),
        ]
    if k == "MOVE":
        return [
            ("target", "대상", "entity"),
            ("pos", "좌표 [x,y] 또는 경로", "json"),
            ("dir", "방향", "dir"),
            ("speed", "속도", "num"),
            ("wait", "도착까지 대기", "check"),
            ("instant", "순간이동", "check"),
            ("force", "강제", "check"),
            ("move_anim", "이동 애니", "move_anim"),
        ]
    if k == "PLACE":
        return [
            ("target", "대상", "entity"),
            ("instance_id", "별도 등장 이름 (Godot)", "line"),
            ("pos", "좌표", "json"),
            ("dir", "방향", "dir"),
            ("action", "동작", "place_action"),
            ("appear", "등장", "appear"),
            ("persist", "맵에 남김", "check"),
            ("behavior", "행동", "behavior"),
            ("zoom", "크기(배율)", "num"),
            ("hide_feet_shadow", "발밑 그림자 숨김", "check"),
            ("draw_front", "장면 맨 앞 (UI 뒤)", "check"),
        ]
    if k == "ANIM_ONCE":
        return [
            ("name", "애니메이션 이름", "entity"),
            ("pos", "좌표 또는 좌표 목록", "json"),
            ("frame_ms", "프레임 간격(ms)", "num"),
            ("speed", "재생 배율", "num"),
            ("wait", "끝날 때까지 대기", "check"),
            ("draw_front", "장면 맨 앞 (UI 뒤)", "check"),
        ]
    if k == "CHANGE":
        return [
            ("target", "대상", "entity"),
            ("to", "바꿀 스프라이트", "entity"),
            ("speed", "속도", "num"),
            ("fade", "페이드", "num"),
            ("persist", "남김", "check"),
        ]
    if k == "MAP":
        return [
            ("target", "맵", "map"),
            ("pos", "좌표", "json"),
            ("dir", "방향", "dir"),
            ("appear", "등장", "appear"),
        ]
    if k == "CAMERA":
        return [
            ("mode", "모드", "cam_mode"),
            ("target", "대상", "entity"),
            ("x", "x", "num"),
            ("y", "y", "num"),
            ("smooth", "부드럽게", "check"),
            ("duration_sec", "초", "num"),
        ]
    if k == "CARRY":
        return [
            ("action", "동작", "carry_action"),
            ("holder", "드는 이", "who"),
            ("target", "물건", "entity"),
            ("pos", "놓을 좌표", "json"),
            ("wait", "대기", "check"),
        ]
    if k in ("ZOOM", "TILT", "SHEAR"):
        return [
            ("on", "켜기", "check"),
            ("val", "값", "num"),
            ("strength", "세기", "num"),
            ("duration_sec", "초", "num"),
            ("target", "대상", "entity"),
        ]
    if k in ("FADEIN", "FADEOUT"):
        return [("val", "초", "num")]
    if k == "set":
        return [
            ("set.stage", "단계", "stage"),
            ("session", "세션만 (세이브 안 함)", "check"),
        ]
    if k == "do":
        return [("do", "공통 조각", "clip")]
    if k == "call":
        return [("call", "이벤트/공통 조각", "call")]
    if k == "objective":
        return [("objective", "목표 문구", "memo")]
    if k == "if":
        return [("if", "조건 when", "json")]
    if k == "choice":
        return [
            ("choice.text", "질문", "memo"),
            ("choice.yes_text", "예", "line"),
            ("choice.no_text", "아니오", "line"),
        ]
    if k == "MUSIC_PLAY":
        return [
            ("music", "곡", "music"),
            ("fade_in", "페이드인(초)", "num"),
            ("loop", "반복", "check"),
            ("queue", "큐", "check"),
            ("volume", "볼륨", "num"),
            ("persist", "이벤트 후에도 유지", "check"),
        ]
    if k in ("MUSIC_STOP", "MUSIC_END"):
        return [
            ("fade_out", "페이드아웃(초)", "num"),
            ("persist", "무음 유지", "check"),
        ]
    if k == "FOLLOW_START":
        return [
            ("follower", "따라오는 이", "entity"),
            ("leader", "리더", "who"),
            ("dist", "거리", "num"),
        ]
    if k == "FOLLOW_STOP":
        return [("follower", "대상", "entity")]
    if k == "TUNE":
        return [
            ("target", "대상", "entity"),
            ("visible", "보이기", "check"),
            ("ysort", "정렬", "ysort"),
            ("hide_feet_shadow", "발밑 그림자 숨김", "check"),
            ("draw_front", "장면 맨 앞 (UI 뒤)", "check"),
        ]
    if k == "BEHAVIOR":
        return [
            ("target", "대상", "entity"),
            ("behavior", "행동", "behavior"),
            ("persist", "남김", "check"),
        ]
    if k == "ENTITY_FX":
        return [
            ("target", "대상", "entity"),
            ("mode", "모드", "fx_mode"),
            ("action", "동작", "fx_action"),
            ("persist", "남김", "check"),
        ]
    if k == "SCREEN_FX":
        return [
            ("kind", "종류", "fx_kind"),
            ("on", "켜기", "check"),
            ("dir", "방향", "fx_dir"),
        ]
    if k == "OVERLAY_UI":
        return [
            ("action", "동작", "overlay_action"),
            ("content", "내용", "overlay_content"),
            ("text", "글", "memo"),
            ("font", "글꼴", "font"),
            ("anchor", "위치", "overlay_anchor"),
            ("mode", "등장", "overlay_mode"),
            ("scroll_enter", "스크롤 방향", "overlay_scroll"),
            ("overlay_id", "id", "line"),
        ]
    if k == "ACTION_ANIM":
        return [
            ("target", "대상", "entity"),
            ("anim", "애니", "line"),
            ("mode", "모드", "anim_mode"),
            ("release", "해제", "anim_release"),
            ("dir", "방향", "dir"),
            ("val", "초", "num"),
            ("wait", "대기", "check"),
            ("loop", "반복", "check"),
        ]
    if k in ("INTERVAL", "LOOP_START", "LOOP_END"):
        if k == "INTERVAL":
            return [("val", "초", "num")]
        return []
    if k == "EVT_STOP_BEGIN":
        return [("action", "동작", "evt_stop")]
    if k == "DEV_CMD":
        cmd = str(node.get("cmd", ""))
        fields = [("cmd", "명령", "dev_cmd")]
        if cmd == "start_weeding":
            fields.extend([("mode", "방식 (story: 단서 / replay: 기록)", "line"),
                           ("clue_text", "본편 보물 안내", "memo"),
                           ("seconds", "기록판 제한 시간 (초)", "num"),
                           ("unlock_flag", "자유놀이 해금 조건 키", "line")])
        elif cmd in {"start_swing_ride", "start_fishing"}:
            fields.append(("win_flag", "성공 시 기록할 진행 키", "line"))
        return fields
    if k == "CONDITION":
        return [
            ("condition", "조건식", "line"),
            ("elif", "elif", "check"),
            ("else", "else", "check"),
        ]
    if k == "SELECTBOX":
        return [
            ("text", "질문", "memo"),
            ("name", "부제", "line"),
            ("yes_text", "예", "line"),
            ("no_text", "아니오", "line"),
        ]
    if k == "CALL_EVENT":
        return [("target", "호출 이벤트", "call")]
    if k in ("END_ROUTE_A", "END_ROUTE_B", "CONDITION_SKIP"):
        return []
    if k == "RESULT":
        return []
    specs = []
    if isinstance(node, dict) and node.get("type"):
        specs.append(("type", "종류", "line"))
    if isinstance(node, dict):
        known = {s[0] for s in specs}
        for key, val in node.items():
            if key in known:
                continue
            if isinstance(val, bool):
                specs.append((key, key, "check"))
            elif isinstance(val, (int, float)):
                specs.append((key, key, "num"))
            elif isinstance(val, (dict, list)):
                specs.append((key, key, "json"))
            else:
                specs.append((key, key, _wkind_for_field(key, val)))
    return specs


_FIELD_WKIND = {
    "who": "who",
    "bubble": "bubble",
    "bubble_target": "who",
    "target": "entity",
    "to": "entity",
    "dir": "dir",
    "map": "map",
    "do": "clip",
    "call": "call",
    "music": "music",
    "behavior": "behavior",
    "appear": "appear",
    "holder": "who",
    "follower": "entity",
    "leader": "who",
    "font": "font",
    "ysort": "ysort",
    "move_anim": "move_anim",
}


def _wkind_for_field(key, val) -> str:
    if key in _FIELD_WKIND:
        return _FIELD_WKIND[key]
    if isinstance(val, bool):
        return "check"
    if isinstance(val, (int, float)):
        return "num"
    if isinstance(val, (dict, list)):
        return "json"
    return "line"


_STATIC_COMBOS = {
    "who": None,
    "entity": None,
    "bubble": BUBBLE_OPTS,
    "dir": DIR_OPTS,
    "place_action": PLACE_ACTION_OPTS,
    "appear": APPEAR_OPTS,
    "behavior": BEHAVIOR_MODE_OPTS,
    "carry_action": CARRY_ACTION_OPTS,
    "move_anim": MOVE_ANIM_OPTS,
    "cam_mode": CAM_MODE_OPTS,
    "fx_kind": FX_KIND_OPTS,
    "fx_dir": FX_DIR_OPTS,
    "fx_mode": ENTITY_FX_MODE_OPTS,
    "fx_action": ENTITY_FX_ACTION_OPTS,
    "emote_action": EMOTE_ACTION_OPTS,
    "anim_mode": ANIM_MODE_OPTS,
    "overlay_action": OVERLAY_ACTION_OPTS,
    "overlay_content": OVERLAY_CONTENT_OPTS,
    "overlay_anchor": OVERLAY_ANCHOR_OPTS,
    "overlay_mode": OVERLAY_MODE_OPTS,
    "overlay_scroll": OVERLAY_SCROLL_OPTS,
    "ysort": YSORT_OPTS,
    "evt_stop": EVT_STOP_OPTS,
    "dev_cmd": DEV_CMD_OPTS,
    "anim_release": ANIM_RELEASE_OPTS,
}


def _combo_raw_text(raw) -> str:
    if raw is None:
        return ""
    if raw is False:
        return "false"
    if raw is True:
        return "true"
    return str(raw)


def _with_extra_fields(specs, node):
    if not isinstance(node, dict):
        return specs
    known = {s[0] for s in specs}
    skip = {"then", "elif", "else", "choice", "if", "set", "type"}
    extras = []
    for key, val in node.items():
        if key in known or key in skip:
            continue
        extras.append((key, key, _wkind_for_field(key, val)))
    return list(specs) + extras


def _script_form_spec(node) -> list:
    return _with_extra_fields(_script_form_spec_core(node), node)


def _unique_id(existing: set, prefix: str) -> str:
    i = 1
    while True:
        cid = f"{prefix}_{i}"
        if cid not in existing:
            return cid
        i += 1


def _name_matches(name, target) -> bool:
    n = str(name or "")
    t = str(target or "")
    if not n or not t:
        return False
    if n == t:
        return True
    stem = n.split("@")[0]
    return stem == t or n.startswith(t + "@")


def _ensure_pygame():
    if not pygame.get_init():
        pygame.init()


def _surf_to_qimage(surf) -> QImage:
    w, h = surf.get_size()
    raw = pygame.image.tobytes(surf, "RGB")
    img = QImage(raw, w, h, w * 3, QImage.Format.Format_RGB888)
    return img.copy()


class MapPreview(QWidget):
    """pygame 오프스크린 맵. 박스 클릭=이벤트 선택, 빈 땅 클릭=play_from 좌표."""

    posPicked = Signal(int, int)
    boxPicked = Signal(object)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setMinimumSize(320, 240)
        self.setMouseTracking(True)
        self.world_data = {}
        self.map_id = ""
        self.marker = None  # (x, y)
        self.highlight_event_id = ""
        self.highlight_zone = ""
        self.highlight_target = ""
        self.highlight_range = 0.0
        self.placed = []
        self._bg_cache = {}
        self._font = None
        self.cam = [0.0, 0.0]
        self.zoom = 0.5
        self._drag = None
        self._label = QLabel(self)
        self._label.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._hint = QLabel("맵 · 박스 클릭=이벤트 · 빈 땅=좌표 · 드래그=이동", self)
        self._hint.setStyleSheet("color:#ccc;background:rgba(0,0,0,140);padding:2px 6px;")
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        lay.addWidget(self._label, 1)

    def set_world(self, world_data: dict):
        self.world_data = world_data or {}
        self._bg_cache.clear()

    def set_view(
        self,
        map_id: str,
        marker=None,
        highlight_event_id="",
        *,
        highlight_zone="",
        highlight_target="",
        center=False,
        highlight_range=0,
        placed=None,
    ):
        mid = str(map_id or "").strip()
        if mid in ("__GLOBAL__",):
            mid = ""
        if mid != self.map_id:
            self.cam = [0.0, 0.0]
        self.map_id = mid
        self.marker = marker
        self.highlight_event_id = str(highlight_event_id or "")
        self.highlight_zone = str(highlight_zone or "")
        self.highlight_target = str(highlight_target or "")
        try:
            self.highlight_range = float(highlight_range or 0)
        except (TypeError, ValueError):
            self.highlight_range = 0.0
        if placed is not None:
            self.placed = list(placed)
        if center and marker and len(marker) >= 2:
            self.cam = [float(marker[0]), float(marker[1])]
        self._redraw()

    def _map_font(self):
        if self._font is not None:
            return self._font
        _ensure_pygame()
        path = ""
        try:
            rel = str((UI_FONT_FILES or {}).get("default") or "")
            path = rel if os.path.isabs(rel) else os.path.join(ROOT, rel)
        except Exception:
            path = ""
        try:
            self._font = pygame.font.Font(path, 14) if path and os.path.isfile(path) else pygame.font.Font(None, 16)
        except Exception:
            self._font = pygame.font.Font(None, 16)
        return self._font

    def _hit_box(self, wx, wy):
        m = self.world_data.get(self.map_id) or {}
        for zrow in m.get("event_zones") or []:
            if not isinstance(zrow, dict):
                continue
            rect = zrow.get("rect") or []
            if not (isinstance(rect, (list, tuple)) and len(rect) >= 4):
                continue
            try:
                zx, zy, zw, zh = [float(v) for v in rect[:4]]
            except (TypeError, ValueError):
                continue
            if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                return {
                    "kind": "zone",
                    "map": self.map_id,
                    "name": str(zrow.get("name") or ""),
                    "event_id": str(zrow.get("event_id") or ""),
                    "zone_trigger": str(zrow.get("trigger") or ""),
                    "pos": [zx + zw * 0.5, zy + zh * 0.5],
                }
        best = None
        best_d2 = 28.0 * 28.0
        for key in ("objects", "npcs"):
            for ent in m.get(key) or []:
                if not isinstance(ent, dict):
                    continue
                pos = ent.get("pos") or []
                if not (isinstance(pos, (list, tuple)) and len(pos) >= 2):
                    continue
                try:
                    px, py = float(pos[0]), float(pos[1])
                except (TypeError, ValueError):
                    continue
                d2 = (wx - px) * (wx - px) + (wy - py) * (wy - py)
                if d2 <= best_d2:
                    best_d2 = d2
                    eid = ""
                    inter = ent.get("interact") if isinstance(ent.get("interact"), dict) else {}
                    spec = _interact_spec_for_name(str(ent.get("name") or ""), ent)
                    binds = spec.get("bindings") or inter.get("bindings") or []
                    for b in binds:
                        if isinstance(b, dict) and b.get("event_id"):
                            eid = str(b.get("event_id")).strip()
                            break
                    best = {
                        "kind": "interact",
                        "map": self.map_id,
                        "target": str(ent.get("name") or ""),
                        "event_id": eid,
                        "pos": [px, py],
                    }
        for mark in self.placed or []:
            if not isinstance(mark, dict):
                continue
            pos = mark.get("pos") or []
            if not (isinstance(pos, (list, tuple)) and len(pos) >= 2):
                continue
            try:
                px, py = float(pos[0]), float(pos[1])
            except (TypeError, ValueError):
                continue
            d2 = (wx - px) * (wx - px) + (wy - py) * (wy - py)
            if d2 <= best_d2:
                best_d2 = d2
                best = {
                    "kind": "place",
                    "map": self.map_id,
                    "target": str(mark.get("name") or ""),
                    "event_id": str(mark.get("event_id") or ""),
                    "pos": [px, py],
                }
        return best

    def _bg_path(self, map_id: str) -> str:
        m = self.world_data.get(map_id) or {}
        fn = str(m.get("bg_img") or "").strip()
        if not fn:
            return ""
        return os.path.join(ROOT, "assets", "images", "bg", fn)

    def _bg_surf(self, map_id: str):
        if map_id in self._bg_cache:
            return self._bg_cache[map_id]
        _ensure_pygame()
        path = self._bg_path(map_id)
        if not path or not os.path.isfile(path):
            self._bg_cache[map_id] = None
            return None
        try:
            surf = pygame.image.load(path)
            self._bg_cache[map_id] = surf
            return surf
        except Exception as e:
            print(f"[studio map] load fail {path}: {e}")
            self._bg_cache[map_id] = None
            return None

    def _world_to_view(self, x, y, vw, vh):
        z = max(0.08, float(self.zoom))
        sx = int((float(x) - self.cam[0]) * z + vw * 0.5)
        sy = int((float(y) - self.cam[1]) * z + vh * 0.5)
        return sx, sy

    def _view_to_world(self, sx, sy, vw, vh):
        z = max(0.08, float(self.zoom))
        x = (float(sx) - vw * 0.5) / z + self.cam[0]
        y = (float(sy) - vh * 0.5) / z + self.cam[1]
        return int(x), int(y)

    def _redraw(self):
        w = max(8, self._label.width() or self.width())
        h = max(8, self._label.height() or self.height())
        _ensure_pygame()
        surf = pygame.Surface((w, h))
        surf.fill((28, 30, 34))
        m = self.world_data.get(self.map_id) or {}
        bg = self._bg_surf(self.map_id) if self.map_id else None
        if bg is not None:
            bw, bh = bg.get_size()
            if self.cam == [0.0, 0.0]:
                self.cam = [bw * 0.5, bh * 0.5]
            z = max(0.08, float(self.zoom))
            # 보이는 월드 사각형을 잘라 스케일
            vis_w = w / z
            vis_h = h / z
            left = self.cam[0] - vis_w * 0.5
            top = self.cam[1] - vis_h * 0.5
            clip = pygame.Rect(int(left), int(top), int(vis_w) + 2, int(vis_h) + 2)
            clip = clip.clip(pygame.Rect(0, 0, bw, bh))
            if clip.width > 0 and clip.height > 0:
                piece = bg.subsurface(clip)
                scaled = pygame.transform.scale(
                    piece, (max(1, int(clip.width * z)), max(1, int(clip.height * z)))
                )
                ox, oy = self._world_to_view(clip.x, clip.y, w, h)
                surf.blit(scaled, (ox, oy))
        else:
            msg = "맵 없음" if not self.map_id else f"배경 없음: {self.map_id}"
            try:
                font = pygame.font.Font(None, 22)
                surf.blit(font.render(msg, True, (180, 180, 180)), (12, 12))
            except Exception:
                pass

        z = max(0.08, float(self.zoom))
        for zrow in m.get("event_zones") or []:
            if not isinstance(zrow, dict):
                continue
            rect = zrow.get("rect") or []
            if not (isinstance(rect, (list, tuple)) and len(rect) >= 4):
                continue
            try:
                zx, zy, zw, zh = [float(v) for v in rect[:4]]
            except (TypeError, ValueError):
                continue
            x1, y1 = self._world_to_view(zx, zy, w, h)
            rw, rh = max(2, int(zw * z)), max(2, int(zh * z))
            r = pygame.Rect(x1, y1, rw, rh)
            eid = str(zrow.get("event_id") or "")
            zname = str(zrow.get("name") or "")
            hot = (eid and eid == self.highlight_event_id) or (
                self.highlight_zone and zname == self.highlight_zone
            )
            col = (255, 160, 40, 120) if hot else ZONE_FILL
            overlay = pygame.Surface((rw, rh), pygame.SRCALPHA)
            overlay.fill(col)
            surf.blit(overlay, r.topleft)
            pygame.draw.rect(surf, (255, 200, 60) if hot else ZONE_LINE, r, 2 if hot else 1)
            if hot or z > 0.45 or rw >= 36:
                lab = zname or eid
                if lab:
                    try:
                        ts = self._map_font().render(lab, True, (255, 230, 160) if hot else (210, 220, 240))
                        surf.blit(ts, (x1, max(0, y1 - ts.get_height() - 1)))
                    except Exception:
                        pass

        for kind, col, key in (("objects", OBJ_COL, "objects"), ("npcs", NPC_COL, "npcs")):
            for ent in m.get(key) or []:
                if not isinstance(ent, dict):
                    continue
                pos = ent.get("pos") or []
                if not (isinstance(pos, (list, tuple)) and len(pos) >= 2):
                    continue
                px, py = self._world_to_view(pos[0], pos[1], w, h)
                name = str(ent.get("name") or "")
                hot = bool(self.highlight_target) and _name_matches(name, self.highlight_target)
                pygame.draw.circle(surf, (255, 220, 60) if hot else col, (px, py), 8 if hot else 4)
                if hot:
                    pygame.draw.circle(surf, (20, 20, 20), (px, py), 8, 2)

        world_names = set()
        for key in ("objects", "npcs"):
            for ent in m.get(key) or []:
                if isinstance(ent, dict) and ent.get("name"):
                    world_names.add(str(ent.get("name")))
        for mark in self.placed or []:
            if not isinstance(mark, dict):
                continue
            name = str(mark.get("name") or "")
            if name in world_names:
                continue
            pos = mark.get("pos") or []
            if not (isinstance(pos, (list, tuple)) and len(pos) >= 2):
                continue
            px, py = self._world_to_view(pos[0], pos[1], w, h)
            hot = bool(self.highlight_target) and _name_matches(name, self.highlight_target)
            pygame.draw.circle(surf, (255, 220, 60) if hot else (90, 200, 210), (px, py), 8 if hot else 5)
            if hot:
                pygame.draw.circle(surf, (20, 20, 20), (px, py), 8, 2)

        rng = float(self.highlight_range or 0)
        if rng > 0 and self.marker and len(self.marker) >= 2:
            cx, cy = self._world_to_view(self.marker[0], self.marker[1], w, h)
            r_px = max(4, int(rng * z))
            try:
                ov = pygame.Surface((r_px * 2 + 4, r_px * 2 + 4), pygame.SRCALPHA)
                pygame.draw.circle(ov, (255, 90, 200, 40), (r_px + 2, r_px + 2), r_px, 0)
                pygame.draw.circle(ov, (255, 90, 200, 140), (r_px + 2, r_px + 2), r_px, 2)
                surf.blit(ov, (cx - r_px - 2, cy - r_px - 2))
            except Exception:
                pygame.draw.circle(surf, (255, 90, 200), (cx, cy), r_px, 2)

        if self.marker and len(self.marker) >= 2:
            mx, my = self._world_to_view(self.marker[0], self.marker[1], w, h)
            pygame.draw.circle(surf, MARK_COL, (mx, my), 7)
            pygame.draw.circle(surf, (20, 20, 20), (mx, my), 7, 2)
            pygame.draw.line(surf, MARK_COL, (mx - 12, my), (mx + 12, my), 1)
            pygame.draw.line(surf, MARK_COL, (mx, my - 12), (mx, my + 12), 1)

        qimg = _surf_to_qimage(surf)
        self._label.setPixmap(QPixmap.fromImage(qimg))
        self._hint.adjustSize()
        self._hint.move(6, 6)
        extra = f"{self.map_id}  zoom={self.zoom:.2f}"
        if self.highlight_zone:
            extra += f"  존:{self.highlight_zone}"
        elif self.highlight_event_id:
            extra += f"  {self.highlight_event_id}"
        elif self.highlight_target:
            extra += f"  {self.highlight_target}"
        if self.marker:
            extra += f"  pos={int(self.marker[0])},{int(self.marker[1])}"
        self._hint.setText(extra)

    def resizeEvent(self, ev):
        super().resizeEvent(ev)
        self._redraw()

    def mousePressEvent(self, ev):
        if ev.button() == Qt.MouseButton.LeftButton:
            vw, vh = self._label.width(), self._label.height()
            x, y = self._view_to_world(ev.position().x(), ev.position().y(), vw, vh)
            hit = self._hit_box(x, y)
            if hit:
                pos = hit.get("pos") or [x, y]
                self.marker = (pos[0], pos[1])
                self.boxPicked.emit(hit)
                self._redraw()
                return
            self.marker = (x, y)
            self.posPicked.emit(x, y)
            self._redraw()
        elif ev.button() in (Qt.MouseButton.MiddleButton, Qt.MouseButton.RightButton):
            self._drag = (ev.position().x(), ev.position().y(), self.cam[0], self.cam[1])

    def mouseMoveEvent(self, ev):
        if self._drag is None:
            return
        x0, y0, cx, cy = self._drag
        z = max(0.08, float(self.zoom))
        self.cam[0] = cx - (ev.position().x() - x0) / z
        self.cam[1] = cy - (ev.position().y() - y0) / z
        self._redraw()

    def mouseReleaseEvent(self, ev):
        self._drag = None

    def wheelEvent(self, ev):
        delta = ev.angleDelta().y()
        factor = 1.12 if delta > 0 else 1 / 1.12
        self.zoom = max(0.08, min(4.0, self.zoom * factor))
        self._redraw()


EVENT_SECTIONS = ("LOCAL", "GLOBAL", "SYNC", "FRAGMENTS")

EVENT_STEP_TYPES = [
    "SAY",
    "NOTICE",
    "EMOTE",
    "WAIT",
    "MOVE",
    "PLACE",
    "CARRY",
    "CHANGE",
    "MAP",
    "CAMERA",
    "ZOOM",
    "FADEIN",
    "FADEOUT",
    "TILT",
    "SHEAR",
    "FOLLOW_START",
    "FOLLOW_STOP",
    "TUNE",
    "BEHAVIOR",
    "ACTION_ANIM",
    "ANIM_ONCE",
    "EFFECT",
    "ENTITY_FX",
    "SCREEN_FX",
    "SCREEN",
    "OVERLAY_UI",
    "MUSIC_PLAY",
    "MUSIC_STOP",
    "MUSIC_END",
    "MUSIC_PAUSE",
    "MUSIC_RESUME",
    "PLAYER_VISIBLE",
    "CURSOR_VISIBLE",
    "GAME_EXIT_BUTTON",
    "GAME_DEBUG_BUTTON",
    "GAME_OPTIONS_BUTTON",
    "CONDITION",
    "CONDITION_SKIP",
    "SELECTBOX",
    "END_ROUTE_A",
    "END_ROUTE_B",
    "RESULT",
    "CALL_EVENT",
    "LOOP_START",
    "LOOP_END",
    "INTERVAL",
    "EVT_STOP_BEGIN",
    "EVT_STOP_END",
    "DEV_CMD",
]


def _load_events() -> dict:
    path = os.path.join(ROOT, "events.json")
    data = {}
    if os.path.isfile(path):
        with open(path, "r", encoding="utf-8-sig") as f:
            raw = f.read()
        data = json.loads(raw) if raw.strip() else {}
    if not isinstance(data, dict):
        data = {}
    for key in EVENT_SECTIONS:
        if not isinstance(data.get(key), dict):
            data[key] = {}
    return data


def _save_events(event_data: dict):
    from flow import _compact_steps_to_single_lines

    ordered = {}
    for sec in EVENT_SECTIONS:
        sec_data = event_data.get(sec) if isinstance(event_data, dict) else None
        if isinstance(sec_data, dict):
            ordered[sec] = {k: sec_data[k] for k in sorted(sec_data.keys(), key=lambda s: str(s))}
        else:
            ordered[sec] = {}
    if isinstance(event_data, dict):
        for k, v in event_data.items():
            if k not in ordered:
                ordered[k] = v
    raw_json = json.dumps(ordered, indent=4, ensure_ascii=False)
    compact = re.sub(r"\[\s+(-?\d+\.?\d*),\s+(-?\d+\.?\d*)\s+\]", r"[\1, \2]", raw_json)
    compact = _compact_steps_to_single_lines(compact)
    path = os.path.join(ROOT, "events.json")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(compact if compact.endswith("\n") else compact + "\n")


STUDIO_CONFIG_PATH = os.path.join(ROOT, "studio_config.json")
_PROG_KEY_RE = re.compile(r"\b(progress_[A-Za-z0-9_]+)\b")
_PROG_CMP_RE = re.compile(
    r"\b(progress_[A-Za-z0-9_]+)\s*(==|!=|>=|<=|>|<)\s*(\"[^\"]*\"|'[^']*'|[^\s]+)"
)
_PROG_SKIP = {"progress_status", "progress_1"}


def _empty_studio_config() -> dict:
    return {"schema": 1, "chapters": [], "progress": {}, "events": {}, "note": ""}


def _load_studio_config() -> dict:
    path = STUDIO_CONFIG_PATH
    data = _empty_studio_config()
    if os.path.isfile(path):
        with open(path, "r", encoding="utf-8-sig") as f:
            raw = f.read()
        loaded = json.loads(raw) if raw.strip() else {}
        if isinstance(loaded, dict):
            data.update(loaded)
    if not isinstance(data.get("chapters"), list):
        data["chapters"] = []
    if not isinstance(data.get("progress"), dict):
        data["progress"] = {}
    if not isinstance(data.get("events"), dict):
        data["events"] = {}
    return data


def _save_studio_config(meta: dict):
    payload = meta if isinstance(meta, dict) else _empty_studio_config()
    text = json.dumps(payload, indent=2, ensure_ascii=False)
    if not text.endswith("\n"):
        text += "\n"
    with open(STUDIO_CONFIG_PATH, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def _coerce_prog_val(raw):
    s = str(raw).strip()
    if (s.startswith('"') and s.endswith('"')) or (s.startswith("'") and s.endswith("'")):
        s = s[1:-1]
    if re.fullmatch(r"-?\d+", s):
        try:
            return int(s)
        except ValueError:
            return s
    return s


def _iter_catalog_events(events):
    for sec in EVENT_SECTIONS:
        block = (events or {}).get(sec) if isinstance(events, dict) else None
        if not isinstance(block, dict):
            continue
        for eid, ev in block.items():
            if isinstance(ev, dict):
                yield sec, str(eid), ev


def _event_progress_refs(ev) -> list:
    """[(key, op, value, kind)] kind 은 when | set."""
    out = []
    if not isinstance(ev, dict):
        return out
    for st in ev.get("steps") or []:
        if not isinstance(st, dict):
            continue
        t = str(st.get("type") or "").upper()
        if t == "CONDITION":
            expr = str(st.get("condition") or "")
            for m in _PROG_CMP_RE.finditer(expr):
                key = m.group(1)
                if key in _PROG_SKIP:
                    continue
                out.append((key, m.group(2), _coerce_prog_val(m.group(3)), "when"))
        elif t == "RESULT":
            for k, v in st.items():
                ks = str(k)
                if ks.startswith("progress_") and ks not in _PROG_SKIP and ks != "type":
                    out.append((ks, "=", v, "set"))
    res = ev.get("result") if isinstance(ev.get("result"), dict) else {}
    for k, v in res.items():
        ks = str(k)
        if ks.startswith("progress_") and ks not in _PROG_SKIP:
            out.append((ks, "=", v, "set"))
    return out


def _merge_discovered_progress(meta: dict, events: dict) -> dict:
    """events.json 에서 본 키·값을 studio_config.progress 에 보강 (라벨은 기존 유지)."""
    if not isinstance(meta, dict):
        meta = _empty_studio_config()
    prog = meta.setdefault("progress", {})
    if not isinstance(prog, dict):
        meta["progress"] = {}
        prog = meta["progress"]
    found = {}
    for _sec, _eid, ev in _iter_catalog_events(events):
        for key, _op, val, _kind in _event_progress_refs(ev):
            found.setdefault(key, set())
            found[key].add(val if not isinstance(val, bool) else int(val) if val in (True, False) else val)
    for key, vals in found.items():
        block = prog.get(key)
        if not isinstance(block, dict):
            block = {"label": key, "values": []}
            prog[key] = block
        rows = block.get("values")
        if not isinstance(rows, list):
            rows = []
            block["values"] = rows
        have = set()
        for row in rows:
            if isinstance(row, dict) and "value" in row:
                have.add(row.get("value"))
        for val in sorted(vals, key=lambda x: (str(type(x).__name__), str(x))):
            if val in have:
                continue
            rows.append({"value": val, "id": "", "label": ""})
            have.add(val)
    return meta


def _prog_value_label(meta: dict, key: str, value) -> str:
    block = (meta or {}).get("progress") or {}
    info = block.get(key) if isinstance(block, dict) else None
    rows = (info or {}).get("values") if isinstance(info, dict) else None
    for row in rows or []:
        if isinstance(row, dict) and row.get("value") == value:
            lab = str(row.get("label") or row.get("id") or "").strip()
            if lab:
                return lab
            break
    return ""


def _prog_row(meta: dict, key: str, value):
    block = ((meta or {}).get("progress") or {}).get(key)
    if not isinstance(block, dict):
        return None
    for row in block.get("values") or []:
        if isinstance(row, dict) and row.get("value") == value:
            return row
    return None


def _event_uses_progress(ev, key: str, value=None, op_eq_only=False) -> bool:
    for k, op, val, _kind in _event_progress_refs(ev):
        if k != key:
            continue
        if value is None:
            return True
        if op_eq_only and op not in ("==", "="):
            continue
        if val == value:
            return True
    return False


def _entity_event_id(ent) -> str:
    if not isinstance(ent, dict):
        return ""
    inter = ent.get("interact") if isinstance(ent.get("interact"), dict) else {}
    for b in inter.get("bindings") or []:
        if isinstance(b, dict) and b.get("event_id"):
            return str(b.get("event_id")).strip()
    return ""


_PLACE_SKIP = {
    "",
    "player",
    "all_npcs",
    "all_objs",
    "player_parent",
}


def _type_stem(name: str) -> str:
    n = str(name or "").strip()
    if not n:
        return ""
    if "@" in n:
        n = n.split("@", 1)[0]
    if n in OBJ_ASSETS or n in CHAR_ASSETS:
        return n
    m = re.match(r"^(.+)_(\d+)$", n)
    if m and (m.group(1) in OBJ_ASSETS or m.group(1) in CHAR_ASSETS):
        return m.group(1)
    return n


def _interact_spec_for_name(name: str, world_entry=None) -> dict:
    from flow import merge_interact_spec

    stem = _type_stem(name)
    if stem in OBJ_ASSETS:
        return merge_interact_spec(OBJ_ASSETS.get(stem) or {}, world_entry)
    if stem in CHAR_ASSETS:
        return merge_interact_spec(CHAR_ASSETS.get(stem) or {}, world_entry)
    inst = (world_entry or {}).get("interact") if isinstance(world_entry, dict) else None
    return inst if isinstance(inst, dict) else {}


def _spec_event_ids(spec) -> list:
    out = []
    seen = set()
    for b in (spec or {}).get("bindings") or []:
        if not isinstance(b, dict):
            continue
        eid = str(b.get("event_id") or "").strip()
        if eid and eid not in seen:
            seen.add(eid)
            out.append(eid)
    return out


def _studio_interact_on(name: str, world_entry=None) -> bool:
    """스튜디오 객체 탭: 클릭 상호작용이 켜진 엔티티만."""
    from flow import interact_spec_enabled

    spec = _interact_spec_for_name(name, world_entry)
    if interact_spec_enabled(spec):
        return True
    inst = (world_entry or {}).get("interact") if isinstance(world_entry, dict) else None
    if isinstance(inst, dict) and inst.get("enabled") is True:
        return True
    return False


def _place_target_names(raw) -> list:
    out = []
    for part in str(raw or "").split(","):
        n = part.strip()
        if not n or n in _PLACE_SKIP:
            continue
        if n.startswith("ally"):
            continue
        out.append(n)
    return out


def _event_map_id(ev) -> str:
    mid = str((ev or {}).get("map_id") or "").strip()
    if mid in ("ALL", "__GLOBAL__"):
        return ""
    return mid


def _iter_event_placed(events):
    """
    events.json PLACE 로 맵에 올리는 (map, name, pos, event_id).
    action:remove 는 제외. 상호작용이 꺼진 타입은 호출 측에서 거른다.
    """
    for sec, eid, ev in _iter_catalog_events(events):
        mid = _event_map_id(ev)
        for st in ev.get("steps") or []:
            if not isinstance(st, dict):
                continue
            t = str(st.get("type") or "").upper()
            if t == "MAP":
                nxt = str(st.get("target") or st.get("map") or "").strip()
                if nxt and nxt not in ("ALL", "__GLOBAL__"):
                    mid = nxt
                continue
            if t != "PLACE":
                continue
            if str(st.get("action") or "").strip().lower() == "remove":
                continue
            pos = st.get("pos")
            xy = None
            if isinstance(pos, (list, tuple)) and len(pos) >= 2:
                try:
                    xy = (float(pos[0]), float(pos[1]))
                except (TypeError, ValueError):
                    xy = None
            for name in _place_target_names(st.get("target")):
                yield mid, name, xy, eid, sec


def _split_cond_expr(expr: str):
    s = str(expr or "").strip()
    m = re.match(
        r"^([A-Za-z_][A-Za-z0-9_]*)\s*(==|!=|>=|<=|>|<|notin|in)\s*(.*)$",
        s,
        re.I,
    )
    if not m:
        return "", "==", s
    op = str(m.group(2) or "==").strip().lower()
    if op not in ZONE_OP_OPTS:
        op = "=="
    return str(m.group(1) or "").strip(), op, str(m.group(3) or "").strip()


def _join_cond_expr(var: str, op: str, val: str) -> str:
    v = str(var or "").strip()
    if not v:
        return ""
    o = str(op or "==").strip() or "=="
    return f"{v} {o} {str(val or '').strip()}".strip()


def _coerce_json_val(raw: str):
    s = str(raw if raw is not None else "").strip()
    if s == "":
        return ""
    if s.lower() in ("true", "false"):
        return s.lower() == "true"
    try:
        if "." in s:
            return float(s)
        return int(s)
    except (TypeError, ValueError):
        return s


def _zone_form_values(z) -> dict:
    z = z if isinstance(z, dict) else {}
    out = {
        "name": str(z.get("name") or ""),
        "event_id": str(z.get("event_id") or ""),
        "target": str(z.get("target") or ""),
        "trigger": str(z.get("trigger") or "contact_player") or "contact_player",
        "cond_var": "",
        "cond_op": "==",
        "cond_val": "",
        "cond_when": "",
        "block_on": "false",
        "block_var": "",
        "block_op": "!=",
        "block_val": "",
        "block_when": "",
        "block_say": "",
        "block_who": "player",
        "rect": "",
    }
    rect = z.get("rect")
    if isinstance(rect, (list, tuple)) and len(rect) >= 4:
        out["rect"] = ", ".join(str(int(float(v))) for v in rect[:4])
    cond = z.get("conditions") if isinstance(z.get("conditions"), dict) else {}
    when = str(cond.get("when") or cond.get("condition") or cond.get("expr") or "").strip()
    extras = [(str(k), v) for k, v in cond.items() if str(k) not in _ZONE_COND_SKIP]
    if when:
        if re.search(r"(?i)(\s+and\s+|\s+or\s+|&&|\|\|)", when):
            out["cond_when"] = when
        else:
            cv, co, cval = _split_cond_expr(when)
            if cv:
                out["cond_var"], out["cond_op"], out["cond_val"] = cv, co, cval
            else:
                out["cond_when"] = when
    if extras and not out["cond_var"] and not out["cond_when"]:
        k0, v0 = extras[0]
        out["cond_var"] = k0
        out["cond_op"] = "=="
        out["cond_val"] = "" if v0 is None else str(v0)
        extras = extras[1:]
    if extras:
        parts = []
        if out["cond_when"]:
            parts.append(out["cond_when"])
        elif out["cond_var"]:
            joined = _join_cond_expr(out["cond_var"], out["cond_op"], out["cond_val"])
            if joined:
                parts.append(joined)
            out["cond_var"] = ""
            out["cond_val"] = ""
            out["cond_op"] = "=="
        for k0, v0 in extras:
            parts.append(_join_cond_expr(k0, "==", "" if v0 is None else str(v0)))
        out["cond_when"] = " and ".join(p for p in parts if p)
    block = z.get("block")
    if block is True or block == 1:
        out["block_on"] = "true"
        out["block_when"] = "1 == 1"
    elif isinstance(block, str) and block.strip():
        out["block_on"] = "true"
        out["block_when"] = block.strip()
    elif isinstance(block, dict):
        out["block_on"] = "true"
        when_b = str(block.get("when") or block.get("condition") or block.get("expr") or "").strip()
        if when_b:
            out["block_when"] = when_b
        out["block_var"] = str(block.get("var") or block.get("key") or "")
        op = str(block.get("op") or block.get("operator") or "!=").strip() or "!="
        m = re.match(r"^(==|!=|>=|<=|>|<|notin|in)\s*(.*)$", op, re.I)
        if m:
            op1 = str(m.group(1) or "").strip().lower()
            out["block_op"] = op1 if op1 in ZONE_OP_OPTS else "!="
            rest = (m.group(2) or "").strip()
            if rest and block.get("val") is None and block.get("value") is None:
                out["block_val"] = rest
        else:
            out["block_op"] = op if op in ZONE_OP_OPTS else "!="
        if "val" in block and block.get("val") is not None:
            out["block_val"] = str(block.get("val"))
        elif "value" in block and block.get("value") is not None:
            out["block_val"] = str(block.get("value"))
        out["block_say"] = str(block.get("say") or block.get("text") or z.get("block_say") or "")
        out["block_who"] = str(block.get("who") or block.get("speaker") or z.get("block_who") or "player") or "player"
    return out


def _zone_apply_values(z: dict, fields: dict):
    z["name"] = str(fields.get("name") or "").strip()
    z["event_id"] = str(fields.get("event_id") or "").strip()
    z["trigger"] = str(fields.get("trigger") or "").strip() or "contact_player"
    tgt = str(fields.get("target") or "").strip()
    if tgt:
        z["target"] = tgt
    else:
        z.pop("target", None)
    rect_s = str(fields.get("rect") or "").replace(",", " ")
    nums = [p for p in rect_s.split() if p]
    if len(nums) >= 4:
        try:
            z["rect"] = [int(float(nums[0])), int(float(nums[1])), int(float(nums[2])), int(float(nums[3]))]
        except (TypeError, ValueError):
            pass
    cond = {}
    when = str(fields.get("cond_when") or "").strip()
    var = str(fields.get("cond_var") or "").strip()
    op = str(fields.get("cond_op") or "==").strip() or "=="
    val_s = str(fields.get("cond_val") or "").strip()
    if when:
        cond["when"] = when
    elif var:
        if op == "==":
            cond[var] = _coerce_json_val(val_s)
        else:
            joined = _join_cond_expr(var, op, val_s)
            if joined:
                cond["when"] = joined
    z["conditions"] = cond
    on = str(fields.get("block_on") or "false").strip().lower()
    if on not in ("1", "true", "yes", "on"):
        z.pop("block", None)
        return
    b_when = str(fields.get("block_when") or "").strip()
    b_var = str(fields.get("block_var") or "").strip()
    b_op = str(fields.get("block_op") or "!=").strip() or "!="
    b_val = str(fields.get("block_val") or "").strip()
    b_say = str(fields.get("block_say") or "").strip()
    b_who = str(fields.get("block_who") or "player").strip() or "player"
    if b_when:
        block = {"when": b_when}
    elif not b_var:
        block = True
    else:
        block = {"var": b_var, "op": b_op}
        if b_val != "":
            block["val"] = _coerce_json_val(b_val)
    if b_say:
        if block is True:
            block = {"when": "1 == 1"}
        if isinstance(block, dict):
            block["say"] = b_say
            block["who"] = b_who
    z["block"] = block


def _interact_form_values(spec) -> dict:
    from flow import format_interact_bindings_text, interact_spec_offset

    spec = spec if isinstance(spec, dict) else {}
    ox, oy = interact_spec_offset(spec)
    rng = spec.get("range")
    return {
        "enabled": "true" if spec.get("enabled") is True else "false",
        "range": "" if rng is None else str(rng),
        "offset_x": "" if not ox else str(ox),
        "offset_y": "" if not oy else str(oy),
        "bindings": format_interact_bindings_text(spec.get("bindings") or []),
        "face_player": "true" if spec.get("face_player_on_talk", True) else "false",
    }


def _interact_apply_values(spec, fields) -> dict:
    from flow import parse_interact_bindings_text

    out = dict(spec) if isinstance(spec, dict) else {}
    out["enabled"] = str(fields.get("enabled") or "false").strip().lower() in ("true", "1", "yes", "on")
    rng_s = str(fields.get("range") or "").strip()
    if rng_s:
        try:
            out["range"] = float(rng_s)
        except (TypeError, ValueError):
            pass
    else:
        out.pop("range", None)
    ox_s = str(fields.get("offset_x") or "").strip()
    oy_s = str(fields.get("offset_y") or "").strip()
    try:
        ox = float(ox_s) if ox_s else 0.0
    except (TypeError, ValueError):
        ox = 0.0
    try:
        oy = float(oy_s) if oy_s else 0.0
    except (TypeError, ValueError):
        oy = 0.0
    if ox or oy:
        out["offset"] = [ox, oy]
    else:
        out.pop("offset", None)
        out.pop("offset_x", None)
        out.pop("offset_y", None)
    parsed = parse_interact_bindings_text(fields.get("bindings") or "")
    old_by = {}
    for b in out.get("bindings") or []:
        if isinstance(b, dict) and b.get("event_id"):
            old_by[str(b.get("event_id"))] = dict(b)
    merged = []
    for row in parsed:
        eid = str(row.get("event_id") or "")
        base = dict(old_by.get(eid) or {})
        base.update(row)
        merged.append(base)
    out["bindings"] = merged
    if "face_player" in (fields or {}):
        out["face_player_on_talk"] = str(fields.get("face_player") or "true").strip().lower() in (
            "true",
            "1",
            "yes",
        )
    return out


# ---------------------------------------------------------------------------
# 이벤트 시각화 (조건 분기 노드)
# CONDITION~CONDITION_SKIP 을 한 덩어리로 보고, 바로 이어지는 elif/else 는
# 가로로 나란히 둔다. 단독 if 는 세로. SELECTBOX 의 예/아니오는 항상 병렬.
# 왼쪽: 이 이벤트 CONDITION 이 읽는 값을 result/RESULT 로 쓰는 다른 이벤트.
# CALL_EVENT 와 왼쪽 단추를 누르면 그 이벤트가 중앙이 되고, ← 로 한 단계 돌아간다.
# ---------------------------------------------------------------------------

_FLOW_NODE_W = 240
_FLOW_NODE_H = 52
_FLOW_GAP_X = 22
_FLOW_GAP_Y = 18
_FLOW_FORK = 16
_FLOW_PRED_W = 228
_FLOW_ARROW_GUTTER = 52
_FLOW_KW = {"and", "or", "not", "in", "notin", "true", "false", "none", "if", "else"}
_FLOW_CMP_RE = re.compile(
    r"\b([A-Za-z_][A-Za-z0-9_]*)\s*(==|!=|>=|<=|>|<)"
)


def _step_type(step) -> str:
    if not isinstance(step, dict):
        return ""
    return str(step.get("type") or "").upper()


def _cond_chain_mode(step) -> str:
    from flow import condition_step_chain_mode

    return condition_step_chain_mode(step)


def _match_condition_skip(steps, start, end) -> int:
    """이 CONDITION 을 닫는 CONDITION_SKIP 인덱스. 없으면 -1."""
    depth = 1
    for j in range(start + 1, end):
        t = _step_type(steps[j])
        if t == "CONDITION":
            depth += 1
        elif t == "CONDITION_SKIP":
            depth -= 1
            if depth == 0:
                return j
    return -1


def _collect_condition_chain(steps, start, end):
    """연속 if / elif / else 덩어리.

    각 원소: (cond_idx, mode, skip_idx, body_start, body_end)
    skip 이 없으면 skip_idx=-1, body 는 구간 끝까지.
    """
    chain = []
    i = start
    while i < end:
        st = steps[i]
        if _step_type(st) != "CONDITION":
            break
        mode = _cond_chain_mode(st)
        if chain and mode not in ("elif", "else"):
            break
        skip = _match_condition_skip(steps, i, end)
        body_end = skip if skip >= 0 else end
        chain.append((i, mode, skip, i + 1, body_end))
        if skip < 0:
            break
        i = skip + 1
        if mode == "else":
            break
    return chain


def _selectbox_span(steps, start, end):
    """SELECTBOX ~ END_ROUTE_B. 없으면 None.

    engine._parse_selectbox_jump_table 과 같은 구간:
      예: start+1 .. END_ROUTE_A
      아니오: END_ROUTE_A+1 .. END_ROUTE_B
    """
    j = start + 1
    while j < end and _step_type(steps[j]) != "END_ROUTE_A":
        j += 1
    if j >= end:
        return None
    k = j + 1
    while k < end and _step_type(steps[k]) != "END_ROUTE_B":
        k += 1
    if k >= end:
        return None
    return {"a0": start + 1, "a1": j, "b0": j + 1, "b1": k, "end": k}


def _event_condition_keys(ev) -> list:
    """CONDITION 이 읽는 변수 이름. 비교식 왼쪽, 또는 var 필드."""
    keys = []
    seen = set()
    steps = (ev or {}).get("steps") if isinstance(ev, dict) else None
    for st in steps or []:
        if _step_type(st) != "CONDITION":
            continue
        var = str(st.get("var") or "").strip()
        if var and var not in seen and var.lower() not in _FLOW_KW:
            seen.add(var)
            keys.append(var)
        expr = str(st.get("condition") or st.get("expr") or "")
        for m in _FLOW_CMP_RE.finditer(expr):
            name = m.group(1)
            if name in seen or name.lower() in _FLOW_KW:
                continue
            seen.add(name)
            keys.append(name)
    return keys


def _event_result_assignments(ev) -> list:
    """result 딕셔너리 + RESULT 스텝이 쓰는 (키, 값)."""
    out = []
    if not isinstance(ev, dict):
        return out
    res = ev.get("result") if isinstance(ev.get("result"), dict) else {}
    for k, v in res.items():
        out.append((str(k), v))
    for st in ev.get("steps") or []:
        if _step_type(st) != "RESULT" or not isinstance(st, dict):
            continue
        for k, v in st.items():
            if k == "type":
                continue
            out.append((str(k), v))
    return out


def _events_setting_condition_keys(events, ev, exclude_eid):
    """현재 이벤트 조건 변수를 result 로 결정하는 다른 이벤트 목록."""
    want = set(_event_condition_keys(ev))
    if not want:
        return []
    found = []
    skip = str(exclude_eid or "")
    for sec, eid, other in _iter_catalog_events(events):
        if eid == skip:
            continue
        hits = [(k, v) for k, v in _event_result_assignments(other) if k in want]
        if hits:
            found.append((sec, eid, other, hits))
    found.sort(key=lambda row: str(row[1]))
    return found


def _flow_step_caption(step, index=None) -> str:
    t = _step_type(step)
    prefix = f"{index:02d}  " if isinstance(index, int) else ""
    if t == "CONDITION":
        mode = _cond_chain_mode(step)
        expr = str(step.get("condition") or step.get("expr") or "").strip()
        if not expr and step.get("var"):
            expr = f"{step.get('var')} {step.get('op') or ''}".strip()
        if mode == "else":
            return prefix + "else"
        return prefix + f"{mode}  {expr}"
    if t == "SELECTBOX":
        q = str(step.get("text") or step.get("name") or "")
        return prefix + "SELECTBOX  " + _short(q, 48)
    if t == "CALL_EVENT":
        return prefix + "CALL  " + str(step.get("target") or "")
    if t == "RESULT":
        bits = [f"{k}={v}" for k, v in (step or {}).items() if k != "type"]
        return prefix + "RESULT  " + _short(", ".join(bits), 48)
    if t == "SAY":
        who = str(step.get("who") or "")
        text = str(step.get("text") or "")
        head = (who + "  " if who else "") + text
        return prefix + "SAY  " + _short(head, 48)
    return prefix + _script_label(step)


def _flow_leaf(step, index, *, fill="", kind="step"):
    t = _step_type(step)
    if not fill:
        if t == "CALL_EVENT":
            fill = "#2c4a78"
        elif t == "RESULT":
            fill = "#3a3a28"
        else:
            fill = "#2f2f38"
    jump = str(step.get("target") or "") if t == "CALL_EVENT" else ""
    return {
        "kind": kind,
        "w": _FLOW_NODE_W,
        "h": _FLOW_NODE_H,
        "text": _flow_step_caption(step, index),
        "fill": fill,
        "index": index,
        "jump": jump,
        "clickable": bool(jump) or kind == "step",
    }


def _flow_banner(text, fill, index=None, w=None):
    return {
        "kind": "banner",
        "w": w or _FLOW_NODE_W,
        "h": 40,
        "text": text,
        "fill": fill,
        "index": index,
        "jump": "",
        "clickable": index is not None,
    }


def _flow_seq(items):
    return {"kind": "seq", "items": list(items or [])}


def _flow_row(items):
    return {"kind": "row", "items": list(items or [])}


def _flow_branch(cond_step, cond_idx, mode, body):
    expr = str((cond_step or {}).get("condition") or (cond_step or {}).get("expr") or "").strip()
    if mode == "else":
        title = "else"
        fill = "#5a3030"
    elif mode == "elif":
        title = "elif  " + expr
        fill = "#4a4a24"
    else:
        title = "if  " + expr
        fill = "#1f4a38"
    header = _flow_banner(title, fill, cond_idx)
    return _flow_seq([header, body])


def _flow_select(step, index, yes_body, no_body):
    yes_lab = str(step.get("yes_text") or "예")
    no_lab = str(step.get("no_text") or "아니오")
    q = str(step.get("text") or step.get("name") or "선택")
    header = _flow_banner("SELECTBOX  " + _short(q, 64), "#3a3560", index, w=_FLOW_NODE_W)
    yes_col = _flow_seq([_flow_banner("예  ·  " + _short(yes_lab, 28), "#1f4a38", index), yes_body])
    no_col = _flow_seq([_flow_banner("아니오  ·  " + _short(no_lab, 28), "#5a3030", index), no_body])
    return _flow_seq([header, _flow_row([yes_col, no_col])])


def _flow_build(steps, start=0, end=None):
    """스텝 구간을 seq/row 트리로 만든다. SKIP·END_ROUTE 마커는 덩어리 닫힘으로만 쓴다."""
    if not isinstance(steps, list):
        steps = []
    if end is None:
        end = len(steps)
    items = []
    i = start
    while i < end:
        st = steps[i]
        t = _step_type(st)
        if t == "CONDITION":
            chain = _collect_condition_chain(steps, i, end)
            if not chain:
                i += 1
                continue
            branches = []
            for cond_i, mode, skip_i, b0, b1 in chain:
                body = _flow_build(steps, b0, b1)
                branches.append(_flow_branch(steps[cond_i], cond_i, mode, body))
            last = chain[-1]
            nxt = (last[2] + 1) if last[2] >= 0 else end
            has_alt = any(row[1] in ("elif", "else") for row in chain)
            if len(branches) > 1 and has_alt:
                items.append(_flow_row(branches))
            else:
                items.extend(branches)
            i = nxt
            continue
        if t == "SELECTBOX":
            span = _selectbox_span(steps, i, end)
            if span:
                yes_body = _flow_build(steps, span["a0"], span["a1"])
                no_body = _flow_build(steps, span["b0"], span["b1"])
                items.append(_flow_select(st, i, yes_body, no_body))
                i = span["end"] + 1
                continue
        if t in ("CONDITION_SKIP", "END_ROUTE_A", "END_ROUTE_B"):
            i += 1
            continue
        items.append(_flow_leaf(st, i))
        i += 1
    if len(items) == 1:
        return items[0]
    return _flow_seq(items)


def _flow_measure(box):
    """자식부터 w/h 를 채운다."""
    kind = box.get("kind")
    items = box.get("items") or []
    if kind == "seq":
        for ch in items:
            _flow_measure(ch)
        if not items:
            box["w"] = 80
            box["h"] = 8
            return
        box["w"] = max(ch.get("w") or _FLOW_NODE_W for ch in items)
        box["h"] = sum(ch.get("h") or 0 for ch in items) + _FLOW_GAP_Y * (len(items) - 1)
        return
    if kind == "row":
        for ch in items:
            _flow_measure(ch)
        if not items:
            box["w"] = _FLOW_NODE_W
            box["h"] = _FLOW_FORK * 2
            return
        box["w"] = sum(ch.get("w") or _FLOW_NODE_W for ch in items) + _FLOW_GAP_X * (len(items) - 1)
        box["h"] = max(ch.get("h") or 0 for ch in items) + _FLOW_FORK * 2
        return
    box.setdefault("w", _FLOW_NODE_W)
    box.setdefault("h", _FLOW_NODE_H)


def _flow_stretch(box):
    """seq 안에서 헤더·스텝 너비를 부모에 맞춘다. 병렬 row 는 각 열 너비를 유지."""
    kind = box.get("kind")
    items = box.get("items") or []
    if kind == "seq":
        w = box.get("w") or 0
        for ch in items:
            if ch.get("kind") in ("banner", "step", "seq"):
                if (ch.get("w") or 0) < w:
                    ch["w"] = w
            _flow_stretch(ch)
        return
    if kind == "row":
        for ch in items:
            _flow_stretch(ch)


def _flow_place(box, x, y):
    """좌상단 (x,y) 기준으로 좌표를 붙인다."""
    box["x"] = x
    box["y"] = y
    kind = box.get("kind")
    items = box.get("items") or []
    w = box.get("w") or 0
    if kind == "seq":
        cy = y
        for ch in items:
            ch_w = ch.get("w") or 0
            _flow_place(ch, x + max(0.0, (w - ch_w) * 0.5), cy)
            cy += (ch.get("h") or 0) + _FLOW_GAP_Y
        return
    if kind == "row":
        cx = x
        inner_y = y + _FLOW_FORK
        for ch in items:
            _flow_place(ch, cx, inner_y)
            cx += (ch.get("w") or 0) + _FLOW_GAP_X


def _flow_port_in(box):
    return box.get("x", 0) + (box.get("w") or 0) * 0.5, box.get("y", 0)


def _flow_port_out(box):
    return box.get("x", 0) + (box.get("w") or 0) * 0.5, box.get("y", 0) + (box.get("h") or 0)


def _flow_add_line(scene, x0, y0, x1, y1, color="#8a8680"):
    pen = QPen(QColor(color), 1.5)
    if abs(x0 - x1) < 3:
        scene.addLine(x0, y0, x1, y1, pen)
    else:
        mid = (y0 + y1) * 0.5
        scene.addLine(x0, y0, x0, mid, pen)
        scene.addLine(x0, mid, x1, mid, pen)
        scene.addLine(x1, mid, x1, y1, pen)


def _flow_add_h_arrow(scene, x0, y0, x1, y1, color="#8a8680"):
    """왼쪽 이벤트 → 중앙 헤더."""
    pen = QPen(QColor(color), 1.6)
    scene.addLine(x0, y0, x1 - 8, y1, pen)
    head = QPolygonF([
        QPointF(x1, y1),
        QPointF(x1 - 10, y1 - 5),
        QPointF(x1 - 10, y1 + 5),
    ])
    scene.addPolygon(head, QPen(Qt.PenStyle.NoPen), QBrush(QColor(color)))


class _FlowBoxItem(QGraphicsRectItem):
    """클릭 가능한 노드. 한 번 클릭=오른쪽 설정, CALL 더블클릭=그 이벤트로 이동."""

    def __init__(self, w, h, fill, text, payload, on_click, clickable=True, on_dbl=None):
        super().__init__(QRectF(0, 0, w, h))
        self.setBrush(QBrush(QColor(fill)))
        self._fill = QColor(fill)
        self._base_pen = QPen(QColor("#8a8678"), 1)
        self.setPen(self._base_pen)
        self._text = str(text or "")
        self._text_color = QColor("#f3efe4")
        self._font = QFont()
        self._font.setPointSize(9)
        self._payload = payload
        self._on_click = on_click if clickable else None
        self._on_dbl = on_dbl if clickable else None
        self._selected = False
        if self._on_click or self._on_dbl:
            self.setCursor(Qt.CursorShape.PointingHandCursor)
            self.setAcceptHoverEvents(True)

    def set_caption(self, text):
        self._text = str(text or "")
        self.update()

    def set_selected(self, on: bool):
        self._selected = bool(on)
        if self._selected:
            self.setPen(QPen(QColor("#e8d080"), 2.5))
        else:
            self.setPen(self._base_pen)
        self.update()

    def paint(self, painter, option, widget=None):
        if self._selected:
            painter.setBrush(QBrush(self._fill.lighter(125)))
        else:
            painter.setBrush(self.brush())
        painter.setPen(self.pen())
        painter.drawRect(self.rect())
        painter.setPen(self._text_color)
        painter.setFont(self._font)
        rect = self.rect().adjusted(8, 4, -8, -4)
        painter.drawText(
            rect,
            int(
                Qt.AlignmentFlag.AlignLeft
                | Qt.AlignmentFlag.AlignVCenter
                | Qt.TextFlag.TextWordWrap
            ),
            self._text,
        )

    def hoverEnterEvent(self, ev):
        if self._on_click and not self._selected:
            self.setPen(QPen(QColor("#d8c878"), 2))
        super().hoverEnterEvent(ev)

    def hoverLeaveEvent(self, ev):
        if self._selected:
            self.setPen(QPen(QColor("#e8d080"), 2.5))
        else:
            self.setPen(self._base_pen)
        super().hoverLeaveEvent(ev)

    def mousePressEvent(self, ev):
        if self._on_click and ev.button() == Qt.MouseButton.LeftButton:
            self._on_click(self._payload)
            ev.accept()
            return
        super().mousePressEvent(ev)

    def mouseDoubleClickEvent(self, ev):
        if self._on_dbl and ev.button() == Qt.MouseButton.LeftButton:
            self._on_dbl(self._payload)
            ev.accept()
            return
        super().mouseDoubleClickEvent(ev)


def _flow_paint(scene, box, eid, on_click, on_dbl=None, selected_index=object(), select_event=False):
    """트리를 씬에 그리고, seq/row 연결선을 붙인다."""
    kind = box.get("kind")
    items = box.get("items") or []
    if kind in ("seq", "row"):
        painted = []
        for ch in items:
            painted.extend(
                _flow_paint(
                    scene, ch, eid, on_click, on_dbl, selected_index, select_event
                )
            )
        if kind == "seq":
            for a, b in zip(items, items[1:]):
                x0, y0 = _flow_port_out(a)
                x1, y1 = _flow_port_in(b)
                _flow_add_line(scene, x0, y0, x1, y1)
        elif kind == "row" and items:
            cx = box.get("x", 0) + (box.get("w") or 0) * 0.5
            top = box.get("y", 0)
            bot = top + (box.get("h") or 0)
            for ch in items:
                x1, y1 = _flow_port_in(ch)
                _flow_add_line(scene, cx, top, x1, y1)
                x0, y0 = _flow_port_out(ch)
                _flow_add_line(scene, x0, y0, cx, bot)
        return painted
    payload = {
        "eid": eid,
        "index": box.get("index"),
        "jump": box.get("jump") or "",
        "is_event": bool(box.get("is_event")),
    }
    item = _FlowBoxItem(
        box.get("w") or _FLOW_NODE_W,
        box.get("h") or _FLOW_NODE_H,
        box.get("fill") or "#2f2f38",
        str(box.get("text") or ""),
        payload,
        on_click,
        clickable=bool(box.get("clickable")),
        on_dbl=on_dbl,
    )
    sel = False
    if payload.get("is_event"):
        sel = bool(select_event)
    elif isinstance(box.get("index"), int) and box.get("index") == selected_index:
        sel = True
    item.set_selected(sel)
    item.setPos(box.get("x") or 0, box.get("y") or 0)
    scene.addItem(item)
    return [item]


class EventFlowView(QGraphicsView):
    """손 드래그로 이동, Ctrl+휠 확대."""

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setScene(QGraphicsScene(self))
        self.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        self.setDragMode(QGraphicsView.DragMode.ScrollHandDrag)
        self.setBackgroundBrush(QBrush(QColor("#1c1c22")))
        self.setTransformationAnchor(QGraphicsView.ViewportAnchor.AnchorUnderMouse)

    def wheelEvent(self, ev):
        if ev.modifiers() & Qt.KeyboardModifier.ControlModifier:
            factor = 1.15 if ev.angleDelta().y() > 0 else 1 / 1.15
            self.scale(factor, factor)
            ev.accept()
            return
        super().wheelEvent(ev)


class EventFlowDialog(QDialog):
    """분기 그림 + 오른쪽 설정. 칸은 스튜디오 인스펙터와 같은 spec/위젯을 쓴다."""

    def __init__(self, studio: "StudioWindow"):
        super().__init__(studio)
        self.studio = studio
        self._eid = ""
        self._hist = []
        self._sel_index = None
        self._filling = False
        self._insp_fields = []
        self._box_items = []
        self.setWindowTitle("이벤트 시각화")
        self.resize(1280, 760)
        # 패널·라벨은 어두운 배경. 입력칸은 흰 칸+검은 글자(호스트 스타일이 자식까지 칠하지 않게 선택자로 제한).
        self.setStyleSheet(
            "QDialog { background: #1c1c22; color: #f3efe4; }"
            "QLabel { color: #f3efe4; background: transparent; }"
            "QPushButton { background: #2f2f3a; color: #f3efe4; border: 1px solid #6a665c;"
            " padding: 4px 12px; }"
            "QPushButton:hover { background: #3c3c4a; }"
            "QPushButton:disabled { color: #6a665c; }"
            "#flowInsp, #flowInspHost, #flowInspScroll { background: #1c1c22; color: #f3efe4; }"
            "#flowInspScroll { border: none; }"
            "QLineEdit, QPlainTextEdit, QComboBox, QComboBox QLineEdit,"
            " QComboBox QAbstractItemView {"
            " background: #ffffff; color: #111111; border: 1px solid #8a8678; }"
            "QPlainTextEdit { background: #ffffff; color: #111111; }"
            "QSplitter::handle { background: #3a3a44; }"
        )
        lay = QVBoxLayout(self)
        lay.setContentsMargins(8, 8, 8, 8)
        bar = QHBoxLayout()
        self._back_btn = QPushButton("← 이전 이벤트")
        self._back_btn.setEnabled(False)
        self._back_btn.setShortcut(QKeySequence("Backspace"))
        self._back_btn.clicked.connect(self.go_back)
        self._title = QLabel("—")
        self._title.setStyleSheet("font-weight:bold; font-size:14px; color:#efeae0;")
        hint = QLabel(
            "노드 클릭=오른쪽에서 수정. CALL 더블클릭 또는 「열기」=그 이벤트로 이동. "
            "왼쪽 RESULT 원본은 누르면 이동합니다. Ctrl+휠 확대."
        )
        hint.setStyleSheet("color:#a8a49a; font-size:11px;")
        hint.setWordWrap(True)
        bar.addWidget(self._back_btn)
        bar.addWidget(self._title, 1)
        lay.addLayout(bar)
        lay.addWidget(hint)

        split = QSplitter(Qt.Orientation.Horizontal)
        self.view = EventFlowView(self)
        split.addWidget(self.view)

        right = QWidget()
        right.setObjectName("flowInsp")
        rl = QVBoxLayout(right)
        rl.setContentsMargins(8, 0, 0, 0)
        self._insp_kind = QLabel("이벤트")
        self._insp_kind.setStyleSheet("font-weight:bold; font-size:13px; color:#f3efe4;")
        self._insp_summary = QLabel("가운데 제목을 누르면 이벤트 설정, 스텝을 누르면 그 칸이 열립니다.")
        self._insp_summary.setWordWrap(True)
        self._insp_summary.setStyleSheet("color:#c8c4b8; font-size:11px;")
        rl.addWidget(self._insp_kind)
        rl.addWidget(self._insp_summary)
        self._open_btn = QPushButton("호출한 이벤트 열기")
        self._open_btn.setVisible(False)
        self._open_btn.clicked.connect(self._open_call_target)
        rl.addWidget(self._open_btn)
        scroll = QScrollArea()
        scroll.setObjectName("flowInspScroll")
        scroll.setWidgetResizable(True)
        scroll.viewport().setAutoFillBackground(True)
        scroll.viewport().setStyleSheet("background:#1c1c22;")
        self._insp_host = QWidget()
        self._insp_host.setObjectName("flowInspHost")
        self._insp_host.setAutoFillBackground(True)
        self._insp_form = QFormLayout(self._insp_host)
        self._insp_form.setContentsMargins(0, 0, 4, 0)
        self._insp_form.setLabelAlignment(
            Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter
        )
        scroll.setWidget(self._insp_host)
        rl.addWidget(scroll, 1)
        self._insp_json = QPlainTextEdit()
        self._insp_json.setFont(studio._mono())
        self._insp_json.setMaximumHeight(140)
        self._insp_json.setPlaceholderText("원본 JSON")
        self._insp_json.setStyleSheet(
            "background:#ffffff; color:#111111; border:1px solid #8a8678;"
        )
        rl.addWidget(QLabel("원본 JSON"))
        rl.addWidget(self._insp_json)
        json_btn = QPushButton("JSON 적용")
        json_btn.clicked.connect(self._apply_insp_json)
        rl.addWidget(json_btn)
        split.addWidget(right)
        split.setStretchFactor(0, 5)
        split.setStretchFactor(1, 2)
        split.setSizes([860, 380])
        lay.addWidget(split, 1)

    def show_event(self, eid, *, push=False):
        eid = str(eid or "").strip()
        if not eid:
            return
        if push and self._eid and self._eid != eid:
            self._hist.append(self._eid)
        elif not push:
            self._hist = []
        self._eid = eid
        self._sel_index = None
        self._back_btn.setEnabled(bool(self._hist))
        self._rebuild()

    def go_back(self):
        if not self._hist:
            return
        prev = self._hist.pop()
        self._eid = prev
        self._sel_index = None
        self._back_btn.setEnabled(bool(self._hist))
        self._rebuild()
        self.studio._select_by_event_id(prev)

    def refresh(self):
        if self._eid:
            self._rebuild(keep_view=True)

    def _current_ev(self):
        _sec, eid, ev = self.studio._find_event(self._eid)
        return eid, ev

    def _current_step(self):
        _eid, ev = self._current_ev()
        if not isinstance(ev, dict):
            return None
        steps = ev.get("steps") if isinstance(ev.get("steps"), list) else []
        idx = self._sel_index
        if isinstance(idx, int) and 0 <= idx < len(steps) and isinstance(steps[idx], dict):
            return steps[idx]
        return None

    def _on_node(self, payload):
        jump = str((payload or {}).get("jump") or "").strip()
        idx = (payload or {}).get("index")
        if jump and not isinstance(idx, int) and not (payload or {}).get("is_event"):
            self.studio._select_by_event_id(jump)
            self.show_event(jump, push=True)
            return
        if (payload or {}).get("is_event") or not isinstance(idx, int):
            self._sel_index = None
            self.studio._select_by_event_id(self._eid)
            self._highlight()
            self._fill_insp()
            return
        self._sel_index = idx
        self.studio._select_event_step(self._eid, idx)
        self._highlight()
        self._fill_insp()

    def _on_node_dbl(self, payload):
        jump = str((payload or {}).get("jump") or "").strip()
        if not jump:
            return
        self.studio._select_by_event_id(jump)
        self.show_event(jump, push=True)

    def _open_call_target(self):
        step = self._current_step()
        target = ""
        if isinstance(step, dict) and _step_type(step) == "CALL_EVENT":
            target = str(step.get("target") or "").strip()
        if not target:
            return
        self.studio._select_by_event_id(target)
        self.show_event(target, push=True)

    def _insp_clear(self):
        while self._insp_form.rowCount():
            self._insp_form.removeRow(0)
        self._insp_fields = []

    def _add_insp_row(self, key, label, wkind, raw):
        w = self.studio._make_node_widget(wkind, raw, changed=self._apply_insp)
        w.setStyleSheet(
            "QLineEdit, QPlainTextEdit, QComboBox, QComboBox QLineEdit {"
            " background:#ffffff; color:#111111; border:1px solid #8a8678; }"
        )
        lab = QLabel(str(label))
        lab.setWordWrap(True)
        lab.setStyleSheet("color:#f3efe4; background:transparent;")
        self._insp_form.addRow(lab, w)
        self._insp_fields.append((key, wkind, w))

    def _fill_insp(self):
        self._filling = True
        self._insp_clear()
        eid, ev = self._current_ev()
        if not isinstance(ev, dict):
            self._insp_kind.setText("없음")
            self._insp_summary.setText("")
            self._open_btn.setVisible(False)
            self._insp_json.setPlainText("")
            self._filling = False
            return
        step = self._current_step()
        if step is None:
            self._insp_kind.setText("이벤트")
            self._insp_summary.setText("이 이벤트의 제목·맵·result. 칸을 고치면 바로 반영됩니다.")
            self._open_btn.setVisible(False)
            self._add_insp_row("title", "제목", "line", ev.get("title") or "")
            self._add_insp_row("map_id", "map_id", "map", ev.get("map_id") or "")
            self._add_insp_row("trigger", "trigger", "line", ev.get("trigger") or "")
            self._add_insp_row("result", "result", "json", ev.get("result") if isinstance(ev.get("result"), dict) else {})
            slim = {
                "title": ev.get("title") or "",
                "map_id": ev.get("map_id") or "",
                "trigger": ev.get("trigger") or "",
                "result": ev.get("result") if isinstance(ev.get("result"), dict) else {},
            }
            self._insp_json.setPlainText(_pretty_json(slim))
        else:
            kind = _script_kind(step)
            idx = self._sel_index
            self._insp_kind.setText(f"스텝 {idx:02d}  ·  {kind}")
            self._insp_summary.setText("칸을 고치면 바로 반영됩니다. 스튜디오 트리와 같은 값입니다.")
            is_call = kind == "CALL_EVENT"
            self._open_btn.setVisible(is_call and bool(str(step.get("target") or "").strip()))
            specs = _script_form_spec(step)
            if not specs:
                empty = QLabel("이 스텝 종류는 추가 칸이 없습니다. JSON 으로 고치세요.")
                empty.setStyleSheet("color:#f3efe4; background:transparent;")
                empty.setWordWrap(True)
                self._insp_form.addRow(empty)
            for key, label, wkind in specs:
                self._add_insp_row(key, label, wkind, _dot_get(step, key))
            self._insp_json.setPlainText(_pretty_json(step))
        self._filling = False

    def _apply_insp(self, *_args):
        if self._filling:
            return
        eid, ev = self._current_ev()
        if not isinstance(ev, dict):
            return
        step = self._current_step()
        if step is None:
            before_title = str(ev.get("title") or "")
            for key, wkind, w in self._insp_fields:
                val = self.studio._read_widget(wkind, w)
                if val is _JSON_SKIP:
                    continue
                if key == "result":
                    if isinstance(val, dict):
                        ev["result"] = val
                    continue
                if val in ("", None):
                    ev.pop(key, None)
                else:
                    ev[key] = val
            self.studio._mark_dirty()
            title = str(ev.get("title") or "")
            self._title.setText(f"{eid}    {title}" if title else eid)
            if title != before_title:
                self.studio._select_by_event_id(eid)
            self._refresh_captions(event_only=True)
            return
        sig_before = (_cond_chain_mode(step) if _step_type(step) == "CONDITION" else "", _step_type(step))
        for key, wkind, w in self._insp_fields:
            val = self.studio._read_widget(wkind, w)
            if val is _JSON_SKIP:
                continue
            _dot_set(step, key, val)
        self.studio._mark_dirty()
        idx = self._sel_index
        if isinstance(idx, int):
            self.studio._select_event_step(eid, idx)
        self._open_btn.setVisible(
            _step_type(step) == "CALL_EVENT" and bool(str(step.get("target") or "").strip())
        )
        self._filling = True
        self._insp_json.setPlainText(_pretty_json(step))
        self._filling = False
        sig_after = (_cond_chain_mode(step) if _step_type(step) == "CONDITION" else "", _step_type(step))
        if sig_before != sig_after:
            self._rebuild(keep_view=True)
        else:
            self._refresh_captions()

    def _apply_insp_json(self):
        if self._filling:
            return
        eid, ev = self._current_ev()
        if not isinstance(ev, dict):
            return
        try:
            data = json.loads(self._insp_json.toPlainText() or "{}")
        except Exception as e:
            QMessageBox.warning(self, "JSON", str(e))
            return
        step = self._current_step()
        if step is None:
            if not isinstance(data, dict):
                QMessageBox.warning(self, "JSON", "이벤트 설정은 객체여야 합니다.")
                return
            if "title" in data:
                ev["title"] = data.get("title") or ""
            if "map_id" in data:
                ev["map_id"] = data.get("map_id") or ""
            if "trigger" in data:
                trig = data.get("trigger") or ""
                if trig:
                    ev["trigger"] = trig
                else:
                    ev.pop("trigger", None)
            if "result" in data and isinstance(data.get("result"), dict):
                ev["result"] = data["result"]
            self.studio._mark_dirty()
            self._fill_insp()
            self._rebuild(keep_view=True)
            return
        if not isinstance(data, dict):
            QMessageBox.warning(self, "JSON", "스텝은 객체여야 합니다.")
            return
        step.clear()
        step.update(data)
        self.studio._mark_dirty()
        self._fill_insp()
        self._rebuild(keep_view=True)

    def _highlight(self):
        for item in self._box_items:
            payload = getattr(item, "_payload", {}) or {}
            if payload.get("is_event"):
                item.set_selected(self._sel_index is None)
            elif isinstance(payload.get("index"), int):
                item.set_selected(payload.get("index") == self._sel_index)
            else:
                item.set_selected(False)

    def _refresh_captions(self, event_only=False):
        eid, ev = self._current_ev()
        if not isinstance(ev, dict):
            return
        title = str(ev.get("title") or "")
        steps = ev.get("steps") if isinstance(ev.get("steps"), list) else []
        for item in self._box_items:
            payload = getattr(item, "_payload", {}) or {}
            if payload.get("is_event"):
                item.set_caption(f"{eid}\n{title}" if title else eid)
                continue
            if event_only:
                continue
            idx = payload.get("index")
            if not isinstance(idx, int) or not (0 <= idx < len(steps)):
                continue
            st = steps[idx]
            t = _step_type(st)
            text = str(item._text or "")
            if t == "CONDITION" and text.startswith(("if", "elif", "else")):
                mode = _cond_chain_mode(st)
                expr = str(st.get("condition") or st.get("expr") or "").strip()
                if mode == "else":
                    item.set_caption("else")
                elif mode == "elif":
                    item.set_caption("elif  " + expr)
                else:
                    item.set_caption("if  " + expr)
            elif t == "SELECTBOX" and text.startswith("SELECTBOX"):
                q = str(st.get("text") or st.get("name") or "선택")
                item.set_caption("SELECTBOX  " + _short(q, 64))
            elif t == "SELECTBOX" and text.startswith("예"):
                item.set_caption("예  ·  " + _short(str(st.get("yes_text") or "예"), 28))
            elif t == "SELECTBOX" and text.startswith("아니오"):
                item.set_caption("아니오  ·  " + _short(str(st.get("no_text") or "아니오"), 28))
            else:
                item.set_caption(_flow_step_caption(st, idx))

    def _rebuild(self, keep_view=False):
        tr = self.view.transform()
        hx_bar = self.view.horizontalScrollBar().value()
        vy_bar = self.view.verticalScrollBar().value()
        scene = self.view.scene()
        scene.clear()
        self._box_items = []
        sec, eid, ev = self.studio._find_event(self._eid)
        if not isinstance(ev, dict):
            self._title.setText(f"{self._eid}  (없음)")
            self._fill_insp()
            return
        title = str(ev.get("title") or "")
        self._title.setText(f"{eid}    {title}" if title else eid)
        self.setWindowTitle(f"시각화  ·  {eid}")

        preds = _events_setting_condition_keys(self.studio.events, ev, eid)
        steps = ev.get("steps") if isinstance(ev.get("steps"), list) else []
        if isinstance(self._sel_index, int) and not (0 <= self._sel_index < len(steps)):
            self._sel_index = None
        flow = _flow_build(steps)
        _flow_measure(flow)
        _flow_stretch(flow)

        pred_header = {
            "kind": "banner",
            "w": _FLOW_PRED_W,
            "h": 36,
            "text": "조건값을 쓰는 RESULT",
            "fill": "#1a1a22",
            "index": None,
            "jump": "",
            "clickable": False,
        }
        pred_boxes = [pred_header]
        if not preds:
            pred_boxes.append({
                "kind": "banner",
                "w": _FLOW_PRED_W,
                "h": 40,
                "text": "없음",
                "fill": "#2a2a30",
                "index": None,
                "jump": "",
                "clickable": False,
            })
        for _sec, peid, pev, hits in preds:
            bits = []
            seen = set()
            for k, v in hits:
                mark = f"{k}={v}"
                if mark in seen:
                    continue
                seen.add(mark)
                bits.append(mark)
                if len(bits) >= 2:
                    break
            pt = str(pev.get("title") or "")
            line = peid if not pt else f"{peid}\n{_short(pt, 28)}"
            if bits:
                line += "\n" + _short(", ".join(bits), 36)
            pred_boxes.append({
                "kind": "step",
                "w": _FLOW_PRED_W,
                "h": 64 if pt or bits else _FLOW_NODE_H,
                "text": line,
                "fill": "#243444",
                "index": None,
                "jump": peid,
                "clickable": True,
            })
        pred_col = _flow_seq(pred_boxes)
        _flow_measure(pred_col)

        ev_header = {
            "kind": "banner",
            "w": max(280.0, flow.get("w") or _FLOW_NODE_W),
            "h": 56,
            "text": (f"{eid}\n{title}" if title else eid),
            "fill": "#2a4060",
            "index": None,
            "jump": "",
            "clickable": True,
            "is_event": True,
        }
        center = _flow_seq([ev_header, flow])
        _flow_measure(center)
        _flow_stretch(center)

        left_w = (pred_col.get("w") or _FLOW_PRED_W) + _FLOW_ARROW_GUTTER
        margin = 24.0
        _flow_place(pred_col, margin, margin)
        _flow_place(center, margin + left_w, margin)

        paint_kw = dict(
            on_dbl=self._on_node_dbl,
            selected_index=self._sel_index,
            select_event=self._sel_index is None,
        )
        self._box_items.extend(_flow_paint(scene, pred_col, eid, self._on_node, **paint_kw))
        self._box_items.extend(_flow_paint(scene, center, eid, self._on_node, **paint_kw))

        hx = ev_header.get("x", 0)
        hy = ev_header.get("y", 0) + (ev_header.get("h") or 0) * 0.5
        for pbox in pred_boxes[1:]:
            if not pbox.get("jump"):
                continue
            x0 = (pbox.get("x") or 0) + (pbox.get("w") or 0)
            y0 = (pbox.get("y") or 0) + (pbox.get("h") or 0) * 0.5
            _flow_add_h_arrow(scene, x0, y0, hx - 2, hy, "#6a8aaa")

        scene.setSceneRect(scene.itemsBoundingRect().adjusted(-20, -20, 40, 40))
        if keep_view:
            self.view.setTransform(tr)
            self.view.horizontalScrollBar().setValue(hx_bar)
            self.view.verticalScrollBar().setValue(vy_bar)
        else:
            self.view.resetTransform()
        self._fill_insp()


class StudioWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("여름이 이벤트 스튜디오")
        self.resize(1280, 800)
        self.events = {k: {} for k in EVENT_SECTIONS}
        self.meta = _empty_studio_config()
        self.world_data = {}
        self.dirty_events = False
        self.dirty_meta = False
        self.dirty_world = False
        self.dirty_defs = False
        self._view = "progress"
        self._sel = None
        self._picked_box = None
        self._filling = False
        self._box_fields = {}
        self._flow_dlg = None
        self._build_ui()
        self.reload()

    def _build_ui(self):
        tb = QToolBar()
        tb.setMovable(False)
        self.addToolBar(tb)
        act_save = QAction("저장", self)
        act_save.setShortcut(QKeySequence.StandardKey.Save)
        act_save.triggered.connect(self.save_all)
        act_reload = QAction("다시 읽기", self)
        act_reload.triggered.connect(self.reload)
        act_val = QAction("검증", self)
        act_val.triggered.connect(self.run_validate)
        act_jump = QAction("Pygame 재생 · F5", self)
        act_jump.setToolTip("원본 Pygame에서 선택한 이벤트를 재생합니다. 본편 세이브는 유지됩니다.")
        act_jump.setShortcut(QKeySequence("F5"))
        act_jump.triggered.connect(self.jump_to_game)
        act_godot = QAction("Godot 장면 검수 · ⇧F5", self)
        act_godot.setToolTip("선택한 장면만 재생합니다. 맵·시작 위치·테스트 진행 조건을 바꿔 볼 수 있습니다.")
        act_godot.setShortcut(QKeySequence("Shift+F5"))
        act_godot.triggered.connect(self.jump_to_godot)
        act_ed = QAction("맵 에디터", self)
        act_ed.setShortcut(QKeySequence("F6"))
        act_ed.triggered.connect(self.open_map_editor)
        act_flow = QAction("시각화", self)
        act_flow.setShortcut(QKeySequence("F7"))
        act_flow.setToolTip("선택한 이벤트의 조건 분기를 노드로 봅니다.")
        act_flow.triggered.connect(self.open_event_flow)
        tb.addAction(act_save)
        tb.addAction(act_reload)
        tb.addAction(act_val)
        tb.addAction(act_jump)
        tb.addAction(act_godot)
        act_ed.setText("Editor에서 위치 보기 · F6")
        act_ed.setToolTip("선택한 장면에 연결된 NPC나 이벤트 박스를 맵 에디터에서 엽니다.")
        tb.addAction(act_ed)
        tb.addAction(act_flow)
        act_read = QAction("에피소드 읽기", self)
        act_read.setToolTip("여러 장면의 대사를 이야기 순서로 보고 바로 고칩니다.")
        act_read.triggered.connect(self.open_episode_reading)
        tb.addAction(act_read)
        act_help = QAction("사용 도움말 · F1", self)
        act_help.setShortcut(QKeySequence("F1"))
        act_help.triggered.connect(self.show_workflow_help)
        tb.addAction(act_help)

        split = QSplitter(Qt.Orientation.Horizontal)
        self.setCentralWidget(split)

        left = QWidget()
        ll = QVBoxLayout(left)
        ll.setContentsMargins(4, 4, 4, 4)
        self.view_combo = QComboBox()
        self.view_combo.addItem("단계 (progress 변수)", "progress")
        self.view_combo.addItem("객체 (같은 존·말걸기)", "object")
        self.view_combo.addItem("이벤트 전체", "event")
        self.view_combo.currentIndexChanged.connect(self._on_view_changed)
        ll.addWidget(self.view_combo)
        legend = QLabel(
            "① 왼쪽 목록이나 지도에서 이벤트를 고르세요. "
            "② 오른쪽에서 대사·동작을 편집하세요. "
            "③ ‘Godot 장면 검수’로 해당 장면만 확인하세요."
        )
        legend.setWordWrap(True)
        legend.setStyleSheet("color:#c8c4b8; font-size:11px;")
        ll.addWidget(legend)
        filt = QHBoxLayout()
        filt.addWidget(QLabel("맵"))
        self.map_filter = QComboBox()
        self.map_filter.currentIndexChanged.connect(self._on_map_filter)
        filt.addWidget(self.map_filter, 1)
        ll.addLayout(filt)
        self.search = QLineEdit()
        self.search.setPlaceholderText("id · 제목 검색")
        self.search.textChanged.connect(lambda _t: self._rebuild_tree())
        ll.addWidget(self.search)
        self.tree = QTreeWidget()
        self.tree.setHeaderHidden(True)
        self.tree.setSelectionMode(QAbstractItemView.SelectionMode.SingleSelection)
        self.tree.itemSelectionChanged.connect(self._on_sel)
        ll.addWidget(self.tree, 1)
        row = QHBoxLayout()
        for text, slot, tip in (
            ("+이벤트", self.add_event, "선택한 섹션에 events.json 이벤트를 넣습니다."),
            ("+스텝", self._add_native, "선택한 이벤트 스텝 목록에 엔진 스텝을 넣습니다."),
            ("시각화", self.open_event_flow, "조건·선택·호출 흐름을 노드 창으로 봅니다."),
        ):
            b = QPushButton(text)
            b.setToolTip(tip)
            b.clicked.connect(slot)
            row.addWidget(b)
        ll.addLayout(row)
        split.addWidget(left)

        self.map_view = MapPreview()
        self.map_view.posPicked.connect(self._on_map_pos)
        self.map_view.boxPicked.connect(self._on_map_box)
        split.addWidget(self.map_view)

        right = QWidget()
        rl = QVBoxLayout(right)
        rl.setContentsMargins(4, 4, 4, 4)
        kind_row = QHBoxLayout()
        self.kind_lab = QLabel("—")
        self.kind_lab.setStyleSheet("font-weight:bold;")
        self._flow_btn = QPushButton("시각화")
        self._flow_btn.setToolTip("조건 분기·호출을 노드 창으로 봅니다. (F7)")
        self._flow_btn.clicked.connect(self.open_event_flow)
        kind_row.addWidget(self.kind_lab, 1)
        kind_row.addWidget(self._flow_btn)
        rl.addLayout(kind_row)
        self._summary = QLabel("")
        self._summary.setWordWrap(True)
        self._summary.setStyleSheet("color:#d8d2c2; background:#2a2a32; padding:8px;")
        rl.addWidget(self._summary)
        self.form_host = QWidget()
        self.form = QFormLayout(self.form_host)
        self.form.setContentsMargins(0, 0, 0, 0)
        rl.addWidget(self.form_host)
        self._f_section = QComboBox()
        self._f_section.addItems(list(EVENT_SECTIONS))
        self._f_id = QLineEdit()
        self._f_title = QLineEdit()
        self._f_map = QComboBox()
        self._f_map.setEditable(True)
        self._f_map.setInsertPolicy(QComboBox.InsertPolicy.NoInsert)
        self._f_trigger = QComboBox()
        self._f_trigger.setEditable(True)
        self._f_trigger.setInsertPolicy(QComboBox.InsertPolicy.NoInsert)
        self._f_trigger.addItems(["", "manual", "auto", "hotkey"])
        self._f_trigger.setToolTip("auto: 조건이 맞으면 자동 시작. 이벤트 박스·NPC에서 호출할 장면은 manual 또는 비워 둡니다.")
        self._f_map.setToolTip("이 이벤트가 속한 기본 맵입니다. 장면 검수에서만 다른 맵을 지정할 수도 있습니다.")
        self._f_result = QPlainTextEdit()
        self._f_result.setMaximumHeight(90)
        self._f_result.setFont(self._mono())
        self._f_prog_value = QLineEdit()
        self._f_prog_value.setReadOnly(True)
        self._f_note = QPlainTextEdit()
        self._f_note.setMaximumHeight(80)
        self._f_script = QPlainTextEdit()
        self._f_script.setFont(self._mono())
        self._f_script.setLineWrapMode(QPlainTextEdit.LineWrapMode.WidgetWidth)
        self._lab_script = QLabel("스텝 JSON")
        for w, lab in (
            (self._f_section, "섹션"),
            (self._f_id, "id"),
            (self._f_title, "제목"),
            (self._f_map, "map_id"),
            (self._f_trigger, "trigger"),
            (self._f_result, "result (JSON)"),
            (self._f_prog_value, "세이브 값"),
            (self._f_note, "스튜디오 메모"),
        ):
            self.form.addRow(lab, w)
        self.form.addRow(self._lab_script, self._f_script)
        self._event_fields = (
            self._f_section,
            self._f_id,
            self._f_title,
            self._f_map,
            self._f_trigger,
            self._f_result,
        )
        self._f_id.editingFinished.connect(self._apply_fields)
        self._f_title.editingFinished.connect(self._apply_fields)
        self._f_section.currentTextChanged.connect(self._apply_fields)
        self._f_map.currentTextChanged.connect(self._apply_fields)
        self._f_trigger.currentTextChanged.connect(self._apply_fields)
        self._f_result.textChanged.connect(self._apply_fields)
        self._f_note.textChanged.connect(self._apply_fields)

        self._node_scroll = QScrollArea()
        self._node_scroll.setWidgetResizable(True)
        self._node_scroll.setMinimumHeight(160)
        self._node_host = QWidget()
        self._node_form = QFormLayout(self._node_host)
        self._node_form.setContentsMargins(0, 0, 4, 0)
        self._node_scroll.setWidget(self._node_host)
        self._node_fields = []
        rl.addWidget(self._node_scroll, 1)

        self._apply_json_btn = QPushButton("JSON 적용")
        self._apply_json_btn.setToolTip("JSON을 직접 고쳤다면 이 버튼을 먼저 눌러야 수정이 반영됩니다. 평소에는 위 입력칸을 사용하세요.")
        self._apply_json_btn.clicked.connect(self._apply_json)
        rl.addWidget(self._apply_json_btn)
        srow = QHBoxLayout()
        for text, factory in (
            ("+SAY", lambda: {"type": "SAY", "text": ""}),
            ("+CONDITION", lambda: {"type": "CONDITION", "condition": ""}),
            (
                "+SELECTBOX",
                lambda: {
                    "type": "SELECTBOX",
                    "text": "",
                    "name": "",
                    "yes_text": "예",
                    "no_text": "아니오",
                },
            ),
            ("+CALL", lambda: {"type": "CALL_EVENT", "target": ""}),
            ("+RESULT", lambda: {"type": "RESULT"}),
        ):
            b = QPushButton(text)
            b.clicked.connect(lambda _=False, fn=factory: self.add_script_node(fn()))
            srow.addWidget(b)
        rl.addLayout(srow)
        srow2 = QHBoxLayout()
        self._native = QComboBox()
        self._native.addItems(EVENT_STEP_TYPES)
        bnat = QPushButton("+스텝")
        bnat.clicked.connect(self._add_native)
        bup = QPushButton("위로")
        bdn = QPushButton("아래로")
        bdel = QPushButton("삭제")
        bup.clicked.connect(lambda: self._move_sel(-1))
        bdn.clicked.connect(lambda: self._move_sel(1))
        bdel.clicked.connect(self._delete_sel)
        srow2.addWidget(self._native, 1)
        srow2.addWidget(bnat)
        srow2.addWidget(bup)
        srow2.addWidget(bdn)
        srow2.addWidget(bdel)
        rl.addLayout(srow2)
        rl.addWidget(QLabel("검증"))
        self.issues = QListWidget()
        self.issues.setMaximumHeight(140)
        self.issues.setToolTip("문제를 두 번 클릭하면 관련 이벤트로 이동합니다.")
        self.issues.itemDoubleClicked.connect(self._focus_validation_issue)
        rl.addWidget(self.issues)
        split.addWidget(right)
        split.setStretchFactor(0, 3)
        split.setStretchFactor(1, 4)
        split.setStretchFactor(2, 3)
        self.statusBar().showMessage(
            "선택한 장면만 검수: Shift+F5 (Godot) · F5 (원본 Pygame) · F1 (사용 도움말)"
        )

    def _mono(self):
        from PySide6.QtGui import QFont

        f = QFont("Consolas")
        f.setPointSize(10)
        return f

    def _mark_dirty(self, which="events"):
        if which in ("events", "both"):
            self.dirty_events = True
        if which in ("meta", "both"):
            self.dirty_meta = True
        if which in ("world", "both"):
            self.dirty_world = True
        if which in ("defs", "both"):
            self.dirty_defs = True
        self.setWindowTitle("여름이 이벤트 스튜디오  *")

    def _clear_dirty(self):
        self.dirty_events = False
        self.dirty_meta = False
        self.dirty_world = False
        self.dirty_defs = False
        self.setWindowTitle("여름이 이벤트 스튜디오")

    @property
    def dirty(self) -> bool:
        return bool(self.dirty_events or self.dirty_meta or self.dirty_world or self.dirty_defs)

    def _on_view_changed(self):
        self._view = str(self.view_combo.currentData() or "progress")
        kind, obj, _sec = self._current()
        keep = None
        if kind == "event" and isinstance(obj, dict):
            items = self.tree.selectedItems()
            if items:
                keep = str(items[0].data(0, R_INDEX) or "")
        self._rebuild_tree(keep_id=keep, reset_expand=True)

    def reload(self):
        if (self.dirty_events or self.dirty_meta or self.dirty_world or self.dirty_defs) and self._confirm(
            "다시 읽으면 이 창에서 저장하지 않은 수정이 사라집니다. 그래도 다시 읽을까요?"
        ) is False:
            return
        try:
            from entity_defs import reload_entity_defs

            reload_entity_defs()
        except Exception:
            pass
        self.world_data = _read_world_data()
        self.map_view.set_world(self.world_data)
        self.events = _load_events()
        self.meta = _merge_discovered_progress(_load_studio_config(), self.events)
        self._file_revisions = take_revisions(ROOT, SHARED_FILES)
        self._clear_dirty()
        self._filling = True
        self.map_filter.blockSignals(True)
        keep_map = str(self.map_filter.currentData() or self.map_filter.currentText() or "")
        self.map_filter.clear()
        self.map_filter.addItem("전체", "")
        for mid in sorted(str(k) for k in self.world_data.keys()):
            self.map_filter.addItem(mid, mid)
        idx = self.map_filter.findData(keep_map)
        if idx >= 0:
            self.map_filter.setCurrentIndex(idx)
        self.map_filter.blockSignals(False)
        self._f_map.blockSignals(True)
        self._f_map.clear()
        self._f_map.addItems(["", "ALL", "__GLOBAL__"] + sorted(str(k) for k in self.world_data.keys()))
        self._f_map.blockSignals(False)
        self._filling = False
        self._rebuild_tree(reset_expand=True)
        self.run_validate(silent=True)
        if self._flow_dlg is not None and self._flow_dlg.isVisible():
            self._flow_dlg.refresh()
        self.statusBar().showMessage("events.json · studio_config.json 을 읽었습니다.")

    def _on_map_filter(self):
        mid = str(self.map_filter.currentData() or "")
        if mid:
            self.map_view.set_view(mid, None, "")
        self._rebuild_tree()

    def _tree_key(self, item):
        return (
            item.data(0, R_KIND),
            item.data(0, R_CH),
            item.data(0, R_INDEX),
            item.data(0, R_STAGE),
            item.data(0, R_BOX),
            item.text(0),
        )

    def _snapshot_tree(self):
        expanded = set()
        selected = None

        def walk(item):
            if item.isExpanded():
                expanded.add(self._tree_key(item))
            for i in range(item.childCount()):
                walk(item.child(i))

        for i in range(self.tree.topLevelItemCount()):
            walk(self.tree.topLevelItem(i))
        items = self.tree.selectedItems()
        if items:
            selected = self._tree_key(items[0])
        return expanded, selected

    def _restore_expanded(self, expanded):
        def walk(item):
            if self._tree_key(item) in expanded:
                item.setExpanded(True)
            for i in range(item.childCount()):
                walk(item.child(i))

        for i in range(self.tree.topLevelItemCount()):
            walk(self.tree.topLevelItem(i))

    def _all_event_ids(self) -> set:
        ids = set()
        for sec in EVENT_SECTIONS:
            ids.update(str(k) for k in (self.events.get(sec) or {}))
        return ids

    def _event_on_map(self, eid, ev, map_id) -> bool:
        mid = str(map_id or "").strip()
        if not mid:
            return True
        emap = str((ev or {}).get("map_id") or "").strip()
        if emap == mid:
            return True
        m = self.world_data.get(mid) or {}
        for z in m.get("event_zones") or []:
            if isinstance(z, dict) and str(z.get("event_id") or "") == str(eid):
                return True
        for key in ("objects", "npcs"):
            for ent in m.get(key) or []:
                if _entity_event_id(ent) == str(eid):
                    return True
        return False

    def _event_search_ok(self, eid, ev) -> bool:
        q = str(self.search.text() or "").strip().lower()
        if not q:
            return True
        title = str((ev or {}).get("title") or "")
        return q in str(eid).lower() or q in title.lower()

    def _filtered_events(self, *, local_map_only=True):
        map_f = str(self.map_filter.currentData() or "")
        out = []
        for sec, eid, ev in _iter_catalog_events(self.events):
            if local_map_only and map_f and sec == "LOCAL" and not self._event_on_map(eid, ev, map_f):
                continue
            if not self._event_search_ok(eid, ev):
                continue
            out.append((sec, eid, ev))
        return out

    def _add_event_item(self, parent, sec, eid, ev, extra=""):
        title = str((ev or {}).get("title") or "")
        lab = str(eid)
        if title:
            lab += f"    {title}"
        if extra:
            lab += f"    {extra}"
        ev_item = QTreeWidgetItem([lab])
        ev_item.setData(0, R_KIND, "event")
        ev_item.setData(0, R_OBJ, id(ev))
        ev_item.setData(0, R_CH, sec)
        ev_item.setData(0, R_INDEX, str(eid))
        parent.addChild(ev_item)
        steps = ev.get("steps") if isinstance(ev, dict) else None
        if not isinstance(steps, list):
            if isinstance(ev, dict):
                ev["steps"] = []
                steps = ev["steps"]
            else:
                steps = []
        for i, step in enumerate(steps):
            if not isinstance(step, dict):
                continue
            st = QTreeWidgetItem([f"{i:02d}  {_script_label(step)}"])
            st.setData(0, R_KIND, "script")
            st.setData(0, R_OBJ, id(step))
            st.setData(0, R_CH, sec)
            st.setData(0, R_LIST, id(steps))
            st.setData(0, R_INDEX, i)
            ev_item.addChild(st)
        return ev_item

    def _rebuild_tree(self, keep_id=None, keep_obj=None, keep_kind=None, reset_expand=False, keep_stage=None):
        snap = None
        if not reset_expand and self.tree.topLevelItemCount():
            snap = self._snapshot_tree()
        self.tree.blockSignals(True)
        self.tree.clear()
        view = str(getattr(self, "_view", "progress") or "progress")
        if view == "object":
            self._rebuild_tree_objects()
        elif view == "event":
            self._rebuild_tree_events()
        else:
            self._rebuild_tree_progress()
        self.tree.blockSignals(False)
        if snap:
            self._restore_expanded(snap[0])
        picked = False
        if keep_obj is not None:
            picked = self._select_by_obj(keep_obj, keep_kind)
        if not picked and keep_id:
            picked = self._select_by_event_id(keep_id)
        if not picked and keep_stage:
            picked = self._select_by_progress(*keep_stage) if isinstance(keep_stage, (list, tuple)) else False
        if not picked and snap and snap[1]:
            self._select_by_key(snap[1])

    def _rebuild_tree_events(self):
        map_f = str(self.map_filter.currentData() or "")
        for sec in EVENT_SECTIONS:
            block = self.events.get(sec) if isinstance(self.events.get(sec), dict) else {}
            sec_item = QTreeWidgetItem([sec])
            sec_item.setData(0, R_KIND, "section")
            sec_item.setData(0, R_CH, sec)
            self.tree.addTopLevelItem(sec_item)
            shown = 0
            for eid in sorted(block.keys(), key=lambda s: str(s)):
                ev = block.get(eid)
                if not isinstance(ev, dict):
                    continue
                if sec == "LOCAL" and map_f and not self._event_on_map(eid, ev, map_f):
                    continue
                if not self._event_search_ok(eid, ev):
                    continue
                self._add_event_item(sec_item, sec, eid, ev)
                shown += 1
            sec_item.setText(0, f"{sec}    ({shown})")
            sec_item.setExpanded(True)

    def _chapter_for_event(self, eid, ev) -> str:
        note = ((self.meta or {}).get("events") or {}).get(eid)
        if isinstance(note, dict) and note.get("chapter"):
            return str(note.get("chapter"))
        used = {k for k, _op, _v, _kind in _event_progress_refs(ev)}
        for ch in (self.meta or {}).get("chapters") or []:
            if not isinstance(ch, dict):
                continue
            cid = str(ch.get("id") or "")
            pins = [str(x) for x in (ch.get("events") or [])]
            if eid in pins:
                return cid
            keys = ch.get("progress") or []
            if isinstance(keys, str):
                keys = [keys]
            for key in keys:
                if key in used:
                    return cid
        if str(eid).startswith("ev_hotkey_"):
            return "system"
        return ""

    def _rebuild_tree_progress(self):
        rows = self._filtered_events(local_map_only=True)
        claimed = set()
        chapters = list((self.meta or {}).get("chapters") or [])
        seen_ch = set()
        for ch in chapters:
            if not isinstance(ch, dict):
                continue
            cid = str(ch.get("id") or "")
            if cid:
                seen_ch.add(cid)
            title = str(ch.get("title") or cid or "챕터")
            ch_item = QTreeWidgetItem([title])
            ch_item.setData(0, R_KIND, "chapter")
            ch_item.setData(0, R_INDEX, cid)
            self.tree.addTopLevelItem(ch_item)
            keys = ch.get("progress") or []
            if isinstance(keys, str):
                keys = [keys]
            for key in keys:
                self._add_progress_group(ch_item, str(key), rows, claimed)
            pins = [str(x) for x in (ch.get("events") or [])]
            leftovers = []
            for sec, eid, ev in rows:
                if eid in claimed:
                    continue
                if eid in pins or self._chapter_for_event(eid, ev) == cid:
                    leftovers.append((sec, eid, ev))
            if leftovers:
                folder = QTreeWidgetItem(["그 외 이벤트"])
                folder.setData(0, R_KIND, "folder")
                ch_item.addChild(folder)
                for sec, eid, ev in leftovers:
                    self._add_event_item(folder, sec, eid, ev)
                    claimed.add(eid)
                folder.setExpanded(True)
            ch_item.setExpanded(True)
        extra_keys = []
        prog = (self.meta or {}).get("progress") or {}
        chapter_keys = set()
        for ch in chapters:
            if not isinstance(ch, dict):
                continue
            keys = ch.get("progress") or []
            if isinstance(keys, str):
                keys = [keys]
            chapter_keys.update(str(k) for k in keys)
        for key in prog.keys():
            if str(key) not in chapter_keys:
                extra_keys.append(str(key))
        if extra_keys:
            extra = QTreeWidgetItem(["다른 progress"])
            extra.setData(0, R_KIND, "folder")
            self.tree.addTopLevelItem(extra)
            for key in extra_keys:
                self._add_progress_group(extra, key, rows, claimed)
            extra.setExpanded(True)
        rest = [(s, e, v) for s, e, v in rows if e not in claimed]
        if rest:
            other = QTreeWidgetItem(["기타"])
            other.setData(0, R_KIND, "folder")
            self.tree.addTopLevelItem(other)
            for sec, eid, ev in rest:
                if str(eid).startswith("ev_hotkey_") and "system" in seen_ch:
                    continue
                self._add_event_item(other, sec, eid, ev)
            other.setExpanded(True)

    def _add_progress_group(self, parent, key, rows, claimed):
        info = ((self.meta or {}).get("progress") or {}).get(key) or {}
        plab = str(info.get("label") or key)
        p_item = QTreeWidgetItem([f"{plab}    [{key}]"])
        p_item.setData(0, R_KIND, "progress_key")
        p_item.setData(0, R_STAGE, key)
        parent.addChild(p_item)
        values = list(info.get("values") or [])
        used_here = set()
        for row in values:
            if not isinstance(row, dict):
                continue
            val = row.get("value")
            lab = str(row.get("label") or row.get("id") or val)
            sid = str(row.get("id") or "")
            head = f"{lab}    {sid}".strip() if sid else str(lab)
            head += f"    ({val})"
            st_it = QTreeWidgetItem([head])
            st_it.setData(0, R_KIND, "progress")
            st_it.setData(0, R_STAGE, key)
            st_it.setData(0, R_INDEX, val)
            p_item.addChild(st_it)
            n = 0
            for sec, eid, ev in rows:
                if not _event_uses_progress(ev, key, val):
                    continue
                extra = ""
                kinds = {knd for k, op, v, knd in _event_progress_refs(ev) if k == key and v == val}
                if "set" in kinds and "when" in kinds:
                    extra = "조건·설정"
                elif "set" in kinds:
                    extra = "→ 이 값으로"
                elif "when" in kinds:
                    extra = "이 값일 때"
                self._add_event_item(st_it, sec, eid, ev, extra)
                claimed.add(eid)
                used_here.add(eid)
                n += 1
            st_it.setExpanded(n > 0 and n < 12)
        p_item.setExpanded(True)
        return p_item

    def _rebuild_tree_objects(self):
        rows = self._filtered_events(local_map_only=False)
        by_id = {eid: (sec, ev) for sec, eid, ev in rows}
        map_f = str(self.map_filter.currentData() or "")
        maps = [map_f] if map_f else sorted(str(k) for k in (self.world_data or {}).keys())
        claimed = set()
        shown_keys = set()

        def attach_events(box, eids):
            for eid in eids:
                if eid in by_id:
                    sec, ev = by_id[eid]
                    self._add_event_item(box, sec, eid, ev)
                    claimed.add(eid)

        def add_box(parent, kind_lab, name, eid, extra_ids, mid, *, source="", box_rec=None):
            lab = kind_lab
            if name:
                lab += f"  {name}"
            elif eid:
                lab += f"  {eid}"
            if source:
                lab += f"    ({source})"
            box = QTreeWidgetItem([lab])
            box.setData(0, R_KIND, "object")
            box.setData(0, R_INDEX, eid)
            box.setData(0, R_STAGE, name)
            box.setData(0, R_CH, mid)
            if box_rec:
                box.setData(0, R_BOX, tuple(box_rec))
            parent.addChild(box)
            ids = []
            if eid:
                ids.append(eid)
            for extra in extra_ids or []:
                if extra not in ids:
                    ids.append(extra)
            attach_events(box, ids)
            box.setExpanded(bool(ids))
            return box

        for mid in maps:
            m = self.world_data.get(mid) or {}
            if not isinstance(m, dict):
                continue
            map_item = QTreeWidgetItem([mid])
            map_item.setData(0, R_KIND, "folder")
            map_item.setData(0, R_INDEX, mid)
            n_before = 0
            for zi, z in enumerate(m.get("event_zones") or []):
                if not isinstance(z, dict):
                    continue
                eid = str(z.get("event_id") or "").strip()
                has_block = bool(z.get("block"))
                if not eid and not has_block:
                    continue
                name = str(z.get("name") or eid or "존")
                add_box(map_item, "존", name, eid, [], mid, box_rec=("zone", mid, name, zi, ""))
                n_before += 1
            placed_by_stem = {}
            for pmap, pname, _xy, peid, _psec in _iter_event_placed(self.events):
                if (pmap or "") != mid:
                    continue
                if not _studio_interact_on(pname, None):
                    continue
                stem = _type_stem(pname)
                placed_by_stem.setdefault(stem, {"name": pname, "eids": []})
                placed_by_stem[stem]["name"] = pname
                if peid not in placed_by_stem[stem]["eids"]:
                    placed_by_stem[stem]["eids"].append(peid)
            for key, prefix in (("objects", "오브젝트"), ("npcs", "말걸기")):
                for ei, ent in enumerate(m.get(key) or []):
                    if not isinstance(ent, dict):
                        continue
                    name = str(ent.get("name") or "")
                    if not _studio_interact_on(name, ent):
                        continue
                    spec = _interact_spec_for_name(name, ent)
                    bind_ids = _spec_event_ids(spec)
                    stem = _type_stem(name)
                    extra = list(bind_ids)
                    if stem in placed_by_stem:
                        for peid in placed_by_stem[stem]["eids"]:
                            if peid not in extra:
                                extra.append(peid)
                        placed_by_stem.pop(stem, None)
                    eid = _entity_event_id(ent) or (extra[0] if extra else "")
                    add_box(
                        map_item,
                        prefix,
                        name,
                        eid,
                        extra,
                        mid,
                        box_rec=("world", mid, name, ei, key),
                    )
                    shown_keys.add((mid, stem))
                    n_before += 1
            for stem, info in placed_by_stem.items():
                spec = _interact_spec_for_name(info["name"], None)
                bind_ids = _spec_event_ids(spec)
                eids = list(info["eids"])
                for b in bind_ids:
                    if b not in eids:
                        eids.append(b)
                kind = "오브젝트" if stem in OBJ_ASSETS else "말걸기"
                add_box(
                    map_item,
                    kind,
                    info["name"],
                    eids[0] if eids else "",
                    eids,
                    mid,
                    source="이벤트 배치",
                    box_rec=("place", mid, info["name"], -1, ""),
                )
                shown_keys.add((mid, stem))
                n_before += 1
            if n_before <= 0:
                continue
            self.tree.addTopLevelItem(map_item)
            map_item.setExpanded(True)

        unmapped = {}
        for pmap, pname, _xy, peid, _psec in _iter_event_placed(self.events):
            if pmap and (not map_f or pmap == map_f):
                continue
            if pmap:
                continue
            if not _studio_interact_on(pname, None):
                continue
            stem = _type_stem(pname)
            if any(k[1] == stem for k in shown_keys):
                claimed.add(peid)
                continue
            unmapped.setdefault(stem, {"name": pname, "eids": []})
            unmapped[stem]["name"] = pname
            if peid not in unmapped[stem]["eids"]:
                unmapped[stem]["eids"].append(peid)
        if unmapped:
            other_map = QTreeWidgetItem(["맵 미지정 · 이벤트 배치"])
            other_map.setData(0, R_KIND, "folder")
            self.tree.addTopLevelItem(other_map)
            for stem, info in unmapped.items():
                spec = _interact_spec_for_name(info["name"], None)
                bind_ids = _spec_event_ids(spec)
                eids = list(info["eids"])
                for b in bind_ids:
                    if b not in eids:
                        eids.append(b)
                kind = "오브젝트" if stem in OBJ_ASSETS else "말걸기"
                add_box(
                    other_map,
                    kind,
                    info["name"],
                    eids[0] if eids else "",
                    eids,
                    "",
                    source="이벤트 배치",
                    box_rec=("place", "", info["name"], -1, ""),
                )
            other_map.setExpanded(True)

        rest = [(s, e, v) for s, e, v in rows if e not in claimed]
        if rest:
            other = QTreeWidgetItem(["맵 박스 없음"])
            other.setData(0, R_KIND, "folder")
            self.tree.addTopLevelItem(other)
            for sec, eid, ev in rest:
                self._add_event_item(other, sec, eid, ev)
            other.setExpanded(True)

    def _select_by_progress(self, key, value) -> bool:
        want_k = str(key or "")
        if not want_k:
            return False

        def walk(item):
            for i in range(item.childCount()):
                child = item.child(i)
                if child.data(0, R_KIND) == "progress" and str(child.data(0, R_STAGE) or "") == want_k:
                    if child.data(0, R_INDEX) == value or str(child.data(0, R_INDEX)) == str(value):
                        p = child.parent()
                        while p is not None:
                            p.setExpanded(True)
                            p = p.parent()
                        child.setExpanded(True)
                        self.tree.setCurrentItem(child)
                        self.tree.scrollToItem(child, QAbstractItemView.ScrollHint.EnsureVisible)
                        return True
                if walk(child):
                    return True
            return False

        for i in range(self.tree.topLevelItemCount()):
            if walk(self.tree.topLevelItem(i)):
                return True
        return False

    def _select_by_obj(self, oid, kind=None) -> bool:
        if not oid:
            return False

        def walk(item):
            for i in range(item.childCount()):
                child = item.child(i)
                if child.data(0, R_OBJ) == oid and (
                    kind is None or child.data(0, R_KIND) == kind
                ):
                    p = child.parent()
                    while p is not None:
                        p.setExpanded(True)
                        p = p.parent()
                    self.tree.setCurrentItem(child)
                    self.tree.scrollToItem(child, QAbstractItemView.ScrollHint.EnsureVisible)
                    return True
                if walk(child):
                    return True
            return False

        for i in range(self.tree.topLevelItemCount()):
            if walk(self.tree.topLevelItem(i)):
                return True
        return False

    def _select_by_key(self, key) -> bool:
        if not key:
            return False

        def walk(item):
            if self._tree_key(item) == key:
                p = item.parent()
                while p is not None:
                    p.setExpanded(True)
                    p = p.parent()
                self.tree.setCurrentItem(item)
                self.tree.scrollToItem(item, QAbstractItemView.ScrollHint.EnsureVisible)
                return True
            for i in range(item.childCount()):
                if walk(item.child(i)):
                    return True
            return False

        for i in range(self.tree.topLevelItemCount()):
            if walk(self.tree.topLevelItem(i)):
                return True
        return False

    def _select_by_event_id(self, eid) -> bool:
        want = str(eid or "")
        if not want:
            return False

        def walk(item):
            for i in range(item.childCount()):
                child = item.child(i)
                if child.data(0, R_KIND) == "event" and str(child.data(0, R_INDEX) or "") == want:
                    p = child.parent()
                    while p is not None:
                        p.setExpanded(True)
                        p = p.parent()
                    child.setExpanded(True)
                    self.tree.setCurrentItem(child)
                    self.tree.scrollToItem(child, QAbstractItemView.ScrollHint.EnsureVisible)
                    return True
                if walk(child):
                    return True
            return False

        for i in range(self.tree.topLevelItemCount()):
            if walk(self.tree.topLevelItem(i)):
                return True
        return False

    def _obj_by_id(self, oid):
        for sec in EVENT_SECTIONS:
            block = self.events.get(sec) or {}
            for ev in block.values():
                if not isinstance(ev, dict):
                    continue
                if id(ev) == oid:
                    return ev
                steps = ev.get("steps")
                if isinstance(steps, list):
                    if id(steps) == oid:
                        return steps
                    for st in steps:
                        if id(st) == oid:
                            return st
        return None

    def _find_event(self, eid):
        want = str(eid or "")
        for sec in EVENT_SECTIONS:
            block = self.events.get(sec) or {}
            if want in block and isinstance(block[want], dict):
                return sec, want, block[want]
        return "", "", None

    def _current(self):
        items = self.tree.selectedItems()
        if not items:
            return None, None, None
        it = items[0]
        kind = it.data(0, R_KIND)
        obj = self._obj_by_id(it.data(0, R_OBJ))
        sec = it.data(0, R_CH)
        if kind == "event" and obj is None:
            sec, _eid, obj = self._find_event(it.data(0, R_INDEX))
        return kind, obj, sec

    def _current_event(self):
        kind, obj, sec = self._current()
        items = self.tree.selectedItems()
        it = items[0] if items else None
        if kind == "event" and isinstance(obj, dict):
            return sec, str(it.data(0, R_INDEX) or ""), obj
        if kind == "script" and it is not None:
            parent = it.parent()
            if parent is not None and parent.data(0, R_KIND) == "event":
                ev = self._obj_by_id(parent.data(0, R_OBJ))
                return parent.data(0, R_CH), str(parent.data(0, R_INDEX) or ""), ev
        if kind == "progress" and it is not None:
            for i in range(it.childCount()):
                child = it.child(i)
                if child.data(0, R_KIND) == "event":
                    ev = self._obj_by_id(child.data(0, R_OBJ))
                    return child.data(0, R_CH), str(child.data(0, R_INDEX) or ""), ev
        if kind == "object" and it is not None:
            eid = str(it.data(0, R_INDEX) or "")
            if eid:
                return self._find_event(eid)
            for i in range(it.childCount()):
                child = it.child(i)
                if child.data(0, R_KIND) == "event":
                    ev = self._obj_by_id(child.data(0, R_OBJ))
                    return child.data(0, R_CH), str(child.data(0, R_INDEX) or ""), ev
        if kind == "section":
            return sec, "", None
        return sec, "", None

    def _on_sel(self):
        kind, obj, sec = self._current()
        self._sel = (kind, obj, sec)
        self._fill_inspector(kind, obj, sec)
        self._sync_map(kind, obj, sec)

    def _form_row_visible(self, widget, vis: bool):
        lab = self.form.labelForField(widget)
        widget.setVisible(vis)
        if lab is not None:
            lab.setVisible(vis)

    def _set_form_label(self, widget, text: str):
        lab = self.form.labelForField(widget)
        if lab is not None:
            lab.setText(text)

    def _show_inspector_kind(self, kind: str):
        eventish = kind == "event"
        scriptish = kind in ("script", "event")
        node = kind in ("script", "object")
        for w in self._event_fields:
            if kind == "chapter" and w in (self._f_id, self._f_title):
                self._form_row_visible(w, True)
            elif kind in ("progress", "progress_key") and w in (self._f_id, self._f_title):
                self._form_row_visible(w, True)
            else:
                self._form_row_visible(w, eventish)
        self._form_row_visible(self._f_prog_value, kind == "progress")
        self._form_row_visible(self._f_note, kind in ("event", "progress", "progress_key", "chapter"))
        self._form_row_visible(self._f_script, scriptish)
        if kind == "progress":
            self._set_form_label(self._f_id, "단계 id")
            self._set_form_label(self._f_title, "표시 이름")
        elif kind == "progress_key":
            self._set_form_label(self._f_id, "변수")
            self._set_form_label(self._f_title, "표시 이름")
        elif kind == "chapter":
            self._set_form_label(self._f_id, "챕터 id")
            self._set_form_label(self._f_title, "표시 이름")
        else:
            self._set_form_label(self._f_id, "id")
            self._set_form_label(self._f_title, "제목")
        if kind == "script":
            self._lab_script.setText("원본 JSON (고급)")
            self._f_script.setMaximumHeight(140)
            self._apply_json_btn.setText("JSON으로 덮어쓰기")
        else:
            self._lab_script.setText("스텝 목록 JSON")
            self._f_script.setMaximumHeight(200)
            self._apply_json_btn.setText("JSON 적용")
        self._node_scroll.setVisible(node)
        self._apply_json_btn.setVisible(scriptish)

    def _fill_inspector(self, kind, obj, sec):
        self.kind_lab.setText({
            "section": "섹션",
            "event": "이벤트 (events.json)",
            "script": "스텝",
            "progress": "진행 단계 (studio_config)",
            "progress_key": "progress 변수 (studio_config)",
            "chapter": "챕터 (studio_config)",
            "object": "맵 객체",
            "folder": "묶음",
        }.get(kind or "", kind or "—"))
        self._summary.setText("")
        self._filling = True
        for w in (self._f_id, self._f_title):
            w.blockSignals(True)
        self._f_section.blockSignals(True)
        self._f_map.blockSignals(True)
        self._f_trigger.blockSignals(True)
        self._f_id.setText("")
        self._f_title.setText("")
        self._f_result.setPlainText("")
        self._f_script.setPlainText("")
        self._f_prog_value.setText("")
        self._f_note.setPlainText("")
        items = self.tree.selectedItems()
        it = items[0] if items else None
        if kind == "event" and isinstance(obj, dict):
            eid = str(it.data(0, R_INDEX) or "") if it else ""
            self._f_section.setCurrentText(str(sec or "LOCAL"))
            self._f_id.setText(eid)
            self._f_title.setText(str(obj.get("title") or ""))
            self._f_map.setCurrentText(str(obj.get("map_id") or ""))
            self._f_trigger.setCurrentText(str(obj.get("trigger") or ""))
            self._f_result.setPlainText(_pretty_json(obj.get("result") if obj.get("result") is not None else {}))
            self._f_script.setPlainText(_pretty_json(obj.get("steps") or []))
            note = ((self.meta.get("events") or {}).get(eid) or {})
            if isinstance(note, dict):
                self._f_note.setPlainText(str(note.get("note") or ""))
            boxes = self._world_boxes_for(eid)
            refs = _event_progress_refs(obj)
            bits = []
            for k, op, val, knd in refs[:8]:
                lab = _prog_value_label(self.meta, k, val)
                bits.append(f"{knd} {k} {op} {val}" + (f" ({lab})" if lab else ""))
            extra = ("\n" + " · ".join(bits)) if bits else ""
            if boxes:
                labs = ", ".join(b.get("label") or b.get("event_id") or "" for b in boxes[:4])
                self._summary.setText(
                    f"{eid}\n맵 박스: {labs}{extra}\n"
                    "제목·스텝은 events.json, 아래 메모는 studio_config.json."
                )
            else:
                self._summary.setText(
                    f"{eid}\n맵 존 event_id 또는 말걸기 bindings.event_id 가 이 id 와 같으면 맵에서 열립니다.{extra}"
                )
        elif kind == "script" and isinstance(obj, dict):
            self._f_script.setPlainText(_pretty_json(obj))
        elif kind == "section":
            n = len(self.events.get(sec) or {})
            self._summary.setText(f"{sec}  이벤트 {n}개. +이벤트로 이 섹션에 추가합니다.")
        elif kind == "progress" and it is not None:
            key = str(it.data(0, R_STAGE) or "")
            val = it.data(0, R_INDEX)
            row = _prog_row(self.meta, key, val) or {}
            self._f_id.setText(str(row.get("id") or ""))
            self._f_title.setText(str(row.get("label") or ""))
            self._f_prog_value.setText(str(val))
            self._f_note.setPlainText(str(row.get("note") or ""))
            n = it.childCount()
            plab = str(((self.meta.get("progress") or {}).get(key) or {}).get("label") or key)
            self._summary.setText(
                f"{plab}  {key} == {val}\n"
                f"이 값을 조건·RESULT 로 쓰는 이벤트 {n}개.\n"
                "표시 이름만 studio_config.json 에 저장합니다. 숫자 값은 events.json 그대로."
            )
        elif kind == "progress_key" and it is not None:
            key = str(it.data(0, R_STAGE) or "")
            info = ((self.meta.get("progress") or {}).get(key) or {})
            self._f_id.setText(key)
            self._f_title.setText(str(info.get("label") or key))
            self._f_note.setPlainText(str(info.get("note") or ""))
            self._summary.setText(
                f"세이브 변수 {key}\n표시 이름·설명은 studio_config.json. 게임 코드는 이 키 문자열을 그대로 씁니다."
            )
        elif kind == "chapter" and it is not None:
            cid = str(it.data(0, R_INDEX) or "")
            ch = None
            for row in self.meta.get("chapters") or []:
                if isinstance(row, dict) and str(row.get("id") or "") == cid:
                    ch = row
                    break
            self._f_id.setText(cid)
            self._f_title.setText(str((ch or {}).get("title") or cid))
            self._f_note.setPlainText(str((ch or {}).get("note") or ""))
            self._summary.setText(
                "챕터 묶음은 스튜디오 전용입니다. 이벤트 파일은 바뀌지 않습니다."
            )
        elif kind == "object":
            rec = it.data(0, R_BOX) if it is not None else None
            if rec:
                self._fill_object_form(rec, it)
            else:
                self._summary.setText(
                    f"{it.text(0) if it else '객체'}\nworld_data 의 존/말걸기. 연결된 이벤트를 펼쳐 편집합니다."
                )
        for w in (self._f_id, self._f_title):
            w.blockSignals(False)
        self._f_section.blockSignals(False)
        self._f_map.blockSignals(False)
        self._f_trigger.blockSignals(False)
        self._filling = False
        self._show_inspector_kind(kind or "")
        if kind == "script" and isinstance(obj, dict):
            self._fill_node_form(obj)
        elif kind != "object":
            self._clear_node_form()

    def _clear_node_form(self):
        while self._node_form.rowCount():
            self._node_form.removeRow(0)
        self._node_fields = []

    def _fill_node_form(self, obj):
        self._filling = True
        self._clear_node_form()
        kind = _script_kind(obj)
        self._summary.setText(f"{kind}  —  칸을 고치면 바로 반영됩니다.")
        specs = _script_form_spec(obj)
        for key, label, wkind in specs:
            raw = _dot_get(obj, key)
            w = self._make_node_widget(wkind, raw)
            self._node_form.addRow(label, w)
            self._node_fields.append((key, wkind, w))
        self._filling = False

    def _combo_items(self, wkind) -> list:
        static = _STATIC_COMBOS.get(wkind)
        if static is not None:
            return list(static)
        if wkind == "who":
            return _who_options()
        if wkind == "entity":
            return _entity_options()
        if wkind == "map":
            return [""] + sorted(str(k) for k in (self.world_data or {}).keys())
        if wkind in ("clip", "call"):
            return [""] + sorted(self._all_event_ids())
        if wkind == "music":
            try:
                return [""] + [str(m) for m in music_track_ids()]
            except Exception:
                return [""]
        if wkind == "font":
            try:
                return [""] + [str(k) for k in UI_FONT_FILES.keys()]
            except Exception:
                return [""]
        return [""]

    def _make_combo(self, items, raw, changed=None):
        w = QComboBox()
        w.setEditable(True)
        w.setInsertPolicy(QComboBox.InsertPolicy.NoInsert)
        w.setMaxVisibleItems(18)
        w.setSizeAdjustPolicy(QComboBox.SizeAdjustPolicy.AdjustToMinimumContentsLengthWithIcon)
        w.setMinimumContentsLength(12)
        seen = set()
        for item in items or []:
            s = str(item)
            if s in seen:
                continue
            seen.add(s)
            w.addItem(s)
        text = _combo_raw_text(raw)
        idx = w.findText(text)
        if idx >= 0:
            w.setCurrentIndex(idx)
        else:
            if text:
                w.addItem(text)
                w.setCurrentText(text)
            else:
                w.setCurrentText("")
        w.currentTextChanged.connect(changed or self._apply_node_fields)
        return w

    def _make_node_widget(self, wkind, raw, changed=None):
        slot = changed or self._apply_node_fields
        if wkind == "memo":
            w = QPlainTextEdit()
            w.setFont(self._mono())
            w.setPlainText("" if raw is None else str(raw))
            w.setMaximumHeight(110)
            w.setLineWrapMode(QPlainTextEdit.LineWrapMode.WidgetWidth)
            w.textChanged.connect(slot)
            return w
        if wkind == "json":
            w = QPlainTextEdit()
            w.setFont(self._mono())
            if raw is None:
                w.setPlainText("")
            else:
                w.setPlainText(_pretty_json(raw) if isinstance(raw, (dict, list)) else str(raw))
            w.setMaximumHeight(90)
            w.setLineWrapMode(QPlainTextEdit.LineWrapMode.WidgetWidth)
            w.textChanged.connect(slot)
            return w
        if wkind == "check":
            w = QComboBox()
            w.addItem("(비움)", "")
            w.addItem("예", "true")
            w.addItem("아니오", "false")
            if raw is True:
                w.setCurrentIndex(1)
            elif raw is False:
                w.setCurrentIndex(2)
            else:
                w.setCurrentIndex(0)
            w.currentIndexChanged.connect(slot)
            return w
        if wkind == "num":
            w = QLineEdit()
            w.setText("" if raw is None else str(raw))
            w.editingFinished.connect(slot)
            return w
        if wkind == "line":
            w = QLineEdit()
            w.setText("" if raw is None else str(raw))
            w.editingFinished.connect(slot)
            return w
        return self._make_combo(self._combo_items(wkind), raw, changed=slot)

    def _read_widget(self, wkind, w):
        if wkind == "memo":
            return w.toPlainText()
        if wkind == "json":
            text = w.toPlainText().strip()
            if not text:
                return _JSON_SKIP
            try:
                return json.loads(text)
            except Exception:
                return _JSON_SKIP
        if wkind == "check":
            raw = w.currentData()
            if raw == "true":
                return True
            if raw == "false":
                return False
            return ""
        if wkind == "num":
            s = w.text().strip()
            if s == "":
                return ""
            try:
                if "." in s:
                    return float(s)
                return int(s)
            except ValueError:
                return s
        if isinstance(w, QComboBox):
            return w.currentText()
        if isinstance(w, QLineEdit):
            return w.text()
        return ""

    def _apply_node_fields(self):
        if self._filling:
            return
        kind, obj, _sec = self._current()
        if kind != "script" or not isinstance(obj, dict):
            return
        for key, wkind, w in self._node_fields:
            val = self._read_widget(wkind, w)
            if val is _JSON_SKIP:
                continue
            _dot_set(obj, key, val)
        self._mark_dirty()
        self._filling = True
        self._f_script.setPlainText(_pretty_json(obj))
        self._filling = False
        items = self.tree.selectedItems()
        if items and items[0].data(0, R_KIND) == "script":
            idx = int(items[0].data(0, R_INDEX) or 0)
            items[0].setText(0, f"{idx:02d}  {_script_label(obj)}")

    def _apply_fields(self):
        if self._filling:
            return
        kind, obj, sec = self._current()
        items = self.tree.selectedItems()
        it = items[0] if items else None
        if kind == "progress" and it is not None:
            key = str(it.data(0, R_STAGE) or "")
            val = it.data(0, R_INDEX)
            row = _prog_row(self.meta, key, val)
            if row is None:
                block = self.meta.setdefault("progress", {}).setdefault(key, {"label": key, "values": []})
                if not isinstance(block.get("values"), list):
                    block["values"] = []
                row = {"value": val}
                block["values"].append(row)
            row["id"] = self._f_id.text().strip()
            row["label"] = self._f_title.text().strip()
            row["note"] = self._f_note.toPlainText().strip()
            self._mark_dirty("meta")
            sid = str(row.get("id") or "")
            lab = str(row.get("label") or sid or val)
            it.setText(0, f"{lab}    {sid}    ({val})".strip() if sid else f"{lab}    ({val})")
            return
        if kind == "progress_key" and it is not None:
            key = str(it.data(0, R_STAGE) or "")
            block = self.meta.setdefault("progress", {}).setdefault(key, {})
            block["label"] = self._f_title.text().strip() or key
            block["note"] = self._f_note.toPlainText().strip()
            self._mark_dirty("meta")
            it.setText(0, f"{block['label']}    [{key}]")
            return
        if kind == "chapter" and it is not None:
            cid = str(it.data(0, R_INDEX) or "")
            ch = None
            for row in self.meta.setdefault("chapters", []):
                if isinstance(row, dict) and str(row.get("id") or "") == cid:
                    ch = row
                    break
            if ch is None:
                ch = {"id": cid}
                self.meta.setdefault("chapters", []).append(ch)
            new_id = self._f_id.text().strip() or cid
            ch["id"] = new_id
            ch["title"] = self._f_title.text().strip() or new_id
            ch["note"] = self._f_note.toPlainText().strip()
            it.setData(0, R_INDEX, new_id)
            it.setText(0, ch["title"])
            self._mark_dirty("meta")
            return
        if kind != "event" or not isinstance(obj, dict):
            return
        old_id = str(it.data(0, R_INDEX) or "") if it else ""
        new_id = self._f_id.text().strip()
        new_sec = self._f_section.currentText().strip() or str(sec or "LOCAL")
        if new_sec not in EVENT_SECTIONS:
            new_sec = "LOCAL"
        obj["title"] = self._f_title.text().strip()
        obj["map_id"] = self._f_map.currentText().strip()
        trig = self._f_trigger.currentText().strip()
        if trig:
            obj["trigger"] = trig
        else:
            obj.pop("trigger", None)
        try:
            res = json.loads(self._f_result.toPlainText() or "{}")
            if isinstance(res, dict):
                obj["result"] = res
        except Exception:
            pass
        note_text = self._f_note.toPlainText().strip()
        ev_meta = self.meta.setdefault("events", {})
        slot = ev_meta.get(old_id) if isinstance(ev_meta.get(old_id), dict) else {}
        if note_text:
            slot["note"] = note_text
            ev_meta[old_id if not new_id else new_id] = slot
            self._mark_dirty("meta")
        elif slot:
            slot.pop("note", None)
            if not slot:
                ev_meta.pop(old_id, None)
            self._mark_dirty("meta")
        moved = False
        if new_id and old_id and (new_id != old_id or new_sec != sec):
            clash = new_id in self._all_event_ids() and not (
                new_id == old_id and new_sec != sec
            )
            if clash:
                QMessageBox.warning(self, "id", f"이미 있는 이벤트 id 입니다: {new_id}")
                self._filling = True
                self._f_id.setText(old_id)
                self._filling = False
                return
            old_block = self.events.setdefault(str(sec), {})
            new_block = self.events.setdefault(new_sec, {})
            if old_id in old_block:
                new_block[new_id] = old_block.pop(old_id)
                obj = new_block[new_id]
                moved = True
            if old_id in ev_meta and new_id != old_id:
                ev_meta[new_id] = ev_meta.pop(old_id)
                self._mark_dirty("meta")
        self._mark_dirty("events")
        if moved:
            self._rebuild_tree(keep_id=new_id)
        elif it:
            title = str(obj.get("title") or "")
            it.setText(0, f"{old_id}    {title}" if title else old_id)

    def _apply_json(self):
        kind, obj, sec = self._current()
        text = self._f_script.toPlainText()
        try:
            data = json.loads(text) if text.strip() else ({} if kind == "script" else [])
        except Exception as e:
            QMessageBox.warning(self, "JSON", str(e))
            return
        if kind == "script" and isinstance(obj, dict) and isinstance(data, dict):
            obj.clear()
            obj.update(data)
            self._mark_dirty()
            self._rebuild_tree(keep_obj=id(obj), keep_kind="script")
        elif kind == "event" and isinstance(obj, dict) and isinstance(data, list):
            obj["steps"] = data
            self._mark_dirty()
            self._rebuild_tree(keep_obj=id(obj), keep_kind="event")
        else:
            QMessageBox.information(self, "JSON", "이 항목은 JSON 적용 대상이 아닙니다.")
            return
        self.statusBar().showMessage("JSON 을 반영했습니다.")

    def _script_target_list(self):
        kind, obj, _sec = self._current()
        items = self.tree.selectedItems()
        it = items[0] if items else None
        if kind == "event" and isinstance(obj, dict):
            if not isinstance(obj.get("steps"), list):
                obj["steps"] = []
            return obj["steps"], len(obj["steps"])
        if kind == "script" and it is not None:
            parent = it.parent()
            idx = int(it.data(0, R_INDEX) or 0)
            if parent is not None and parent.data(0, R_KIND) == "event":
                ev = self._obj_by_id(parent.data(0, R_OBJ))
                if isinstance(ev, dict):
                    if not isinstance(ev.get("steps"), list):
                        ev["steps"] = []
                    return ev["steps"], idx + 1
        return None, 0

    def add_script_node(self, node: dict):
        lst, at = self._script_target_list()
        if lst is None:
            QMessageBox.information(self, "스텝", "이벤트를 고른 뒤 스텝을 넣으세요.")
            return
        at = max(0, min(int(at), len(lst)))
        lst.insert(at, node)
        self._mark_dirty()
        self._rebuild_tree(keep_obj=id(node), keep_kind="script")

    def _add_native(self):
        t = self._native.currentText().strip() or "SAY"
        node = {"type": t}
        if t == "SAY":
            node["text"] = ""
        elif t in ("MOVE", "PLACE"):
            node["target"] = "player"
            node["pos"] = [0, 0]
        elif t == "WAIT":
            node["val"] = 1.0
        elif t == "CONDITION":
            node["condition"] = ""
        elif t == "CALL_EVENT":
            node["target"] = ""
        elif t == "SELECTBOX":
            node["text"] = ""
            node["yes_text"] = "예"
            node["no_text"] = "아니오"
        self.add_script_node(node)

    def add_event(self):
        kind, _obj, sec = self._current()
        if sec not in EVENT_SECTIONS:
            sec = "LOCAL"
        ids = self._all_event_ids()
        sid = _unique_id(ids, "ev_new")
        box = self._picked_box if isinstance(getattr(self, "_picked_box", None), dict) else None
        if box and box.get("event_id") and str(box.get("event_id")) not in ids:
            sid = str(box.get("event_id"))
        play_map = str(self.map_view.map_id or self.map_filter.currentData() or "")
        title = "새 이벤트"
        if box:
            play_map = str(box.get("map") or play_map)
            title = str(box.get("name") or box.get("target") or title)
            if box.get("event_id"):
                sid = str(box.get("event_id"))
        ev = {
            "title": title,
            "steps": [],
            "result": {},
            "map_id": play_map or "",
            "trigger": "manual",
        }
        self.events.setdefault(sec, {})[sid] = ev
        self._picked_box = None
        self._mark_dirty("events")
        items = self.tree.selectedItems()
        walk = items[0] if items else None
        while walk is not None:
            if walk.data(0, R_KIND) == "chapter":
                cid = str(walk.data(0, R_INDEX) or "")
                if cid:
                    slot = self.meta.setdefault("events", {}).setdefault(sid, {})
                    slot["chapter"] = cid
                    for ch in self.meta.get("chapters") or []:
                        if isinstance(ch, dict) and str(ch.get("id") or "") == cid:
                            pins = ch.setdefault("events", [])
                            if sid not in pins:
                                pins.append(sid)
                            break
                    self._mark_dirty("meta")
                break
            walk = walk.parent()
        self._rebuild_tree(keep_id=sid)
        self.statusBar().showMessage(f"이벤트 추가  {sec}/{sid}")

    def _move_sel(self, delta: int):
        items = self.tree.selectedItems()
        if not items:
            return
        it = items[0]
        kind = it.data(0, R_KIND)
        if kind != "script":
            return
        lst = self._obj_by_id(it.data(0, R_LIST))
        idx = int(it.data(0, R_INDEX) or 0)
        if not isinstance(lst, list):
            return
        j = idx + delta
        if j < 0 or j >= len(lst):
            return
        lst[idx], lst[j] = lst[j], lst[idx]
        self._mark_dirty()
        self._rebuild_tree(keep_obj=id(lst[j]), keep_kind="script")

    def _delete_sel(self):
        items = self.tree.selectedItems()
        if not items:
            return
        it = items[0]
        kind = it.data(0, R_KIND)
        if kind == "section":
            QMessageBox.information(self, "삭제", "섹션은 지우지 않습니다.")
            return
        if QMessageBox.question(self, "삭제", "선택한 항목을 지울까요?") != QMessageBox.StandardButton.Yes:
            return
        if kind == "script":
            lst = self._obj_by_id(it.data(0, R_LIST))
            obj = self._obj_by_id(it.data(0, R_OBJ))
            if isinstance(lst, list) and obj in lst:
                lst.remove(obj)
            parent = it.parent()
            keep_id = str(parent.data(0, R_INDEX) or "") if parent is not None else ""
            self._mark_dirty()
            self._rebuild_tree(keep_id=keep_id)
            return
        if kind == "event":
            sec = it.data(0, R_CH)
            eid = str(it.data(0, R_INDEX) or "")
            block = self.events.get(sec) or {}
            block.pop(eid, None)
            self._mark_dirty()
            self._rebuild_tree()

    def _world_boxes_for(self, eid):
        want = str(eid or "")
        out = []
        if not want:
            return out
        for map_id, m in (self.world_data or {}).items():
            if not isinstance(m, dict):
                continue
            for z in m.get("event_zones") or []:
                if isinstance(z, dict) and str(z.get("event_id") or "") == want:
                    rect = z.get("rect") or []
                    pos = None
                    if isinstance(rect, (list, tuple)) and len(rect) >= 4:
                        try:
                            pos = (
                                float(rect[0]) + float(rect[2]) * 0.5,
                                float(rect[1]) + float(rect[3]) * 0.5,
                            )
                        except (TypeError, ValueError):
                            pos = None
                    out.append({
                        "map": map_id,
                        "pos": pos,
                        "event_id": want,
                        "zone": str(z.get("name") or ""),
                        "label": str(z.get("name") or want),
                    })
            for key in ("objects", "npcs"):
                for ent in m.get(key) or []:
                    if not isinstance(ent, dict):
                        continue
                    spec = _interact_spec_for_name(str(ent.get("name") or ""), ent)
                    if want not in linked_event_ids({"interact": spec}):
                        continue
                    pos = ent.get("pos") or []
                    xy = None
                    if isinstance(pos, (list, tuple)) and len(pos) >= 2:
                        try:
                            xy = (float(pos[0]), float(pos[1]))
                        except (TypeError, ValueError):
                            xy = None
                    name = str(ent.get("name") or "")
                    out.append({
                        "map": map_id,
                        "pos": xy,
                        "event_id": want,
                        "target": name,
                        "instance": str(ent.get("instance_id") or ""),
                        "label": f"말걸기 {name}",
                    })
        return out

    def _progress_var_names(self) -> list:
        keys = [""]
        seen = set()
        for k in (self.meta.get("progress") or {}).keys():
            s = str(k)
            if s and s not in seen:
                seen.add(s)
                keys.append(s)
        return keys

    def _placed_marks(self, mid: str) -> list:
        out = []
        for pmap, pname, xy, peid, _sec in _iter_event_placed(self.events):
            if (pmap or "") != str(mid or ""):
                continue
            if not _studio_interact_on(pname, None):
                continue
            if xy:
                out.append({"name": pname, "pos": xy, "event_id": peid})
        return out

    def _object_rec_from_item(self, it):
        walk = it
        while walk is not None:
            if walk.data(0, R_KIND) == "object":
                rec = walk.data(0, R_BOX)
                if rec:
                    return rec, walk
                return (
                    (
                        "zone" if str(walk.text(0) or "").startswith("존") else "world",
                        str(walk.data(0, R_CH) or ""),
                        str(walk.data(0, R_STAGE) or ""),
                        -1,
                        "",
                    ),
                    walk,
                )
            walk = walk.parent()
        return None, None

    def _resolve_zone(self, rec):
        if not rec:
            return None
        kind, mid, name, idx, _key = rec
        if kind != "zone":
            return None
        m = self.world_data.get(mid) or {}
        zones = m.get("event_zones") or []
        if isinstance(idx, int) and 0 <= idx < len(zones) and isinstance(zones[idx], dict):
            if not name or str(zones[idx].get("name") or "") == name:
                return zones[idx]
        for z in zones:
            if isinstance(z, dict) and str(z.get("name") or "") == name:
                return z
        return None

    def _resolve_world_ent(self, rec):
        if not rec:
            return None, None
        kind, mid, name, idx, key = rec
        if kind != "world":
            return None, None
        m = self.world_data.get(mid) or {}
        lst_key = key if key in ("objects", "npcs") else None
        keys = [lst_key] if lst_key else ["objects", "npcs"]
        for k in keys:
            lst = m.get(k) or []
            if isinstance(idx, int) and 0 <= idx < len(lst) and isinstance(lst[idx], dict):
                if not name or str(lst[idx].get("name") or "") == name:
                    return lst[idx], k
            for ent in lst:
                if isinstance(ent, dict) and str(ent.get("name") or "") == name:
                    return ent, k
        return None, None

    def _object_location(self, rec):
        if not rec:
            return "", None, "", "", 0.0
        kind, mid, name, idx, key = rec
        marker = None
        zone = ""
        target = ""
        rng = 0.0
        if kind == "zone":
            z = self._resolve_zone(rec)
            if isinstance(z, dict):
                zone = str(z.get("name") or name)
                rect = z.get("rect") or []
                if isinstance(rect, (list, tuple)) and len(rect) >= 4:
                    try:
                        marker = (
                            float(rect[0]) + float(rect[2]) * 0.5,
                            float(rect[1]) + float(rect[3]) * 0.5,
                        )
                    except (TypeError, ValueError):
                        marker = None
        elif kind == "world":
            ent, _k = self._resolve_world_ent(rec)
            target = name
            if isinstance(ent, dict):
                pos = ent.get("pos") or []
                if isinstance(pos, (list, tuple)) and len(pos) >= 2:
                    try:
                        marker = (float(pos[0]), float(pos[1]))
                    except (TypeError, ValueError):
                        marker = None
                spec = _interact_spec_for_name(name, ent)
                try:
                    rng = float(spec.get("range") or 0)
                except (TypeError, ValueError):
                    rng = 0.0
        else:
            target = name
            for pmap, pname, xy, _peid, _sec in _iter_event_placed(self.events):
                if (pmap or "") != (mid or ""):
                    continue
                if _type_stem(pname) != _type_stem(name) and pname != name:
                    continue
                if xy:
                    marker = xy
                    break
            spec = _interact_spec_for_name(name, None)
            try:
                rng = float(spec.get("range") or 0)
            except (TypeError, ValueError):
                rng = 0.0
        return mid, marker, zone, target, rng

    def _add_box_row(self, label, widget):
        self._node_form.addRow(label, widget)

    def _fill_object_form(self, rec, it):
        self._filling = True
        self._clear_node_form()
        self._box_fields = {}
        kind, mid, name, idx, key = rec
        if kind == "zone":
            z = self._resolve_zone(rec) or {}
            vals = _zone_form_values(z)
            self.kind_lab.setText("이벤트 박스 (world_data)")
            self._summary.setText(
                f"{vals.get('name') or name}\n맵 {mid}\n"
                "작동 조건·트리거·BLOCK 은 여기 저장 → world_data.json. "
                "아래 연결된 이벤트를 펼치면 대사·스텝을 고칩니다."
            )
            eids = [""] + sorted(self._all_event_ids())
            rows = [
                ("이름", "name", "text", vals["name"]),
                ("event_id", "event_id", "eid", vals["event_id"]),
                ("trigger", "trigger", "trig", vals["trigger"]),
                ("target (contact_object)", "target", "text", vals["target"]),
                ("영역 x,y,w,h", "rect", "text", vals["rect"]),
                ("실행 변수", "cond_var", "pvar", vals["cond_var"]),
                ("실행 연산자", "cond_op", "op", vals["cond_op"]),
                ("실행 값", "cond_val", "text", vals["cond_val"]),
                ("실행 전체식 (있으면 우선)", "cond_when", "text", vals["cond_when"]),
                ("BLOCK 사용", "block_on", "bool", vals["block_on"]),
                ("BLOCK 변수", "block_var", "pvar", vals["block_var"]),
                ("BLOCK 연산자", "block_op", "op", vals["block_op"]),
                ("BLOCK 값", "block_val", "text", vals["block_val"]),
                ("BLOCK 전체식", "block_when", "text", vals["block_when"]),
                ("BLOCK 안내 대사", "block_say", "text", vals["block_say"]),
                ("BLOCK who", "block_who", "text", vals["block_who"]),
            ]
            combo_src = {
                "eid": eids,
                "trig": [""] + list(ZONE_TRIGGER_OPTS),
                "op": list(ZONE_OP_OPTS),
                "bool": ["false", "true"],
                "pvar": self._progress_var_names(),
            }
        else:
            ent, _k = self._resolve_world_ent(rec) if kind == "world" else (None, None)
            spec = _interact_spec_for_name(name, ent)
            vals = _interact_form_values(spec)
            has_inst = isinstance(ent, dict) and isinstance(ent.get("interact"), dict) and bool(ent.get("interact"))
            default_save = "instance" if has_inst else "type"
            stem = _type_stem(name)
            where = "object_defs.json" if stem in OBJ_ASSETS else "char_defs.json"
            if kind == "place":
                default_save = "type"
            self.kind_lab.setText("상호작용 객체")
            self._summary.setText(
                f"{name}  ·  {mid or '맵 미지정'}\n"
                f"타입 기본값: {where}. 이 맵 인스턴스가 있으면 world_data 가 덮어씁니다.\n"
                "bindings: 조건 | 이벤트id | 우선순위"
            )
            rows = [
                ("저장 위치", "save_to", "save", default_save),
                ("상호작용 사용", "enabled", "bool", vals["enabled"]),
                ("거리 range", "range", "text", vals["range"]),
                ("offset x", "offset_x", "text", vals["offset_x"]),
                ("offset y", "offset_y", "text", vals["offset_y"]),
                ("bindings", "bindings", "memo", vals["bindings"]),
            ]
            if stem in CHAR_ASSETS:
                rows.append(("대화 시 바라보기", "face_player", "bool", vals["face_player"]))
            combo_src = {
                "bool": ["false", "true"],
                "save": ["type", "instance"] if kind == "world" else ["type"],
            }
        for lab, keyn, wkind, raw in rows:
            if wkind == "memo":
                w = QPlainTextEdit()
                w.setFont(self._mono())
                w.setPlainText("" if raw is None else str(raw))
                w.setMaximumHeight(120)
                w.setPlaceholderText("조건 | 이벤트id | 우선순위")
                w.textChanged.connect(self._apply_object_fields)
            elif wkind in combo_src:
                w = self._make_combo(combo_src[wkind], raw, changed=self._apply_object_fields)
            else:
                w = QLineEdit()
                w.setText("" if raw is None else str(raw))
                w.editingFinished.connect(self._apply_object_fields)
            self._add_box_row(lab, w)
            self._box_fields[keyn] = w
        self._filling = False

    def _box_field_text(self, key) -> str:
        w = (self._box_fields or {}).get(key)
        if w is None:
            return ""
        if isinstance(w, QPlainTextEdit):
            return w.toPlainText()
        if isinstance(w, QComboBox):
            return w.currentText()
        return w.text()

    def _apply_object_fields(self, *_a):
        if self._filling:
            return
        items = self.tree.selectedItems()
        if not items or items[0].data(0, R_KIND) != "object":
            return
        rec = items[0].data(0, R_BOX)
        if not rec:
            return
        kind, mid, name, idx, key = rec
        fields = {k: self._box_field_text(k) for k in (self._box_fields or {})}
        if kind == "zone":
            z = self._resolve_zone(rec)
            if not isinstance(z, dict):
                return
            _zone_apply_values(z, fields)
            items[0].setData(0, R_INDEX, z.get("event_id") or "")
            items[0].setData(0, R_STAGE, z.get("name") or name)
            lab = f"존  {z.get('name') or z.get('event_id') or name}"
            items[0].setText(0, lab)
            self._mark_dirty("world")
            loc = self._object_location(rec)
            self.map_view.set_view(
                loc[0],
                loc[1],
                str(z.get("event_id") or ""),
                highlight_zone=loc[2],
                highlight_target="",
                center=False,
                highlight_range=0,
                placed=self._placed_marks(loc[0]),
            )
            return
        ent, _k = self._resolve_world_ent(rec) if kind == "world" else (None, None)
        spec = _interact_spec_for_name(name, ent)
        new_spec = _interact_apply_values(spec, fields)
        save_to = str(fields.get("save_to") or "type").strip().lower()
        if kind == "place":
            save_to = "type"
        if save_to == "instance" and isinstance(ent, dict):
            ent["interact"] = new_spec
            self._mark_dirty("world")
        else:
            stem = _type_stem(name)
            if stem in OBJ_ASSETS:
                row = OBJ_ASSETS.setdefault(stem, {})
                row["interact"] = new_spec
                self._mark_dirty("defs")
            elif stem in CHAR_ASSETS:
                row = CHAR_ASSETS.setdefault(stem, {})
                row["interact"] = new_spec
                self._mark_dirty("defs")
        loc = self._object_location(rec)
        try:
            rng = float(new_spec.get("range") or 0)
        except (TypeError, ValueError):
            rng = loc[4]
        self.map_view.set_view(
            loc[0],
            loc[1],
            str(items[0].data(0, R_INDEX) or ""),
            highlight_zone="",
            highlight_target=loc[3],
            center=False,
            highlight_range=rng,
            placed=self._placed_marks(loc[0]),
        )

    def _select_object_hit(self, hit) -> bool:
        mid = str(hit.get("map") or "")
        if hit.get("kind") == "zone":
            want_kind = "zone"
            want_name = str(hit.get("name") or "")
        else:
            want_kind = None
            want_name = str(hit.get("target") or hit.get("name") or "")

        def walk(item):
            for i in range(item.childCount()):
                child = item.child(i)
                if child.data(0, R_KIND) == "object":
                    rec = child.data(0, R_BOX)
                    if rec:
                        rk, rmid, rname, _idx, _k = rec
                        if rmid == mid and rname == want_name and (want_kind is None or rk == want_kind):
                            p = child.parent()
                            while p is not None:
                                p.setExpanded(True)
                                p = p.parent()
                            self.tree.setCurrentItem(child)
                            self.tree.scrollToItem(child, QAbstractItemView.ScrollHint.EnsureVisible)
                            return True
                if walk(child):
                    return True
            return False

        for i in range(self.tree.topLevelItemCount()):
            if walk(self.tree.topLevelItem(i)):
                return True
        return False

    def _sync_map(self, kind, obj, sec):
        items = self.tree.selectedItems()
        it = items[0] if items else None
        rec, _ow = self._object_rec_from_item(it)
        eid = ""
        if kind == "event" and isinstance(obj, dict):
            eid = str(it.data(0, R_INDEX) or "") if it else ""
        elif kind == "script":
            _s, eid, _ev = self._current_event()
        elif kind == "object" and it is not None:
            eid = str(it.data(0, R_INDEX) or "")
        mid = str(self.map_filter.currentData() or "")
        marker = None
        zone = ""
        target = ""
        rng = 0.0
        if rec:
            mid2, marker, zone, target, rng = self._object_location(rec)
            if mid2:
                mid = mid2
        else:
            boxes = self._world_boxes_for(eid)
            if boxes:
                pick = boxes[0]
                for b in boxes:
                    if mid and b.get("map") == mid:
                        pick = b
                        break
                mid = str(pick.get("map") or mid)
                marker = pick.get("pos")
                zone = str(pick.get("zone") or "")
                target = str(pick.get("target") or "")
            elif isinstance(obj, dict) and kind == "event":
                emap = str(obj.get("map_id") or "")
                if emap and emap not in ("ALL", "__GLOBAL__"):
                    mid = emap
        if mid:
            self.map_view.set_view(
                mid,
                marker,
                eid,
                highlight_zone=zone,
                highlight_target=target,
                center=bool(marker),
                highlight_range=rng,
                placed=self._placed_marks(mid),
            )

    def _on_map_pos(self, x, y):
        self.statusBar().showMessage(f"좌표 {int(x)}, {int(y)}")

    def _on_map_box(self, hit):
        if not isinstance(hit, dict):
            return
        self._picked_box = hit
        if str(getattr(self, "_view", "") or "") == "object":
            if self._select_object_hit(hit):
                self.statusBar().showMessage(
                    f"객체 {hit.get('name') or hit.get('target') or ''}"
                )
                return
        eid = str(hit.get("event_id") or "").strip()
        if not eid and hit.get("kind") in ("interact", "place"):
            mid = str(hit.get("map") or "")
            target = str(hit.get("target") or "")
            m = self.world_data.get(mid) or {}
            for key in ("objects", "npcs"):
                for ent in m.get(key) or []:
                    if _name_matches(ent.get("name"), target):
                        spec = _interact_spec_for_name(str(ent.get("name") or ""), ent)
                        ids = _spec_event_ids(spec)
                        eid = ids[0] if ids else _entity_event_id(ent)
                        if eid:
                            break
                if eid:
                    break
        if eid:
            if not self._select_by_event_id(eid):
                self.statusBar().showMessage(f"맵 박스 {eid} — events.json 에 없음")
            else:
                self.statusBar().showMessage(f"맵 박스 → {eid}")
        else:
            self.statusBar().showMessage(
                f"박스 {hit.get('name') or hit.get('target') or ''} (event_id 없음)"
            )

    def save_all(self):
        targets = []
        if self.dirty_events:
            targets.append("events.json")
        if self.dirty_meta or self.dirty_events:
            targets.append("studio_config.json")
        if self.dirty_world:
            targets.append("world_data.json")
        if self.dirty_defs:
            targets.extend(("object_defs.json", "char_defs.json"))
        conflict = changed_files(ROOT, self._file_revisions, targets)
        if conflict:
            QMessageBox.warning(self, "다른 곳에서 먼저 저장했어요",
                "이 창을 연 뒤 다음 파일이 바뀌어 덮어쓰지 않았습니다.\n"
                + ", ".join(conflict) +
                "\n\n이 창의 수정은 그대로 남아 있어요. 필요한 대사·스텝을 복사해 둔 뒤 ‘다시 읽기’로 최신 파일을 열어 주세요.")
            return
        msgs = []
        if self.dirty_events:
            try:
                _save_events(self.events)
                self._file_revisions.update(take_revisions(ROOT, ("events.json",)))
                msgs.append("events.json")
            except Exception as e:
                QMessageBox.warning(self, "저장", f"events.json: {e}")
                return
        if self.dirty_meta or self.dirty_events:
            try:
                self.meta = _merge_discovered_progress(self.meta, self.events)
                _save_studio_config(self.meta)
                self._file_revisions.update(take_revisions(ROOT, ("studio_config.json",)))
                msgs.append("studio_config.json")
            except Exception as e:
                QMessageBox.warning(self, "저장", f"studio_config.json: {e}")
                return
        if self.dirty_world:
            try:
                _save_world_data(self.world_data)
                self._file_revisions.update(take_revisions(ROOT, ("world_data.json",)))
                msgs.append("world_data.json")
            except Exception as e:
                QMessageBox.warning(self, "저장", f"world_data.json: {e}")
                return
        if self.dirty_defs:
            try:
                from entity_defs import save_char_defs, save_object_defs

                save_object_defs(OBJ_ASSETS)
                save_char_defs(CHAR_ASSETS)
                self._file_revisions.update(take_revisions(ROOT, ("object_defs.json", "char_defs.json")))
                msgs.append("object_defs / char_defs")
            except Exception as e:
                QMessageBox.warning(self, "저장", f"defs: {e}")
                return
        if not msgs:
            self.statusBar().showMessage("바꿀 내용이 없습니다.")
            return
        self._clear_dirty()
        self._rebuild_tree()
        self.run_validate(silent=True)
        self.statusBar().showMessage("저장  " + " · ".join(msgs))

    def run_validate(self, silent=False):
        self.issues.clear()
        issues = []
        ids = []
        known = {str(eid) for sec in EVENT_SECTIONS for eid in (self.events.get(sec) or {})}
        for sec in EVENT_SECTIONS:
            for eid, ev in (self.events.get(sec) or {}).items():
                if not isinstance(ev, dict):
                    issues.append(f"{sec}/{eid}: 객체가 아님")
                    continue
                ids.append((sec, str(eid)))
                steps = ev.get("steps")
                if steps is None:
                    issues.append(f"{eid}: steps 없음")
                elif not isinstance(steps, list):
                    issues.append(f"{eid}: steps 가 배열이 아님")
                else:
                    for i, st in enumerate(steps):
                        if not isinstance(st, dict):
                            issues.append(f"{eid}[{i}]: 스텝이 객체가 아님")
                            continue
                        kind = str(st.get("type") or "").upper()
                        where = f"{eid}[{i + 1}번째 스텝]"
                        if not kind:
                            issues.append(f"{where}: 동작 종류(type)가 비어 있습니다.")
                        if kind == "CALL_EVENT":
                            to = str(st.get("target") or st.get("event_id") or "")
                            if to not in known:
                                issues.append(f"{where}: 호출할 이벤트가 없습니다 ({to or '미지정'}).")
                        if kind == "MAP":
                            to = str(st.get("target") or "")
                            if to not in self.world_data:
                                issues.append(f"{where}: 이동할 맵이 없습니다 ({to or '미지정'}).")
                mid = str(ev.get("map_id") or "")
                if mid and mid not in ("ALL", "__GLOBAL__", "") and mid not in (self.world_data or {}):
                    issues.append(f"{eid}: 없는 맵 {mid}")
        seen = {}
        for sec, eid in ids:
            if eid in seen:
                issues.append(f"중복 id {eid} ({seen[eid]} / {sec})")
            else:
                seen[eid] = sec
        if not issues:
            self.issues.addItem("문제 없음")
            if not silent:
                self.statusBar().showMessage("검증 통과")
            return
        for issue in issues:
            item = QListWidgetItem(issue)
            match = re.match(r"^([^:\[]+)(?:\[|:)", issue)
            if match and match[1] in known:
                item.setData(R_INDEX, match[1])
            self.issues.addItem(item)
        if not silent:
            self.statusBar().showMessage(f"이슈 {len(issues)}건")

    def _focus_validation_issue(self, item):
        eid = item.data(R_INDEX)
        if eid and not self._select_by_event_id(eid):
            self.search.clear()
            self.map_filter.setCurrentIndex(0)
            self.view_combo.setCurrentIndex(2)
            self._select_by_event_id(eid)

    def show_workflow_help(self):
        QMessageBox.information(self, "스튜디오 사용 도움말",
            "이야기 검수: ‘에피소드 읽기’에서 여러 장면의 대사를 이어 읽고, 대사를 두 번 눌러 고칩니다. "
            "NPC나 이벤트 박스 위치를 바꿀 때는 ‘Editor에서 위치 보기’(F6)를 누르세요.\n\n"
            "장면 검수: Shift+F5는 Godot, F5는 원본 Pygame. ‘바로 재생’은 장면을 즉시 열고, "
            "‘이벤트 박스 발동 검수’는 맵에 진입해 발동 조건과 터치 안내를 그대로 확인합니다. "
            "검수는 본편 저장과 기록을 바꾸지 않지만, ‘저장 후 재생’을 선택하면 편집한 원본 데이터는 저장됩니다.\n\n"
            "원본 JSON은 고급 편집칸입니다. 직접 입력했다면 다른 장면으로 이동하기 전에 ‘JSON 적용’을 누르세요.\n\n"
            "문제 찾기: ‘검증’을 누르고 항목을 두 번 클릭하면 해당 이벤트로 이동합니다. "
            "다른 창이나 GitHub 동기화로 파일이 바뀌었다면 ‘다시 읽기’로 최신판을 불러오세요.")

    def _selected_playable(self):
        sec, eid, ev = self._current_event()
        mid = ""
        pos = None
        stage_spec = ""
        items = self.tree.selectedItems()
        it = items[0] if items else None
        walk = it
        while walk is not None:
            if walk.data(0, R_KIND) == "progress":
                key = str(walk.data(0, R_STAGE) or "")
                val = walk.data(0, R_INDEX)
                if key:
                    stage_spec = f"{key}={val}"
                break
            walk = walk.parent()
        if isinstance(ev, dict):
            mid = str(ev.get("work_map") or ev.get("map_id") or "")
            if mid not in self.world_data:
                mid = ""
        shown_map = str(self.map_filter.currentData() or "")
        boxes = self._world_boxes_for(eid)
        if boxes:
            pick = boxes[0]
            for b in boxes:
                if shown_map and b.get("map") == shown_map:
                    pick = b
                    break
                if mid and b.get("map") == mid:
                    pick = b
            mid = str(pick.get("map") or mid)
            if pick.get("pos"):
                pos = pick.get("pos")
        return eid, mid, pos, stage_spec

    def select_playable(self, event_id: str, *, map_hint=""):
        want = str(event_id or "").strip()
        mid = str(map_hint or "").strip()
        if mid:
            idx = self.map_filter.findData(mid)
            if idx >= 0:
                self.map_filter.setCurrentIndex(idx)
            self.map_view.set_view(mid, None, want)
        if want and not self._select_by_event_id(want):
            self.search.clear()
            self.map_filter.setCurrentIndex(0)
            self.view_combo.setCurrentIndex(2)
            if not self._select_by_event_id(want):
                self.statusBar().showMessage(f"이벤트를 찾지 못했습니다: {want} · 다른 창에서 먼저 저장하세요.")

    def jump_to_game(self):
        eid, _mid, _pos, stage_spec = self._selected_playable()
        if not eid:
            QMessageBox.information(self, "재생", "이벤트를 선택하세요.")
            return
        if self.dirty:
            if QMessageBox.question(self, "재생", "저장하지 않은 내용이 있습니다. 저장하고 재생할까요?") == QMessageBox.StandardButton.Yes:
                self.save_all()
        args = ["--story-jump", eid]
        if stage_spec:
            args.extend(["--story-stage", stage_spec])
        try:
            launch_pc_tool("main.py", args)
            msg = f"게임 실행: {eid}"
            if stage_spec:
                msg += f"  {stage_spec}"
            self.statusBar().showMessage(msg + "  (세이브 파일은 덮지 않음)")
        except Exception as e:
            QMessageBox.warning(self, "재생", str(e))

    def _godot_preview_dialog(self, eid, mid, pos, stage):
        from tools.godot_preview import AUTO_BOX, preview_box, stage_assignments
        dialog = QDialog(self)
        dialog.setWindowTitle("Godot 장면 검수")
        dialog.setMinimumWidth(480)
        layout = QVBoxLayout(dialog)
        _sec, _id, event = self._find_event(eid)
        caption = QLabel(f"{(event or {}).get('title') or eid}  ({eid})")
        caption.setWordWrap(True)
        layout.addWidget(caption)
        explanation = QLabel("본편 저장과 미니게임 기록에는 영향이 없습니다.")
        explanation.setWordWrap(True)
        layout.addWidget(explanation)
        form = QFormLayout()
        rooms = QComboBox()
        rooms.addItem("이벤트 기본 맵", "")
        for key in sorted(self.world_data):
            rooms.addItem(key, key)
        rooms.setCurrentIndex(max(0, rooms.findData(mid)))
        initial_room = rooms.currentIndex()
        initial_xy = f"{round(pos[0])}, {round(pos[1])}" if pos else ""
        xy = QLineEdit(initial_xy)
        mode = QComboBox()
        mode.setObjectName("godotPreviewMode")
        mode.addItem("장면 바로 재생", False)
        flags = QPlainTextEdit(stage)
        flags.setMaximumHeight(72)
        flags.setPlaceholderText("선택 사항: 한 줄에 변수=값 (예: progress_bullfrog_win=2)")
        form.addRow("시작 맵", rooms)
        form.addRow("검수 방식", mode)
        form.addRow("시작 좌표 X, Y", xy)
        form.addRow("테스트 진행 조건", flags)
        layout.addLayout(form)
        note = QLabel()
        note.setWordWrap(True)
        layout.addWidget(note)

        def current_box():
            entry = event or {}
            default_map = str(entry.get("work_map", entry.get("map_id", "bg_jjangpu")))
            selected = str(rooms.currentData() or default_map)
            return preview_box(self.world_data, eid, selected if selected in self.world_data else "bg_jjangpu")

        def mode_note():
            box = current_box()
            if mode.currentData() and box:
                how = ("박스에 들어가면 자동으로 발동합니다." if box in AUTO_BOX else
                       "박스 안에서 안내 아이콘이나 박스를 한 번 누르면 발동합니다.")
                note.setText(how + " 실제 조건을 못 맞추면 발동하지 않습니다. 박스 밖에서 접근해 보려면 시작 좌표를 바꾸세요.")
                xy.setPlaceholderText("비워 두면 박스 안의 걸을 수 있는 위치")
            else:
                tip = ("이 맵에 연결된 이벤트 박스가 없어 장면만 바로 재생할 수 있습니다." if not box else
                       "‘바로 재생’은 발동 조건을 건너뛰고 선택한 장면을 즉시 엽니다.")
                note.setText(tip + " 테스트 진행 조건은 이번 검수에만 적용됩니다.")
                xy.setPlaceholderText("비워 두면 해당 맵의 기본 위치")

        def change_map(_index=-1, reset_xy=True):
            if reset_xy:
                xy.clear()
            was_box = bool(mode.currentData())
            mode.blockSignals(True)
            if mode.count() > 1:
                mode.removeItem(1)
            if current_box():
                mode.addItem("이벤트 박스 발동 검수", True)
                mode.setCurrentIndex(1 if was_box else 0)
            mode.blockSignals(False)
            mode_note()

        rooms.currentIndexChanged.connect(change_map)
        def change_mode(_index):
            if not xy.isModified():
                if bool(mode.currentData()):
                    xy.clear()
                elif rooms.currentIndex() == initial_room and not xy.text():
                    xy.setText(initial_xy)
            mode_note()

        mode.currentIndexChanged.connect(change_mode)
        change_map(reset_xy=False)
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        buttons.button(QDialogButtonBox.StandardButton.Ok).setText("저장 후 재생" if self.dirty else "Godot에서 재생")
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText("취소")
        result = []

        def accept():
            try:
                raw_xy = xy.text().strip()
                point = None
                if raw_xy:
                    if not re.fullmatch(r"[+-]?\d+\s*,\s*[+-]?\d+", raw_xy):
                        raise ValueError("좌표는 X, Y 형식으로 쓰거나 비워 두세요. 예: 640, 2112")
                    point = tuple(int(n) for n in raw_xy.split(","))
                stage_assignments(flags.toPlainText())
            except ValueError as e:
                QMessageBox.warning(dialog, "검수 입력 확인", str(e))
                return
            result.append((str(rooms.currentData() or ""), point, flags.toPlainText(), bool(mode.currentData())))
            dialog.accept()

        buttons.accepted.connect(accept)
        buttons.rejected.connect(dialog.reject)
        layout.addWidget(buttons)
        return result[0] if dialog.exec() == QDialog.DialogCode.Accepted and result else None

    def jump_to_godot(self):
        eid, mid, pos, stage = self._selected_playable()
        if not eid:
            QMessageBox.information(self, "Godot 장면 검수", "왼쪽 목록이나 지도에서 검수할 이벤트를 먼저 고르세요.")
            return
        choice = self._godot_preview_dialog(eid, mid, pos, stage)
        if choice is None:
            return
        if self.dirty:
            self.save_all()
            if self.dirty:
                return
        try:
            from tools.godot_preview import launch_preview
            launch_preview(eid, *choice)
            self.statusBar().showMessage(f"Godot 검수 중: {eid}  (본편 저장·기록은 변경하지 않음)")
        except Exception as e:
            QMessageBox.warning(self, "Godot 장면 검수", str(e))

    def open_episode_reading(self):
        dialog = QDialog(self)
        dialog.setWindowTitle("에피소드 읽기 · 대사 검수")
        dialog.resize(860, 640)
        layout = QVBoxLayout(dialog)
        info = QLabel("장면을 이야기 순서로 읽으세요. ‘순서 자유’는 플레이 순서를 뜻하지 않습니다. 대사를 두 번 누르면 수정합니다.")
        info.setWordWrap(True)
        layout.addWidget(info)
        chapters = QComboBox()
        readable = [c for c in self.meta.get("chapters", []) if isinstance(c, dict)]
        for index, chapter in enumerate(readable):
            chapters.addItem(chapter.get("title") or chapter.get("id"), index)
        layout.addWidget(chapters)
        tree = QTreeWidget()
        tree.setHeaderLabels(["장면 / 화자", "대사 (두 번 눌러 수정)"])
        tree.setColumnWidth(0, 255)
        tree.setWordWrap(True)
        layout.addWidget(tree, 1)
        setup = QHBoxLayout()
        layout.addLayout(setup)
        hint = QLabel("대사와 읽는 순서는 완료 후 Studio에서 저장하세요. 읽는 순서를 바꿔도 게임 진행 순서는 그대로입니다.")
        layout.addWidget(hint)

        def current_chapter():
            index = chapters.currentData()
            return readable[index] if isinstance(index, int) else None

        def populate(keep_group=None, keep_event=None):
            tree.clear()
            chapter = current_chapter() or {}
            restore = None
            for group_index, group in enumerate(chapter.get("reading", [])):
                label = str(group.get("title") or "장면")
                if group.get("unordered"):
                    label += " (순서 자유)"
                if group.get("note"):
                    label += " · " + str(group["note"])
                parent = QTreeWidgetItem(tree, [label])
                parent.setData(0, R_STAGE, group_index)
                if keep_group == group_index:
                    restore = parent
                for event_index, eid in enumerate(group.get("events", [])):
                    _section, _id, ev = self._find_event(eid)
                    if ev is None:
                        node = QTreeWidgetItem(parent, [str(eid), "연결된 이벤트 없음"])
                    else:
                        node = QTreeWidgetItem(parent, [ev.get("title") or eid])
                    node.setData(0, R_INDEX, eid)
                    node.setData(0, R_STAGE, event_index)
                    if (keep_group, keep_event) == (group_index, event_index):
                        restore = node
                    for path, line in dialogue_lines((ev or {}).get("steps", [])):
                        who = str(line.get("who") or line.get("name") or "나레이션")
                        who = self._reader_speaker(who)
                        row = QTreeWidgetItem(node, [who, line.get("text", "")])
                        row.setData(0, R_INDEX, eid)
                        row.setData(0, R_LIST, list(path))
                        row.setToolTip(1, line.get("text", ""))
                    node.setExpanded(True)
                parent.setExpanded(True)
            if not tree.topLevelItemCount():
                QTreeWidgetItem(tree, ["읽기 묶음이 없습니다. ‘묶음 추가’로 시작하세요."])
            if restore is not None:
                tree.setCurrentItem(restore)

        def selected_indices():
            item = tree.currentItem()
            if item is None:
                return None, None
            if item.data(0, R_LIST) is not None:
                item = item.parent()
            parent = item.parent()
            if parent is None:
                return item.data(0, R_STAGE), None
            return parent.data(0, R_STAGE), item.data(0, R_STAGE)

        def add_group():
            chapter = current_chapter()
            if chapter is None:
                return
            title, accepted = QInputDialog.getText(dialog, "읽기 묶음 추가", "묶음 이름 (예: 앞마당에서 단서 찾기)")
            if not accepted or not title.strip():
                return
            order_type, accepted = QInputDialog.getItem(dialog, "읽기 순서", "이 묶음의 장면을 플레이하는 순서",
                                                          ["정해진 순서", "자유로운 순서"], 0, False)
            if not accepted:
                return
            groups = chapter.setdefault("reading", [])
            groups.append({"title": title.strip(), "events": [], "unordered": order_type == "자유로운 순서"})
            self._mark_dirty("meta")
            populate(len(groups) - 1)

        def add_scene():
            chapter = current_chapter()
            group, _scene = selected_indices()
            if chapter is None or group is None:
                hint.setText("장면을 넣을 묶음을 먼저 고르세요.")
                return
            entries = [(f"{event.get('title') or eid}  [{eid}]", eid)
                       for section in EVENT_SECTIONS for eid, event in self.events.get(section, {}).items()
                       if isinstance(event, dict)]
            if not entries:
                return
            by_label = dict(entries)
            label, accepted = QInputDialog.getItem(dialog, "기존 장면 추가", "제목 또는 이벤트 ID",
                                                    sorted(by_label), 0, True)
            eid = by_label.get(label)
            if not accepted or not eid:
                return
            events = chapter["reading"][group]["events"]
            if eid not in events:
                events.append(eid)
                self._mark_dirty("meta")
            populate(group, events.index(eid))

        def move(delta):
            chapter = current_chapter()
            group, scene = selected_indices()
            if chapter is None or group is None:
                return
            seq, old = (chapter["reading"], group) if scene is None else (chapter["reading"][group]["events"], scene)
            new = old + delta
            if 0 <= new < len(seq):
                seq[old], seq[new] = seq[new], seq[old]
                self._mark_dirty("meta")
                populate(new if scene is None else group, None if scene is None else new)

        def remove_scene():
            chapter = current_chapter()
            group, scene = selected_indices()
            if chapter is None or group is None:
                return
            if scene is None:
                prompt = "이 묶음을 읽기 목록에서 빼겠어요? 원본 이벤트는 남습니다."
                if QMessageBox.question(dialog, "읽기 목록에서만 빼기", prompt) != QMessageBox.StandardButton.Yes:
                    return
                chapter["reading"].pop(group)
                populate()
            else:
                chapter["reading"][group]["events"].pop(scene)
                populate(group)
            self._mark_dirty("meta")

        for label, action in (("묶음 추가", add_group), ("기존 장면 추가", add_scene),
                              ("↑", lambda: move(-1)), ("↓", lambda: move(1)),
                              ("읽기 목록에서 빼기", remove_scene)):
            button = QPushButton(label)
            button.clicked.connect(action)
            setup.addWidget(button)
        setup.addStretch(1)

        def edit_line(item, _column):
            path = item.data(0, R_LIST)
            eid = item.data(0, R_INDEX)
            if not path:
                return
            _sec, _eid, ev = self._find_event(eid)
            line = ev.get("steps", [])
            for part in path:
                line = line[part]
            edit = QDialog(dialog)
            edit.setWindowTitle("대사 수정 · " + item.text(0))
            form = QVBoxLayout(edit)
            memo = QPlainTextEdit(line.get("text", ""))
            form.addWidget(memo)
            box = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
            box.button(QDialogButtonBox.StandardButton.Ok).setText("반영")
            box.button(QDialogButtonBox.StandardButton.Cancel).setText("취소")
            box.accepted.connect(edit.accept)
            box.rejected.connect(edit.reject)
            form.addWidget(box)
            if edit.exec() == QDialog.DialogCode.Accepted and memo.toPlainText() != line["text"]:
                line["text"] = memo.toPlainText()
                self._mark_dirty()
                item.setText(1, line["text"])
                item.setToolTip(1, line["text"])

        def select_scene():
            item = tree.currentItem()
            eid = item.data(0, R_INDEX) if item else ""
            if eid:
                dialog.accept()
                self._rebuild_tree(keep_id=eid)
                self.select_playable(eid)

        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Close)
        buttons.button(QDialogButtonBox.StandardButton.Close).setText("닫기")
        open_scene = buttons.addButton("선택한 장면 편집", QDialogButtonBox.ButtonRole.ActionRole)
        open_scene.clicked.connect(select_scene)
        buttons.rejected.connect(dialog.reject)
        layout.addWidget(buttons)
        chapters.currentIndexChanged.connect(lambda _index: populate())
        tree.itemDoubleClicked.connect(edit_line)
        _sec, event_id, _ev = self._current_event()
        for i, chapter in enumerate(readable):
            if any(event_id in g.get("events", []) for g in chapter.get("reading", [])):
                chapters.setCurrentIndex(i)
                break
        populate()
        dialog.exec()
        if self.dirty:
            _, event_id, _ = self._current_event()
            self._rebuild_tree(keep_id=event_id)

    @staticmethod
    def _reader_speaker(who):
        if who == "player":
            return "주인공"
        if who in ("fairy1", "flower_fairy1_1"):
            return "들꽃요정"
        from char_behavior import get_char_ui_name
        return ", ".join(get_char_ui_name(part.strip()) for part in who.split(","))

    def receive_navigation(self, request):
        if self._f_script.document().isModified():
            self.statusBar().showMessage("장면 이동 대기 · 먼저 ‘JSON 적용’을 누르세요.")
            return False
        newer = changed_files(ROOT, self._file_revisions, SHARED_FILES)
        if newer and not self.dirty:
            self.reload()
        self.select_playable(request.get("event", ""), map_hint=request.get("map", ""))
        if newer and self.dirty:
            self.statusBar().showMessage("다른 창의 변경이 있습니다. 현재 수정은 유지했습니다.")
        return True

    def open_map_editor(self):
        eid, mid, pos, _stage = self._selected_playable()
        boxes = [b for b in self._world_boxes_for(eid) if b.get("map") == mid]
        pick = next((b for b in boxes if b.get("pos") == pos), boxes[0] if boxes else {})
        request = {"map": mid if mid != "__GLOBAL__" else "", "event": eid,
                   "target": pick.get("target", ""), "instance": pick.get("instance", ""),
                   "cam": f"{int(pos[0])},{int(pos[1])}" if pos else ""}
        args = [x for key, value in request.items() if value for x in ("--" + key, value)]
        try:
            existing = relay(ROOT, "editor", **request)
            if not existing:
                launch_pc_tool("editor.py", args)
            self.statusBar().showMessage("Editor에서 위치 보기: " + (eid or mid or "현재 맵"))
        except Exception as e:
            QMessageBox.warning(self, "맵 에디터", str(e))

    def _confirm(self, msg) -> bool:
        return QMessageBox.question(self, "확인", msg) == QMessageBox.StandardButton.Yes

    def open_event_flow(self):
        """트리에서 고른 이벤트의 분기 그림을 별 창으로 연다."""
        _sec, eid, ev = self._current_event()
        if not eid or not isinstance(ev, dict):
            QMessageBox.information(self, "시각화", "이벤트를 선택하세요.")
            return
        if self._flow_dlg is None:
            self._flow_dlg = EventFlowDialog(self)
        self._flow_dlg.show_event(eid, push=False)
        self._flow_dlg.show()
        self._flow_dlg.raise_()
        self._flow_dlg.activateWindow()

    def _select_event_step(self, eid, index) -> bool:
        """시각화 노드 클릭 → 왼쪽 트리에서 그 스텝을 고른다."""
        if not self._select_by_event_id(eid):
            return False
        items = self.tree.selectedItems()
        if not items:
            return False
        ev_item = items[0]
        if ev_item.data(0, R_KIND) != "event":
            return False
        for i in range(ev_item.childCount()):
            child = ev_item.child(i)
            if child.data(0, R_KIND) == "script" and child.data(0, R_INDEX) == index:
                self.tree.setCurrentItem(child)
                self.tree.scrollToItem(child, QAbstractItemView.ScrollHint.EnsureVisible)
                return True
        return False

    def closeEvent(self, ev):
        if self.dirty:
            if not self._confirm("저장하지 않은 내용이 있습니다. 닫을까요?"):
                ev.ignore()
                return
        super().closeEvent(ev)


def main():
    select_id = consume_argv_option("--select", "--story-select")
    map_hint = consume_argv_option("--map")
    app = QApplication(sys.argv)
    win = StudioWindow()
    if select_id or map_hint:
        win.select_playable(select_id, map_hint=map_hint)
    win.show()
    inbox = start_inbox(ROOT, "studio")
    if inbox:
        pending = None
        def check_navigation():
            nonlocal pending
            if app.activeModalWidget() is not None:
                return
            request = inbox.poll() or pending
            if request is not None:
                if win.isMinimized():
                    win.showNormal()
                else:
                    win.show()
                win.raise_()
                win.activateWindow()
                pending = None if win.receive_navigation(request) else request
        timer = QTimer(win)
        timer.timeout.connect(check_navigation)
        timer.start(300)
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
