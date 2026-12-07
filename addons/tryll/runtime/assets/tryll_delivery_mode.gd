# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_voice_profile.svg")
class_name TryllDeliveryMode
extends Resource
## One named delivery (mood or manner of speaking) of a [TryllVoiceProfile].
##
## Mirrors the [code]DeliveryMode[/code] table of [code]tryll/schema/voice.fbs[/code]. What each
## field does depends on the TTS family; a field the loaded model cannot use is rejected with
## [code]InvalidVoiceProfile[/code] when the voice is set. A mode with no fields set behaves like the
## built-in [code]neutral[/code] mode, so every profile can define the same mode names.

## Mode name used by set_delivery_mode: lowercase letters, digits and '_' (1-32 chars), unique in the profile. 'neutral' is built in and may not be defined.
@export var mode_name: String = ""
## Clone families (Pocket TTS, Chatterbox, Qwen3-TTS Base): a reference clip of this character speaking in this mood, relative to the storage root. Replaces the profile's Reference Voice while the mode is active.
@export_custom(PROPERTY_HINT_NONE, "tryll:file_picker=voice") var reference_voice: String = ""
## Maya1: sustained delivery clause appended to the voice description. A known keyword (angry, sad, whisper, ...) is rewritten into its tuned clause; anything else is appended as written.
@export_multiline var instruction: String = ""
## Chatterbox: exaggeration for this mode, 0.0-2.0. Negative = use the profile's Expressiveness.
@export_range(-1.0, 2.0, 0.01) var expressiveness: float = -1.0
## Multiplies the profile speed while the mode is active, 0.5-2.0. Must stay 1.0 on models without speed control.
@export_range(0.5, 2.0, 0.01) var speed_scale: float = 1.0
## Lingotion: one of the voice's emotions (Rage, Grief, ...). Intensity below 1 mixes it with the voice's neutral emotion. Empty = neutral delivery.
@export var emotion: String = ""
## Multiplies the profile loudness while the mode is active, 0.5-2.0. Must stay 1.0 on models without loudness control (every family except Lingotion).
@export_range(0.5, 2.0, 0.01) var loudness_scale: float = 1.0
## Least silence between two sentences while the mode is active, in ms at speed 1.0 (0-2000). -1 = use the profile's Sentence Gap. Divided by the effective speed.
@export_range(-1.0, 2000.0, 1.0) var sentence_gap_ms: float = -1.0


## Copy of this mode. Every field is a value or a string, so the copy shares nothing.
func clone() -> TryllDeliveryMode:
	var copy := TryllDeliveryMode.new()
	copy.resource_name = resource_name
	copy.mode_name = mode_name
	copy.reference_voice = reference_voice
	copy.instruction = instruction
	copy.expressiveness = expressiveness
	copy.speed_scale = speed_scale
	copy.emotion = emotion
	copy.loudness_scale = loudness_scale
	copy.sentence_gap_ms = sentence_gap_ms
	return copy


## The wire form (design 4.6.1): [code]{name, reference_voice, instruction, expressiveness,
## speed_scale, emotion, loudness_scale, sentence_gap_ms}[/code]. Empty [member reference_voice],
## [member instruction] and [member emotion] are left out (sent as absent), as Unity sends null.
func to_native() -> Dictionary:
	var result := {"name": mode_name}
	if not reference_voice.is_empty():
		result["reference_voice"] = reference_voice
	if not instruction.is_empty():
		result["instruction"] = instruction
	result["expressiveness"] = expressiveness
	result["speed_scale"] = speed_scale
	if not emotion.is_empty():
		result["emotion"] = emotion
	result["loudness_scale"] = loudness_scale
	result["sentence_gap_ms"] = sentence_gap_ms
	return result


## A mode built from the wire form of [method to_native] (tests, tooling). Missing keys keep the
## defaults; a missing or null string reads as empty.
static func from_native(data: Dictionary) -> TryllDeliveryMode:
	var mode := TryllDeliveryMode.new()
	mode.mode_name = _text(data, "name")
	mode.reference_voice = _text(data, "reference_voice")
	mode.instruction = _text(data, "instruction")
	mode.expressiveness = float(data.get("expressiveness", mode.expressiveness))
	mode.speed_scale = float(data.get("speed_scale", mode.speed_scale))
	mode.emotion = _text(data, "emotion")
	mode.loudness_scale = float(data.get("loudness_scale", mode.loudness_scale))
	mode.sentence_gap_ms = float(data.get("sentence_gap_ms", mode.sentence_gap_ms))
	return mode


static func _text(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	return "" if value == null else str(value)
