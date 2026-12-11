extends Node2D
## Scene nodes stay at their feet. The default ground sort ignores visual lift.
const FieldArt := preload("res://runtime/field_art.gd")
const Pace := preload("res://runtime/field_pace.gd")
const FieldRoute := preload("res://runtime/field_route.gd")
var visual := Sprite2D.new()
var shadow: Sprite2D
var hide_feet_shadow := false
var activity_hides_feet_shadow := false
var data: RefCounted
var actor_id := ""
var instance_key := ""
var authored: Dictionary
var origin := Vector2.ZERO
var height_offset := 0.0
var sort_pivot: Node2D
var right := false
var is_prop := false
var point_and_click := false
var anim_name := ""
var authored_idle_pose := "idle"
var anim_data: Dictionary = {}
var frames: Array[Texture2D] = []
var anim_elapsed := 0.0
var anim_interval := Pace.ANIM_MS / 1000.0
var pose_offset_y := 0.0
var animation_state := ""
var cached_frames: Dictionary = {}
var forced_anim := ""
var forced_hold := false
var forced_loop := true
var forced_time := 0.0
var forced_clock := 0.0
var forced_frame_ends := PackedFloat64Array()
var forced_release_stop := false
var path := PackedVector2Array()
var path_copy := PackedVector2Array()
var path_speed := Pace.DIRECT_SPEED
var path_grid := 0
var path_loop := false
var following: Node2D
var record_trail := false
var trail := PackedVector2Array()
const TRAIL_STEP := 4.0
const TRAIL_CAP := 160
var follow_distance := 28.0
var follow_speed := Pace.DIRECT_SPEED
var base_zoom := 1.0
var effect_zoom := -1.0
var event_zoom := 1.0
var event_zoom_origin := 1.0
var event_zoom_target := 1.0
var zoom_duration := 0.0
var zoom_elapsed := 0.0
var zoom_persist := false
var projection_skew := 0.0
var projection_tilt := 1.0
var sprite_upright := 1.0
var sprite_wall := false
var sprite_wall_angle := 0.0
var sprite_hide_player := false
var sprite_alpha := 1.0
var art_alpha := 1.0
var detail_alpha := 1.0
var backdrop_art := false
var draw_front := false
var backdrop_visual_z := 0
var backdrop_tilt_only := false
var ground_jump := 0.0
var event_hop_elapsed := 0.0
var event_hop_duration := 0.0
var event_hop_height := 0.0
var event_hop_loop := false
var previous := Vector2.ZERO
var roam_clock := 0.0
var roam_mode := ""
var roam_radius := 0.0
var roam_interval := 3.0
var roam_running := false
var manual_running := false
var ambient_path := false

func set_ambient_behavior(raw: Variant) -> void:
	var spec: Dictionary = raw if raw is Dictionary else {"mode": str(raw)}
	roam_mode = str(spec.get("mode", "")).strip_edges().to_lower()
	if roam_mode in ["randomwalk", "random_walk"]:
		roam_mode = "wander"
	if roam_mode == "play":
		roam_mode = "randomplay"
	var play := roam_mode == "randomplay"
	roam_radius = maxf(0.0, float(spec.get("radius", 80.0 if play else 64.0)))
	roam_interval = maxf(0.2, float(spec.get("interval_ms", 2200 if play else 3000)) / 1000.0)
	roam_clock = 0.0
	roam_running = false


func setup(id: String, key: String, at: Vector2, entry: Dictionary, source: RefCounted, prop: bool, shade: Texture2D) -> void:
	data = source
	set_ambient_behavior(entry.get("behavior", ""))
	actor_id = id
	instance_key = key
	authored = entry
	authored_idle_pose = str(entry.get("idle_pose", "idle")).strip_edges()
	if authored_idle_pose.is_empty():
		authored_idle_pose = "idle"
	origin = at
	position = at
	previous = at
	is_prop = prop
	height_offset = float(entry.get("height", 0.0))
	right = str(entry.get("dir", "left")).to_lower() == "right"
	var spawn: Dictionary = entry["spawn_state"] if entry.get("spawn_state") is Dictionary else {}
	var facing := str(spawn.get("dir", spawn.get("face", ""))).strip_edges().to_lower()
	if facing in ["l", "left", "r", "right"]:
		right = facing in ["r", "right"]
	z_index = clampi(int(entry.get("layer", 0)), -100, 100)
	sprite_upright = FieldArt.sprite_tilt(entry)
	hide_feet_shadow = FieldArt.on(entry.get("hide_feet_shadow", false))
	sprite_wall = prop and FieldArt.is_wall(entry)
	sprite_wall_angle = FieldArt.wall_angle(entry)
	sprite_hide_player = prop and FieldArt.on(entry.get("can_hide_player", false))
	sprite_alpha = clampf(FieldArt.number(entry.get("alpha"), 255.0), 0.0, 255.0) / 255.0
	if not prop:
		shadow = Sprite2D.new()
		shadow.texture = shade
		shadow.modulate = Color(0, 0, 0, 0.52)
		add_child(shadow)
		_refresh_feet_shadow()
	add_child(visual)
	set_draw_front(FieldArt.on(entry.get("draw_front", false)))
	set_sort_mode(entry.get("ysort", "ground"))
	update_art_visibility(null, false)
	set_base_zoom(FieldArt.number(entry.get("zoom"), 1.0))
	_setup_definition_fx(spawn.get("entity_fx", entry.get("entity_fx")))
	if prop:
		var spec: Dictionary = data.objects.get(id, {}).duplicate(true)
		spec.merge(entry, true)
		frames = data.object_frames(spec)
		anim_interval = Pace.object_anim_seconds(spec)
		draw_frame(0)
	else:
		select_animation(authored_idle_pose)

func change_skin(id: String) -> void:
	clear_forced_animation()
	actor_id = id
	cached_frames.clear()
	animation_state = ""
	select_animation("idle")

const ENTITY_TINT := preload("res://runtime/entity_tint.gdshader")
var persisted_fx: Dictionary = {}
var definition_tint: Dictionary = {}
var tint_material: ShaderMaterial
var fx_peak := 0.0
var fx_cycle := 1.0
var fx_phase := 0.0
var fx_pulse := false

# A definition can size the art without tinting it, including mode: off
# with an explicit zoom. This doesn't scale the Actor or its contact shadow.
func _setup_definition_fx(raw: Variant) -> void:
	if raw is bool and not raw:
		set_base_zoom(1.0)
		return
	if raw is String and str(raw).strip_edges().to_lower() in ["false", "off", "stop", "clear", "none", "0"]:
		set_base_zoom(1.0)
		return
	if not raw is Dictionary:
		return
	var patch: Dictionary = raw
	var action := str(patch.get("action", patch.get("cmd", "start"))).strip_edges().to_lower()
	if action in ["stop", "clear", "off", "remove", "end"] or patch.get("enabled") == false:
		set_base_zoom(1.0)
		return
	var mode := str(patch.get("mode", patch.get("efx_mode", patch.get("fx_mode", "")))).strip_edges().to_lower()
	var no_tint := mode in ["off", "none", "clear", "stop"]
	var color: Variant = patch.get("color", patch.get("efx_color", patch.get("rgb")))
	var alpha: Variant = patch.get("alpha", patch.get("efx_alpha"))
	var cycle: Variant = patch.get("cycle_sec", patch.get("efx_cycle_sec", patch.get("speed")))
	var tint_fields := color != null or alpha != null or cycle != null
	if patch.has("zoom"):
		set_base_zoom(FieldArt.number(patch["zoom"], 1.0))
	elif no_tint and not tint_fields:
		set_base_zoom(1.0)
	if not no_tint and (not mode.is_empty() or tint_fields):
		definition_tint = {"mode": mode if not mode.is_empty() else "pulse"}
		if color != null:
			definition_tint["color"] = color
		if alpha != null:
			definition_tint["alpha"] = FieldArt.number(alpha, 160.0)
		if cycle != null:
			definition_tint["cycle_sec"] = FieldArt.number(cycle, 1.0)
		restore_entity_tint()

func restore_entity_tint() -> void:
	effect_zoom = -1.0
	_update_sprite_basis()
	_clear_entity_tint()
	set_entity_fx(definition_tint if persisted_fx.is_empty() else persisted_fx, false)

func _clear_entity_tint() -> void:
	if tint_material != null:
		visual.material = null
		tint_material = null

func set_entity_fx(step: Dictionary, persist: bool) -> void:
	if step.is_empty():
		return
	var mode := str(step.get("mode", step.get("efx_mode", step.get("fx_mode", "")))).strip_edges().to_lower()
	var action := str(step.get("action", step.get("cmd", "start"))).strip_edges().to_lower()
	var stop: bool = action in ["stop", "clear", "off", "remove", "end"] or step.get("enabled") == false or not FieldArt.on(step.get("on", true))
	var no_tint := mode in ["off", "none", "clear", "stop"]
	var color: Variant = step.get("color", step.get("efx_color", step.get("rgb")))
	var alpha: Variant = step.get("alpha", step.get("efx_alpha"))
	var cycle: Variant = step.get("cycle_sec", step.get("efx_cycle_sec", step.get("speed")))
	var tint_fields := color != null or alpha != null or cycle != null
	var applies_tint := not no_tint and (not mode.is_empty() or tint_fields)
	if persist:
		# Serialize size independently of the current PLACE/map size. A
		# zoom-only event leaves the prior permanent color settings intact.
		var saved := persisted_fx.duplicate() if not persisted_fx.is_empty() else definition_tint.duplicate()
		if stop or no_tint or applies_tint:
			var old_zoom: Variant = saved.get("zoom")
			saved.clear()
			if old_zoom != null:
				saved["zoom"] = old_zoom
			if stop or no_tint:
				saved["mode"] = "off"
			elif applies_tint:
				saved["mode"] = mode if not mode.is_empty() else "pulse"
				if color != null:
					saved["color"] = color
				if alpha != null:
					saved["alpha"] = alpha
				if cycle != null:
					saved["cycle_sec"] = cycle
		if stop or (no_tint and not tint_fields and not step.has("zoom")):
			saved["zoom"] = 1.0
		elif step.has("zoom"):
			saved["zoom"] = clampf(FieldArt.number(step["zoom"], 1.0), 0.5, 2.0)
		persisted_fx = saved
	if stop or (no_tint and not tint_fields and not step.has("zoom")):
		effect_zoom = 1.0
		_update_sprite_basis()
	elif step.has("zoom"):
		effect_zoom = clampf(FieldArt.number(step["zoom"], 1.0), 0.5, 2.0)
		_update_sprite_basis()
	if stop or no_tint:
		_clear_entity_tint()
		return
	if not applies_tint:
		return
	var rgb := str(color if color != null else "255,240,160").split(",")
	var tint := Color(1.0, 0.94, 0.63)
	if rgb.size() == 3:
		tint = Color8(int(rgb[0]), int(rgb[1]), int(rgb[2]))
	fx_peak = clampf(FieldArt.number(alpha, 160.0) / 255.0, 0.0, 1.0)
	fx_cycle = clampf(FieldArt.number(cycle, 1.0), 0.15, 30.0)
	fx_pulse = not mode in ["tint", "cover", "solid", "overlay"]
	fx_phase = 0.0
	# New material means a crossfade snapshot retains its previous tint.
	tint_material = ShaderMaterial.new()
	tint_material.shader = ENTITY_TINT
	tint_material.set_shader_parameter("tint", tint)
	visual.material = tint_material
	_tick_entity_tint(0.0)

func _tick_entity_tint(dt: float) -> void:
	if tint_material == null:
		return
	fx_phase += dt
	var factor := (sin(TAU * fx_phase / fx_cycle) + 1.0) * 0.5 if fx_pulse else 1.0
	tint_material.set_shader_parameter("strength", fx_peak * factor)

func set_feet_shadow_hidden(hidden: bool) -> void:
	hide_feet_shadow = hidden
	_refresh_feet_shadow()

func set_activity_shadow_hidden(hidden: bool) -> void:
	activity_hides_feet_shadow = hidden
	_refresh_feet_shadow()

func _refresh_feet_shadow() -> void:
	if is_instance_valid(shadow):
		shadow.visible = not (is_prop or hide_feet_shadow or activity_hides_feet_shadow)

func set_sprite_tilt(upright: float) -> void:
	sprite_upright = clampf(upright, 0.0, 1.0)
	_update_sprite_basis()

func retarget(id: String, definition: Dictionary, prop: bool, shade: Texture2D) -> void:
	if authored.get("_port_persist", false):
		definition["_port_persist"] = true
	authored = definition
	is_prop = prop
	if prop:
		actor_id = id
		frames = data.object_frames(definition)
		anim_interval = Pace.object_anim_seconds(definition)
		anim_elapsed = 0.0
		visual.flip_h = false
		if visual.texture != null:
			visual.offset.y = -visual.texture.get_height() * 0.5
		draw_frame(0)
	else:
		if not is_instance_valid(shadow):
			shadow = Sprite2D.new()
			shadow.texture = shade
			shadow.modulate = Color(0, 0, 0, 0.52)
			var parent := visual.get_parent()
			parent.add_child(shadow)
			parent.move_child(shadow, 0)
			if is_instance_valid(sort_pivot):
				shadow.position = -sort_pivot.position
		change_skin(id)
	_refresh_feet_shadow()

func set_dir(direction: String) -> void:
	if direction == "right" or direction == "left":
		right = direction == "right"

func stop_for_facing() -> void:
	clear_motion()
	cancel_event_hop()
	clear_forced_animation()
	previous = position
	select_animation(authored_idle_pose)

func start_forced_animation(name: String, duration: float, hold: bool, loop: bool,
		release_stop: bool, frame_ends: PackedFloat64Array, direction: String) -> void:
	clear_forced_animation()
	forced_anim = name
	forced_time = 0.0 if hold else duration
	forced_hold = hold
	forced_loop = loop
	forced_release_stop = release_stop
	forced_frame_ends = frame_ends
	set_dir("left" if direction == "l" else "right" if direction == "r" else direction)
	select_animation(name)
	anim_elapsed = 0.0
	draw_frame(0)

func clear_forced_animation() -> void:
	if forced_release_stop:
		clear_motion()
		cancel_event_hop()
	forced_hold = false
	forced_time = 0.0
	forced_clock = 0.0
	forced_anim = ""
	forced_frame_ends = PackedFloat64Array()
	forced_release_stop = false

func select_animation(next: String) -> void:
	if is_prop:
		return
	var state := next + ("_r" if right else "_l")
	if state != animation_state:
		animation_state = state
		anim_name = next
		anim_interval = (Pace.JUMP_ANIM_MS if next == "jump" else Pace.ANIM_MS) / 1000.0
		if not cached_frames.has(state):
			cached_frames[state] = data.actor_frames(actor_id, next, right)
		anim_data = cached_frames[state]
		frames = anim_data["frames"]
		pose_offset_y = float(anim_data.get("offset_y", 0.0))
		if visual.texture != null:
			visual.offset.y = -visual.texture.get_height() * 0.5 + pose_offset_y
		visual.flip_h = bool(anim_data["flip"])
		anim_elapsed = 0.0
		draw_frame(0)

func draw_frame(index: int) -> void:
	if frames.is_empty():
		visual.texture = null
		return
	var tex := frames[index % frames.size()]
	if visual.texture != tex:
		visual.texture = tex
		visual.offset.y = -tex.get_height() * 0.5 + (0.0 if is_prop else pose_offset_y)
		if sprite_wall:
			_update_sprite_basis()

var path_anim := ""
var scripted_path := false
var script_walk: Callable
var script_plan: FieldRoute
var script_leg := PackedVector2Array()
var script_corner := 0
var script_replans := 0
var script_blocked := 0.0

func motion_scripted(points: PackedVector2Array, speed: float, loop: bool, moving_anim: String, walk: Callable) -> void:
	if scripted_path and not path.is_empty():
		# Consecutive MOVE steps on the same actor extend the active route.
		var first := 1 if path[-1].distance_to(points[0]) < 8.0 else 0
		path.append_array(points.slice(first))
		return
	# A new scripted route replaces a held action (such as the bench seat).
	# Do this before assigning the path: release:stop can clear old motion.
	clear_forced_animation()
	cancel_event_hop()
	motion(points, speed, loop, moving_anim, Pace.COARSE_GRID if walk.is_valid() else 0)
	scripted_path = true
	script_walk = walk

func set_instant_move_pose(name: String) -> void:
	path_anim = name.strip_edges().to_lower()
	scripted_path = not path_anim.is_empty()
	select_animation(path_anim if scripted_path else "idle")

func _reset_script_leg() -> void:
	script_plan = null
	script_leg.clear()
	script_corner = 0
	script_blocked = 0.0

func _finish_waypoint() -> void:
	path.remove_at(0)
	if path_loop and path.is_empty():
		path = path_copy.duplicate()

func _tick_script_walk(dt: float) -> void:
	if script_leg.is_empty():
		if script_plan == null:
			# Skip building a search heap when a long leg is truly unobstructed.
			if position.distance_to(path[0]) > 224.0 and FieldRoute.is_clear(position, path[0], script_walk, 1.0):
				script_leg.append(path[0])
				path_grid = Pace.COARSE_GRID
			else:
				script_plan = FieldRoute.new()
				script_plan.setup(position, path[0], script_walk, 1.0)
		if script_plan != null:
			script_plan.tick(64, 600)
			if not script_plan.done:
				return
			if not script_plan.found:
				clear_motion()
				return
			script_leg = script_plan.waypoints
			path_grid = script_plan.step_size
			script_plan = null
	var goal := script_leg[script_corner]
	var pace := Pace.grid_speed(goal - position, path_grid, path_speed / Pace.REFERENCE_HZ)
	var next := position.move_toward(goal, dt * pace)
	if not next.is_equal_approx(position) and not FieldRoute.is_clear(position, next, script_walk, 1.0):
		script_blocked += dt
		if script_blocked >= 0.35:
			if script_replans >= 3:
				clear_motion()
			else:
				script_replans += 1
				_reset_script_leg()
		return
	position = next
	script_blocked = 0.0
	if position.is_equal_approx(goal):
		script_corner += 1
		if script_corner >= script_leg.size():
			_finish_waypoint()
			_reset_script_leg()
			script_replans = 0

func motion(points: PackedVector2Array, speed: float, loop: bool = false, moving_anim: String = "", grid: int = 0) -> void:
	clear_motion()
	path = points.duplicate()
	path_anim = moving_anim.strip_edges().to_lower()
	path_copy = points.duplicate()
	path_speed = maxf(1.0, speed)
	path_grid = grid
	path_loop = loop

func clear_motion() -> void:
	ambient_path = false
	scripted_path = false
	script_walk = Callable()
	script_replans = 0
	_reset_script_leg()
	path.clear()
	path_copy.clear()
	path_loop = false
	path_grid = 0
	path_anim = ""

func _record_trail() -> void:
	if trail.is_empty() or trail[-1].distance_to(position) > 128.0:
		trail = PackedVector2Array([position])
		return
	var offset := position - trail[-1]
	var length := offset.length()
	if length < TRAIL_STEP:
		return
	var dir := offset / length
	var anchor := trail[-1]
	for i in range(1, floori(length / TRAIL_STEP) + 1):
		trail.append(anchor + dir * (TRAIL_STEP * i))
	while trail.size() > TRAIL_CAP:
		trail.remove_at(0)

func trail_goal(distance: float) -> Variant:
	if trail.size() < 2:
		return null
	var offset := distance - position.distance_to(trail[-1])
	if offset < 0.0 or offset > (trail.size() - 1) * TRAIL_STEP:
		return null
	var age := offset / TRAIL_STEP
	var nearest := trail.size() - 1 - floori(age)
	var older := maxi(0, nearest - 1)
	return trail[nearest].lerp(trail[older], fposmod(age, 1.0))

func set_base_zoom(amount: float) -> void:
	base_zoom = clampf(amount, 0.5, 2.0)
	_update_sprite_basis()

func set_projection(skew: float, tilt: float) -> void:
	projection_skew = skew
	projection_tilt = tilt
	_update_sprite_basis()

func set_sort_mode(raw: Variant) -> void:
	var lifted := str(raw).strip_edges().to_lower() in ["visual", "image", "img", "height", "height_bottom"]
	if lifted == y_sort_enabled:
		return
	if lifted and not is_instance_valid(sort_pivot):
		# Nested Y sorting gives the prop a separate world-Y key without
		# moving its Actor (event coordinates/collision still use its feet).
		sort_pivot = Node2D.new()
		add_child(sort_pivot)
		if is_instance_valid(shadow):
			shadow.reparent(sort_pivot, false)
		visual.reparent(sort_pivot, false)
	y_sort_enabled = lifted
	_update_sprite_basis()

func _sort_offset() -> Vector2:
	if not is_instance_valid(sort_pivot):
		return Vector2.ZERO
	var offset := Vector2(0.0, -height_offset) if y_sort_enabled else Vector2.ZERO
	if sort_pivot.position != offset:
		sort_pivot.position = offset
		if is_instance_valid(shadow):
			shadow.position = -offset
	return offset

func art_zoom() -> float:
	return (effect_zoom if effect_zoom >= 0.0 else base_zoom) * event_zoom

func _update_sprite_basis() -> void:
	var amount := art_zoom()
	var width := float(visual.texture.get_width()) if sprite_wall and visual.texture != null else 1.0
	var basis := FieldArt.sprite_basis(projection_tilt, projection_skew, width, amount, sprite_upright, sprite_wall_angle, sprite_wall)
	basis.origin = FieldArt.visual_lift(height_offset + ground_jump, projection_tilt, projection_skew) - _sort_offset()
	visual.transform = basis

func set_draw_front(enabled: bool) -> void:
	draw_front = enabled
	visual.z_as_relative = not enabled
	visual.z_index = FieldArt.FOREGROUND_FX_Z if enabled else backdrop_visual_z

func set_art_zone(zone: Dictionary) -> void:
	backdrop_art = not zone.is_empty()
	backdrop_tilt_only = backdrop_art and FieldArt.on(zone.get("draw_only_when_tilt", true))
	var draw_layer := clampi(int(FieldArt.number(zone.get("layer"), -50.0)), -2048, 100)
	backdrop_visual_z = draw_layer - z_index if backdrop_art else 0
	set_draw_front(draw_front)
	if is_instance_valid(shadow):
		shadow.z_index = backdrop_visual_z

func update_art_visibility(focus: Node2D, tilted: bool) -> void:
	var alpha := 0.0 if backdrop_tilt_only and not tilted else sprite_alpha
	if alpha > 0.0 and sprite_hide_player and is_instance_valid(focus) and focus.visible and visual.texture != null:
		var bitmap := visual.texture.get_size() * art_zoom()
		if FieldArt.occludes(position, z_index, height_offset, bitmap, focus.position, focus.z_index):
			alpha = minf(alpha, FieldArt.HIDE_ALPHA)
	art_alpha = alpha
	_update_art_opacity()
	if is_instance_valid(shadow) and backdrop_tilt_only:
		shadow.self_modulate.a = 1.0 if tilted else 0.0

func accepts_zoom_detail() -> bool:
	if not is_prop or not FieldArt.on(authored.get("hide_when_zoomed_out", false)):
		return false
	if backdrop_art or sprite_wall or FieldArt.on(authored.get("collision", false)) or FieldArt.on(authored.get("is_holdable", false)):
		return false
	var interact: Variant = authored.get("interact", {})
	return str(authored.get("type", "")) != "slot" and not (interact is Dictionary and FieldArt.on(interact.get("enabled", false)))

func set_detail_alpha(alpha: float) -> void:
	detail_alpha = alpha
	# Do not change the entity's own visible flag (used by events and saving).
	visual.visible = alpha > 0.0
	_update_art_opacity()

func _update_art_opacity() -> void:
	var alpha := art_alpha * detail_alpha
	if not is_equal_approx(visual.self_modulate.a, alpha):
		visual.self_modulate.a = alpha

func resize_for_event(amount: float, duration: float, persist: bool) -> void:
	event_zoom_origin = event_zoom
	event_zoom_target = amount
	zoom_duration = duration
	zoom_elapsed = 0.0
	zoom_persist = persist
	if duration <= 0.0:
		event_zoom = amount
		_update_sprite_basis()

func end_event_zoom(ok: bool) -> void:
	if ok and zoom_persist:
		base_zoom = clampf(base_zoom * event_zoom_target, 0.5, 2.0)
	if zoom_persist or zoom_duration > 0.0 or event_zoom != 1.0:
		event_zoom = 1.0
		zoom_duration = 0.0
		zoom_persist = false
		_update_sprite_basis()

func event_hop(duration: float, height: float, repeat: bool) -> void:
	event_hop_elapsed = 0.0
	event_hop_duration = maxf(0.1, duration)
	event_hop_height = maxf(0.0, height)
	event_hop_loop = repeat

func cancel_event_hop() -> void:
	if event_hop_duration > 0.0:
		ground_jump = 0.0
	event_hop_duration = 0.0

func update_actor(dt: float, advance_motion := true) -> void:
	# Static hidden decor does no per-frame work. Keep authored motion, lift
	# and FX running even if an event uses a prop normally reserved for decor.
	if detail_alpha <= 0.0 and path.is_empty() and not is_instance_valid(following) and zoom_duration <= 0.0 and event_hop_duration <= 0.0 and tint_material == null:
		return
	if tint_material != null and fx_pulse:
		_tick_entity_tint(dt)
	if event_hop_duration > 0.0:
		event_hop_elapsed += dt
		if event_hop_elapsed >= event_hop_duration and not event_hop_loop:
			cancel_event_hop()
		else:
			ground_jump = sin(PI * fposmod(event_hop_elapsed, event_hop_duration) / event_hop_duration) * event_hop_height
	if zoom_duration > 0.0:
		zoom_elapsed = minf(zoom_elapsed + dt, zoom_duration)
		event_zoom = lerpf(event_zoom_origin, event_zoom_target, zoom_elapsed / zoom_duration)
		if zoom_elapsed >= zoom_duration:
			zoom_duration = 0.0
		_update_sprite_basis()
	if advance_motion and is_instance_valid(following) and path.is_empty():
		var goal: Variant = following.trail_goal(follow_distance)
		if goal is Vector2:
			position = position.move_toward(goal, dt * follow_speed)
		else:
			var diff := following.position - position
			if diff.length() > follow_distance:
				position += diff.normalized() * minf(diff.length() - follow_distance, dt * follow_speed)
	if advance_motion and not path.is_empty():
		if script_walk.is_valid():
			_tick_script_walk(dt)
		else:
			var speed := Pace.grid_speed(path[0] - position, path_grid, path_speed / Pace.REFERENCE_HZ) if path_grid > 0 else path_speed
			position = position.move_toward(path[0], dt * speed)
			if position.is_equal_approx(path[0]):
				_finish_waypoint()
	if record_trail:
		_record_trail()
	var moved := position - previous
	if absf(moved.x) > 0.03:
		right = moved.x > 0
	previous = position
	if not is_prop:
		if forced_time > 0.0:
			forced_time -= dt
			if forced_time <= 0.000001:
				clear_forced_animation()
		var next := ("run" if roam_running or manual_running else "walk") if moved.length_squared() > 0.004 else authored_idle_pose
		if ground_jump > 0.0:
			next = "jump"
		# An authored move_anim is a pose, not a jump command. The original
		# retains it after arriving until the next action/route replaces it.
		if not path_anim.is_empty() and (scripted_path or (advance_motion and not path.is_empty())):
			next = path_anim
		if (forced_hold or forced_time > 0.0) and not forced_anim.is_empty():
			next = forced_anim
		select_animation(next)
	refresh_height()
	if detail_alpha <= 0.0:
		return
	anim_elapsed += dt
	if not forced_anim.is_empty():
		forced_clock += dt
	if frames.size() > 1:
		var frame := int(anim_elapsed / anim_interval)
		if not forced_anim.is_empty() and not forced_frame_ends.is_empty():
			# Pygame's explicit schedule advances once and holds its last pose
			# even when the ordinary uniform-frame loop flag is enabled.
			frame = frames.size() - 1
			for i in forced_frame_ends.size():
				if forced_clock + 0.000001 < forced_frame_ends[i]:
					frame = mini(i, frame)
					break
		elif not forced_anim.is_empty() and not forced_loop:
			frame = mini(frame, frames.size() - 1)
		draw_frame(frame)


func refresh_height() -> void:
	if is_instance_valid(shadow):
		shadow.scale = Vector2.ONE * clampf(1.0 - ground_jump / 100.0, 0.5, 1.0)
	var at := FieldArt.visual_lift(height_offset + ground_jump, projection_tilt, projection_skew) - _sort_offset()
	if not visual.position.is_equal_approx(at):
		visual.position = at
