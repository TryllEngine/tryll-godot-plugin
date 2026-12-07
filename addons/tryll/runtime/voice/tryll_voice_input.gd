# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_voice_input.svg")
class_name TryllVoiceInput
extends Node
## Speech-to-text from the microphone: owns one [TryllVoiceInputHandle] and feeds it from [TryllMicCapture].
##
## Capture is on demand. The microphone opens on [method begin_utterance] and closes when the final transcript
## arrives (or on [method end_utterance] / [method cancel_utterance]). While it is open, the node sends the new audio
## every [member pump_interval_ms]. A non-empty final transcript is sent to [member target_agent] (a
## [code]TryllAgent[/code] node) as a normal turn, unless that agent already has a turn in flight; leave
## [member target_agent] empty to only transcribe.
## [codeblock]
## @onready var voice: TryllVoiceInput = $Guard/TryllVoiceInput
##
## func _ready() -> void:
##     voice.transcript_update.connect(func(text: String, kind: int, _ms: int) -> void:
##         if kind == TryllEnums.TRANSCRIPT_UPDATE_KIND_PARTIAL:
##             $Partial.text = text)
##
## func _unhandled_input(event: InputEvent) -> void:
##     if event.is_action_pressed("talk"):
##         voice.begin_utterance()
##     elif event.is_action_released("talk"):
##         voice.end_utterance()
## [/codeblock]
## [b]Creation.[/b] With [member create_on_enable] the voice input is created as soon as the [TryllClientNode]
## session is ready (and again after every reconnect); otherwise call [method create_voice_input]. A voice input
## needs a session: a create made earlier waits for it.
## [br][br]
## [b]Microphone check.[/b] [method create_voice_input] and every [method begin_utterance] first check that a
## recording device exists (and that [code]audio/driver/enable_input[/code] is on). Without one the voice input is
## not created (no STT model is loaded), [member microphone_status] says why, one warning is logged, and the call
## emits [signal error] with [code]TryllErrorCode.MICROPHONE_UNAVAILABLE[/code] (except the automatic create, which
## may run before listeners connect: read [member microphone_status] at start-up). A later
## [method begin_utterance] that finds a microphone creates the voice input and emits
## [code]TryllErrorCode.VOICE_INPUT_STARTING[/code] for that call.
## [br][br]
## [b]Audio format.[/b] The node declares [method AudioServer.get_input_mix_rate] to the server, which resamples to
## the rate the STT model expects. Every signal is emitted on the main thread. In the editor the node does nothing;
## the editor's Chat reads its exported values with [method TryllVoiceInputConfig.from_node].
## @tutorial(Tryll docs): https://docs.tryllengine.com/v0.11/reference/client-api/godot/tryll-voice-input.html

## Emitted for each transcript update (partial and final). [param kind] is a
## [code]TryllEnums.TRANSCRIPT_UPDATE_KIND_*[/code] value; see [signal TryllVoiceInputHandle.transcript_update].
signal transcript_update(text: String, kind: int, audio_ms_consumed: int)
## Emitted on protocol-level errors.
signal error(error: TryllError)
## Emitted when the voice input handle is created.
signal voice_input_created()

## Whether the node has a microphone it can capture from.
enum MicrophoneStatus {
	## Not checked yet: no create_voice_input or begin_utterance has run.
	UNKNOWN = 0,
	## A recording device is present (the configured one, when a name is set).
	AVAILABLE = 1,
	## The system reports no recording device at all.
	NO_DEVICE = 2,
	## [member mic_device_name] names a device that is not connected.
	DEVICE_NOT_FOUND = 3,
	## The device could not be opened, or audio input is off in the project settings.
	CAPTURE_FAILED = 4,
}

## Shortest pump interval in milliseconds.
const MIN_PUMP_INTERVAL_MS := 10.0
## Message of [code]TryllErrorCode.UTTERANCE_IN_PROGRESS[/code].
const UTTERANCE_IN_PROGRESS_MESSAGE := "Utterance already in progress"
## Message of [code]TryllErrorCode.VOICE_INPUT_STARTING[/code].
const VOICE_INPUT_STARTING_MESSAGE := "Microphone found; voice input is starting. Try again shortly."
## Message of [code]TryllErrorCode.VOICE_INPUT_NOT_FOUND[/code] when no handle is ready.
const VOICE_INPUT_NOT_READY_MESSAGE := "VoiceInput not ready"
## Problem text when the system lists no recording device.
const NO_DEVICE_MESSAGE := "No microphone found. Voice input is disabled; text chat is unaffected."
## Warning when a final transcript arrives while the target agent is busy.
const DROPPED_TRANSCRIPT_WARNING := "TryllVoiceInput: dropping transcript; agent turn already in flight"

## STT model catalog name.
@export_custom(PROPERTY_HINT_NONE, "tryll:model=stt") var stt_model_name: String = TryllVoiceInputConfig.DEFAULT_MODEL_NAME
## Agent that receives the final transcript. Leave empty for transcribe-only mode.
@export var target_agent: NodePath = NodePath()
## Let server VAD close the utterance on silence (stop-on-silence mode).
@export var auto_finish_on_silence: bool = TryllVoiceInputConfig.DEFAULT_AUTO_FINISH_ON_SILENCE
## Hard timeout (ms) per utterance.
@export_range(0, 600000, 1, "or_greater") var max_utterance_ms: int = TryllVoiceInputConfig.DEFAULT_MAX_UTTERANCE_MS
## Silero VAD speech-probability threshold.
@export_range(0.0, 1.0, 0.01) var vad_threshold: float = TryllVoiceInputConfig.DEFAULT_VAD_THRESHOLD
## Silence duration (ms) that closes a speech segment.
@export_range(0, 10000, 1, "or_greater") var vad_min_silence_ms: int = TryllVoiceInputConfig.DEFAULT_VAD_MIN_SILENCE_MS
## Padding (ms) added around detected speech.
@export_range(0, 10000, 1, "or_greater") var vad_speech_pad_ms: int = TryllVoiceInputConfig.DEFAULT_VAD_SPEECH_PAD_MS
## Game words the recognizer should prefer, such as NPC, place and spell names it mishears. Relative path (resolved against Storage Data Folder) to a UTF-8 phrase list, one phrase per line. Empty disables hotword biasing. See the 'Bias Voice Input with Hotwords' guide.
@export_custom(PROPERTY_HINT_NONE, "tryll:file_picker=plain") var hotwords_storage_path: String = ""
## How strongly matched phrases are weighted against one another during beam search. Ignored when Hotwords Storage Path is empty.
@export_range(0.0, 10.0, 0.01, "or_greater") var hotwords_score: float = TryllVoiceInputConfig.DEFAULT_HOTWORDS_SCORE
## Microphone device name. Empty = system default.
@export var mic_device_name: String = ""
## PCM pump cadence in milliseconds.
@export_range(10.0, 1000.0, 1.0, "or_greater") var pump_interval_ms: float = 50.0
## Microphone ring-buffer length in seconds.
@export_range(1, 30, 1, "or_greater") var ring_buffer_seconds: int = 2
## Create the VoiceInput handle automatically once the TryllClient session is ready.
@export var create_on_enable: bool = true

## The live handle. Null until [method create_voice_input] completes, and again after a disconnect.
var voice: TryllVoiceInputHandle:
	get:
		return _voice

## Result of the last microphone check (a [enum MicrophoneStatus] value).
var microphone_status: int:
	get:
		return _microphone_status

## Why the microphone is unavailable, readable as-is. Empty when it is not.
var microphone_status_message: String:
	get:
		return _microphone_status_message

## Peak (0..1) of the last audio chunk sent, for a level meter.
var input_level: float:
	get:
		return _voice.get_last_peak() if _voice != null else 0.0

## Device list seam for tests and tools: when valid, [code]func() -> PackedStringArray[/code] replaces
## [method TryllMicCapture.list_devices].
var microphone_devices: Callable = Callable()

## Input-enabled seam for tests and tools: when valid, [code]func() -> bool[/code] replaces
## [method TryllMicCapture.is_input_enabled].
var input_enabled_probe: Callable = Callable()

var _voice: TryllVoiceInputHandle = null
var _microphone_status: int = MicrophoneStatus.UNKNOWN
var _microphone_status_message: String = ""
var _client: TryllClientNode = null
var _mic: TryllMicCapture = null
var _native_rate: int = 0
var _creating: bool = false
var _create_queued: bool = false
var _create_skipped_no_mic: bool = false
var _create_generation: int = 0
var _logged_mic_problem: String = ""
var _silent_capture: TryllSilentCaptureDetector = TryllSilentCaptureDetector.new()
var _logged_silent_capture: String = ""
var _utterance_override: Node = null
var _last_pump_msec: int = 0


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	var client := TryllClientNode.get_instance()
	if client == null:
		return
	_client = client
	if not client.connection_changed.is_connected(_on_connection_changed):
		client.connection_changed.connect(_on_connection_changed)
	if not client.create_session_complete.is_connected(_on_create_session_complete):
		client.create_session_complete.connect(_on_create_session_complete)
	# A voice input needs a session, not just a connection.
	if create_on_enable and client.is_session_ready() and not has_voice_input():
		_create(false)


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	if _client != null and is_instance_valid(_client):
		if _client.connection_changed.is_connected(_on_connection_changed):
			_client.connection_changed.disconnect(_on_connection_changed)
		if _client.create_session_complete.is_connected(_on_create_session_complete):
			_client.create_session_complete.disconnect(_on_create_session_complete)
	_client = null
	_create_queued = false
	destroy_voice_input()


func _process(_delta: float) -> void:
	if Engine.is_editor_hint() or _mic == null or not _mic.is_capturing():
		return
	var now := Time.get_ticks_msec()
	if now - _last_pump_msec < int(maxf(MIN_PUMP_INTERVAL_MS, pump_interval_ms)):
		return
	_last_pump_msec = now
	_pump()


## True while the handle exists and is valid.
func has_voice_input() -> bool:
	return _voice != null and _voice.is_valid()


## True while an utterance is open.
func is_utterance_active() -> bool:
	return _voice != null and _voice.is_utterance_active()


## True when the last check found no usable microphone ([constant MicrophoneStatus.NO_DEVICE],
## [constant MicrophoneStatus.DEVICE_NOT_FOUND] or [constant MicrophoneStatus.CAPTURE_FAILED]).
func is_microphone_unavailable() -> bool:
	return _microphone_status == MicrophoneStatus.NO_DEVICE \
		or _microphone_status == MicrophoneStatus.DEVICE_NOT_FOUND \
		or _microphone_status == MicrophoneStatus.CAPTURE_FAILED


## Creates the server-side voice input. Ignored when one already exists or is being created. Sets [member voice]
## and emits [signal voice_input_created] on success. Without a microphone it emits [signal error] with
## [code]TryllErrorCode.MICROPHONE_UNAVAILABLE[/code] instead. Before the session is ready the request waits for it.
func create_voice_input() -> void:
	_create(true)


## Disposes the handle, which releases the server-side voice input, and closes the microphone.
func destroy_voice_input() -> void:
	_invalidate_create_state()
	_stop_capture()
	if _voice == null:
		return
	if _voice.transcript_update.is_connected(_on_transcript_update):
		_voice.transcript_update.disconnect(_on_transcript_update)
	_voice.dispose()
	_voice = null


## Opens a new utterance and starts microphone capture. A non-empty final transcript is sent through
## [param agent_override] when given, otherwise through [member target_agent], unless that agent already has a turn
## in flight (then the transcript is dropped with a warning). Transcribe-only when both are empty. Errors arrive on
## [signal error].
func begin_utterance(agent_override: Node = null) -> void:
	if is_utterance_active():
		# Refuse before touching capture: the handle's own rejection would stop the live recording.
		error.emit(TryllError.make(TryllErrorCode.UTTERANCE_IN_PROGRESS, UTTERANCE_IN_PROGRESS_MESSAGE))
		return
	if not check_microphone():
		error.emit(_microphone_error())
		return
	if not has_voice_input() and _create_skipped_no_mic:
		# A microphone appeared since creation was skipped.
		create_voice_input()
		error.emit(TryllError.make(TryllErrorCode.VOICE_INPUT_STARTING, VOICE_INPUT_STARTING_MESSAGE))
		return
	if not has_voice_input():
		TryllLog.warning("TryllVoiceInput.begin_utterance: no VoiceInput handle ready")
		error.emit(TryllError.make(TryllErrorCode.VOICE_INPUT_NOT_FOUND, VOICE_INPUT_NOT_READY_MESSAGE))
		return
	_utterance_override = agent_override
	# begin_utterance sets the utterance flag at once and the command queue is ordered, so capture starts now.
	# Starting it from the answer would let an end that came first stop the utterance, and the late answer would
	# then open a microphone nobody reads.
	_run_begin(_voice)
	if not _start_capture():
		cancel_utterance()
		error.emit(_microphone_error())


## Commits the current utterance (push-to-talk release).
func end_utterance() -> void:
	_stop_capture()
	if has_voice_input():
		_run_end(_voice, false)


## Cancels the current utterance without producing a transcript.
func cancel_utterance() -> void:
	_stop_capture()
	if has_voice_input():
		_run_end(_voice, true)


## Re-reads the device list and updates [member microphone_status]. True when capture can be attempted. A
## [constant MicrophoneStatus.CAPTURE_FAILED] status is kept while the device is still listed: only a successful
## open clears it.
func check_microphone() -> bool:
	var input_enabled: bool = input_enabled_probe.call() if input_enabled_probe.is_valid() else TryllMicCapture.is_input_enabled()
	if not input_enabled:
		_set_microphone_status(MicrophoneStatus.CAPTURE_FAILED, TryllMicCapture.INPUT_OFF_MESSAGE)
		return false
	var devices: PackedStringArray = microphone_devices.call() if microphone_devices.is_valid() else TryllMicCapture.list_devices()
	if devices.is_empty():
		_set_microphone_status(MicrophoneStatus.NO_DEVICE, NO_DEVICE_MESSAGE)
		return false
	var device := mic_device_name.strip_edges()
	if not TryllMicCapture.is_default_device(device) and not devices.has(device):
		_set_microphone_status(MicrophoneStatus.DEVICE_NOT_FOUND,
			"Microphone '%s' is not connected. Voice input is disabled; text chat is unaffected. Available: \"%s\". Leave Mic Device Name empty to use the system default." % [
				device, "\", \"".join(devices)])
		return false
	if _microphone_status != MicrophoneStatus.CAPTURE_FAILED or _microphone_status_message == TryllMicCapture.INPUT_OFF_MESSAGE:
		_set_microphone_status(MicrophoneStatus.AVAILABLE, "")
	return true


# -- Creation ------------------------------------------------------------------


# report_microphone_error is false for the automatic create, which can run before other scripts have connected
# to error: it only sets the status and logs; the next begin_utterance emits the error.
func _create(report_microphone_error: bool) -> void:
	if has_voice_input() or _creating:
		return
	var client := TryllClientNode.get_instance()
	if client == null:
		TryllLog.error("TryllVoiceInput.create_voice_input: TryllClientNode.get_instance() is null")
		return
	# The session must exist first: a voice input made before it is refused by the server. Remember the intent and
	# let create_session_complete drive the creation.
	if not client.is_session_ready():
		_create_queued = true
		TryllLog.verbose("TryllVoiceInput: session not ready; deferring create_voice_input until create_session completes")
		return
	_create_queued = false
	# Without a device the server would load an STT model nothing can feed.
	_create_skipped_no_mic = not check_microphone()
	if _create_skipped_no_mic:
		if report_microphone_error:
			error.emit(_microphone_error())
		return
	_creating = true
	var generation := _create_generation
	_native_rate = TryllMicCapture.preferred_sample_rate()
	var config := TryllVoiceInputConfig.from_node(self, _native_rate)
	var reply: TryllReply = await client.create_voice_input(config)
	var handle: TryllVoiceInputHandle = reply.value as TryllVoiceInputHandle if reply != null and reply.is_ok() else null
	if generation != _create_generation or not is_inside_tree():
		# Destroyed or disconnected while the model loaded. _creating was reset then, and may now belong to a newer
		# create: leave it alone.
		if handle != null:
			handle.dispose()
		return
	_creating = false
	if handle == null:
		var err: TryllError = reply.error if reply != null and reply.error != null else TryllError.make(-1, "create_voice_input returned no voice input")
		TryllLog.error("TryllVoiceInput: CreateVoiceInput failed: %s" % _describe(err))
		error.emit(err)
		return
	_voice = handle
	_voice.transcript_update.connect(_on_transcript_update)
	voice_input_created.emit()


# A destroy or a lost connection makes any pending create stale and frees the in-flight flag, so a create made
# right after it starts at once instead of waiting on a reply that will be thrown away.
func _invalidate_create_state() -> void:
	_create_generation += 1
	_creating = false


func _on_create_session_complete(err: TryllError) -> void:
	# The session is live: honour a queued manual create first, otherwise create when create_on_enable is on.
	if err == null or not err.is_ok() or has_voice_input():
		return
	if _create_queued or create_on_enable:
		_create(_create_queued)


func _on_connection_changed(is_connected: bool) -> void:
	# Never create on a raw connect: the session does not exist yet.
	if is_connected:
		return
	# Server gone: drop the queued intent and the handle without a destroy request (the connection is gone).
	_create_queued = false
	_invalidate_create_state()
	if _voice != null:
		_stop_capture()
		if _voice.transcript_update.is_connected(_on_transcript_update):
			_voice.transcript_update.disconnect(_on_transcript_update)
		_voice.drain_after_teardown()
		_voice = null


# -- Utterance -----------------------------------------------------------------


func _run_begin(handle: TryllVoiceInputHandle) -> void:
	var err: TryllError = await handle.begin_utterance(auto_finish_on_silence, max_utterance_ms)
	if err.is_ok() or handle != _voice:
		return
	_stop_capture()
	error.emit(err)


func _run_end(handle: TryllVoiceInputHandle, cancel: bool) -> void:
	var err: TryllError
	if cancel:
		err = await handle.cancel_utterance()
	else:
		err = await handle.end_utterance()
	if not err.is_ok():
		error.emit(err)


func _on_transcript_update(text: String, kind: int, audio_ms_consumed: int) -> void:
	transcript_update.emit(text, kind, audio_ms_consumed)
	# Every UtteranceFinal closes the cycle; stop capture so the next one starts from a fresh begin_utterance. A
	# non-empty final goes to the agent unless that agent already has a turn in flight.
	if kind != TryllEnums.TRANSCRIPT_UPDATE_KIND_UTTERANCE_FINAL:
		return
	_stop_capture()
	var target := _utterance_override if _utterance_override != null and is_instance_valid(_utterance_override) \
		else TryllVoiceInputConfig.resolve_target(self)
	_utterance_override = null
	if text.is_empty() or target == null:
		return
	if _is_turn_in_flight(target):
		TryllLog.warning(DROPPED_TRANSCRIPT_WARNING)
		return
	if not target.has_method(&"send_message"):
		TryllLog.warning("TryllVoiceInput: target agent '%s' has no send_message(text) method; transcript not sent" % target.name)
		return
	target.call(&"send_message", text)


# The agent node's turn flag (Unity IsTurnInFlight / HasTurnInFlight), read duck-typed: this script must not
# reference the TryllAgent node script.
static func _is_turn_in_flight(target: Object) -> bool:
	for member: StringName in [&"is_turn_in_flight", &"has_turn_in_flight"]:
		if target.has_method(member):
			return bool(target.call(member))
		var value: Variant = target.get(member)
		if value is bool:
			return value
	return false


# -- Capture -------------------------------------------------------------------


# Opens the microphone. False only when the device could not be opened.
func _start_capture() -> bool:
	if _mic != null and _mic.is_capturing():
		return true
	if _voice == null or not _voice.is_utterance_active():
		return true
	if _mic == null:
		_mic = TryllMicCapture.new()
	_mic.output_sample_rate = _native_rate if _native_rate > 0 else TryllMicCapture.preferred_sample_rate()
	var err := _mic.start(mic_device_name, self, float(maxi(1, ring_buffer_seconds)))
	if err != OK:
		if _mic.last_error_message == TryllMicCapture.INPUT_OFF_MESSAGE:
			_set_microphone_status(MicrophoneStatus.CAPTURE_FAILED, TryllMicCapture.INPUT_OFF_MESSAGE)
		else:
			_set_microphone_status(MicrophoneStatus.CAPTURE_FAILED,
				"%s could not be opened. It may be in use by another app or blocked %sVoice input is unavailable until it opens." % [
					_device_label(), _privacy_hint()])
		return false
	if _microphone_status != MicrophoneStatus.AVAILABLE:
		_set_microphone_status(MicrophoneStatus.AVAILABLE, "")
	_silent_capture.reset()
	_last_pump_msec = Time.get_ticks_msec()
	return true


func _stop_capture() -> void:
	if _mic != null:
		_mic.stop()


func _pump() -> void:
	var frames := _mic.read_frames()
	if frames.is_empty():
		return
	if _silent_capture.add_frames(frames, _mic.get_sample_rate()):
		_report_silent_capture()
	if _voice != null:
		_voice.send_audio_frames(frames)


# The microphone opened but delivered only zero samples. The status stays AVAILABLE (the device did open); the
# warning says what to check, once per distinct message.
func _report_silent_capture() -> void:
	var problem := "%s is open but delivers only silence, so nothing will be transcribed. %sAlso check that the input is not muted and its level is not zero." % [
		_device_label(), _silent_hint()]
	if problem == _logged_silent_capture:
		return
	_logged_silent_capture = problem
	TryllLog.warning("TryllVoiceInput on '%s': %s" % [_owner_path(), problem])


# -- Status --------------------------------------------------------------------


# problem is empty when the microphone is usable. Logs a warning once per distinct problem, and once when it clears.
func _set_microphone_status(status: int, problem: String) -> void:
	_microphone_status = status
	_microphone_status_message = problem
	if not problem.is_empty():
		if problem == _logged_mic_problem:
			return
		_logged_mic_problem = problem
		TryllLog.warning("TryllVoiceInput on '%s': %s" % [_owner_path(), problem])
	elif not _logged_mic_problem.is_empty():
		_logged_mic_problem = ""
		TryllLog.info("TryllVoiceInput on '%s': microphone available again." % _owner_path())


func _microphone_error() -> TryllError:
	return TryllError.make(TryllErrorCode.MICROPHONE_UNAVAILABLE, _microphone_status_message)


func _device_label() -> String:
	var device := mic_device_name.strip_edges()
	return "The default microphone" if TryllMicCapture.is_default_device(device) else "Microphone '%s'" % device


static func _privacy_hint() -> String:
	if OS.get_name() == "macOS":
		return "by macOS microphone privacy settings (System Settings > Privacy & Security > Microphone). "
	return "by Windows microphone privacy settings. "


static func _silent_hint() -> String:
	if OS.get_name() == "macOS":
		return "On macOS this means the app has no microphone access. If Godot (or the game) is listed under System Settings > Privacy & Security > Microphone, switch it on there. An exported game also needs a microphone usage description in its macOS export preset, or macOS never asks. "
	return "Check that microphone access is on in Windows privacy settings. "


func _owner_path() -> String:
	var parts := PackedStringArray([str(name)])
	var node := get_parent()
	var root := get_tree().root if is_inside_tree() else null
	while node != null and node != root:
		parts.insert(0, str(node.name))
		node = node.get_parent()
	return "/".join(parts)


static func _describe(err: TryllError) -> String:
	var code_name := err.get_code_name()
	if code_name.is_empty():
		return "%d %s" % [err.code, err.message]
	return "%s (%d): %s" % [code_name, err.code, err.message]
