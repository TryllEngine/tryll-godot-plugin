# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Model picker (tag [code]model=<kind>[/code]; spec 04 7.8, Unity [code]TryllModelTypeDrawer[/code]).
##
## Options: [constant NONE_LABEL] (stores [code]""[/code]), the project manifest's models of the
## field's kind ([code]language[/code], [code]embedding[/code], [code]stt[/code], [code]tts[/code],
## [code]vad[/code]), plus the current value when it is set but not listed, so a value is never
## dropped silently. Each model reads [code]<name>  (<tier>)[/code] with tier Production,
## Experimental or Unregistered, and a coloured badge right of the popup shows the current tier.
## [br][br]
## For [code]tts[/code] and [code]stt[/code] fields a warning row appears when the picked model
## declares languages and none is the project language (the server rejects that combination at
## agent or voice-input creation). No project language, no manifest, an unlisted model or a model
## that declares nothing means no evidence of a problem, so no warning.

const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")

## The option that clears the value.
const NONE_LABEL := "(none)"
## Suffix of the TTS language warning.
const TTS_WARNING_SUFFIX := "Set the voice profile's Lang explicitly, pick another model, or change the language in Project > Tools > Tryll > Settings. Agent creation fails otherwise."
## Suffix of the STT language warning.
const STT_WARNING_SUFFIX := "Pick another STT model or change the language in Project > Tools > Tryll > Settings. Voice input creation fails otherwise."

var _option: OptionButton
var _badge: Label
var _warning: Control
var _entries: Array[Dictionary] = []


## Tier label of [param model_name] in [param manifest] (Unregistered without a manifest).
static func tier_of(manifest: TryllModelManifest, model_name: String) -> String:
	if manifest == null:
		return Style.TIER_UNREGISTERED
	match manifest.get_registration(model_name):
		TryllModelManifest.REGISTRATION_PRODUCTION:
			return Style.TIER_PRODUCTION
		TryllModelManifest.REGISTRATION_EXPERIMENTAL:
			return Style.TIER_EXPERIMENTAL
	return Style.TIER_UNREGISTERED


## Options for [param current] of model kind [param kind]: [code][{label, value, tier}][/code].
static func options_for(manifest: TryllModelManifest, kind: String, current: String) -> Array[Dictionary]:
	var entries: Array[Dictionary] = [{"label": NONE_LABEL, "value": "", "tier": ""}]
	var listed := {}
	if manifest != null:
		for model_name: String in manifest.models_of_type(kind):
			if model_name.is_empty() or listed.has(model_name):
				continue
			listed[model_name] = true
			var tier := tier_of(manifest, model_name)
			entries.append({"label": "%s  (%s)" % [model_name, tier], "value": model_name, "tier": tier})
	if not current.is_empty() and not listed.has(current):
		var tier := tier_of(manifest, current)
		entries.append({"label": "%s  (%s)" % [current, tier], "value": current, "tier": tier})
	return entries


## The language warning for [param model_name] of [param kind] under project locale [param locale],
## or [code]""[/code] when there is nothing to say.
static func language_warning(manifest: TryllModelManifest, kind: String, model_name: String, locale: String) -> String:
	if kind != "tts" and kind != "stt":
		return ""
	if model_name.is_empty() or locale.is_empty() or manifest == null:
		return ""
	var declared := manifest.languages_of(model_name)
	if declared.is_empty():
		return ""
	var language := TryllLanguages.language_of(locale)
	for code: String in declared:
		if code.nocasecmp_to(language) == 0:
			return ""
	var prefix := "'%s' does not support the project language %s (%s). " % [model_name, TryllLanguages.display_name(language), language]
	return prefix + (TTS_WARNING_SUFFIX if kind == "tts" else STT_WARNING_SUFFIX)


func _build() -> void:
	var row := HBoxContainer.new()
	row.name = "ModelRow"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override(&"separation", Style.pxi(Style.BADGE_GAP))
	add_child(row)
	_option = OptionButton.new()
	_option.name = "ModelOption"
	_option.clip_text = true
	_option.fit_to_longest_item = false
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_option)
	add_focusable(_option)
	_option.item_selected.connect(_on_item_selected)
	_badge = Style.make_badge()
	row.add_child(_badge)
	_warning = Style.make_warning_box()
	add_child(_warning)
	set_bottom_editor(_warning)


## Model kind of this field ([code]info.arg[/code]).
func kind() -> String:
	return str(info.get("arg", ""))


func _update_property() -> void:
	_updating = true
	var current := read_text()
	var manifest := Env.manifest()
	_entries = options_for(manifest, kind(), current)
	var selected := 0
	for i in _entries.size():
		if _entries[i]["value"] == current:
			selected = i
			break
	fill_option(_option, _entries, selected)
	Style.set_badge(_badge, "" if current.is_empty() else tier_of(manifest, current))
	var warning := language_warning(manifest, kind(), current, TryllSettings.locale())
	_warning.call(&"bind", warning, Status.Severity.WARNING)
	_updating = false


func _on_item_selected(index: int) -> void:
	if _updating or index < 0 or index >= _entries.size():
		return
	var value := str(_entries[index]["value"])
	if value != read_text():
		write_value(value)


## Test view: [code]{labels, values, selected, badge, warning}[/code].
func debug_snapshot() -> Dictionary:
	var labels := PackedStringArray()
	var values := PackedStringArray()
	for entry: Dictionary in _entries:
		labels.append(entry["label"])
		values.append(entry["value"])
	return {
		"labels": labels,
		"values": values,
		"selected": _option.selected,
		"badge": _badge.text if _badge.visible else "",
		"warning": str(_warning.call(&"debug_text")),
	}


## Test hook: picks option [param index] as a user would.
func debug_select_for_tests(index: int) -> void:
	_option.select(index)
	_on_item_selected(index)
