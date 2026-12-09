extends RefCounted
## Pygame advances 1.6 world pixels at each 60Hz simulation step. A click
## follows the 5px (or 3px fallback) grid one waypoint per tick, discarding
## leftover travel when it reaches a waypoint. Reproduce that elapsed pace
## while keeping Godot's smoothed paths and render rate.
const REFERENCE_HZ := 60.0
const STEP_PX := 1.6
const DIRECT_SPEED := REFERENCE_HZ * STEP_PX
const COARSE_GRID := 5
const ANIM_MS := 150.0
const JUMP_ANIM_MS := 280.0

static func grid_speed(direction: Vector2, grid: int = COARSE_GRID, per_tick: float = STEP_PX) -> float:
	var vector := direction.abs()
	if vector.is_zero_approx():
		return 0.0
	var cell := maxf(1.0, float(grid))
	var advance := maxf(0.01, per_tick)
	# A full legacy waypoint takes another tick at exact equality because it
	# only gets removed when the remainder is strictly below the advance.
	var cardinal_ticks := floorf(cell / advance + 0.000001) + 1.0
	var diagonal_ticks := floorf(cell * sqrt(2.0) / advance + 0.000001) + 1.0
	var diagonal_cells := minf(vector.x, vector.y) / cell
	var cardinal_cells := absf(vector.x - vector.y) / cell
	return direction.length() * REFERENCE_HZ / (cardinal_ticks * cardinal_cells + diagonal_ticks * diagonal_cells)

static func object_anim_seconds(info: Dictionary) -> float:
	var raw: Variant = info.get("anim_delay_ms", info.get("anim_delay", ANIM_MS))
	return maxf(16.0, _number(raw, ANIM_MS)) / 1000.0

static func effect_anim_seconds(info: Dictionary, step: Dictionary) -> float:
	var override: Variant = step.get("anim_delay_ms", step.get("frame_ms", step.get("delay")))
	var seconds := maxf(0.016, _number(override, object_anim_seconds(info) * 1000.0) / 1000.0)
	var speed := _number(step.get("speed", step.get("anim_speed", 1.0)), 1.0)
	return maxf(0.016, seconds / (speed if speed > 0.0 else 1.0))

static func _number(raw: Variant, fallback: float) -> float:
	return float(raw) if str(raw).is_valid_float() else fallback
