# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for [TryllVoiceInput] (design 7.4 object table).
##
## Above the stock rows, one warning box per setup problem the editor can see before a game runs
## ([method warnings_of]): no STT model, a [member TryllVoiceInput.target_agent] that does not resolve
## or cannot take a transcript, and audio input switched off in the project settings. Unity has no
## voice-input inspector; these mirror the warnings the node logs at run time. The STT model row keeps
## the model picker of the property table (with its project-language warning). The boxes are refreshed
## in place while the inspector is open.

const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")

## Warning without an STT model.
const NO_MODEL_WARNING := "No STT model is set, so the voice input cannot be created. Pick one in Stt Model Name."
## Warning when the target path does not resolve (%s = path).
const TARGET_MISSING_WARNING := "Target Agent '%s' does not resolve to a node, so final transcripts are not sent to an agent."
## Warning when the target cannot take a transcript (%s = node name).
const TARGET_NO_SEND_WARNING := "Target Agent '%s' has no send_message(text) method, so final transcripts are not sent to it."


## Adds the warning boxes and their watcher.
func parse_begin(plugin: Object, object: Object) -> void:
	var voice_input := object as TryllVoiceInput
	if voice_input == null:
		return
	var list := VBoxContainer.new()
	list.name = "TryllVoiceInputWarnings"
	fill(list, warnings_of(voice_input))
	plugin.call(&"add_custom_control", list)
	plugin.call(&"add_custom_control", Util.watch(Callable(), Callable(),
			func() -> void: fill(list, warnings_of(voice_input))))


## The setup warnings of [param voice_input], in display order.
static func warnings_of(voice_input: TryllVoiceInput) -> PackedStringArray:
	var result := PackedStringArray()
	if voice_input == null or not is_instance_valid(voice_input):
		return result
	if voice_input.stt_model_name.strip_edges().is_empty():
		result.append(NO_MODEL_WARNING)
	if not voice_input.target_agent.is_empty():
		var target := TryllVoiceInputConfig.resolve_target(voice_input)
		if target == null:
			result.append(TARGET_MISSING_WARNING % str(voice_input.target_agent))
		elif not target.has_method(&"send_message"):
			result.append(TARGET_NO_SEND_WARNING % target.name)
	if not TryllMicCapture.is_input_enabled():
		result.append(TryllMicCapture.INPUT_OFF_MESSAGE)
	return result


## Shows [param warnings] in [param list], one warning box each; unchanged texts keep their boxes.
static func fill(list: VBoxContainer, warnings: PackedStringArray) -> void:
	if list == null or not is_instance_valid(list):
		return
	if list.has_meta(&"tryll_warnings") and list.get_meta(&"tryll_warnings") == warnings:
		return
	list.set_meta(&"tryll_warnings", warnings)
	for child: Node in list.get_children():
		list.remove_child(child)
		child.queue_free()
	for text: String in warnings:
		list.add_child(Util.message_box(text, Util.Severity.WARNING, "Warning"))
	list.visible = not warnings.is_empty()
