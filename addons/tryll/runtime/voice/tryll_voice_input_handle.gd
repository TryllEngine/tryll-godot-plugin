# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllVoiceInputHandle
extends RefCounted
## One speech-to-text voice input on the Tryll server.
##
## Get one from [method TryllClientNode.create_voice_input] (the [TryllVoiceInput] node does this for you). The
## caller owns it and should call [method dispose] when done; dropping the last reference also releases the server
## handle.
## [br][br]
## An utterance is one cycle: [method begin_utterance], then audio through [method send_audio_frames] or
## [method send_audio_pcm16], then either the server ends it (a pause when [code]auto_finish_on_silence[/code] is on,
## or the [code]max_utterance_ms[/code] cap), or you call [method end_utterance] (push-to-talk release: the final
## transcript follows) or [method cancel_utterance] (no transcript). Every update arrives on
## [signal transcript_update]; one of kind [code]TryllEnums.TRANSCRIPT_UPDATE_KIND_UTTERANCE_FINAL[/code] always
## closes the cycle.
## [codeblock]
## var reply: TryllReply = await TryllClientNode.get_instance().create_voice_input(config)
## var voice: TryllVoiceInputHandle = reply.value
## voice.transcript_update.connect(func(text: String, kind: int, _ms: int) -> void:
##     if kind == TryllEnums.TRANSCRIPT_UPDATE_KIND_UTTERANCE_FINAL:
##         print("heard: ", text))
## var err: TryllError = await voice.begin_utterance(false)
## # ... send audio every frame, then on key release:
## await voice.end_utterance()
## [/codeblock]
## [method begin_utterance], [method end_utterance] and [method cancel_utterance] are awaitable and return a
## [TryllError]; local rejections arrive one frame later, never inside the call. [method is_utterance_active] is set
## at once by [method begin_utterance] (so audio may follow before the server answers) and cleared by a failed
## begin, an end, a cancel, an [code]UTTERANCE_FINAL[/code] update and a disconnect.
## [br][br]
## A dropped or closed connection invalidates the handle ([method is_valid] false, [member voice_input_id] 0)
## without sending anything; create a new one when the next session is ready. Call every method from the main thread.

## A transcript update of the server: [param kind] is a [code]TryllEnums.TRANSCRIPT_UPDATE_KIND_*[/code] value
## ([code]SPEECH_START[/code] with empty text, [code]PARTIAL[/code], [code]SEGMENT_FINAL[/code] (empty ones are
## silence heartbeats) or [code]UTTERANCE_FINAL[/code], after which [method is_utterance_active] is already false);
## [param audio_ms_consumed] is how much audio of this utterance the server has processed.
signal transcript_update(text: String, kind: int, audio_ms_consumed: int)

## Message of a request on a handle that is not valid.
const NOT_VALID_MESSAGE := "VoiceInput handle not valid"

## The server's id of this voice input; 0 once the handle is disposed or its connection has gone.
var voice_input_id: int:
	get:
		if _disposed or _drained or _native == null:
			return 0
		return _native.get_voice_input_id()

var _native: TryllNativeVoiceInput = null
var _disposed: bool = false
var _drained: bool = false
var _on_dispose: Callable = Callable()


## Wraps [param native]. Handles come from the voice service; scripts do not create them.
func _init(native: TryllNativeVoiceInput = null, on_dispose: Callable = Callable()) -> void:
	_native = native
	_on_dispose = on_dispose
	if _native != null:
		_native.transcript_update.connect(_on_native_transcript)


## True while the server handle exists and its connection is open.
func is_valid() -> bool:
	return not _disposed and not _drained and _native != null and _native.is_valid()


## True while an utterance is open as far as this handle knows. Always false when the handle is not valid.
func is_utterance_active() -> bool:
	return is_valid() and _native.is_utterance_active()


## The native voice input this handle wraps (null for a handle made without one).
func get_native() -> TryllNativeVoiceInput:
	return _native


## Opens an utterance. With [param auto_finish_on_silence] the server's voice activity detector ends it after a
## pause; [param max_utterance_ms] caps its length. Awaitable; returns the server's answer. Local errors (posted):
## [code]TryllErrorCode.VOICE_INPUT_NOT_FOUND[/code] [code]"VoiceInput handle not valid"[/code] when the handle is
## not valid, [code]TryllErrorCode.UTTERANCE_IN_PROGRESS[/code] [code]"Utterance already in progress"[/code] while
## one is open. A failed begin clears [method is_utterance_active] again.
func begin_utterance(auto_finish_on_silence: bool = true, max_utterance_ms: int = 60000) -> TryllError:
	if not is_valid():
		var invalid: TryllError = await _posted_invalid()
		return invalid
	var reply: TryllReply = await TryllAsync.wait(_native.begin_utterance(auto_finish_on_silence, max_utterance_ms))
	return _error_of(reply)


## Sends stereo float frames (for example from [TryllMicCapture]) at the rate the voice input was created with;
## each frame becomes one mono 16-bit sample. Fire-and-forget; dropped silently when no utterance is open or the
## handle is not valid.
func send_audio_frames(frames: PackedVector2Array) -> void:
	if not is_valid() or frames.is_empty():
		return
	_native.send_audio_frames(frames)


## Sends mono 16-bit little-endian PCM at the rate the voice input was created with. Fire-and-forget; dropped
## silently when no utterance is open or the handle is not valid.
func send_audio_pcm16(pcm16: PackedByteArray) -> void:
	if not is_valid() or pcm16.is_empty():
		return
	_native.send_audio_pcm16(pcm16)


## The absolute peak (0..1) of the last audio chunk that was sent, for level meters.
func get_last_peak() -> float:
	return _native.get_last_peak() if _native != null else 0.0


## Commits the utterance (push-to-talk release): the final transcript follows as an [code]UTTERANCE_FINAL[/code]
## update. [method is_utterance_active] is false at once. Awaitable. Fails with
## [code]TryllErrorCode.VOICE_INPUT_NOT_FOUND[/code] [code]"VoiceInput handle not valid"[/code] (posted) when the
## handle is not valid.
func end_utterance() -> TryllError:
	if not is_valid():
		var invalid: TryllError = await _posted_invalid()
		return invalid
	var reply: TryllReply = await TryllAsync.wait(_native.end_utterance())
	return _error_of(reply)


## Ends the utterance without a transcript. [method is_utterance_active] is false at once. Awaitable. Fails with
## [code]TryllErrorCode.VOICE_INPUT_NOT_FOUND[/code] [code]"VoiceInput handle not valid"[/code] (posted) when the
## handle is not valid.
func cancel_utterance() -> TryllError:
	if not is_valid():
		var invalid: TryllError = await _posted_invalid()
		return invalid
	var reply: TryllReply = await TryllAsync.wait(_native.cancel_utterance())
	return _error_of(reply)


## Cancels an open utterance and releases the server handle. Pending requests of this handle fail with
## [code]TryllErrorCode.VOICE_INPUT_NOT_FOUND[/code] [code]"VoiceInput destroyed"[/code]. Calling it again, or on a
## handle whose connection has gone, does nothing more.
func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	_disconnect_native()
	if not _drained and _native != null:
		_native.destroy()
	if _on_dispose.is_valid():
		_on_dispose.call(self)
	_on_dispose = Callable()


## Called by the voice service when the connection closed or dropped: the handle becomes invalid and sends nothing
## more. Pending requests already fail through the connection.
func drain_after_teardown() -> void:
	if _drained:
		return
	_drained = true
	_disconnect_native()
	_on_dispose = Callable()


func _on_native_transcript(text: String, kind: int, audio_ms_consumed: int) -> void:
	if _disposed or _drained:
		return
	transcript_update.emit(text, kind, audio_ms_consumed)


func _disconnect_native() -> void:
	if _native != null and _native.transcript_update.is_connected(_on_native_transcript):
		_native.transcript_update.disconnect(_on_native_transcript)


func _posted_invalid() -> TryllError:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.process_frame
	return TryllError.make(TryllErrorCode.VOICE_INPUT_NOT_FOUND, NOT_VALID_MESSAGE)


static func _error_of(reply: TryllReply) -> TryllError:
	if reply == null:
		return TryllError.make(-1, "No reply")
	if reply.error == null:
		return TryllError.ok()
	return reply.error
