# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The voice side of the Tryll Chat dock: one editor-owned voice input, the microphone and the utterance cycle (spec
## 05 section 1.4, master design 7.8).
##
## Chat owns the [TryllVoiceInputHandle] for both voice sources. [method create] makes it on the editor client: for
## the [code]Chat[/code] source from the STT model chosen in Chat ([code]tryll_chat_voice_state.gd[/code]
## [code]chat_voice_config[/code]); for the [code]Actor component[/code] source from the exported properties of a
## [TryllVoiceInput] scene node ([method TryllVoiceInputConfig.from_node]; no method of that node is called). The
## node's [code]utterance[/code] values then drive [method begin_utterance] and its [code]mic_device_name[/code] the
## capture.
## [br][br]
## The flags live in [member ui] ([code]VoiceUi[/code] of the voice-state logic) and change only through its
## transition functions. [method pump] runs every editor frame while capturing: it reads the microphone through
## [TryllMicCapture] (the [AudioServer] input API; the editor never adds a bus), downmixes to mono, converts to
## 16-bit PCM with [code]round(s * 32767)[/code] and sends it. When no audio arrives for
## [code]STALL_RESTART_MS[/code] it logs the stall warning and restarts the capture.
## [br][br]
## [signal changed] fires whenever a flag the input row shows may have changed; [signal utterance_final] carries
## the final transcript of each utterance (the dock turns a non-empty one into a user turn). Voice errors never fail
## the dock: they reset the flags and log a warning.

const Voice := preload("res://addons/tryll/editor/chat/logic/tryll_chat_voice_state.gd")

## Emitted when a voice flag, the partial transcript or the handle changed (the dock refreshes its input row).
signal changed
## Emitted once per utterance with its final transcript (may be empty).
signal utterance_final(text: String)

## Seconds of audio the capture keeps between two pumps.
const CAPTURE_BUFFER_SECONDS := 2.0
## Log line when the capture cannot be opened ([code]%s[/code] = the reason).
const CAPTURE_FAILED_WARNING := "[Tryll Voice] Mic capture failed — capture not started: %s"

## The transient voice-UI flags.
var ui: Voice.VoiceUi = Voice.VoiceUi.new()
## The voice source the handle was created for (0 Off, 1 Chat, 2 Actor component).
var source: int = Voice.SOURCE_OFF
## The config of the Actor component source ([method TryllVoiceInputConfig.from_node]); empty for the Chat source.
var component_config: Dictionary = {}
## The config last sent to [method TryllClientNode.create_voice_input] (empty before the first create).
var last_create_config: Dictionary = {}
## The microphone device of the capture ("" = system default).
var mic_device: String = ""
## The rate declared to the voice input and produced by the capture.
var sample_rate: int = 0

var _handle: TryllVoiceInputHandle = null
var _mic: TryllMicCapture = null
var _generation: int = 0
var _last_audio_msec: int = 0
var _sent_frames: int = 0


## The handle Chat owns, or null.
func get_handle() -> TryllVoiceInputHandle:
	return _handle


## True while a valid voice handle exists.
func has_voice() -> bool:
	return _handle != null and _handle.is_valid()


## True while the handle has an open utterance.
func is_voice_active() -> bool:
	return _handle != null and _handle.is_utterance_active()


## True while a voice turn occupies the input lane.
func is_recording() -> bool:
	return Voice.is_recording(ui)


## True when the mic button is painted as recording.
func is_mic_highlighted() -> bool:
	return Voice.is_mic_highlighted(ui)


## True while the microphone is open.
func is_capturing() -> bool:
	return _mic != null and _mic.is_capturing()


## Frames sent to the server since the last [method create] (tests).
func sent_frame_count() -> int:
	return _sent_frames


## The rate Chat declares to a voice input it creates: [method TryllMicCapture.preferred_sample_rate].
static func native_rate() -> int:
	return TryllMicCapture.preferred_sample_rate()


## The create config of [param voice_source]: the Chat source's config for [param stt_model_name], or the Actor
## component's [method TryllVoiceInputConfig.from_node] of [param voice_node]. Empty when the source is Off or the
## node is missing.
static func build_config(voice_source: int, stt_model_name: String, voice_node: Node, rate: int) -> Dictionary:
	if voice_source == Voice.SOURCE_CHAT:
		return Voice.chat_voice_config(stt_model_name, rate)
	if voice_source == Voice.SOURCE_COMPONENT and voice_node != null and is_instance_valid(voice_node):
		return TryllVoiceInputConfig.from_node(voice_node, rate)
	return {}


## Creates the voice input on [param client] for [param voice_source]. Returns "" on success, else the failure text
## ([code]CreateVoiceInput failed: ...[/code]). [param chat_mic_device] is the Chat source's device; the Actor
## component source uses the node's. A coroutine. A [method dispose] while it runs drops the late handle.
func create(client: Object, voice_source: int, stt_model_name: String, voice_node: Node, chat_mic_device: String) -> String:
	dispose()
	var generation := _generation
	source = voice_source
	sample_rate = native_rate()
	var config := build_config(voice_source, stt_model_name, voice_node, sample_rate)
	if voice_source == Voice.SOURCE_COMPONENT:
		component_config = config.duplicate(true)
		var config_error := Voice.component_config_error(config)
		if not config_error.is_empty():
			return config_error
		mic_device = str(config.get(TryllVoiceInputConfig.KEY_MIC_DEVICE_NAME, ""))
	else:
		component_config = {}
		mic_device = chat_mic_device
	last_create_config = config.duplicate(true)
	if client == null or not is_instance_valid(client):
		return Voice.create_voice_input_failed(TryllClientNode.NOT_CONNECTED_MESSAGE)
	var reply: TryllReply = await client.call(&"create_voice_input", config)
	if generation != _generation:
		if reply != null and reply.is_ok() and reply.value is TryllVoiceInputHandle:
			(reply.value as TryllVoiceInputHandle).dispose()
		return ""
	if reply == null or not reply.is_ok():
		var message := reply.error.message if reply != null and reply.error != null else ""
		return Voice.create_voice_input_failed(message)
	_handle = reply.value as TryllVoiceInputHandle
	if _handle == null:
		return Voice.create_voice_input_failed("the voice service returned no handle")
	_handle.transcript_update.connect(_on_transcript_update)
	_sent_frames = 0
	changed.emit()
	return ""


## Stops hands-free and the capture, releases the handle and clears every flag (Chat Stop). Safe to call twice.
func dispose() -> void:
	_generation += 1
	stop_capture()
	if _handle != null:
		if _handle.transcript_update.is_connected(_on_transcript_update):
			_handle.transcript_update.disconnect(_on_transcript_update)
		_handle.dispose()
	_handle = null
	Voice.on_stop(ui)
	changed.emit()


## Opens an utterance (push-to-talk: [param auto_finish_on_silence] false; hands-free: true). The input lane is
## reserved before the request goes out; the capture starts on the server's acknowledgement. A failed begin clears
## the flags and logs [code][Tryll] BeginUtterance: <message>[/code]. The caller checks the turn and
## [code]can_begin_utterance[/code] first. A coroutine.
func begin_utterance(auto_finish_on_silence: bool) -> void:
	if not has_voice():
		return
	var generation := _generation
	var options := Voice.utterance_options(source, auto_finish_on_silence, component_config)
	Voice.on_inline_begin_queued(ui)
	changed.emit()
	var err: TryllError = await _handle.begin_utterance(bool(options["auto_finish_on_silence"]), int(options["max_utterance_ms"]))
	if generation != _generation:
		return
	Voice.on_inline_begin_acked(ui)
	if err != null and not err.is_ok():
		Voice.on_begin_failed(ui)
		TryllLog.warning("BeginUtterance: %s" % err.message)
		changed.emit()
		return
	start_capture()
	changed.emit()


## Commits the utterance (push-to-talk release): stops the capture and waits for the final transcript. A failed end
## clears the flags and logs [code][Tryll] EndUtterance: <message>[/code]. A coroutine.
func end_utterance() -> void:
	if not has_voice():
		Voice.on_end_failed(ui)
		changed.emit()
		return
	stop_capture()
	if not is_voice_active():
		Voice.on_end_failed(ui)
		changed.emit()
		return
	var generation := _generation
	Voice.on_end_committed(ui)
	changed.emit()
	var err: TryllError = await _handle.end_utterance()
	if generation != _generation:
		return
	if err != null and not err.is_ok():
		Voice.on_end_failed(ui)
		TryllLog.warning("EndUtterance: %s" % err.message)
		changed.emit()


## Drops the utterance without a transcript.
func cancel_utterance() -> void:
	stop_capture()
	Voice.on_cancel(ui)
	if has_voice() and is_voice_active():
		_handle.cancel_utterance()
	changed.emit()


## Leaves hands-free mode and cancels its utterance. Does nothing when hands-free is off.
func exit_hands_free() -> void:
	if not ui.hands_free_active:
		return
	ui.hands_free_active = false
	cancel_utterance()


## Opens the microphone (no-op while it runs). A failure logs the reason and leaves capture off.
func start_capture() -> void:
	if is_capturing():
		return
	if _mic == null:
		_mic = TryllMicCapture.new()
	_mic.output_sample_rate = sample_rate
	var err := _mic.start(mic_device, null, CAPTURE_BUFFER_SECONDS)
	if err != OK:
		_warn_line(CAPTURE_FAILED_WARNING % _mic.last_error_message)
		ui.inline_capturing = false
		return
	ui.inline_capturing = true
	_last_audio_msec = Time.get_ticks_msec()


## Closes the microphone (no-op when it is closed).
func stop_capture() -> void:
	ui.inline_capturing = false
	if _mic != null:
		_mic.stop()


## One editor frame: sends the audio that arrived and restarts a stalled capture. Does nothing unless capturing.
## [param now_msec] replaces the clock (tests); negative means now.
func pump(now_msec: int = -1) -> void:
	if not ui.inline_capturing or _mic == null:
		return
	var now := now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var frames := _mic.read_frames() if _mic.is_capturing() else PackedVector2Array()
	if frames.is_empty():
		if now - _last_audio_msec > Voice.STALL_RESTART_MS:
			_warn_line(Voice.STALL_WARNING)
			_mic.stop()
			_last_audio_msec = now
			if _mic.start(mic_device, null, CAPTURE_BUFFER_SECONDS) != OK:
				_warn_line(CAPTURE_FAILED_WARNING % _mic.last_error_message)
		return
	_last_audio_msec = now
	send_frames(frames)


## Sends stereo float [param frames] as mono 16-bit PCM (mean of both channels, clamped, [code]round(s * 32767)[/code]).
func send_frames(frames: PackedVector2Array) -> void:
	if not has_voice() or frames.is_empty():
		return
	_handle.send_audio_pcm16(frames_to_pcm16(frames))
	_sent_frames += frames.size()


## [param frames] as mono 16-bit little-endian PCM bytes.
static func frames_to_pcm16(frames: PackedVector2Array) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(frames.size() * 2)
	for i in frames.size():
		var frame := frames[i]
		pcm.encode_s16(i * 2, Voice.to_pcm16((frame.x + frame.y) * 0.5))
	return pcm


func _on_transcript_update(text: String, kind: int, _audio_ms_consumed: int) -> void:
	match kind:
		TryllEnums.TRANSCRIPT_UPDATE_KIND_SPEECH_START:
			ui.partial = ""
		TryllEnums.TRANSCRIPT_UPDATE_KIND_PARTIAL, TryllEnums.TRANSCRIPT_UPDATE_KIND_SEGMENT_FINAL:
			ui.partial = text
		TryllEnums.TRANSCRIPT_UPDATE_KIND_UTTERANCE_FINAL:
			Voice.on_utterance_final(ui)
			if not ui.hands_free_active:
				stop_capture()
			changed.emit()
			utterance_final.emit(text)
			return
	changed.emit()


## Test seam: delivers a transcript update as the handle would.
func debug_transcript_for_tests(text: String, kind: int) -> void:
	_on_transcript_update(text, kind, 0)


# A full log line that brings its own prefix: through the TryllLog capture seam when it is set, else push_warning.
static func _warn_line(line: String) -> void:
	if TryllLog.capture.is_valid():
		TryllLog.capture.call(TryllLog.Level.WARNING, line)
	else:
		push_warning(line)
