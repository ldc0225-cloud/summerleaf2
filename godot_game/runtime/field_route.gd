extends RefCounted
## Incremental A* for tap-to-walk. Predicate uses the current authored mask and blockers.
const DELTAS := [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
	Vector2i(-1,-1), Vector2i(-1,1), Vector2i(1,-1), Vector2i(1,1)]
const GRID := [5, 3]
const MAX_VISITS := 3800
const SNAP_MAX := 48
var start := Vector2.ZERO
var goal := Vector2.ZERO
var step_size := 5
var found := false
var done := false
var waypoints := PackedVector2Array()
var pass_index := 0
var visits := 0
var walk: Callable
var sample_spacing := 2.0
var came: Dictionary = {}
var costs: Dictionary = {}
var checked: Dictionary = {}
var open: Array[Dictionary] = []

func setup(at: Vector2, target: Vector2, can_walk: Callable, spacing := 2.0) -> void:
	start = at
	walk = can_walk
	sample_spacing = spacing
	found = false
	done = false
	waypoints.clear()
	pass_index = 0
	visits = 0
	var snapped: Variant = snap(target, can_walk)
	if not snapped is Vector2:
		done = true
		return
	goal = snapped
	if at.distance_to(goal) <= 224.0 and is_clear(at, goal, can_walk, sample_spacing):
		waypoints.append(goal)
		found = true
		done = true
	else:
		_begin_pass()

static func snap(target: Vector2, allowed: Callable) -> Variant:
	if allowed.call(target):
		return target
	for radius in range(2, SNAP_MAX + 1, 2):
		var samples := maxi(8, ceili(TAU * radius / 3.0))
		for i in samples:
			var candidate := target + Vector2.from_angle(TAU * i / samples) * radius
			if allowed.call(candidate):
				return candidate
	return null

static func is_clear(a: Vector2, b: Vector2, allowed: Callable, spacing := 2.0) -> bool:
	var n := maxi(1, ceili(a.distance_to(b) / maxf(0.25, spacing)))
	for i in range(1, n + 1):
		if not allowed.call(a.lerp(b, float(i) / n)):
			return false
	return true

func _begin_pass() -> void:
	step_size = GRID[pass_index]
	visits = 0
	came.clear()
	costs.clear()
	checked.clear()
	open.clear()
	costs[Vector2i.ZERO] = 0.0
	_push({"cell": Vector2i.ZERO, "cost": 0.0, "priority": start.distance_to(goal)})

func _world(cell: Vector2i) -> Vector2:
	return start + Vector2(cell) * step_size

func _valid(cell: Vector2i) -> bool:
	if not checked.has(cell):
		checked[cell] = bool(walk.call(_world(cell)))
	return checked[cell]

func tick(max_visits := 96, budget_us := 1800) -> void:
	if done:
		return
	var deadline := Time.get_ticks_usec() + maxi(0, budget_us)
	var advanced := 0
	while advanced < maxi(1, max_visits):
		if advanced > 0 and budget_us > 0 and Time.get_ticks_usec() >= deadline:
			break
		if open.is_empty() or visits >= MAX_VISITS:
			pass_index += 1
			if pass_index < GRID.size():
				_begin_pass()
			else:
				done = true
				return
		var entry := _pop()
		var cell: Vector2i = entry["cell"]
		var cost := float(entry["cost"])
		advanced += 1
		if cost > float(costs[cell]) + 0.001:
			continue
		visits += 1
		var at := _world(cell)
		if at.distance_to(goal) <= step_size * 2.0 and is_clear(at, goal, walk, sample_spacing):
			_build(cell)
			done = true
			found = true
			return
		for delta: Vector2i in DELTAS:
			var next := cell + delta
			if not _valid(next):
				continue
			var diagonal := delta.x != 0 and delta.y != 0
			if diagonal and (not _valid(cell + Vector2i(delta.x, 0)) or not _valid(cell + Vector2i(0, delta.y))):
				continue
			var weight := cost + step_size * (sqrt(2.0) if diagonal else 1.0)
			if weight >= float(costs.get(next, INF)):
				continue
			var next_at := _world(next)
			if not is_clear(at, next_at, walk, sample_spacing):
				continue
			costs[next] = weight
			came[next] = cell
			_push({"cell": next, "cost": weight, "priority": weight + next_at.distance_to(goal)})

func _build(last: Vector2i) -> void:
	var cells: Array[Vector2i] = []
	while came.has(last):
		cells.append(last)
		last = came[last]
	cells.reverse()
	waypoints.clear()
	var prior := Vector2i.ZERO
	var direction := Vector2i.ZERO
	for cell in cells:
		var next_direction := cell - prior
		if direction != Vector2i.ZERO and direction != next_direction:
			waypoints.append(_world(prior))
		direction = next_direction
		prior = cell
	if prior != Vector2i.ZERO:
		waypoints.append(_world(prior))
	if waypoints.is_empty() or waypoints[-1].distance_to(goal) > 0.05:
		waypoints.append(goal)

func _push(row: Dictionary) -> void:
	open.append(row)
	var at := open.size() - 1
	while at > 0:
		var parent := (at - 1) >> 1
		if float(open[parent]["priority"]) <= float(row["priority"]):
			break
		open[at] = open[parent]
		at = parent
	open[at] = row

func _pop() -> Dictionary:
	var first := open[0]
	var last: Dictionary = open.pop_back()
	if open.is_empty():
		return first
	var at := 0
	while true:
		var left := at * 2 + 1
		if left >= open.size():
			break
		var right := left + 1
		var child := right if right < open.size() and float(open[right]["priority"]) < float(open[left]["priority"]) else left
		if float(last["priority"]) <= float(open[child]["priority"]):
			break
		open[at] = open[child]
		at = child
	open[at] = last
	return first
