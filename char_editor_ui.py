"""에디터: char_defs 타입 기본값 / 맵 NPC 인스턴스 설정 모달."""
from __future__ import annotations

import copy
import json
import re

import pygame

from typing import Any, Callable, Dict, List, Optional, Tuple

import editor_text as ed_txt


ROW_H = 38
BOOL_OPTS = [("Yes", "true"), ("No", "false")]
BEHAVIOR_OPTS = [
    ("idle", "idle"),
    ("randomwalk", "randomwalk"),
    ("randomplay", "randomplay"),
    ("patrol", "patrol"),
    ("follow", "follow"),
    ("flee", "flee"),
    ("frozen", "frozen"),
]
DEFAULT_BIND_SLOTS = 3
DEFAULT_TALK_LINES = 4
DEFAULT_PROGRESS_RULES = 4
MAX_EXPAND_SLOTS = 32
# 하위 호환 별칭
BIND_SLOT_COUNT = DEFAULT_BIND_SLOTS
TALK_LINE_COUNT = DEFAULT_TALK_LINES
PROGRESS_RULE_COUNT = DEFAULT_PROGRESS_RULES
VISIBLE_OPTS = [("—", ""), ("Yes", "true"), ("No", "false")]
ENTITY_FX_MODE_OPTS = [("—", ""), ("off", "off"), ("pulse", "pulse"), ("tint", "tint")]
ANIM_MODE_OPTS = [("—", ""), ("hold", "hold"), ("once", "once")]
DIR_OPTS = [("—", ""), ("left", "left"), ("right", "right")]
YSORT_OPTS = [("—", ""), ("ground", "ground"), ("visual", "visual")]
SHEAR_ON_OPTS = [("—", ""), ("On", "true"), ("Off", "false")]
# 맵 루트 field — 비우면 CONFIG 전역 기본 (FIELD_PERSPECTIVE_DEFAULT_ON / TILT_SHEAR_ENABLED)
MAP_FIELD_ON_OPTS = [("CONFIG 기본", ""), ("On", "true"), ("Off", "false")]
# reverse_tilt: CONFIG 상속 없음. Off=위→오른쪽(기본), On=위→왼쪽
MAP_REVERSE_TILT_OPTS = [("Off (기본)", ""), ("On (반대방향)", "true")]
# 맵 ambient SCREEN_FX — Off 가 기본(키 없음). On 이면 screen_fx[kind] 저장.
MAP_FX_ON_OPTS = [("Off", "false"), ("On", "true")]
MAP_CLOUD_DIR_OPTS = [
    ("RANDOM", "RANDOM"),
    ("SE", "SE"),
    ("SW", "SW"),
    ("NE", "NE"),
    ("NW", "NW"),
]
MAP_TONE_PRESET_OPTS = [
    ("warm", "warm"),
    ("cool", "cool"),
    ("neutral", "neutral"),
    ("custom", "custom"),
]
MAP_MUSIC_LOOP_OPTS = [("On", "true"), ("Off", "false")]
DEFAULT_PRESENCE_TARGETS = 3

# 에디터 맵 field 모달 — BGM 미리듣기용 MusicManager (게임과 동일 라이브러리/재생 경로)
_editor_music_mgr = None


def _ensure_editor_music_mgr():
    """pygame.mixer + MusicManager 를 한 번만 준비. 실패 시 None."""
    global _editor_music_mgr
    try:
        if not pygame.mixer.get_init():
            pygame.mixer.init(frequency=44100, size=-16, channels=2, buffer=2048)
    except Exception as e:
        print(f"[EDITOR MUSIC] mixer init failed: {e}")
        return None
    if _editor_music_mgr is None:
        try:
            from engine import MusicManager

            _editor_music_mgr = MusicManager()
        except Exception as e:
            print(f"[EDITOR MUSIC] MusicManager init failed: {e}")
            return None
    return _editor_music_mgr


def _editor_preview_map_music(fields: dict | None) -> bool:
    """모달 fields 의 map_music / loop / volume 으로 BGM 미리듣기.
    queue_after_current=False — 에디터에서는 즉시 교체."""
    mgr = _ensure_editor_music_mgr()
    if mgr is None:
        return False
    f = fields or {}
    name = str(f.get("map_music") or "").strip()
    if not name:
        print("[EDITOR MUSIC] 트랙 미선택 — music 드롭다운에서 곡을 고르세요")
        return False
    loop_b = _parse_opt_bool(f.get("map_music_loop"))
    loop = True if loop_b is None else bool(loop_b)
    vol = None
    vol_s = str(f.get("map_music_volume") or "").strip()
    if vol_s:
        try:
            vol = max(0.0, min(1.0, float(vol_s)))
        except (TypeError, ValueError):
            vol = None
    ok = bool(
        mgr.play(
            name,
            fade_in_ms=0,
            loop=loop,
            volume=vol,
            queue_after_current=False,
        )
    )
    if ok:
        print(f"[EDITOR MUSIC] preview: {name} (loop={loop}, vol={vol})")
    return ok


def _editor_stop_map_music_preview() -> None:
    """맵 field 모달 BGM 미리듣기 즉시 정지."""
    mgr = _editor_music_mgr
    if mgr is None:
        return
    try:
        mgr.end_now()
    except Exception:
        try:
            mgr.stop(fade_out_ms=0)
        except Exception:
            pass


def _map_music_track_opts() -> list:
    """맵 기본 BGM 드롭다운 — (표시명, 키). 비움 = BGM 없음."""
    opts = [("— (없음)", "")]
    try:
        from data import iter_music_assets

        for mid, _fn, title in iter_music_assets():
            lab = str(title or mid).strip() or mid
            if lab != mid:
                lab = f"{lab} [{mid}]"
            opts.append((lab[:40], mid))
    except Exception:
        pass
    return opts


def _ui_font_dropdown_opts() -> list:
    try:
        from data import UI_FONT_FILES

        keys = sorted((UI_FONT_FILES or {}).keys())
    except Exception:
        keys = ["default"]
    return [("—", "")] + [(k, k) for k in keys]


def _object_text_label_rows(prefix: str, *, allow_fallback: bool = False) -> list:
    rows = [
        ("── 오브젝트 표시 글자 — 발 기준 offset ──", f"{prefix}hint_text_label", "hint"),
        ("  표시 글자", f"{prefix}text", "text"),
        ("  폰트", f"{prefix}font", "dropdown", _ui_font_dropdown_opts()),
        ("  글자 크기", f"{prefix}size", "text"),
        ("  X offset (발 기준, +는 오른쪽)", f"{prefix}offset_x", "text"),
        ("  Y offset (발 기준, +는 아래)", f"{prefix}offset_y", "text"),
    ]
    if allow_fallback:
        rows.append(("  ※ 비운 칸은 object_defs 타입 기본값 사용", f"{prefix}hint_text_label_fb", "hint"))
    return rows


def _object_text_label_to_fields(spec: dict, fields: dict, prefix: str) -> None:
    s = dict(spec or {})
    fields[f"{prefix}text"] = str(s.get("text") or "")
    fields[f"{prefix}font"] = str(s.get("font") or "")
    fields[f"{prefix}size"] = "" if s.get("size") is None else str(s.get("size"))
    fields[f"{prefix}offset_x"] = "" if s.get("offset_x") is None else str(s.get("offset_x"))
    fields[f"{prefix}offset_y"] = "" if s.get("offset_y") is None else str(s.get("offset_y"))


def _object_text_label_from_fields(fields: dict, prefix: str, *, allow_partial: bool = False) -> dict | None:
    out = {}
    text = str(fields.get(f"{prefix}text") or "").strip()
    font = str(fields.get(f"{prefix}font") or "").strip()
    size = str(fields.get(f"{prefix}size") or "").strip()
    ox = str(fields.get(f"{prefix}offset_x") or "").strip()
    oy = str(fields.get(f"{prefix}offset_y") or "").strip()
    if text:
        out["text"] = text
    if font:
        out["font"] = font
    if size:
        out["size"] = int(float(size))
    if ox:
        out["offset_x"] = float(ox)
    if oy:
        out["offset_y"] = float(oy)
    if not out:
        return None
    if not allow_partial and not out.get("text"):
        return None
    return out


def _scoreboard_style_rows(prefix: str, *, allow_fallback: bool = False) -> list:
    rows = [
        ("── 전광판 표시 ──", f"{prefix}hint", "hint"),
        ("  이미지 사용", f"{prefix}use_image", "dropdown", BOOL_OPTS),
        ("  크기 배율", f"{prefix}zoom", "text"),
        ("  투명도 0~255", f"{prefix}alpha", "text"),
        ("  좌상단 글자 표시", f"{prefix}show_corner_label", "dropdown", BOOL_OPTS),
        ("  좌상단 글자(비우면 없음)", f"{prefix}corner_label", "text"),
        ("  테두리색 R,G,B", f"{prefix}border_color", "color"),
        ("  내부색 R,G,B", f"{prefix}fill_color", "color"),
    ]
    if allow_fallback:
        rows.append(("  ※ 비운 칸은 object_defs 타입 기본값 사용", f"{prefix}hint_fb", "hint"))
    return rows


def _scoreboard_style_to_fields(zoom, style, fields: dict, prefix: str) -> None:
    s = dict(style or {})
    fields[f"{prefix}zoom"] = "" if zoom is None else str(zoom)
    fields[f"{prefix}use_image"] = _opt_bool_field(s.get("use_image"), "")
    fields[f"{prefix}alpha"] = "" if s.get("alpha") is None else str(s.get("alpha"))
    fields[f"{prefix}show_corner_label"] = _opt_bool_field(s.get("show_corner_label"), "")
    fields[f"{prefix}corner_label"] = str(s.get("corner_label") or "")
    fields[f"{prefix}border_color"] = "" if s.get("border_color") is None else ",".join(str(int(v)) for v in (s.get("border_color") or [])[:3])
    fields[f"{prefix}fill_color"] = "" if s.get("fill_color") is None else ",".join(str(int(v)) for v in (s.get("fill_color") or [])[:3])


def _scoreboard_style_from_fields(fields: dict, prefix: str, *, allow_partial: bool = False):
    zoom_s = str(fields.get(f"{prefix}zoom") or "").strip()
    out = {}
    for k in ("use_image", "show_corner_label"):
        v = str(fields.get(f"{prefix}{k}") or "").strip().lower()
        if v in ("true", "1", "yes"):
            out[k] = True
        elif v in ("false", "0", "no"):
            out[k] = False
    corner_label = str(fields.get(f"{prefix}corner_label") or "").strip()
    if corner_label:
        out["corner_label"] = corner_label
    a = str(fields.get(f"{prefix}alpha") or "").strip()
    if a:
        out["alpha"] = int(float(a))
    for k in ("border_color", "fill_color"):
        raw = str(fields.get(f"{prefix}{k}") or "").strip()
        if raw:
            out[k] = [int(float(x.strip())) for x in raw.split(",")[:3]]
    zoom = float(zoom_s) if zoom_s else None
    if not allow_partial and zoom is None and not out:
        return None, None
    return zoom, out or None


def _tune_value_modal_rows(prefix: str) -> list:
    """TUNE 스텝과 동일 필드 — prefix 예: player_, tgt1_."""
    p = str(prefix or "")
    return [
        (f"sprite_tilt (0~1, 비우면 유지)", f"{p}sprite_tilt", "text"),
        (f"height (px, 비우면 유지)", f"{p}height", "text"),
        (f"ysort (비우면 유지)", f"{p}ysort", "dropdown", YSORT_OPTS),
        (f"layer (비우면 유지)", f"{p}layer", "text"),
        (f"visible (비우면 유지)", f"{p}visible", "dropdown", VISIBLE_OPTS),
        (f"alpha (0~255, 비우면 유지)", f"{p}alpha", "text"),
        (f"anim (비우면 유지)", f"{p}anim", "text"),
        (f"dir (비우면 유지)", f"{p}dir", "dropdown", DIR_OPTS),
    ]


def _tune_fields_from_patch(patch: dict, fields: dict, prefix: str) -> None:
    p = dict(patch or {})
    fields[f"{prefix}sprite_tilt"] = "" if p.get("sprite_tilt") is None else str(p.get("sprite_tilt"))
    fields[f"{prefix}height"] = "" if p.get("height") is None else str(p.get("height"))
    fields[f"{prefix}ysort"] = str(p.get("ysort") or "")
    fields[f"{prefix}layer"] = "" if p.get("layer") is None else str(p.get("layer"))
    fields[f"{prefix}visible"] = _opt_bool_field(p.get("visible"), "")
    fields[f"{prefix}alpha"] = "" if p.get("alpha") is None else str(p.get("alpha"))
    fields[f"{prefix}anim"] = str(p.get("anim") or p.get("state") or "")
    d = str(p.get("dir") or p.get("face") or "").strip().lower()
    fields[f"{prefix}dir"] = d if d in ("left", "right") else ""


def _tune_patch_from_fields(fields: dict, prefix: str) -> dict:
    from flow import build_tune_patch_from_dict

    raw = {
        "sprite_tilt": fields.get(f"{prefix}sprite_tilt"),
        "height": fields.get(f"{prefix}height"),
        "ysort": fields.get(f"{prefix}ysort"),
        "layer": fields.get(f"{prefix}layer"),
        "visible": fields.get(f"{prefix}visible"),
        "alpha": fields.get(f"{prefix}alpha"),
        "anim": fields.get(f"{prefix}anim"),
        "dir": fields.get(f"{prefix}dir"),
    }
    return build_tune_patch_from_dict(raw)


def _field_screen_from_patch(patch: dict, fields: dict) -> None:
    p = dict(patch or {})
    fields["field_tilt_target"] = "" if p.get("tilt_target") is None else str(p.get("tilt_target"))
    fields["field_shear_on"] = _opt_bool_field(p.get("shear_on"), "")
    fields["field_shear_strength"] = "" if p.get("shear_strength") is None else str(p.get("shear_strength"))
    fields["field_shear_max_px"] = "" if p.get("shear_max_px") is None else str(p.get("shear_max_px"))


def _field_screen_to_patch(fields: dict) -> dict:
    from flow import build_field_patch_from_dict

    return build_field_patch_from_dict(
        {
            "tilt_target": fields.get("field_tilt_target"),
            "shear_on": fields.get("field_shear_on"),
            "shear_strength": fields.get("field_shear_strength"),
            "shear_max_px": fields.get("field_shear_max_px"),
        }
    )


def _map_sfx_str(val, default="") -> str:
    if val is None:
        return default
    return str(val).strip()


def _map_sfx_rgb_str(val, default="") -> str:
    if val is None:
        return default
    if isinstance(val, (list, tuple)) and len(val) >= 3:
        try:
            return f"{int(val[0])},{int(val[1])},{int(val[2])}"
        except (TypeError, ValueError):
            return default
    s = str(val).strip()
    return s if s else default


def _map_sfx_block_on(block) -> bool:
    """screen_fx[kind] 블록이 켜져 있는지. 키 자체가 없으면 False, on 생략이면 True."""
    if not isinstance(block, dict):
        return False
    if "on" not in block:
        return True
    v = block.get("on")
    if isinstance(v, str):
        return v.strip().lower() in ("1", "true", "t", "yes", "y", "on")
    return bool(v)


def map_field_defaults_to_fields(field: dict) -> dict:
    """world_data[map].field → 에디터 필드. tilt/shear 키 없음 = CONFIG 기본."""
    f = field if isinstance(field, dict) else {}
    fields = {
        "map_tilt_on": _opt_bool_field(f.get("tilt_on"), ""),
        "map_shear_on": _opt_bool_field(f.get("shear_on"), ""),
        # reverse_tilt 생략/빈칸 = Off(정상 방향)
        "map_reverse_tilt": _opt_bool_field(f.get("reverse_tilt"), ""),
    }
    sfx = f.get("screen_fx") if isinstance(f.get("screen_fx"), dict) else {}

    cloud = sfx.get("cloud") if isinstance(sfx.get("cloud"), dict) else None
    fields["map_cloud_on"] = "true" if _map_sfx_block_on(cloud) else "false"
    c = cloud or {}
    fields["map_cloud_dir"] = _map_sfx_str(c.get("dir"), "RANDOM") or "RANDOM"
    fields["map_cloud_speed"] = _map_sfx_str(c.get("speed"), "")
    fields["map_cloud_freq"] = _map_sfx_str(c.get("freq", c.get("frequency")), "")
    fields["map_cloud_grid_cell"] = _map_sfx_str(c.get("grid_cell"), "")
    fields["map_cloud_grid_jitter"] = _map_sfx_str(c.get("grid_jitter"), "")
    fields["map_cloud_grid_max"] = _map_sfx_str(c.get("grid_max"), "")

    rain = sfx.get("rain") if isinstance(sfx.get("rain"), dict) else None
    fields["map_rain_on"] = "true" if _map_sfx_block_on(rain) else "false"
    r = rain or {}
    fields["map_rain_density"] = _map_sfx_str(r.get("density"), "")
    fields["map_rain_speed"] = _map_sfx_str(r.get("speed"), "")
    fields["map_rain_angle"] = _map_sfx_str(r.get("angle"), "")
    fields["map_rain_len"] = _map_sfx_str(r.get("drop_len"), "")
    fields["map_rain_alpha"] = _map_sfx_str(r.get("alpha", r.get("rain_alpha")), "")
    fields["map_rain_color"] = _map_sfx_rgb_str(r.get("color"), "")

    vig = sfx.get("vignette") if isinstance(sfx.get("vignette"), dict) else None
    fields["map_vignette_on"] = "true" if _map_sfx_block_on(vig) else "false"
    v = vig or {}
    fields["map_vignette_strength"] = _map_sfx_str(v.get("strength"), "")
    fields["map_vignette_size"] = _map_sfx_str(v.get("size", v.get("inner")), "")
    fields["map_vignette_softness"] = _map_sfx_str(v.get("softness"), "")
    fields["map_vignette_color"] = _map_sfx_rgb_str(v.get("color"), "")

    tone = sfx.get("tone") if isinstance(sfx.get("tone"), dict) else None
    fields["map_tone_on"] = "true" if _map_sfx_block_on(tone) else "false"
    t = tone or {}
    preset = _map_sfx_str(t.get("preset", t.get("tone")), "warm") or "warm"
    fields["map_tone_preset"] = preset if preset in ("warm", "cool", "neutral", "custom") else "warm"
    fields["map_tone_strength"] = _map_sfx_str(t.get("strength"), "")
    fields["map_tone_color"] = _map_sfx_rgb_str(t.get("color"), "")

    # 맵 기본 BGM (field.music)
    fields["map_music"] = _map_sfx_str(f.get("music") or f.get("bgm"), "")
    loop_raw = f.get("music_loop", f.get("bgm_loop"))
    if loop_raw is None:
        fields["map_music_loop"] = "true"
    else:
        fields["map_music_loop"] = _opt_bool_field(loop_raw, "true") or "true"
    vol = f.get("music_volume", f.get("bgm_volume"))
    fields["map_music_volume"] = "" if vol is None else str(vol)
    return fields


def _map_fx_put_num(dst: dict, key: str, raw, *, as_int=False) -> None:
    s = str(raw or "").strip()
    if not s:
        return
    try:
        v = float(s)
    except (TypeError, ValueError):
        return
    dst[key] = int(round(v)) if as_int else v


def _map_fx_put_color(dst: dict, raw) -> None:
    s = str(raw or "").strip()
    if not s:
        return
    dst["color"] = s


def map_field_defaults_from_fields(fields: dict) -> dict:
    """에디터 필드 → world_data[map].field.

    비어 있으면 {} (호출측에서 field 키 삭제).
    screen_fx: On 인 kind 만 저장 (엔진 build_* 와 동일 키).
    """
    out = {}
    t = _parse_opt_bool(fields.get("map_tilt_on"))
    if t is not None:
        out["tilt_on"] = bool(t)
    s = _parse_opt_bool(fields.get("map_shear_on"))
    if s is not None:
        out["shear_on"] = bool(s)
    # reverse_tilt: On 일 때만 저장(Off/빈칸은 키 생략 = 정상 방향)
    rt = _parse_opt_bool(fields.get("map_reverse_tilt"))
    if rt is True:
        out["reverse_tilt"] = True
    elif rt is False and str(fields.get("map_reverse_tilt") or "").strip() != "":
        # 명시 Off 도 저장해 두면 맵 간 복사 시 의도 유지
        out["reverse_tilt"] = False

    screen_fx = {}

    if _parse_opt_bool(fields.get("map_cloud_on")) is True:
        cloud = {}
        d = str(fields.get("map_cloud_dir") or "").strip().upper() or "RANDOM"
        cloud["dir"] = d
        _map_fx_put_num(cloud, "speed", fields.get("map_cloud_speed"))
        _map_fx_put_num(cloud, "freq", fields.get("map_cloud_freq"))
        _map_fx_put_num(cloud, "grid_cell", fields.get("map_cloud_grid_cell"))
        _map_fx_put_num(cloud, "grid_jitter", fields.get("map_cloud_grid_jitter"))
        _map_fx_put_num(cloud, "grid_max", fields.get("map_cloud_grid_max"), as_int=True)
        screen_fx["cloud"] = cloud

    if _parse_opt_bool(fields.get("map_rain_on")) is True:
        rain = {}
        _map_fx_put_num(rain, "density", fields.get("map_rain_density"))
        _map_fx_put_num(rain, "speed", fields.get("map_rain_speed"))
        _map_fx_put_num(rain, "angle", fields.get("map_rain_angle"))
        _map_fx_put_num(rain, "drop_len", fields.get("map_rain_len"), as_int=True)
        _map_fx_put_num(rain, "alpha", fields.get("map_rain_alpha"), as_int=True)
        _map_fx_put_color(rain, fields.get("map_rain_color"))
        screen_fx["rain"] = rain

    if _parse_opt_bool(fields.get("map_vignette_on")) is True:
        vig = {}
        _map_fx_put_num(vig, "strength", fields.get("map_vignette_strength"))
        _map_fx_put_num(vig, "size", fields.get("map_vignette_size"))
        _map_fx_put_num(vig, "softness", fields.get("map_vignette_softness"))
        _map_fx_put_color(vig, fields.get("map_vignette_color"))
        screen_fx["vignette"] = vig

    if _parse_opt_bool(fields.get("map_tone_on")) is True:
        tone = {}
        preset = str(fields.get("map_tone_preset") or "warm").strip().lower() or "warm"
        if preset not in ("warm", "cool", "neutral", "custom"):
            preset = "warm"
        tone["preset"] = preset
        _map_fx_put_num(tone, "strength", fields.get("map_tone_strength"))
        if preset == "custom":
            _map_fx_put_color(tone, fields.get("map_tone_color"))
        screen_fx["tone"] = tone

    if screen_fx:
        out["screen_fx"] = screen_fx

    # 맵 기본 BGM
    music = str(fields.get("map_music") or "").strip()
    if music:
        out["music"] = music
        loop_b = _parse_opt_bool(fields.get("map_music_loop"))
        out["music_loop"] = True if loop_b is None else bool(loop_b)
        vol_s = str(fields.get("map_music_volume") or "").strip()
        if vol_s:
            try:
                out["music_volume"] = max(0.0, min(1.0, float(vol_s)))
            except (TypeError, ValueError):
                pass
    return out


def map_field_defaults_modal_section_rows() -> dict:
    """맵 진입 시 틸트/쉬어 + ambient SCREEN_FX + 기본 BGM 모달 행."""
    try:
        from data import CONFIG

        cfg_tilt = bool(CONFIG.get("FIELD_PERSPECTIVE_DEFAULT_ON", False))
        cfg_shear = bool(CONFIG.get("TILT_SHEAR_ENABLED", False))
    except Exception:
        cfg_tilt, cfg_shear = False, False
    return {
        "basic": [
            (
                "※ 맵 진입 시 1회 적용. presence 존은 틸트/쉬어만 체류 중 덮어쓰기",
                "_hint_map_field_intro",
                "hint",
            ),
            (
                f"CONFIG 기본 — tilt={'ON' if cfg_tilt else 'OFF'}, shear={'ON' if cfg_shear else 'OFF'}",
                "_hint_map_field_cfg",
                "hint",
            ),
            ("tilt_on (세로 압축)", "map_tilt_on", "dropdown", MAP_FIELD_ON_OPTS),
            ("shear_on (가로 밀림)", "map_shear_on", "dropdown", MAP_FIELD_ON_OPTS),
            (
                "reverse_tilt (On=윗쪽→왼쪽 / Off=윗쪽→오른쪽)",
                "map_reverse_tilt",
                "dropdown",
                MAP_REVERSE_TILT_OPTS,
            ),
            (
                "※ 기본 BGM — 맵 들어올 때·이벤트 MUSIC persist=false 종료 시 재생",
                "_hint_map_music",
                "hint",
            ),
            ("music (MUSIC_ASSETS 키)", "map_music", "dropdown", _map_music_track_opts()),
            ("music_loop", "map_music_loop", "dropdown", MAP_MUSIC_LOOP_OPTS),
            ("music_volume (0~1, 비우면 엔진 기본)", "map_music_volume", "text"),
            # 미리듣기 — 게임 MusicManager 경로. 모달 닫으면 정지.
            ("▶ 선택 BGM 미리듣기", "_music:preview", "add_btn"),
            ("■ BGM 정지", "_music:stop", "add_btn"),
            (
                "틸트·쉬어·FX·BGM 모두 비우면 world_data 의 field 키를 제거합니다",
                "_hint_map_field_clear",
                "hint",
            ),
        ],
        "cloud": [
            ("※ 구름 그림자 — 이벤트 SCREEN_FX kind=cloud 과 동일", "_hint_map_cloud", "hint"),
            ("cloud on", "map_cloud_on", "dropdown", MAP_FX_ON_OPTS),
            ("dir", "map_cloud_dir", "dropdown", MAP_CLOUD_DIR_OPTS),
            ("speed (px/sec, 비우면 엔진 기본)", "map_cloud_speed", "text"),
            ("freq (spawns/sec)", "map_cloud_freq", "text"),
            ("grid_cell", "map_cloud_grid_cell", "text"),
            ("grid_jitter (0~0.49)", "map_cloud_grid_jitter", "text"),
            ("grid_max", "map_cloud_grid_max", "text"),
        ],
        "rain": [
            ("※ 비 — SCREEN_FX kind=rain", "_hint_map_rain", "hint"),
            ("rain on", "map_rain_on", "dropdown", MAP_FX_ON_OPTS),
            ("density 0~1", "map_rain_density", "text"),
            ("speed px/sec", "map_rain_speed", "text"),
            ("angle deg (0=수직↓)", "map_rain_angle", "text"),
            ("drop_len px", "map_rain_len", "text"),
            ("alpha", "map_rain_alpha", "text"),
            ("color R,G,B", "map_rain_color", "color"),
        ],
        "vignette": [
            ("※ 비네팅 — SCREEN_FX kind=vignette", "_hint_map_vig", "hint"),
            ("vignette on", "map_vignette_on", "dropdown", MAP_FX_ON_OPTS),
            ("strength 0~1", "map_vignette_strength", "text"),
            ("size 0~1 (중앙 밝은 영역)", "map_vignette_size", "text"),
            ("softness 0~1", "map_vignette_softness", "text"),
            ("color R,G,B", "map_vignette_color", "color"),
        ],
        "tone": [
            ("※ 톤/색온도 — SCREEN_FX kind=tone", "_hint_map_tone", "hint"),
            ("tone on", "map_tone_on", "dropdown", MAP_FX_ON_OPTS),
            ("preset", "map_tone_preset", "dropdown", MAP_TONE_PRESET_OPTS),
            ("strength 0~1", "map_tone_strength", "text"),
            ("color R,G,B (custom)", "map_tone_color", "color"),
        ],
    }


def presence_zone_to_fields(zone: dict, *, target_count: int = DEFAULT_PRESENCE_TARGETS) -> dict:
    z = dict(zone or {})
    fields = {
        "name": str(z.get("name") or ""),
        "cond_mainprogress": str((z.get("conditions") or {}).get("mainprogress") or ""),
        "cond_min_laugh_point": str((z.get("conditions") or {}).get("min_laugh_point") or ""),
    }
    _field_screen_from_patch(z.get("field") or {}, fields)
    _tune_fields_from_patch(z.get("player") or {}, fields, "player_")
    targets = z.get("targets") or []
    if not isinstance(targets, list):
        targets = []
    n = max(target_count, len(targets), DEFAULT_PRESENCE_TARGETS)
    for i in range(1, n + 1):
        row = targets[i - 1] if i - 1 < len(targets) else {}
        fields[f"tgt{i}_name"] = str((row or {}).get("name") or "")
        _tune_fields_from_patch(row or {}, fields, f"tgt{i}_")
    return fields, n


def presence_zone_from_fields(fields: dict, rect, *, target_count: int) -> dict:
    z = {
        "name": str(fields.get("name") or "").strip() or "presence_zone",
        "rect": [int(rect[0]), int(rect[1]), int(rect[2]), int(rect[3])],
        "conditions": {},
    }
    mp = str(fields.get("cond_mainprogress") or "").strip()
    if mp:
        z["conditions"]["mainprogress"] = mp
    mlp = str(fields.get("cond_min_laugh_point") or "").strip()
    if mlp:
        try:
            z["conditions"]["min_laugh_point"] = int(float(mlp))
        except (TypeError, ValueError):
            pass
    fp = _field_screen_to_patch(fields)
    if fp:
        z["field"] = fp
    pp = _tune_patch_from_fields(fields, "player_")
    if pp:
        z["player"] = pp
    targets = []
    for i in range(1, int(target_count) + 1):
        name = str(fields.get(f"tgt{i}_name") or "").strip()
        tp = _tune_patch_from_fields(fields, f"tgt{i}_")
        if not name and not tp:
            continue
        row = dict(tp)
        if name:
            row["name"] = name
        targets.append(row)
    if targets:
        z["targets"] = targets
    return z


def presence_zone_modal_section_rows(*, target_count: int = DEFAULT_PRESENCE_TARGETS) -> dict:
    basic = [
        (
            "※ 체류 존 — 플레이어가 영역 안에 있을 때만 상태 적용, 나가면 복구",
            "_hint_presence_intro",
            "hint",
        ),
        ("Box Name", "name", "text"),
        ("Cond mainprogress", "cond_mainprogress", "text"),
        ("Cond min_laugh_point", "cond_min_laugh_point", "text"),
        ("Area — Set Area 버튼으로 맵에 사각형 지정", "_hint_presence_area", "hint"),
        ("맵에서 영역 지정", "_area:pick", "add_btn"),
    ]
    field_rows = [
        ("── 화면(틸트/쉬어) — 비운 칸은 변경 없음 ──", "_hint_field", "hint"),
        ("tilt_target (0~1, 비우면 유지)", "field_tilt_target", "text"),
        ("shear on (비우면 유지)", "field_shear_on", "dropdown", SHEAR_ON_OPTS),
        ("shear strength (0~1)", "field_shear_strength", "text"),
        ("shear max_px", "field_shear_max_px", "text"),
    ]
    player_rows = [
        ("── 플레이어 — TUNE 과 동일 필드 ──", "_hint_player", "hint"),
    ]
    player_rows.extend(_tune_value_modal_rows("player_"))
    target_rows = [
        (
            "── 지정 오브젝트/NPC — 이름 + TUNE 필드 (플레이어 제외) ──",
            "_hint_targets",
            "hint",
        ),
    ]
    for i in range(1, target_count + 1):
        target_rows.append((f"#{i} 이름 (입력 또는 List)", f"tgt{i}_name", "events"))
        target_rows.extend(_tune_value_modal_rows(f"tgt{i}_"))
    target_rows.append(("+ 대상 추가", "_add:tgt", "add_btn"))
    return {
        "basic": basic,
        "field": field_rows,
        "player": player_rows,
        "targets": target_rows,
    }


def _max_numbered_slot(fields: dict, prefix: str) -> int:
    """fields 키에서 prefix{N}_ 패턴의 최대 N."""
    pat = re.compile(rf"^{re.escape(prefix)}(\d+)_")
    max_n = 0
    for k in fields:
        m = pat.match(k)
        if m:
            max_n = max(max_n, int(m.group(1)))
    return max_n


def _add_btn_row(label: str, add_id: str) -> tuple:
    return (label, add_id, "add_btn")


def _init_bind_slot_fields(fields: dict, n: int) -> None:
    fields[f"bind{n}_cond"] = ""
    fields[f"bind{n}_event"] = ""
    fields[f"bind{n}_pri"] = "100"
    fields[f"bind{n}_after"] = ""
    fields[f"bind{n}_st_visible"] = ""
    fields[f"bind{n}_st_anim"] = ""
    fields[f"bind{n}_st_anim_mode"] = ""
    fields[f"bind{n}_efx_mode"] = ""
    fields[f"bind{n}_efx_color"] = ""
    fields[f"bind{n}_efx_alpha"] = ""
    fields[f"bind{n}_efx_cycle_sec"] = ""
    fields[f"bind{n}_efx_zoom"] = ""


def _init_talk_line_fields(fields: dict, n: int) -> None:
    fields[f"line{n}_when"] = ""
    fields[f"line{n}_text"] = ""
    fields[f"line{n}_after"] = ""


def _init_prog_rule_fields(fields: dict, slot_prefix: str, n: int) -> None:
    p = f"{slot_prefix}{n}_"
    fields[f"{p}when"] = ""
    _state_patch_to_fields({}, fields, p)


def _default_slot_counts() -> Dict[str, int]:
    return {
        "bind": DEFAULT_BIND_SLOTS,
        "talk": DEFAULT_TALK_LINES,
        "prog": DEFAULT_PROGRESS_RULES,
        "inst_prog": DEFAULT_PROGRESS_RULES,
    }


def _opt_bool_field(val, default_empty="") -> str:
    if val is None:
        return default_empty
    if isinstance(val, bool):
        return "true" if val else "false"
    return str(val).strip().lower() if str(val).strip() else default_empty


def _parse_opt_bool(s) -> Optional[bool]:
    t = str(s or "").strip().lower()
    if not t or t == "—":
        return None
    return t in ("true", "1", "yes")


def _entity_fx_editor_rows(*, prefix: str, label: str = "FX") -> list:
    p = str(prefix or "")
    return [
        (f"{label} mode (off|pulse|tint)", f"{p}efx_mode", "dropdown", ENTITY_FX_MODE_OPTS),
        (f"{label} color R,G,B", f"{p}efx_color", "color"),
        (f"{label} alpha 0~255", f"{p}efx_alpha", "text"),
        (f"{label} cycle_sec (pulse)", f"{p}efx_cycle_sec", "text"),
        (f"{label} zoom (0.5~2, 1=기본 · 비우면 유지)", f"{p}efx_zoom", "text"),
    ]


def _entity_fx_fields_empty(fields: dict, prefix: str) -> bool:
    p = str(prefix or "")
    return not any(
        str(fields.get(f"{p}efx_{k}") or "").strip()
        for k in ("mode", "color", "alpha", "cycle_sec", "zoom")
    )


def _entity_fx_to_fields(fx, fields: dict, *, prefix: str = "") -> None:
    p = str(prefix or "")
    if fx is False:
        fields[f"{p}efx_mode"] = "off"
        fields[f"{p}efx_color"] = ""
        fields[f"{p}efx_alpha"] = ""
        fields[f"{p}efx_cycle_sec"] = ""
        fields[f"{p}efx_zoom"] = ""
        return
    if not isinstance(fx, dict):
        return
    mode = str(fx.get("mode") or fx.get("efx_mode") or "pulse").strip().lower()
    fields[f"{p}efx_mode"] = mode
    col = fx.get("color") or fx.get("efx_color") or fx.get("rgb")
    fields[f"{p}efx_color"] = "" if col is None else str(col)
    alpha = fx.get("alpha", fx.get("efx_alpha"))
    fields[f"{p}efx_alpha"] = "" if alpha is None else str(alpha)
    cycle = fx.get("cycle_sec", fx.get("efx_cycle_sec", fx.get("speed")))
    fields[f"{p}efx_cycle_sec"] = "" if cycle is None else str(cycle)
    zoom = fx.get("zoom", fx.get("efx_zoom"))
    fields[f"{p}efx_zoom"] = "" if zoom is None else str(zoom)


def _entity_fx_from_fields_optional(fields: dict, *, prefix: str = ""):
    """비어 있으면 None(미지정), off만이면 False, 값 있으면 dict."""
    p = str(prefix or "")
    if _entity_fx_fields_empty(fields, p):
        return None
    mode = str(fields.get(f"{p}efx_mode") or "").strip().lower()
    zoom_s = str(fields.get(f"{p}efx_zoom") or "").strip()
    has_tint_extra = any(str(fields.get(f"{p}efx_{k}") or "").strip() for k in ("color", "alpha", "cycle_sec"))
    has_tint_mode = bool(mode) and mode not in ("—",)
    has_zoom = bool(zoom_s)

    if mode in ("off", "none", "clear", "stop"):
        if not has_zoom and not has_tint_extra:
            return False
        out: dict = {"mode": "off"}
    elif has_tint_mode or has_tint_extra:
        out = {"mode": mode if has_tint_mode else "pulse"}
        col = str(fields.get(f"{p}efx_color") or "").strip()
        if col:
            out["color"] = col
        alpha_s = str(fields.get(f"{p}efx_alpha") or "").strip()
        if alpha_s:
            try:
                out["alpha"] = int(float(alpha_s))
            except (TypeError, ValueError):
                pass
        cycle_s = str(fields.get(f"{p}efx_cycle_sec") or "").strip()
        if cycle_s:
            try:
                out["cycle_sec"] = float(cycle_s)
            except (TypeError, ValueError):
                pass
    elif has_zoom:
        out = {}
    else:
        return None

    if has_zoom:
        try:
            out["zoom"] = float(zoom_s)
        except (TypeError, ValueError):
            pass
    return out if out else None


def _entity_fx_into_dict(fields: dict, out: dict, *, prefix: str = "") -> None:
    fx = _entity_fx_from_fields_optional(fields, prefix=prefix)
    if fx is not None:
        out["entity_fx"] = fx


def _state_patch_to_fields(patch: dict, fields: dict, prefix: str) -> None:
    """spawn_state / binding.state / progress 규칙 → 에디터 필드."""
    p = patch or {}
    fields[f"{prefix}visible"] = _opt_bool_field(p.get("visible"), "")
    fields[f"{prefix}spawn"] = _opt_bool_field(p.get("spawn"), "")
    fields[f"{prefix}anim"] = str(p.get("anim") or p.get("state") or "")
    fields[f"{prefix}anim_mode"] = str(p.get("anim_mode") or p.get("mode") or "")
    fields[f"{prefix}change_to"] = str(p.get("change_to") or p.get("to") or "")
    fields[f"{prefix}dir"] = str(p.get("dir") or p.get("face") or "")
    if "entity_fx" in p:
        _entity_fx_to_fields(p.get("entity_fx"), fields, prefix=prefix)


def _state_patch_from_fields(fields: dict, prefix: str) -> Optional[dict]:
    """에디터 필드 → 상태 패치 dict (비어 있으면 None)."""
    out: dict = {}
    vis = _parse_opt_bool(fields.get(f"{prefix}visible"))
    if vis is not None:
        out["visible"] = vis
    sp = _parse_opt_bool(fields.get(f"{prefix}spawn"))
    if sp is not None:
        out["spawn"] = sp
    anim = str(fields.get(f"{prefix}anim") or "").strip()
    if anim:
        out["anim"] = anim
    mode = str(fields.get(f"{prefix}anim_mode") or "").strip()
    if mode:
        out["anim_mode"] = mode
    ct = str(fields.get(f"{prefix}change_to") or "").strip()
    if ct:
        out["change_to"] = ct
    d = str(fields.get(f"{prefix}dir") or "").strip().lower()
    if d in ("left", "right"):
        out["dir"] = d
    _entity_fx_into_dict(fields, out, prefix=prefix)
    return out if out else None


def _progress_apply_to_fields(rules: list, fields: dict, *, slot_prefix: str = "prog") -> None:
    rule_count = max(
        DEFAULT_PROGRESS_RULES,
        len(rules or []),
        _max_numbered_slot(fields, slot_prefix),
    )
    for i in range(1, rule_count + 1):
        fields[f"{slot_prefix}{i}_when"] = ""
        _state_patch_to_fields({}, fields, f"{slot_prefix}{i}_")
    for i, row in enumerate(rules or []):
        if not isinstance(row, dict):
            continue
        n = i + 1
        p = f"{slot_prefix}{n}_"
        cond = row.get("when")
        if cond is None:
            cond = row.get("condition")
        fields[f"{p}when"] = str(cond or "").strip()
        st = row.get("state") if isinstance(row.get("state"), dict) else row
        if isinstance(st, dict):
            _state_patch_to_fields(st, fields, p)
        else:
            _state_patch_to_fields({}, fields, p)
        if isinstance(row, dict) and "entity_fx" in row and not (
            isinstance(row.get("state"), dict) and "entity_fx" in row.get("state")
        ):
            _entity_fx_to_fields(row.get("entity_fx"), fields, prefix=p)


def _progress_apply_from_fields(fields: dict, *, slot_prefix: str = "prog") -> Optional[list]:
    rules = []
    rule_count = max(DEFAULT_PROGRESS_RULES, _max_numbered_slot(fields, slot_prefix))
    for i in range(1, rule_count + 1):
        p = f"{slot_prefix}{i}_"
        when = str(fields.get(f"{p}when") or "").strip()
        if not when:
            continue
        row: dict = {"when": when}
        patch = _state_patch_from_fields(fields, p)
        if patch:
            row.update(patch)
        fx = _entity_fx_from_fields_optional(fields, prefix=p)
        if fx is not None and "entity_fx" not in row:
            row["entity_fx"] = fx
        rules.append(row)
    return rules if rules else None


def _spawn_editor_rows(*, spawn_prefix: str = "spawn_") -> list:
    rows = [
        (
            "── [C] spawn_state — 맵에 처음 나타날 때의 모습 (저장 후 맵 다시 열면 적용) ──",
            "_hint_spawn",
            "hint",
        ),
        ("  visible — false면 플레이 중 안 보임 (에디터는 윤곽으로 표시)", f"{spawn_prefix}visible", "dropdown", VISIBLE_OPTS),
        ("  dir — 바라보는 방향 left / right", f"{spawn_prefix}dir", "dropdown", DIR_OPTS),
        ("  anim — idle, walk 등 애니 이름", f"{spawn_prefix}anim", "text"),
        ("  anim_mode — hold=계속, once=한 번 재생", f"{spawn_prefix}anim_mode", "dropdown", ANIM_MODE_OPTS),
    ]
    rows.extend(_entity_fx_editor_rows(prefix=spawn_prefix, label="  spawn FX"))
    return rows


def _progress_editor_rows(
    *,
    prog_prefix: str = "prog",
    rule_count: int = DEFAULT_PROGRESS_RULES,
    with_add: bool = True,
) -> list:
    rows = [
        (
            "── [D] progress_apply — 세이브의 progress 숫자에 따라 자동으로 모습 변경 ──",
            "_hint_prog",
            "hint",
        ),
        (
            "  when 예: progress_flower1_1 == 1003 · 위에서 아래로 첫 번째 맞는 규칙만 적용",
            "_hint_prog2",
            "hint",
        ),
    ]
    for i in range(1, rule_count + 1):
        p = f"{prog_prefix}{i}_"
        rows.append((f"  규칙{i} when", f"{p}when", "text"))
        rows.append((f"  규칙{i} visible", f"{p}visible", "dropdown", VISIBLE_OPTS))
        rows.append((f"  규칙{i} anim", f"{p}anim", "text"))
        rows.append((f"  규칙{i} anim_mode", f"{p}anim_mode", "dropdown", ANIM_MODE_OPTS))
        rows.append((f"  규칙{i} change_to", f"{p}change_to", "text"))
        rows.append((f"  규칙{i} dir", f"{p}dir", "dropdown", DIR_OPTS))
        rows.extend(_entity_fx_editor_rows(prefix=p, label=f"  규칙{i} FX"))
    if with_add:
        rows.append(_add_btn_row("+ 단계 추가", f"_add:prog:{prog_prefix}"))
    return rows


def _spawn_progress_editor_rows(*, spawn_prefix: str = "spawn_", prog_prefix: str = "prog") -> list:
    """char_defs / object_defs 공통 — [C] 초기값 · [D] progress_apply."""
    rows = _spawn_editor_rows(spawn_prefix=spawn_prefix)
    rows.extend(_progress_editor_rows(prog_prefix=prog_prefix))
    return rows


def _binding_inline_rows(*, bind_count: int = DEFAULT_BIND_SLOTS) -> list:
    """bindings 슬롯 — 이벤트 ID 또는 인라인 state/after."""
    rows = [
        (
            "  ※ 이벤트 ID를 비우면 아래 state/after 만 즉시 적용 (events.json 없이)",
            "_hint_bind_inline",
            "hint",
        ),
    ]
    for i in range(1, bind_count + 1):
        rows.append((f"  #{i} after (progress)", f"bind{i}_after", "text"))
        rows.append((f"  #{i} state visible", f"bind{i}_st_visible", "dropdown", VISIBLE_OPTS))
        rows.append((f"  #{i} state anim", f"bind{i}_st_anim", "text"))
        rows.append((f"  #{i} state anim_mode", f"bind{i}_st_anim_mode", "dropdown", ANIM_MODE_OPTS))
        rows.extend(_entity_fx_editor_rows(prefix=f"bind{i}_", label=f"  #{i} FX"))
    return rows

def _format_talk_when(when: Any) -> str:
    if when is None:
        return ""
    if isinstance(when, str):
        return when.strip()
    if isinstance(when, dict):
        if "expr" in when:
            return str(when.get("expr") or "").strip()
        parts = []
        if "not_flag" in when:
            parts.append(f"not_flag:{when['not_flag']}")
        if "flag" in when:
            parts.append(f"flag:{when['flag']}")
        if "mainprogress" in when:
            parts.append(f"mainprogress:{when['mainprogress']}")
        if "affinity_gte" in when:
            parts.append(f"affinity_gte:{when['affinity_gte']}")
        return ";".join(parts)
    return ""


def _parse_talk_when(s: str) -> Any:
    s = str(s or "").strip()
    if not s:
        return None
    if "==" in s or ">=" in s or "<=" in s or "!=" in s or (">" in s) or ("<" in s):
        return s
    return s


def _format_talk_after(after: Any) -> str:
    from char_behavior import format_talk_after_text

    return format_talk_after_text(after)


def _parse_talk_after(s: str) -> Any:
    from char_behavior import parse_talk_after_text

    t = str(s or "").strip()
    if not t:
        return None
    return parse_talk_after_text(t)


def _talk_to_slot_fields(talk, fields: dict) -> None:
    """talk dict → lineN_when/text/after + fallback_text. 타입·맵 인스턴스 공용."""
    talk = talk if isinstance(talk, dict) else {}
    lines = list(talk.get("lines") or [])
    fb = talk.get("fallback") or {}
    fb_say = fb.get("say") if isinstance(fb, dict) else {}
    talk_count = max(DEFAULT_TALK_LINES, len(lines))
    for i in range(1, talk_count + 1):
        if i - 1 < len(lines) and isinstance(lines[i - 1], dict):
            ln = lines[i - 1]
            say = ln.get("say") or {}
            fields[f"line{i}_when"] = _format_talk_when(ln.get("when"))
            fields[f"line{i}_text"] = str(say.get("text") or "")
            fields[f"line{i}_after"] = _format_talk_after(ln.get("after"))
        else:
            _init_talk_line_fields(fields, i)
    fields["fallback_text"] = str((fb_say or {}).get("text") or "")


def _talk_from_slot_fields(fields: dict, who_name: str = "") -> dict:
    """에디터 슬롯 → world/char talk. 비어 있으면 {} (맵 인스턴스는 타입 기본값 유지)."""
    lines = []
    talk_count = max(DEFAULT_TALK_LINES, _max_numbered_slot(fields, "line"))
    for i in range(1, talk_count + 1):
        txt = str(fields.get(f"line{i}_text") or "").strip()
        if not txt:
            continue
        wh = _parse_talk_when(fields.get(f"line{i}_when"))
        af = _parse_talk_after(fields.get(f"line{i}_after"))
        say = {"who": who_name, "text": txt, "show_name": True}
        entry = {"id": f"line{i}", "say": say}
        if wh is not None:
            entry["when"] = wh
        if af:
            entry["after"] = af
        lines.append(entry)
    talk: dict = {}
    if lines:
        talk["lines"] = lines
    fb_txt = str(fields.get("fallback_text") or "").strip()
    if fb_txt:
        talk["fallback"] = {"say": {"text": fb_txt, "show_name": False}}
    return talk


def _bindings_to_slot_fields(bindings, fields: dict) -> None:
    bind_count = max(
        DEFAULT_BIND_SLOTS,
        len(bindings or []),
        _max_numbered_slot(fields, "bind"),
    )
    for i in range(1, bind_count + 1):
        _init_bind_slot_fields(fields, i)
    for i, b in enumerate(bindings or []):
        if not isinstance(b, dict):
            continue
        n = i + 1
        fields[f"bind{n}_cond"] = str(b.get("condition") or "")
        fields[f"bind{n}_event"] = str(b.get("event_id") or "")
        fields[f"bind{n}_after"] = _format_talk_after(b.get("after"))
        try:
            fields[f"bind{n}_pri"] = str(int(b.get("priority", 100)))
        except (TypeError, ValueError):
            fields[f"bind{n}_pri"] = "100"
        st = b.get("state") if isinstance(b.get("state"), dict) else None
        if not st:
            st = {
                k: b.get(k)
                for k in ("visible", "anim", "anim_mode", "change_to", "dir", "spawn")
                if k in b
            }
            st = st or None
        if isinstance(st, dict):
            fields[f"bind{n}_st_visible"] = _opt_bool_field(st.get("visible"), "")
            fields[f"bind{n}_st_anim"] = str(st.get("anim") or st.get("state") or "")
            fields[f"bind{n}_st_anim_mode"] = str(st.get("anim_mode") or st.get("mode") or "")
        if "entity_fx" in b:
            _entity_fx_to_fields(b.get("entity_fx"), fields, prefix=f"bind{n}_")


def _binding_inline_state_from_fields(fields: dict, slot: int) -> Optional[dict]:
    return _state_patch_from_fields(fields, f"bind{slot}_st_")


def _interact_enabled_field(inter: dict) -> str:
    from flow import interact_spec_enabled

    return "true" if interact_spec_enabled(inter or {}) else "false"


def _bindings_from_slot_fields(fields: dict) -> list:
    """
    에디터 슬롯 → interact.bindings.
    조건이 비어 있어도 event_id(또는 인라인 state/after)가 있으면 저장한다.
    (런타임: 빈 condition 은 항상 참)
    """
    out = []
    bind_count = max(DEFAULT_BIND_SLOTS, _max_numbered_slot(fields, "bind"))
    for i in range(1, bind_count + 1):
        cond = str(fields.get(f"bind{i}_cond") or "").strip()
        eid = str(fields.get(f"bind{i}_event") or "").strip()
        after = _parse_talk_after(fields.get(f"bind{i}_after"))
        st = _binding_inline_state_from_fields(fields, i)
        fx = _entity_fx_from_fields_optional(fields, prefix=f"bind{i}_")
        if not cond and not eid and not after and not st and fx is None:
            continue
        if not eid and not st and not after and fx is None:
            continue
        row: dict = {}
        if cond:
            row["condition"] = cond
        if eid:
            row["event_id"] = eid
        if st:
            row["state"] = st
        if after:
            row["after"] = after
        if fx is not None:
            row["entity_fx"] = fx
        pr_s = str(fields.get(f"bind{i}_pri") or "").strip()
        if pr_s:
            try:
                row["priority"] = int(float(pr_s))
            except (TypeError, ValueError):
                row["priority"] = 100
        out.append(row)
    return out


def _interact_offset_to_fields(inter: dict) -> tuple:
    """interact.offset → 에디터 필드 문자열 (0,0 이면 공란)."""
    off = (inter or {}).get("offset")
    if isinstance(off, (list, tuple)) and len(off) >= 2:
        try:
            x, y = float(off[0]), float(off[1])
            if abs(x) < 1e-9 and abs(y) < 1e-9:
                return "", ""
            return str(x), str(y)
        except (TypeError, ValueError):
            pass
    return "", ""


def _interact_offset_into_dict(fields: dict, out: dict) -> None:
    """에디터 offset 필드 → interact.offset (비우면 키 생략)."""
    xs = str(fields.get("interact_offset_x") or "").strip()
    ys = str(fields.get("interact_offset_y") or "").strip()
    if not xs and not ys:
        return
    try:
        x = float(xs) if xs else 0.0
        y = float(ys) if ys else 0.0
    except ValueError:
        return
    if abs(x) < 1e-9 and abs(y) < 1e-9:
        return
    out["offset"] = [x, y]


def _interact_prompt_to_fields(inter: dict) -> dict:
    inter = inter or {}
    ox = inter.get("prompt_offset_x")
    oy = inter.get("prompt_offset_y")
    return {
        "interact_prompt_set": str(inter.get("prompt_set", "") or ""),
        "interact_prompt_offset_x": "" if ox is None else str(ox),
        "interact_prompt_offset_y": "" if oy is None else str(oy),
    }


def _interact_prompt_into_dict(fields: dict, out: dict) -> None:
    ps = str(fields.get("interact_prompt_set") or "").strip()
    if ps:
        out["prompt_set"] = ps
    ox_s = str(fields.get("interact_prompt_offset_x") or "").strip()
    if ox_s:
        try:
            out["prompt_offset_x"] = float(ox_s)
        except ValueError:
            pass
    oy_s = str(fields.get("interact_prompt_offset_y") or "").strip()
    if oy_s:
        try:
            out["prompt_offset_y"] = float(oy_s)
        except ValueError:
            pass


def _interact_range_offset_rows() -> list:
    return [
        ("상호작용 거리 (픽셀)", "interact_range", "text"),
        ("중심 X (발 위치 기준)", "interact_offset_x", "text"),
        ("중심 Y (발 위치 기준, +는 아래)", "interact_offset_y", "text"),
        (
            "※ 거리·offset 을 비우면 char_defs / object_defs 기본값 사용",
            "_hint_interact_anchor",
            "hint",
        ),
        ("안내 아이콘 애니 세트", "interact_prompt_set", "text"),
        (
            "  ui/{세트}/0.png · ui/{이름}/{세트}/… · 비우면 pushbutton01",
            "_hint_interact_prompt",
            "hint",
        ),
        ("아이콘 X (발 기준)", "interact_prompt_offset_x", "text"),
        ("아이콘 Y (발 기준, +는 아래)", "interact_prompt_offset_y", "text"),
    ]


def _interact_dict_from_fields(fields: dict) -> dict:
    out = {
        "enabled": str(fields.get("interact_enabled", "false")).lower() in ("true", "1", "yes"),
        "range": float(fields.get("interact_range") or 48),
    }
    _interact_offset_into_dict(fields, out)
    _interact_prompt_into_dict(fields, out)
    binds = _bindings_from_slot_fields(fields)
    if binds:
        out["bindings"] = binds
    return out


def _npc_interact_to_fields(inter: dict, fields: dict) -> None:
    """interact → 에디터 단일 조건/이벤트 필드."""
    from flow import normalize_interact_spec

    inter = normalize_interact_spec(inter or {})
    iox, ioy = _interact_offset_to_fields(inter)
    fields["interact_enabled"] = _interact_enabled_field(inter)
    fields["interact_range"] = str(inter.get("range", 48) if inter.get("range") is not None else "")
    fields["interact_offset_x"] = iox
    fields["interact_offset_y"] = ioy
    fields.update(_interact_prompt_to_fields(inter))
    fields["face_player"] = "true" if inter.get("face_player_on_talk", True) else "false"
    binds = inter.get("bindings") or []
    b0 = binds[0] if binds and isinstance(binds[0], dict) else {}
    fields["interact_cond"] = str(
        b0.get("condition") or inter.get("condition") or inter.get("when") or ""
    )
    fields["interact_event"] = str(
        b0.get("event_id") or inter.get("event_id") or ""
    )


def _npc_interact_dict_from_fields(fields: dict) -> dict:
    """에디터 단일 조건/이벤트 → interact (bindings 길이 1)."""
    out = {
        "enabled": str(fields.get("interact_enabled", "false")).lower() in ("true", "1", "yes"),
    }
    rng_s = str(fields.get("interact_range") or "").strip()
    if rng_s:
        try:
            out["range"] = float(rng_s)
        except ValueError:
            out["range"] = 48.0
    else:
        out["range"] = 48.0
    _interact_offset_into_dict(fields, out)
    _interact_prompt_into_dict(fields, out)
    out["face_player_on_talk"] = str(fields.get("face_player", "true")).lower() in (
        "true",
        "1",
        "yes",
    )
    eid = str(fields.get("interact_event") or "").strip()
    cond = str(fields.get("interact_cond") or "").strip()
    if eid:
        row: dict = {"event_id": eid, "priority": 100}
        if cond:
            row["condition"] = cond
        out["bindings"] = [row]
    return out


def _npc_interact_simple_rows() -> list:
    """NPC 상호작용: 설정 묶음 + 전용 이벤트 하나 (+ 바로가기)."""
    rows = [
        ("── ① 상호작용 설정 ──", "_hint_npc_ix_a", "hint"),
        (
            "  클릭 가능 여부·거리·안내 아이콘. 발동 조건은 progress 식 (비우면 항상)",
            "_hint_npc_ix_a2",
            "hint",
        ),
        ("상호작용 사용", "interact_enabled", "dropdown", BOOL_OPTS),
        ("발동 조건", "interact_cond", "text"),
        ("대화 시 플레이어 쪽 바라보기", "face_player", "dropdown", BOOL_OPTS),
    ]
    rows.extend(_interact_range_offset_rows())
    rows.extend(
        [
            ("── ② 전용 이벤트 ──", "_hint_npc_ix_b", "hint"),
            (
                "  조건이 맞으면 이 이벤트만 실행. 대화·분기·FX 는 이벤트 스텝에서 편집",
                "_hint_npc_ix_b2",
                "hint",
            ),
            ("전용 이벤트 ID", "interact_event", "events"),
            ("▶ 이벤트 편집", "_goto:interact_event", "add_btn"),
        ]
    )
    return rows


def _bindings_slot_rows(
    *,
    bind_count: int = DEFAULT_BIND_SLOTS,
    with_add: bool = True,
    include_inline: bool = True,
) -> list:
    """오브젝트용 bindings (다단계). NPC 는 _npc_interact_simple_rows 사용."""
    rows = [
        ("상호작용 사용", "interact_enabled", "dropdown", BOOL_OPTS),
    ]
    rows.extend(_interact_range_offset_rows())
    rows.append(
        (
            "  조건 맞으면 events.json 이벤트 실행 — 대화·분기·FX 는 그 이벤트 스텝에서 편집",
            "_hint_bind",
            "hint",
        )
    )
    for i in range(1, bind_count + 1):
        rows.append((f"  #{i} 발동 조건", f"bind{i}_cond", "text"))
        rows.append((f"  #{i} 이벤트 ID", f"bind{i}_event", "events"))
        rows.append((f"  #{i} 우선순위", f"bind{i}_pri", "text"))
    if include_inline:
        rows.extend(_binding_inline_rows(bind_count=bind_count))
    if with_add:
        rows.append(_add_btn_row("+ 단계 추가", "_add:bind"))
    return rows


def _bindings_core_rows(
    *,
    intro_hint: str = "_hint_evt",
    bind_count: int = DEFAULT_BIND_SLOTS,
    with_add: bool = True,
    include_inline: bool = True,
) -> list:
    rows = [
        ("── 클릭 상호작용 → 이벤트 ──", intro_hint, "hint"),
        (
            "  enabled + 조건 + event_id. 인스턴스에서 덮어쓰면 그 개체만 다른 이벤트",
            "_hint_evt2",
            "hint",
        ),
    ]
    rows.extend(
        _bindings_slot_rows(
            bind_count=bind_count, with_add=with_add, include_inline=include_inline
        )
    )
    return rows


def _talk_line_rows(*, talk_count: int = DEFAULT_TALK_LINES, with_add: bool = True) -> list:
    rows = []
    for i in range(1, talk_count + 1):
        rows.append((f"  대사{i} when", f"line{i}_when", "text"))
        rows.append((f"  대사{i} text", f"line{i}_text", "text"))
        rows.append((f"  대사{i} after", f"line{i}_after", "text"))
    if with_add:
        rows.append(_add_btn_row("+ 단계 추가", "_add:talk"))
    return rows


def _npc_talk_legacy_rows(*, talk_count: int = DEFAULT_TALK_LINES) -> list:
    """구형 talk.lines — 이벤트 바인딩이 없을 때만 동작."""
    return [
        ("── 구형 일상 대사 (비권장) ──", "_hint_talk", "hint"),
        (
            "  ※ 권장: 「상호작용→이벤트」에서 전용 이벤트 + 스텝 편집",
            "_hint_talk_rec",
            "hint",
        ),
        (
            "  talk.lines 는 짧은 SAY 만 가능. 전용 이벤트가 있으면 무시됨",
            "_hint_talk_when",
            "hint",
        ),
    ] + _talk_line_rows(talk_count=talk_count) + [
        ("  기본 대사 (위 조건 모두 안 맞을 때)", "fallback_text", "text"),
    ]


def char_def_modal_section_rows(
    *,
    bind_count: int = DEFAULT_BIND_SLOTS,
    talk_count: int = DEFAULT_TALK_LINES,
    prog_count: int = DEFAULT_PROGRESS_RULES,
) -> dict:
    basic_setup = [
        (
            "※ NPC 타입 기본값 — char_defs.json 에 저장 · 맵마다 덮어쓰려면 맵 인스턴스 모달 사용",
            "_hint_char_def_intro",
            "hint",
        ),
        ("이름 (야구·UI 표시)", "name", "text"),
        ("표시 이름 (대화창에 나오는 이름)", "display_name", "text"),
    ]
    basic_setup.extend(_spawn_editor_rows(spawn_prefix="spawn_"))
    basic_setup.extend(
        [
            ("── 이동 AI (behavior) ──", "_hint_beh", "hint"),
            (
                "behavior — idle=가만히 / randomwalk=걷기 / randomplay=뛰어놀기",
                "behavior_mode",
                "dropdown",
                BEHAVIOR_OPTS,
            ),
            ("roam radius (randomwalk/randomplay, px)", "wander_radius", "text"),
            ("roam interval ms (행동 전환 간격)", "wander_interval_ms", "text"),
            ("jump_max_gap — 점프로 넘을 수 있는 틈(픽셀)", "jump_max_gap", "text"),
            ("mask_nav — true면 마스크 위를 걸어다님", "mask_nav", "dropdown", BOOL_OPTS),
            ("── 시각 효과 (반짝임·틴트·zoom) — 맵 로드·progress 자동 적용 ──", "_hint_entity_fx_def", "hint"),
        ]
    )
    basic_setup.extend(_entity_fx_editor_rows(prefix="", label="기본 FX"))
    return {
        "basic_setup": basic_setup,
        "progress": _progress_editor_rows(prog_prefix="prog", rule_count=prog_count),
        "interact": _npc_interact_simple_rows(),
        "talk": _npc_talk_legacy_rows(talk_count=talk_count),
    }


def char_def_modal_rows() -> list:
    rows = []
    for _sid, sec_rows in char_def_modal_section_rows().items():
        rows.extend(sec_rows)
    return rows


def _npc_instance_binding_rows(count):
    rows = [
        ("상호작용 사용", "interact_enabled", "dropdown", BOOL_OPTS),
        ("대화 시 플레이어 쪽 바라보기", "face_player", "dropdown", BOOL_OPTS),
        *_interact_range_offset_rows(),
        ("── 말 걸었을 때 실행할 이벤트 ──", "_hint_npc_bind", "hint"),
        ("  조건이 맞는 줄 중 작은 숫자 우선 · 빈 조건은 기본 대화", "_hint_npc_bind_order", "hint"),
    ]
    for i in range(1, count + 1):
        rows.extend([
            (f"#{i} 실행 조건", f"bind{i}_cond", "text"),
            (f"#{i} 이벤트", f"bind{i}_event", "events"),
            (f"#{i} 우선순위", f"bind{i}_pri", "text"),
            (f"▶ #{i} 이벤트 편집", f"_goto:bind{i}_event", "add_btn"),
            (f"↗ #{i} Studio에서 보기", f"_studio:bind{i}_event", "add_btn"),
        ])
    return rows + [_add_btn_row("+ 대화 조건 추가", "_add:bind")]


def _update_npc_instance_bindings(inter, fields):
    original = list(inter.get("bindings") or [])
    if not original and inter.get("event_id"):
        original = [{"event_id": inter["event_id"],
                     "condition": inter.get("condition") or inter.get("when") or ""}]
    baseline = {}
    _bindings_to_slot_fields(original, baseline)
    rows = []
    for i in range(1, max(len(original), _max_numbered_slot(fields, "bind")) + 1):
        prefix = f"bind{i}_"
        keys = ("cond", "event", "pri")
        row = original[i - 1] if i <= len(original) else None
        if all(fields.get(prefix + k, "") == baseline.get(prefix + k, "") for k in keys):
            if row is not None:
                rows.append(row)
            continue
        event = str(fields.get(prefix + "event") or "").strip()
        if not event:
            # Older inline actions have no event ID; editing their priority/condition
            # must not discard them. Clearing an actual event ID removes that row.
            if not isinstance(row, dict) or row.get("event_id"):
                continue
        updated = dict(row or {})
        if event:
            updated["event_id"] = event
        updated["condition"] = str(fields.get(prefix + "cond") or "").strip()
        try:
            updated["priority"] = int(str(fields.get(prefix + "pri") or 100))
        except ValueError:
            updated["priority"] = 100
        rows.append(updated)
    if rows != original:
        for key in ("event_id", "condition", "when"):
            inter.pop(key, None)
        inter["bindings"] = rows
    return inter


def char_inst_modal_section_rows(
    *,
    bind_count: int = DEFAULT_BIND_SLOTS,
    talk_count: int = DEFAULT_TALK_LINES,
    inst_prog_count: int = DEFAULT_PROGRESS_RULES,
) -> dict:
    basic_setup = [
        (
            "※ 이 맵에만 적용 — 비우면 char_defs 타입 기본값 사용 (world_data.json 저장)",
            "_hint_inst_intro",
            "hint",
        ),
        ("Instance ID (구분용, 비워도 됨)", "instance_id", "text"),
        ("등장 조건 (Godot)", "spawn_when", "text"),
        ("  비우면 등장 · 예: progress_snack == 1", "_hint_spawn_when", "hint"),
        ("멈춰 있을 때 자세 (Godot)", "idle_pose", "text"),
        ("  비우면 기본 자세 · 앉기: seat_idle", "_hint_idle_pose", "hint"),
        ("── 맵 전용: spawn (타입 [C] 덮어쓰기) ──", "_hint_inst_spawn", "hint"),
    ]
    basic_setup.extend(_spawn_editor_rows(spawn_prefix="inst_spawn_"))
    basic_setup.extend(
        [
            ("── behavior (맵) ──", "_hint_inst_beh", "hint"),
            ("Behavior — idle / randomwalk / randomplay …", "behavior_mode", "dropdown", BEHAVIOR_OPTS),
            ("Waypoints (x,y;…)", "waypoints", "text"),
            ("Patrol wait ms", "wait_ms", "text"),
            ("Roam radius (randomwalk/randomplay)", "wander_radius", "text"),
            ("Roam interval ms", "wander_interval_ms", "text"),
            ("Follow trigger px", "follow_trigger", "text"),
            ("Follow stop px", "follow_stop", "text"),
            ("Flee trigger px", "flee_trigger", "text"),
            ("Flee safe px", "flee_safe", "text"),
        ]
    )
    return {
        "basic_setup": basic_setup,
        "progress": [
            ("── 맵 전용: progress (타입 [D] 덮어쓰기) ──", "_hint_inst_prog", "hint"),
        ]
        + _progress_editor_rows(prog_prefix="inst_prog", rule_count=inst_prog_count),
        "interact": _npc_instance_binding_rows(bind_count),
        "talk": [
            ("── 맵 전용: 구형 대사 (비권장) ──", "_hint_inst_talk", "hint"),
            (
                "※ 권장: 상호작용→이벤트 탭의 전용 이벤트. 이벤트가 있으면 talk 무시",
                "_hint_inst_talk_prio",
                "hint",
            ),
        ]
        + _talk_line_rows(talk_count=talk_count)
        + [
            ("  기본 대사 (위 조건 모두 안 맞을 때)", "fallback_text", "text"),
        ],
    }


def char_inst_modal_rows() -> list:
    rows = []
    for sec_rows in char_inst_modal_section_rows().values():
        rows.extend(sec_rows)
    return rows


def obj_def_modal_section_rows(
    *,
    bind_count: int = DEFAULT_BIND_SLOTS,
    prog_count: int = DEFAULT_PROGRESS_RULES,
) -> dict:
    basic_setup = [
        ("축소 시 장식 숨기기 (Godot)", "hide_when_zoomed_out", "dropdown",
         [("항상 표시 (기본)", "false"), ("축소 시 숨기기", "true")]),
        ("잡초·작은 꽃처럼 밟거나 누르는 데 영향 없는 장식에만 사용하세요.", "_hint_zoom_detail", "hint"),
        ("1.9배부터 흐려지고 1.5배 이하에서 숨습니다. 모든 맵의 같은 종류에 적용됩니다.", "_hint_zoom_detail_scale", "hint"),
        ("── 시각 효과 (반짝임·틴트·zoom) — 맵 로드·progress 자동 적용 ──", "_hint_entity_fx_def", "hint"),
    ]
    basic_setup.extend(_entity_fx_editor_rows(prefix="", label="기본 FX"))
    basic_setup.extend(_spawn_editor_rows(spawn_prefix="spawn_"))
    basic_setup.extend(_object_text_label_rows("label_"))
    basic_setup.extend(_scoreboard_style_rows("scb_"))
    return {
        "basic_setup": basic_setup,
        "progress": _progress_editor_rows(prog_prefix="prog", rule_count=prog_count),
        "interact": _interact_binding_modal_rows(bind_count=bind_count),
    }


def obj_inst_modal_section_rows(
    *,
    bind_count: int = DEFAULT_BIND_SLOTS,
    inst_prog_count: int = DEFAULT_PROGRESS_RULES,
) -> dict:
    basic_setup = [
        (
            "※ 이 맵에만 적용 — 비우면 object_defs 타입 기본값 사용",
            "_hint_obj_inst_intro",
            "hint",
        ),
        ("zoom (0.5~2, 1=기본 · 비우면 1)", "inst_zoom", "text"),
    ]
    basic_setup.extend(_spawn_editor_rows(spawn_prefix="inst_spawn_"))
    basic_setup.extend(_object_text_label_rows("inst_label_", allow_fallback=True))
    basic_setup.extend(_scoreboard_style_rows("inst_scb_", allow_fallback=True))
    return {
        "basic_setup": basic_setup,
        "progress": _progress_editor_rows(prog_prefix="inst_prog", rule_count=inst_prog_count),
        "interact": _interact_binding_modal_rows(bind_count=bind_count),
    }


def char_def_to_fields(cdef: dict, char_name: str) -> dict:
    from char_behavior import display_behavior_mode

    fields = {
        "name": str(cdef.get("name") or char_name),
        "display_name": str(cdef.get("display_name") or ""),
        "behavior_mode": display_behavior_mode((cdef.get("behavior") or {}).get("mode") or "idle"),
        "wander_radius": str((cdef.get("behavior") or {}).get("radius", 64)),
        "wander_interval_ms": str((cdef.get("behavior") or {}).get("interval_ms", 3000)),
        "jump_max_gap": str(cdef.get("jump_max_gap", 30)),
        "mask_nav": "true" if cdef.get("mask_nav") else "false",
    }
    _npc_interact_to_fields(cdef.get("interact") or {}, fields)
    _talk_to_slot_fields(cdef.get("talk"), fields)
    if not fields["display_name"]:
        fields["display_name"] = char_name
    if not str(fields.get("name") or "").strip():
        fields["name"] = char_name
    _state_patch_to_fields(cdef.get("spawn_state") or {}, fields, "spawn_")
    _progress_apply_to_fields(cdef.get("progress_apply"), fields, slot_prefix="prog")
    _entity_fx_to_fields(cdef.get("entity_fx"), fields, prefix="")
    return fields


def fields_to_char_def(fields: dict, char_name: str) -> dict:
    from char_behavior import get_char_type_def, _deep_merge

    base = dict(get_char_type_def(char_name))
    out: dict = {
        "jump_max_gap": int(float(fields.get("jump_max_gap") or base.get("jump_max_gap", 30))),
    }
    if str(fields.get("mask_nav", "false")).lower() in ("true", "1", "yes"):
        out["mask_nav"] = True
    nm = str(fields.get("name") or char_name).strip() or char_name
    out["name"] = nm
    dn = str(fields.get("display_name") or "").strip()
    if dn:
        out["display_name"] = dn
    out["interact"] = _npc_interact_dict_from_fields(fields)
    mode = str(fields.get("behavior_mode") or "idle").strip() or "idle"
    from char_behavior import display_behavior_mode

    mode = display_behavior_mode(mode)
    beh_out: dict = {"mode": mode}
    if mode in ("randomwalk", "randomplay", "wander"):
        try:
            beh_out["radius"] = float(fields.get("wander_radius") or 64)
        except ValueError:
            pass
        try:
            beh_out["interval_ms"] = int(float(fields.get("wander_interval_ms") or 3000))
        except ValueError:
            pass
    out["behavior"] = beh_out
    ss = _state_patch_from_fields(fields, "spawn_")
    if ss:
        out["spawn_state"] = ss
    pa = _progress_apply_from_fields(fields, slot_prefix="prog")
    if pa:
        out["progress_apply"] = pa
    fx = _entity_fx_from_fields_optional(fields, prefix="")
    if fx is not None:
        out["entity_fx"] = fx
    talk = _talk_from_slot_fields(fields, char_name)
    if talk:
        out["talk"] = talk
    merged = _deep_merge(base, out)
    if str(fields.get("mask_nav", "false")).lower() not in ("true", "1", "yes"):
        merged.pop("mask_nav", None)
    if not ss and "spawn_state" in merged:
        merged.pop("spawn_state", None)
    if not pa and "progress_apply" in merged:
        merged.pop("progress_apply", None)
    if fx is None and "entity_fx" in merged:
        merged.pop("entity_fx", None)
    if ss:
        merged["spawn_state"] = ss
    if pa:
        merged["progress_apply"] = pa
    if fx is not None:
        merged["entity_fx"] = fx
    return merged


def save_char_def_to_json(char_name: str, fields: dict) -> None:
    from entity_defs import load_char_defs, reload_entity_defs, save_char_defs

    all_defs = load_char_defs()
    all_defs[char_name] = fields_to_char_def(fields, char_name)
    save_char_defs(all_defs)
    reload_entity_defs()


def parse_waypoints(s: str) -> list:
    out = []
    for part in re.split(r"[;\n]+", str(s or "")):
        part = part.strip()
        if not part:
            continue
        xy = re.split(r"[, \t]+", part)
        if len(xy) >= 2:
            try:
                out.append([int(float(xy[0])), int(float(xy[1]))])
            except ValueError:
                pass
    return out


def format_waypoints(wps: list) -> str:
    return "; ".join(f"{int(p[0])},{int(p[1])}" for p in (wps or []) if len(p) >= 2)


def char_inst_fields_from_npc(npc) -> dict:
    from char_behavior import display_behavior_mode

    spec = getattr(npc, "behavior_spec", None) or {}
    raw = getattr(npc, "interact_instance", None) or {}
    inter = raw if isinstance(raw, dict) else {}
    fields = {
        "instance_id": str(getattr(npc, "instance_id", "") or ""),
        "behavior_mode": display_behavior_mode(spec.get("mode") or "idle"),
        "waypoints": format_waypoints(spec.get("waypoints") or []),
        "wait_ms": str(spec.get("wait_ms", 800)),
        "wander_radius": str(spec.get("radius", 64)),
        "wander_interval_ms": str(spec.get("interval_ms", 3000)),
        "follow_trigger": str(spec.get("trigger_range", 120)),
        "follow_stop": str(spec.get("stop_dist", 36)),
        "flee_trigger": str(spec.get("trigger_range", 80)),
        "flee_safe": str(spec.get("safe_range", 140)),
    }
    # 인스턴스 interact 가 비어 있으면 빈 필드(타입 상속) — enabled 키 없으면 공란
    if inter:
        _npc_interact_to_fields(inter, fields)
        if "enabled" not in inter:
            fields["interact_enabled"] = ""
        if inter.get("range") is None:
            fields["interact_range"] = ""
    else:
        fields["interact_enabled"] = ""
        fields["interact_range"] = ""
        fields["interact_cond"] = ""
        fields["interact_event"] = ""
        fields["face_player"] = "true"
        fields["interact_offset_x"] = ""
        fields["interact_offset_y"] = ""
        fields.update(_interact_prompt_to_fields({}))
    _bindings_to_slot_fields(inter.get("bindings") or ([{
        "event_id": inter["event_id"], "condition": fields.get("interact_cond", ""),
    }] if inter.get("event_id") else []), fields)
    we = getattr(npc, "_world_entry", None) or {}
    for key in ("spawn_when", "idle_pose"):
        fields[key] = str(we.get(key) or "")
    _talk_to_slot_fields(we.get("talk"), fields)
    _state_patch_to_fields(we.get("spawn_state") or {}, fields, "inst_spawn_")
    _progress_apply_to_fields(we.get("progress_apply"), fields, slot_prefix="inst_prog")
    return fields


def apply_char_inst_fields(npc, fields: dict) -> None:
    from char_behavior import attach_npc_from_entry, npc_entry_from_instance

    inst_inter = copy.deepcopy(getattr(npc, "interact_instance", None) or {})
    old_fields = char_inst_fields_from_npc(npc)
    if any(fields.get(k) != old_fields.get(k) for k in
           ("interact_enabled", "interact_range", "face_player", "interact_offset_x",
            "interact_offset_y", *tuple(_interact_prompt_to_fields({})))):
        en = str(fields.get("interact_enabled") or "").strip()
        if en:
            inst_inter["enabled"] = en.lower() in ("true", "1", "yes")
        else:
            inst_inter.pop("enabled", None)
        try:
            inst_inter["range"] = float(fields.get("interact_range") or "")
        except (ValueError, TypeError):
            inst_inter.pop("range", None)
        _interact_offset_into_dict(fields, inst_inter)
        _interact_prompt_into_dict(fields, inst_inter)
        inst_inter["face_player_on_talk"] = fields.get("face_player", "true") == "true"
    _update_npc_instance_bindings(inst_inter, fields)
    if inst_inter.get("bindings") and "enabled" not in inst_inter:
        inst_inter["enabled"] = True
    npc.interact_instance = inst_inter

    from char_behavior import display_behavior_mode

    spec: dict = {
        "mode": display_behavior_mode(str(fields.get("behavior_mode") or "idle").strip() or "idle")
    }
    wps = parse_waypoints(fields.get("waypoints"))
    if wps:
        spec["waypoints"] = wps
    try:
        spec["wait_ms"] = int(float(fields.get("wait_ms") or 800))
    except ValueError:
        pass
    try:
        spec["radius"] = float(fields.get("wander_radius") or 64)
    except ValueError:
        pass
    try:
        spec["interval_ms"] = int(float(fields.get("wander_interval_ms") or 3000))
    except ValueError:
        pass
    try:
        spec["trigger_range"] = float(fields.get("follow_trigger") or fields.get("flee_trigger") or 100)
    except ValueError:
        pass
    if spec["mode"] == "follow":
        try:
            spec["stop_dist"] = float(fields.get("follow_stop") or 36)
            spec["trigger_range"] = float(fields.get("follow_trigger") or 120)
        except ValueError:
            pass
    if spec["mode"] == "flee":
        try:
            spec["safe_range"] = float(fields.get("flee_safe") or 140)
            spec["trigger_range"] = float(fields.get("flee_trigger") or 80)
        except ValueError:
            pass

    npc.instance_id = str(fields.get("instance_id") or getattr(npc, "instance_id", ""))
    entry = npc_entry_from_instance(npc)
    entry["instance_id"] = npc.instance_id
    entry["behavior"] = spec
    for key in ("spawn_when", "idle_pose"):
        value = str(fields.get(key) or "").strip()
        if value:
            entry[key] = value
        else:
            entry.pop(key, None)
    if inst_inter:
        entry["interact"] = inst_inter
    ss = _state_patch_from_fields(fields, "inst_spawn_")
    if ss:
        entry["spawn_state"] = ss
    else:
        entry.pop("spawn_state", None)
    pa = _progress_apply_from_fields(fields, slot_prefix="inst_prog")
    if pa:
        entry["progress_apply"] = pa
    else:
        entry.pop("progress_apply", None)
    talk = _talk_from_slot_fields(fields, str(getattr(npc, "name", "") or ""))
    if talk:
        entry["talk"] = talk
    else:
        entry.pop("talk", None)
    npc._world_entry = dict(entry)
    attach_npc_from_entry(npc, entry)
    from char_behavior import apply_entity_progress_state
    from flow import GameFlow

    try:
        gf = GameFlow()
        apply_entity_progress_state(npc, gf.save_data)
    except Exception:
        pass


class _ConfigModal:
    """zone 모달과 동일 패턴의 단순 설정창."""

    tag: str = "cfg"
    title: str = "CONFIG"

    def get_sections(self) -> List[Tuple[str, str]]:
        return []

    def get_section_rows(self) -> Dict[str, list]:
        return {}

    def get_rows(self) -> list:
        sections = self.get_sections()
        if not sections:
            return []
        sec_map = self.get_section_rows()
        sid = self.section_id or sections[0][0]
        return list(sec_map.get(sid, []))

    def __init__(self):
        self.show = False
        self.fields: Dict[str, str] = {}
        self.scroll = 0
        self.section_id = ""
        self.slot_counts: Dict[str, int] = _default_slot_counts()
        self.active_field: Optional[str] = None
        self.dd_open = False
        self.dd_key: Optional[str] = None
        self.dd_scroll = 0
        self.dd_rect = None
        self.dd_options: list = []
        self.dd_ui = None
        self._body_drag = False
        self._dd_drag = False
        self.color_picker = None
        # 텍스트 칸 커서·선택·붙여넣기 (editor_text.EditSession)
        self.text_edit = ed_txt.EditSession()

    def _focus_field(self, key: str, ctx=None, val_rect=None, click_pos=None) -> None:
        """입력란 활성화 + 커서(클릭 위치 또는 끝)."""
        self.active_field = key
        cur = str(self.fields.get(key, "") or "")
        font = (ctx or {}).get("font") if ctx else None
        if font is not None and val_rect is not None and click_pos is not None:
            try:
                self.text_edit.focus_click(cur, font, float(click_pos[0]) - float(val_rect.x))
                return
            except Exception:
                pass
        self.text_edit.focus(cur)

    def _reset_section(self):
        sections = self.get_sections()
        self.section_id = sections[0][0] if sections else ""

    def _sync_slot_counts_from_fields(self):
        base = _default_slot_counts()
        base["bind"] = max(base["bind"], _max_numbered_slot(self.fields, "bind"))
        base["talk"] = max(base["talk"], _max_numbered_slot(self.fields, "line"))
        base["prog"] = max(base["prog"], _max_numbered_slot(self.fields, "prog"))
        base["inst_prog"] = max(base["inst_prog"], _max_numbered_slot(self.fields, "inst_prog"))
        self.slot_counts = base

    def _scroll_to_bottom(self, ctx) -> None:
        from editor import _editor_modal_body_scroll_layout, _editor_std_modal_rect

        rows = self.get_rows()
        sw, sh = ctx["screen_w"], ctx["screen_h"]
        panel_rect, content_h, _ = _editor_std_modal_rect(sw, sh, len(rows))
        sbh = self._section_bar_h()
        _, _, max_scroll, _ = _editor_modal_body_scroll_layout(panel_rect, 0, content_h, sbh)
        self.scroll = max_scroll

    def _on_add_slot_click(self, add_id: str, ctx) -> None:
        if add_id.startswith("_studio:"):
            eid = str(self.fields.get(add_id.split(":", 1)[1]) or "").strip()
            cb = (ctx or {}).get("on_open_interact_studio")
            if eid and callable(cb):
                cb(eid)
            return
        if add_id.startswith("_goto:"):
            eid = str(self.fields.get(add_id.split(":", 1)[1]) or "").strip()
            if not eid:
                return
            # 현재 설정 저장 후 EVENT 모드·우측 스텝 목록으로 이동
            try:
                self.on_save(ctx)
            except Exception:
                pass
            self.close()
            cb = (ctx or {}).get("on_open_interact_event")
            if callable(cb):
                cb(eid)
            return
        if add_id == "_add:bind":
            if self.slot_counts["bind"] >= MAX_EXPAND_SLOTS:
                return
            self.slot_counts["bind"] += 1
            _init_bind_slot_fields(self.fields, self.slot_counts["bind"])
        elif add_id == "_add:talk":
            if self.slot_counts["talk"] >= MAX_EXPAND_SLOTS:
                return
            self.slot_counts["talk"] += 1
            _init_talk_line_fields(self.fields, self.slot_counts["talk"])
        elif add_id.startswith("_add:prog:"):
            prefix = add_id[len("_add:prog:") :]
            cur = self.slot_counts.get(prefix, DEFAULT_PROGRESS_RULES)
            if cur >= MAX_EXPAND_SLOTS:
                return
            self.slot_counts[prefix] = cur + 1
            _init_prog_rule_fields(self.fields, prefix, self.slot_counts[prefix])
        else:
            return
        self.dd_open = False
        self.active_field = None
        self._scroll_to_bottom(ctx)

    def _on_dropdown_picked(self, key: str, value: str, ctx) -> None:
        """드롭다운 항목 선택 직후 훅. 하위 모달에서 미리듣기 등에 사용."""
        return

    def _section_bar_h(self) -> int:
        from editor import EDITOR_MODAL_SECTION_BAR_H

        return EDITOR_MODAL_SECTION_BAR_H if self.get_sections() else 0

    def _section_tab_layout(self, panel_rect) -> List[Tuple[str, str, pygame.Rect]]:
        sections = self.get_sections()
        if not sections:
            return []
        from editor import EDITOR_MODAL_HEADER_H

        pad_x = 8
        y = panel_rect.y + EDITOR_MODAL_HEADER_H + 4
        h = 30
        gap = 4
        n = len(sections)
        avail = panel_rect.width - 2 * pad_x
        tw = max(48, int((avail - gap * (n - 1)) / n))
        out: List[Tuple[str, str, pygame.Rect]] = []
        x = panel_rect.x + pad_x
        for sid, label in sections:
            w = min(tw, panel_rect.right - pad_x - x)
            if w < 40:
                break
            out.append((sid, label, pygame.Rect(x, y, w, h)))
            x += w + gap
        return out

    def _paint_section_tabs(self, screen, font, panel_rect):
        tabs = self._section_tab_layout(panel_rect)
        if not tabs:
            return
        from editor import EDITOR_MODAL_HEADER_H

        line_y = panel_rect.y + EDITOR_MODAL_HEADER_H + 34
        pygame.draw.line(
            screen, (90, 90, 90), (panel_rect.x + 8, line_y), (panel_rect.right - 8, line_y)
        )
        active_sid = self.section_id or tabs[0][0]
        for sid, label, rect in tabs:
            active = sid == active_sid
            bg = (70, 90, 130) if active else (48, 48, 48)
            pygame.draw.rect(screen, bg, rect)
            pygame.draw.rect(screen, (160, 160, 160), rect, 1)
            ts = font.render(label, True, (255, 255, 255) if active else (190, 190, 190))
            tx = rect.x + max(4, (rect.width - ts.get_width()) // 2)
            screen.blit(ts, (tx, rect.y + 7))

    def close(self):
        self.show = False
        self.dd_open = False
        self.active_field = None
        self.color_picker = None

    def _row_opts(self, row) -> list:
        if len(row) >= 4 and row[2] == "dropdown":
            return [o[1] if isinstance(o, (list, tuple)) else o for o in row[3]]
        return []

    def _event_id_options(self, ctx) -> list:
        return list(ctx.get("event_ids") or [])

    def handle_event(self, event, ctx) -> bool:
        if not self.show:
            return False
        from editor import (
            EDITOR_MODAL_ROW_H,
            EDITOR_MODAL_LABEL_W,
            _editor_any_wheel_delta,
            _editor_color_picker_handle_event,
            _editor_color_picker_open,
            _editor_is_wheel_event,
            _editor_modal_body_scroll_layout,
            _editor_modal_sb_hit,
            _editor_pointer_xy,
            _editor_rects_contain_point,
            _editor_scroll_px_from_sb_my,
            _editor_std_modal_rect,
            _step_overlay_scrollbar_layout,
        )

        rows = self.get_rows()
        sw, sh = ctx["screen_w"], ctx["screen_h"]
        mx, my = ctx["mouse"]
        panel_rect, content_h, _ = _editor_std_modal_rect(sw, sh, len(rows))
        sbh = self._section_bar_h()
        body_rect, sb_rect, max_scroll, _ = _editor_modal_body_scroll_layout(
            panel_rect, self.scroll, content_h, sbh
        )
        save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
        canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
        field_x = body_rect.x + EDITOR_MODAL_LABEL_W
        field_w, list_w, color_w = 220, 52, 168
        dd_item_h = 22
        modal_body_drag = ctx.get("modal_body_drag")
        modal_dd_drag = ctx.get("modal_dropdown_drag")

        if self.color_picker is not None:
            _cp = _editor_color_picker_handle_event(event, self.color_picker)
            if _cp in ("done", "cancel"):
                self.color_picker = None
            return True

        if _editor_is_wheel_event(event):
            px, py = _editor_pointer_xy(event, mx, my)
            delta = _editor_any_wheel_delta(event)
            if self.dd_open and self.dd_rect:
                total_h = len(self.dd_options) * dd_item_h
                vis = max(1, self.dd_rect.height)
                max_dd = max(0, total_h - vis)
                if max_dd > 0 and _editor_rects_contain_point(px, py, self.dd_rect, body_rect, panel_rect):
                    self.dd_scroll = max(0, min(max_dd, self.dd_scroll + delta))
                    return True
            if _editor_rects_contain_point(px, py, body_rect, sb_rect, panel_rect) and max_scroll > 0:
                self.scroll = max(0, min(max_scroll, self.scroll + delta))
            return True

        if event.type == pygame.MOUSEMOTION and modal_body_drag == self.tag:
            ui_sb = _step_overlay_scrollbar_layout(
                sb_rect, body_rect.height, content_h, self.scroll
            )
            sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb)
            if sp is not None:
                self.scroll = sp
            return True

        if event.type == pygame.MOUSEMOTION and modal_dd_drag == f"{self.tag}_dd":
            if self.dd_ui and self.dd_ui.get("track"):
                sp = _editor_scroll_px_from_sb_my(event.pos[1], self.dd_ui)
                if sp is not None:
                    self.dd_scroll = sp
            return True

        if event.type == pygame.MOUSEBUTTONUP and event.button == 1:
            if modal_body_drag == self.tag:
                ctx["modal_body_drag"] = None
            if modal_dd_drag == f"{self.tag}_dd":
                ctx["modal_dropdown_drag"] = None
            return True

        if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
            if self.dd_open and self.dd_rect:
                dr = self.dd_rect
                ui_prev = self.dd_ui
                if dr.collidepoint(event.pos):
                    if ui_prev:
                        dd_hit = _editor_modal_sb_hit(event.pos, ui_prev)
                        if dd_hit == "thumb":
                            ctx["modal_dropdown_drag"] = f"{self.tag}_dd"
                            return True
                        if dd_hit == "track":
                            sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_prev)
                            if sp is not None:
                                self.dd_scroll = sp
                            return True
                    sb_ex = 11 if int((ui_prev or {}).get("max_scroll") or 0) > 0 else 0
                    pick_w = max(1, dr.width - sb_ex)
                    if event.pos[0] < dr.x + pick_w:
                        rel_y = event.pos[1] - dr.y + self.dd_scroll
                        ix = rel_y // dd_item_h
                        if 0 <= ix < len(self.dd_options):
                            if self.dd_key:
                                self.fields[self.dd_key] = str(self.dd_options[ix])
                                self._on_dropdown_picked(self.dd_key, self.fields[self.dd_key], ctx)
                            self.dd_open = False
                        return True
                self.dd_open = False

            if save_btn.collidepoint(event.pos):
                self.on_save(ctx)
                self.close()
                return True
            if canc_btn.collidepoint(event.pos):
                self.close()
                return True

            for sid, _label, tab_rect in self._section_tab_layout(panel_rect):
                if tab_rect.collidepoint(event.pos):
                    if sid != self.section_id:
                        self.section_id = sid
                        self.scroll = 0
                        self.dd_open = False
                        self.active_field = None
                    return True

            ui_sb = _step_overlay_scrollbar_layout(
                sb_rect, body_rect.height, content_h, self.scroll
            )
            sb_hit = _editor_modal_sb_hit(event.pos, ui_sb)
            if sb_hit == "thumb":
                ctx["modal_body_drag"] = self.tag
                return True
            if sb_hit == "track":
                sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb)
                if sp is not None:
                    self.scroll = sp
                return True

            self.active_field = None
            for i, row in enumerate(rows):
                rk = row[1]
                kind = row[2]
                ry = body_rect.y + i * EDITOR_MODAL_ROW_H - self.scroll
                if ry + EDITOR_MODAL_ROW_H < body_rect.top or ry > body_rect.bottom:
                    continue
                if kind == "add_btn":
                    btn_w = min(200, body_rect.width - 24)
                    btn_rect = pygame.Rect(
                        body_rect.centerx - btn_w // 2, ry + 3, btn_w, EDITOR_MODAL_ROW_H - 6
                    )
                    if btn_rect.collidepoint(event.pos):
                        self._on_add_slot_click(rk, ctx)
                        return True
                    continue
                if kind == "hint":
                    continue
                if kind == "text":
                    val_rect = pygame.Rect(
                        field_x, ry + 3, body_rect.right - field_x - 8, EDITOR_MODAL_ROW_H - 6
                    )
                    if val_rect.collidepoint(event.pos):
                        self._focus_field(rk, ctx, val_rect, event.pos)
                        return True
                elif kind == "color":
                    val_rect = pygame.Rect(field_x, ry + 3, color_w, EDITOR_MODAL_ROW_H - 6)
                    pal_btn = pygame.Rect(val_rect.right + 4, ry + 3, list_w, EDITOR_MODAL_ROW_H - 6)
                    sw = pygame.Rect(val_rect.x + 4, val_rect.y + 5, 20, 20)
                    if pal_btn.collidepoint(event.pos) or sw.collidepoint(event.pos):
                        self.dd_open = False
                        self.active_field = None
                        self.color_picker = _editor_color_picker_open(
                            self.fields, rk, val_rect, sw, sh
                        )
                        return True
                    if val_rect.collidepoint(event.pos):
                        self._focus_field(rk, ctx, val_rect, event.pos)
                        return True
                elif kind == "events":
                    lb = pygame.Rect(field_x + field_w + 4, ry + 3, list_w, EDITOR_MODAL_ROW_H - 6)
                    val_rect = pygame.Rect(field_x, ry + 3, field_w, EDITOR_MODAL_ROW_H - 6)
                    if lb.collidepoint(event.pos):
                        self.dd_key = rk
                        self.dd_options = self._event_id_options(ctx)
                        self.dd_scroll = 0
                        self.dd_open = True
                        n_opt = max(1, len(self.dd_options))
                        self.dd_rect = pygame.Rect(
                            field_x,
                            ry + EDITOR_MODAL_ROW_H + 2,
                            field_w + list_w + 4,
                            min(220, n_opt * dd_item_h + 4),
                        )
                        return True
                    if val_rect.collidepoint(event.pos):
                        self._focus_field(rk, ctx, val_rect, event.pos)
                        return True
                elif kind == "dropdown":
                    lb = pygame.Rect(field_x + field_w + 4, ry + 3, list_w, EDITOR_MODAL_ROW_H - 6)
                    val_rect = pygame.Rect(field_x, ry + 3, field_w, EDITOR_MODAL_ROW_H - 6)
                    if lb.collidepoint(event.pos):
                        self.dd_key = rk
                        self.dd_options = self._row_opts(row)
                        self.dd_scroll = 0
                        self.dd_open = True
                        n_opt = max(1, len(self.dd_options))
                        self.dd_rect = pygame.Rect(
                            field_x,
                            ry + EDITOR_MODAL_ROW_H + 2,
                            field_w + list_w + 4,
                            min(220, n_opt * dd_item_h + 4),
                        )
                        return True
                    if val_rect.collidepoint(event.pos):
                        self._focus_field(rk, ctx, val_rect, event.pos)
                        return True
            return True

        if event.type == pygame.KEYDOWN:
            if event.key == pygame.K_ESCAPE:
                if self.color_picker is not None:
                    self.color_picker = None
                elif self.dd_open:
                    self.dd_open = False
                else:
                    self.close()
                return True
            if self.active_field:
                if event.key == pygame.K_RETURN:
                    self.active_field = None
                    return True
                nt, handled = self.text_edit.keydown(
                    self.fields.get(self.active_field, "") or "", event
                )
                if handled:
                    self.fields[self.active_field] = nt
                    return True
                return True
        if event.type == pygame.TEXTINPUT and self.active_field:
            self.fields[self.active_field] = self.text_edit.insert(
                self.fields.get(self.active_field, "") or "", event.text or ""
            )
            return True
        return True

    def on_save(self, ctx):
        pass

    def draw(self, screen, title_font, font, ctx):
        if not self.show:
            return
        from editor import (
            _draw_dropdown_with_scrollbar,
            _editor_draw_color_picker,
            _editor_paint_modal_overlay,
            _editor_std_modal_rect,
        )

        overlay = pygame.Surface((ctx["screen_w"], ctx["screen_h"]), pygame.SRCALPHA)
        overlay.fill((0, 0, 0, 180))
        screen.blit(overlay, (0, 0))
        rows = self.get_rows()
        panel_rect, content_h, _ = _editor_std_modal_rect(ctx["screen_w"], ctx["screen_h"], len(rows))
        sbh = self._section_bar_h()
        _editor_paint_modal_overlay(
            screen,
            title_font,
            font,
            self.title,
            panel_rect,
            rows,
            self.scroll,
            self.fields,
            self.active_field,
            section_bar_h=sbh,
            edit_session=self.text_edit,
        )
        self._paint_section_tabs(screen, font, panel_rect)
        save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
        canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
        pygame.draw.rect(screen, (0, 100, 0), save_btn)
        pygame.draw.rect(screen, (100, 0, 0), canc_btn)
        screen.blit(font.render("SAVE", True, (255, 255, 255)), (save_btn.x + 25, save_btn.y + 7))
        screen.blit(font.render("CANCEL", True, (255, 255, 255)), (canc_btn.x + 15, canc_btn.y + 7))
        self.dd_ui = None
        if self.dd_open and self.dd_rect and self.dd_options:
            cv = str(self.fields.get(self.dd_key or "", "") or "")
            try:
                ci = self.dd_options.index(cv)
            except ValueError:
                ci = -1
            self.dd_ui = _draw_dropdown_with_scrollbar(
                screen,
                font,
                self.dd_rect,
                self.dd_options,
                ci,
                self.dd_scroll,
                22,
                colors={},
            )
        if self.color_picker is not None:
            _editor_draw_color_picker(screen, font, self.color_picker)


class CharDefModal(_ConfigModal):
    tag = "char_def"
    title = "NPC 타입 (char_defs)"

    def get_sections(self):
        return [
            ("basic_setup", "기본설정"),
            ("progress", "자동 실행"),
            ("interact", "상호작용→이벤트"),
            ("talk", "구형 대사"),
        ]

    def get_section_rows(self):
        return char_def_modal_section_rows(
            bind_count=self.slot_counts["bind"],
            talk_count=self.slot_counts["talk"],
            prog_count=self.slot_counts["prog"],
        )

    def get_rows(self):
        return super().get_rows()

    def __init__(self):
        super().__init__()
        self.target_name: str = ""

    def open(self, char_name: str):
        from char_behavior import get_char_type_def

        self.target_name = char_name
        self.fields = char_def_to_fields(get_char_type_def(char_name), char_name)
        self._sync_slot_counts_from_fields()
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def on_save(self, ctx):
        save_char_def_to_json(self.target_name, self.fields)
        ctx.get("on_char_def_saved", lambda _n: None)(self.target_name)


class CharInstModal(_ConfigModal):
    tag = "char_inst"
    title = "NPC 맵 인스턴스"

    def get_sections(self):
        return [
            ("basic_setup", "기본설정"),
            ("progress", "자동 실행"),
            ("interact", "상호작용→이벤트"),
            ("talk", "구형 대사"),
        ]

    def get_section_rows(self):
        return char_inst_modal_section_rows(
            bind_count=self.slot_counts["bind"],
            talk_count=self.slot_counts["talk"],
            inst_prog_count=self.slot_counts["inst_prog"],
        )

    def get_rows(self):
        return super().get_rows()

    def __init__(self):
        super().__init__()
        self.target_npc = None

    def open(self, npc):
        self.target_npc = npc
        self.fields = char_inst_fields_from_npc(npc)
        self._sync_slot_counts_from_fields()
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def on_save(self, ctx):
        if self.target_npc:
            apply_char_inst_fields(self.target_npc, self.fields)
        cb = ctx.get("on_inst_saved")
        if callable(cb):
            cb()


def _interact_binding_modal_rows(
    *, bind_count: int = DEFAULT_BIND_SLOTS, with_add: bool = True
) -> list:
    rows = [
        (
            "── [A] 클릭 상호작용 (bindings) — 오브젝트를 클릭했을 때 ──",
            "_hint_obj_evt",
            "hint",
        ),
        (
            "  조건이 맞으면 events.json 이벤트 실행 · 비우면 들기(CARRY) 등 기본 동작",
            "_hint_obj_evt2",
            "hint",
        ),
        ("상호작용 사용", "interact_enabled", "dropdown", BOOL_OPTS),
    ]
    rows.extend(_interact_range_offset_rows())
    rows.append(
        (
            "  조건=progress 식 · 이벤트 ID · 우선순위(숫자 클수록 먼저 검사)",
            "_hint_obj_bind",
            "hint",
        )
    )
    for i in range(1, bind_count + 1):
        rows.append((f"  #{i} 조건", f"bind{i}_cond", "text"))
        rows.append((f"  #{i} 이벤트 ID", f"bind{i}_event", "events"))
        rows.append((f"  #{i} 우선순위", f"bind{i}_pri", "text"))
    rows.extend(_binding_inline_rows(bind_count=bind_count))
    if with_add:
        rows.append(_add_btn_row("+ 단계 추가", "_add:bind"))
    return rows


def obj_interact_modal_rows() -> list:
    rows = []
    for sec_rows in obj_def_modal_section_rows().values():
        rows.extend(sec_rows)
    return rows


def _obj_def_to_fields(odef: dict) -> dict:
    fields = _fields_from_interact_dict((odef or {}).get("interact"))
    hide_detail = str((odef or {}).get("hide_when_zoomed_out", False)).strip().lower()
    fields["hide_when_zoomed_out"] = "true" if hide_detail in ("true", "1", "yes", "on", "t", "y") else "false"
    _state_patch_to_fields((odef or {}).get("spawn_state") or {}, fields, "spawn_")
    _progress_apply_to_fields((odef or {}).get("progress_apply"), fields, slot_prefix="prog")
    _entity_fx_to_fields((odef or {}).get("entity_fx"), fields, prefix="")
    _object_text_label_to_fields((odef or {}).get("text_label"), fields, "label_")
    _scoreboard_style_to_fields((odef or {}).get("scoreboard_zoom"), (odef or {}).get("scoreboard_style"), fields, "scb_")
    return fields


def _obj_def_from_fields(fields: dict, base: dict) -> dict:
    from char_behavior import _deep_merge

    row = _deep_merge(dict(base or {}), {})
    row["interact"] = _interact_dict_from_fields(fields)
    if fields.get("hide_when_zoomed_out") == "true":
        row["hide_when_zoomed_out"] = True
    else:
        row.pop("hide_when_zoomed_out", None)
    ss = _state_patch_from_fields(fields, "spawn_")
    if ss:
        row["spawn_state"] = ss
    else:
        row.pop("spawn_state", None)
    pa = _progress_apply_from_fields(fields, slot_prefix="prog")
    if pa:
        row["progress_apply"] = pa
    else:
        row.pop("progress_apply", None)
    fx = _entity_fx_from_fields_optional(fields, prefix="")
    if fx is not None:
        row["entity_fx"] = fx
    else:
        row.pop("entity_fx", None)
    tl = _object_text_label_from_fields(fields, "label_")
    if tl is not None:
        row["text_label"] = tl
    else:
        row.pop("text_label", None)
    scb_zoom, scb_style = _scoreboard_style_from_fields(fields, "scb_")
    if scb_zoom is not None:
        row["scoreboard_zoom"] = scb_zoom
    else:
        row.pop("scoreboard_zoom", None)
    if scb_style is not None:
        row["scoreboard_style"] = scb_style
    else:
        row.pop("scoreboard_style", None)
    return row


def _fields_from_interact_dict(inter: dict) -> dict:
    from data import CONFIG

    inter = inter or {}
    iox, ioy = _interact_offset_to_fields(inter)
    fields = {
        "interact_enabled": _interact_enabled_field(inter),
        "interact_range": str(inter.get("range", CONFIG.get("OBJECT_INTERACT_RANGE", 16))),
        "interact_offset_x": iox,
        "interact_offset_y": ioy,
    }
    fields.update(_interact_prompt_to_fields(inter))
    _bindings_to_slot_fields(inter.get("bindings"), fields)
    return fields


class ObjDefModal(_ConfigModal):
    """object_defs.json 타입별 interact (progress→events.json)."""

    tag = "obj_def"
    title = "오브젝트 타입 (object_defs)"

    def get_sections(self):
        return [
            ("basic_setup", "기본설정"),
            ("progress", "자동 실행"),
            ("interact", "상호작용(이벤트)"),
        ]

    def get_section_rows(self):
        return obj_def_modal_section_rows(
            bind_count=self.slot_counts["bind"],
            prog_count=self.slot_counts["prog"],
        )

    def get_rows(self):
        return super().get_rows()

    def __init__(self):
        super().__init__()
        self.target_name = ""

    def open(self, obj_name: str):
        from data import OBJ_ASSETS

        self.target_name = str(obj_name or "")
        info = OBJ_ASSETS.get(self.target_name, {})
        self.fields = _obj_def_to_fields(info)
        self._sync_slot_counts_from_fields()
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def on_save(self, ctx):
        from entity_defs import load_object_defs, reload_entity_defs, save_object_defs

        all_defs = load_object_defs()
        base = dict(all_defs.get(self.target_name, {}) or {})
        all_defs[self.target_name] = _obj_def_from_fields(self.fields, base)
        save_object_defs(all_defs)
        reload_entity_defs()
        cb = ctx.get("on_obj_def_saved")
        if callable(cb):
            cb(self.target_name)


class ObjInstModal(_ConfigModal):
    """맵에 배치된 FieldItem 인스턴스 interact (world_data.objects[].interact)."""

    tag = "obj_inst"
    title = "오브젝트 맵 인스턴스"

    def get_sections(self):
        return [
            ("basic_setup", "기본설정"),
            ("progress", "자동 실행"),
            ("interact", "상호작용(이벤트)"),
        ]

    def get_section_rows(self):
        return obj_inst_modal_section_rows(
            bind_count=self.slot_counts["bind"],
            inst_prog_count=self.slot_counts["inst_prog"],
        )

    def get_rows(self):
        return super().get_rows()

    def __init__(self):
        super().__init__()
        self.target_item = None

    def open(self, item):
        from data import OBJ_ASSETS

        self.target_item = item
        inst = getattr(item, "interact_instance", None) or {}
        self.fields = _fields_from_interact_dict(inst if isinstance(inst, dict) else {})
        we = getattr(item, "_world_entry", None) or {}
        try:
            z0 = float(getattr(item, "entity_def_zoom", 1.0) or 1.0)
        except Exception:
            z0 = 1.0
        if we.get("zoom") is not None:
            try:
                z0 = float(we.get("zoom"))
            except Exception:
                pass
        self.fields["inst_zoom"] = "" if abs(z0 - 1.0) < 1e-4 else str(round(z0, 4))
        _state_patch_to_fields(we.get("spawn_state") or {}, self.fields, "inst_spawn_")
        _progress_apply_to_fields(we.get("progress_apply"), self.fields, slot_prefix="inst_prog")
        _object_text_label_to_fields(we.get("text_label"), self.fields, "inst_label_")
        _scoreboard_style_to_fields(we.get("scoreboard_zoom"), we.get("scoreboard_style"), self.fields, "inst_scb_")
        self._sync_slot_counts_from_fields()
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def on_save(self, ctx):
        if not self.target_item:
            return
        from data import OBJ_ASSETS
        from flow import merge_interact_spec

        inst = _interact_dict_from_fields(self.fields)
        self.target_item.interact_instance = inst
        self.target_item.interact_spec = merge_interact_spec(
            OBJ_ASSETS.get(self.target_item.name, {}),
            {"interact": inst},
        )
        we = dict(getattr(self.target_item, "_world_entry", None) or {})
        we["name"] = self.target_item.name
        we["pos"] = [int(self.target_item.pos[0]), int(self.target_item.pos[1])]
        zoom_s = str(self.fields.get("inst_zoom") or "").strip()
        if zoom_s:
            try:
                from engine import clamp_entity_def_zoom

                zv = clamp_entity_def_zoom(float(zoom_s))
                self.target_item.entity_def_zoom = zv
                if abs(zv - 1.0) > 1e-4:
                    we["zoom"] = round(zv, 4)
                else:
                    we.pop("zoom", None)
            except Exception:
                we.pop("zoom", None)
                try:
                    self.target_item.entity_def_zoom = 1.0
                except Exception:
                    pass
        else:
            we.pop("zoom", None)
            try:
                self.target_item.entity_def_zoom = 1.0
            except Exception:
                pass
        ss = _state_patch_from_fields(self.fields, "inst_spawn_")
        if ss:
            we["spawn_state"] = ss
        else:
            we.pop("spawn_state", None)
        pa = _progress_apply_from_fields(self.fields, slot_prefix="inst_prog")
        if pa:
            we["progress_apply"] = pa
        else:
            we.pop("progress_apply", None)
        tl = _object_text_label_from_fields(self.fields, "inst_label_", allow_partial=True)
        if tl is not None:
            we["text_label"] = tl
        else:
            we.pop("text_label", None)
        scb_zoom, scb_style = _scoreboard_style_from_fields(self.fields, "inst_scb_", allow_partial=True)
        if scb_zoom is not None:
            we["scoreboard_zoom"] = scb_zoom
        else:
            we.pop("scoreboard_zoom", None)
        if scb_style is not None:
            we["scoreboard_style"] = scb_style
        else:
            we.pop("scoreboard_style", None)
        self.target_item._world_entry = we
        try:
            from activities.baseball_zones import apply_scoreboard_defaults
            apply_scoreboard_defaults(self.target_item)
        except Exception:
            pass
        from char_behavior import apply_entity_progress_state
        from flow import GameFlow

        try:
            apply_entity_progress_state(self.target_item, GameFlow().save_data)
        except Exception:
            pass
        cb = ctx.get("on_inst_saved")
        if callable(cb):
            cb()


class MapFieldDefaultsModal(_ConfigModal):
    """MAP world_data[map].field — 맵 진입 시 틸트/쉬어 + ambient SCREEN_FX + 기본 BGM.
    basic 탭의 ▶/■ 버튼으로 지정 BGM 을 에디터에서 미리들을 수 있다 (MusicManager).
    """

    tag = "map_field"
    title = "MAP FIELD / SCREEN FX / BGM"

    def get_sections(self):
        return [
            ("basic", "틸트 / 쉬어 / BGM"),
            ("cloud", "구름"),
            ("rain", "비"),
            ("vignette", "비네팅"),
            ("tone", "톤"),
        ]

    def get_section_rows(self):
        return map_field_defaults_modal_section_rows()

    def open_for_map(self, map_id: str, world_data: dict | None):
        """현재 맵의 field 블록을 모달에 로드."""
        mid = str(map_id or "").strip()
        row = (world_data or {}).get(mid) if mid else None
        field = row.get("field") if isinstance(row, dict) else None
        self.fields = map_field_defaults_to_fields(field if isinstance(field, dict) else {})
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def close(self):
        # 미리듣기가 에디터에 남지 않도록 모달 닫을 때 정지
        _editor_stop_map_music_preview()
        super().close()

    def _on_add_slot_click(self, add_id: str, ctx) -> None:
        if add_id == "_music:preview":
            _editor_preview_map_music(self.fields)
            self.dd_open = False
            self.active_field = None
            return
        if add_id == "_music:stop":
            _editor_stop_map_music_preview()
            self.dd_open = False
            self.active_field = None
            return
        super()._on_add_slot_click(add_id, ctx)

    def _on_dropdown_picked(self, key: str, value: str, ctx) -> None:
        # music 키를 고르면 바로 미리듣기(없음 선택 시 정지)
        if key == "map_music":
            if str(value or "").strip():
                _editor_preview_map_music(self.fields)
            else:
                _editor_stop_map_music_preview()

    def on_save(self, ctx):
        cb = ctx.get("on_map_field_defaults_saved")
        if callable(cb):
            cb(map_field_defaults_from_fields(self.fields))


class PresenceZoneModal(_ConfigModal):
    """MAP presence_zones — 화면/플레이어/지정 오브젝트 상태 오버레이."""

    tag = "presence_zone"
    title = "PRESENCE BOX"

    def __init__(self):
        super().__init__()
        self.edit_idx: Optional[int] = None
        self.rect: Optional[list] = None
        self.target_count: int = DEFAULT_PRESENCE_TARGETS

    def get_sections(self):
        return [
            ("basic", "기본"),
            ("field", "화면(틸트/쉬어)"),
            ("player", "플레이어"),
            ("targets", "지정 오브젝트"),
        ]

    def get_section_rows(self):
        return presence_zone_modal_section_rows(target_count=self.target_count)

    def _event_id_options(self, ctx) -> list:
        if (self.dd_key or "").startswith("tgt") and (self.dd_key or "").endswith("_name"):
            names = list(ctx.get("map_entity_names") or [])
            return [""] + sorted({str(n) for n in names if str(n).strip() and str(n).lower() != "player"})
        return super()._event_id_options(ctx)

    def _on_add_slot_click(self, add_id: str, ctx) -> None:
        if add_id == "_area:pick":
            cb = ctx.get("on_presence_area_pick")
            if callable(cb):
                cb()
            return
        if add_id == "_add:tgt":
            if self.target_count >= MAX_EXPAND_SLOTS:
                return
            self.target_count += 1
            p = f"tgt{self.target_count}_"
            self.fields[f"{p}name"] = ""
            _tune_fields_from_patch({}, self.fields, p)
            self.dd_open = False
            self.active_field = None
            self._scroll_to_bottom(ctx)
            return
        super()._on_add_slot_click(add_id, ctx)

    def open_new(self):
        self.edit_idx = None
        self.rect = None
        self.target_count = DEFAULT_PRESENCE_TARGETS
        self.fields = presence_zone_to_fields({}, target_count=self.target_count)[0]
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def open_edit(self, zone: dict, edit_idx: int):
        self.edit_idx = int(edit_idx)
        rect = zone.get("rect")
        self.rect = list(rect) if isinstance(rect, (list, tuple)) and len(rect) >= 4 else None
        self.fields, self.target_count = presence_zone_to_fields(zone, target_count=DEFAULT_PRESENCE_TARGETS)
        self.show = True
        self.scroll = 0
        self._reset_section()
        self.active_field = None
        self.dd_open = False

    def set_rect(self, rect):
        if isinstance(rect, (list, tuple)) and len(rect) >= 4:
            self.rect = [int(rect[0]), int(rect[1]), int(rect[2]), int(rect[3])]

    def on_save(self, ctx):
        rect = self.rect
        if not rect or rect[2] <= 0 or rect[3] <= 0:
            print("[PresenceZone] rect 미지정 — 저장 취소")
            return
        z = presence_zone_from_fields(self.fields, rect, target_count=self.target_count)
        cb = ctx.get("on_presence_zone_saved")
        if callable(cb):
            cb(z, self.edit_idx)


char_def_modal = CharDefModal()
char_inst_modal = CharInstModal()
obj_def_modal = ObjDefModal()
obj_inst_modal = ObjInstModal()
presence_zone_modal = PresenceZoneModal()
map_field_defaults_modal = MapFieldDefaultsModal()


def any_char_modal_open() -> bool:
    return (
        char_def_modal.show
        or char_inst_modal.show
        or obj_def_modal.show
        or obj_inst_modal.show
        or presence_zone_modal.show
        or map_field_defaults_modal.show
    )


def close_all_char_modals():
    char_def_modal.close()
    char_inst_modal.close()
    obj_def_modal.close()
    obj_inst_modal.close()
    presence_zone_modal.close()
    map_field_defaults_modal.close()
