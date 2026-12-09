extends RefCounted
## Geometry for the original rail racing game. Distances are measured along the sampled curve.
var controls := PackedVector2Array()
var polyline := PackedVector2Array()
var segment_lengths := PackedFloat64Array()
var cumulative := PackedFloat64Array()
var length := 0.0
var closed := true

func build(rows: Array, loop := true, tension := 0.0, samples := 20) -> void:
	closed = loop
	controls.clear()
	polyline.clear()
	segment_lengths.clear()
	cumulative = PackedFloat64Array([0.0])
	for row in rows:
		if row is Array and row.size() >= 2:
			controls.append(Vector2(float(row[0]), float(row[1])))
	if closed and controls.size() > 1 and controls[0] == controls[-1]:
		controls.remove_at(controls.size() - 1)
	if controls.size() < 2:
		controls = PackedVector2Array([Vector2(160, 240), Vector2(480, 240)])
	var segments := controls.size() if closed else controls.size() - 1
	var divisions := clampi(samples, 4, 64)
	for i in segments:
		var p0 := _control(i - 1)
		var p1 := _control(i)
		var p2 := _control(i + 1)
		var p3 := _control(i + 2)
		for j in divisions + int(i == segments - 1):
			polyline.append(cardinal(p0, p1, p2, p3, float(j) / divisions, tension))
	if closed:
		# Preserve the reference loop's repeated sample and its epsilon-length segment.
		polyline.append(polyline[0])
	for i in polyline.size() - 1:
		var d := maxf(0.000001, polyline[i].distance_to(polyline[i + 1]))
		segment_lengths.append(d)
		cumulative.append(cumulative[-1] + d)
	length = cumulative[-1]

static func cardinal(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, weight: float, tension: float) -> Vector2:
	var t := clampf(weight, 0.0, 1.0)
	var t2 := t * t
	var t3 := t2 * t
	var scale := (1.0 - clampf(tension, 0.0, 1.0)) * 0.5
	return (2.0 * t3 - 3.0 * t2 + 1.0) * p1 + (-2.0 * t3 + 3.0 * t2) * p2 + \
		(t3 - 2.0 * t2 + t) * scale * (p2 - p0) + (t3 - t2) * scale * (p3 - p1)

func _control(index: int) -> Vector2:
	return controls[posmod(index, controls.size()) if closed else clampi(index, 0, controls.size() - 1)]

func wrap_s(progress: float) -> float:
	return fposmod(progress, length) if closed and length > 0.000001 else clampf(progress, 0.0, length)

func segment_at(progress: float) -> int:
	var s := wrap_s(progress)
	var lo := 0
	var hi := segment_lengths.size() - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if s > cumulative[mid + 1]:
			lo = mid + 1
		else:
			hi = mid
	return lo

func sample(progress: float) -> Vector4:
	# x, y, heading, and local change in heading (radians).
	if polyline.size() < 2:
		return Vector4.ZERO
	var s := wrap_s(progress)
	var i := segment_at(s)
	var pos := polyline[i].lerp(polyline[i + 1], clampf((s - cumulative[i]) / segment_lengths[i], 0.0, 1.0))
	var heading := (polyline[i + 1] - polyline[i]).angle()
	var j := segment_at(s + clampf(length * 0.01, 4.0, 12.0))
	var ahead := (polyline[j + 1] - polyline[j]).angle()
	return Vector4(pos.x, pos.y, heading, absf(angle_difference(heading, ahead)))

func lookahead_turn(progress: float, ahead: float) -> float:
	var best := 0.0
	for i in range(1, 9):
		best = maxf(best, sample(progress + ahead * (float(i) / 8.0)).w)
	return best

func nearest_s(at: Vector2) -> float:
	var best := INF
	var best_s := 0.0
	for i in segment_lengths.size():
		var from := polyline[i]
		var delta := polyline[i + 1] - from
		var span := segment_lengths[i]
		var t := clampf((at - from).dot(delta) / (span * span), 0.0, 1.0)
		var d2 := at.distance_squared_to(from + delta * t)
		if d2 < best:
			best = d2
			best_s = cumulative[i] + span * t
	return best_s

func lane_point(progress: float, side: float, lane_width: float) -> Vector2:
	var data := sample(progress)
	return Vector2(data.x, data.y) + Vector2(-sin(data.z), cos(data.z)) * side * lane_width
