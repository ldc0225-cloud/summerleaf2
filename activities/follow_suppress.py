"""
activities.follow_suppress — 미니게임·활동 중 동행 NPC 숨김 + follow 연산 중지.

behavior_spec follow + ev_mgr._followers(FOLLOW_START) 모두 대상.
징검다리처럼 fade/reposition 이 필요하면 follow_suppress_fade_sec 등으로 설정.
"""

from __future__ import annotations

import math
from typing import Any, Callable, Dict, List, Optional, Tuple

from char_behavior import normalize_behavior_mode, set_npc_behavior
from data import CONFIG
from field_runtime import fade_alpha_delta


class FollowSuppressor:
    """동행 NPC 를 일시 숨기고 follow 틱·ev_mgr 추종을 멈춘다."""

    def __init__(self):
        self._active = False
        self._player_ref = None
        self._ev_mgr = None
        self._mask = None
        self._map_id = ""
        self._follow_npcs: List[Any] = []
        self._follow_saved_specs: Dict[int, dict] = {}
        self._follow_ev_entries: List[dict] = []
        self._follow_fade = ""  # "" | "out" | "in"
        self._follow_fade_sec = 0.0
        self._on_fadein_complete: Optional[Callable[[], None]] = None

    @property
    def is_active(self) -> bool:
        return bool(self._active) or self._follow_fade in ("out", "in")

    def pauses_followers(self) -> bool:
        return self.is_active

    def begin(
        self,
        *,
        npcs,
        ev_mgr,
        player=None,
        fade_sec: float = 0.0,
        mask=None,
        map_id: str = "",
    ) -> None:
        self._player_ref = player
        self._ev_mgr = ev_mgr
        self._mask = mask
        self._map_id = str(map_id or "").strip()
        self._follow_fade_sec = max(0.0, float(fade_sec or 0.0))
        self._on_fadein_complete = None
        self._follow_npcs = self._collect_follow_npcs(npcs)
        for npc in self._follow_npcs:
            self._prepare_follow_npc_for_fade(npc)
        if not self._follow_npcs:
            self._active = False
            return
        self._pause_ev_mgr_followers(self._follow_npcs)
        self._active = True
        if self._follow_fade_sec <= 1e-6:
            self._apply_follow_hidden()
            self._follow_fade = ""
        else:
            self._follow_fade = "out"
        print(f"[follow_suppress] begin n={len(self._follow_npcs)} fade={self._follow_fade_sec}")

    def begin_fadein_restore(
        self,
        *,
        player=None,
        mask=None,
        map_id: str = "",
        on_complete: Optional[Callable[[], None]] = None,
    ) -> None:
        if player is not None:
            self._player_ref = player
        if mask is not None:
            self._mask = mask
        if map_id:
            self._map_id = str(map_id).strip()
        self._on_fadein_complete = on_complete
        if not self._follow_npcs:
            self._active = False
            if callable(self._on_fadein_complete):
                try:
                    self._on_fadein_complete()
                except Exception:
                    pass
            self._on_fadein_complete = None
            return
        if self._follow_fade == "out":
            self._apply_follow_hidden()
            self._follow_fade = ""
        self._place_follow_near_player()
        for npc in self._follow_npcs:
            try:
                npc.is_visible = True
                npc.alpha = 0
            except Exception:
                pass
            sm = getattr(npc, "stop_moving", None)
            if callable(sm):
                try:
                    sm()
                except Exception:
                    pass
        if self._follow_fade_sec <= 1e-6:
            self._apply_follow_visible_full()
            self._restore_follow_behavior()
            self._active = False
            self._follow_fade = ""
            cb = self._on_fadein_complete
            self._on_fadein_complete = None
            if callable(cb):
                try:
                    cb()
                except Exception:
                    pass
            return
        self._follow_fade = "in"
        print(f"[follow_suppress] fadein n={len(self._follow_npcs)}")

    def tick(self, dt_sec: float) -> None:
        phase = self._follow_fade
        if phase not in ("out", "in"):
            return
        npcs = [n for n in self._follow_npcs if n is not None]
        if not npcs:
            self._follow_fade = ""
            return
        sec = max(0.0, float(self._follow_fade_sec))
        if sec <= 1e-6:
            if phase == "out":
                self._apply_follow_hidden()
            else:
                self._apply_follow_visible_full()
                self._restore_follow_behavior()
                self._active = False
                cb = self._on_fadein_complete
                self._on_fadein_complete = None
                if callable(cb):
                    try:
                        cb()
                    except Exception:
                        pass
            self._follow_fade = ""
            return
        delta = fade_alpha_delta(255.0, sec, max(0.0, float(dt_sec)))
        all_done = True
        for npc in npcs:
            try:
                a = int(getattr(npc, "alpha", 255) or 0)
            except Exception:
                a = 255
            if phase == "out":
                a = max(0, a - int(round(delta)))
            else:
                a = min(255, a + int(round(delta)))
            try:
                npc.alpha = a
            except Exception:
                pass
            if phase == "out" and a > 0:
                all_done = False
            if phase == "in" and a < 255:
                all_done = False
        if not all_done:
            return
        if phase == "out":
            self._apply_follow_hidden()
        else:
            self._apply_follow_visible_full()
            self._restore_follow_behavior()
            self._active = False
            cb = self._on_fadein_complete
            self._on_fadein_complete = None
            if callable(cb):
                try:
                    cb()
                except Exception:
                    pass
        self._follow_fade = ""

    def restore_instant(self) -> None:
        if not self._follow_npcs and not self._active:
            return
        self._apply_follow_visible_full()
        self._restore_follow_behavior()
        self._follow_fade = ""
        self._active = False
        self._on_fadein_complete = None
        print("[follow_suppress] restore instant")

    def cancel(self) -> None:
        self.restore_instant()

    # ------------------------------------------------------------------ internals

    def _npc_matches_follower_token(self, npc, token: str) -> bool:
        tok = str(token or "").strip()
        if not tok or npc is None:
            return False
        try:
            if str(getattr(npc, "name", "") or "").strip() == tok:
                return True
            iid = str(getattr(npc, "instance_id", "") or "").strip()
            if iid and iid == tok:
                return True
        except Exception:
            pass
        try:
            from engine import _entity_matches_event_target

            return bool(_entity_matches_event_target(npc, tok))
        except Exception:
            return False

    def _collect_follow_npcs(self, npcs) -> List[Any]:
        out: List[Any] = []
        seen: set = set()
        src = list(npcs or [])

        def _add(npc) -> None:
            if npc is None or npc is self._player_ref:
                return
            eid = id(npc)
            if eid in seen:
                return
            seen.add(eid)
            out.append(npc)

        for npc in src:
            spec = getattr(npc, "behavior_spec", None) or {}
            if normalize_behavior_mode(spec.get("mode") or "") == "follow":
                _add(npc)

        ev = self._ev_mgr
        if ev is not None:
            for f in list(getattr(ev, "_followers", None) or []):
                fol_name = str(f.get("follower") or "").strip()
                if not fol_name:
                    continue
                for npc in src:
                    if self._npc_matches_follower_token(npc, fol_name):
                        _add(npc)
                        break
        return out

    def _pause_ev_mgr_followers(self, npcs: List[Any]) -> None:
        self._follow_ev_entries = []
        ev = self._ev_mgr
        if ev is None or not npcs:
            return
        kept: List[dict] = []
        for f in list(getattr(ev, "_followers", None) or []):
            fol_name = str(f.get("follower") or "").strip()
            matched = any(self._npc_matches_follower_token(n, fol_name) for n in npcs)
            if matched:
                self._follow_ev_entries.append(dict(f))
            else:
                kept.append(f)
        try:
            ev._followers = kept
        except Exception:
            pass

    def _resume_ev_mgr_followers(self) -> None:
        ev = self._ev_mgr
        entries = list(self._follow_ev_entries or [])
        self._follow_ev_entries = []
        if ev is None or not entries:
            return
        cur = list(getattr(ev, "_followers", None) or [])
        existing = {str(x.get("follower") or "").strip() for x in cur}
        for entry in entries:
            fol = str(entry.get("follower") or "").strip()
            if fol and fol not in existing:
                cur.append(dict(entry))
                existing.add(fol)
        try:
            ev._followers = cur
        except Exception:
            pass

    def _prepare_follow_npc_for_fade(self, npc) -> None:
        spec = getattr(npc, "behavior_spec", None) or {}
        self._follow_saved_specs[id(npc)] = dict(spec) if isinstance(spec, dict) else {}
        try:
            set_npc_behavior(npc, "idle")
        except Exception:
            pass
        sm = getattr(npc, "stop_moving", None)
        if callable(sm):
            try:
                sm()
            except Exception:
                pass
        try:
            npc.path = []
        except Exception:
            pass
        try:
            npc.alpha = 255
            npc.is_visible = True
        except Exception:
            pass

    def _apply_follow_hidden(self) -> None:
        for npc in self._follow_npcs:
            try:
                npc.alpha = 0
                npc.is_visible = False
            except Exception:
                pass
            sm = getattr(npc, "stop_moving", None)
            if callable(sm):
                try:
                    sm()
                except Exception:
                    pass

    def _apply_follow_visible_full(self) -> None:
        for npc in self._follow_npcs:
            try:
                npc.alpha = 255
                npc.is_visible = True
            except Exception:
                pass

    def _restore_follow_behavior(self) -> None:
        for npc in self._follow_npcs:
            saved = self._follow_saved_specs.get(id(npc))
            if isinstance(saved, dict) and saved:
                try:
                    npc.behavior_spec = dict(saved)
                    continue
                except Exception:
                    pass
            try:
                set_npc_behavior(npc, "follow")
            except Exception:
                pass
        self._resume_ev_mgr_followers()
        self._follow_npcs = []
        self._follow_saved_specs = {}

    def _follow_save_data(self):
        try:
            flow = getattr(self._ev_mgr, "flow", None) if self._ev_mgr is not None else None
            sd = getattr(flow, "save_data", None) if flow is not None else None
        except Exception:
            return None
        return sd if isinstance(sd, dict) else None

    def _follow_fallback_pos(self, index: int, px: float, py: float, used) -> List[float]:
        try:
            base_off = float(CONFIG.get("PLACED_FOLLOW_SPAWN_OFFSET_PX", 28) or 28)
        except (TypeError, ValueError):
            base_off = 28.0
        try:
            spacing = float(CONFIG.get("PLACED_FOLLOW_SPAWN_SPACING_PX", 20) or 20)
        except (TypeError, ValueError):
            spacing = 20.0
        try:
            min_sep = float(CONFIG.get("PLACED_FOLLOW_SPAWN_MIN_SEP_PX", 14) or 14)
        except (TypeError, ValueError):
            min_sep = 14.0
        try:
            snap_r = int(CONFIG.get("PLACED_FOLLOW_SPAWN_SNAP_R_PX", 72) or 72)
        except (TypeError, ValueError):
            snap_r = 72
        ox = base_off + index * spacing
        cands = [
            (px - ox, py),
            (px + ox, py),
            (px, py + ox),
            (px, py - ox),
            (px - ox * 0.7, py + ox * 0.7),
            (px + ox * 0.7, py + ox * 0.7),
        ]
        snap_fn = None
        if self._mask is not None:
            try:
                from engine import _snap_to_nearest_walk

                snap_fn = _snap_to_nearest_walk
            except Exception:
                snap_fn = None

        def _ok(x, y) -> bool:
            for ux, uy in used:
                if math.hypot(x - ux, y - uy) < min_sep:
                    return False
            return True

        for cx, cy in cands:
            x, y = float(cx), float(cy)
            if snap_fn is not None:
                sn = snap_fn(self._mask, x, y, max_r=snap_r, step=2)
                if sn is not None:
                    x, y = float(sn[0]), float(sn[1])
            if _ok(x, y):
                return [x, y]
        return [px, py]

    def _place_follow_near_player(self) -> None:
        p = self._player_ref
        if p is None:
            return
        try:
            px, py = float(p.pos[0]), float(p.pos[1])
        except Exception:
            return
        sd = self._follow_save_data()
        if sd is not None:
            try:
                from flow import prepare_traveling_placed

                prepare_traveling_placed(sd, self._map_id, (px, py), config=CONFIG, mask=self._mask)
            except Exception:
                pass
        used: List[Tuple[float, float]] = []
        for i, npc in enumerate(self._follow_npcs):
            pos = None
            if sd is not None:
                try:
                    from flow import find_placed_entry, placed_entry_travels

                    entry = find_placed_entry(sd, str(getattr(npc, "name", "") or ""))
                    if entry and placed_entry_travels(entry):
                        raw = entry.get("pos")
                        if isinstance(raw, (list, tuple)) and len(raw) >= 2:
                            pos = [float(raw[0]), float(raw[1])]
                except Exception:
                    pos = None
            if pos is None:
                pos = self._follow_fallback_pos(i, px, py, used)
            try:
                npc.pos = [float(pos[0]), float(pos[1])]
                npc.target = list(npc.pos)
                npc.path = []
                if hasattr(npc, "origin_pos"):
                    npc.origin_pos = list(npc.pos)
            except Exception:
                pass
            used.append((float(pos[0]), float(pos[1])))
