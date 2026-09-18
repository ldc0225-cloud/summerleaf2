# -*- coding: utf-8 -*-
"""
이야기 팩 (stories/) — 챕터 → 장면 → 페이지 → 스크립트 블록.

events.json 의 평탄 스텝 테이프를 대체하는 선언적 데이터.
기존 events.json / editor.py 는 게임이 이 로더로 완전히 넘어갈 때까지 유지한다.

[파일]
  stories/_index.json          챕터 순서 · system 파일명
  stories/system.json          부팅 · 핫키 · 미니게임 퇴장/실행
  stories/ch1_wildflower.json  챕터 1 (들꽃요정)
  stories/field.json           문 · 일상 NPC · 테스트 미니게임 입장
  stories/_migrate_report.json 첫 변환 리포트 (참고용)

[페이지 평가] First-Match, 위가 이김.
  pages 를 index 0 부터 내려가며 when 이 참인 첫 페이지만 실행한다.
  맞는 페이지가 없으면 장면은 시작하지 않는다 (0번을 몰래 실행하지 않음).
  when 이 비어 있으면 '항상' — 그런 페이지는 맨 아래에만 둔다.

[스크립트 블록]
  엔진 스텝 그대로: { "type": "SAY", ... }
  조건: { "if": <when>, "then": [...], "elif": [{ "when": ..., "then": [...] }], "else": [...] }
  선택: { "choice": { "text", "name", "yes_text", "no_text", "yes": [...], "no": [...] } }
  진행: { "set": { "stage": "bloomed" } }  /  { "set": { "progress_x": 1 }, "session": true }
  목표: { "objective": "꽃에게 말을 걸어 볼까요?" }
  호출: { "call": "scene_or_clip_id" }  /  { "do": "clip_id" }

실행 시 중첩 블록은 기존 EventManager 스텝(CONDITION / SELECTBOX / RESULT …)으로
컴파일한 뒤 start_event 에 넘긴다. 소스 오브 트루스는 stories/ 파일이다.

PC 전용 편집기는 studio.py (PySide6). 안드로이드 런타임은 이 모듈만 쓰고 Qt 를 넣지 않는다.
Jump-to-Game: python main.py --story-jump <장면id>  (세이브 파일은 덮지 않음).
"""
from __future__ import annotations

import json
import os
import sys
import copy
import subprocess
import re

from data import CONFIG
from flow import (
    build_eval_ctx,
    condition_step_chain_mode,
    eval_session_vars,
    evaluate_global_condition,
)

STORY_SCHEMA_VERSION = 1

# 목표 문구 오버레이 — 기존 events.json OVERLAY_UI progress_1 과 동일
OBJECTIVE_OVERLAY_ID = "progress_1"
OBJECTIVE_OVERLAY_STEP = {
    "type": "OVERLAY_UI",
    "action": "show",
    "content": "text",
    "text": "{progress_status}",
    "font": "dialog",
    "size": 12,
    "color": "255,255,255",
    "overlay_id": OBJECTIVE_OVERLAY_ID,
    "anchor": "bottom",
    "mode": "fade",
    "appear": 0.2,
    "hold_forever": True,
    "persist": True,
}

# 런타임 캐시 (reload_story_pack 으로 비움)
_STORY_PACK = None
_STORY_LOAD_ERROR = None


def story_dir() -> str:
    """stories/ 폴더. CONFIG STORY_DIR, 없으면 프로젝트의 stories."""
    raw = str(CONFIG.get("STORY_DIR") or "stories").strip() or "stories"
    if os.path.isabs(raw):
        return raw
    root = os.path.dirname(os.path.abspath(__file__))
    return os.path.join(root, raw)


def story_enabled() -> bool:
    try:
        return bool(CONFIG.get("STORY_ENABLED", False))
    except Exception:
        return False


def _read_json(path: str) -> dict:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    return data if isinstance(data, dict) else {}


def _chapter_stage_table(chapter: dict) -> dict:
    """id -> {value, label, session} 와 save_key. stage 블록 전용."""
    block = (chapter or {}).get("stage") or {}
    values = []
    raw_vals = block.get("values") or []
    for item in raw_vals:
        if isinstance(item, dict):
            values.append(item)
        elif isinstance(item, str):
            values.append({"id": item, "value": item})
    return {
        "save_key": str(block.get("save_key") or block.get("var") or "").strip(),
        "var": str(block.get("var") or "").strip(),
        "values": values,
    }


def _flag_tables(chapter: dict) -> dict:
    """flag_name -> {save_key, values[]}."""
    out = {}
    flags = (chapter or {}).get("flags") or {}
    if not isinstance(flags, dict):
        return out
    for name, block in flags.items():
        if not isinstance(block, dict):
            continue
        vals = []
        for item in block.get("values") or []:
            if isinstance(item, dict):
                vals.append(item)
            elif isinstance(item, str):
                vals.append({"id": item, "value": item})
        out[str(name)] = {
            "save_key": str(block.get("save_key") or name).strip(),
            "values": vals,
        }
    return out


def _id_for_value(values: list, raw) -> str:
    """숫자/문자 value → stage/flag id. 못 찾으면 빈 문자열."""
    for item in values or []:
        if not isinstance(item, dict):
            continue
        if item.get("value") == raw:
            return str(item.get("id") or "").strip()
        try:
            if int(item.get("value")) == int(raw):
                return str(item.get("id") or "").strip()
        except (TypeError, ValueError):
            pass
        if str(item.get("value")) == str(raw):
            return str(item.get("id") or "").strip()
    return ""


def _value_for_id(values: list, sid: str):
    for item in values or []:
        if not isinstance(item, dict):
            continue
        if str(item.get("id") or "").strip() == str(sid):
            if "value" in item:
                return item.get("value")
            return sid
    return None


def when_to_condition_expr(when, chapter=None) -> str:
    """
    페이지/if 의 when → evaluate_global_condition 식.
    - 문자열: 그대로 (progress_flower1_1 == 1004)
    - dict: AND. stage/플래그 id 는 챕터 테이블로 save_key 비교로 펼침.
    - 빈 값: 항상 참 → 빈 문자열
    """
    if when is None or when is True:
        return ""
    if when is False:
        return "0 == 1"
    if isinstance(when, str):
        return when.strip()
    if not isinstance(when, dict) or not when:
        return ""
    stage_tbl = _chapter_stage_table(chapter) if chapter else {"save_key": "", "values": []}
    flags = _flag_tables(chapter) if chapter else {}
    parts = []
    for key, raw in when.items():
        k = str(key).strip()
        if not k:
            continue
        if k == "stage" and stage_tbl.get("save_key"):
            val = _value_for_id(stage_tbl["values"], str(raw))
            if val is None:
                val = raw
            parts.append(f"{stage_tbl['save_key']} == {json.dumps(val) if isinstance(val, str) else val}")
            continue
        if k in flags:
            tbl = flags[k]
            val = _value_for_id(tbl["values"], str(raw))
            if val is None:
                val = raw
            sk = tbl.get("save_key") or k
            parts.append(f"{sk} == {json.dumps(val) if isinstance(val, str) else val}")
            continue
        if isinstance(raw, str) and any(op in raw for op in ("==", "!=", ">=", "<=", ">", "<")):
            parts.append(raw.strip())
        elif isinstance(raw, str):
            parts.append(f"{k} == {json.dumps(raw)}")
        else:
            parts.append(f"{k} == {raw}")
    return " and ".join(parts)


def pick_page(scene: dict, eval_ctx: dict, chapter=None) -> dict | None:
    """First-Match. 맞는 페이지가 없으면 None."""
    pages = (scene or {}).get("pages") or []
    if not isinstance(pages, list):
        return None
    ctx = eval_ctx if isinstance(eval_ctx, dict) else {}
    for page in pages:
        if not isinstance(page, dict):
            continue
        if page.get("disabled"):
            continue
        expr = when_to_condition_expr(page.get("when"), chapter)
        if not expr or evaluate_global_condition(expr, ctx):
            return page
    return None


def _compile_set_block(block: dict, chapter=None) -> dict:
    """{set: {...}, session?} → RESULT 스텝."""
    patch = block.get("set") if isinstance(block.get("set"), dict) else {}
    stage_tbl = _chapter_stage_table(chapter) if chapter else {"save_key": "", "values": []}
    flags = _flag_tables(chapter) if chapter else {}
    step = {"type": "RESULT"}
    for key, raw in patch.items():
        k = str(key).strip()
        if k == "stage" and stage_tbl.get("save_key"):
            val = _value_for_id(stage_tbl["values"], str(raw))
            step[stage_tbl["save_key"]] = val if val is not None else raw
            continue
        if k in flags:
            tbl = flags[k]
            val = _value_for_id(tbl["values"], str(raw))
            step[tbl.get("save_key") or k] = val if val is not None else raw
            continue
        step[k] = raw
    if block.get("session"):
        step["session"] = True
    return step


def compile_script(script, chapter=None, *, clips=None) -> list:
    """중첩 스크립트 → EventManager 가 아는 평탄 스텝 목록."""
    out = []
    clips = clips if isinstance(clips, dict) else {}
    for item in script or []:
        if not isinstance(item, dict):
            continue
        if "type" in item and "if" not in item and "choice" not in item and "set" not in item:
            # 엔진 네이티브 스텝 (SAY/MOVE/…)
            t = str(item.get("type") or "").upper()
            if t:
                out.append(copy.deepcopy(item))
                continue
        if "say" in item:
            say = item.get("say") if isinstance(item.get("say"), dict) else {"text": str(item.get("say") or "")}
            step = {"type": "SAY"}
            step.update(say)
            out.append(step)
            continue
        if "set" in item or "objective" in item:
            # RESULT 하나에 진행값+목표 문구가 같이 있던 변환 결과
            if "set" in item:
                out.append(_compile_set_block(item, chapter))
            if "objective" in item:
                text = str(item.get("objective") or "")
                out.append({"type": "RESULT", "progress_status": text})
                out.append(copy.deepcopy(OBJECTIVE_OVERLAY_STEP))
            continue
        if "call" in item or "do" in item:
            target = str(item.get("call") or item.get("do") or "").strip()
            if target in clips:
                # 클립은 인라인 (CALL_EVENT 순환·카탈로그 의존을 줄임)
                out.extend(compile_script(clips[target].get("script") or [], chapter, clips=clips))
            elif target:
                out.append({"type": "CALL_EVENT", "target": target})
            continue
        if "choice" in item:
            ch = item.get("choice") if isinstance(item.get("choice"), dict) else {}
            box = {"type": "SELECTBOX"}
            for k in ("text", "name", "yes_text", "no_text", "text_size", "name_size"):
                if ch.get(k) not in (None, ""):
                    box[k] = ch.get(k)
            out.append(box)
            out.extend(compile_script(ch.get("yes") or [], chapter, clips=clips))
            out.append({"type": "END_ROUTE_A"})
            out.extend(compile_script(ch.get("no") or [], chapter, clips=clips))
            out.append({"type": "END_ROUTE_B"})
            continue
        if "if" in item:
            expr = when_to_condition_expr(item.get("if"), chapter)
            cond = {"type": "CONDITION", "condition": expr}
            out.append(cond)
            out.extend(compile_script(item.get("then") or [], chapter, clips=clips))
            out.append({"type": "CONDITION_SKIP"})
            for branch in item.get("elif") or []:
                if not isinstance(branch, dict):
                    continue
                e2 = when_to_condition_expr(branch.get("when") or branch.get("if"), chapter)
                out.append({"type": "CONDITION", "elif": True, "condition": e2})
                out.extend(compile_script(branch.get("then") or [], chapter, clips=clips))
                out.append({"type": "CONDITION_SKIP"})
            else_body = item.get("else")
            if else_body is not None:
                out.append({"type": "CONDITION", "else": True, "condition": ""})
                out.extend(compile_script(else_body if isinstance(else_body, list) else [], chapter, clips=clips))
                out.append({"type": "CONDITION_SKIP"})
            continue
        # 알 수 없는 키 — 버리면 연출이 사라지므로 type 이 있으면 통과
        if item.get("type"):
            out.append(copy.deepcopy(item))
    return out


def compile_pages(scene: dict, chapter=None, *, clips=None) -> list:
    """
    모든 페이지를 elif 체인으로 컴파일 (클릭 시점 First-Match 와 동일).
    start_story_scene 은 pick_page 후 한 페이지만 컴파일하는 쪽을 쓴다.
    """
    pages = (scene or {}).get("pages") or []
    clips = clips if isinstance(clips, dict) else (chapter or {}).get("clips") or {}
    out = []
    first = True
    for page in pages:
        if not isinstance(page, dict) or page.get("disabled"):
            continue
        when = page.get("when")
        expr = when_to_condition_expr(when, chapter)
        if first:
            out.append({"type": "CONDITION", "condition": expr})
            first = False
        elif not when:
            out.append({"type": "CONDITION", "else": True, "condition": ""})
        else:
            out.append({"type": "CONDITION", "elif": True, "condition": expr})
        out.extend(compile_script(page.get("script") or [], chapter, clips=clips))
        out.append({"type": "CONDITION_SKIP"})
    return out


def iter_story_scenes(pack: dict):
    """(chapter, scene) yield. system 챕터 포함."""
    if not isinstance(pack, dict):
        return
    for ch in pack.get("chapters") or []:
        if not isinstance(ch, dict):
            continue
        for sc in ch.get("scenes") or []:
            if isinstance(sc, dict):
                yield ch, sc


def story_override_events() -> bool:
    """True 면 ID 로 이벤트를 켤 때 stories/ 를 events.json 보다 먼저 쓴다."""
    if not story_enabled():
        return False
    try:
        return bool(CONFIG.get("STORY_OVERRIDE_EVENTS", False))
    except Exception:
        return False


def resolve_story_playable(pack: dict, event_id: str):
    """
    실행 대상. 순서: 장면 id 정확 일치 → 클립 → 장면 legacy/aliases.
    (클립 legacy 가 장면 alias 와 겹치면 클립이 이김 — CALL_EVENT ev_flower1_2 = plant)
    반환: ("scene", chapter, scene) | ("clip", chapter, clip) | (None, None, None)
    """
    want = str(event_id or "").strip()
    if not want or not isinstance(pack, dict):
        return None, None, None
    for ch, sc in iter_story_scenes(pack):
        if str(sc.get("id") or "").strip() == want:
            return "scene", ch, sc
    ch, clip = find_clip(pack, want)
    if clip is not None:
        return "clip", ch, clip
    for ch, sc in iter_story_scenes(pack):
        if str(sc.get("legacy_id") or "").strip() == want:
            return "scene", ch, sc
        aliases = sc.get("aliases") or []
        if want in [str(a).strip() for a in aliases]:
            return "scene", ch, sc
    return None, None, None


def story_id_known(event_id: str, pack=None) -> bool:
    pack = pack if pack is not None else load_story_pack()
    kind, _, _ = resolve_story_playable(pack, event_id)
    return kind is not None


def compile_story_id(event_id: str, ev_mgr=None, *, pack=None):
    """
    이야기 팩에서 ID 를 스텝 목록으로 컴파일.
    반환: None (팩에 없음) 또는 {steps, result, entry, kind}
    페이지가 안 맞으면 steps=[] (events.json 으로 폴백하지 말 것).
    """
    pack = pack if pack is not None else load_story_pack()
    kind, chapter, obj = resolve_story_playable(pack, event_id)
    if not kind:
        return None
    clips = (chapter or {}).get("clips") if isinstance(chapter, dict) else {}
    if kind == "clip":
        steps = compile_script(obj.get("script") or [], chapter, clips=clips)
        return {"steps": steps, "result": None, "entry": obj, "kind": "clip"}
    flow = getattr(ev_mgr, "flow", None) if ev_mgr is not None else None
    ctx = build_eval_ctx(
        getattr(flow, "save_data", None) or {},
        eval_session_vars(flow),
    )
    page = pick_page(obj, ctx, chapter)
    if page is None:
        return {"steps": [], "result": None, "entry": obj, "kind": "scene"}
    steps = compile_script(page.get("script") or [], chapter, clips=clips)
    result = page.get("result") if isinstance(page.get("result"), dict) else obj.get("result")
    return {"steps": steps, "result": result, "entry": obj, "kind": "scene"}


def find_scene(pack: dict, scene_id: str):
    """scene_id · legacy_id · aliases 로 (chapter, scene) 찾기."""
    want = str(scene_id or "").strip()
    if not want:
        return None, None
    for ch, sc in iter_story_scenes(pack):
        if str(sc.get("id") or "").strip() == want:
            return ch, sc
        if str(sc.get("legacy_id") or "").strip() == want:
            return ch, sc
        aliases = sc.get("aliases") or []
        if want in [str(a).strip() for a in aliases]:
            return ch, sc
    return None, None


def find_clip(pack: dict, clip_id: str):
    """챕터 clips 에서 id 또는 legacy_id 로 (chapter, clip) 찾기."""
    want = str(clip_id or "").strip()
    if not want or not isinstance(pack, dict):
        return None, None
    for ch in pack.get("chapters") or []:
        if not isinstance(ch, dict):
            continue
        clips = ch.get("clips") or {}
        if not isinstance(clips, dict):
            continue
        if want in clips and isinstance(clips[want], dict):
            return ch, clips[want]
        for cid, clip in clips.items():
            if not isinstance(clip, dict):
                continue
            if str(clip.get("legacy_id") or cid).strip() == want:
                return ch, clip
            aliases = clip.get("aliases") or []
            if want in [str(a).strip() for a in aliases]:
                return ch, clip
    return None, None


def load_story_pack(*, force=False) -> dict:
    """
    stories/_index.json 을 읽어 챕터 파일을 합친 팩.
    반환: { schema, index, chapters: [chapter dicts with scenes], issues }
    """
    global _STORY_PACK, _STORY_LOAD_ERROR
    if _STORY_PACK is not None and not force:
        return _STORY_PACK
    _STORY_LOAD_ERROR = None
    d = story_dir()
    index_path = os.path.join(d, "_index.json")
    pack = {"schema": STORY_SCHEMA_VERSION, "index": {}, "chapters": [], "issues": []}
    if not os.path.isfile(index_path):
        pack["issues"].append({"kind": "missing_index", "path": index_path})
        _STORY_PACK = pack
        return pack
    try:
        index = _read_json(index_path)
    except Exception as e:
        pack["issues"].append({"kind": "index_read", "error": str(e)})
        _STORY_PACK = pack
        return pack
    pack["index"] = index
    files = []
    sys_file = str(index.get("system") or "system.json").strip()
    if sys_file:
        files.append(("system", sys_file))
    for row in index.get("chapters") or []:
        if isinstance(row, dict):
            cid = str(row.get("id") or "").strip()
            fn = str(row.get("file") or "").strip()
            if fn:
                files.append((cid or fn, fn))
        elif isinstance(row, str):
            files.append((row, row))
    for row in index.get("drafts") or []:
        fn = str(row if not isinstance(row, dict) else row.get("file") or "").strip()
        if fn:
            files.append(("draft", fn))
    seen = set()
    for cid, fn in files:
        if fn in seen:
            continue
        seen.add(fn)
        path = os.path.join(d, fn)
        if not os.path.isfile(path):
            pack["issues"].append({"kind": "missing_chapter", "file": fn})
            continue
        try:
            ch = _read_json(path)
        except Exception as e:
            pack["issues"].append({"kind": "chapter_read", "file": fn, "error": str(e)})
            continue
        ch["_file"] = fn
        if not ch.get("id"):
            ch["id"] = cid
        pack["chapters"].append(ch)
    _STORY_PACK = pack
    return pack


def reload_story_pack() -> dict:
    """에디터/핫리로드용. 캐시를 버리고 다시 읽는다."""
    return load_story_pack(force=True)


def validate_pack(pack: dict, *, world_data=None, char_assets=None, obj_assets=None) -> list:
    """스키마·ID·when·target 기초 검증. 빨간 줄용 이슈 목록."""
    issues = []
    if not isinstance(pack, dict):
        return [{"kind": "pack", "msg": "pack is not a dict"}]
    issues.extend(pack.get("issues") or [])
    scene_ids = set()
    map_ids = set((world_data or {}).keys()) if isinstance(world_data, dict) else set()
    entity_names = set()
    for src in (char_assets, obj_assets):
        if isinstance(src, dict):
            entity_names.update(str(k) for k in src.keys())
    if isinstance(world_data, dict):
        for mid, md in world_data.items():
            if not isinstance(md, dict):
                continue
            for key in ("objects", "npcs"):
                for ent in md.get(key) or []:
                    if not isinstance(ent, dict):
                        continue
                    if ent.get("name"):
                        entity_names.add(str(ent.get("name")))
                    if ent.get("instance_id"):
                        entity_names.add(str(ent.get("instance_id")))
    entity_names.update({"player", "all_npcs", "ally1", "ally2", "ally3", "ally4", "ally5"})

    for ch in pack.get("chapters") or []:
        if not isinstance(ch, dict):
            continue
        cid = str(ch.get("id") or ch.get("_file") or "?")
        stage_ids = set()
        for item in (_chapter_stage_table(ch).get("values") or []):
            sid = str((item or {}).get("id") or "").strip()
            if not sid:
                continue
            if sid in stage_ids:
                issues.append({"kind": "dup_stage", "chapter": cid, "id": sid})
            stage_ids.add(sid)
        flag_ids = {}
        for fname, tbl in _flag_tables(ch).items():
            ids = set()
            for item in tbl.get("values") or []:
                fid = str((item or {}).get("id") or "").strip()
                if fid in ids:
                    issues.append({"kind": "dup_flag", "chapter": cid, "flag": fname, "id": fid})
                ids.add(fid)
            flag_ids[fname] = ids

        for sc in ch.get("scenes") or []:
            if not isinstance(sc, dict):
                continue
            sid = str(sc.get("id") or "").strip()
            if not sid:
                issues.append({"kind": "scene_no_id", "chapter": cid})
                continue
            if sid in scene_ids:
                issues.append({"kind": "dup_scene", "id": sid, "chapter": cid})
            scene_ids.add(sid)
            pages = sc.get("pages") or []
            empty_when_indexes = [
                i for i, p in enumerate(pages) if isinstance(p, dict) and not p.get("when")
            ]
            if empty_when_indexes and empty_when_indexes[-1] != len(pages) - 1:
                issues.append(
                    {
                        "kind": "empty_when_not_last",
                        "scene": sid,
                        "msg": "when 빈 페이지는 맨 아래(항상 매칭)에만 둔다",
                    }
                )
            trig = sc.get("trigger") or {}
            triggers = list(sc.get("triggers") or [])
            if trig and trig not in triggers:
                triggers = [trig] + triggers
            for tr in triggers:
                if not isinstance(tr, dict):
                    continue
                mid = str(tr.get("map") or "").strip()
                if mid and map_ids and mid not in map_ids and mid not in ("__GLOBAL__", "*"):
                    issues.append({"kind": "unknown_map", "scene": sid, "map": mid})
                tgt = str(tr.get("target") or "").strip()
                if tgt and entity_names and "," not in tgt and tgt not in entity_names:
                    issues.append({"kind": "unknown_target", "scene": sid, "target": tgt})

            def _walk(nodes, loc):
                for n in nodes or []:
                    if not isinstance(n, dict):
                        continue
                    if "set" in n and isinstance(n.get("set"), dict):
                        if "stage" in n["set"] and stage_ids:
                            stg = str(n["set"].get("stage") or "")
                            if stg and stg not in stage_ids:
                                issues.append({"kind": "unknown_stage", "scene": sid, "stage": stg, "at": loc})
                        for fk, fids in flag_ids.items():
                            if fk in n["set"] and fids:
                                fv = str(n["set"].get(fk) or "")
                                if fv and fv not in fids:
                                    issues.append({"kind": "unknown_flag", "scene": sid, "flag": fk, "value": fv})
                    if "then" in n:
                        _walk(n.get("then"), loc + "/if")
                    for br in n.get("elif") or []:
                        if isinstance(br, dict):
                            _walk(br.get("then"), loc + "/elif")
                    if "else" in n:
                        _walk(n.get("else") if isinstance(n.get("else"), list) else [], loc + "/else")
                    chs = n.get("choice") if isinstance(n.get("choice"), dict) else None
                    if chs:
                        _walk(chs.get("yes"), loc + "/yes")
                        _walk(chs.get("no"), loc + "/no")
                    if "script" in n:
                        _walk(n.get("script"), loc)

            _walk(sc.get("pages"), "pages")
            for p in pages:
                if isinstance(p, dict):
                    _walk(p.get("script"), f"{sid}/script")
    return issues


def try_start_story_id(
    ev_mgr,
    event_id: str,
    *,
    pack=None,
    field_tilt_snapshot=None,
    is_sync=False,
    map_id=None,
    player=None,
    npcs=None,
    objs=None,
    reset_zooms=False,
):
    """
    STORY_OVERRIDE_EVENTS 일 때 ID 로 이야기 시작.
    반환: True 시작 / False 팩에 있으나 페이지 없음·빈 스크립트·진행 중 (events.json 폴백 금지)
         / None 팩에 없음 (호출측이 events.json 으로 폴백)
    """
    if not story_override_events():
        return None
    compiled = compile_story_id(event_id, ev_mgr, pack=pack)
    if compiled is None:
        return None
    steps = compiled.get("steps") or []
    if not steps:
        print(f"[Story] no page/empty: {event_id}")
        return False
    if ev_mgr is None or getattr(ev_mgr, "active_event", None):
        return False
    if reset_zooms:
        try:
            ev_mgr.reset_entity_event_zooms(player, npcs, objs)
        except Exception:
            pass
    pos = getattr(player, "pos", None) if player is not None else None
    ev_mgr.start_event(
        steps,
        str(event_id),
        compiled.get("result"),
        compiled.get("entry"),
        is_sync=is_sync,
        map_id=map_id,
        player_pos=pos,
    )
    if field_tilt_snapshot is not None:
        ev_mgr.field_tilt_snapshot = field_tilt_snapshot
    print(
        f"[Story] start {event_id} kind={compiled.get('kind')} steps={len(steps)}"
    )
    return True


def start_story_scene(
    ev_mgr,
    scene_id: str,
    *,
    pack=None,
    field_tilt_snapshot=None,
    is_sync=False,
    map_id=None,
    player=None,
) -> bool:
    """
    장면/클립 ID 로 페이지를 고르고 컴파일한 뒤 EventManager.start_event.
    진행 중 이벤트가 있으면 False (피커는 호출 전에 end_event 한다).
    """
    if ev_mgr is None:
        return False
    compiled = compile_story_id(scene_id, ev_mgr, pack=pack)
    if compiled is None:
        print(f"[Story] unknown scene: {scene_id}")
        return False
    steps = compiled.get("steps") or []
    if not steps:
        print(f"[Story] no page/empty: {scene_id}")
        return False
    if getattr(ev_mgr, "active_event", None):
        return False
    pos = getattr(player, "pos", None) if player is not None else None
    ev_mgr.start_event(
        steps,
        str(scene_id),
        compiled.get("result"),
        compiled.get("entry"),
        is_sync=is_sync,
        map_id=map_id,
        player_pos=pos,
    )
    if field_tilt_snapshot is not None:
        ev_mgr.field_tilt_snapshot = field_tilt_snapshot
    print(
        f"[Story] start {scene_id} kind={compiled.get('kind')} steps={len(steps)}"
    )
    return True


def story_picker_rows(pack=None) -> list:
    """이벤트 피커용 [S] 챕터/장면 줄."""
    pack = pack if pack is not None else load_story_pack()
    rows = []
    for ch in pack.get("chapters") or []:
        if not isinstance(ch, dict):
            continue
        ch_title = str(ch.get("title") or ch.get("id") or "").strip()
        draft = " ·초안" if ch.get("draft") else ""
        for sc in ch.get("scenes") or []:
            if not isinstance(sc, dict):
                continue
            sid = str(sc.get("id") or "").strip()
            if not sid:
                continue
            title = str(sc.get("title") or "").strip()
            label = f"[S] {sid}"
            if title:
                label = f"{label} - {title}"
            if ch_title:
                label = f"{label}  ({ch_title}{draft})"
            rows.append(
                {
                    "id": sid,
                    "section": "STORY",
                    "kind": "story",
                    "title": title,
                    "label": label,
                    "chapter": str(ch.get("id") or ""),
                }
            )
        clips = ch.get("clips") or {}
        if isinstance(clips, dict):
            for cid, clip in clips.items():
                if not isinstance(clip, dict):
                    continue
                ctitle = str(clip.get("title") or cid).strip()
                clabel = f"[C] {cid} - {ctitle}" if ctitle else f"[C] {cid}"
                if ch_title:
                    clabel = f"{clabel}  ({ch_title})"
                rows.append(
                    {
                        "id": str(cid),
                        "section": "STORY",
                        "kind": "story",
                        "title": ctitle,
                        "label": clabel,
                        "chapter": str(ch.get("id") or ""),
                    }
                )
    return rows


# ---------------------------------------------------------------------------
# events.json 평탄 스텝 → 중첩 스크립트 (변환기·검수용)
# ---------------------------------------------------------------------------

def _step_type(step) -> str:
    if not isinstance(step, dict):
        return ""
    return str(step.get("type") or "").upper()


def _is_progress_overlay(step) -> bool:
    if _step_type(step) != "OVERLAY_UI":
        return False
    oid = str(step.get("overlay_id") or "")
    text = str(step.get("text") or "")
    return oid == OBJECTIVE_OVERLAY_ID and "{progress_status}" in text


def legacy_steps_to_script(steps, *, rewrite_patch=None) -> tuple:
    """
    CONDITION_SKIP / SELECTBOX 라우트를 중첩 블록으로 접는다.
    반환: (script_list, issues)
    rewrite_patch: RESULT dict → set dict (챕터 스테이지 매핑). None 이면 키 유지.
    """
    issues = []
    script = []
    arr = list(steps or [])
    i = 0
    n = len(arr)

    def rec(body):
        nested, iss = legacy_steps_to_script(body, rewrite_patch=rewrite_patch)
        issues.extend(iss)
        return nested

    while i < n:
        st = arr[i]
        t = _step_type(st)
        if t == "CONDITION":
            node, i, iss = _consume_if_chain(arr, i, rec)
            issues.extend(iss)
            script.append(node)
            continue
        if t == "SELECTBOX":
            node, i, iss = _consume_selectbox(arr, i, rec)
            issues.extend(iss)
            script.append(node)
            continue
        if t == "CONDITION_SKIP":
            issues.append({"kind": "orphan_skip", "index": i})
            i += 1
            continue
        if t in ("END_ROUTE_A", "END_ROUTE_B"):
            issues.append({"kind": "orphan_route", "index": i, "type": t})
            i += 1
            continue
        if t == "CALL_EVENT":
            target = str(st.get("target") or st.get("fragment") or "").strip()
            script.append({"call": target})
            i += 1
            continue
        if t == "RESULT":
            node, i2 = _consume_result(arr, i, rewrite_patch=rewrite_patch)
            script.append(node)
            i = i2
            continue
        script.append(copy.deepcopy(st) if isinstance(st, dict) else st)
        i += 1
    return script, issues


def _consume_if_chain(arr, i, rec) -> tuple:
    """i 위치의 CONDITION 부터 if/elif/else 체인 하나."""
    issues = []
    n = len(arr)
    branches = []  # (mode, cond_step, body)
    while i < n and _step_type(arr[i]) == "CONDITION":
        mode = condition_step_chain_mode(arr[i])
        if branches and mode == "if":
            break
        cond_step = arr[i]
        i += 1
        body = []
        missing = True
        while i < n:
            t = _step_type(arr[i])
            if t == "CONDITION_SKIP":
                i += 1
                missing = False
                break
            if t == "CONDITION":
                # 본문 안 중첩 CONDITION — 같은 레벨 SKIP 이 없는 데이터로 보고 raw 유지
                issues.append({"kind": "condition_inside_body", "index": i})
                body.append(arr[i])
                i += 1
                continue
            if t == "SELECTBOX":
                node, i, iss = _consume_selectbox(arr, i, rec)
                issues.extend(iss)
                body.append(node)
                continue
            body.append(arr[i])
            i += 1
        if missing:
            issues.append({"kind": "missing_skip", "condition": cond_step.get("condition")})
        branches.append((mode, cond_step, rec(body)))
    if not branches:
        return {"if": "", "then": []}, i, issues
    first_mode, first_step, first_body = branches[0]
    node = {"if": str(first_step.get("condition") or first_step.get("expr") or "").strip(), "then": first_body}
    elifs = []
    else_body = None
    for mode, step, body in branches[1:]:
        if mode == "else":
            else_body = body
        else:
            elifs.append({"when": str(step.get("condition") or step.get("expr") or "").strip(), "then": body})
    if elifs:
        node["elif"] = elifs
    if else_body is not None:
        node["else"] = else_body
    if first_mode == "else":
        issues.append({"kind": "else_without_if"})
    return node, i, issues


def _consume_selectbox(arr, i, rec) -> tuple:
    issues = []
    box = arr[i] if isinstance(arr[i], dict) else {}
    i += 1
    n = len(arr)
    yes_raw = []
    while i < n and _step_type(arr[i]) != "END_ROUTE_A":
        if _step_type(arr[i]) == "END_ROUTE_B":
            issues.append({"kind": "route_b_before_a", "index": i})
            break
        yes_raw.append(arr[i])
        i += 1
    if i < n and _step_type(arr[i]) == "END_ROUTE_A":
        i += 1
    else:
        issues.append({"kind": "missing_end_route_a"})
    no_raw = []
    while i < n and _step_type(arr[i]) != "END_ROUTE_B":
        if _step_type(arr[i]) == "SELECTBOX":
            issues.append({"kind": "nested_selectbox", "index": i})
        no_raw.append(arr[i])
        i += 1
    if i < n and _step_type(arr[i]) == "END_ROUTE_B":
        i += 1
    else:
        issues.append({"kind": "missing_end_route_b"})
    choice = {
        "text": box.get("text") or "",
        "name": box.get("name") or "",
        "yes_text": box.get("yes_text") or "",
        "no_text": box.get("no_text") or "",
        "yes": rec(yes_raw),
        "no": rec(no_raw),
    }
    return {"choice": choice}, i, issues


def _consume_result(arr, i, rewrite_patch=None) -> tuple:
    st = arr[i] if isinstance(arr[i], dict) else {}
    from field_runtime import parse_result_step, result_step_is_session

    patch = parse_result_step(st)
    session = result_step_is_session(st)
    i2 = i + 1
    status = patch.pop("progress_status", None) if isinstance(patch, dict) else None
    overlay_eaten = False
    if status is not None and i2 < len(arr) and _is_progress_overlay(arr[i2]):
        overlay_eaten = True
        i2 += 1
    if rewrite_patch and patch:
        patch = rewrite_patch(patch)
    if status is not None and overlay_eaten and not patch:
        return {"objective": status}, i2
    if status is not None and overlay_eaten:
        node = {"set": patch}
        if session:
            node["session"] = True
        # 목표와 다른 진행값을 한 RESULT 에 같이 쓴 경우 → set 다음 objective
        # 호출측은 한 노드만 받으므로 set 에 objective 키를 남기지 않고
        # 리스트가 필요하면 상위가 모은다. 여기선 set+objective 를 한 dict 에.
        node["objective"] = status
        return node, i2
    if status is not None and not patch:
        return {"objective": status}, i2
    if status is not None:
        patch["progress_status"] = status
    node = {"set": patch or {}}
    if session:
        node["session"] = True
    return node, i2


def promote_if_to_pages(script: list) -> list | None:
    """
    스크립트가 if/elif/else 하나뿐이면 페이지 목록으로 승격.
    선행·후행 스텝이 있으면 None (디스패처는 사람이 나눈다).
    """
    if not isinstance(script, list) or len(script) != 1:
        return None
    node = script[0]
    if not isinstance(node, dict) or "if" not in node:
        return None
    pages = [{"when": node.get("if") or {}, "script": node.get("then") or []}]
    for br in node.get("elif") or []:
        if isinstance(br, dict):
            pages.append({"when": br.get("when") or "", "script": br.get("then") or []})
    if "else" in node:
        pages.append({"when": {}, "script": node.get("else") or []})
    return pages


def _story_compact(obj) -> str:
    return json.dumps(obj, ensure_ascii=False, separators=(", ", ": "))


def _story_is_block(d) -> bool:
    """중첩 본문이 있어 여러 줄로 펼쳐야 하는 노드."""
    if not isinstance(d, dict):
        return False
    if any(k in d for k in ("if", "choice", "then", "elif", "else", "pages", "scenes", "script", "clips", "chapters")):
        return True
    if "values" in d and isinstance(d.get("values"), list) and d.get("values") and isinstance(d["values"][0], dict):
        return True
    return False


def format_story_json(obj, depth=0) -> str:
    """이야기 JSON 저장용. 엔진 스텝·set/call 은 한 줄, if/choice/장면은 들여쓰기."""
    ind = "  " * depth
    inner = "  " * (depth + 1)
    if isinstance(obj, list):
        if not obj:
            return "[]"
        if all(not isinstance(x, (dict, list)) for x in obj):
            return _story_compact(obj)
        if all(isinstance(x, dict) and not _story_is_block(x) for x in obj):
            lines = [
                inner + _story_compact(x) + ("," if i < len(obj) - 1 else "")
                for i, x in enumerate(obj)
            ]
            return "[\n" + "\n".join(lines) + "\n" + ind + "]"
        parts = []
        for i, x in enumerate(obj):
            comma = "," if i < len(obj) - 1 else ""
            parts.append(inner + format_story_json(x, depth + 1) + comma)
        return "[\n" + "\n".join(parts) + "\n" + ind + "]"
    if not isinstance(obj, dict):
        return json.dumps(obj, ensure_ascii=False)
    if not obj:
        return "{}"
    if not _story_is_block(obj) and all(
        not isinstance(v, dict) or not _story_is_block(v)
        for v in obj.values()
    ):
        # trigger / play_from / set 처럼 얕은 객체는 한 줄 가능하면 한 줄
        if all(not isinstance(v, (dict, list)) or (
            isinstance(v, list) and all(not isinstance(x, dict) for x in v)
        ) or (isinstance(v, dict) and not _story_is_block(v) and all(not isinstance(x, (dict, list)) for x in v.values()))
            for v in obj.values()
        ):
            return _story_compact(obj)
    keys = list(obj.keys())
    parts = []
    for i, k in enumerate(keys):
        v = obj[k]
        comma = "," if i < len(keys) - 1 else ""
        key = json.dumps(k, ensure_ascii=False)
        parts.append(inner + key + ": " + format_story_json(v, depth + 1) + comma)
    return "{\n" + "\n".join(parts) + "\n" + ind + "}"


# 스튜디오에서 넣는 엔진 네이티브 스텝. CONDITION/SELECTBOX 는 if/choice 블록을 쓴다.
STORY_NATIVE_STEP_TYPES = [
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
    "LOOP_START",
    "LOOP_END",
    "INTERVAL",
    "EVT_STOP_BEGIN",
    "EVT_STOP_END",
    "DEV_CMD",
]


def chapter_stage_table(chapter: dict) -> dict:
    """스튜디오·점프용. stage 테이블."""
    return _chapter_stage_table(chapter)


def chapter_flag_tables(chapter: dict) -> dict:
    """스튜디오·점프용. flags 테이블."""
    return _flag_tables(chapter)


# ---------------------------------------------------------------------------
# 스튜디오 단계 타임라인
# 장면 ID 트리가 아니라 progress/stage 값으로 이야기를 세로로 읽는다.
# 페이지 when.stage · First-Match · set.stage 만으로 붙인다. JSON 구조를 바꾸지 않는다.
# ---------------------------------------------------------------------------

def trigger_label(scene: dict) -> str:
    """장면 trigger → 짧은 한글 설명."""
    if not isinstance(scene, dict):
        return ""
    tr = scene.get("trigger") if isinstance(scene.get("trigger"), dict) else {}
    typ = str(tr.get("type") or "").strip().lower()
    if typ == "interact":
        tgt = str(tr.get("target") or "").strip()
        return f"말걸기  {tgt}" if tgt else "말걸기"
    if typ == "zone":
        zone = str(tr.get("zone") or "").strip()
        mid = str(tr.get("map") or "").strip()
        how = str(tr.get("zone_trigger") or "").strip()
        bit = zone or "(존)"
        if mid:
            bit += f"  [{mid}]"
        if how and how != "contact_confirm":
            bit += f"  {how}"
        return "존  " + bit
    if typ == "auto":
        cond = str(tr.get("condition") or "").strip()
        return "자동" + (f"  {cond}" if cond else "")
    if typ == "manual":
        return "수동"
    if not typ:
        return "트리거 없음"
    return typ


def _when_stage_gate(when, chapter) -> tuple:
    """
    페이지 when 을 단계 축으로만 분류.
    반환: ('always'|'stage'|'flag'|'expr', stage_id_or_empty)
    """
    if when is None or when is True:
        return "always", ""
    if when is False:
        return "no", ""
    if isinstance(when, str):
        expr = when.strip()
        if not expr:
            return "always", ""
        sid = _stage_id_from_progress_expr(expr, chapter)
        if sid:
            return "stage", sid
        return "expr", ""
    if not isinstance(when, dict) or not when:
        return "always", ""
    if "stage" in when:
        return "stage", str(when.get("stage") or "").strip()
    return "flag", ""


def _stage_id_from_progress_expr(expr: str, chapter) -> str:
    """progress_flower1_1 == 1005 같은 식에서 단계 id."""
    tbl = _chapter_stage_table(chapter) if chapter else {}
    key = str(tbl.get("save_key") or "").strip()
    if not key or not expr:
        return ""
    m = re.search(rf"{re.escape(key)}\s*==\s*([^\s]+)", str(expr))
    if not m:
        return ""
    raw = m.group(1).strip().strip(",")
    try:
        if raw.startswith('"') or raw.startswith("'"):
            raw = json.loads(raw.replace("'", '"'))
        else:
            raw = int(raw) if raw.lstrip("-").isdigit() else raw
    except Exception:
        pass
    return _id_for_value(tbl.get("values") or [], raw)


def pick_page_for_stage(scene: dict, stage_id: str, chapter=None):
    """
    그 단계 값만 있다고 가정한 First-Match.
    플래그만 보는 페이지는 건너뛴다 (물뿌리개 등 → 곁가지).
    반환: (page, role) role 은 match | fallback. 없으면 (None, '').
    """
    pages = (scene or {}).get("pages") if isinstance(scene, dict) else None
    if not isinstance(pages, list):
        return None, ""
    want = str(stage_id or "").strip()
    for page in pages:
        if not isinstance(page, dict) or page.get("disabled"):
            continue
        mode, sid = _when_stage_gate(page.get("when"), chapter)
        if mode == "stage":
            if sid == want:
                return page, "match"
            continue
        if mode == "always":
            return page, "fallback"
        # flag / expr / no : 이 장면의 단계 타임라인에서는 후보가 아님
    return None, ""


def _walk_script_effects(script, chapter=None, clips=None, *, _seen=None):
    """스크립트에서 set.stage · 기타 set(플래그) · do/call 목록."""
    sets = []
    flags = []
    calls = []
    if _seen is None:
        _seen = set()
    if not isinstance(script, list):
        return sets, flags, calls
    clips = clips if isinstance(clips, dict) else {}

    def add_set(block):
        patch = block.get("set") if isinstance(block.get("set"), dict) else {}
        for k, v in patch.items():
            if k == "stage":
                st = str(v or "").strip()
                if st and st not in sets:
                    sets.append(st)
            else:
                pair = (str(k), v)
                if pair not in flags:
                    flags.append(pair)

    def merge(s2, f2, c2):
        for x in s2:
            if x not in sets:
                sets.append(x)
        for x in f2:
            if x not in flags:
                flags.append(x)
        calls.extend(c2)

    for node in script:
        if not isinstance(node, dict):
            continue
        if "set" in node:
            add_set(node)
        if "do" in node or "call" in node:
            cid = str(node.get("do") or node.get("call") or "").strip()
            if cid:
                calls.append(cid)
                if cid not in _seen:
                    _seen.add(cid)
                    clip = clips.get(cid)
                    if isinstance(clip, dict):
                        merge(*_walk_script_effects(clip.get("script"), chapter, clips, _seen=_seen))
        if "if" in node:
            merge(*_walk_script_effects(node.get("then"), chapter, clips, _seen=_seen))
            for br in node.get("elif") or []:
                if isinstance(br, dict):
                    merge(*_walk_script_effects(br.get("then"), chapter, clips, _seen=_seen))
            merge(*_walk_script_effects(node.get("else"), chapter, clips, _seen=_seen))
        if "choice" in node and isinstance(node.get("choice"), dict):
            chs = node["choice"]
            for arm in ("yes", "no"):
                merge(*_walk_script_effects(chs.get(arm), chapter, clips, _seen=_seen))
    return sets, flags, calls


def script_outcomes(script, chapter=None) -> dict:
    """스튜디오 분기 보드용. {stages, flags, calls}."""
    clips = (chapter or {}).get("clips") if isinstance(chapter, dict) else {}
    sets, flags, calls = _walk_script_effects(script, chapter, clips)
    return {"stages": sets, "flags": flags, "calls": calls}


def _page_index(scene, page) -> int:
    pages = (scene or {}).get("pages") or []
    try:
        return pages.index(page)
    except ValueError:
        return -1


def _make_beat(scene, page, chapter, *, role="match"):
    clips = (chapter or {}).get("clips") if isinstance(chapter, dict) else {}
    sets, _flags, calls = _walk_script_effects(
        page.get("script") if isinstance(page, dict) else [], chapter, clips
    )
    return {
        "scene": scene,
        "page": page,
        "page_index": _page_index(scene, page),
        "role": role,
        "trigger": trigger_label(scene),
        "title": str((scene or {}).get("title") or (scene or {}).get("id") or ""),
        "scene_id": str((scene or {}).get("id") or ""),
        "sets_stage": sets,
        "calls": calls,
    }


def _stage_meta(item: dict) -> dict:
    return {
        "id": str(item.get("id") or "").strip(),
        "label": str(item.get("label") or item.get("id") or "").strip(),
        "value": item.get("value"),
        "session": bool(item.get("session")),
    }


def _default_boot_spine():
    return [
        {"scene": "ev_intro_scene", "label": "타이틀"},
        {"scene": "ev_gl_demo_02", "label": "데모"},
        {"kind": "activity", "id": "char_select", "label": "캐릭터 선택"},
        {"scene": "ev_gl_post_demo_mainprogress_sample", "label": "첫 이벤트"},
    ]


def boot_spine_rows(system_chapter: dict) -> list:
    """system.json boot_spine 또는 기본 부팅 순서."""
    raw = (system_chapter or {}).get("boot_spine")
    if not isinstance(raw, list) or not raw:
        raw = _default_boot_spine()
    scenes = {
        str(sc.get("id") or ""): sc
        for sc in (system_chapter or {}).get("scenes") or []
        if isinstance(sc, dict)
    }
    rows = []
    for item in raw:
        if not isinstance(item, dict):
            continue
        kind = str(item.get("kind") or "").strip() or (
            "activity" if item.get("id") and not item.get("scene") else "scene"
        )
        if kind == "activity":
            rows.append(
                {
                    "kind": "activity",
                    "id": str(item.get("id") or "char_select"),
                    "label": str(item.get("label") or "캐릭터 선택"),
                    "scene": None,
                    "page": None,
                }
            )
            continue
        sid = str(item.get("scene") or item.get("id") or "").strip()
        sc = scenes.get(sid)
        page = None
        if isinstance(sc, dict):
            pages = sc.get("pages") or []
            page = pages[0] if pages and isinstance(pages[0], dict) else None
        rows.append(
            {
                "kind": "boot",
                "id": sid,
                "label": str(item.get("label") or (sc or {}).get("title") or sid),
                "scene": sc,
                "page": page,
                "trigger": trigger_label(sc) if sc else "부팅",
                "title": str((sc or {}).get("title") or sid),
                "scene_id": sid,
                "sets_stage": [],
                "calls": [],
                "page_index": 0 if page is not None else -1,
                "role": "boot",
            }
        )
    return rows


def build_chapter_spine(chapter: dict) -> dict:
    """
    한 챕터의 단계 타임라인.
    stages[].beats : 그 단계에서 First-Match 로 실제로 도는 페이지
    flags[]        : wateringcan 처럼 단계 키가 없는 장면
    side[]         : 단계에도 플래그에도 안 붙은 장면
    by_trigger[]   : 같은 존/오브젝트의 페이지 전부 (객체 보기)
    """
    tbl = _chapter_stage_table(chapter)
    values = [v for v in (tbl.get("values") or []) if isinstance(v, dict) and v.get("id")]
    stage_ids = [str(v.get("id")) for v in values]
    stages = []
    for item in values:
        meta = _stage_meta(item)
        meta["beats"] = []
        stages.append(meta)
    by_id = {s["id"]: s for s in stages}

    flags_out = []
    side = []
    by_trigger = []
    used_scene_ids = set()

    for sc in (chapter or {}).get("scenes") or []:
        if not isinstance(sc, dict):
            continue
        pages = sc.get("pages") if isinstance(sc.get("pages"), list) else []
        trig_key = trigger_label(sc) or str(sc.get("id") or "")
        trow = {
            "key": trig_key,
            "label": trig_key,
            "scene": sc,
            "title": str(sc.get("title") or sc.get("id") or ""),
            "pages": [],
        }
        has_stage_page = False
        has_flag_page = False
        for i, page in enumerate(pages):
            if not isinstance(page, dict):
                continue
            mode, sid = _when_stage_gate(page.get("when"), chapter)
            trow["pages"].append(
                {"page": page, "index": i, "mode": mode, "stage_id": sid}
            )
            if mode == "stage":
                has_stage_page = True
            elif mode == "flag":
                has_flag_page = True
        by_trigger.append(trow)

        if stage_ids and has_stage_page:
            for st in stages:
                page, role = pick_page_for_stage(sc, st["id"], chapter)
                if page is None:
                    continue
                beat = _make_beat(sc, page, chapter, role=role)
                st["beats"].append(beat)
                used_scene_ids.add(str(sc.get("id") or ""))
            continue

        if has_flag_page and not has_stage_page:
            flag_beats = []
            for page in pages:
                if not isinstance(page, dict):
                    continue
                flag_beats.append(_make_beat(sc, page, chapter, role="flag"))
            flags_out.append(
                {
                    "scene": sc,
                    "title": str(sc.get("title") or sc.get("id") or ""),
                    "trigger": trigger_label(sc),
                    "beats": flag_beats,
                }
            )
            used_scene_ids.add(str(sc.get("id") or ""))
            continue

        if str(sc.get("id") or "") not in used_scene_ids:
            side.append(
                {
                    "scene": sc,
                    "title": str(sc.get("title") or sc.get("id") or ""),
                    "trigger": trigger_label(sc),
                }
            )

    for st in stages:
        all_beats = list(st.get("beats") or [])
        st["beats_all"] = all_beats
        matches = [b for b in all_beats if b.get("role") == "match"]
        if matches:
            st["beats"] = matches
        else:
            falls = [b for b in all_beats if b.get("role") == "fallback"]
            meaty = [b for b in falls if b.get("sets_stage") or b.get("calls")]
            st["beats"] = meaty or falls

    return {
        "chapter": chapter,
        "save_key": tbl.get("save_key") or "",
        "var": tbl.get("var") or "",
        "stages": stages,
        "flags": flags_out,
        "side": side,
        "by_trigger": by_trigger,
    }


def build_pack_spine(pack: dict) -> dict:
    """팩 전체. 부팅은 system.boot_spine, 본편은 stage 있는 챕터."""
    chapters = [c for c in (pack or {}).get("chapters") or [] if isinstance(c, dict)]
    system = next((c for c in chapters if str(c.get("id") or "") == "system"), None)
    boot = boot_spine_rows(system)
    staged = []
    loose = []
    for ch in chapters:
        cid = str(ch.get("id") or "")
        if cid == "system":
            continue
        tbl = _chapter_stage_table(ch)
        if tbl.get("values"):
            row = build_chapter_spine(ch)
            row["boot"] = boot
            staged.append(row)
        else:
            loose.append(ch)
    sys_side = []
    if system:
        boot_ids = {str(r.get("id") or r.get("scene_id") or "") for r in boot}
        for sc in system.get("scenes") or []:
            if not isinstance(sc, dict):
                continue
            if str(sc.get("id") or "") in boot_ids:
                continue
            sys_side.append(sc)
    return {
        "boot": boot,
        "system": system,
        "system_side": sys_side,
        "staged": staged,
        "loose": loose,
    }


def stage_summary_text(stage_row: dict, chapter=None) -> str:
    """인스펙터 상단용. 이 단계에서 뭐가 도는지."""
    if not isinstance(stage_row, dict):
        return ""
    lab = stage_row.get("label") or stage_row.get("id") or ""
    sid = stage_row.get("id") or ""
    val = stage_row.get("value")
    lines = [f"단계  {sid}  ({lab})" + (f"  세이브값 {val}" if val is not None else "")]
    beats = stage_row.get("beats") or []
    if not beats:
        lines.append("이 단계에 붙은 본편 비트가 없습니다.")
        return "\n".join(lines)
    lines.append("이 단계에서 열리는 것:")
    for b in beats:
        role = "그 외" if b.get("role") == "fallback" else "조건 일치"
        nxt = ", ".join(b.get("sets_stage") or []) or "—"
        chain = ", ".join(b.get("calls") or [])
        extra = f"  자동:{chain}" if chain else ""
        lines.append(
            f"  · [{role}] {b.get('trigger')}  {b.get('title')}  → {nxt}{extra}"
        )
    return "\n".join(lines)


def save_story_chapter(chapter: dict) -> str:
    """챕터 dict 를 stories/<file> 에 format_story_json 으로 저장. 반환은 경로."""
    fn = str((chapter or {}).get("_file") or "").strip()
    if not fn:
        raise ValueError("chapter._file 이 없다")
    path = os.path.join(story_dir(), fn)
    out = {k: v for k, v in (chapter or {}).items() if not str(k).startswith("_")}
    text = format_story_json(out)
    if not text.endswith("\n"):
        text += "\n"
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return path


def apply_play_from_to_save(save_data: dict, entry: dict, chapter=None, *, session=None) -> dict:
    """
    장면/클립 play_from 을 세이브(메모리)에 반영.
    play_from: {map, pos, stage, flags:{name:id}, 그 외 progress_* 키}
    session 이 있고 stage/flag 가 session:true 이면 session dict 에 넣는다.
    """
    save = save_data if isinstance(save_data, dict) else {}
    pf = (entry or {}).get("play_from") if isinstance(entry, dict) else {}
    if not isinstance(pf, dict):
        pf = {}
    mid = str(pf.get("map") or "").strip()
    if mid and mid not in ("__GLOBAL__", "__none__", "none"):
        save["current_map"] = mid
    pos = pf.get("pos")
    if isinstance(pos, (list, tuple)) and len(pos) >= 2:
        try:
            save["player_pos"] = [int(pos[0]), int(pos[1])]
        except (TypeError, ValueError):
            pass
    stage_tbl = _chapter_stage_table(chapter) if chapter else {"save_key": "", "values": []}
    flags = _flag_tables(chapter) if chapter else {}

    def _put(save_key, value, *, as_session=False):
        if not save_key:
            return
        if as_session and isinstance(session, dict):
            session[save_key] = value
        else:
            save[save_key] = value

    stage_id = str(pf.get("stage") or "").strip()
    if stage_id and stage_tbl.get("save_key"):
        val = _value_for_id(stage_tbl.get("values"), stage_id)
        sess = False
        for item in stage_tbl.get("values") or []:
            if isinstance(item, dict) and str(item.get("id") or "") == stage_id:
                sess = bool(item.get("session"))
                break
        _put(stage_tbl["save_key"], val if val is not None else stage_id, as_session=sess)

    extra_flags = pf.get("flags") if isinstance(pf.get("flags"), dict) else {}
    for fname, fid in extra_flags.items():
        tbl = flags.get(str(fname)) or {}
        val = _value_for_id(tbl.get("values"), str(fid))
        sess = False
        for item in tbl.get("values") or []:
            if isinstance(item, dict) and str(item.get("id") or "") == str(fid):
                sess = bool(item.get("session"))
                break
        _put(tbl.get("save_key") or str(fname), val if val is not None else fid, as_session=sess)

    for k, v in pf.items():
        if k in ("map", "pos", "dir", "stage", "flags"):
            continue
        if str(k).startswith("progress_") or k == "mainprogress":
            save[k] = v
    return save


def consume_argv_option(*names: str) -> str:
    """sys.argv 에서 --flag VALUE / --flag=VALUE 를 떼고 값을 반환. 여러 이름이면 마지막이 이김."""
    flags = [str(n).strip() for n in names if str(n).strip()]
    found = ""
    args = list(sys.argv[1:] if isinstance(sys.argv, list) else [])
    kept = []
    i = 0
    while i < len(args):
        a = str(args[i] or "")
        hit = False
        for name in flags:
            if a == name and i + 1 < len(args):
                found = str(args[i + 1] or "").strip()
                i += 2
                hit = True
                break
            if a.startswith(name + "="):
                found = a.split("=", 1)[1].strip()
                i += 1
                hit = True
                break
        if hit:
            continue
        kept.append(args[i])
        i += 1
    try:
        sys.argv = [sys.argv[0]] + kept
    except Exception:
        pass
    return found


def launch_pc_tool(script_name: str, extra_args=None):
    """
    studio.py / editor.py / main.py 를 별도 프로세스로 연다.
    스튜디오가 켠 SDL dummy·Qt offscreen 환경은 넘기지 않는다.
    """
    root = os.path.dirname(os.path.abspath(__file__))
    extra = [str(a) for a in (extra_args or []) if str(a) != ""]
    script = os.path.join(root, script_name)
    if script_name == "studio.py":
        try:
            bad = (not os.path.isfile(script)) or os.path.getsize(script) < 64
        except OSError:
            bad = True
        alt = os.path.join(root, "studio_built.py")
        if bad and os.path.isfile(alt):
            script = alt
    cmd = [sys.executable, script] + extra
    env = os.environ.copy()
    env.pop("SDL_VIDEODRIVER", None)
    env.pop("QT_QPA_PLATFORM", None)
    print("[launch]", " ".join(cmd))
    return subprocess.Popen(cmd, cwd=root, env=env)


def consume_story_jump_argv() -> tuple:
    """sys.argv / 환경변수에서 --story-jump ID, --story-stage ID 를 떼고 반환."""
    jump = str(os.environ.get("SUMMERLEAF_STORY_JUMP") or "").strip()
    stage = str(os.environ.get("SUMMERLEAF_STORY_STAGE") or "").strip()
    args = list(sys.argv[1:] if isinstance(sys.argv, list) else [])
    kept = []
    i = 0
    while i < len(args):
        a = str(args[i] or "")
        if a in ("--story-jump", "-j") and i + 1 < len(args):
            jump = str(args[i + 1] or "").strip()
            i += 2
            continue
        if a.startswith("--story-jump="):
            jump = a.split("=", 1)[1].strip()
            i += 1
            continue
        if a == "--story-stage" and i + 1 < len(args):
            stage = str(args[i + 1] or "").strip()
            i += 2
            continue
        if a.startswith("--story-stage="):
            stage = a.split("=", 1)[1].strip()
            i += 1
            continue
        kept.append(args[i])
        i += 1
    try:
        sys.argv = [sys.argv[0]] + kept
    except Exception:
        pass
    return jump, stage


def _catalog_event_lookup(flow, event_id: str):
    """events.json 섹션에서 ID 조회. (section, entry) 또는 ('', None)."""
    want = str(event_id or "").strip()
    if not want or flow is None:
        return "", None
    raw = None
    try:
        raw = flow.load_events()
    except Exception:
        raw = None
    if not isinstance(raw, dict):
        return "", None
    for sec in ("LOCAL", "GLOBAL", "SYNC", "FRAGMENTS"):
        block = raw.get(sec) or {}
        if isinstance(block, dict) and want in block and isinstance(block[want], dict):
            return sec, block[want]
    return "", None


def _jump_pos_for_event(world_data, event_id: str, map_hint: str = ""):
    """월드 존·인터랙트 바인딩에서 이벤트 좌표. (map_id, [x, y]) 또는 ('', None)."""
    want = str(event_id or "").strip()
    wd = world_data if isinstance(world_data, dict) else {}
    maps = []
    hint = str(map_hint or "").strip()
    if hint and hint not in ("ALL", "__GLOBAL__") and hint in wd:
        maps.append(hint)
    maps.extend(k for k in wd.keys() if k not in maps)

    def _zone_pos(zrow):
        rect = zrow.get("rect") or []
        if not (isinstance(rect, (list, tuple)) and len(rect) >= 4):
            return None
        try:
            return [
                int(float(rect[0]) + float(rect[2]) * 0.5),
                int(float(rect[1]) + float(rect[3]) * 0.5),
            ]
        except (TypeError, ValueError, IndexError):
            return None

    for mid in maps:
        m = wd.get(mid) or {}
        if not isinstance(m, dict):
            continue
        for zrow in m.get("event_zones") or []:
            if not isinstance(zrow, dict):
                continue
            if str(zrow.get("event_id") or "").strip() == want:
                pos = _zone_pos(zrow)
                if pos:
                    return mid, pos
        for key in ("objects", "npcs"):
            for ent in m.get(key) or []:
                if not isinstance(ent, dict):
                    continue
                inter = ent.get("interact") if isinstance(ent.get("interact"), dict) else {}
                for b in inter.get("bindings") or []:
                    if not isinstance(b, dict):
                        continue
                    if str(b.get("event_id") or "").strip() != want:
                        continue
                    pos = ent.get("pos") or []
                    if isinstance(pos, (list, tuple)) and len(pos) >= 2:
                        try:
                            return mid, [int(pos[0]), int(pos[1])]
                        except (TypeError, ValueError, IndexError):
                            return mid, None
                    return mid, None
    return hint if hint not in ("ALL", "__GLOBAL__") else "", None


def prepare_story_jump(flow, event_id: str, stage_id: str = "") -> bool:
    """
    Jump-to-Game: 세이브 파일은 건드리지 않고 메모리만 맵/좌표로 맞춘다.
    events.json 이벤트를 우선한다. stories/ 는 STORY_ENABLED 일 때만.
    성공 시 flow.studio_preview=True, boot_phase=2.
    """
    want = str(event_id or "").strip()
    if not want or flow is None:
        return False
    save = getattr(flow, "save_data", None)
    if not isinstance(save, dict):
        flow.save_data = {}
        save = flow.save_data
    sess = getattr(flow, "session_progress", None)
    if not isinstance(sess, dict):
        flow.session_progress = {}
        sess = flow.session_progress
    wd = getattr(flow, "world_data", None) or {}
    kind = "event"
    mid = ""
    pos = None

    sec, entry = _catalog_event_lookup(flow, want)
    if entry is not None:
        mid = str(entry.get("map_id") or "").strip()
        if mid in ("ALL", "__GLOBAL__"):
            mid = ""
        found_map, found_pos = _jump_pos_for_event(wd, want, mid)
        if found_map:
            mid = found_map
        if found_pos:
            pos = found_pos
        kind = f"event:{sec}" if sec else "event"
    elif story_enabled():
        pack = load_story_pack()
        skind, chapter, obj = resolve_story_playable(pack, want)
        if not skind:
            print(f"[StoryJump] unknown id: {want}")
            return False
        kind = skind
        entry = dict(obj) if isinstance(obj, dict) else {}
        pf = dict(entry.get("play_from") or {}) if isinstance(entry.get("play_from"), dict) else {}
        stg = str(stage_id or "").strip()
        if stg:
            pf["stage"] = stg
            entry["play_from"] = pf
        apply_play_from_to_save(save, entry, chapter, session=sess)
        mid = str(save.get("current_map") or "").strip()
        pos = save.get("player_pos")
    else:
        print(f"[StoryJump] unknown id: {want}")
        return False

    if not mid or mid not in wd:
        mid = str(CONFIG.get("NEW_GAME_SPAWN_MAP") or CONFIG.get("START_MAP") or "").strip()
    if mid:
        save["current_map"] = mid
    m = wd.get(mid) if isinstance(wd, dict) else {}
    if isinstance(pos, (list, tuple)) and len(pos) >= 2:
        try:
            save["player_pos"] = [int(pos[0]), int(pos[1])]
        except (TypeError, ValueError, IndexError):
            pos = None
    if not isinstance(save.get("player_pos"), (list, tuple)):
        sp = (m or {}).get("start_pos") or CONFIG.get("NEW_GAME_SPAWN_POS") or [100, 100]
        try:
            save["player_pos"] = [int(sp[0]), int(sp[1])]
        except (TypeError, ValueError, IndexError):
            save["player_pos"] = [100, 100]
    save["field_boot_ready"] = 1
    stg = str(stage_id or "").strip()
    if stg and "=" in stg:
        k, v = stg.split("=", 1)
        k = str(k or "").strip()
        if k:
            raw = str(v).strip()
            if re.fullmatch(r"-?\d+", raw):
                try:
                    save[k] = int(raw)
                except ValueError:
                    save[k] = raw
            else:
                save[k] = raw
    flow.studio_preview = True
    flow.boot_phase = 2
    print(
        f"[StoryJump] {want} kind={kind} map={save.get('current_map')} "
        f"pos={save.get('player_pos')} (disk save skipped)"
    )
    return True


if __name__ == "__main__":
    pack = load_story_pack(force=True)
    issues = validate_pack(pack)
    n_sc = sum(len(ch.get("scenes") or []) for ch in pack.get("chapters") or [])
    print(f"stories dir={story_dir()}")
    print(f"chapters={len(pack.get('chapters') or [])} scenes={n_sc} issues={len(issues)}")
    for it in issues[:30]:
        print(" ", it)
    if len(issues) > 30:
        print(f"  ... +{len(issues) - 30}")
