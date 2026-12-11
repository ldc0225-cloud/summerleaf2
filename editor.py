import os

# 한글·중일 등 IME 후보 창(SDL). pygame/SDL 로드 전에 설정하는 것이 안전합니다.
os.environ.setdefault("SDL_IME_SHOW_UI", "1")

import math
import json
import re

import pygame
from data import CONFIG, OBJ_ASSETS, CHAR_ASSETS, UI_FONT_FILES, music_track_ids
from entity_defs import (
    CHAR_ADD_BEHAVIORS,
    CHAR_ADD_TYPES,
    FLOW_EVENT_LINKED_HEADER,
    OBJECT_ADD_CATEGORIES,
    build_editor_flow_catalog_rows,
    build_editor_placed_list_rows,
    unregister_catalog_asset,
    register_character_from_path,
    register_object_from_path,
    _safe_asset_id,
)
from char_editor_ui import (
    any_char_modal_open,
    char_def_modal,
    char_inst_modal,
    close_all_char_modals,
    map_field_defaults_modal,
    obj_def_modal,
    obj_inst_modal,
    presence_zone_modal,
)
from flow import (
    GameFlow,
    _flow_entity_catalog_entry,
    _flow_zone_entry,
    build_entity_flow_diagram,
    build_zone_flow_diagram,
    condition_step_chain_mode,
    merge_event_catalog,
    progress_value_key,
)
from field_runtime import build_step_from_editor_fields, fill_editor_fields_from_step
from engine import (
    FieldItem,
    BaseCharacter,
    MaskWalkingCharacter,
    draw_object_text_label,
    _clamp_wall_angle_deg,
    field_wall_angle_active,
    field_item_is_wall,
    field_wall_3d_flag,
    field_wall_dir_xy,
    field_wall_world_aabb,
    field_wall_editor_hit,
    field_wall_native_half_w,
)
from render_align import (
    bg_anchor,
    blit_topleft_bottom_center,
    left_edge_bottom_center_x,
    map_surface_to_world_xy,
    snap_render_zoom,
    world_to_map_surface_xy,
)
import editor_baseball as bb_ed
import editor_racing as rc_ed
import editor_font as font_ed
import editor_dialog as dlg_ed
import editor_text as ed_txt
from entity_defs import reload_entity_defs
from tools.editor_guard import changed_files, take_revisions
from tools.editor_navigation import linked_event_ids, relay, start_inbox
from tools.editor_help import draw_map_help

# events.json 섹션 (에디터 목록·저장 공통)
EDITOR_EVENT_SECTIONS = ("LOCAL", "GLOBAL", "SYNC", "FRAGMENTS")

# 에디터 레이아웃 — 좌·우 목록과 하단 설정을 넓히고 중앙 작업창은 그만큼 줄임
EDITOR_SIDEBAR_W = 292
EDITOR_TOP_BAR_H = 76
EDITOR_STATUS_BAR_H = 34
EDITOR_INSPECTOR_H = 118
EDITOR_LINE_H = 28
EDITOR_MAP_BOTTOM_H = EDITOR_STATUS_BAR_H + EDITOR_INSPECTOR_H
EDITOR_RIGHT_STEPS_TOP = EDITOR_TOP_BAR_H + 42

# 상단 맵 탭 바 — 가로 슬라이드 (맵이 많아지면 ◀▶ / 휠로 이동)
EDITOR_MAP_TAB_W = 104
EDITOR_MAP_TAB_STRIDE = 112
EDITOR_MAP_TAB_H = 34
EDITOR_MAP_TAB_Y = 12
EDITOR_MAP_TAB_ARROW_W = 28
EDITOR_MAP_TAB_SCROLL_STEP = 112  # 화살표 1회 = 탭 1칸


def _editor_map_tab_content_width(n_maps):
    """맵 탭 전체 가로 폭(px). n개면 (n-1)*stride + tab_w."""
    n = max(0, int(n_maps or 0))
    if n <= 0:
        return 0
    return (n - 1) * EDITOR_MAP_TAB_STRIDE + EDITOR_MAP_TAB_W


def _editor_map_tab_bar_layout(sidebar_w, merge_btn_x, n_maps, scroll_x):
    """
    상단 맵 선택 스트립 레이아웃.
    MERGE/DIALOG/FONT/PNG 왼쪽까지를 탭 영역으로 쓰고, 넘치면 ◀▶ + 클립 스크롤.

    Returns:
      dict: left_arrow, right_arrow, clip, scroll_x, max_scroll, need_scroll, strip_rect
    """
    pad = 8
    left = int(sidebar_w) + pad
    right = max(left, int(merge_btn_x) - pad)
    content_w = _editor_map_tab_content_width(n_maps)
    avail = max(0, right - left)
    y = EDITOR_MAP_TAB_Y
    h = EDITOR_MAP_TAB_H
    aw = EDITOR_MAP_TAB_ARROW_W
    need = content_w > avail and n_maps > 0
    if need:
        left_arrow = pygame.Rect(left, y, aw, h)
        right_arrow = pygame.Rect(right - aw, y, aw, h)
        clip_x = left_arrow.right + 4
        clip_r = right_arrow.left - 4
        clip = pygame.Rect(clip_x, y, max(0, clip_r - clip_x), h)
    else:
        left_arrow = None
        right_arrow = None
        clip = pygame.Rect(left, y, avail, h)
    max_scroll = max(0, content_w - int(clip.width))
    sx = int(max(0, min(max_scroll, int(scroll_x or 0))))
    return {
        "left_arrow": left_arrow,
        "right_arrow": right_arrow,
        "clip": clip,
        "scroll_x": sx,
        "max_scroll": max_scroll,
        "need_scroll": need,
        "content_w": content_w,
        "strip_rect": pygame.Rect(left, y, max(0, right - left), h),
    }


def _editor_map_tab_scroll_to_index(idx, clip_w, n_maps, scroll_x):
    """선택 탭이 보이도록 scroll_x 보정."""
    n = max(0, int(n_maps or 0))
    if n <= 0 or clip_w <= 0:
        return 0
    i = max(0, min(n - 1, int(idx or 0)))
    tab_l = i * EDITOR_MAP_TAB_STRIDE
    tab_r = tab_l + EDITOR_MAP_TAB_W
    sx = int(scroll_x or 0)
    if tab_l < sx:
        sx = tab_l
    elif tab_r > sx + int(clip_w):
        sx = tab_r - int(clip_w)
    max_scroll = max(0, _editor_map_tab_content_width(n) - int(clip_w))
    return max(0, min(max_scroll, sx))


def _editor_map_tab_index_at(mx, my, layout):
    """클립 안 클릭 → 맵 인덱스. 화살표/갭이면 None."""
    if not layout:
        return None
    clip = layout.get("clip")
    if clip is None or not clip.collidepoint(mx, my):
        return None
    local = int(mx) - int(clip.x) + int(layout.get("scroll_x") or 0)
    if local < 0:
        return None
    idx = local // EDITOR_MAP_TAB_STRIDE
    within = local % EDITOR_MAP_TAB_STRIDE
    if within >= EDITOR_MAP_TAB_W:
        return None
    return int(idx)


def _editor_map_view_h(screen_h, top_bar_h=EDITOR_TOP_BAR_H):
    """중앙 맵 작업면 높이(하단 설정·상태줄 제외)."""
    return max(120, int(screen_h) - int(top_bar_h) - EDITOR_MAP_BOTTOM_H)


def _editor_sidebar_list_bottom(screen_h):
    """좌·우 리스트 스크롤/클립 하단(인스펙터 위)."""
    return int(screen_h) - EDITOR_MAP_BOTTOM_H


def _editor_left_list_tops(top_bar_h):
    """좌측 리스트 시작 Y — metrics / 그리기 / 클릭 공통."""
    tb = int(top_bar_h)
    return {
        "flow": tb + 40,
        "map_tools": tb + 38,
        # 맵 진입 시 틸트/쉬어 기본값 (world_data[map].field) — 항상 표시
        "map_field_btn": tb + 74,
        "map_zone_btn": tb + 108,
        "map_bgzone_btn": tb + 142,
        "map_presence_btn": tb + 176,
        "map_objects": tb + 144,
        "map_zones": tb + 144,
        "map_bgzones": tb + 176,
        "map_presences": tb + 210,
    }


def _editor_entity_world_rect(o):
    """월드 픽셀 격자에 맞춘 AABB. 가로는 런타임과 동일하게 left_edge(발 정수 열, 홀수 폭 floor).
    entity_def_zoom(맵 objects[].zoom) 반영."""
    iw, ih = o.image.get_size()
    try:
        ez = float(getattr(o, "entity_def_zoom", 1.0) or 1.0)
    except Exception:
        ez = 1.0
    if abs(ez - 1.0) > 1e-4:
        iw = max(1, int(round(iw * ez)))
        ih = max(1, int(round(ih * ez)))
    frx = int(round(float(o.pos[0])))
    fry = int(round(float(o.pos[1])))
    try:
        wa = float(getattr(o, "wall_angle", 0.0) or 0.0)
    except (TypeError, ValueError):
        wa = 0.0
    if isinstance(o, FieldItem) and field_item_is_wall(o):
        try:
            h_off = float(getattr(o, "height", 0) or 0)
        except (TypeError, ValueError):
            h_off = 0.0
        return field_wall_world_aabb(frx, fry, iw, ih, wa, height=h_off)
    left = float(left_edge_bottom_center_x(frx, iw))
    top = float(fry) - float(ih)
    return pygame.Rect(int(left), int(top), iw, ih)


def _editor_pick_alpha_min():
    try:
        return max(1, min(255, int(CONFIG.get("EDITOR_PICK_ALPHA_MIN", 16) or 16)))
    except Exception:
        return 16


def _editor_entity_alpha_hit(o, wx, wy, *, alpha_min=None):
    """월드 좌표가 스프라이트의 보이는(불투명) 픽셀 위인지. entity_def_zoom 반영."""
    img = getattr(o, "image", None)
    if img is None:
        return False
    try:
        wa = float(getattr(o, "wall_angle", 0.0) or 0.0)
    except (TypeError, ValueError):
        wa = 0.0
    try:
        ez = float(getattr(o, "entity_def_zoom", 1.0) or 1.0)
    except Exception:
        ez = 1.0
    if isinstance(o, FieldItem) and field_item_is_wall(o):
        iw, ih = img.get_size()
        if abs(ez - 1.0) > 1e-4:
            iw = max(1, int(round(iw * ez)))
            ih = max(1, int(round(ih * ez)))
        try:
            h_off = float(getattr(o, "height", 0) or 0)
        except (TypeError, ValueError):
            h_off = 0.0
        return field_wall_editor_hit(
            float(o.pos[0]),
            float(o.pos[1]),
            iw,
            ih,
            wa,
            wx,
            wy,
            height=h_off,
        )
    rect = _editor_entity_world_rect(o)
    if rect is None:
        return False
    try:
        if not rect.collidepoint(float(wx), float(wy)):
            return False
    except Exception:
        return False
    try:
        iw0, ih0 = img.get_size()
    except Exception:
        return False
    # 줌된 AABB → 원본 픽셀 좌표로 역변환
    if rect.w <= 0 or rect.h <= 0:
        return False
    lx = int((float(wx) - float(rect.x)) * float(iw0) / float(rect.w))
    ly = int((float(wy) - float(rect.y)) * float(ih0) / float(rect.h))
    if lx < 0 or ly < 0 or lx >= iw0 or ly >= ih0:
        return False
    if alpha_min is None:
        alpha_min = _editor_pick_alpha_min()
    mask = _editor_surface_pick_mask(img, alpha_min=alpha_min)
    if mask is not None:
        try:
            return bool(mask.get_at((lx, ly)))
        except Exception:
            pass
    try:
        c = img.get_at((lx, ly))
        if len(c) >= 4:
            return int(c[3]) >= int(alpha_min)
        return True
    except Exception:
        return False


def _editor_surface_pick_mask(surf, *, alpha_min=None):
    """스프라이트 투명 영역 제외 픽용 bitmask (surf id 기준 캐시)."""
    if surf is None:
        return None
    if alpha_min is None:
        alpha_min = _editor_pick_alpha_min()
    cache = getattr(surf, "_editor_pick_mask_cache", None)
    if isinstance(cache, dict) and cache.get("alpha_min") == alpha_min and cache.get("surf_id") == id(surf):
        return cache.get("mask")
    try:
        mask = pygame.mask.from_surface(surf, alpha_min)
    except Exception:
        mask = None
    try:
        surf._editor_pick_mask_cache = {"surf_id": id(surf), "alpha_min": alpha_min, "mask": mask}
    except Exception:
        pass
    return mask


def _editor_surface_alpha_hit(surf, rect, px, py, *, alpha_min=None):
    """rect(스프라이트 배치) 안 (px,py)가 불투명 픽셀인지."""
    if surf is None or rect is None:
        return False
    try:
        if not rect.collidepoint(float(px), float(py)):
            return False
    except Exception:
        return False
    lx = int(px) - int(rect.x)
    ly = int(py) - int(rect.y)
    try:
        iw, ih = surf.get_size()
    except Exception:
        return False
    if lx < 0 or ly < 0 or lx >= iw or ly >= ih:
        return False
    if alpha_min is None:
        alpha_min = _editor_pick_alpha_min()
    mask = _editor_surface_pick_mask(surf, alpha_min=alpha_min)
    if mask is not None:
        try:
            return bool(mask.get_at((lx, ly)))
        except Exception:
            pass
    try:
        c = surf.get_at((lx, ly))
        if len(c) >= 4:
            return int(c[3]) >= int(alpha_min)
        return True
    except Exception:
        return False


def _editor_entity_alpha_hit_rect(o, sel_rect, *, alpha_min=None):
    """선택 사각형과 스프라이트 불투명 영역이 겹치는지."""
    img = getattr(o, "image", None)
    if img is None:
        return False
    r = _editor_entity_world_rect(o)
    try:
        inter = r.clip(sel_rect)
    except Exception:
        return False
    if inter.width <= 0 or inter.height <= 0:
        return False
    try:
        wa = float(getattr(o, "wall_angle", 0.0) or 0.0)
    except (TypeError, ValueError):
        wa = 0.0
    if isinstance(o, FieldItem) and field_item_is_wall(o):
        return True
    if alpha_min is None:
        alpha_min = _editor_pick_alpha_min()
    mask = _editor_surface_pick_mask(img, alpha_min=alpha_min)
    if mask is None:
        return True
    try:
        chunk = pygame.mask.Mask((int(inter.width), int(inter.height)), fill=True)
        if mask.overlap(chunk, (int(inter.x - r.x), int(inter.y - r.y))) is not None:
            return True
    except Exception:
        pass
    return False


def _editor_draw_height_span_on_map(
    surf,
    start_x,
    start_y,
    world_x,
    world_y,
    height_px,
    bg_orig_w,
    bg_orig_h,
    scaled_w,
    scaled_h,
    selected=False,
):
    """
    맵 편집용: 배경과 동일 scale 비율로 월드→맵 픽셀 변환 후 세로선(스프라이트 발 열과 동일).
    """
    try:
        h = float(height_px)
    except (TypeError, ValueError):
        return
    if h <= 0.0:
        return
    bg_ix = int(round(float(start_x)))
    bg_iy = int(round(float(start_y)))
    fpx, anchor_y_scr = world_to_map_surface_xy(
        bg_ix, bg_iy, float(world_x), float(world_y), bg_orig_w, bg_orig_h, scaled_w, scaled_h, 0.0
    )
    _, feet_y_scr = world_to_map_surface_xy(
        bg_ix, bg_iy, float(world_x), float(world_y), bg_orig_w, bg_orig_h, scaled_w, scaled_h, h
    )
    x = int(fpx)
    y0, y1 = (int(feet_y_scr), int(anchor_y_scr)) if feet_y_scr <= anchor_y_scr else (int(anchor_y_scr), int(feet_y_scr))
    if abs(y1 - y0) < 1:
        return
    z_vis = float(scaled_w) / float(max(1, int(bg_orig_w)))
    lw = max(1, min(4, int(round(z_vis * 1.2))))
    if selected:
        line_c, ac, fc = (68, 138, 255), (110, 190, 255), (150, 215, 255)
    else:
        line_c, ac, fc = (52, 108, 188), (85, 145, 200), (115, 175, 215)
    pygame.draw.line(surf, line_c, (x, y0), (x, y1), lw)
    r = max(2, int(round(2.5 * z_vis)))
    pygame.draw.circle(surf, ac, (x, int(anchor_y_scr)), r, 1)
    pygame.draw.circle(surf, fc, (x, int(feet_y_scr)), r, 1)


def _editor_entity_play_hidden(ent) -> bool:
    """플레이 중 숨김(is_visible=false) — 에디터에서는 윤곽 고스트로 표시."""
    return not bool(getattr(ent, "is_visible", True))


def _editor_draw_hidden_entity_ghost(surf, s_img, x, y, *, selected=False):
    """
    is_visible=false 엔티티: 반투명 실루엣 + 윤곽선 (맵 편집·배치용).
    플레이어 화면과 달리 에디터에서는 위치 확인·선택이 가능해야 함.
    """
    try:
        w, h = s_img.get_width(), s_img.get_height()
    except Exception:
        return
    if w < 1 or h < 1:
        return
    ghost = s_img.copy()
    ghost.set_alpha(72 if selected else 48)
    surf.blit(ghost, (int(x), int(y)))
    outline = (255, 210, 90) if selected else (110, 210, 255)
    # 모서리 브라켓 (전체 rect 테두리 대신 — 덜 방해)
    corner = max(4, min(14, min(w, h) // 6))
    cx, cy = int(x), int(y)
    for ox, oy, dx, dy in (
        (0, 0, 1, 1),
        (w - 1, 0, -1, 1),
        (0, h - 1, 1, -1),
        (w - 1, h - 1, -1, -1),
    ):
        px, py = cx + ox, cy + oy
        pygame.draw.line(surf, outline, (px, py), (px + dx * corner, py), 2)
        pygame.draw.line(surf, outline, (px, py), (px, py + dy * corner), 2)


def _editor_entity_view_key(o):
    """에디터 전용 뷰 숨김 집합 키 (맵 리로드 후에도 name+좌표로 유지)."""
    try:
        nm = str(getattr(o, "name", "") or "")
        px = int(round(float(o.pos[0])))
        py = int(round(float(o.pos[1])))
        kind = type(o).__name__
        return (nm, px, py, kind)
    except Exception:
        return ("?", id(o))


def _editor_hide_large_min_px():
    """큰 스프라이트 숨김 기준(원본 이미지 긴 변 px)."""
    try:
        return max(32, int(CONFIG.get("EDITOR_HIDE_LARGE_MIN_PX", 160) or 160))
    except Exception:
        return 160


def _editor_entity_is_view_hidden(o, *, hide_large, hidden_keys, is_player=False):
    """
    에디터 뷰 전용 숨김(스프라이트 대신 이름 칩).
    world_data / is_visible 과 무관 — 편집 편의용.
    선택 숨김은 o._editor_view_hidden (드래그해도 유지) + hidden_keys(재로드 복원).
    """
    if o is None or is_player:
        return False
    try:
        if bool(getattr(o, "_editor_view_hidden", False)):
            return True
    except Exception:
        pass
    try:
        if _editor_entity_view_key(o) in (hidden_keys or set()):
            return True
    except Exception:
        pass
    if hide_large:
        try:
            img = getattr(o, "image", None)
            if img is not None:
                iw, ih = img.get_size()
                if max(int(iw), int(ih)) >= _editor_hide_large_min_px():
                    return True
        except Exception:
            pass
    return False


def _editor_entity_chip_world_rect(o, half=20):
    """뷰 숨김 시 선택용 작은 박스(발 앵커 기준, 월드 px)."""
    try:
        frx = int(round(float(o.pos[0])))
        fry = int(round(float(o.pos[1])))
    except Exception:
        return pygame.Rect(0, 0, 1, 1)
    h = max(10, int(half))
    w = max(28, int(half) * 2)
    # 발 위에 붙는 작은 라벨 영역
    return pygame.Rect(frx - w // 2, fry - h - 4, w, h + 8)


def _editor_entity_chip_hit(o, wx, wy):
    return bool(_editor_entity_chip_world_rect(o).collidepoint(float(wx), float(wy)))


def _editor_draw_object_name_chip(
    surf,
    o,
    foot_px_x,
    foot_px_y,
    zoom_level,
    *,
    selected=False,
    label=None,
    font=None,
):
    """
    뷰 숨김 오브젝트: 스프라이트 대신 발 위치에 작은 이름 칩.
    선택·드래그는 칩(월드 chip rect)으로 가능.
    """
    try:
        text = str(label if label is not None else getattr(o, "name", "?") or "?")
    except Exception:
        text = "?"
    if len(text) > 18:
        text = text[:16] + "…"
    try:
        z = max(0.35, float(zoom_level))
    except Exception:
        z = 1.0
    if font is None:
        try:
            font = pygame.font.SysFont("malgungothic", max(10, int(11 * min(1.5, z))))
        except Exception:
            font = pygame.font.Font(None, max(12, int(14 * min(1.5, z))))
    try:
        ts = font.render(text, True, (20, 24, 30) if not selected else (20, 20, 10))
    except Exception:
        return
    pad_x = max(4, int(5 * z))
    pad_y = max(2, int(3 * z))
    tw, th = ts.get_width(), ts.get_height()
    bw = tw + pad_x * 2
    bh = th + pad_y * 2
    cx = int(round(float(foot_px_x)))
    cy = int(round(float(foot_px_y)))
    rect = pygame.Rect(cx - bw // 2, cy - bh - max(2, int(3 * z)), bw, bh)
    fill = (255, 230, 120) if selected else (210, 225, 240)
    border = (255, 200, 40) if selected else (80, 110, 150)
    try:
        chip = pygame.Surface((bw, bh), pygame.SRCALPHA)
        chip.fill((*fill, 230))
        surf.blit(chip, rect.topleft)
    except Exception:
        pygame.draw.rect(surf, fill, rect)
    pygame.draw.rect(surf, border, rect, max(1, int(round(z))), border_radius=3)
    surf.blit(ts, (rect.x + pad_x, rect.y + pad_y))
    # 발 위치 점
    pygame.draw.circle(surf, border, (cx, cy), max(2, int(round(2.2 * z))), 0)


def _editor_pick_top_node(objs, npcs, wx, wy, *, view_hidden_fn=None):
    """화면상 위에 가까운 것 우선(레이어·y 정렬)으로 한 개만.
    view_hidden_fn(o)=True 이면 전체 스프라이트 대신 작은 이름칩만 히트(뒤 오브젝트 편집용).
    """
    def _ysort_y(ent):
        try:
            y = float(ent.pos[1])
        except Exception:
            return 0.0
        mode = str(getattr(ent, "ysort_mode", "ground") or "ground").strip().lower()
        if mode == "visual":
            try:
                h = float(getattr(ent, "height", 0) or 0)
            except Exception:
                h = 0.0
            return y - h
        return y

    objs_to_check = sorted(objs + npcs, key=lambda x: (getattr(x, "layer", 0), _ysort_y(x)), reverse=True)
    for o in objs_to_check:
        try:
            vh = bool(view_hidden_fn(o)) if callable(view_hidden_fn) else False
        except Exception:
            vh = False
        if vh:
            if _editor_entity_chip_hit(o, wx, wy):
                return o
        elif _editor_entity_alpha_hit(o, wx, wy):
            return o
    return None


def editor_snap_pick_world_xy(wx, wy, grid_px, fine_shift_held):
    """
    스텝 좌표 픽 / 존 사각형 지정 등: 기본은 월드 격자(바닥)에 스냅.
    Shift 누르면 1픽셀 단위(반올림) 미세 — 오브젝트 배치(swx)와 동일 정책.
    """
    if fine_shift_held:
        return int(round(float(wx))), int(round(float(wy)))
    g = max(1, int(grid_px))
    return (int(float(wx)) // g) * g, (int(float(wy)) // g) * g


def _editor_nodes_in_world_rect(objs, npcs, x1, y1, x2, y2, *, view_hidden_fn=None):
    """월드 좌표 사각형과 스프라이트(또는 뷰숨김 칩)가 겹치는 오브젝트·NPC 전부."""
    ax, bx = min(float(x1), float(x2)), max(float(x1), float(x2))
    ay, by = min(float(y1), float(y2)), max(float(y1), float(y2))
    rw, rh = max(1, int(math.ceil(bx - ax))), max(1, int(math.ceil(by - ay)))
    r = pygame.Rect(int(ax), int(ay), rw, rh)
    out = []
    for o in sorted(objs + npcs, key=lambda x: (getattr(x, "layer", 0), x.pos[1])):
        try:
            vh = bool(view_hidden_fn(o)) if callable(view_hidden_fn) else False
        except Exception:
            vh = False
        if vh:
            if r.colliderect(_editor_entity_chip_world_rect(o)):
                out.append(o)
        elif _editor_entity_alpha_hit_rect(o, r):
            out.append(o)
    return out


def _editor_event_preview_map(edata, map_list):
    """에디터에서 스텝 미리보기용 맵: work_map 우선, 그다음 일반 map_id."""
    wm = str(edata.get("work_map") or "").strip()
    if wm and wm in map_list:
        return wm
    mid = edata.get("map_id")
    if mid in ("ALL", "__GLOBAL__", "", None):
        return None
    mid = str(mid).strip() if mid is not None else ""
    if mid in map_list:
        return mid
    return None


def _parse_editor_json_kv_blob(text: str):
    """
    에디터 Result Opt 등: 객체 1개를 dict 로 파싱.
    - 권장(따옴표 없이): progress_x: 1001  또는  progress_x = 1001
    - 허용: "progress_x": 1001  /  { "progress_x": 1001 }
    실패 시 None.
    """
    s = (text or "").strip()
    if not s:
        return {}
    # 1) 정식 JSON
    try:
        if s.startswith("{"):
            obj = json.loads(s)
        else:
            obj = json.loads("{" + s + "}")
        if isinstance(obj, dict):
            return obj
    except Exception:
        pass
    # 2) 따옴표 없는 key: value / key = value 나열 (쉼표·줄바꿈 구분)
    out = {}
    chunks = []
    buf = ""
    depth = 0
    for ch in s:
        if ch in "{[":
            depth += 1
            buf += ch
        elif ch in "}]":
            depth = max(0, depth - 1)
            buf += ch
        elif ch in (",", "\n", ";") and depth == 0:
            if buf.strip():
                chunks.append(buf.strip())
            buf = ""
        else:
            buf += ch
    if buf.strip():
        chunks.append(buf.strip())
    if not chunks:
        return None
    for chunk in chunks:
        m = re.match(
            r'^["\']?([A-Za-z_][\w]*)["\']?\s*[:=]\s*(.+)$',
            chunk.strip(),
        )
        if not m:
            return None
        key = m.group(1)
        raw_v = m.group(2).strip().rstrip(",").strip()
        if (raw_v.startswith('"') and raw_v.endswith('"')) or (
            raw_v.startswith("'") and raw_v.endswith("'")
        ):
            out[key] = raw_v[1:-1]
            continue
        low = raw_v.lower()
        if low in ("true", "false"):
            out[key] = low == "true"
            continue
        if low in ("null", "none"):
            out[key] = None
            continue
        try:
            if re.fullmatch(r"-?\d+", raw_v):
                out[key] = int(raw_v)
            elif re.fullmatch(r"-?\d+\.\d+", raw_v):
                out[key] = float(raw_v)
            else:
                out[key] = raw_v
        except Exception:
            out[key] = raw_v
    return out


def _editor_coerce_result_value(raw):
    """result/RESULT 값 — 따옴표 없이 숫자·bool·문자 허용."""
    if raw is None:
        return None
    if isinstance(raw, (int, float, bool)):
        return raw
    s = str(raw).strip()
    if not s:
        return None
    if (s.startswith('"') and s.endswith('"')) or (s.startswith("'") and s.endswith("'")):
        s = s[1:-1]
    low = s.lower()
    if low in ("true", "false"):
        return low == "true"
    try:
        if re.fullmatch(r"-?\d+", s):
            return int(s)
        if re.fullmatch(r"-?\d+\.\d+", s):
            return float(s)
    except Exception:
        pass
    return s


def _editor_build_result_patch_from_fields(fields: dict) -> dict:
    """헤더 result / RESULT 스텝 공통 — 분리 필드 → patch dict.

    필드:
      res_prog      → mainprogress
      res_add_laugh → add_laugh_point
      res_key + res_op(=|+=) + res_val → 단일 키 갱신
      res_opt       → 추가 키(따옴표 없는 key: value 허용)
    """
    out = {}
    if not isinstance(fields, dict):
        return out
    rp = str(fields.get("res_prog") or "").strip()
    if rp:
        out["mainprogress"] = rp.strip("\"'")
    alp_raw = fields.get("res_add_laugh")
    if alp_raw is not None and str(alp_raw).strip() != "":
        alp = _editor_coerce_result_value(alp_raw)
        if alp is not None:
            out["add_laugh_point"] = alp
    rk = str(fields.get("res_key") or "").strip().strip("\"'")
    rv = fields.get("res_val")
    op = str(fields.get("res_op") or "=").strip() or "="
    if rk and rv is not None and str(rv).strip() != "":
        val = _editor_coerce_result_value(rv)
        if val is not None:
            if op in ("+=", "+"):
                if rk in ("laugh_point", "add_laugh_point"):
                    out["add_laugh_point"] = val
                else:
                    # 런타임 가산 키 — _apply_event_result_to_save 가 처리
                    out[f"+={rk}"] = val
            else:
                out[rk] = val
    ro = str(fields.get("res_opt") or "").strip()
    if ro:
        opt = _parse_editor_json_kv_blob(ro)
        if isinstance(opt, dict):
            out.update(opt)
    return out


def _result_to_res_fields(edata):
    """events.json result → 에디터 분리 필드."""
    res = edata.get("result") or {}
    if not isinstance(res, dict):
        res = {}
    prog = res.get("mainprogress", "")
    fields = {
        "res_prog": "" if prog is None else str(prog),
        "res_add_laugh": "",
        "res_key": "",
        "res_op": "=",
        "res_val": "",
        "res_opt": "",
        "res_session": "false",
    }
    rest = {
        k: v
        for k, v in res.items()
        if k not in ("mainprogress", "session", "persist", "type")
    }
    if "add_laugh_point" in rest:
        fields["res_add_laugh"] = str(rest.pop("add_laugh_point"))
    # +=key 형태
    add_keys = [k for k in list(rest.keys()) if str(k).startswith("+=")]
    for ak in add_keys:
        if not fields["res_key"]:
            fields["res_key"] = str(ak)[2:]
            fields["res_op"] = "+="
            fields["res_val"] = "" if rest.pop(ak) is None else str(rest.pop(ak))
        else:
            break
    # 단일 남은 키는 key/val 로, 여러 개면 opt JSON(따옴표 없이)
    if len(rest) == 1 and not fields["res_key"]:
        k, v = next(iter(rest.items()))
        fields["res_key"] = str(k)
        fields["res_op"] = "="
        fields["res_val"] = "" if v is None else str(v)
    elif rest:
        parts = []
        for k, v in rest.items():
            if isinstance(v, str):
                parts.append(f"{k}: {v}")
            else:
                parts.append(f"{k}: {json.dumps(v, ensure_ascii=False)}")
        fields["res_opt"] = ", ".join(parts)
    return fields


def _escape_fields_from_edata(edata):
    ex = edata.get("escape") if isinstance(edata.get("escape"), dict) else {}
    em = (ex.get("mode") or "none").strip().lower()
    if em not in ("none", "click", "key", "condition"):
        em = "none"
    ea = (ex.get("action") or "end").strip().lower()
    if ea not in ("end", "break_loop"):
        ea = "end"
    return em, ea, str(ex.get("key") or ""), str(ex.get("condition") or "")


def _editor_split_condition_expr(expr: str):
    """'progress_x == 1002' → (var, op, val). 실패 시 ('','','')."""
    s = str(expr or "").strip()
    if not s:
        return "", "", ""
    m = re.match(
        r'^["\']?([A-Za-z_][\w]*)["\']?\s*(==|!=|>=|<=|>|<|notin|in)\s*(.+)$',
        s,
        re.I,
    )
    if not m:
        return "", "", ""
    return m.group(1), m.group(2), m.group(3).strip().strip("\"'")


def _editor_join_condition_parts(var: str, op: str, val: str) -> str:
    v = str(var or "").strip().strip("\"'")
    o = str(op or "").strip() or "=="
    raw = str(val or "").strip()
    if not v or raw == "":
        return ""
    coerced = _editor_coerce_result_value(raw)
    if isinstance(coerced, str):
        right = coerced
    else:
        right = str(coerced)
    return f"{v} {o} {right}"


def _editor_default_event_input_fields(*, cat="LOCAL", eid="", title=""):
    return {
        "cat": cat,
        "eid": eid,
        "title": title,
        "res_prog": "",
        "res_key": "",
        "res_op": "=",
        "res_val": "",
        "res_add_laugh": "",
        "res_opt": "",
        "trigger": "auto",
        "condition": "",
        "cond_var": "",
        "cond_op": "==",
        "cond_val": "",
        "priority": "100",
        "work_map": "",
        "escape_mode": "none",
        "escape_action": "end",
        "escape_key": "",
        "escape_condition": "",
    }


def _editor_fill_event_settings_from_edata(cat, eid, edata):
    """이벤트 설정 모달 필드 채우기 (EVENT 목록·FLOW 차트 공통)."""
    res_fields = _result_to_res_fields(edata)
    pr = edata.get("priority", 100)
    try:
        pr = int(pr)
    except (TypeError, ValueError):
        pr = 100
    em, ea, ek, ec = _escape_fields_from_edata(edata)
    cond_full = str(edata.get("condition") or "")
    cv, co, cval = _editor_split_condition_expr(cond_full)
    out = {
        "cat": cat,
        "eid": eid,
        "title": edata.get("title", eid),
        "trigger": str(edata.get("trigger") or "auto"),
        "condition": cond_full if not (cv and co) else "",
        "cond_var": cv,
        "cond_op": co or "==",
        "cond_val": cval,
        "priority": str(pr),
        "work_map": str(edata.get("work_map") or ""),
        "escape_mode": em,
        "escape_action": ea,
        "escape_key": ek,
        "escape_condition": ec,
    }
    out.update(res_fields)
    return out


# FLOW 네트워크 다이어그램 — 엔티티 → binding → 이벤트 → progress
_FLOW_ROW_Y_VAR = {"var": 44, "state": 128, "entity": 268, "zone": 268, "event": 408}
_FLOW_ROW_Y_ENTITY = {"entity": 56, "bind": 168, "event": 308, "state": 448}
_FLOW_ROW_Y_ZONE = {"zone": 56, "bind": 168, "event": 308, "state": 448}
_FLOW_NODE_W = 152
_FLOW_NODE_H = 52
_FLOW_NODE_GAP = 18


def _editor_flow_diagram_layout(diagram):
    mode = (diagram or {}).get("mode")
    if mode == "entity":
        return ("entity", "bind", "event", "state"), dict(_FLOW_ROW_Y_ENTITY)
    if mode == "zone":
        return ("zone", "bind", "event", "state"), dict(_FLOW_ROW_Y_ZONE)
    return ("var", "state", "entity", "zone", "event"), dict(_FLOW_ROW_Y_VAR)


def _editor_flow_node_sort_key(node):
    sk = node.get("sort_key", node.get("label", ""))
    if node.get("kind") == "state":
        try:
            return (1, int(str(sk)))
        except (TypeError, ValueError):
            return (2, str(sk))
    return (0, str(sk))


def _editor_flow_draw_arrow(surface, color, p0, p1, width=2, head=8):
    """p0 → p1 방향 화살표."""
    pygame.draw.line(surface, color, p0, p1, width)
    dx = float(p1[0] - p0[0])
    dy = float(p1[1] - p0[1])
    ln = math.hypot(dx, dy)
    if ln < 1.0:
        return
    ux, uy = dx / ln, dy / ln
    px, py = -uy, ux
    tip = (int(p1[0]), int(p1[1]))
    back = (int(p1[0] - ux * head), int(p1[1] - uy * head))
    p2 = (int(back[0] + px * head * 0.45), int(back[1] + py * head * 0.45))
    p3 = (int(back[0] - px * head * 0.45), int(back[1] - py * head * 0.45))
    pygame.draw.polygon(surface, color, [tip, p2, p3])


def _editor_flow_open_entity_modal(name, entity_kind, *, on_map=False, objs=None, npcs=None):
    """FLOW 차트·사이드바 — 타입/맵 인스턴스 상호작용 모달."""
    nm = str(name or "").strip()
    if not nm:
        return
    ek = str(entity_kind or "").lower()
    if on_map:
        if ek in ("char", "npc"):
            for n in npcs or []:
                if getattr(n, "name", None) == nm:
                    char_inst_modal.open(n)
                    return
        else:
            for o in objs or []:
                if getattr(o, "name", None) == nm:
                    obj_inst_modal.open(o)
                    return
    _editor_open_interact_type_modal(nm)


def _editor_flow_paint_diagram(surface, area, diagram, scroll_x, scroll_y, font, title_font):
    """
    FLOW 작업화면 — 캐릭터/오브젝트·binding·이벤트·progress 상자와 화살표.
    """
    hits = []
    surface.fill((22, 24, 30))
    if not diagram or (not diagram.get("var") and not diagram.get("entity_name")):
        surface.blit(font.render("왼쪽에서 항목 선택", True, (160, 170, 190)), (24, 40))
        return hits

    nodes = diagram.get("nodes") or []
    edges = diagram.get("edges") or []
    scroll = max(0, int(scroll_y or 0))
    scroll_h = max(0, int(scroll_x or 0))
    ox = int(area.x) - scroll_h
    oy = int(area.y) - scroll
    aw = max(320, int(area.width))

    is_entity = diagram.get("mode") == "entity"
    is_zone = diagram.get("mode") == "zone"
    if is_zone:
        title = f"FLOW · BOX {diagram.get('zone_name', '')}"
        legend = "이벤트 박스 → 트리거/조건 → 이벤트 → progress"
    elif is_entity:
        ek = diagram.get("entity_kind", "obj")
        tag = "NPC" if ek == "npc" else "OBJ"
        title = f"FLOW · {tag} {diagram.get('entity_name', '')}"
        legend = "캐릭터/오브젝트 → 조건(binding) → 이벤트 → progress"
    else:
        title = f"FLOW · {diagram.get('var')}"
        legend = "변수 → 상태 → 오브젝트/NPC → 이벤트 → result(상태)"

    surface.blit(title_font.render(title, True, (255, 230, 160)), (ox + 12, oy + 8))
    leg_y = oy + 28
    surface.blit(font.render(legend, True, (130, 145, 165)), (ox + 12, leg_y))
    note = str(diagram.get("note") or "")
    if note:
        surface.blit(font.render(note, True, (200, 140, 140)), (ox + 12, leg_y + 18))

    if not nodes:
        surface.blit(
            font.render("연결된 binding·이벤트가 없습니다.", True, (200, 160, 160)),
            (ox + 24, oy + 100),
        )
        return hits

    kind_styles = {
        "var": ((42, 38, 62), (180, 160, 255)),
        "state": ((55, 48, 28), (220, 190, 90)),
        "entity": ((48, 42, 30), (180, 150, 90)),
        "bind": ((38, 48, 58), (100, 180, 220)),
        "zone": ((40, 52, 40), (130, 200, 130)),
        "event": ((32, 42, 58), (120, 160, 220)),
    }
    row_kinds, row_y_map = _editor_flow_diagram_layout(diagram)
    by_kind = {k: [] for k in row_kinds}
    for n in nodes:
        k = n.get("kind") or "event"
        if k in by_kind:
            by_kind[k].append(n)

    node_rect = {}
    for kind in row_kinds:
        row = sorted(by_kind[kind], key=_editor_flow_node_sort_key)
        if not row:
            continue
        ncol = len(row)
        span = ncol * (_FLOW_NODE_W + _FLOW_NODE_GAP) - _FLOW_NODE_GAP
        x0 = ox + max(20, (aw - span) // 2)
        ry = oy + row_y_map.get(kind, 200)
        for i, n in enumerate(row):
            r = pygame.Rect(
                x0 + i * (_FLOW_NODE_W + _FLOW_NODE_GAP),
                ry,
                _FLOW_NODE_W,
                _FLOW_NODE_H,
            )
            node_rect[n["id"]] = r

    def _anchor_bottom_mid(rect):
        return (rect.centerx, rect.bottom)

    def _anchor_top_mid(rect):
        return (rect.centerx, rect.top)

    def _anchor_side_toward(rect, target_x):
        if target_x < rect.centerx:
            return (rect.left, rect.centery)
        return (rect.right, rect.centery)

    for e in edges:
        r0 = node_rect.get(e.get("from"))
        r1 = node_rect.get(e.get("to"))
        if not r0 or not r1:
            continue
        col = (255, 170, 70) if e.get("cycle") else (100, 175, 230)
        k0 = (e.get("from") or "").split(":", 1)[0]
        k1 = (e.get("to") or "").split(":", 1)[0]
        if k0 == "evt" and k1 == "state" and r1.centery < r0.centery:
            p0 = _anchor_side_toward(r0, r1.centerx)
            p1 = _anchor_side_toward(r1, r0.centerx)
            mid_x = max(r0.right, r1.right) + 36
            pts = [p0, (mid_x, p0[1]), (mid_x, p1[1]), p1]
            for i in range(len(pts) - 1):
                _editor_flow_draw_arrow(surface, col, pts[i], pts[i + 1], width=2)
        elif r1.centery > r0.centery:
            _editor_flow_draw_arrow(
                surface, col, _anchor_bottom_mid(r0), _anchor_top_mid(r1), width=2
            )
        else:
            _editor_flow_draw_arrow(
                surface, col, r0.center, r1.center, width=2
            )
        lbl = str(e.get("label") or "")
        if lbl:
            mx = (r0.centerx + r1.centerx) // 2
            my = (r0.centery + r1.centery) // 2
            surface.blit(font.render(lbl[:22], True, col), (mx - 20, my - 8))

    default_val = str(diagram.get("default") or "")
    for n in nodes:
        r = node_rect.get(n["id"])
        if not r:
            continue
        kind = n.get("kind") or "event"
        fill, border = kind_styles.get(kind, ((40, 40, 50), (140, 140, 160)))
        if kind == "state" and default_val and n.get("label") == f"= {default_val}":
            fill = (68, 58, 32)
            border = (255, 200, 90)
        pygame.draw.rect(surface, fill, r, border_radius=6)
        pygame.draw.rect(surface, border, r, 2, border_radius=6)
        surface.blit(font.render(n.get("label", ""), True, (245, 245, 250)), (r.x + 8, r.y + 10))
        sub = str(n.get("sublabel") or "")
        if sub:
            surface.blit(font.render(sub[:22], True, (160, 170, 185)), (r.x + 8, r.y + 28))
        hit = dict(n.get("hit") or {})
        if hit.get("action"):
            row = dict(hit)
            row["rect"] = r.copy()
            hits.append(row)

    return hits


def _editor_flow_diagram_content_size(diagram, view_w):
    """FLOW 다이어그램 콘텐츠 가로·세로 범위 (스크롤/패닝 상한)."""
    if not diagram:
        return 800, 480
    nodes = diagram.get("nodes") or []
    _, row_y_map = _editor_flow_diagram_layout(diagram)
    kinds = {n.get("kind") for n in nodes}
    max_y = 0
    for k in kinds:
        max_y = max(max_y, row_y_map.get(k, 0))
    content_h = max(520, max_y + _FLOW_NODE_H + 100)
    by_kind = {}
    for n in nodes:
        by_kind.setdefault(n.get("kind") or "event", []).append(n)
    max_cols = max((len(v) for v in by_kind.values()), default=1)
    content_w = max(
        int(view_w),
        40 + max_cols * (_FLOW_NODE_W + _FLOW_NODE_GAP),
    )
    return content_w, content_h


def _editor_flow_diagram_content_height(diagram, view_w=800):
    return _editor_flow_diagram_content_size(diagram, view_w)[1]


def _draw_dropdown_with_scrollbar(screen, font, rect, options, selected_index, scroll_px, item_h, colors):
    """
    드롭다운 리스트 + 스크롤바 (윈도우 스타일 느낌의 최소 구현).
    - rect: 리스트 영역
    - scroll_px: 픽셀 스크롤 (0..max)
    """
    bg = colors.get("bg", (28, 28, 36))
    border = colors.get("border", (150, 155, 175))
    hover = colors.get("hover", (52, 56, 70))
    cur_bg = colors.get("cur_bg", (60, 60, 90))
    text = colors.get("text", (235, 235, 240))
    text_dim = colors.get("text_dim", (200, 200, 200))
    sb_track = colors.get("sb_track", (18, 18, 24))
    sb_thumb = colors.get("sb_thumb", (110, 120, 150))
    sb_thumb2 = colors.get("sb_thumb2", (140, 150, 180))

    pygame.draw.rect(screen, bg, rect)
    pygame.draw.rect(screen, border, rect, 1)

    n_opt = len(options or [])
    total_h = n_opt * item_h
    vis_h = max(1, rect.height)
    max_scroll = max(0, total_h - vis_h)
    sp = int(max(0, min(max_scroll, scroll_px or 0)))

    # rows
    prev_clip = screen.get_clip()
    screen.set_clip(rect)
    mx, my = pygame.mouse.get_pos()
    for i, opt in enumerate(options or []):
        iy = rect.y + i * item_h - sp
        if iy + item_h <= rect.y or iy >= rect.bottom:
            continue
        row = pygame.Rect(rect.x, iy, rect.width, item_h)
        is_cur = (i == selected_index)
        is_hover = row.collidepoint(mx, my)
        if is_cur:
            pygame.draw.rect(screen, cur_bg, row)
        elif is_hover:
            pygame.draw.rect(screen, hover, row)
        txt = str(opt)
        if len(txt) > 36:
            txt = txt[:33] + "..."
        screen.blit(font.render(txt, True, text if (is_cur or is_hover) else text_dim), (row.x + 6, row.y + 4))
    screen.set_clip(prev_clip)

    track = None
    thumb = None
    thumb_h = None

    # scrollbar
    if max_scroll > 0:
        sb_w = 10
        track = pygame.Rect(rect.right - sb_w, rect.y + 1, sb_w - 1, rect.height - 2)
        pygame.draw.rect(screen, sb_track, track)
        thumb_h = max(18, int(track.height * (vis_h / total_h)))
        thumb_y = track.y + int((track.height - thumb_h) * (sp / max_scroll))
        thumb = pygame.Rect(track.x + 1, thumb_y, track.width - 2, thumb_h)
        pygame.draw.rect(screen, sb_thumb, thumb, border_radius=3)
        pygame.draw.rect(screen, sb_thumb2, thumb, 1, border_radius=3)
    return {
        "max_scroll": max_scroll,
        "scroll_px": sp,
        "track": track,
        "thumb": thumb,
        "thumb_h": thumb_h,
    }


def _editor_parse_rgb_triplet(s):
    """'R,G,B' 또는 [r,g,b] → (r,g,b) 튜플. 실패 시 None."""
    if isinstance(s, (list, tuple)) and len(s) >= 3:
        try:
            return (int(s[0]), int(s[1]), int(s[2]))
        except Exception:
            return None
    raw = str(s or "").strip()
    if not raw:
        return None
    parts = [p.strip() for p in raw.replace(" ", "").split(",")]
    if len(parts) < 3:
        return None
    try:
        return (int(parts[0]), int(parts[1]), int(parts[2]))
    except Exception:
        return None


def _editor_opt_bool_text(val) -> str:
    """JSON bool → 에디터 드롭다운. False 를 `or ''` 로 지우면 show_name 이 비어 저장 시 키가 사라짐."""
    if val is None:
        return ""
    if isinstance(val, bool):
        return "true" if val else "false"
    s = str(val).strip().lower()
    if s in ("1", "true", "t", "yes", "y", "on"):
        return "true"
    if s in ("0", "false", "f", "no", "n", "off"):
        return "false"
    return ""


def _editor_color_palette_entries():
    """CONFIG EDITOR_COLOR_PALETTE → [(이름, 'r,g,b'), ...]."""
    from data import CONFIG

    raw = CONFIG.get("EDITOR_COLOR_PALETTE") or []
    out = []
    for item in raw:
        if isinstance(item, dict):
            name = str(item.get("name") or item.get("label") or "").strip()
            rgb = item.get("rgb") or item.get("color")
            if isinstance(rgb, (list, tuple)) and len(rgb) >= 3:
                rgb_s = f"{int(rgb[0])},{int(rgb[1])},{int(rgb[2])}"
            else:
                rgb_s = str(rgb or "").strip()
            if rgb_s:
                out.append((name or rgb_s, rgb_s))
        elif isinstance(item, (list, tuple)) and len(item) >= 3:
            rgb_s = f"{int(item[0])},{int(item[1])},{int(item[2])}"
            out.append((rgb_s, rgb_s))
    if not out:
        out = [
            ("흰색", "255,255,255"),
            ("금색", "255,220,100"),
            ("빨강", "255,80,80"),
            ("파랑", "80,140,255"),
            ("초록", "100,220,120"),
        ]
    return out


def _editor_color_palette_option_to_rgb(option):
    s = str(option or "").strip()
    if "|" in s:
        return s.split("|", 1)[1].strip()
    if "·" in s:
        return s.split("·", 1)[1].strip()
    return s


def _step_row_color_palette(step_type, field_key):
    t = (step_type or "").upper()
    fk = (field_key or "").strip()
    return fk in ("color", "efx_color", "sfx_color", "sfx_rain_color", "sfx_vignette_color", "sfx_tone_color") and t in (
        "OVERLAY_UI",
        "ENTITY_FX",
        "SCREEN_FX",
        "FADEIN",
        "FADEOUT",
    )


def _editor_normalize_step_type(step_type, step=None):
    """에디터 표시용 스텝 타입. 구형 FX+kind / SCREEN_FLASH 등 → 전용 타입."""
    t = (step_type or "MOVE").upper()
    if t in ("APPLY_RESULT", "SET_PROGRESS"):
        return "RESULT"
    if t in ("SCREEN_FLASH", "SCREEN_SHAKE"):
        return "SCREEN_FX"
    if t != "FX" or not isinstance(step, dict):
        return t
    kind = str(step.get("kind") or step.get("name") or "").strip().lower()
    if kind in (
        "entity_fx",
        "entity_glow",
        "entity_tint",
        "entity_pulse",
        "entity_shimmer",
        "entity",
    ):
        return "ENTITY_FX"
    return "SCREEN_FX"


def _editor_screen_fx_kind_from_step(step, step_type_raw=""):
    """SCREEN_FX 편집용 kind (cloud|flash|shake|rain)."""
    tr = (step_type_raw or "").upper()
    if tr == "SCREEN_FLASH":
        return "flash"
    if tr == "SCREEN_SHAKE":
        return "shake"
    if tr == "FX":
        return "cloud"
    if not isinstance(step, dict):
        return "cloud"
    return _screen_fx_tab_kind({"sfx_kind": step.get("kind") or step.get("sfx_kind")})


def _draw_color_palette_dropdown(screen, font, rect, entries, selected_index, scroll_px, item_h, colors):
    """색상 팔레트 드롭다운 — 각 행에 스와치 + 이름."""
    bg = colors.get("bg", (28, 28, 36))
    border = colors.get("border", (150, 155, 175))
    hover = colors.get("hover", (52, 56, 70))
    cur_bg = colors.get("cur_bg", (60, 60, 90))
    text = colors.get("text", (235, 235, 240))
    text_dim = colors.get("text_dim", (200, 200, 200))
    sb_track = colors.get("sb_track", (18, 18, 24))
    sb_thumb = colors.get("sb_thumb", (110, 120, 150))
    sb_thumb2 = colors.get("sb_thumb2", (140, 150, 180))

    pygame.draw.rect(screen, bg, rect)
    pygame.draw.rect(screen, border, rect, 1)

    n_opt = len(entries or [])
    total_h = n_opt * item_h
    vis_h = max(1, rect.height)
    max_scroll = max(0, total_h - vis_h)
    sp = int(max(0, min(max_scroll, scroll_px or 0)))

    prev_clip = screen.get_clip()
    screen.set_clip(rect)
    mx, my = pygame.mouse.get_pos()
    for i, row_entry in enumerate(entries or []):
        if isinstance(row_entry, (list, tuple)) and len(row_entry) >= 2:
            name, rgb_s = str(row_entry[0]), str(row_entry[1])
        else:
            name, rgb_s = str(row_entry), str(row_entry)
        iy = rect.y + i * item_h - sp
        if iy + item_h <= rect.y or iy >= rect.bottom:
            continue
        row = pygame.Rect(rect.x, iy, rect.width, item_h)
        is_cur = i == selected_index
        is_hover = row.collidepoint(mx, my)
        if is_cur:
            pygame.draw.rect(screen, cur_bg, row)
        elif is_hover:
            pygame.draw.rect(screen, hover, row)
        triplet = _editor_parse_rgb_triplet(rgb_s) or (128, 128, 128)
        sw = pygame.Rect(row.x + 6, row.y + max(2, (item_h - 14) // 2), 14, min(14, item_h - 4))
        pygame.draw.rect(screen, triplet, sw)
        pygame.draw.rect(screen, (90, 90, 90), sw, 1)
        label = f"{name} · {rgb_s}" if name != rgb_s else rgb_s
        if len(label) > 34:
            label = label[:31] + "..."
        screen.blit(
            font.render(label, True, text if (is_cur or is_hover) else text_dim),
            (row.x + 26, row.y + 4),
        )
    screen.set_clip(prev_clip)

    track = None
    thumb = None
    thumb_h = None
    if max_scroll > 0:
        sb_w = 10
        track = pygame.Rect(rect.right - sb_w, rect.y + 1, sb_w - 1, rect.height - 2)
        pygame.draw.rect(screen, sb_track, track)
        thumb_h = max(18, int(track.height * (vis_h / total_h)))
        thumb_y = track.y + int((track.height - thumb_h) * (sp / max_scroll))
        thumb = pygame.Rect(track.x + 1, thumb_y, track.width - 2, thumb_h)
        pygame.draw.rect(screen, sb_thumb, thumb, border_radius=3)
        pygame.draw.rect(screen, sb_thumb2, thumb, 1, border_radius=3)
    return {
        "max_scroll": max_scroll,
        "scroll_px": sp,
        "track": track,
        "thumb": thumb,
        "thumb_h": thumb_h,
    }


# ---------------------------------------------------------------------------
# 직관적 색 선택기 — 팔레트 칩 + Hue 바 + SV 사각 (클릭으로 색 고르기)
# ---------------------------------------------------------------------------

_EDITOR_HUE_BAR_CACHE = {}
_EDITOR_SV_CACHE = {}


def _editor_hsv_from_rgb(r, g, b):
    r, g, b = [max(0, min(255, int(x))) / 255.0 for x in (r, g, b)]
    mx, mn = max(r, g, b), min(r, g, b)
    df = mx - mn
    if df < 1e-9:
        h = 0.0
    elif mx == r:
        h = ((g - b) / df) % 6.0
    elif mx == g:
        h = (b - r) / df + 2.0
    else:
        h = (r - g) / df + 4.0
    h = (h / 6.0) % 1.0
    s = 0.0 if mx < 1e-9 else df / mx
    return h, s, mx


def _editor_rgb_from_hsv(h, s, v):
    h = h % 1.0
    s = max(0.0, min(1.0, float(s)))
    v = max(0.0, min(1.0, float(v)))
    if s < 1e-9:
        c = int(round(v * 255))
        return (c, c, c)
    i = int(h * 6.0) % 6
    f = h * 6.0 - int(h * 6.0)
    p = v * (1.0 - s)
    q = v * (1.0 - f * s)
    t = v * (1.0 - (1.0 - f) * s)
    if i == 0:
        r, g, b = v, t, p
    elif i == 1:
        r, g, b = q, v, p
    elif i == 2:
        r, g, b = p, v, t
    elif i == 3:
        r, g, b = p, q, v
    elif i == 4:
        r, g, b = t, p, v
    else:
        r, g, b = v, p, q
    return (int(round(r * 255)), int(round(g * 255)), int(round(b * 255)))


def _editor_hue_bar_surf(w, h):
    w, h = max(8, int(w)), max(4, int(h))
    key = (w, h)
    hit = _EDITOR_HUE_BAR_CACHE.get(key)
    if hit is not None:
        return hit
    surf = pygame.Surface((w, h))
    for x in range(w):
        rgb = _editor_rgb_from_hsv(x / max(1, w - 1), 1.0, 1.0)
        pygame.draw.line(surf, rgb, (x, 0), (x, h - 1))
    _EDITOR_HUE_BAR_CACHE[key] = surf
    return surf


def _editor_sv_square_surf(w, h, hue):
    w, h = max(8, int(w)), max(8, int(h))
    hq = round(float(hue) % 1.0, 3)
    key = (w, h, hq)
    hit = _EDITOR_SV_CACHE.get(key)
    if hit is not None:
        return hit
    surf = pygame.Surface((w, h))
    pxa = pygame.PixelArray(surf)
    for y in range(h):
        vv = 1.0 - y / max(1, h - 1)
        for x in range(w):
            ss = x / max(1, w - 1)
            pxa[x, y] = _editor_rgb_from_hsv(hq, ss, vv)
    del pxa
    _EDITOR_SV_CACHE[key] = surf
    while len(_EDITOR_SV_CACHE) > 24:
        try:
            _EDITOR_SV_CACHE.pop(next(iter(_EDITOR_SV_CACHE)))
        except Exception:
            break
    return surf


def _editor_color_picker_open(store, key, anchor_rect, screen_w, screen_h):
    """store[key] 에 'r,g,b' 문자열을 쓰는 색 피커 상태."""
    rgb = _editor_parse_rgb_triplet(store.get(key) if store is not None else None) or (128, 128, 128)
    h, s, v = _editor_hsv_from_rgb(*rgb)
    pw = 300
    n_chips = max(1, len(_editor_color_palette_entries()))
    rows_n = max(1, (n_chips + 3) // 4)
    ph = 10 + 54 + rows_n * 30 + 6 + 16 + 8 + 72 + 38 + 10
    ax = int(getattr(anchor_rect, "x", 40) or 40)
    ay = int(getattr(anchor_rect, "bottom", 80) or 80) + 4
    sw = max(320, int(screen_w or 640))
    sh = max(240, int(screen_h or 480))
    x = max(8, min(sw - pw - 8, ax))
    y = max(8, min(sh - ph - 8, ay))
    if y + ph > sh - 8 and ay > ph + 20:
        y = max(8, int(getattr(anchor_rect, "y", ay)) - ph - 4)
    return {
        "store": store,
        "key": str(key or ""),
        "rgb": [int(rgb[0]), int(rgb[1]), int(rgb[2])],
        "hsv": [float(h), float(s), float(v)],
        "drag": None,
        "panel": pygame.Rect(x, y, pw, ph),
        "committed": False,
        "cancelled": False,
    }


def _editor_color_picker_sync_rgb(state):
    h, s, v = state["hsv"]
    state["rgb"] = list(_editor_rgb_from_hsv(h, s, v))


def _editor_color_picker_sync_hsv(state):
    r, g, b = state["rgb"]
    state["hsv"] = list(_editor_hsv_from_rgb(r, g, b))


def _editor_color_picker_commit(state):
    if not state or state.get("store") is None:
        return
    r, g, b = state["rgb"]
    state["store"][state["key"]] = f"{int(r)},{int(g)},{int(b)}"
    state["committed"] = True


def _editor_color_picker_layout(panel):
    pad = 10
    x0 = panel.x + pad
    y0 = panel.y + pad
    inner_w = panel.width - pad * 2
    preview = pygame.Rect(x0, y0, 44, 44)
    rgb_label = pygame.Rect(preview.right + 8, y0 + 4, inner_w - 52, 18)
    hint = pygame.Rect(preview.right + 8, y0 + 24, inner_w - 52, 18)
    chips_top = y0 + 54
    cols = 4
    chip_w = (inner_w - (cols - 1) * 4) // cols
    chip_h = 26
    entries = _editor_color_palette_entries()
    chip_rects = []
    for i, (name, rgb_s) in enumerate(entries):
        col = i % cols
        row = i // cols
        cx = x0 + col * (chip_w + 4)
        cy = chips_top + row * (chip_h + 4)
        chip_rects.append((pygame.Rect(cx, cy, chip_w, chip_h), name, rgb_s))
    rows_n = max(1, (len(entries) + cols - 1) // cols)
    hue_y = chips_top + rows_n * (chip_h + 4) + 6
    hue = pygame.Rect(x0, hue_y, inner_w, 16)
    sv = pygame.Rect(x0, hue.bottom + 8, inner_w, 72)
    ok = pygame.Rect(panel.right - pad - 64, panel.bottom - pad - 28, 64, 26)
    cancel = pygame.Rect(ok.x - 72, ok.y, 64, 26)
    return {
        "preview": preview,
        "rgb_label": rgb_label,
        "hint": hint,
        "chips": chip_rects,
        "hue": hue,
        "sv": sv,
        "ok": ok,
        "cancel": cancel,
    }


def _editor_draw_color_picker(screen, font, state):
    if not state:
        return None
    panel = state["panel"]
    lay = _editor_color_picker_layout(panel)
    pygame.draw.rect(screen, (36, 38, 46), panel, border_radius=6)
    pygame.draw.rect(screen, (170, 175, 195), panel, 2, border_radius=6)
    rgb = tuple(int(x) for x in state["rgb"])
    pygame.draw.rect(screen, rgb, lay["preview"], border_radius=4)
    pygame.draw.rect(screen, (220, 220, 220), lay["preview"], 1, border_radius=4)
    screen.blit(
        font.render(f"{rgb[0]},{rgb[1]},{rgb[2]}", True, (245, 245, 250)),
        (lay["rgb_label"].x, lay["rgb_label"].y),
    )
    screen.blit(
        font.render("칩·색띠·박스를 클릭", True, (160, 165, 180)),
        (lay["hint"].x, lay["hint"].y),
    )
    for rect, name, rgb_s in lay["chips"]:
        trip = _editor_parse_rgb_triplet(rgb_s) or (128, 128, 128)
        pygame.draw.rect(screen, trip, rect, border_radius=3)
        border = (255, 255, 255) if trip == rgb else (70, 70, 80)
        pygame.draw.rect(screen, border, rect, 2 if trip == rgb else 1, border_radius=3)
        lum = 0.299 * trip[0] + 0.587 * trip[1] + 0.114 * trip[2]
        tc = (20, 20, 20) if lum > 160 else (245, 245, 245)
        lab = name if len(name) <= 5 else name[:4] + "…"
        ts = font.render(lab, True, tc)
        screen.blit(ts, (rect.centerx - ts.get_width() // 2, rect.centery - ts.get_height() // 2))
    hue_s = _editor_hue_bar_surf(lay["hue"].width, lay["hue"].height)
    screen.blit(hue_s, lay["hue"].topleft)
    pygame.draw.rect(screen, (240, 240, 240), lay["hue"], 1)
    hx = lay["hue"].x + int(state["hsv"][0] * max(1, lay["hue"].width - 1))
    pygame.draw.line(screen, (255, 255, 255), (hx, lay["hue"].y - 1), (hx, lay["hue"].bottom), 2)
    pygame.draw.line(screen, (0, 0, 0), (hx + 1, lay["hue"].y - 1), (hx + 1, lay["hue"].bottom), 1)
    sv_s = _editor_sv_square_surf(lay["sv"].width, lay["sv"].height, state["hsv"][0])
    screen.blit(sv_s, lay["sv"].topleft)
    pygame.draw.rect(screen, (240, 240, 240), lay["sv"], 1)
    sx = lay["sv"].x + int(state["hsv"][1] * max(1, lay["sv"].width - 1))
    sy = lay["sv"].y + int((1.0 - state["hsv"][2]) * max(1, lay["sv"].height - 1))
    pygame.draw.circle(screen, (255, 255, 255), (sx, sy), 5, 2)
    pygame.draw.circle(screen, (0, 0, 0), (sx, sy), 6, 1)
    for btn, lab, bg in (
        (lay["ok"], "OK", (55, 110, 70)),
        (lay["cancel"], "취소", (80, 60, 60)),
    ):
        pygame.draw.rect(screen, bg, btn, border_radius=3)
        pygame.draw.rect(screen, (200, 200, 200), btn, 1, border_radius=3)
        ts = font.render(lab, True, (255, 255, 255))
        screen.blit(ts, (btn.centerx - ts.get_width() // 2, btn.centery - ts.get_height() // 2))
    return lay


def _editor_color_picker_set_from_pos(state, lay, kind, pos):
    mx, my = pos
    if kind == "hue":
        t = (mx - lay["hue"].x) / max(1, lay["hue"].width - 1)
        state["hsv"][0] = max(0.0, min(1.0, t))
        _editor_color_picker_sync_rgb(state)
    elif kind == "sv":
        sx = (mx - lay["sv"].x) / max(1, lay["sv"].width - 1)
        sy = (my - lay["sv"].y) / max(1, lay["sv"].height - 1)
        state["hsv"][1] = max(0.0, min(1.0, sx))
        state["hsv"][2] = max(0.0, min(1.0, 1.0 - sy))
        _editor_color_picker_sync_rgb(state)


def _editor_color_picker_handle_event(event, state):
    """피커 이벤트 처리. 반환: 'open' | 'done' | 'cancel' | None(비활성)."""
    if not state:
        return None
    lay = _editor_color_picker_layout(state["panel"])
    if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
        pos = event.pos
        if lay["ok"].collidepoint(pos):
            _editor_color_picker_commit(state)
            return "done"
        if lay["cancel"].collidepoint(pos):
            state["cancelled"] = True
            return "cancel"
        for rect, _name, rgb_s in lay["chips"]:
            if rect.collidepoint(pos):
                trip = _editor_parse_rgb_triplet(rgb_s) or (128, 128, 128)
                state["rgb"] = [int(trip[0]), int(trip[1]), int(trip[2])]
                _editor_color_picker_sync_hsv(state)
                _editor_color_picker_commit(state)
                return "done"
        if lay["hue"].collidepoint(pos):
            state["drag"] = "hue"
            _editor_color_picker_set_from_pos(state, lay, "hue", pos)
            return "open"
        if lay["sv"].collidepoint(pos):
            state["drag"] = "sv"
            _editor_color_picker_set_from_pos(state, lay, "sv", pos)
            return "open"
        if not state["panel"].collidepoint(pos):
            _editor_color_picker_commit(state)
            return "done"
        return "open"
    if event.type == pygame.MOUSEBUTTONUP and event.button == 1:
        state["drag"] = None
        return "open"
    if event.type == pygame.MOUSEMOTION and state.get("drag"):
        _editor_color_picker_set_from_pos(state, lay, state["drag"], event.pos)
        return "open"
    if event.type == pygame.KEYDOWN:
        if event.key == pygame.K_ESCAPE:
            state["cancelled"] = True
            return "cancel"
        if event.key in (pygame.K_RETURN, pygame.K_KP_ENTER):
            _editor_color_picker_commit(state)
            return "done"
        return "open"
    return "open"


def _editor_paint_color_field_row(screen, font, val_rect, pal_btn, value, border_color):
    """공통 색 필드 UI: 스와치 + RGB 텍스트 + 색 버튼."""
    pygame.draw.rect(screen, (20, 20, 20), val_rect)
    pygame.draw.rect(screen, border_color, val_rect, 1)
    triplet = _editor_parse_rgb_triplet(value)
    if triplet:
        sw = pygame.Rect(val_rect.x + 4, val_rect.y + 5, 20, 20)
        pygame.draw.rect(screen, triplet, sw)
        pygame.draw.rect(screen, (80, 80, 80), sw, 1)
        txt_x = sw.right + 6
    else:
        txt_x = val_rect.x + 8
    txt = str(value or "")
    if len(txt) > 18:
        txt = txt[:15] + "..."
    screen.blit(font.render(txt, True, (255, 255, 255)), (txt_x, val_rect.y + 5))
    pygame.draw.rect(screen, (55, 70, 55), pal_btn)
    pygame.draw.rect(screen, (140, 180, 140), pal_btn, 1)
    screen.blit(font.render("색", True, (240, 255, 240)), (pal_btn.x + 16, pal_btn.y + 7))


def _ui_font_options():
    try:
        return sorted((UI_FONT_FILES or {}).keys())
    except Exception:
        return ["default"]


def _obj_asset_name_options():
    try:
        return sorted(OBJ_ASSETS.keys())
    except Exception:
        return []


OVERLAY_UI_ANCHORS = ["center", "top_left", "top_right", "bottom_left", "bottom_right"]
OVERLAY_UI_MODES = ["fade", "scroll"]
OVERLAY_UI_SCROLL = ["left", "right", "up", "down"]
OVERLAY_UI_CONTENT = ["text", "image"]
OVERLAY_UI_ACTION = ["show", "remove"]


def _overlay_ui_dropdown_options(field_key):
    fk = (field_key or "").strip()
    if fk == "font":
        return _ui_font_options()
    if fk == "object":
        return _obj_asset_name_options()
    if fk == "anchor":
        return list(OVERLAY_UI_ANCHORS)
    if fk == "mode":
        return list(OVERLAY_UI_MODES)
    if fk == "scroll_enter":
        return list(OVERLAY_UI_SCROLL)
    if fk == "content":
        return list(OVERLAY_UI_CONTENT)
    if fk == "action":
        return list(OVERLAY_UI_ACTION)
    return []


# 스텝 설정 모달 본문 한 줄 높이 (왼쪽 옵션 제목 2줄 + 입력칸)
STEP_BODY_ROW_H = 50
STEP_MODAL_LABEL_W = 168
STEP_OVERLAY_SB_W = 12
SCREEN_FX_TAB_H = 34
SCREEN_FX_TABS = (
    ("cloud", "구름"),
    ("flash", "번쩍"),
    ("shake", "흔들"),
    ("rain", "비"),
    ("vignette", "비네팅"),
    ("tone", "톤"),
)


def _screen_fx_tab_kind(step_fields):
    """SCREEN_FX 편집 탭 kind (cloud|flash|shake|rain)."""
    k = str((step_fields or {}).get("sfx_kind") or "cloud").strip().lower()
    if k in ("cloud_shadow", "cloud", "cloudshadow", "cloud-shadow"):
        return "cloud"
    if k in ("screen_flash", "flash", "fullscreen_flash", "screen_glow"):
        return "flash"
    if k in ("screen_shake", "shake", "screen_quake", "quake"):
        return "shake"
    if k in ("rain", "screen_rain"):
        return "rain"
    if k in ("vignette", "screen_vignette"):
        return "vignette"
    if k in ("tone", "screen_tone", "white_balance", "whitebalance", "wb"):
        return "tone"
    if k in ("cloud", "flash", "shake", "rain", "vignette", "tone"):
        return k
    return "cloud"


def _step_config_body_top(panel_rect, step_fields):
    top = _step_config_type_row_y(panel_rect) + 33
    if (step_fields.get("type") or "").upper() == "SCREEN_FX":
        top += SCREEN_FX_TAB_H
    return top


def _screen_fx_tab_rects(panel_rect):
    x0 = panel_rect.x + 12
    y0 = _step_config_type_row_y(panel_rect) + 28
    n = max(1, len(SCREEN_FX_TABS))
    w = max(40, (panel_rect.width - 24) // n)
    out = []
    for i, (kind, label) in enumerate(SCREEN_FX_TABS):
        out.append((kind, label, pygame.Rect(x0 + i * w, y0, w - 2, SCREEN_FX_TAB_H - 4)))
    return out


def _screen_fx_tab_at_pos(panel_rect, pos):
    for kind, _lb, rect in _screen_fx_tab_rects(panel_rect):
        if rect.collidepoint(pos):
            return kind
    return None


def _draw_screen_fx_tabs(screen, font, panel_rect, active_kind):
    for kind, label, rect in _screen_fx_tab_rects(panel_rect):
        on = kind == active_kind
        bg = (55, 75, 95) if on else (32, 34, 42)
        border = (140, 180, 220) if on else (70, 75, 90)
        pygame.draw.rect(screen, bg, rect, border_radius=3)
        pygame.draw.rect(screen, border, rect, 1, border_radius=3)
        tx = rect.x + max(4, (rect.width - font.size(label)[0]) // 2)
        screen.blit(font.render(label, True, (240, 248, 255) if on else (170, 175, 185)), (tx, rect.y + 7))


def _step_settings_panel_rect(sw, sh, step_fields):
    ft = (step_fields.get("type") or "MOVE").upper()
    rows = _step_field_rows(ft, step_fields)
    body_rows = max(1, len(rows))
    tab_extra = SCREEN_FX_TAB_H if ft == "SCREEN_FX" else 0
    ph = min(max(420, 175 + tab_extra + body_rows * STEP_BODY_ROW_H + 80), int(sh * 0.92))
    if ft == "OVERLAY_UI":
        ph = max(ph, 620)
    elif ft == "ACTION_ANIM":
        ph = max(ph, 540)
    elif ft == "CAMERA":
        ph = max(ph, 540)
    y0 = max(40, sh // 2 - ph // 2)
    return pygame.Rect(sw // 2 - 280, y0, 560, ph)


def _step_overlay_body_geometry(panel_rect, rows_layout, *, body_top=None):
    """스텝 필드 목록: 클립 영역 + 패널 오른쪽 스크롤바 영역."""
    if body_top is None:
        body_top = panel_rect.y + 120
    body_bottom = panel_rect.bottom - 55
    body_h = max(1, int(body_bottom - body_top))
    pad = 4
    sb_w = STEP_OVERLAY_SB_W
    gap = 4
    inner_w = panel_rect.width - 2 * pad
    body_w = max(40, int(inner_w - sb_w - gap))
    body_rect = pygame.Rect(int(panel_rect.x + pad), int(body_top), body_w, body_h)
    sb_rect = pygame.Rect(int(panel_rect.right - pad - sb_w), int(body_top), int(sb_w), body_h)
    content_h = len(rows_layout) * STEP_BODY_ROW_H
    max_scroll = max(0, content_h - body_h)
    return body_rect, sb_rect, max_scroll, content_h


def _step_overlay_scrollbar_layout(sb_rect, viewport_h, content_h, scroll_px):
    """세로 스크롤바 트랙/썸 (_draw_dropdown_with_scrollbar와 유사)."""
    vh = max(1, int(viewport_h))
    ch = max(int(content_h), 1)
    max_scroll = max(0, ch - vh)
    sp = int(max(0, min(max_scroll, int(scroll_px or 0))))
    track = thumb = None
    thumb_h = None
    if max_scroll > 0 and sb_rect.height > 2:
        track = pygame.Rect(sb_rect.x + 1, sb_rect.y + 1, sb_rect.width - 2, sb_rect.height - 2)
        thumb_h = max(18, int(track.height * (vh / float(ch))))
        span = max(0, track.height - thumb_h)
        thumb_y = track.y + int(round(span * (sp / float(max_scroll))))
        thumb = pygame.Rect(track.x + 1, thumb_y, track.width - 2, thumb_h)
    return {
        "max_scroll": max_scroll,
        "scroll_px": sp,
        "track": track,
        "thumb": thumb,
        "thumb_h": thumb_h,
    }


# --- 통합 설정 모달 (이벤트 / 이벤트 박스 / BG 박스): 스크롤 본문 + 우측 스크롤바 + List 드롭다운 ---
# ROW_H: 왼쪽 옵션 제목(라벨) 최대 2줄 + 입력칸 세로 여유
EDITOR_MODAL_ROW_H = 50
EDITOR_MODAL_SB_W = 12
EDITOR_MODAL_PAD_X = 12
EDITOR_MODAL_HEADER_H = 48
EDITOR_MODAL_SECTION_BAR_H = 38
EDITOR_MODAL_FOOTER_H = 54
EDITOR_MODAL_LABEL_W = 160
EDITOR_MODAL_LABEL_LINES = 3
GLOBAL_EDITOR_TRIGGER_OPTS = ["auto", "global", "intercept"]
ZONE_TRIGGER_OPTS = [
    "contact_player",
    "contact_confirm",
    "contact_object",
    "press_z",
    "time",
]
ZONE_BLOCK_BOOL_OPTS = ["false", "true"]
ZONE_BLOCK_OP_OPTS = ["==", "!=", "notin", "in", ">=", "<=", ">", "<"]
ZONE_COND_OP_OPTS = ["==", "!=", "notin", "in", ">=", "<=", ">", "<"]
_ZONE_COND_SKIP_KEYS = ("mainprogress", "min_laugh_point", "when", "condition", "expr")


def _editor_expr_is_compound(expr: str) -> bool:
    """and/or 가 있으면 단일 var/op/val 칸에 넣지 않고 전체식으로 둔다."""
    s = str(expr or "")
    if "&&" in s or "||" in s:
        return True
    if re.search(r"(?i)\s+and\s+", s) or re.search(r"(?i)\s+or\s+", s):
        return True
    return False


def _editor_zone_blank_fields():
    """이벤트 박스 모달 빈 필드."""
    return {
        "name": "",
        "event_id": "",
        "target": "",
        "trigger": "contact_player",
        "cond_mainprogress": "",
        "cond_min_laugh_point": "",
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
        "rect": None,
    }


def _editor_zone_fields_from_zone_dict(z):
    """event_zones 항목 → 이벤트 박스 모달 필드."""
    z = z if isinstance(z, dict) else {}
    fields = _editor_zone_blank_fields()
    fields["name"] = str(z.get("name", "") or "")
    fields["event_id"] = str(z.get("event_id", "") or "")
    fields["target"] = str(z.get("target", "") or "")
    fields["trigger"] = str(z.get("trigger", "contact_player") or "contact_player")
    fields["rect"] = list(z.get("rect")) if isinstance(z.get("rect"), (list, tuple)) else None
    cond = z.get("conditions") if isinstance(z.get("conditions"), dict) else {}
    fields["cond_mainprogress"] = str(cond.get("mainprogress", "") or "")
    fields["cond_min_laugh_point"] = str(cond.get("min_laugh_point", "") or "")
    expr = str(cond.get("when") or cond.get("condition") or cond.get("expr") or "").strip()
    extras = []
    for k, v in cond.items():
        if str(k) in _ZONE_COND_SKIP_KEYS:
            continue
        extras.append((str(k), v))
    if expr:
        if not _editor_expr_is_compound(expr):
            cv, co, cval = _editor_split_condition_expr(expr)
            if cv:
                fields["cond_var"] = cv
                co_l = str(co or "==").strip().lower()
                fields["cond_op"] = co_l if co_l in ZONE_COND_OP_OPTS else "=="
                fields["cond_val"] = cval
            else:
                fields["cond_when"] = expr
        else:
            fields["cond_when"] = expr
    if extras:
        if not fields["cond_var"] and not fields["cond_when"] and len(extras) == 1:
            k0, v0 = extras[0]
            fields["cond_var"] = k0
            fields["cond_op"] = "=="
            fields["cond_val"] = "" if v0 is None else str(v0)
        else:
            parts = []
            if fields["cond_when"]:
                parts.append(fields["cond_when"])
            elif fields["cond_var"]:
                joined0 = _editor_join_condition_parts(
                    fields["cond_var"], fields.get("cond_op") or "==", fields.get("cond_val")
                )
                if joined0:
                    parts.append(joined0)
                fields["cond_var"] = ""
                fields["cond_val"] = ""
                fields["cond_op"] = "=="
            for k0, v0 in extras:
                parts.append(_editor_join_condition_parts(k0, "==", "" if v0 is None else str(v0)))
            fields["cond_when"] = " and ".join(p for p in parts if p)
    block = z.get("block")
    if block is True or block == 1:
        fields["block_on"] = "true"
        fields["block_when"] = "1 == 1"
    elif isinstance(block, str) and block.strip():
        fields["block_on"] = "true"
        fields["block_when"] = block.strip()
    elif isinstance(block, dict):
        fields["block_on"] = "true"
        when = str(block.get("when") or block.get("condition") or block.get("expr") or "").strip()
        if when:
            fields["block_when"] = when
        fields["block_var"] = str(block.get("var") or block.get("key") or "")
        op = str(block.get("op") or block.get("operator") or "!=").strip() or "!="
        # op 가 "!= 1" 형태면 분리
        m = re.match(r"^(==|!=|>=|<=|>|<|notin|in)\s*(.*)$", op, re.I)
        if m:
            op1 = str(m.group(1) or "").strip().lower()
            fields["block_op"] = op1 if op1 in ZONE_BLOCK_OP_OPTS else "!="
            rest = (m.group(2) or "").strip()
            if rest and block.get("val") is None and block.get("value") is None:
                fields["block_val"] = rest
        else:
            fields["block_op"] = op if op in ZONE_BLOCK_OP_OPTS else "!="
        if "val" in block and block.get("val") is not None:
            fields["block_val"] = str(block.get("val"))
        elif "value" in block and block.get("value") is not None:
            fields["block_val"] = str(block.get("value"))
        fields["block_say"] = str(
            block.get("say") or block.get("text") or block.get("message") or z.get("block_say") or ""
        )
        fields["block_who"] = str(
            block.get("who") or block.get("speaker") or z.get("block_who") or "player"
        ) or "player"
    elif z.get("block_say") or z.get("block_text"):
        fields["block_say"] = str(z.get("block_say") or z.get("block_text") or "")
        fields["block_who"] = str(z.get("block_who") or "player") or "player"
    return fields


def _editor_zone_block_from_fields(fields):
    """존 모달 필드 → world_data block 객체 (없으면 None)."""
    on = str(fields.get("block_on") or "false").strip().lower()
    if on not in ("1", "true", "yes", "on"):
        return None
    when = str(fields.get("block_when") or "").strip()
    var = str(fields.get("block_var") or "").strip()
    op = str(fields.get("block_op") or "!=").strip() or "!="
    val_s = str(fields.get("block_val") or "").strip()
    say = str(fields.get("block_say") or "").strip()
    who = str(fields.get("block_who") or "player").strip() or "player"

    if when:
        out = {"when": when}
    elif not var:
        # 조건 없이 on만 → 항상 막음
        out = True
    else:
        out = {"var": var, "op": op}
        if val_s != "":
            try:
                if "." in val_s:
                    out["val"] = float(val_s)
                else:
                    out["val"] = int(val_s)
            except ValueError:
                out["val"] = val_s

    if say:
        if out is True:
            out = {"when": "1 == 1"}
        if isinstance(out, dict):
            out["say"] = say
            out["who"] = who
    return out


def _editor_zone_conditions_from_fields(fields) -> dict:
    """존 모달 필드 → world_data conditions. 비어 있으면 {}."""
    out = {}
    mp = str(fields.get("cond_mainprogress") or "").strip()
    if mp:
        out["mainprogress"] = mp
    mlp = str(fields.get("cond_min_laugh_point") or "").strip()
    if mlp:
        try:
            out["min_laugh_point"] = int(float(mlp))
        except (TypeError, ValueError):
            pass
    when = str(fields.get("cond_when") or "").strip()
    var = str(fields.get("cond_var") or "").strip()
    op = str(fields.get("cond_op") or "==").strip() or "=="
    val_s = str(fields.get("cond_val") or "").strip()
    if when:
        out["when"] = when
        return out
    joined = _editor_join_condition_parts(var, op, val_s)
    if not joined:
        return out
    # == 만 옛 형식(키:값)으로 저장. != / notin 등은 전체식 when.
    if op == "==":
        coerced = _editor_coerce_result_value(val_s)
        out[var] = val_s if coerced is None else coerced
    else:
        out["when"] = joined
    return out


BGZONE_BOOL_OPTS = ["true", "false"]
BGZONE_UPDATE_OPTS = ["none", "lowrate", "normal"]
BGZONE_SORT_OPTS = ["none", "cached"]


def _editor_std_modal_rect(sw, sh, n_rows, row_h=EDITOR_MODAL_ROW_H):
    header = EDITOR_MODAL_HEADER_H
    footer = EDITOR_MODAL_FOOTER_H
    content_h = max(1, int(n_rows * row_h))
    max_body = max(100, int(sh * 0.66))
    body_vp = min(content_h, max_body)
    ph = header + body_vp + footer
    margin = 40
    ph = min(ph, max(header + footer + 80, sh - margin))
    y0 = max(margin // 2, (sh - ph) // 2)
    return pygame.Rect(sw // 2 - 280, y0, 560, ph), content_h, body_vp


def _editor_modal_body_scroll_layout(panel_rect, scroll_px, content_h, section_bar_h=0):
    pad = EDITOR_MODAL_PAD_X
    sb_w = EDITOR_MODAL_SB_W
    gap = 4
    sbh = int(section_bar_h or 0)
    body_top = panel_rect.y + EDITOR_MODAL_HEADER_H + sbh
    body_bottom = panel_rect.bottom - EDITOR_MODAL_FOOTER_H
    body_h = max(1, int(body_bottom - body_top))
    inner_w = panel_rect.width - 2 * pad
    body_w = max(40, int(inner_w - sb_w - gap))
    body_rect = pygame.Rect(int(panel_rect.x + pad), int(body_top), body_w, body_h)
    sb_rect = pygame.Rect(int(panel_rect.right - pad - sb_w), int(body_top), int(sb_w), body_h)
    max_scroll = max(0, content_h - body_h)
    sp = int(max(0, min(max_scroll, int(scroll_px or 0))))
    return body_rect, sb_rect, max_scroll, sp


def _editor_call_event_id_options(all_events):
    """CALL_EVENT target — events.json 전 섹션 ID (LOCAL·GLOBAL·SYNC·FRAGMENTS)."""
    try:
        from flow import merge_call_event_catalog

        return sorted(merge_call_event_catalog(all_events or {}).keys())
    except Exception:
        ids = []
        for sec in ("LOCAL", "GLOBAL", "SYNC", "FRAGMENTS"):
            ids.extend((all_events or {}).get(sec) or {})
        return sorted(set(str(x) for x in ids))


def _editor_event_display_name(eid, edata):
    """이벤트 리스트·정렬용 표시 이름 (title 없으면 event id)."""
    return (str((edata or {}).get("title") or "").strip() or str(eid))


def _editor_event_passes_map_filter(cat, edata, map_id):
    """사이드바 목록용 맵 필터.
    LOCAL 은 맵에 묶지 않고 전부 표시(더블클릭으로 해당 맵 이동).
    SYNC 만 work_map 이 있으면 현재 맵과 맞을 때만 표시.
    """
    if cat == "SYNC":
        wm = str((edata or {}).get("work_map") or "").strip()
        if wm and wm != map_id:
            return False
    return True


def _editor_sorted_events_in_section(all_events, map_id, cat):
    """한 섹션(LOCAL/GLOBAL/…) 이벤트 — 필터 후 이름(title→id) 순.
    LOCAL 은 전 맵 이벤트를 한 목록에 모은다.
    """
    items = []
    for eid, edata in (all_events.get(cat) or {}).items():
        if not _editor_event_passes_map_filter(cat, edata, map_id):
            continue
        items.append((str(eid), edata or {}))
    items.sort(
        key=lambda pair: (
            _editor_event_display_name(pair[0], pair[1]).casefold(),
            pair[0].casefold(),
        )
    )
    return items


def _editor_event_list_label(cat, eid, edata):
    """EVENT 좌측 목록 표시 문자열. LOCAL 은 소속 맵을 짧게 붙인다."""
    disp = _editor_event_display_name(eid, edata)
    if str(cat or "").upper() != "LOCAL":
        return disp
    mid = str((edata or {}).get("map_id") or "").strip()
    if not mid or mid in ("ALL", "__GLOBAL__"):
        return disp
    short = mid[3:] if mid.startswith("bg_") else mid
    return f"{disp} · {short}"


def _editor_switch_to_map_for_event(
    *,
    edata,
    map_list,
    map_id,
    flow,
    scaled_cache,
    map_tab_bar_ui,
    map_tab_scroll_x,
    apply_view_hide,
    flow_refresh,
):
    """이벤트에 연결된 맵으로 탭·작업창 전환. 바뀐 map 상태 튜플 반환(없으면 None)."""
    preview_map = _editor_event_preview_map(edata, map_list)
    if not preview_map or map_id == preview_map:
        return None
    if preview_map not in map_list:
        return None
    new_idx = map_list.index(preview_map)
    new_map_id, bg, mask, player, objs, npcs = flow.load_map(
        save_data={"current_map": preview_map},
        apply_placed=False,
    )
    scaled_cache.clear()
    apply_view_hide()
    flow_refresh()
    _clip_w = int(
        ((map_tab_bar_ui or {}).get("clip") or pygame.Rect(0, 0, 0, 0)).width
    )
    new_scroll = _editor_map_tab_scroll_to_index(
        new_idx, _clip_w, len(map_list), map_tab_scroll_x
    )
    print(f"Map Switched to: {preview_map} for Event")
    return new_idx, new_map_id, bg, mask, player, objs, npcs, new_scroll


def _editor_resolve_event_ref(all_events, event_type, event_id):
    """
    events.json 섹션에서 이벤트 조회.
    current_event_type 과 실제 저장 섹션이 어긋난 경우(설정 저장 후) 전 섹션 탐색.
    반환: (section, event_id, edata) — 없으면 (None, None, None)
    """
    eid = str(event_id or "").strip()
    if not eid:
        return None, None, None
    cat = str(event_type or "").strip().upper()
    if cat and eid in (all_events.get(cat) or {}):
        return cat, eid, all_events[cat][eid]
    for sec in EDITOR_EVENT_SECTIONS:
        if eid in (all_events.get(sec) or {}):
            return sec, eid, all_events[sec][eid]
    return None, None, None


def _editor_collect_event_id_options(all_events, map_id):
    ids = []
    for eid, ed in (all_events.get("LOCAL") or {}).items():
        if str((ed or {}).get("map_id") or "") == str(map_id):
            ids.append(eid)
    for eid in (all_events.get("GLOBAL") or {}).keys():
        ids.append(eid)
    return sorted(set(ids))


def _editor_collect_entity_name_options(objs, npcs):
    names = []
    seen = set()
    for o in objs + npcs:
        n = getattr(o, "name", None)
        if n and n not in seen:
            seen.add(n)
            names.append(str(n))
    return sorted(names)


_EDITOR_PROGRESS_VAR_RE = re.compile(
    r"\b(progress_[A-Za-z0-9_]+|mainprogress|laugh_point)\b"
)
_EDITOR_RESULT_META_SKIP = frozenset(
    {
        "type",
        "on",
        "target",
        "who",
        "text",
        "name",
        "action",
        "wait",
        "instant",
        "key",
        "var",
        "val",
        "value",
        "opt",
        "options",
        "extra",
        "patch",
        "add_laugh_point",
        "gamestart",
        "session",
        "persist",
    }
)


def _editor_harvest_progress_var_names(text, out: set):
    if text is None:
        return
    if isinstance(text, dict):
        for k, v in text.items():
            ks = str(k)
            if ks.startswith("+="):
                ks = ks[2:]
            if ks.startswith("progress_") or ks in ("mainprogress", "laugh_point"):
                out.add(ks)
            _editor_harvest_progress_var_names(v, out)
        return
    if isinstance(text, (list, tuple)):
        for it in text:
            _editor_harvest_progress_var_names(it, out)
        return
    for m in _EDITOR_PROGRESS_VAR_RE.finditer(str(text)):
        out.add(m.group(1))


def _editor_collect_progress_var_options(all_events=None, flow=None, world_data=None):
    """이미 쓰인 진행 변수 이름 목록 (List 드롭다운용). 빈 칸 + 정렬."""
    keys = {"mainprogress", "laugh_point"}
    # events.json
    for _sec, items in (all_events or {}).items():
        if not isinstance(items, dict):
            continue
        for _eid, edata in items.items():
            if not isinstance(edata, dict):
                continue
            _editor_harvest_progress_var_names(edata.get("result"), keys)
            _editor_harvest_progress_var_names(edata.get("condition"), keys)
            for st in edata.get("steps") or []:
                if not isinstance(st, dict):
                    continue
                t = str(st.get("type") or "").upper()
                if t in ("RESULT", "APPLY_RESULT", "SET_PROGRESS"):
                    for rk, rv in st.items():
                        if rk in _EDITOR_RESULT_META_SKIP:
                            continue
                        ks = str(rk)
                        if ks.startswith("+="):
                            ks = ks[2:]
                        if ks.startswith("progress_") or ks in ("mainprogress", "laugh_point"):
                            keys.add(ks)
                        _editor_harvest_progress_var_names(rv, keys)
                _editor_harvest_progress_var_names(st.get("condition") or st.get("expr"), keys)
                if st.get("var"):
                    keys.add(str(st.get("var")).strip())
    # char_defs / object_defs
    try:
        from entity_defs import load_char_defs, load_object_defs

        for defs in (load_char_defs(), load_object_defs()):
            if not isinstance(defs, dict):
                continue
            for _name, d in defs.items():
                if not isinstance(d, dict):
                    continue
                _editor_harvest_progress_var_names(d.get("progress_apply"), keys)
                _editor_harvest_progress_var_names(d.get("interact"), keys)
                _editor_harvest_progress_var_names(d.get("talk"), keys)
                _editor_harvest_progress_var_names(d.get("bindings"), keys)
    except Exception:
        pass
    # world_data placed
    wd = world_data
    if wd is None and flow is not None:
        wd = getattr(flow, "world_data", None)
    if isinstance(wd, dict):
        _editor_harvest_progress_var_names(wd, keys)
    # save_data 현재 값
    if flow is not None:
        sd = getattr(flow, "save_data", None)
        if isinstance(sd, dict):
            for k in sd.keys():
                ks = str(k)
                if ks.startswith("progress_") or ks in ("mainprogress", "laugh_point"):
                    keys.add(ks)
    # 정리
    cleaned = []
    for k in keys:
        s = str(k or "").strip()
        if not s or s.startswith("+="):
            continue
        if not re.match(r"^[A-Za-z_][\w]*$", s):
            continue
        cleaned.append(s)
    return [""] + sorted(set(cleaned))


def _event_modal_rows(cat):
    cu = str(cat).upper()
    rows = [
        (
            "※ 이벤트 = 연출 스텝 묶음. 저장 시 events.json 에 기록됩니다.",
            "_hint_evt_intro",
            "hint",
        ),
        ("Category", "cat", "dropdown", list(EDITOR_EVENT_SECTIONS)),
        ("Event ID", "eid", "text"),
        ("Title", "title", "text"),
    ]
    if cu != "FRAGMENTS":
        rows += [
            ("Result Prog (mainprogress)", "res_prog", "text"),
            ("Result 변수 이름 (목록 또는 직접입력)", "res_key", "progress_vars"),
            ("Result 연산자", "res_op", "dropdown", ["=", "+="]),
            ("Result 값 (따옴표 없이 숫자/문자)", "res_val", "text"),
            ("Result +laugh (가산 포인트, 선택)", "res_add_laugh", "text"),
            (
                "Result 추가키(선택) — progress_x: 1001 처럼 따옴표 없이",
                "res_opt",
                "text",
            ),
        ]
    if cu == "GLOBAL":
        rows += [
            ("Trigger", "trigger", "dropdown", GLOBAL_EDITOR_TRIGGER_OPTS),
            (
                "※ Condition — 변수/연산자/값 분리 또는 전체식",
                "_hint_evt_cond",
                "hint",
            ),
            ("Condition 변수", "cond_var", "progress_vars"),
            ("Condition 연산자", "cond_op", "dropdown", ["==", "!=", ">=", "<=", ">", "<"]),
            ("Condition 값", "cond_val", "text"),
            ("Condition 전체식(선택, 있으면 우선)", "condition", "text"),
            ("Priority", "priority", "text"),
            ("Work map (editor)", "work_map", "maps"),
        ]
    elif cu == "SYNC":
        rows += [
            ("Work map", "work_map", "maps"),
            (
                "※ Condition — 변수/연산자/값 분리 또는 전체식",
                "_hint_evt_cond",
                "hint",
            ),
            ("Condition 변수", "cond_var", "progress_vars"),
            ("Condition 연산자", "cond_op", "dropdown", ["==", "!=", ">=", "<=", ">", "<"]),
            ("Condition 값", "cond_val", "text"),
            ("Condition 전체식(선택, 있으면 우선)", "condition", "text"),
            ("Priority", "priority", "text"),
        ]
    # FRAGMENTS: result·condition 없이 steps만 (CALL_EVENT 전용)
    return rows


def _editor_flow_catalog_rows(world_data, map_id):
    zones = (world_data or {}).get(map_id, {}).get("event_zones", [])
    return build_editor_flow_catalog_rows(
        CHAR_ASSETS, OBJ_ASSETS, map_id=map_id, event_zones=zones
    )


def _editor_flow_row_matches_entry(row, ent):
    if not row or not ent:
        return False
    rk = row.get("kind")
    if rk == "zone":
        return ent.get("kind") == "zone" and ent.get("zone_index") == row.get("zone_index")
    return ent.get("name") == row.get("name") and ent.get("kind") == rk


def _zone_modal_rows():
    return [
        (
            "※ 이벤트 박스 = 영역에 들어오거나 Z키를 누르면 이벤트 시작. BLOCK=조건 참일 때 벽.",
            "_hint_zone_intro",
            "hint",
        ),
        ("Box Name", "name", "text"),
        ("Event ID (BLOCK만 쓸 땐 비워도 됨)", "event_id", "events"),
        ("Target (contact_object)", "target", "text_pick"),
        ("Trigger", "trigger", "dropdown", ZONE_TRIGGER_OPTS),
        (
            "※ 실행 조건 — 맞을 때만 이벤트 발동. BLOCK처럼 변수/연산자/값으로 입력",
            "_hint_zone_cond",
            "hint",
        ),
        ("Cond mainprogress", "cond_mainprogress", "text"),
        ("Cond min_laugh_point", "cond_min_laugh_point", "text"),
        ("실행 변수", "cond_var", "progress_vars"),
        ("실행 연산자", "cond_op", "dropdown", ZONE_COND_OP_OPTS),
        ("실행 값 — notin/in 은 콤마 목록 예: 1005,1006", "cond_val", "text"),
        ("실행 전체식(선택, 있으면 변수/연산자/값 무시). and/or 가능", "cond_when", "text"),
        (
            "※ BLOCK — 조건이 맞으면 캐릭터가 못 지나감 (이벤트 클리어 전 봉인 등)",
            "_hint_zone_block",
            "hint",
        ),
        ("BLOCK 사용", "block_on", "dropdown", ZONE_BLOCK_BOOL_OPTS),
        ("BLOCK 변수", "block_var", "progress_vars"),
        ("BLOCK 연산자", "block_op", "dropdown", ZONE_BLOCK_OP_OPTS),
        ("BLOCK 값", "block_val", "text"),
        ("BLOCK 전체식(선택, 있으면 var/op/val 무시)", "block_when", "text"),
        ("BLOCK 안내 대사 (벽에 닿을 때)", "block_say", "text"),
        ("BLOCK 안내 who", "block_who", "text"),
        ("Area — Set Area 버튼으로 맵에 사각형 지정", "_area", "area"),
    ]


def _bgzone_modal_rows():
    return [
        (
            "※ 원경(배경) 묶음 — 카메라 틸트 시에만 그릴지, 레이어·정렬 방식 지정",
            "_hint_bgzone_intro",
            "hint",
        ),
        ("Box Name", "name", "text"),
        ("Layer", "layer", "text"),
        ("Draw only when tilt", "draw_only_when_tilt", "dropdown", BGZONE_BOOL_OPTS),
        ("Update policy", "update_policy", "dropdown", BGZONE_UPDATE_OPTS),
        ("Sort policy", "sort_policy", "dropdown", BGZONE_SORT_OPTS),
        ("Cull margin px", "cull_margin_px", "text"),
        ("Area", "_area", "area"),
    ]


def _editor_draw_modal_scrollbar(screen, sb_ui):
    tr = sb_ui.get("track")
    thm = sb_ui.get("thumb")
    if tr is not None:
        pygame.draw.rect(screen, (18, 18, 24), tr)
    if thm is not None:
        pygame.draw.rect(screen, (110, 120, 150), thm, border_radius=3)
        pygame.draw.rect(screen, (140, 150, 180), thm, 1, border_radius=3)


SIDEBAR_SB_W = 10
EDITOR_SCROLL_WHEEL_STEP = 28
EDITOR_SIDEBAR_WHEEL_STEP = 30


def _editor_wheel_delta(event, *, step=None):
    """마우스 휠 한 칸 → 스크롤 픽셀 (모든 모달·사이드바 공통)."""
    st = EDITOR_SCROLL_WHEEL_STEP if step is None else int(step)
    dy = getattr(event, "precise_y", None)
    if dy is not None:
        delta = int(round(-float(dy) * st))
    else:
        delta = -int(getattr(event, "y", 0) or 0) * st
    if delta == 0 and getattr(event, "y", 0):
        delta = -int(event.y) * st
    return delta


def _editor_is_wheel_event(event) -> bool:
    """MOUSEWHEEL 또는 레거시 버튼 4/5(일부 환경에서 휠이 이렇게 들어옴)."""
    if event.type == pygame.MOUSEWHEEL:
        return True
    return event.type == pygame.MOUSEBUTTONDOWN and int(getattr(event, "button", 0) or 0) in (4, 5)


def _editor_any_wheel_delta(event, *, step=None) -> int:
    """MOUSEWHEEL / 버튼4·5 → 모달 scroll_px 증감(위로 스크롤이면 음수)."""
    st = EDITOR_SCROLL_WHEEL_STEP if step is None else int(step)
    if event.type == pygame.MOUSEWHEEL:
        return _editor_wheel_delta(event, step=st)
    if event.type == pygame.MOUSEBUTTONDOWN and int(getattr(event, "button", 0) or 0) in (4, 5):
        # button 4 = scroll up → scroll_px 감소
        return -st if int(event.button) == 4 else st
    return 0


# 모달 라벨/값 잘림 → 마우스 오버 툴팁용 (매 프레임 paint 시 채움)
_editor_modal_hover_tips = []


def _editor_clear_modal_hover_tips():
    _editor_modal_hover_tips.clear()


def _editor_register_modal_hover_tip(rect, full_text):
    t = str(full_text or "").strip()
    if rect is None or not t:
        return
    try:
        _editor_modal_hover_tips.append((pygame.Rect(rect), t))
    except Exception:
        pass


def _editor_draw_modal_hover_tips(screen, font, screen_w, screen_h, mx, my):
    for rect, text in _editor_modal_hover_tips:
        if rect.collidepoint(mx, my):
            _editor_draw_hover_tooltip(screen, font, screen_w, screen_h, mx, my, text)
            break


def _editor_pointer_xy(event, mx, my):
    pos = getattr(event, "pos", None)
    if pos is not None:
        return int(pos[0]), int(pos[1])
    return int(mx), int(my)


def _editor_rects_contain_point(px, py, *rects):
    for r in rects:
        if r is not None and r.collidepoint(px, py):
            return True
    return False


def _editor_scroll_px_from_sb_my(my, sb_ui):
    """스크롤바 트랙/썸 — 마우스 Y를 scroll 픽셀(0..max)로 변환."""
    tr = sb_ui.get("track")
    th = int(sb_ui.get("thumb_h") or 18)
    max_sc = int(sb_ui.get("max_scroll") or 0)
    if tr is None or max_sc <= 0:
        return None
    y = int(my) - (th // 2)
    y = max(tr.y, min(tr.bottom - th, y))
    span = max(0, tr.height - th)
    p = 0.0 if span <= 0 else (y - tr.y) / float(span)
    return int(round(p * max_sc))


def _editor_modal_sb_hit(pos, sb_ui):
    """스크롤바 클릭 위치 — 'thumb' | 'track' | None."""
    max_sc = int(sb_ui.get("max_scroll") or 0)
    if max_sc <= 0:
        return None
    th = sb_ui.get("thumb")
    tr = sb_ui.get("track")
    if th is not None and th.collidepoint(pos):
        return "thumb"
    if tr is not None and tr.collidepoint(pos):
        return "track"
    return None


def _editor_paint_modal_scroll_hint(screen, font, panel_rect):
    """모달 하단 — 스크롤 조작 안내 (모든 설정 창 공통)."""
    hint = "마우스 휠=위아래 스크롤 · 오른쪽 막대=클릭(이동) 또는 드래그"
    screen.blit(
        font.render(hint, True, (110, 125, 145)),
        (panel_rect.x + 14, panel_rect.bottom - 72),
    )


def _sidebar_scroll_clamp(scroll_y, content_h, view_top, view_bottom):
    """사이드바 scroll_y: 0=맨 위, 음수=아래로 스크롤."""
    view_h = max(1, int(view_bottom) - int(view_top))
    max_scroll = max(0, int(content_h) - view_h)
    sp = max(0, min(max_scroll, -int(scroll_y or 0)))
    return -sp


def _sidebar_sb_rect(panel_x, panel_w, view_top, view_bottom):
    return pygame.Rect(
        int(panel_x) + int(panel_w) - SIDEBAR_SB_W - 2,
        int(view_top),
        SIDEBAR_SB_W,
        max(1, int(view_bottom) - int(view_top)),
    )


def _sidebar_sb_scroll_from_my(my, sb_ui):
    tr = sb_ui.get("track")
    th = int(sb_ui.get("thumb_h") or 18)
    max_sc = int(sb_ui.get("max_scroll") or 0)
    if tr is None or max_sc <= 0:
        return None
    y = int(my) - (th // 2)
    y = max(tr.y, min(tr.bottom - th, y))
    span = max(0, tr.height - th)
    p = 0.0 if span <= 0 else (y - tr.y) / float(span)
    return -int(round(p * max_sc))


def _editor_filter_collapsed_rows(rows, collapsed_keys):
    visible = []
    section = None
    for row in rows:
        if row["kind"] == "header":
            section = row["label"]
            visible.append(row)
        elif section in collapsed_keys:
            continue
        else:
            visible.append(row)
    return visible


def _editor_collapse_mark(collapsed_keys, key):
    return "▶" if key in collapsed_keys else "▼"


EDITOR_UI_STATE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "editor_ui_state.json")
EDITOR_UI_COLLAPSE_MAP_LEFT = "map_left_collapsed"
EDITOR_UI_COLLAPSE_FLOW_LEFT = "flow_left_collapsed"
EDITOR_UI_COLLAPSE_MAP_RIGHT = "map_right_collapsed"


def _load_editor_ui_state() -> dict:
    try:
        with open(EDITOR_UI_STATE_PATH, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, json.JSONDecodeError, TypeError):
        return {}


def _save_editor_ui_state(data: dict) -> None:
    try:
        with open(EDITOR_UI_STATE_PATH, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
    except OSError:
        pass


def _editor_collapsed_set_from_state(data: dict, storage_key: str) -> set:
    raw = (data or {}).get(storage_key)
    if isinstance(raw, list):
        return {str(x) for x in raw if str(x).strip()}
    return set()


def _editor_toggle_collapsed(ui_state: dict, storage_key: str, collapsed_set: set, section_key: str) -> None:
    key = str(section_key or "")
    if not key:
        return
    if key in collapsed_set:
        collapsed_set.discard(key)
    else:
        collapsed_set.add(key)
    ui_state[storage_key] = sorted(collapsed_set)
    _save_editor_ui_state(ui_state)


def _editor_right_map_lines(categories, collapsed_keys):
    lines = []
    for cat, items in categories.items():
        lines.append({"kind": "header", "cat": cat, "count": len(items)})
        if cat not in collapsed_keys:
            for name in items:
                lines.append({"kind": "item", "cat": cat, "name": name})
    return lines


def _editor_right_add_resource_btn_rect(panel_x, panel_w):
    """우측 상단 '+ 리소스' — 썸네일 토글 바로 아래."""
    return pygame.Rect(int(panel_x) + 4, 44, int(panel_w) - 8, 28)


def _editor_right_map_list_top():
    """우측 MAP 에셋 리스트 — 썸네일 토글(34px) + 리소스 추가(28px) 아래부터."""
    return 76


def _editor_pick_disk_path(*, folders=False, title=""):
    """tkinter 파일/폴더 선택. pygame 루프에서 한 번만 연다."""
    try:
        import tkinter as tk
        from tkinter import filedialog

        root = tk.Tk()
        root.withdraw()
        try:
            root.wm_attributes("-topmost", 1)
        except Exception:
            pass
        if folders:
            path = filedialog.askdirectory(parent=root, title=title or "폴더 선택")
        else:
            path = filedialog.askopenfilename(
                parent=root,
                title=title or "PNG 선택",
                filetypes=[("PNG", "*.png"), ("All files", "*.*")],
            )
        try:
            root.destroy()
        except Exception:
            pass
        return str(path or "").strip()
    except Exception as e:
        print(f"[editor] path pick failed: {e}")
        return ""


def _editor_cycle_choice(cur, options):
    opts = list(options)
    if not opts:
        return str(cur or "")
    s = str(cur or "")
    try:
        i = opts.index(s)
    except ValueError:
        return opts[0]
    return opts[(i + 1) % len(opts)]


def _editor_add_resource_layout(screen_w, screen_h, kind="obj"):
    """리소스 추가 모달 좌표. kind: obj | npc."""
    is_npc = str(kind) == "npc"
    mw, mh = 560, 412 if is_npc else 388
    mr = pygame.Rect(screen_w // 2 - mw // 2, screen_h // 2 - mh // 2, mw, mh)
    kind_obj = pygame.Rect(mr.x + 20, mr.y + 14, 108, 28)
    kind_npc = pygame.Rect(kind_obj.right + 8, mr.y + 14, 108, 28)
    y = mr.y + 54
    id_r = pygame.Rect(mr.x + 148, y, 380, 28)
    y += 36
    title_r = None
    if is_npc:
        title_r = pygame.Rect(mr.x + 148, y, 380, 28)
        y += 36
    cat_r = pygame.Rect(mr.x + 148, y, 380, 28)
    y += 36
    behavior_r = None
    if is_npc:
        behavior_r = pygame.Rect(mr.x + 148, y, 380, 28)
        y += 36
    src_r = pygame.Rect(mr.x + 148, y, 236, 28)
    file_btn = pygame.Rect(src_r.right + 6, y, 66, 28)
    folder_btn = pygame.Rect(file_btn.right + 6, y, 66, 28)
    y += 40
    collision_cb = None
    holdable_cb = None
    if not is_npc:
        collision_cb = pygame.Rect(mr.x + 148, y, 22, 22)
        holdable_cb = pygame.Rect(mr.x + 330, y, 22, 22)
        y += 32
    replace_cb = pygame.Rect(mr.x + 148, y, 22, 22)
    save_btn = pygame.Rect(mr.centerx - 112, mr.bottom - 50, 104, 34)
    cancel_btn = pygame.Rect(mr.centerx + 8, mr.bottom - 50, 104, 34)
    return {
        "mr": mr,
        "kind_obj": kind_obj,
        "kind_npc": kind_npc,
        "id": id_r,
        "title": title_r,
        "category": cat_r,
        "behavior": behavior_r,
        "src": src_r,
        "file_btn": file_btn,
        "folder_btn": folder_btn,
        "collision": collision_cb,
        "holdable": holdable_cb,
        "replace": replace_cb,
        "save": save_btn,
        "cancel": cancel_btn,
    }


def _editor_right_map_side_btn_rect(panel_x, panel_w, row_y, line_h):
    """NPC/Evt 타입 버튼 — 삭제(×) 왼쪽."""
    return pygame.Rect(int(panel_x) + int(panel_w) - 78, int(row_y) + 2, 48, int(line_h) - 6)


def _editor_right_map_del_btn_rect(panel_x, panel_w, row_y, line_h):
    """목록에서 빼기. 이미지 파일은 건드리지 않음."""
    return pygame.Rect(int(panel_x) + int(panel_w) - 26, int(row_y) + 4, 20, int(line_h) - 8)


def _editor_modal_label_wrap_width():
    """통합 모달 왼쪽 옵션 제목 최대 픽셀 폭."""
    return max(72, EDITOR_MODAL_LABEL_W - 10)


def _editor_paint_wrapped_label(
    screen, font, text, x, y, max_w, color, *, max_lines=2, line_gap=2, hover_full=True
):
    """
    설정 모달·스텝 모달의 '옵션 제목'(입력칸 왼쪽 안내).
    한 줄로 잘리지 않게 픽셀 폭 기준 줄바꿈(최대 max_lines).
    잘리면 마우스 오버 툴팁에 전체 문구 등록.
    """
    raw = str(text or "").strip()
    if not raw:
        return 0
    lines = _editor_wrap_lines_to_pixel_width(font, [raw], max_w)
    truncated = False
    if len(lines) > max_lines:
        truncated = True
        lines = lines[:max_lines]
        if lines:
            ell = "…"
            last = lines[-1]
            while last and _editor_font_line_width(font, last + ell) > max_w:
                last = last[:-1]
            lines[-1] = (last + ell) if last else ell
    lh = font.get_height()
    yy = int(y)
    for ln in lines:
        screen.blit(font.render(ln, True, color), (int(x), yy))
        yy += lh + line_gap
    h = max(lh, yy - int(y) - line_gap)
    if hover_full and truncated:
        _editor_register_modal_hover_tip(pygame.Rect(int(x), int(y), int(max_w), int(h)), raw)
    return h


def _editor_left_list_metrics(
    edit_mode,
    map_tool,
    map_id,
    objs,
    npcs,
    flow,
    all_events,
    line_h,
    top_bar_h,
    event_list_start_y,
    placed_collapsed=None,
    flow_entity_entries=None,
    flow_placed_collapsed=None,
    baseball_tool="ZONES",
    racing_state=None,
):
    tops = _editor_left_list_tops(top_bar_h)
    if edit_mode == "FLOW":
        list_top = tops["flow"]
        rows = _editor_filter_collapsed_rows(
            _editor_flow_catalog_rows(flow.world_data, map_id),
            flow_placed_collapsed or set(),
        )
        content_h = len(rows) * line_h
    elif edit_mode == "BASEBALL":
        list_top, content_h = bb_ed.sidebar_list_metrics(top_bar_h, baseball_tool, objs)
    elif edit_mode == "RACING":
        list_top, content_h = rc_ed.sidebar_list_metrics(top_bar_h, racing_state or {})
    elif edit_mode == "MAP":
        if map_tool == "OBJECTS":
            list_top = tops["map_objects"]
            rows = _editor_filter_collapsed_rows(
                build_editor_placed_list_rows(objs, npcs),
                placed_collapsed or set(),
            )
            content_h = len(rows) * line_h
        elif map_tool == "ZONES":
            list_top = tops["map_zones"]
            zones = flow.world_data.get(map_id, {}).get("event_zones", [])
            content_h = len(zones) * line_h
        elif map_tool == "BGZONES":
            list_top = tops["map_bgzones"]
            zones = flow.world_data.get(map_id, {}).get("bg_zones", [])
            content_h = len(zones) * line_h
        else:
            list_top = tops["map_presences"]
            zones = flow.world_data.get(map_id, {}).get("presence_zones", [])
            content_h = len(zones) * line_h
    else:
        list_top = event_list_start_y
        content_h = 0
        for cat in EDITOR_EVENT_SECTIONS:
            content_h += line_h
            content_h += line_h * len(
                _editor_sorted_events_in_section(all_events, map_id, cat)
            )
    return list_top, content_h


def _editor_list_row_at(rows, idx):
    if 0 <= idx < len(rows):
        return rows[idx]
    return None


def _editor_right_map_content_height(categories, line_h, collapsed_keys=None):
    n = len(_editor_right_map_lines(categories, collapsed_keys or set()))
    return n * line_h


def _editor_paint_sidebar_scrollbar(screen, panel_x, panel_w, view_top, view_bottom, content_h, scroll_y):
    scroll_y = _sidebar_scroll_clamp(scroll_y, content_h, view_top, view_bottom)
    vh = max(1, int(view_bottom) - int(view_top))
    if max(0, int(content_h) - vh) <= 0:
        return scroll_y, None
    sb_rect = _sidebar_sb_rect(panel_x, panel_w, view_top, view_bottom)
    sp = -int(scroll_y or 0)
    sb_ui = _step_overlay_scrollbar_layout(sb_rect, vh, content_h, sp)
    _editor_draw_modal_scrollbar(screen, sb_ui)
    return scroll_y, sb_ui


def _editor_paint_modal_overlay(
    screen, title_font, font, title, panel_rect, rows, scroll_px, store, active_key, *, area_theme="zone", section_bar_h=0, edit_session=None
):
    """통합 설정 모달 본문 + 우측 스크롤바. 드롭다운은 호출측에서 별도로 그림.
    edit_session: editor_text.EditSession — 활성 칸 커서/선택 표시."""
    pygame.draw.rect(screen, (40, 40, 40), panel_rect)
    pygame.draw.rect(screen, (200, 200, 200), panel_rect, 2)
    screen.blit(title_font.render(title, True, (255, 255, 255)), (panel_rect.x + 16, panel_rect.y + 12))

    content_h = len(rows) * EDITOR_MODAL_ROW_H
    body_rect, sb_rect, _ms, sp = _editor_modal_body_scroll_layout(
        panel_rect, scroll_px, content_h, section_bar_h
    )
    prev = screen.get_clip()
    screen.set_clip(body_rect)

    row_h = EDITOR_MODAL_ROW_H
    fx0 = body_rect.x + EDITOR_MODAL_LABEL_W
    fw, lw = 220, 52
    tw = 168

    def _blit_field(val_rect, val, limit=28, *, is_active=False):
        s = str(val or "")
        if edit_session is not None and is_active:
            edit_session.blit(
                screen, font, s, val_rect, color=(250, 250, 252), active=True, trunc_limit=None
            )
            return
        dv = s if len(s) <= limit else s[: max(0, limit - 3)] + "..."
        screen.blit(font.render(dv, True, (250, 250, 252)), (val_rect.x + 5, val_rect.y + 5))
        if len(s) > limit:
            _editor_register_modal_hover_tip(val_rect, s)

    for i, row in enumerate(rows):
        rk = row[1]
        kind = row[2]
        ry = body_rect.y + i * row_h - sp
        if ry + row_h < body_rect.top or ry > body_rect.bottom:
            continue
        lab = row[0]
        lw = _editor_modal_label_wrap_width()
        if kind == "hint":
            _editor_paint_wrapped_label(
                screen,
                font,
                lab,
                body_rect.x + 8,
                ry + 6,
                body_rect.width - 16,
                (120, 160, 130),
                max_lines=3,
            )
            continue
        if kind == "add_btn":
            btn_w = min(200, body_rect.width - 24)
            btn_rect = pygame.Rect(body_rect.centerx - btn_w // 2, ry + 4, btn_w, row_h - 8)
            pygame.draw.rect(screen, (35, 85, 45), btn_rect)
            pygame.draw.rect(screen, (100, 200, 120), btn_rect, 1)
            ts = font.render(lab, True, (230, 255, 235))
            screen.blit(ts, (btn_rect.centerx - ts.get_width() // 2, btn_rect.centery - ts.get_height() // 2))
            continue
        _editor_paint_wrapped_label(
            screen,
            font,
            lab,
            body_rect.x + 4,
            ry + 6,
            lw,
            (170, 175, 190),
            max_lines=EDITOR_MODAL_LABEL_LINES,
        )

        def _col():
            return (255, 255, 0) if active_key == rk else (200, 200, 200)

        if kind == "dropdown":
            val = str(store.get(rk, "") or "")
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, fw, row_h - 8)
            pygame.draw.rect(screen, (20, 20, 20), val_rect)
            pygame.draw.rect(screen, c, val_rect, 1)
            _blit_field(val_rect, val, 28, is_active=(active_key == rk))
            lb = pygame.Rect(fx0 + fw + 4, ry + 4, lw, row_h - 8)
            pygame.draw.rect(screen, (50, 70, 90), lb)
            pygame.draw.rect(screen, (120, 160, 200), lb, 1)
            screen.blit(font.render("List", True, (230, 240, 255)), (lb.x + 9, lb.y + 6))
        elif kind == "maps":
            val = str(store.get(rk, "") or "")
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, fw, row_h - 8)
            pygame.draw.rect(screen, (20, 20, 20), val_rect)
            pygame.draw.rect(screen, c, val_rect, 1)
            _blit_field(val_rect, val, 28, is_active=(active_key == rk))
            lb = pygame.Rect(fx0 + fw + 4, ry + 4, lw, row_h - 8)
            pygame.draw.rect(screen, (50, 70, 90), lb)
            pygame.draw.rect(screen, (120, 160, 200), lb, 1)
            screen.blit(font.render("List", True, (230, 240, 255)), (lb.x + 9, lb.y + 6))
        elif kind == "text":
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, body_rect.right - fx0 - 8, row_h - 8)
            pygame.draw.rect(screen, (20, 20, 20), val_rect)
            pygame.draw.rect(screen, c, val_rect, 1)
            val = str(store.get(rk, "") or "")
            _blit_field(val_rect, val, 36, is_active=(active_key == rk))
        elif kind == "events":
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, fw, row_h - 8)
            pygame.draw.rect(screen, (20, 20, 20), val_rect)
            pygame.draw.rect(screen, c, val_rect, 1)
            val = str(store.get(rk, "") or "")
            _blit_field(val_rect, val, 28, is_active=(active_key == rk))
            lb = pygame.Rect(fx0 + fw + 4, ry + 4, lw, row_h - 8)
            pygame.draw.rect(screen, (50, 70, 90), lb)
            pygame.draw.rect(screen, (120, 160, 200), lb, 1)
            screen.blit(font.render("List", True, (230, 240, 255)), (lb.x + 9, lb.y + 6))
        elif kind == "progress_vars":
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, fw, row_h - 8)
            pygame.draw.rect(screen, (20, 20, 20), val_rect)
            pygame.draw.rect(screen, c, val_rect, 1)
            val = str(store.get(rk, "") or "")
            _blit_field(val_rect, val, 28, is_active=(active_key == rk))
            lb = pygame.Rect(fx0 + fw + 4, ry + 4, lw, row_h - 8)
            pygame.draw.rect(screen, (50, 70, 90), lb)
            pygame.draw.rect(screen, (120, 160, 200), lb, 1)
            screen.blit(font.render("List", True, (230, 240, 255)), (lb.x + 9, lb.y + 6))
        elif kind == "color":
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, tw, row_h - 8)
            pal_btn = pygame.Rect(val_rect.right + 4, ry + 4, lw, row_h - 8)
            _editor_paint_color_field_row(screen, font, val_rect, pal_btn, store.get(rk, ""), c)
            # 색 코드 중간수정은 입력 로직만 지원(스와치+텍스트 복합 그리기)
        elif kind == "text_pick":
            c = _col()
            val_rect = pygame.Rect(fx0, ry + 4, tw, row_h - 8)
            pygame.draw.rect(screen, (20, 20, 20), val_rect)
            pygame.draw.rect(screen, c, val_rect, 1)
            val = str(store.get(rk, "") or "")
            _blit_field(val_rect, val, 22, is_active=(active_key == rk))
            lb = pygame.Rect(val_rect.right + 4, ry + 4, lw, row_h - 8)
            pygame.draw.rect(screen, (50, 70, 90), lb)
            pygame.draw.rect(screen, (120, 160, 200), lb, 1)
            screen.blit(font.render("List", True, (230, 240, 255)), (lb.x + 9, lb.y + 6))
            pb = pygame.Rect(lb.right + 4, ry + 4, lw, row_h - 8)
            pygame.draw.rect(screen, (70, 70, 55), pb)
            pygame.draw.rect(screen, (200, 200, 140), pb, 1)
            screen.blit(font.render("Pick", True, (250, 250, 230)), (pb.x + 9, pb.y + 6))
        elif kind == "area":
            ab = pygame.Rect(fx0, ry + 4, 140, row_h - 8)
            if area_theme == "bgzone":
                pygame.draw.rect(screen, (55, 60, 90), ab)
                pygame.draw.rect(screen, (130, 160, 200), ab, 1)
            else:
                pygame.draw.rect(screen, (60, 80, 60), ab)
                pygame.draw.rect(screen, (140, 170, 140), ab, 1)
            screen.blit(font.render("Set Area", True, (255, 255, 255)), (ab.x + 14, ab.y + 6))
            rect_txt = store.get("rect")
            rect_label = "None" if not rect_txt else str(rect_txt)
            screen.blit(font.render(rect_label, True, (150, 155, 170)), (ab.right + 12, ry + 10))

    screen.set_clip(prev)
    sb_ui = _step_overlay_scrollbar_layout(sb_rect, body_rect.height, content_h, sp)
    _editor_draw_modal_scrollbar(screen, sb_ui)
    _editor_paint_modal_scroll_hint(screen, font, panel_rect)
    return sb_ui


def _char_anim_dropdown_options():
    try:
        from engine import list_char_anim_set_names

        return list(list_char_anim_set_names())
    except Exception:
        return [
            "idle",
            "walk",
            "jump",
            "run",
            "hurt",
            "laugh",
            "attack",
            "lie",
            "seat_idle",
            "question",
            "surprise",
            "say",
            "sleep",
            "sad",
            "seating",
            "falldown",
            "tickle",
        ]


def _parse_waypoints_semicolon(text):
    """MOVE 추가 좌표: 'x,y; x2,y2' 또는 'x y; x2 y2'."""
    out = []
    for seg in (text or "").split(";"):
        seg = seg.strip()
        if not seg or seg.startswith("#"):
            continue
        a, b = None, None
        if "," in seg:
            parts = [p.strip() for p in seg.split(",", 1)]
            if len(parts) >= 2:
                a, b = parts[0], parts[1]
        else:
            parts = seg.split()
            if len(parts) >= 2:
                a, b = parts[0], parts[1]
        if a is not None:
            try:
                out.append((float(a), float(b)))
            except (TypeError, ValueError):
                pass
    return out


# --- 이벤트 스텝 에디터 한글 표기 (JSON 키·영문 type 값은 그대로) ---
STEP_TYPE_KO = {
    "MOVE": "이동 (MOVE)",
    "PLACE": "배치 (PLACE)",
    "TUNE": "설정 변경 (TUNE)",
    "BEHAVIOR": "행동 AI (BEHAVIOR)",
    "MAP": "맵 이동 (MAP)",
    "SAY": "대사 (SAY)",
    "NOTICE": "안내창 (NOTICE)",
    "EMOTE": "말풍선 (EMOTE)",
    "ACTION_ANIM": "동작 애니 (ACTION_ANIM)",
    "WAIT": "대기 (WAIT)",
    "INTERVAL": "간격 (INTERVAL)",
    "ZOOM": "줌 (ZOOM)",
    "FADEIN": "페이드 인 (FADEIN)",
    "FADEOUT": "페이드 아웃 (FADEOUT)",
    "EFFECT": "이펙트 (EFFECT)",
    "ANIM_ONCE": "1회 애니 (ANIM_ONCE)",
    "CARRY": "들기 (CARRY)",
    "CHANGE": "외형 교체 (CHANGE)",
    "SCREEN": "전환 화면 (SCREEN)",
    "MUSIC_PLAY": "BGM 재생 (MUSIC_PLAY)",
    "MUSIC_STOP": "BGM 정지 (MUSIC_STOP)",
    "MUSIC_END": "BGM 즉시 끔 (MUSIC_END)",
    "MUSIC_PAUSE": "BGM 일시정지 (MUSIC_PAUSE)",
    "MUSIC_RESUME": "BGM 재개 (MUSIC_RESUME)",
    "PLAYER_VISIBLE": "플레이어 표시 (PLAYER_VISIBLE)",
    "CURSOR_VISIBLE": "커서 표시 (CURSOR_VISIBLE)",
    "GAME_EXIT_BUTTON": "종료 버튼 (GAME_EXIT_BUTTON)",
    "GAME_DEBUG_BUTTON": "디버그 버튼 (GAME_DEBUG_BUTTON)",
    "GAME_OPTIONS_BUTTON": "설정 버튼 (GAME_OPTIONS_BUTTON)",
    "FOLLOW_START": "따라가기 시작 (FOLLOW_START)",
    "FOLLOW_STOP": "따라가기 종료 (FOLLOW_STOP)",
    "CONDITION": "조건 분기 (CONDITION)",
    "CONDITION_SKIP": "조건 블록 끝 (CONDITION_SKIP)",
    "RESULT": "진행·변수 갱신 (RESULT)",
    "LOOP_START": "루프 시작 (LOOP_START)",
    "LOOP_END": "루프 끝 (LOOP_END)",
    "TILT": "기울임 (TILT)",
    "SHEAR": "Shear (SHEAR)",
    "ENTITY_FX": "개체 FX (ENTITY_FX)",
    "SCREEN_FX": "화면 FX (SCREEN_FX)",
    "OVERLAY_UI": "화면 UI (OVERLAY_UI)",
    "EVT_STOP_BEGIN": "중도 스킵 허용 (EVT_STOP_BEGIN)",
    "EVT_STOP_END": "중도 스킵 금지 (EVT_STOP_END)",
    "CALL_EVENT": "이벤트 호출 (CALL_EVENT)",
    "DEV_CMD": "개발 명령 (DEV_CMD)",
    "CAMERA": "카메라 (CAMERA)",
    "SELECTBOX": "선택창 (SELECTBOX)",
    "END_ROUTE_A": "예 경로 끝 (END_ROUTE_A)",
    "END_ROUTE_B": "아니오 경로 끝 (END_ROUTE_B)",
}

STEP_EXECUTION_HINT_LINES = [
    "※ 직렬(한 줄씩): WAIT·SAY·NOTICE·MOVE(경로) 등은 끝날 때까지 아래 스텝 대기.",
    "※ 논블로킹(즉시 다음): FADEIN/OUT·OVERLAY_UI·MUSIC_PLAY·SCREEN_FX 등.",
    "※ OVERLAY: overlay_id 같으면 같은 줄에서 순서, 다르면 동시(병렬). persist=true면 이벤트 끝 후에도 유지.",
]


def _ko_step_type(step_type):
    t = (step_type or "MOVE").upper()
    return STEP_TYPE_KO.get(t, t)


def _step_config_type_row_y(panel_rect):
    """스텝 설정 모달 — type 드롭다운 Y (헤더·실행 안내 줄 포함)."""
    return panel_rect.y + 20 + 28 + 22 + len(STEP_EXECUTION_HINT_LINES) * 18 + 8


def _step_config_type_rect(panel_rect):
    y = _step_config_type_row_y(panel_rect)
    return pygame.Rect(panel_rect.x + 180, y - 5, 236, 30)


def _step_config_type_sort_rect(panel_rect):
    """스텝 종류 드롭다운 옆 — 가나다 / 분류순 토글."""
    tr = _step_config_type_rect(panel_rect)
    return pygame.Rect(tr.right + 6, tr.y, 78, tr.height)


def _editor_step_types_view(cycle, mode):
    """스텝 종류 드롭다운 표시 순서. alpha=한글 라벨 가나다, group=기능 묶음(정의 순)."""
    raw = list(cycle or [])
    m = str(mode or "alpha").strip().lower()
    if m == "group":
        return raw
    return sorted(raw, key=lambda t: (_ko_step_type(t), str(t)))


def _step_field_rows(step_type, step_fields=None):
    """스텝 타입별 (라벨, 필드키) — 입력/그리기/히트테스트 공통."""
    t = (step_type or "MOVE").upper()
    if t == "MOVE":
        return [
            ("이동 (MOVE): 직렬. 웨이포인트는 경로 끝까지 다음 스텝 대기", "_hint_move"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("Pos X", "pos_x"),
            ("Pos Y", "pos_y"),
            ("웨이포인트(;구분) · WP+로 맵에서 연속 추가", "waypoints"),
            ("Dir (left / right / player)", "dir"),
            ("instant (true=순간)", "instant"),
            ("force (true=마스크/이동가능 무시)", "force"),
            ("Speed mul (1.0=기본, 0.5=느림, 2.0=빠름)", "speed"),
            ("도착까지 대기 (wait) — true=단일 목적지도 대기, false=즉시 다음", "wait"),
            ("동시 도착 묶음 (move_sync) — 같은 문자열 MOVE 전원 도착까지", "move_sync"),
            ("이동 중 애니 (비우면 기본·idle 등)", "move_anim"),
            ("단체 배치 (circle=둘러싸기 / left·right·up·down=일렬)", "group"),
            ("단체 spacing px (circle=반경, 일렬=간격, 기본 50)", "spacing"),
        ]
    if t == "PLACE":
        return [
            ("PLACE: 새 오브젝트/NPC 등장 (기존 위치 바꿀 땐 MOVE+instant)", "_hint_place"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("별도 등장 이름 (Godot, 대상 하나일 때)", "instance_id"),
            ("Pos X", "pos_x"),
            ("Pos Y", "pos_y"),
            ("Appear", "appear"),
            ("Dir (left / right / player)", "dir"),
            ("Action", "action"),
            ("behavior (비우면 캐릭터 기본 — idle/randomwalk/randomplay)", "behavior"),
            ("roam radius (behavior용, 비우면 기본)", "radius"),
            ("roam interval_ms (비우면 기본)", "interval_ms"),
            ("단체 배치 (circle=둘러싸기 / left·right·up·down=일렬)", "group"),
            ("단체 spacing px (circle=반경, 일렬=간격, 기본 50)", "spacing"),
            ("sprite_tilt (0~1, 비우면 유지/기본)", "sprite_tilt"),
            ("height (px, 그리기+점프 arc, 비우면 유지/기본)", "height"),
            ("ysort (ground/visual, 비우면 유지/기본)", "ysort"),
            ("layer (int, 비우면 유지/기본)", "layer"),
            ("visible (true/false, 비우면 등장 시 보이게)", "visible"),
            ("zoom (스프라이트 배율, 1=기본·0.8=80%, 비우면 유지/object_defs)", "zoom"),
            ("hide_feet_shadow (true/false, 발밑 그림자 on/off)", "hide_feet_shadow"),
            ("이벤트 종료 후 유지 (persist) — remove 전까지 맵·세이브", "persist"),
            ("맵 이동 시 동행 (travel) — follow면 자동", "travel"),
            ("장면 맨 앞 (UI 뒤, 비우면 기본/유지)", "draw_front"),
        ]
    if t == "BEHAVIOR":
        return [
            ("BEHAVIOR: NPC 기본행동(ambient AI) 제어", "_hint_behavior"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("behavior: idle | randomwalk | randomplay | follow | …", "behavior"),
            ("roam radius (px, 비우면 유지)", "radius"),
            ("roam interval_ms (비우면 유지)", "interval_ms"),
            ("이벤트 종료 후 유지 (persist) — placed·세이브에 남김", "persist"),
            ("맵 이동 시 동행 (travel)", "travel"),
        ]
    if t == "TUNE":
        return [
            ("TUNE: 이미 배치된 대상의 설정값 변경(생성/이동 없음)", "_hint_tune"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("sprite_tilt (0~1, 비우면 유지)", "sprite_tilt"),
            ("height (px, 비우면 유지)", "height"),
            ("ysort (ground/visual, 비우면 유지)", "ysort"),
            ("layer (int, 비우면 유지)", "layer"),
            ("visible (true/false, 비우면 유지)", "visible"),
            ("alpha (0~255, 비우면 유지)", "alpha"),
            ("hide_feet_shadow (true/false, 발밑 그림자 on/off)", "hide_feet_shadow"),
            ("장면 맨 앞 (UI 뒤, 비우면 기본/유지)", "draw_front"),
        ]
    if t == "MAP":
        return [
            ("Map ID", "target"),
            ("Pos X", "pos_x"),
            ("Pos Y", "pos_y"),
            ("Appear", "appear"),
            ("Dir", "dir"),
        ]
    if t == "ACTION_ANIM":
        return [
            ("ACTION_ANIM: 캐릭터 동작(애니 세트)", "_hint_action_anim"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("Anim (목록 또는 직접 입력)", "anim"),
            ("mode: once | hold", "mode"),
            ("val (초 — once 대기/ hop 시간, hold+jump 도 hop 1회 시간)", "val"),
            ("loop (true/false)", "loop"),
            ("wait (once+시간 있을 때)", "wait"),
            ("dir: left | right | 비우면 유지", "dir"),
            ("height (jump: 포물선 arc px, 기본 JUMP_ARC_HEIGHT)", "height"),
            ("release: idle | stop (해제 시, falldown 기본 stop=넘어진 채 유지)", "release"),
            ("hold_last (true/false, falldown 기본 true=1회 재생 후 마지막 프레임 고정)", "hold_last"),
            ("frame_sec (프레임별 초, falldown 기본 data.falldown_frame_sec)", "frame_sec"),
            ("jump 팁: once=1회 hop / hold+loop=착지마다 반복", "_hint_jump_hop"),
            ("이벤트 종료·세이브 유지 (persist) — placed action_anim", "persist"),
        ]
    if t == "SAY":
        return [
            ("Who", "who"),
            ("Show name(true/false, 비우면 기본값)", "show_name"),
            ("Text — \"ally5\"/{ally5} 이름치환, 줄바꿈 \\n", "text"),
            ("Voice", "voice"),
            ("Auto(true/false)", "auto"),
            ("Val(sec)", "val"),
            (
                "말풍선 bubble: false / ... / !!! / ??? / ^^ / ㅠㅠ (비우면 data 기본)",
                "bubble",
            ),
            ("말풍선 대상(여러명: a,b / all_npcs, 비우면 who)", "bubble_target"),
        ]
    if t == "NOTICE":
        return [
            ("안내창 (NOTICE): 화면을 어둡게 하고 중앙에 설명글. 직렬(클릭/A로 닫기)", "_hint_notice"),
            ("제목 name (비우면 제목 없음)", "name"),
            ("Text — \"ally5\"/{ally5} 이름치환, 줄바꿈 \\n", "text"),
            ("Auto(true=시간 후 자동 닫기)", "auto"),
            ("Val(sec) auto일 때 타자 완료 후 대기", "val"),
        ]
    if t == "EMOTE":
        return [
            ("EMOTE: 대화창 없이 머리 위 말풍선만 (SAY bubble 세트)", "_hint_emote"),
            ("action: show | clear(remove)", "action"),
            ("bubble: ... / !!! / ??? / ^^ / ㅠㅠ", "bubble"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("Val(sec) 표시시간 — 0이하면 clear 전까지 유지·즉시 다음스텝", "val"),
        ]
    if t == "EVT_STOP_BEGIN":
        return [
            ("EVT_STOP_BEGIN: 이벤트 중도 스탑 입력 허용 시작", "_hint_evt_stop_begin"),
            ("action: end | break_loop | lock", "action"),
            ("(원터치 정책) 입력은 클릭/A/Enter/Space만 사용", "_hint_evt_stop_one_touch"),
        ]
    if t == "EVT_STOP_END":
        return [
            ("EVT_STOP_END: 이벤트 중도 스탑 입력 비활성화", "_hint_evt_stop_end"),
        ]
    if t == "WAIT":
        return [
            ("대기 (WAIT): 직렬 — 아래 스텝 전까지 진행 멈춤", "_hint_wait"),
            ("시간(초)", "val"),
        ]
    if t == "INTERVAL":
        return [
            ("간격 (INTERVAL): WAIT과 동일 — 직렬 대기", "_hint_interval"),
            ("시간(초)", "val"),
        ]
    if t == "ZOOM":
        return [
            ("ZOOM: target 비우면 카메라(월드), 이름이면 스프라이트", "_hint_zoom"),
            ("on (true/false)", "zoom_on"),
            ("strength (카메라: 0~1→최대 WORLD_ZOOM_MAX, 보통 4배)", "zoom_strength"),
            ("duration_sec (0=즉시)", "zoom_duration_sec"),
            ("val (카메라: 직접배율, 최대 HARD_MAX=8 / 있으면 strength보다 우선)", "val"),
            ("Target (비우면 카메라)", "target"),
            ("이벤트 종료 후 유지 (zoom_persist) — 엔티티 줌만", "zoom_persist"),
        ]
    if t == "FOLLOW_START":
        return [
            ("Follower (여러명: a,b / all_npcs)", "follower"),
            ("Leader(name)", "leader"),
            ("Dist(px)", "dist"),
            ("Speed mul (리더 대비, 1=동기화)", "speed"),
            ("이벤트 종료 후 유지 (persist) — ambient follow·세이브·맵동행", "persist"),
        ]
    if t == "FOLLOW_STOP":
        return [
            ("Follower (여러명: a,b / empty=all)", "follower"),
            ("이벤트 종료 후 유지 (persist) — all 중지 시 follow idle 유지", "persist"),
        ]
    if t in ("FADEIN", "FADEOUT"):
        return [
            ("논블로킹: 페이드 연출 중에도 바로 다음 스텝 진행 (MOVE·루프와 동시 가능)", "_hint_fade"),
            ("Val(sec)", "val"),
            ("color R,G,B (비우면 이전색/검정 유지)", "color"),
        ]
    if t == "EFFECT":
        return [
            ("Name", "name"),
            ("Target (여러명: a,b / all_npcs)", "target"),
            ("Anchor", "anchor"),
            ("Pos X", "pos_x"),
            ("Pos Y", "pos_y"),
            ("Loop(true/false)", "loop"),
            ("Action(remove)", "action"),
        ]
    if t == "ANIM_ONCE":
        return [
            ("ANIM_ONCE: object_defs name + 좌표. pos 여러 개면 동시에 재생", "_hint_anim_once"),
            ("Name (object_defs 키)", "name"),
            ("Pos X", "pos_x"),
            ("Pos Y", "pos_y"),
            ("추가 좌표(;구분) — 같은 애니를 여러 위치에 동시 재생", "waypoints"),
            ("frame_ms (프레임 간격 ms, 비우면 object_defs 기본)", "frame_ms"),
            ("speed (재생 배율, 2=2배 빠름 — frame_ms와 함께 쓰면 배율 적용)", "speed"),
            ("wait (끝날 때까지 대기, 기본 true. false면 즉시 다음)", "wait"),
            ("장면 맨 앞 (UI 뒤, 비우면 기본/유지)", "draw_front"),
        ]
    if t == "CARRY":
        return [
            ("CARRY: 들기/내려놓기 (Player 상호작용 fly 연출 재사용)", "_hint_carry"),
            ("Holder (기본 player)", "holder"),
            ("Action: pick | put", "action"),
            ("Target (pick=물건, put+slot=슬롯 이름)", "target"),
            ("Pos X (put 바닥 위치, 있으면 슬롯 무시)", "pos_x"),
            ("Pos Y", "pos_y"),
            ("wait (fly 끝까지 대기, 기본 true)", "wait"),
        ]
    if t == "CHANGE":
        return [
            ("CHANGE: 외형 교체. 오브젝트↔캐릭터도 가능 (flower_fairy1_2 → fairy1)", "_hint_change"),
            ("Target (held / 여러명: a,b / all_npcs)", "target"),
            ("To (object_defs 또는 char_defs 키 — 교차 교체 가능)", "to"),
            ("Speed (초, 변신 — 옛·새 스프라이트 겹침. 비우면 Fade)", "speed"),
            ("Fade (초, 페이드 — Speed 비우면 이 값으로 변신. 둘 다 0=즉시)", "fade"),
            ("세이브 유지 (persist) — placed 이름을 To 키로 바꿈. 끄면 재시작 시 옛 외형", "persist"),
        ]
    if t == "SCREEN":
        return [
            ("Picture", "picture"),
            ("Music", "music"),
            ("Transition", "transition"),
            ("Transition sec", "transition_sec"),
            ("Text", "text"),
            ("Text delay sec", "text_delay_sec"),
            ("Auto(true=시간 후 자동)", "auto"),
            ("Force(true=클릭 스킵 불가)", "force"),
            ("이미지는 현재 논리 화면(320)에 맞춤. 640 전환 없음", "_hint_screen_no_640"),
            ("Hold sec (val)", "val"),
            ("Action(remove)", "action"),
        ]
    if t == "OVERLAY_UI":
        return [
            ("화면 UI (OVERLAY_UI): 논블로킹 — 다음 스텝 즉시 진행", "_hint_overlay_ui"),
            ("같은 id=순차·다른 id=병렬 → 타이틀1과 MOVE 루프를 동시에 시작 가능", "_hint_overlay_parallel"),
            ("동작 (action: show/remove)", "action"),
            ("오버레이 트랙 ID (overlay_id) — 같으면 순서, 다르면 동시", "overlay_id"),
            ("같은 트랙·이전 연출 후 대기(초) (delay)", "delay"),
            ("content (text/image)", "content"),
            ("text — {progress_status} 등 세이브 변수·{player_name} 치환. 빈 결과면 show 스킵", "text"),
            ("font (레지스트리 키)", "font"),
            ("size (px)", "size"),
            ("color R,G,B", "color"),
            ("object (OBJ_ASSETS 이름)", "object"),
            ("anchor", "anchor"),
            ("margin_x", "margin_x"),
            ("margin_y", "margin_y"),
            ("mode (fade/scroll)", "mode"),
            ("scroll_enter (left/right/up/down)", "scroll_enter"),
            ("appear (sec)", "appear"),
            ("유지 시간(초) (hold) — hold_forever면 무시", "hold"),
            ("사라짐 시간(초) (disappear)", "disappear"),
            ("무한 유지 (hold_forever)", "hold_forever"),
            ("이벤트 종료 후 유지 (persist)", "persist"),
        ]
    if t == "MUSIC_PLAY":
        return [
            ("MUSIC_PLAY: BGM 재생(기본은 현재 곡 끝나고 큐)", "_hint_music_play"),
            ("Track (MUSIC_ASSETS 키)", "music"),
            ("fade_in(sec)", "fade_in"),
            ("loop(true/false)", "loop"),
            ("queue(true/false)", "queue"),
            ("volume(0~1)", "volume"),
            (
                "이벤트 종료 후 유지 (persist) — true=이 곡 유지, false/비움=맵 field.music 복귀",
                "persist",
            ),
        ]
    if t == "MUSIC_STOP":
        return [
            ("MUSIC_STOP: 페이드아웃 후 정지", "_hint_music_stop"),
            ("fade_out(sec)", "fade_out"),
            (
                "이벤트 종료 후 유지 (persist) — true=무음 유지, false/비움=맵 field.music 복귀",
                "persist",
            ),
        ]
    if t == "MUSIC_END":
        return [
            ("MUSIC_END: 즉시 정지", "_hint_music_end"),
            (
                "이벤트 종료 후 유지 (persist) — true=무음 유지, false/비움=맵 field.music 복귀",
                "persist",
            ),
        ]
    if t == "MUSIC_PAUSE":
        return [("MUSIC_PAUSE: 일시정지", "_hint_music_pause")]
    if t == "MUSIC_RESUME":
        return [("MUSIC_RESUME: 재개", "_hint_music_resume")]
    if t == "PLAYER_VISIBLE":
        return [("Val(true/false)", "val")]
    if t == "CURSOR_VISIBLE":
        return [
            ("Val(true/false)", "val"),
            ("이벤트 종료 후 유지 (persist) — 끄면 시작 직전 상태로 복구", "persist"),
        ]
    if t == "GAME_EXIT_BUTTON":
        return [
            ("표시 (val: true/false)", "val"),
            ("이벤트 종료 후 유지 (persist)", "persist"),
        ]
    if t == "GAME_DEBUG_BUTTON":
        return [
            ("표시 (val: true/false)", "val"),
            ("이벤트 종료 후 유지 (persist)", "persist"),
        ]
    if t == "GAME_OPTIONS_BUTTON":
        return [
            ("표시 (val: true/false)", "val"),
            ("이벤트 종료 후 유지 (persist)", "persist"),
        ]
    if t == "CONDITION":
        return [
            (
                "CONDITION: false면 다음 CONDITION_SKIP 직전까지 건너뜀. 공통 스텝은 마지막 SKIP 다음",
                "_hint_condition",
            ),
            ("분기 방식 — if=순서대로 전부 / elif=앞에서 맞으면 스킵 / else=나머지", "cond_chain"),
            ("변수 이름 (목록 또는 직접입력)", "var"),
            ("연산자 (== != in notin …)", "cond_op"),
            ("값 — notin/in 은 콤마 목록 예: 1005,1006", "cond_val"),
            ("또는 전체 조건식 (있으면 우선). and/or 가능", "condition"),
        ]
    if t == "CONDITION_SKIP":
        return [
            (
                "CONDITION_SKIP: 이 if/elif/else 본문 끝. 공통 스텝은 이 뒤에. 없으면 이벤트 끝까지 스킵",
                "_hint_condition_skip",
            ),
        ]
    if t == "RESULT":
        return [
            (
                "RESULT: 헤더 result와 같은 세이브/진행 갱신(즉시). 종료 시 헤더 result는 별도 적용",
                "_hint_result",
            ),
            ("mainprogress (진행 함수/문자열)", "res_prog"),
            ("변수 이름 (목록 또는 직접입력)", "res_key"),
            ("연산자 (= 대입 / += 가산)", "res_op"),
            ("값 (따옴표 없이 숫자/문자)", "res_val"),
            ("세션만 (true=세이브 안 함, 재시작 시 소멸)", "res_session"),
            ("add_laugh_point (가산 포인트, 선택)", "res_add_laugh"),
            ("추가키(선택) progress_x: 1001", "res_opt"),
        ]
    if t == "LOOP_START":
        return [
            ("루프 시작 (LOOP_START): LOOP_END까지 반복 후 LOOP_END 다음으로", "_hint_loop"),
        ]
    if t == "LOOP_END":
        return [
            ("루프 끝 (LOOP_END): 짝 LOOP_START 본문으로 되돌아감", "_hint_loop"),
        ]
    if t == "SELECTBOX":
        return [
            ("SELECTBOX: 예/아니오 선택창. 예→end_route_a까지, 아니오→end_route_b까지 실행", "_hint_selectbox"),
            ("name (창 제목, 선택)", "name"),
            ("text / question (질문 내용)", "text"),
            ("yes_text (예 버튼 글자, 기본 '예')", "yes_text"),
            ("no_text (아니오 버튼 글자, 기본 '아니오')", "no_text"),
            ("yes_color R,G,B (예 버튼 배경색)", "yes_color"),
            ("no_color R,G,B (아니오 버튼 배경색)", "no_color"),
            ("text_size (질문 글자 크기)", "text_size"),
            ("btn_size (버튼 글자 크기)", "btn_size"),
            ("margin_y (수직 오프셋 px)", "margin_y"),
        ]
    if t == "END_ROUTE_A":
        return [("END_ROUTE_A: 예 경로 끝 마커 (SELECTBOX와 짝)", "_hint_end_route_a")]
    if t == "END_ROUTE_B":
        return [("END_ROUTE_B: 아니오 경로 끝 마커 (SELECTBOX와 짝)", "_hint_end_route_b")]
    if t == "TILT":
        return [
            ("TILT: 세로 압축(0=평면, 1=최대 기울임)", "_hint_tilt"),
            ("on (true/false)", "tilt_on"),
            ("strength (0~1)", "tilt_strength"),
            ("duration_sec (0=즉시)", "tilt_duration_sec"),
            # 비우면 맵 field.reverse_tilt 유지. true=위→왼쪽, false=위→오른쪽 강제
            ("reverse_tilt (빈칸=맵기본 / true=반대방향)", "tilt_reverse"),
        ]
    if t == "SHEAR":
        return [
            ("SHEAR: 위쪽이 오른쪽으로 밀림", "_hint_shear"),
            ("on (true/false)", "shear_on"),
            ("strength (0~1)", "shear_strength"),
            ("duration_sec (0=즉시)", "shear_duration_sec"),
            ("px (선택, data 기본 대신)", "shear_px"),
        ]
    if t == "SCREEN_FX":
        kind = _screen_fx_tab_kind(step_fields or {})
        rows = [
            ("SCREEN_FX: 탭으로 구름·번쩍·흔들·비·비네팅·톤 선택", "_hint_screen_fx"),
            ("on (true/false)", "fx_on"),
        ]
        if kind == "cloud":
            rows += [
                ("dir (SE/SW/NE/NW/RANDOM)", "fx_dir"),
                ("speed (px/sec)", "fx_speed"),
                ("freq (spawns/sec)", "fx_freq"),
                ("grid_cell (비우면 data)", "fx_grid_cell"),
                ("grid_jitter (0~0.49)", "fx_grid_jitter"),
                ("grid_max (비우면 data)", "fx_grid_max"),
            ]
        elif kind == "flash":
            rows += [
                ("mode pulse|tint", "sfx_mode"),
                ("color R,G,B", "sfx_color"),
                ("alpha 0~255", "sfx_alpha"),
                ("cycle_sec", "sfx_cycle_sec"),
            ]
        elif kind == "shake":
            rows += [
                ("amp_px", "sfx_amp"),
                ("freq_hz", "sfx_freq"),
            ]
        elif kind == "rain":
            rows += [
                ("density 0~1", "sfx_rain_density"),
                ("speed px/sec", "sfx_rain_speed"),
                ("angle deg (0=수직↓, 45=대각)", "sfx_rain_angle"),
                ("drop_len px", "sfx_rain_len"),
                ("alpha", "sfx_rain_alpha"),
                ("color R,G,B", "sfx_rain_color"),
            ]
        elif kind == "vignette":
            rows += [
                ("strength 0~1", "sfx_vignette_strength"),
                ("size 0~1 (중앙 밝은 영역)", "sfx_vignette_size"),
                ("softness 0~1", "sfx_vignette_softness"),
                ("color R,G,B", "sfx_vignette_color"),
            ]
        elif kind == "tone":
            rows += [
                ("preset warm|cool|neutral|custom", "sfx_tone_preset"),
                ("strength 0~1", "sfx_tone_strength"),
                ("color R,G,B (custom)", "sfx_tone_color"),
            ]
        return rows
    if t == "ENTITY_FX":
        return [
            ("ENTITY_FX: 캐릭터·오브젝트 반짝임/틴트/zoom", "_hint_entity_fx"),
            ("target (여러명: a,b / all_npcs)", "target"),
            ("mode pulse|tint", "efx_mode"),
            ("action start|stop", "efx_action"),
            ("color R,G,B", "efx_color"),
            ("alpha 0~255", "efx_alpha"),
            ("cycle_sec (pulse 주기)", "efx_cycle_sec"),
            ("zoom (0.5~2, 1=기본)", "efx_zoom"),
            ("이벤트 종료 후 유지 (efx_persist)", "efx_persist"),
        ]
    if t == "CALL_EVENT":
        return [
            ("CALL_EVENT: 다른 이벤트 steps 삽입 (순환 주의)", "_hint_call_event"),
            ("Event ID (LOCAL/GLOBAL/SYNC/FRAGMENTS)", "target"),
        ]
    if t == "DEV_CMD":
        return [
            ("DEV_CMD: 필드 즉시 동작 (field_runtime.apply_dev_runtime_command)", "_hint_dev_cmd"),
            ("cmd (return_from_* 는 정리만. 복귀 맵/좌표는 퇴장 이벤트의 MAP)", "dev_cmd"),
        ]
    if t == "CAMERA":
        return [
            ("CAMERA: follow / fixed / 현재고정 / 저장·불러오기(slot)", "_hint_cam"),
            ("mode", "cam_mode"),
            ("slot (save_camera·load_camera)", "cam_slot"),
            ("target (follow_entity)", "cam_target"),
            ("x (fixed)", "cam_x"),
            ("y (fixed)", "cam_y"),
            ("smooth (true/false)", "cam_smooth"),
            ("duration_sec (이동·전환 시간)", "cam_duration_sec"),
            ("lerp (구형, 비우면 duration 사용)", "cam_lerp"),
        ]
    return []


def _entity_names_on_map(player, objs, npcs):
    names = {"player"}
    for n in npcs:
        names.add(n.name)
    for o in objs:
        names.add(o.name)
    return names


def _names_after_steps(steps, before_index, player, objs, npcs):
    """before_index 직전까지 적용한 뒤 존재하는 target 이름 (MOVE 목록용)."""
    names = _entity_names_on_map(player, objs, npcs)
    end = max(0, min(before_index, len(steps)))
    for i in range(end):
        st = steps[i]
        typ = (st.get("type") or "").upper()
        raw = st.get("target") or ""
        # 일괄 target: a,b / all_npcs
        tokens = []
        if isinstance(raw, (list, tuple)):
            tokens = [str(x).strip() for x in raw if str(x).strip()]
        else:
            s = str(raw).strip()
            if s:
                cur = []
                for ch in s:
                    if ch in ",;":
                        part = "".join(cur).strip()
                        if part:
                            tokens.append(part)
                        cur = []
                    else:
                        cur.append(ch)
                part = "".join(cur).strip()
                if part:
                    tokens.append(part)
        for tgt in tokens:
            if not tgt or tgt.strip().lower() in ("all_npcs", "allnpc", "all_npc", "*npcs"):
                continue
            if typ == "PLACE":
                if st.get("action") == "remove":
                    names.discard(tgt)
                else:
                    names.add(tgt)
            elif typ == "MOVE":
                names.add(tgt)
    return sorted(names)


def _move_target_options(steps, before_index, player, objs, npcs):
    opts = _names_after_steps(steps, before_index, player, objs, npcs)
    if "all_npcs" not in opts:
        opts = ["all_npcs"] + list(opts)
    return opts


def _place_target_options():
    opts = sorted(set(CHAR_ASSETS.keys()) | set(OBJ_ASSETS.keys()))
    return ["all_npcs"] + opts


def _dev_cmd_dropdown_options():
    return [
        "toggle_show_mask",
        "toggle_show_overlay",
        "toggle_tilt_demo",
        "toggle_shear_debug",
        "toggle_3d_rotate",
        "cycle_zoom_debug",
        "toggle_jump_shadow",
        "toggle_fullscreen",
        "camera_follow_player",
        "start_swing_ride",
        "stop_fishing",
        "return_from_fishing",
        "start_fishing",
        "start_activity_fishing",
        "stop_baseball",
        "return_from_baseball",
        "start_baseball",
        "start_activity_baseball",
        "stop_racing",
        "return_from_racing",
        "start_racing",
        "start_activity_racing",
        "stop_bullfrog",
        "return_from_bullfrog",
        "start_bullfrog",
        "start_activity_bullfrog",
        "stop_lotus_cross",
        "start_lotus_cross",
        "start_activity_lotus_cross",
        "restart_delete_save",
    ]


def _step_coord_xy_pairs(step_type):
    """맵 클릭으로 채울 (x필드, y필드) 쌍."""
    t = (step_type or "").upper()
    pairs = []
    if t in ("MOVE", "PLACE", "MAP", "EFFECT", "ANIM_ONCE", "CARRY"):
        pairs.append(("pos_x", "pos_y"))
    if t == "CAMERA":
        pairs.append(("cam_x", "cam_y"))
    return pairs


def _step_row_entity_pick(step_type, field_key):
    """이름 목록 + 맵 픽이 붙는 필드."""
    t = (step_type or "").upper()
    fk = (field_key or "").strip()
    if fk == "target":
        return t in (
            "MOVE",
            "PLACE",
            "TUNE",
            "BEHAVIOR",
            "ZOOM",
            "ACTION_ANIM",
            "EFFECT",
            "EMOTE",
            "CARRY",
            "CHANGE",
            "ENTITY_FX",
        )
    if fk == "holder" and t == "CARRY":
        return True
    if fk == "cam_target" and t == "CAMERA":
        return True
    if fk == "follower" and t in ("FOLLOW_START", "FOLLOW_STOP"):
        return True
    if fk == "leader" and t == "FOLLOW_START":
        return True
    if t == "SAY" and fk in ("who", "bubble_target"):
        return True
    return False


def _step_entity_options_for_pick(step_type, field_key, steps_ref, before_ix, player, objs, npcs):
    t = (step_type or "").upper()
    fk = (field_key or "").strip()
    if fk == "target" and t in ("MOVE", "ACTION_ANIM"):
        return _move_target_options(steps_ref, before_ix, player, objs, npcs)
    if fk == "target" and t == "PLACE":
        return _place_target_options()
    if fk == "target" and t == "ZOOM":
        return _zoom_target_options(steps_ref, before_ix, player, objs, npcs)
    if fk == "target" and t in ("TUNE", "BEHAVIOR", "EFFECT", "EMOTE", "ENTITY_FX"):
        return _move_target_options(steps_ref, before_ix, player, objs, npcs)
    if fk == "target" and t == "CHANGE":
        opts = ["held", "@held"]
        opts.extend(_move_target_options(steps_ref, before_ix, player, objs, npcs))
        return opts
    if fk == "to" and t == "CHANGE":
        # FieldItem 대상은 object_defs, 캐릭터 대상은 char_defs 키로 교체된다. 둘 다 제공.
        return sorted(set(OBJ_ASSETS.keys()) | set(CHAR_ASSETS.keys()))
    if fk == "cam_target" and t == "CAMERA":
        return sorted(_entity_names_on_map(player, objs, npcs))
    if fk in ("follower", "leader") and t == "FOLLOW_START":
        return sorted(_entity_names_on_map(player, objs, npcs))
    if fk == "follower" and t == "FOLLOW_STOP":
        return sorted(_entity_names_on_map(player, objs, npcs))
    if fk in ("who", "bubble_target") and t == "SAY":
        return _move_target_options(steps_ref, before_ix, player, objs, npcs)
    return []


def _step_dropdown_field_options(step_type, field_key, *, map_list, steps_ref, before_ix, player, objs, npcs, all_events=None, flow=None):
    """고정 후보가 있으면 문자열 리스트, 없으면 None(자유 텍스트)."""
    t = (step_type or "").upper()
    fk = (field_key or "").strip()
    if fk == "res_op" and t == "RESULT":
        return ["=", "+="]
    if fk == "res_session" and t == "RESULT":
        return ["false", "true"]
    if fk == "cond_chain" and t == "CONDITION":
        return ["if", "elif", "else"]
    if fk == "cond_op" and t == "CONDITION":
        return ["==", "!=", "notin", "in", ">=", "<=", ">", "<"]
    if fk in ("res_key", "var") and t in ("RESULT", "CONDITION"):
        return _editor_collect_progress_var_options(
            all_events,
            flow=flow,
            world_data=getattr(flow, "world_data", None) if flow is not None else None,
        )
    if t == "CALL_EVENT" and fk == "target":
        return [""] + _editor_call_event_id_options(all_events or {})
    if t == "OVERLAY_UI" and fk in ("font", "object", "anchor", "mode", "scroll_enter", "content", "action"):
        out = _overlay_ui_dropdown_options(fk)
        return out if out else None
    if t == "MAP" and fk == "target":
        return [""] + sorted(str(m) for m in (map_list or []) if str(m).strip())
    if t == "CAMERA":
        if fk == "cam_mode":
            return [
                "follow_player",
                "follow_entity",
                "fixed",
                "lock_here",
                "save_camera",
                "load_camera",
            ]
        if fk == "cam_smooth":
            return ["true", "false"]
    if fk == "dir" and t in ("MOVE", "PLACE"):
        return ["", "left", "right", "player"]
    if fk == "dir" and t in ("MAP", "ACTION_ANIM"):
        return ["", "left", "right"]
    if fk == "appear" and t in ("MOVE", "PLACE", "MAP"):
        return ["", "fade"]
    if fk in ("instant", "force") and t == "MOVE":
        return ["", "true", "false"]
    if fk == "wait" and t == "MOVE":
        return ["", "true", "false"]
    if fk == "show_name" and t == "SAY":
        return ["", "true", "false"]
    if fk in ("auto",) and t in ("SAY", "NOTICE"):
        return ["", "true", "false"]
    if fk == "bubble" and t in ("SAY", "EMOTE"):
        try:
            from data import SAY_BUBBLE_EDITOR_CHOICES

            choices = list(SAY_BUBBLE_EDITOR_CHOICES)
            if t == "EMOTE":
                # EMOTE 는 끄기(false) 대신 action=clear 사용 — 세트만
                choices = [c for c in choices if c not in ("", "false")]
                if "..." not in choices:
                    choices.insert(0, "...")
            return choices
        except Exception:
            if t == "EMOTE":
                return ["...", "!!!", "???", "^^", "ㅠㅠ"]
            return ["", "false", "...", "!!!", "???", "^^", "ㅠㅠ"]
    if fk == "action" and t == "EMOTE":
        return ["show", "clear"]
    if fk == "action" and t == "EVT_STOP_BEGIN":
        return ["end", "break_loop", "fade_exit", "lock"]
    if fk == "loop" and t == "MOVE":
        return ["", "true", "false"]
    if fk == "instant" and t == "ZOOM":
        return ["", "true", "false"]
    if fk == "loop" and t in ("EFFECT", "ACTION_ANIM"):
        return ["", "true", "false"]
    if fk == "wait" and t in ("ACTION_ANIM", "ANIM_ONCE"):
        return ["", "true", "false"]
    if fk == "loop" and t == "MUSIC_PLAY":
        return ["true", "false"]
    if fk == "queue" and t == "MUSIC_PLAY":
        return ["true", "false"]
    if fk == "persist" and t in ("MUSIC_PLAY", "MUSIC_STOP", "MUSIC_END"):
        return ["", "true", "false"]
    if fk == "music" and t in ("SCREEN", "MUSIC_PLAY"):
        try:
            return list(music_track_ids() or [])
        except Exception:
            return None
    if fk == "mode" and t == "ACTION_ANIM":
        return ["once", "hold"]
    if fk == "release" and t == "ACTION_ANIM":
        return ["idle", "stop"]
    if fk == "behavior" and t in ("BEHAVIOR", "PLACE"):
        return [
            "",
            "idle",
            "randomwalk",
            "randomplay",
            "patrol",
            "follow",
            "flee",
            "frozen",
        ]
    if fk == "group" and t in ("MOVE", "PLACE"):
        return ["", "circle", "left", "right", "up", "down"]
    if fk == "transition" and t == "SCREEN":
        return ["fade", "dissolve", "wipe"]
    if fk == "action" and t == "SCREEN":
        return ["", "remove"]
    if fk in ("auto", "force") and t == "SCREEN":
        return ["true", "false"]
    if fk in ("tilt_on", "zoom_on") and t in ("TILT", "ZOOM"):
        return ["true", "false"]
    if fk == "tilt_reverse" and t == "TILT":
        # 빈칸=맵 기본, true=반대(위→왼쪽), false=정상 강제
        return ["", "true", "false"]
    if fk in ("shear_on",) and t == "SHEAR":
        return ["true", "false"]
    if fk in ("rotate3d_on",) and t == "3D_ROTATE":
        return ["true", "false"]
    if fk == "fx_on" and t in ("SCREEN_FX",):
        return ["true", "false"]
    if fk == "sfx_mode" and t == "SCREEN_FX":
        return ["pulse", "tint"]
    if fk == "sfx_tone_preset" and t == "SCREEN_FX":
        return ["warm", "cool", "neutral", "custom"]
    if fk == "efx_mode" and t == "ENTITY_FX":
        return ["pulse", "tint"]
    if fk == "efx_action" and t == "ENTITY_FX":
        return ["start", "stop"]
    if fk in ("efx_persist", "zoom_persist") and t in ("ENTITY_FX", "ZOOM"):
        return ["false", "true"]
    if fk in ("persist", "travel") and t in (
        "PLACE",
        "BEHAVIOR",
        "FOLLOW_START",
        "FOLLOW_STOP",
        "ACTION_ANIM",
        "CURSOR_VISIBLE",
        "CHANGE",
    ):
        return ["", "true", "false"]
    if fk == "fx_dir" and t == "SCREEN_FX":
        return ["SE", "SW", "NE", "NW", "RANDOM"]
    if fk == "val" and t in ("PLAYER_VISIBLE", "CURSOR_VISIBLE"):
        return ["true", "false"]
    if fk == "ysort" and t in ("PLACE", "TUNE"):
        return ["", "ground", "visual"]
    if fk == "visible" and t in ("TUNE", "PLACE"):
        return ["", "true", "false"]
    if fk == "draw_front" and t in ("PLACE", "TUNE", "ANIM_ONCE"):
        return ["", "true", "false"]
    if fk == "hide_feet_shadow" and t in ("TUNE", "PLACE"):
        return ["", "true", "false"]
    if fk == "action" and t == "PLACE":
        return ["", "remove"]
    if fk == "action" and t == "CARRY":
        return ["pick", "put"]
    if fk == "wait" and t == "CARRY":
        return ["true", "false"]
    if fk == "dev_cmd" and t == "DEV_CMD":
        return _dev_cmd_dropdown_options()
    return None


def _zoom_target_options(steps, before_index, player, objs, npcs):
    """빈 문자열 = 카메라(전체) 줌. 이후 플레이어·맵상 NPC/오브젝트 이름."""
    base = _names_after_steps(steps, before_index, player, objs, npcs)
    return [""] + sorted(base)


def _apply_default_step_fields_on_type_change(step_fields, new_type):
    """이벤트 스텝 타입을 바꿀 때, 비어 있는 필드에 data.CONFIG 기반 기본값을 넣습니다."""
    from data import CONFIG

    t = (new_type or "MOVE").upper()

    def empt(k):
        return str(step_fields.get(k) or "").strip() == ""

    if t == "WAIT" and empt("val"):
        step_fields["val"] = "1.0"
    elif t == "GAME_EXIT_BUTTON":
        if empt("val"):
            step_fields["val"] = "1"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "GAME_DEBUG_BUTTON":
        if empt("val"):
            step_fields["val"] = "1"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "GAME_OPTIONS_BUTTON":
        if empt("val"):
            step_fields["val"] = "1"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "CURSOR_VISIBLE":
        if empt("val"):
            step_fields["val"] = "1"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "ZOOM":
        if empt("zoom_on"):
            step_fields["zoom_on"] = "true"
        if empt("zoom_strength"):
            step_fields["zoom_strength"] = "0"
        if empt("zoom_duration_sec"):
            step_fields["zoom_duration_sec"] = "1.0"
        if empt("zoom_persist"):
            step_fields["zoom_persist"] = "false"
    elif t == "RESULT":
        if empt("res_op"):
            step_fields["res_op"] = "="
    elif t == "CONDITION":
        if empt("cond_op"):
            step_fields["cond_op"] = "=="
        if empt("cond_chain"):
            step_fields["cond_chain"] = "if"
    elif t == "TILT":
        if empt("tilt_on"):
            step_fields["tilt_on"] = "true"
        if empt("tilt_strength"):
            step_fields["tilt_strength"] = "1.0"
        if empt("tilt_duration_sec"):
            step_fields["tilt_duration_sec"] = "1.0"
        # tilt_reverse 기본은 빈칸(맵 기본 방향 유지)
    elif t == "SHEAR":
        if empt("shear_on"):
            step_fields["shear_on"] = "true"
        if empt("shear_strength"):
            step_fields["shear_strength"] = "1.0"
        if empt("shear_duration_sec"):
            step_fields["shear_duration_sec"] = "1.0"
    elif t == "3D_ROTATE":
        if empt("rotate3d_on"):
            step_fields["rotate3d_on"] = "true"
        if empt("rotate3d_strength"):
            step_fields["rotate3d_strength"] = "1.0"
        if empt("rotate3d_duration_sec"):
            step_fields["rotate3d_duration_sec"] = "1.0"
    elif t in ("FADEIN", "FADEOUT") and empt("val"):
        step_fields["val"] = "1.0"
        if empt("color"):
            step_fields["color"] = "0,0,0"
    elif t == "FOLLOW_START":
        if empt("dist"):
            step_fields["dist"] = "40"
        if empt("speed"):
            step_fields["speed"] = "1.0"
    elif t == "ANIM" and empt("val"):
        step_fields["val"] = "0"
    elif t == "ACTION_ANIM":
        if empt("mode"):
            step_fields["mode"] = "once"
        if empt("release"):
            step_fields["release"] = "idle"
        if empt("val"):
            step_fields["val"] = "1.0"
        if empt("anim"):
            step_fields["anim"] = "idle"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "BEHAVIOR":
        if empt("behavior"):
            step_fields["behavior"] = "randomplay"
    elif t == "CARRY":
        if empt("action"):
            step_fields["action"] = "pick"
        if empt("holder"):
            step_fields["holder"] = "player"
        if empt("wait"):
            step_fields["wait"] = "true"
    elif t == "CHANGE":
        if empt("target"):
            step_fields["target"] = "held"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "MUSIC_PLAY":
        if empt("fade_in"):
            step_fields["fade_in"] = "0.5"
        if empt("loop"):
            step_fields["loop"] = "true"
        if empt("queue"):
            step_fields["queue"] = "true"
        if empt("volume"):
            step_fields["volume"] = "1.0"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "MUSIC_STOP":
        if empt("fade_out"):
            step_fields["fade_out"] = "0.5"
        if empt("persist"):
            step_fields["persist"] = "false"
    elif t == "MUSIC_END" and empt("persist"):
        step_fields["persist"] = "false"
    elif t == "NOTICE":
        if empt("auto"):
            step_fields["auto"] = "false"
    elif t == "SCREEN":
        if empt("val"):
            step_fields["val"] = "3.0"
        if empt("transition_sec"):
            step_fields["transition_sec"] = "1.0"
        if empt("auto"):
            step_fields["auto"] = "true"
        if empt("text_delay_sec"):
            step_fields["text_delay_sec"] = "1.0"
    elif t == "OVERLAY_UI":
        if empt("action"):
            step_fields["action"] = "show"
        if empt("content"):
            step_fields["content"] = "text"
        if empt("text"):
            step_fields["text"] = ""
        if empt("font"):
            step_fields["font"] = "default"
        if empt("size"):
            step_fields["size"] = "16"
        if empt("color"):
            step_fields["color"] = "255,255,255"
        if empt("object"):
            step_fields["object"] = ""
        if empt("anchor"):
            step_fields["anchor"] = "center"
        if empt("margin_x"):
            step_fields["margin_x"] = "0"
        if empt("margin_y"):
            step_fields["margin_y"] = "0"
        if empt("mode"):
            step_fields["mode"] = "fade"
        if empt("scroll_enter"):
            step_fields["scroll_enter"] = "left"
        if empt("appear"):
            step_fields["appear"] = "0.5"
        if empt("hold"):
            step_fields["hold"] = "2.0"
        if empt("disappear"):
            step_fields["disappear"] = "0.5"
        if empt("overlay_id"):
            step_fields["overlay_id"] = ""
        if empt("delay"):
            step_fields["delay"] = ""
    elif t == "ENTITY_FX":
        if empt("efx_mode"):
            step_fields["efx_mode"] = "pulse"
        if empt("efx_action"):
            step_fields["efx_action"] = "start"
        if empt("efx_color"):
            step_fields["efx_color"] = "255,220,100"
        if empt("efx_alpha"):
            step_fields["efx_alpha"] = "160"
        if empt("efx_cycle_sec"):
            try:
                step_fields["efx_cycle_sec"] = str(float(CONFIG.get("ENTITY_FX_DEFAULT_CYCLE_SEC", 1.0) or 1.0))
            except Exception:
                step_fields["efx_cycle_sec"] = "1.0"
        if empt("efx_zoom"):
            step_fields["efx_zoom"] = ""
        if empt("efx_persist"):
            step_fields["efx_persist"] = "false"
    elif t == "SCREEN_FX":
        if empt("fx_on"):
            step_fields["fx_on"] = "true"
        if empt("sfx_kind"):
            step_fields["sfx_kind"] = "cloud"
        if empt("fx_dir"):
            step_fields["fx_dir"] = "RANDOM"
        if empt("sfx_mode"):
            step_fields["sfx_mode"] = "pulse"
        if empt("sfx_color"):
            step_fields["sfx_color"] = "255,255,255"
        if empt("sfx_alpha"):
            step_fields["sfx_alpha"] = "140"
        if empt("sfx_cycle_sec"):
            try:
                step_fields["sfx_cycle_sec"] = str(float(CONFIG.get("SCREEN_FX_FLASH_DEFAULT_CYCLE_SEC", 0.7) or 0.7))
            except Exception:
                step_fields["sfx_cycle_sec"] = "0.7"
        if empt("sfx_amp"):
            step_fields["sfx_amp"] = str(int(CONFIG.get("SCREEN_FX_SHAKE_DEFAULT_AMP_PX", 7) or 7))
        if empt("sfx_freq"):
            step_fields["sfx_freq"] = str(int(CONFIG.get("SCREEN_FX_SHAKE_DEFAULT_FREQ_HZ", 14) or 14))
        if empt("sfx_rain_density"):
            step_fields["sfx_rain_density"] = str(CONFIG.get("SCREEN_FX_RAIN_DEFAULT_DENSITY", 0.35))
        if empt("sfx_rain_speed"):
            step_fields["sfx_rain_speed"] = str(int(CONFIG.get("SCREEN_FX_RAIN_DEFAULT_SPEED", 280) or 280))
        if empt("sfx_rain_angle"):
            step_fields["sfx_rain_angle"] = str(int(CONFIG.get("SCREEN_FX_RAIN_DEFAULT_ANGLE", 82) or 82))
        if empt("sfx_rain_len"):
            step_fields["sfx_rain_len"] = str(int(CONFIG.get("SCREEN_FX_RAIN_DEFAULT_DROP_LEN", 7) or 7))
        if empt("sfx_rain_alpha"):
            step_fields["sfx_rain_alpha"] = str(int(CONFIG.get("SCREEN_FX_RAIN_DEFAULT_ALPHA", 170) or 170))
        if empt("sfx_rain_color"):
            step_fields["sfx_rain_color"] = "180,200,255"
        if empt("sfx_vignette_strength"):
            step_fields["sfx_vignette_strength"] = str(CONFIG.get("SCREEN_FX_VIGNETTE_DEFAULT_STRENGTH", 0.55))
        if empt("sfx_vignette_size"):
            step_fields["sfx_vignette_size"] = str(CONFIG.get("SCREEN_FX_VIGNETTE_DEFAULT_SIZE", 0.42))
        if empt("sfx_vignette_softness"):
            step_fields["sfx_vignette_softness"] = str(CONFIG.get("SCREEN_FX_VIGNETTE_DEFAULT_SOFTNESS", 0.65))
        if empt("sfx_vignette_color"):
            step_fields["sfx_vignette_color"] = "0,0,0"
        if empt("sfx_tone_preset"):
            step_fields["sfx_tone_preset"] = "warm"
        if empt("sfx_tone_strength"):
            step_fields["sfx_tone_strength"] = str(CONFIG.get("SCREEN_FX_TONE_DEFAULT_STRENGTH", 0.32))
        if empt("sfx_tone_color"):
            step_fields["sfx_tone_color"] = "255,210,170"
    elif t == "SAY" and empt("val"):
        step_fields["val"] = "0"
    elif t == "EMOTE":
        if empt("action"):
            step_fields["action"] = "show"
        if empt("target"):
            step_fields["target"] = "player"
        if empt("bubble"):
            step_fields["bubble"] = "..."
        if empt("val"):
            try:
                step_fields["val"] = str(float(CONFIG.get("EMOTE_DEFAULT_DURATION_SEC", 1.0) or 1.0))
            except Exception:
                step_fields["val"] = "1.0"
    elif t == "CAMERA":
        if empt("cam_mode"):
            step_fields["cam_mode"] = "follow_player"
        if empt("cam_smooth"):
            step_fields["cam_smooth"] = "true"
        if empt("cam_slot"):
            step_fields["cam_slot"] = "default"
        if empt("cam_duration_sec"):
            step_fields["cam_duration_sec"] = "0.5"


def _music_track_options():
    """MUSIC_ASSETS 등록 키(+ 미등록 파일명). 이벤트 music 필드용."""
    try:
        return list(music_track_ids() or [])
    except Exception:
        return []


def _export_map_png(map_id: str, bg, objs, npcs, export_dir: str = "exports"):
    """
    에디터용: UI/격자 없이 "맵 배경 + 오브젝트/NPC"를 맵 원본 해상도로 PNG 저장.
    - player는 제외
    """
    mid = str(map_id or "map").strip() or "map"
    # 실행 cwd가 달라져도 항상 프로젝트(현재 파일) 기준으로 저장되게 고정
    base_dir = os.path.dirname(os.path.abspath(__file__))
    export_dir_abs = os.path.join(base_dir, str(export_dir or "exports"))
    try:
        os.makedirs(export_dir_abs, exist_ok=True)
    except Exception:
        export_dir_abs = base_dir

    # bg는 Surface가 원칙이지만, 혹시 경로/문자열이 들어오면 로드해서 처리
    if isinstance(bg, (str, bytes, os.PathLike)):
        try:
            bg = pygame.image.load(os.fspath(bg)).convert()
        except Exception:
            return None
    try:
        bw, bh = bg.get_size()
    except Exception:
        return None

    try:
        if not (bg.get_flags() & pygame.SRCALPHA):
            bg_draw = bg.convert_alpha()
        else:
            bg_draw = bg
    except Exception:
        try:
            bg_draw = bg.convert()
        except Exception:
            bg_draw = bg

    surf = pygame.Surface((int(bw), int(bh)), pygame.SRCALPHA)
    try:
        surf.blit(bg_draw, (0, 0))
    except Exception:
        try:
            surf.blit(bg_draw.convert(), (0, 0))
        except Exception:
            pass

    pool = list(objs or []) + list(npcs or [])
    pool.sort(key=lambda x: (getattr(x, "layer", 0), x.pos[1]))
    for o in pool:
        img = getattr(o, "image", None)
        frames = getattr(o, "frames", None)
        if frames and len(frames) > 1:
            try:
                afi = getattr(o, "_anim_frame_idx", None)
                if callable(afi):
                    img = frames[int(afi()) % len(frames)]
                else:
                    fi = int(getattr(o, "frame_idx", 0) or 0) % len(frames)
                    img = frames[fi]
            except Exception:
                img = frames[0]
        if not img:
            continue
        try:
            iw, ih = img.get_size()
            x = int(round(float(o.pos[0]) - iw / 2))
            y = int(round(float(o.pos[1]) - ih))
            surf.blit(img, (x, y))
        except Exception:
            continue

    ts = int(pygame.time.get_ticks())
    out_path = os.path.join(export_dir_abs, f"{mid}_{ts}.png")
    try:
        pygame.image.save(surf, out_path)
    except Exception:
        return None
    return out_path


def _safe_object_asset_name(raw: str) -> str:
    """object_defs 키와 PNG 파일명에 쓸 ASCII-ish 안전 이름."""
    s = str(raw or "").strip().replace("\\", "_").replace("/", "_")
    out = []
    for ch in s:
        if ch.isalnum() or ch in ("_", "-"):
            out.append(ch)
        elif ch in (" ", "."):
            out.append("_")
    return "".join(out).strip("._-")


def _editor_merge_obj_image_rect(o):
    img = getattr(o, "image", None)
    frames = getattr(o, "frames", None)
    if frames:
        try:
            if len(frames) > 1 and callable(getattr(o, "_anim_frame_idx", None)):
                img = frames[int(o._anim_frame_idx()) % len(frames)]
            else:
                img = frames[int(getattr(o, "frame_idx", 0) or 0) % len(frames)]
        except Exception:
            img = frames[0]
    if img is None:
        return None, None
    try:
        img = img.convert_alpha()
    except Exception:
        try:
            img = img.copy()
        except Exception:
            return None, None
    try:
        z = float(getattr(o, "entity_def_zoom", 1.0) or 1.0)
    except Exception:
        z = 1.0
    if abs(z - 1.0) > 1e-4:
        try:
            iw0, ih0 = img.get_size()
            nw = max(1, int(round(iw0 * z)))
            nh = max(1, int(round(ih0 * z)))
            img = pygame.transform.scale(img, (nw, nh))
        except Exception:
            pass
    iw, ih = img.get_size()
    try:
        px = int(round(float(o.pos[0])))
        py = int(round(float(o.pos[1]) - float(getattr(o, "height", 0) or 0)))
    except Exception:
        px, py = 0, 0
    left = int(left_edge_bottom_center_x(px, iw))
    top = int(py - ih)
    return img, pygame.Rect(left, top, iw, ih)


def _merge_selected_objects_to_png(selected_nodes, *, name, category, obj_type, layer, replace, objs):
    """선택 오브젝트들을 월드 배치 그대로 합성해 assets/images/object/{name}.png 로 저장."""
    safe = _safe_object_asset_name(name)
    if not safe:
        return None, "이름을 입력하세요."
    picked = [o for o in (selected_nodes or []) if o in (objs or [])]
    if len(picked) < 1:
        return None, "오브젝트를 1개 이상 선택하세요. NPC는 합성할 수 없습니다."
    if len(picked) != len(selected_nodes or []):
        return None, "선택에 NPC가 섞여 있습니다. 오브젝트만 선택하세요."

    entries = []
    bounds = None
    for o in picked:
        img, rect = _editor_merge_obj_image_rect(o)
        if img is None or rect is None or rect.w <= 0 or rect.h <= 0:
            continue
        entries.append((o, img, rect))
        bounds = rect.copy() if bounds is None else bounds.union(rect)
    if not entries or bounds is None:
        return None, "합성할 이미지가 없습니다."

    out = pygame.Surface((max(1, bounds.w), max(1, bounds.h)), pygame.SRCALPHA)
    out.fill((0, 0, 0, 0))
    entries.sort(key=lambda it: (int(getattr(it[0], "layer", 0) or 0), float(it[0].pos[1])))
    for _o, img, rect in entries:
        out.blit(img, (rect.x - bounds.x, rect.y - bounds.y))

    base_dir = os.path.dirname(os.path.abspath(__file__))
    rel_path = f"images/object/{safe}.png"
    out_path = os.path.join(base_dir, "assets", "images", "object", f"{safe}.png")
    try:
        os.makedirs(os.path.dirname(out_path), exist_ok=True)
        pygame.image.save(out, out_path)
    except Exception as ex:
        return None, f"PNG 저장 실패: {ex}"

    try:
        from entity_defs import load_object_defs, reload_entity_defs, save_object_defs

        defs = load_object_defs()
        row = {
            "path": rel_path,
            "is_holdable": False,
            "collision": False,
            "can_hide_player": False,
            "layer": int(float(layer or 0)),
            "category": str(category or "건축물류").strip() or "건축물류",
        }
        typ = str(obj_type or "").strip()
        if typ:
            row["type"] = typ
        defs[safe] = row
        save_object_defs(defs)
        reload_entity_defs()
    except Exception as ex:
        return None, f"object_defs 저장 실패: {ex}"

    new_node = None
    if replace:
        for o in list(picked):
            if o in objs:
                objs.remove(o)
        try:
            new_node = FieldItem(safe, bounds.x + bounds.w * 0.5, bounds.y + bounds.h)
            objs.append(new_node)
        except Exception:
            new_node = None
    return {"name": safe, "path": out_path, "node": new_node}, None


def _append_export_log(line: str, export_dir: str = "exports"):
    """터미널 출력이 안 보이는 환경에서도 원인 추적용 로그 파일."""
    try:
        base_dir = os.path.dirname(os.path.abspath(__file__))
        export_dir_abs = os.path.join(base_dir, str(export_dir or "exports"))
        os.makedirs(export_dir_abs, exist_ok=True)
        p = os.path.join(export_dir_abs, "export_log.txt")
        with open(p, "a", encoding="utf-8") as f:
            f.write(str(line).rstrip() + "\n")
    except Exception:
        pass


def _editor_event_is_f7(event) -> bool:
    """KEYDOWN에서 F7 판별. SDL2에서는 scancode가 물리 키에 더 안정적인 경우가 있다."""
    if event.type != pygame.KEYDOWN:
        return False
    if event.key == pygame.K_F7:
        return True
    try:
        if int(event.key) == int(pygame.K_F7):
            return True
    except Exception:
        pass
    try:
        if getattr(event, "scancode", None) == pygame.KSCAN_F7:
            return True
    except Exception:
        pass
    try:
        kn = pygame.key.name(event.key) if event.key is not None else ""
        if str(kn).upper() == "F7":
            return True
    except Exception:
        pass
    return False


def _editor_export_hotkey_down(keys) -> bool:
    """F7 또는 Ctrl+Shift+E (폴링용)."""
    try:
        if keys[pygame.K_F7]:
            return True
    except Exception:
        pass
    try:
        if keys[pygame.KSCAN_F7]:
            return True
    except Exception:
        pass
    try:
        ctrl = bool(keys[pygame.K_LCTRL] or keys[pygame.K_RCTRL])
        shift = bool(keys[pygame.K_LSHIFT] or keys[pygame.K_RSHIFT])
        if ctrl and shift and (keys[pygame.K_e] or keys[pygame.K_E]):
            return True
    except Exception:
        pass
    return False


def _editor_event_triggers_map_export(event) -> bool:
    """KEYDOWN: F7 / Ctrl+Shift+E."""
    if event.type != pygame.KEYDOWN:
        return False
    if _editor_event_is_f7(event):
        return True
    try:
        k = event.key
        if k in (ord("e"), ord("E"), pygame.K_e, pygame.K_E):
            mods = pygame.key.get_mods()
            if (mods & pygame.KMOD_CTRL) and (mods & pygame.KMOD_SHIFT):
                return True
    except Exception:
        pass
    return False


def _editor_wants_text_input(
    *,
    show_event_config,
    active_field,
    show_zone_config,
    active_zone_field,
    show_bgzone_config,
    active_bgzone_field,
    show_step_config,
    active_step_field,
    obj_height_active,
    obj_sprite_tilt_active,
    obj_layer_active,
    obj_zoom_active=False,
    baseball_settings_active=False,
    baseball_zone_field_active=False,
    racing_settings_active=False,
    font_settings_active=False,
    dialog_mgr_active=False,
    obj_merge_active=False,
    obj_add_active=False,
):
    return bool(
        (show_event_config and active_field)
        or (show_zone_config and active_zone_field)
        or (show_bgzone_config and active_bgzone_field)
        or (show_step_config and active_step_field)
        or (char_def_modal.show and char_def_modal.active_field)
        or (char_inst_modal.show and char_inst_modal.active_field)
        or (obj_def_modal.show and obj_def_modal.active_field)
        or (obj_inst_modal.show and obj_inst_modal.active_field)
        or (presence_zone_modal.show and presence_zone_modal.active_field)
        or (map_field_defaults_modal.show and map_field_defaults_modal.active_field)
        or obj_height_active
        or obj_sprite_tilt_active
        or obj_layer_active
        or obj_zoom_active
        or baseball_settings_active
        or baseball_zone_field_active
        or racing_settings_active
        or font_settings_active
        or dialog_mgr_active
        or obj_merge_active
        or obj_add_active
    )


def _editor_sync_text_input(wants: bool):
    """IME/텍스트 입력은 필드 편집 중에만 — 항상 켜두면 F7 등 단축키가 안 들어오는 환경이 있다."""
    try:
        if wants:
            pygame.key.start_text_input()
        else:
            pygame.key.stop_text_input()
    except Exception:
        pass


def _editor_map_obj_inspector_layout(screen_w, screen_h, sidebar_w):
    """
    맵 편집: 단일 선택 시 높이·줌·틸트·벽각도·wall_3d (왼쪽 정렬).
    반환: bar, height_rect, zoom_rect, tilt_rect, wall_slider_rect, wall_3d_rect, ysort_rect 등.

    우측 끝( right-210~ )은 타입/인스턴스 버튼 전용.
    ysort·layer 는 그 왼쪽에 두어 클릭이 버튼에 먹히지 않게 한다.
    """
    bar_h = EDITOR_INSPECTOR_H
    bar_top = int(screen_h) - EDITOR_STATUS_BAR_H - bar_h
    bar = pygame.Rect(0, bar_top, screen_w, bar_h)
    ix = int(sidebar_w) + 10
    row_h = bar_top + 8
    row_t = bar_top + 34
    row_w = bar_top + 60
    field_w = 72
    # 라벨 뒤 입력칸
    h_field_x = ix + 72
    hr = pygame.Rect(h_field_x, row_h, field_w, 22)
    # zoom: 높이 옆
    zr = pygame.Rect(hr.right + 58, row_h, field_w, 22)
    tr = pygame.Rect(h_field_x, row_t, field_w + 16, 22)
    # 우측: 타입/인스턴스 버튼 (겹침 금지)
    btn_type = pygame.Rect(bar.right - 210, bar.y + 6, 96, 22)
    btn_inst = pygame.Rect(bar.right - 108, bar.y + 6, 96, 22)
    # 벽 각도 슬라이더: 라벨 뒤 ~ 우측 버튼·정렬 앞 (3D벽 체크 자리 확보)
    wall_label_w = 72
    wall_3d_w = 88
    wall_right_limit = min(btn_type.x, bar.right - 410) - 8 - wall_3d_w - 8
    wall_track = pygame.Rect(
        ix + wall_label_w,
        row_w + 4,
        min(280, max(140, wall_right_limit - (ix + wall_label_w))),
        14,
    )
    wall_val = pygame.Rect(wall_track.right + 8, row_w, 56, 22)
    wall_3d = pygame.Rect(wall_val.right + 8, row_w, wall_3d_w, 22)
    # 정렬/layer: 타입 버튼 왼쪽 (예전 bar.right-200 은 버튼과 완전 겹침)
    yr = pygame.Rect(bar.right - 410, row_h, 188, 22)
    lr = pygame.Rect(bar.right - 410, row_t, 188, 22)
    return {
        "bar": bar,
        "height_rect": hr,
        "zoom_rect": zr,
        "tilt_rect": tr,
        "wall_slider_rect": wall_track,
        "wall_val_rect": wall_val,
        "wall_3d_rect": wall_3d,
        "ysort_rect": yr,
        "layer_rect": lr,
        "type_btn_rect": btn_type,
        "inst_btn_rect": btn_inst,
        "ix": ix,
        "row_h": row_h,
        "row_t": row_t,
        "row_w": row_w,
    }


def _editor_wall_angle_from_slider_x(slider_rect, mx):
    """슬라이더 x → 0~360 도."""
    try:
        t = (float(mx) - float(slider_rect.x)) / max(1.0, float(slider_rect.w))
    except Exception:
        t = 0.0
    t = max(0.0, min(1.0, t))
    return _clamp_wall_angle_deg(t * 360.0)


def _editor_blit_field_wall_on_map(
    map_surf,
    img,
    world_x,
    world_y,
    wall_angle_deg,
    *,
    bg_blit_x,
    bg_blit_y,
    bg_w,
    bg_h,
    sw_bg,
    sh_bg,
    zoom_level,
    height=0.0,
    force=False,
):
    """에디터 플랫 맵에 벽 컬럼 blit (런타임과 동일 각도 규칙). force=wall_3d."""
    if img is None or map_surf is None:
        return None
    ang = _clamp_wall_angle_deg(wall_angle_deg)
    if not field_wall_angle_active(ang, force=bool(force)):
        return None
    try:
        w0 = int(img.get_width())
        h0 = int(img.get_height())
    except Exception:
        return None
    if w0 < 1 or h0 < 1:
        return None
    z = max(0.05, float(zoom_level))
    rw = max(1, int(round(w0 * z)))
    rh = max(1, int(round(h0 * z)))
    try:
        s_img = pygame.transform.scale(img, (rw, rh))
    except Exception:
        return None
    half = field_wall_native_half_w(w0)
    c, s = field_wall_dir_xy(ang)
    h_off = float(height or 0.0)
    Rect = pygame.Rect
    blit = map_surf.blit
    min_x = min_y = 10**9
    max_x = max_y = -10**9
    for i in range(rw):
        along = -half + (float(i) + 0.5) * (float(w0) / float(rw))
        wx = float(world_x) + along * c
        wy = float(world_y) + along * s
        fpx, fpy = world_to_map_surface_xy(
            bg_blit_x, bg_blit_y, wx, wy, bg_w, bg_h, sw_bg, sh_bg, h_off
        )
        bx = int(fpx)
        by = int(fpy) - rh
        try:
            blit(s_img, (bx, by), area=Rect(i, 0, 1, rh))
        except Exception:
            pass
        min_x = min(min_x, bx)
        max_x = max(max_x, bx + 1)
        min_y = min(min_y, by)
        max_y = max(max_y, by + rh)
    if max_x < min_x:
        return None
    return pygame.Rect(int(min_x), int(min_y), max(1, int(max_x - min_x)), max(1, int(max_y - min_y)))


def _editor_draw_wall_base_line(
    map_surf,
    world_x,
    world_y,
    img_w,
    wall_angle_deg,
    *,
    bg_blit_x,
    bg_blit_y,
    bg_w,
    bg_h,
    sw_bg,
    sh_bg,
    height=0.0,
    selected=False,
):
    """선택 오브젝트 벽 밑변 가이드 라인."""
    ang = _clamp_wall_angle_deg(wall_angle_deg)
    half = field_wall_native_half_w(img_w)
    c, s = field_wall_dir_xy(ang)
    h_off = float(height or 0.0)
    x0 = float(world_x) - half * c
    y0 = float(world_y) - half * s
    x1 = float(world_x) + half * c
    y1 = float(world_y) + half * s
    p0 = world_to_map_surface_xy(bg_blit_x, bg_blit_y, x0, y0, bg_w, bg_h, sw_bg, sh_bg, h_off)
    p1 = world_to_map_surface_xy(bg_blit_x, bg_blit_y, x1, y1, bg_w, bg_h, sw_bg, sh_bg, h_off)
    col = (80, 220, 255) if selected else (60, 160, 200)
    try:
        pygame.draw.line(map_surf, col, p0, p1, 2)
        pygame.draw.circle(map_surf, col, p0, 3)
        pygame.draw.circle(map_surf, col, p1, 3)
    except Exception:
        pass


def _editor_right_sidebar_view_bottom(
    *,
    screen_h: int,
    edit_mode: str,
    map_tool: str,
    selected_nodes,
    sidebar_w: int,
    event_preview_sel=None,
):
    """
    우측 사이드바 리스트가 실제로 '보이는' 하단 경계.

    - 항상 하단 상태바(30px)를 피한다.
    - MAP/OBJECTS에서 단일 선택이면 하단 인스펙터(설정상자)가 올라오므로 그 top까지로 제한한다.

    이 값이 작아야 스크롤/클리핑/툴팁 판정이 '가려진 영역'을 포함하지 않는다.
    """
    vb = _editor_sidebar_list_bottom(screen_h)
    try:
        if (edit_mode or "").upper() == "MAP" and (map_tool or "").upper() == "OBJECTS":
            if selected_nodes and len(selected_nodes) == 1:
                L = _editor_map_obj_inspector_layout(0, int(screen_h), int(sidebar_w))
                vb = min(vb, int(L["bar"].top))
        elif (edit_mode or "").upper() == "EVENT" and event_preview_sel:
            L = _editor_map_obj_inspector_layout(0, int(screen_h), int(sidebar_w))
            vb = min(vb, int(L["bar"].top))
    except Exception:
        pass
    return max(1, vb)


def _preview_upto_index(show_step_config, step_edit_index, step_insert_index, steps, selected_step_idx):
    if show_step_config:
        if step_edit_index is not None:
            return step_edit_index
        if step_insert_index is not None:
            return max(-1, step_insert_index - 1)
        return max(-1, len(steps) - 1)
    if selected_step_idx >= 0:
        return selected_step_idx
    if steps:
        return len(steps) - 1
    return -1


def _preview_expand_step_targets(raw, pos_dict, player, objs, npcs):
    """에디터 미리보기: target 토큰 → 이름 목록 (all_npcs / a,b 지원)."""
    try:
        from engine import _split_event_target_tokens, _is_all_npcs_token
    except Exception:
        return [str(raw or "").strip()] if str(raw or "").strip() else []
    tokens = _split_event_target_tokens(raw)
    if not tokens:
        return []
    from data import CHAR_ASSETS, OBJ_ASSETS

    out = []
    seen = set()
    live_npc = {getattr(n, "name", "") for n in (npcs or [])}
    live_obj = {getattr(o, "name", "") for o in (objs or [])}
    for tok in tokens:
        if _is_all_npcs_token(tok):
            # 맵 NPC + 시뮬로 PLACE 된 캐릭터 (player·순수 오브젝트 제외)
            for name in list(pos_dict.keys()):
                if not name or name == "player" or name in seen:
                    continue
                if name in live_obj and name not in live_npc and name not in CHAR_ASSETS:
                    continue
                if name in live_npc or name in CHAR_ASSETS or name not in OBJ_ASSETS:
                    seen.add(name)
                    out.append(name)
            continue
        name = str(tok).strip()
        if not name or name in seen:
            continue
        seen.add(name)
        out.append(name)
    return out


def _preview_group_spacing(step):
    try:
        from engine import _event_group_spacing_px
        return _event_group_spacing_px(step)
    except Exception:
        return 50.0


def _preview_group_layout(step):
    try:
        from engine import _event_group_layout_mode
        return _event_group_layout_mode(step)
    except Exception:
        return "circle"


def _preview_group_pos(bx, by, index, count, spacing, layout="circle"):
    try:
        from engine import _event_group_pos
        return _event_group_pos(bx, by, index, count, spacing, layout=layout)
    except Exception:
        return float(bx), float(by)


def _simulate_event_preview(steps, upto_inclusive, player, objs, npcs):
    """누적 위치와 MOVE 화살표(에디터 표시용). 다중 target 단체 배치 반영."""
    pos = {}
    pos["player"] = [float(player.pos[0]), float(player.pos[1])]
    for n in npcs:
        pos[n.name] = [float(n.pos[0]), float(n.pos[1])]
    for o in objs:
        pos[o.name] = [float(o.pos[0]), float(o.pos[1])]
    arrows = []
    last_step_for = {}

    n_steps = len(steps)
    last_i = min(upto_inclusive, n_steps - 1)
    if last_i < 0:
        return pos, arrows, last_step_for

    for si in range(last_i + 1):
        st = steps[si]
        typ = (st.get("type") or "").upper()
        if typ == "PLACE":
            names = _preview_expand_step_targets(st.get("target"), pos, player, objs, npcs)
            if not names:
                continue
            if st.get("action") == "remove":
                for tgt in names:
                    pos.pop(tgt, None)
                    last_step_for.pop(tgt, None)
                continue
            p = st.get("pos")
            if isinstance(p, (list, tuple)) and len(p) >= 2 and not isinstance(p[0], (list, tuple)):
                try:
                    bx, by = float(p[0]), float(p[1])
                except (TypeError, ValueError):
                    continue
                spacing = _preview_group_spacing(st)
                layout = _preview_group_layout(st)
                n = len(names)
                for i, tgt in enumerate(names):
                    nx, ny = _preview_group_pos(bx, by, i, n, spacing, layout=layout)
                    pos[tgt] = [nx, ny]
                    last_step_for[tgt] = si
            else:
                # pos 없으면 맵 기존 위치 유지(또는 새로 등장만 표시용 0,0 스킵)
                for tgt in names:
                    if tgt not in pos:
                        pos[tgt] = [float(player.pos[0]), float(player.pos[1])]
                    last_step_for[tgt] = si
        elif typ == "MOVE":
            names = _preview_expand_step_targets(st.get("target"), pos, player, objs, npcs)
            p = st.get("pos")
            wpl = []
            if isinstance(p, (list, tuple)) and len(p) >= 2:
                if not isinstance(p[0], (list, tuple)):
                    wpl = [[float(p[0]), float(p[1])]]
                else:
                    for sub in p:
                        if isinstance(sub, (list, tuple)) and len(sub) >= 2:
                            try:
                                wpl.append([float(sub[0]), float(sub[1])])
                            except (TypeError, ValueError):
                                pass
            if not names or not wpl:
                continue
            ins = st.get("instant")
            if isinstance(ins, str):
                instant = ins.strip().lower() in ("1", "true", "yes", "on")
            else:
                instant = bool(ins)
            spacing = _preview_group_spacing(st)
            layout = _preview_group_layout(st)
            n = len(names)
            for i, tgt in enumerate(names):
                try:
                    from engine import _event_offset_waypoints
                    ow = _event_offset_waypoints(wpl, i, n, spacing, layout=layout)
                except Exception:
                    from engine import _event_group_pos
                    lx, ly = _event_group_pos(wpl[-1][0], wpl[-1][1], i, n, spacing, layout=layout)
                    ow = [[lx, ly]]
                if not ow:
                    continue
                for wi in range(len(ow)):
                    tx, ty = ow[wi][0], ow[wi][1]
                    fx = fy = None
                    if tgt in pos:
                        fx, fy = pos[tgt][0], pos[tgt][1]
                    if fx is not None:
                        arrows.append(
                            {
                                "x1": fx,
                                "y1": fy,
                                "x2": tx,
                                "y2": ty,
                                "step": si,
                                "tgt": tgt,
                                "instant": instant,
                            }
                        )
                    pos[tgt] = [tx, ty]
                last_step_for[tgt] = si

    return pos, arrows, last_step_for


def _resolve_preview_base_image(name, player, objs, npcs, cache):
    """이벤트 시뮬 전용: 맵에 없는 PLACE 대상도 OBJ/CHAR 에셋으로 스프라이트 확보."""
    if name == "player":
        return player.image
    for pool in (objs, npcs):
        for ent in pool:
            if getattr(ent, "name", None) == name:
                return ent.image
    if name in cache:
        return cache[name]
    if name in OBJ_ASSETS:
        try:
            o = FieldItem(name, 0, 0)
            cache[name] = o.image
            return o.image
        except Exception:
            return None
    if name in CHAR_ASSETS:
        try:
            c = BaseCharacter(name, [0, 0], {})
            cache[name] = c.image
            return c.image
        except Exception:
            return None
    return None


def _editor_world_map_row_by_name(world_data, map_id, name, *, kind="obj"):
    """맵 인스턴스 1개 — 동일 name 이 여러 개면 첫 항목."""
    m = (world_data or {}).get(map_id, {}) if map_id else {}
    key = "objects" if kind == "obj" else "npcs"
    for row in m.get(key, []) or []:
        if isinstance(row, dict) and str(row.get("name") or "").strip() == str(name or "").strip():
            return row
    return None


def _editor_preview_interact_spec_for_name(name, objs, npcs, world_data, map_id):
    """EVENT 미리보기용 병합 interact spec (없으면 None)."""
    from flow import entity_interact_spec, interact_spec_enabled, merge_interact_spec

    nm = str(name or "").strip()
    if not nm or nm == "player":
        return None

    for o in objs:
        if getattr(o, "name", None) == nm:
            spec = entity_interact_spec(o)
            return spec if interact_spec_enabled(spec) else None

    for n in npcs:
        if getattr(n, "name", None) != nm:
            continue
        try:
            from char_behavior import npc_interact_enabled

            if npc_interact_enabled(n):
                return entity_interact_spec(n) or {}
            spec = entity_interact_spec(n)
            return spec if interact_spec_enabled(spec) else None
        except Exception:
            spec = entity_interact_spec(n)
            return spec if interact_spec_enabled(spec) else None

    if nm in OBJ_ASSETS:
        row = _editor_world_map_row_by_name(world_data, map_id, nm, kind="obj")
        inst = (row or {}).get("interact") if isinstance(row, dict) else None
        spec = merge_interact_spec(
            OBJ_ASSETS.get(nm, {}),
            {"interact": inst} if isinstance(inst, dict) else {},
        )
        return spec if interact_spec_enabled(spec) else None

    if nm in CHAR_ASSETS:
        row = _editor_world_map_row_by_name(world_data, map_id, nm, kind="npc")
        merged = dict(CHAR_ASSETS.get(nm, {}) or {})
        if isinstance(row, dict):
            if row.get("interact"):
                merged["interact"] = dict(merged.get("interact") or {})
                merged["interact"].update(row.get("interact") or {})
            if row.get("talk"):
                merged["talk"] = dict(merged.get("talk") or {})
                merged["talk"].update(row.get("talk") or {})
        talk = merged.get("talk") or {}
        inter = merged.get("interact") or {}
        if talk.get("lines") or talk.get("fallback"):
            return inter if isinstance(inter, dict) else {}
        return inter if interact_spec_enabled(inter) else None

    return None


def _editor_preview_interact_anchor_range(name, foot_xy, objs, npcs, world_data, map_id):
    """
    EVENT 스텝 미리보기 — (중심 x, y, range) 월드 px.
    중심 = 미리보기 발 위치 + interact.offset.
    """
    from flow import interact_spec_offset, interact_spec_enabled

    spec = _editor_preview_interact_spec_for_name(name, objs, npcs, world_data, map_id)
    if not isinstance(spec, dict):
        return None
    nm = str(name or "").strip()
    try:
        fx, fy = float(foot_xy[0]), float(foot_xy[1])
    except (TypeError, ValueError, IndexError):
        return None
    dx, dy = interact_spec_offset(spec)
    if nm in CHAR_ASSETS and not interact_spec_enabled(spec):
        try:
            rng = float(CONFIG.get("NPC_INTERACT_RANGE", 48))
        except (TypeError, ValueError):
            rng = 48.0
    else:
        try:
            default = (
                float(CONFIG.get("NPC_INTERACT_RANGE", 48))
                if nm in CHAR_ASSETS
                else float(CONFIG.get("OBJECT_INTERACT_RANGE", 40))
            )
        except (TypeError, ValueError):
            default = 48.0 if nm in CHAR_ASSETS else 40.0
        try:
            rng = float(spec.get("range", default))
        except (TypeError, ValueError):
            rng = default
    return fx + dx, fy + dy, rng


def _editor_find_map_entity_by_name(name, objs, npcs):
    nm = str(name or "").strip()
    for o in objs:
        if getattr(o, "name", None) == nm:
            return o, "obj"
    for n in npcs:
        if getattr(n, "name", None) == nm:
            return n, "npc"
    return None, None


def _editor_open_interact_type_modal(name):
    """이벤트 미리보기·FLOW 등 — 타입 상호작용 설정(object_defs / char_defs)."""
    nm = str(name or "").strip()
    if not nm or nm == "player":
        return
    if nm in CHAR_ASSETS:
        char_def_modal.open(nm)
    elif nm in OBJ_ASSETS:
        obj_def_modal.open(nm)


def _editor_event_preview_pick_at_screen(
    mx,
    my,
    *,
    sidebar_w,
    top_bar_h,
    steps,
    upto_inclusive,
    player,
    objs,
    npcs,
    cam_x,
    cam_y,
    zoom_level,
    bg_w,
    bg_h,
    map_area_w,
    view_h,
    preview_sprite_cache,
    scaled_cache,
):
    """EVENT 작업창 — 미리보기 스프라이트 위 클릭 시 이름(맨 앞에 그려진 것 우선)."""
    if upto_inclusive < 0 or not steps:
        return None
    lx = float(mx) - float(sidebar_w)
    ly = float(my) - float(top_bar_h)
    if lx < 0 or ly < 0 or lx >= map_area_w or ly >= view_h:
        return None
    _ox = float(map_area_w) / 2.0
    _oy = float(view_h) / 2.0
    bg_blit_x, bg_blit_y = bg_anchor(float(cam_x), float(cam_y), float(zoom_level), _ox, _oy)
    zl = max(0.25, float(zoom_level))
    sw_bg = max(1, int(bg_w * zl))
    sh_bg = max(1, int(bg_h * zl))
    pos_sim, _, _ = _simulate_event_preview(steps, upto_inclusive, player, objs, npcs)
    picked = None
    for name, p in sorted(pos_sim.items(), key=lambda kv: kv[1][1], reverse=True):
        base_img = _resolve_preview_base_image(name, player, objs, npcs, preview_sprite_cache)
        hit = False
        if base_img:
            orig_w, orig_h = base_img.get_size()
            sk = ("_evpv", name, round(zl * 1000))
            if sk not in scaled_cache:
                scaled_cache[sk] = pygame.transform.scale(
                    base_img, (int(orig_w * zl), int(orig_h * zl))
                )
            s_img = scaled_cache[sk]
            fpx, fpy = world_to_map_surface_xy(
                bg_blit_x, bg_blit_y, float(p[0]), float(p[1]), bg_w, bg_h, sw_bg, sh_bg, 0.0
            )
            final_x, final_y = blit_topleft_bottom_center(
                fpx, fpy, s_img.get_width(), s_img.get_height()
            )
            pr = pygame.Rect(final_x, final_y, s_img.get_width(), s_img.get_height())
            hit = _editor_surface_alpha_hit(s_img, pr, lx, ly)
        else:
            sx, sy = world_to_map_surface_xy(
                bg_blit_x, bg_blit_y, float(p[0]), float(p[1]), bg_w, bg_h, sw_bg, sh_bg, 0.0
            )
            rad = max(6, int(8 * min(zl, 2)))
            hit = math.hypot(lx - float(sx), ly - float(sy)) <= float(rad)
        if hit:
            picked = name
            break
    return picked


def _editor_draw_interact_range_on_map(
    map_surf,
    bg_blit_x,
    bg_blit_y,
    wx,
    wy,
    radius_world,
    bg_w,
    bg_h,
    sw_bg,
    sh_bg,
    viewport_rect,
    *,
    color=(255, 90, 200),
):
    """월드 interact.range 를 맵 작업면에 원(접근 거리)으로 표시."""
    try:
        rw = float(radius_world)
    except (TypeError, ValueError):
        return
    if rw <= 0:
        return
    cx, cy = world_to_map_surface_xy(
        bg_blit_x, bg_blit_y, float(wx), float(wy), bg_w, bg_h, sw_bg, sh_bg, 0.0
    )
    r_px = max(2, int(round(rw * float(sw_bg) / max(1.0, float(bg_w)))))
    if not viewport_rect.inflate(r_px * 2 + 8, r_px * 2 + 8).collidepoint(int(cx), int(cy)):
        return
    dia = r_px * 2 + 6
    try:
        ov = pygame.Surface((dia, dia), pygame.SRCALPHA)
        pygame.draw.circle(ov, (*color[:3], 42), (dia // 2, dia // 2), r_px, 0)
        pygame.draw.circle(ov, (*color[:3], 110), (dia // 2, dia // 2), r_px, 2)
        map_surf.blit(ov, (int(cx) - dia // 2, int(cy) - dia // 2))
    except Exception:
        pygame.draw.circle(map_surf, color, (int(cx), int(cy)), r_px, 2)


def _draw_arrow_on_map(surf, x1, y1, x2, y2, color, zoom):
    pygame.draw.line(surf, color, (int(x1), int(y1)), (int(x2), int(y2)), max(1, int(2 * min(zoom, 2))))
    ang = math.atan2(y2 - y1, x2 - x1)
    ah = 10 * min(zoom, 1.5)
    for a in (0.45, -0.45):
        ax = x2 - ah * math.cos(ang + a)
        ay = y2 - ah * math.sin(ang + a)
        pygame.draw.line(surf, color, (int(x2), int(y2)), (int(ax), int(ay)), max(1, int(2 * min(zoom, 2))))


def _editor_font_line_width(font, text):
    try:
        return int(font.size(str(text))[0])
    except Exception:
        return max(1, len(str(text)) * 7)


def _editor_truncate_text_to_width(font, text, max_w, *, min_chars=6):
    """말줄임(…): max_w 픽셀 안에 들어가게 자름. 앞부분은 최소 min_chars 글자 우선."""
    s = str(text)
    if not s:
        return "", False
    if max_w <= 8:
        n = min(len(s), max(1, min_chars))
        return s[:n], len(s) > n
    if _editor_font_line_width(font, s) <= max_w:
        return s, False
    ell = "…"
    w_ell = _editor_font_line_width(font, ell)
    lo, hi = 0, len(s)
    best = ""
    while lo <= hi:
        mid = (lo + hi) // 2
        cand = (s[:mid] + ell) if mid < len(s) else s
        if _editor_font_line_width(font, cand) <= max_w:
            best = cand
            lo = mid + 1
        else:
            hi = mid - 1
    # 폭이 너무 좁아 '…'만 남는 경우 → 앞글자부터 최대한 표시
    only_ell = best in ("", ell) or (len(best) <= len(ell) and ell in best)
    if only_ell:
        cap = min(len(s), max(min_chars, 48))
        for k in range(1, cap + 1):
            cand = s[:k] + (ell if k < len(s) else "")
            if _editor_font_line_width(font, cand) <= max_w:
                best = cand
            else:
                if k > 1:
                    prev = s[: k - 1] + ell
                    if _editor_font_line_width(font, prev) <= max_w:
                        best = prev
                elif k == 1:
                    best = s[:1]
                break
    return best, best != s


def _editor_step_list_visible_line(font, head, detail, max_w, *, min_detail_chars=10):
    """스텝 리스트 한 줄: '3. say' + '(대사 앞부분…)' — 타입은 잘리지 않음."""
    head = str(head)
    detail = str(detail).strip()
    if not detail:
        return _editor_truncate_text_to_width(font, head, max_w, min_chars=4)
    open_s = head + "("
    close_s = ")"
    avail = max(
        32,
        int(max_w)
        - _editor_font_line_width(font, open_s)
        - _editor_font_line_width(font, close_s),
    )
    det_vis, clipped = _editor_truncate_text_to_width(
        font, detail, avail, min_chars=min_detail_chars
    )
    return open_s + det_vis + close_s, clipped


def _editor_fmt_step_pos(pos):
    """MOVE/PLACE/MAP pos → 'x,y' 또는 'Npts'."""
    if not isinstance(pos, (list, tuple)) or len(pos) < 2:
        return ""
    try:
        if isinstance(pos[0], (list, tuple)):
            p = pos[-1]
            return f"{int(float(p[0]))},{int(float(p[1]))} ({len(pos)}pts)"
        return f"{int(float(pos[0]))},{int(float(pos[1]))}"
    except (TypeError, ValueError, IndexError):
        return ""


def _editor_step_preview_text(step, *, max_chars=80):
    """SAY 등 대사 미리보기 (첫 줄). 리스트 폭 자르기는 렌더 시 처리."""
    raw = str(step.get("text") or step.get("message") or "").replace("\r", "")
    if not raw.strip():
        return ""
    line = raw.split("\n", 1)[0].strip()
    if len(line) > max_chars:
        return line[:max_chars]
    return line


def _editor_tooltip_wrap_lines(text, max_chars=None):
    """툴팁용: 긴 한 줄을 여러 줄로 (앞부분부터). 픽셀 재줄바꿈은 draw 시 처리."""
    if max_chars is None:
        try:
            side = int(CONFIG.get("EDITOR_SIDEBAR_WIDTH_PX", 220) or 220)
            mul = float(CONFIG.get("EDITOR_TOOLTIP_WIDTH_SIDEBAR_MUL", 1.5) or 1.5)
            max_chars = max(40, int(side * mul / 6))
        except (TypeError, ValueError):
            max_chars = 78
    out = []
    for raw in str(text or "").replace("\r", "").split("\n"):
        line = raw.strip()
        if not line:
            out.append("")
            continue
        while len(line) > max_chars:
            out.append(line[:max_chars])
            line = line[max_chars:]
        out.append(line)
    return out


def _editor_step_list_summary(index, step):
    """
    이벤트 스텝 사이드바용 (짧은 라벨, 호버 툴팁 본문).
    툴팁 인프라는 기존 sidebar_list_tooltip 을 그대로 씀.
    """
    st = (step.get("type") or "MOVE").upper()
    ko = _ko_step_type(st)
    tip = [f"{index}. [{ko}]"]
    parts = []

    def _tip(key, val):
        if val is None:
            return
        s = str(val).strip()
        if s != "":
            tip.append(f"{key}: {s}")

    tg = (step.get("target") or step.get("who") or step.get("bubble_target") or "").strip()

    if st == "MOVE":
        t = tg or "player"
        parts.append(t)
        pos_s = _editor_fmt_step_pos(step.get("pos"))
        if pos_s:
            parts.append(pos_s)
        _tip("target", t)
        _tip("pos", pos_s or step.get("pos"))
        for k in ("dir", "wait", "force", "instant", "speed", "move_sync", "group", "spacing"):
            _tip(k, step.get(k))
        ma = (step.get("move_anim") or step.get("path_anim") or "").strip()
        if ma:
            parts.append(f"+{ma}")
            _tip("move_anim", ma)
    elif st == "PLACE":
        t = tg or "?"
        parts.append(t)
        act = (step.get("action") or "").strip()
        if act:
            parts.append(act)
        pos_s = _editor_fmt_step_pos(step.get("pos"))
        if pos_s:
            parts.append(pos_s)
        _tip("target", t)
        _tip("action", act)
        _tip("pos", pos_s or step.get("pos"))
        for k in ("dir", "appear", "layer", "visible", "zoom", "behavior", "group", "spacing", "persist", "travel"):
            _tip(k, step.get(k))
    elif st == "BEHAVIOR":
        t = tg or "?"
        beh = (step.get("behavior") or step.get("behavior_mode") or step.get("mode") or "").strip()
        parts.append(t)
        if beh:
            parts.append(beh)
        _tip("target", t)
        _tip("behavior", beh)
        _tip("radius", step.get("radius"))
        _tip("interval_ms", step.get("interval_ms"))
        _tip("persist", step.get("persist"))
        _tip("travel", step.get("travel"))
    elif st == "SAY":
        who = tg or "player"
        preview = _editor_step_preview_text(step)
        if preview:
            parts.append(preview)
        else:
            parts.append(who)
        _tip("who", who)
        _tip("show_name", step.get("show_name"))
        _tip("bubble_target", step.get("bubble_target"))
        _tip("bubble", step.get("bubble"))
        full = str(step.get("text") or "").replace("\r", "").strip()
        if full:
            tip.append("text:")
            wrapped = _editor_tooltip_wrap_lines(full, max_chars=52)
            tip.extend(wrapped[:12])
            if len(wrapped) > 12:
                tip.append("…")
        bbv = step.get("bubble")
        if bbv not in (None, "", False):
            if bbv is True:
                parts.append("bubble")
            else:
                parts.append(f"bubble:{bbv}")
    elif st == "NOTICE":
        preview = _editor_step_preview_text(step)
        nm = str(step.get("name") or "").strip()
        if nm:
            parts.append(nm)
        if preview:
            parts.append(preview)
        _tip("name", nm)
        full = str(step.get("text") or "").replace("\r", "").strip()
        if full:
            tip.append("text:")
            wrapped = _editor_tooltip_wrap_lines(full, max_chars=52)
            tip.extend(wrapped[:12])
            if len(wrapped) > 12:
                tip.append("…")
        _tip("auto", step.get("auto"))
        _tip("val", step.get("val"))
    elif st == "CARRY":
        act = (step.get("action") or "pick").strip()
        parts.append(act)
        t = tg or "?"
        if t:
            parts.append(t)
        pos_s = _editor_fmt_step_pos(step.get("pos"))
        if pos_s:
            parts.append(pos_s)
        _tip("action", act)
        _tip("holder", step.get("holder") or "player")
        _tip("target", t)
        _tip("pos", pos_s or step.get("pos"))
        _tip("wait", step.get("wait", True))
    elif st == "CHANGE":
        to_k = (step.get("to") or step.get("new_name") or "").strip()
        parts.append(tg or "held")
        if to_k:
            parts.append(f"→{to_k}")
        sp = step.get("speed", step.get("speed_sec"))
        fd = step.get("fade", step.get("fade_sec"))
        if sp not in (None, ""):
            parts.append(f"spd{sp}")
        if fd not in (None, ""):
            parts.append(f"fade{fd}")
        if step.get("persist") is True or str(step.get("persist") or "").strip().lower() in (
            "1",
            "true",
            "yes",
            "on",
        ):
            parts.append("persist")
        _tip("target", tg or "held")
        _tip("to", to_k)
        _tip("speed", sp)
        _tip("fade", fd)
        _tip("persist", step.get("persist"))
    elif st == "ACTION_ANIM":
        t = tg or "player"
        an = (step.get("anim") or step.get("name") or step.get("state") or "").strip()
        parts.append(t)
        if an:
            parts.append(an)
        _tip("target", t)
        _tip("anim", an)
        for k in ("mode", "dir", "loop", "release", "val", "duration"):
            _tip(k, step.get(k))
    elif st == "EMOTE":
        if (step.get("action") or "").strip().lower() in ("clear", "remove", "hide", "off"):
            parts.append("clear")
            _tip("action", "clear")
        else:
            bb = step.get("bubble") or step.get("emotion") or step.get("name") or "..."
            parts.append(str(bb))
            if tg:
                parts.append(f"@{tg}")
            v = step.get("val", step.get("duration_sec", step.get("hold_last_sec")))
            if v is not None and str(v).strip() != "":
                parts.append(f"{v}s")
            _tip("bubble", bb)
            _tip("target", tg)
            _tip("val", v)
    elif st in ("WAIT", "INTERVAL"):
        v = step.get("val")
        if v is not None and str(v).strip() != "":
            parts.append(f"{v}s")
            _tip("val", f"{v}s")
    elif st == "OVERLAY_UI":
        act = (step.get("action") or "show").strip().lower()
        parts.append(act)
        oid = (step.get("overlay_id") or "").strip()
        if oid:
            parts.append(f"#{oid}")
        dl = step.get("delay", step.get("delay_sec"))
        if dl is not None and str(dl).strip() != "":
            try:
                if float(dl) > 0.0:
                    parts.append(f"after {dl}s")
            except (TypeError, ValueError):
                pass
        if act == "show":
            ho = step.get("hold", step.get("hold_sec"))
            if ho is not None and str(ho).strip() != "" and not step.get("hold_forever"):
                parts.append(f"hold {ho}s")
            tx = (step.get("text") or "").strip()
            if tx:
                parts.append(tx[:12] + ("…" if len(tx) > 12 else ""))
        _tip("action", act)
        _tip("overlay_id", oid)
        _tip("delay", dl)
        _tip("hold", step.get("hold"))
    elif st == "CAMERA":
        mode = (step.get("mode") or "follow_player").strip()
        parts.append(mode)
        _tip("mode", mode)
        if mode in ("fixed", "fixed_world", "world", "point"):
            try:
                xy = f"{int(float(step.get('x', 0)))},{int(float(step.get('y', 0)))}"
                parts.append(xy)
                _tip("xy", xy)
            except (TypeError, ValueError):
                pass
        elif (step.get("target") or step.get("name") or "").strip():
            _tip("target", step.get("target") or step.get("name"))
        for k in ("smooth", "duration_sec", "lerp"):
            _tip(k, step.get(k))
    elif st == "MAP":
        mid = (step.get("target") or step.get("map") or step.get("map_id") or "").strip()
        if mid:
            parts.append(mid)
        pos_s = _editor_fmt_step_pos(step.get("pos"))
        if pos_s:
            parts.append(pos_s)
        _tip("map", mid)
        _tip("pos", pos_s or step.get("pos"))
        _tip("dir", step.get("dir"))
    elif st in ("ZOOM", "TILT", "SHEAR"):
        on = step.get("on")
        parts.append("on" if on in (True, "true", "1", 1, "on") else "off")
        _tip("on", on)
        for k in ("strength", "duration_sec", "target", "val"):
            _tip(k, step.get(k))
    elif st in ("FADEIN", "FADEOUT"):
        v = step.get("val")
        if v is not None and str(v).strip() != "":
            parts.append(f"{v}s")
        _tip("val", v)
        c = step.get("color")
        if c is not None and str(c).strip() != "":
            if isinstance(c, (list, tuple)) and len(c) >= 3:
                parts.append(f"rgb({c[0]},{c[1]},{c[2]})")
            else:
                parts.append(str(c))
        _tip("color", c)
    elif st in ("FX", "SCREEN_FX"):
        k = _editor_screen_fx_kind_from_step(step, st)
        parts.append(k)
        if k == "cloud":
            d = (step.get("dir") or "").strip()
            if d:
                parts.append(d)
            _tip("dir", step.get("dir"))
        elif k == "flash":
            md = (step.get("mode") or "").strip()
            if md:
                parts.append(md)
            _tip("mode", md)
            _tip("color", step.get("color"))
            _tip("alpha", step.get("alpha"))
            _tip("cycle_sec", step.get("cycle_sec"))
        elif k == "shake":
            _tip("amp_px", step.get("amp_px"))
            _tip("freq_hz", step.get("freq_hz"))
        elif k == "rain":
            _tip("density", step.get("density"))
            _tip("speed", step.get("speed"))
        elif k == "vignette":
            _tip("strength", step.get("strength"))
            _tip("size", step.get("size"))
        elif k == "tone":
            pr = (step.get("preset") or "").strip()
            if pr:
                parts.append(pr)
            _tip("preset", step.get("preset"))
            _tip("strength", step.get("strength"))
        _tip("on", step.get("on"))
        _tip("kind", k)
    elif st == "ENTITY_FX":
        tg = (step.get("target") or "").strip()
        if tg:
            parts.append(tg)
        md = (step.get("mode") or "").strip()
        if md:
            parts.append(md)
        _tip("target", tg)
        _tip("mode", md)
        _tip("color", step.get("color"))
        _tip("alpha", step.get("alpha"))
        _tip("cycle_sec", step.get("cycle_sec"))
        _tip("zoom", step.get("zoom"))
        _tip("persist", step.get("persist"))
        _tip("action", step.get("action"))
    elif st == "CONDITION":
        chain = condition_step_chain_mode(step)
        if chain != "if":
            parts.append(chain)
        c = (step.get("condition") or step.get("expr") or "").strip()
        if not c and step.get("var"):
            c = f"{step.get('var')} {step.get('op', '')}".strip()
        if chain == "else" and not c:
            parts.append("else")
        elif c:
            parts.append(c[:28] + ("…" if len(c) > 28 else ""))
        _tip("chain", chain)
        _tip("condition", c)
    elif st == "CONDITION_SKIP":
        parts.append("skip-end")
    elif st in ("RESULT", "APPLY_RESULT", "SET_PROGRESS"):
        mp = step.get("mainprogress")
        if mp not in (None, ""):
            parts.append(f"prog={mp}")
            _tip("mainprogress", mp)
        k = (step.get("key") or step.get("var") or "").strip()
        if k:
            parts.append(f"{k}={step.get('val', step.get('value', ''))}")
            _tip("key", k)
            _tip("val", step.get("val", step.get("value")))
        if step.get("add_laugh_point") not in (None, ""):
            parts.append(f"+laugh={step.get('add_laugh_point')}")
            _tip("add_laugh_point", step.get("add_laugh_point"))
        if step.get("session") is True or str(step.get("session") or "").strip().lower() in (
            "1",
            "true",
            "yes",
            "on",
        ):
            parts.append("session")
            _tip("session", True)
        for rk, rv in step.items():
            if rk in (
                "type",
                "mainprogress",
                "key",
                "var",
                "val",
                "value",
                "add_laugh_point",
                "opt",
                "options",
                "extra",
                "patch",
                "session",
            ):
                continue
            if rv in (None, ""):
                continue
            parts.append(f"{rk}={rv}")
            _tip(rk, rv)
            if len(parts) >= 4:
                break
    elif st in ("LOOP_START", "LOOP_END"):
        pass
    elif st == "SELECTBOX":
        q = str(step.get("text") or step.get("question") or "").strip()
        nm = str(step.get("name") or "").strip()
        if nm:
            parts.append(nm)
        if q:
            short = q[:22] + ("…" if len(q) > 22 else "")
            parts.append(short)
        yt = str(step.get("yes_text") or "예").strip()
        nt = str(step.get("no_text") or "아니오").strip()
        parts.append(f"[{yt}/{nt}]")
        _tip("name", nm or None)
        _tip("text", q or None)
        _tip("yes_text", yt)
        _tip("no_text", nt)
    elif st in ("END_ROUTE_A", "END_ROUTE_B"):
        pass
    elif st in ("EVT_STOP_BEGIN", "EVT_STOP_END"):
        act = (step.get("action") or "").strip()
        if act:
            parts.append(act)
        _tip("action", act)
    elif st == "CALL_EVENT":
        fid = (step.get("target") or step.get("fragment") or "").strip()
        parts.append(f"@{fid}" if fid else "CALL")
        _tip("target", fid)
    elif st == "DEV_CMD":
        cmd = (step.get("cmd") or step.get("command") or "").strip()
        if cmd:
            parts.append(cmd)
        _tip("cmd", cmd)
    elif st.startswith("MUSIC"):
        parts.append((step.get("music") or step.get("name") or "").strip() or st.lower())
        if step.get("persist") is True:
            parts.append("persist")
        for k in ("music", "name", "volume", "fade_in", "fade_out", "queue", "persist"):
            _tip(k, step.get(k))
    elif st in ("FOLLOW_START", "FOLLOW_STOP"):
        parts.append(tg or "player")
        _tip("target", tg)
        _tip("follower", step.get("follower"))
        _tip("leader", step.get("leader"))
        _tip("persist", step.get("persist"))
    else:
        if tg:
            parts.append(tg)
            _tip("target", tg)
        for k in ("name", "action", "text", "val", "anim"):
            if step.get(k) not in (None, ""):
                _tip(k, step.get(k))

    head = f"{index}. {ko}"
    detail = ", ".join(parts) if parts else ""
    tooltip = "\n".join(tip)
    return head, detail, tooltip


def _editor_step_list_tooltip_enabled():
    try:
        return bool(CONFIG.get("EDITOR_STEP_LIST_TOOLTIP_ENABLED", True))
    except Exception:
        return True


def _editor_step_list_tooltip_ok(
    show_event_config,
    show_zone_config,
    show_bgzone_config,
    show_multi_delete_confirm=False,
):
    """스텝 리스트 전용: STEP 설정 모달이 열려 있어도 우측 리스트 호버 툴팁 허용."""
    if not _editor_step_list_tooltip_enabled():
        return False
    return not (
        show_event_config
        or show_zone_config
        or show_bgzone_config
        or show_multi_delete_confirm
        or any_char_modal_open()
    )


def _editor_sidebar_list_tooltip_ok(
    show_event_config,
    show_zone_config,
    show_bgzone_config,
    show_step_config,
    show_multi_delete_confirm=False,
    show_catalog_delete_confirm=False,
):
    return not (
        show_event_config
        or show_zone_config
        or show_bgzone_config
        or show_step_config
        or show_multi_delete_confirm
        or show_catalog_delete_confirm
        or any_char_modal_open()
    )


def _editor_wrap_lines_to_pixel_width(font, lines, max_body_w):
    """긴 줄을 픽셀 폭 기준으로 잘라 여러 줄로 (앞부분부터)."""
    out = []
    max_body_w = max(80, int(max_body_w))
    for ln in lines:
        s = str(ln).replace("\r", "")
        if not s:
            out.append("")
            continue
        if _editor_font_line_width(font, s) <= max_body_w:
            out.append(s)
            continue
        buf = ""
        for ch in s:
            trial = buf + ch
            if _editor_font_line_width(font, trial) <= max_body_w:
                buf = trial
            else:
                if buf:
                    out.append(buf)
                buf = ch
        if buf:
            out.append(buf)
    return out


def _editor_draw_hover_tooltip(screen, font, screen_w, screen_h, mx, my, text):
    """마우스 근처에 여러 줄 툴팁 (반투명, 리스트보다 ~50% 넓게)."""
    if not str(text or "").strip():
        return
    try:
        side_px = int(CONFIG.get("EDITOR_SIDEBAR_WIDTH_PX", 220) or 220)
    except (TypeError, ValueError):
        side_px = 220
    try:
        mul = float(CONFIG.get("EDITOR_TOOLTIP_WIDTH_SIDEBAR_MUL", 1.5) or 1.5)
    except (TypeError, ValueError):
        mul = 1.5
    mul = max(1.0, min(2.5, mul))
    try:
        max_body_w = int(CONFIG.get("EDITOR_TOOLTIP_MAX_BODY_WIDTH_PX", 0) or 0)
    except (TypeError, ValueError):
        max_body_w = 0
    if max_body_w <= 0:
        max_body_w = int(side_px * mul)
    try:
        bg_alpha = int(CONFIG.get("EDITOR_TOOLTIP_BG_ALPHA", 185) or 185)
    except (TypeError, ValueError):
        bg_alpha = 185
    bg_alpha = max(72, min(245, bg_alpha))

    raw_lines = [ln.replace("\r", "") for ln in str(text).split("\n")]
    lines = _editor_wrap_lines_to_pixel_width(font, raw_lines, max_body_w)
    surfs = []
    for ln in lines:
        if ln == "":
            continue
        surfs.append(font.render(ln, True, (235, 240, 250)))
    if not surfs:
        return
    pad = 8
    gap = 2
    w = max(max_body_w, max(s.get_width() for s in surfs)) + pad * 2
    h = sum(s.get_height() for s in surfs) + gap * (len(surfs) - 1) + pad * 2
    surf = pygame.Surface((w, h), pygame.SRCALPHA)
    surf.fill((22, 26, 34, bg_alpha))
    y = pad
    for s in surfs:
        surf.blit(s, (pad, y))
        y += s.get_height() + gap
    pygame.draw.rect(surf, (150, 170, 210, bg_alpha), surf.get_rect(), 1)
    # 우측 스텝 리스트: 맵 쪽(왼쪽)으로 넓게 펼쳐 리스트 가리지 않게
    if mx > screen_w - side_px - 80:
        bx = mx - w - 12
    else:
        bx = mx + 14
    by = my - h - 10
    if by < 4:
        by = min(screen_h - h - 4, my + 18)
    if bx + w > screen_w - 4:
        bx = screen_w - w - 4
    if bx < 4:
        bx = 4
    if by + h > screen_h - 4:
        by = screen_h - h - 4
    screen.blit(surf, (bx, by))


# 맵 모드 우측 오브젝트/NPC 목록용 미리보기 (픽셀)
_SIDEBAR_THUMB_PX = 22


def _sidebar_asset_thumbnail(kind, name, cache: dict, use_smooth_scale: bool = False):
    """kind: 'obj' | 'char'. 정사각형 안에 비율 유지로 축소한 Surface (캐시).

    use_smooth_scale: True면 smoothscale(느림·부드러움), False면 scale(픽셀·가벼움).
    """
    key = (kind, name, bool(use_smooth_scale))
    if key in cache:
        return cache[key]
    src = None
    try:
        if kind == "obj" and name in OBJ_ASSETS:
            o = FieldItem(name, 0.0, 0.0)
            src = o.frames[0] if getattr(o, "frames", None) else o.image
        elif kind == "char" and name in CHAR_ASSETS:
            c = BaseCharacter(name, [0.0, 0.0], {})
            src = c.image
    except Exception:
        src = None
    tw = th = _SIDEBAR_THUMB_PX
    if src is None:
        s = pygame.Surface((tw, th))
        s.fill((52, 52, 68))
        pygame.draw.rect(s, (95, 95, 115), s.get_rect(), 1)
        cache[key] = s
        return s
    w, h = src.get_size()
    scale = min(tw / max(w, 1), th / max(h, 1))
    nw, nh = max(1, int(w * scale)), max(1, int(h * scale))
    try:
        if use_smooth_scale:
            scaled = pygame.transform.smoothscale(src, (nw, nh))
        else:
            scaled = pygame.transform.scale(src, (nw, nh))
    except Exception:
        scaled = pygame.transform.scale(src, (nw, nh))
    out = pygame.Surface((tw, th), pygame.SRCALPHA)
    out.fill((0, 0, 0, 0))
    out.blit(scaled, ((tw - nw) // 2, (th - nh) // 2))
    pygame.draw.rect(out, (100, 110, 130), out.get_rect(), 1)
    cache[key] = out
    return out


def editor_main():
    pygame.init()
    # studio.py --map / --event / --cam 으로 이 에디터를 연 경우 (이야기 장면 ↔ 맵 존)
    try:
        from story import consume_argv_option, launch_pc_tool
    except Exception:
        consume_argv_option = None
        launch_pc_tool = None
    open_map = consume_argv_option("--map") if consume_argv_option else ""
    open_event = consume_argv_option("--event") if consume_argv_option else ""
    open_cam = consume_argv_option("--cam") if consume_argv_option else ""
    open_instance = consume_argv_option("--instance") if consume_argv_option else ""
    open_target = consume_argv_option("--target") if consume_argv_option else ""
    # 에디터 전체 창 크기
    SCREEN_W, SCREEN_H = 1500, 900
    screen = pygame.display.set_mode((SCREEN_W, SCREEN_H), pygame.RESIZABLE)
    pygame.display.set_caption("여름이 맵 에디터")
    _editor_sync_text_input(False)
    show_workflow_help = False
    save_feedback = ""
    save_feedback_t = 0
    save_conflicts = ""
    help_font = pygame.font.Font("assets/fonts/NanumGothic.ttf", 15) if os.path.isfile("assets/fonts/NanumGothic.ttf") else pygame.font.Font(None, 20)
    help_title = pygame.font.Font("assets/fonts/NanumGothic.ttf", 21) if os.path.isfile("assets/fonts/NanumGothic.ttf") else pygame.font.Font(None, 25)

    scaled_cache = {}
    preview_sprite_cache = {}
    sidebar_thumb_cache = {}
    # 우측 에셋 썸네일: 기본은 거친 픽셀(scale). 다수 선택·대량 에셋 시 PC 부하 완화. F8 또는 우측 상단 버튼으로 부드러운 스케일 토글.
    editor_smooth_sidebar_thumbs = False

    editor_ui_state = _load_editor_ui_state()
       
    scroll_y_left = 0
    scroll_y_right = 0
    scroll_y_steps = 0
    sidebar_left_sb_drag = False
    sidebar_right_sb_drag = False
    LINE_H = EDITOR_LINE_H
    
    edit_mode = "MAP"  # "MAP" | "EVENT" | "FLOW" | "BASEBALL" | "RACING"
    baseball_ed = bb_ed.new_state()
    racing_ed = rc_ed.new_state()
    font_ed_state = font_ed.new_state()
    dlg_ed_state = dlg_ed.new_state()
    bb_placed_pick_node = None
    bb_placed_pick_ms = 0
    reload_entity_defs()

    # --- FLOW 모드 (맵 캐릭터/오브젝트 ↔ 이벤트 연결) ---
    flow_entity_entries = []
    flow_selected_entity_idx = -1
    flow_graph = None
    flow_scroll_x = 0
    flow_scroll_y = 0
    flow_panning = False
    flow_pan_last = (0, 0)
    flow_entity_node_counts = {}
    flow_hit_boxes = []
    flow_opened_settings = False
    flow_placed_collapsed = _editor_collapsed_set_from_state(
        editor_ui_state, EDITOR_UI_COLLAPSE_FLOW_LEFT
    )

    def _flow_node_count():
        if not flow_graph:
            return 0
        return len(flow_graph.get("nodes") or [])

    def _flow_entity_key(entry):
        if entry.get("kind") == "zone":
            return ("zone", entry.get("name"), int(entry.get("zone_index", -1)))
        n = entry.get("node")
        return (entry.get("kind"), entry.get("name"), id(n) if n is not None else 0)

    def _flow_diagram_for_entry(ent):
        if ent.get("kind") == "zone":
            return build_zone_flow_diagram(
                ent.get("zone_data") or {},
                ent.get("map_id") or map_id,
                ent.get("zone_index", 0),
                all_events,
                events_catalog,
            )
        return build_entity_flow_diagram(
            ent["name"],
            ent["kind"],
            all_events,
            events_catalog,
            entity_node=ent.get("node"),
            char_assets=CHAR_ASSETS,
            obj_assets=OBJ_ASSETS,
        )

    def _flow_recount_all_entity_nodes():
        nonlocal flow_entity_node_counts
        counts = {}
        for ent in flow_entity_entries:
            try:
                dg = _flow_diagram_for_entry(ent)
                counts[_flow_entity_key(ent)] = len(dg.get("nodes") or [])
            except Exception:
                counts[_flow_entity_key(ent)] = 0
        flow_entity_node_counts = counts

    current_event_id = None     # 예: 'talk_npc_1'
    current_event_type = None   # 'LOCAL' 또는 'GLOBAL'
    selected_step_idx = -1      # 스텝 리스트 중 선택된 번호
    event_preview_sel = None    # EVENT 미리보기 스프라이트 클릭 선택 (이름)
    event_preview_pick_ms = 0
    event_preview_pick_name = None
    # EVENT 좌측 목록 더블클릭 → 해당 이벤트 map_id 탭으로 이동
    event_list_click_id = None
    event_list_click_cat = None
    event_list_click_ms = 0

    is_dragging = False
    show_mask = False 
    mask_surf_alpha = None # 투명도가 적용된 마스크 서피스 저장용

    show_event_config = False      # 설정창 표시 여부
    config_target_id = None        # 수정 중인 경우 해당 ID (생성이면 None)
    input_fields = _editor_default_event_input_fields()
    active_field = None            # 현재 타이핑 중인 칸 (eid, title 등)
    # 이벤트/존/스텝/인스펙터 공통 커서 세션 (한 칸만 활성)
    text_edit = ed_txt.EditSession()

    def _te_focus_store(store, key, *, click_x=None, field_rect=None):
        cur = str((store or {}).get(key, "") or "")
        if click_x is not None and field_rect is not None:
            try:
                text_edit.focus_click(cur, font, float(click_x) - float(field_rect.x))
                return
            except Exception:
                pass
        text_edit.focus(cur)

    def _te_type_store(store, key, chunk):
        store[key] = text_edit.insert(str(store.get(key, "") or ""), chunk or "")

    def _te_key_store(store, key, event) -> bool:
        nt, handled = text_edit.keydown(str(store.get(key, "") or ""), event)
        if handled:
            store[key] = nt
        return handled

    # --- MAP: 이벤트 박스(event_zones) 추가 모달 ---
    show_zone_config = False
    zone_edit_idx = None  # 현재는 추가 위주(추후 수정 확장용)
    zone_fields = _editor_zone_blank_fields()
    active_zone_field = None
    is_selecting_zone_rect = False
    zone_drag_start = None
    zone_drag_end = None
    reopen_zone_config_after_area = False

    # --- MAP: 배경 박스(bg_zones) 추가 모달 ---
    # 목적: "원경/배경" 오브젝트를 범위로 묶어 draw/update/sort 정책을 단순하게 지정
    show_bgzone_config = False
    bgzone_edit_idx = None
    bgzone_fields = {
        "name": "",
        "rect": None,  # [x,y,w,h]
        "layer": "-50",  # 기본은 항상 뒤(배경)로 깔리게
        "draw_only_when_tilt": "true",  # 틸트 ON일 때만 그리기(기본)
        "update_policy": "none",  # none | lowrate | normal
        "sort_policy": "none",    # none | cached
        "cull_margin_px": "160",  # 화면 밖 컬링 여유(대충 원경은 넉넉히)
    }
    active_bgzone_field = None
    is_selecting_bgzone_rect = False
    bgzone_drag_start = None
    bgzone_drag_end = None
    reopen_bgzone_config_after_area = False

    # --- MAP: 체류 박스(presence_zones) — 플레이어 체류 시 상태 오버레이 ---
    is_selecting_presence_rect = False
    presence_drag_start = None
    presence_drag_end = None
    reopen_presence_config_after_area = False

    def _rebuild_asset_categories():
        nonlocal categories, cat_list
        categories = {}
        for name, info in OBJ_ASSETS.items():
            cat_name = info.get("category", "ETC (기타)")
            if cat_name not in categories:
                categories[cat_name] = []
            categories[cat_name].append(name)
        categories["CHAR (NPC)"] = list(CHAR_ASSETS.keys())
        cat_list = sorted(list(categories.keys()))

    def _open_add_resource_modal(kind="obj"):
        nonlocal show_add_resource_modal, add_res_fields, add_res_active_field, add_res_msg
        nonlocal show_obj_merge_modal
        close_all_char_modals()
        show_obj_merge_modal = False
        add_res_fields = {
            "kind": "npc" if str(kind) == "npc" else "obj",
            "id": "",
            "title": "",
            "category": "건축물류",
            "char_type": "kid",
            "behavior": "idle",
            "src": "",
            "collision": "false",
            "holdable": "false",
            "replace": "false",
        }
        add_res_active_field = "id"
        add_res_msg = ""
        show_add_resource_modal = True
        text_edit.focus("")

    def _add_res_fill_id_from_src(path):
        if str(add_res_fields.get("id") or "").strip():
            return
        p = str(path or "").strip()
        if not p:
            return
        base = os.path.basename(p.rstrip("\\/"))
        stem, _ext = os.path.splitext(base)
        add_res_fields["id"] = _safe_asset_id(stem or base)

    def _pick_add_resource_path(*, folders=False):
        nonlocal add_res_msg, add_res_active_field
        title = "캐릭터 폴더" if folders else "PNG 파일"
        if str(add_res_fields.get("kind") or "obj") == "npc":
            title = "캐릭터 폴더 (idle_left 등)" if folders else "캐릭터 PNG"
        path = _editor_pick_disk_path(folders=folders, title=title)
        if not path:
            return
        add_res_fields["src"] = path
        _add_res_fill_id_from_src(path)
        add_res_msg = ""
        add_res_active_field = "id"
        text_edit.focus(str(add_res_fields.get("id") or ""))

    def _submit_add_resource():
        nonlocal add_res_msg, show_add_resource_modal, selected_asset
        nonlocal last_export_msg, last_export_msg_t
        kind = str(add_res_fields.get("kind") or "obj")
        replace = str(add_res_fields.get("replace") or "").lower() in (
            "1",
            "true",
            "yes",
            "on",
        )
        if kind == "npc":
            res, err = register_character_from_path(
                add_res_fields.get("id"),
                add_res_fields.get("src"),
                display_name=add_res_fields.get("title"),
                char_type=add_res_fields.get("char_type"),
                behavior=add_res_fields.get("behavior"),
                replace=replace,
            )
        else:
            res, err = register_object_from_path(
                add_res_fields.get("id"),
                add_res_fields.get("src"),
                category=add_res_fields.get("category") or "건축물류",
                collision=str(add_res_fields.get("collision") or "").lower()
                in ("1", "true", "yes", "on"),
                is_holdable=str(add_res_fields.get("holdable") or "").lower()
                in ("1", "true", "yes", "on"),
                replace=replace,
            )
        if err:
            add_res_msg = err
            return False
        _rebuild_asset_categories()
        _flow_refresh_entity_list()
        sidebar_thumb_cache.clear()
        selected_asset = (res or {}).get("name")
        last_export_msg = f"ADD: {selected_asset}"
        last_export_msg_t = pygame.time.get_ticks()
        show_add_resource_modal = False
        return True

    def _ask_catalog_delete(kind, name):
        nonlocal show_catalog_delete_confirm, catalog_delete_target
        nm = str(name or "").strip()
        if not nm:
            return
        show_catalog_delete_confirm = True
        catalog_delete_target = {
            "kind": "npc" if str(kind) == "npc" else "obj",
            "name": nm,
        }

    def _submit_catalog_delete():
        nonlocal show_catalog_delete_confirm, catalog_delete_target, selected_asset
        nonlocal last_export_msg, last_export_msg_t
        tgt = dict(catalog_delete_target or {})
        kind = str(tgt.get("kind") or "obj")
        name = str(tgt.get("name") or "").strip()
        show_catalog_delete_confirm = False
        catalog_delete_target = None
        if not name:
            return False
        res, err = unregister_catalog_asset(name, kind=kind)
        if err:
            last_export_msg = err
            last_export_msg_t = pygame.time.get_ticks()
            return False
        if kind == "npc":
            if char_def_modal.show and str(char_def_modal.target_name or "") == name:
                char_def_modal.close()
        elif obj_def_modal.show and str(obj_def_modal.target_name or "") == name:
            obj_def_modal.close()
        if selected_asset == name:
            selected_asset = None
        _rebuild_asset_categories()
        _flow_refresh_entity_list()
        sidebar_thumb_cache.clear()
        last_export_msg = f"목록에서 뺌: {name} (파일은 그대로)"
        last_export_msg_t = pygame.time.get_ticks()
        return True

    def _on_char_def_saved(char_name):
        _flow_refresh_entity_list()
        _rebuild_asset_categories()
        for n in npcs:
            if getattr(n, "name", None) == char_name:
                from char_behavior import attach_npc_from_entry, npc_entry_from_instance
                attach_npc_from_entry(n, npc_entry_from_instance(n))

    def _on_obj_def_saved(obj_name):
        from data import OBJ_ASSETS
        from flow import merge_interact_spec
        from activities.baseball_zones import apply_scoreboard_defaults, is_scoreboard_object

        for o in objs:
            if getattr(o, "name", None) == obj_name:
                inst = getattr(o, "interact_instance", None) or {}
                o.obj_def = dict(OBJ_ASSETS.get(obj_name, {}) or {})
                o.interact_spec = merge_interact_spec(
                    OBJ_ASSETS.get(obj_name, {}),
                    {"interact": inst} if inst else {},
                )
                if is_scoreboard_object(o):
                    apply_scoreboard_defaults(o)
        _flow_refresh_entity_list()

    def _on_inst_saved_flow():
        flow.save_editor_data(map_id, objs, npcs)
        _flow_refresh_entity_list()

    def _open_interact_event_in_editor(eid: str):
        """NPC 상호작용 전용 이벤트 → EVENT 모드로 전환해 오른쪽 스텝 목록만 표시."""
        nonlocal edit_mode, current_event_id, current_event_type
        nonlocal show_step_config, show_event_config
        nonlocal step_edit_index, step_insert_index, selected_step_idx
        nonlocal step_type_dropdown_open, step_target_dropdown_open, editor_color_picker
        nonlocal scroll_y_steps, active_step_field
        eid = str(eid or "").strip()
        if not eid:
            return
        found_cat = None
        for cat in EDITOR_EVENT_SECTIONS:
            if eid in (all_events.get(cat) or {}):
                found_cat = cat
                break
        if found_cat is None:
            all_events.setdefault("LOCAL", {})[eid] = {
                "title": eid,
                "steps": [],
                "result": {},
                "map_id": map_id,
            }
            found_cat = "LOCAL"
            try:
                flow.save_events(all_events)
            except Exception:
                pass
            try:
                _flow_refresh_entity_list()
            except Exception:
                pass
        edit_mode = "EVENT"
        current_event_type = found_cat
        current_event_id = eid
        # 스텝 편집 모달·이벤트 설정창은 열지 않음 — 우측 스텝 리스트만
        show_event_config = False
        show_step_config = False
        step_edit_index = None
        step_insert_index = None
        selected_step_idx = -1
        active_step_field = None
        step_type_dropdown_open = False
        step_target_dropdown_open = False
        editor_color_picker = None
        scroll_y_steps = 0

    def _editor_char_modal_ctx():
        ent_names = set()
        for n in npcs:
            ent_names.add(n.name)
        for o in objs:
            ent_names.add(o.name)
        return {
            "screen_w": SCREEN_W,
            "screen_h": SCREEN_H,
            "mouse": (mx, my),
            "font": font,
            "modal_body_drag": modal_body_drag,
            "modal_dropdown_drag": modal_dropdown_drag,
            "on_char_def_saved": _on_char_def_saved,
            "on_obj_def_saved": _on_obj_def_saved,
            "on_inst_saved": _on_inst_saved_flow,
            "on_open_interact_event": _open_interact_event_in_editor,
            "on_open_interact_studio": _open_studio_from_editor,
            "event_ids": _editor_collect_event_id_options(all_events, map_id),
            "map_id": map_id,
            "map_entity_names": sorted(ent_names),
            "on_presence_area_pick": _on_presence_area_pick,
            "on_presence_zone_saved": _on_presence_zone_saved,
            "on_map_field_defaults_saved": _on_map_field_defaults_saved,
        }

    def _on_presence_area_pick():
        nonlocal is_selecting_presence_rect, presence_drag_start, presence_drag_end, reopen_presence_config_after_area
        is_selecting_presence_rect = True
        presence_drag_start = None
        presence_drag_end = None
        reopen_presence_config_after_area = True
        presence_zone_modal.show = False

    def _on_presence_zone_saved(zone_dict, edit_idx):
        zones = flow.world_data.setdefault(map_id, {}).setdefault("presence_zones", [])
        if edit_idx is not None and 0 <= int(edit_idx) < len(zones):
            zones[int(edit_idx)] = zone_dict
        else:
            zones.append(zone_dict)
        flow.save_editor_data(map_id, objs, npcs)
        _flow_refresh_entity_list()

    def _on_map_field_defaults_saved(field_dict):
        """world_data[map].field 저장. 빈 dict 면 field 키 제거(CONFIG 기본).
        모달이 안 다루는 wave_tiles 등은 기존 field 에서 유지.
        """
        row = flow.world_data.setdefault(map_id, {})
        prev = row.get("field") if isinstance(row.get("field"), dict) else {}
        if isinstance(field_dict, dict) and field_dict:
            merged = dict(field_dict)
            if "wave_tiles" not in merged and isinstance(prev.get("wave_tiles"), dict):
                merged["wave_tiles"] = dict(prev["wave_tiles"])
            row["field"] = merged
        else:
            # 틸트·FX·BGM 을 전부 비웠을 때 — wave_tiles 만 남으면 field 유지
            if isinstance(prev.get("wave_tiles"), dict):
                row["field"] = {"wave_tiles": dict(prev["wave_tiles"])}
            else:
                row.pop("field", None)
        flow.save_editor_data(map_id, objs, npcs)

    # --- STEP 설정(추가/삽입/수정) 모달 ---
    show_step_config = False
    step_edit_index = None         # 수정이면 int, 추가/삽입이면 None
    step_insert_index = None       # 삽입 위치 (None이면 append)
    step_fields = {}
    active_step_field = None
    step_type_cycle = [
        "MOVE",
        "PLACE",
        "TUNE",
        "BEHAVIOR",
        "MAP",
        "SAY",
        "NOTICE",
        "EMOTE",
        "ACTION_ANIM",
        "WAIT",
        "INTERVAL",
        "ZOOM",
        "FADEIN",
        "FADEOUT",
        "EFFECT",
        "ANIM_ONCE",
        "CARRY",
        "CHANGE",
        "SCREEN",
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
        "FOLLOW_START",
        "FOLLOW_STOP",
        "CONDITION",
        "CONDITION_SKIP",
        "RESULT",
        "LOOP_START",
        "LOOP_END",
        "TILT",
        "SHEAR",
        "ENTITY_FX",
        "SCREEN_FX",
        "OVERLAY_UI",
        # 이벤트 중도 스탑 입력(탈출) 구간 제어
        "EVT_STOP_BEGIN",
        "EVT_STOP_END",
        "CALL_EVENT",
        "DEV_CMD",
        "CAMERA",
        "SELECTBOX",
        "END_ROUTE_A",
        "END_ROUTE_B",
    ]
    _raw_sts = str(editor_ui_state.get("step_type_sort") or "alpha").strip().lower()
    step_type_sort = _raw_sts if _raw_sts in ("alpha", "group") else "alpha"
    escape_mode_cycle = ["none", "click", "key", "condition"]
    escape_action_cycle = ["end", "break_loop"]
    step_type_dropdown_open = False
    step_target_dropdown_open = False
    step_target_scroll = 0
    step_type_scroll = 0
    step_target_field_key = "target"  # 드롭다운 선택이 반영될 step_fields 키
    editor_color_picker = None  # 직관적 색 피커 상태 dict
    dd_drag_kind = None  # "type" | "target" | "step_body" | None
    dd_drag_start_y = 0
    dd_drag_start_scroll = 0
    step_type_dd_ui = None
    step_target_dd_ui = None
    step_body_scroll = 0
    step_body_sb_ui = None
    step_target_options = []
    step_target_dropdown_rect = None
    show_step_delete_confirm = False
    is_picking_step_pos = False
    picking_step_xy_keys = ("pos_x", "pos_y")
    is_picking_step_waypoints = False
    reopen_step_config_after_pick = False
    is_picking_step_target = False
    picking_step_target_field_key = "target"
    reopen_step_config_after_target_pick = False

    event_modal_scroll = 0
    event_modal_dd_open = False
    event_modal_dd_key = None
    event_modal_dd_scroll = 0
    event_modal_dd_rect = None
    event_modal_dd_options = []
    event_modal_dd_ui = None
    modal_body_drag = None  # "event" | "zone" | "bgzone"
    modal_dropdown_drag = None  # "event_dd" | "zone_dd" | "bgzone_dd"

    zone_modal_scroll = 0
    zone_modal_dd_open = False
    zone_modal_dd_key = None
    zone_modal_dd_scroll = 0
    zone_modal_dd_rect = None
    zone_modal_dd_options = []
    zone_modal_dd_ui = None
    is_picking_zone_target = False
    reopen_zone_config_after_target_pick = False

    bgzone_modal_scroll = 0
    bgzone_modal_dd_open = False
    bgzone_modal_dd_key = None
    bgzone_modal_dd_scroll = 0
    bgzone_modal_dd_rect = None
    bgzone_modal_dd_options = []
    bgzone_modal_dd_ui = None

    is_editing_event = False 
    event_input_text = ""

    # [EVENT_DATA_TEMP] 나중에 events.json으로 분리될 임시 데이터 구조
    # 맵 귀속 이벤트(Local)와 글로벌 이벤트를 나눌 준비
    event_list = {
        "LOCAL": ["talk_npc_1", "touch_sign"],
        "GLOBAL": ["prologue", "dream_scene_1"]
    }
    
    editor_font_path = "assets/fonts/NanumGothic.ttf"
    if os.path.isfile(editor_font_path):
        font = pygame.font.Font(editor_font_path, 14)
        title_font = pygame.font.Font(editor_font_path, 16)
        title_font.set_bold(True)
    else:
        font = pygame.font.SysFont("malgungothic,arial", 14)
        title_font = pygame.font.SysFont("malgungothic,arial", 16, bold=True)

    flow = GameFlow()
    all_events = flow.load_events()
    shared_root = os.getcwd()
    guarded_names = ("world_data.json", "events.json")
    file_revisions = take_revisions(shared_root, guarded_names)

    def allow_shared_save(names):
        nonlocal save_conflicts
        conflict = changed_files(shared_root, file_revisions, names)
        if conflict:
            save_conflicts = ", ".join(conflict)
            return False
        save_conflicts = ""
        return True

    def guard_writer(fn, name):
        def write(*args, **kwargs):
            nonlocal map_baseline, world_baseline, events_baseline
            if not allow_shared_save((name,)):
                return False
            result = fn(*args, **kwargs)
            file_revisions.update(take_revisions(shared_root, (name,)))
            if name == "world_data.json" and args and args[0] == map_id:
                map_baseline = _fingerprint(flow.editor_entity_snapshot(objs, npcs))
                world_baseline = _fingerprint(flow.world_data)
            elif name == "events.json":
                events_baseline = _fingerprint(all_events)
            return result
        return write

    flow.save_editor_data = guard_writer(flow.save_editor_data, "world_data.json")
    flow.save_events = guard_writer(flow.save_events, "events.json")
    events_catalog = merge_event_catalog(all_events)

    def _flow_rebuild_graph():
        nonlocal flow_graph
        if flow_selected_entity_idx < 0 or not flow_entity_entries:
            flow_graph = None
            return
        ent = flow_entity_entries[flow_selected_entity_idx]
        try:
            flow_graph = _flow_diagram_for_entry(ent)
        except Exception as ex:
            print(f"[FLOW] graph build failed for {ent.get('name')}: {ex}")
            flow_graph = {
                "mode": ent.get("kind", "entity"),
                "entity_name": ent.get("name", ""),
                "entity_kind": ent.get("kind", "obj"),
                "zone_name": ent.get("name", ""),
                "var": ent.get("name", ""),
                "note": str(ex),
                "nodes": [],
                "edges": [],
            }

    def _open_zone_config_at(zone_index):
        nonlocal zone_edit_idx, show_zone_config, zone_modal_scroll, zone_modal_dd_open
        nonlocal active_zone_field, zone_fields, selected_zone_idx, is_zone_dragging
        nonlocal flow_opened_settings
        zones = flow.world_data.get(map_id, {}).get("event_zones", [])
        zi = int(zone_index)
        if 0 <= zi < len(zones):
            zone_edit_idx = zi
            zone_fields = _editor_zone_fields_from_zone_dict(zones[zi])
            show_zone_config = True
            zone_modal_scroll = 0
            zone_modal_dd_open = False
            active_zone_field = None
            selected_zone_idx = zi
            is_zone_dragging = False
            flow_opened_settings = True

    def _flow_refresh_entity_list():
        nonlocal flow_entity_entries, flow_selected_entity_idx
        prev_name = prev_kind = None
        prev_zone_index = None
        if 0 <= flow_selected_entity_idx < len(flow_entity_entries):
            prev = flow_entity_entries[flow_selected_entity_idx]
            prev_name = prev.get("name")
            prev_kind = prev.get("kind")
            if prev_kind == "zone":
                prev_zone_index = prev.get("zone_index")
        flow_entity_entries = []
        for row in _editor_flow_catalog_rows(flow.world_data, map_id):
            rk = row.get("kind")
            if rk == "zone":
                ent = _flow_zone_entry(row["zone_data"], row["zone_index"], map_id)
            elif rk in ("npc", "obj"):
                ent = _flow_entity_catalog_entry(
                    row["name"],
                    rk,
                    char_assets=CHAR_ASSETS,
                    obj_assets=OBJ_ASSETS,
                )
            else:
                continue
            ent["list_label"] = row.get("label") or ent.get("label")
            flow_entity_entries.append(ent)
        flow_selected_entity_idx = -1
        if prev_kind:
            for i, ent in enumerate(flow_entity_entries):
                if prev_kind == "zone":
                    if (
                        ent.get("kind") == "zone"
                        and ent.get("zone_index") == prev_zone_index
                        and ent.get("name") == prev_name
                    ):
                        flow_selected_entity_idx = i
                        break
                elif ent.get("name") == prev_name and ent.get("kind") == prev_kind:
                    flow_selected_entity_idx = i
                    break
        if flow_selected_entity_idx < 0 and flow_entity_entries:
            flow_selected_entity_idx = 0
        _flow_recount_all_entity_nodes()
        _flow_rebuild_graph()

    map_list = list(flow.world_data.keys())
    cur_idx = 0
    if open_map and open_map in map_list:
        cur_idx = map_list.index(open_map)
    map_tab_scroll_x = 0  # 상단 맵 탭 가로 스크롤(px)
    map_tab_bar_ui = {}
    # 초기 맵 로드 (세이브 동행/placed 는 에디터 맵에 합치지 않음)
    map_id, bg, mask, player, objs, npcs = flow.load_map(
        save_data={"current_map": map_list[cur_idx]},
        apply_placed=False,
    )
    bb_ed.on_map_switch(baseball_ed, flow, map_id, objs)
    rc_ed.on_map_switch(racing_ed, flow, map_id)
    _flow_refresh_entity_list()

    sidebar_w = EDITOR_SIDEBAR_W
    right_sidebar_w = EDITOR_SIDEBAR_W
    left_placed_collapsed = _editor_collapsed_set_from_state(
        editor_ui_state, EDITOR_UI_COLLAPSE_MAP_LEFT
    )
    right_asset_collapsed = _editor_collapsed_set_from_state(
        editor_ui_state, EDITOR_UI_COLLAPSE_MAP_RIGHT
    )
    map_area_w = SCREEN_W - sidebar_w - right_sidebar_w
    TOP_BAR_H = EDITOR_TOP_BAR_H
    map_view_h = _editor_map_view_h(SCREEN_H, TOP_BAR_H)

    zoom_steps = [0.125, 0.25, 0.5, 1.0, 2.0, 4.0, 8.0]
    # 에디터 시작 시: 맵이 작업창에 "가득" 차도록 자동 줌(가로/세로 중 더 작은 비율)
    bg_w, bg_h = bg.get_width(), bg.get_height()
    view_h = max(1, map_view_h)
    fit_zoom = min(map_area_w / max(1, bg_w), view_h / max(1, bg_h))
    fit_zoom = max(min(fit_zoom, max(zoom_steps)), min(zoom_steps))
    zoom_idx = min(range(len(zoom_steps)), key=lambda i: abs(zoom_steps[i] - fit_zoom))
    zoom_level = zoom_steps[zoom_idx]

    cam_x = bg_w / 2
    cam_y = bg_h / 2
    if open_cam:
        try:
            _cp = [p.strip() for p in str(open_cam).replace(" ", "").split(",")]
            cam_x = float(_cp[0])
            cam_y = float(_cp[1])
        except (TypeError, ValueError, IndexError):
            pass

    # 키 입력 디버그: 터미널 대신 화면/파일 로그로 확인
    debug_last_key = ""
    debug_last_key_t = 0
    prev_export_hotkey_down = False
    last_export_msg = ""
    last_export_msg_t = 0

    # 카테고리 분류
    categories = {}

    # 1. OBJ_ASSETS를 돌며 category 값에 따라 그룹 묶기
    for name, info in OBJ_ASSETS.items():
        # category가 없으면 "ETC (기타)"로 분류
        cat_name = info.get("category", "ETC (기타)")
        
        if cat_name not in categories:
            categories[cat_name] = []
        categories[cat_name].append(name)

    # 2. NPC는 따로 "CHAR (NPC)" 카테고리에 추가
    categories["CHAR (NPC)"] = list(CHAR_ASSETS.keys())

    # 3. 화면 표시를 위해 카테고리 이름 목록(리스트) 만들기
    cat_list = sorted(list(categories.keys()))
    cat_idx = 0  # 현재 선택된 카테고리 번호

    
    selected_asset, selected_node, is_panning = None, None, False
    selected_nodes = []  # 다중 선택(동일 인스턴스는 objs/npcs 안에서만)
    show_multi_delete_confirm = False
    show_obj_merge_modal = False
    obj_merge_fields = {
        "name": "",
        "category": "건축물류",
        "type": "item",
        "layer": "0",
        "replace": "false",
    }
    obj_merge_active_field = "name"
    obj_merge_msg = ""
    show_add_resource_modal = False
    add_res_fields = {
        "kind": "obj",
        "id": "",
        "title": "",
        "category": "건축물류",
        "char_type": "kid",
        "behavior": "idle",
        "src": "",
        "collision": "false",
        "holdable": "false",
        "replace": "false",
    }
    add_res_active_field = "id"
    add_res_msg = ""
    show_catalog_delete_confirm = False
    catalog_delete_target = None
    box_select_start = None  # (wx, wy) 월드
    box_select_current = None
    multi_drag_leader = None
    multi_drag_anchor = None
    multi_drag_origins = None  # id(o) -> [x, y] 드래그 시작 시점
    obj_sprite_tilt_active = False
    obj_sprite_tilt_buf = ""
    obj_height_active = False
    obj_height_buf = ""
    obj_zoom_active = False
    obj_zoom_buf = ""
    obj_layer_active = False
    obj_layer_buf = ""
    obj_wall_angle_dragging = False
    last_m = (0,0)
    GRID_SIZE = 16
    EVENT_ADD_Y = TOP_BAR_H + 34
    EVENT_ADD_H = 30
    # ADD 버튼 아래 여백 후 LOCAL / GLOBAL 스크롤 목록 시작 (버튼과 겹치지 않음)
    EVENT_LIST_START_Y = EVENT_ADD_Y + EVENT_ADD_H + 12
    # zoom_level = 1.0
    # 좌·우 사이드바 리스트: 마우스 오버 시 전체 문자열 툴팁 (모달 열리면 비활성)
    sidebar_list_tooltip = None

    # --- MAP 서브툴: OBJECTS / ZONES ---
    map_tool = "OBJECTS"  # "OBJECTS" | "ZONES" | "BGZONES" | "PRESENCE"
    # OBJECTS 뷰 숨김(편집 전용): 큰 스프라이트·수동 숨김 → 이름 칩. world_data 미반영.
    editor_hide_large = bool(editor_ui_state.get("map_hide_large", False))
    editor_view_hidden_keys = set()
    _raw_vhk = editor_ui_state.get("map_view_hidden_keys")
    if isinstance(_raw_vhk, list):
        for _row in _raw_vhk:
            if isinstance(_row, (list, tuple)) and len(_row) >= 4:
                try:
                    editor_view_hidden_keys.add(
                        (str(_row[0]), int(_row[1]), int(_row[2]), str(_row[3]))
                    )
                except (TypeError, ValueError):
                    pass

    def _persist_editor_view_hide():
        # 플래그가 있는 인스턴스 기준으로 키 갱신(이동 후에도 저장 가능)
        keys = set()
        for o in list(objs) + list(npcs):
            try:
                if bool(getattr(o, "_editor_view_hidden", False)):
                    keys.add(_editor_entity_view_key(o))
            except Exception:
                pass
        editor_view_hidden_keys.clear()
        editor_view_hidden_keys.update(keys)
        editor_ui_state["map_hide_large"] = bool(editor_hide_large)
        editor_ui_state["map_view_hidden_keys"] = [
            [k[0], int(k[1]), int(k[2]), k[3]]
            for k in sorted(
                editor_view_hidden_keys,
                key=lambda x: (str(x[0]), int(x[1]), int(x[2]), str(x[3])),
            )
        ]
        _save_editor_ui_state(editor_ui_state)

    def _apply_view_hide_flags_to_entities():
        """맵 로드 후 hidden_keys → 인스턴스 플래그."""
        for o in list(objs) + list(npcs):
            try:
                o._editor_view_hidden = _editor_entity_view_key(o) in editor_view_hidden_keys
            except Exception:
                pass

    def _view_hidden_fn(o):
        return _editor_entity_is_view_hidden(
            o,
            hide_large=editor_hide_large,
            hidden_keys=editor_view_hidden_keys,
            is_player=(o is player),
        )

    def _toggle_view_hide_selected():
        targets = [o for o in selected_nodes if o is not player]
        if not targets:
            return
        all_hidden = all(bool(getattr(o, "_editor_view_hidden", False)) for o in targets)
        for o in targets:
            try:
                o._editor_view_hidden = not all_hidden
            except Exception:
                pass
        _persist_editor_view_hide()

    _apply_view_hide_flags_to_entities()

    selected_zone_idx = None
    is_zone_dragging = False
    zone_drag_offset = (0, 0)  # (mouse_x - rect_x, mouse_y - rect_y) in world coords

    selected_bgzone_idx = None
    is_bgzone_dragging = False
    bgzone_drag_offset = (0, 0)

    selected_presence_idx = None
    is_presence_dragging = False
    presence_drag_offset = (0, 0)

    def _fingerprint(data):
        return json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":"))

    map_baseline = _fingerprint(flow.editor_entity_snapshot(objs, npcs))
    world_baseline = _fingerprint(flow.world_data)
    events_baseline = _fingerprint(all_events)

    def _nav_feedback(message):
        nonlocal save_feedback, save_feedback_t
        save_feedback = message
        save_feedback_t = pygame.time.get_ticks()

    def _show_editor_location(request):
        nonlocal map_id, bg, mask, player, objs, npcs, cur_idx, map_baseline, world_baseline
        nonlocal events_baseline, all_events, events_catalog, cam_x, cam_y, zoom_idx, zoom_level
        nonlocal map_tab_scroll_x, edit_mode, map_tool, selected_node, selected_zone_idx, show_zone_config
        recent = changed_files(shared_root, file_revisions, guarded_names)
        dest = request.get("map") or map_id
        if (dest != map_id or "world_data.json" in recent) and (
            _fingerprint(flow.editor_entity_snapshot(objs, npcs)) != map_baseline
            or _fingerprint(flow.world_data) != world_baseline
        ):
            _nav_feedback("맵 수정 보호: 현재 맵을 저장(S)하면 요청한 위치로 이동합니다.")
            return False
        if "world_data.json" in recent:
            flow.world_data = flow.load_world_config()
            map_list[:] = list(flow.world_data)
            world_baseline = _fingerprint(flow.world_data)
            file_revisions.update(take_revisions(shared_root, ("world_data.json",)))
        if "events.json" in recent and _fingerprint(all_events) == events_baseline:
            all_events = flow.load_events()
            events_catalog = merge_event_catalog(all_events)
            events_baseline = _fingerprint(all_events)
            file_revisions.update(take_revisions(shared_root, ("events.json",)))
        if dest in map_list and (dest != map_id or "world_data.json" in recent):
            cur_idx = map_list.index(dest)
            map_id, bg, mask, player, objs, npcs = flow.load_map(
                save_data={"current_map": dest}, apply_placed=False)
            scaled_cache.clear()
            _apply_view_hide_flags_to_entities()
            bb_ed.on_map_switch(baseball_ed, flow, map_id, objs)
            rc_ed.on_map_switch(racing_ed, flow, map_id)
            _flow_refresh_entity_list()
            map_baseline = _fingerprint(flow.editor_entity_snapshot(objs, npcs))
            cam_x, cam_y = bg.get_width() / 2, bg.get_height() / 2
            clip = (map_tab_bar_ui or {}).get("clip")
            if clip is not None:
                map_tab_scroll_x = _editor_map_tab_scroll_to_index(
                    cur_idx, clip.width, len(map_list), map_tab_scroll_x)
        if dest != map_id:
            _nav_feedback(f"맵을 찾지 못했습니다: {dest}")
            return True
        edit_mode = "MAP"
        show_zone_config = False
        selected_zone_idx = None
        selected_nodes.clear()
        selected_node = None
        eid = request.get("event", "")
        instance = request.get("instance", "")
        target = request.get("target", "")
        try:
            if request.get("cam"):
                cam_x, cam_y = (float(i) for i in request["cam"].split(","))
        except (ValueError, TypeError):
            pass
        entities = list(npcs) + list(objs)
        matches = [n for n in entities if instance and str(getattr(n, "instance_id", "") or "") == instance]
        if not matches:
            matches = [n for n in entities
                       if (not target or n.name == target)
                       and eid and eid in linked_event_ids({"interact": (getattr(n, "interact_spec", None)
                                                      or getattr(n, "interact_instance", None))})]
        zones = flow.world_data.get(map_id, {}).get("event_zones") or []
        hit = next((i for i, z in enumerate(zones) if eid and isinstance(z, dict) and z.get("event_id") == eid), None)
        if matches and (instance or target or hit is None):
            selected_node = min(matches, key=lambda n: (n.pos[0] - cam_x)**2 + (n.pos[1] - cam_y)**2)
            selected_nodes.append(selected_node)
            map_tool = "OBJECTS"
            cam_x, cam_y = selected_node.pos[:2]
            if zoom_level < 1:
                zoom_idx = zoom_steps.index(1.0)
                zoom_level = zoom_steps[zoom_idx]
            _nav_feedback(f"선택됨: {selected_node.name} · Studio에서 연결한 NPC/오브젝트")
        elif hit is not None:
            map_tool = "ZONES"
            selected_zone_idx = hit
            rect = zones[hit].get("rect") or []
            if len(rect) >= 4:
                cam_x, cam_y = rect[0] + rect[2] / 2, rect[1] + rect[3] / 2
            _nav_feedback(f"선택됨: 이벤트 박스 · {eid}")
        elif eid:
            cat, _, _ = _editor_resolve_event_ref(all_events, "", eid)
            if cat:
                _open_interact_event_in_editor(eid)
            else:
                _nav_feedback(f"연결을 찾지 못했습니다: {eid} · 다른 창에서 먼저 저장하세요.")
        return True

    if open_event or open_instance or open_target:
        _show_editor_location({"map": open_map, "event": open_event,
                               "instance": open_instance, "target": open_target, "cam": open_cam})
    inbox = start_inbox(shared_root, "editor")
    pending_navigation = None
    nav_checked_at = -1000
    last_map_export_ts = 0

    def trigger_map_png_export():
        """F7 / Ctrl+Shift+E / 상단 PNG 버튼 — 현재 로드 맵을 exports/ 에 저장."""
        nonlocal last_map_export_ts, last_export_msg, last_export_msg_t
        now = pygame.time.get_ticks()
        if now - last_map_export_ts < 220:
            return
        last_map_export_ts = now
        ts0 = now
        bg_export = bg
        try:
            m = flow.world_data.get(map_id, {}) or {}
            img_name = m.get("bg_img")
            if img_name:
                bp = os.path.join("assets", "images", "bg", str(img_name))
                if os.path.isfile(bp):
                    bg_export = pygame.image.load(bp).convert()
        except Exception as ex:
            print(f">>> [EXPORT] bg reload warn: {ex}")
        out = _export_map_png(map_id, bg_export, objs, npcs, export_dir="exports")
        if out:
            print(f">>> [EXPORT] map png saved: {out}")
            _append_export_log(f"[{ts0}] EXPORT OK: {out}")
            last_export_msg = f"EXPORT OK: {out}"
        else:
            print(">>> [EXPORT] failed — exports/export_log.txt 확인")
            _append_export_log(f"[{ts0}] EXPORT FAIL map={map_id}")
            last_export_msg = "EXPORT FAIL (콘솔·export_log 확인)"
        last_export_msg_t = ts0

    def _open_studio_from_editor(event_hint=""):
        """현재 선택을 전달하고 실행 중인 Studio 창을 우선 재사용한다."""
        eid = str(event_hint or (current_event_id if edit_mode == "EVENT" else "") or "")
        if not eid and selected_zone_idx is not None and map_tool == "ZONES":
            zones = flow.world_data.get(map_id, {}).get("event_zones") or []
            if 0 <= selected_zone_idx < len(zones):
                eid = str(zones[selected_zone_idx].get("event_id") or "")
        if not eid and selected_node is not None:
            spec = (getattr(selected_node, "interact_spec", None)
                    or getattr(selected_node, "interact_instance", None) or {})
            bindings = [b for b in spec.get("bindings", []) if isinstance(b, dict) and b.get("event_id")]
            if bindings:
                def priority(b):
                    try:
                        return int(b.get("priority", 100)), str(b["event_id"])
                    except (ValueError, TypeError):
                        return 100, str(b["event_id"])
                eid = str(min(bindings, key=priority)["event_id"])
            else:
                ids = linked_event_ids({"interact": spec})
                eid = ids[0] if ids else ""
        try:
            if not relay(shared_root, "studio", event=eid, map=map_id):
                args = ["--map", map_id] + (["--select", eid] if eid else [])
                if launch_pc_tool is not None:
                    launch_pc_tool("studio.py", args)
            _nav_feedback("Studio 열기" + (f" · {eid}" if eid else ""))
        except Exception as e:
            _nav_feedback(f"Studio 열지 못함: {e}")

    running = True
    baseball_bb_ui = {}
    racing_rc_ui = {}
    font_ui = {}
    dlg_ui = {}

    def _dlg_save_events():
        flow.save_events(all_events)
    while running:
        if inbox:
            incoming = inbox.poll()
            if incoming is not None:
                pending_navigation = incoming
                try:
                    from pygame._sdl2.video import Window
                    Window.from_display_module().focus()
                except (AttributeError, pygame.error, ImportError):
                    pass
        if pending_navigation is not None and pygame.time.get_ticks() - nav_checked_at >= 400 and not (
            is_dragging or is_zone_dragging or is_bgzone_dragging or is_presence_dragging
            or any_char_modal_open() or show_step_config or show_event_config
            or show_zone_config or show_bgzone_config or is_editing_event
            or edit_mode in ("BASEBALL", "RACING") or pygame.key.get_pressed()[pygame.K_LCTRL]
        ):
            nav_checked_at = pygame.time.get_ticks()
            try:
                if _show_editor_location(pending_navigation):
                    pending_navigation = None
            except (OSError, ValueError) as exc:
                _nav_feedback(f"위치를 열지 못했습니다: {exc}")
                pending_navigation = None
        mx, my = pygame.mouse.get_pos()
        right_panel_w = 0 if edit_mode == "FLOW" else right_sidebar_w
        map_area_w = SCREEN_W - sidebar_w - right_panel_w
        sidebar_list_tooltip = None
        export_map_btn = pygame.Rect(int(sidebar_w + map_area_w - 80), 10, 72, 38)
        font_settings_btn = pygame.Rect(export_map_btn.x - 84, 10, 76, 38)
        dialog_mgr_btn = pygame.Rect(font_settings_btn.x - 98, 10, 90, 38)
        merge_obj_btn = pygame.Rect(dialog_mgr_btn.x - 84, 10, 76, 38)
        studio_btn = pygame.Rect(merge_obj_btn.x - 84, 10, 76, 38)
        map_tab_bar_ui = _editor_map_tab_bar_layout(
            sidebar_w, studio_btn.x, len(map_list), map_tab_scroll_x
        )
        map_tab_scroll_x = int(map_tab_bar_ui.get("scroll_x") or 0)
        pygame.event.pump()
        _editor_sync_text_input(
            _editor_wants_text_input(
                show_event_config=show_event_config,
                active_field=active_field,
                show_zone_config=show_zone_config,
                active_zone_field=active_zone_field,
                show_bgzone_config=show_bgzone_config,
                active_bgzone_field=active_bgzone_field,
                show_step_config=show_step_config,
                active_step_field=active_step_field,
                obj_height_active=obj_height_active,
                obj_sprite_tilt_active=obj_sprite_tilt_active,
                obj_layer_active=obj_layer_active,
                obj_zoom_active=obj_zoom_active,
                baseball_settings_active=bool(
                    edit_mode == "BASEBALL"
                    and baseball_ed.get("show_settings")
                    and baseball_ed.get("_edit_field")
                ),
                baseball_zone_field_active=bool(
                    edit_mode == "BASEBALL"
                    and baseball_ed.get("show_zone_modal")
                    and baseball_ed.get("_edit_zone_field")
                ),
                racing_settings_active=bool(
                    edit_mode == "RACING"
                    and racing_ed.get("show_settings")
                    and racing_ed.get("_edit_field")
                ),
                font_settings_active=bool(
                    font_ed_state.get("show") and font_ed_state.get("_edit_field")
                ),
                dialog_mgr_active=bool(
                    dlg_ed_state.get("show") and dlg_ed_state.get("edit")
                ),
                obj_merge_active=bool(
                    show_obj_merge_modal
                    and obj_merge_active_field in ("name", "category", "type", "layer")
                ),
                obj_add_active=bool(
                    show_add_resource_modal
                    and add_res_active_field in ("id", "title")
                ),
            )
        )
        # 정수 배율(2x 등)에 가까우면 스냅: 배경·오브젝트 int(w*z)가 동일 배율이 되도록 (런타임 Camera와 동일)
        zoom_level = snap_render_zoom(float(zoom_level))
        map_view_h = _editor_map_view_h(SCREEN_H, TOP_BAR_H)
        sidebar_list_bottom = _editor_sidebar_list_bottom(SCREEN_H)
        left_list_tops = _editor_left_list_tops(TOP_BAR_H)

        # [수정] 버튼 좌표를 루프 상단에서 미리 정의 (판정과 그리기 모두 사용)
        panel_rect = pygame.Rect(SCREEN_W//2 - 280, SCREEN_H//2 - 300, 560, 600)
        save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
        canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)











        # --- 헬퍼 함수: 실제 맵 좌표를 화면상의 줌 좌표로 변환 ---
        def get_zoomed_pos(rx, ry):
            # cam_x, cam_y가 화면의 '작업 영역' 정중앙에 오도록 계산
            zx = (rx - cam_x) * zoom_level + (map_area_w / 2)
            zy = (ry - cam_y) * zoom_level + (map_view_h / 2)
            return zx, zy

        # 맵 서피스 중심 오프셋(배경 정수 원점 계산에 사용). get_real_pos는 매 호출 시 현재 zoom_level로 bg를 다시 구함(휠 줌 동일 프레임 안전).
        _map_ox = float(map_area_w) / 2.0
        _map_oy = float(map_view_h) / 2.0

        # --- 헬퍼 함수: 화면 좌표(마우스) → 월드 (배경 scaled_w/h 와 동일 비율 역변환, 픽셀 일치) ---
        def get_real_pos(mx, my):
            bx, by = bg_anchor(float(cam_x), float(cam_y), float(zoom_level), _map_ox, _map_oy)
            mx_local = float(mx - sidebar_w)
            my_local = float(my - TOP_BAR_H)
            zl = float(zoom_level)
            sw = max(1, int(bg_w * zl))
            sh = max(1, int(bg_h * zl))
            return map_surface_to_world_xy(mx_local, my_local, bx, by, bg_w, bg_h, sw, sh)
        

        # 실제 맵 좌표 계산 (줌 반영)
        wx, wy = get_real_pos(mx, my)        











        # [수정] 쉬프트 키를 누르고 있으면 자석(Grid Snap) 해제
        keys = pygame.key.get_pressed()
        is_shift_pressed = keys[pygame.K_LSHIFT] or keys[pygame.K_RSHIFT]
        is_alt_pressed = keys[pygame.K_LALT] or keys[pygame.K_RALT]

        # [F7] 맵 PNG 내보내기(복원): KEYDOWN이 안 들어오는 환경 대비 폴링(에지 감지). SDL2는 KSCAN_F7 권장.
        export_hot_down = _editor_export_hotkey_down(keys)
        if export_hot_down and not prev_export_hotkey_down:
            trigger_map_png_export()
        prev_export_hotkey_down = export_hot_down

        if is_shift_pressed:
            swx, swy = wx, wy
        else:
            # 격자 선은 월드 0, GRID_SIZE, 2*GRID_SIZE... 에 그려짐. 스냅도 같은 격점에 맞춤
            # (이전: X는 셀 중앙 +8, Y는 +16 등으로 선과 어긋나 0.5px처럼 보이는 불일치 발생)
            swx = float((int(wx) // GRID_SIZE) * GRID_SIZE)
            swy = float((int(wy) // GRID_SIZE) * GRID_SIZE)














        for event in pygame.event.get():

            if event.type == pygame.QUIT:
                editor_ui_state[EDITOR_UI_COLLAPSE_MAP_LEFT] = sorted(left_placed_collapsed)
                editor_ui_state[EDITOR_UI_COLLAPSE_FLOW_LEFT] = sorted(flow_placed_collapsed)
                editor_ui_state[EDITOR_UI_COLLAPSE_MAP_RIGHT] = sorted(right_asset_collapsed)
                _save_editor_ui_state(editor_ui_state)
                running = False

            help_rect = pygame.Rect(10, SCREEN_H - EDITOR_STATUS_BAR_H + 4, 116, 26)
            is_help_click = (event.type == pygame.MOUSEBUTTONDOWN and event.button == 1
                             and help_rect.collidepoint(event.pos))
            is_help_key = (event.type == pygame.KEYDOWN and event.key == pygame.K_F1)
            if is_help_click or is_help_key:
                show_workflow_help = not show_workflow_help
                continue
            if show_workflow_help and event.type in (pygame.KEYDOWN, pygame.KEYUP, pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEWHEEL, pygame.TEXTINPUT):
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    show_workflow_help = False
                continue

            # [F7] 맵 PNG 내보내기: KEYDOWN 경로(폴링이 안 되는 환경 대비)
            if _editor_event_triggers_map_export(event):
                debug_last_key = "EXPORT"
                debug_last_key_t = pygame.time.get_ticks()
                trigger_map_png_export()
                continue
            elif event.type == pygame.KEYDOWN:
                # 다른 키도 들어오는지 화면에서 확인
                try:
                    debug_last_key = pygame.key.name(event.key)
                except Exception:
                    debug_last_key = str(getattr(event, "key", ""))
                debug_last_key_t = pygame.time.get_ticks()

            if dlg_ed.handle_event(
                dlg_ed_state, event, SCREEN_W, SCREEN_H, mx, my, font, _dlg_save_events
            ):
                continue

            if font_ed.handle_keydown(font_ed_state, event):
                continue
            if bb_ed.handle_keydown(baseball_ed, event, flow, map_id):
                continue
            if rc_ed.handle_keydown(racing_ed, event, flow, map_id):
                continue

            if event.type == pygame.TEXTINPUT:
                if font_ed.handle_textinput(font_ed_state, event.text):
                    continue
                if edit_mode == "BASEBALL" and bb_ed.handle_textinput(
                    baseball_ed, event.text, flow, map_id
                ):
                    continue
                if edit_mode == "RACING" and rc_ed.handle_textinput(racing_ed, event.text):
                    continue

            if font_ed_state.get("show"):
                if font_ed.handle_settings_modal_event(
                    font_ed_state, event, SCREEN_W, SCREEN_H, mx, my
                ):
                    continue
            if baseball_ed.get("show_settings"):
                if bb_ed.handle_settings_modal_event(
                    baseball_ed, event, SCREEN_W, SCREEN_H, mx, my
                ):
                    continue
            if racing_ed.get("show_settings"):
                if rc_ed.handle_settings_modal_event(
                    racing_ed, event, SCREEN_W, SCREEN_H, mx, my
                ):
                    continue

            if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                if font_ed_state.get("show"):
                    ui = font_ui.get("settings") or font_ed.layout_settings_modal_ui(
                        font_ed_state, SCREEN_W, SCREEN_H
                    )
                    if ui:
                        font_ui["settings"] = ui
                        font_ed.handle_settings_modal_click(font_ed_state, mx, my, ui)
                    continue
                if baseball_ed.get("show_settings"):
                    ui = baseball_bb_ui.get("settings") or bb_ed.layout_settings_modal_ui(
                        baseball_ed, SCREEN_W, SCREEN_H
                    )
                    if ui:
                        baseball_bb_ui["settings"] = ui
                        bb_ed.handle_settings_modal_click(
                            baseball_ed, mx, my, ui, flow, map_id
                        )
                    continue
                if racing_ed.get("show_settings"):
                    ui = racing_rc_ui.get("settings") or rc_ed.layout_settings_modal_ui(
                        racing_ed, SCREEN_W, SCREEN_H
                    )
                    if ui:
                        racing_rc_ui["settings"] = ui
                        rc_ed.handle_settings_modal_click(
                            racing_ed, mx, my, ui, flow, map_id
                        )
                    continue
                if baseball_ed.get("show_zone_modal"):
                    ui = baseball_bb_ui.get("zone") or bb_ed.layout_zone_modal_ui(
                        baseball_ed, SCREEN_W, SCREEN_H
                    )
                    if ui:
                        baseball_bb_ui["zone"] = ui
                        bb_ed.handle_zone_modal_click(
                            baseball_ed, mx, my, ui, objs
                        )
                    continue

            # --- MAP: event zone 영역 드래그 지정 ---
            if is_selecting_zone_rect:
                # 맵 작업 영역에서만 드래그 받음
                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    _zwx, _zwy = get_real_pos(mx, my)
                    _zsx, _zsy = editor_snap_pick_world_xy(_zwx, _zwy, GRID_SIZE, is_shift_pressed)
                    zone_drag_start = (_zsx, _zsy)
                    zone_drag_end = zone_drag_start
                elif event.type == pygame.MOUSEMOTION and zone_drag_start:
                    _zwx, _zwy = get_real_pos(mx, my)
                    _zsx, _zsy = editor_snap_pick_world_xy(_zwx, _zwy, GRID_SIZE, is_shift_pressed)
                    zone_drag_end = (_zsx, _zsy)
                elif event.type == pygame.MOUSEBUTTONUP and event.button == 1 and zone_drag_start and zone_drag_end:
                    x1, y1 = zone_drag_start
                    x2, y2 = zone_drag_end
                    zx = int(min(x1, x2))
                    zy = int(min(y1, y2))
                    zw = int(abs(x2 - x1))
                    zh = int(abs(y2 - y1))
                    zone_fields["rect"] = [zx, zy, zw, zh]
                    is_selecting_zone_rect = False
                    zone_drag_start = None
                    zone_drag_end = None
                    if reopen_zone_config_after_area:
                        show_zone_config = True
                        reopen_zone_config_after_area = False
                # 영역 지정 모드에서는 다른 입력 처리 방지
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION):
                    continue

            # --- MAP: bg zone 영역 드래그 지정 ---
            if is_selecting_bgzone_rect:
                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    _bwx, _bwy = get_real_pos(mx, my)
                    _bsx, _bsy = editor_snap_pick_world_xy(_bwx, _bwy, GRID_SIZE, is_shift_pressed)
                    bgzone_drag_start = (_bsx, _bsy)
                    bgzone_drag_end = bgzone_drag_start
                elif event.type == pygame.MOUSEMOTION and bgzone_drag_start:
                    _bwx, _bwy = get_real_pos(mx, my)
                    _bsx, _bsy = editor_snap_pick_world_xy(_bwx, _bwy, GRID_SIZE, is_shift_pressed)
                    bgzone_drag_end = (_bsx, _bsy)
                elif event.type == pygame.MOUSEBUTTONUP and event.button == 1 and bgzone_drag_start and bgzone_drag_end:
                    x1, y1 = bgzone_drag_start
                    x2, y2 = bgzone_drag_end
                    zx = int(min(x1, x2))
                    zy = int(min(y1, y2))
                    zw = int(abs(x2 - x1))
                    zh = int(abs(y2 - y1))
                    bgzone_fields["rect"] = [zx, zy, zw, zh]
                    is_selecting_bgzone_rect = False
                    bgzone_drag_start = None
                    bgzone_drag_end = None
                    if reopen_bgzone_config_after_area:
                        show_bgzone_config = True
                        reopen_bgzone_config_after_area = False
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION):
                    continue

            # --- MAP: presence zone 영역 드래그 지정 ---
            if is_selecting_presence_rect:
                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    _pwx, _pwy = get_real_pos(mx, my)
                    _psx, _psy = editor_snap_pick_world_xy(_pwx, _pwy, GRID_SIZE, is_shift_pressed)
                    presence_drag_start = (_psx, _psy)
                    presence_drag_end = presence_drag_start
                elif event.type == pygame.MOUSEMOTION and presence_drag_start:
                    _pwx, _pwy = get_real_pos(mx, my)
                    _psx, _psy = editor_snap_pick_world_xy(_pwx, _pwy, GRID_SIZE, is_shift_pressed)
                    presence_drag_end = (_psx, _psy)
                elif event.type == pygame.MOUSEBUTTONUP and event.button == 1 and presence_drag_start and presence_drag_end:
                    x1, y1 = presence_drag_start
                    x2, y2 = presence_drag_end
                    zx = int(min(x1, x2))
                    zy = int(min(y1, y2))
                    zw = int(abs(x2 - x1))
                    zh = int(abs(y2 - y1))
                    presence_zone_modal.set_rect([zx, zy, zw, zh])
                    is_selecting_presence_rect = False
                    presence_drag_start = None
                    presence_drag_end = None
                    if reopen_presence_config_after_area:
                        presence_zone_modal.show = True
                        reopen_presence_config_after_area = False
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION):
                    continue

            # --- EVENT: step pos 찍기 모드 (작업창 클릭으로 좌표 설정) ---
            if is_picking_step_target:
                # ESC로 픽 모드 취소하고 편집창 복귀
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    is_picking_step_target = False
                    if reopen_step_config_after_target_pick:
                        show_step_config = True
                        reopen_step_config_after_target_pick = False
                    continue

                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    hit = _editor_pick_top_node(objs, npcs, wx, wy, view_hidden_fn=_view_hidden_fn)
                    if hit is not None:
                        fk_tp = str(picking_step_target_field_key or "target")
                        step_fields[fk_tp] = str(getattr(hit, "name", "") or "")
                    is_picking_step_target = False
                    if reopen_step_config_after_target_pick:
                        show_step_config = True
                        reopen_step_config_after_target_pick = False
                    continue
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION) and in_map_area:
                    continue

            if is_picking_zone_target:
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    is_picking_zone_target = False
                    if reopen_zone_config_after_target_pick:
                        show_zone_config = True
                        reopen_zone_config_after_target_pick = False
                    continue

                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    hit = _editor_pick_top_node(objs, npcs, wx, wy, view_hidden_fn=_view_hidden_fn)
                    if hit is not None:
                        zone_fields["target"] = str(getattr(hit, "name", "") or "")
                    is_picking_zone_target = False
                    if reopen_zone_config_after_target_pick:
                        show_zone_config = True
                        reopen_zone_config_after_target_pick = False
                    continue
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION) and in_map_area:
                    continue

            if is_picking_step_waypoints:
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    is_picking_step_waypoints = False
                    if reopen_step_config_after_pick:
                        show_step_config = True
                        reopen_step_config_after_pick = False
                    continue

                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    _apx, _apy = editor_snap_pick_world_xy(wx, wy, GRID_SIZE, is_shift_pressed)
                    seg = f"{_apx},{_apy}"
                    cur = (step_fields.get("waypoints") or "").strip()
                    step_fields["waypoints"] = (cur + ";" + seg) if cur else seg
                    continue
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION) and in_map_area:
                    continue

            if is_picking_step_pos:
                # ESC로 픽 모드 취소하고 편집창 복귀
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    is_picking_step_pos = False
                    if reopen_step_config_after_pick:
                        show_step_config = True
                        reopen_step_config_after_pick = False
                    continue

                in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1 and in_map_area:
                    # 현재 마우스가 가리키는 월드 좌표를 step_fields에 반영 (격자 스냅, Shift=미세)
                    kx, ky = picking_step_xy_keys if picking_step_xy_keys else ("pos_x", "pos_y")
                    _px, _py = editor_snap_pick_world_xy(wx, wy, GRID_SIZE, is_shift_pressed)
                    step_fields[str(kx)] = str(_px)
                    step_fields[str(ky)] = str(_py)
                    is_picking_step_pos = False
                    if reopen_step_config_after_pick:
                        show_step_config = True
                        reopen_step_config_after_pick = False
                    continue
                # 픽 모드에서는 '작업창 영역' 안의 마우스 입력만 막고,
                # 상단 맵 바/좌우 사이드바 클릭(맵 전환 등)은 허용
                if event.type in (pygame.MOUSEBUTTONDOWN, pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION) and in_map_area:
                    continue

            if show_obj_merge_modal:
                mw, mh = 520, 282
                mr = pygame.Rect(SCREEN_W // 2 - mw // 2, SCREEN_H // 2 - mh // 2, mw, mh)
                save_btn = pygame.Rect(mr.centerx - 112, mr.bottom - 50, 104, 34)
                cancel_btn = pygame.Rect(mr.centerx + 8, mr.bottom - 50, 104, 34)
                field_rects = {
                    "name": pygame.Rect(mr.x + 166, mr.y + 62, 300, 28),
                    "category": pygame.Rect(mr.x + 166, mr.y + 98, 300, 28),
                    "type": pygame.Rect(mr.x + 166, mr.y + 134, 300, 28),
                    "layer": pygame.Rect(mr.x + 166, mr.y + 170, 120, 28),
                    "replace": pygame.Rect(mr.x + 166, mr.y + 206, 22, 22),
                }
                if event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        show_obj_merge_modal = False
                        continue
                    if event.key == pygame.K_RETURN:
                        res, err = _merge_selected_objects_to_png(
                            selected_nodes,
                            name=obj_merge_fields.get("name"),
                            category=obj_merge_fields.get("category"),
                            obj_type=obj_merge_fields.get("type"),
                            layer=obj_merge_fields.get("layer"),
                            replace=str(obj_merge_fields.get("replace") or "").lower() in ("1", "true", "yes", "on"),
                            objs=objs,
                        )
                        if err:
                            obj_merge_msg = err
                        else:
                            _rebuild_asset_categories()
                            _flow_refresh_entity_list()
                            selected_asset = (res or {}).get("name")
                            if (res or {}).get("node") is not None:
                                selected_nodes = [res["node"]]
                                selected_node = res["node"]
                                flow.save_editor_data(map_id, objs, npcs)
                            last_export_msg = f"MERGE OK: {selected_asset}"
                            last_export_msg_t = pygame.time.get_ticks()
                            show_obj_merge_modal = False
                        continue
                    if obj_merge_active_field in ("name", "category", "type", "layer"):
                        if _te_key_store(obj_merge_fields, obj_merge_active_field, event):
                            pass
                        else:
                            ch = getattr(event, "unicode", "")
                            if ch and ch.isprintable() and not (pygame.key.get_mods() & pygame.KMOD_CTRL):
                                obj_merge_fields[obj_merge_active_field] = text_edit.insert(
                                    str(obj_merge_fields.get(obj_merge_active_field) or ""), ch
                                )
                        continue
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                    if save_btn.collidepoint(event.pos):
                        res, err = _merge_selected_objects_to_png(
                            selected_nodes,
                            name=obj_merge_fields.get("name"),
                            category=obj_merge_fields.get("category"),
                            obj_type=obj_merge_fields.get("type"),
                            layer=obj_merge_fields.get("layer"),
                            replace=str(obj_merge_fields.get("replace") or "").lower() in ("1", "true", "yes", "on"),
                            objs=objs,
                        )
                        if err:
                            obj_merge_msg = err
                        else:
                            _rebuild_asset_categories()
                            _flow_refresh_entity_list()
                            selected_asset = (res or {}).get("name")
                            if (res or {}).get("node") is not None:
                                selected_nodes = [res["node"]]
                                selected_node = res["node"]
                                flow.save_editor_data(map_id, objs, npcs)
                            last_export_msg = f"MERGE OK: {selected_asset}"
                            last_export_msg_t = pygame.time.get_ticks()
                            show_obj_merge_modal = False
                        continue
                    if cancel_btn.collidepoint(event.pos) or not mr.collidepoint(event.pos):
                        show_obj_merge_modal = False
                        continue
                    hit_field = None
                    for k, r in field_rects.items():
                        if r.collidepoint(event.pos):
                            hit_field = k
                            break
                    if hit_field == "replace":
                        obj_merge_fields["replace"] = (
                            "false"
                            if str(obj_merge_fields.get("replace") or "").lower() in ("1", "true", "yes", "on")
                            else "true"
                        )
                    elif hit_field:
                        obj_merge_active_field = hit_field
                        text_edit.focus(str(obj_merge_fields.get(hit_field, "") or ""))
                    continue
                if event.type in (pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION, pygame.MOUSEWHEEL):
                    continue

            if show_add_resource_modal:
                kind = str(add_res_fields.get("kind") or "obj")
                ui = _editor_add_resource_layout(SCREEN_W, SCREEN_H, kind)
                if event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        show_add_resource_modal = False
                        continue
                    if event.key == pygame.K_RETURN:
                        _submit_add_resource()
                        continue
                    if add_res_active_field in ("id", "title"):
                        if _te_key_store(add_res_fields, add_res_active_field, event):
                            pass
                        else:
                            ch = getattr(event, "unicode", "")
                            if ch and ch.isprintable() and not (pygame.key.get_mods() & pygame.KMOD_CTRL):
                                add_res_fields[add_res_active_field] = text_edit.insert(
                                    str(add_res_fields.get(add_res_active_field) or ""), ch
                                )
                        continue
                    continue
                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                    pos = event.pos
                    if ui["save"].collidepoint(pos):
                        _submit_add_resource()
                        continue
                    if ui["cancel"].collidepoint(pos) or not ui["mr"].collidepoint(pos):
                        show_add_resource_modal = False
                        continue
                    if ui["kind_obj"].collidepoint(pos):
                        add_res_fields["kind"] = "obj"
                        add_res_active_field = "id"
                        text_edit.focus(str(add_res_fields.get("id") or ""))
                        continue
                    if ui["kind_npc"].collidepoint(pos):
                        add_res_fields["kind"] = "npc"
                        add_res_active_field = "id"
                        text_edit.focus(str(add_res_fields.get("id") or ""))
                        continue
                    if ui["file_btn"].collidepoint(pos):
                        _pick_add_resource_path(folders=False)
                        continue
                    if ui["folder_btn"].collidepoint(pos):
                        _pick_add_resource_path(folders=True)
                        continue
                    if ui.get("src") is not None and ui["src"].collidepoint(pos):
                        _pick_add_resource_path(folders=False)
                        continue
                    if ui.get("replace") is not None and ui["replace"].collidepoint(pos):
                        on = str(add_res_fields.get("replace") or "").lower() in (
                            "1", "true", "yes", "on",
                        )
                        add_res_fields["replace"] = "false" if on else "true"
                        continue
                    if ui.get("collision") is not None and ui["collision"].collidepoint(pos):
                        on = str(add_res_fields.get("collision") or "").lower() in (
                            "1", "true", "yes", "on",
                        )
                        add_res_fields["collision"] = "false" if on else "true"
                        continue
                    if ui.get("holdable") is not None and ui["holdable"].collidepoint(pos):
                        on = str(add_res_fields.get("holdable") or "").lower() in (
                            "1", "true", "yes", "on",
                        )
                        add_res_fields["holdable"] = "false" if on else "true"
                        continue
                    if ui.get("category") is not None and ui["category"].collidepoint(pos):
                        if kind == "npc":
                            add_res_fields["char_type"] = _editor_cycle_choice(
                                add_res_fields.get("char_type"), CHAR_ADD_TYPES
                            )
                        else:
                            add_res_fields["category"] = _editor_cycle_choice(
                                add_res_fields.get("category"), OBJECT_ADD_CATEGORIES
                            )
                        continue
                    if ui.get("behavior") is not None and ui["behavior"].collidepoint(pos):
                        add_res_fields["behavior"] = _editor_cycle_choice(
                            add_res_fields.get("behavior"), CHAR_ADD_BEHAVIORS
                        )
                        continue
                    if ui.get("id") is not None and ui["id"].collidepoint(pos):
                        add_res_active_field = "id"
                        text_edit.focus(str(add_res_fields.get("id") or ""))
                        continue
                    if ui.get("title") is not None and ui["title"].collidepoint(pos):
                        add_res_active_field = "title"
                        text_edit.focus(str(add_res_fields.get("title") or ""))
                        continue
                    add_res_active_field = None
                    continue
                if event.type in (pygame.MOUSEBUTTONUP, pygame.MOUSEMOTION, pygame.MOUSEWHEEL):
                    continue

            if show_catalog_delete_confirm:
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    show_catalog_delete_confirm = False
                    catalog_delete_target = None
                    continue
                if event.type == pygame.MOUSEBUTTONDOWN:
                    ex, ey = event.pos
                    cw, ch = 460, 188
                    confirm_rect = pygame.Rect(
                        SCREEN_W // 2 - cw // 2, SCREEN_H // 2 - ch // 2, cw, ch
                    )
                    yes_btn = pygame.Rect(confirm_rect.x + 28, confirm_rect.bottom - 48, 160, 36)
                    no_btn = pygame.Rect(confirm_rect.right - 188, confirm_rect.bottom - 48, 160, 36)
                    if yes_btn.collidepoint(ex, ey):
                        _submit_catalog_delete()
                    elif no_btn.collidepoint(ex, ey) or not confirm_rect.collidepoint(ex, ey):
                        show_catalog_delete_confirm = False
                        catalog_delete_target = None
                    continue
                continue

            if show_multi_delete_confirm:
                if event.type == pygame.KEYDOWN and event.key == pygame.K_ESCAPE:
                    show_multi_delete_confirm = False
                    continue
                if event.type == pygame.MOUSEBUTTONDOWN:
                    ex, ey = event.pos
                    cw, ch = 440, 168
                    confirm_rect = pygame.Rect(SCREEN_W // 2 - cw // 2, SCREEN_H // 2 - ch // 2, cw, ch)
                    yes_btn = pygame.Rect(confirm_rect.x + 28, confirm_rect.bottom - 48, 160, 36)
                    no_btn = pygame.Rect(confirm_rect.right - 188, confirm_rect.bottom - 48, 160, 36)
                    if yes_btn.collidepoint(ex, ey):
                        removed = list(selected_nodes)
                        for n in removed:
                            if n in objs:
                                objs.remove(n)
                            elif n in npcs:
                                npcs.remove(n)
                        if edit_mode == "BASEBALL":
                            zn = baseball_ed.get("zone_edit_node")
                            if zn in removed:
                                baseball_ed["zone_edit_node"] = None
                        obj_sprite_tilt_active = False
                        obj_height_active = False
                        obj_zoom_active = False
                        obj_layer_active = False
                        selected_nodes.clear()
                        selected_node = None
                        show_multi_delete_confirm = False
                    elif no_btn.collidepoint(ex, ey) or not confirm_rect.collidepoint(ex, ey):
                        show_multi_delete_confirm = False
                    continue
                continue

            if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                _tilt_r = None
                _height_r = None
                _zoom_r = None
                _ysort_r = None
                _layer_r = None
                _type_btn = None
                _inst_btn = None
                if edit_mode == "MAP" and map_tool == "OBJECTS" and len(selected_nodes) == 1:
                    _ins = _editor_map_obj_inspector_layout(SCREEN_W, SCREEN_H, sidebar_w)
                    _height_r = _ins["height_rect"]
                    _zoom_r = _ins.get("zoom_rect")
                    _tilt_r = _ins["tilt_rect"]
                    _ysort_r = _ins.get("ysort_rect")
                    _layer_r = _ins.get("layer_rect")
                    _wall_sl = _ins.get("wall_slider_rect")
                    _wall_3d = _ins.get("wall_3d_rect")
                    _type_btn = _ins.get("type_btn_rect")
                    _inst_btn = _ins.get("inst_btn_rect")
                else:
                    _wall_sl = None
                    _wall_3d = None
                if _wall_3d and _wall_3d.collidepoint(event.pos) and selected_nodes:
                    n0w = selected_nodes[0]
                    if isinstance(n0w, FieldItem):
                        n0w.wall_3d = not field_wall_3d_flag(getattr(n0w, "wall_3d", False))
                        obj_wall_angle_dragging = False
                        obj_sprite_tilt_active = False
                        obj_height_active = False
                        obj_zoom_active = False
                        obj_layer_active = False
                        continue
                if _wall_sl and _wall_sl.collidepoint(event.pos) and selected_nodes:
                    n0w = selected_nodes[0]
                    if isinstance(n0w, FieldItem):
                        obj_wall_angle_dragging = True
                        n0w.wall_angle = _editor_wall_angle_from_slider_x(_wall_sl, event.pos[0])
                        obj_sprite_tilt_active = False
                        obj_height_active = False
                        obj_zoom_active = False
                        obj_layer_active = False
                        continue
                # 타입/인스턴스 버튼을 ysort·layer 보다 먼저 처리 (히트박스 겹침 방지)
                if edit_mode == "MAP" and map_tool == "OBJECTS" and len(selected_nodes) == 1:
                    n0sel = selected_nodes[0]
                    if _type_btn and _type_btn.collidepoint(event.pos):
                        if n0sel in npcs:
                            char_def_modal.open(n0sel.name)
                            continue
                        if n0sel in objs:
                            obj_def_modal.open(n0sel.name)
                            continue
                    if _inst_btn and _inst_btn.collidepoint(event.pos):
                        if n0sel in npcs:
                            char_inst_modal.open(n0sel)
                            continue
                        if n0sel in objs:
                            obj_inst_modal.open(n0sel)
                            continue
                if _height_r and _height_r.collidepoint(event.pos):
                    obj_height_active = True
                    obj_sprite_tilt_active = False
                    obj_zoom_active = False
                    obj_layer_active = False
                    obj_wall_angle_dragging = False
                    obj_height_buf = str(int(round(float(getattr(selected_nodes[0], "height", 0) or 0))))
                    text_edit.focus(obj_height_buf)
                    continue
                if _zoom_r and _zoom_r.collidepoint(event.pos):
                    obj_zoom_active = True
                    obj_height_active = False
                    obj_sprite_tilt_active = False
                    obj_layer_active = False
                    obj_wall_angle_dragging = False
                    try:
                        z0 = float(getattr(selected_nodes[0], "entity_def_zoom", 1.0) or 1.0)
                    except Exception:
                        z0 = 1.0
                    obj_zoom_buf = str(round(z0, 4))
                    text_edit.focus(obj_zoom_buf)
                    continue
                if _tilt_r and _tilt_r.collidepoint(event.pos):
                    obj_sprite_tilt_active = True
                    obj_height_active = False
                    obj_zoom_active = False
                    obj_layer_active = False
                    obj_wall_angle_dragging = False
                    obj_sprite_tilt_buf = str(getattr(selected_nodes[0], "sprite_tilt", 1.0))
                    text_edit.focus(obj_sprite_tilt_buf)
                    continue
                if _ysort_r and _ysort_r.collidepoint(event.pos):
                    # y-sorting 기준 토글: ground <-> visual
                    if selected_nodes:
                        o = selected_nodes[0]
                        cur = str(getattr(o, "ysort_mode", "ground") or "ground").strip().lower()
                        nxt = "visual" if cur != "visual" else "ground"
                        setattr(o, "ysort_mode", nxt)
                    obj_sprite_tilt_active = False
                    obj_height_active = False
                    obj_zoom_active = False
                    obj_layer_active = False
                    obj_wall_angle_dragging = False
                    continue
                if _layer_r and _layer_r.collidepoint(event.pos):
                    obj_layer_active = True
                    obj_sprite_tilt_active = False
                    obj_height_active = False
                    obj_zoom_active = False
                    obj_wall_angle_dragging = False
                    obj_layer_buf = str(int(getattr(selected_nodes[0], "layer", 0) or 0))
                    text_edit.focus(obj_layer_buf)
                    continue
                if edit_mode == "EVENT" and event_preview_sel:
                    _ins_ev = _editor_map_obj_inspector_layout(SCREEN_W, SCREEN_H, sidebar_w)
                    btn_type = _ins_ev.get("type_btn_rect") or pygame.Rect(
                        _ins_ev["bar"].right - 210, _ins_ev["bar"].y + 6, 96, 22
                    )
                    btn_inst = _ins_ev.get("inst_btn_rect") or pygame.Rect(
                        _ins_ev["bar"].right - 108, _ins_ev["bar"].y + 6, 96, 22
                    )
                    if btn_type.collidepoint(event.pos):
                        _editor_open_interact_type_modal(event_preview_sel)
                        continue
                    ent_on_map, ent_kind = _editor_find_map_entity_by_name(
                        event_preview_sel, objs, npcs
                    )
                    if ent_on_map and btn_inst.collidepoint(event.pos):
                        if ent_kind == "npc":
                            char_inst_modal.open(ent_on_map)
                        else:
                            obj_inst_modal.open(ent_on_map)
                        continue
                if obj_sprite_tilt_active or obj_height_active or obj_layer_active or obj_zoom_active:
                    obj_sprite_tilt_active = False
                    obj_height_active = False
                    obj_zoom_active = False
                    obj_layer_active = False

            if event.type == pygame.TEXTINPUT:
                if show_add_resource_modal and add_res_active_field in ("id", "title"):
                    _te_type_store(add_res_fields, add_res_active_field, event.text)
                    continue
                if show_obj_merge_modal and obj_merge_active_field in (
                    "name",
                    "category",
                    "type",
                    "layer",
                ):
                    _te_type_store(obj_merge_fields, obj_merge_active_field, event.text)
                    continue
                if obj_height_active:
                    obj_height_buf = text_edit.insert(obj_height_buf or "", event.text or "")
                    continue
                if obj_zoom_active:
                    obj_zoom_buf = text_edit.insert(obj_zoom_buf or "", event.text or "")
                    continue
                if obj_sprite_tilt_active:
                    obj_sprite_tilt_buf = text_edit.insert(obj_sprite_tilt_buf or "", event.text or "")
                    continue
                if obj_layer_active:
                    obj_layer_buf = text_edit.insert(obj_layer_buf or "", event.text or "")
                    continue
                if show_step_config and active_step_field:
                    _te_type_store(step_fields, active_step_field, event.text)
                    continue
                if show_zone_config and active_zone_field:
                    _te_type_store(zone_fields, active_zone_field, event.text)
                    continue
                if show_bgzone_config and active_bgzone_field:
                    _te_type_store(bgzone_fields, active_bgzone_field, event.text)
                    continue
                if presence_zone_modal.show and presence_zone_modal.active_field:
                    presence_zone_modal.fields[presence_zone_modal.active_field] = (
                        presence_zone_modal.text_edit.insert(
                            presence_zone_modal.fields.get(presence_zone_modal.active_field, "")
                            or "",
                            event.text or "",
                        )
                    )
                    continue
                if map_field_defaults_modal.show and map_field_defaults_modal.active_field:
                    map_field_defaults_modal.fields[map_field_defaults_modal.active_field] = (
                        map_field_defaults_modal.text_edit.insert(
                            map_field_defaults_modal.fields.get(
                                map_field_defaults_modal.active_field, ""
                            )
                            or "",
                            event.text or "",
                        )
                    )
                    continue
                if show_event_config and active_field:
                    _te_type_store(input_fields, active_field, event.text)
                    continue

            if event.type == pygame.KEYDOWN and (obj_sprite_tilt_active or obj_height_active or obj_layer_active or obj_zoom_active):
                if event.key not in (pygame.K_RETURN, pygame.K_KP_ENTER):
                    if obj_height_active:
                        nt, handled = text_edit.keydown(obj_height_buf or "", event)
                        if handled:
                            obj_height_buf = nt
                            continue
                    elif obj_zoom_active:
                        nt, handled = text_edit.keydown(obj_zoom_buf or "", event)
                        if handled:
                            obj_zoom_buf = nt
                            continue
                    elif obj_sprite_tilt_active:
                        nt, handled = text_edit.keydown(obj_sprite_tilt_buf or "", event)
                        if handled:
                            obj_sprite_tilt_buf = nt
                            continue
                    elif obj_layer_active:
                        nt, handled = text_edit.keydown(obj_layer_buf or "", event)
                        if handled:
                            obj_layer_buf = nt
                            continue
                if event.key in (pygame.K_RETURN, pygame.K_KP_ENTER):
                    if obj_height_active:
                        try:
                            hv = float((obj_height_buf or "").strip() or "0")
                        except ValueError:
                            hv = 0.0
                        hv = max(0.0, min(4000.0, hv))
                        if selected_nodes:
                            selected_nodes[0].height = hv
                        obj_height_active = False
                    elif obj_zoom_active:
                        try:
                            zv = float((obj_zoom_buf or "").strip() or "1")
                        except ValueError:
                            zv = 1.0
                        try:
                            from engine import clamp_entity_def_zoom

                            zv = clamp_entity_def_zoom(zv)
                        except Exception:
                            zv = max(0.5, min(2.0, zv))
                        if selected_nodes:
                            selected_nodes[0].entity_def_zoom = zv
                        obj_zoom_active = False
                    elif obj_sprite_tilt_active:
                        try:
                            v = float((obj_sprite_tilt_buf or "").strip() or "1")
                        except ValueError:
                            v = 1.0
                        v = max(0.0, min(1.0, v))
                        if selected_nodes:
                            selected_nodes[0].sprite_tilt = v
                        obj_sprite_tilt_active = False
                    else:
                        try:
                            lv = int(float((obj_layer_buf or "").strip() or "0"))
                        except ValueError:
                            lv = 0
                        lv = max(-999, min(999, lv))
                        if selected_nodes:
                            selected_nodes[0].layer = lv
                        obj_layer_active = False
                    continue

            if show_event_config:
                rows_ev = _event_modal_rows(input_fields.get("cat", "LOCAL"))
                panel_rect, content_h_ev, _bv_ev = _editor_std_modal_rect(SCREEN_W, SCREEN_H, len(rows_ev))
                body_rect_ev, sb_rect_ev, max_ev_scroll, event_modal_scroll = _editor_modal_body_scroll_layout(
                    panel_rect, event_modal_scroll, content_h_ev
                )
                save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
                canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
                row_h_ev = EDITOR_MODAL_ROW_H
                dd_item_h_ev = 22
                label_x_ev = body_rect_ev.x + 4
                field_x_ev = body_rect_ev.x + EDITOR_MODAL_LABEL_W
                field_w_ev = 220
                list_w_ev = 52

                if _editor_is_wheel_event(event):
                    px, py = _editor_pointer_xy(event, mx, my)
                    delta = _editor_any_wheel_delta(event)
                    if event_modal_dd_open and event_modal_dd_rect:
                        total_h = len(event_modal_dd_options) * dd_item_h_ev
                        vis = max(1, event_modal_dd_rect.height)
                        max_dd = max(0, total_h - vis)
                        if max_dd > 0 and _editor_rects_contain_point(
                            px, py, event_modal_dd_rect, body_rect_ev, panel_rect
                        ):
                            event_modal_dd_scroll = max(0, min(max_dd, event_modal_dd_scroll + delta))
                            continue
                    if _editor_rects_contain_point(px, py, body_rect_ev, sb_rect_ev, panel_rect):
                        event_modal_scroll = max(0, min(max_ev_scroll, event_modal_scroll + delta))
                    continue

                if event.type == pygame.MOUSEMOTION and modal_body_drag == "event":
                    ui_sb = _step_overlay_scrollbar_layout(
                        sb_rect_ev, body_rect_ev.height, content_h_ev, event_modal_scroll
                    )
                    sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb)
                    if sp is not None:
                        event_modal_scroll = sp
                    continue

                if event.type == pygame.MOUSEMOTION and modal_dropdown_drag == "event_dd":
                    if event_modal_dd_ui:
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], event_modal_dd_ui)
                        if sp is not None:
                            event_modal_dd_scroll = sp
                    continue

                if event.type == pygame.MOUSEBUTTONUP and event.button == 1:
                    if modal_body_drag == "event":
                        modal_body_drag = None
                    if modal_dropdown_drag == "event_dd":
                        modal_dropdown_drag = None
                    continue

                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                    if event_modal_dd_open and event_modal_dd_rect:
                        dr = event_modal_dd_rect
                        ui_prev = event_modal_dd_ui
                        if dr.collidepoint(event.pos):
                            if ui_prev:
                                dd_hit = _editor_modal_sb_hit(event.pos, ui_prev)
                                if dd_hit == "thumb":
                                    modal_dropdown_drag = "event_dd"
                                    continue
                                if dd_hit == "track":
                                    sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_prev)
                                    if sp is not None:
                                        event_modal_dd_scroll = sp
                                    continue
                            sb_ex = 11 if int((ui_prev or {}).get("max_scroll") or 0) > 0 else 0
                            pick_w = max(1, dr.width - sb_ex)
                            if event.pos[0] < dr.x + pick_w:
                                rel_y = event.pos[1] - dr.y + event_modal_dd_scroll
                                ix = rel_y // dd_item_h_ev
                                if 0 <= ix < len(event_modal_dd_options):
                                    k = event_modal_dd_key
                                    if k:
                                        input_fields[k] = str(event_modal_dd_options[ix])
                                    event_modal_dd_open = False
                                    continue
                            continue
                        event_modal_dd_open = False

                    ui_sb_ev = _step_overlay_scrollbar_layout(
                        sb_rect_ev, body_rect_ev.height, content_h_ev, event_modal_scroll
                    )
                    sb_hit = _editor_modal_sb_hit(event.pos, ui_sb_ev)
                    if sb_hit == "thumb":
                        modal_body_drag = "event"
                        continue
                    if sb_hit == "track":
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb_ev)
                        if sp is not None:
                            event_modal_scroll = sp
                        continue

                    active_field = None

                    for i, row in enumerate(rows_ev):
                        rk = row[1]
                        kind = row[2]
                        if kind == "hint":
                            continue
                        ry = body_rect_ev.y + i * row_h_ev - event_modal_scroll
                        if ry + row_h_ev < body_rect_ev.top or ry > body_rect_ev.bottom:
                            continue
                        if kind in ("dropdown", "maps", "progress_vars"):
                            if kind == "dropdown":
                                opts = row[3]
                            elif kind == "maps":
                                opts = [""] + list(map_list)
                            else:
                                opts = _editor_collect_progress_var_options(
                                    all_events, flow=flow, world_data=getattr(flow, "world_data", None)
                                )
                            list_btn = pygame.Rect(field_x_ev + field_w_ev + 4, ry + 3, list_w_ev, row_h_ev - 6)
                            val_rect = pygame.Rect(field_x_ev, ry + 3, field_w_ev, row_h_ev - 6)
                            if list_btn.collidepoint(event.pos):
                                event_modal_dd_key = rk
                                event_modal_dd_options = list(opts)
                                event_modal_dd_scroll = 0
                                n_opt = len(event_modal_dd_options)
                                dd_h = min(220, max(dd_item_h_ev, n_opt * dd_item_h_ev))
                                event_modal_dd_rect = pygame.Rect(field_x_ev, ry + row_h_ev + 2, field_w_ev + list_w_ev + 4, dd_h)
                                event_modal_dd_open = True
                                continue
                            if val_rect.collidepoint(event.pos):
                                active_field = rk
                                _te_focus_store(input_fields, rk, click_x=event.pos[0], field_rect=val_rect)
                                continue
                        elif kind == "text":
                            val_rect = pygame.Rect(
                                field_x_ev, ry + 3, body_rect_ev.right - field_x_ev - 8, row_h_ev - 6
                            )
                            if val_rect.collidepoint(event.pos):
                                active_field = rk
                                _te_focus_store(input_fields, rk, click_x=event.pos[0], field_rect=val_rect)
                                continue

                    # 하단 버튼
                    if save_btn.collidepoint(event.pos):
                        # --- 데이터 저장 로직 ---
                        cat = input_fields["cat"].upper()
                        if cat not in EDITOR_EVENT_SECTIONS:
                            cat = "LOCAL"
                        eid = input_fields["eid"] or f"ev_new_{pygame.time.get_ticks()}"

                        res_data = _editor_build_result_patch_from_fields(input_fields)

                        old_steps = []
                        if config_target_id:
                            for c in EDITOR_EVENT_SECTIONS:
                                if config_target_id in all_events.get(c, {}):
                                    old_steps = all_events[c][config_target_id].get("steps", [])
                                    del all_events[c][config_target_id]
                                    break

                        entry = {
                            "title": input_fields["title"] or eid,
                            "steps": old_steps,
                        }
                        if cat != "FRAGMENTS":
                            entry["result"] = res_data
                        if cat == "LOCAL":
                            entry["map_id"] = map_id
                        elif cat == "GLOBAL":
                            entry["map_id"] = "__GLOBAL__"
                            wm = (input_fields.get("work_map") or "").strip()
                            if wm and wm in map_list:
                                entry["work_map"] = wm
                            trig = (input_fields.get("trigger") or "auto").strip()
                            if trig:
                                entry["trigger"] = trig
                            cond = (input_fields.get("condition") or "").strip()
                            if not cond:
                                cond = _editor_join_condition_parts(
                                    input_fields.get("cond_var"),
                                    input_fields.get("cond_op"),
                                    input_fields.get("cond_val"),
                                )
                            if cond:
                                entry["condition"] = cond
                            pr = (input_fields.get("priority") or "").strip()
                            if pr:
                                try:
                                    entry["priority"] = int(pr)
                                except ValueError:
                                    pass
                        elif cat == "SYNC":
                            wm = (input_fields.get("work_map") or "").strip()
                            if wm and wm in map_list:
                                entry["work_map"] = wm
                            cond = (input_fields.get("condition") or "").strip()
                            if not cond:
                                cond = _editor_join_condition_parts(
                                    input_fields.get("cond_var"),
                                    input_fields.get("cond_op"),
                                    input_fields.get("cond_val"),
                                )
                            if cond:
                                entry["condition"] = cond
                            pr = (input_fields.get("priority") or "").strip()
                            if pr:
                                try:
                                    entry["priority"] = int(pr)
                                except ValueError:
                                    pass

                        # (정책 변경) entry["escape"]는 더 이상 저장하지 않는다. (스텝에서 제어)
                        entry.pop("escape", None)

                        all_events[cat][eid] = entry
                        current_event_id = eid
                        current_event_type = cat
                        config_target_id = eid
                        show_event_config = False
                        flow.save_events(all_events) # 즉시 파일 저장
                        _flow_refresh_entity_list()

                    elif canc_btn.collidepoint(event.pos):
                        show_event_config = False
                
                # 키보드 입력 로직 (동일)
                if event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        if event_modal_dd_open:
                            event_modal_dd_open = False
                        else:
                            show_event_config = False
                    elif active_field:
                        if event.key == pygame.K_RETURN:
                            active_field = None
                        elif _te_key_store(input_fields, active_field, event):
                            pass
                continue # 설정창 열려있으면 맵 클릭 방지

            if char_def_modal.show:
                if char_def_modal.handle_event(event, _editor_char_modal_ctx()):
                    continue
            if char_inst_modal.show:
                if char_inst_modal.handle_event(event, _editor_char_modal_ctx()):
                    continue
            if obj_def_modal.show:
                if obj_def_modal.handle_event(event, _editor_char_modal_ctx()):
                    continue
            if obj_inst_modal.show:
                if obj_inst_modal.handle_event(event, _editor_char_modal_ctx()):
                    continue
            if presence_zone_modal.show:
                if presence_zone_modal.handle_event(event, _editor_char_modal_ctx()):
                    continue
            if map_field_defaults_modal.show:
                if map_field_defaults_modal.handle_event(event, _editor_char_modal_ctx()):
                    continue

            if show_zone_config:
                rows_zn = _zone_modal_rows()
                panel_rect, content_h_zn, _ = _editor_std_modal_rect(SCREEN_W, SCREEN_H, len(rows_zn))
                body_rect_zn, sb_rect_zn, max_zn_scroll, zone_modal_scroll = _editor_modal_body_scroll_layout(
                    panel_rect, zone_modal_scroll, content_h_zn
                )
                save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
                canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
                row_h_zn = EDITOR_MODAL_ROW_H
                dd_item_h_zn = 22
                field_x_zn = body_rect_zn.x + EDITOR_MODAL_LABEL_W
                field_w_zn = 220
                list_w_zn = 52
                pick_w_zn = 52
                fld_txt_w_zn = 168
                ev_ids_zn = _editor_collect_event_id_options(all_events, map_id)
                ent_opts_zn = _editor_collect_entity_name_options(objs, npcs)
                prog_opts_zn = _editor_collect_progress_var_options(all_events, flow=flow)

                if _editor_is_wheel_event(event):
                    px, py = _editor_pointer_xy(event, mx, my)
                    delta = _editor_any_wheel_delta(event)
                    if zone_modal_dd_open and zone_modal_dd_rect:
                        total_h = len(zone_modal_dd_options) * dd_item_h_zn
                        vis = max(1, zone_modal_dd_rect.height)
                        max_dd = max(0, total_h - vis)
                        if max_dd > 0 and _editor_rects_contain_point(
                            px, py, zone_modal_dd_rect, body_rect_zn, panel_rect
                        ):
                            zone_modal_dd_scroll = max(0, min(max_dd, zone_modal_dd_scroll + delta))
                            continue
                    if _editor_rects_contain_point(px, py, body_rect_zn, sb_rect_zn, panel_rect):
                        zone_modal_scroll = max(0, min(max_zn_scroll, zone_modal_scroll + delta))
                    continue

                if event.type == pygame.MOUSEMOTION and modal_body_drag == "zone":
                    ui_sb = _step_overlay_scrollbar_layout(
                        sb_rect_zn, body_rect_zn.height, content_h_zn, zone_modal_scroll
                    )
                    sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb)
                    if sp is not None:
                        zone_modal_scroll = sp
                    continue

                if event.type == pygame.MOUSEMOTION and modal_dropdown_drag == "zone_dd":
                    if zone_modal_dd_ui:
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], zone_modal_dd_ui)
                        if sp is not None:
                            zone_modal_dd_scroll = sp
                    continue

                if event.type == pygame.MOUSEBUTTONUP and event.button == 1:
                    if modal_body_drag == "zone":
                        modal_body_drag = None
                    if modal_dropdown_drag == "zone_dd":
                        modal_dropdown_drag = None
                    continue

                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                    if zone_modal_dd_open and zone_modal_dd_rect:
                        dr = zone_modal_dd_rect
                        ui_prev = zone_modal_dd_ui
                        if dr.collidepoint(event.pos):
                            if ui_prev:
                                dd_hit = _editor_modal_sb_hit(event.pos, ui_prev)
                                if dd_hit == "thumb":
                                    modal_dropdown_drag = "zone_dd"
                                    continue
                                if dd_hit == "track":
                                    sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_prev)
                                    if sp is not None:
                                        zone_modal_dd_scroll = sp
                                    continue
                            sb_ex = 11 if int((ui_prev or {}).get("max_scroll") or 0) > 0 else 0
                            pick_w = max(1, dr.width - sb_ex)
                            if event.pos[0] < dr.x + pick_w:
                                rel_y = event.pos[1] - dr.y + zone_modal_dd_scroll
                                ix = rel_y // dd_item_h_zn
                                if 0 <= ix < len(zone_modal_dd_options):
                                    k = zone_modal_dd_key
                                    if k:
                                        zone_fields[k] = str(zone_modal_dd_options[ix])
                                    zone_modal_dd_open = False
                                    continue
                            continue
                        zone_modal_dd_open = False

                    ui_sb_zn = _step_overlay_scrollbar_layout(
                        sb_rect_zn, body_rect_zn.height, content_h_zn, zone_modal_scroll
                    )
                    sb_hit = _editor_modal_sb_hit(event.pos, ui_sb_zn)
                    if sb_hit == "thumb":
                        modal_body_drag = "zone"
                        continue
                    if sb_hit == "track":
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb_zn)
                        if sp is not None:
                            zone_modal_scroll = sp
                        continue

                    active_zone_field = None

                    for i, row in enumerate(rows_zn):
                        rk = row[1]
                        kind = row[2]
                        ry = body_rect_zn.y + i * row_h_zn - zone_modal_scroll
                        if ry + row_h_zn < body_rect_zn.top or ry > body_rect_zn.bottom:
                            continue
                        if kind == "text":
                            val_rect = pygame.Rect(
                                field_x_zn, ry + 3, body_rect_zn.right - field_x_zn - 8, row_h_zn - 6
                            )
                            if val_rect.collidepoint(event.pos):
                                active_zone_field = rk
                                text_edit.focus(str(zone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "events":
                            list_btn = pygame.Rect(field_x_zn + field_w_zn + 4, ry + 3, list_w_zn, row_h_zn - 6)
                            val_rect = pygame.Rect(field_x_zn, ry + 3, field_w_zn, row_h_zn - 6)
                            if list_btn.collidepoint(event.pos):
                                zone_modal_dd_key = rk
                                zone_modal_dd_options = list(ev_ids_zn)
                                zone_modal_dd_scroll = 0
                                n_opt = len(zone_modal_dd_options)
                                dd_h = min(220, max(dd_item_h_zn, n_opt * dd_item_h_zn))
                                zone_modal_dd_rect = pygame.Rect(
                                    field_x_zn, ry + row_h_zn + 2, field_w_zn + list_w_zn + 4, dd_h
                                )
                                zone_modal_dd_open = True
                                continue
                            if val_rect.collidepoint(event.pos):
                                active_zone_field = rk
                                text_edit.focus(str(zone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "progress_vars":
                            list_btn = pygame.Rect(field_x_zn + field_w_zn + 4, ry + 3, list_w_zn, row_h_zn - 6)
                            val_rect = pygame.Rect(field_x_zn, ry + 3, field_w_zn, row_h_zn - 6)
                            if list_btn.collidepoint(event.pos):
                                zone_modal_dd_key = rk
                                zone_modal_dd_options = list(prog_opts_zn)
                                zone_modal_dd_scroll = 0
                                n_opt = len(zone_modal_dd_options)
                                dd_h = min(220, max(dd_item_h_zn, n_opt * dd_item_h_zn))
                                zone_modal_dd_rect = pygame.Rect(
                                    field_x_zn, ry + row_h_zn + 2, field_w_zn + list_w_zn + 4, dd_h
                                )
                                zone_modal_dd_open = True
                                continue
                            if val_rect.collidepoint(event.pos):
                                active_zone_field = rk
                                text_edit.focus(str(zone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "text_pick":
                            val_rect = pygame.Rect(field_x_zn, ry + 3, fld_txt_w_zn, row_h_zn - 6)
                            list_btn = pygame.Rect(val_rect.right + 4, ry + 3, list_w_zn, row_h_zn - 6)
                            pick_btn = pygame.Rect(list_btn.right + 4, ry + 3, pick_w_zn, row_h_zn - 6)
                            if list_btn.collidepoint(event.pos):
                                zone_modal_dd_key = rk
                                zone_modal_dd_options = list(ent_opts_zn)
                                zone_modal_dd_scroll = 0
                                n_opt = len(zone_modal_dd_options)
                                dd_h = min(220, max(dd_item_h_zn, n_opt * dd_item_h_zn))
                                zone_modal_dd_rect = pygame.Rect(
                                    field_x_zn, ry + row_h_zn + 2, fld_txt_w_zn + list_w_zn + pick_w_zn + 12, dd_h
                                )
                                zone_modal_dd_open = True
                                continue
                            if pick_btn.collidepoint(event.pos):
                                is_picking_zone_target = True
                                reopen_zone_config_after_target_pick = True
                                show_zone_config = False
                                zone_modal_dd_open = False
                                continue
                            if val_rect.collidepoint(event.pos):
                                active_zone_field = rk
                                text_edit.focus(str(zone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "dropdown":
                            opts = row[3]
                            list_btn = pygame.Rect(field_x_zn + field_w_zn + 4, ry + 3, list_w_zn, row_h_zn - 6)
                            val_rect = pygame.Rect(field_x_zn, ry + 3, field_w_zn, row_h_zn - 6)
                            if list_btn.collidepoint(event.pos):
                                zone_modal_dd_key = rk
                                zone_modal_dd_options = list(opts)
                                zone_modal_dd_scroll = 0
                                n_opt = len(zone_modal_dd_options)
                                dd_h = min(220, max(dd_item_h_zn, n_opt * dd_item_h_zn))
                                zone_modal_dd_rect = pygame.Rect(
                                    field_x_zn, ry + row_h_zn + 2, field_w_zn + list_w_zn + 4, dd_h
                                )
                                zone_modal_dd_open = True
                                continue
                            if val_rect.collidepoint(event.pos):
                                active_zone_field = rk
                                text_edit.focus(str(zone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "area":
                            area_btn_r = pygame.Rect(field_x_zn, ry + 3, 140, row_h_zn - 6)
                            if area_btn_r.collidepoint(event.pos):
                                is_selecting_zone_rect = True
                                zone_drag_start = None
                                zone_drag_end = None
                                show_zone_config = False
                                reopen_zone_config_after_area = True
                                zone_modal_dd_open = False
                                continue

                    if save_btn.collidepoint(event.pos):
                        # zone 저장
                        name = (zone_fields.get("name") or "").strip()
                        eid = (zone_fields.get("event_id") or "").strip()
                        rect = zone_fields.get("rect")
                        block_spec = _editor_zone_block_from_fields(zone_fields)

                        if name and rect and rect[2] > 0 and rect[3] > 0 and (eid or block_spec is not None):
                            z = {
                                "name": name,
                                "rect": [int(rect[0]), int(rect[1]), int(rect[2]), int(rect[3])],
                                "trigger": zone_fields.get("trigger") or "contact_player",
                                "conditions": {},
                                "event_id": eid,
                            }

                            # contact_object: 어떤 대상과 접촉해야 하는지 저장
                            if (z["trigger"] == "contact_object"):
                                tgt = (zone_fields.get("target") or "").strip()
                                if tgt:
                                    z["target"] = tgt

                            z["conditions"] = _editor_zone_conditions_from_fields(zone_fields)

                            if block_spec is not None:
                                z["block"] = block_spec

                            zones = flow.world_data.setdefault(map_id, {}).setdefault("event_zones", [])
                            if zone_edit_idx is not None and 0 <= zone_edit_idx < len(zones):
                                zones[zone_edit_idx] = z
                            else:
                                zones.append(z)

                            # 파일 즉시 저장 (objects/npcs도 함께 최신화)
                            flow.save_editor_data(map_id, objs, npcs)
                            _flow_refresh_entity_list()

                        show_zone_config = False
                        zone_edit_idx = None
                        active_zone_field = None
                        is_selecting_zone_rect = False

                    elif canc_btn.collidepoint(event.pos):
                        show_zone_config = False
                        zone_edit_idx = None
                        active_zone_field = None
                        is_selecting_zone_rect = False

                if event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        if zone_modal_dd_open:
                            zone_modal_dd_open = False
                        else:
                            show_zone_config = False
                    elif active_zone_field:
                        if event.key == pygame.K_RETURN:
                            active_zone_field = None
                        elif _te_key_store(zone_fields, active_zone_field, event):
                            pass
                continue

            if show_bgzone_config:
                rows_bg = _bgzone_modal_rows()
                panel_rect, content_h_bg, _ = _editor_std_modal_rect(SCREEN_W, SCREEN_H, len(rows_bg))
                body_rect_bg, sb_rect_bg, max_bg_scroll, bgzone_modal_scroll = _editor_modal_body_scroll_layout(
                    panel_rect, bgzone_modal_scroll, content_h_bg
                )
                save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
                canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
                row_h_bg = EDITOR_MODAL_ROW_H
                dd_item_h_bg = 22
                field_x_bg = body_rect_bg.x + EDITOR_MODAL_LABEL_W
                field_w_bg = 220
                list_w_bg = 52

                if _editor_is_wheel_event(event):
                    px, py = _editor_pointer_xy(event, mx, my)
                    delta = _editor_any_wheel_delta(event)
                    if bgzone_modal_dd_open and bgzone_modal_dd_rect:
                        total_h = len(bgzone_modal_dd_options) * dd_item_h_bg
                        vis = max(1, bgzone_modal_dd_rect.height)
                        max_dd = max(0, total_h - vis)
                        if max_dd > 0 and _editor_rects_contain_point(
                            px, py, bgzone_modal_dd_rect, body_rect_bg, panel_rect
                        ):
                            bgzone_modal_dd_scroll = max(0, min(max_dd, bgzone_modal_dd_scroll + delta))
                            continue
                    if _editor_rects_contain_point(px, py, body_rect_bg, sb_rect_bg, panel_rect):
                        bgzone_modal_scroll = max(0, min(max_bg_scroll, bgzone_modal_scroll + delta))
                    continue

                if event.type == pygame.MOUSEMOTION and modal_body_drag == "bgzone":
                    ui_sb = _step_overlay_scrollbar_layout(
                        sb_rect_bg, body_rect_bg.height, content_h_bg, bgzone_modal_scroll
                    )
                    sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb)
                    if sp is not None:
                        bgzone_modal_scroll = sp
                    continue

                if event.type == pygame.MOUSEMOTION and modal_dropdown_drag == "bgzone_dd":
                    if bgzone_modal_dd_ui:
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], bgzone_modal_dd_ui)
                        if sp is not None:
                            bgzone_modal_dd_scroll = sp
                    continue

                if event.type == pygame.MOUSEBUTTONUP and event.button == 1:
                    if modal_body_drag == "bgzone":
                        modal_body_drag = None
                    if modal_dropdown_drag == "bgzone_dd":
                        modal_dropdown_drag = None
                    continue

                if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
                    if bgzone_modal_dd_open and bgzone_modal_dd_rect:
                        dr = bgzone_modal_dd_rect
                        ui_prev = bgzone_modal_dd_ui
                        if dr.collidepoint(event.pos):
                            if ui_prev:
                                dd_hit = _editor_modal_sb_hit(event.pos, ui_prev)
                                if dd_hit == "thumb":
                                    modal_dropdown_drag = "bgzone_dd"
                                    continue
                                if dd_hit == "track":
                                    sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_prev)
                                    if sp is not None:
                                        bgzone_modal_dd_scroll = sp
                                    continue
                            sb_ex = 11 if int((ui_prev or {}).get("max_scroll") or 0) > 0 else 0
                            pick_w = max(1, dr.width - sb_ex)
                            if event.pos[0] < dr.x + pick_w:
                                rel_y = event.pos[1] - dr.y + bgzone_modal_dd_scroll
                                ix = rel_y // dd_item_h_bg
                                if 0 <= ix < len(bgzone_modal_dd_options):
                                    k = bgzone_modal_dd_key
                                    if k:
                                        bgzone_fields[k] = str(bgzone_modal_dd_options[ix])
                                    bgzone_modal_dd_open = False
                                    continue
                            continue
                        bgzone_modal_dd_open = False

                    ui_sb_bg = _step_overlay_scrollbar_layout(
                        sb_rect_bg, body_rect_bg.height, content_h_bg, bgzone_modal_scroll
                    )
                    sb_hit = _editor_modal_sb_hit(event.pos, ui_sb_bg)
                    if sb_hit == "thumb":
                        modal_body_drag = "bgzone"
                        continue
                    if sb_hit == "track":
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb_bg)
                        if sp is not None:
                            bgzone_modal_scroll = sp
                        continue

                    active_bgzone_field = None

                    for i, row in enumerate(rows_bg):
                        rk = row[1]
                        kind = row[2]
                        ry = body_rect_bg.y + i * row_h_bg - bgzone_modal_scroll
                        if ry + row_h_bg < body_rect_bg.top or ry > body_rect_bg.bottom:
                            continue
                        if kind == "text":
                            val_rect = pygame.Rect(
                                field_x_bg, ry + 3, body_rect_bg.right - field_x_bg - 8, row_h_bg - 6
                            )
                            if val_rect.collidepoint(event.pos):
                                active_bgzone_field = rk
                                text_edit.focus(str(bgzone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "dropdown":
                            opts = row[3]
                            list_btn = pygame.Rect(field_x_bg + field_w_bg + 4, ry + 3, list_w_bg, row_h_bg - 6)
                            val_rect = pygame.Rect(field_x_bg, ry + 3, field_w_bg, row_h_bg - 6)
                            if list_btn.collidepoint(event.pos):
                                bgzone_modal_dd_key = rk
                                bgzone_modal_dd_options = list(opts)
                                bgzone_modal_dd_scroll = 0
                                n_opt = len(bgzone_modal_dd_options)
                                dd_h = min(220, max(dd_item_h_bg, n_opt * dd_item_h_bg))
                                bgzone_modal_dd_rect = pygame.Rect(
                                    field_x_bg, ry + row_h_bg + 2, field_w_bg + list_w_bg + 4, dd_h
                                )
                                bgzone_modal_dd_open = True
                                continue
                            if val_rect.collidepoint(event.pos):
                                active_bgzone_field = rk
                                text_edit.focus(str(bgzone_fields.get(rk, "") or ""))
                                continue
                        elif kind == "area":
                            area_btn_r = pygame.Rect(field_x_bg, ry + 3, 140, row_h_bg - 6)
                            if area_btn_r.collidepoint(event.pos):
                                is_selecting_bgzone_rect = True
                                bgzone_drag_start = None
                                bgzone_drag_end = None
                                show_bgzone_config = False
                                reopen_bgzone_config_after_area = True
                                bgzone_modal_dd_open = False
                                continue

                    if save_btn.collidepoint(event.pos):
                        name = (bgzone_fields.get("name") or "").strip()
                        rect = bgzone_fields.get("rect")
                        try:
                            layer = int(float((bgzone_fields.get("layer") or "-50").strip()))
                        except Exception:
                            layer = -50
                        draw_only_when_tilt = str(bgzone_fields.get("draw_only_when_tilt", "true") or "true").strip().lower() == "true"
                        update_policy = str(bgzone_fields.get("update_policy", "none") or "none").strip().lower()
                        if update_policy not in ("none", "lowrate", "normal"):
                            update_policy = "none"
                        sort_policy = str(bgzone_fields.get("sort_policy", "none") or "none").strip().lower()
                        if sort_policy not in ("none", "cached"):
                            sort_policy = "none"
                        try:
                            cull_margin_px = int(float((bgzone_fields.get("cull_margin_px") or "160").strip()))
                        except Exception:
                            cull_margin_px = 160
                        cull_margin_px = max(0, min(2000, cull_margin_px))

                        if rect and rect[2] > 0 and rect[3] > 0:
                            z = {
                                "name": name or f"bg_{pygame.time.get_ticks()}",
                                "rect": [int(rect[0]), int(rect[1]), int(rect[2]), int(rect[3])],
                                "layer": int(layer),
                                "draw_only_when_tilt": bool(draw_only_when_tilt),
                                "update_policy": update_policy,
                                "sort_policy": sort_policy,
                                "cull_margin_px": int(cull_margin_px),
                            }
                            zones = flow.world_data.setdefault(map_id, {}).setdefault("bg_zones", [])
                            if bgzone_edit_idx is not None and 0 <= bgzone_edit_idx < len(zones):
                                zones[bgzone_edit_idx] = z
                            else:
                                zones.append(z)
                            flow.save_editor_data(map_id, objs, npcs)

                        show_bgzone_config = False
                        bgzone_edit_idx = None
                        active_bgzone_field = None
                        is_selecting_bgzone_rect = False

                    elif canc_btn.collidepoint(event.pos):
                        show_bgzone_config = False
                        bgzone_edit_idx = None
                        active_bgzone_field = None
                        is_selecting_bgzone_rect = False

                if event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        if bgzone_modal_dd_open:
                            bgzone_modal_dd_open = False
                        else:
                            show_bgzone_config = False
                    elif active_bgzone_field:
                        if event.key == pygame.K_RETURN:
                            active_bgzone_field = None
                        elif _te_key_store(bgzone_fields, active_bgzone_field, event):
                            pass
                continue

            if show_step_config:
                panel_rect = _step_settings_panel_rect(SCREEN_W, SCREEN_H, step_fields)
                save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
                canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
                delete_btn = pygame.Rect(panel_rect.x + 20, panel_rect.bottom - 50, 100, 35)
                t_cur = (step_fields.get("type") or "MOVE").upper()
                rows_layout = _step_field_rows(step_fields.get("type", "MOVE"), step_fields)
                tgt_item_h = 22

                if editor_color_picker is not None:
                    _cp = _editor_color_picker_handle_event(event, editor_color_picker)
                    if _cp in ("done", "cancel"):
                        editor_color_picker = None
                    continue

                if _editor_is_wheel_event(event):
                    px, py = _editor_pointer_xy(event, mx, my)
                    delta = _editor_any_wheel_delta(event)
                    scrolled = False
                    if (
                        step_target_dropdown_open
                        and step_target_dropdown_rect
                        and step_target_options
                    ):
                        total_h = len(step_target_options) * tgt_item_h
                        vis = max(1, step_target_dropdown_rect.height)
                        max_sc = max(0, total_h - vis)
                        if max_sc > 0 and _editor_rects_contain_point(
                            px, py, step_target_dropdown_rect
                        ):
                            step_target_scroll = max(0, min(max_sc, step_target_scroll + delta))
                            scrolled = True

                    if (not scrolled) and step_type_dropdown_open:
                        dropdown_item_h = 22
                        type_rect = _step_config_type_rect(panel_rect)
                        max_h = 260
                        _st_view = _editor_step_types_view(step_type_cycle, step_type_sort)
                        vis_h = min(max_h, dropdown_item_h * len(_st_view))
                        dropdown_rect = pygame.Rect(type_rect.x, type_rect.bottom, type_rect.width, vis_h)
                        total_h = len(_st_view) * dropdown_item_h
                        max_sc = max(0, total_h - vis_h)
                        if max_sc > 0 and _editor_rects_contain_point(px, py, dropdown_rect):
                            step_type_scroll = max(0, min(max_sc, step_type_scroll + delta))
                            scrolled = True

                    if not scrolled:
                        body_r, sb_r, max_bsc, ch_ov = _step_overlay_body_geometry(
                            panel_rect, rows_layout, body_top=_step_config_body_top(panel_rect, step_fields)
                        )
                        if max_bsc > 0 and _editor_rects_contain_point(px, py, body_r, sb_r, panel_rect):
                            step_body_scroll = max(0, min(max_bsc, step_body_scroll + delta))
                    continue

                if event.type == pygame.MOUSEBUTTONDOWN:
                    # 삭제 확인창이 열려 있으면, 그 입력만 처리
                    if show_step_delete_confirm:
                        confirm_rect = pygame.Rect(panel_rect.centerx - 160, panel_rect.centery - 70, 320, 140)
                        yes_btn = pygame.Rect(confirm_rect.x + 30, confirm_rect.bottom - 45, 110, 32)
                        no_btn = pygame.Rect(confirm_rect.right - 140, confirm_rect.bottom - 45, 110, 32)
                        if yes_btn.collidepoint(event.pos):
                            if current_event_id and current_event_type and step_edit_index is not None:
                                steps = all_events[current_event_type][current_event_id].setdefault("steps", [])
                                if 0 <= step_edit_index < len(steps):
                                    steps.pop(step_edit_index)
                                    flow.save_events(all_events)
                            # 닫기/리셋
                            show_step_delete_confirm = False
                            show_step_config = False
                            step_edit_index = None
                            step_insert_index = None
                            active_step_field = None
                            step_type_dropdown_open = False
                            step_target_dropdown_open = False
                        elif no_btn.collidepoint(event.pos) or not confirm_rect.collidepoint(event.pos):
                            show_step_delete_confirm = False
                        continue

                    if step_target_dropdown_open and step_target_dropdown_rect:
                        if step_target_dropdown_rect.collidepoint(event.pos):
                            if step_target_dd_ui:
                                sb_hit = _editor_modal_sb_hit(event.pos, step_target_dd_ui)
                                if sb_hit == "thumb":
                                    dd_drag_kind = "target"
                                    continue
                                if sb_hit == "track":
                                    sp = _editor_scroll_px_from_sb_my(event.pos[1], step_target_dd_ui)
                                    if sp is not None:
                                        step_target_scroll = sp
                                    continue
                            rel = event.pos[1] - step_target_dropdown_rect.y + step_target_scroll
                            pick_i = int(rel // tgt_item_h)
                            if 0 <= pick_i < len(step_target_options):
                                ky = step_target_field_key or "target"
                                val = step_target_options[pick_i]
                                if ky in ("color", "efx_color", "sfx_color", "sfx_rain_color", "sfx_vignette_color", "sfx_tone_color"):
                                    val = _editor_color_palette_option_to_rgb(val)
                                step_fields[ky] = val
                            step_target_dropdown_open = False
                            continue
                        step_target_dropdown_open = False

                    # 필드 클릭 판정
                    active_step_field = None

                    type_rect = _step_config_type_rect(panel_rect)
                    type_sort_rect = _step_config_type_sort_rect(panel_rect)
                    # 드롭다운: 타입 클릭 → 열기/닫기, 옵션 클릭 → 선택
                    dropdown_item_h = 22
                    max_h = 260
                    _st_view = _editor_step_types_view(step_type_cycle, step_type_sort)
                    vis_h = min(max_h, dropdown_item_h * len(_st_view))
                    dropdown_rect = pygame.Rect(type_rect.x, type_rect.bottom, type_rect.width, vis_h)

                    if type_sort_rect.collidepoint(event.pos):
                        step_type_sort = "group" if step_type_sort == "alpha" else "alpha"
                        editor_ui_state["step_type_sort"] = step_type_sort
                        _save_editor_ui_state(editor_ui_state)
                        step_type_scroll = 0
                        continue

                    if step_type_dropdown_open:
                        # 바깥 클릭하면 닫기 (옵션 클릭 포함 처리)
                        if dropdown_rect.collidepoint(event.pos):
                            if step_type_dd_ui:
                                sb_hit = _editor_modal_sb_hit(event.pos, step_type_dd_ui)
                                if sb_hit == "thumb":
                                    dd_drag_kind = "type"
                                    continue
                                if sb_hit == "track":
                                    sp = _editor_scroll_px_from_sb_my(event.pos[1], step_type_dd_ui)
                                    if sp is not None:
                                        step_type_scroll = sp
                                    continue
                            rel_y = event.pos[1] - dropdown_rect.y + step_type_scroll
                            pick = int(rel_y // dropdown_item_h)
                            if 0 <= pick < len(_st_view):
                                step_fields["type"] = _st_view[pick]
                                _apply_default_step_fields_on_type_change(step_fields, step_fields["type"])
                                step_body_scroll = 0
                            step_type_dropdown_open = False
                            step_target_dropdown_open = False
                            continue
                        elif type_rect.collidepoint(event.pos):
                            step_type_dropdown_open = False
                            continue
                        else:
                            step_type_dropdown_open = False
                            # 닫고 나머지 클릭 처리 계속

                    if type_rect.collidepoint(event.pos):
                        step_type_dropdown_open = True
                        step_type_scroll = 0
                        step_target_dropdown_open = False
                        continue

                    if t_cur == "SCREEN_FX":
                        hit_tab = _screen_fx_tab_at_pos(panel_rect, event.pos)
                        if hit_tab:
                            step_fields["sfx_kind"] = hit_tab
                            step_body_scroll = 0
                            step_target_dropdown_open = False
                            continue

                    # Delete 버튼 (수정 모드에서만)
                    if step_edit_index is not None and delete_btn.collidepoint(event.pos):
                        show_step_delete_confirm = True
                        step_type_dropdown_open = False
                        step_target_dropdown_open = False
                        continue

                    scroll_off = step_body_scroll
                    body_top_px = _step_config_body_top(panel_rect, step_fields)
                    body_r, sb_r, max_bsc, ch_ov = _step_overlay_body_geometry(
                        panel_rect, rows_layout, body_top=body_top_px
                    )
                    step_body_scroll = min(step_body_scroll, max_bsc)
                    if max_bsc > 0:
                        ui_sb = _step_overlay_scrollbar_layout(sb_r, body_r.height, ch_ov, step_body_scroll)
                        sb_hit = _editor_modal_sb_hit(event.pos, ui_sb)
                        if sb_hit == "thumb":
                            dd_drag_kind = "step_body"
                            continue
                        if sb_hit == "track":
                            sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_sb)
                            if sp is not None:
                                step_body_scroll = sp
                            continue

                    cy = 0
                    coord_pair_rows = []  # [(pair, row_y), ...] X·Y 모두 Pick
                    waypoint_pick_row_top = None
                    step_field_click_done = False
                    steps_ref = []
                    before_ix = 0
                    if current_event_id and current_event_type:
                        steps_ref = all_events[current_event_type][current_event_id].get("steps", [])
                        if step_edit_index is not None:
                            before_ix = int(step_edit_index)
                        elif step_insert_index is not None:
                            before_ix = int(step_insert_index)
                        else:
                            before_ix = len(steps_ref)
                    for _label, key in rows_layout:
                        row_top = body_top_px + cy - scroll_off
                        if key.startswith("_hint"):
                            cy += STEP_BODY_ROW_H
                            continue
                        row_interactive = body_r.collidepoint(event.pos) and (
                            row_top + STEP_BODY_ROW_H > body_r.top and row_top - 5 < body_r.bottom
                        )
                        if not row_interactive:
                            cy += STEP_BODY_ROW_H
                            continue
                        for pair in _step_coord_xy_pairs(t_cur):
                            if key in (pair[0], pair[1]):
                                coord_pair_rows.append((pair, row_top))
                                break
                        if t_cur == "MOVE" and key == "waypoints":
                            waypoint_pick_row_top = row_top
                        dd_opts = _step_dropdown_field_options(
                            t_cur,
                            key,
                            map_list=map_list,
                            steps_ref=steps_ref,
                            before_ix=before_ix,
                            player=player,
                            objs=objs,
                            npcs=npcs,
                            all_events=all_events,
                            flow=flow,
                        )
                        if dd_opts is not None:
                            r = pygame.Rect(panel_rect.x + 180, row_top - 5, 220, 30)
                            list_btn = pygame.Rect(panel_rect.x + 180 + 225, row_top - 5, 52, 30)
                            if list_btn.collidepoint(event.pos):
                                step_target_options = list(dd_opts)
                                step_target_scroll = 0
                                step_target_dropdown_open = True
                                step_target_field_key = key
                                n_opt = len(step_target_options)
                                dd_h = min(220, max(tgt_item_h, n_opt * tgt_item_h))
                                step_target_dropdown_rect = pygame.Rect(
                                    panel_rect.x + 180,
                                    row_top + 28,
                                    280,
                                    dd_h,
                                )
                                step_field_click_done = True
                                break
                            if r.collidepoint(event.pos):
                                active_step_field = key
                                text_edit.focus_click(str(step_fields.get(key, "") or ""), font, float(event.pos[0]) - float(r.x))
                        elif key == "music" and t_cur in ("SCREEN", "MUSIC_PLAY"):
                            r = pygame.Rect(panel_rect.x + 180, row_top - 5, 220, 30)
                            list_btn = pygame.Rect(panel_rect.x + 180 + 225, row_top - 5, 52, 30)
                            if list_btn.collidepoint(event.pos):
                                step_target_options = _music_track_options()
                                step_target_scroll = 0
                                step_target_dropdown_open = True
                                step_target_field_key = "music"
                                n_opt = len(step_target_options)
                                dd_h = min(220, max(tgt_item_h, n_opt * tgt_item_h))
                                step_target_dropdown_rect = pygame.Rect(
                                    panel_rect.x + 180,
                                    row_top + 28,
                                    280,
                                    dd_h,
                                )
                                step_field_click_done = True
                                break
                            if r.collidepoint(event.pos):
                                active_step_field = "music"
                                text_edit.focus_click(str(step_fields.get("music", "") or ""), font, float(event.pos[0]) - float(r.x))
                        elif key == "anim" and t_cur == "ACTION_ANIM":
                            r = pygame.Rect(panel_rect.x + 180, row_top - 5, 220, 30)
                            list_btn = pygame.Rect(panel_rect.x + 180 + 225, row_top - 5, 52, 30)
                            if list_btn.collidepoint(event.pos):
                                step_target_options = _char_anim_dropdown_options()
                                step_target_scroll = 0
                                step_target_dropdown_open = True
                                step_target_field_key = "anim"
                                n_opt = len(step_target_options)
                                dd_h = min(220, max(tgt_item_h, n_opt * tgt_item_h))
                                step_target_dropdown_rect = pygame.Rect(
                                    panel_rect.x + 180,
                                    row_top + 28,
                                    280,
                                    dd_h,
                                )
                                step_field_click_done = True
                                break
                            if r.collidepoint(event.pos):
                                active_step_field = "anim"
                                text_edit.focus_click(str(step_fields.get("anim", "") or ""), font, float(event.pos[0]) - float(r.x))
                        elif _step_row_color_palette(t_cur, key):
                            r = pygame.Rect(panel_rect.x + 180, row_top - 5, 168, 30)
                            pal_btn = pygame.Rect(panel_rect.x + 180 + 172, row_top - 5, 58, 30)
                            sw = pygame.Rect(r.x + 4, r.y + 5, 20, 20)
                            if pal_btn.collidepoint(event.pos) or sw.collidepoint(event.pos):
                                editor_color_picker = _editor_color_picker_open(
                                    step_fields, key, r, SCREEN_W, SCREEN_H
                                )
                                step_target_dropdown_open = False
                                step_type_dropdown_open = False
                                active_step_field = None
                                step_field_click_done = True
                                break
                            if r.collidepoint(event.pos):
                                active_step_field = key
                                text_edit.focus_click(str(step_fields.get(key, "") or ""), font, float(event.pos[0]) - float(r.x))
                                step_field_click_done = True
                                break
                        elif _step_row_entity_pick(t_cur, key) and current_event_id and current_event_type:
                            r = pygame.Rect(panel_rect.x + 180, row_top - 5, 220, 30)
                            list_btn = pygame.Rect(panel_rect.x + 180 + 225, row_top - 5, 52, 30)
                            pick_btn = pygame.Rect(panel_rect.x + 180 + 225 + 56, row_top - 5, 52, 30)
                            if list_btn.collidepoint(event.pos):
                                step_target_options = _step_entity_options_for_pick(
                                    t_cur, key, steps_ref, before_ix, player, objs, npcs
                                )
                                step_target_scroll = 0
                                step_target_dropdown_open = True
                                step_target_field_key = key
                                n_opt = len(step_target_options)
                                dd_h = min(220, max(tgt_item_h, n_opt * tgt_item_h))
                                step_target_dropdown_rect = pygame.Rect(
                                    panel_rect.x + 180,
                                    row_top + 28,
                                    280,
                                    dd_h,
                                )
                                step_field_click_done = True
                                break
                            if pick_btn.collidepoint(event.pos):
                                picking_step_target_field_key = key
                                is_picking_step_target = True
                                reopen_step_config_after_target_pick = True
                                show_step_config = False
                                active_step_field = None
                                step_type_dropdown_open = False
                                step_target_dropdown_open = False
                                step_field_click_done = True
                                break
                            if r.collidepoint(event.pos):
                                active_step_field = key
                                text_edit.focus_click(str(step_fields.get(key, "") or ""), font, float(event.pos[0]) - float(r.x))
                        else:
                            r = pygame.Rect(panel_rect.x + 180, row_top - 5, 280, 30)
                            if r.collidepoint(event.pos):
                                active_step_field = key
                                text_edit.focus_click(str(step_fields.get(key, "") or ""), font, float(event.pos[0]) - float(r.x))
                        cy += STEP_BODY_ROW_H
                    if step_field_click_done:
                        if active_step_field:
                            text_edit.focus(str(step_fields.get(active_step_field, "") or ""))
                        continue

                    # 좌표 찍기 (모든 월드 좌표 쌍 — X·Y 행 모두 Pick)
                    t_now = (step_fields.get("type") or "MOVE").upper()
                    _picked_coord = False
                    for pair, row_y in coord_pair_rows:
                        pick_btn = pygame.Rect(panel_rect.x + 180 + 192, row_y - 1, 86, 22)
                        if pick_btn.collidepoint(event.pos):
                            is_picking_step_pos = True
                            picking_step_xy_keys = pair
                            reopen_step_config_after_pick = True
                            show_step_config = False
                            active_step_field = None
                            step_type_dropdown_open = False
                            step_target_dropdown_open = False
                            _picked_coord = True
                            break
                    if _picked_coord:
                        continue

                    if t_now == "MOVE" and waypoint_pick_row_top is not None:
                        pick_wp_btn = pygame.Rect(panel_rect.x + 180 + 192, waypoint_pick_row_top - 1, 86, 22)
                        if pick_wp_btn.collidepoint(event.pos):
                            is_picking_step_waypoints = True
                            reopen_step_config_after_pick = True
                            show_step_config = False
                            active_step_field = None
                            step_type_dropdown_open = False
                            step_target_dropdown_open = False
                            continue

                    if save_btn.collidepoint(event.pos):
                        # 저장(삽입/수정/추가)
                        if current_event_id and current_event_type:
                            t = (step_fields.get("type") or "MOVE").upper()
                            if t == "GLOBAL":
                                t = "DEV_CMD"

                            def parse_float(s, default=None):
                                try:
                                    return float(s)
                                except:
                                    return default

                            def parse_bool(s):
                                s = (s or "").strip().lower()
                                if s in ("1", "true", "t", "yes", "y", "on"):
                                    return True
                                if s in ("0", "false", "f", "no", "n", "off"):
                                    return False
                                return None

                            def pos_pair():
                                x = parse_float(step_fields.get("pos_x"), None)
                                y = parse_float(step_fields.get("pos_y"), None)
                                if x is None or y is None:
                                    return None
                                return [int(x), int(y)]

                            new_step = {"type": t}
                            if t in ("PLACE", "TUNE", "ANIM_ONCE"):
                                draw_front = parse_bool(step_fields.get("draw_front"))
                                if draw_front is not None:
                                    new_step["draw_front"] = draw_front
                            if t in ("MOVE", "PLACE", "MAP"):
                                if step_fields.get("target"):
                                    new_step["target"] = step_fields.get("target")
                                if t == "MOVE":
                                    extras = _parse_waypoints_semicolon(step_fields.get("waypoints"))
                                    p = pos_pair()
                                    if p is not None:
                                        pts = [[int(p[0]), int(p[1])]] + [
                                            [int(round(ax)), int(round(ay))] for ax, ay in extras
                                        ]
                                    elif extras:
                                        pts = [[int(round(ax)), int(round(ay))] for ax, ay in extras]
                                    else:
                                        pts = []
                                    if len(pts) == 1:
                                        new_step["pos"] = pts[0]
                                    elif len(pts) > 1:
                                        new_step["pos"] = pts
                                else:
                                    p = pos_pair()
                                    if p is not None:
                                        new_step["pos"] = p
                                if step_fields.get("dir"):
                                    new_step["dir"] = step_fields.get("dir")
                                if step_fields.get("appear"):
                                    new_step["appear"] = step_fields.get("appear")
                                if t == "PLACE" and step_fields.get("action"):
                                    new_step["action"] = step_fields.get("action")
                                if t == "PLACE":
                                    clone_id = str(step_fields.get("instance_id") or "").strip()
                                    if clone_id:
                                        new_step["instance_id"] = clone_id
                                    stv = parse_float(step_fields.get("sprite_tilt"), None)
                                    if stv is not None:
                                        new_step["sprite_tilt"] = max(0.0, min(1.0, stv))
                                    h_pl = parse_float(step_fields.get("height"), None)
                                    if h_pl is not None:
                                        new_step["height"] = max(0.0, min(4000.0, h_pl))
                                    ys = (step_fields.get("ysort") or "").strip()
                                    if ys:
                                        new_step["ysort"] = ys
                                    ly = parse_float(step_fields.get("layer"), None)
                                    if ly is not None:
                                        new_step["layer"] = int(round(ly))
                                    beh = (step_fields.get("behavior") or "").strip()
                                    if beh:
                                        new_step["behavior"] = beh
                                    rad = parse_float(step_fields.get("radius"), None)
                                    if rad is not None:
                                        new_step["radius"] = max(0.0, rad)
                                    iv = parse_float(step_fields.get("interval_ms"), None)
                                    if iv is not None:
                                        new_step["interval_ms"] = int(max(0, round(iv)))
                                    grp = (step_fields.get("group") or "").strip().lower()
                                    if grp:
                                        new_step["group"] = grp
                                    spc = parse_float(step_fields.get("spacing"), None)
                                    if spc is not None:
                                        new_step["spacing"] = max(0.0, float(spc))
                                    bv = parse_bool(step_fields.get("visible"))
                                    if bv is not None:
                                        new_step["visible"] = bv
                                    zm = parse_float(step_fields.get("zoom"), None)
                                    if zm is not None:
                                        try:
                                            from engine import clamp_entity_def_zoom

                                            new_step["zoom"] = float(clamp_entity_def_zoom(zm))
                                        except Exception:
                                            new_step["zoom"] = float(zm)
                                    hfs = parse_bool(step_fields.get("hide_feet_shadow"))
                                    if hfs is not None:
                                        new_step["hide_feet_shadow"] = hfs
                                    if parse_bool(step_fields.get("persist")) is True:
                                        new_step["persist"] = True
                                    trv = parse_bool(step_fields.get("travel"))
                                    if trv is True:
                                        new_step["travel"] = True
                                    elif trv is False and str(step_fields.get("travel") or "").strip():
                                        new_step["travel"] = False
                                if t == "BEHAVIOR":
                                    if parse_bool(step_fields.get("persist")) is True:
                                        new_step["persist"] = True
                                    trv_b = parse_bool(step_fields.get("travel"))
                                    if trv_b is True:
                                        new_step["travel"] = True
                                    elif trv_b is False and str(step_fields.get("travel") or "").strip():
                                        new_step["travel"] = False
                                if t == "MOVE":
                                    binst = parse_bool(step_fields.get("instant"))
                                    if binst is True:
                                        new_step["instant"] = True
                                    bf = parse_bool(step_fields.get("force"))
                                    if bf is True:
                                        new_step["force"] = True
                                    sp = parse_float(step_fields.get("speed"), None)
                                    if sp is not None:
                                        new_step["speed"] = sp
                                    bw = parse_bool(step_fields.get("wait"))
                                    if bw is True:
                                        new_step["wait"] = True
                                    elif bw is False:
                                        new_step["wait"] = False
                                    ma = (step_fields.get("move_anim") or "").strip()
                                    if ma:
                                        new_step["move_anim"] = ma
                                    ms = (step_fields.get("move_sync") or "").strip()
                                    if ms:
                                        new_step["move_sync"] = ms
                                    grp = (step_fields.get("group") or "").strip().lower()
                                    if grp:
                                        new_step["group"] = grp
                                    spc = parse_float(step_fields.get("spacing"), None)
                                    if spc is not None:
                                        new_step["spacing"] = max(0.0, float(spc))
                            elif t == "ACTION_ANIM":
                                tg = (step_fields.get("target") or "").strip()
                                if tg:
                                    new_step["target"] = tg
                                an = (step_fields.get("anim") or "").strip()
                                if an:
                                    new_step["anim"] = an
                                md = (step_fields.get("mode") or "once").strip().lower()
                                if md in ("once", "hold"):
                                    new_step["mode"] = md
                                rel = (step_fields.get("release") or "idle").strip().lower()
                                if rel in ("idle", "stop"):
                                    new_step["release"] = rel
                                v = parse_float(step_fields.get("val"), None)
                                if v is not None:
                                    new_step["val"] = float(v)
                                bl = parse_bool(step_fields.get("loop"))
                                if bl is not None:
                                    new_step["loop"] = bl
                                bw = parse_bool(step_fields.get("wait"))
                                if bw is not None:
                                    new_step["wait"] = bw
                                dr = (step_fields.get("dir") or "").strip()
                                if dr:
                                    new_step["dir"] = dr
                                hj = parse_float(step_fields.get("height"), None)
                                if hj is not None:
                                    new_step["height"] = max(0.0, min(4000.0, float(hj)))
                                if parse_bool(step_fields.get("persist")) is True:
                                    new_step["persist"] = True
                            elif t == "BEHAVIOR":
                                tg = (step_fields.get("target") or "").strip()
                                if tg:
                                    new_step["target"] = tg
                                beh = (step_fields.get("behavior") or "").strip()
                                if beh:
                                    new_step["behavior"] = beh
                                rad = parse_float(step_fields.get("radius"), None)
                                if rad is not None:
                                    new_step["radius"] = max(0.0, rad)
                                iv = parse_float(step_fields.get("interval_ms"), None)
                                if iv is not None:
                                    new_step["interval_ms"] = int(max(0, round(iv)))
                                if parse_bool(step_fields.get("persist")) is True:
                                    new_step["persist"] = True
                                trv_b = parse_bool(step_fields.get("travel"))
                                if trv_b is True:
                                    new_step["travel"] = True
                                elif trv_b is False and str(step_fields.get("travel") or "").strip():
                                    new_step["travel"] = False
                            elif t == "TUNE":
                                if step_fields.get("target"):
                                    new_step["target"] = step_fields.get("target")
                                stv = parse_float(step_fields.get("sprite_tilt"), None)
                                if stv is not None:
                                    new_step["sprite_tilt"] = max(0.0, min(1.0, stv))
                                h_pl = parse_float(step_fields.get("height"), None)
                                if h_pl is not None:
                                    new_step["height"] = max(0.0, min(4000.0, h_pl))
                                ys = (step_fields.get("ysort") or "").strip()
                                if ys:
                                    new_step["ysort"] = ys
                                ly = parse_float(step_fields.get("layer"), None)
                                if ly is not None:
                                    new_step["layer"] = int(round(ly))
                                bv = parse_bool(step_fields.get("visible"))
                                if bv is not None:
                                    new_step["visible"] = bv
                                av = parse_float(step_fields.get("alpha"), None)
                                if av is not None:
                                    new_step["alpha"] = int(max(0, min(255, int(round(av)))))
                                hfs = parse_bool(step_fields.get("hide_feet_shadow"))
                                if hfs is not None:
                                    new_step["hide_feet_shadow"] = hfs
                            elif t == "SAY":
                                if step_fields.get("who"):
                                    new_step["who"] = step_fields.get("who")
                                sn = parse_bool(step_fields.get("show_name"))
                                if sn is not None:
                                    new_step["show_name"] = sn
                                new_step["text"] = step_fields.get("text", "")
                                if step_fields.get("voice"):
                                    new_step["voice"] = step_fields.get("voice")
                                b = parse_bool(step_fields.get("auto"))
                                if b is not None:
                                    new_step["auto"] = b
                                v = parse_float(step_fields.get("val"), None)
                                if v is not None:
                                    new_step["val"] = v
                                bb_raw = (step_fields.get("bubble") or "").strip()
                                if bb_raw:
                                    # true/false 불리언 또는 .../!!!/???/^^/ㅠㅠ 세트 토큰
                                    bb_bool = parse_bool(bb_raw)
                                    if bb_bool is not None and bb_raw.strip().lower() in (
                                        "0",
                                        "1",
                                        "true",
                                        "false",
                                        "t",
                                        "f",
                                        "yes",
                                        "no",
                                        "y",
                                        "n",
                                        "on",
                                        "off",
                                    ):
                                        new_step["bubble"] = bb_bool
                                    else:
                                        new_step["bubble"] = bb_raw
                                bbt = (step_fields.get("bubble_target") or "").strip()
                                if bbt:
                                    new_step["bubble_target"] = bbt
                            elif t == "NOTICE":
                                nm = (step_fields.get("name") or "").strip()
                                if nm:
                                    new_step["name"] = nm
                                new_step["text"] = step_fields.get("text", "")
                                b = parse_bool(step_fields.get("auto"))
                                if b is not None:
                                    new_step["auto"] = b
                                v = parse_float(step_fields.get("val"), None)
                                if v is not None:
                                    new_step["val"] = v
                            elif t == "EMOTE":
                                act = (step_fields.get("action") or "show").strip().lower()
                                if act in ("clear", "remove", "hide", "off"):
                                    new_step["action"] = "clear"
                                else:
                                    new_step["action"] = "show"
                                    bb_raw = (step_fields.get("bubble") or step_fields.get("emotion") or "").strip()
                                    if not bb_raw:
                                        bb_raw = "..."
                                    new_step["bubble"] = bb_raw
                                    tg = (step_fields.get("target") or "").strip()
                                    if tg:
                                        new_step["target"] = tg
                                    v = parse_float(step_fields.get("val"), None)
                                    if v is None:
                                        v = parse_float(step_fields.get("duration_sec"), None)
                                    if v is None:
                                        v = parse_float(step_fields.get("hold_last_sec"), None)
                                    if v is not None:
                                        new_step["val"] = max(0.0, min(120.0, float(v)))
                            elif t == "EVT_STOP_BEGIN":
                                act = (step_fields.get("action") or "end").strip().lower()
                                if act in ("end", "break_loop", "lock"):
                                    new_step["action"] = act
                            elif t == "EVT_STOP_END":
                                pass
                            elif t in ("WAIT", "INTERVAL"):
                                v = parse_float(step_fields.get("val"), 0)
                                new_step["val"] = v
                            elif t == "ZOOM":
                                built = build_step_from_editor_fields(step_fields, t)
                                if built:
                                    new_step = built
                            elif t in ("FADEIN", "FADEOUT"):
                                v = parse_float(step_fields.get("val"), 0)
                                new_step["val"] = v
                                col = (step_fields.get("color") or "").strip()
                                if col:
                                    new_step["color"] = col
                            elif t == "PLAYER_VISIBLE":
                                v = parse_float(step_fields.get("val"), 0)
                                new_step["val"] = v
                            elif t == "CURSOR_VISIBLE":
                                v = parse_float(step_fields.get("val"), 0)
                                new_step["val"] = v
                                if parse_bool(step_fields.get("persist")) is True:
                                    new_step["persist"] = True
                            elif t == "GAME_EXIT_BUTTON":
                                v_raw = (step_fields.get("val") or "").strip()
                                if v_raw != "":
                                    new_step["val"] = v_raw
                                p_raw = (step_fields.get("persist") or "").strip()
                                if p_raw:
                                    new_step["persist"] = p_raw
                            elif t == "GAME_DEBUG_BUTTON":
                                v_raw = (step_fields.get("val") or "").strip()
                                if v_raw != "":
                                    new_step["val"] = v_raw
                                p_raw = (step_fields.get("persist") or "").strip()
                                if p_raw:
                                    new_step["persist"] = p_raw
                            elif t == "GAME_OPTIONS_BUTTON":
                                v_raw = (step_fields.get("val") or "").strip()
                                if v_raw != "":
                                    new_step["val"] = v_raw
                                p_raw = (step_fields.get("persist") or "").strip()
                                if p_raw:
                                    new_step["persist"] = p_raw
                            elif t in ("FOLLOW_START", "FOLLOW_STOP"):
                                built = build_step_from_editor_fields(step_fields, t)
                                if built:
                                    new_step = built
                            elif t == "EFFECT":
                                if step_fields.get("name"):
                                    new_step["name"] = step_fields.get("name")
                                if step_fields.get("target"):
                                    new_step["target"] = step_fields.get("target")
                                if step_fields.get("anchor"):
                                    new_step["anchor"] = step_fields.get("anchor")
                                p = pos_pair()
                                if p is not None:
                                    new_step["pos"] = p
                                b = parse_bool(step_fields.get("loop"))
                                if b is not None:
                                    new_step["loop"] = b
                                if step_fields.get("action"):
                                    new_step["action"] = step_fields.get("action")
                            elif t == "ANIM_ONCE":
                                if step_fields.get("name"):
                                    new_step["name"] = step_fields.get("name")
                                extras = _parse_waypoints_semicolon(step_fields.get("waypoints"))
                                p = pos_pair()
                                if p is not None:
                                    pts = [[int(p[0]), int(p[1])]] + [
                                        [int(round(ax)), int(round(ay))] for ax, ay in extras
                                    ]
                                elif extras:
                                    pts = [[int(round(ax)), int(round(ay))] for ax, ay in extras]
                                else:
                                    pts = []
                                if len(pts) == 1:
                                    new_step["pos"] = pts[0]
                                elif len(pts) > 1:
                                    new_step["pos"] = pts
                                fm = parse_float(step_fields.get("frame_ms"), None)
                                if fm is not None:
                                    new_step["frame_ms"] = max(16, int(round(fm)))
                                sp = parse_float(step_fields.get("speed"), None)
                                if sp is not None and sp > 0.0:
                                    new_step["speed"] = sp
                                bw = parse_bool(step_fields.get("wait"))
                                if bw is not None:
                                    new_step["wait"] = bw
                            elif t == "CARRY":
                                act = (step_fields.get("action") or "pick").strip().lower()
                                if act:
                                    new_step["action"] = act
                                h = (step_fields.get("holder") or "").strip()
                                if h:
                                    new_step["holder"] = h
                                tg = (step_fields.get("target") or "").strip()
                                if tg:
                                    new_step["target"] = tg
                                p = pos_pair()
                                if p is not None:
                                    new_step["pos"] = p
                                bw = parse_bool(step_fields.get("wait"))
                                if bw is not None:
                                    new_step["wait"] = bw
                            elif t == "CHANGE":
                                tg = (step_fields.get("target") or "").strip()
                                if tg:
                                    new_step["target"] = tg
                                to_k = (step_fields.get("to") or "").strip()
                                if to_k:
                                    new_step["to"] = to_k
                                sp = (step_fields.get("speed") or "").strip()
                                if sp:
                                    try:
                                        sv = float(sp)
                                        if sv > 0:
                                            new_step["speed"] = sv
                                    except ValueError:
                                        pass
                                fd = (step_fields.get("fade") or "").strip()
                                if fd:
                                    try:
                                        fv = float(fd)
                                        if fv > 0:
                                            new_step["fade"] = fv
                                    except ValueError:
                                        pass
                                if parse_bool(step_fields.get("persist")) is True:
                                    new_step["persist"] = True
                            elif t == "CONDITION":
                                chain = str(step_fields.get("cond_chain") or "if").strip().lower()
                                if chain == "elif":
                                    new_step["elif"] = True
                                elif chain == "else":
                                    new_step["else"] = True
                                cond = (step_fields.get("condition") or "").strip()
                                if not cond:
                                    cond = _editor_join_condition_parts(
                                        step_fields.get("var"),
                                        step_fields.get("cond_op") or step_fields.get("op"),
                                        step_fields.get("cond_val"),
                                    )
                                if cond:
                                    new_step["condition"] = cond
                                else:
                                    # 구형 var+op 호환
                                    var = (step_fields.get("var") or "").strip()
                                    op = (step_fields.get("op") or "").strip()
                                    if var and op:
                                        new_step["var"] = var
                                        new_step["op"] = op
                            elif t == "CONDITION_SKIP":
                                pass
                            elif t == "RESULT":
                                patch = _editor_build_result_patch_from_fields(step_fields)
                                for pk, pv in patch.items():
                                    new_step[pk] = pv
                                rs = str(step_fields.get("res_session") or "").strip().lower()
                                if rs in ("1", "true", "yes", "on"):
                                    new_step["session"] = True
                            elif t == "SCREEN":
                                if step_fields.get("picture"):
                                    new_step["picture"] = step_fields.get("picture")
                                if step_fields.get("music"):
                                    new_step["music"] = step_fields.get("music")
                                if step_fields.get("transition"):
                                    new_step["transition"] = step_fields.get("transition")
                                if step_fields.get("text"):
                                    new_step["text"] = step_fields.get("text")
                                b = parse_bool(step_fields.get("auto"))
                                if b is not None:
                                    new_step["auto"] = b
                                v = parse_float(step_fields.get("val"), None)
                                if v is not None:
                                    new_step["val"] = v
                                if step_fields.get("action"):
                                    new_step["action"] = step_fields.get("action")
                            elif t == "MUSIC_PLAY":
                                if step_fields.get("music"):
                                    new_step["music"] = step_fields.get("music")
                                fi = parse_float(step_fields.get("fade_in"), None)
                                if fi is not None:
                                    new_step["fade_in"] = fi
                                b = parse_bool(step_fields.get("loop"))
                                if b is not None:
                                    new_step["loop"] = b
                                bq = parse_bool(step_fields.get("queue"))
                                if bq is not None:
                                    new_step["queue"] = bq
                                vol = parse_float(step_fields.get("volume"), None)
                                if vol is not None:
                                    new_step["volume"] = vol
                                bp = parse_bool(step_fields.get("persist"))
                                if bp is True:
                                    new_step["persist"] = True
                                elif bp is False and str(step_fields.get("persist") or "").strip():
                                    new_step["persist"] = False
                            elif t == "MUSIC_STOP":
                                fo = parse_float(step_fields.get("fade_out"), None)
                                if fo is not None:
                                    new_step["fade_out"] = fo
                                bp = parse_bool(step_fields.get("persist"))
                                if bp is True:
                                    new_step["persist"] = True
                                elif bp is False and str(step_fields.get("persist") or "").strip():
                                    new_step["persist"] = False
                            elif t == "MUSIC_END":
                                bp = parse_bool(step_fields.get("persist"))
                                if bp is True:
                                    new_step["persist"] = True
                                elif bp is False and str(step_fields.get("persist") or "").strip():
                                    new_step["persist"] = False
                            elif t in ("MUSIC_PAUSE", "MUSIC_RESUME"):
                                pass
                            elif t == "TILT":
                                built = build_step_from_editor_fields(step_fields, t)
                                if built:
                                    new_step = built
                            elif t == "SHEAR":
                                built = build_step_from_editor_fields(step_fields, t)
                                if built:
                                    new_step = built
                            elif t == "3D_ROTATE":
                                built = build_step_from_editor_fields(step_fields, t)
                                if built:
                                    new_step = built
                            elif t == "SCREEN_FX":
                                sk = _screen_fx_tab_kind(step_fields)
                                new_step["kind"] = sk
                                bo = parse_bool(step_fields.get("fx_on"))
                                new_step["on"] = True if bo is None else bo
                                if sk == "cloud":
                                    if step_fields.get("fx_dir"):
                                        new_step["dir"] = str(step_fields.get("fx_dir"))
                                    sp = parse_float(step_fields.get("fx_speed"), None)
                                    if sp is not None:
                                        new_step["speed"] = float(sp)
                                    fr = parse_float(step_fields.get("fx_freq"), None)
                                    if fr is not None:
                                        new_step["freq"] = float(fr)
                                    gc = parse_float(step_fields.get("fx_grid_cell"), None)
                                    if gc is not None:
                                        new_step["grid_cell"] = float(gc)
                                    gj = parse_float(step_fields.get("fx_grid_jitter"), None)
                                    if gj is not None:
                                        new_step["grid_jitter"] = float(gj)
                                    gm = parse_float(step_fields.get("fx_grid_max"), None)
                                    if gm is not None:
                                        new_step["grid_max"] = int(gm)
                                elif sk == "flash":
                                    sm = (step_fields.get("sfx_mode") or "pulse").strip().lower()
                                    if sm:
                                        new_step["mode"] = sm
                                    sc = (step_fields.get("sfx_color") or "").strip()
                                    if sc:
                                        new_step["color"] = sc
                                    al = parse_float(step_fields.get("sfx_alpha"), None)
                                    if al is not None:
                                        new_step["alpha"] = int(al)
                                    cy = parse_float(step_fields.get("sfx_cycle_sec"), None)
                                    if cy is not None:
                                        new_step["cycle_sec"] = float(cy)
                                elif sk == "shake":
                                    ap = parse_float(step_fields.get("sfx_amp"), None)
                                    if ap is not None:
                                        new_step["amp_px"] = float(ap)
                                    fq = parse_float(step_fields.get("sfx_freq"), None)
                                    if fq is not None:
                                        new_step["freq_hz"] = float(fq)
                                elif sk == "rain":
                                    dn = parse_float(step_fields.get("sfx_rain_density"), None)
                                    if dn is not None:
                                        new_step["density"] = float(dn)
                                    sp = parse_float(step_fields.get("sfx_rain_speed"), None)
                                    if sp is not None:
                                        new_step["speed"] = float(sp)
                                    ag = parse_float(step_fields.get("sfx_rain_angle"), None)
                                    if ag is not None:
                                        new_step["angle"] = float(ag)
                                    dl = parse_float(step_fields.get("sfx_rain_len"), None)
                                    if dl is not None:
                                        new_step["drop_len"] = int(dl)
                                    al = parse_float(step_fields.get("sfx_rain_alpha"), None)
                                    if al is not None:
                                        new_step["alpha"] = int(al)
                                    rc = (step_fields.get("sfx_rain_color") or "").strip()
                                    if rc:
                                        new_step["color"] = rc
                                elif sk == "vignette":
                                    st = parse_float(step_fields.get("sfx_vignette_strength"), None)
                                    if st is not None:
                                        new_step["strength"] = float(st)
                                    sz = parse_float(step_fields.get("sfx_vignette_size"), None)
                                    if sz is not None:
                                        new_step["size"] = float(sz)
                                    sf = parse_float(step_fields.get("sfx_vignette_softness"), None)
                                    if sf is not None:
                                        new_step["softness"] = float(sf)
                                    vc = (step_fields.get("sfx_vignette_color") or "").strip()
                                    if vc:
                                        new_step["color"] = vc
                                elif sk == "tone":
                                    tp = (step_fields.get("sfx_tone_preset") or "warm").strip().lower()
                                    if tp:
                                        new_step["preset"] = tp
                                    ts = parse_float(step_fields.get("sfx_tone_strength"), None)
                                    if ts is not None:
                                        new_step["strength"] = float(ts)
                                    tc = (step_fields.get("sfx_tone_color") or "").strip()
                                    if tc:
                                        new_step["color"] = tc
                            elif t == "ENTITY_FX":
                                tg = (step_fields.get("target") or "").strip()
                                if tg:
                                    new_step["target"] = tg
                                em = (step_fields.get("efx_mode") or "pulse").strip().lower()
                                if em:
                                    new_step["mode"] = em
                                ea = (step_fields.get("efx_action") or "start").strip().lower()
                                if ea:
                                    new_step["action"] = ea
                                ec = (step_fields.get("efx_color") or "").strip()
                                if ec:
                                    new_step["color"] = ec
                                al = parse_float(step_fields.get("efx_alpha"), None)
                                if al is not None:
                                    new_step["alpha"] = int(al)
                                cy = parse_float(step_fields.get("efx_cycle_sec"), None)
                                if cy is not None:
                                    new_step["cycle_sec"] = float(cy)
                                zm = parse_float(step_fields.get("efx_zoom"), None)
                                if zm is not None:
                                    new_step["zoom"] = float(zm)
                                if parse_bool(step_fields.get("efx_persist")):
                                    new_step["persist"] = True
                            elif t == "OVERLAY_UI":
                                act = (step_fields.get("action") or "show").strip().lower()
                                new_step["action"] = act
                                dl = parse_float(step_fields.get("delay"), None)
                                if dl is not None and float(dl) > 0.0:
                                    new_step["delay"] = float(dl)
                                if act == "remove":
                                    oid = (step_fields.get("overlay_id") or "").strip()
                                    if oid:
                                        new_step["overlay_id"] = oid
                                    di = parse_float(step_fields.get("disappear"), None)
                                    if di is not None:
                                        new_step["disappear"] = float(di)
                                else:
                                    new_step["content"] = (step_fields.get("content") or "text").strip().lower()
                                    if new_step["content"] == "image":
                                        ob = (step_fields.get("object") or "").strip()
                                        if ob:
                                            new_step["object"] = ob
                                    else:
                                        new_step["text"] = step_fields.get("text") or ""
                                        fk = (step_fields.get("font") or "default").strip()
                                        if fk:
                                            new_step["font"] = fk
                                        sz = parse_float(step_fields.get("size"), None)
                                        if sz is not None:
                                            new_step["size"] = int(sz)
                                        col = (step_fields.get("color") or "").strip()
                                        if col:
                                            new_step["color"] = col
                                    oid = (step_fields.get("overlay_id") or "").strip()
                                    if oid:
                                        new_step["overlay_id"] = oid
                                    new_step["anchor"] = (step_fields.get("anchor") or "center").strip()
                                    mxx = parse_float(step_fields.get("margin_x"), None)
                                    myy = parse_float(step_fields.get("margin_y"), None)
                                    if mxx is not None:
                                        new_step["margin_x"] = int(mxx)
                                    if myy is not None:
                                        new_step["margin_y"] = int(myy)
                                    new_step["mode"] = (step_fields.get("mode") or "fade").strip().lower()
                                    new_step["scroll_enter"] = (step_fields.get("scroll_enter") or "left").strip().lower()
                                    ap = parse_float(step_fields.get("appear"), None)
                                    if ap is not None:
                                        new_step["appear"] = float(ap)
                                    ho = parse_float(step_fields.get("hold"), None)
                                    if ho is not None:
                                        new_step["hold"] = float(ho)
                                    di = parse_float(step_fields.get("disappear"), None)
                                    if di is not None:
                                        new_step["disappear"] = float(di)
                                    if parse_bool(step_fields.get("hold_forever")) is True:
                                        new_step["hold_forever"] = True
                                    if parse_bool(step_fields.get("persist")) is True:
                                        new_step["persist"] = True
                            elif t == "CALL_EVENT":
                                tg = (step_fields.get("target") or "").strip()
                                if tg:
                                    new_step["target"] = tg
                            elif t == "DEV_CMD":
                                dc = (step_fields.get("dev_cmd") or "").strip()
                                if dc:
                                    new_step["cmd"] = dc
                            elif t == "CAMERA":
                                if step_fields.get("cam_mode"):
                                    new_step["mode"] = str(step_fields.get("cam_mode")).strip()
                                cs = (step_fields.get("cam_slot") or "").strip()
                                if cs:
                                    new_step["slot"] = cs
                                if step_fields.get("cam_target"):
                                    new_step["target"] = str(step_fields.get("cam_target")).strip()
                                cx = parse_float(step_fields.get("cam_x"), None)
                                cy = parse_float(step_fields.get("cam_y"), None)
                                if cx is not None:
                                    new_step["x"] = float(cx)
                                if cy is not None:
                                    new_step["y"] = float(cy)
                                bs = parse_bool(step_fields.get("cam_smooth"))
                                if bs is not None:
                                    new_step["smooth"] = bs
                                cd = parse_float(step_fields.get("cam_duration_sec"), None)
                                if cd is not None:
                                    new_step["duration_sec"] = max(0.0, float(cd))
                                cl = parse_float(step_fields.get("cam_lerp"), None)
                                if cl is not None:
                                    new_step["lerp"] = float(cl)
                            elif t == "SELECTBOX":
                                # 질문 / 이름
                                q = (step_fields.get("text") or step_fields.get("question") or "").strip()
                                if q:
                                    new_step["text"] = q
                                nm = (step_fields.get("name") or "").strip()
                                if nm:
                                    new_step["name"] = nm
                                # 버튼 글자
                                yt = (step_fields.get("yes_text") or "").strip()
                                if yt:
                                    new_step["yes_text"] = yt
                                nt = (step_fields.get("no_text") or "").strip()
                                if nt:
                                    new_step["no_text"] = nt
                                # 버튼 색상
                                yc = (step_fields.get("yes_color") or "").strip()
                                if yc:
                                    new_step["yes_color"] = yc
                                nc = (step_fields.get("no_color") or "").strip()
                                if nc:
                                    new_step["no_color"] = nc
                                # 크기
                                ts = parse_float(step_fields.get("text_size"), None)
                                if ts is not None:
                                    new_step["text_size"] = int(max(6, ts))
                                bs2 = parse_float(step_fields.get("btn_size"), None)
                                if bs2 is not None:
                                    new_step["btn_size"] = int(max(6, bs2))
                                my2 = parse_float(step_fields.get("margin_y"), None)
                                if my2 is not None:
                                    new_step["margin_y"] = float(my2)
                            elif t in ("END_ROUTE_A", "END_ROUTE_B"):
                                pass  # 마커 스텝 — 저장 필드 없음

                            steps = all_events[current_event_type][current_event_id].setdefault("steps", [])
                            if step_edit_index is not None and 0 <= step_edit_index < len(steps):
                                steps[step_edit_index] = new_step
                            else:
                                if step_insert_index is None:
                                    steps.append(new_step)
                                else:
                                    steps.insert(max(0, min(len(steps), step_insert_index)), new_step)

                            flow.save_events(all_events)

                        show_step_config = False
                        step_edit_index = None
                        step_insert_index = None
                        active_step_field = None
                        step_type_dropdown_open = False
                        step_target_dropdown_open = False
                        editor_color_picker = None
                        show_step_delete_confirm = False
                        continue

                    if canc_btn.collidepoint(event.pos):
                        show_step_config = False
                        step_edit_index = None
                        step_insert_index = None
                        active_step_field = None
                        step_type_dropdown_open = False
                        step_target_dropdown_open = False
                        editor_color_picker = None
                        show_step_delete_confirm = False
                        continue

                if event.type == pygame.MOUSEMOTION and dd_drag_kind and show_step_config:
                    if dd_drag_kind == "type" and step_type_dd_ui:
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], step_type_dd_ui)
                        if sp is not None:
                            step_type_scroll = sp
                    elif dd_drag_kind == "target" and step_target_dd_ui:
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], step_target_dd_ui)
                        if sp is not None:
                            step_target_scroll = sp
                    elif dd_drag_kind == "step_body":
                        panel_r = _step_settings_panel_rect(SCREEN_W, SCREEN_H, step_fields)
                        rows_ov = _step_field_rows(step_fields.get("type", "MOVE"), step_fields)
                        b_top = _step_config_body_top(panel_r, step_fields)
                        b_r, s_r, _mx, ch0 = _step_overlay_body_geometry(panel_r, rows_ov, body_top=b_top)
                        ui_b = _step_overlay_scrollbar_layout(s_r, b_r.height, ch0, step_body_scroll)
                        sp = _editor_scroll_px_from_sb_my(event.pos[1], ui_b)
                        if sp is not None:
                            step_body_scroll = sp

                if event.type == pygame.MOUSEBUTTONUP and dd_drag_kind:
                    dd_drag_kind = None
                    continue

                if event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        if show_step_delete_confirm:
                            show_step_delete_confirm = False
                        elif editor_color_picker is not None:
                            editor_color_picker = None
                        elif step_target_dropdown_open:
                            step_target_dropdown_open = False
                        else:
                            show_step_config = False
                            step_edit_index = None
                            step_insert_index = None
                            active_step_field = None
                            step_type_dropdown_open = False
                            step_target_dropdown_open = False
                            editor_color_picker = None
                    elif active_step_field:
                        if event.key == pygame.K_RETURN:
                            active_step_field = None
                        elif _te_key_store(step_fields, active_step_field, event):
                            pass
                continue














            if event.type == pygame.VIDEORESIZE:
                # 창의 너비와 높이 업데이트
                SCREEN_W, SCREEN_H = event.w, event.h
                screen = pygame.display.set_mode((SCREEN_W, SCREEN_H), pygame.RESIZABLE)

                # 핵심: 중앙 작업창 너비·높이 재계산 (양쪽 사이드바 너비는 고정)
                map_area_w = SCREEN_W - sidebar_w - right_sidebar_w
                map_view_h = _editor_map_view_h(SCREEN_H, TOP_BAR_H)
            

















            if event.type == pygame.MOUSEBUTTONDOWN:
                # 휠(버튼 4/5): 일부 환경에서 MOUSEWHEEL 대신 들어옴 → 스크롤만, 선택 없음
                # 상단 맵 탭 바: 가로 슬라이드
                if event.button in (4, 5) and 0 <= my < TOP_BAR_H and sidebar_w < mx < SCREEN_W - right_panel_w:
                    _mt = map_tab_bar_ui or {}
                    _strip = _mt.get("strip_rect")
                    if _strip is not None and _strip.collidepoint(mx, my) and int(_mt.get("max_scroll") or 0) > 0:
                        _step = EDITOR_MAP_TAB_SCROLL_STEP
                        if event.button == 4:
                            map_tab_scroll_x = max(0, int(map_tab_scroll_x) - _step)
                        else:
                            map_tab_scroll_x = min(
                                int(_mt.get("max_scroll") or 0),
                                int(map_tab_scroll_x) + _step,
                            )
                        continue
                if event.button in (4, 5) and my > TOP_BAR_H:
                    _wheel_dy = EDITOR_SIDEBAR_WHEEL_STEP if event.button == 4 else -EDITOR_SIDEBAR_WHEEL_STEP
                    if mx < sidebar_w:
                        _lt, _lch = _editor_left_list_metrics(
                            edit_mode,
                            map_tool,
                            map_id,
                            objs,
                            npcs,
                            flow,
                            all_events,
                            LINE_H,
                            TOP_BAR_H,
                            EVENT_LIST_START_Y,
                            left_placed_collapsed,
                            flow_entity_entries=flow_entity_entries,
                            flow_placed_collapsed=flow_placed_collapsed,
                            baseball_tool=str(baseball_ed.get("tool") or "ZONES"),
                            racing_state=racing_ed,
                        )
                        scroll_y_left = _sidebar_scroll_clamp(
                            scroll_y_left + _wheel_dy, _lch, _lt, sidebar_list_bottom
                        )
                        continue
                    if mx > SCREEN_W - right_panel_w:
                        if edit_mode == "MAP":
                            _rt = _editor_right_map_list_top()
                            _rch = _editor_right_map_content_height(
                                categories, LINE_H, right_asset_collapsed
                            )
                            _vb_wheel = _editor_right_sidebar_view_bottom(
                                screen_h=SCREEN_H,
                                edit_mode=edit_mode,
                                map_tool=map_tool,
                                selected_nodes=selected_nodes,
                                sidebar_w=sidebar_w,
                                event_preview_sel=event_preview_sel,
                            )
                            scroll_y_right = _sidebar_scroll_clamp(
                                scroll_y_right + _wheel_dy, _rch, _rt, _vb_wheel
                            )
                        elif current_event_id and current_event_type:
                            _steps = all_events[current_event_type][current_event_id].get(
                                "steps", []
                            )
                            scroll_y_steps = _sidebar_scroll_clamp(
                                scroll_y_steps + _wheel_dy,
                                len(_steps) * LINE_H + 40,
                                EDITOR_RIGHT_STEPS_TOP,
                                sidebar_list_bottom,
                            )
                        continue

                # 좌·우 사이드바 스크롤바 (리스트 클릭보다 먼저)
                if (
                    event.button == 1
                    and _editor_sidebar_list_tooltip_ok(
                        show_event_config,
                        show_zone_config,
                        show_bgzone_config,
                        show_step_config,
                        show_multi_delete_confirm,
                    )
                    and my > TOP_BAR_H
                ):
                    if mx < sidebar_w:
                        _lt, _lch = _editor_left_list_metrics(
                            edit_mode,
                            map_tool,
                            map_id,
                            objs,
                            npcs,
                            flow,
                            all_events,
                            LINE_H,
                            TOP_BAR_H,
                            EVENT_LIST_START_Y,
                            left_placed_collapsed,
                            flow_entity_entries=flow_entity_entries,
                            flow_placed_collapsed=flow_placed_collapsed,
                            baseball_tool=str(baseball_ed.get("tool") or "ZONES"),
                            racing_state=racing_ed,
                        )
                        scroll_y_left = _sidebar_scroll_clamp(scroll_y_left, _lch, _lt, sidebar_list_bottom)
                        _sb = _sidebar_sb_rect(0, sidebar_w, _lt, sidebar_list_bottom)
                        _ui = _step_overlay_scrollbar_layout(
                            _sb, SCREEN_H - _lt, _lch, -scroll_y_left
                        )
                        if int(_ui.get("max_scroll") or 0) > 0:
                            _th, _tr = _ui.get("thumb"), _ui.get("track")
                            if (_th and _th.collidepoint(mx, my)) or (_tr and _tr.collidepoint(mx, my)):
                                sidebar_left_sb_drag = True
                                _ns = _sidebar_sb_scroll_from_my(my, _ui)
                                if _ns is not None:
                                    scroll_y_left = _ns
                                continue
                    elif mx > SCREEN_W - right_panel_w:
                        if edit_mode == "MAP":
                            _rt = _editor_right_map_list_top()
                            _rch = _editor_right_map_content_height(
                                categories, LINE_H, right_asset_collapsed
                            )
                            _vb_sb = _editor_right_sidebar_view_bottom(
                                screen_h=SCREEN_H,
                                edit_mode=edit_mode,
                                map_tool=map_tool,
                                selected_nodes=selected_nodes,
                                sidebar_w=sidebar_w,
                                event_preview_sel=event_preview_sel,
                            )
                            scroll_y_right = _sidebar_scroll_clamp(
                                scroll_y_right, _rch, _rt, _vb_sb
                            )
                            _sb = _sidebar_sb_rect(
                                SCREEN_W - right_panel_w, right_sidebar_w, _rt, _vb_sb
                            )
                            _ui = _step_overlay_scrollbar_layout(
                                _sb, _vb_sb - _rt, _rch, -scroll_y_right
                            )
                        elif current_event_id and current_event_type:
                            _steps = all_events[current_event_type][current_event_id].get("steps", [])
                            _rt, _rch = EDITOR_RIGHT_STEPS_TOP, len(_steps) * LINE_H + 40
                            scroll_y_steps = _sidebar_scroll_clamp(
                                scroll_y_steps, _rch, _rt, sidebar_list_bottom
                            )
                            _sb = _sidebar_sb_rect(
                                SCREEN_W - right_panel_w, right_sidebar_w, _rt, sidebar_list_bottom
                            )
                            _ui = _step_overlay_scrollbar_layout(
                                _sb, sidebar_list_bottom - _rt, _rch, -scroll_y_steps
                            )
                        else:
                            _ui = None
                        if _ui and int(_ui.get("max_scroll") or 0) > 0:
                            _th, _tr = _ui.get("thumb"), _ui.get("track")
                            if (_th and _th.collidepoint(mx, my)) or (_tr and _tr.collidepoint(mx, my)):
                                sidebar_right_sb_drag = True
                                _ns = _sidebar_sb_scroll_from_my(my, _ui)
                                if _ns is not None:
                                    if edit_mode == "MAP":
                                        scroll_y_right = _ns
                                    else:
                                        scroll_y_steps = _ns
                                continue

                # [1-1. 상단 모드 전환 바 클릭 — MAP / EVENT / FLOW / BASEBALL / RACING]
                if event.button == 1 and 0 < my < TOP_BAR_H and 0 < mx < sidebar_w:
                    new_mode = bb_ed.mode_from_click(my, TOP_BAR_H)
                    if new_mode:
                        edit_mode = new_mode
                        if edit_mode == "FLOW":
                            flow_scroll_x = 0
                            flow_scroll_y = 0
                            scroll_y_left = 0
                            _flow_refresh_entity_list()
                        if edit_mode == "BASEBALL":
                            baseball_ed["settings_fields"] = bb_ed.load_settings_fields(flow, map_id)
                        if edit_mode == "RACING":
                            rc_ed.on_map_switch(racing_ed, flow, map_id)

                # [FLOW] 뒤로 가기·차트 노드 클릭 (좌측 변수 리스트는 아래 [2]에서 처리)
                elif (
                    event.button == 1
                    and edit_mode == "FLOW"
                    and (
                        (flow_back_btn is not None and flow_back_btn.collidepoint(mx, my))
                        or (
                            sidebar_w < mx < SCREEN_W - right_panel_w
                            and my > TOP_BAR_H
                        )
                    )
                ):
                    if (
                        flow_back_btn is not None
                        and flow_back_btn.collidepoint(mx, my)
                    ):
                        show_event_config = False
                        show_zone_config = False
                        show_bgzone_config = False
                        show_step_config = False
                        close_all_char_modals()
                        flow_opened_settings = False
                        continue
                    if sidebar_w < mx < SCREEN_W - right_panel_w and my > TOP_BAR_H:
                        flow_lx = mx - sidebar_w + flow_scroll_x
                        flow_ly = my - TOP_BAR_H + flow_scroll_y
                        for hb in flow_hit_boxes:
                            if not hb.get("rect") or not hb["rect"].collidepoint(flow_lx, flow_ly):
                                continue
                            flow_opened_settings = True
                            act = hb.get("action")
                            if act == "event":
                                eid = str(hb.get("event_id") or "")
                                sec = str(hb.get("section") or "")
                                if not sec:
                                    for cat in EDITOR_EVENT_SECTIONS:
                                        if eid in all_events.get(cat, {}):
                                            sec = cat
                                            break
                                if sec and eid in all_events.get(sec, {}):
                                    edata = all_events[sec][eid]
                                    show_event_config = True
                                    event_modal_scroll = 0
                                    event_modal_dd_open = False
                                    config_target_id = eid
                                    input_fields = _editor_fill_event_settings_from_edata(
                                        sec, eid, edata
                                    )
                                    current_event_id = eid
                                    current_event_type = sec
                            elif act == "entity":
                                ent = str(hb.get("entity") or "")
                                _editor_flow_open_entity_modal(
                                    ent,
                                    hb.get("entity_kind"),
                                    on_map=bool(hb.get("on_map")),
                                    objs=objs,
                                    npcs=npcs,
                                )
                            elif act == "binding":
                                ent = str(hb.get("entity") or "")
                                _editor_flow_open_entity_modal(
                                    ent,
                                    hb.get("entity_kind"),
                                    on_map=bool(hb.get("on_map")),
                                    objs=objs,
                                    npcs=npcs,
                                )
                            elif act == "zone":
                                zi = hb.get("zone_index")
                                if zi is not None:
                                    _open_zone_config_at(zi)
                            break
                        continue

                # [1. 상단 맵 바 클릭]
                elif event.button == 1 and 0 < my < TOP_BAR_H and sidebar_w < mx < SCREEN_W - right_panel_w:
                    if export_map_btn.collidepoint(mx, my):
                        trigger_map_png_export()
                        continue
                    if font_settings_btn.collidepoint(mx, my):
                        font_ed.open_modal(font_ed_state)
                        continue
                    if dialog_mgr_btn.collidepoint(mx, my):
                        if font_ed_state.get("show"):
                            font_ed_state["show"] = False
                        show_step_config = False
                        active_step_field = None
                        dlg_ed.open_modal(dlg_ed_state, all_events)
                        continue
                    if studio_btn.collidepoint(mx, my):
                        _open_studio_from_editor()
                        continue
                    if merge_obj_btn.collidepoint(mx, my):
                        only_objs = [o for o in selected_nodes if o in objs]
                        if edit_mode == "MAP" and map_tool == "OBJECTS" and only_objs and len(only_objs) == len(selected_nodes):
                            base_name = only_objs[0].name if len(only_objs) == 1 else f"merged_{len(only_objs)}"
                            try:
                                cat0 = str(OBJ_ASSETS.get(only_objs[0].name, {}).get("category") or "건축물류")
                            except Exception:
                                cat0 = "건축물류"
                            try:
                                layer0 = str(int(getattr(only_objs[0], "layer", 0) or 0))
                            except Exception:
                                layer0 = "0"
                            obj_merge_fields = {
                                "name": base_name,
                                "category": cat0,
                                "type": "item",
                                "layer": layer0,
                                "replace": "false",
                            }
                            obj_merge_active_field = "name"
                            obj_merge_msg = ""
                            show_obj_merge_modal = True
                        else:
                            last_export_msg = "MERGE: 오브젝트만 선택하세요"
                            last_export_msg_t = pygame.time.get_ticks()
                        continue
                    # 맵 탭 ◀▶ / 탭 클릭
                    _mt = map_tab_bar_ui or {}
                    _la = _mt.get("left_arrow")
                    _ra = _mt.get("right_arrow")
                    if _la is not None and _la.collidepoint(mx, my):
                        map_tab_scroll_x = max(
                            0, int(map_tab_scroll_x) - EDITOR_MAP_TAB_SCROLL_STEP
                        )
                        continue
                    if _ra is not None and _ra.collidepoint(mx, my):
                        map_tab_scroll_x = min(
                            int(_mt.get("max_scroll") or 0),
                            int(map_tab_scroll_x) + EDITOR_MAP_TAB_SCROLL_STEP,
                        )
                        continue
                    map_idx = _editor_map_tab_index_at(mx, my, _mt)
                    if map_idx is not None and 0 <= map_idx < len(map_list):
                        cur_idx = map_idx
                        map_id, bg, mask, player, objs, npcs = flow.load_map(
                            save_data={"current_map": map_list[cur_idx]},
                            apply_placed=False,
                        )
                        map_baseline = _fingerprint(flow.editor_entity_snapshot(objs, npcs))
                        scaled_cache.clear()
                        _apply_view_hide_flags_to_entities()
                        bb_ed.on_map_switch(baseball_ed, flow, map_id, objs)
                        rc_ed.on_map_switch(racing_ed, flow, map_id)
                        # 맵 변경 시에도 작업창에 꽉 차도록 줌 재계산 + 카메라 중앙
                        bg_w, bg_h = bg.get_width(), bg.get_height()
                        map_area_w = SCREEN_W - sidebar_w - right_sidebar_w
                        view_h = max(1, map_view_h)
                        fit_zoom = min(map_area_w / max(1, bg_w), view_h / max(1, bg_h))
                        fit_zoom = max(min(fit_zoom, max(zoom_steps)), min(zoom_steps))
                        zoom_idx = min(range(len(zoom_steps)), key=lambda i: abs(zoom_steps[i] - fit_zoom))
                        zoom_level = zoom_steps[zoom_idx]
                        cam_x = bg_w / 2
                        _clip_w = int((_mt.get("clip") or pygame.Rect(0, 0, 0, 0)).width)
                        map_tab_scroll_x = _editor_map_tab_scroll_to_index(
                            cur_idx, _clip_w, len(map_list), map_tab_scroll_x
                        )
                        cam_y = bg_h / 2
                        _flow_refresh_entity_list()
                # [2. 좌측 리스트 클릭] (왼쪽 버튼만 — 휠은 위에서 스크롤 전용 처리)
                elif event.button == 1 and mx < sidebar_w:
                    if edit_mode == "BASEBALL" and my > TOP_BAR_H:
                        bb_tops = bb_ed.left_list_tops(
                            TOP_BAR_H, str(baseball_ed.get("tool") or "ZONES")
                        )
                        preset = bb_ed.handle_left_click(
                            baseball_ed,
                            mx,
                            my,
                            bb_tops,
                            sidebar_w,
                            objs,
                            flow,
                            map_id,
                            list_scroll=scroll_y_left,
                        )
                        if preset and preset != "settings":
                            selected_asset = preset
                            selected_nodes.clear()
                            selected_node = None
                        list_sel = baseball_ed.pop("list_select_node", None)
                        if list_sel is not None:
                            selected_nodes = [list_sel]
                            selected_node = list_sel
                        continue
                    if edit_mode == "RACING" and my > TOP_BAR_H:
                        rc_tops = rc_ed.left_list_tops(TOP_BAR_H)
                        rc_ed.handle_left_click(
                            racing_ed,
                            mx,
                            my,
                            rc_tops,
                            sidebar_w,
                            flow,
                            map_id,
                            list_scroll=scroll_y_left,
                        )
                        continue
                    if edit_mode == "MAP":
                        # MAP 모드: OBJECTS / ZONES / BGZONES / PRESENCE 토글
                        tool_w = max(40, (sidebar_w - 40) // 4)
                        tool_btn_obj = pygame.Rect(8, left_list_tops["map_tools"], tool_w, 28)
                        tool_btn_zone = pygame.Rect(tool_btn_obj.right + 4, left_list_tops["map_tools"], tool_w, 28)
                        tool_btn_bgz = pygame.Rect(tool_btn_zone.right + 4, left_list_tops["map_tools"], tool_w, 28)
                        tool_btn_pres = pygame.Rect(tool_btn_bgz.right + 4, left_list_tops["map_tools"], tool_w, 28)
                        if tool_btn_obj.collidepoint(mx, my):
                            map_tool = "OBJECTS"
                            selected_zone_idx = None
                            is_zone_dragging = False
                            selected_bgzone_idx = None
                            is_bgzone_dragging = False
                            selected_presence_idx = None
                            is_presence_dragging = False
                            box_select_start = None
                            box_select_current = None
                            continue
                        if tool_btn_zone.collidepoint(mx, my):
                            map_tool = "ZONES"
                            selected_node = None
                            selected_asset = None
                            selected_nodes.clear()
                            selected_presence_idx = None
                            is_presence_dragging = False
                            box_select_start = None
                            box_select_current = None
                            continue
                        if tool_btn_bgz.collidepoint(mx, my):
                            map_tool = "BGZONES"
                            selected_node = None
                            selected_asset = None
                            selected_nodes.clear()
                            selected_zone_idx = None
                            is_zone_dragging = False
                            selected_presence_idx = None
                            is_presence_dragging = False
                            box_select_start = None
                            box_select_current = None
                            continue
                        if tool_btn_pres.collidepoint(mx, my):
                            map_tool = "PRESENCE"
                            selected_node = None
                            selected_asset = None
                            selected_nodes.clear()
                            selected_zone_idx = None
                            is_zone_dragging = False
                            selected_bgzone_idx = None
                            is_bgzone_dragging = False
                            box_select_start = None
                            box_select_current = None
                            continue

                        # MAP: 맵 화면(틸트/쉬어) 기본값 — world_data[map].field
                        map_field_btn = pygame.Rect(
                            8, left_list_tops["map_field_btn"], sidebar_w - 16, 28
                        )
                        if map_field_btn.collidepoint(mx, my):
                            map_field_defaults_modal.open_for_map(map_id, flow.world_data)
                            continue

                        # OBJECTS: 뷰 숨김 토글 (큰것 / 선택숨김 / 칩해제)
                        if map_tool == "OBJECTS":
                            _vw = max(40, (sidebar_w - 24) // 3)
                            _vy = left_list_tops["map_zone_btn"]
                            btn_hide_big = pygame.Rect(8, _vy, _vw, 28)
                            btn_hide_sel = pygame.Rect(btn_hide_big.right + 4, _vy, _vw, 28)
                            btn_hide_clr = pygame.Rect(btn_hide_sel.right + 4, _vy, _vw, 28)
                            if btn_hide_big.collidepoint(mx, my):
                                editor_hide_large = not editor_hide_large
                                _persist_editor_view_hide()
                                continue
                            if btn_hide_sel.collidepoint(mx, my):
                                _toggle_view_hide_selected()
                                continue
                            if btn_hide_clr.collidepoint(mx, my):
                                editor_view_hidden_keys.clear()
                                editor_hide_large = False
                                for o in list(objs) + list(npcs):
                                    try:
                                        o._editor_view_hidden = False
                                    except Exception:
                                        pass
                                _persist_editor_view_hide()
                                continue

                        # MAP 모드: Add Event Box 버튼 클릭
                        add_zone_btn = pygame.Rect(8, left_list_tops["map_zone_btn"], sidebar_w - 16, 28)
                        if map_tool == "ZONES" and add_zone_btn.collidepoint(mx, my):
                            show_zone_config = True
                            zone_modal_scroll = 0
                            zone_modal_dd_open = False
                            zone_edit_idx = None
                            active_zone_field = None
                            zone_fields = _editor_zone_blank_fields()
                            continue

                        # MAP 모드: Add BG Box 버튼 클릭
                        add_bgzone_btn = pygame.Rect(8, left_list_tops["map_bgzone_btn"], sidebar_w - 16, 28)
                        if map_tool == "BGZONES" and add_bgzone_btn.collidepoint(mx, my):
                            show_bgzone_config = True
                            bgzone_modal_scroll = 0
                            bgzone_modal_dd_open = False
                            bgzone_edit_idx = None
                            active_bgzone_field = None
                            bgzone_fields = {
                                "name": "",
                                "rect": None,
                                "layer": "-50",
                                "draw_only_when_tilt": "true",
                                "update_policy": "none",
                                "sort_policy": "none",
                                "cull_margin_px": "160",
                            }
                            continue

                        # MAP 모드: Add Presence Box 버튼 클릭
                        add_presence_btn = pygame.Rect(8, left_list_tops["map_presence_btn"], sidebar_w - 16, 28)
                        if map_tool == "PRESENCE" and add_presence_btn.collidepoint(mx, my):
                            presence_zone_modal.open_new()
                            continue

                        # MAP / ZONES: 현재 맵의 이벤트 박스 목록 클릭/뷰
                        if map_tool == "ZONES":
                            zones = flow.world_data.get(map_id, {}).get("event_zones", [])
                            list_start_y = left_list_tops["map_zones"]
                            idx = (my - list_start_y - scroll_y_left) // LINE_H
                            if 0 <= idx < len(zones):
                                row_y = list_start_y + (idx * LINE_H) + scroll_y_left
                                view_btn_rect = pygame.Rect(sidebar_w - 50, row_y + 2, 44, LINE_H - 6)
                                row_rect = pygame.Rect(8, row_y, sidebar_w - 58, LINE_H)

                                if view_btn_rect.collidepoint(mx, my):
                                    # 설정창 열기 (현재 zone → fields로 풀기)
                                    z = zones[idx]
                                    zone_edit_idx = idx
                                    show_zone_config = True
                                    zone_modal_scroll = 0
                                    zone_modal_dd_open = False
                                    active_zone_field = None
                                    zone_fields = _editor_zone_fields_from_zone_dict(z)
                                    selected_zone_idx = idx
                                    is_zone_dragging = False
                                elif row_rect.collidepoint(mx, my):
                                    selected_zone_idx = idx
                                    is_zone_dragging = False
                                continue

                        # MAP / BGZONES: 현재 맵의 배경 박스 목록 클릭/뷰
                        if map_tool == "BGZONES":
                            zones = flow.world_data.get(map_id, {}).get("bg_zones", [])
                            list_start_y = left_list_tops["map_bgzones"]
                            idx = (my - list_start_y - scroll_y_left) // LINE_H
                            if 0 <= idx < len(zones):
                                row_y = list_start_y + (idx * LINE_H) + scroll_y_left
                                view_btn_rect = pygame.Rect(sidebar_w - 50, row_y + 2, 44, LINE_H - 6)
                                row_rect = pygame.Rect(8, row_y, sidebar_w - 58, LINE_H)
                                if view_btn_rect.collidepoint(mx, my):
                                    z = zones[idx]
                                    bgzone_edit_idx = idx
                                    show_bgzone_config = True
                                    bgzone_modal_scroll = 0
                                    bgzone_modal_dd_open = False
                                    active_bgzone_field = None
                                    bgzone_fields = {
                                        "name": str(z.get("name", "") or ""),
                                        "rect": list(z.get("rect")) if isinstance(z.get("rect"), (list, tuple)) else None,
                                        "layer": str(z.get("layer", -50)),
                                        "draw_only_when_tilt": str(z.get("draw_only_when_tilt", True)).lower(),
                                        "update_policy": str(z.get("update_policy", "none") or "none"),
                                        "sort_policy": str(z.get("sort_policy", "none") or "none"),
                                        "cull_margin_px": str(z.get("cull_margin_px", 160)),
                                    }
                                    selected_bgzone_idx = idx
                                    is_bgzone_dragging = False
                                elif row_rect.collidepoint(mx, my):
                                    selected_bgzone_idx = idx
                                    is_bgzone_dragging = False
                                continue

                        # MAP / PRESENCE: 체류 박스 목록 클릭/뷰
                        if map_tool == "PRESENCE":
                            zones = flow.world_data.get(map_id, {}).get("presence_zones", [])
                            list_start_y = left_list_tops["map_presences"]
                            idx = (my - list_start_y - scroll_y_left) // LINE_H
                            if 0 <= idx < len(zones):
                                row_y = list_start_y + (idx * LINE_H) + scroll_y_left
                                view_btn_rect = pygame.Rect(sidebar_w - 50, row_y + 2, 44, LINE_H - 6)
                                row_rect = pygame.Rect(8, row_y, sidebar_w - 58, LINE_H)
                                if view_btn_rect.collidepoint(mx, my):
                                    z = zones[idx]
                                    presence_zone_modal.open_edit(z, idx)
                                    selected_presence_idx = idx
                                    is_presence_dragging = False
                                elif row_rect.collidepoint(mx, my):
                                    selected_presence_idx = idx
                                    is_presence_dragging = False
                                continue

                        # --- 맵 배치 오브젝트/캐릭터 리스트 선택 ---
                        if map_tool != "OBJECTS":
                            continue
                        list_start_y = left_list_tops["map_objects"]
                        idx = (my - list_start_y - scroll_y_left) // LINE_H
                        placed_rows = _editor_filter_collapsed_rows(
                            build_editor_placed_list_rows(objs, npcs),
                            left_placed_collapsed,
                        )
                        if 0 <= idx < len(placed_rows):
                            row_y = list_start_y + (idx * LINE_H) + scroll_y_left
                            row0 = placed_rows[idx]
                            if row0.get("kind") == "npc":
                                vb = pygame.Rect(sidebar_w - 50, row_y + 2, 44, LINE_H - 6)
                                if vb.collidepoint(mx, my):
                                    char_inst_modal.open(row0["node"])
                                    continue
                        row = _editor_list_row_at(placed_rows, idx)
                        if row:
                            if row["kind"] == "header":
                                key = row["label"]
                                _editor_toggle_collapsed(
                                    editor_ui_state,
                                    EDITOR_UI_COLLAPSE_MAP_LEFT,
                                    left_placed_collapsed,
                                    key,
                                )
                            else:
                                target = row["node"]
                                selected_node = target
                                selected_nodes = [target]
                                cam_x, cam_y = target.pos[0], target.pos[1]

                    elif edit_mode == "FLOW":
                        list_start_y = left_list_tops["flow"]
                        idx = (my - list_start_y - scroll_y_left) // LINE_H
                        placed_rows = _editor_filter_collapsed_rows(
                            _editor_flow_catalog_rows(flow.world_data, map_id),
                            flow_placed_collapsed,
                        )
                        row = _editor_list_row_at(placed_rows, idx)
                        if row:
                            if row["kind"] == "header":
                                key = row["label"]
                                _editor_toggle_collapsed(
                                    editor_ui_state,
                                    EDITOR_UI_COLLAPSE_FLOW_LEFT,
                                    flow_placed_collapsed,
                                    key,
                                )
                            elif row["kind"] in ("npc", "obj", "zone"):
                                for i, ent in enumerate(flow_entity_entries):
                                    if _editor_flow_row_matches_entry(row, ent):
                                        flow_selected_entity_idx = i
                                        break
                                flow_scroll_x = 0
                                flow_scroll_y = 0
                                _flow_rebuild_graph()

                    elif edit_mode == "EVENT":
                        add_rect_click = pygame.Rect(8, EVENT_ADD_Y, sidebar_w - 16, EVENT_ADD_H)
                        if add_rect_click.collidepoint(mx, my):
                            show_event_config = True
                            event_modal_scroll = 0
                            event_modal_dd_open = False
                            config_target_id = None
                            input_fields = _editor_default_event_input_fields(cat="LOCAL", eid="ev_")
                        else:
                            y_ptr = EVENT_LIST_START_Y + scroll_y_left
                            for cat in EDITOR_EVENT_SECTIONS:
                                y_ptr += LINE_H
                                for eid, edata in _editor_sorted_events_in_section(
                                    all_events, map_id, cat
                                ):
                                    view_btn_rect = pygame.Rect(
                                        sidebar_w - 50, y_ptr + 2, 44, LINE_H - 6
                                    )
                                    row_rect = pygame.Rect(8, y_ptr, sidebar_w - 58, LINE_H)
                                    if view_btn_rect.collidepoint(mx, my):
                                        show_event_config = True
                                        event_modal_scroll = 0
                                        event_modal_dd_open = False
                                        config_target_id = eid
                                        input_fields = _editor_fill_event_settings_from_edata(
                                            cat, eid, edata
                                        )
                                    elif row_rect.collidepoint(mx, my):
                                        now_ev = int(pygame.time.get_ticks())
                                        is_dbl = (
                                            eid == event_list_click_id
                                            and cat == event_list_click_cat
                                            and (now_ev - int(event_list_click_ms or 0)) <= 380
                                        )
                                        current_event_id = eid
                                        current_event_type = cat
                                        selected_step_idx = -1
                                        event_preview_sel = None
                                        # 더블클릭: 이벤트가 속한 맵 탭으로 작업창 이동
                                        if is_dbl:
                                            switched = _editor_switch_to_map_for_event(
                                                edata=edata,
                                                map_list=map_list,
                                                map_id=map_id,
                                                flow=flow,
                                                scaled_cache=scaled_cache,
                                                map_tab_bar_ui=map_tab_bar_ui,
                                                map_tab_scroll_x=map_tab_scroll_x,
                                                apply_view_hide=_apply_view_hide_flags_to_entities,
                                                flow_refresh=_flow_refresh_entity_list,
                                            )
                                            if switched:
                                                (
                                                    cur_idx,
                                                    map_id,
                                                    bg,
                                                    mask,
                                                    player,
                                                    objs,
                                                    npcs,
                                                    map_tab_scroll_x,
                                                ) = switched
                                                map_baseline = _fingerprint(flow.editor_entity_snapshot(objs, npcs))
                                                bb_ed.on_map_switch(
                                                    baseball_ed, flow, map_id, objs
                                                )
                                                rc_ed.on_map_switch(racing_ed, flow, map_id)
                                        event_list_click_id = eid
                                        event_list_click_cat = cat
                                        event_list_click_ms = now_ev
                                        print(f"Event Selected: {eid}")
                                    y_ptr += LINE_H

                # [3. 우측 사이드바 클릭]
                elif event.button == 1 and mx > SCREEN_W - right_panel_w:
                    if edit_mode in ("MAP", "BASEBALL"):
                        _tx = SCREEN_W - right_panel_w
                        _thumb_toggle_rect = pygame.Rect(_tx + 4, 6, right_sidebar_w - 8, 34)
                        _add_res_btn = _editor_right_add_resource_btn_rect(_tx, right_sidebar_w)
                        if _thumb_toggle_rect.collidepoint(mx, my):
                            editor_smooth_sidebar_thumbs = not editor_smooth_sidebar_thumbs
                            sidebar_thumb_cache.clear()
                        elif _add_res_btn.collidepoint(mx, my):
                            _open_add_resource_modal("obj")
                        else:
                            _rt_clk = _editor_right_map_list_top()
                            _vb_clk = _editor_right_sidebar_view_bottom(
                                screen_h=SCREEN_H,
                                edit_mode=edit_mode,
                                map_tool=map_tool,
                                selected_nodes=selected_nodes,
                                sidebar_w=sidebar_w,
                                event_preview_sel=event_preview_sel,
                            )
                            _panel_x = SCREEN_W - right_panel_w
                            found_asset = None
                            curr_y = 0
                            _clk_cats = categories
                            if edit_mode == "BASEBALL" and str(baseball_ed.get("tool") or "ZONES") == "ZONES":
                                _clk_cats = bb_ed.filter_right_categories(categories)
                            for line in _editor_right_map_lines(
                                _clk_cats, right_asset_collapsed
                            ):
                                row_y_abs = _rt_clk + scroll_y_right + curr_y
                                row_rect = pygame.Rect(
                                    _panel_x, row_y_abs, right_sidebar_w, LINE_H
                                )
                                if line["kind"] == "item":
                                    del_btn = _editor_right_map_del_btn_rect(
                                        _panel_x, right_sidebar_w, row_y_abs, LINE_H
                                    )
                                    if del_btn.collidepoint(mx, my):
                                        _ask_catalog_delete(
                                            "npc" if line.get("cat") == "CHAR (NPC)" else "obj",
                                            line["name"],
                                        )
                                        found_asset = None
                                        break
                                    side_btn = _editor_right_map_side_btn_rect(
                                        _panel_x, right_sidebar_w, row_y_abs, LINE_H
                                    )
                                    if side_btn.collidepoint(mx, my):
                                        if line.get("cat") == "CHAR (NPC)":
                                            char_def_modal.open(line["name"])
                                        else:
                                            obj_def_modal.open(line["name"])
                                        found_asset = None
                                        break
                                if row_rect.collidepoint(mx, my) and row_y_abs < _vb_clk:
                                    if line["kind"] == "header":
                                        cat = line["cat"]
                                        _editor_toggle_collapsed(
                                            editor_ui_state,
                                            EDITOR_UI_COLLAPSE_MAP_RIGHT,
                                            right_asset_collapsed,
                                            cat,
                                        )
                                        break
                                    found_asset = line["name"]
                                    break
                                curr_y += LINE_H

                            if found_asset:
                                selected_asset = found_asset
                                selected_node = None
                                selected_nodes.clear()

                    elif edit_mode == "EVENT":
                        # --- 이벤트 모드: 스텝 선택 / View / Insert(+) / Add Step ---
                        if current_event_id and current_event_type:
                            base_x = SCREEN_W - right_panel_w
                            steps = all_events[current_event_type][current_event_id].get('steps', [])

                            # [+ ADD STEP] 버튼 클릭 (맨 아래)
                            add_step_rect = pygame.Rect(
                                base_x + 10,
                                EDITOR_RIGHT_STEPS_TOP + scroll_y_steps + (len(steps) * LINE_H) + 12,
                                120,
                                28,
                            )
                            if add_step_rect.collidepoint(mx, my):
                                show_step_config = True
                                step_body_scroll = 0
                                step_edit_index = None
                                step_insert_index = None
                                active_step_field = None
                                step_fields = {"type": "MOVE", "target": "", "pos_x": "", "pos_y": "", "waypoints": "", "dir": "left", "instant": "", "force": "", "speed": "", "wait": "", "move_sync": "", "appear": "", "who": "", "text": "", "voice": "", "auto": "", "val": "", "name": "", "anchor": "", "loop": "", "action": "", "picture": "", "music": "", "transition": "", "fade_in": "", "fade_out": "", "queue": "", "volume": "", "tilt_on": "", "tilt_strength": "", "tilt_duration_sec": "", "tilt_reverse": "", "shear_on": "", "shear_strength": "", "shear_duration_sec": "", "shear_px": "", "zoom_on": "", "zoom_strength": "", "zoom_duration_sec": "", "fx_kind": "", "fx_on": "", "fx_dir": "", "fx_speed": "", "fx_freq": "", "fx_grid_cell": "", "fx_grid_jitter": "", "fx_grid_max": "", "sfx_kind": "", "sfx_mode": "", "sfx_color": "", "sfx_alpha": "", "sfx_cycle_sec": "", "sfx_amp": "", "sfx_freq": "", "sfx_rain_density": "", "sfx_rain_speed": "", "sfx_rain_angle": "", "sfx_rain_len": "", "sfx_rain_alpha": "", "sfx_rain_color": "", "sfx_vignette_strength": "", "sfx_vignette_size": "", "sfx_vignette_softness": "", "sfx_vignette_color": "", "sfx_tone_preset": "", "sfx_tone_strength": "", "sfx_tone_color": "", "efx_mode": "", "efx_action": "", "efx_color": "", "efx_alpha": "", "efx_cycle_sec": "", "dev_cmd": "", "cam_mode": "", "cam_slot": "", "cam_target": "", "cam_x": "", "cam_y": "", "cam_smooth": "", "cam_lerp": "", "sprite_tilt": "", "height": "", "ysort": "", "layer": "", "visible": "", "zoom": "", "alpha": "", "behavior": "", "radius": "", "interval_ms": "", "move_anim": "", "anim": "", "mode": "once", "release": "idle", "bubble": "", "bubble_target": "", "emotion": "", "frame_ms": "", "hold_last_sec": "", "advance": "continue"}
                            else:
                                head_ins_rect = pygame.Rect(
                                    base_x + 10,
                                    EDITOR_RIGHT_STEPS_TOP + scroll_y_steps,
                                    18,
                                    18,
                                )
                                if not steps and head_ins_rect.collidepoint(mx, my):
                                    show_step_config = True
                                    step_body_scroll = 0
                                    step_edit_index = None
                                    step_insert_index = 0
                                    active_step_field = None
                                    step_fields = {"type": "MOVE", "target": "", "pos_x": "", "pos_y": "", "waypoints": "", "dir": "left", "instant": "", "force": "", "speed": "", "wait": "", "move_sync": "", "appear": "", "who": "", "text": "", "voice": "", "auto": "", "val": "", "name": "", "anchor": "", "loop": "", "action": "", "picture": "", "music": "", "transition": "", "fade_in": "", "fade_out": "", "queue": "", "volume": "", "tilt_on": "", "tilt_strength": "", "tilt_duration_sec": "", "tilt_reverse": "", "shear_on": "", "shear_strength": "", "shear_duration_sec": "", "shear_px": "", "zoom_on": "", "zoom_strength": "", "zoom_duration_sec": "", "fx_kind": "", "fx_on": "", "fx_dir": "", "fx_speed": "", "fx_freq": "", "fx_grid_cell": "", "fx_grid_jitter": "", "fx_grid_max": "", "sfx_kind": "", "sfx_mode": "", "sfx_color": "", "sfx_alpha": "", "sfx_cycle_sec": "", "sfx_amp": "", "sfx_freq": "", "sfx_rain_density": "", "sfx_rain_speed": "", "sfx_rain_angle": "", "sfx_rain_len": "", "sfx_rain_alpha": "", "sfx_rain_color": "", "sfx_vignette_strength": "", "sfx_vignette_size": "", "sfx_vignette_softness": "", "sfx_vignette_color": "", "sfx_tone_preset": "", "sfx_tone_strength": "", "sfx_tone_color": "", "efx_mode": "", "efx_action": "", "efx_color": "", "efx_alpha": "", "efx_cycle_sec": "", "dev_cmd": "", "cam_mode": "", "cam_slot": "", "cam_target": "", "cam_x": "", "cam_y": "", "cam_smooth": "", "cam_lerp": "", "sprite_tilt": "", "height": "", "ysort": "", "layer": "", "visible": "", "zoom": "", "alpha": "", "behavior": "", "radius": "", "interval_ms": "", "move_anim": "", "anim": "", "mode": "once", "release": "idle", "bubble": "", "bubble_target": "", "emotion": "", "frame_ms": "", "hold_last_sec": "", "advance": "continue"}
                                else:
                                    # 각 스텝 행 + View 버튼 + 삽입(+) 버튼
                                    for i, step in enumerate(steps):
                                        row_y = EDITOR_RIGHT_STEPS_TOP + scroll_y_steps + i * LINE_H
                                        view_rect = pygame.Rect(base_x + right_sidebar_w - 60, row_y + 2, 50, LINE_H - 6)
                                        row_rect = pygame.Rect(base_x + 10, row_y, right_sidebar_w - 72, LINE_H)
                                        insert_rect = pygame.Rect(base_x + 10, row_y - 12, 18, 18)

                                        if insert_rect.collidepoint(mx, my):
                                            show_step_config = True
                                            step_body_scroll = 0
                                            step_edit_index = None
                                            step_insert_index = i
                                            active_step_field = None
                                            step_fields = {"type": "MOVE", "target": "", "pos_x": "", "pos_y": "", "waypoints": "", "dir": "left", "instant": "", "force": "", "speed": "", "wait": "", "move_sync": "", "appear": "", "who": "", "text": "", "voice": "", "auto": "", "val": "", "name": "", "anchor": "", "loop": "", "action": "", "picture": "", "music": "", "transition": "", "fade_in": "", "fade_out": "", "queue": "", "volume": "", "tilt_on": "", "tilt_strength": "", "tilt_duration_sec": "", "tilt_reverse": "", "shear_on": "", "shear_strength": "", "shear_duration_sec": "", "shear_px": "", "zoom_on": "", "zoom_strength": "", "zoom_duration_sec": "", "fx_kind": "", "fx_on": "", "fx_dir": "", "fx_speed": "", "fx_freq": "", "fx_grid_cell": "", "fx_grid_jitter": "", "fx_grid_max": "", "sfx_kind": "", "sfx_mode": "", "sfx_color": "", "sfx_alpha": "", "sfx_cycle_sec": "", "sfx_amp": "", "sfx_freq": "", "sfx_rain_density": "", "sfx_rain_speed": "", "sfx_rain_angle": "", "sfx_rain_len": "", "sfx_rain_alpha": "", "sfx_rain_color": "", "sfx_vignette_strength": "", "sfx_vignette_size": "", "sfx_vignette_softness": "", "sfx_vignette_color": "", "sfx_tone_preset": "", "sfx_tone_strength": "", "sfx_tone_color": "", "efx_mode": "", "efx_action": "", "efx_color": "", "efx_alpha": "", "efx_cycle_sec": "", "dev_cmd": "", "cam_mode": "", "cam_slot": "", "cam_target": "", "cam_x": "", "cam_y": "", "cam_smooth": "", "cam_lerp": "", "sprite_tilt": "", "height": "", "ysort": "", "layer": "", "visible": "", "zoom": "", "alpha": "", "behavior": "", "radius": "", "interval_ms": "", "move_anim": "", "anim": "", "mode": "once", "release": "idle", "bubble": "", "bubble_target": "", "emotion": "", "frame_ms": "", "hold_last_sec": "", "advance": "continue"}
                                            break

                                        if view_rect.collidepoint(mx, my):
                                            # 수정 모달 열기 (현재 step → fields로 풀기)
                                            show_step_config = True
                                            step_body_scroll = 0
                                            step_edit_index = i
                                            step_insert_index = None
                                            active_step_field = None

                                            t_raw = (step.get("type") or "MOVE").upper()
                                            t_raw = "DEV_CMD" if t_raw == "GLOBAL" else t_raw
                                            t = _editor_normalize_step_type(t_raw, step)
                                            step_fields = {"type": t}
                                            step_fields["target"] = str(step.get("target", "") or "")
                                            step_fields["instance_id"] = str(step.get("instance_id", "") or "")
                                            step_fields["dir"] = str(step.get("dir", "") or "")
                                            step_fields["appear"] = str(step.get("appear", "") or "")
                                            step_fields["action"] = str(step.get("action", "") or "")
                                            step_fields["ysort"] = str(step.get("ysort", "") or "")
                                            step_fields["layer"] = str(step.get("layer", "") or "")
                                            step_fields["sprite_tilt"] = str(step.get("sprite_tilt", "") or "")
                                            step_fields["height"] = str(step.get("height", "") or "")
                                            step_fields["visible"] = str(step.get("visible", "") or "")
                                            step_fields["zoom"] = str(step.get("zoom", "") or "")
                                            step_fields["alpha"] = str(step.get("alpha", "") or "")
                                            step_fields["draw_front"] = str(step.get("draw_front", ""))
                                            step_fields["hide_feet_shadow"] = str(
                                                step.get("hide_feet_shadow", "") or ""
                                            )
                                            step_fields["behavior"] = str(
                                                step.get("behavior")
                                                or step.get("behavior_mode")
                                                or (step.get("mode") if t == "BEHAVIOR" else "")
                                                or ""
                                            )
                                            step_fields["radius"] = str(step.get("radius", "") or "")
                                            step_fields["interval_ms"] = str(step.get("interval_ms", "") or "")
                                            step_fields["group"] = str(
                                                step.get("group")
                                                or step.get("layout")
                                                or step.get("group_layout")
                                                or step.get("formation")
                                                or ""
                                            )
                                            step_fields["spacing"] = str(step.get("spacing", "") or "")
                                            if t in ("PLACE", "BEHAVIOR", "FOLLOW_START", "FOLLOW_STOP"):
                                                step_fields["persist"] = (
                                                    "true" if step.get("persist") else ""
                                                )
                                            if t in ("PLACE", "BEHAVIOR"):
                                                if step.get("travel") is True:
                                                    step_fields["travel"] = "true"
                                                elif step.get("travel") is False:
                                                    step_fields["travel"] = "false"
                                                else:
                                                    step_fields["travel"] = ""
                                            p = step.get("pos")
                                            step_fields["waypoints"] = ""
                                            if isinstance(p, (list, tuple)) and len(p) >= 2:
                                                p0 = p[0]
                                                if isinstance(p0, (list, tuple)) and len(p0) >= 2:
                                                    step_fields["pos_x"] = str(p0[0])
                                                    step_fields["pos_y"] = str(p0[1])
                                                    extra = []
                                                    for sub in p[1:]:
                                                        if isinstance(sub, (list, tuple)) and len(sub) >= 2:
                                                            extra.append(f"{sub[0]},{sub[1]}")
                                                    step_fields["waypoints"] = ";".join(extra)
                                                else:
                                                    step_fields["pos_x"] = str(p[0])
                                                    step_fields["pos_y"] = str(p[1])
                                            else:
                                                step_fields["pos_x"] = ""
                                                step_fields["pos_y"] = ""
                                            step_fields["who"] = str(step.get("who", "") or "")
                                            step_fields["show_name"] = _editor_opt_bool_text(step.get("show_name"))
                                            step_fields["text"] = str(step.get("text", "") or "")
                                            step_fields["voice"] = str(step.get("voice", "") or "")
                                            step_fields["auto"] = _editor_opt_bool_text(step.get("auto"))
                                            step_fields["bubble"] = str(step.get("bubble", "") or "")
                                            step_fields["bubble_target"] = str(step.get("bubble_target", "") or "")
                                            step_fields["emotion"] = str(step.get("emotion", "") or "")
                                            step_fields["frame_ms"] = str(step.get("frame_ms", "") or "")
                                            step_fields["hold_last_sec"] = str(step.get("hold_last_sec", "") or "")
                                            step_fields["advance"] = str(step.get("advance", "") or "")
                                            step_fields["val"] = str(step.get("val", "") or "")
                                            if t == "EMOTE":
                                                # 구형 emotion → bubble 세트 토큰으로 승격
                                                bb = step.get("bubble") or step.get("emotion") or step.get("name") or "..."
                                                step_fields["bubble"] = str(bb)
                                                if not step_fields.get("action"):
                                                    step_fields["action"] = "show"
                                                if not step_fields.get("target"):
                                                    step_fields["target"] = "player"
                                                if step.get("val") is None:
                                                    alt = step.get("duration_sec", step.get("hold_last_sec"))
                                                    if alt is not None:
                                                        step_fields["val"] = str(alt)
                                            step_fields["name"] = str(step.get("name", "") or "")
                                            step_fields["anchor"] = str(step.get("anchor", "") or "")
                                            step_fields["loop"] = str(step.get("loop", "") or "")
                                            step_fields["picture"] = str(step.get("picture", "") or "")
                                            step_fields["music"] = str(step.get("music", "") or "")
                                            step_fields["transition"] = str(step.get("transition", "") or "")
                                            step_fields["fade_in"] = str(step.get("fade_in", "") or "")
                                            step_fields["fade_out"] = str(step.get("fade_out", "") or "")
                                            step_fields["queue"] = str(step.get("queue", "") or "")
                                            step_fields["volume"] = str(step.get("volume", "") or "")
                                            step_fields["persist"] = _editor_opt_bool_text(step.get("persist"))
                                            step_fields["speed"] = str(step.get("speed", "") or "")
                                            step_fields["wait"] = str(step.get("wait", "") or "")
                                            step_fields["move_sync"] = str(step.get("move_sync") or step.get("sync") or "")
                                            ins = step.get("instant")
                                            if isinstance(ins, bool):
                                                step_fields["instant"] = "true" if ins else ""
                                            else:
                                                step_fields["instant"] = str(ins or "")
                                            if t in ("TILT", "SHEAR", "ZOOM", "3D_ROTATE"):
                                                fill_editor_fields_from_step(step_fields, step, t)
                                            elif t in ("FADEIN", "FADEOUT"):
                                                c = step.get("color")
                                                if isinstance(c, (list, tuple)) and len(c) >= 3:
                                                    step_fields["color"] = f"{c[0]},{c[1]},{c[2]}"
                                                else:
                                                    step_fields["color"] = str(c or "")
                                            elif t == "SCREEN_FX":
                                                step_fields["fx_on"] = str(step.get("on", True))
                                                step_fields["sfx_kind"] = _editor_screen_fx_kind_from_step(step, t_raw)
                                                sk = step_fields["sfx_kind"]
                                                if sk == "cloud":
                                                    step_fields["fx_dir"] = str(step.get("dir", "") or "")
                                                    sp = step.get("speed")
                                                    step_fields["fx_speed"] = "" if sp is None else str(sp)
                                                    fr = step.get("freq", step.get("frequency"))
                                                    step_fields["fx_freq"] = "" if fr is None else str(fr)
                                                    gc = step.get("grid_cell")
                                                    step_fields["fx_grid_cell"] = "" if gc is None else str(gc)
                                                    gj = step.get("grid_jitter")
                                                    step_fields["fx_grid_jitter"] = "" if gj is None else str(gj)
                                                    gm = step.get("grid_max")
                                                    step_fields["fx_grid_max"] = "" if gm is None else str(gm)
                                                elif sk == "flash":
                                                    step_fields["sfx_mode"] = str(step.get("mode", "") or "pulse")
                                                    sc = step.get("color")
                                                    if isinstance(sc, (list, tuple)) and len(sc) >= 3:
                                                        step_fields["sfx_color"] = f"{sc[0]},{sc[1]},{sc[2]}"
                                                    else:
                                                        step_fields["sfx_color"] = str(sc or "")
                                                    al = step.get("alpha")
                                                    step_fields["sfx_alpha"] = "" if al is None else str(al)
                                                    cy = step.get("cycle_sec")
                                                    step_fields["sfx_cycle_sec"] = "" if cy is None else str(cy)
                                                elif sk == "shake":
                                                    ap = step.get("amp_px", step.get("amp"))
                                                    step_fields["sfx_amp"] = "" if ap is None else str(ap)
                                                    fq = step.get("freq_hz", step.get("freq"))
                                                    step_fields["sfx_freq"] = "" if fq is None else str(fq)
                                                elif sk == "rain":
                                                    dn = step.get("density")
                                                    step_fields["sfx_rain_density"] = "" if dn is None else str(dn)
                                                    sp = step.get("speed")
                                                    step_fields["sfx_rain_speed"] = "" if sp is None else str(sp)
                                                    ag = step.get("angle")
                                                    step_fields["sfx_rain_angle"] = "" if ag is None else str(ag)
                                                    dl = step.get("drop_len")
                                                    step_fields["sfx_rain_len"] = "" if dl is None else str(dl)
                                                    al = step.get("alpha")
                                                    step_fields["sfx_rain_alpha"] = "" if al is None else str(al)
                                                    rc = step.get("color")
                                                    if isinstance(rc, (list, tuple)) and len(rc) >= 3:
                                                        step_fields["sfx_rain_color"] = f"{rc[0]},{rc[1]},{rc[2]}"
                                                    else:
                                                        step_fields["sfx_rain_color"] = str(rc or "")
                                                elif sk == "vignette":
                                                    st = step.get("strength")
                                                    step_fields["sfx_vignette_strength"] = "" if st is None else str(st)
                                                    sz = step.get("size")
                                                    step_fields["sfx_vignette_size"] = "" if sz is None else str(sz)
                                                    sf = step.get("softness")
                                                    step_fields["sfx_vignette_softness"] = "" if sf is None else str(sf)
                                                    vc = step.get("color")
                                                    if isinstance(vc, (list, tuple)) and len(vc) >= 3:
                                                        step_fields["sfx_vignette_color"] = f"{vc[0]},{vc[1]},{vc[2]}"
                                                    else:
                                                        step_fields["sfx_vignette_color"] = str(vc or "")
                                                elif sk == "tone":
                                                    step_fields["sfx_tone_preset"] = str(step.get("preset", "") or "warm")
                                                    ts = step.get("strength")
                                                    step_fields["sfx_tone_strength"] = "" if ts is None else str(ts)
                                                    tc = step.get("color")
                                                    if isinstance(tc, (list, tuple)) and len(tc) >= 3:
                                                        step_fields["sfx_tone_color"] = f"{tc[0]},{tc[1]},{tc[2]}"
                                                    else:
                                                        step_fields["sfx_tone_color"] = str(tc or "")
                                            elif t == "ENTITY_FX":
                                                step_fields["target"] = str(step.get("target", "") or "")
                                                step_fields["efx_mode"] = str(step.get("mode", "") or "pulse")
                                                step_fields["efx_action"] = str(step.get("action", "") or "start")
                                                ec = step.get("color")
                                                if isinstance(ec, (list, tuple)) and len(ec) >= 3:
                                                    step_fields["efx_color"] = f"{ec[0]},{ec[1]},{ec[2]}"
                                                else:
                                                    step_fields["efx_color"] = str(ec or "")
                                                al = step.get("alpha")
                                                step_fields["efx_alpha"] = "" if al is None else str(al)
                                                cy = step.get("cycle_sec")
                                                step_fields["efx_cycle_sec"] = "" if cy is None else str(cy)
                                                zm = step.get("zoom")
                                                step_fields["efx_zoom"] = "" if zm is None else str(zm)
                                                step_fields["efx_persist"] = (
                                                    "true" if step.get("persist") else "false"
                                                )
                                            elif t == "OVERLAY_UI":
                                                step_fields["action"] = str(step.get("action") or "show")
                                                step_fields["delay"] = (
                                                    "" if step.get("delay") is None else str(step.get("delay"))
                                                )
                                                step_fields["overlay_id"] = str(step.get("overlay_id") or "")
                                                step_fields["content"] = str(step.get("content") or "text")
                                                step_fields["text"] = str(step.get("text") or "")
                                                step_fields["font"] = str(step.get("font") or "default")
                                                step_fields["size"] = "" if step.get("size") is None else str(step.get("size"))
                                                c = step.get("color")
                                                if isinstance(c, (list, tuple)) and len(c) >= 3:
                                                    step_fields["color"] = f"{c[0]},{c[1]},{c[2]}"
                                                else:
                                                    step_fields["color"] = str(step.get("color") or "255,255,255")
                                                step_fields["object"] = str(step.get("object") or "")
                                                step_fields["anchor"] = str(step.get("anchor") or "center")
                                                step_fields["margin_x"] = (
                                                    "" if step.get("margin_x") is None else str(step.get("margin_x"))
                                                )
                                                step_fields["margin_y"] = (
                                                    "" if step.get("margin_y") is None else str(step.get("margin_y"))
                                                )
                                                step_fields["mode"] = str(step.get("mode") or "fade")
                                                step_fields["scroll_enter"] = str(step.get("scroll_enter") or "left")
                                                step_fields["appear"] = (
                                                    "" if step.get("appear") is None else str(step.get("appear"))
                                                )
                                                step_fields["hold"] = "" if step.get("hold") is None else str(step.get("hold"))
                                                step_fields["disappear"] = (
                                                    "" if step.get("disappear") is None else str(step.get("disappear"))
                                                )
                                                step_fields["hold_forever"] = (
                                                    "true" if step.get("hold_forever") else ""
                                                )
                                                step_fields["persist"] = "true" if step.get("persist") else ""
                                            elif t == "DEV_CMD":
                                                step_fields["dev_cmd"] = str(
                                                    step.get("cmd") or step.get("command") or step.get("action", "") or ""
                                                )
                                            elif t == "GAME_EXIT_BUTTON":
                                                step_fields["val"] = str(step.get("val", "") or "")
                                                step_fields["persist"] = "true" if step.get("persist") else ""
                                            elif t == "GAME_DEBUG_BUTTON":
                                                step_fields["val"] = str(step.get("val", "") or "")
                                                step_fields["persist"] = "true" if step.get("persist") else ""
                                            elif t == "GAME_OPTIONS_BUTTON":
                                                step_fields["val"] = str(step.get("val", "") or "")
                                                step_fields["persist"] = "true" if step.get("persist") else ""
                                            elif t == "CURSOR_VISIBLE":
                                                step_fields["val"] = str(step.get("val", "") or "")
                                                step_fields["persist"] = "true" if step.get("persist") else ""
                                            elif t == "CAMERA":
                                                fill_editor_fields_from_step(step_fields, step, t)
                                            elif t in ("FOLLOW_START", "FOLLOW_STOP"):
                                                fill_editor_fields_from_step(step_fields, step, t)
                                            elif t == "ACTION_ANIM":
                                                step_fields["anim"] = str(
                                                    step.get("anim") or step.get("name") or step.get("state") or ""
                                                )
                                                step_fields["mode"] = str(step.get("mode") or "once")
                                                step_fields["release"] = str(step.get("release") or "idle")
                                                step_fields["persist"] = "true" if step.get("persist") else ""
                                            elif t == "CARRY":
                                                step_fields["action"] = str(step.get("action") or "pick")
                                                step_fields["holder"] = str(step.get("holder") or "player")
                                                step_fields["target"] = str(step.get("target") or "")
                                                pos = step.get("pos")
                                                if isinstance(pos, (list, tuple)) and len(pos) >= 2:
                                                    step_fields["pos_x"] = str(pos[0])
                                                    step_fields["pos_y"] = str(pos[1])
                                                else:
                                                    step_fields["pos_x"] = ""
                                                    step_fields["pos_y"] = ""
                                                w = step.get("wait")
                                                step_fields["wait"] = (
                                                    "false"
                                                    if w is False
                                                    or (
                                                        isinstance(w, str)
                                                        and w.strip().lower() in ("0", "false", "f", "no", "n", "off")
                                                    )
                                                    else "true"
                                                )
                                            elif t == "CHANGE":
                                                step_fields["target"] = str(step.get("target") or "held")
                                                step_fields["to"] = str(
                                                    step.get("to") or step.get("new_name") or ""
                                                )
                                                _sp = step.get("speed", step.get("speed_sec"))
                                                step_fields["speed"] = "" if _sp in (None, "") else str(_sp)
                                                _fd = step.get("fade", step.get("fade_sec"))
                                                step_fields["fade"] = "" if _fd in (None, "") else str(_fd)
                                                step_fields["persist"] = (
                                                    "true" if step.get("persist") else "false"
                                                )
                                            elif t == "CONDITION":
                                                step_fields["cond_chain"] = condition_step_chain_mode(step)
                                                cond_full = str(
                                                    step.get("condition") or step.get("expr") or ""
                                                )
                                                cv, co, cval = _editor_split_condition_expr(cond_full)
                                                if cv and co:
                                                    step_fields["condition"] = ""
                                                    step_fields["var"] = cv
                                                    step_fields["cond_op"] = co
                                                    step_fields["cond_val"] = cval
                                                else:
                                                    step_fields["condition"] = cond_full
                                                    step_fields["var"] = str(step.get("var") or "")
                                                    # 구형 op 가 "==1002" 형태일 수 있음
                                                    old_op = str(step.get("op") or "")
                                                    m_op = re.match(
                                                        r'^(==|!=|>=|<=|>|<|notin|in)\s*(.*)$',
                                                        old_op.strip(),
                                                        re.I,
                                                    )
                                                    if m_op:
                                                        step_fields["cond_op"] = m_op.group(1)
                                                        step_fields["cond_val"] = m_op.group(2).strip()
                                                    else:
                                                        step_fields["cond_op"] = old_op or "=="
                                                        step_fields["cond_val"] = ""
                                            elif t == "CONDITION_SKIP":
                                                pass
                                            elif t == "SELECTBOX":
                                                step_fields["text"] = str(step.get("text") or step.get("question") or "")
                                                step_fields["name"] = str(step.get("name") or "")
                                                step_fields["yes_text"] = str(step.get("yes_text") or "")
                                                step_fields["no_text"] = str(step.get("no_text") or "")
                                                step_fields["yes_color"] = str(step.get("yes_color") or "")
                                                step_fields["no_color"] = str(step.get("no_color") or "")
                                                step_fields["text_size"] = str(step.get("text_size") or "")
                                                step_fields["btn_size"] = str(step.get("btn_size") or "")
                                                step_fields["margin_y"] = str(step.get("margin_y") or "")
                                            elif t in ("END_ROUTE_A", "END_ROUTE_B"):
                                                pass
                                            elif t == "RESULT":
                                                # 스텝 dict 를 헤더 result 처럼 해석
                                                fake = {
                                                    "result": {
                                                        k: v
                                                        for k, v in step.items()
                                                        if k != "type"
                                                    }
                                                }
                                                rf = _result_to_res_fields(fake)
                                                step_fields.update(rf)
                                                sv = step.get("session")
                                                if sv is True or str(sv or "").strip().lower() in (
                                                    "1",
                                                    "true",
                                                    "yes",
                                                    "on",
                                                ):
                                                    step_fields["res_session"] = "true"
                                                else:
                                                    step_fields["res_session"] = "false"
                                            step_fields["move_anim"] = str(
                                                step.get("move_anim") or step.get("path_anim") or ""
                                            )
                                            break

                                        if row_rect.collidepoint(mx, my):
                                            selected_step_idx = i
                                            print(f"Selected Step: {i}")
                                            break

                # [4. 중앙 작업창 클릭]
                else:
                    in_map_area = (sidebar_w < mx < SCREEN_W - right_panel_w) and (my > TOP_BAR_H)
                    if event.type == pygame.MOUSEBUTTONDOWN and in_map_area and event.button == 3:
                        if edit_mode == "FLOW":
                            flow_panning = True
                            flow_pan_last = (mx, my)
                        else:
                            is_panning = True
                            last_m = (mx, my)
                    elif event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:  # 왼쪽 클릭
                        if edit_mode == "EVENT" and in_map_area:
                            if current_event_id:
                                sec_pv, _eid_pv, edata_pv = _editor_resolve_event_ref(
                                    all_events, current_event_type, current_event_id
                                )
                                if sec_pv and sec_pv != current_event_type:
                                    current_event_type = sec_pv
                                steps_pv = list((edata_pv or {}).get("steps") or []) if edata_pv else []
                                upto_pv = _preview_upto_index(
                                    show_step_config,
                                    step_edit_index,
                                    step_insert_index,
                                    steps_pv,
                                    selected_step_idx,
                                )
                                pick = _editor_event_preview_pick_at_screen(
                                    mx,
                                    my,
                                    sidebar_w=sidebar_w,
                                    top_bar_h=TOP_BAR_H,
                                    steps=steps_pv,
                                    upto_inclusive=upto_pv,
                                    player=player,
                                    objs=objs,
                                    npcs=npcs,
                                    cam_x=cam_x,
                                    cam_y=cam_y,
                                    zoom_level=zoom_level,
                                    bg_w=bg.get_width(),
                                    bg_h=bg.get_height(),
                                    map_area_w=map_area_w,
                                    view_h=map_view_h,
                                    preview_sprite_cache=preview_sprite_cache,
                                    scaled_cache=scaled_cache,
                                )
                                if pick:
                                    now_pick = int(pygame.time.get_ticks())
                                    if (
                                        pick == event_preview_pick_name
                                        and (now_pick - int(event_preview_pick_ms)) <= 380
                                    ):
                                        _editor_open_interact_type_modal(pick)
                                    event_preview_sel = pick
                                    event_preview_pick_name = pick
                                    event_preview_pick_ms = now_pick
                                else:
                                    event_preview_sel = None
                                    event_preview_pick_name = None

                        elif edit_mode == "FLOW":
                            pass

                        elif edit_mode == "BASEBALL" and in_map_area:
                            if baseball_ed.get("pick_xy_key"):
                                px, py = editor_snap_pick_world_xy(
                                    wx, wy, GRID_SIZE, is_shift_pressed
                                )
                                if bb_ed.apply_xy_pick(baseball_ed, px, py, flow, map_id):
                                    continue
                            if (
                                not baseball_ed.get("show_settings")
                                and not baseball_ed.get("show_zone_modal")
                            ):
                                if selected_asset:
                                    new_asset, consumed = bb_ed.handle_map_click(
                                        baseball_ed,
                                        wx,
                                        wy,
                                        swx,
                                        swy,
                                        objs,
                                        npcs,
                                        flow,
                                        map_id,
                                        pick_top_node=_editor_pick_top_node,
                                        selected_asset=selected_asset,
                                    )
                                    selected_asset = new_asset
                                    if consumed:
                                        continue
                                elif str(baseball_ed.get("tool") or "ZONES") == "ZONES":
                                    hit = bb_ed.pick_placed_object_at(
                                        objs, npcs, wx, wy, _editor_entity_alpha_hit
                                    )
                                    if is_shift_pressed and hit:
                                        if hit in selected_nodes:
                                            selected_nodes = [o for o in selected_nodes if o is not hit]
                                        else:
                                            selected_nodes = list(selected_nodes) + [hit]
                                        selected_node = (
                                            selected_nodes[0] if len(selected_nodes) == 1 else None
                                        )
                                        selected_asset = None
                                        box_select_start = None
                                        box_select_current = None
                                        baseball_ed["zone_edit_node"] = selected_node
                                    elif selected_nodes:
                                        if hit and hit in selected_nodes:
                                            is_dragging = True
                                            multi_drag_leader = hit
                                            multi_drag_anchor = (float(wx), float(wy))
                                            multi_drag_origins = {
                                                id(o): [float(o.pos[0]), float(o.pos[1])]
                                                for o in selected_nodes
                                            }
                                        elif hit and hit not in selected_nodes:
                                            selected_nodes = [hit]
                                            selected_node = hit
                                            selected_asset = None
                                            box_select_start = None
                                            box_select_current = None
                                            baseball_ed["zone_edit_node"] = hit
                                            now_bb = int(pygame.time.get_ticks())
                                            if (
                                                hit is bb_placed_pick_node
                                                and (now_bb - int(bb_placed_pick_ms)) <= 400
                                                and bb_ed.is_baseball_zone_object(hit)
                                            ):
                                                baseball_ed["zone_edit_node"] = hit
                                                bb_ed.sync_zone_fields_from_node(
                                                    hit,
                                                    baseball_ed.setdefault("zone_fields", {}),
                                                )
                                                baseball_ed["show_zone_modal"] = True
                                            bb_placed_pick_node = hit
                                            bb_placed_pick_ms = now_bb
                                        else:
                                            box_select_start = (wx, wy)
                                            box_select_current = (wx, wy)
                                    else:
                                        if hit:
                                            selected_nodes = [hit]
                                            selected_node = hit
                                            selected_asset = None
                                            baseball_ed["zone_edit_node"] = hit
                                            now_bb = int(pygame.time.get_ticks())
                                            if (
                                                hit is bb_placed_pick_node
                                                and (now_bb - int(bb_placed_pick_ms)) <= 400
                                                and bb_ed.is_baseball_zone_object(hit)
                                            ):
                                                bb_ed.sync_zone_fields_from_node(
                                                    hit,
                                                    baseball_ed.setdefault("zone_fields", {}),
                                                )
                                                baseball_ed["show_zone_modal"] = True
                                            bb_placed_pick_node = hit
                                            bb_placed_pick_ms = now_bb
                                        else:
                                            box_select_start = (wx, wy)
                                            box_select_current = (wx, wy)
                                    continue
                                new_asset, consumed = bb_ed.handle_map_click(
                                    baseball_ed,
                                    wx,
                                    wy,
                                    swx,
                                    swy,
                                    objs,
                                    npcs,
                                    flow,
                                    map_id,
                                    pick_top_node=_editor_pick_top_node,
                                    selected_asset=selected_asset,
                                )
                                selected_asset = new_asset
                                if consumed:
                                    continue

                        elif edit_mode == "RACING" and in_map_area:
                            # 아이템은 경로 s 연속 좌표라 격자 스냅하면 기존 마커를 못 집을 수 있음
                            if str(racing_ed.get("tool") or "") == "ITEMS":
                                px, py = float(wx), float(wy)
                            else:
                                px, py = editor_snap_pick_world_xy(
                                    wx, wy, GRID_SIZE, is_shift_pressed
                                )
                            if rc_ed.handle_map_click(
                                racing_ed,
                                px,
                                py,
                                flow,
                                map_id,
                                shift=bool(is_shift_pressed),
                            ):
                                continue

                        elif edit_mode == "MAP" and in_map_area:
                            # MAP / ZONES: 이벤트 박스 선택/드래그
                            if map_tool == "ZONES":
                                zones = flow.world_data.get(map_id, {}).get("event_zones", [])

                                # 1) 이미 선택된 zone이 있고, 그 위를 다시 눌렀으면 드래그 시작
                                if selected_zone_idx is not None and 0 <= selected_zone_idx < len(zones):
                                    zx, zy, zw, zh = zones[selected_zone_idx].get("rect", [0, 0, 0, 0])
                                    if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                                        is_zone_dragging = True
                                        zone_drag_offset = (wx - zx, wy - zy)
                                        continue

                                # 2) 새로 선택 (위에 있는 박스 우선: 뒤에서부터)
                                found_idx = None
                                for i in range(len(zones) - 1, -1, -1):
                                    zx, zy, zw, zh = zones[i].get("rect", [0, 0, 0, 0])
                                    if zw <= 0 or zh <= 0:
                                        continue
                                    if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                                        found_idx = i
                                        break
                                selected_zone_idx = found_idx
                                is_zone_dragging = False
                                continue

                            # MAP / BGZONES: 배경 박스 선택/드래그
                            if map_tool == "BGZONES":
                                zones = flow.world_data.get(map_id, {}).get("bg_zones", [])
                                if selected_bgzone_idx is not None and 0 <= selected_bgzone_idx < len(zones):
                                    zx, zy, zw, zh = zones[selected_bgzone_idx].get("rect", [0, 0, 0, 0])
                                    if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                                        is_bgzone_dragging = True
                                        bgzone_drag_offset = (wx - zx, wy - zy)
                                        continue
                                found_idx = None
                                for i in range(len(zones) - 1, -1, -1):
                                    zx, zy, zw, zh = zones[i].get("rect", [0, 0, 0, 0])
                                    if zw <= 0 or zh <= 0:
                                        continue
                                    if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                                        found_idx = i
                                        break
                                selected_bgzone_idx = found_idx
                                is_bgzone_dragging = False
                                continue

                            # MAP / PRESENCE: 체류 박스 선택/드래그
                            if map_tool == "PRESENCE":
                                zones = flow.world_data.get(map_id, {}).get("presence_zones", [])
                                if selected_presence_idx is not None and 0 <= selected_presence_idx < len(zones):
                                    zx, zy, zw, zh = zones[selected_presence_idx].get("rect", [0, 0, 0, 0])
                                    if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                                        is_presence_dragging = True
                                        presence_drag_offset = (wx - zx, wy - zy)
                                        continue
                                found_idx = None
                                for i in range(len(zones) - 1, -1, -1):
                                    zx, zy, zw, zh = zones[i].get("rect", [0, 0, 0, 0])
                                    if zw <= 0 or zh <= 0:
                                        continue
                                    if zx <= wx <= zx + zw and zy <= wy <= zy + zh:
                                        found_idx = i
                                        break
                                selected_presence_idx = found_idx
                                is_presence_dragging = False
                                continue

                            if selected_asset:  # 배치하기 모드 (에셋 선택 중일 때)
                                if selected_asset in OBJ_ASSETS:
                                    if (
                                        bb_ed.is_baseball_map(map_id)
                                        and str(selected_asset).startswith("bbzone_")
                                    ):
                                        bb_ed.place_zone_object(
                                            str(selected_asset), swx, swy, objs
                                        )
                                    elif (
                                        bb_ed.is_baseball_map(map_id)
                                        and str(selected_asset).startswith("bbscoreboard")
                                    ):
                                        bb_ed.place_scoreboard_object(
                                            str(selected_asset), swx, swy, objs
                                        )
                                    else:
                                        objs.append(FieldItem(selected_asset, swx, swy))
                                else:
                                    from char_behavior import attach_npc_from_entry, spawn_as_mask_walker
                                    ch_info = {}
                                    entry = {"name": selected_asset, "pos": [int(swx), int(swy)]}
                                    if spawn_as_mask_walker(selected_asset, entry):
                                        ch = MaskWalkingCharacter(selected_asset, [swx, swy], ch_info)
                                    else:
                                        ch = BaseCharacter(selected_asset, [swx, swy], ch_info)
                                    attach_npc_from_entry(ch, entry)
                                    npcs.append(ch)

                            elif map_tool == "OBJECTS":
                                hit = _editor_pick_top_node(objs, npcs, wx, wy, view_hidden_fn=_view_hidden_fn)
                                if is_shift_pressed and hit:
                                    if hit in selected_nodes:
                                        selected_nodes = [o for o in selected_nodes if o is not hit]
                                    else:
                                        selected_nodes = list(selected_nodes) + [hit]
                                    selected_node = selected_nodes[0] if len(selected_nodes) == 1 else None
                                    selected_asset = None
                                    box_select_start = None
                                    box_select_current = None
                                    if len(selected_nodes) != 1:
                                        obj_sprite_tilt_active = False
                                        obj_height_active = False
                                        obj_zoom_active = False
                                        obj_layer_active = False
                                elif selected_nodes:
                                    if hit and hit in selected_nodes:
                                        is_dragging = True
                                        multi_drag_leader = hit
                                        multi_drag_anchor = (float(wx), float(wy))
                                        multi_drag_origins = {
                                            id(o): [float(o.pos[0]), float(o.pos[1])] for o in selected_nodes
                                        }
                                    elif hit and hit not in selected_nodes:
                                        selected_nodes = [hit]
                                        selected_node = hit
                                        selected_asset = None
                                        box_select_start = None
                                        box_select_current = None
                                    else:
                                        box_select_start = (wx, wy)
                                        box_select_current = (wx, wy)
                                else:
                                    if hit:
                                        selected_nodes = [hit]
                                        selected_node = hit
                                        selected_asset = None
                                    else:
                                        box_select_start = (wx, wy)
                                        box_select_current = (wx, wy)









            if event.type == pygame.MOUSEBUTTONUP:
                if event.button == 1:
                    obj_wall_angle_dragging = False
                if edit_mode == "RACING":
                    rc_ed.handle_map_mouseup(racing_ed)
                # [수정] 마우스를 떼도 selected_node는 유지 (ESC로 지우기 위해)
                # 드래그/팬 상태만 해제 (우클릭 팬은 3번 버튼 기준)
                if event.button == 1:
                    if box_select_start is not None:
                        if edit_mode == "MAP" and map_tool == "OBJECTS":
                            x1, y1 = box_select_start
                            x2, y2 = (
                                box_select_current
                                if box_select_current is not None
                                else box_select_start
                            )
                            picked = _editor_nodes_in_world_rect(
                                objs, npcs, x1, y1, x2, y2, view_hidden_fn=_view_hidden_fn
                            )
                            if abs(x2 - x1) < 4 and abs(y2 - y1) < 4 and not picked:
                                obj_sprite_tilt_active = False
                                obj_height_active = False
                                obj_zoom_active = False
                                obj_layer_active = False
                                selected_nodes.clear()
                                selected_node = None
                            elif picked:
                                selected_nodes = picked
                                selected_node = (
                                    selected_nodes[0] if len(selected_nodes) == 1 else None
                                )
                                selected_asset = None
                                if len(selected_nodes) != 1:
                                    obj_sprite_tilt_active = False
                                    obj_height_active = False
                                    obj_zoom_active = False
                                    obj_layer_active = False
                        elif (
                            edit_mode == "BASEBALL"
                            and str(baseball_ed.get("tool") or "ZONES") == "ZONES"
                        ):
                            x1, y1 = box_select_start
                            x2, y2 = (
                                box_select_current
                                if box_select_current is not None
                                else box_select_start
                            )
                            picked = [
                                o
                                for o in _editor_nodes_in_world_rect(objs, npcs, x1, y1, x2, y2)
                                if bb_ed.is_placed_object(o)
                            ]
                            if abs(x2 - x1) < 4 and abs(y2 - y1) < 4 and not picked:
                                selected_nodes.clear()
                                selected_node = None
                                baseball_ed["zone_edit_node"] = None
                            elif picked:
                                selected_nodes = picked
                                selected_node = (
                                    selected_nodes[0] if len(selected_nodes) == 1 else None
                                )
                                selected_asset = None
                                baseball_ed["zone_edit_node"] = selected_node
                        box_select_start = None
                        box_select_current = None
                    _was_obj_drag = bool(is_dragging)
                    is_dragging = False
                    is_zone_dragging = False
                    is_bgzone_dragging = False
                    multi_drag_leader = None
                    multi_drag_origins = None
                    multi_drag_anchor = None
                    # 선택숨김 칩을 옮긴 뒤 좌표 키 갱신
                    if (
                        _was_obj_drag
                        and edit_mode == "MAP"
                        and map_tool == "OBJECTS"
                        and any(bool(getattr(o, "_editor_view_hidden", False)) for o in list(objs) + list(npcs))
                    ):
                        _persist_editor_view_hide()
                if event.button == 3:
                    is_panning = False
                    flow_panning = False

















            if event.type == pygame.MOUSEMOTION:
                if obj_wall_angle_dragging and selected_nodes:
                    n0w = selected_nodes[0]
                    if isinstance(n0w, FieldItem):
                        _ins_w = _editor_map_obj_inspector_layout(SCREEN_W, SCREEN_H, sidebar_w)
                        _sl = _ins_w.get("wall_slider_rect")
                        if _sl is not None:
                            n0w.wall_angle = _editor_wall_angle_from_slider_x(_sl, mx)
                if flow_panning and edit_mode == "FLOW":
                    flow_scroll_x -= mx - flow_pan_last[0]
                    flow_scroll_y -= my - flow_pan_last[1]
                    flow_pan_last = (mx, my)
                    _fcw, _fch = _editor_flow_diagram_content_size(
                        flow_graph, map_area_w
                    )
                    _fvh = max(1, map_view_h - 20)
                    flow_scroll_x = max(
                        0, min(max(0, _fcw - map_area_w), int(flow_scroll_x))
                    )
                    flow_scroll_y = max(
                        0, min(max(0, _fch - _fvh), int(flow_scroll_y))
                    )
                elif is_panning:
                    cam_x -= (mx - last_m[0]) / zoom_level
                    cam_y -= (my - last_m[1]) / zoom_level
                    last_m = (mx, my)
                
                # MAP / ZONES: 드래그 이동
                if edit_mode == "MAP" and map_tool == "ZONES" and is_zone_dragging and selected_zone_idx is not None:
                    zones = flow.world_data.get(map_id, {}).get("event_zones", [])
                    if 0 <= selected_zone_idx < len(zones):
                        r = zones[selected_zone_idx].get("rect", [0, 0, 0, 0])
                        if len(r) == 4:
                            nx = wx - zone_drag_offset[0]
                            ny = wy - zone_drag_offset[1]
                            if is_shift_pressed:
                                zx, zy = int(nx), int(ny)
                            else:
                                zx = (int(nx) // GRID_SIZE) * GRID_SIZE
                                zy = (int(ny) // GRID_SIZE) * GRID_SIZE
                            zones[selected_zone_idx]["rect"][0] = zx
                            zones[selected_zone_idx]["rect"][1] = zy
                    continue

                # MAP / BGZONES: 드래그 이동
                if edit_mode == "MAP" and map_tool == "BGZONES" and is_bgzone_dragging and selected_bgzone_idx is not None:
                    zones = flow.world_data.get(map_id, {}).get("bg_zones", [])
                    if 0 <= selected_bgzone_idx < len(zones):
                        r = zones[selected_bgzone_idx].get("rect", [0, 0, 0, 0])
                        if len(r) == 4:
                            nx = wx - bgzone_drag_offset[0]
                            ny = wy - bgzone_drag_offset[1]
                            if is_shift_pressed:
                                zx, zy = int(nx), int(ny)
                            else:
                                zx = (int(nx) // GRID_SIZE) * GRID_SIZE
                                zy = (int(ny) // GRID_SIZE) * GRID_SIZE
                            zones[selected_bgzone_idx]["rect"][0] = zx
                            zones[selected_bgzone_idx]["rect"][1] = zy
                    continue

                # MAP / PRESENCE: 드래그 이동
                if edit_mode == "MAP" and map_tool == "PRESENCE" and is_presence_dragging and selected_presence_idx is not None:
                    zones = flow.world_data.get(map_id, {}).get("presence_zones", [])
                    if 0 <= selected_presence_idx < len(zones):
                        r = zones[selected_presence_idx].get("rect", [0, 0, 0, 0])
                        if len(r) == 4:
                            nx = wx - presence_drag_offset[0]
                            ny = wy - presence_drag_offset[1]
                            if is_shift_pressed:
                                zx, zy = int(nx), int(ny)
                            else:
                                zx = (int(nx) // GRID_SIZE) * GRID_SIZE
                                zy = (int(ny) // GRID_SIZE) * GRID_SIZE
                            zones[selected_presence_idx]["rect"][0] = zx
                            zones[selected_presence_idx]["rect"][1] = zy
                    continue

                if (
                    selected_nodes
                    and is_dragging
                    and multi_drag_origins is not None
                    and multi_drag_leader is not None
                ):
                    lox, loy = multi_drag_origins[id(multi_drag_leader)]
                    if is_shift_pressed:
                        ltx, lty = float(wx), float(wy)
                    else:
                        ltx = float((int(wx) // GRID_SIZE) * GRID_SIZE)
                        lty = float((int(wy) // GRID_SIZE) * GRID_SIZE)
                    dx = ltx - lox
                    dy = lty - loy
                    for o in selected_nodes:
                        ox, oy = multi_drag_origins[id(o)]
                        nx, ny = int(round(ox + dx)), int(round(oy + dy))
                        o.pos = [nx, ny]
                        if hasattr(o, "origin_pos"):
                            o.origin_pos = [nx, ny]

                if (
                    box_select_start is not None
                    and pygame.mouse.get_pressed()[0]
                    and not is_dragging
                    and (
                        (edit_mode == "MAP" and map_tool == "OBJECTS")
                        or (
                            edit_mode == "BASEBALL"
                            and str(baseball_ed.get("tool") or "ZONES") == "ZONES"
                        )
                    )
                ):
                    box_select_current = (wx, wy)
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            
            if event.type == pygame.MOUSEMOTION and edit_mode == "RACING" and (
                racing_ed.get("dragging") or racing_ed.get("dragging_item")
            ):
                _rwx, _rwy = get_real_pos(event.pos[0], event.pos[1])
                if racing_ed.get("dragging_item"):
                    _rsx, _rsy = float(_rwx), float(_rwy)
                else:
                    _rsx, _rsy = editor_snap_pick_world_xy(
                        _rwx, _rwy, GRID_SIZE, is_shift_pressed
                    )
                rc_ed.handle_map_drag(racing_ed, _rsx, _rsy)
                continue

            if event.type == pygame.MOUSEMOTION and sidebar_left_sb_drag:
                _lt, _lch = _editor_left_list_metrics(
                    edit_mode,
                    map_tool,
                    map_id,
                    objs,
                    npcs,
                    flow,
                    all_events,
                    LINE_H,
                    TOP_BAR_H,
                    EVENT_LIST_START_Y,
                    left_placed_collapsed,
                    flow_entity_entries=flow_entity_entries,
                    flow_placed_collapsed=flow_placed_collapsed,
                    baseball_tool=str(baseball_ed.get("tool") or "ZONES"),
                    racing_state=racing_ed,
                )
                _sb = _sidebar_sb_rect(0, sidebar_w, _lt, sidebar_list_bottom)
                _ui = _step_overlay_scrollbar_layout(_sb, SCREEN_H - _lt, _lch, -scroll_y_left)
                _ns = _sidebar_sb_scroll_from_my(event.pos[1], _ui)
                if _ns is not None:
                    scroll_y_left = _ns
                continue

            if event.type == pygame.MOUSEMOTION and sidebar_right_sb_drag:
                if edit_mode == "MAP":
                    _rt, _rch = 45, _editor_right_map_content_height(
                        categories, LINE_H, right_asset_collapsed
                    )
                    _vb = _editor_right_sidebar_view_bottom(
                        screen_h=SCREEN_H,
                        edit_mode=edit_mode,
                        map_tool=map_tool,
                        selected_nodes=selected_nodes,
                        sidebar_w=sidebar_w,
                        event_preview_sel=event_preview_sel,
                    )
                    scroll_y_right = _sidebar_scroll_clamp(scroll_y_right, _rch, _rt, _vb)
                    _sb = _sidebar_sb_rect(SCREEN_W - right_panel_w, right_sidebar_w, _rt, _vb)
                    _ui = _step_overlay_scrollbar_layout(_sb, _vb - _rt, _rch, -scroll_y_right)
                    _ns = _sidebar_sb_scroll_from_my(event.pos[1], _ui)
                    if _ns is not None:
                        scroll_y_right = _ns
                elif current_event_id and current_event_type:
                    _steps = all_events[current_event_type][current_event_id].get("steps", [])
                    _rt, _rch, _vb = EDITOR_RIGHT_STEPS_TOP, len(_steps) * LINE_H + 40, sidebar_list_bottom
                    scroll_y_steps = _sidebar_scroll_clamp(scroll_y_steps, _rch, _rt, _vb)
                    _sb = _sidebar_sb_rect(SCREEN_W - right_panel_w, right_sidebar_w, _rt, _vb)
                    _ui = _step_overlay_scrollbar_layout(_sb, _vb - _rt, _rch, -scroll_y_steps)
                    _ns = _sidebar_sb_scroll_from_my(event.pos[1], _ui)
                    if _ns is not None:
                        scroll_y_steps = _ns
                continue

            if event.type == pygame.MOUSEBUTTONUP and event.button == 1:
                if sidebar_left_sb_drag:
                    sidebar_left_sb_drag = False
                if sidebar_right_sb_drag:
                    sidebar_right_sb_drag = False

            if event.type == pygame.MOUSEWHEEL:
                # 상단 맵 탭 가로 스크롤
                if (
                    0 <= my < TOP_BAR_H
                    and sidebar_w < mx < SCREEN_W - right_panel_w
                ):
                    _mt = map_tab_bar_ui or {}
                    _strip = _mt.get("strip_rect")
                    _max_sx = int(_mt.get("max_scroll") or 0)
                    if _strip is not None and _strip.collidepoint(mx, my) and _max_sx > 0:
                        delta = -int(event.y) * EDITOR_MAP_TAB_SCROLL_STEP
                        map_tab_scroll_x = max(
                            0, min(_max_sx, int(map_tab_scroll_x) + delta)
                        )
                        continue
                if mx < sidebar_w: # 좌측 리스트 휠 (스크롤만)
                    scroll_y_left += event.y * EDITOR_SIDEBAR_WHEEL_STEP
                    _lt, _lch = _editor_left_list_metrics(
                        edit_mode,
                        map_tool,
                        map_id,
                        objs,
                        npcs,
                        flow,
                        all_events,
                        LINE_H,
                        TOP_BAR_H,
                        EVENT_LIST_START_Y,
                        left_placed_collapsed,
                        flow_entity_entries=flow_entity_entries,
                        flow_placed_collapsed=flow_placed_collapsed,
                        baseball_tool=str(baseball_ed.get("tool") or "ZONES"),
                        racing_state=racing_ed,
                    )
                    scroll_y_left = _sidebar_scroll_clamp(scroll_y_left, _lch, _lt, sidebar_list_bottom)
                    continue
                elif (
                    edit_mode == "FLOW"
                    and sidebar_w < mx < SCREEN_W - right_panel_w
                    and my > TOP_BAR_H
                ):
                    delta = _editor_wheel_delta(event, step=EDITOR_SIDEBAR_WHEEL_STEP)
                    cw, ch = _editor_flow_diagram_content_size(flow_graph, map_area_w)
                    vh = max(1, map_view_h - 20)
                    if is_shift_pressed:
                        flow_scroll_x = max(
                            0, min(max(0, cw - map_area_w), flow_scroll_x + delta)
                        )
                    else:
                        flow_scroll_y = max(
                            0, min(max(0, ch - vh), flow_scroll_y + delta)
                        )
                    continue
                elif mx > SCREEN_W - right_panel_w: # 우측 리스트 휠
                    if edit_mode == "MAP":
                        scroll_y_right += event.y * EDITOR_SIDEBAR_WHEEL_STEP
                        _rt, _rch = 45, _editor_right_map_content_height(
                            categories, LINE_H, right_asset_collapsed
                        )
                        _vb = _editor_right_sidebar_view_bottom(
                            screen_h=SCREEN_H,
                            edit_mode=edit_mode,
                            map_tool=map_tool,
                            selected_nodes=selected_nodes,
                            sidebar_w=sidebar_w,
                            event_preview_sel=event_preview_sel,
                        )
                        scroll_y_right = _sidebar_scroll_clamp(scroll_y_right, _rch, _rt, _vb)
                    else:
                        scroll_y_steps += event.y * EDITOR_SIDEBAR_WHEEL_STEP
                        if current_event_id and current_event_type:
                            _steps = all_events[current_event_type][current_event_id].get("steps", [])
                            scroll_y_steps = _sidebar_scroll_clamp(
                                scroll_y_steps,
                                len(_steps) * LINE_H + 40,
                                EDITOR_RIGHT_STEPS_TOP,
                                sidebar_list_bottom,
                            )
                        elif scroll_y_steps > 0:
                            scroll_y_steps = 0
                    continue
                else: # 중앙 화면은 기존 줌 기능
                    in_map_wheel = (
                        sidebar_w < mx < SCREEN_W - right_panel_w and my > TOP_BAR_H
                    )
                    if (
                        edit_mode == "BASEBALL"
                        and in_map_wheel
                        and is_alt_pressed
                        and len(selected_nodes) == 1
                        and bb_ed.is_baseball_zone_object(selected_nodes[0])
                    ):
                        bb_ed.adjust_zone_radii(
                            selected_nodes[0],
                            drx=event.y * 4,
                            dry=event.y * 2,
                        )
                        znode = selected_nodes[0]
                        bb_ed.sync_zone_fields_from_node(
                            znode, baseball_ed.setdefault("zone_fields", {})
                        )
                        baseball_ed["zone_edit_node"] = znode
                        continue
                    scaled_cache.clear()
                    old_wx, old_wy = get_real_pos(mx, my)
                    if event.y > 0: zoom_idx = min(len(zoom_steps) - 1, zoom_idx + 1)
                    else: zoom_idx = max(0, zoom_idx - 1)
                    zoom_level = zoom_steps[zoom_idx]
                    new_mx_real, new_my_real = get_real_pos(mx, my)
                    cam_x -= (new_mx_real - old_wx)
                    cam_y -= (new_my_real - old_wy)
                
















            if event.type == pygame.KEYDOWN:
                if _editor_event_triggers_map_export(event):
                    debug_last_key = "EXPORT"
                    debug_last_key_t = pygame.time.get_ticks()
                    trigger_map_png_export()
                    continue

                if event.key == pygame.K_m:
                    show_mask = not show_mask # m 누를 때마다 켜고 끄기
                    if show_mask:
                        # 마스크 이미지를 가져와서 투명도를 줄 수 있는 형태로 변환
                        mask_surf_alpha = mask.convert_alpha()
                        # 전체 픽셀에 128(약 50%) 투명도 적용
                        mask_surf_alpha.set_alpha(128)

                if event.key == pygame.K_F8:
                    editor_smooth_sidebar_thumbs = not editor_smooth_sidebar_thumbs
                    sidebar_thumb_cache.clear()

                if event.key == pygame.K_F6:
                    _open_studio_from_editor()
                    continue

                # OBJECTS: H = 선택 오브젝트 스프라이트 숨김↔이름칩 (편집 전용)
                if (
                    event.key == pygame.K_h
                    and edit_mode == "MAP"
                    and map_tool == "OBJECTS"
                    and not (
                        show_step_config
                        or show_zone_config
                        or font_ed_state.get("show")
                    )
                ):
                    _toggle_view_hide_selected()
                    continue

                # [S] 키로 통합 저장
                if event.key == pygame.K_s:
                    if not allow_shared_save(guarded_names):
                        continue
                    # 1. 맵 데이터 저장 (world_data.json)
                    if edit_mode == "BASEBALL" and baseball_ed.get("settings_fields"):
                        bb_ed.apply_settings_fields(
                            flow, map_id, baseball_ed.get("settings_fields") or {}
                        )
                    if edit_mode == "RACING":
                        rc_ed.commit_path_to_world(racing_ed, flow, map_id)
                    flow.save_editor_data(map_id, objs, npcs)
                    
                    # 2. 이벤트 데이터 저장 (events.json)
                    # 현재 에디터 메모리에 로드된 all_events 객체를 그대로 저장합니다.
                    try:
                        flow.save_events(all_events)
                        if not save_conflicts:
                            save_feedback = "저장 요청 완료 · F6: 스튜디오에서 이벤트 열기"
                            save_feedback_t = pygame.time.get_ticks()
                        print(">>> [SUCCESS] 모든 데이터(맵+이벤트) 저장 완료!")
                    except Exception as e:
                        print(f">>> [ERROR] 이벤트 저장 중 오류 발생: {e}")
                
                if event.key == pygame.K_ESCAPE:
                    if show_catalog_delete_confirm:
                        show_catalog_delete_confirm = False
                        catalog_delete_target = None
                    elif show_multi_delete_confirm:
                        show_multi_delete_confirm = False
                    elif any_char_modal_open():
                        close_all_char_modals()
                    elif edit_mode == "MAP" and map_tool == "ZONES" and selected_zone_idx is not None:
                        selected_zone_idx = None
                        is_zone_dragging = False
                    elif edit_mode == "MAP" and map_tool == "BGZONES" and selected_bgzone_idx is not None:
                        selected_bgzone_idx = None
                        is_bgzone_dragging = False
                    else:
                        obj_sprite_tilt_active = False
                        obj_height_active = False
                        obj_zoom_active = False
                        obj_layer_active = False
                        selected_node = None
                        selected_asset = None
                        selected_nodes.clear()
                        if edit_mode == "BASEBALL":
                            baseball_ed["zone_edit_node"] = None

                if (
                    event.key == pygame.K_DELETE
                    and (
                        (edit_mode == "MAP" and map_tool == "OBJECTS")
                        or (
                            edit_mode == "BASEBALL"
                            and str(baseball_ed.get("tool") or "ZONES") == "ZONES"
                            and not baseball_ed.get("show_settings")
                            and not baseball_ed.get("show_zone_modal")
                        )
                    )
                ):
                    if show_multi_delete_confirm:
                        pass
                    elif len(selected_nodes) > 1:
                        show_multi_delete_confirm = True
                    elif len(selected_nodes) == 1:
                        n = selected_nodes[0]
                        if n in objs:
                            objs.remove(n)
                        elif n in npcs:
                            npcs.remove(n)
                        obj_sprite_tilt_active = False
                        obj_height_active = False
                        obj_zoom_active = False
                        obj_layer_active = False
                        selected_nodes.clear()
                        selected_node = None
                        if edit_mode == "BASEBALL" and baseball_ed.get("zone_edit_node") is n:
                            baseball_ed["zone_edit_node"] = None

                if event.key == pygame.K_DELETE and edit_mode == "MAP" and map_tool == "ZONES" and selected_zone_idx is not None:
                    zones = flow.world_data.get(map_id, {}).get("event_zones", [])
                    if 0 <= selected_zone_idx < len(zones):
                        zones.pop(selected_zone_idx)
                        selected_zone_idx = None
                        is_zone_dragging = False
                        flow.save_editor_data(map_id, objs, npcs)

                if event.key == pygame.K_DELETE and edit_mode == "MAP" and map_tool == "BGZONES" and selected_bgzone_idx is not None:
                    zones = flow.world_data.get(map_id, {}).get("bg_zones", [])
                    if 0 <= selected_bgzone_idx < len(zones):
                        zones.pop(selected_bgzone_idx)
                        selected_bgzone_idx = None
                        is_bgzone_dragging = False
                        flow.save_editor_data(map_id, objs, npcs)

                # --- [신규] 화살표 키 미세 조정 (1픽셀씩 이동, 다중 선택 시 전부) ---
                if selected_nodes:
                    dx = dy = 0
                    if event.key == pygame.K_LEFT:
                        dx = -1
                    elif event.key == pygame.K_RIGHT:
                        dx = 1
                    elif event.key == pygame.K_UP:
                        dy = -1
                    elif event.key == pygame.K_DOWN:
                        dy = 1
                    if dx or dy:
                        for o in selected_nodes:
                            o.pos[0] += dx
                            o.pos[1] += dy
                            if hasattr(o, "origin_pos"):
                                o.origin_pos = [o.pos[0], o.pos[1]]

















        # --- [1] 그리기 준비 (상단 바 영역 확보) ---       
        screen.fill((30, 30, 30))
        _editor_clear_modal_hover_tips()
        
        # 가변적인 map_area_w를 사용하여 서피스 생성
        map_surf = pygame.Surface((map_area_w, map_view_h))
        map_surf.fill((20, 20, 20))

        bg_blit_x, bg_blit_y = bg_anchor(float(cam_x), float(cam_y), float(zoom_level), _map_ox, _map_oy)















        # --- [2] 맵 배경 및 격자 그리기 (최적화 버전) ---
        bg_w, bg_h = bg.get_size()
        bg_key = (id(bg), zoom_level)
        if bg_key not in scaled_cache:
                scaled_cache[bg_key] = pygame.transform.scale(bg, (int(bg_w * zoom_level), int(bg_h * zoom_level)))
        s_bg_map = scaled_cache[bg_key]
        sw_bg, sh_bg = s_bg_map.get_size()
        map_surf.blit(s_bg_map, (bg_blit_x, bg_blit_y))

















        # --- [3] 오브젝트/NPC 그리기 ---
        def _ysort_y(ent):
                try:
                    y = float(ent.pos[1])
                except Exception:
                    return 0.0
                mode = str(getattr(ent, "ysort_mode", "ground") or "ground").strip().lower()
                if mode == "visual":
                    try:
                        h = float(getattr(ent, "height", 0) or 0)
                    except Exception:
                        h = 0.0
                    return y - h
                return y

        render_pool = sorted(objs + npcs + [player], key=lambda x: (getattr(x, 'layer', 0), _ysort_y(x)))
        viewport_rect = pygame.Rect(0, 0, map_area_w, map_view_h)
        try:
            from entity_defs import _instance_labels as _ed_inst_labels_fn

            _editor_inst_labs = _ed_inst_labels_fn(
                [x for x in (objs + npcs) if x is not None]
            )
        except Exception:
            _editor_inst_labs = {}

        for o in render_pool:
                orig_w, orig_h = o.image.get_size()
                try:
                    ez = float(getattr(o, "entity_def_zoom", 1.0) or 1.0)
                except Exception:
                    ez = 1.0
                draw_z = float(zoom_level) * max(0.05, float(ez))
                cache_key = (id(o.image), round(draw_z * 1000.0))
                if cache_key not in scaled_cache:
                    scaled_cache[cache_key] = pygame.transform.scale(
                        o.image, (max(1, int(orig_w * draw_z)), max(1, int(orig_h * draw_z)))
                    )
        
                s_img = scaled_cache[cache_key]
                h_draw = float(getattr(o, "height", 0) or 0)
                try:
                    wall_ang = float(getattr(o, "wall_angle", 0.0) or 0.0)
                except (TypeError, ValueError):
                    wall_ang = 0.0
                wall_mode = isinstance(o, FieldItem) and field_item_is_wall(o)
                # 월드→맵: 배경과 동일 (ow,oh)→(sw_bg,sh_bg) 비율. wx*줌 반올림과 달리 배경 텍스처 열과 일치
                foot_px_x, foot_px_y = world_to_map_surface_xy(
                    bg_blit_x,
                    bg_blit_y,
                    float(o.pos[0]),
                    float(o.pos[1]),
                    bg_w,
                    bg_h,
                    sw_bg,
                    sh_bg,
                    h_draw,
                )
                final_x, final_y = blit_topleft_bottom_center(
                    foot_px_x, foot_px_y, s_img.get_width(), s_img.get_height()
                )

                spr_rect = pygame.Rect(final_x, final_y, s_img.get_width(), s_img.get_height())
                if wall_mode:
                    # AABB from wall geometry in map surface space
                    half = field_wall_native_half_w(orig_w)
                    c, s = field_wall_dir_xy(wall_ang)
                    xs, ys = [], []
                    for sign in (-1.0, 1.0):
                        wx = float(o.pos[0]) + sign * half * c
                        wy = float(o.pos[1]) + sign * half * s
                        fpx, fpy = world_to_map_surface_xy(
                            bg_blit_x, bg_blit_y, wx, wy, bg_w, bg_h, sw_bg, sh_bg, h_draw
                        )
                        xs.extend((fpx, fpx))
                        ys.extend((fpy, fpy - s_img.get_height()))
                    if xs:
                        spr_rect = pygame.Rect(
                            int(min(xs)),
                            int(min(ys)),
                            max(1, int(math.ceil(max(xs) - min(xs)))),
                            max(1, int(math.ceil(max(ys) - min(ys)))),
                        )
                _, anchor_y_scr = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(o.pos[0]), float(o.pos[1]), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                on_map = spr_rect.colliderect(viewport_rect)
                # 높이 막대: 선택과 무관. 앵커(바닥)가 뷰 근처이거나 스프라이트가 보이면 표시
                if edit_mode == "MAP" and map_tool == "OBJECTS" and h_draw > 0:
                    pad_y = min(640, int(h_draw * float(zoom_level)) + 160)
                    near_anchor = viewport_rect.inflate(64, pad_y).collidepoint(float(foot_px_x), float(anchor_y_scr))
                    if near_anchor or on_map:
                        _editor_draw_height_span_on_map(
                            map_surf,
                            float(bg_blit_x),
                            float(bg_blit_y),
                            float(o.pos[0]),
                            float(o.pos[1]),
                            h_draw,
                            bg_w,
                            bg_h,
                            sw_bg,
                            sh_bg,
                            selected=(o in selected_nodes),
                        )

                if on_map:
                    hidden = _editor_entity_play_hidden(o)
                    view_chip = (
                        edit_mode == "MAP"
                        and map_tool == "OBJECTS"
                        and (not hidden)
                        and _view_hidden_fn(o)
                    )
                    skip_bb_ellipse = (
                        bb_ed.is_baseball_map(map_id)
                        and edit_mode in ("MAP", "BASEBALL")
                        and bb_ed.is_baseball_zone_object(o)
                        and bb_ed.zone_uses_ellipse_fallback(o)
                    )
                    if hidden:
                        _editor_draw_hidden_entity_ghost(
                            map_surf,
                            s_img,
                            final_x,
                            final_y,
                            selected=(o in selected_nodes),
                        )
                    elif view_chip:
                        # 큰/선택 숨김: 스프라이트 대신 이름 칩 (뒤 배치물 편집용)
                        _lab = _editor_inst_labs.get(id(o)) or getattr(o, "name", "?")
                        _editor_draw_object_name_chip(
                            map_surf,
                            o,
                            float(foot_px_x),
                            float(anchor_y_scr),
                            zoom_level,
                            selected=(o in selected_nodes),
                            label=_lab,
                            font=font,
                        )
                    elif not skip_bb_ellipse:
                        if wall_mode:
                            wall_rect = _editor_blit_field_wall_on_map(
                                map_surf,
                                o.image,
                                float(o.pos[0]),
                                float(o.pos[1]),
                                wall_ang,
                                bg_blit_x=bg_blit_x,
                                bg_blit_y=bg_blit_y,
                                bg_w=bg_w,
                                bg_h=bg_h,
                                sw_bg=sw_bg,
                                sh_bg=sh_bg,
                                zoom_level=zoom_level,
                                height=h_draw,
                                force=field_wall_3d_flag(getattr(o, "wall_3d", False)),
                            )
                            if wall_rect is not None:
                                spr_rect = wall_rect
                            if o in selected_nodes or field_item_is_wall(o):
                                _editor_draw_wall_base_line(
                                    map_surf,
                                    float(o.pos[0]),
                                    float(o.pos[1]),
                                    orig_w,
                                    wall_ang,
                                    bg_blit_x=bg_blit_x,
                                    bg_blit_y=bg_blit_y,
                                    bg_w=bg_w,
                                    bg_h=bg_h,
                                    sw_bg=sw_bg,
                                    sh_bg=sh_bg,
                                    height=h_draw,
                                    selected=(o in selected_nodes),
                                )
                        else:
                            map_surf.blit(s_img, (final_x, final_y))
                        if isinstance(o, FieldItem):
                            draw_object_text_label(map_surf, o, float(foot_px_x), float(anchor_y_scr), zoom_level)
                    if o in selected_nodes:
                        if not hidden and not view_chip and not skip_bb_ellipse:
                            pygame.draw.rect(
                                map_surf,
                                (255, 255, 0),
                                spr_rect,
                                2,
                            )
                        if edit_mode == "MAP" and o is not player:
                            try:
                                from char_behavior import npc_interact_enabled
                                from flow import (
                                    entity_interact_anchor_xy,
                                    entity_interact_range,
                                    entity_interact_spec,
                                    interact_spec_enabled,
                                )

                                spec = entity_interact_spec(o)
                                show_rng = interact_spec_enabled(spec) or (
                                    getattr(o, "char_def", None) and npc_interact_enabled(o)
                                )
                                if show_rng:
                                    anch = entity_interact_anchor_xy(o)
                                    if anch:
                                        def_rng = (
                                            float(CONFIG.get("NPC_INTERACT_RANGE", 48))
                                            if getattr(o, "char_def", None)
                                            else float(CONFIG.get("OBJECT_INTERACT_RANGE", 40))
                                        )
                                        _editor_draw_interact_range_on_map(
                                            map_surf,
                                            bg_blit_x,
                                            bg_blit_y,
                                            float(anch[0]),
                                            float(anch[1]),
                                            float(entity_interact_range(o, default=def_rng)),
                                            bg_w,
                                            bg_h,
                                            sw_bg,
                                            sh_bg,
                                            viewport_rect,
                                        )
                            except Exception:
                                pass

        # EVENT: 선택/편집 스텝까지 누적된 MOVE·PLACE 미리보기
        if edit_mode == "EVENT" and current_event_id:
                sec_pv, _eid_pv, edata_pv = _editor_resolve_event_ref(
                    all_events, current_event_type, current_event_id
                )
                if sec_pv and sec_pv != current_event_type:
                    current_event_type = sec_pv
                steps_pv = list((edata_pv or {}).get("steps") or []) if edata_pv else []
                # 편집 중이면 현재 step_fields 를 반영해 단체 배치 미리보기
                if show_step_config and isinstance(step_fields, dict):
                    draft_t = (step_fields.get("type") or "").upper()
                    if draft_t in ("MOVE", "PLACE"):
                        draft = {"type": draft_t}
                        tg = (step_fields.get("target") or "").strip()
                        if tg:
                            draft["target"] = tg
                        try:
                            px = float(step_fields.get("pos_x"))
                            py = float(step_fields.get("pos_y"))
                            draft["pos"] = [px, py]
                        except (TypeError, ValueError):
                            pass
                        if draft_t == "MOVE":
                            extras = _parse_waypoints_semicolon(step_fields.get("waypoints"))
                            if extras:
                                base = draft.get("pos")
                                if isinstance(base, (list, tuple)) and len(base) >= 2:
                                    draft["pos"] = [list(base)] + [
                                        [float(ax), float(ay)] for ax, ay in extras
                                    ]
                                else:
                                    draft["pos"] = [[float(ax), float(ay)] for ax, ay in extras]
                            inst = (step_fields.get("instant") or "").strip().lower()
                            if inst in ("1", "true", "yes", "on"):
                                draft["instant"] = True
                        act = (step_fields.get("action") or "").strip()
                        if act:
                            draft["action"] = act
                        grp = (step_fields.get("group") or "").strip().lower()
                        if grp:
                            draft["group"] = grp
                        spc = (step_fields.get("spacing") or "").strip()
                        if spc:
                            try:
                                draft["spacing"] = float(spc)
                            except ValueError:
                                pass
                        if step_edit_index is not None and 0 <= step_edit_index < len(steps_pv):
                            steps_pv = list(steps_pv)
                            steps_pv[step_edit_index] = draft
                        elif step_insert_index is not None:
                            steps_pv = list(steps_pv)
                            ix = max(0, min(int(step_insert_index), len(steps_pv)))
                            steps_pv.insert(ix, draft)
                        elif not steps_pv:
                            steps_pv = [draft]
                upto_pv = _preview_upto_index(
                    show_step_config, step_edit_index, step_insert_index, steps_pv, selected_step_idx
                )
                if show_step_config and step_insert_index is not None:
                    # 삽입 초안도 보이게 insert 위치까지 포함
                    upto_pv = max(upto_pv, int(step_insert_index))
                if upto_pv >= 0:
                    pos_sim, arrows_sim, last_st = _simulate_event_preview(
                        steps_pv, upto_pv, player, objs, npcs
                    )
                    zl = max(0.25, zoom_level)
                    # 상호작용 접근 거리(interact.range) — 스프라이트 아래에 원으로 표시
                    for name, p in pos_sim.items():
                        ar = _editor_preview_interact_anchor_range(
                            name, p, objs, npcs, flow.world_data, map_id
                        )
                        if ar is not None:
                            _editor_draw_interact_range_on_map(
                                map_surf,
                                bg_blit_x,
                                bg_blit_y,
                                float(ar[0]),
                                float(ar[1]),
                                float(ar[2]),
                                bg_w,
                                bg_h,
                                sw_bg,
                                sh_bg,
                                viewport_rect,
                                color=(
                                    (255, 60, 220)
                                    if name == event_preview_sel
                                    else (255, 90, 200)
                                ),
                            )
                    for name, p in sorted(pos_sim.items(), key=lambda kv: kv[1][1]):
                        base_img = _resolve_preview_base_image(
                            name, player, objs, npcs, preview_sprite_cache
                        )
                        if base_img:
                            orig_w, orig_h = base_img.get_size()
                            sk = ("_evpv", name, round(zoom_level * 1000))
                            if sk not in scaled_cache:
                                scaled_cache[sk] = pygame.transform.scale(
                                    base_img,
                                    (int(orig_w * zoom_level), int(orig_h * zoom_level)),
                                )
                            s_img = scaled_cache[sk]
                            zf = float(zoom_level)
                            fpx, fpy = world_to_map_surface_xy(
                                bg_blit_x, bg_blit_y, float(p[0]), float(p[1]), bg_w, bg_h, sw_bg, sh_bg, 0.0
                            )
                            final_x, final_y = blit_topleft_bottom_center(
                                fpx, fpy, s_img.get_width(), s_img.get_height()
                            )
                            pr = pygame.Rect(final_x, final_y, s_img.get_width(), s_img.get_height())
                            if viewport_rect.colliderect(pr):
                                map_surf.blit(s_img, (final_x, final_y))
                                sel_pv = name == event_preview_sel
                                pygame.draw.rect(
                                    map_surf,
                                    (255, 220, 60) if sel_pv else (60, 200, 255),
                                    pr,
                                    3 if sel_pv else 2,
                                )
                                tag = name if name != "player" else "player"
                                if name in last_st:
                                    tag = f"{tag} s{last_st[name]}"
                                map_surf.blit(
                                    font.render(tag, True, (200, 240, 255)),
                                    (final_x, min(map_surf.get_height() - 14, final_y + s_img.get_height())),
                                )
                        else:
                            sx, sy = world_to_map_surface_xy(
                                bg_blit_x, bg_blit_y, float(p[0]), float(p[1]), bg_w, bg_h, sw_bg, sh_bg, 0.0
                            )
                            rad = max(3, int(5 * min(zl, 2)))
                            pygame.draw.circle(map_surf, (70, 190, 255), (sx, sy), rad, 2)
                            tag = name if name != "player" else "player"
                            if name in last_st:
                                tag = f"{tag} s{last_st[name]}"
                            map_surf.blit(font.render(tag, True, (180, 230, 255)), (sx + rad, sy - rad))
                    for ar in arrows_sim:
                        sxa, sya = world_to_map_surface_xy(
                            bg_blit_x, bg_blit_y, float(ar["x1"]), float(ar["y1"]), bg_w, bg_h, sw_bg, sh_bg, 0.0
                        )
                        sxb, syb = world_to_map_surface_xy(
                            bg_blit_x, bg_blit_y, float(ar["x2"]), float(ar["y2"]), bg_w, bg_h, sw_bg, sh_bg, 0.0
                        )
                        col = (255, 170, 70) if ar["instant"] else (100, 255, 140)
                        _draw_arrow_on_map(map_surf, sxa, sya, sxb, syb, col, zoom_level)
                        midx, midy = (sxa + sxb) // 2, (sya + syb) // 2
                        map_surf.blit(font.render(f"{ar['step']}", True, col), (midx - 4, midy - 14))

        # --- [추가] 이벤트 박스(event_zones) 표시 ---
        if edit_mode == "MAP":
                zones = flow.world_data.get(map_id, {}).get("event_zones", [])
                for i, z in enumerate(zones):
                    zx, zy, zw, zh = z.get("rect", [0, 0, 0, 0])
                    if zw <= 0 or zh <= 0:
                        continue
                    left, top = world_to_map_surface_xy(
                        bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                    )
                    w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                    h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                    r = pygame.Rect(left, top, w, h)
                    # 반투명 채움 + 테두리 (BLOCK 있으면 주황)
                    has_block = z.get("block") is not None
                    fill = pygame.Surface((max(1, w), max(1, h)), pygame.SRCALPHA)
                    sel = (map_tool == "ZONES" and selected_zone_idx == i)
                    if sel:
                        fill.fill((255, 255, 0, 50))
                        edge = (255, 255, 0)
                    elif has_block:
                        fill.fill((255, 140, 40, 55))
                        edge = (255, 160, 60)
                    else:
                        fill.fill((0, 255, 0, 40))
                        edge = (0, 255, 0)
                    map_surf.blit(fill, (left, top))
                    pygame.draw.rect(map_surf, edge, r, 2)
                    label = z.get("name") or z.get("event_id", "EV")
                    if has_block and "BLOCK" not in str(label).upper():
                        label = f"[B] {label}"
                    map_surf.blit(font.render(str(label), True, edge), (left + 3, top - 16))

                # --- [추가] 배경 박스(bg_zones) 표시 ---
                bgzones = flow.world_data.get(map_id, {}).get("bg_zones", [])
                for i, z in enumerate(bgzones):
                    zx, zy, zw, zh = z.get("rect", [0, 0, 0, 0])
                    if zw <= 0 or zh <= 0:
                        continue
                    left, top = world_to_map_surface_xy(
                        bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                    )
                    w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                    h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                    r = pygame.Rect(left, top, w, h)
                    fill = pygame.Surface((max(1, w), max(1, h)), pygame.SRCALPHA)
                    sel = (map_tool == "BGZONES" and selected_bgzone_idx == i)
                    fill.fill((80, 160, 255, 40) if not sel else (255, 120, 255, 60))
                    map_surf.blit(fill, (left, top))
                    pygame.draw.rect(map_surf, (80, 160, 255) if not sel else (255, 120, 255), r, 2)
                    label = z.get("name") or f"bg_{i}"
                    map_surf.blit(
                        font.render(str(label), True, (80, 160, 255) if not sel else (255, 120, 255)),
                        (left + 3, top - 16),
                    )

                # --- [추가] 체류 박스(presence_zones) 표시 ---
                pzones = flow.world_data.get(map_id, {}).get("presence_zones", [])
                for i, z in enumerate(pzones):
                    zx, zy, zw, zh = z.get("rect", [0, 0, 0, 0])
                    if zw <= 0 or zh <= 0:
                        continue
                    left, top = world_to_map_surface_xy(
                        bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                    )
                    w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                    h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                    r = pygame.Rect(left, top, w, h)
                    fill = pygame.Surface((max(1, w), max(1, h)), pygame.SRCALPHA)
                    sel = (map_tool == "PRESENCE" and selected_presence_idx == i)
                    fill.fill((255, 120, 180, 45) if not sel else (255, 200, 120, 65))
                    map_surf.blit(fill, (left, top))
                    pygame.draw.rect(map_surf, (255, 120, 180) if not sel else (255, 200, 120), r, 2)
                    label = z.get("name") or f"pre_{i}"
                    map_surf.blit(
                        font.render(str(label), True, (255, 120, 180) if not sel else (255, 200, 120)),
                        (left + 3, top - 16),
                    )

        if edit_mode in ("MAP", "BASEBALL") and bb_ed.is_baseball_map(map_id):
            cfg_bb = bb_ed.load_editor_config(flow, map_id)
            for pin_key, color in (
                ("plate", (255, 80, 80)),
                ("tee", (255, 220, 80)),
                ("cam_fixed", (120, 200, 255)),
            ):
                pv = cfg_bb.get(pin_key)
                if not isinstance(pv, (list, tuple)) or len(pv) < 2:
                    continue
                px, py = world_to_map_surface_xy(
                    bg_blit_x,
                    bg_blit_y,
                    float(pv[0]),
                    float(pv[1]),
                    bg_w,
                    bg_h,
                    sw_bg,
                    sh_bg,
                    0.0,
                )
                pygame.draw.circle(map_surf, color, (int(px), int(py)), 5)
                pygame.draw.circle(map_surf, (255, 255, 255), (int(px), int(py)), 5, 1)
            for o in objs:
                from activities.baseball_zones import draw_zone_ellipse_on_surface

                if not bb_ed.is_baseball_zone_object(o):
                    continue
                if not bb_ed.zone_uses_ellipse_fallback(o):
                    continue
                is_sel = o in selected_nodes or (
                    edit_mode == "BASEBALL" and baseball_ed.get("zone_edit_node") is o
                )

                def _bb_w2m(wx, wy, _o=o):
                    return world_to_map_surface_xy(
                        bg_blit_x,
                        bg_blit_y,
                        float(wx),
                        float(wy),
                        bg_w,
                        bg_h,
                        sw_bg,
                        sh_bg,
                        0.0,
                    )

                draw_zone_ellipse_on_surface(
                    map_surf, o, world_to_xy=_bb_w2m, selected=is_sel
                )
            if edit_mode == "BASEBALL" and baseball_ed.get("pick_xy_key"):
                pk = str(baseball_ed.get("pick_xy_key") or "")
                hint = font.render(f"맵 클릭: {pk} 좌표", True, (255, 255, 120))
                map_surf.blit(hint, (12, 12))

        if edit_mode == "RACING":

            def _rc_w2m(wx, wy):
                return world_to_map_surface_xy(
                    bg_blit_x,
                    bg_blit_y,
                    float(wx),
                    float(wy),
                    bg_w,
                    bg_h,
                    sw_bg,
                    sh_bg,
                    0.0,
                )

            rc_ed.draw_map_overlay(map_surf, racing_ed, world_to_xy=_rc_w2m, font=font)

        # 드래그 중인 이벤트 박스 프리뷰
        if is_selecting_zone_rect and zone_drag_start and zone_drag_end:
                x1, y1 = zone_drag_start
                x2, y2 = zone_drag_end
                zx = min(x1, x2)
                zy = min(y1, y2)
                zw = abs(x2 - x1)
                zh = abs(y2 - y1)
                left, top = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                pygame.draw.rect(map_surf, (0, 255, 0), pygame.Rect(left, top, w, h), 2)

        # 드래그 중인 배경 박스 프리뷰
        if is_selecting_bgzone_rect and bgzone_drag_start and bgzone_drag_end:
                x1, y1 = bgzone_drag_start
                x2, y2 = bgzone_drag_end
                zx = min(x1, x2)
                zy = min(y1, y2)
                zw = abs(x2 - x1)
                zh = abs(y2 - y1)
                left, top = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                pygame.draw.rect(map_surf, (80, 160, 255), pygame.Rect(left, top, w, h), 2)

        # 드래그 중인 presence 박스 프리뷰
        if is_selecting_presence_rect and presence_drag_start and presence_drag_end:
                x1, y1 = presence_drag_start
                x2, y2 = presence_drag_end
                zx = min(x1, x2)
                zy = min(y1, y2)
                zw = abs(x2 - x1)
                zh = abs(y2 - y1)
                left, top = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                pygame.draw.rect(map_surf, (255, 120, 180), pygame.Rect(left, top, w, h), 2)

        # 오브젝트 다중선택 드래그 박스(월드 → 맵 서피스)
        if (
                box_select_start is not None
                and edit_mode == "MAP"
                and map_tool == "OBJECTS"
        ):
                bx1, by1 = box_select_start
                bx2, by2 = (
                    box_select_current if box_select_current is not None else box_select_start
                )
                zx = min(bx1, bx2)
                zy = min(by1, by2)
                zw = abs(bx2 - bx1)
                zh = abs(by2 - by1)
                left, top = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(zx), float(zy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                w = max(1, int(round(float(zw) * float(sw_bg) / float(bg_w))))
                h = max(1, int(round(float(zh) * float(sh_bg) / float(bg_h))))
                pygame.draw.rect(map_surf, (120, 200, 255), pygame.Rect(left, top, w, h), 2)














        # --- [추가] 마스크(이동 구역) 표시 ---
        if show_mask and mask_surf_alpha:
                mask_key = (id(mask_surf_alpha), zoom_level)
                if mask_key not in scaled_cache:
                    mw, mh = mask_surf_alpha.get_size()
                    scaled_cache[mask_key] = pygame.transform.scale(mask_surf_alpha, (int(mw * zoom_level), int(mh * zoom_level)))
        
                # 모든 오브젝트 위에 50% 투명도로 덮기
                map_surf.blit(scaled_cache[mask_key], (bg_blit_x, bg_blit_y))

















        # 격자: 배경 scaled 비율과 동일 변환(월드 격자선 = 배경 픽셀 열)
        _mh = map_surf.get_height()
        for gx in range(0, bg_w + 1, GRID_SIZE):
                lx, _ = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(gx), 0.0, bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                if 0 <= lx <= map_area_w:
                    pygame.draw.line(map_surf, (50, 50, 50), (lx, 0), (lx, _mh))
        for gy in range(0, bg_h + 1, GRID_SIZE):
                _, ly = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, 0.0, float(gy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                if 0 <= ly <= _mh:
                    pygame.draw.line(map_surf, (50, 50, 50), (0, ly), (map_area_w, ly))


















        # 고스트(미리보기)
        if selected_asset and sidebar_w < mx < SCREEN_W - right_panel_w and my > TOP_BAR_H:
                gzx, gzy = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(swx), float(swy), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                pygame.draw.circle(
                    map_surf, (255, 255, 0), (gzx, gzy), int(5 * zoom_level), 2
                )
                try:
                    if selected_asset in OBJ_ASSETS:
                        gh = float(OBJ_ASSETS.get(selected_asset, {}).get("height", 0) or 0)
                    elif selected_asset in CHAR_ASSETS:
                        gh = float(CHAR_ASSETS.get(selected_asset, {}).get("height", 0) or 0)
                    else:
                        gh = 0.0
                except Exception:
                    gh = 0.0
                if gh > 0.0:
                    _editor_draw_height_span_on_map(
                        map_surf,
                        float(bg_blit_x),
                        float(bg_blit_y),
                        float(swx),
                        float(swy),
                        gh,
                        bg_w,
                        bg_h,
                        sw_bg,
                        sh_bg,
                        selected=True,
                    )















        # 스텝 좌표 픽(Pos / WP+): 격자 스냅 위치 미리보기 (Shift=미세)
        if (is_picking_step_pos or is_picking_step_waypoints) and sidebar_w < mx < SCREEN_W - right_panel_w and my > TOP_BAR_H:
                prx, pry = editor_snap_pick_world_xy(wx, wy, GRID_SIZE, is_shift_pressed)
                gzx, gzy = world_to_map_surface_xy(
                    bg_blit_x, bg_blit_y, float(prx), float(pry), bg_w, bg_h, sw_bg, sh_bg, 0.0
                )
                cr = max(3, int(round(5 * float(zoom_level))))
                if not is_shift_pressed:
                    g = GRID_SIZE
                    x0w, y0w = float(prx), float(pry)
                    x1w, y1w = float(prx + g), float(pry + g)
                    c00 = world_to_map_surface_xy(bg_blit_x, bg_blit_y, x0w, y0w, bg_w, bg_h, sw_bg, sh_bg, 0.0)
                    c10 = world_to_map_surface_xy(bg_blit_x, bg_blit_y, x1w, y0w, bg_w, bg_h, sw_bg, sh_bg, 0.0)
                    c11 = world_to_map_surface_xy(bg_blit_x, bg_blit_y, x1w, y1w, bg_w, bg_h, sw_bg, sh_bg, 0.0)
                    c01 = world_to_map_surface_xy(bg_blit_x, bg_blit_y, x0w, y1w, bg_w, bg_h, sw_bg, sh_bg, 0.0)
                    poly = [
                        (int(round(float(c00[0]))), int(round(float(c00[1])))),
                        (int(round(float(c10[0]))), int(round(float(c10[1])))),
                        (int(round(float(c11[0]))), int(round(float(c11[1])))),
                        (int(round(float(c01[0]))), int(round(float(c01[1])))),
                    ]
                    try:
                        pygame.draw.lines(map_surf, (150, 255, 210), True, poly, 2)
                    except Exception:
                        pass
                pygame.draw.line(
                    map_surf,
                    (255, 255, 255),
                    (float(gzx) - cr, float(gzy)),
                    (float(gzx) + cr, float(gzy)),
                    2,
                )
                pygame.draw.line(
                    map_surf,
                    (255, 255, 255),
                    (float(gzx), float(gzy) - cr),
                    (float(gzx), float(gzy) + cr),
                    2,
                )
                pygame.draw.circle(
                    map_surf, (255, 230, 80), (int(round(float(gzx))), int(round(float(gzy)))), max(2, cr // 3), 1
                )

        # FLOW 모드: 맵 위에 그려진 내용을 지우고 네트워크 다이어그램만 표시
        if edit_mode == "FLOW":
            map_surf.fill((22, 24, 30))
            flow_hit_boxes = _editor_flow_paint_diagram(
                map_surf,
                pygame.Rect(0, 0, map_area_w, map_view_h),
                flow_graph,
                flow_scroll_x,
                flow_scroll_y,
                font,
                title_font,
            )

        # 메인 화면에 맵 붙이기
        screen.blit(map_surf, (sidebar_w, TOP_BAR_H))
        if edit_mode == "FLOW":
            screen.blit(
                font.render(
                    "우클릭 드래그: 이동 · 휠: 세로 · Shift+휠: 가로",
                    True,
                    (120, 130, 150),
                ),
                (sidebar_w + 12, TOP_BAR_H + 6),
            )

        flow_back_btn = None
        if edit_mode == "FLOW" and flow_opened_settings and (
            show_event_config
            or show_zone_config
            or show_bgzone_config
            or show_step_config
            or any_char_modal_open()
        ):
            flow_back_btn = pygame.Rect(sidebar_w + 12, TOP_BAR_H + 8, 168, 30)
            pygame.draw.rect(screen, (48, 52, 72), flow_back_btn, border_radius=4)
            pygame.draw.rect(screen, (160, 180, 220), flow_back_btn, 1, border_radius=4)
            screen.blit(font.render("← FLOW 로 돌아가기", True, (230, 240, 255)), (flow_back_btn.x + 10, flow_back_btn.y + 7))



















        # [NEW_UI_ADD] 1. 좌측 상단 모드 전환 — MAP / EVENT / FLOW / BASEBALL
        bb_ed.draw_mode_tabs(screen, font, sidebar_w, TOP_BAR_H, edit_mode)

        # (키 디버그 표시는 하단 상태바 위에서 처리)













        # --- [4] UI: 상단 맵 목록 바 ---
        pygame.draw.rect(screen, (45, 45, 45), (sidebar_w, 0, map_area_w, TOP_BAR_H))
        pygame.draw.line(screen, (100, 100, 100), (sidebar_w, TOP_BAR_H-1), (sidebar_w + map_area_w, TOP_BAR_H-1))
        merge_enabled = bool(
            edit_mode == "MAP"
            and map_tool == "OBJECTS"
            and selected_nodes
            and all(n in objs for n in selected_nodes)
        )
        merge_bg = (70, 75, 45) if merge_enabled else (45, 45, 45)
        merge_bd = (210, 190, 95) if merge_enabled else (95, 95, 95)
        merge_fg = (255, 240, 170) if merge_enabled else (145, 145, 145)
        pygame.draw.rect(screen, (55, 50, 70), studio_btn, border_radius=5)
        pygame.draw.rect(screen, (190, 170, 230), studio_btn, 2, border_radius=5)
        screen.blit(font.render("스튜디오", True, (245, 235, 255)), (studio_btn.x + 9, studio_btn.y + 10))
        pygame.draw.rect(screen, merge_bg, merge_obj_btn, border_radius=5)
        pygame.draw.rect(screen, merge_bd, merge_obj_btn, 2, border_radius=5)
        screen.blit(font.render("MERGE", True, merge_fg), (merge_obj_btn.x + 12, merge_obj_btn.y + 10))
        font_btn_bg = (75, 60, 90) if font_ed_state.get("show") else (60, 55, 80)
        pygame.draw.rect(screen, font_btn_bg, font_settings_btn, border_radius=5)
        pygame.draw.rect(screen, (200, 170, 230), font_settings_btn, 2, border_radius=5)
        screen.blit(font.render("FONT", True, (245, 240, 255)), (font_settings_btn.x + 14, font_settings_btn.y + 10))
        dlg_btn_bg = (45, 80, 70) if dlg_ed_state.get("show") else (40, 62, 56)
        pygame.draw.rect(screen, dlg_btn_bg, dialog_mgr_btn, border_radius=5)
        pygame.draw.rect(screen, (140, 210, 180), dialog_mgr_btn, 2, border_radius=5)
        screen.blit(font.render("DIALOG", True, (230, 255, 240)), (dialog_mgr_btn.x + 8, dialog_mgr_btn.y + 10))
        pygame.draw.rect(screen, (55, 75, 95), export_map_btn, border_radius=5)
        pygame.draw.rect(screen, (140, 170, 210), export_map_btn, 2, border_radius=5)
        screen.blit(font.render("PNG", True, (240, 248, 255)), (export_map_btn.x + 18, export_map_btn.y + 10))
        # 맵 탭 가로 슬라이드 (넘치면 ◀▶)
        _mt = map_tab_bar_ui or _editor_map_tab_bar_layout(
            sidebar_w, merge_obj_btn.x, len(map_list), map_tab_scroll_x
        )
        _clip = _mt.get("clip") or pygame.Rect(0, 0, 0, 0)
        _la = _mt.get("left_arrow")
        _ra = _mt.get("right_arrow")
        _sx = int(_mt.get("scroll_x") or 0)
        _max_sx = int(_mt.get("max_scroll") or 0)
        if _la is not None:
            _en = _sx > 0
            pygame.draw.rect(
                screen, (70, 70, 70) if _en else (50, 50, 50), _la, border_radius=5
            )
            pygame.draw.rect(
                screen, (200, 200, 200) if _en else (90, 90, 90), _la, 1, border_radius=5
            )
            screen.blit(
                font.render("◀", True, (255, 255, 255) if _en else (120, 120, 120)),
                (_la.x + 6, _la.y + 7),
            )
        if _ra is not None:
            _en = _sx < _max_sx
            pygame.draw.rect(
                screen, (70, 70, 70) if _en else (50, 50, 50), _ra, border_radius=5
            )
            pygame.draw.rect(
                screen, (200, 200, 200) if _en else (90, 90, 90), _ra, 1, border_radius=5
            )
            screen.blit(
                font.render("▶", True, (255, 255, 255) if _en else (120, 120, 120)),
                (_ra.x + 6, _ra.y + 7),
            )
        if _clip.width > 0 and map_list:
            prev_clip = screen.get_clip()
            screen.set_clip(_clip)
            for i, m_name in enumerate(map_list):
                m_rect = pygame.Rect(
                    _clip.x + i * EDITOR_MAP_TAB_STRIDE - _sx,
                    EDITOR_MAP_TAB_Y,
                    EDITOR_MAP_TAB_W,
                    EDITOR_MAP_TAB_H,
                )
                if m_rect.right < _clip.left or m_rect.left > _clip.right:
                    continue
                m_color = (255, 215, 0) if i == cur_idx else (180, 180, 180)
                pygame.draw.rect(screen, (60, 60, 60), m_rect, border_radius=5)
                if i == cur_idx:
                    pygame.draw.rect(screen, (255, 215, 0), m_rect, 2, border_radius=5)
                label = font.render(str(m_name), True, m_color)
                # 긴 맵 이름: 탭 안에 맞게 살짝 클립
                if label.get_width() > EDITOR_MAP_TAB_W - 12:
                    try:
                        label = pygame.transform.smoothscale(
                            label,
                            (EDITOR_MAP_TAB_W - 12, label.get_height()),
                        )
                    except Exception:
                        pass
                screen.blit(label, (m_rect.x + 6, m_rect.y + 7))
            screen.set_clip(prev_clip)















        # --- [5] UI: 좌측 오브젝트 목록 (이중 구조) ---
        pygame.draw.rect(screen, (40, 40, 40), (0, TOP_BAR_H, sidebar_w, map_view_h))

        if edit_mode == "MAP":
            # 1. 제목 위치: TOP_BAR_H에서 10픽셀만 더 내림
            list_title_y = TOP_BAR_H + 10
            screen.blit(title_font.render("PLACED (category)", True, (200, 255, 200)), (10, list_title_y))

            # MAP 모드: OBJECTS / ZONES / BGZONES / PRESENCE 토글 버튼
            tool_w = max(40, (sidebar_w - 40) // 4)
            tool_btn_obj = pygame.Rect(8, left_list_tops["map_tools"], tool_w, 28)
            tool_btn_zone = pygame.Rect(tool_btn_obj.right + 4, left_list_tops["map_tools"], tool_w, 28)
            tool_btn_bgz = pygame.Rect(tool_btn_zone.right + 4, left_list_tops["map_tools"], tool_w, 28)
            tool_btn_pres = pygame.Rect(tool_btn_bgz.right + 4, left_list_tops["map_tools"], tool_w, 28)
            for tb in (tool_btn_obj, tool_btn_zone, tool_btn_bgz, tool_btn_pres):
                pygame.draw.rect(screen, (70, 70, 70), tb)
            if map_tool == "OBJECTS":
                pygame.draw.rect(screen, (255, 215, 0), tool_btn_obj, 2)
            elif map_tool == "ZONES":
                pygame.draw.rect(screen, (255, 215, 0), tool_btn_zone, 2)
            elif map_tool == "BGZONES":
                pygame.draw.rect(screen, (255, 215, 0), tool_btn_bgz, 2)
            else:
                pygame.draw.rect(screen, (255, 215, 0), tool_btn_pres, 2)
            screen.blit(font.render("OBJ", True, (255, 255, 255)), (tool_btn_obj.x + 10, tool_btn_obj.y + 4))
            screen.blit(font.render("EVT", True, (255, 255, 255)), (tool_btn_zone.x + 10, tool_btn_zone.y + 4))
            screen.blit(font.render("BG", True, (255, 255, 255)), (tool_btn_bgz.x + 12, tool_btn_bgz.y + 4))
            screen.blit(font.render("PRE", True, (255, 255, 255)), (tool_btn_pres.x + 8, tool_btn_pres.y + 4))

            # MAP: 맵 화면 기본값 (틸트/쉬어) — 항상 표시
            map_field_btn = pygame.Rect(8, left_list_tops["map_field_btn"], sidebar_w - 16, 28)
            _mf = (flow.world_data.get(map_id, {}) or {}).get("field")
            _mf_on = isinstance(_mf, dict) and bool(_mf)
            pygame.draw.rect(screen, (55, 70, 55) if _mf_on else (60, 60, 60), map_field_btn)
            pygame.draw.rect(screen, (140, 200, 140) if _mf_on else (120, 120, 120), map_field_btn, 1)
            screen.blit(
                font.render("맵 화면 기본 (틸트/FX)", True, (255, 255, 255)),
                (map_field_btn.x + 8, map_field_btn.y + 6),
            )

            # MAP / ZONES: Add Event Box 버튼
            add_zone_btn = pygame.Rect(8, left_list_tops["map_zone_btn"], sidebar_w - 16, 28)
            if map_tool == "ZONES":
                pygame.draw.rect(screen, (50, 80, 50), add_zone_btn)
                pygame.draw.rect(screen, (110, 160, 110), add_zone_btn, 1)
                screen.blit(font.render("+ ADD EVENT BOX", True, (255, 255, 255)), (add_zone_btn.x + 10, add_zone_btn.y + 6))

            # OBJECTS: 뷰 숨김 — 큰것 / 선택숨김(H) / 전부보임
            if map_tool == "OBJECTS":
                _vw = max(40, (sidebar_w - 24) // 3)
                _vy = left_list_tops["map_zone_btn"]
                btn_hide_big = pygame.Rect(8, _vy, _vw, 28)
                btn_hide_sel = pygame.Rect(btn_hide_big.right + 4, _vy, _vw, 28)
                btn_hide_clr = pygame.Rect(btn_hide_sel.right + 4, _vy, _vw, 28)
                for _b, _on, _lab in (
                    (btn_hide_big, editor_hide_large, "큰것"),
                    (btn_hide_sel, bool(editor_view_hidden_keys), "선택"),
                    (btn_hide_clr, False, "보임"),
                ):
                    pygame.draw.rect(screen, (70, 70, 70), _b)
                    if _on:
                        pygame.draw.rect(screen, (255, 215, 0), _b, 2)
                    else:
                        pygame.draw.rect(screen, (100, 100, 100), _b, 1)
                    screen.blit(font.render(_lab, True, (255, 255, 255)), (_b.x + 6, _b.y + 5))

            # MAP / BGZONES: Add BG Box 버튼
            add_bgzone_btn = pygame.Rect(8, left_list_tops["map_bgzone_btn"], sidebar_w - 16, 28)
            if map_tool == "BGZONES":
                pygame.draw.rect(screen, (55, 60, 90), add_bgzone_btn)
                pygame.draw.rect(screen, (130, 160, 200), add_bgzone_btn, 1)
                screen.blit(font.render("+ ADD BG BOX", True, (255, 255, 255)), (add_bgzone_btn.x + 18, add_bgzone_btn.y + 6))

            # MAP / PRESENCE: Add Presence Box 버튼
            add_presence_btn = pygame.Rect(8, left_list_tops["map_presence_btn"], sidebar_w - 16, 28)
            if map_tool == "PRESENCE":
                pygame.draw.rect(screen, (90, 55, 70), add_presence_btn)
                pygame.draw.rect(screen, (200, 130, 160), add_presence_btn, 1)
                screen.blit(font.render("+ ADD PRESENCE", True, (255, 255, 255)), (add_presence_btn.x + 8, add_presence_btn.y + 6))
            if map_tool == "OBJECTS":
                list_start_y = left_list_tops["map_objects"]
                placed_rows = _editor_filter_collapsed_rows(
                    build_editor_placed_list_rows(objs, npcs),
                    left_placed_collapsed,
                )
                for i, row in enumerate(placed_rows):
                    item_y = list_start_y + (i * LINE_H) + scroll_y_left
                    if not (TOP_BAR_H + 30 < item_y < sidebar_list_bottom):
                        continue
                    label_x = 8
                    if row["kind"] == "header":
                        key = row["label"]
                        mark = _editor_collapse_mark(left_placed_collapsed, key)
                        hdr = f"{mark} {key}"
                        hdr_rect = pygame.Rect(label_x, item_y, sidebar_w - label_x - 6, LINE_H)
                        screen.blit(
                            title_font.render(hdr, True, (100, 170, 120)),
                            (label_x, item_y),
                        )
                        if _editor_sidebar_list_tooltip_ok(
                            show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                        ) and hdr_rect.collidepoint(mx, my):
                            sidebar_list_tooltip = (mx, my, "클릭: 접기/펼치기")
                        continue
                    node = row["node"]
                    is_sel = node in selected_nodes or selected_node is node
                    txt_color = (255, 255, 0) if is_sel else (180, 180, 180)
                    prefix = "◎ " if row["kind"] == "npc" else "· "
                    body = row["label"]
                    max_body_w = max(
                        24,
                        sidebar_w - label_x - 8 - _editor_font_line_width(font, prefix),
                    )
                    vb_left = sidebar_w - 50
                    max_body_w = max(
                        24,
                        vb_left - label_x - 6 - _editor_font_line_width(font, prefix),
                    )
                    body_vis, _cut = _editor_truncate_text_to_width(font, body, max_body_w)
                    label = f"{prefix}{body_vis}"
                    row_rect = pygame.Rect(label_x, item_y, vb_left - label_x - 4, LINE_H)
                    screen.blit(font.render(label, True, txt_color), (label_x, item_y))
                    if row["kind"] == "npc":
                        vb = pygame.Rect(sidebar_w - 50, item_y + 2, 44, LINE_H - 6)
                        pygame.draw.rect(screen, (55, 75, 100), vb)
                        pygame.draw.rect(screen, (130, 160, 200), vb, 1)
                        screen.blit(font.render("Inst", True, (220, 230, 255)), (vb.x + 4, vb.y + 2))
                    if _editor_sidebar_list_tooltip_ok(
                        show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                    ) and row_rect.collidepoint(mx, my):
                        tip = f"{body}\n({int(node.pos[0])}, {int(node.pos[1])})"
                        sidebar_list_tooltip = (mx, my, tip)

            elif map_tool == "ZONES":
                # ZONES 목록 (현재 맵에 깔린 이벤트 박스들)
                zones = flow.world_data.get(map_id, {}).get("event_zones", [])
                list_start_y = left_list_tops["map_objects"]
                for i, z in enumerate(zones):
                    item_y = list_start_y + (i * LINE_H) + scroll_y_left
                    if not (TOP_BAR_H + 30 < item_y < sidebar_list_bottom):
                        continue
                    is_sel = (selected_zone_idx == i)
                    txt_color = (255, 255, 0) if is_sel else (180, 180, 180)
                    name = z.get("name") or f"zone_{i}"
                    eid = z.get("event_id") or ""
                    prefix = " > " if is_sel else "   "
                    label_x = 8
                    vb_left = sidebar_w - 50
                    max_name_w = max(20, vb_left - label_x - 6 - _editor_font_line_width(font, prefix))
                    name_vis, _nc = _editor_truncate_text_to_width(font, name, max_name_w)
                    label = f"{prefix}{name_vis}"
                    row_rect = pygame.Rect(label_x, item_y, vb_left - label_x - 4, LINE_H)
                    screen.blit(font.render(label, True, txt_color), (label_x, item_y))
                    if _editor_sidebar_list_tooltip_ok(
                        show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                    ) and row_rect.collidepoint(mx, my):
                        sidebar_list_tooltip = (
                            mx,
                            my,
                            name if not eid else f"{name}\nevent_id: {eid}",
                        )

                    # View 버튼
                    vb = pygame.Rect(sidebar_w - 50, item_y + 2, 44, LINE_H - 6)
                    pygame.draw.rect(screen, (55, 75, 100), vb)
                    pygame.draw.rect(screen, (130, 160, 200), vb, 1)
                    screen.blit(font.render("View", True, (220, 230, 255)), (vb.x + 4, vb.y + 2))

            elif map_tool == "BGZONES":
                zones = flow.world_data.get(map_id, {}).get("bg_zones", [])
                list_start_y = left_list_tops["map_bgzones"]
                for i, z in enumerate(zones):
                    item_y = list_start_y + (i * LINE_H) + scroll_y_left
                    if not (TOP_BAR_H + 30 < item_y < sidebar_list_bottom):
                        continue
                    is_sel = (selected_bgzone_idx == i)
                    txt_color = (255, 255, 0) if is_sel else (180, 180, 180)
                    name = z.get("name") or f"bg_{i}"
                    prefix = " > " if is_sel else "   "
                    label_x = 8
                    vb_left = sidebar_w - 50
                    max_name_w = max(20, vb_left - label_x - 6 - _editor_font_line_width(font, prefix))
                    name_vis, _bc = _editor_truncate_text_to_width(font, name, max_name_w)
                    label = f"{prefix}{name_vis}"
                    row_rect = pygame.Rect(label_x, item_y, vb_left - label_x - 4, LINE_H)
                    screen.blit(font.render(label, True, txt_color), (label_x, item_y))
                    if _editor_sidebar_list_tooltip_ok(
                        show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                    ) and row_rect.collidepoint(mx, my):
                        sidebar_list_tooltip = (mx, my, name)

                    vb = pygame.Rect(sidebar_w - 50, item_y + 2, 44, LINE_H - 6)
                    pygame.draw.rect(screen, (55, 75, 100), vb)
                    pygame.draw.rect(screen, (130, 160, 200), vb, 1)
                    screen.blit(font.render("View", True, (220, 230, 255)), (vb.x + 4, vb.y + 2))

            elif map_tool == "PRESENCE":
                zones = flow.world_data.get(map_id, {}).get("presence_zones", [])
                list_start_y = left_list_tops["map_presences"]
                for i, z in enumerate(zones):
                    item_y = list_start_y + (i * LINE_H) + scroll_y_left
                    if not (TOP_BAR_H + 30 < item_y < sidebar_list_bottom):
                        continue
                    is_sel = (selected_presence_idx == i)
                    txt_color = (255, 255, 0) if is_sel else (180, 180, 180)
                    name = z.get("name") or f"presence_{i}"
                    prefix = " > " if is_sel else "   "
                    label_x = 8
                    vb_left = sidebar_w - 50
                    max_name_w = max(20, vb_left - label_x - 6 - _editor_font_line_width(font, prefix))
                    name_vis, _pc = _editor_truncate_text_to_width(font, name, max_name_w)
                    label = f"{prefix}{name_vis}"
                    row_rect = pygame.Rect(label_x, item_y, vb_left - label_x - 4, LINE_H)
                    screen.blit(font.render(label, True, txt_color), (label_x, item_y))
                    if _editor_sidebar_list_tooltip_ok(
                        show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                    ) and row_rect.collidepoint(mx, my):
                        sidebar_list_tooltip = (mx, my, name)
                    vb = pygame.Rect(sidebar_w - 50, item_y + 2, 44, LINE_H - 6)
                    pygame.draw.rect(screen, (55, 75, 100), vb)
                    pygame.draw.rect(screen, (130, 160, 200), vb, 1)
                    screen.blit(font.render("View", True, (220, 230, 255)), (vb.x + 4, vb.y + 2))

        elif edit_mode == "BASEBALL":
            bb_ed.draw_left_panel(
                screen,
                font,
                title_font,
                baseball_ed,
                map_id,
                objs,
                TOP_BAR_H,
                sidebar_w,
                map_view_h,
                selected_nodes=selected_nodes,
                list_scroll=scroll_y_left,
            )

        elif edit_mode == "RACING":
            rc_ed.draw_left_panel(
                screen,
                font,
                title_font,
                racing_ed,
                map_id,
                TOP_BAR_H,
                sidebar_w,
                map_view_h,
                list_scroll=scroll_y_left,
            )

        elif edit_mode == "FLOW":
            screen.blit(
                title_font.render("캐릭터 / 오브젝트 / 이벤트박스", True, (255, 230, 180)),
                (10, TOP_BAR_H + 6),
            )
            screen.blit(
                font.render("타입 전체 + 현재 맵 이벤트박스 · 클릭 → 차트", True, (130, 145, 165)),
                (10, TOP_BAR_H + 26),
            )
            screen.blit(
                font.render("휠=차트 스크롤 · Shift+휠=가로 · 드래그=이동", True, (110, 125, 145)),
                (10, TOP_BAR_H + 44),
            )
            list_start_y = left_list_tops["flow"]
            placed_rows = _editor_filter_collapsed_rows(
                _editor_flow_catalog_rows(flow.world_data, map_id),
                flow_placed_collapsed,
            )
            for i, row in enumerate(placed_rows):
                item_y = list_start_y + (i * LINE_H) + scroll_y_left
                if not (TOP_BAR_H + 28 < item_y < sidebar_list_bottom):
                    continue
                label_x = 8
                if row["kind"] == "header":
                    key = row["label"]
                    mark = _editor_collapse_mark(flow_placed_collapsed, key)
                    hdr = f"{mark} {key}"
                    hdr_rect = pygame.Rect(label_x, item_y, sidebar_w - 16, LINE_H)
                    hdr_color = (255, 215, 120) if key == FLOW_EVENT_LINKED_HEADER else (180, 220, 255)
                    screen.blit(title_font.render(hdr, True, hdr_color), (label_x + 4, item_y + 2))
                    if _editor_sidebar_list_tooltip_ok(
                        show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                    ) and hdr_rect.collidepoint(mx, my):
                        sidebar_list_tooltip = (mx, my, "클릭: 접기/펼치기")
                    continue
                sel = False
                rname = row.get("name")
                rkind = row.get("kind")
                if 0 <= flow_selected_entity_idx < len(flow_entity_entries):
                    se = flow_entity_entries[flow_selected_entity_idx]
                    sel = _editor_flow_row_matches_entry(row, se)
                ent_meta = None
                for ent in flow_entity_entries:
                    if _editor_flow_row_matches_entry(row, ent):
                        ent_meta = ent
                        break
                if rkind == "zone":
                    col = (255, 255, 0) if sel else (150, 210, 150)
                elif (ent_meta or {}).get("event_ids"):
                    col = (255, 255, 0) if sel else (220, 200, 140)
                else:
                    col = (255, 255, 0) if sel else (190, 195, 210)
                prefix = ">" if sel else ("▣ " if rkind == "zone" else " ")
                name = row.get("label") or rname or ""
                n_ev = len((ent_meta or {}).get("event_ids") or [])
                suffix = f"  ev×{n_ev}" if n_ev else ""
                row_rect = pygame.Rect(label_x, item_y, sidebar_w - 16, LINE_H)
                screen.blit(
                    font.render(f"{prefix} {name}{suffix}", True, col),
                    (label_x + 4, item_y + 4),
                )
                if _editor_sidebar_list_tooltip_ok(
                    show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                ) and row_rect.collidepoint(mx, my):
                    evs = ", ".join(sorted((ent_meta or {}).get("event_ids") or []))
                    tip = f"{name}\n이벤트: {evs or '(없음)'}"
                    sidebar_list_tooltip = (mx, my, tip)

        elif edit_mode == "EVENT":
            screen.blit(title_font.render("EVENT LIST", True, (200, 255, 200)), (10, TOP_BAR_H + 6))
            add_rect = pygame.Rect(8, EVENT_ADD_Y, sidebar_w - 16, EVENT_ADD_H)
            pygame.draw.rect(screen, (50, 100, 50), add_rect)
            pygame.draw.rect(screen, (100, 180, 100), add_rect, 1)
            screen.blit(font.render("+ ADD EVENT", True, (255, 255, 255)), (add_rect.x + 10, add_rect.y + 6))

            y_ptr = EVENT_LIST_START_Y + scroll_y_left
            for cat in EDITOR_EVENT_SECTIONS:
                if TOP_BAR_H < y_ptr < sidebar_list_bottom:
                    screen.blit(title_font.render(f"[{cat}]", True, (100, 200, 100)), (10, y_ptr))
                y_ptr += LINE_H

                for eid, edata in _editor_sorted_events_in_section(
                    all_events, map_id, cat
                ):
                    is_sel = eid == current_event_id
                    txt_color = (255, 255, 0) if is_sel else (180, 180, 180)
                    prefix = " > " if is_sel else "    "
                    disp = _editor_event_list_label(cat, eid, edata)
                    label_x = 14
                    vb_left = sidebar_w - 50
                    max_disp_w = max(24, vb_left - label_x - 6 - _editor_font_line_width(font, prefix))
                    disp_vis, _dc = _editor_truncate_text_to_width(font, disp, max_disp_w)
                    if TOP_BAR_H < y_ptr < sidebar_list_bottom:
                        screen.blit(font.render(f"{prefix}{disp_vis}", True, txt_color), (label_x, y_ptr))
                        vb = pygame.Rect(sidebar_w - 50, y_ptr + 2, 44, LINE_H - 6)
                        pygame.draw.rect(screen, (55, 75, 100), vb)
                        pygame.draw.rect(screen, (130, 160, 200), vb, 1)
                        screen.blit(font.render("View", True, (220, 230, 255)), (vb.x + 4, vb.y + 2))
                        row_rect = pygame.Rect(label_x, y_ptr, vb_left - label_x - 4, LINE_H)
                        if _editor_sidebar_list_tooltip_ok(
                            show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                        ) and row_rect.collidepoint(mx, my):
                            tip_lines = [disp]
                            if disp != eid:
                                tip_lines.append(f"id: {eid}")
                            mid = str((edata or {}).get("map_id") or "").strip()
                            if mid and mid not in ("ALL", "__GLOBAL__"):
                                tip_lines.append(f"map: {mid}")
                            tip_lines.append("더블클릭: 해당 맵으로 이동")
                            sidebar_list_tooltip = (mx, my, "\n".join(tip_lines))
                    y_ptr += LINE_H

        _lt_sb, _lch_sb = _editor_left_list_metrics(
            edit_mode,
            map_tool,
            map_id,
            objs,
            npcs,
            flow,
            all_events,
            LINE_H,
            TOP_BAR_H,
            EVENT_LIST_START_Y,
            left_placed_collapsed,
            flow_entity_entries=flow_entity_entries,
            flow_placed_collapsed=flow_placed_collapsed,
            baseball_tool=str(baseball_ed.get("tool") or "ZONES"),
            racing_state=racing_ed,
        )
        scroll_y_left, _ = _editor_paint_sidebar_scrollbar(
            screen, 0, sidebar_w, _lt_sb, sidebar_list_bottom, _lch_sb, scroll_y_left
        )















        # --- [6] UI: 우측 에셋 바 & 하단 상태 바 (FLOW는 좌측 목록+차트만) ---
        if right_panel_w > 0:
            pygame.draw.rect(
                screen, (45, 45, 45), (SCREEN_W - right_panel_w, TOP_BAR_H, right_panel_w, map_view_h)
            )
        if edit_mode in ("MAP", "BASEBALL") and right_panel_w > 0:
            _rbx = SCREEN_W - right_panel_w
            thumb_toggle_draw = pygame.Rect(_rbx + 4, 6, right_sidebar_w - 8, 34)
            pygame.draw.rect(screen, (52, 56, 72), thumb_toggle_draw)
            pygame.draw.rect(
                screen,
                (130, 140, 180) if editor_smooth_sidebar_thumbs else (90, 100, 120),
                thumb_toggle_draw,
                2,
            )
            _tl = "썸네일: 부드럽게 (F8)" if editor_smooth_sidebar_thumbs else "썸네일: 픽셀 (F8)"
            screen.blit(font.render(_tl, True, (230, 230, 235)), (_rbx + 8, 14))
            add_res_draw = _editor_right_add_resource_btn_rect(_rbx, right_sidebar_w)
            pygame.draw.rect(screen, (58, 72, 58), add_res_draw, border_radius=4)
            pygame.draw.rect(screen, (140, 190, 130), add_res_draw, 1, border_radius=4)
            screen.blit(
                font.render("+ 리소스 (캐릭터·오브젝트)", True, (230, 245, 225)),
                (add_res_draw.x + 8, add_res_draw.y + 5),
            )
            if add_res_draw.collidepoint(mx, my):
                sidebar_list_tooltip = (mx, my, "PNG/폴더를 가져와 object_defs·char_defs 에 등록")

            _vb = _editor_right_sidebar_view_bottom(
                screen_h=SCREEN_H,
                edit_mode=edit_mode if edit_mode == "MAP" else "MAP",
                map_tool=map_tool,
                selected_nodes=selected_nodes,
                sidebar_w=sidebar_w,
                event_preview_sel=event_preview_sel,
            )
            _rt_draw = _editor_right_map_list_top()
            y_ptr = _rt_draw + scroll_y_right
            _rbx_list = SCREEN_W - right_panel_w
            _asset_cats = categories
            if edit_mode == "BASEBALL" and str(baseball_ed.get("tool") or "ZONES") == "ZONES":
                _asset_cats = bb_ed.filter_right_categories(categories)

            for line in _editor_right_map_lines(_asset_cats, right_asset_collapsed):
                if line["kind"] == "header":
                    cat = line["cat"]
                    mark = _editor_collapse_mark(right_asset_collapsed, cat)
                    hdr = f"{mark} [{cat}] ({line['count']})"
                    if 0 < y_ptr < _vb:
                        hdr_rect = pygame.Rect(_rbx_list + 6, y_ptr, right_sidebar_w - 12, LINE_H)
                        screen.blit(title_font.render(hdr, True, (100, 200, 255)), (_rbx_list + 10, y_ptr))
                        if _editor_sidebar_list_tooltip_ok(
                            show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm
                        ) and hdr_rect.collidepoint(mx, my):
                            sidebar_list_tooltip = (mx, my, "클릭: 접기/펼치기")
                    y_ptr += LINE_H
                    continue

                cat = line["cat"]
                item = line["name"]
                kind = "char" if cat == "CHAR (NPC)" else "obj"
                thumb = _sidebar_asset_thumbnail(
                    kind, item, sidebar_thumb_cache, editor_smooth_sidebar_thumbs
                )
                tx = _rbx_list + 6
                if 0 < y_ptr < _vb:
                    screen.blit(thumb, (tx, y_ptr + max(0, (LINE_H - _SIDEBAR_THUMB_PX) // 2)))
                    color = (0, 255, 0) if selected_asset == item else (200, 200, 200)
                    label_x = tx + _SIDEBAR_THUMB_PX + 5
                    def_w = 48
                    del_w = 22
                    max_item_w = max(24, SCREEN_W - 8 - label_x - def_w - del_w)
                    item_vis, _ic = _editor_truncate_text_to_width(font, item, max_item_w)
                    screen.blit(font.render(item_vis, True, color), (label_x, y_ptr + 4))
                    db = _editor_right_map_side_btn_rect(
                        _rbx_list, right_sidebar_w, y_ptr, LINE_H
                    )
                    xb = _editor_right_map_del_btn_rect(
                        _rbx_list, right_sidebar_w, y_ptr, LINE_H
                    )
                    if cat == "CHAR (NPC)":
                        pygame.draw.rect(screen, (55, 90, 70), db)
                        pygame.draw.rect(screen, (130, 200, 140), db, 1)
                        screen.blit(font.render("NPC", True, (220, 255, 230)), (db.x + 8, db.y + 2))
                    else:
                        pygame.draw.rect(screen, (55, 48, 30), db)
                        pygame.draw.rect(screen, (180, 150, 90), db, 1)
                        screen.blit(font.render("Evt", True, (255, 240, 210)), (db.x + 10, db.y + 2))
                    pygame.draw.rect(screen, (90, 42, 42), xb, border_radius=3)
                    pygame.draw.rect(screen, (200, 120, 120), xb, 1, border_radius=3)
                    screen.blit(font.render("x", True, (255, 220, 220)), (xb.x + 5, xb.y + 2))
                    row_h = max(LINE_H, _SIDEBAR_THUMB_PX)
                    row_rect = pygame.Rect(tx, y_ptr, right_sidebar_w - 10 - def_w - del_w, row_h)
                    if _editor_sidebar_list_tooltip_ok(
                        show_event_config, show_zone_config, show_bgzone_config, show_step_config, show_multi_delete_confirm,
                        show_catalog_delete_confirm,
                    ) and row_rect.collidepoint(mx, my):
                        sidebar_list_tooltip = (mx, my, item)
                    elif xb.collidepoint(mx, my):
                        sidebar_list_tooltip = (mx, my, "목록에서 빼기 (이미지 파일은 남음)")
                y_ptr += LINE_H

            _rt_sb = _editor_right_map_list_top()
            _rch_sb = _editor_right_map_content_height(
                categories, LINE_H, right_asset_collapsed
            )
            scroll_y_right, _ = _editor_paint_sidebar_scrollbar(
                screen, SCREEN_W - right_panel_w, right_sidebar_w, _rt_sb, _vb, _rch_sb, scroll_y_right
            )

        elif edit_mode == "EVENT" and right_panel_w > 0:
            if current_event_id:
                sec_ev, _eid_ev, edata_ev = _editor_resolve_event_ref(
                    all_events, current_event_type, current_event_id
                )
                if sec_ev and sec_ev != current_event_type:
                    current_event_type = sec_ev
                if edata_ev:
                    # 선택된 이벤트 정보 표시
                    evt_title = edata_ev.get('title', 'No Title')
                    _hdr_x = SCREEN_W - right_panel_w + 10
                    _hdr_w = max(40, right_sidebar_w - 20)
                    ev_line = f"EVENT: {current_event_id}"
                    ev_vis, _he = _editor_truncate_text_to_width(title_font, ev_line, _hdr_w)
                    screen.blit(title_font.render(ev_vis, True, (255, 255, 100)), (_hdr_x, 45))
                    title_line = f"Title: {evt_title}"
                    tl_vis, _te = _editor_truncate_text_to_width(font, title_line, _hdr_w)
                    screen.blit(font.render(tl_vis, True, (200, 200, 200)), (_hdr_x, 70))
                    
                    pygame.draw.line(screen, (100, 100, 100), (SCREEN_W - right_panel_w + 5, 95), (SCREEN_W - 5, 95))
                    
                    # [스텝 리스트 출력 시작]
                    steps = list(edata_ev.get('steps') or [])
                    s_y = EDITOR_RIGHT_STEPS_TOP + scroll_y_steps
                    if not steps:
                        ins0 = pygame.Rect(SCREEN_W - right_panel_w + 10, s_y, 18, 18)
                        if 90 < s_y < sidebar_list_bottom:
                            pygame.draw.rect(screen, (60, 60, 60), ins0)
                            pygame.draw.rect(screen, (120, 120, 120), ins0, 1)
                            screen.blit(font.render("+", True, (220, 220, 220)), (ins0.x + 5, ins0.y + 1))
                            if _editor_step_list_tooltip_ok(
                                show_event_config, show_zone_config, show_bgzone_config, show_multi_delete_confirm
                            ) and ins0.collidepoint(mx, my):
                                sidebar_list_tooltip = (mx, my, ["맨 앞에 스텝 삽입"])
                    for i, step in enumerate(steps):
                        step_head, step_detail, step_tooltip = _editor_step_list_summary(i, step)
                        color = (255, 255, 0) if i == selected_step_idx else (180, 180, 180)
                        vb = pygame.Rect(SCREEN_W - 60, s_y + 2, 50, LINE_H - 6)
                        if 90 < s_y < sidebar_list_bottom:
                            _rbx_step = SCREEN_W - right_panel_w
                            _tx_step = _rbx_step + 15
                            _vb_x = SCREEN_W - 60
                            max_sw = max(24, _vb_x - 6 - _tx_step)
                            step_vis, _st = _editor_step_list_visible_line(
                                font, step_head, step_detail, max_sw, min_detail_chars=10
                            )
                            screen.blit(font.render(step_vis, True, color), (_tx_step, s_y))
                            row_rect = pygame.Rect(_rbx_step + 8, s_y - 1, right_sidebar_w - 16, LINE_H + 2)
                            if _editor_step_list_tooltip_ok(
                                show_event_config, show_zone_config, show_bgzone_config, show_multi_delete_confirm
                            ) and (row_rect.collidepoint(mx, my) or vb.collidepoint(mx, my)):
                                sidebar_list_tooltip = (mx, my, step_tooltip)
                        # 삽입(+) 버튼 (스텝 앞 — i==0 이면 맨 앞 삽입)
                        ins = pygame.Rect(SCREEN_W - right_panel_w + 10, s_y - 12, 18, 18)
                        if 90 < s_y < sidebar_list_bottom:
                            pygame.draw.rect(screen, (60, 60, 60), ins)
                            pygame.draw.rect(screen, (120, 120, 120), ins, 1)
                            screen.blit(font.render("+", True, (220, 220, 220)), (ins.x + 5, ins.y + 1))
                            if _editor_step_list_tooltip_ok(
                                show_event_config, show_zone_config, show_bgzone_config, show_multi_delete_confirm
                            ) and ins.collidepoint(mx, my):
                                tip = "맨 앞에 스텝 삽입" if i == 0 else f"스텝 {i} 앞에 삽입"
                                sidebar_list_tooltip = (mx, my, [tip])

                        # View 버튼
                        if 90 < s_y < sidebar_list_bottom:
                            pygame.draw.rect(screen, (55, 75, 100), vb)
                            pygame.draw.rect(screen, (130, 160, 200), vb, 1)
                            screen.blit(font.render("View", True, (220, 230, 255)), (vb.x + 6, vb.y + 2))

                        s_y += LINE_H
                    
                    # [+] 스텝 추가 버튼 (임시 시각화)
                    add_step_rect = pygame.Rect(SCREEN_W - right_panel_w + 10, s_y + 12, 120, 26)
                    if add_step_rect.y < SCREEN_H - 10:
                        pygame.draw.rect(screen, (60, 80, 60), add_step_rect)
                        pygame.draw.rect(screen, (120, 160, 120), add_step_rect, 1)
                        screen.blit(font.render("+ ADD STEP", True, (255, 255, 255)), (add_step_rect.x + 10, add_step_rect.y + 5))
            else:
                screen.blit(font.render("Select an event from left", True, (120, 120, 120)), (SCREEN_W - right_panel_w + 10, 100))

            if current_event_id:
                _sec_sb, _eid_sb, edata_sb = _editor_resolve_event_ref(
                    all_events, current_event_type, current_event_id
                )
                _steps_sb = list((edata_sb or {}).get("steps") or [])
                scroll_y_steps, _ = _editor_paint_sidebar_scrollbar(
                    screen,
                    SCREEN_W - right_panel_w,
                    right_sidebar_w,
                    EDITOR_RIGHT_STEPS_TOP,
                    sidebar_list_bottom,
                    len(_steps_sb) * LINE_H + 40,
                    scroll_y_steps,
                )












        # 하단 고정 영역(인스펙터 + 상태줄) 배경
        _chrome_y = SCREEN_H - EDITOR_MAP_BOTTOM_H
        pygame.draw.rect(screen, (18, 20, 24), (0, _chrome_y, SCREEN_W, EDITOR_MAP_BOTTOM_H))
        pygame.draw.line(screen, (58, 62, 72), (0, _chrome_y), (SCREEN_W, _chrome_y), 1)

        # [하단] EVENT 미리보기 엔티티 — 상호작용 설정 (MAP 인스펙터와 동일 버튼 배치)
        if edit_mode == "EVENT" and event_preview_sel and current_event_id:
            L = _editor_map_obj_inspector_layout(SCREEN_W, SCREEN_H, sidebar_w)
            pygame.draw.rect(screen, (24, 22, 32), L["bar"])
            ix = L["ix"]
            nm = str(event_preview_sel)
            kind = "NPC" if nm in CHAR_ASSETS else ("OBJ" if nm in OBJ_ASSETS else "?")
            screen.blit(
                font.render(f"미리보기: {nm} ({kind})", True, (220, 210, 255)),
                (ix, L["bar"].y + 8),
            )
            screen.blit(
                font.render("클릭=선택 · 더블클릭=타입 설정", True, (130, 140, 170)),
                (ix, L["bar"].y + 28),
            )
            btn_type = L.get("type_btn_rect") or pygame.Rect(L["bar"].right - 210, L["bar"].y + 6, 96, 22)
            btn_inst = L.get("inst_btn_rect") or pygame.Rect(L["bar"].right - 108, L["bar"].y + 6, 96, 22)
            pygame.draw.rect(screen, (48, 42, 70), btn_type)
            pygame.draw.rect(screen, (170, 140, 220), btn_type, 1)
            screen.blit(font.render("타입 설정", True, (240, 230, 255)), (btn_type.x + 10, btn_type.y + 4))
            ent_on_map, ent_kind = _editor_find_map_entity_by_name(event_preview_sel, objs, npcs)
            if ent_on_map:
                pygame.draw.rect(screen, (42, 48, 62), btn_inst)
                pygame.draw.rect(screen, (140, 170, 210), btn_inst, 1)
                screen.blit(
                    font.render("맵 인스턴스", True, (220, 235, 255)),
                    (btn_inst.x + 6, btn_inst.y + 4),
                )
            else:
                screen.blit(
                    font.render("(맵에 없음 → 타입만)", True, (110, 115, 135)),
                    (btn_inst.x - 148, btn_inst.y + 4),
                )

        # [하단] 단일 오브젝트/NPC 선택 시 height / zoom / sprite_tilt / wall_angle
        if edit_mode == "MAP" and map_tool == "OBJECTS" and len(selected_nodes) == 1:
            L = _editor_map_obj_inspector_layout(SCREEN_W, SCREEN_H, sidebar_w)
            pygame.draw.rect(screen, (22, 24, 28), L["bar"])
            hr = L["height_rect"]
            zr = L.get("zoom_rect")
            tr = L["tilt_rect"]
            yr = L.get("ysort_rect")
            lr = L.get("layer_rect")
            wr = L.get("wall_slider_rect")
            wv = L.get("wall_val_rect")
            w3 = L.get("wall_3d_rect")
            ix, row_h, row_t = L["ix"], L["row_h"], L["row_t"]
            row_w = L.get("row_w", row_t + 26)
            n0 = selected_nodes[0]
            screen.blit(font.render("높이", True, (195, 205, 225)), (ix, row_h + 3))
            pygame.draw.rect(screen, (14, 14, 18), hr)
            hc = (220, 235, 255) if obj_height_active else (110, 120, 140)
            pygame.draw.rect(screen, hc, hr, 1)
            hdisp = obj_height_buf if obj_height_active else str(
                int(round(float(getattr(n0, "height", 0) or 0)))
            )
            ed_txt.blit_field_value(
                screen, font, hdisp, hr, active=obj_height_active, session=text_edit, color=(235, 240, 250)
            )
            if zr is not None:
                screen.blit(font.render("zoom", True, (195, 205, 225)), (hr.right + 8, row_h + 3))
                pygame.draw.rect(screen, (14, 14, 18), zr)
                zc = (220, 235, 255) if obj_zoom_active else (110, 120, 140)
                pygame.draw.rect(screen, zc, zr, 1)
                if obj_zoom_active:
                    zdisp = obj_zoom_buf
                else:
                    try:
                        zdisp = str(round(float(getattr(n0, "entity_def_zoom", 1.0) or 1.0), 4))
                    except Exception:
                        zdisp = "1"
                ed_txt.blit_field_value(
                    screen, font, zdisp, zr, active=obj_zoom_active, session=text_edit, color=(235, 240, 250)
                )
            screen.blit(font.render("틸트(0~1)", True, (195, 205, 225)), (ix, row_t + 3))
            pygame.draw.rect(screen, (14, 14, 18), tr)
            c = (220, 235, 255) if obj_sprite_tilt_active else (110, 120, 140)
            pygame.draw.rect(screen, c, tr, 1)
            disp = obj_sprite_tilt_buf if obj_sprite_tilt_active else str(
                round(float(getattr(n0, "sprite_tilt", 1.0)), 4)
            )
            ed_txt.blit_field_value(
                screen, font, disp, tr, active=obj_sprite_tilt_active, session=text_edit, color=(235, 240, 250)
            )
            # 벽 각도 슬라이더 (FieldItem만)
            if isinstance(n0, FieldItem) and wr is not None:
                screen.blit(font.render("벽°", True, (195, 205, 225)), (ix, row_w + 3))
                try:
                    wa = _clamp_wall_angle_deg(getattr(n0, "wall_angle", 0.0))
                except Exception:
                    wa = 0.0
                pygame.draw.rect(screen, (40, 44, 52), wr, border_radius=4)
                pygame.draw.rect(
                    screen,
                    (120, 200, 255) if obj_wall_angle_dragging else (90, 110, 140),
                    wr,
                    1,
                    border_radius=4,
                )
                # 0/90/180/270 눈금
                for tick_a in (0, 90, 180, 270):
                    tx = wr.x + int(round((tick_a / 360.0) * wr.w))
                    pygame.draw.line(screen, (70, 80, 95), (tx, wr.y), (tx, wr.bottom), 1)
                knob_x = wr.x + int(round((wa / 360.0) * wr.w))
                knob = pygame.Rect(knob_x - 5, wr.y - 3, 10, wr.h + 6)
                pygame.draw.rect(screen, (100, 220, 255), knob, border_radius=3)
                if wv is not None:
                    pygame.draw.rect(screen, (14, 14, 18), wv)
                    pygame.draw.rect(screen, (110, 120, 140), wv, 1)
                    screen.blit(
                        font.render(f"{wa:.0f}", True, (235, 240, 250)),
                        (wv.x + 6, wv.y + 3),
                    )
                if w3 is not None:
                    on3 = field_wall_3d_flag(getattr(n0, "wall_3d", False))
                    pygame.draw.rect(screen, (18, 36, 42) if on3 else (14, 14, 18), w3)
                    pygame.draw.rect(
                        screen,
                        (100, 220, 255) if on3 else (110, 120, 140),
                        w3,
                        1,
                    )
                    screen.blit(
                        font.render(
                            "3D벽 ON" if on3 else "3D벽 off",
                            True,
                            (180, 245, 255) if on3 else (150, 155, 165),
                        ),
                        (w3.x + 6, w3.y + 3),
                    )
            if yr:
                cur_m = str(getattr(n0, "ysort_mode", "ground") or "ground").strip().lower()
                label = "정렬: 땅" if cur_m != "visual" else "정렬: 이미지"
                pygame.draw.rect(screen, (14, 14, 18), yr)
                pygame.draw.rect(screen, (110, 120, 140), yr, 1)
                screen.blit(font.render(label, True, (235, 240, 250)), (yr.x + 8, yr.y + 3))
            if lr:
                pygame.draw.rect(screen, (14, 14, 18), lr)
                lc = (220, 235, 255) if obj_layer_active else (110, 120, 140)
                pygame.draw.rect(screen, lc, lr, 1)
                ldisp = obj_layer_buf if obj_layer_active else str(int(getattr(n0, "layer", 0) or 0))
                if obj_layer_active:
                    ed_txt.blit_field_value(
                        screen, font, ldisp, lr, active=True, session=text_edit, color=(235, 240, 250)
                    )
                else:
                    screen.blit(font.render(f"layer: {ldisp}", True, (235, 240, 250)), (lr.x + 8, lr.y + 3))
            if n0 in npcs:
                btn_type = L.get("type_btn_rect") or pygame.Rect(L["bar"].right - 210, L["bar"].y + 6, 96, 22)
                btn_inst = L.get("inst_btn_rect") or pygame.Rect(L["bar"].right - 108, L["bar"].y + 6, 96, 22)
                pygame.draw.rect(screen, (45, 70, 55), btn_type)
                pygame.draw.rect(screen, (120, 180, 130), btn_type, 1)
                screen.blit(font.render("타입 설정", True, (220, 255, 230)), (btn_type.x + 6, btn_type.y + 4))
                pygame.draw.rect(screen, (45, 55, 80), btn_inst)
                pygame.draw.rect(screen, (130, 160, 200), btn_inst, 1)
                screen.blit(font.render("맵 인스턴스", True, (220, 230, 255)), (btn_inst.x + 6, btn_inst.y + 4))
            elif n0 in objs:
                btn_ot = L.get("type_btn_rect") or pygame.Rect(L["bar"].right - 210, L["bar"].y + 6, 96, 22)
                btn_oi = L.get("inst_btn_rect") or pygame.Rect(L["bar"].right - 108, L["bar"].y + 6, 96, 22)
                pygame.draw.rect(screen, (55, 48, 30), btn_ot)
                pygame.draw.rect(screen, (180, 150, 90), btn_ot, 1)
                screen.blit(font.render("타입 이벤트", True, (255, 240, 210)), (btn_ot.x + 4, btn_ot.y + 4))
                pygame.draw.rect(screen, (48, 42, 70), btn_oi)
                pygame.draw.rect(screen, (150, 140, 200), btn_oi, 1)
                screen.blit(font.render("맵 이벤트", True, (230, 225, 255)), (btn_oi.x + 10, btn_oi.y + 4))
            hint = "3D벽 ON: 0°여도 열원근 · 벽° 0=+X 90=+Y · [C]spawn [D]progress [A]bindings · 숨김=청색 고스트"
            screen.blit(font.render(hint, True, (120, 135, 160)), (ix, L["bar"].bottom - 16))

        # [하단 상태바] - 레이어 최상단에 배치하여 가림 방지
        pygame.draw.rect(
            screen, (15, 15, 15), (0, SCREEN_H - EDITOR_STATUS_BAR_H, SCREEN_W, EDITOR_STATUS_BAR_H)
        )
        _thumb_st = "smooth" if editor_smooth_sidebar_thumbs else "pixel"
        status_txt = (
            f"[{edit_mode}] MAP: {map_id} | ZOOM: {zoom_level:.1f}x | POS: {int(wx)},{int(wy)}"
            f" | THUMB:{_thumb_st} (F8) | F6:STUDIO"
        )
        if selected_nodes:
            if len(selected_nodes) == 1:
                status_txt += f" | SELECTED: {selected_nodes[0].name}"
                if edit_mode == "MAP" and map_tool == "OBJECTS":
                    status_txt += " | 높이·틸트·벽각도: 바로 위 회색 줄 | H:선택숨김"
            else:
                status_txt += f" | SELECTED x{len(selected_nodes)}"
                if edit_mode == "MAP" and map_tool == "OBJECTS":
                    status_txt += " | H:선택숨김"
        if edit_mode == "MAP" and map_tool == "OBJECTS":
            _vh_bits = []
            if editor_hide_large:
                _vh_bits.append("큰것칩")
            if editor_view_hidden_keys:
                _vh_bits.append(f"선택칩×{len(editor_view_hidden_keys)}")
            if _vh_bits:
                status_txt += " | VIEW:" + "+".join(_vh_bits)
        if edit_mode == "FLOW" and 0 <= flow_selected_entity_idx < len(flow_entity_entries):
            se = flow_entity_entries[flow_selected_entity_idx]
            status_txt += f" | FLOW: {se.get('label', se.get('name', ''))}"
        if edit_mode == "EVENT" and current_event_id and current_event_type:
            stp = all_events[current_event_type][current_event_id].get("steps", [])
            upi = _preview_upto_index(
                show_step_config, step_edit_index, step_insert_index, stp, selected_step_idx
            )
            if upi >= 0:
                status_txt += f" | EV preview thru step {upi}"
            if event_preview_sel:
                status_txt += f" | preview: {event_preview_sel}"
        
        screen.blit(
            font.render(status_txt, True, (0, 255, 0)),
            (134, SCREEN_H - EDITOR_STATUS_BAR_H + 8),
        )
        help_rect = pygame.Rect(10, SCREEN_H - EDITOR_STATUS_BAR_H + 4, 116, 26)
        pygame.draw.rect(screen, (52, 72, 98), help_rect, border_radius=5)
        screen.blit(help_font.render("F1 사용 도움말", True, (239, 245, 255)), (help_rect.x + 7, help_rect.y + 4))
        if save_feedback and pygame.time.get_ticks() - save_feedback_t < 3600:
            note = help_font.render(save_feedback, True, (255, 235, 143))
            screen.fill((28, 35, 50), pygame.Rect(10, SCREEN_H - 62, note.get_width() + 20, 25))
            screen.blit(note, (18, SCREEN_H - 58))

        # KEYDOWN이 들어오는지 확실히 보이게 하단에 표시(최근 2초)
        if debug_last_key:
            try:
                now_t = pygame.time.get_ticks()
                if now_t - int(debug_last_key_t or 0) <= 2000:
                    screen.blit(
                        font.render(f"[KEY] {debug_last_key}", True, (255, 200, 120)),
                        (SCREEN_W - 200, SCREEN_H - EDITOR_STATUS_BAR_H + 8),
                    )
            except Exception:
                pass

        # 내보내기 결과를 하단 상태바에 잠깐 표시
        if last_export_msg:
            try:
                now_t = pygame.time.get_ticks()
                if now_t - int(last_export_msg_t or 0) <= 2500:
                    screen.blit(
                        font.render(last_export_msg, True, (255, 220, 80)),
                        (15, SCREEN_H - 45),
                    )
            except Exception:
                pass

        if show_obj_merge_modal:
            overlay = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            overlay.fill((0, 0, 0, 170))
            screen.blit(overlay, (0, 0))
            mw, mh = 520, 282
            mr = pygame.Rect(SCREEN_W // 2 - mw // 2, SCREEN_H // 2 - mh // 2, mw, mh)
            pygame.draw.rect(screen, (28, 30, 36), mr, border_radius=8)
            pygame.draw.rect(screen, (165, 150, 90), mr, 2, border_radius=8)
            screen.blit(title_font.render("MERGE OBJECTS TO PNG", True, (255, 235, 170)), (mr.x + 24, mr.y + 18))
            rows = [
                ("이름", "name", "assets/images/object/{name}.png"),
                ("카테고리", "category", "오른쪽 오브젝트 리스트 분류"),
                ("type", "type", "보통 item"),
                ("layer", "layer", "새 object_defs layer"),
            ]
            for i, (label, key, hint) in enumerate(rows):
                y = mr.y + 62 + i * 36
                screen.blit(font.render(label, True, (220, 225, 235)), (mr.x + 36, y + 6))
                r = pygame.Rect(mr.x + 166, y, 300 if key != "layer" else 120, 28)
                pygame.draw.rect(screen, (14, 15, 19), r)
                c = (245, 220, 140) if obj_merge_active_field == key else (105, 110, 125)
                pygame.draw.rect(screen, c, r, 1)
                val = str(obj_merge_fields.get(key) or "")
                ed_txt.blit_field_value(
                    screen,
                    font,
                    val,
                    r,
                    active=(obj_merge_active_field == key),
                    session=text_edit,
                    color=(245, 245, 245),
                )
                if key != "layer":
                    screen.blit(font.render(hint, True, (115, 120, 135)), (r.right + 8, r.y + 6))
            rep_on = str(obj_merge_fields.get("replace") or "").lower() in ("1", "true", "yes", "on")
            cb = pygame.Rect(mr.x + 166, mr.y + 206, 22, 22)
            pygame.draw.rect(screen, (14, 15, 19), cb)
            pygame.draw.rect(screen, (170, 170, 170), cb, 1)
            if rep_on:
                pygame.draw.line(screen, (255, 235, 120), (cb.x + 4, cb.centery), (cb.x + 9, cb.bottom - 5), 2)
                pygame.draw.line(screen, (255, 235, 120), (cb.x + 9, cb.bottom - 5), (cb.right - 4, cb.y + 5), 2)
            screen.blit(font.render("선택 항목을 새 합성 오브젝트로 교체", True, (220, 225, 235)), (cb.right + 8, cb.y + 2))
            if obj_merge_msg:
                screen.blit(font.render(str(obj_merge_msg), True, (255, 120, 100)), (mr.x + 36, mr.bottom - 82))
            else:
                cnt = len([o for o in selected_nodes if o in objs])
                screen.blit(font.render(f"선택 오브젝트 {cnt}개를 투명 PNG로 합성합니다. 배경은 저장하지 않습니다.", True, (145, 155, 170)), (mr.x + 36, mr.bottom - 82))
            save_btn = pygame.Rect(mr.centerx - 112, mr.bottom - 50, 104, 34)
            cancel_btn = pygame.Rect(mr.centerx + 8, mr.bottom - 50, 104, 34)
            pygame.draw.rect(screen, (64, 88, 54), save_btn, border_radius=5)
            pygame.draw.rect(screen, (140, 200, 120), save_btn, 1, border_radius=5)
            screen.blit(font.render("저장", True, (235, 255, 225)), (save_btn.x + 34, save_btn.y + 8))
            pygame.draw.rect(screen, (70, 55, 55), cancel_btn, border_radius=5)
            pygame.draw.rect(screen, (190, 130, 130), cancel_btn, 1, border_radius=5)
            screen.blit(font.render("취소", True, (255, 230, 230)), (cancel_btn.x + 34, cancel_btn.y + 8))

        if show_add_resource_modal:
            overlay = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            overlay.fill((0, 0, 0, 170))
            screen.blit(overlay, (0, 0))
            kind = str(add_res_fields.get("kind") or "obj")
            is_npc = kind == "npc"
            ui = _editor_add_resource_layout(SCREEN_W, SCREEN_H, kind)
            mr = ui["mr"]
            pygame.draw.rect(screen, (28, 30, 36), mr, border_radius=8)
            pygame.draw.rect(screen, (120, 165, 130), mr, 2, border_radius=8)

            def _tab(rect, label, on):
                pygame.draw.rect(screen, (70, 110, 80) if on else (42, 44, 50), rect, border_radius=4)
                pygame.draw.rect(
                    screen,
                    (180, 230, 170) if on else (90, 95, 105),
                    rect,
                    1,
                    border_radius=4,
                )
                screen.blit(
                    font.render(label, True, (240, 255, 235) if on else (170, 175, 185)),
                    (rect.x + 18, rect.y + 5),
                )

            _tab(ui["kind_obj"], "오브젝트", not is_npc)
            _tab(ui["kind_npc"], "캐릭터", is_npc)

            def _field(rect, val, active=False, hint=""):
                pygame.draw.rect(screen, (14, 15, 19), rect)
                pygame.draw.rect(
                    screen,
                    (245, 220, 140) if active else (105, 110, 125),
                    rect,
                    1,
                )
                vis = str(val or "")
                ed_txt.blit_field_value(
                    screen,
                    font,
                    vis,
                    rect,
                    active=active,
                    session=text_edit if active else None,
                    color=(245, 245, 245),
                )

            def _label(text, rect):
                screen.blit(font.render(text, True, (220, 225, 235)), (mr.x + 24, rect.y + 5))

            def _checkbox(rect, on, caption):
                pygame.draw.rect(screen, (14, 15, 19), rect)
                pygame.draw.rect(screen, (170, 170, 170), rect, 1)
                if on:
                    pygame.draw.line(
                        screen, (255, 235, 120), (rect.x + 4, rect.centery), (rect.x + 9, rect.bottom - 5), 2
                    )
                    pygame.draw.line(
                        screen, (255, 235, 120), (rect.x + 9, rect.bottom - 5), (rect.right - 4, rect.y + 5), 2
                    )
                screen.blit(font.render(caption, True, (220, 225, 235)), (rect.right + 8, rect.y + 2))

            def _on(key):
                return str(add_res_fields.get(key) or "").lower() in ("1", "true", "yes", "on")

            _label("id", ui["id"])
            _field(ui["id"], add_res_fields.get("id"), add_res_active_field == "id")
            if is_npc:
                _label("표시 이름", ui["title"])
                _field(ui["title"], add_res_fields.get("title"), add_res_active_field == "title")
                _label("타입", ui["category"])
                _field(ui["category"], add_res_fields.get("char_type") or "kid")
                _label("행동", ui["behavior"])
                _field(ui["behavior"], add_res_fields.get("behavior") or "idle")
            else:
                _label("분류", ui["category"])
                _field(ui["category"], add_res_fields.get("category") or "건축물류")
            _label("스프라이트", ui["src"])
            src_vis = str(add_res_fields.get("src") or "")
            if src_vis:
                src_vis, _c = _editor_truncate_text_to_width(font, src_vis, ui["src"].w - 10)
            pygame.draw.rect(screen, (14, 15, 19), ui["src"])
            pygame.draw.rect(screen, (105, 110, 125), ui["src"], 1)
            screen.blit(
                font.render(src_vis or "파일 또는 폴더…", True, (245, 245, 245) if src_vis else (130, 135, 145)),
                (ui["src"].x + 6, ui["src"].y + 5),
            )
            pygame.draw.rect(screen, (55, 75, 100), ui["file_btn"], border_radius=4)
            pygame.draw.rect(screen, (130, 160, 200), ui["file_btn"], 1, border_radius=4)
            screen.blit(font.render("파일", True, (220, 230, 255)), (ui["file_btn"].x + 16, ui["file_btn"].y + 5))
            pygame.draw.rect(screen, (55, 75, 100), ui["folder_btn"], border_radius=4)
            pygame.draw.rect(screen, (130, 160, 200), ui["folder_btn"], 1, border_radius=4)
            screen.blit(font.render("폴더", True, (220, 230, 255)), (ui["folder_btn"].x + 14, ui["folder_btn"].y + 5))
            if not is_npc:
                _checkbox(ui["collision"], _on("collision"), "충돌")
                _checkbox(ui["holdable"], _on("holdable"), "들 수 있음")
            _checkbox(ui["replace"], _on("replace"), "같은 id 덮어쓰기")
            hint_y = mr.bottom - 82
            if add_res_msg:
                screen.blit(font.render(str(add_res_msg), True, (255, 120, 100)), (mr.x + 24, hint_y))
            else:
                hint = (
                    "폴더: idle_left / walk_down 구조. PNG 하나면 서 있는 모습만."
                    if is_npc
                    else "PNG 한 장 또는 프레임 폴더. 상호작용·FX는 등록 후 오른쪽 Def."
                )
                screen.blit(font.render(hint, True, (145, 155, 170)), (mr.x + 24, hint_y))
            pygame.draw.rect(screen, (64, 88, 54), ui["save"], border_radius=5)
            pygame.draw.rect(screen, (140, 200, 120), ui["save"], 1, border_radius=5)
            screen.blit(font.render("등록", True, (235, 255, 225)), (ui["save"].x + 34, ui["save"].y + 8))
            pygame.draw.rect(screen, (70, 55, 55), ui["cancel"], border_radius=5)
            pygame.draw.rect(screen, (190, 130, 130), ui["cancel"], 1, border_radius=5)
            screen.blit(font.render("취소", True, (255, 230, 230)), (ui["cancel"].x + 34, ui["cancel"].y + 8))


















        # --- [UI] 이벤트 설정 팝업창 ---
        if show_event_config:
            overlay = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            overlay.fill((0, 0, 0, 180))
            screen.blit(overlay, (0, 0))

            rows_ev_d = _event_modal_rows(input_fields.get("cat", "LOCAL"))
            panel_rect, content_h_ev_d, _ = _editor_std_modal_rect(SCREEN_W, SCREEN_H, len(rows_ev_d))
            _editor_paint_modal_overlay(
                screen,
                title_font,
                font,
                "EVENT SETTINGS",
                panel_rect,
                rows_ev_d,
                event_modal_scroll,
                input_fields,
                active_field,
                edit_session=text_edit,
            )
            save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
            canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
            pygame.draw.rect(screen, (0, 100, 0), save_btn)
            pygame.draw.rect(screen, (100, 0, 0), canc_btn)
            screen.blit(font.render("SAVE", True, (255, 255, 255)), (save_btn.x + 25, save_btn.y + 7))
            screen.blit(font.render("CANCEL", True, (255, 255, 255)), (canc_btn.x + 15, canc_btn.y + 7))

            dd_item_ev = 22
            event_modal_dd_ui = None
            if event_modal_dd_open and event_modal_dd_rect and event_modal_dd_options:
                cv = str(input_fields.get(event_modal_dd_key or "", "") or "")
                try:
                    ci = event_modal_dd_options.index(cv)
                except ValueError:
                    ci = -1
                event_modal_dd_ui = _draw_dropdown_with_scrollbar(
                    screen,
                    font,
                    event_modal_dd_rect,
                    event_modal_dd_options,
                    ci,
                    event_modal_dd_scroll,
                    dd_item_ev,
                    colors={},
                )

        if char_def_modal.show:
            char_def_modal.draw(screen, title_font, font, _editor_char_modal_ctx())
        if char_inst_modal.show:
            char_inst_modal.draw(screen, title_font, font, _editor_char_modal_ctx())
        if obj_def_modal.show:
            obj_def_modal.draw(screen, title_font, font, _editor_char_modal_ctx())
        if obj_inst_modal.show:
            obj_inst_modal.draw(screen, title_font, font, _editor_char_modal_ctx())
        if presence_zone_modal.show:
            presence_zone_modal.draw(screen, title_font, font, _editor_char_modal_ctx())
        if map_field_defaults_modal.show:
            map_field_defaults_modal.draw(screen, title_font, font, _editor_char_modal_ctx())

        if baseball_ed.get("show_settings"):
            ov = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            ov.fill((0, 0, 0, 160))
            screen.blit(ov, (0, 0))
            baseball_bb_ui["settings"] = bb_ed.draw_settings_modal(
                screen, font, baseball_ed, SCREEN_W, SCREEN_H
            )
        if baseball_ed.get("show_zone_modal"):
            ov = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            ov.fill((0, 0, 0, 160))
            screen.blit(ov, (0, 0))
            baseball_bb_ui["zone"] = bb_ed.draw_zone_modal(
                screen, font, baseball_ed, SCREEN_W, SCREEN_H
            )

        if racing_ed.get("show_settings"):
            ov = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            ov.fill((0, 0, 0, 160))
            screen.blit(ov, (0, 0))
            racing_rc_ui["settings"] = rc_ed.draw_settings_modal(
                screen, font, racing_ed, SCREEN_W, SCREEN_H
            )

        if font_ed_state.get("show"):
            font_ui["settings"] = font_ed.draw_settings_modal(
                screen, font, font_ed_state, SCREEN_W, SCREEN_H
            )
        if dlg_ed_state.get("show"):
            dlg_ui["layout"] = dlg_ed.draw_modal(
                screen, font, title_font, dlg_ed_state, SCREEN_W, SCREEN_H
            )

        # --- [UI] 이벤트 박스(event_zones) 설정 팝업창 ---
        if show_zone_config:
            overlay = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            overlay.fill((0, 0, 0, 180))
            screen.blit(overlay, (0, 0))

            rows_zn_d = _zone_modal_rows()
            panel_rect, content_h_zn_d, _ = _editor_std_modal_rect(SCREEN_W, SCREEN_H, len(rows_zn_d))
            _editor_paint_modal_overlay(
                screen,
                title_font,
                font,
                "EVENT BOX SETTINGS",
                panel_rect,
                rows_zn_d,
                zone_modal_scroll,
                zone_fields,
                active_zone_field,
                edit_session=text_edit,
            )
            save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
            canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
            pygame.draw.rect(screen, (0, 100, 0), save_btn)
            pygame.draw.rect(screen, (100, 0, 0), canc_btn)
            screen.blit(font.render("SAVE", True, (255, 255, 255)), (save_btn.x + 25, save_btn.y + 7))
            screen.blit(font.render("CANCEL", True, (255, 255, 255)), (canc_btn.x + 15, canc_btn.y + 7))

            dd_item_zn = 22
            zone_modal_dd_ui = None
            if zone_modal_dd_open and zone_modal_dd_rect and zone_modal_dd_options:
                cv = str(zone_fields.get(zone_modal_dd_key or "", "") or "")
                try:
                    ci = zone_modal_dd_options.index(cv)
                except ValueError:
                    ci = -1
                zone_modal_dd_ui = _draw_dropdown_with_scrollbar(
                    screen,
                    font,
                    zone_modal_dd_rect,
                    zone_modal_dd_options,
                    ci,
                    zone_modal_dd_scroll,
                    dd_item_zn,
                    colors={},
                )

        # --- [UI] 배경 박스(bg_zones) 설정 팝업창 ---
        if show_bgzone_config:
            overlay = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            overlay.fill((0, 0, 0, 180))
            screen.blit(overlay, (0, 0))

            rows_bg_d = _bgzone_modal_rows()
            panel_rect, content_h_bg_d, _ = _editor_std_modal_rect(SCREEN_W, SCREEN_H, len(rows_bg_d))
            _editor_paint_modal_overlay(
                screen,
                title_font,
                font,
                "BG BOX SETTINGS",
                panel_rect,
                rows_bg_d,
                bgzone_modal_scroll,
                bgzone_fields,
                active_bgzone_field,
                area_theme="bgzone",
                edit_session=text_edit,
            )
            save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
            canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
            pygame.draw.rect(screen, (0, 100, 0), save_btn)
            pygame.draw.rect(screen, (100, 0, 0), canc_btn)
            screen.blit(font.render("SAVE", True, (255, 255, 255)), (save_btn.x + 25, save_btn.y + 7))
            screen.blit(font.render("CANCEL", True, (255, 255, 255)), (canc_btn.x + 15, canc_btn.y + 7))

            dd_item_bg = 22
            bgzone_modal_dd_ui = None
            if bgzone_modal_dd_open and bgzone_modal_dd_rect and bgzone_modal_dd_options:
                cv = str(bgzone_fields.get(bgzone_modal_dd_key or "", "") or "")
                try:
                    ci = bgzone_modal_dd_options.index(cv)
                except ValueError:
                    ci = -1
                bgzone_modal_dd_ui = _draw_dropdown_with_scrollbar(
                    screen,
                    font,
                    bgzone_modal_dd_rect,
                    bgzone_modal_dd_options,
                    ci,
                    bgzone_modal_dd_scroll,
                    dd_item_bg,
                    colors={},
                )

        # 영역 지정 안내 텍스트(마우스 따라다님)
        if is_selecting_zone_rect:
            msg = f"영역 지정 (드래그) · {GRID_SIZE}px 격자 스냅 · Shift=미세"
            screen.blit(font.render(msg, True, (0, 255, 0)), (mx + 15, my + 15))
        if is_selecting_bgzone_rect:
            msg = f"BG 영역 지정 (드래그) · {GRID_SIZE}px 격자 스냅 · Shift=미세"
            screen.blit(font.render(msg, True, (80, 160, 255)), (mx + 15, my + 15))
        if is_selecting_presence_rect:
            msg = f"PRESENCE 영역 지정 (드래그) · {GRID_SIZE}px 격자 스냅 · Shift=미세"
            screen.blit(font.render(msg, True, (255, 120, 180)), (mx + 15, my + 15))
        if is_picking_zone_target:
            screen.blit(
                font.render("맵에서 Target 픽 (오브젝트/NPC 클릭) · ESC 취소", True, (255, 220, 160)),
                (mx + 15, my + 18),
            )
        if is_picking_step_waypoints:
            _prx, _pry = editor_snap_pick_world_xy(wx, wy, GRID_SIZE, is_shift_pressed)
            _mode = "Shift 미세" if is_shift_pressed else f"{GRID_SIZE}px 격자"
            screen.blit(
                font.render(f"웨이포인트 추가 → ({_prx},{_pry})  [{_mode}] · ESC 복귀", True, (180, 210, 255)),
                (mx + 15, my + 18),
            )
        elif is_picking_step_pos:
            _prx, _pry = editor_snap_pick_world_xy(wx, wy, GRID_SIZE, is_shift_pressed)
            _mode = "Shift 미세" if is_shift_pressed else f"{GRID_SIZE}px 격자"
            screen.blit(
                font.render(f"좌표 픽 → ({_prx},{_pry})  [{_mode}] · ESC 취소", True, (200, 255, 200)),
                (mx + 15, my + 18),
            )

        # --- [UI] 스텝 설정 팝업창 ---
        if show_step_config:
            overlay = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            overlay.fill((0, 0, 0, 180))
            screen.blit(overlay, (0, 0))

            panel_rect = _step_settings_panel_rect(SCREEN_W, SCREEN_H, step_fields)
            pygame.draw.rect(screen, (40, 40, 40), panel_rect)
            pygame.draw.rect(screen, (200, 200, 200), panel_rect, 2)

            y_off = panel_rect.y + 20
            screen.blit(title_font.render("스텝 설정 (STEP SETTINGS)", True, (255, 255, 255)), (panel_rect.x + 20, y_off))
            screen.blit(
                font.render(
                    "※ 스텝 = 이벤트 한 단계. 종류 선택 → 아래 필드 입력 → SAVE",
                    True,
                    (120, 155, 130),
                ),
                (panel_rect.x + 20, y_off + 28),
            )
            hy = y_off + 50
            for hint_line in STEP_EXECUTION_HINT_LINES:
                _editor_paint_wrapped_label(
                    screen,
                    font,
                    hint_line,
                    panel_rect.x + 20,
                    hy,
                    panel_rect.width - 40,
                    (100, 140, 110),
                    max_lines=2,
                )
                hy += 18

            # Type
            y_off = _step_config_type_row_y(panel_rect)
            t_color = (255, 255, 0) if active_step_field == "type" else (200, 200, 200)
            screen.blit(font.render("스텝 종류 (type)", True, t_color), (panel_rect.x + 20, y_off))
            type_rect = _step_config_type_rect(panel_rect)
            pygame.draw.rect(screen, (20, 20, 20), type_rect)
            pygame.draw.rect(screen, t_color, type_rect, 1)
            cur_type_label = _ko_step_type(step_fields.get("type", "MOVE"))
            screen.blit(font.render(cur_type_label, True, (255, 255, 255)), (type_rect.x + 5, type_rect.y + 5))
            type_sort_rect = _step_config_type_sort_rect(panel_rect)
            pygame.draw.rect(screen, (28, 36, 48), type_sort_rect)
            pygame.draw.rect(screen, (140, 170, 200), type_sort_rect, 1)
            sort_lab = "가나다" if step_type_sort == "alpha" else "분류순"
            screen.blit(
                font.render(sort_lab, True, (220, 230, 245)),
                (type_sort_rect.x + 6, type_sort_rect.y + 5),
            )

            draw_t_cur = (step_fields.get("type") or "MOVE").upper()
            step_body_sb_ui = None
            rows_draw = _step_field_rows(step_fields.get("type", "MOVE"), step_fields)
            if draw_t_cur == "SCREEN_FX":
                _draw_screen_fx_tabs(screen, font, panel_rect, _screen_fx_tab_kind(step_fields))
            body_top_px = _step_config_body_top(panel_rect, step_fields)
            scroll_draw = step_body_scroll
            body_clip_rect, sb_draw_rect, max_body_scroll, ch_draw = _step_overlay_body_geometry(
                panel_rect, rows_draw, body_top=body_top_px
            )
            step_body_scroll = min(step_body_scroll, max_body_scroll)
            prev_clip_fields = screen.get_clip()
            screen.set_clip(body_clip_rect)

            cy = 0
            d_titem_h = 22
            steps_draw_ref = []
            before_ix_draw = 0
            if current_event_id and current_event_type:
                steps_draw_ref = all_events[current_event_type][current_event_id].get("steps", [])
                if step_edit_index is not None:
                    before_ix_draw = int(step_edit_index)
                elif step_insert_index is not None:
                    before_ix_draw = int(step_insert_index)
                else:
                    before_ix_draw = len(steps_draw_ref)
            for label, key in rows_draw:
                y_ptr = body_top_px + cy - scroll_draw
                if key.startswith("_hint"):
                    show_hint = (
                        body_clip_rect is not None
                        and y_ptr + STEP_BODY_ROW_H > body_clip_rect.top
                        and y_ptr < body_clip_rect.bottom
                    )
                    if show_hint:
                        _editor_paint_wrapped_label(
                            screen,
                            font,
                            label,
                            panel_rect.x + 20,
                            y_ptr + 6,
                            panel_rect.width - 40,
                            (130, 180, 130),
                            max_lines=3,
                        )
                    cy += STEP_BODY_ROW_H
                    continue
                if body_clip_rect is not None:
                    if y_ptr + STEP_BODY_ROW_H <= body_clip_rect.top or y_ptr >= body_clip_rect.bottom:
                        cy += STEP_BODY_ROW_H
                        continue
                color = (255, 255, 0) if active_step_field == key else (200, 200, 200)
                _editor_paint_wrapped_label(
                    screen,
                    font,
                    label,
                    panel_rect.x + 20,
                    y_ptr + 4,
                    STEP_MODAL_LABEL_W,
                    color,
                    max_lines=2,
                )
                dd_opts_d = _step_dropdown_field_options(
                    draw_t_cur,
                    key,
                    map_list=map_list,
                    steps_ref=steps_draw_ref,
                    before_ix=before_ix_draw,
                    player=player,
                    objs=objs,
                    npcs=npcs,
                    all_events=all_events,
                    flow=flow,
                )
                if dd_opts_d is not None:
                    r = pygame.Rect(panel_rect.x + 180, y_ptr - 5, 220, 30)
                    list_btn = pygame.Rect(panel_rect.x + 180 + 225, y_ptr - 5, 52, 30)
                    pygame.draw.rect(screen, (20, 20, 20), r)
                    pygame.draw.rect(screen, color, r, 1)
                    ed_txt.blit_field_value(
                        screen,
                        font,
                        step_fields.get(key, ""),
                        r,
                        active=(active_step_field == key),
                        session=text_edit,
                    )
                    pygame.draw.rect(screen, (50, 70, 90), list_btn)
                    pygame.draw.rect(screen, (120, 160, 200), list_btn, 1)
                    screen.blit(font.render("List", True, (230, 240, 255)), (list_btn.x + 8, list_btn.y + 7))
                elif key == "music" and draw_t_cur in ("SCREEN", "MUSIC_PLAY"):
                    r = pygame.Rect(panel_rect.x + 180, y_ptr - 5, 220, 30)
                    list_btn = pygame.Rect(panel_rect.x + 180 + 225, y_ptr - 5, 52, 30)
                    pygame.draw.rect(screen, (20, 20, 20), r)
                    pygame.draw.rect(screen, color, r, 1)
                    ed_txt.blit_field_value(
                        screen,
                        font,
                        step_fields.get(key, ""),
                        r,
                        active=(active_step_field == key),
                        session=text_edit,
                    )
                    pygame.draw.rect(screen, (50, 70, 90), list_btn)
                    pygame.draw.rect(screen, (120, 160, 200), list_btn, 1)
                    screen.blit(font.render("List", True, (230, 240, 255)), (list_btn.x + 8, list_btn.y + 7))
                elif key == "anim" and draw_t_cur == "ACTION_ANIM":
                    r = pygame.Rect(panel_rect.x + 180, y_ptr - 5, 220, 30)
                    list_btn = pygame.Rect(panel_rect.x + 180 + 225, y_ptr - 5, 52, 30)
                    pygame.draw.rect(screen, (20, 20, 20), r)
                    pygame.draw.rect(screen, color, r, 1)
                    ed_txt.blit_field_value(
                        screen,
                        font,
                        step_fields.get(key, ""),
                        r,
                        active=(active_step_field == key),
                        session=text_edit,
                    )
                    pygame.draw.rect(screen, (50, 70, 90), list_btn)
                    pygame.draw.rect(screen, (120, 160, 200), list_btn, 1)
                    screen.blit(font.render("List", True, (230, 240, 255)), (list_btn.x + 8, list_btn.y + 7))
                elif _step_row_color_palette(draw_t_cur, key):
                    r = pygame.Rect(panel_rect.x + 180, y_ptr - 5, 168, 30)
                    pal_btn = pygame.Rect(panel_rect.x + 180 + 172, y_ptr - 5, 58, 30)
                    if active_step_field == key:
                        pygame.draw.rect(screen, (20, 20, 20), r)
                        pygame.draw.rect(screen, color, r, 1)
                        ed_txt.blit_field_value(
                            screen,
                            font,
                            step_fields.get(key, ""),
                            r,
                            active=True,
                            session=text_edit,
                        )
                        pygame.draw.rect(screen, (70, 70, 90), pal_btn)
                        pygame.draw.rect(screen, (160, 160, 200), pal_btn, 1)
                        screen.blit(font.render("색", True, (240, 240, 255)), (pal_btn.x + 16, pal_btn.y + 7))
                    else:
                        _editor_paint_color_field_row(
                            screen, font, r, pal_btn, step_fields.get(key, ""), color
                        )
                elif _step_row_entity_pick(draw_t_cur, key):
                    r = pygame.Rect(panel_rect.x + 180, y_ptr - 5, 220, 30)
                    list_btn = pygame.Rect(panel_rect.x + 180 + 225, y_ptr - 5, 52, 30)
                    pick_btn = pygame.Rect(panel_rect.x + 180 + 225 + 56, y_ptr - 5, 52, 30)
                    pygame.draw.rect(screen, (20, 20, 20), r)
                    pygame.draw.rect(screen, color, r, 1)
                    ed_txt.blit_field_value(
                        screen,
                        font,
                        step_fields.get(key, ""),
                        r,
                        active=(active_step_field == key),
                        session=text_edit,
                    )
                    pygame.draw.rect(screen, (50, 70, 90), list_btn)
                    pygame.draw.rect(screen, (120, 160, 200), list_btn, 1)
                    screen.blit(font.render("List", True, (230, 240, 255)), (list_btn.x + 8, list_btn.y + 7))
                    pygame.draw.rect(screen, (70, 70, 55), pick_btn)
                    pygame.draw.rect(screen, (200, 200, 140), pick_btn, 1)
                    screen.blit(font.render("Pick", True, (250, 250, 230)), (pick_btn.x + 8, pick_btn.y + 7))
                else:
                    r = pygame.Rect(panel_rect.x + 180, y_ptr - 5, 280, 30)
                    pygame.draw.rect(screen, (20, 20, 20), r)
                    pygame.draw.rect(screen, color, r, 1)
                    ed_txt.blit_field_value(
                        screen,
                        font,
                        step_fields.get(key, ""),
                        r,
                        active=(active_step_field == key),
                        session=text_edit,
                    )
                for px_key, py_key in _step_coord_xy_pairs(draw_t_cur):
                    if key in (px_key, py_key):
                        pick_btn = pygame.Rect(r.right - 86, r.y + 4, 78, 22)
                        pygame.draw.rect(screen, (60, 80, 60), pick_btn)
                        pygame.draw.rect(screen, (140, 170, 140), pick_btn, 1)
                        screen.blit(font.render("Pick", True, (255, 255, 255)), (pick_btn.x + 18, pick_btn.y + 3))
                        break
                if draw_t_cur == "MOVE" and key == "waypoints":
                    pick_wp = pygame.Rect(r.right - 86, r.y + 4, 78, 22)
                    pygame.draw.rect(screen, (55, 65, 95), pick_wp)
                    pygame.draw.rect(screen, (150, 170, 220), pick_wp, 1)
                    screen.blit(font.render("WP+", True, (235, 240, 255)), (pick_wp.x + 12, pick_wp.y + 3))
                cy += STEP_BODY_ROW_H

            if body_clip_rect is not None and prev_clip_fields is not None:
                screen.set_clip(prev_clip_fields)
                uix = _step_overlay_scrollbar_layout(sb_draw_rect, body_clip_rect.height, ch_draw, step_body_scroll)
                step_body_sb_ui = uix
                tr = uix.get("track")
                thm = uix.get("thumb")
                if tr is not None:
                    pygame.draw.rect(screen, (18, 18, 24), tr)
                if thm is not None:
                    pygame.draw.rect(screen, (110, 120, 150), thm, border_radius=3)
                    pygame.draw.rect(screen, (140, 150, 180), thm, 1, border_radius=3)

            if step_target_dropdown_open and step_target_options:
                yy_sync = body_top_px
                fk = step_target_field_key or "target"
                sy = 0
                for _lb, ky in rows_draw:
                    yy_sync = body_top_px + sy - scroll_draw
                    if ky.startswith("_hint"):
                        sy += STEP_BODY_ROW_H
                        continue
                    if ky == fk:
                        n_opt = len(step_target_options)
                        dd_h = min(220, max(d_titem_h, n_opt * d_titem_h))
                        step_target_dropdown_rect = pygame.Rect(
                            panel_rect.x + 180,
                            yy_sync + 28,
                            280,
                            dd_h,
                        )
                        break
                    sy += STEP_BODY_ROW_H

            # Type 드롭다운 표시 (다른 입력란들 위에 덮이도록 맨 마지막에 그림)
            if step_type_dropdown_open:
                dropdown_item_h = 22
                max_h = 260
                _st_view = _editor_step_types_view(step_type_cycle, step_type_sort)
                dd_h = min(max_h, dropdown_item_h * len(_st_view))
                dropdown_rect = pygame.Rect(type_rect.x, type_rect.bottom, type_rect.width, dd_h)
                cur_t = step_fields.get("type", "MOVE")
                try:
                    cur_i = _st_view.index(cur_t)
                except ValueError:
                    cur_i = -1
                step_type_dd_ui = _draw_dropdown_with_scrollbar(
                    screen,
                    font,
                    dropdown_rect,
                    [_ko_step_type(t) for t in _st_view],
                    cur_i,
                    step_type_scroll,
                    dropdown_item_h,
                    colors={},
                )

            if step_target_dropdown_open and step_target_dropdown_rect and step_target_options:
                dr = step_target_dropdown_rect
                step_target_dd_ui = _draw_dropdown_with_scrollbar(
                    screen,
                    font,
                    dr,
                    step_target_options,
                    -1,
                    step_target_scroll,
                    d_titem_h,
                    colors={},
                )

            if editor_color_picker is not None:
                _editor_draw_color_picker(screen, font, editor_color_picker)

            save_btn = pygame.Rect(panel_rect.centerx - 110, panel_rect.bottom - 50, 100, 35)
            canc_btn = pygame.Rect(panel_rect.centerx + 10, panel_rect.bottom - 50, 100, 35)
            delete_btn = pygame.Rect(panel_rect.x + 20, panel_rect.bottom - 50, 100, 35)
            pygame.draw.rect(screen, (0, 100, 0), save_btn)
            pygame.draw.rect(screen, (100, 0, 0), canc_btn)
            if step_edit_index is not None:
                pygame.draw.rect(screen, (120, 60, 60), delete_btn)
                pygame.draw.rect(screen, (200, 140, 140), delete_btn, 1)
                screen.blit(font.render("DELETE", True, (255, 255, 255)), (delete_btn.x + 18, delete_btn.y + 7))
            screen.blit(font.render("SAVE", True, (255, 255, 255)), (save_btn.x + 25, save_btn.y + 7))
            screen.blit(font.render("CANCEL", True, (255, 255, 255)), (canc_btn.x + 15, canc_btn.y + 7))
            _editor_paint_modal_scroll_hint(screen, font, panel_rect)

            # 삭제 확인 모달
            if show_step_delete_confirm:
                confirm_rect = pygame.Rect(panel_rect.centerx - 160, panel_rect.centery - 70, 320, 140)
                pygame.draw.rect(screen, (30, 30, 30), confirm_rect)
                pygame.draw.rect(screen, (220, 220, 220), confirm_rect, 2)
                screen.blit(title_font.render("DELETE STEP?", True, (255, 255, 255)), (confirm_rect.x + 20, confirm_rect.y + 18))
                screen.blit(font.render("정말 삭제할까요? (되돌릴 수 없음)", True, (200, 200, 200)), (confirm_rect.x + 20, confirm_rect.y + 55))
                yes_btn = pygame.Rect(confirm_rect.x + 30, confirm_rect.bottom - 45, 110, 32)
                no_btn = pygame.Rect(confirm_rect.right - 140, confirm_rect.bottom - 45, 110, 32)
                pygame.draw.rect(screen, (100, 0, 0), yes_btn)
                pygame.draw.rect(screen, (60, 60, 60), no_btn)
                pygame.draw.rect(screen, (200, 200, 200), no_btn, 1)
                screen.blit(font.render("DELETE", True, (255, 255, 255)), (yes_btn.x + 24, yes_btn.y + 6))
                screen.blit(font.render("CANCEL", True, (255, 255, 255)), (no_btn.x + 22, no_btn.y + 6))












        if show_multi_delete_confirm:
            ov = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            ov.fill((0, 0, 0, 185))
            screen.blit(ov, (0, 0))
            cw, ch = 440, 168
            confirm_rect = pygame.Rect(SCREEN_W // 2 - cw // 2, SCREEN_H // 2 - ch // 2, cw, ch)
            pygame.draw.rect(screen, (42, 42, 52), confirm_rect)
            pygame.draw.rect(screen, (230, 200, 120), confirm_rect, 2)
            screen.blit(
                title_font.render("선택 오브젝트 삭제?", True, (255, 255, 240)),
                (confirm_rect.x + 22, confirm_rect.y + 18),
            )
            screen.blit(
                font.render(
                    f"{len(selected_nodes)}개를 삭제합니다. 되돌릴 수 없습니다.",
                    True,
                    (210, 210, 215),
                ),
                (confirm_rect.x + 22, confirm_rect.y + 52),
            )
            yes_btn = pygame.Rect(confirm_rect.x + 28, confirm_rect.bottom - 48, 160, 36)
            no_btn = pygame.Rect(confirm_rect.right - 188, confirm_rect.bottom - 48, 160, 36)
            pygame.draw.rect(screen, (120, 40, 40), yes_btn)
            pygame.draw.rect(screen, (55, 55, 65), no_btn)
            pygame.draw.rect(screen, (200, 200, 210), no_btn, 1)
            screen.blit(font.render("삭제", True, (255, 255, 255)), (yes_btn.x + 58, yes_btn.y + 10))
            screen.blit(font.render("취소", True, (255, 255, 255)), (no_btn.x + 58, no_btn.y + 10))

        if show_catalog_delete_confirm:
            ov = pygame.Surface((SCREEN_W, SCREEN_H), pygame.SRCALPHA)
            ov.fill((0, 0, 0, 185))
            screen.blit(ov, (0, 0))
            cw, ch = 460, 188
            confirm_rect = pygame.Rect(SCREEN_W // 2 - cw // 2, SCREEN_H // 2 - ch // 2, cw, ch)
            pygame.draw.rect(screen, (42, 42, 52), confirm_rect)
            pygame.draw.rect(screen, (230, 160, 120), confirm_rect, 2)
            tgt = catalog_delete_target or {}
            nm = str(tgt.get("name") or "")
            kind = str(tgt.get("kind") or "obj")
            kind_label = "캐릭터" if kind == "npc" else "오브젝트"
            nodes = npcs if kind == "npc" else objs
            placed = sum(1 for n in nodes if getattr(n, "name", None) == nm)
            screen.blit(
                title_font.render("목록에서 빼기", True, (255, 255, 240)),
                (confirm_rect.x + 22, confirm_rect.y + 16),
            )
            screen.blit(
                font.render(f"{kind_label}  {nm}", True, (230, 210, 170)),
                (confirm_rect.x + 22, confirm_rect.y + 50),
            )
            extra = f"이 맵에 {placed}개 놓여 있습니다. " if placed else ""
            screen.blit(
                font.render(
                    f"{extra}defs에서만 뺍니다. 이미지 파일은 남습니다.",
                    True,
                    (210, 210, 215),
                ),
                (confirm_rect.x + 22, confirm_rect.y + 78),
            )
            yes_btn = pygame.Rect(confirm_rect.x + 28, confirm_rect.bottom - 48, 160, 36)
            no_btn = pygame.Rect(confirm_rect.right - 188, confirm_rect.bottom - 48, 160, 36)
            pygame.draw.rect(screen, (120, 40, 40), yes_btn)
            pygame.draw.rect(screen, (55, 55, 65), no_btn)
            pygame.draw.rect(screen, (200, 200, 210), no_btn, 1)
            screen.blit(font.render("빼기", True, (255, 255, 255)), (yes_btn.x + 58, yes_btn.y + 10))
            screen.blit(font.render("취소", True, (255, 255, 255)), (no_btn.x + 58, no_btn.y + 10))

        if sidebar_list_tooltip:
            _tmx, _tmy, _ttxt = sidebar_list_tooltip
            _editor_draw_hover_tooltip(screen, font, SCREEN_W, SCREEN_H, _tmx, _tmy, _ttxt)
        elif (
            show_event_config
            or show_zone_config
            or show_bgzone_config
            or show_step_config
            or any_char_modal_open()
        ):
            _editor_draw_modal_hover_tips(screen, font, SCREEN_W, SCREEN_H, mx, my)

        if save_conflicts:
            pygame.draw.rect(screen, (98, 40, 33), (10, 80, min(720, SCREEN_W - 20), 55), border_radius=6)
            screen.blit(help_font.render(f"다른 창에서 변경됨: {save_conflicts} · 덮어쓰지 않았습니다.", True, (255, 231, 216)), (18, 86))
            screen.blit(help_font.render("수정은 이 창에 남아 있습니다. 최신 파일을 확인하기 전에는 창을 닫지 마세요.", True, (255, 231, 216)), (18, 109))
        if show_workflow_help:
            draw_map_help(screen, help_font, help_title, edit_mode)
        pygame.display.flip()
        pygame.time.Clock().tick(60)

    if inbox:
        inbox.close()
    pygame.quit()

if __name__ == "__main__":
    editor_main()
