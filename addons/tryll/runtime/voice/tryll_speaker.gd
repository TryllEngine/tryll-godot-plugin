# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_speaker.svg")
class_name TryllSpeaker
extends Node
## Plays the streaming text-to-speech audio of an agent through an [AudioStreamPlayer].
##
## Assign this node to the [code]speaker[/code] slot of a [code]TryllAgent[/code] node, or wire a code-created agent
## yourself: connect its [code]tts_audio_format[/code] signal to [method handle_format] and [code]tts_audio[/code] to
## [method handle_audio]. The player is the node at [member player], else the first [AudioStreamPlayer] child, else a
## child named [code]TtsPlayer[/code] that the speaker creates. Its stream becomes an [AudioStreamGenerator] at the
## announced sample rate (half a second of buffer).
## [codeblock]
## agent.tts_audio_format.connect($Speaker.handle_format)
## agent.tts_audio.connect($Speaker.handle_audio)
## [/codeblock]
## [b]Queue.[/b] Synthesis runs well above real time, so chunks wait in a queue of at most
## [constant MAX_QUEUED_CHUNKS]; each frame ([method Node._process]) the speaker pushes as much as the generator has
## room for. When the queue
## is full the newest chunk is dropped (one warning per turn), which is safer than cutting a sentence in the middle.
## The stream has no end marker: a turn ends with the agent's [code]turn_complete[/code] and the queue just drains.
## [br][br]
## [b]Clock.[/b] [member consumed_samples] counts the samples the audio mixer has taken, at the announced rate: the
## samples pushed minus those still waiting in the generator. Audio dropped without being played (a stopped turn, a
## format change, the node leaving the tree) counts as played, so the clock never falls behind the stream.
## [TryllLipSync] smooths it with [TryllTtsPlaybackClock].
## [br][br]
## Every signal is emitted on the main thread; call every method from the main thread.

## Emitted for each format announcement after the mono 16-bit check and after the clock reset, so listeners can take
## their turn origin from [member consumed_samples].
signal tts_format(node_name: String, sample_rate: int, channels: int, bits_per_sample: int)
## Emitted for each PCM chunk (mono 16-bit little-endian) before any filtering.
signal tts_pcm(node_name: String, pcm16: PackedByteArray)

## Most chunks the queue holds; a chunk that arrives when it is full is dropped.
const MAX_QUEUED_CHUNKS := 1024
## Seconds of audio the generator buffers.
const BUFFER_SECONDS := 0.5
## Name of the player the speaker creates when it finds none.
const PLAYER_NAME := "TtsPlayer"

## The [AudioStreamPlayer] to play through. Empty uses the first AudioStreamPlayer child, or creates one.
@export var player: NodePath = NodePath()

## Monotonic count of TTS samples the audio mixer has taken from this speaker: the playback clock, in samples at the
## announced rate. Underrun silence is not counted; audio dropped without being played is.
var consumed_samples: int:
	get:
		return _played_base + _frames_pushed - _ring_backlog()

## Samples given to the speaker that the mixer has not taken yet: the queue plus what waits in the generator.
## [code]consumed_samples + queued_samples[/code] is where the next audio will start.
var queued_samples: int:
	get:
		return _queued_in_script() + _ring_backlog()

## Sample rate of the current stream, 0 before the first format announcement.
var sample_rate: int:
	get:
		return _sample_rate

## Number of chunks waiting in the queue.
var queued_chunk_count: int:
	get:
		return _pending.size()

var _pending: Array[PackedVector2Array] = []
var _front_offset: int = 0
var _sample_rate: int = 0
var _played_base: int = 0
var _frames_pushed: int = 0
var _capacity: int = 0
var _player: AudioStreamPlayer = null
var _generator: AudioStreamGenerator = null
var _playback: AudioStreamGeneratorPlayback = null
var _overflow_logged_this_turn: bool = false
var _suppress: bool = false


func _process(_delta: float) -> void:
	_feed()


func _exit_tree() -> void:
	# Stop the output and drop the queue; the generator stays bound for the next turn.
	if _player != null and is_instance_valid(_player) and _player.playing:
		_player.stop()
	_fold_ring_into_played()
	_playback = null
	_discard_queue()


## True while decoded audio is still waiting: in the queue, or in the generator not yet taken by the mixer. After
## the turn's [code]turn_complete[/code] (no more audio follows) a false value means playback has finished.
func has_pending_audio() -> bool:
	return not _pending.is_empty() or _ring_backlog() > 0


## Called when the server announces the audio format of the current turn. The first call creates the stream; a call
## with the same rate keeps it (and restarts the player if it was stopped); a different rate creates a new stream and
## drops queued audio. Only mono 16-bit PCM is supported. [param node_name] (the speaking node) is not used: the
## speaker mixes every producer into one player.
func handle_format(node_name: String, rate: int, channels: int, bits_per_sample: int) -> void:
	# A turn's audio is starting; lift any stop_playback. The server announces the format once per agent turn, from
	# the first speaking node.
	_suppress = false
	if channels != 1 or bits_per_sample != 16:
		TryllLog.warning("TryllSpeaker: unsupported TTS format (%dch %dbit). Only mono int16 PCM is supported." % [
			channels, bits_per_sample])
		return
	var output := _ensure_player()
	# A new rate restarts the sample clock. Listeners take their turn origin from consumed_samples in tts_format, so
	# reset first and announce after: announcing first hands them an origin from the old clock.
	var same_stream := output != null and _generator != null and output.stream == _generator and _sample_rate == rate
	if not same_stream and output != null:
		_sample_rate = rate
		_discard_queue()
		_played_base = 0
		_frames_pushed = 0
		_playback = null
		_capacity = 0
	tts_format.emit(node_name, rate, channels, bits_per_sample)
	if output == null:
		TryllLog.error("TryllSpeaker: no AudioStreamPlayer — cannot play TTS audio. Put the TryllSpeaker in a running scene (with an AudioStreamPlayer at its player path or as a child, or none so it creates one) and assign it to the agent's speaker slot.")
		return
	_overflow_logged_this_turn = false
	if same_stream:
		# The stream is still bound, but leaving the tree stops the player; restart it so a speaker that was removed
		# between turns is not muted for good.
		if not output.playing:
			_start_player(output)
		return
	if output.playing:
		output.stop()
	_generator = AudioStreamGenerator.new()
	_generator.mix_rate = rate
	_generator.buffer_length = BUFFER_SECONDS
	output.stream = _generator
	_start_player(output)


## Queues one chunk of mono 16-bit little-endian PCM. Emits [signal tts_pcm] first; the chunk is then ignored before
## the first format announcement, when empty, or after [method stop_playback] until the next announcement.
func handle_audio(node_name: String, pcm16: PackedByteArray) -> void:
	tts_pcm.emit(node_name, pcm16)
	if _sample_rate == 0 or pcm16.size() < 2 or _suppress:
		return
	if _pending.size() >= MAX_QUEUED_CHUNKS:
		if not _overflow_logged_this_turn:
			TryllLog.warning("TryllSpeaker: dropping chunk, queue full (%d chunks)" % _pending.size())
			_overflow_logged_this_turn = true
		return
	_pending.append(TryllPcm.pcm16_to_frames(pcm16))


## Cancels the current playback: drops all queued audio and what waits in the generator, and ignores further audio
## until the next [method handle_format], which arrives once per agent turn, so the rest of the turn stays silent
## even across several speaking nodes. The player keeps running for later turns. Safe to call repeatedly.
func stop_playback() -> void:
	_suppress = true
	_discard_queue()
	# A playing generator cannot be cleared, so the player restarts with an empty one (the stream stays bound).
	var output := get_player()
	if _playback != null and output != null and output.playing:
		output.stop()
		_start_player(output)


## The player in use (null before the first format announcement or when none could be found or created).
func get_player() -> AudioStreamPlayer:
	return _player if _player != null and is_instance_valid(_player) else null


func _ensure_player() -> AudioStreamPlayer:
	if _player != null and is_instance_valid(_player):
		return _player
	_player = null
	if not is_inside_tree():
		return null
	if not player.is_empty():
		_player = get_node_or_null(player) as AudioStreamPlayer
		return _player
	for child: Node in get_children():
		if child is AudioStreamPlayer:
			_player = child
			return _player
	if _is_in_edited_scene():
		# Never add a node to a scene being edited: it would be saved with it.
		return null
	var created := AudioStreamPlayer.new()
	created.name = PLAYER_NAME
	add_child(created)
	_player = created
	return _player


func _start_player(output: AudioStreamPlayer) -> void:
	_fold_ring_into_played()
	output.play()
	_playback = output.get_stream_playback() as AudioStreamGeneratorPlayback
	_capacity = _playback.get_frames_available() if _playback != null else 0


# Pushes queued frames into the generator, as many as it has room for.
func _feed() -> void:
	if _playback == null or _pending.is_empty():
		return
	var room := _playback.get_frames_available()
	while room > 0 and not _pending.is_empty():
		var front := _pending[0]
		var take := mini(front.size() - _front_offset, room)
		var part := front if _front_offset == 0 and take == front.size() else front.slice(_front_offset, _front_offset + take)
		if not _playback.push_buffer(part):
			return
		room -= take
		_frames_pushed += take
		_front_offset += take
		if _front_offset >= front.size():
			_pending.remove_at(0)
			_front_offset = 0


# Frames pushed into the generator that the mixer has not taken yet.
func _ring_backlog() -> int:
	if _playback == null:
		return 0
	return maxi(0, _capacity - _playback.get_frames_available())


func _queued_in_script() -> int:
	var total := 0
	for chunk: PackedVector2Array in _pending:
		total += chunk.size()
	return total - _front_offset


# Drops every queued frame and charges it to the clock.
func _discard_queue() -> void:
	_played_base += _queued_in_script()
	_pending.clear()
	_front_offset = 0


# Everything pushed so far counts as played (the generator is about to be cleared or replaced).
func _fold_ring_into_played() -> void:
	_played_base += _frames_pushed
	_frames_pushed = 0
	_capacity = _playback.get_frames_available() if _playback != null else 0


func _is_in_edited_scene() -> bool:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return false
	var edited := get_tree().edited_scene_root
	return edited != null and (edited == self or edited.is_ancestor_of(self))
