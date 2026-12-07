# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllVoiceInputConfig
extends RefCounted
## Builds the voice-input configuration of a [TryllVoiceInput] node from its exported properties.
##
## [method from_node] reads only the node's exported properties and never calls a method on it, so it also works on
## a node of a scene that is not running (the editor's Chat uses it for its [code]Actor component[/code] voice
## source). The [TryllVoiceInput] node builds its own configuration the same way. The result is the
## [code]create_voice_input[/code] dictionary of [TryllNativeVoice] plus two runtime keys:
## [code]utterance[/code] ([code]{auto_finish_on_silence, max_utterance_ms}[/code], the options of
## [method TryllVoiceInputHandle.begin_utterance]) and [code]mic_device_name[/code] (for [method TryllMicCapture.start]).
## [method TryllClientNode.create_voice_input] accepts the whole dictionary; [method to_native] drops the runtime keys.
## [codeblock]
## var voice_node := TryllVoiceInputConfig.find_for_agent(agent_node)
## if voice_node != null:
##     var config := TryllVoiceInputConfig.from_node(voice_node, TryllMicCapture.preferred_sample_rate())
##     var reply: TryllReply = await TryllClientNode.get_instance().create_voice_input(config)
## [/codeblock]

## Default STT model of a new voice input.
const DEFAULT_MODEL_NAME := "Whisper Tiny EN (int8)"
## Default of [member TryllVoiceInput.auto_finish_on_silence].
const DEFAULT_AUTO_FINISH_ON_SILENCE := true
## Default of [member TryllVoiceInput.max_utterance_ms].
const DEFAULT_MAX_UTTERANCE_MS := 60000
## Default of [member TryllVoiceInput.vad_threshold].
const DEFAULT_VAD_THRESHOLD := 0.5
## Default of [member TryllVoiceInput.vad_min_silence_ms].
const DEFAULT_VAD_MIN_SILENCE_MS := 1000
## Default of [member TryllVoiceInput.vad_speech_pad_ms].
const DEFAULT_VAD_SPEECH_PAD_MS := 250
## Default of [member TryllVoiceInput.hotwords_score].
const DEFAULT_HOTWORDS_SCORE := 1.5
## Largest value of the unsigned 32-bit wire fields (milliseconds).
const MAX_UINT32 := 4294967295
## Key of the utterance options in a [method from_node] result.
const KEY_UTTERANCE := "utterance"
## Key of the microphone device name in a [method from_node] result.
const KEY_MIC_DEVICE_NAME := "mic_device_name"
## Keys of a [method from_node] result that are not part of the native create config.
const RUNTIME_KEYS: PackedStringArray = [KEY_UTTERANCE, KEY_MIC_DEVICE_NAME]


## The voice-input configuration read from the exported properties of [param node] (a [TryllVoiceInput]; a
## property the node does not have takes its default). [param sample_rate] is the rate of the audio that will be
## sent; 0 uses [method TryllMicCapture.preferred_sample_rate] ([method AudioServer.get_input_mix_rate]). Keys:
## [code]model_name, sample_rate, channels (1), bits_per_sample (16), vad_threshold, vad_min_silence_ms,
## vad_speech_pad_ms, hotwords_storage_path, hotwords_score, utterance: {auto_finish_on_silence, max_utterance_ms},
## mic_device_name[/code]. Numbers are clamped to the ranges the server accepts. Returns an empty Dictionary for a
## null node.
static func from_node(node: Node, sample_rate: int = 0) -> Dictionary:
	if node == null or not is_instance_valid(node):
		return {}
	var rate := sample_rate if sample_rate > 0 else TryllMicCapture.preferred_sample_rate()
	return {
		"model_name": _text(node, &"stt_model_name", DEFAULT_MODEL_NAME).strip_edges(),
		"sample_rate": rate,
		"channels": 1,
		"bits_per_sample": 16,
		"vad_threshold": clampf(_number(node, &"vad_threshold", DEFAULT_VAD_THRESHOLD), 0.0, 1.0),
		"vad_min_silence_ms": _uint32(node, &"vad_min_silence_ms", DEFAULT_VAD_MIN_SILENCE_MS),
		"vad_speech_pad_ms": _uint32(node, &"vad_speech_pad_ms", DEFAULT_VAD_SPEECH_PAD_MS),
		"hotwords_storage_path": _text(node, &"hotwords_storage_path", "").strip_edges(),
		"hotwords_score": maxf(0.0, _number(node, &"hotwords_score", DEFAULT_HOTWORDS_SCORE)),
		KEY_UTTERANCE: {
			"auto_finish_on_silence": _flag(node, &"auto_finish_on_silence", DEFAULT_AUTO_FINISH_ON_SILENCE),
			"max_utterance_ms": _uint32(node, &"max_utterance_ms", DEFAULT_MAX_UTTERANCE_MS),
		},
		KEY_MIC_DEVICE_NAME: _text(node, &"mic_device_name", "").strip_edges(),
	}


## [param config] without the runtime keys ([constant RUNTIME_KEYS]): the dictionary
## [method TryllNativeVoice.create_voice_input] takes.
static func to_native(config: Dictionary) -> Dictionary:
	var native := config.duplicate()
	for key: String in RUNTIME_KEYS:
		native.erase(key)
	return native


## The first [TryllVoiceInput] whose [member TryllVoiceInput.target_agent] resolves to [param agent_node], searched
## among the children of [param agent_node], then among its siblings. Null when there is none.
static func find_for_agent(agent_node: Node) -> Node:
	if agent_node == null or not is_instance_valid(agent_node):
		return null
	for child: Node in agent_node.get_children():
		if _targets(child, agent_node):
			return child
	var parent := agent_node.get_parent()
	if parent != null:
		for sibling: Node in parent.get_children():
			if sibling != agent_node and _targets(sibling, agent_node):
				return sibling
	return null


## The node [param voice_node]'s [member TryllVoiceInput.target_agent] points at, or null (empty path, or a path
## that does not resolve).
static func resolve_target(voice_node: Node) -> Node:
	if voice_node == null or not is_instance_valid(voice_node):
		return null
	var path: Variant = voice_node.get(&"target_agent")
	if not (path is NodePath) or (path as NodePath).is_empty():
		return null
	return voice_node.get_node_or_null(path as NodePath)


static func _targets(candidate: Node, agent_node: Node) -> bool:
	return candidate is TryllVoiceInput and resolve_target(candidate) == agent_node


static func _text(node: Node, property: StringName, fallback: String) -> String:
	var value: Variant = node.get(property)
	return str(value) if value is String or value is StringName else fallback


static func _number(node: Node, property: StringName, fallback: float) -> float:
	var value: Variant = node.get(property)
	if value is float or value is int:
		var number := float(value)
		return number if is_finite(number) else fallback
	return fallback


static func _uint32(node: Node, property: StringName, fallback: int) -> int:
	var value: Variant = node.get(property)
	var number := int(value) if value is int or value is float else fallback
	return clampi(number, 0, MAX_UINT32)


static func _flag(node: Node, property: StringName, fallback: bool) -> bool:
	var value: Variant = node.get(property)
	return bool(value) if value is bool else fallback
