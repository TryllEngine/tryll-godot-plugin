# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_lip_sync.svg")
class_name TryllLipSync
extends Node
## Applies the server's Oculus 15-viseme track to ARKit blend shapes, in time with the speech.
##
## The server sends viseme events (when the agent's [TryllVoiceProfile] has [member TryllVoiceProfile.emit_visemes]
## on) through the agent's [code]tts_visemes[/code] signal. Each frame this node finds the viseme that is audible
## now, blends it with the previous one over [member attack_decay_ms], and eases the face toward that pose.
## [br][br]
## [b]Clock.[/b] [member TryllSpeaker.consumed_samples] leads the audible position by one mixer block, so it is
## smoothed with [TryllTtsPlaybackClock], then the audio output latency ([method AudioServer.get_output_latency]) is
## taken off, and the smoothing delay is added back ([member compensate_smoothing_lag]).
## [br][br]
## [b]Setup.[/b] Point [member agent] at the [code]TryllAgent[/code] node (empty = the parent node) and
## [member speaker] at its [TryllSpeaker] (empty = the agent's speaker, else a [TryllSpeaker] next to or under this
## node). Faces are optional: [member mesh_paths] names [MeshInstance3D] nodes whose blend shapes are called like the
## ARKit channels ([code]jawOpen[/code], [code]mouthClose[/code], ...); only channels the map uses are written, so
## blinks and brows stay untouched. Without a mesh the node still reports [member active_viseme],
## [member applied_jaw_open], [member status_line] and [signal viseme_changed], enough to drive a 2D mouth or a meter.
## A code-created agent can be bound with [method bind_handle].
## [br][br]
## Kept apart from [TryllSpeaker] on purpose: many characters speak without a face, and the mapping is per rig.

## Emitted when another viseme event becomes active, or when the face returns to rest ([param viseme] 0).
## [param viseme] is a [code]TryllEnums.WIRE_VISEME_*[/code] value; [param weight] (0..1) is how far it opens.
signal viseme_changed(viseme: int, weight: float)

## Number of visemes.
const VISEME_COUNT := 15
## Viseme names by index ([code]TryllEnums.WIRE_VISEME_*[/code] order).
const VISEME_NAMES: PackedStringArray = ["sil", "PP", "FF", "TH", "DD", "kk", "CH", "SS", "nn", "RR", "aa", "E", "ih", "oh", "ou"]
## The jaw channel reported by [member applied_jaw_open].
const JAW_OPEN := "jawOpen"
## Lip closures (p/b/m and f/v), which must visibly close even when brief.
const CLOSURE_VISEMES: PackedInt32Array = [1, 2]

@export_group("Source")
## The TryllAgent node whose voice track is shown. Empty = the parent node.
@export var agent: NodePath = NodePath()
## The TryllSpeaker that plays the agent (the clock). Empty = the agent's speaker, else a TryllSpeaker next to or under this node.
@export var speaker: NodePath = NodePath()

@export_group("Face")
## MeshInstance3D nodes whose blend shapes are written. Empty = every MeshInstance3D under Face Root (when set).
@export var mesh_paths: Array[NodePath] = []
## Node searched for MeshInstance3D nodes when Mesh Paths is empty.
@export var face_root: NodePath = NodePath()

@export_group("Clock")
## Smooth the speaker's playback clock (TryllTtsPlaybackClock) instead of using the raw counter.
@export var smooth_playback_clock: bool = true
## How far back (seconds) the clock smoothing looks.
@export var clock_window_seconds: float = 1.5
## How far TryllSpeaker's consumed-samples counter runs ahead of what is audible, beyond the output latency. In Godot the speaker already subtracts what waits in its generator, so this is 0 by default; raise it if the face leads the voice on your audio device.
@export var output_lead_trim_ms: float = 0.0
## Subtract the audio output latency (AudioServer.get_output_latency()) from the clock.
@export var compensate_output_latency: bool = true
## Extra offset in milliseconds; positive shows each viseme earlier.
@export var sync_offset_ms: float = 0.0

@export_group("Envelope")
## Attack/decay across viseme boundaries, in milliseconds.
@export var attack_decay_ms: float = 50.0
## Global scale on every viseme pose. The authored table is deliberately full-strength (1.0); real rigs usually want less. Live-editable in a running game.
@export_range(0.0, 1.5, 0.01) var intensity: float = 0.4
## Exponential slew toward the target pose, in units per second. Lower = softer and more damped, higher = snappier. 0 disables smoothing (hard pops).
@export_range(0.0, 120.0, 0.1) var smoothing_per_second: float = 16.0
## Slew rate used while a lip closure (p/b/m, f/v) is active. Closures are brief, so the regular rate never lets the lips actually shut.
@export_range(0.0, 200.0, 0.1) var closure_smoothing_per_second: float = 60.0
## How long the final viseme of a turn may be held before the face returns to rest. A backstop for cancelled turns and dropped final frames; the server normally ends every turn with a rest event. 0 disables.
@export var max_hold_ms: float = 400.0
## Sample the viseme timeline ahead by the delay the smoothing and attack blend introduce (about 1/smoothing s plus half the attack), so changing the dampening does not shift sync. Leave on unless measuring the raw lag.
@export var compensate_smoothing_lag: bool = true

@export_group("Mapping")
## Oculus viseme → ARKit channel weights. Empty at runtime fills the hand-authored Oculus/VRChat default. Inspector-editable.
@export var map: Array[TryllVisemePose] = []:
	set(value):
		map = value
		_pose_table_dirty = true

@export_group("Diagnostics")
## Log, per viseme frame, how far ahead of playback it arrived. Negative means the audio it describes was already playing, so the face missed that stretch.
@export var log_frame_arrival: bool = false

@export_group("Apply")
## When false the pose is still evaluated but not written to the mesh.
@export var apply_to_mesh: bool = true

## How far ahead the timeline is sampled to cancel the smoothing delay, in ms: about [code]1000 / smoothing[/code]
## plus half the attack, or 0 when [member compensate_smoothing_lag] is off.
var smoothing_lag_ms: float:
	get:
		if not compensate_smoothing_lag:
			return 0.0
		return (1000.0 / smoothing_per_second if smoothing_per_second > 0.0 else 0.0) + 0.5 * attack_decay_ms

## True when at least one blend shape is bound.
var face_bound: bool:
	get:
		return _mapped_shapes > 0

## Output latency taken off the clock, in ms.
var output_latency_ms: float:
	get:
		return _output_latency_seconds * 1000.0

## Number of bound blend shapes (over every mesh).
var mapped_shapes: int:
	get:
		return _mapped_shapes

## The viseme shown now ([code]TryllEnums.WIRE_VISEME_*[/code]; 0 = rest).
var active_viseme: int:
	get:
		return _active_viseme

## The jaw opening applied now (0..1): the eased value when [member apply_to_mesh] is on, else the pose value.
var applied_jaw_open: float:
	get:
		return _applied_jaw_open

## One line describing the current state, for debug overlays.
var status_line: String:
	get:
		return _status_line

## Speaker sample position where the current turn's audio starts (set by each format announcement).
var turn_origin: int:
	get:
		return _turn_origin

## Sample rate of the current turn's audio, from the speaker's last format announcement; 0 before the first one.
## The face stays at rest while it is 0.
var tts_sample_rate: int:
	get:
		return _tts_sample_rate

var _offsets: PackedInt64Array = PackedInt64Array()
var _visemes: PackedInt32Array = PackedInt32Array()
var _weights: PackedFloat32Array = PackedFloat32Array()
var _clock: TryllTtsPlaybackClock = TryllTtsPlaybackClock.new()
var _channel_values: Dictionary = {}
var _prev_channel_values: Dictionary = {}
var _cur_channel_values: Dictionary = {}
var _smoothed_values: Dictionary = {}
var _poses_by_viseme: Array[Dictionary] = []
var _mapped_channels: PackedStringArray = PackedStringArray()
var _pose_table_dirty: bool = true
var _targets: Dictionary = {}
var _mapped_shapes: int = 0
var _face_root_node: Node = null
var _agent_node: Node = null
var _speaker_node: TryllSpeaker = null
var _bound_handle: Object = null
var _explicit_handle: bool = false
var _tts_sample_rate: int = 0
var _turn_origin: int = 0
var _output_latency_seconds: float = 0.0
var _active_viseme: int = 0
var _active_key: int = -2
var _applied_jaw_open: float = 0.0
var _last_turn_position: int = 0
var _last_tick_usec: int = 0
var _status_line: String = "starting…"


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_ensure_pose_table()
	_estimate_output_latency()
	if not mesh_paths.is_empty() or _face_root_has_children():
		_bind_meshes()
	_status_line = "ready"


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	_agent_node = _resolve_agent()
	_disconnect_speaker()
	_speaker_node = _resolve_speaker()
	if _agent_node == null and not _explicit_handle:
		TryllLog.warning("TryllLipSync: no TryllAgent assigned or found — no viseme track will arrive.")
	if _agent_node != null:
		if _agent_node.has_signal(&"agent_created") and not _agent_node.is_connected(&"agent_created", bind_agent):
			_agent_node.connect(&"agent_created", bind_agent)
		if _agent_node.has_signal(&"agent_destroyed") and not _agent_node.is_connected(&"agent_destroyed", _on_agent_destroyed):
			_agent_node.connect(&"agent_destroyed", _on_agent_destroyed)
	# A handle bound with bind_handle (possibly before this node entered the tree, when no speaker could be found)
	# is kept; it is reconnected to the speaker resolved now.
	if _explicit_handle and _bound_handle != null:
		_bind_to(_bound_handle)
	else:
		bind_agent()
	_last_tick_usec = Time.get_ticks_usec()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	if _agent_node != null and is_instance_valid(_agent_node):
		if _agent_node.has_signal(&"agent_created") and _agent_node.is_connected(&"agent_created", bind_agent):
			_agent_node.disconnect(&"agent_created", bind_agent)
		if _agent_node.has_signal(&"agent_destroyed") and _agent_node.is_connected(&"agent_destroyed", _on_agent_destroyed):
			_agent_node.disconnect(&"agent_destroyed", _on_agent_destroyed)
	# A handle bound with bind_handle survives a reparent: only the speaker, which depends on the place in the tree,
	# is let go. An agent node's handle is looked up again on the next _enter_tree.
	if _explicit_handle:
		_disconnect_speaker()
		_speaker_node = null
	else:
		_unbind()
	_clock.reset()
	_smoothed_values.clear()


func _process(_delta: float) -> void:
	if Engine.is_editor_hint():
		return
	var now := Time.get_ticks_usec()
	var dt := (now - _last_tick_usec) / 1000000.0 if _last_tick_usec > 0 else 0.0
	_last_tick_usec = now
	_refresh_speaker()
	_last_turn_position = _current_turn_relative_samples()
	evaluate_at(_last_turn_position, _tts_sample_rate)
	if apply_to_mesh:
		apply_pose(dt)


## Why [param agent_node] will send no viseme track, or an empty string when its voice profile has
## [member TryllVoiceProfile.emit_visemes] on (or when [param agent_node] is null). Shown by the inspector and logged
## when the agent is bound.
static func viseme_setup_problem(agent_node: Node) -> String:
	if agent_node == null or not is_instance_valid(agent_node):
		return ""
	var voice: Variant = agent_node.get(&"voice")
	if not (voice is TryllVoiceProfile):
		return "agent '%s' has no Voice profile, so no viseme track will arrive. Assign a TryllVoiceProfile with Emit Visemes on." % agent_node.name
	var profile := voice as TryllVoiceProfile
	if not profile.emit_visemes:
		return "voice profile '%s' has Emit Visemes off, so no viseme track will arrive. Enable Emit Visemes on the agent's voice profile." % _resource_label(profile)
	return ""


## The hand-authored default map, from published Oculus / VRChat viseme shape references (not derived from corpus
## statistics): one [TryllVisemePose] per viseme.
static func build_default_oculus_arkit_map() -> Array[TryllVisemePose]:
	var poses: Array[TryllVisemePose] = []
	poses.append(TryllVisemePose.make(0))
	poses.append(TryllVisemePose.make(1, {"mouthClose": 0.55, "mouthPressLeft": 0.45, "mouthPressRight": 0.45, "mouthPucker": 0.15}))
	poses.append(TryllVisemePose.make(2, {"jawOpen": 0.12, "mouthLowerDownLeft": 0.55, "mouthLowerDownRight": 0.55, "mouthFunnel": 0.15}))
	poses.append(TryllVisemePose.make(3, {"jawOpen": 0.18, "mouthStretchLeft": 0.25, "mouthStretchRight": 0.25, "mouthUpperUpLeft": 0.20, "mouthUpperUpRight": 0.20}))
	poses.append(TryllVisemePose.make(4, {"jawOpen": 0.22, "mouthClose": 0.15}))
	poses.append(TryllVisemePose.make(5, {"jawOpen": 0.32}))
	poses.append(TryllVisemePose.make(6, {"jawOpen": 0.18, "mouthFunnel": 0.45, "mouthPucker": 0.20}))
	poses.append(TryllVisemePose.make(7, {"jawOpen": 0.08, "mouthStretchLeft": 0.55, "mouthStretchRight": 0.55}))
	poses.append(TryllVisemePose.make(8, {"jawOpen": 0.14, "mouthClose": 0.20}))
	poses.append(TryllVisemePose.make(9, {"jawOpen": 0.16, "mouthPucker": 0.35, "mouthFunnel": 0.15}))
	poses.append(TryllVisemePose.make(10, {"jawOpen": 0.72}))
	poses.append(TryllVisemePose.make(11, {"jawOpen": 0.38, "mouthStretchLeft": 0.45, "mouthStretchRight": 0.45}))
	poses.append(TryllVisemePose.make(12, {"jawOpen": 0.28, "mouthStretchLeft": 0.28, "mouthStretchRight": 0.28}))
	poses.append(TryllVisemePose.make(13, {"jawOpen": 0.48, "mouthFunnel": 0.55, "mouthPucker": 0.25}))
	poses.append(TryllVisemePose.make(14, {"jawOpen": 0.28, "mouthPucker": 0.72, "mouthFunnel": 0.35}))
	return poses


## The name of [param viseme] ([code]sil[/code], [code]PP[/code], ...), or its number when out of range.
static func viseme_name(viseme: int) -> String:
	return VISEME_NAMES[viseme] if viseme >= 0 and viseme < VISEME_COUNT else str(viseme)


## Binds the face under [param root]: every [MeshInstance3D] below it (ignoring [member mesh_paths]).
func bind_face(root: Node) -> void:
	_face_root_node = root
	_bind_meshes(true)


## Binds to the agent node's current handle (its [code]agent[/code]); called when the agent is created. A handle
## bound with [method bind_handle] is kept.
func bind_agent() -> void:
	if _explicit_handle:
		return
	var handle := _handle_of(_agent_node)
	if handle == _bound_handle:
		return
	_unbind()
	if handle == null:
		return
	var problem := viseme_setup_problem(_agent_node)
	if not problem.is_empty():
		TryllLog.warning("TryllLipSync: " + problem)
	_bind_to(handle)


## Binds to [param handle] directly (any object with a [code]tts_visemes(node_name, events)[/code] signal, for
## example a code-created agent handle); null unbinds and goes back to the agent node. It may be called before the
## node enters the tree or before its [TryllSpeaker] exists: the speaker is found when it appears. The handle stays
## bound when the node is moved to another parent.
func bind_handle(handle: Object) -> void:
	_unbind()
	_explicit_handle = handle != null
	if handle != null:
		_bind_to(handle)
	else:
		bind_agent()


## A format announcement of the speaker: stores the rate, clears the buffered events and places the turn origin
## after any audio still queued from the previous turn. Connected to [signal TryllSpeaker.tts_format] while bound.
func handle_format(_node_name: String, rate: int, _channels: int, _bits_per_sample: int) -> void:
	_tts_sample_rate = rate
	_offsets.clear()
	_visemes.clear()
	_weights.clear()
	_active_key = -2
	if _speaker_node != null and is_instance_valid(_speaker_node):
		_turn_origin = _speaker_node.consumed_samples + _speaker_node.queued_samples
	else:
		_turn_origin = 0


## Viseme events of the agent: an [Array] of [code]{sample_offset: int, viseme: int, weight: float}[/code]
## dictionaries (objects with those properties also work). They are appended to the turn's timeline. Connected to
## the handle's [code]tts_visemes[/code] while bound.
func handle_visemes(_node_name: String, events: Array) -> void:
	if events.is_empty():
		return
	var first := _offsets.size()
	for event: Variant in events:
		var offset: Variant = null
		var viseme: Variant = null
		var weight: Variant = null
		if event is Dictionary:
			offset = event.get("sample_offset")
			viseme = event.get("viseme")
			weight = event.get("weight")
		elif event is Object and event != null:
			offset = (event as Object).get(&"sample_offset")
			viseme = (event as Object).get(&"viseme")
			weight = (event as Object).get(&"weight")
		if offset == null or viseme == null:
			continue
		_offsets.append(int(offset))
		_visemes.append(int(viseme))
		_weights.append(float(weight) if weight != null else 1.0)
	if log_frame_arrival and _tts_sample_rate > 0 and _offsets.size() > first:
		var ms := 1000.0 / _tts_sample_rate
		var lead := _offsets[first] - _last_turn_position
		TryllLog.info("TryllLipSync: viseme frame (%d events) starting at %.0f ms into the turn arrived %s%.0f ms %s" % [
			_offsets.size() - first, _offsets[first] * ms, "+" if lead >= 0 else "-", absf(lead * ms),
			"LATE (its audio was already playing)" if lead < 0 else "ahead of playback"])


## Number of viseme events buffered for the current turn.
func get_event_count() -> int:
	return _offsets.size()


## Index of the last buffered event whose offset is at or before [param sample] (binary search; 0 when none is).
func find_active_index(sample: int) -> int:
	var lo := 0
	var hi := _offsets.size() - 1
	var ans := 0
	while lo <= hi:
		var mid := (lo + hi) >> 1
		if _offsets[mid] <= sample:
			ans = mid
			lo = mid + 1
		else:
			hi = mid - 1
	return ans


## Evaluates the pose at [param turn_relative_samples] of the turn's audio at [param sample_rate]: sets
## [member active_viseme], the channel values ([method get_channel_values]), [member status_line], and emits
## [signal viseme_changed] when the active event changed. Called every frame; public for tools and tests.
func evaluate_at(turn_relative_samples: int, sample_rate: int) -> void:
	_ensure_pose_table()
	var count := _offsets.size()
	if count == 0 or sample_rate <= 0:
		_active_viseme = 0
		_applied_jaw_open = 0.0
		_channel_values.clear()
		_note_active(-1, 0, 1.0)
		return
	if turn_relative_samples < 0:
		turn_relative_samples = 0
	var idx := find_active_index(turn_relative_samples)
	# Safety net for the end of a turn. The server appends a rest terminator after the last viseme, but a cancelled
	# turn or a dropped final frame would otherwise leave the face parked on the last mouth shape. Past the hold
	# limit, rest.
	if idx == count - 1 and max_hold_ms > 0.0:
		var past := turn_relative_samples - _offsets[idx]
		if past > int(max_hold_ms * sample_rate / 1000.0):
			_active_viseme = 0
			_channel_values.clear()
			_applied_jaw_open = 0.0
			_status_line = "rest (past end of turn)"
			_note_active(-1, 0, 1.0)
			return
	_active_viseme = _visemes[idx]
	_fill_pose(idx, _cur_channel_values)
	# The blend destination must not alias either input: it clears dest first.
	var blended := false
	var attack := int(attack_decay_ms * sample_rate / 1000.0)
	if idx > 0 and attack > 0:
		var into := turn_relative_samples - _offsets[idx]
		if into < attack:
			_fill_pose(idx - 1, _prev_channel_values)
			var u := clampf(float(into) / float(attack), 0.0, 1.0)
			_blend(_prev_channel_values, _cur_channel_values, _smoothstep(u), _channel_values)
			blended = true
	if not blended:
		_channel_values = _cur_channel_values.duplicate()
	_applied_jaw_open = float(_channel_values.get(JAW_OPEN, 0.0))
	_status_line = "viseme %s @ %d  jaw %.2f" % [viseme_name(_active_viseme), turn_relative_samples, _applied_jaw_open]
	_note_active(idx, _active_viseme, _event_weight(idx))


## The channel values of the last [method evaluate_at] (channel name -> pose weight, before
## [member intensity] and easing).
func get_channel_values() -> Dictionary:
	return _channel_values.duplicate()


## The eased channel values written by the last [method apply_pose] (channel name -> 0..1, after
## [member intensity]).
func get_applied_values() -> Dictionary:
	return _smoothed_values.duplicate()


## Eases every mapped channel toward the evaluated pose over [param delta_seconds] and writes the bound blend shapes.
## Called every frame while [member apply_to_mesh] is on.
func apply_pose(delta_seconds: float) -> void:
	_ensure_pose_table()
	# A lip closure lasts about 70 ms; at the regular rate the jaw would still be on its way when the next shape
	# arrives, so p/b/m never visibly shut. While a closure is active, slew fast enough to land it.
	var rate := maxf(smoothing_per_second, closure_smoothing_per_second) if CLOSURE_VISEMES.has(_active_viseme) \
		else smoothing_per_second
	var k := 1.0 - exp(-rate * delta_seconds) if rate > 0.0 and delta_seconds > 0.0 else 1.0
	for channel: String in _mapped_channels:
		var target := float(_channel_values.get(channel, 0.0))
		if is_nan(target) or is_inf(target):
			continue
		target = clampf(target * intensity, 0.0, 1.0)
		var previous := float(_smoothed_values.get(channel, 0.0))
		var value := previous + (target - previous) * k
		if is_nan(value) or is_inf(value):
			value = target
		_smoothed_values[channel] = value
		var bound: Array = _targets.get(channel, [])
		for target_ref: Array in bound:
			var mesh := target_ref[0] as MeshInstance3D
			if mesh != null and is_instance_valid(mesh):
				mesh.set_blend_shape_value(int(target_ref[1]), value)
	_applied_jaw_open = float(_smoothed_values.get(JAW_OPEN, 0.0))


## Rebuilds the pose table from [member map] (or the default map when it is empty) and rebinds the meshes. Call it
## after editing a pose inside the map at runtime.
func rebuild_pose_table() -> void:
	_pose_table_dirty = true
	_ensure_pose_table()
	if _mapped_shapes > 0:
		_bind_meshes()


# -- Binding ---------------------------------------------------------------------


func _bind_to(handle: Object) -> void:
	_bound_handle = handle
	if handle.has_signal(&"tts_visemes") and not handle.is_connected(&"tts_visemes", handle_visemes):
		handle.connect(&"tts_visemes", handle_visemes)
	if _speaker_node == null or not is_instance_valid(_speaker_node):
		_speaker_node = _resolve_speaker()
	if _speaker_node != null and not _speaker_node.tts_format.is_connected(handle_format):
		_speaker_node.tts_format.connect(handle_format)


func _on_agent_destroyed() -> void:
	if not _explicit_handle:
		_unbind()


func _unbind() -> void:
	if _bound_handle != null and is_instance_valid(_bound_handle) and _bound_handle.has_signal(&"tts_visemes") \
			and _bound_handle.is_connected(&"tts_visemes", handle_visemes):
		_bound_handle.disconnect(&"tts_visemes", handle_visemes)
	_bound_handle = null
	_disconnect_speaker()


func _disconnect_speaker() -> void:
	if _speaker_node != null and is_instance_valid(_speaker_node) and _speaker_node.tts_format.is_connected(handle_format):
		_speaker_node.tts_format.disconnect(handle_format)


# While a handle is bound but no live speaker is known (none existed at bind time, or it was freed), looks for one
# again and connects its format announcements. Called every frame.
func _refresh_speaker() -> void:
	if _bound_handle == null or (_speaker_node != null and is_instance_valid(_speaker_node)):
		return
	_speaker_node = _resolve_speaker()
	if _speaker_node != null and not _speaker_node.tts_format.is_connected(handle_format):
		_speaker_node.tts_format.connect(handle_format)


func _resolve_agent() -> Node:
	if not agent.is_empty():
		return get_node_or_null(agent)
	return get_parent()


func _resolve_speaker() -> TryllSpeaker:
	if not speaker.is_empty():
		return get_node_or_null(speaker) as TryllSpeaker
	if _agent_node != null and is_instance_valid(_agent_node):
		var agent_speaker: Variant = _agent_node.get(&"speaker")
		if agent_speaker is NodePath and not (agent_speaker as NodePath).is_empty():
			var found := _agent_node.get_node_or_null(agent_speaker as NodePath) as TryllSpeaker
			if found != null:
				return found
		elif agent_speaker is TryllSpeaker:
			return agent_speaker
	var places: Array[Node] = [self]
	if get_parent() != null:
		places.append(get_parent())
	if _agent_node != null and is_instance_valid(_agent_node) and not places.has(_agent_node):
		places.append(_agent_node)
	for place: Node in places:
		for child: Node in place.get_children():
			if child is TryllSpeaker:
				return child
	return null


static func _handle_of(agent_node: Node) -> Object:
	if agent_node == null or not is_instance_valid(agent_node):
		return null
	if agent_node.has_method(&"get_agent"):
		var from_method: Variant = agent_node.call(&"get_agent")
		return from_method as Object if from_method is Object else null
	for property: StringName in [&"agent", &"handle"]:
		var value: Variant = agent_node.get(property)
		if value is Object and value != null:
			return value
	return null


func _face_root_has_children() -> bool:
	var root := get_node_or_null(face_root) if not face_root.is_empty() else null
	return root != null and root.get_child_count() > 0


func _bind_meshes(ignore_paths: bool = false) -> void:
	_ensure_pose_table()
	var meshes: Array[MeshInstance3D] = []
	if not ignore_paths and not mesh_paths.is_empty():
		for path: NodePath in mesh_paths:
			var mesh := get_node_or_null(path) as MeshInstance3D
			if mesh != null:
				meshes.append(mesh)
	else:
		var root: Node = _face_root_node if _face_root_node != null and is_instance_valid(_face_root_node) else null
		if root == null and not face_root.is_empty():
			root = get_node_or_null(face_root)
		if root == null:
			root = self
		if root is MeshInstance3D:
			meshes.append(root)
		for found: Node in root.find_children("*", "MeshInstance3D", true, false):
			meshes.append(found as MeshInstance3D)
	# Bind only the channels the map uses: blinks, brows and expressions belong to whatever else animates the face.
	_targets.clear()
	_mapped_shapes = 0
	for mesh: MeshInstance3D in meshes:
		for channel: String in _mapped_channels:
			var index := mesh.find_blend_shape_by_name(StringName(channel))
			if index < 0:
				continue
			if not _targets.has(channel):
				_targets[channel] = []
			(_targets[channel] as Array).append([mesh, index])
			_mapped_shapes += 1
	if _mapped_shapes > 0:
		TryllLog.info("TryllLipSync: bound %d blend shapes on %d mesh(es)." % [_mapped_shapes, meshes.size()])


func _estimate_output_latency() -> void:
	_output_latency_seconds = AudioServer.get_output_latency() if compensate_output_latency else 0.0
	if is_nan(_output_latency_seconds) or _output_latency_seconds < 0.0:
		_output_latency_seconds = 0.0


# -- Timeline --------------------------------------------------------------------


func _current_turn_relative_samples() -> int:
	if _speaker_node == null or not is_instance_valid(_speaker_node) or _tts_sample_rate <= 0:
		return 0
	_clock.smooth = smooth_playback_clock
	_clock.window_seconds = clock_window_seconds
	_clock.output_lead_trim_ms = output_lead_trim_ms
	_clock.sample_rate = _tts_sample_rate
	var smoothed := _clock.evaluate(_speaker_node.consumed_samples, Time.get_ticks_usec() / 1000000.0)
	var clock := smoothed - int(_output_latency_seconds * _tts_sample_rate)
	var ahead_ms := sync_offset_ms + smoothing_lag_ms
	if ahead_ms != 0.0:
		clock += int(ahead_ms * _tts_sample_rate / 1000.0)
	return clock - _turn_origin


func _ensure_pose_table() -> void:
	if not _pose_table_dirty and _poses_by_viseme.size() == VISEME_COUNT:
		return
	_pose_table_dirty = false
	_poses_by_viseme.clear()
	for i in VISEME_COUNT:
		_poses_by_viseme.append({})
	var source: Array[TryllVisemePose] = map if not map.is_empty() else build_default_oculus_arkit_map()
	var channels: Dictionary = {}
	for pose: TryllVisemePose in source:
		if pose == null or pose.viseme < 0 or pose.viseme >= VISEME_COUNT:
			continue
		var dest: Dictionary = _poses_by_viseme[pose.viseme]
		for channel: String in pose.channels:
			if channel.is_empty():
				continue
			dest[channel] = float(pose.channels[channel])
			channels[channel] = true
	_mapped_channels = PackedStringArray(channels.keys())


func _fill_pose(index: int, dest: Dictionary) -> void:
	dest.clear()
	var viseme := _visemes[index]
	if viseme < 0 or viseme >= _poses_by_viseme.size():
		return
	# The server scales each shape by how loud that stretch of speech is, so quieter syllables open less. Closures
	# and rests always arrive at 1.
	var weight := _event_weight(index)
	var source: Dictionary = _poses_by_viseme[viseme]
	for channel: String in source:
		dest[channel] = float(source[channel]) * weight


func _event_weight(index: int) -> float:
	var weight := _weights[index]
	if not (weight > 0.0) or is_nan(weight):
		weight = 1.0
	return minf(weight, 1.0)


func _note_active(key: int, viseme: int, weight: float) -> void:
	if key == _active_key:
		return
	_active_key = key
	viseme_changed.emit(viseme, weight)


static func _smoothstep(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


static func _blend(a: Dictionary, b: Dictionary, u: float, dest: Dictionary) -> void:
	dest.clear()
	for channel: String in a:
		var av := float(a[channel])
		dest[channel] = av + (float(b.get(channel, 0.0)) - av) * u
	for channel: String in b:
		if dest.has(channel):
			continue
		dest[channel] = float(b[channel]) * u


static func _resource_label(resource: Resource) -> String:
	if not resource.resource_name.is_empty():
		return resource.resource_name
	if not resource.resource_path.is_empty() and not resource.resource_path.contains("::"):
		return resource.resource_path.get_file().get_basename()
	return "TryllVoiceProfile"
