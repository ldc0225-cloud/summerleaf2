extends Node2D
## Scene nodes stay at their feet for stable Y-sorting. Jump only offsets the art.
var visual := Sprite2D.new()
var shadow: Sprite2D
var data: RefCounted
var actor_id := ""
var instance_key := ""
var authored: Dictionary
var origin := Vector2.ZERO
var height_offset := 0.0
var right := false
var is_prop := false
var point_and_click := false
var anim_name := ""
var anim_data: Dictionary = {}
var frames: Array[Texture2D] = []
var anim_elapsed := 0.0
var anim_interval := 0.12
var animation_state := ""
var cached_frames: Dictionary = {}
var forced_anim := ""
var forced_time := 0.0
var path := PackedVector2Array()
var path_copy := PackedVector2Array()
var path_speed := 96.0
var path_loop := false
var following: Node2D
var record_trail := false
var trail := PackedVector2Array()
const TRAIL_STEP := 4.0
const TRAIL_CAP := 160
var follow_distance := 28.0
var follow_speed := 96.0
var base_zoom := 1.0
var event_zoom := 1.0
var event_zoom_origin := 1.0
var event_zoom_target := 1.0
var zoom_duration := 0.0
var zoom_elapsed := 0.0
var zoom_persist := false
var projection_skew := 0.0
var projection_tilt := 1.0
var ground_jump := 0.0
var event_hop_elapsed := 0.0
var event_hop_duration := 0.0
var event_hop_height := 0.0
var event_hop_loop := false
var previous := Vector2.ZERO

func setup(id: String, key: String, at: Vector2, entry: Dictionary, source: RefCounted, prop: bool, shade: Texture2D) -> void:
	data = source
	actor_id = id
	instance_key = key
	authored = entry
	origin = at
	position = at
	previous = at
	is_prop = prop
	height_offset = float(entry.get("height", 0.0))
	right = str(entry.get("dir", "left")).to_lower() == "right"
	z_index = clampi(int(entry.get("layer", 0)), -100, 100)
	if not prop:
		shadow = Sprite2D.new()
		shadow.texture = shade
		shadow.modulate = Color(0, 0, 0, 0.52)
		add_child(shadow)
	add_child(visual)
	set_base_zoom(float(entry.get("zoom", 1.0)))
	if prop:
		var spec: Dictionary = data.objects.get(id, {}).duplicate(true)
		spec.merge(entry, true)
		frames = data.object_frames(spec)
		anim_interval = maxf(0.016, float(spec.get("anim_delay", 120.0)) / 1000.0)
		draw_frame(0)
	else:
		select_animation("idle")

func change_skin(id: String) -> void:
	actor_id = id
	cached_frames.clear()
	animation_state = ""
	select_animation("idle")

func set_dir(direction: String) -> void:
	if direction == "right" or direction == "left":
		right = direction == "right"

func select_animation(next: String) -> void:
	if is_prop:
		return
	var state := next + ("_r" if right else "_l")
	if state != animation_state:
		animation_state = state
		anim_name = next
		if not cached_frames.has(state):
			cached_frames[state] = data.actor_frames(actor_id, next, right)
		anim_data = cached_frames[state]
		frames = anim_data["frames"]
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
		visual.offset.y = -tex.get_height() * 0.5

func motion(points: PackedVector2Array, speed: float, loop: bool = false) -> void:
	path = points.duplicate()
	path_copy = points.duplicate()
	path_speed = maxf(1.0, speed)
	path_loop = loop

func clear_motion() -> void:
	path.clear()
	path_copy.clear()
	path_loop = false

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

func _update_sprite_basis() -> void:
	var amount := base_zoom * event_zoom
	visual.transform.x = Vector2(amount, 0.0)
	visual.transform.y = Vector2(-projection_skew, 1.0) * (amount / projection_tilt)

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

func update_actor(dt: float) -> void:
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
	if is_instance_valid(following) and path.is_empty():
		var goal: Variant = following.trail_goal(follow_distance)
		if goal is Vector2:
			position = position.move_toward(goal, dt * follow_speed)
		else:
			var diff := following.position - position
			if diff.length() > follow_distance:
				position += diff.normalized() * minf(diff.length() - follow_distance, dt * follow_speed)
	if not path.is_empty():
		position = position.move_toward(path[0], dt * path_speed)
		if position.is_equal_approx(path[0]):
			path.remove_at(0)
			if path_loop and path.is_empty():
				path = path_copy.duplicate()
	if record_trail:
		_record_trail()
	var moved := position - previous
	if absf(moved.x) > 0.03:
		right = moved.x > 0
	previous = position
	if not is_prop:
		forced_time = maxf(0, forced_time - dt)
		var next := "walk" if moved.length_squared() > 0.004 else "idle"
		if ground_jump > 0.0:
			next = "jump"
		if forced_time > 0.0 and not forced_anim.is_empty():
			next = forced_anim
		select_animation(next)
	refresh_height()
	anim_elapsed += dt
	if frames.size() > 1:
		draw_frame(int(anim_elapsed / anim_interval))


func refresh_height() -> void:
	if is_instance_valid(shadow):
		shadow.scale = Vector2.ONE * clampf(1.0 - ground_jump / 100.0, 0.5, 1.0)
	visual.position.y = -height_offset - ground_jump
