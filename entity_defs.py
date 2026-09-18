"""오브젝트·캐릭터 타입 정의(JSON) 로드/저장 및 에디터 배치 리스트 헬퍼."""
import json
import os
import shutil
from pathlib import Path

_ROOT = Path(__file__).resolve().parent
OBJECT_DEFS_PATH = _ROOT / "object_defs.json"
CHAR_DEFS_PATH = _ROOT / "char_defs.json"

# 맵 배치 리스트: 단순·대량 배치 카테고리(풀·타일 등)를 먼저 묶음
PLACED_LIST_SIMPLE_CATEGORIES = frozenset({
    "자연/식물",
    "타일류",
    "UI",
})

_PLACED_LIST_CATEGORY_ORDER = [
    "자연/식물",
    "타일류",
    "UI",
    "ETC (기타)",
    "건축물류",
    "가구류",
    "나무류",
    "그네류",
    "차량류",
    "들 수 있는 물건",
    "슬롯",
    "미니게임",
]

# 에디터 '리소스 추가'에서 고를 오브젝트 분류. 나머지 키(interact·FX·야구판)는 등록 후 Def 모달.
OBJECT_ADD_CATEGORIES = [
    "건축물류",
    "자연/식물",
    "가구류",
    "나무류",
    "들 수 있는 물건",
    "타일류",
    "그네류",
    "차량류",
    "UI",
    "슬롯",
    "미니게임",
    "야구장(점수구역)",
    "야구장(전광판)",
    "fx효과",
    "ETC (기타)",
]
CHAR_ADD_TYPES = ("kid", "adult", "animal")
CHAR_ADD_BEHAVIORS = ("idle", "randomwalk")


def load_object_defs():
    with open(OBJECT_DEFS_PATH, encoding="utf-8") as f:
        return json.load(f)


def load_char_defs():
    with open(CHAR_DEFS_PATH, encoding="utf-8") as f:
        return json.load(f)


def save_object_defs(data):
    with open(OBJECT_DEFS_PATH, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def save_char_defs(data):
    with open(CHAR_DEFS_PATH, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def _safe_asset_id(raw: str) -> str:
    """object_defs / char_defs 키 · 폴더명. 영문·숫자·_ ·- 만."""
    s = str(raw or "").strip().replace("\\", "_").replace("/", "_")
    out = []
    for ch in s:
        if ch.isalnum() or ch in ("_", "-"):
            out.append(ch)
        elif ch in (" ", "."):
            out.append("_")
    return "".join(out).strip("._-")


def register_object_from_path(
    name,
    src_path,
    *,
    category="건축물류",
    collision=False,
    is_holdable=False,
    replace=False,
):
    """
    PNG 파일 또는 프레임 폴더를 assets/images/object 로 복사하고 object_defs 에 최소 항목만 만든다.
    interact / FX / layer 는 넣지 않는다 — 오른쪽 Def 버튼에서 이어서 편집.
    """
    safe = _safe_asset_id(name)
    if not safe:
        return None, "id 를 입력하세요. 영문·숫자·밑줄만."
    src = os.path.abspath(str(src_path or "").strip())
    if not src or not os.path.exists(src):
        return None, "PNG 파일 또는 이미지가 든 폴더를 선택하세요."
    defs = load_object_defs()
    if safe in defs and not replace:
        return None, f"이미 있는 오브젝트: {safe}  (덮어쓰기를 켜세요)"
    dest_dir = _ROOT / "assets" / "images" / "object"
    dest_dir.mkdir(parents=True, exist_ok=True)
    try:
        if os.path.isdir(src):
            pngs = [f for f in os.listdir(src) if f.lower().endswith(".png")]
            if not pngs:
                return None, "폴더에 PNG 가 없습니다."
            dest = dest_dir / safe
            if dest.exists():
                if not replace:
                    return None, f"폴더가 이미 있습니다: {dest.name}"
                shutil.rmtree(dest)
            png_old = dest_dir / f"{safe}.png"
            if png_old.exists():
                if not replace:
                    return None, f"파일이 이미 있습니다: {png_old.name}"
                png_old.unlink()
            shutil.copytree(src, dest)
            rel = f"images/object/{safe}"
        else:
            if not src.lower().endswith(".png"):
                return None, "오브젝트는 PNG 만 받습니다."
            dest = dest_dir / f"{safe}.png"
            dest_folder = dest_dir / safe
            if dest_folder.exists() and dest_folder.is_dir():
                if not replace:
                    return None, f"폴더가 이미 있습니다: {safe}"
                shutil.rmtree(dest_folder)
            shutil.copy2(src, dest)
            rel = f"images/object/{safe}.png"
    except Exception as e:
        return None, f"파일 복사 실패: {e}"
    cat = str(category or "건축물류").strip() or "건축물류"
    defs[safe] = {
        "path": rel,
        "collision": bool(collision),
        "is_holdable": bool(is_holdable),
        "category": cat,
    }
    save_object_defs(defs)
    reload_entity_defs()
    return {"name": safe, "kind": "obj", "path": rel}, None


def register_character_from_path(
    name,
    src_path,
    *,
    display_name="",
    char_type="kid",
    behavior="idle",
    replace=False,
):
    """
    캐릭터 폴더(idle_left 등) 또는 단일 PNG 를 assets/images/character/<id> 로 복사.
    PNG 하나면 idle_left/idle_left.png 로 넣어서 서 있는 모습만 보이게 한다.
    """
    safe = _safe_asset_id(name)
    if not safe:
        return None, "id 를 입력하세요. 폴더 이름과 같게 (예: summer_k)."
    src = os.path.abspath(str(src_path or "").strip())
    if not src or not os.path.exists(src):
        return None, "캐릭터 폴더 또는 PNG 를 선택하세요."
    defs = load_char_defs()
    if safe in defs and not replace:
        return None, f"이미 있는 캐릭터: {safe}  (덮어쓰기를 켜세요)"
    dest = _ROOT / "assets" / "images" / "character" / safe
    try:
        if os.path.isdir(src):
            if dest.exists():
                if not replace:
                    return None, f"폴더가 이미 있습니다: {safe}"
                shutil.rmtree(dest)
            shutil.copytree(src, dest)
        else:
            if not src.lower().endswith(".png"):
                return None, "캐릭터 이미지는 PNG 만 받습니다."
            idle = dest / "idle_left"
            if dest.exists() and not replace:
                return None, f"폴더가 이미 있습니다: {safe}"
            if dest.exists():
                shutil.rmtree(dest)
            idle.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, idle / "idle_left.png")
    except Exception as e:
        return None, f"파일 복사 실패: {e}"
    ctype = str(char_type or "kid").strip().lower()
    if ctype not in CHAR_ADD_TYPES:
        ctype = "kid"
    bmode = str(behavior or "idle").strip().lower()
    if bmode not in CHAR_ADD_BEHAVIORS:
        bmode = "idle"
    dn = str(display_name or "").strip() or safe
    row = {
        "type": ctype,
        "jump_max_gap": 30,
        "name": dn,
        "display_name": dn,
        "interact": {"enabled": False, "range": 48.0, "face_player_on_talk": True},
        "behavior": {"mode": bmode},
    }
    if ctype == "animal":
        row["mask_nav"] = True
    defs[safe] = row
    save_char_defs(defs)
    reload_entity_defs()
    return {"name": safe, "kind": "npc", "path": f"images/character/{safe}"}, None


def unregister_catalog_asset(name, *, kind="obj"):
    """
    object_defs / char_defs 에서만 뺀다. assets 이미지 파일은 지우지 않는다.
    맵에 이미 놓인 인스턴스도 건드리지 않는다.
    """
    safe = str(name or "").strip()
    if not safe:
        return None, "id 가 없습니다."
    is_npc = str(kind) == "npc"
    if is_npc:
        defs = load_char_defs()
        if safe not in defs:
            return None, f"목록에 없는 캐릭터: {safe}"
        defs.pop(safe, None)
        save_char_defs(defs)
    else:
        defs = load_object_defs()
        if safe not in defs:
            return None, f"목록에 없는 오브젝트: {safe}"
        defs.pop(safe, None)
        save_object_defs(defs)
    reload_entity_defs()
    return {"name": safe, "kind": "npc" if is_npc else "obj"}, None


def get_object_category(name, obj_defs):
    info = obj_defs.get(name, {})
    return str(info.get("category") or "ETC (기타)")


def placed_list_category_order(categories):
    cats = set(categories)
    ordered = []
    for cat in _PLACED_LIST_CATEGORY_ORDER:
        if cat in cats:
            ordered.append(cat)
    for cat in sorted(cats):
        if cat not in ordered:
            ordered.append(cat)
    return ordered


def reload_entity_defs():
    """JSON 재로드 후 data 모듈 별칭 갱신."""
    import data

    data.OBJ_ASSETS.clear()
    data.OBJ_ASSETS.update(load_object_defs())
    data.CHAR_ASSETS.clear()
    data.CHAR_ASSETS.update(load_char_defs())
    return data.OBJ_ASSETS, data.CHAR_ASSETS


def _sort_nodes(nodes):
    return sorted(nodes, key=lambda n: (n.name, n.pos[0], n.pos[1]))


def _instance_labels(nodes):
    """동일 name이 여러 개면 name #1, #2 …"""
    counts = {}
    for n in nodes:
        counts[n.name] = counts.get(n.name, 0) + 1
    seen = {}
    labels = {}
    for n in nodes:
        if counts[n.name] <= 1:
            labels[id(n)] = n.name
            continue
        seen[n.name] = seen.get(n.name, 0) + 1
        labels[id(n)] = f"{n.name} #{seen[n.name]}"
    return labels


def build_editor_placed_list_rows(objs, npcs, obj_defs=None):
    """에디터 좌측 '맵 배치' 리스트용 행. kind: header | npc | obj."""
    if obj_defs is None:
        from data import OBJ_ASSETS
        obj_defs = OBJ_ASSETS

    rows = []

    npc_list = _sort_nodes(npcs)
    if npc_list:
        rows.append({"kind": "header", "label": "캐릭터 (NPC)"})
        labels = _instance_labels(npc_list)
        for n in npc_list:
            rows.append({
                "kind": "npc",
                "node": n,
                "label": labels[id(n)],
            })

    by_cat = {}
    for o in objs:
        cat = get_object_category(o.name, obj_defs)
        by_cat.setdefault(cat, []).append(o)

    for cat in placed_list_category_order(by_cat.keys()):
        nodes = _sort_nodes(by_cat[cat])
        if not nodes:
            continue
        rows.append({"kind": "header", "label": cat})
        labels = _instance_labels(nodes)
        for o in nodes:
            rows.append({
                "kind": "obj",
                "node": o,
                "label": labels[id(o)],
                "category": cat,
            })

    return rows


FLOW_EVENT_LINKED_HEADER = "★ 이벤트 연결"


def flow_catalog_has_event_bindings(name, kind, *, char_assets=None, obj_assets=None) -> bool:
    """bindings 에 event_id 가 하나라도 있으면 True (FLOW 상단 묶음용)."""
    from flow import _flow_entity_catalog_entry

    ent = _flow_entity_catalog_entry(
        name, kind, char_assets=char_assets, obj_assets=obj_assets
    )
    return bool(ent.get("event_ids"))


def _flow_catalog_entity_row(name, kind, char_defs, obj_defs):
    if kind == "npc":
        info = char_defs.get(name) or {}
        dn = str(info.get("display_name") or "").strip()
        label = f"{dn} ({name})" if dn and dn != name else name
        return {
            "kind": "npc",
            "name": name,
            "node": None,
            "label": label,
        }
    cat = get_object_category(name, obj_defs)
    return {
        "kind": "obj",
        "name": name,
        "node": None,
        "label": name,
        "category": cat,
    }


def _flow_catalog_linked_rows(char_defs, obj_defs, *, map_id=None, event_zones=None):
    """이벤트(bindings·event_id)가 연결된 NPC·오브젝트·이벤트박스 — FLOW 최상단."""
    rows = []
    for name in sorted(char_defs.keys(), key=str.lower):
        if flow_catalog_has_event_bindings(name, "npc", char_assets=char_defs, obj_assets=obj_defs):
            rows.append(_flow_catalog_entity_row(name, "npc", char_defs, obj_defs))
    for name in sorted(obj_defs.keys(), key=str.lower):
        if flow_catalog_has_event_bindings(name, "obj", char_assets=char_defs, obj_assets=obj_defs):
            rows.append(_flow_catalog_entity_row(name, "obj", char_defs, obj_defs))
    zones = [z for z in (event_zones or []) if isinstance(z, dict)]
    for zi, z in enumerate(zones):
        eid = str(z.get("event_id") or "").strip()
        if not eid:
            continue
        zname = str(z.get("name") or f"zone_{zi + 1}").strip()
        rows.append({
            "kind": "zone",
            "name": zname,
            "zone_index": zi,
            "zone_data": z,
            "label": f"{zname} → {eid}",
        })
    return rows


def build_editor_flow_catalog_rows(
    char_defs=None,
    obj_defs=None,
    *,
    map_id=None,
    event_zones=None,
):
    """FLOW 좌측 — char_defs·object_defs 전체 + (선택) 현재 맵 event_zones."""
    if char_defs is None:
        from data import CHAR_ASSETS
        char_defs = CHAR_ASSETS
    if obj_defs is None:
        from data import OBJ_ASSETS
        obj_defs = OBJ_ASSETS

    rows = []
    linked = _flow_catalog_linked_rows(
        char_defs, obj_defs, map_id=map_id, event_zones=event_zones
    )
    if linked:
        rows.append({"kind": "header", "label": FLOW_EVENT_LINKED_HEADER})
        rows.extend(linked)

    char_names = sorted(char_defs.keys(), key=str.lower)
    if char_names:
        rows.append({"kind": "header", "label": "캐릭터 (NPC)"})
        for name in char_names:
            rows.append(_flow_catalog_entity_row(name, "npc", char_defs, obj_defs))

    by_cat = {}
    for name in obj_defs:
        cat = get_object_category(name, obj_defs)
        by_cat.setdefault(cat, []).append(name)

    for cat in placed_list_category_order(by_cat.keys()):
        names = sorted(by_cat[cat], key=str.lower)
        if not names:
            continue
        rows.append({"kind": "header", "label": cat})
        for name in names:
            rows.append(_flow_catalog_entity_row(name, "obj", char_defs, obj_defs))

    zones = [z for z in (event_zones or []) if isinstance(z, dict)]
    if zones:
        hdr = f"이벤트 박스 ({map_id})" if map_id else "이벤트 박스"
        rows.append({"kind": "header", "label": hdr})
        for zi, z in enumerate(zones):
            zname = str(z.get("name") or f"zone_{zi + 1}").strip()
            eid = str(z.get("event_id") or "").strip()
            trig = str(z.get("trigger") or "contact_player")
            label = zname
            if eid:
                label = f"{zname} → {eid}"
            elif trig:
                label = f"{zname} ({trig})"
            rows.append({
                "kind": "zone",
                "name": zname,
                "zone_index": zi,
                "zone_data": z,
                "label": label,
            })

    return rows


def editor_placed_list_row_count(rows):
    return len(rows)
