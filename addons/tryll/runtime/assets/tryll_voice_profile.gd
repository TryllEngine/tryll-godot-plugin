# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_voice_profile.svg")
class_name TryllVoiceProfile
extends Resource
## A character's voice as an asset: TTS model, identity, speed, language, visemes and delivery modes.
##
## Mirrors the [code]VoiceProfile[/code] table of [code]tryll/schema/voice.fbs[/code]: which TTS model
## speaks, the base identity (speaker, reference clip, description), speed and language, whether a
## viseme track is emitted, and named [TryllDeliveryMode]s.
## [br][br]
## Assign it on a [code]TryllAgent[/code] node (or set the node's voice from code before the agent is
## created). Every speaking node of that agent (Speak, GenerateAndSpeak) uses this voice; a workflow
## with such a node cannot create an agent without one ([code]AgentVoiceRequired[/code]). Because the
## voice lives here and not in the workflow, one workflow can drive many characters.
## [br][br]
## [method to_native] gives the dictionary that agent creation and [code]set_voice[/code] take.
## @tutorial(Tryll docs): https://docs.tryllengine.com/v0.11/reference/client-api/godot/tryll-voice-profile.html

## The always-available mode: base identity with no delivery applied.
const NEUTRAL_MODE := "neutral"

## Prepare every clip (base and all modes) when the voice is set.
const PREPARE_EAGER := 0
## Prepare each clip on first use. For experiments.
const PREPARE_LAZY := 1

## Longest legal mode name.
const MAX_MODE_NAME_LENGTH := 32

## TTS model catalog name. Required: there is no default model.
@export_custom(PROPERTY_HINT_NONE, "tryll:model=tts") var tts_model_name: String = ""
## Speaker / style index for multi-speaker models (Supertonic 3: 0-9, Orpheus and Maya1: preset index). Must be below the model's speaker count.
@export_range(0, 1000, 1, "or_greater") var speaker_id: int = 0
## Reference clip for clone families (Pocket TTS, Chatterbox, Qwen3-TTS Base), relative to the storage root; locale-aware (voices/loc/<locale>/). Empty = the model's default voice (Qwen3-TTS Base requires a clip).
@export_custom(PROPERTY_HINT_NONE, "tryll:file_picker=voice") var reference_voice: String = ""
## Maya1: natural-language identity of the voice. Overrides Speaker Id.
@export_multiline var voice_description: String = ""
## Speech-rate multiplier. 1.0 = native. Must stay 1.0 on models without speed control (Orpheus, Maya1, Qwen3-TTS).
@export_range(0.1, 3.0, 0.01) var speed: float = 1.0
## Output volume multiplier. 1.0 = native. Must stay 1.0 on models without loudness control (every family except Lingotion).
@export_range(0.1, 2.0, 0.01) var loudness: float = 1.0
## Least silence between two sentences, in ms at speed 1.0 (0-2000). The server adds only what the sentence's own ending silence lacks, and nothing after the last sentence. Divided by the effective speed. 0 = no padding. All TTS models.
@export_range(0.0, 2000.0, 1.0) var sentence_gap_ms: float = 400.0
## Language for multilingual models that pick it per call. Empty = session locale, then the model default. Rejected on models with a fixed language.
@export var lang: String = ""
## Chatterbox exaggeration used by 'neutral' and by modes that do not set their own, 0.0-2.0. Ignored by other families.
@export_range(0.0, 2.0, 0.01) var expressiveness: float = 0.5
## When reference clips are prepared. Eager = every clip when the voice is set; Lazy = each clip on first use.
@export_enum("Eager:0", "Lazy:1") var prepare: int = PREPARE_EAGER
## Emit a viseme track for every sentence this agent speaks, from any speaking node. Turn on for lip-synced characters (TryllLipSync).
@export var emit_visemes: bool = false
## Named delivery modes. Game code switches between them with set_delivery_mode.
@export var delivery_modes: Array[TryllDeliveryMode] = []
## Mode active after the voice is set. Empty = 'neutral'.
@export var default_delivery_mode: String = ""


## Deep copy (delivery modes included; null modes are dropped).
func clone_deep() -> TryllVoiceProfile:
	var copy := TryllVoiceProfile.new()
	copy.resource_name = resource_name
	copy.tts_model_name = tts_model_name
	copy.speaker_id = speaker_id
	copy.reference_voice = reference_voice
	copy.voice_description = voice_description
	copy.speed = speed
	copy.loudness = loudness
	copy.sentence_gap_ms = sentence_gap_ms
	copy.lang = lang
	copy.expressiveness = expressiveness
	copy.prepare = prepare
	copy.emit_visemes = emit_visemes
	copy.default_delivery_mode = default_delivery_mode
	for mode: TryllDeliveryMode in delivery_modes:
		if mode != null:
			copy.delivery_modes.append(mode.clone())
	return copy


## The voice dictionary of design 4.6.1, as agent creation and [code]set_voice[/code] take it:
## [code]{tts_model_name, speaker_id, reference_voice, voice_description, speed, lang, expressiveness,
## prepare, emit_visemes, loudness, sentence_gap_ms, default_delivery_mode, delivery_modes}[/code].
## Empty [member reference_voice], [member voice_description], [member lang] and
## [member default_delivery_mode] are left out (sent as absent), as Unity sends null; null modes are
## skipped.
func to_native() -> Dictionary:
	var modes: Array[Dictionary] = []
	for mode: TryllDeliveryMode in delivery_modes:
		if mode != null:
			modes.append(mode.to_native())
	var result := {
		"tts_model_name": tts_model_name,
		"speaker_id": speaker_id,
	}
	if not reference_voice.is_empty():
		result["reference_voice"] = reference_voice
	if not voice_description.is_empty():
		result["voice_description"] = voice_description
	result["speed"] = speed
	if not lang.is_empty():
		result["lang"] = lang
	result["expressiveness"] = expressiveness
	result["prepare"] = prepare
	result["emit_visemes"] = emit_visemes
	result["loudness"] = loudness
	result["sentence_gap_ms"] = sentence_gap_ms
	if not default_delivery_mode.is_empty():
		result["default_delivery_mode"] = default_delivery_mode
	result["delivery_modes"] = modes
	return result


## A profile built from the wire form of [method to_native] (tests, tooling). Missing keys keep the
## defaults; a missing or null string reads as empty.
static func from_native(data: Dictionary) -> TryllVoiceProfile:
	var profile := TryllVoiceProfile.new()
	profile.tts_model_name = _text(data, "tts_model_name")
	profile.speaker_id = int(data.get("speaker_id", profile.speaker_id))
	profile.reference_voice = _text(data, "reference_voice")
	profile.voice_description = _text(data, "voice_description")
	profile.speed = float(data.get("speed", profile.speed))
	profile.lang = _text(data, "lang")
	profile.expressiveness = float(data.get("expressiveness", profile.expressiveness))
	profile.prepare = int(data.get("prepare", profile.prepare))
	profile.emit_visemes = bool(data.get("emit_visemes", profile.emit_visemes))
	profile.loudness = float(data.get("loudness", profile.loudness))
	profile.sentence_gap_ms = float(data.get("sentence_gap_ms", profile.sentence_gap_ms))
	profile.default_delivery_mode = _text(data, "default_delivery_mode")
	var modes: Variant = data.get("delivery_modes")
	if modes is Array:
		for item: Variant in modes:
			if item is Dictionary:
				profile.delivery_modes.append(TryllDeliveryMode.from_native(item))
	return profile


## Every clip path the profile names (base and modes), non-empty only, as
## [code]{owner: String, path: String}[/code]. Owners are [code]ReferenceVoice[/code] and
## [code]mode '<name>' ReferenceVoice[/code] (Unity wording). Used by validation and tooling.
func reference_clips() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not reference_voice.is_empty():
		result.append({"owner": "ReferenceVoice", "path": reference_voice})
	for mode: TryllDeliveryMode in delivery_modes:
		if mode != null and not mode.reference_voice.is_empty():
			result.append({"owner": "mode '%s' ReferenceVoice" % mode.mode_name, "path": mode.reference_voice})
	return result


## The delivery mode called [param mode_name], or [code]null[/code].
func find_mode(mode_name: String) -> TryllDeliveryMode:
	for mode: TryllDeliveryMode in delivery_modes:
		if mode != null and mode.mode_name == mode_name:
			return mode
	return null


## Whether [param mode_name] is a legal mode name: [code][a-z0-9_]{1,32}[/code]. It is not checked
## against [constant NEUTRAL_MODE]; callers do that separately.
static func is_valid_mode_name(mode_name: String) -> bool:
	if mode_name.is_empty() or mode_name.length() > MAX_MODE_NAME_LENGTH:
		return false
	for i in mode_name.length():
		var ch := mode_name.unicode_at(i)
		var ok := (ch >= 0x61 and ch <= 0x7A) or (ch >= 0x30 and ch <= 0x39) or ch == 0x5F
		if not ok:
			return false
	return true


static func _text(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	return "" if value == null else str(value)
