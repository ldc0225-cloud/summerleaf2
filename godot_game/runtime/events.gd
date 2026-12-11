extends RefCounted
const Pace := preload("res://runtime/field_pace.gd")
const FieldArt := preload("res://runtime/field_art.gd")
## Stack interpreter for editor-authored events. Unknown gameplay steps stop
## the event instead of skipping ahead and committing unrelated progress.
signal finished(event_id: String, ok: bool)
var game
var stack: Array[Dictionary] = []
var top_id := ""
var pause := 0.0
var prompt := ""
var motion_wait: Array[Node2D] = []
var carry_wait: Node2D
var escape_overlay := ""
var escape_at := -1
var unsupported: Dictionary = {}
var conditions := RegEx.new()
var literal_tokens := RegEx.new()
var checkpoint: Dictionary = {}

func _init() -> void:
	conditions.compile("(?i)^\\s*([a-z_][a-z_0-9]*)\\s*(==|!=|>=|<=|>|<|notin|in)\\s*(.+?)\\s*$")
	literal_tokens.compile("[\"'][^\"']*[\"']|[^,]+")

func active() -> bool:
	return not stack.is_empty()

func start(event_id: String) -> bool:
	if active():
		return false
	var item: Dictionary = game.data.event(event_id)
	if item.is_empty():
		return false
	game.field_presence.clear(game)
	top_id = event_id
	checkpoint = game.checkpoint_event()
	_reset_waits()
	_push(event_id, item)
	return true

func _push(event_id: String, item: Dictionary) -> void:
	stack.append({"id": event_id, "steps": item.get("steps", []), "cursor": 0, "result": item.get("result", {}), "choice": 0, "last_condition": false, "loop_at": -1})

func _reset_waits() -> void:
	pause = 0.0
	prompt = ""
	motion_wait.clear()
	carry_wait = null
	escape_at = -1
	escape_overlay = ""

func abort() -> void:
	if not active():
		return
	var id := top_id
	stack.clear()
	_reset_waits()
	game.clear_prompt()
	if not checkpoint.is_empty():
		game.restore_event(checkpoint)
	checkpoint.clear()
	finished.emit(id, false)

func literal(raw: String) -> Variant:
	var rhs := raw.strip_edges()
	if rhs.length() >= 2 and ((rhs.begins_with("\"") and rhs.ends_with("\"")) or (rhs.begins_with("'") and rhs.ends_with("'"))):
		return rhs.substr(1, rhs.length() - 2)
	if rhs.is_valid_int():
		if rhs.length() > 1 and rhs.begins_with("0"):
			return rhs
		return rhs.to_int()
	if rhs.is_valid_float():
		return rhs.to_float()
	if rhs.to_lower() == "true" or rhs.to_lower() == "false":
		return rhs.to_lower() == "true"
	return rhs

func test_condition(raw: Variant) -> bool:
	if raw == null or str(raw).strip_edges().is_empty():
		return true
	var text := str(raw).strip_edges().replace(" not in ", " notin ").replace(" && ", " and ").replace(" || ", " or ")
	for group: String in split_logic(text, "or"):
		var hit := true
		for atom: String in split_logic(group, "and"):
			if not test_atom(atom):
				hit = false
				break
		if hit:
			return true
	return false

func split_logic(text: String, word: String) -> PackedStringArray:
	var out := PackedStringArray()
	var quote := ""
	var start_at := 0
	var token := " " + word + " "
	var i := 0
	while i < text.length():
		var char := text[i]
		if char == "\"" or char == "'":
			if quote == char:
				quote = ""
			elif quote.is_empty():
				quote = char
		elif quote.is_empty() and text.substr(i, token.length()).to_lower() == token:
			out.append(text.substr(start_at, i - start_at))
			i += token.length()
			start_at = i
			continue
		i += 1
	out.append(text.substr(start_at))
	return out

func test_atom(atom: String) -> bool:
	var match_data := conditions.search(atom)
	if match_data == null:
		return false
	var key := match_data.get_string(1)
	var op := match_data.get_string(2).to_lower()
	var lhs: Variant = game.lookup(key, "" if key == "progress_status" else (0 if key.begins_with("progress_") else null))
	var raw_rhs := match_data.get_string(3)
	if op == "in" or op == "notin":
		var contains := false
		for token: RegExMatch in literal_tokens.search_all(raw_rhs.trim_prefix("[").trim_suffix("]").trim_prefix("(").trim_suffix(")")):
			contains = contains or equal_values(lhs, literal(token.get_string()))
		return contains if op == "in" else not contains
	var rhs: Variant = literal(raw_rhs)
	match op:
		"==": return equal_values(lhs, rhs)
		"!=": return not equal_values(lhs, rhs)
	if not (lhs is int or lhs is float or (lhs is String and lhs.is_valid_float())):
		return false
	if not (rhs is int or rhs is float or (rhs is String and rhs.is_valid_float())):
		return false
	var left_num := float(lhs)
	var right_num := float(rhs)
	match op:
		"<": return left_num < right_num
		"<=": return left_num <= right_num
		">": return left_num > right_num
		">=": return left_num >= right_num
	return false

func equal_values(a: Variant, b: Variant) -> bool:
	if (a is int or a is float or a is bool) and (b is int or b is float or b is bool):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b

func next_marker(state: Dictionary, opener: String, closer: String) -> void:
	var depth := 0
	var steps: Array = state["steps"]
	for index: int in range(state["cursor"], steps.size()):
		var kind := str(steps[index].get("type", "")).to_upper()
		if kind == opener:
			depth += 1
		if kind == closer:
			if depth == 0:
				state["cursor"] = index + 1
				return
			depth -= 1
	state["cursor"] = steps.size()

func can_skip() -> bool:
	return escape_at >= 0 and (escape_overlay.is_empty() or not game.overlay_active(escape_overlay))

func confirm(accept := true) -> void:
	if not active() or prompt == "activity":
		return
	if prompt == "screen":
		game.ui.tap_picture()
		return
	if prompt == "choice":
		game.play_sfx("ui_select" if accept else "ui_close")
		var state := stack.back() as Dictionary
		state["choice"] = 1 if accept else 2
		if not accept:
			next_marker(state, "", "END_ROUTE_A")
	elif prompt.is_empty():
		if can_skip():
			game.play_sfx("ui_close")
			var state := stack.back() as Dictionary
			if int(state["loop_at"]) >= 0:
				next_marker(state, "", "LOOP_END")
				state["loop_at"] = -1
			else:
				state["cursor"] = escape_at
			if not game.begin_demo_exit() and is_instance_valid(game.player):
				game.player.clear_motion()
			pause = 0.0
			motion_wait.clear()
			carry_wait = null
			escape_at = -1
			escape_overlay = ""
		return
	elif prompt == "talk":
		game.play_sfx("dialogue_next")
	prompt = ""
	pause = 0.0
	game.clear_prompt()

func update(dt: float) -> void:
	game.update_placement(dt)
	if prompt == "screen" and game.ui.update_picture(dt):
		prompt = ""
	if not active():
		return
	if pause > 0.0:
		pause = maxf(0.0, pause - dt)
		if pause > 0.0:
			return
		if prompt == "auto":
			prompt = ""
			game.clear_prompt()
	if not prompt.is_empty():
		return
	if is_instance_valid(carry_wait) and game.carry_flights.has(carry_wait):
		return
	carry_wait = null
	for actor in motion_wait:
		if is_instance_valid(actor) and not actor.path.is_empty():
			return
	motion_wait.clear()
	# Limit immediate work per frame and stack depth so malformed JSON cannot hang.
	for _i in 32:
		if stack.is_empty():
			var ended := top_id
			checkpoint.clear()
			_reset_waits()
			finished.emit(ended, true)
			return
		var state := stack.back() as Dictionary
		var steps: Array = state["steps"]
		var index := int(state["cursor"])
		if index >= steps.size():
			game.apply_result(state["result"], false)
			stack.pop_back()
			continue
		state["cursor"] = index + 1
		var step: Dictionary = steps[index]
		perform(step, state)
		if pause > 0.0 or not prompt.is_empty() or not motion_wait.is_empty() or is_instance_valid(carry_wait):
			return

func unported(kind: String, state: Dictionary, critical: bool) -> void:
	var key := "%s:%s" % [state["id"], kind]
	if not unsupported.has(key):
		unsupported[key] = true
		print("[PORT_PENDING] ", key)
	if critical:
		abort()
		game.notify("이 이벤트는 Godot판으로 옮기는 중이에요.")

func perform(step: Dictionary, state: Dictionary) -> void:
	var kind := str(step.get("type", "")).to_upper()
	match kind:
		"WAIT", "INTERVAL":
			pause = maxf(0.0, float(step.get("val", 0.0)))
		"CONDITION":
			var expr := str(step.get("condition", step.get("expr", "")))
			if expr.is_empty() and step.has("var") and step.has("op"):
				expr = "%s %s" % [step["var"], step["op"]]
			var chain := str(step.get("chain", step.get("cond_chain", ""))).to_lower()
			if game.on(step.get("else", false)): chain = "else"
			if game.on(step.get("elif", false)): chain = "elif"
			var previous := bool(state["last_condition"])
			var passed := test_condition(expr)
			if chain == "else":
				passed = not previous
			elif chain in ["elif", "elseif", "else_if"]:
				passed = not previous and passed
			else:
				previous = false
			state["last_condition"] = previous or passed
			if not passed:
				next_marker(state, "CONDITION", "CONDITION_SKIP")
		"CONDITION_SKIP", "END_ROUTE_B":
			pass
		"END_ROUTE_A":
			if state.get("choice") == 1:
				next_marker(state, "", "END_ROUTE_B")
			state["choice"] = 0
		"RESULT":
			var values := step.duplicate()
			values.erase("type")
			values.erase("session")
			game.apply_result(values, bool(step.get("session", false)))
		"CALL_EVENT":
			var id := str(step.get("target", step.get("event_id", "")))
			var entry: Dictionary = game.data.event(id)
			if entry.is_empty() or stack.size() >= 16:
				unported(kind + ":" + id, state, true)
			else:
				_push(id, entry)
		"MAP":
			if not game.load_map(str(step.get("target", "")), step.get("pos"), str(step.get("dir", ""))):
				unported(kind, state, true)
		"MOVE":
			_move_step(step, state)
		"PLACE":
			pause = game.place(step)
		"CHANGE":
			pause = game.change_event_actor(step)
		"FOLLOW_START", "FOLLOW_STOP":
			game.follow(step, kind == "FOLLOW_START")
		"PLAYER_VISIBLE":
			game.player.visible = game.on(step.get("val", 1))
		"TUNE":
			game.tune(step)
		"GAME_OPTIONS_BUTTON":
			if not (game.new_game_handoff and top_id == "ev_gl_field_boot"):
				game.options_button.visible = game.on(step.get("val", 1))
		"GAME_DEBUG_BUTTON", "CURSOR_VISIBLE":
			pass
		"CAMERA":
			game.set_camera(step)
		"ZOOM":
			pause = game.set_zoom(step)
		"SHEAR", "TILT":
			game.set_perspective(step, kind)
		"FADEIN", "FADEOUT":
			# A clean start has another authored fade-in after the first scene
			# moves the characters on screen. Do not reveal the boot map first.
			if kind == "FADEIN" and game.new_game_handoff and top_id == "ev_gl_field_boot":
				return
			var seconds := maxf(0.0, float(step.get("val", 0.3)))
			game.fade_to(0.0 if kind == "FADEIN" else 1.0, seconds, step)
			# The original SCREEN sequence composites these fades together,
			# instead of waiting for the global fade before showing/removing art.
			var steps: Array = state.get("steps", [])
			var cursor := int(state.get("cursor", 0))
			var before: Dictionary = steps[cursor - 2] if cursor >= 2 and cursor <= steps.size() else {}
			var after: Dictionary = steps[cursor] if cursor < steps.size() else {}
			var picture_overlap := str(after.get("type", "")).to_upper() == "SCREEN" or (
				kind == "FADEIN" and str(before.get("type", "")).to_upper() == "SCREEN"
				and str(before.get("action", "")).to_lower() == "remove")
			# The race exit supplies a separate WAIT before the map switch and
			# brings its progress caption back while the return fade is running.
			# The original landing plays the splash (and then the fall poses)
			# during the rising blue tint. Look at the current stack frame:
			# this authored sequence is usually a CALL_EVENT.
			var bullfrog_landing := str(state.get("id", "")) == "ev_flower1_5_5_2"
			if not picture_overlap and not bullfrog_landing and top_id != "ev_racing_exit":
				pause = seconds
		"SAY", "NOTICE":
			var label: String = game.line_text(str(step.get("text", "")))
			if not label.is_empty():
				game.show_prompt(label, "계속", "", str(step.get("who", "")) if game.on(step.get("show_name", true)) else "")
				if kind == "SAY":
					game.ui.show_say_bubbles(step)
				if step.get("auto", false):
					prompt = "auto"
					pause = maxf(0.15, float(step.get("val", 2.0)))
				else:
					prompt = "talk"
		"SELECTBOX":
			prompt = "choice"
			game.show_prompt(game.line_text(str(step.get("text", ""))), str(step.get("yes_text", "응!")), str(step.get("no_text", "아니야")))
		"OVERLAY_UI":
			if str(step.get("content", "text")) in ["text", ""]:
				game.overlay(step)
			else:
				unported(kind + ":non_text", state, false)
		"SCREEN":
			var action := str(step.get("action", "show")).strip_edges().to_lower()
			if action in ["remove", "hide", "clear", "off"]:
				if game.ui.begin_picture_removal(step):
					prompt = "screen"
			elif game.picture(step):
				prompt = "screen"
		"MUSIC_PLAY", "MUSIC_STOP", "MUSIC_END", "MUSIC_PAUSE", "MUSIC_RESUME":
			game.event_music(step, kind)
		"EVT_STOP_BEGIN":
			escape_at = int(state["cursor"]) + 1
			escape_overlay = str(step.get("after_overlay", ""))
		"SCREEN_FX":
			if not game.screen_fx(step):
				unported(kind + ":" + str(step.get("kind", "")), state, false)
		"ENTITY_FX":
			game.entity_fx(step)
		"ANIM_ONCE", "ACTION_ANIM":
			pause = game.animation_step(step)
		"CARRY":
			var item: Node2D = game.carry(step)
			var wait: Variant = step.get("wait")
			if is_instance_valid(item) and (wait == null or (str(wait).strip_edges().to_lower() not in ["0", "false", "f", "no", "n", "off"] if wait is String else bool(wait))):
				carry_wait = item
		"LOOP_START":
			state["loop_at"] = int(state["cursor"])
		"LOOP_END":
			if int(state["loop_at"]) >= 0:
				state["cursor"] = int(state["loop_at"])
				pause = maxf(pause, 0.0167)
		"DEV_CMD":
			if not game.development_command(step):
				unported(kind + ":" + str(step.get("cmd", "")), state, true)
		"MINIGAME_PLAY":
			# The original game explicitly disables its external seed-catching package.
			# Only this authored legacy command is a no-op; unknown activities still roll back.
			if str(step.get("game", "")).strip_edges() != "raindodge":
				unported(kind, state, true)
		"3D_ROTATE":
			# The field stays orthographic; the race view owns its independent projection.
			# Only the authored race exit's reset is fulfilled here.
			if state["id"] != "ev_racing_exit" or game.on(step.get("on", true)):
				unported(kind, state, true)
		_:
			unported(kind, state, true)


func _move_sync_key(step: Dictionary) -> String:
	var key := str(step.get("move_sync", "")).strip_edges()
	return key if not key.is_empty() else str(step.get("sync", "")).strip_edges()

func _move_step(step: Dictionary, state: Dictionary) -> void:
	var parallel: Variant = step.get("parallel", [])
	if parallel is Array and not parallel.is_empty():
		var wait: bool = game.on(step.get("wait", true))
		for part in parallel:
			if part is Dictionary:
				var movement := step.duplicate()
				movement.merge(part, true)
				_move_actors(movement, wait)
		return

	var tag := _move_sync_key(step)
	var bundle: Array[Dictionary] = [step]
	if not tag.is_empty():
		var steps: Array = state["steps"]
		var next := int(state["cursor"])
		while next < steps.size() and steps[next] is Dictionary:
			var entry: Dictionary = steps[next]
			if str(entry.get("type", "")).to_upper() != "MOVE" or _move_sync_key(entry) != tag or (entry.get("parallel") is Array and not entry["parallel"].is_empty()):
				break
			bundle.append(entry)
			next += 1
		state["cursor"] = next
	for movement: Dictionary in bundle:
		_move_actors(movement, bundle.size() > 1 or game.on(movement.get("wait", false)))

static func formation_offset(step: Dictionary, index: int, count: int) -> Vector2:
	if count < 2:
		return Vector2.ZERO
	var spacing := maxf(0.0, FieldArt.number(step.get("spacing"), 50.0))
	var layout := ""
	for key: String in ["group", "layout", "group_layout", "formation"]:
		layout = str(step.get(key, "") if step.get(key) != null else "").strip_edges().to_lower()
		if not layout.is_empty():
			break
	match layout:
		"left", "l": return Vector2.LEFT * spacing * index
		"right", "r": return Vector2.RIGHT * spacing * index
		"up", "top", "u": return Vector2.UP * spacing * index
		"down", "bottom", "d": return Vector2.DOWN * spacing * index
		_: return Vector2.from_angle(-PI * 0.5 + TAU * index / count) * spacing

func _apply_move_facing(actor, step: Dictionary) -> bool:
	var direction := str(step.get("dir", "")).strip_edges().to_lower()
	if direction.is_empty():
		direction = str(step.get("face", "")).strip_edges().to_lower()
	match direction:
		"l": direction = "left"
		"r": direction = "right"
		"player", "face_player", "toward_player", "to_player", "look_player":
			if actor == game.player:
				return true
			direction = "left" if game.player.position.x < actor.position.x else "right"
		"left", "right": pass
		_: return false
	actor.set_dir(direction)
	return true

func _move_actors(step: Dictionary, wait: bool) -> void:
	var points: PackedVector2Array = game.waypoints(step.get("pos"))
	var actors: Array = game.actor_list(step.get("target", "player"))
	var pose := str(step.get("move_anim", "") if step.get("move_anim") != null else "").strip_edges()
	if pose.is_empty():
		pose = str(step.get("path_anim", "") if step.get("path_anim") != null else "").strip_edges()
	for index in actors.size():
		var actor = actors[index]
		if points.is_empty():
			if _apply_move_facing(actor, step):
				actor.stop_for_facing()
				if actor == game.player:
					game._clear_walk_route()
			continue
		var offset := formation_offset(step, index, actors.size())
		var actor_points := points
		if not offset.is_zero_approx():
			actor_points = points.duplicate()
			for point_index in actor_points.size():
				actor_points[point_index] += offset
		if FieldArt.on(step.get("instant", false)):
			actor.stop_for_facing()
			actor.position = actor_points[-1]
			actor.previous = actor.position
			actor.origin = actor.position
			_apply_move_facing(actor, step)
			actor.set_instant_move_pose(pose)
			continue
		_apply_move_facing(actor, step)
		var settings: Dictionary = game.data.characters.get(actor.actor_id, {})
		var mask_nav: bool = actor == game.player or game.on(settings.get("mask_nav", false))
		# Pygame's EVENT_MOVE_FORCE_DEFAULT is true: omitted flags are staging,
		# not terrain navigation. An explicit false opts a mask walker in.
		var raw: Variant = step.get("force", step.get("ignore_mask", step.get("noclip")))
		var force: bool = raw == null or str(raw).strip_edges().is_empty() or FieldArt.on(raw)
		var walk: Callable = game._field_walkable.bind(actor) if mask_nav and not force else Callable()
		actor.motion_scripted(actor_points, Pace.DIRECT_SPEED * float(step.get("speed", 1.0)),
			game.on(step.get("loop", false)), pose, walk)
		if wait and not actor.path_loop and not motion_wait.has(actor):
			motion_wait.append(actor)
