extends Node

const FieldArt := preload("res://runtime/field_art.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const Actor := preload("res://runtime/actor.gd")
const Events := preload("res://runtime/events.gd")
const Ui := preload("res://runtime/game_ui.gd")
const Perf := preload("res://runtime/perf_log.gd")
const DebugPanel := preload("res://runtime/debug_panel.gd")
const FieldScreenFx := preload("res://runtime/field_screen_fx.gd")
const CloudShadows := preload("res://runtime/cloud_shadows.gd")
const FieldRoute := preload("res://runtime/field_route.gd")
const Presence := preload("res://runtime/presence_zones.gd")
var field_presence := Presence.new()
const Pace := preload("res://runtime/field_pace.gd")
const Racing := preload("res://runtime/racing.gd")
const Baseball := preload("res://runtime/baseball.gd")
const BaseballRules := preload("res://runtime/baseball_rules.gd")
const Weeding := preload("res://runtime/garden_weeding.gd")
const Fishing := preload("res://runtime/fishing.gd")
const Bullfrog := preload("res://runtime/bullfrog.gd")
const BullfrogArena := preload("res://runtime/bullfrog_arena.gd")
const LotusCross := preload("res://runtime/lotus_cross.gd")
const SwingRide := preload("res://runtime/swing_ride.gd")
const SWING_EMPTY_HANDS_HINT := "물건을 먼저 내려놓자!"
# Authored ZOOM values describe a 640×480 camera; the HUD uses 320×240.
const HUD_SIZE := Vector2i(320, 240)
const CAMERA_REFERENCE := Vector2i(640, 480)
const FIELD_ZOOM := 2.0
const DOUBLE_GROUND_PRESS_MS := 500
const DOUBLE_GROUND_DISTANCE := 18.0
const TAP_RUN_SPEED := Pace.DIRECT_SPEED * 1.8
const GROUND_MARK_MS := 1000
const KIDS := ["summer_k", "dani_k", "igyeong_k", "yuha_k", "hyeon_k", "rockie_k"]
const PARENTS := {"summer_k": "carrot_a", "igyeong_k": "redtilefish_a", "dani_k": "jjanga_a", "yuha_k": "firefly_a", "hyeon_k": "travel_a", "rockie_k": "sugar_a"}
const NEW_POS := Vector2(653, 1360)
const SAVE := "user://jjang-godot-save-v1.json"
var data := Legacy.new()
var vm := Events.new()
var perf := Perf.new()
var last_perf_path := ""
var ui: Ui
var debug_panel: DebugPanel
var view := SubViewport.new()
var output := TextureRect.new()
var world := Node2D.new()
var props := Node2D.new()
var bg := Sprite2D.new()
var clouds := CloudShadows.new()
var ambient := FieldScreenFx.new()
var music := AudioStreamPlayer.new()
var sfx := preload("res://runtime/game_sfx.gd").new()
var music_key := ""
var music_loop := false
var music_fx: Tween
var music_queued: Dictionary = {}
var music_pending_key := ""
var music_event_touched := false
var music_event_persist := false
var music_map_pending := false
var music_level := 0.8
var options_button: Button
var actor_nodes: Array[Actor] = []
var field_art_watch: Array[Actor] = []
var zoom_detail_props: Dictionary = {}
var zoom_detail_alpha := 1.0
const DETAIL_FADE_START := 1.9
const DETAIL_FADE_END := 1.5
var field_backdrop_zones: Array = []
var actors_by_key: Dictionary = {}
var player: Actor
var carried: Actor
var carry_flights: Dictionary = {}
var racing: Racing
var racing_options_were_visible := false
var baseball: Baseball
var baseball_options_were_visible := false
var swing: SwingRide
var swing_source := ""
var swing_options_were_visible := false
var lotus: LotusCross
var lotus_options_were_visible := false
var bullfrog: Bullfrog
var bullfrog_return: Dictionary = {}
var bullfrog_exit_outcome := -1
var weeding: Weeding
var weeding_options_were_visible := false
var weeding_flag := ""
var swing_win_flag := ""
var fishing: Fishing
var hidden_party: Dictionary = {}
var fishing_options_were_visible := false
var fishing_source := ""
var fishing_checkpoint: Dictionary = {}

var shade: Texture2D
var world_map: Dictionary
var walk_mask: Image
var map_id := ""
var blockers: Array[Actor] = []
var blocked_zones: Array[Dictionary] = []
var interaction_speaker: Actor
var approach_actor: Actor
var approach_anchor := Vector2.ZERO
var approach_refreshes := 0
var prior_zones: Dictionary = {}
var save_data: Dictionary = {}
var session: Dictionary = {}
var saved_disk: Dictionary = {}
var intro_followers: Array = []
var save_path := SAVE
var save_revision := 0
var restarting_story := false
var startup_phase := 0
var demo_exiting := false
var selection_pending := false
var new_game_handoff := false
var camera_pos := Vector2.ZERO
var camera_target := ""
var camera_fixed := Vector2.ZERO
var camera_damping := 0.0
var swing_camera_release := 0.0
var swing_camera_foot_y := 0.0
var debug_camera_weight := 1.0
var zoom := FIELD_ZOOM
var zoom_origin := FIELD_ZOOM
var zoom_target := FIELD_ZOOM
var zoom_seconds := 0.0
var zoom_elapsed := 0.0
var shear := 0.0
var shear_goal := 0.0
var tilt := 1.0
var tilt_goal := 1.0
var effect_seconds := 0.0
var last_skew := INF
var last_tilt := INF
var shear_reverse := false
var authored_shear: Dictionary = {}
var authored_tilt: Dictionary = {}
var field_npcs: Array[Actor] = []
var walk_target: Variant = null
var direct_run := false
var last_ground_press := -1
var last_ground_point := Vector2.ZERO
var ground_marker := Node2D.new()
var ground_marker_point := Vector2.ZERO
var ground_marker_ms := -1
var ground_marker_allowed := false
var ground_marker_radius := 6.0
var walk_route: FieldRoute
var walk_points := PackedVector2Array()
var walk_index := 0
var walk_grid := Pace.COARSE_GRID
var route_wait := 0.0
var replan_count := 0
var last_dir := Vector2.RIGHT
var auto_timer := 0.0
var auto_seen: Dictionary = {}
var save_timer := 0.0
var shade_scale := 1.0
var paused := false
var playfield_time := 0.0
var smoke_mode := false
var preview_mode := false

func _ready() -> void:
	_use_inputs()
	var args := OS.get_cmdline_user_args()
	preview_mode = "--preview" in args
	if not data.boot("--source-tree" in args):
		push_error("Missing world_data.json, events.json or char_defs.json.")
		get_tree().quit(2)
		return
	vm.game = self
	vm.finished.connect(_event_ended)
	_make_graphics()
	ui = Ui.new()
	add_child(ui)
	ui.setup(self, data.font())
	ground_marker.z_index = 8
	ground_marker.draw.connect(_draw_ground_marker)
	ui.add_child(ground_marker)
	ground_marker.hide()
	debug_panel = DebugPanel.new()
	ui.add_child(debug_panel)
	debug_panel.setup(self)
	last_perf_path = perf.latest_report()
	ui.copy_log_button.disabled = last_perf_path.is_empty()
	options_button = ui.options_button
	var smoke_path := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not smoke_path.is_empty():
		smoke_mode = true
		save_path = smoke_path
	_load_save()
	var launch_event := ""
	var trigger_preview := preview_mode and "--preview-trigger" in args
	var target_map := ""
	var target_pos: Variant = null
	var stages := PackedStringArray()
	for arg: String in args:
		if arg == "--perf-auto":
			perf.begin()
		elif arg.begins_with("--event="):
			launch_event = arg.trim_prefix("--event=")
		elif arg.begins_with("--map="):
			target_map = arg.trim_prefix("--map=")
		elif arg.begins_with("--at="):
			var coords := arg.trim_prefix("--at=").split(",")
			if coords.size() == 2 and coords[0].is_valid_float() and coords[1].is_valid_float():
				target_pos = Vector2(coords[0].to_float(), coords[1].to_float())
		elif arg.begins_with("--stage="):
			stages.append(arg.trim_prefix("--stage="))
	if preview_mode:
		for stage: String in stages:
			if not stage.contains("="):
				continue
			var assignment := stage.split("=", true, 1)
			var key := assignment[0].strip_edges()
			if not key.is_empty() and key not in ["gamestart", "field_boot_ready", "player_char", "parent_char"]:
				session[key] = vm.literal(assignment[1])
	if trigger_preview and launch_event.is_empty():
		push_error("Event box preview needs an event ID.")
		get_tree().quit(3)
		return
	if not launch_event.is_empty():
		startup_phase = 2
		session["gamestart"] = 2
		var ev: Dictionary = data.event(launch_event)
		var work_map := target_map if not target_map.is_empty() else str(ev.get("work_map", ev.get("map_id", "bg_jjangpu")))
		if not data.maps.has(work_map):
			if trigger_preview and not target_map.is_empty():
				push_error("Unknown event box preview map: " + work_map)
				get_tree().quit(3)
				return
			work_map = "bg_jjangpu"
		var used_map_start := false
		if trigger_preview:
			var box := _preview_event_box(work_map, launch_event)
			if ev.is_empty() or not box.has_area():
				push_error("No linked event box for %s in %s" % [launch_event, work_map])
				get_tree().quit(3)
				return
			# Do not force-start the scene. Use the ordinary field contact,
			# hint and input rules and the preview-only save and session.
			session["field_boot_ready"] = 1
			if target_pos == null:
				target_pos = _preview_walkable_in_box(work_map, box)
				used_map_start = target_pos == null
		if not load_map(work_map, target_pos):
			get_tree().quit(3)
			return
		if used_map_start:
			notify("박스 안에서 걸을 수 있는 위치를 찾지 못해 맵의 기본 위치에서 시작했어요.")
		if not trigger_preview and not vm.start(launch_event):
			push_error("Event not found: " + launch_event)
			get_tree().quit(3)
	elif not load_map("bg_title"):
		get_tree().quit(3)
	else:
		fade_to(1.0, 0.0)
		ui.update_startup_buttons()
		vm.start("ev_intro_scene")

func _preview_event_box(room: String, id: String) -> Rect2:
	var spec: Dictionary = data.maps.get(room, {})
	for zone: Variant in spec.get("event_zones", []):
		if not zone is Dictionary or str(zone.get("event_id", "")).strip_edges() != id:
			continue
		var trigger := str(zone.get("trigger", "contact")).strip_edges()
		if trigger not in ["auto", "contact", "contact_player", "confirm", "contact_confirm", "press_z"]:
			continue
		var raw: Variant = zone.get("rect")
		if not raw is Array or raw.size() != 4:
			continue
		if not raw.all(func(n: Variant) -> bool: return (n is int or n is float) and is_finite(float(n))):
			continue
		var box := _zone_rect(zone)
		if box.has_area():
			return box
	return Rect2()

func _preview_walkable_in_box(room: String, box: Rect2) -> Variant:
	var mask_image := data.mask("images/bg/" + str(data.maps[room].get("mask_img", "")))
	if mask_image == null:
		return null
	var middle := box.get_center()
	if Legacy.terrain_layer(mask_image, middle) >= 0:
		return middle
	# Some touch boxes cover a prop or building and straddle the walk mask.
	# Start on the actual mask inside the box, not inside that obstacle.
	var bounded := box.intersection(Rect2(Vector2.ZERO, Vector2(mask_image.get_size())))
	bounded = bounded.intersection(Rect2(middle - Vector2(64, 64), Vector2(128, 128)))
	var best: Variant = null
	var distance := INF
	for y in range(ceili(bounded.position.y), ceili(bounded.end.y)):
		for x in range(ceili(bounded.position.x), ceili(bounded.end.x)):
			var point := Vector2(x, y)
			var d := middle.distance_squared_to(point)
			if d < distance and Legacy.terrain_layer(mask_image, point) >= 0:
				best = point
				distance = d
	return best

func _exit_tree() -> void:
	if music_fx != null:
		music_fx.kill()
	if is_instance_valid(music):
		music.stop()
		music.stream = null

func _make_graphics() -> void:
	view.size = HUD_SIZE
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.transparent_bg = false
	add_child(view)
	clouds.hide()
	world.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	view.add_child(world)
	bg.centered = false
	bg.z_index = -4096
	world.add_child(bg)
	props.y_sort_enabled = true
	world.add_child(props)
	clouds.z_index = 1000
	world.add_child(clouds)
	clouds.setup(data)
	output.texture = view.get_texture()
	output.position = Vector2.ZERO
	output.size = Vector2(HUD_SIZE)
	output.stretch_mode = TextureRect.STRETCH_SCALE
	output.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	output.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(output)
	add_child(ambient)
	ambient.setup()
	var ellipse := Image.create(24, 8, false, Image.FORMAT_RGBA8)
	for y in ellipse.get_height():
		for x in ellipse.get_width():
			var n := Vector2((x - 11.5) / 11.5, (y - 3.5) / 3.5)
			if n.length_squared() <= 1.0:
				ellipse.set_pixel(x, y, Color.WHITE)
	shade = ImageTexture.create_from_image(ellipse)
	add_child(sfx)
	sfx.setup(data)
	add_child(music)
	music.finished.connect(_music_finished)

func _use_inputs() -> void:
	_bind("go_left", [KEY_LEFT, KEY_A], [JOY_BUTTON_DPAD_LEFT])
	_bind("go_right", [KEY_RIGHT, KEY_D], [JOY_BUTTON_DPAD_RIGHT])
	_bind("go_up", [KEY_UP, KEY_W], [JOY_BUTTON_DPAD_UP])
	_bind("go_down", [KEY_DOWN, KEY_S], [JOY_BUTTON_DPAD_DOWN])
	_bind("confirm", [KEY_ENTER, KEY_Z], [JOY_BUTTON_A])
	_bind("jump", [KEY_SPACE, KEY_X], [JOY_BUTTON_B])
	_bind("menu", [KEY_ESCAPE], [JOY_BUTTON_START])
	_bind("debug_panel", [KEY_F3], [JOY_BUTTON_BACK])

func _bind(action: String, keys: Array, buttons: Array) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	for key: Key in keys:
		var e := InputEventKey.new()
		e.physical_keycode = key
		InputMap.action_add_event(action, e)
	for index: JoyButton in buttons:
		var e := InputEventJoypadButton.new()
		e.button_index = index
		InputMap.action_add_event(action, e)

func load_map(id: String, at: Variant = null, direction: String = "") -> bool:
	if not data.maps.has(id):
		push_warning("Unknown map: " + id)
		return false
	var spec: Dictionary = data.maps[id]
	var tex := data.texture("images/bg/" + str(spec.get("bg_img", "")))
	var mask_image := data.mask("images/bg/" + str(spec.get("mask_img", "")))
	if tex == null or mask_image == null:
		push_warning("Map art or mask unavailable: " + id)
		return false
	if is_instance_valid(weeding):
		_close_weeding()
	if is_instance_valid(fishing):
		_close_fishing()
	if is_instance_valid(bullfrog):
		_close_bullfrog()
	if is_instance_valid(lotus):
		if lotus.active():
			lotus.end()
			_restore_activity_party()
			ui.lotus_exit.hide()
		lotus.hide()
		lotus.queue_free()
		lotus = null
	if is_instance_valid(baseball):
		_close_baseball()
	if is_instance_valid(racing):
		_close_racing()
	if is_instance_valid(swing):
		if swing.active():
			swing.end()
			_restore_activity_party()
			ui.set_swing(false, "")
		swing.hide()
		swing.queue_free()
		swing = null
		swing_source = ""
	field_presence.clear(self)
	interaction_speaker = null
	ui.set_field_hints([])
	var player_skin := str(save_data.get("player_char", "summer_k"))
	if is_instance_valid(player):
		player_skin = player.actor_id
	for node: Node in props.get_children():
		props.remove_child(node)
		node.queue_free()
	actor_nodes.clear()
	field_npcs.clear()
	appearance_jobs.clear()
	morph_jobs.clear()
	field_art_watch.clear()
	zoom_detail_props.clear()
	actors_by_key.clear()
	blockers.clear()
	blocked_zones.clear()
	prior_zones.clear()
	carried = null
	carry_flights.clear()
	_clear_walk_route()
	_clear_ground_feedback()
	map_id = id
	world_map = spec
	field_presence.load_zones(spec.get("presence_zones", []))
	field_backdrop_zones = spec.get("bg_zones", [])
	for zone: Dictionary in spec.get("event_zones", []):
		if zone.get("block") is Dictionary:
			blocked_zones.append(zone)
	walk_mask = mask_image
	bg.texture = tex
	var default_at: Vector2 = Legacy.vec(spec.get("start_pos"), NEW_POS)
	var pos: Vector2 = at if at is Vector2 else Legacy.vec(at, default_at)
	player = _spawn(player_skin, "player", pos, {}, false)
	_ground_player_at(pos)
	player.set_dir(direction)
	for entry: Dictionary in spec.get("objects", []):
		_map_entity(entry, true)
	for entry: Dictionary in spec.get("npcs", []):
		_map_entity(entry, false)
	camera_target = "player"
	camera_pos = pos
	swing_camera_release = 0.0
	swing_camera_foot_y = pos.y
	_restore_props(id)
	_restore_followers(startup_phase == 2)
	if spec.get("lotus_cross") is Dictionary:
		var bridge := LotusCross.new()
		if bridge.setup(data, spec["lotus_cross"]):
			bridge.z_index = -1
			world.add_child(bridge)
			bridge.sound_requested.connect(play_sfx)
			lotus = bridge
		else:
			bridge.free()
	if id == "bg_jjangpu":
		var ride := SwingRide.new()
		if ride.setup(self):
			ride.z_index = -1
			world.add_child(ride)
			swing = ride
		else:
			ride.free()
	var field: Dictionary = spec.get("field", {})
	authored_shear.clear()
	authored_tilt.clear()
	shear_reverse = FieldArt.on(field.get("reverse_tilt", false))
	shear_goal = FieldArt.DEFAULT_SHEAR if FieldArt.on(field.get("shear_on", false)) else 0.0
	tilt_goal = FieldArt.DEFAULT_TILT if FieldArt.on(field.get("tilt_on", false)) else 1.0
	shear = shear_goal
	tilt = tilt_goal
	clouds.clear()
	ambient.clear()
	var effects: Variant = field.get("screen_fx", {})
	if effects is Dictionary:
		for kind: String in effects:
			if effects[kind] is Dictionary:
				var config: Dictionary = effects[kind].duplicate()
				config["kind"] = kind
				screen_fx(config)
	if startup_phase == 2:
		if vm.active():
			music_map_pending = true
		else:
			_map_music(false)
	ui.map_changed()
	_project_world()
	return true

func _map_entity(entry: Dictionary, prop: bool) -> void:
	if not vm.test_condition(entry.get("spawn_when", "")):
		return
	var id := str(entry.get("name", ""))
	if id.is_empty():
		return
	var inherited: Dictionary = (data.objects if prop else data.characters).get(id, {}).duplicate(true)
	var inherited_interact: Variant = inherited.get("interact", {})
	var instance_interact: Variant = entry.get("interact", {})
	inherited.merge(entry, true)
	if inherited_interact is Dictionary and instance_interact is Dictionary:
		var merged: Dictionary = inherited_interact.duplicate()
		merged.merge(instance_interact, true)
		inherited["interact"] = merged
	var t := Legacy.vec(entry.get("pos"))
	var key := str(entry.get("instance_id", "%s@%s_%s" % [id, int(t.x), int(t.y)]))
	if actors_by_key.has(key):
		key += ":%d" % actor_nodes.size()
	var actor := _spawn(id, key, t, inherited, prop)
	if prop and inherited.get("collision", false):
		blockers.append(actor)

func _spawn(id: String, key: String, at: Vector2, entry: Dictionary, prop: bool) -> Actor:
	var actor := Actor.new()
	actor.setup(id, key, at, entry, data, prop, shade)
	props.add_child(actor)
	actor_nodes.append(actor)
	if not prop and key != "player":
		field_npcs.append(actor)
	if key != "player":
		var backdrop := FieldArt.backdrop_zone(at, field_backdrop_zones)
		if not backdrop.is_empty():
			actor.set_art_zone(backdrop)
		if actor.backdrop_art or actor.sprite_hide_player:
			field_art_watch.append(actor)
	if is_finite(last_skew) and is_finite(last_tilt):
		actor.set_projection(last_skew, last_tilt)
	actors_by_key[key] = actor
	_register_zoom_detail(actor)
	return actor

func _register_zoom_detail(actor: Actor) -> void:
	if actor.accepts_zoom_detail():
		zoom_detail_props[actor] = true
		actor.set_detail_alpha(1.0 if actor == carried or carry_flights.has(actor) else zoom_detail_alpha)
	elif zoom_detail_props.erase(actor):
		actor.set_detail_alpha(1.0)

func _update_zoom_detail(camera_zoom: float) -> void:
	var opacity := smoothstep(DETAIL_FADE_END, DETAIL_FADE_START, camera_zoom)
	if opacity == zoom_detail_alpha:
		return
	zoom_detail_alpha = opacity
	for actor: Actor in zoom_detail_props:
		if actor != carried and not carry_flights.has(actor):
			actor.set_detail_alpha(opacity)

func _remove_actor(actor: Actor) -> void:
	if approach_actor == actor:
		_clear_walk_route()
	if interaction_speaker == actor:
		interaction_speaker = null
	if carried == actor:
		carried = null
	carry_flights.erase(actor)
	if actor == player:
		player.visible = false
		return
	actors_by_key.erase(actor.instance_key)
	actor_nodes.erase(actor)
	field_npcs.erase(actor)
	field_art_watch.erase(actor)
	zoom_detail_props.erase(actor)
	blockers.erase(actor)
	actor.queue_free()

func _resolve(key: String) -> String:
	if key == "player_parent":
		return str(save_data.get("parent_char", "carrot_a"))
	if key.ends_with("_parent"):
		return str(PARENTS.get(_resolve(key.trim_suffix("_parent")), key))
	if key.begins_with("ally") and key.substr(4).is_valid_int():
		var other := KIDS.duplicate()
		other.erase(str(save_data.get("player_char", KIDS[0])))
		var index := key.substr(4).to_int() - 1
		if index >= 0 and index < other.size():
			return str(other[index])
	return key

func _actor_tokens(raw: Variant) -> PackedStringArray:
	var found := PackedStringArray()
	if raw is Array:
		for part in raw:
			found.append_array(_actor_tokens(part))
	elif raw != null:
		found = str(raw).replace(";", ",").split(",", false)
	return found

func actor_list(targets: Variant) -> Array[Actor]:
	var found: Array[Actor] = []
	for raw: String in _actor_tokens(targets):
		var token := raw.strip_edges()
		if token.to_lower() in ["all_npcs", "allnpc", "all_npc", "*npcs"]:
			for member: Actor in field_npcs:
				if not found.has(member):
					found.append(member)
			continue
		var key := _resolve(token)
		if actors_by_key.has(key):
			var exact: Actor = actors_by_key[key]
			# A named PLACE tracks a stable save key, but CHANGE replaces its
			# old event name. Explicit map instance IDs remain addressable.
			if exact.actor_id == key or exact.authored.get("_renamed_key", "") != key or key == "player":
				if not found.has(exact):
					found.append(exact)
				continue
		var nearest: Actor
		var dist := INF
		for candidate: Actor in actor_nodes:
			if candidate.actor_id == key:
				var test_dist := player.position.distance_squared_to(candidate.position)
				if test_dist < dist:
					dist = test_dist
					nearest = candidate
		if nearest != null and not found.has(nearest):
			found.append(nearest)
	return found

func waypoints(raw: Variant) -> PackedVector2Array:
	var points := PackedVector2Array()
	if raw is Array and not raw.is_empty():
		if raw[0] is Array:
			for entry in raw:
				points.append(Legacy.vec(entry))
		elif raw.size() > 1:
			points.append(Legacy.vec(raw))
	return points

var appearance_jobs: Array[Dictionary] = []
var morph_jobs: Array[Dictionary] = []

func update_placement(dt: float) -> void:
	# Use the same clock as the CHANGE step so art reaches full opacity
	# before the next line of dialogue, even on a slow display frame.
	for index in range(morph_jobs.size() - 1, -1, -1):
		var job: Dictionary = morph_jobs[index]
		var actor: Actor = job["actor"]
		var ghost: Sprite2D = job["ghost"]
		if not is_instance_valid(actor) or actor.is_queued_for_deletion():
			morph_jobs.remove_at(index)
			continue
		job["elapsed"] = float(job["elapsed"]) + dt
		var ratio := clampf((float(job["elapsed"]) + 0.00001) / float(job["duration"]), 0.0, 1.0)
		actor.visual.modulate.a = float(job["incoming_alpha"]) * ratio
		ghost.modulate.a = float(job["outgoing_alpha"]) * (1.0 - ratio)
		if ratio >= 1.0:
			ghost.hide()
			ghost.queue_free()
			morph_jobs.remove_at(index)
	for index in range(appearance_jobs.size() - 1, -1, -1):
		var job: Dictionary = appearance_jobs[index]
		var actor: Actor = job["actor"]
		if not is_instance_valid(actor) or actor.is_queued_for_deletion():
			appearance_jobs.remove_at(index)
			continue
		job["elapsed"] = float(job["elapsed"]) + dt
		var ratio := clampf((float(job["elapsed"]) + 0.00001) / float(job["duration"]), 0.0, 1.0)
		actor.modulate.a = lerpf(job["from"], job["to"], ratio)
		if ratio >= 1.0:
			appearance_jobs.remove_at(index)
			if job["remove"]:
				_remove_actor(actor)

func _fade_placement(actor: Actor, duration: float, remove: bool) -> void:
	if not remove:
		actor.modulate.a = 0.0
	appearance_jobs.append({"actor": actor, "elapsed": 0.0, "duration": duration, "remove": remove,
		"from": actor.modulate.a, "to": 0.0 if remove else 1.0})

func place(step: Dictionary) -> float:
	var fade_time := maxf(0.05, float(step.get("appear_sec", 0.85))) if str(step.get("appear", "")).to_lower() == "fade" else 0.0
	var used_fade := false
	var entries := str(step.get("target", step.get("name", ""))).replace(";", ",").split(",", false)
	if str(step.get("action", "")).to_lower() == "remove":
		for actor: Actor in actor_list(",".join(entries)):
			if actor.authored.get("_port_persist", false) or step.get("persist", false):
				_track_prop(actor, true)
			if fade_time > 0.0 and actor.visible:
				_fade_placement(actor, fade_time, true)
				used_fade = true
			else:
				_remove_actor(actor)
		return fade_time if used_fade else 0.0
	var slot := 0
	# A scripted extra can reuse an existing character's art without
	# repositioning or deleting a real actor that uses the same definition.
	var alias := str(step.get("instance_id", "")).strip_edges() if entries.size() == 1 else ""
	if alias == "player":
		alias = ""
	for raw: String in entries:
		var key := _resolve(raw.strip_edges())
		var matches: Array[Actor] = []
		if alias.is_empty():
			matches = actor_list(key)
		elif actors_by_key.has(alias):
			matches.append(actors_by_key[alias])
		var at: Vector2 = Legacy.vec(step.get("pos"), player.position) + Events.formation_offset(step, slot, entries.size())
		slot += 1
		var actor: Actor
		if not matches.is_empty():
			actor = matches[0]
		elif data.characters.has(key) or data.objects.has(key):
			var prop := not data.characters.has(key)
			var source: Dictionary = (data.objects if prop else data.characters).get(key, {}).duplicate(true)
			actor = _spawn(key, key if alias.is_empty() else alias, at, source, prop)
			if prop and source.get("collision", false):
				blockers.append(actor)
		if actor == null:
			continue
		if step.has("pos"):
			actor.position = at
			actor.previous = at
			actor.origin = at
			actor.clear_motion()
		if actor != player and step.has("behavior"):
			actor.set_ambient_behavior(step["behavior"])
		actor.visible = on(step.get("visible", true))
		actor.modulate.a = 1.0
		if actor.visible and fade_time > 0.0:
			_fade_placement(actor, fade_time, false)
			used_fade = true
		if step.has("dir"):
			actor.clear_motion()
			var facing := str(step["dir"]).to_lower()
			actor.set_dir(("right" if player.position.x >= actor.position.x else "left") if facing == "player" else facing)
		if step.has("zoom"):
			actor.set_base_zoom(float(step["zoom"]))
		if step.has("height"):
			actor.height_offset = float(step["height"])
			actor.refresh_height()
		_apply_actor_art(actor, step)
		if step.has("ysort"):
			actor.set_sort_mode(step["ysort"])
		if step.has("layer"):
			actor.z_index = clampi(int(step["layer"]), -100, 100)
		if actor != player and step.get("persist", false) and startup_phase == 2:
			actor.authored["_port_persist"] = true
			_track_prop(actor, false)
	_restore_followers(false)
	return fade_time if used_fade else 0.0

func _apply_actor_art(actor: Actor, step: Dictionary) -> void:
	if step.has("draw_front"):
		actor.set_draw_front(FieldArt.on(step["draw_front"]))
	if step.has("hide_feet_shadow"):
		actor.set_feet_shadow_hidden(FieldArt.on(step["hide_feet_shadow"]))
	if step.has("sprite_tilt") and step["sprite_tilt"] != null:
		actor.set_sprite_tilt(FieldArt.sprite_tilt(step))

func _track_prop(actor: Actor, removed: bool) -> void:
	var maps_saved: Dictionary = save_data.get("placed_by_map", {})
	if not maps_saved.has(map_id):
		maps_saved[map_id] = {}
	var scene_save: Dictionary = maps_saved[map_id]
	scene_save[actor.instance_key] = {"id": actor.actor_id, "pos": [actor.position.x, actor.position.y],
		"prop": actor.is_prop, "removed": removed, "layer": actor.z_index,
		"height": actor.height_offset, "zoom": actor.base_zoom, "dir": "right" if actor.right else "left",
		"ysort": "visual" if actor.y_sort_enabled else "ground",
		"hide_feet_shadow": actor.hide_feet_shadow, "draw_front": actor.draw_front, "sprite_tilt": actor.sprite_upright, "entity_fx": actor.persisted_fx.duplicate(), "renamed_key": actor.authored.get("_renamed_key", "")}
	save_data["placed_by_map"] = maps_saved

func _restore_props(id: String) -> void:
	var maps_saved: Dictionary = save_data.get("placed_by_map", {})
	var entries: Dictionary = maps_saved.get(id, {})
	for key in entries:
		var entry: Dictionary = entries[key]
		var actor: Actor = actors_by_key.get(key)
		if entry.get("removed", false):
			if actor != null:
				_remove_actor(actor)
			continue
		var restored_pos := Legacy.vec(entry.get("pos"), player.position)
		if actor == null:
			var prop := bool(entry.get("prop", true))
			var actor_id := str(entry.get("id", ""))
			var definitions := data.objects if prop else data.characters
			if not definitions.has(actor_id):
				continue
			var definition: Dictionary = definitions[actor_id].duplicate(true)
			actor = _spawn(actor_id, str(key), restored_pos, definition, prop)
			if prop and definition.get("collision", false):
				blockers.append(actor)
		var appearance := str(entry.get("id", actor.actor_id))
		if actor.actor_id != appearance:
			_replace_actor_skin(actor, appearance)
		actor.position = restored_pos
		actor.previous = restored_pos
		actor.height_offset = float(entry.get("height", 0))
		_apply_actor_art(actor, entry)
		if entry.has("ysort"):
			actor.set_sort_mode(entry["ysort"])
		actor.set_base_zoom(float(entry.get("zoom", actor.base_zoom)))
		actor.z_index = clampi(int(entry.get("layer", 0)), -100, 100)
		actor.set_dir(str(entry.get("dir", "left")))
		actor.authored["_port_persist"] = true
		actor.authored["_renamed_key"] = str(entry.get("renamed_key", ""))
		var effect: Dictionary = entry.get("entity_fx", {})
		if not effect.is_empty():
			actor.set_entity_fx(effect, true)

# FOLLOW_START and FOLLOW_STOP own the roster. PLACE remove hides a scene
# actor without changing who travels with the player or appears after reload.
func _followers() -> Array:
	if startup_phase != 2:
		return intro_followers
	var rows: Variant = save_data.get("event_followers")
	if not rows is Array:
		save_data["event_followers"] = []
	return save_data["event_followers"]

func _follow_targets(raw: Variant) -> PackedStringArray:
	var values := PackedStringArray(raw) if raw is Array else str(raw).replace(";", ",").split(",", false)
	var targets := PackedStringArray()
	for value in values:
		var key := value.strip_edges()
		if key.is_empty():
			continue
		if key.to_lower() in ["all_npcs", "all_npc", "npcs", "npc_all", "전체npc", "전체 npc"]:
			for actor in actor_nodes:
				if actor != player and not actor.is_prop and not targets.has(actor.actor_id):
					targets.append(actor.actor_id)
		else:
			key = _resolve(key)
			if not targets.has(key):
				targets.append(key)
	return targets

func follow(step: Dictionary, enabled: bool) -> void:
	var leader := _resolve(str(step.get("leader", step.get("follow", "player"))).strip_edges())
	var raw: Variant = step.get("follower", step.get("target", ""))
	var names := _follow_targets(raw)
	var roster := _followers()
	if not enabled and (names.is_empty() or str(raw).strip_edges().to_lower() in ["all_npcs", "all_npc", "npcs", "npc_all", "전체npc", "전체 npc"]):
		roster.clear()
	else:
		for key in names:
			for i in range(roster.size() - 1, -1, -1):
				if roster[i] is Dictionary and roster[i].get("follower") == key:
					roster.remove_at(i)
			if enabled and key != leader and key != "player" and not leader.is_empty():
				roster.append({"follower": key, "leader": leader, "dist": maxf(1.0, float(step.get("dist", 40.0))),
					"speed": maxf(0.01, float(step.get("speed", 1.0)))})
				for actor in actor_list(key):
					actor.clear_motion()
	_restore_followers(false)

func _restore_followers(place_near_player: bool) -> void:
	for actor: Actor in actor_nodes:
		actor.following = null
		actor.record_trail = false
	var slots := {}
	for row in _followers():
		if not row is Dictionary:
			continue
		var key := str(row.get("follower", ""))
		var leader_key := str(row.get("leader", "player"))
		var leaders := actor_list(leader_key)
		if key.is_empty() or leaders.is_empty():
			continue
		var leader := leaders[0]
		var slot := int(slots.get(leader_key, 0))
		slots[leader_key] = slot + 1
		var matches := actor_list(key)
		var actor: Actor = null if matches.is_empty() else matches[0]
		if place_near_player and leader == player:
			var at := _party_spawn(slot)
			if actor == null and (data.characters.has(key) or data.objects.has(key)):
				var prop := not data.characters.has(key)
				var source: Dictionary = (data.objects if prop else data.characters)[key].duplicate(true)
				actor = _spawn(key, key, at, source, prop)
			if is_instance_valid(actor) and actor != player:
				actor.clear_motion()
				actor.position = at
				actor.previous = at
				actor.visible = true
		if not is_instance_valid(actor) or actor == leader or actor == player:
			continue
		actor.following = leader
		actor.follow_distance = float(row.get("dist", 40.0)) + 18.0 * slot
		actor.follow_speed = Pace.DIRECT_SPEED * float(row.get("speed", 1.0))
		leader.record_trail = true
	for actor: Actor in actor_nodes:
		if not actor.record_trail and not actor.trail.is_empty():
			actor.trail.clear()

func _party_spawn(slot: int) -> Vector2:
	var side := -1.0 if player.right else 1.0
	var spacing := 15.0 + 8.0 * (slot / 2)
	for candidate: Vector2 in [Vector2(side * spacing, -10.0 if slot % 2 == 0 else 10.0),
			Vector2(-side * spacing, 0.0), Vector2(0.0, 14.0), Vector2(0.0, -14.0)]:
		if _walkable(player.position + candidate):
			return player.position + candidate
	return player.position

func tune(step: Dictionary) -> void:
	for actor: Actor in actor_list(str(step.get("target", "player"))):
		if step.has("visible"):
			actor.visible = on(step["visible"])
		if step.has("alpha"):
			actor.modulate.a = clampf(float(step["alpha"]) / 255.0, 0.0, 1.0)
		if step.has("height"):
			actor.height_offset = float(step["height"])
			actor.refresh_height()
		_apply_actor_art(actor, step)
		if step.has("ysort"):
			actor.set_sort_mode(step["ysort"])
		if step.has("layer"):
			actor.z_index = clampi(int(step["layer"]), -100, 100)

func _replace_actor_skin(actor: Actor, id: String) -> bool:
	if actor == player:
		if not data.characters.has(id):
			return false
		actor.change_skin(id)
		return true
	var to_prop: bool = data.objects.has(id)
	if not to_prop and not data.characters.has(id):
		return false
	var defs: Dictionary = data.objects if to_prop else data.characters
	var definition: Dictionary = defs[id].duplicate(true)
	if actor.instance_key == actor.actor_id or actor.authored.has("_renamed_key"):
		definition["_renamed_key"] = actor.instance_key
	actor.retarget(id, definition, to_prop, shade)
	if to_prop:
		field_npcs.erase(actor)
	elif not field_npcs.has(actor):
		field_npcs.append(actor)
	_register_zoom_detail(actor)
	blockers.erase(actor)
	if to_prop and on(actor.authored.get("collision", false)):
		blockers.append(actor)
	return true

func change_event_actor(step: Dictionary) -> float:
	var targets := str(step.get("target", step.get("from", ""))).strip_edges()
	var id := str(step.get("to", step.get("new_name", step.get("name", "")))).strip_edges()
	var selected := actor_list(targets)
	if is_instance_valid(carried) and targets in ["", "held", "@held", "player.held", "hand"]:
		selected = [carried]
	var seconds := maxf(0.0, float(step.get("speed", step.get("fade", 0.0)))) if selected.size() == 1 else 0.0
	var changed := false
	for actor: Actor in selected:
		var ghost: Sprite2D
		if seconds > 0.0 and actor.visual.texture != null:
			ghost = actor.visual.duplicate() as Sprite2D
		var pouring := actor.actor_id == "wateringcan2" and id == "wateringcan3"
		if not _replace_actor_skin(actor, id):
			if ghost != null:
				ghost.free()
			continue
		changed = true
		if pouring:
			play_sfx("pour")
		if actor != player and on(step.get("persist", false)) and startup_phase == 2:
			actor.authored["_port_persist"] = true
			_track_prop(actor, false)
		if ghost != null:
			actor.visual.get_parent().add_child(ghost)
			morph_jobs.append({"actor": actor, "ghost": ghost, "elapsed": 0.0, "duration": seconds,
				"incoming_alpha": actor.visual.modulate.a, "outgoing_alpha": ghost.modulate.a})
			actor.visual.modulate.a = 0.0
	return seconds if changed else 0.0

func _carry_anchor(facing_right: bool) -> Vector2:
	return player.position + Vector2(12.0 if facing_right else -12.0, -6.0)

func carry(step: Dictionary) -> Actor:
	var holder := str(step.get("holder", step.get("who", "player"))).strip_edges()
	if not holder.is_empty() and holder != "player":
		return null
	var action := str(step.get("action", step.get("mode", ""))).strip_edges().to_lower()
	var target := str(step.get("target", step.get("name", step.get("item", "")))).strip_edges()
	if action in ["pick", "take", "grab", "hold", "get", "pickup", "pick_up", "들기"]:
		if target.is_empty() or is_instance_valid(carried):
			return null
		for item: Actor in actor_list(target):
			var definition: Dictionary = data.objects.get(item.actor_id, {})
			if not item.is_prop or not FieldArt.on(definition.get("is_holdable", false)) or carry_flights.has(item):
				continue
			item.clear_motion()
			item.visible = true
			item.set_detail_alpha(1.0)
			carry_flights[item] = {"pick": true, "right": player.right}
			carried = item
			return item
	elif action in ["put", "drop", "place", "release", "putdown", "put_down", "drop_down", "놓기", "내려놓기"]:
		if not is_instance_valid(carried):
			return null
		var dest := player.position
		if step.has("pos"):
			var raw: Variant = step["pos"]
			if not raw is Array or raw.size() < 2 or not str(raw[0]).is_valid_float() or not str(raw[1]).is_valid_float():
				return null
			dest = Vector2(float(raw[0]), float(raw[1]))
			if not dest.is_finite():
				return null
		elif not target.is_empty():
			# The authored story uses world positions; a named slot is not a
			# world drop and must not silently consume the held object.
			return null
		var item := carried
		item.visual.flip_h = false
		item.ground_jump = 0.0
		carry_flights[item] = {"pick": false, "destination": dest}
		carried = null
		return item
	return null

func _update_carry(dt: float) -> void:
	if not carry_flights.is_empty():
		# Original FieldItem moves 20% closer every 1/60s, snapping inside 2px.
		var blend := 1.0 - pow(0.8, dt * Pace.REFERENCE_HZ)
		for item: Actor in carry_flights.keys():
			var job: Dictionary = carry_flights[item]
			var picking: bool = job["pick"]
			var goal: Vector2 = _carry_anchor(job["right"]) if picking else job["destination"]
			item.position = item.position.lerp(goal, blend)
			if item.position.distance_to(goal) < 2.0:
				item.position = goal
				carry_flights.erase(item)
				if not picking:
					play_sfx("item_place")
					item.set_detail_alpha(zoom_detail_alpha if zoom_detail_props.has(item) else 1.0)
				else:
					play_sfx("item_pickup")
			item.origin = item.position
			item.previous = item.position
			item.refresh_height()
	if is_instance_valid(carried) and not carry_flights.has(carried):
		carried.position = _carry_anchor(player.right)
		carried.origin = carried.position
		carried.previous = carried.position
		carried.visual.flip_h = player.right
		carried.ground_jump = player.ground_jump
		carried.refresh_height()

func animation_step(step: Dictionary) -> float:
	var id := str(step.get("name", ""))
	if str(step.get("type", "")).to_upper() == "ANIM_ONCE":
		if id.is_empty():
			return 0.0
		var info: Dictionary = data.objects.get(id, {})
		var frames: Array[Texture2D] = data.object_frames(info)
		if frames.is_empty():
			frames = data.frames_in("images/event/" + id)
		if frames.is_empty():
			return 0.0
		if id == "splash01":
			play_sfx("splash") # Once, regardless of how many sprites land.
		var positions := waypoints(step.get("pos"))
		if positions.is_empty():
			positions.append(player.position)
		var interval := Pace.effect_anim_seconds(info, step)
		var lifetime := interval * frames.size()
		for at: Vector2 in positions:
			var effect := _spawn(id, "__effect_%d_%d" % [Time.get_ticks_usec(), actor_nodes.size()], at, {"draw_front": step.get("draw_front", false)}, true)
			effect.frames = frames
			effect.anim_interval = interval
			effect.draw_frame(0)
			effect.set_projection(last_skew, last_tilt)
			create_tween().bind_node(effect).tween_callback(_remove_actor.bind(effect)).set_delay(lifetime)
		return lifetime if on(step.get("wait", true)) else 0.0
	var name := str(step.get("name", step.get("anim", step.get("state", step.get("action", ""))))).strip_edges().to_lower()
	if name.is_empty():
		return 0.0
	var hold := str(step.get("mode", "once")).strip_edges().to_lower() == "hold"
	var spans := _action_frame_seconds(step.get("frame_sec", data.bullfrog_defaults.get("falldown_frame_sec") if name == "falldown" else null))
	var total := 0.0
	for span: float in spans:
		total += span
	var duration := maxf(0.05, FieldArt.number(step.get("val", step.get("duration")), total if total > 0.0 else 1.0))
	var ends := PackedFloat64Array()
	var end := 0.0
	for span: float in spans:
		end += span * (duration / total if not hold else 1.0)
		ends.append(end)
	var loop := on(step.get("loop", hold and name != "falldown"))
	var release_stop := str(step.get("release", "stop" if name == "falldown" else "idle")).strip_edges().to_lower() == "stop"
	var dir := str(step.get("dir", step.get("face", ""))).strip_edges().to_lower()
	var applied := false
	for actor: Actor in actor_list(str(step.get("target", "player"))):
		actor.clear_motion()
		actor.cancel_event_hop()
		actor.start_forced_animation(name, duration, hold, loop, release_stop, ends, dir)
		if name in ["jump", "hop"]:
			actor.event_hop(duration, float(step.get("height", 50.0)), hold and loop)
		applied = true
	return duration if applied and not hold and on(step.get("wait", true)) else 0.0

func _action_frame_seconds(raw: Variant) -> PackedFloat64Array:
	var result := PackedFloat64Array()
	if raw is String:
		raw = str(raw).split(",", false)
	if not raw is Array and not raw is PackedStringArray:
		return result
	for item: Variant in raw:
		var seconds := FieldArt.number(item, -INF)
		if not is_finite(seconds):
			return PackedFloat64Array()
		result.append(maxf(0.01, seconds))
	return result

func _tick_ambient_npc(actor: Actor, dt: float) -> void:
	if actor.roam_mode not in ["wander", "randomplay"] or actor == player or actor.is_prop or not actor.visible or is_instance_valid(actor.following):
		return
	actor.roam_clock = maxf(0.0, actor.roam_clock - dt)
	if actor.roam_clock > 0.0 or not actor.path.is_empty() or actor.forced_hold or actor.forced_time > 0.0 or actor.event_hop_duration > 0.0:
		return
	# Cutscene directives and activity-owned actors take priority over ambient movement.
	if actor.position.distance_squared_to(camera_pos) > 450.0 * 450.0:
		return
	var play := actor.roam_mode == "randomplay"
	var action := randf() if play else 0.33
	actor.roam_running = false
	actor.roam_clock = randf_range(maxf(0.5, actor.roam_interval * 0.5), actor.roam_interval + 0.9) if play else actor.roam_interval
	if action < 0.28:
		actor.right = randf() < 0.5
		actor.roam_clock = randf_range(0.7, 2.4)
		return
	var hop := action >= 0.86
	var duration := randf_range(0.30, 0.52)
	# An authored market NPC starts on the transparent edge of the walk mask.
	# Recover to a nearby valid foot position before testing straight segments.
	if not _walkable(actor.position):
		var anchor: Variant = null
		for r in range(2, 19, 2):
			for i in 16:
				var foot := actor.position + Vector2.from_angle(TAU * i / 16.0) * r
				if _walkable(foot):
					anchor = foot
					break
			if anchor != null:
				break
		if anchor == null:
			return
		actor.position = anchor
		actor.previous = anchor
	var roam_walk := _field_walkable.bind(actor)
	for _attempt in 10:
		var target := actor.origin + Vector2.from_angle(randf() * TAU) * actor.roam_radius * sqrt(randf())
		if hop:
			target = actor.position + Vector2.from_angle(randf() * TAU) * randf_range(6.0, 20.0)
		var length := actor.position.distance_to(target)
		if length < 5.0 or target.distance_to(actor.origin) > actor.roam_radius or not FieldRoute.is_clear(actor.position, target, roam_walk):
			continue
		actor.roam_running = action >= 0.62 and not hop
		actor.motion(PackedVector2Array([target]), length / duration if hop else (112.0 if actor.roam_running else 56.0))
		actor.ambient_path = true
		if hop:
			actor.event_hop(duration, randf_range(24.0, 42.0), false)
		return

func _walkable(at: Vector2, cross_actor := true) -> bool:
	return _walkable_in_layer(at, Legacy.terrain_layer(walk_mask, at), cross_actor)

func _walkable_in_layer(at: Vector2, layer: int, cross_actor: bool) -> bool:
	if layer < 0:
		return false
	if cross_actor:
		for zone: Dictionary in blocked_zones:
			if _zone_rect(zone).has_point(at):
				var block: Dictionary = zone["block"]
				var value := JSON.stringify(block.get("val"))
				if vm.test_condition("%s %s %s" % [block.get("var", ""), block.get("op", "=="), value]):
					return false
		for b: Actor in blockers:
			if b == carried or carry_flights.has(b) or not b.visible or b.z_index != layer:
				continue
			var width := 8.0 if b.visual.texture == null else maxf(2.0, b.visual.texture.get_width() * 0.5 - 2.0)
			var d := at - b.position
			if absf(d.x) < width and d.y > -8.0 and d.y < 1.0:
				return false
	return true

func _npc_blocker(at: Vector2, layer: int, mover: Actor = null) -> Actor:
	for npc: Actor in field_npcs:
		if npc == mover or npc.z_index != layer:
			continue
		# The legacy walk probe uses the runtime NPC list, not sprite opacity.
		var delta := at - npc.position
		if absf(delta.x) < 10.0 and delta.y > -8.0 and delta.y < 1.0:
			return npc
	return null

func _field_walkable(at: Vector2, mover: Actor = null) -> bool:
	var layer := Legacy.terrain_layer(walk_mask, at)
	return _walkable_in_layer(at, layer, true) and _npc_blocker(at, layer, mover) == null

func _leave_npc_overlap(distance: float) -> bool:
	# A follower can step into the stationary player. Like Pygame, allow
	# an outward step while walking, not an idle push or a teleport.
	var at := player.position
	var layer := Legacy.terrain_layer(walk_mask, at)
	if layer < 0:
		return false
	var blocker := _npc_blocker(at, layer)
	if blocker == null:
		return false
	var offset := at - blocker.position
	var direction := offset.normalized() if offset.length_squared() > 0.0001 else Vector2.LEFT
	for angle: float in [0.0, 0.6, -0.6, 1.2, -1.2, PI]:
		var step := direction.rotated(angle) * distance
		var next := at + step
		var next_layer := Legacy.terrain_layer(walk_mask, next)
		if not _walkable_in_layer(next, next_layer, true) or _npc_blocker(next, next_layer, blocker) != null:
			continue
		last_dir = step.normalized()
		_ground_player_at(next)
		return true
	return false

func _ground_player_at(at: Vector2) -> void:
	player.position = at
	var layer := Legacy.terrain_layer(walk_mask, at)
	if layer >= 0:
		field_presence.set_ground_layer(player, layer)

func _walk_delta(delta: Vector2) -> void:
	var x := player.position + Vector2(delta.x, 0)
	if delta.x != 0.0 and _field_walkable(x): _ground_player_at(x)
	var y := player.position + Vector2(0, delta.y)
	if delta.y != 0.0 and _field_walkable(y): _ground_player_at(y)

func _clear_walk_route(keep_approach := false) -> void:
	if not keep_approach:
		approach_actor = null
		approach_refreshes = 0
	walk_target = null
	direct_run = false
	walk_route = null
	walk_points.clear()
	walk_index = 0
	route_wait = 0.0
	replan_count = 0

func _set_walk_target(at: Vector2, retry := false) -> void:
	if not retry:
		_clear_walk_route()
		if player.scripted_path and not vm.active():
			player.clear_motion()
	else:
		walk_points.clear()
		walk_index = 0
	walk_route = FieldRoute.new()
	walk_route.setup(player.position, at, _field_walkable)
	walk_target = walk_route.goal if not walk_route.done or walk_route.found else null
	if walk_target == null:
		_clear_walk_route()

func _follow_walk_route(dt: float) -> void:
	if walk_target == null:
		return
	if not field_npcs.is_empty() and _leave_npc_overlap(Pace.DIRECT_SPEED * dt):
		return
	if direct_run:
		_follow_direct_run(dt)
		return
	if walk_route != null:
		walk_route.tick()
		if not walk_route.done:
			return
		if not walk_route.found:
			_clear_walk_route()
			return
		walk_points = walk_route.waypoints
		walk_grid = walk_route.step_size
		walk_route = null
	if walk_index >= walk_points.size():
		_clear_walk_route(true)
		return
	var remaining_time := dt
	while remaining_time > 0.000001 and walk_index < walk_points.size():
		var waypoint := walk_points[walk_index]
		var offset := waypoint - player.position
		var dist := offset.length()
		if dist < 0.05:
			walk_index += 1
			continue
		var pace := Pace.grid_speed(offset, walk_grid)
		var target := player.position.move_toward(waypoint, pace * remaining_time)
		if not FieldRoute.is_clear(player.position, target, _field_walkable):
			route_wait += dt
			if route_wait >= 0.35:
				if replan_count >= 4:
					_clear_walk_route()
				else:
					replan_count += 1
					route_wait = 0.0
					_set_walk_target(walk_target, true)
			return
		route_wait = 0.0
		last_dir = offset / dist
		remaining_time -= minf(remaining_time, dist / pace)
		_ground_player_at(target)
		if player.position.distance_to(waypoint) < 0.05:
			walk_index += 1
	if walk_index >= walk_points.size():
		_clear_walk_route(true)

func _follow_direct_run(dt: float) -> void:
	var goal: Vector2 = walk_target
	var from := player.position
	var target := from.move_toward(goal, TAP_RUN_SPEED * dt)
	if target.is_equal_approx(from):
		_clear_walk_route()
		return
	# Never replan or slide around a wall; sweep in small steps so a fast run
	# cannot skip a narrow forbidden stripe or collision.
	var count := maxi(1, ceili(from.distance_to(target)))
	var safe := from
	for i in range(1, count + 1):
		var sample := from.lerp(target, float(i) / count)
		if not _ground_point_allowed(sample):
			_clear_walk_route()
			break
		safe = sample
	if safe != from:
		last_dir = from.direction_to(goal)
		_ground_player_at(safe)
		player.manual_running = true
	if safe.distance_to(goal) < 0.05:
		_clear_walk_route()

func _field_move(dt: float) -> void:
	var axis := Input.get_vector("go_left", "go_right", "go_up", "go_down")
	if axis.length_squared() > 0.01:
		last_ground_press = -1
		_clear_walk_route()
		if player.scripted_path:
			player.clear_motion()
		last_dir = axis.normalized()
		var distance := Pace.grid_speed(axis) * dt
		if field_npcs.is_empty() or not _leave_npc_overlap(distance):
			_walk_delta(axis * distance)
	else:
		_follow_walk_route(dt)

func _zone_ok(zone: Dictionary) -> bool:
	var filters: Variant = zone.get("conditions", {})
	if not filters is Dictionary:
		return true
	var mp: Variant = filters.get("mainprogress")
	if mp != null and str(mp) != "" and str(lookup("mainprogress", "")) != str(mp):
		return false
	var expr := str(filters.get("when", ""))
	if expr.is_empty():
		expr = str(filters.get("condition", ""))
	if expr.is_empty():
		expr = str(filters.get("expr", ""))
	if not expr.is_empty() and not vm.test_condition(expr):
		return false
	for key in filters:
		if key in ["mainprogress", "when", "condition", "expr"]:
			continue
		if key == "min_laugh_point":
			if int(lookup("laugh_point", 0)) < int(filters[key]):
				return false
		elif not vm.equal_values(lookup(str(key), 0 if str(key).begins_with("progress_") else null), filters[key]):
			return false
	return true

func _zone_rect(zone: Dictionary) -> Rect2:
	var raw: Array = zone.get("rect", [])
	return Rect2(raw[0], raw[1], raw[2], raw[3]).abs() if raw.size() == 4 else Rect2()

func _zone_contains(rect: Rect2, at: Vector2) -> bool:
	return rect.has_area() and at.x >= rect.position.x and at.x <= rect.end.x and at.y >= rect.position.y and at.y <= rect.end.y

func _valid_event(id: String) -> bool:
	return not id.is_empty() and not data.event(id).is_empty()

func _start_field_interaction(id: String, source: Actor = null) -> bool:
	if vm.start(id):
		if player.scripted_path:
			player.clear_motion()
		if is_instance_valid(source) and not source.is_prop:
			interaction_speaker = source
			var spec: Dictionary = source.authored.get("interact", {})
			if on(spec.get("face_player_on_talk", true)):
				source.set_dir("left" if player.position.x < source.position.x else "right")
		_clear_walk_route()
		ui.set_field_hints([])
		return true
	return false

func _trigger_in_range(confirm: bool, pointer: Variant = null) -> bool:
	var zones: Array = world_map.get("event_zones", [])
	var now_inside: Dictionary = {}
	for i in zones.size():
		if zones[i] is Dictionary and _zone_contains(_zone_rect(zones[i]), player.position):
			now_inside[i] = true
	if not confirm:
		var previous := prior_zones
		prior_zones = now_inside
		for i in now_inside:
			var zone: Dictionary = zones[i]
			var trigger := str(zone.get("trigger", "contact")).strip_edges()
			if not previous.has(i) and trigger in ["contact_player", "contact", "auto"] and _zone_ok(zone):
				if _start_field_interaction(str(zone.get("event_id", ""))):
					return true
		return false
	for i in now_inside:
		var zone: Dictionary = zones[i]
		var trigger := str(zone.get("trigger", "contact")).strip_edges()
		if trigger not in ["contact_confirm", "confirm", "press_z"] or not _zone_ok(zone):
			continue
		if pointer is Vector2 and not _zone_contains(_zone_rect(zone), pointer):
			continue
		if _start_field_interaction(str(zone.get("event_id", ""))):
			return true
	return false

func _interaction_spec(actor: Actor) -> Dictionary:
	if not is_instance_valid(actor) or actor == player or actor == carried or carry_flights.has(actor) or hidden_party.has(actor):
		return {}
	var spec: Variant = actor.authored.get("interact")
	if not spec is Dictionary or not on(spec.get("enabled", false)):
		return {}
	if not actor.is_visible_in_tree() or not actor.visual.visible or actor.modulate.a <= 0.0 or actor.visual.self_modulate.a <= 0.0:
		return {}
	return spec

func _interaction_anchor(actor: Actor, spec: Dictionary) -> Vector2:
	var offset := Legacy.vec(spec.get("offset"), Vector2(float(spec.get("offset_x", 0.0)), float(spec.get("offset_y", 0.0))))
	return actor.position + offset

func _interaction_range(actor: Actor, spec: Dictionary) -> float:
	return float(spec.get("range", 16 if actor.is_prop else 48))

func _interaction_event(spec: Dictionary) -> String:
	var bindings: Array = spec.get("bindings", []) if spec.get("bindings", []) is Array else []
	if bindings.is_empty() and spec.has("event_id"):
		var condition: Variant = spec.get("condition", "")
		if str(condition).strip_edges().is_empty():
			condition = spec.get("when", "")
		bindings = [{"event_id": spec["event_id"], "condition": condition, "priority": spec.get("priority", 100)}]
	var selected := ""
	var priority := INF
	for binding in bindings:
		if not binding is Dictionary:
			continue
		var id := str(binding.get("event_id", "")).strip_edges()
		var rank := float(binding.get("priority", 100))
		if not selected.is_empty() and (rank > priority or (rank == priority and id >= selected)):
			continue
		if _valid_event(id) and vm.test_condition(binding.get("condition", "")):
			selected = id
			priority = rank
	return selected

func _actor_interactions(icon_only := false) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	for actor: Actor in actor_nodes:
		var spec := _interaction_spec(actor)
		if spec.is_empty() or (icon_only and not on(spec.get("prompt_enabled", true))):
			continue
		var distance := player.position.distance_to(_interaction_anchor(actor, spec))
		if distance > _interaction_range(actor, spec):
			continue
		var id := _interaction_event(spec)
		if not id.is_empty():
			var anchor := actor.position + Vector2(float(spec.get("prompt_offset_x", 0.0)), float(spec.get("prompt_offset_y", -28.0)))
			choices.append({"event": id, "distance": distance, "actor": actor,
				"anchor": anchor, "set": str(spec.get("prompt_set", "pushbutton01"))})
	choices.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["distance"] < b["distance"])
	return choices

func _actor_body_hit(actor: Actor, at: Vector2) -> bool:
	var sprite := actor.visual
	if sprite.texture == null:
		return false
	# Hit the drawn image, not the unprojected feet rectangle (tilt/shear/height).
	var viewport_point := at * Vector2(view.size) / Vector2(HUD_SIZE)
	var local := sprite.get_global_transform().affine_inverse() * viewport_point
	return sprite.get_rect().grow(4.0).has_point(local)

func _interact_actor(pointer: Variant = null) -> bool:
	for option in _actor_interactions():
		var actor: Actor = option["actor"]
		if pointer is Vector2 and not _actor_body_hit(actor, pointer):
			continue
		if _start_field_interaction(option["event"], actor):
			return true
	return false

func _approach_range(actor: Actor, spec: Dictionary) -> float:
	var radius := _interaction_range(actor, spec)
	# Pygame uses the configured range for prompts and a 40 px minimum
	# for the final touch interaction with a prop (not with an NPC).
	return maxf(40.0, radius) if actor.is_prop else radius

func _plan_actor_approach(actor: Actor, spec: Dictionary, retry := false) -> bool:
	var anchor := _interaction_anchor(actor, spec)
	var radius := _approach_range(actor, spec)
	if radius <= 0.0:
		return false
	# Prefer stopping on the player's side of the target. If that is outside the
	# mask or blocked, search inside the interaction circle, not the sprite.
	var valid := func(p: Vector2) -> bool: return p.distance_to(anchor) < radius and _field_walkable(p)
	var near := anchor + (player.position - anchor).normalized() * radius * 0.75
	var goal: Variant = near if valid.call(near) else FieldRoute.snap(anchor, valid)
	if not goal is Vector2:
		return false
	_set_walk_target(goal, retry)
	if walk_target == null:
		return false
	approach_actor = actor
	approach_anchor = anchor
	return true

func _tap_actor_body(at: Vector2, point: Vector2) -> bool:
	var best_npc: Actor
	var best_prop: Actor
	var npc_distance := INF
	var prop_distance := INF
	for actor: Actor in actor_nodes:
		var spec := _interaction_spec(actor)
		if spec.is_empty() or not _actor_body_hit(actor, at):
			continue
		var distance := actor.position.distance_squared_to(point)
		if actor.is_prop:
			# An explicitly enabled prop with bindings can be approached even
			# if none are eligible yet. Never pick it up behind a failed binding.
			if not spec.has("event_id") and (not spec.get("bindings") is Array or spec["bindings"].is_empty()):
				continue
			if distance < prop_distance:
				best_prop = actor
				prop_distance = distance
		elif distance < npc_distance:
			best_npc = actor
			npc_distance = distance
	var selected := best_npc if is_instance_valid(best_npc) else best_prop
	if not is_instance_valid(selected):
		return false
	var spec := _interaction_spec(selected)
	if player.position.distance_to(_interaction_anchor(selected, spec)) <= _approach_range(selected, spec):
		var id := _interaction_event(spec)
		return not id.is_empty() and _start_field_interaction(id, selected)
	return _plan_actor_approach(selected, spec)

func _tick_actor_approach() -> void:
	if not is_instance_valid(approach_actor):
		return
	var actor := approach_actor
	var spec := _interaction_spec(actor)
	if spec.is_empty():
		_clear_walk_route()
		return
	var anchor := _interaction_anchor(actor, spec)
	if player.position.distance_to(anchor) <= _approach_range(actor, spec):
		var id := _interaction_event(spec)
		if not id.is_empty() and _start_field_interaction(id, actor):
			return
		_clear_walk_route()
	elif walk_target == null:
		# A moving target may have left the range of the original destination.
		if approach_refreshes < 2 and anchor.distance_squared_to(approach_anchor) > 9.0:
			approach_refreshes += 1
			if _plan_actor_approach(actor, spec, true):
				return
		_clear_walk_route()

func _world_to_hud(at: Vector2) -> Vector2:
	return (world.transform * at) * Vector2(HUD_SIZE) / Vector2(view.size)

func _sync_field_hints() -> void:
	var hints: Array[Dictionary] = []
	if startup_phase == 2 and not paused and not vm.active() and not field_activity_active() and player.visible:
		for zone: Dictionary in world_map.get("event_zones", []):
			if hints.size() == 6:
				break
			if str(zone.get("trigger", "")) not in ["contact_confirm", "confirm"]:
				continue
			var rect := _zone_rect(zone)
			var id := str(zone.get("event_id", "")).strip_edges()
			if _zone_contains(rect, player.position) and _zone_ok(zone) and _valid_event(id):
				hints.append({"event": id, "at": _world_to_hud(rect.get_center() + Vector2(0, -6)), "set": "pushbutton01"})
		if hints.size() < 6:
			for choice in _actor_interactions(true):
				if hints.size() == 6:
					break
				hints.append({"event": choice["event"], "at": _world_to_hud(choice["anchor"]),
					"set": choice["set"], "actor": choice["actor"]})
	ui.set_field_hints(hints)

func _ground_point_allowed(point: Vector2) -> bool:
	return walk_mask != null and Rect2(Vector2.ZERO, Vector2(walk_mask.get_size())).has_point(point) and _field_walkable(point)

func _clear_ground_feedback() -> void:
	last_ground_press = -1
	ground_marker_ms = -1
	ground_marker.hide()

func _draw_ground_marker() -> void:
	var tint := Color("#57f679") if ground_marker_allowed else Color("#ff535e")
	var stroke := Color("#20252b")
	ground_marker.draw_arc(Vector2.ZERO, ground_marker_radius, 0.0, TAU, 24, stroke, 2.8, true)
	ground_marker.draw_arc(Vector2.ZERO, ground_marker_radius, 0.0, TAU, 24, tint, 1.4, true)
	if not ground_marker_allowed:
		var r := ground_marker_radius * 0.36
		for flip: float in [-1.0, 1.0]:
			ground_marker.draw_line(Vector2(-r, -r * flip), Vector2(r, r * flip), tint, 1.4, true)

func _update_ground_marker(now: int) -> void:
	if paused or vm.active() or startup_phase != 2 or field_activity_active():
		_clear_ground_feedback()
		return
	if last_ground_press >= 0 and now - last_ground_press > DOUBLE_GROUND_PRESS_MS:
		last_ground_press = -1
	if ground_marker_ms < 0:
		return
	var elapsed := now - ground_marker_ms
	if elapsed >= GROUND_MARK_MS:
		ground_marker_ms = -1
		ground_marker.hide()
		return
	ground_marker.position = _world_to_hud(ground_marker_point).round()
	var radius := maxf(3.0, 6.0 * absf(world.transform.x.x) * HUD_SIZE.x / view.size.x)
	if not is_equal_approx(radius, ground_marker_radius):
		ground_marker_radius = radius
		ground_marker.queue_redraw()
	ground_marker.visible = posmod(elapsed, 400) < 200

func _tap_ground(point: Vector2, continuing_run: bool, now: int) -> void:
	var allowed := _ground_point_allowed(point)
	var twice := last_ground_press >= 0 and now - last_ground_press <= DOUBLE_GROUND_PRESS_MS and last_ground_point.distance_squared_to(point) <= DOUBLE_GROUND_DISTANCE * DOUBLE_GROUND_DISTANCE
	last_ground_press = now if allowed else -1
	last_ground_point = point
	ground_marker_ms = now
	ground_marker_point = point
	ground_marker_allowed = allowed
	ground_marker.queue_redraw()
	_update_ground_marker(now)
	if allowed and (twice or continuing_run):
		if player.scripted_path:
			player.clear_motion()
		walk_target = point
		direct_run = true
	else:
		# Keep ordinary walk routing and its nearest-walkable-point fallback.
		_set_walk_target(point)

func tap_field(at: Vector2) -> void:
	if paused or vm.active() or startup_phase != 2 or field_activity_active():
		return
	var continuing_run := direct_run
	_clear_walk_route()
	var point := screen_to_world(at)
	if _trigger_in_range(true, point):
		_clear_ground_feedback()
		return
	# The icon extends beyond its anchor, but never bypasses live conditions.
	for hint in ui.field_hints:
		if Rect2(hint["at"] - Vector2(13, 13), Vector2(26, 26)).has_point(at):
			_sync_field_hints()
			for candidate in ui.field_hints:
				if candidate["event"] != hint["event"] or candidate.get("actor") != hint.get("actor"):
					continue
				if Rect2(candidate["at"] - Vector2(13, 13), Vector2(26, 26)).has_point(at):
					if _start_field_interaction(candidate["event"], candidate.get("actor")):
						_clear_ground_feedback()
						return
			# A stale icon is not a fresh tap on an actor or prop.
			_tap_ground(point, continuing_run, Time.get_ticks_msec())
			return
	if _interact_actor(at) or _tap_actor_body(at, point):
		_clear_ground_feedback()
	else:
		_tap_ground(point, continuing_run, Time.get_ticks_msec())

func _auto_event() -> void:
	if startup_phase != 2 or preview_mode:
		return
	var selected := ""
	var rank := -2147483648
	for group: String in ["GLOBAL", "LOCAL"]:
		var catalog: Dictionary = data.events.get(group, {})
		for id in catalog:
			var event: Dictionary = catalog[id]
			var scope := str(event.get("map_id", ""))
			if scope not in ["", "ALL", "__GLOBAL__", map_id]:
				continue
			if str(event.get("trigger", "")) != "auto":
				continue
			var condition := str(event.get("condition", ""))
			var signature := "%s:%s" % [map_id, id]
			if condition.is_empty() or not vm.test_condition(condition):
				auto_seen.erase(signature)
				continue
			if auto_seen.get(signature, false):
				continue
			var score := int(event.get("priority", 0))
			if score > rank:
				rank = score
				selected = id
	if not selected.is_empty() and vm.start(selected):
		_clear_walk_route()
		auto_seen["%s:%s" % [map_id, selected]] = true

# ----------------------------------------------------- Authored field activities
func development_command(step: Dictionary) -> bool:
	match str(step.get("cmd", "")):
		"start_racing":
			return _start_racing(step)
		"stop_racing":
			if is_instance_valid(racing) and not vm.active():
				finish_racing()
			return true
		"return_from_racing":
			camera_target = "player"
			set_field_rendering(true)
			options_button.show()
			return true
		"start_baseball":
			return _start_baseball(step)
		"return_from_baseball":
			camera_target = "player"
			options_button.show()
			return true
		"start_swing_ride":
			return _start_swing(step)
		"start_lotus_cross":
			return _start_lotus(step)
		"stop_lotus_cross":
			cancel_lotus()
			return true
		"start_bullfrog":
			return _start_bullfrog(step)
		"return_from_bullfrog":
			return _return_bullfrog()
		"start_weeding":
			return _start_weeding(step)
		"start_fishing":
			return _start_fishing(step)
		"return_from_fishing":
			_close_fishing()
			return true
		"stop_fishing":
			if is_instance_valid(fishing) and not vm.active():
				finish_fishing(false)
			return true
	return false

func field_activity_active() -> bool:
	return is_instance_valid(weeding) or is_instance_valid(racing) or is_instance_valid(baseball) or is_instance_valid(fishing) or is_instance_valid(bullfrog) or _lotus_active() or _swing_active()

func _suspend_activity_field() -> void:
	options_button.hide()
	_clear_walk_route()
	player.ground_jump = 0.0
	player.clear_motion()
	hidden_party.clear()
	for actor: Actor in actor_nodes:
		if actor != player and is_instance_valid(actor.following):
			hidden_party[actor] = actor.visible
			actor.hide()

func _restore_activity_party() -> void:
	for actor in hidden_party:
		if is_instance_valid(actor):
			actor.visible = hidden_party[actor]
	hidden_party.clear()

func set_field_rendering(enabled: bool) -> void:
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if enabled else SubViewport.UPDATE_DISABLED
	output.visible = enabled
	ambient.visible = enabled

func _start_racing(step: Dictionary) -> bool:
	if field_activity_active():
		return false
	var target := str(step.get("map", "bg_circurt01"))
	if data.racing_config(target).is_empty():
		return false
	if target != map_id and not load_map(target):
		return false
	racing_options_were_visible = options_button.visible
	_suspend_activity_field()
	var activity := Racing.new()
	activity.z_index = 8
	add_child(activity)
	if not activity.setup(self, target, step):
		activity.queue_free()
		_restore_activity_party()
		options_button.visible = racing_options_were_visible
		return false
	racing = activity
	return true

func _close_racing() -> void:
	racing.restore_field()
	racing.queue_free()
	racing = null
	_restore_activity_party()
	options_button.visible = racing_options_were_visible

func finish_racing() -> void:
	if not is_instance_valid(racing) or vm.active() or racing.closing:
		return
	play_sfx("ui_close")
	var next := racing.return_map
	var at := racing.return_at
	racing.prepare_exit()
	if racing.exit_event and vm.start("ev_racing_exit"):
		if not vm.checkpoint.is_empty():
			vm.checkpoint["map"] = next
			vm.checkpoint["position"] = at
	else:
		load_map(next, at, "left")
		player.show()

func store_race_record(record: Dictionary) -> bool:
	if record.is_empty() or not is_instance_valid(racing):
		return false
	var table: Dictionary = save_data.get("racing_records", {})
	var key := "%s:%d" % [str(record["map_id"]), int(record["laps"])]
	var previous: Dictionary = table.get(key, {})
	if not previous.is_empty() and float(previous.get("time_sec", INF)) <= float(record["time_sec"]):
		return false
	table[key] = record.duplicate()
	save_data["racing_records"] = table
	persist_racing()
	return true

func persist_racing() -> void:
	if not preview_mode and is_instance_valid(racing):
		save_data["current_map"] = racing.return_map
		save_data["player_pos"] = [roundi(racing.return_at.x), roundi(racing.return_at.y)]
		if not _write_save_data(save_data):
			push_warning("Could not immediately save racing progress.")

func _start_baseball(step: Dictionary) -> bool:
	if field_activity_active():
		return false
	var rules := BaseballRules.new()
	var target_map := str(step.get("map", "bg_baseball1"))
	if not rules.configure(data, target_map, str(save_data.get("baseball_difficulty", "easy"))):
		return false
	if target_map != map_id and not load_map(target_map, rules.plate):
		return false
	baseball_options_were_visible = options_button.visible
	_suspend_activity_field()
	baseball = Baseball.new()
	baseball.z_index = 2
	world.add_child(baseball)
	baseball.setup(self, rules, step)
	ui.set_baseball(true, baseball.caption())
	return true

func store_baseball_record() -> void:
	if not is_instance_valid(baseball):
		return
	var rules := baseball.rules
	var total := BaseballRules.nearest_even(rules.top_three_meters(baseball.carries))
	var distances: Array[int] = []
	for d in baseball.carries:
		if d > 0.0:
			distances.append(BaseballRules.nearest_even(d / maxf(0.1, rules.num("px_per_meter", 7.2))))
	var table: Array = save_data.get("baseball_records", [])
	table.append({"mode": "record_1p", "char": baseball.first_char, "score": total, "player": total, "distances": distances, "home_runs": baseball.homers})
	table.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("score", 0)) > int(b.get("score", 0)))
	table = table.slice(0, 10)
	save_data["baseball_records"] = table
	persist_baseball()

func persist_baseball() -> void:
	if is_instance_valid(baseball) and not preview_mode:
		var at := baseball.exit_at
		save_data["current_map"] = baseball.exit_map
		save_data["player_pos"] = [roundi(at.x), roundi(at.y)]
		if not _write_save_data(save_data):
			push_warning("Could not immediately save baseball progress.")

func _close_baseball() -> void:
	baseball.close()
	baseball = null
	_restore_activity_party()
	options_button.visible = baseball_options_were_visible
	ui.set_baseball(false, "")

func finish_baseball() -> void:
	if not is_instance_valid(baseball) or vm.active():
		return
	play_sfx("ui_close")
	var at := baseball.exit_at
	var next := baseball.exit_map
	if baseball.state == Baseball.State.TURN_FADE:
		ui.set_fade(0.0, 0.0)
	_begin_world_zoom(FIELD_ZOOM, 0.0)
	ui.set_baseball(false, "")
	if baseball.use_exit_event and vm.start("ev_baseball_exit"):
		if not vm.checkpoint.is_empty():
			vm.checkpoint["map"] = next
			vm.checkpoint["position"] = at
	else:
		load_map(next, at, "left")

func _baseball_input(event: InputEvent) -> void:
	if vm.active():
		return
	if event.is_action_pressed("menu", false) or (baseball.state == Baseball.State.MENU and event.is_action_pressed("jump", false)):
		baseball.menu_back()
	elif event.is_action_pressed("go_up", true):
		baseball.move_menu(-1)
	elif event.is_action_pressed("go_down", true):
		baseball.move_menu(1)
	elif event.is_action_pressed("confirm", false):
		baseball.input()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if baseball.state != Baseball.State.MENU or baseball.menu == Baseball.Menu.RECORDS:
			baseball.input()

func _swing_active() -> bool:
	return is_instance_valid(swing) and swing.active()

func _start_swing(step: Dictionary = {}) -> bool:
	if not is_instance_valid(swing) or field_activity_active():
		return false
	if is_instance_valid(carried):
		# Handled interaction, not a failed event: leave the item in the
		# player's hand and let them choose where to put it down.
		notify(SWING_EMPTY_HANDS_HINT)
		return true
	if ui.tip.text == SWING_EMPTY_HANDS_HINT:
		notify("")
	swing_win_flag = str(step.get("win_flag", "")).strip_edges()
	swing_options_were_visible = options_button.visible
	_suspend_activity_field()
	swing_source = ""
	swing_camera_foot_y = player.position.y
	swing.begin()
	ui.set_swing(true, "")
	return true

func cancel_swing() -> void:
	if _swing_active() and not vm.active() and swing.state not in [SwingRide.State.DISMOUNT, SwingRide.State.DONE]:
		play_sfx("ui_close")
		swing.cancel()

func _finish_swing() -> void:
	if swing.landed_jump and swing_win_flag.begins_with("progress_"):
		save_data[swing_win_flag] = 1
		session.erase(swing_win_flag)
	swing_win_flag = ""
	swing.end()
	swing_camera_release = 0.5
	swing_source = ""
	player.previous = player.position
	player.trail.clear()
	_restore_activity_party()
	_restore_followers(true)
	ui.set_swing(false, "")
	options_button.visible = swing_options_were_visible
	if not smoke_mode and not preview_mode:
		write_save()

func _swing_event_source(event: InputEvent) -> String:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		return "pointer"
	if event is InputEventKey and event.physical_keycode == KEY_A:
		return "a"
	if event.is_action("confirm"):
		return "confirm"
	if event.is_action("jump"):
		return "jump"
	return ""

func _swing_input(event: InputEvent) -> void:
	if vm.active():
		return
	if event.is_action_pressed("menu", false):
		cancel_swing()
		return
	var source := _swing_event_source(event)
	if source.is_empty() or event.is_echo():
		return
	if event.is_pressed() and swing_source.is_empty() and swing.state == SwingRide.State.RIDE:
		swing_source = source
		swing.input_down()
	elif not event.is_pressed() and source == swing_source:
		swing_source = ""
		swing.input_up()

func _lotus_active() -> bool:
	return is_instance_valid(lotus) and lotus.active()

func _start_lotus(step: Dictionary) -> bool:
	if not is_instance_valid(lotus) or field_activity_active():
		return false
	lotus_options_were_visible = options_button.visible
	_suspend_activity_field()
	camera_target = "player"
	camera_damping = 0.2
	lotus.begin(player, str(step.get("from_side", "")))
	ui.lotus_exit.show()
	return true

func cancel_lotus() -> void:
	if _lotus_active() and not vm.active():
		play_sfx("ui_close")
		lotus.cancel()
		_finish_lotus(true)

func _finish_lotus(instant: bool) -> void:
	lotus.end()
	player.previous = player.position
	player.trail.clear()
	_restore_activity_party()
	for actor: Actor in actor_nodes:
		actor.trail.clear()
	_restore_followers(true)
	var fade := 0.0 if instant else lotus.time("follow_fade_sec")
	if fade > 0.0:
		for actor: Actor in actor_nodes:
			if is_instance_valid(actor.following) and actor.visible:
				var target := actor.modulate.a
				actor.modulate.a = 0.0
				actor.create_tween().tween_property(actor, "modulate:a", target, fade)
	ui.lotus_exit.hide()
	options_button.visible = lotus_options_were_visible
	camera_damping = 0.25
	if not smoke_mode and not preview_mode:
		write_save()

func _lotus_input(event: InputEvent) -> void:
	if vm.active():
		return
	if event.is_action_pressed("menu", false):
		cancel_lotus()
		return
	for entry: Array in [["go_left", Vector2i.LEFT], ["go_right", Vector2i.RIGHT], ["go_up", Vector2i.UP], ["go_down", Vector2i.DOWN]]:
		if event.is_action_pressed(entry[0], false):
			lotus.step_to(lotus.tile + entry[1])
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		lotus.pointer(screen_to_world(event.position))

func _start_bullfrog(step: Dictionary) -> bool:
	if field_activity_active():
		return false
	var arena := BullfrogArena.new()
	if not arena.configure(data, map_id):
		return false
	var target_map := str(step.get("map", step.get("map_id", arena.config["default_map_id"])))
	if target_map != map_id or not data.maps.has(str(step.get("return_map", arena.exit_map))):
		return false
	_suspend_activity_field()
	bullfrog = Bullfrog.new()
	bullfrog.z_index = -1
	world.add_child(bullfrog)
	bullfrog.setup(self, arena, step)
	ui.set_bullfrog(true, "")
	return true

func _close_bullfrog() -> void:
	bullfrog.hide()
	bullfrog.queue_free()
	bullfrog = null
	player.show()
	player.ground_jump = 0.0
	player.z_index = 0
	ui.set_bullfrog(false, "")
	_restore_activity_party()

func finish_bullfrog() -> void:
	if not is_instance_valid(bullfrog) or vm.active():
		return
	bullfrog_return = {"map": bullfrog.return_map, "position": bullfrog.return_pos}
	var outcome := bullfrog.battle.result
	if outcome == 0:
		play_sfx("ui_close")
	bullfrog_exit_outcome = outcome
	var key := bullfrog.battle.arena.win_flag
	if outcome != 0:
		save_data[key] = outcome
		if outcome == 1:
			save_data["progress_frog_minigame_win"] = 1
		if not preview_mode:
			var at: Vector2 = bullfrog.return_pos
			save_data["current_map"] = bullfrog.return_map
			save_data["player_pos"] = [roundi(at.x), roundi(at.y)]
			# Keep an unresolved exit on the safe shore, never inside the arena.
			# Reopening during the results scene resumes its authored choices.
			save_data["bullfrog_pending_return"] = {"map": bullfrog.return_map,
				"position": save_data["player_pos"], "outcome": outcome}
			if not _write_save_data(save_data):
				push_warning("Could not save completed bullfrog battle.")
	ui.set_bullfrog(false, "")
	if vm.start("ev_bullfrog_exit"):
		if not vm.checkpoint.is_empty():
			vm.checkpoint["map"] = bullfrog_return["map"]
			vm.checkpoint["position"] = bullfrog_return["position"]
	else:
		_return_bullfrog()
		options_button.show()
		ui.set_fade(0.0, 0.4)

func _resume_bullfrog_exit() -> bool:
	var pending: Variant = save_data.get("bullfrog_pending_return")
	if preview_mode or not pending is Dictionary:
		return false
	var id := str(pending.get("map", ""))
	var outcome := int(pending.get("outcome", 0))
	if not data.maps.has(id) or id == "bg_pond01" or outcome not in [1, 2] or not vm.start("ev_bullfrog_exit"):
		return false
	bullfrog_exit_outcome = outcome
	bullfrog_return = {"map": id, "position": Legacy.vec(pending.get("position"), player.position)}
	return true

func _return_bullfrog() -> bool:
	if bullfrog_return.is_empty():
		return false
	var anchor := bullfrog_return.duplicate()
	bullfrog_return.clear()
	_begin_world_zoom(FIELD_ZOOM, 0.0)
	var ok := load_map(anchor["map"], anchor["position"], "left")
	if ok and bullfrog_exit_outcome == 0:
		ui.set_fade(0.0, 0.4)
	return ok

func _bullfrog_input(event: InputEvent) -> void:
	if vm.active():
		return
	if event.is_action_pressed("menu", false):
		finish_bullfrog()
		return
	for entry: Array in [["go_left", Vector2i.LEFT], ["go_right", Vector2i.RIGHT], ["go_up", Vector2i.UP], ["go_down", Vector2i.DOWN]]:
		if event.is_action_pressed(entry[0], false):
			bullfrog.jump_to(bullfrog.battle.tile + entry[1])
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		bullfrog.jump_to(bullfrog.battle.arena.tile_at(screen_to_world(event.position)))

func _start_weeding(step: Dictionary) -> bool:
	if field_activity_active():
		return false
	var mode := str(step.get("mode", "story")).to_lower()
	if mode not in ["story", "replay"]:
		return false
	var unlock := str(step.get("unlock_flag", "progress_weeding_unlocked")).strip_edges()
	if not unlock.begins_with("progress_"):
		return false
	if mode == "replay" and not preview_mode and lookup(unlock, 0) != 1:
		session["weeding_result"] = "locked"
		return true
	session["weeding_result"] = "playing"
	weeding_flag = unlock
	weeding_options_were_visible = options_button.visible
	_suspend_activity_field()
	weeding = Weeding.new()
	weeding.z_index = 14
	ui.add_child(weeding)
	weeding.setup(data, step, int(save_data.get("weeding_best", 0)))
	weeding.finished.connect(_finish_weeding)
	weeding.sound_requested.connect(play_sfx)
	if vm.active():
		vm.prompt = "activity"
	return true

func _close_weeding() -> void:
	weeding.hide()
	weeding.queue_free()
	weeding = null
	weeding_flag = ""
	_restore_activity_party()
	options_button.visible = weeding_options_were_visible
	if vm.prompt == "activity":
		vm.prompt = ""

func _finish_weeding(cleared: bool, points: int) -> void:
	if not is_instance_valid(weeding):
		return
	var story := weeding.story
	var unlock := weeding_flag
	_close_weeding()
	if cleared and story:
		apply_result({unlock: 1}, false)
	elif cleared and points > int(save_data.get("weeding_best", 0)):
		save_data["weeding_best"] = points
		if not _save_preferences():
			push_warning("Could not save the weeding record.")
	session["weeding_result"] = "cleared" if cleared else "cancelled"
	session["weeding_score"] = points

func _start_fishing(step: Dictionary) -> bool:
	if field_activity_active():
		return false
	var pond_id := str(step.get("pond", step.get("pond_id", "jjangpu_water1")))
	var pond: Dictionary = data.fishing_ponds.get(pond_id, {})
	if pond.is_empty() or pond.get("map_id") != map_id:
		return false
	var flag := str(step.get("win_flag", "progress_fishing_win")).strip_edges()
	fishing_checkpoint = vm.checkpoint.duplicate(true)
	fishing_options_were_visible = options_button.visible
	_suspend_activity_field()
	fishing = Fishing.new()
	fishing.z_index = 1
	world.add_child(fishing)
	var arcade_pond := pond_id if on(step.get("standalone", false)) else ""
	fishing.setup(data, player, pond, flag if not flag.is_empty() else "progress_fishing_win", on(step.get("await_tap", true)), arcade_pond)
	fishing.sound_requested.connect(play_sfx)
	if fishing.arcade:
		var journal: Dictionary = save_data.get("fishing_journal", {})
		fishing.journal = journal.duplicate(true)
		fishing.copy_arcade_settings(save_data.get("fishing_setup", {}))
		_refresh_fishing_board()
	ui.show_fishing(fishing)
	return true

func _fishing_record_key() -> String:
	return fishing.pond_id + ":" + fishing.difficulty + ":v2" # Prior five-cast scores are not comparable.

func _refresh_fishing_board() -> void:
	var records: Dictionary = save_data.get("fishing_records", {})
	var rows: Array = records.get(_fishing_record_key(), [])
	fishing.board = rows.duplicate(true)
	fishing.best = int(rows[0].get("score", 0)) if not rows.is_empty() else 0

func fishing_menu_action(action_id: String) -> void:
	if not is_instance_valid(fishing) or not fishing.arcade or vm.active():
		return
	var round_play := fishing
	var old_phase := fishing.phase
	match action_id:
		"start":
			if round_play.phase == Fishing.Phase.LOBBY:
				save_data["fishing_setup"] = {"mode": round_play.mode, "difficulty": round_play.difficulty}
				if not _save_preferences():
					push_warning("Could not save fishing preferences.")
				round_play.start_round()
		"mode":
			if round_play.phase == Fishing.Phase.LOBBY:
				round_play.mode = "cup" if round_play.mode == "free" else "free"
		"difficulty":
			if round_play.phase == Fishing.Phase.LOBBY:
				round_play.difficulty = "hard" if round_play.difficulty == "easy" else "easy"
				_refresh_fishing_board()
		"next":
			if round_play.timer >= (0.92 if round_play.phase == Fishing.Phase.WON else 0.54):
				round_play.next_cast()
		"lobby":
			if round_play.phase == Fishing.Phase.SUMMARY:
				round_play._enter(Fishing.Phase.LOBBY)
		"log":
			round_play.open_log()
		"ranks":
			round_play.open_ranks()
		"log_prev", "log_next":
			if round_play.phase == Fishing.Phase.LOG:
				var last_page := maxi(0, ceili(round_play.fish_catalog().size() / 8.0) - 1)
				round_play.log_page = clampi(round_play.log_page + (1 if action_id == "log_next" else -1), 0, last_page)
		"back":
			if round_play.phase == Fishing.Phase.RANKS:
				round_play.close_ranks()
			else:
				round_play.close_log()
		"exit":
			finish_fishing(false)
	if is_instance_valid(fishing):
		if action_id in ["mode", "difficulty"] and old_phase == Fishing.Phase.LOBBY:
			play_sfx("ui_select")
		elif action_id in ["log", "ranks"] and fishing.phase != old_phase:
			play_sfx("ui_select")
		elif action_id in ["back", "lobby", "next"] and fishing.phase != old_phase and fishing.phase != Fishing.Phase.SUMMARY:
			play_sfx("ui_close")
		ui.update_fishing(fishing)

func _store_fishing_progress() -> void:
	if not is_instance_valid(fishing) or not fishing.arcade:
		return
	var changed := false
	if not fishing.pending_catch.is_empty():
		save_data["fishing_journal"] = fishing.journal.duplicate(true)
		fishing.pending_catch.clear()
		changed = true
	if not fishing.round_recorded and fishing.round_ended() and fishing.phase in [Fishing.Phase.WON, Fishing.Phase.LOST]:
		fishing.round_recorded = true
		if fishing.points > 0:
			var records: Dictionary = save_data.get("fishing_records", {})
			var key := _fishing_record_key()
			var rows: Array = records.get(key, [])
			fishing.new_best = fishing.total_score() > fishing.best
			rows.append({"score": fishing.total_score(), "fish": fishing.catches, "casts": fishing.casts,
				"bonus": fishing.cast_bonus(), "player": str(save_data.get("player_char", KIDS[0]))})
			rows.sort_custom(Fishing.score_precedes)
			if rows.size() > 5:
				rows.resize(5)
			records[key] = rows
			save_data["fishing_records"] = records
			_refresh_fishing_board()
			changed = true
	if changed and not _save_preferences():
		push_warning("Could not save fishing journal or record.")

func _close_fishing() -> void:
	if not is_instance_valid(fishing):
		return
	fishing.close()
	fishing = null
	fishing_source = ""
	fishing_checkpoint.clear()
	_restore_activity_party()
	ui.hide_fishing()
	options_button.visible = fishing_options_were_visible

func finish_fishing(won: bool) -> void:
	if not is_instance_valid(fishing) or vm.active():
		return
	if not fishing.complete:
		play_sfx("ui_close")
	_store_fishing_progress()
	won = not fishing.arcade and (won or fishing.phase == Fishing.Phase.WON)
	var flag := fishing.win_flag
	var previous_field := fishing_checkpoint.duplicate(true)
	_close_fishing()
	if won:
		save_data[flag] = 1
		if not preview_mode and not previous_field.is_empty():
			# A catch is a bookmark at the field entrance, not at the fixed fishing camera.
			var at: Vector2 = previous_field["position"]
			save_data["current_map"] = previous_field["map"]
			save_data["player_pos"] = [roundi(at.x), roundi(at.y)]
			if not _write_save_data(save_data):
				push_warning("Could not immediately save fishing success.")
	if not vm.start("ev_fishing_exit"):
		camera_target = "player"

func _fishing_input(event: InputEvent) -> void:
	if event.is_action_pressed("menu", false):
		if fishing.arcade and fishing.phase in [Fishing.Phase.LOG, Fishing.Phase.RANKS]:
			fishing_menu_action("back")
		else:
			finish_fishing(false)
		return
	if fishing.arcade and fishing.phase in [Fishing.Phase.LOBBY, Fishing.Phase.LOG, Fishing.Phase.RANKS, Fishing.Phase.SUMMARY, Fishing.Phase.WON, Fishing.Phase.LOST]:
		fishing_source = ""
		return
	var source := ""
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		source = "pointer"
	elif event.is_action("confirm"):
		source = "confirm"
	if source.is_empty() or event.is_echo():
		return
	if event.is_pressed():
		if fishing_source.is_empty():
			fishing_source = source
			fishing.input_down()
	elif fishing_source == source:
		fishing_source = ""
		fishing.input_up()

func action() -> void:
	if paused or demo_exiting or selection_pending or field_activity_active():
		return
	if vm.active():
		vm.confirm()
	elif startup_phase == 2:
		if not _trigger_in_range(true):
			_interact_actor()

func _input(event: InputEvent) -> void:
	if debug_panel != null:
		if event.is_action_pressed("debug_panel"):
			debug_panel.toggle()
			get_viewport().set_input_as_handled()
			return
		if debug_panel.consume_navigation(event):
			get_viewport().set_input_as_handled()
			return
	if demo_exiting or selection_pending:
		get_viewport().set_input_as_handled()
		return
	if _swing_active() and not swing_source.is_empty() and not event.is_pressed() and _swing_event_source(event) == swing_source:
		_swing_input(event)
		get_viewport().set_input_as_handled()
		return
	# Once a cast press is captured, release even if the pointer ends over a HUD control.
	if not is_instance_valid(fishing) or fishing_source.is_empty() or event.is_pressed():
		return
	if (fishing_source == "pointer" and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT) or (fishing_source == "confirm" and event.is_action("confirm")):
		_fishing_input(event)
		get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if demo_exiting or selection_pending or (debug_panel != null and debug_panel.is_open()):
		return
	if is_instance_valid(weeding):
		if event.is_action_pressed("menu", false):
			weeding.leave()
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(racing):
		if not vm.active():
			racing.input_event(event)
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(baseball):
		_baseball_input(event)
		get_viewport().set_input_as_handled()
		return
	if _swing_active():
		_swing_input(event)
		get_viewport().set_input_as_handled()
		return
	if _lotus_active():
		_lotus_input(event)
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(bullfrog):
		_bullfrog_input(event)
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(fishing):
		_fishing_input(event)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("menu", false):
		ui.toggle_options()
		get_viewport().set_input_as_handled()
		return
	if paused:
		return
	if event.is_action_pressed("confirm", false):
		action()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if vm.active():
			if vm.prompt != "choice":
				vm.confirm()
		else:
			tap_field(event.position)

func _physics_process(dt: float) -> void:
	var t0 := Time.get_ticks_usec() if perf.active else 0
	if player == null:
		return
	player.manual_running = false
	if not paused:
		if not vm.active() and startup_phase == 2 and not field_activity_active():
			_field_move(dt)
		vm.update(dt)
		if is_instance_valid(weeding):
			weeding.tick(dt)
		var allow_ambient := not field_activity_active()
		var talking := vm.prompt in ["talk", "auto"]
		for actor: Actor in actor_nodes:
			if not hidden_party.has(actor) and (actor != player or (not is_instance_valid(bullfrog) and not _lotus_active() and not _swing_active() and not is_instance_valid(baseball))):
				if allow_ambient and actor != interaction_speaker and not actor.is_prop and not actor.roam_mode.is_empty() and (not vm.active() or actor.roam_mode == "randomplay"):
					_tick_ambient_npc(actor, dt)
				# The original pauses ordinary paths and following during dialogue,
				# but still advances an airborne actor and non-motion animation.
				var advance := not talking or (not actor.is_prop and actor.event_hop_duration > 0.0)
				if advance and actor.ambient_path and not actor.path.is_empty() and actor.event_hop_duration <= 0.0:
					var next := actor.position.move_toward(actor.path[0], dt * actor.path_speed)
					if not _field_walkable(next, actor):
						actor.clear_motion()
				var terrain_move := advance and actor.script_walk.is_valid() and not actor.path.is_empty()
				var before := actor.position
				actor.update_actor(dt, advance)
				if terrain_move and actor.position != before:
					var layer := Legacy.terrain_layer(walk_mask, actor.position)
					if layer >= 0:
						field_presence.set_ground_layer(actor, layer)
		if is_instance_valid(racing) and not vm.active():
			racing.tick(dt)
		if is_instance_valid(baseball) and not vm.active():
			baseball.tick(dt)
			var b := baseball
			ui.set_baseball(true, b.caption(), b.scoreboard())
		if is_instance_valid(swing) and (swing.active() or camera_pos.distance_squared_to(swing.anchor) < 520.0 * 520.0):
			swing.tick(dt)
			if swing.active() and not vm.active():
				ui.set_swing(true, swing.caption())
				if swing.state == SwingRide.State.DONE:
					_finish_swing()
		if is_instance_valid(lotus):
			lotus.tick(dt)
			if lotus.state == LotusCross.State.FINISHED and not vm.active():
				_finish_lotus(false)
		if is_instance_valid(bullfrog) and not vm.active():
			bullfrog.tick(dt)
			ui.set_bullfrog(true, bullfrog.caption())
			if bullfrog.battle.phase == Bullfrog.P.DONE:
				finish_bullfrog()
		if is_instance_valid(fishing):
			fishing.tick(dt)
			_store_fishing_progress()
			ui.update_fishing(fishing)
			if fishing.complete and not vm.active():
				finish_fishing(fishing.phase == Fishing.Phase.WON)
		_update_carry(dt)
		if not vm.active() and startup_phase == 2 and not field_activity_active():
			_trigger_in_range(false)
			if not vm.active():
				_tick_actor_approach()
			auto_timer += dt
			if auto_timer >= 0.2 and not vm.active():
				auto_timer = 0.0
				_auto_event()
			playfield_time += dt
		field_presence.tick(self, vm.active() or startup_phase != 2 or field_activity_active())
		if not smoke_mode and not preview_mode and startup_phase == 2 and not vm.active() and not field_activity_active():
			save_timer += dt
			if save_timer >= 4.0:
				save_timer = 0.0
				write_save()
		_update_camera(dt)
	_sync_field_hints()
	if ground_marker_ms >= 0 or last_ground_press >= 0:
		_update_ground_marker(Time.get_ticks_msec())
	ui.render_state(dt)
	if t0 > 0 and not paused:
		perf.add_physics(float(Time.get_ticks_usec() - t0) / 1000.0)

func _process(_dt: float) -> void:
	if debug_panel != null:
		debug_panel.tick()
	if not perf.active or ui == null:
		return
	var tag := "map=%s event=%s actors=%d smooth=%s" % [
		map_id, vm.top_id if vm.active() else "field", actor_nodes.size(),
		bool(save_data.get("smooth", false))]
	if perf.sample(tag, paused):
		toggle_recording()

func toggle_recording() -> void:
	if perf.active:
		var path := perf.save()
		if not path.is_empty():
			last_perf_path = path
			ui.copy_log_button.disabled = false
		ui.notify("성능 기록 저장: " + path.get_file() if not path.is_empty() else "성능 기록 저장 실패")
	else:
		perf.begin()
	ui.record_button.text = "기록 끝내고 저장" if perf.active else "성능 기록 시작"

func copy_performance_log() -> void:
	var report := FileAccess.get_file_as_string(last_perf_path) if not last_perf_path.is_empty() else ""
	if report.is_empty() or not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		ui.notify("복사할 수 없어요.")
		return
	DisplayServer.clipboard_set(report)
	ui.notify("성능 기록을 복사했어요.")

func set_camera(step: Dictionary) -> void:
	var mode := str(step.get("mode", "follow_player")).strip_edges().to_lower()
	if mode in ["lock_here", "lock_current", "camera_lock_here", "lock"]:
		camera_target = ""
		camera_fixed = camera_pos
		camera_damping = 0.0
		return
	var fixed := mode in ["fixed", "fixed_world", "world", "point"]
	camera_target = "" if fixed else str(step.get("target", "player"))
	if camera_target.is_empty():
		camera_fixed = Vector2(FieldArt.number(step.get("x"), camera_pos.x), FieldArt.number(step.get("y"), camera_pos.y))
	camera_damping = maxf(0.0, FieldArt.number(step.get("duration_sec"), 0.0)) if on(step.get("smooth", false)) else 0.0

func set_zoom(step: Dictionary) -> float:
	var target := str(step.get("target", "")).strip_edges()
	var enabled := on(step.get("on", true))
	var duration := 0.0 if FieldArt.on(step.get("instant", false)) else 1.0
	for key in ["duration_sec", "duration", "dur"]:
		var value: Variant = step.get(key)
		if value != null and str(value).strip_edges().is_valid_float():
			duration = clampf(float(value), 0.0, 30.0)
			break
	var raw: Variant = step.get("val")
	var direct := raw != null and not str(raw).strip_edges().is_empty()
	if target.to_lower() not in ["", "camera", "cam", "screen", "global", "__global__"]:
		var actors := actor_list(target)
		var raw_scale: Variant = raw if direct else step.get("strength", 1.0)
		var amount := clampf(_zoom_number(raw_scale, 1.0), 0.5, 2.0) if enabled else 1.0
		for actor in actors:
			actor.resize_for_event(amount, duration, on(step.get("persist", false)))
		return 0.0 if actors.is_empty() else duration
	var amount := 1.0
	if enabled:
		amount = clampf(_zoom_number(raw, FIELD_ZOOM), 1.0, 8.0) if direct else lerpf(1.0, 4.0, clampf(_zoom_number(step.get("strength", 1.0), 1.0), 0.0, 1.0))
	_begin_world_zoom(amount, duration)
	return 0.0

func _zoom_number(value: Variant, fallback: float) -> float:
	return float(value) if str(value).is_valid_float() else fallback

func _begin_world_zoom(amount: float, duration: float) -> void:
	zoom_origin = zoom
	zoom_target = amount
	zoom_elapsed = 0.0
	zoom_seconds = duration
	if duration == 0.0:
		zoom = amount

func screen_to_world(hud_point: Vector2) -> Vector2:
	var view_point := hud_point * Vector2(view.size) / Vector2(HUD_SIZE)
	return world.transform.affine_inverse() * view_point

func set_perspective(step: Dictionary, kind: String) -> void:
	var duration := maxf(0.0, FieldArt.number(step.get("duration_sec", step.get("duration")), 1.0))
	if kind == "SHEAR":
		shear_goal = FieldArt.shear_target(step)
		authored_shear = {"from": shear, "to": shear_goal, "duration": duration, "elapsed": 0.0}
		if duration == 0.0:
			shear = shear_goal
	else:
		tilt_goal = FieldArt.tilt_target(step)
		authored_tilt = {"from": tilt, "to": tilt_goal, "duration": duration, "elapsed": 0.0}
		var reverse: Variant = step.get("reverse_tilt", step.get("reverse"))
		if reverse != null and not str(reverse).strip_edges().is_empty():
			shear_reverse = FieldArt.on(reverse)
		if duration == 0.0:
			tilt = tilt_goal

func _field_axis(current: float, goal: float, timed: Dictionary, dt: float, legacy_rate: float) -> float:
	if not timed.is_empty():
		if not is_equal_approx(float(timed["to"]), goal):
			# Activities can override these public goals for their own sequences.
			timed.clear()
		else:
			var fraction := 1.0 if float(timed["duration"]) <= 0.0 else clampf((float(timed["elapsed"]) + dt) / float(timed["duration"]), 0.0, 1.0)
			var next := lerpf(float(timed["from"]), goal, fraction)
			timed["elapsed"] += dt
			if fraction >= 1.0:
				timed.clear()
			return next
	return goal if effect_seconds <= 0.0 else move_toward(current, goal, legacy_rate * dt / effect_seconds)

func _update_camera(dt: float) -> void:
	var target := camera_fixed
	if not camera_target.is_empty():
		var candidates := actor_list(camera_target)
		target = candidates[0].position if not candidates.is_empty() else player.position
	var damping := camera_damping
	if _swing_active() or swing_camera_release > 0.0:
		damping = maxf(damping, 0.5)
		swing_camera_foot_y = lerpf(swing_camera_foot_y, player.position.y, clampf(dt * 12.0, 0.0, 1.0))
		swing_camera_release = maxf(0.0, swing_camera_release - dt)
	camera_pos = target if damping <= 0.0 else camera_pos.lerp(target, clampf(dt * 4.0 / damping, 0, 1))
	# Field-only debug options must not cut back in on the first frame after an event.
	if debug_panel != null:
		debug_camera_weight = move_toward(debug_camera_weight, 1.0, dt / 0.4) if debug_panel.camera_available() else 0.0
	if zoom_seconds > 0.0:
		zoom_elapsed = minf(zoom_elapsed + dt, zoom_seconds)
		zoom = lerpf(zoom_origin, zoom_target, zoom_elapsed / zoom_seconds)
		if zoom_elapsed >= zoom_seconds:
			zoom_seconds = 0.0
	shear = _field_axis(shear, shear_goal, authored_shear, dt, 32.0)
	tilt = _field_axis(tilt, tilt_goal, authored_tilt, dt, 1.0)
	if output.visible:
		ambient.tick(dt)
	_project_world()
	if clouds.enabled and is_instance_valid(bg) and bg.texture != null and view.render_target_update_mode != SubViewport.UPDATE_DISABLED:
		var corners := [screen_to_world(Vector2.ZERO), screen_to_world(Vector2(HUD_SIZE.x, 0)),
			screen_to_world(Vector2(0, HUD_SIZE.y)), screen_to_world(Vector2(HUD_SIZE))]
		var visible := Rect2(corners[0], Vector2.ZERO)
		for point: Vector2 in corners:
			visible = visible.expand(point)
		clouds.tick(dt, visible, bg.texture.get_size())

func _project_world() -> void:
	# At field zoom, 320×240 at render scale 1 matches 640×480 at zoom 2.
	# Wider shots use the full raster without changing the HUD or input space.
	var camera_zoom := zoom
	var camera_zoom_target := zoom_target
	var camera_shear := shear
	var camera_tilt := tilt
	var debug_camera := debug_panel != null and (debug_panel.zoom_mode != 0 or debug_panel.shear_mode != 0 or debug_panel.tilt_mode != 0) and debug_panel.camera_available()
	if debug_camera:
		match debug_panel.zoom_mode:
			1: camera_zoom = lerpf(zoom, 1.0, debug_camera_weight)
			2: camera_zoom = lerpf(zoom, FIELD_ZOOM, debug_camera_weight)
		if debug_panel.zoom_mode != 0:
			camera_zoom_target = camera_zoom
		match debug_panel.shear_mode:
			1: camera_shear = lerpf(shear, 0.0, debug_camera_weight)
			2: camera_shear = lerpf(shear, FieldArt.DEFAULT_SHEAR, debug_camera_weight)
		match debug_panel.tilt_mode:
			1: camera_tilt = lerpf(tilt, 1.0, debug_camera_weight)
			2: camera_tilt = lerpf(tilt, FieldArt.DEFAULT_TILT, debug_camera_weight)
	var raster := CAMERA_REFERENCE if camera_zoom < FIELD_ZOOM or camera_zoom_target < FIELD_ZOOM else HUD_SIZE
	if view.size != raster:
		view.size = raster
	var raster_scale := float(raster.x) / CAMERA_REFERENCE.x
	var render_zoom := camera_zoom * raster_scale
	var skew := FieldArt.shear_basis(camera_shear, camera_tilt, render_zoom, raster.y, shear_reverse)
	var x_basis := Vector2(render_zoom, 0.0)
	var y_basis := Vector2(skew, camera_tilt * render_zoom)
	var frame_camera := camera_pos
	if bg.texture != null:
		var limits := bg.texture.get_size()
		var half := Vector2(CAMERA_REFERENCE) * 0.5 / camera_zoom
		frame_camera.x = clampf(frame_camera.x, half.x, limits.x - half.x) if limits.x > half.x * 2.0 else limits.x * 0.5
		frame_camera.y = clampf(frame_camera.y, half.y, limits.y - half.y) if limits.y > half.y * 2.0 else limits.y - half.y
	if not debug_camera or debug_panel.zoom_mode == 0 or is_zero_approx(debug_camera_weight):
		camera_pos = frame_camera
	var framing := Vector2(raster) * 0.5 - x_basis * frame_camera.x - y_basis * frame_camera.y
	# Clamp the flat camera first, then compress around the player's flat foot.
	# Fixed shots still use the player's last foot after PLACE removes the sprite.
	var foot_y: float = swing_camera_foot_y if _swing_active() or swing_camera_release > 0.0 else player.position.y
	framing.y = FieldArt.tilt_origin_y(float(raster.y), frame_camera.y, foot_y, render_zoom, camera_tilt,
		bg.texture.get_height() if bg.texture != null else 0.0)
	world.transform = Transform2D(x_basis, y_basis, framing + ambient.shake * raster_scale)
	if not is_equal_approx(last_skew, skew / render_zoom) or not is_equal_approx(last_tilt, camera_tilt):
		last_skew = skew / render_zoom
		last_tilt = camera_tilt
		# Background is affine; compensate sprite image basis so artwork remains upright.
		# Physics and foot Y-sort stay in the original world coordinates.
		for actor: Actor in actor_nodes:
			actor.set_projection(last_skew, last_tilt)
	if is_instance_valid(swing):
		swing.set_projection(last_skew, last_tilt)
	if is_instance_valid(bullfrog):
		bullfrog.present_projection()
	var tilted := camera_tilt < 0.99
	for actor in field_art_watch:
		if is_instance_valid(actor):
			actor.update_art_visibility(player, tilted)
	_update_zoom_detail(camera_zoom)

func checkpoint_event() -> Dictionary:
	if startup_phase != 2 or player == null:
		return {}
	return {"map": map_id, "position": player.position, "save": save_data.duplicate(true),
		"session": session.duplicate(true), "skin": player.actor_id,
		"disk": saved_disk.duplicate(true), "save_revision": save_revision}

func restore_event(checkpoint: Dictionary) -> void:
	if save_revision != checkpoint["save_revision"] and not preview_mode:
		var prior: Dictionary = checkpoint["disk"]
		if prior.is_empty():
			var path := ProjectSettings.globalize_path(save_path)
			if FileAccess.file_exists(save_path) and DirAccess.remove_absolute(path) != OK:
				push_error("Cannot remove an incomplete Godot bookmark.")
			else:
				saved_disk.clear()
		elif not _write_save_data(prior):
			push_error("Cannot restore the previous Godot bookmark.")
	save_data = checkpoint["save"]
	session = checkpoint["session"]
	load_map(checkpoint["map"], checkpoint["position"])
	player.change_skin(checkpoint["skin"])
	ui.clear_overlays()
	ui.set_fade(0.0, 0.0)
	ui.options_button.show()

func _event_ended(id: String, ok: bool) -> void:
	interaction_speaker = null
	for actor: Actor in actor_nodes:
		actor.end_event_zoom(ok)
		actor.clear_forced_animation()
		actor.cancel_event_hop()
		actor.restore_entity_tint()
	ui.hide_picture()
	if (music_event_touched and (not music_event_persist or not ok)) or (music_map_pending and not music_event_touched):
		_map_music(music_event_touched)
	music_event_touched = false
	music_event_persist = false
	music_map_pending = false
	if id == "ev_bullfrog_exit":
		if ok:
			save_data.erase("bullfrog_pending_return")
			if bullfrog_exit_outcome == 1 and session.get("progress_flower1_1") == 1007:
				# 1007 is an authored session-only state. Restore only this
				# handoff until the return-to-village story commits 1008.
				save_data["bullfrog_unplanted_seed"] = true
		bullfrog_exit_outcome = -1
	if id == "ev_intro_scene" and startup_phase == 0:
		startup_phase = 1
		session["gamestart"] = 1
		vm.start("ev_gl_demo_02")
	elif id == "ev_gl_demo_02" and startup_phase == 1:
		demo_exiting = false
		if saved_disk.is_empty():
			startup_phase = 15
			options_button.hide()
			session["gamestart"] = 15
			ui.choose_character(KIDS)
		else:
			enter_field(str(saved_disk.get("player_char", KIDS[0])))
	elif id == "ev_gl_field_boot" and new_game_handoff:
		new_game_handoff = false
		_auto_event()
		if not vm.active():
			ui.options_button.show()
			ui.set_fade(0.0, 0.4)
	elif id == "ev_gl_post_demo_mainprogress_sample" and startup_phase == 2:
		options_button.show()
		if ok and not smoke_mode and not field_activity_active():
			write_save()
	elif id == "ev_gl_field_boot" and ok and _resume_bullfrog_exit():
		pass
	elif ok and startup_phase == 2 and not smoke_mode and not field_activity_active():
		write_save()

func begin_demo_exit() -> bool:
	if startup_phase != 1 or vm.top_id != "ev_gl_demo_02":
		return false
	demo_exiting = true
	return true

func select_starting_character(id: String) -> void:
	if startup_phase != 15 or selection_pending or not KIDS.has(id):
		return
	selection_pending = true
	ui.cover_character_choice(func() -> void: enter_field(id, true))

func enter_field(id: String, from_selector := false) -> void:
	startup_phase = 2
	session.clear()
	session["gamestart"] = 2
	if on(save_data.get("bullfrog_unplanted_seed", false)):
		session["progress_flower1_1"] = 1007
	save_data["field_boot_ready"] = 0
	save_data["player_char"] = id
	save_data["parent_char"] = PARENTS.get(id, "carrot_a")
	player.change_skin(id)
	# The demo camera's smoothing must not pan across the staging position
	# when the opening event places the player just before its reveal.
	camera_damping = 0.0
	_begin_world_zoom(FIELD_ZOOM, 0.0)
	var new_map := str(save_data.get("current_map", "bg_jjangpu"))
	var at := Legacy.vec(save_data.get("player_pos"), NEW_POS)
	if not load_map(new_map, at):
		load_map("bg_jjangpu", NEW_POS)
	ui.clear_overlays()
	ui.options_button.modulate.a = 1.0
	if from_selector:
		# Switch from the picker to the original first event entirely under black.
		# Only the event's FADEIN reveals its final character placement.
		fade_to(1.0, 0.0)
		ui.finish_character_choice()
		selection_pending = false
		new_game_handoff = true
		_auto_event()
		if vm.active():
			new_game_handoff = vm.top_id == "ev_gl_field_boot"
			return
		new_game_handoff = false
	ui.set_fade(0.0, 0.4)
	ui.options_button.show()
	if not saved_disk.is_empty():
		vm.start("ev_gl_field_boot")

func _load_save() -> void:
	save_data = {"mainprogress": "010100", "player_char": KIDS[0], "parent_char": "carrot_a",
		"current_map": "bg_jjangpu", "player_pos": [653, 1360], "progress_flower1_1": 1001,
		"progress_bullfrog_win": 0, "progress_wateringcan": 1001, "progress_flower1_ground": 0, "progress_status": "", "laugh_point": 0, "field_boot_ready": 0, "event_followers": []}
	if not preview_mode and FileAccess.file_exists(save_path):
		var parser := JSON.new()
		var parsed := parser.parse(FileAccess.get_file_as_string(save_path))
		var old: Variant = parser.data if parsed == OK else null
		if old is Dictionary:
			saved_disk = old
			save_data.merge(old, true)
			_migrate_private_fairy_save()
	var prefs_file := save_path + ".prefs"
	if not preview_mode and FileAccess.file_exists(prefs_file):
		var prefs: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefs_file))
		if prefs is Dictionary:
			for key in PREFERENCE_KEYS:
				if key == "weeding_best" and prefs.has(key):
					save_data[key] = maxi(int(save_data.get(key, 0)), int(prefs[key]))
				elif prefs.has(key) and (not save_data.has(key) or key in ["display_present_mode", "music_enabled", "sfx_enabled", "fishing_setup", "fishing_journal", "fishing_records"]):
					save_data[key] = prefs[key]
	_apply_display_present_mode(str(save_data.get("display_present_mode", "smooth" if bool(save_data.get("smooth", false)) else "fit")))
	music.stream_paused = not bool(save_data.get("music_enabled", true))
	sfx.set_enabled(bool(save_data.get("sfx_enabled", true)))

func _migrate_private_fairy_save() -> void:
	# Old Chapter 1 saves may contain roaming clones from persistent PLACE
	# and a full party from FOLLOW_START. Keep quest milestones and the fairy.
	if saved_disk.has("progress_snack"):
		return
	var progress := int(save_data.get("progress_flower1_1", 0))
	if progress < 1005:
		return
	if progress >= 1006:
		save_data["progress_snack"] = 2
		save_data["progress_pond_clue"] = 1
	elif save_data.get("current_map") == "bg_jjangpu_inside":
		save_data["progress_snack"] = 1
	else:
		save_data["progress_snack"] = 0
	save_data["block02"] = 0
	var roster: Variant = save_data.get("event_followers", [])
	if roster is Array:
		save_data["event_followers"] = roster.filter(func(row): return not row is Dictionary or row.get("follower", "") not in KIDS)
	var prior: Variant = save_data.get("placed_by_map", {})
	if prior is Dictionary:
		for map_key in ["bg_jjangpu", "bg_jjangpu_inside", "bg_pond00", "bg_pond02"]:
			if not prior.get(map_key) is Dictionary:
				continue
			var placements: Dictionary = prior[map_key]
			for key in placements.keys():
				var entry: Variant = placements.get(key)
				if key in KIDS or (entry is Dictionary and entry.get("id", "") in KIDS):
					placements.erase(key)

func write_save() -> bool:
	if restarting_story or player == null or startup_phase != 2 or preview_mode or field_activity_active():
		return false
	if map_id == "bg_baseball1":
		var stadium: Dictionary = world_map.get("baseball", {})
		var bank := Legacy.vec(stadium.get("exit_pos"), Vector2(853, 2304))
		save_data["current_map"] = str(stadium.get("exit_map", "bg_jjangpu"))
		save_data["player_pos"] = [roundi(bank.x), roundi(bank.y)]
		return _write_save_data(save_data)
	save_data["current_map"] = map_id
	save_data["player_pos"] = [roundi(player.position.x), roundi(player.position.y)]
	return _write_save_data(save_data)

func _write_save_data(values: Dictionary) -> bool:
	var tmp := save_path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(values, "\t"))
	file.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(save_path)) != OK:
		return false
	saved_disk = values.duplicate(true)
	save_revision += 1
	return true

func lookup(key: String, fallback: Variant = null) -> Variant:
	# The exit JSON branches on the outcome. A cancelled replay must not
	# re-run the old victory or defeat scene, or overwrite the saved result.
	if key == "progress_bullfrog_win" and bullfrog_exit_outcome >= 0 and vm.active() and vm.top_id == "ev_bullfrog_exit":
		return bullfrog_exit_outcome
	return session.get(key, save_data.get(key, fallback))

func apply_result(values: Dictionary, local: bool) -> void:
	var dest := session if local else save_data
	var changed := false
	var persistent := false
	for raw_key in values:
		var key := str(raw_key)
		var value: Variant = values[raw_key]
		if key in ["type", "session", "gamestart"] or value == null or (value is String and value.strip_edges().is_empty()):
			continue
		if key == "add_laugh_point":
			save_data["laugh_point"] = float(save_data.get("laugh_point", 0)) + float(value)
			persistent = true
			continue
		if key.begins_with("+="):
			key = key.trim_prefix("+=").strip_edges()
			if key.is_empty():
				continue
			var current: Variant = dest.get(key, save_data.get(key, 0))
			value = float(current) + float(value) if str(current).is_valid_float() and str(value).is_valid_float() else value
		dest[key] = value
		if not local:
			session.erase(key)
			if key == "progress_flower1_1":
				save_data.erase("bullfrog_unplanted_seed")
		changed = true
	# The complete chosen route is saved atomically when the exit ends.
	if vm.active() and vm.top_id == "ev_bullfrog_exit" and save_data.has("bullfrog_pending_return"):
		return
	if (persistent or (changed and not local)) and startup_phase == 2 and not preview_mode:
		# The last committed progress survives closing the game while dialogue is open.
		# Use the event entry position unless an authored MAP step set a new one.
		if not vm.checkpoint.is_empty() and map_id == vm.checkpoint["map"]:
			var entry: Vector2 = vm.checkpoint["position"]
			save_data["current_map"] = map_id
			save_data["player_pos"] = [roundi(entry.x), roundi(entry.y)]
			if not _write_save_data(save_data):
				push_error("Cannot save the Godot story bookmark.")
		elif not write_save():
			push_error("Cannot save the Godot story bookmark.")

func line_text(text: String) -> String:
	for key in save_data:
		text = text.replace("{%s}" % key, str(lookup(str(key))))
	for key in session:
		text = text.replace("{%s}" % key, str(session[key]))
	var character: Dictionary = data.characters.get(str(save_data.get("player_char", KIDS[0])), {})
	var display_name := str(character.get("name", "여름이"))
	return text.replace("\"player\"", display_name).replace("{player_call}", display_name)

const PREFERENCE_KEYS := ["display_present_mode", "music_enabled", "sfx_enabled", "racing_minimap_enabled",
	"racing_mode7_quality", "baseball_records", "racing_records", "weeding_best",
	"fishing_journal", "fishing_records", "fishing_setup"]

func _save_preferences() -> bool:
	if preview_mode:
		return true
	var prefs: Dictionary = {}
	for key in PREFERENCE_KEYS:
		if save_data.has(key):
			prefs[key] = save_data[key]
	var path := save_path + ".prefs"
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(prefs))
	file.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(path + ".tmp"), ProjectSettings.globalize_path(path)) == OK

func _apply_display_present_mode(mode: String) -> void:
	var current := mode if mode in ["fit", "smooth", "integer"] else "fit"
	save_data["display_present_mode"] = current
	save_data["smooth"] = current == "smooth"
	output.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if current == "smooth" else CanvasItem.TEXTURE_FILTER_NEAREST
	get_window().content_scale_stretch = Window.CONTENT_SCALE_STRETCH_INTEGER if current == "integer" else Window.CONTENT_SCALE_STRETCH_FRACTIONAL

func set_display_present_mode(mode: String) -> void:
	_apply_display_present_mode(mode)
	if not _save_preferences():
		push_warning("Could not save screen option.")

func set_display_smooth(smooth: bool) -> void:
	set_display_present_mode("smooth" if smooth else "fit")

func play_sfx(cue: String) -> void:
	sfx.play_cue(cue)

func set_sfx_enabled(enabled: bool) -> void:
	save_data["sfx_enabled"] = enabled
	sfx.set_enabled(enabled)
	if not _save_preferences():
		push_warning("Could not save sound effects option.")

func set_music_enabled(enabled: bool) -> void:
	save_data["music_enabled"] = enabled
	music.stream_paused = not enabled
	if not _save_preferences():
		push_warning("Could not save music option.")

func restart_story() -> bool:
	# Called only by the application's explicit restart confirmation.
	if preview_mode or restarting_story or not _save_preferences():
		return false
	if FileAccess.file_exists(save_path) and DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path)) != OK:
		return false
	restarting_story = true
	paused = true
	get_tree().call_deferred("reload_current_scene")
	return true

func on(value: Variant) -> bool:
	if value is bool:
		return value
	if value is float or value is int:
		return value != 0
	return str(value).to_lower() in ["on", "true", "1"]

func fade_to(alpha: float, secs: float, step: Dictionary = {}) -> void:
	var raw := str(step.get("color", "")).split(",")
	if raw.size() == 3:
		ui.fade.color = Color8(int(raw[0]), int(raw[1]), int(raw[2]), roundi(ui.fade.color.a * 255.0))
	elif alpha > 0.0:
		ui.fade.color = Color(0.0, 0.0, 0.0, ui.fade.color.a)
	ui.set_fade(alpha, secs)
func show_prompt(text: String, yes := "계속", no := "", actor := "") -> void: ui.show_prompt(text, yes, no, actor)
func clear_prompt() -> void: ui.clear_prompt()
func notify(text: String) -> void: ui.notify(text)
func overlay(step: Dictionary) -> void: ui.overlay(step)
func overlay_active(id: String) -> bool: return ui.overlay_active(id)
func picture(step: Dictionary) -> bool:
	var path := str(step.get("picture", "")).strip_edges().replace("\\", "/")
	if path.is_empty():
		return false
	path = path.trim_prefix("assets/") if path.begins_with("assets/") else "images/screen/" + path
	return ui.picture(data.texture(path), step)

func screen_fx(step: Dictionary) -> bool:
	var kind := str(step.get("kind", "cloud")).strip_edges().to_lower()
	if kind in ["cloud", "cloudshadow", "cloud_shadow", "cloud-shadow"]:
		clouds.configure(step)
		return true
	match kind:
		"screen_shake", "screen_quake", "quake": kind = "shake"
		"screen_rain", "비": kind = "rain"
		"screen_flash", "fullscreen_flash", "screen_glow": kind = "flash"
		"screen_vignette", "비네팅": kind = "vignette"
		"screen_tone", "white_balance", "whitebalance", "wb", "색온도", "톤": kind = "tone"
	if kind in ["all", "clear", "none", "reset", "off"]:
		clouds.clear()
	return ambient.configure(kind, step, on(step.get("on", true)))

func entity_fx(step: Dictionary) -> void:
	var target := str(step.get("target", step.get("who", "player")))
	var selected := actor_list(target)
	# Older authored pulse cues use a swapped separator in the flower name.
	# Prefer exact names so projects can still define such names themselves.
	if selected.is_empty() and target.begins_with("flower1_fairy1_"):
		selected = actor_list(target.replace("flower1_fairy1_", "flower_fairy1_"))
	for actor: Actor in selected:
		var persist := on(step.get("persist", false))
		actor.set_entity_fx(step, persist)
		if persist and actor != player and startup_phase == 2:
			actor.authored["_port_persist"] = true
			_track_prop(actor, false)

func _map_music(force: bool) -> void:
	var field: Dictionary = world_map.get("field", {})
	var track := str(field.get("music", "")).strip_edges()
	if not track.is_empty():
		music_play({"music": track, "loop": field.get("music_loop", true),
			"volume": field.get("music_volume", 0.8), "fade_in": 1.8, "queue": false})
	elif force:
		music_stop({"fade_out": 1.8})

func _music_finished() -> void:
	if not music_queued.is_empty():
		var step := music_queued
		music_queued = {}
		step["queue"] = false
		music_play(step)
	elif music_loop and music_pending_key.is_empty():
		music.play()
		music.stream_paused = not on(save_data.get("music_enabled", true))

func event_music(step: Dictionary, kind: String) -> void:
	match kind:
		"MUSIC_PAUSE":
			music.stream_paused = true
			return
		"MUSIC_RESUME":
			music.stream_paused = not on(save_data.get("music_enabled", true))
			return
	music_event_touched = true
	music_event_persist = on(step.get("persist", false))
	if kind == "MUSIC_PLAY":
		music_play(step)
	elif kind == "MUSIC_END":
		music_stop({"fade_out": 0.0})
	else:
		music_stop(step)

func music_play(step: Dictionary) -> void:
	var requested := str(step.get("music", step.get("name", ""))).strip_edges()
	if requested.is_empty() or requested == music_pending_key:
		return
	if music.playing and requested == music_key and music_pending_key.is_empty():
		return
	var stream := data.audio(requested)
	if stream == null:
		return # The Android Lite pack deliberately omits music.
	var level := clampf(float(step.get("volume", music_level)), 0.0, 1.0)
	if music.playing and requested == music_key:
		# Returning to the playing track cancels its pending fade out.
		music_fx.kill()
		music_pending_key = ""
		music_queued.clear()
		music_loop = on(step.get("loop", music_loop))
		music_level = level
		music.volume_db = linear_to_db(maxf(0.001, level))
		return
	var loop := on(step.get("loop", false))
	var fade := maxf(0.0, float(step.get("fade_in", step.get("fadein", 0.0))))
	if music.playing and not music.stream_paused and music_pending_key.is_empty() and not music_loop and on(step.get("queue", true)):
		music_queued = step.duplicate()
		return
	if music_fx != null:
		music_fx.kill()
	music_queued.clear()
	if music.playing and not music.stream_paused:
		music_pending_key = requested
		music_fx = create_tween()
		music_fx.tween_property(music, "volume_db", -60.0, 0.35)
		music_fx.tween_callback(_start_music.bind(requested, stream, loop, level, fade))
	else:
		_start_music(requested, stream, loop, level, fade)

func _start_music(key: String, stream: AudioStream, loop: bool, level: float, fade: float) -> void:
	music_pending_key = ""
	music.stream = stream
	music_key = key
	music_loop = loop
	music_level = level
	var target_db := linear_to_db(maxf(0.001, level))
	music.volume_db = -60.0 if fade > 0.0 else target_db
	music.play()
	music.stream_paused = not on(save_data.get("music_enabled", true))
	if fade > 0.0:
		music_fx = create_tween()
		music_fx.tween_property(music, "volume_db", target_db, fade)

func music_stop(step: Dictionary) -> void:
	if music_fx != null:
		music_fx.kill()
	music_queued.clear()
	music_loop = false
	var fade := maxf(0.0, float(step.get("fade_out", step.get("fadeout", 0.2))))
	if not music.playing or music.stream_paused or fade <= 0.0:
		_end_music()
	else:
		music_pending_key = "__stop"
		music_fx = create_tween()
		music_fx.tween_property(music, "volume_db", -60.0, fade)
		music_fx.tween_callback(_end_music)

func _end_music() -> void:
	music.stop()
	music_key = ""
	music_pending_key = ""
