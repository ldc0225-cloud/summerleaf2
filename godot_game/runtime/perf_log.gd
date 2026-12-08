extends RefCounted

const LIMIT := 7200
const DIRECTORY := "user://logs"

class Bucket:
	var dt := PackedFloat32Array()
	var physics := PackedFloat32Array()

var active := false
var rows: Dictionary = {}
var last := 0
var start := 0
var physics_ms := 0.0
var total := 0
var last_tag := ""

func begin() -> void:
	rows.clear()
	start = Time.get_ticks_usec()
	last = 0
	total = 0
	physics_ms = 0.0
	last_tag = ""
	active = true

func add_physics(elapsed_ms: float) -> void:
	if active:
		physics_ms += elapsed_ms

func sample(tag: String, skip: bool) -> bool:
	if not active:
		return false
	var now := Time.get_ticks_usec()
	var elapsed := float(now - last) / 1000.0
	var cpu := physics_ms
	physics_ms = 0.0
	var previous := last
	last = now
	var prior_tag := last_tag
	last_tag = tag
	if now - start >= 61_000_000 or total >= LIMIT:
		return true
	if skip or previous == 0 or tag != prior_tag or now - start < 1_000_000 or elapsed > 2000.0 or elapsed <= 0.0:
		return false
	if not rows.has(tag):
		rows[tag] = Bucket.new()
	var values: Bucket = rows[tag]
	values.dt.append(elapsed)
	values.physics.append(cpu)
	total += 1
	return false

func _stats(numbers: PackedFloat32Array) -> String:
	numbers.sort()
	var n := numbers.size()
	var mean := 0.0
	var slow := 0
	var late := 0
	for value in numbers:
		mean += value
		if value > 1000.0 / 60.0: late += 1
		if value > 1000.0 / 30.0: slow += 1
	if n == 0:
		return "frames=0"
	return "n=%d mean=%.2f median=%.2f p95=%.2f max=%.2f >16.67ms=%d >33.33ms=%d" % [
		n, mean / n, numbers[floori((n - 1) * 0.5)], numbers[ceili(n * 0.95) - 1],
		numbers[n - 1], late, slow]

func latest_report() -> String:
	var files := DirAccess.get_files_at(DIRECTORY)
	files.sort()
	for i in range(files.size() - 1, -1, -1):
		if files[i].begins_with("jjang-godot-perf-") and files[i].ends_with(".txt"):
			return DIRECTORY.path_join(files[i])
	return ""

func save() -> String:
	active = false
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK:
		return ""
	var timestamp := Time.get_datetime_string_from_system(true).replace(":", "-")
	var path := DIRECTORY.path_join("jjang-godot-perf-%s-%010d.txt" % [timestamp, Time.get_ticks_usec()])
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_line("JjangGame Godot performance log v1")
	file.store_line("OS: %s %s; renderer: %s" % [OS.get_name(), OS.get_version(), RenderingServer.get_current_rendering_method()])
	file.store_line("Frame samples are process-to-process wall time, not GPU timestamps. CPU physics excludes rendering.")
	for tag in rows:
		file.store_line("\n" + str(tag))
		file.store_line("frame_ms: " + _stats(rows[tag].dt))
		file.store_line("physics_ms: " + _stats(rows[tag].physics))
	file.close()
	return path
