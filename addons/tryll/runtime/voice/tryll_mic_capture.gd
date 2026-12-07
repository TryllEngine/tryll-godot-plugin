# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllMicCapture
extends RefCounted
## Captures the microphone as stereo float frames for a voice input.
##
## [method start] opens the input with the [AudioServer] input API ([method AudioServer.set_input_device_active]);
## [method read_frames] returns what arrived since the last call; [method stop] closes it again. In a game, when the
## input API cannot be opened, it falls back to the classic route: an [AudioStreamPlayer] playing an
## [AudioStreamMicrophone] into a silent bus named [constant BUS_NAME] that holds an [AudioEffectCapture]. The editor
## never adds a bus.
## [br][br]
## The microphone needs the project setting [code]audio/driver/enable_input[/code] (off by default; it takes effect
## after a restart). [method is_input_enabled] reads it, [method list_devices] lists the recording devices.
## [codeblock]
## var mic := TryllMicCapture.new()
## mic.output_sample_rate = TryllMicCapture.preferred_sample_rate()
## if mic.start("", self) == OK:
##     # every frame:
##     voice_handle.send_audio_frames(mic.read_frames())
## [/codeblock]
## Frames come at the device rate. Set [member output_sample_rate] to the rate the voice input was created with and
## frames that come at another rate (the bus route runs at the mix rate) are resampled linearly to it. Call every
## method from the main thread.
## [br][br]
## The input device, the input stream and the capture bus belong to the whole [AudioServer], so captures that run
## at the same time share them: the input is closed, the capture bus removed and the previous input device put back
## only when the last running capture stops. Concurrent captures also share one input buffer, so each of them
## receives only part of the frames; run one capture at a time for a complete signal.

## How the microphone is read.
enum Mode {
	## Not capturing.
	NONE = 0,
	## [AudioServer] input API.
	DIRECT = 1,
	## Bus with an [AudioEffectCapture] (games only).
	BUS = 2,
}

## Project setting that turns on audio input.
const SETTING_ENABLE_INPUT := "audio/driver/enable_input"
## Entry of [method AudioServer.get_input_device_list] that follows the system default device.
const DEFAULT_DEVICE := "Default"
## Name of the capture bus of the fallback route.
const BUS_NAME := "TryllMicCapture"
## Volume of the capture bus: the audio still reaches its effects but is not heard.
const BUS_VOLUME_DB := -80.0
## Rate used when the audio server reports none.
const FALLBACK_SAMPLE_RATE := 48000
## Failure message when [constant SETTING_ENABLE_INPUT] is off.
const INPUT_OFF_MESSAGE := "Microphone input is off. Turn on Project Settings > Audio > Driver > Enable Input and restart."

## Rate of the frames [method read_frames] returns. 0 returns them at the device rate.
var output_sample_rate: int = 0
## Why the last [method start] failed; empty after a successful start.
var last_error_message: String = ""

# Shared AudioServer state, counted over every TryllMicCapture of the process.
# Captures that hold the capture bus (BUS route, from _acquire_bus until _stop_bus).
static var _bus_users: int = 0
# True while the capture bus was added by a capture (not by the project's bus layout); it is removed with its last user.
static var _bus_owned: bool = false
# Captures running on the DIRECT route.
static var _direct_users: int = 0
# The input device that was selected before a capture first changed it, put back when the last capture stops.
static var _saved_device: String = ""
static var _device_saved: bool = false

var _mode: int = Mode.NONE
var _source_rate: int = 0
var _max_frames: int = 0
var _player: AudioStreamPlayer = null
var _capture: AudioEffectCapture = null
var _holds_bus: bool = false
var _rs_tail: PackedVector2Array = PackedVector2Array()
var _rs_phase: float = 0.0


## True when the project setting [constant SETTING_ENABLE_INPUT] is on.
static func is_input_enabled() -> bool:
	return bool(ProjectSettings.get_setting(SETTING_ENABLE_INPUT, false))


## The recording devices of the system, without the [constant DEFAULT_DEVICE] entry. Empty means no microphone.
static func list_devices() -> PackedStringArray:
	var devices := PackedStringArray()
	for device: String in AudioServer.get_input_device_list():
		if device != DEFAULT_DEVICE and not device.is_empty():
			devices.append(device)
	return devices


## True when [param device] names the system default (empty or [constant DEFAULT_DEVICE]).
static func is_default_device(device: String) -> bool:
	var trimmed := device.strip_edges()
	return trimmed.is_empty() or trimmed == DEFAULT_DEVICE


## The rate to declare to a voice input: [method AudioServer.get_input_mix_rate], else the output mix rate, else
## [constant FALLBACK_SAMPLE_RATE].
static func preferred_sample_rate() -> int:
	var rate := int(AudioServer.get_input_mix_rate())
	if rate <= 0:
		rate = int(AudioServer.get_mix_rate())
	if rate <= 0:
		rate = FALLBACK_SAMPLE_RATE
	return rate


## Opens the microphone [param device] (empty or [constant DEFAULT_DEVICE] = the system default). [param host] is
## the node the fallback route adds its player to; without one (or in the editor) there is no fallback.
## [param buffer_seconds] (at least 1) caps how much audio one [method read_frames] returns: when more is waiting,
## the oldest is dropped. Returns [constant OK], or an error with [member last_error_message] set. A second call
## while capturing returns [constant OK] and changes nothing.
func start(device: String = "", host: Node = null, buffer_seconds: float = 2.0) -> Error:
	if _mode != Mode.NONE:
		return OK
	last_error_message = ""
	if not is_input_enabled():
		last_error_message = INPUT_OFF_MESSAGE
		return ERR_UNAVAILABLE
	_apply_device(device)
	var err := AudioServer.set_input_device_active(true)
	if err == OK:
		_mode = Mode.DIRECT
		_direct_users += 1
		_source_rate = int(AudioServer.get_input_mix_rate())
	elif not Engine.is_editor_hint() and host != null and is_instance_valid(host) and host.is_inside_tree():
		var direct_error := err
		err = _start_bus(host, maxf(1.0, buffer_seconds))
		if err != OK:
			last_error_message = "the audio input could not be opened (%s; capture bus: %s)" % [
				error_string(direct_error), error_string(err)]
	else:
		last_error_message = "the audio input could not be opened (%s)" % error_string(err)
	if err != OK:
		_mode = Mode.NONE
		_restore_device_if_unused()
		return err
	if _source_rate <= 0:
		_source_rate = preferred_sample_rate()
	_max_frames = int(maxf(1.0, buffer_seconds) * _source_rate)
	_rs_tail = PackedVector2Array()
	_rs_phase = 0.0
	return OK


## Closes the microphone and puts back the input device that was selected before [method start]. While another
## capture is still running, the shared input (and the capture bus) stays open for it and the device is put back
## when that last capture stops. Safe to call when not capturing.
func stop() -> void:
	match _mode:
		Mode.DIRECT:
			_direct_users = maxi(0, _direct_users - 1)
			if _direct_users == 0:
				AudioServer.set_input_device_active(false)
		Mode.BUS:
			_stop_bus()
	_mode = Mode.NONE
	_restore_device_if_unused()
	_rs_tail = PackedVector2Array()
	_rs_phase = 0.0


## True while the microphone is open.
func is_capturing() -> bool:
	return _mode != Mode.NONE


## The route in use (a [enum Mode] value).
func get_mode() -> int:
	return _mode


## The frames that arrived since the last call (at most the [code]buffer_seconds[/code] given to [method start],
## the newest ones), resampled to [member output_sample_rate] when that is set. Empty when not capturing.
func read_frames() -> PackedVector2Array:
	var frames := PackedVector2Array()
	match _mode:
		Mode.DIRECT:
			var available := AudioServer.get_input_frames_available()
			if available > 0:
				frames = AudioServer.get_input_frames(available)
		Mode.BUS:
			if _capture != null:
				var waiting := _capture.get_frames_available()
				if waiting > 0:
					frames = _capture.get_buffer(waiting)
		_:
			return frames
	if _max_frames > 0 and frames.size() > _max_frames:
		frames = frames.slice(frames.size() - _max_frames)
	return resample_frames(frames, _source_rate)


## The rate of the frames [method read_frames] returns: [member output_sample_rate] when set, else the device rate
## (while capturing) or [method preferred_sample_rate].
func get_sample_rate() -> int:
	if output_sample_rate > 0:
		return output_sample_rate
	if _source_rate > 0 and _mode != Mode.NONE:
		return _source_rate
	return preferred_sample_rate()


## The rate the device delivers at while capturing, 0 when not capturing.
func get_source_sample_rate() -> int:
	return _source_rate if _mode != Mode.NONE else 0


func _apply_device(device: String) -> void:
	if is_default_device(device):
		return
	var wanted := device.strip_edges()
	var current := AudioServer.input_device
	if current == wanted:
		return
	# Only the device chosen before the first change is remembered: a capture that switches again while another
	# runs must not make that switched device the one put back at the end.
	if not _device_saved:
		_saved_device = current
		_device_saved = true
	AudioServer.input_device = wanted


static func _restore_device_if_unused() -> void:
	if _bus_users + _direct_users > 0:
		return
	if _device_saved:
		AudioServer.input_device = _saved_device
	_device_saved = false
	_saved_device = ""


func _start_bus(host: Node, buffer_seconds: float) -> Error:
	_acquire_bus(buffer_seconds)
	_player = AudioStreamPlayer.new()
	_player.name = BUS_NAME
	_player.stream = AudioStreamMicrophone.new()
	_player.bus = BUS_NAME
	host.add_child(_player)
	_player.play()
	if not _player.playing:
		_stop_bus()
		return ERR_CANT_OPEN
	_mode = Mode.BUS
	_source_rate = int(AudioServer.get_mix_rate())
	return OK


# Finds or adds the capture bus and its AudioEffectCapture (sized for buffer_seconds), counts this capture as one of
# its users and returns the bus index. _stop_bus releases it.
func _acquire_bus(buffer_seconds: float) -> int:
	var index := AudioServer.get_bus_index(BUS_NAME)
	if index < 0:
		AudioServer.add_bus()
		index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(index, BUS_NAME)
		_bus_owned = true
	# A muted bus might skip its effects, so it is kept quiet with its volume instead.
	AudioServer.set_bus_volume_db(index, BUS_VOLUME_DB)
	var shared := _bus_users > 0
	_capture = _bus_capture(index, buffer_seconds, shared)
	if not shared:
		_capture.clear_buffer()
	_bus_users += 1
	_holds_bus = true
	return index


# The AudioEffectCapture on bus index. The effect sizes its ring buffer once, when the bus instantiates it (inside
# add_bus_effect); setting buffer_length later has no effect. So a new effect gets its length before it is added,
# and an existing one whose buffer holds less than buffer_seconds at the mix rate is replaced, unless other captures
# are reading it (shared) and it must stay.
static func _bus_capture(index: int, buffer_seconds: float, shared: bool) -> AudioEffectCapture:
	var needed := int(ceilf(buffer_seconds * AudioServer.get_mix_rate()))
	for i in AudioServer.get_bus_effect_count(index):
		var effect := AudioServer.get_bus_effect(index, i)
		if effect is AudioEffectCapture:
			var existing := effect as AudioEffectCapture
			if shared or existing.get_buffer_length_frames() >= needed:
				return existing
			AudioServer.remove_bus_effect(index, i)
			break
	var capture := AudioEffectCapture.new()
	capture.buffer_length = buffer_seconds
	AudioServer.add_bus_effect(index, capture)
	return capture


func _stop_bus() -> void:
	if _player != null and is_instance_valid(_player):
		_player.stop()
		_player.queue_free()
	_player = null
	if _holds_bus:
		_holds_bus = false
		_bus_users = maxi(0, _bus_users - 1)
		if _bus_users == 0:
			# The effect is shared, so its buffer is only cleared once no other capture reads it.
			if _capture != null:
				_capture.clear_buffer()
			if _bus_owned:
				var index := AudioServer.get_bus_index(BUS_NAME)
				if index > 0:
					AudioServer.remove_bus(index)
				_bus_owned = false
	_capture = null


## Resamples [param frames] that arrive at [param from_rate] to [member output_sample_rate] by linear
## interpolation, keeping the read position and the last frame across calls (the state [method read_frames] uses,
## reset by [method start] and [method stop]). Returns [param frames] unchanged when either rate is not positive or
## both are equal. The output lags the input by at most one source frame.
func resample_frames(frames: PackedVector2Array, from_rate: int) -> PackedVector2Array:
	var to_rate := output_sample_rate
	if to_rate <= 0 or from_rate <= 0 or to_rate == from_rate:
		return frames
	var source := _rs_tail.duplicate()
	source.append_array(frames)
	var out := PackedVector2Array()
	var step := float(from_rate) / float(to_rate)
	var pos := _rs_phase
	while pos + 1.0 < source.size():
		var i := int(pos)
		out.append(source[i].lerp(source[i + 1], pos - i))
		pos += step
	var consumed := mini(int(pos), source.size())
	_rs_tail = source.slice(consumed)
	_rs_phase = pos - consumed
	return out
