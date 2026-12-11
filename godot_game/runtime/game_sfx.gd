extends Node
## Short, replaceable cues. Bounded voices + per-cue spacing keep fast taps and
## multi-sprite effects quiet. Background music remains independent.
const FOLDER := "sounds/game_sfx/"
# Relative dB, minimum repeat interval in ms, priority.
const CUES := {
	"ui_select": [-18.0, 85, 0],
	"ui_close": [-16.0, 100, 0],
	"dialogue_next": [-20.0, 85, 0],
	"item_pickup": [-14.0, 110, 1],
	"item_place": [-17.0, 130, 0],
	"bump": [-17.0, 420, 1],
	"splash": [-12.0, 190, 1],
	"water_drop": [-18.0, 160, 0],
	"pour": [-15.0, 180, 1],
	"whoosh": [-18.0, 160, 0],
	"fish_bite": [-11.0, 130, 2],
	"fish_tug": [-16.0, 185, 1],
	"fish_catch": [-12.0, 180, 2],
	"fish_escape": [-14.0, 180, 2],
	"game_start": [-14.0, 180, 2],
	"game_finish": [-12.0, 220, 2],
	"game_try_again": [-15.0, 220, 2],
	"bat_hit": [-14.0, 140, 1],
	"weed_pull": [-19.0, 125, 0],
}
const VOICES := 3
const GLOBAL_GAP_MS := 40
var streams: Dictionary = {}
var slots: Array[AudioStreamPlayer] = []
var priorities: Array[int] = []
var started: Array[int] = []
var recent: Dictionary = {}
var last_at := -100000
var enabled := true

func setup(data) -> void:
	for cue: String in CUES:
		var path: String = data.asset(FOLDER + cue + ".wav")
		var stream: AudioStreamWAV
		if ResourceLoader.exists(path, "AudioStreamWAV"):
			stream = load(path) as AudioStreamWAV
		elif not path.begins_with("res://") and FileAccess.file_exists(path):
			# Studio can preview fresh source-tree recordings without staging.
			stream = AudioStreamWAV.load_from_file(path)
		if stream != null:
			stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
			streams[cue] = stream
	for i in VOICES:
		var slot := AudioStreamPlayer.new()
		add_child(slot)
		slots.append(slot)
		priorities.append(0)
		started.append(0)

func _exit_tree() -> void:
	for slot in slots:
		slot.stop()
		slot.stream = null
	streams.clear()

func set_enabled(value: bool) -> void:
	enabled = value
	if not enabled:
		for slot in slots:
			slot.stop()
		recent.clear()
		last_at = -100000

func play_cue(cue: String) -> bool:
	if not enabled or not streams.has(cue):
		return false
	var config: Array = CUES[cue]
	var now := Time.get_ticks_msec()
	var previous := int(recent.get(cue, -100000))
	if now - previous < int(config[1]) or (int(config[2]) == 0 and now - last_at < GLOBAL_GAP_MS):
		return false
	var chosen := -1
	for i in slots.size():
		if not slots[i].playing:
			chosen = i
			break
		if priorities[i] < int(config[2]) and (chosen == -1 or priorities[i] < priorities[chosen]
				or (priorities[i] == priorities[chosen] and started[i] < started[chosen])):
			chosen = i
	if chosen == -1:
		return false
	var voice := slots[chosen]
	voice.stop()
	voice.stream = streams[cue]
	voice.volume_db = float(config[0])
	voice.play()
	priorities[chosen] = int(config[2])
	started[chosen] = now
	recent[cue] = now
	last_at = now
	return true
