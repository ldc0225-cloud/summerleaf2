extends RefCounted
## Map-authored, reversible field overlays. These do not start an event, and
## therefore never become part of the story save or leak into a cutscene.
const Field := preload("res://runtime/field_art.gd")
const Actor := preload("res://runtime/actor.gd")
const FADE_SEC := 0.35
var zones: Array[Dictionary] = []
var active := -1
var touched: Array[Dictionary] = []
var base_shear: Variant = null
var base_tilt: Variant = null

func load_zones(raw: Variant) -> void:
	zones.clear()
	if not raw is Array:
		return
	for zone in raw:
		if zone is Dictionary:
			var points: Variant = zone.get("rect")
			if points is Array and points.size() == 4 and float(points[2]) > 0 and float(points[3]) > 0:
				zones.append(zone)

func clear(game) -> void:
	if active < 0:
		return
	for row: Dictionary in touched:
		var actor: Actor = row["actor"]
		if is_instance_valid(actor):
			_apply(actor, row["base"])
	touched.clear()
	if base_shear != null:
		game.set_perspective({"on": float(base_shear) > 0.0, "px": base_shear, "duration_sec": FADE_SEC}, "SHEAR")
	if base_tilt != null:
		game.set_perspective({"on": true, "factor": base_tilt, "duration_sec": FADE_SEC}, "TILT")
	base_shear = null
	base_tilt = null
	active = -1

func _holds(game, index: int) -> bool:
	return game._zone_contains(game._zone_rect(zones[index]), game.player.position) and game._zone_ok(zones[index])

func tick(game, blocked: bool) -> void:
	if zones.is_empty():
		return
	if blocked or not is_instance_valid(game.player):
		clear(game)
		return
	var hit := active
	if hit < 0 or not _holds(game, hit):
		hit = -1
		for i in zones.size():
			if _holds(game, i):
				hit = i
				break
	if hit != active:
		clear(game)
		if hit >= 0:
			active = hit
			_enter(game, zones[hit])
	for row: Dictionary in touched:
		var actor: Actor = row["actor"]
		if is_instance_valid(actor):
			_apply(actor, row["patch"])

func set_ground_layer(actor: Actor, layer: int) -> void:
	# Keep the zone's displayed override, but restore the layer from the
	# latest actual step when the player leaves or a cutscene starts.
	if active >= 0:
		for row: Dictionary in touched:
			if row["actor"] == actor and row["base"].has("layer"):
				row["base"]["layer"] = layer
				return
	if actor.z_index != layer:
		actor.z_index = layer

func _add(actor: Actor, raw: Variant) -> void:
	if not raw is Dictionary or not is_instance_valid(actor):
		return
	var patch := {}
	var base := {}
	for key: String in ["layer", "height", "alpha", "sprite_tilt"]:
		if not str(raw.get(key, "")).is_valid_float():
			continue
		patch[key] = float(raw[key])
		match key:
			"layer": base[key] = actor.z_index
			"height": base[key] = actor.height_offset
			"alpha": base[key] = actor.modulate.a * 255.0
			"sprite_tilt": base[key] = actor.sprite_upright
	if raw.has("visible") and not str(raw["visible"]).strip_edges().is_empty():
		patch["visible"] = Field.on(raw["visible"])
		base["visible"] = actor.visible
	if not patch.is_empty():
		touched.append({"actor": actor, "patch": patch, "base": base})

func _apply(actor: Actor, patch: Dictionary) -> void:
	if patch.has("layer"):
		actor.z_index = clampi(int(patch["layer"]), -100, 100)
	if patch.has("height"):
		actor.height_offset = float(patch["height"])
	if patch.has("alpha"):
		actor.modulate.a = clampf(float(patch["alpha"]) / 255.0, 0.0, 1.0)
	if patch.has("visible"):
		actor.visible = bool(patch["visible"])
	if patch.has("sprite_tilt"):
		var upright := clampf(float(patch["sprite_tilt"]), 0.0, 1.0)
		if not is_equal_approx(actor.sprite_upright, upright):
			actor.sprite_upright = upright
			actor.set_projection(actor.projection_skew, actor.projection_tilt)

func _enter(game, zone: Dictionary) -> void:
	_add(game.player, zone.get("player"))
	var rows: Variant = zone.get("targets")
	if rows is Array:
		for spec in rows:
			if not spec is Dictionary:
				continue
			for actor: Actor in game.actor_list(str(spec.get("name", ""))):
				if actor != game.player:
					_add(actor, spec)
	var field: Variant = zone.get("field")
	if not field is Dictionary:
		return
	if field.has("shear_on") or field.has("shear_strength") or field.has("shear_max_px"):
		base_shear = game.shear_goal
		game.set_perspective({"on": field.get("shear_on", true), "strength": field.get("shear_strength", 1.0),
			"px": field.get("shear_max_px", Field.DEFAULT_SHEAR), "duration_sec": FADE_SEC}, "SHEAR")
	if str(field.get("tilt_target", "")).is_valid_float():
		base_tilt = game.tilt_goal
		game.set_perspective({"factor": float(field["tilt_target"]), "duration_sec": FADE_SEC}, "TILT")
