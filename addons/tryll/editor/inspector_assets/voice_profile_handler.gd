# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for [TryllVoiceProfile] and [TryllDeliveryMode] (design 7.4 object table; spec 04
## 7.15, Unity [code]TryllVoiceProfileEditor[/code]).
##
## Capability-driven: the TTS model's capabilities come from the offline catalog
## ([code]tryll_model_catalog_file.gd try_get_tts_capabilities[/code]). A field the model cannot use is
## hidden unless it holds a non-default value (a stale value stays visible and fixable; the server
## rejects it). Without known capabilities every field is shown, and when a model is set an info box
## says so. Headers [code]Model[/code], [code]Identity[/code] and [code]Speech[/code] group the rows.
## [br][br]
## Speaker: a preset dropdown [code]Speaker[/code] for models with presets ([code]<i>: <label>[/code],
## out-of-range values shown as [code]<n>: (out of range)[/code]), a 0..N-1 slider for multi-speaker
## models, hidden for single-speaker models unless non-zero. Lang: a dropdown of the languages the model
## manifest declares for the model (plus [code]Project language (session locale)[/code]), else a text
## field. Expressiveness is shown only when the model uses it (other families ignore it). Delivery
## modes: each mode's sub-inspector applies the same filtering with its profile's capabilities, its
## Emotion is a dropdown of the voice's emotions, and [code]Add Delivery Mode[/code] appends a mode
## named [code]angry[/code] (first) or [code]mode_<i>[/code]. [code]Default Delivery Mode[/code] is a
## dropdown of [code]neutral (built in)[/code] and the mode names. The validator's issues
## ([code]tryll_voice_profile_validator.gd[/code]) are listed at the bottom and refreshed in place.

const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")
const ChoiceProperty := preload("res://addons/tryll/editor/inspector_assets/choice_property.gd")
const Catalog := preload("res://addons/tryll/editor/graph_logic/tryll_model_catalog_file.gd")
const VoiceValidator := preload("res://addons/tryll/editor/graph_logic/tryll_voice_profile_validator.gd")
const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")

## Info shown when a model is set but its capabilities are unknown.
const NO_CAPS_INFO := "The catalog declares no TTS capabilities for this model (or the catalog could not be read), so every field is shown. The server still rejects fields the model cannot use."
## Tooltip of the delivery-mode list (Unity header tooltip, Godot method name).
const MODES_TOOLTIP := "Named deliveries switched with set_delivery_mode. 'neutral' is built in."
## Text of the add-mode button.
const ADD_MODE_TEXT := "Add Delivery Mode"
## Label of the built-in delivery mode.
const NEUTRAL_LABEL := "neutral (built in)"
## First entry of the Lang dropdown.
const PROJECT_LANGUAGE_LABEL := "Project language (session locale)"
## Undo action name of adding a mode.
const UNDO_ADD_MODE := "Add Tryll Delivery Mode"
## Label of the relocated sentence gap row.
const SENTENCE_GAP_LABEL := "Sentence Gap (ms)"
## How many recently inspected profiles are remembered (to find a mode's profile).
const MAX_RECENT := 8

## Profile fields whose visibility depends on the capabilities, in declaration order.
const PROFILE_FIELDS: Array[String] = [
	"speaker_id", "reference_voice", "voice_description", "speed", "loudness", "lang", "expressiveness",
]
## Delivery-mode fields whose visibility depends on the capabilities.
const MODE_FIELDS: Array[String] = [
	"reference_voice", "instruction", "expressiveness", "speed_scale", "emotion", "loudness_scale",
]

var _stack: Array[Dictionary] = []
var _recent_profiles: Array[WeakRef] = []


## Starts one parse: works out the capabilities and adds the watcher.
func parse_begin(plugin: Object, object: Object) -> void:
	var state := {"object": object, "caps": null, "issues": null, "sentence_gap": false}
	_stack.push_back(state)
	if object is TryllVoiceProfile:
		var profile := object as TryllVoiceProfile
		_remember(profile)
		# Held for the life of the inspector (the watcher's closure keeps this state), so the manifest
		# reads of each poll are served from the resource cache instead of parsing the file again.
		state["manifest"] = Env.manifest()
		state["caps"] = caps_for(profile)
		plugin.call(&"add_custom_control", Util.watch(
				func() -> Array: return profile_signature(profile),
				func() -> void: profile.notify_property_list_changed(),
				func() -> void: _refresh_issues(state, profile)))
	elif object is TryllDeliveryMode:
		var mode := object as TryllDeliveryMode
		var owner := owner_profile_of(mode)
		state["caps"] = caps_for(owner)
		state["owner"] = owner
		plugin.call(&"add_custom_control", Util.watch(
				func() -> Array: return mode_signature(mode, owner_profile_of(mode)),
				func() -> void: mode.notify_property_list_changed()))


## Places headers, dropdowns and the capability filtering.
func parse_property(plugin: Object, object: Object, _type: int, name: String, _hint_type: int,
		_hint_string: String, _usage_flags: int, _wide: bool) -> bool:
	if Util.is_instantiating():
		return true
	if _stack.is_empty():
		return false
	var state: Dictionary = _stack.back()
	if object is TryllVoiceProfile:
		return _profile_property(plugin, object as TryllVoiceProfile, name, state)
	if object is TryllDeliveryMode:
		return _mode_property(plugin, object as TryllDeliveryMode, name, state)
	return false


## Adds the validation boxes of a profile.
func parse_end(plugin: Object, object: Object) -> void:
	if _stack.is_empty():
		return
	var state: Dictionary = _stack.pop_back()
	if not object is TryllVoiceProfile:
		return
	var list := Util.issue_list(VoiceValidator.validate_voice_profile(object as TryllVoiceProfile), "TryllVoiceProfileIssues")
	state["issues"] = list
	plugin.call(&"add_custom_control", list)


# ── Rules (pure) ────────────────────────────────────────────────────────────

## The capabilities dictionary of [param profile]'s TTS model, or null when unknown (no profile, no
## model, or the catalog declares none).
static func caps_for(profile: TryllVoiceProfile) -> Variant:
	if profile == null or profile.tts_model_name.is_empty():
		return null
	return Catalog.try_get_tts_capabilities(profile.tts_model_name)


## Unity [code]Show[/code]: true when [param caps] is unknown, the capability [param key] is supported,
## or the value is not at its default ([param value_is_default] false).
static func show(caps: Variant, key: String, value_is_default: bool) -> bool:
	if not caps is Dictionary:
		return true
	if supports(caps, key):
		return true
	return not value_is_default


## True when [param caps] supports [param key]. The pseudo key [code]emotions[/code] means the model
## lists at least one emotion.
static func supports(caps: Variant, key: String) -> bool:
	if not caps is Dictionary:
		return true
	var c: Dictionary = caps
	if key == "emotions":
		var emotions: Variant = c.get("emotions", [])
		return emotions is Array and not (emotions as Array).is_empty()
	return bool(c.get(key, false))


## How the speaker row is drawn for [param profile] with [param caps]: [code]plain[/code] (caps unknown),
## [code]presets[/code], [code]slider[/code] (more than one speaker), [code]stale[/code] (single speaker,
## non-zero value) or [code]hidden[/code].
static func speaker_mode(profile: TryllVoiceProfile, caps: Variant) -> String:
	if not caps is Dictionary:
		return "plain"
	var presets: Variant = (caps as Dictionary).get("voice_presets", [])
	if presets is Array and not (presets as Array).is_empty():
		return "presets"
	if int((caps as Dictionary).get("num_speakers", 0)) > 1:
		return "slider"
	return "stale" if profile.speaker_id != 0 else "hidden"


## The profile fields shown for [param profile] with [param caps], in declaration order.
static func visible_profile_fields(profile: TryllVoiceProfile, caps: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	if speaker_mode(profile, caps) != "hidden":
		result.append("speaker_id")
	if show(caps, "reference_voice", profile.reference_voice.is_empty()):
		result.append("reference_voice")
	if show(caps, "voice_description", profile.voice_description.is_empty()):
		result.append("voice_description")
	if show(caps, "speed", is_equal_approx(profile.speed, 1.0)):
		result.append("speed")
	if show(caps, "loudness", is_equal_approx(profile.loudness, 1.0)):
		result.append("loudness")
	if show(caps, "language_per_call", profile.lang.is_empty()):
		result.append("lang")
	if not caps is Dictionary or supports(caps, "expressiveness"):
		result.append("expressiveness")
	return result


## The mode fields shown for [param mode] with [param caps] (name and sentence gap are always shown and
## not listed).
static func visible_mode_fields(mode: TryllDeliveryMode, caps: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	if show(caps, "reference_voice", mode.reference_voice.is_empty()):
		result.append("reference_voice")
	if show(caps, "delivery_instruction", mode.instruction.is_empty()):
		result.append("instruction")
	if show(caps, "expressiveness", mode.expressiveness < 0.0):
		result.append("expressiveness")
	if show(caps, "speed", is_equal_approx(mode.speed_scale, 1.0)):
		result.append("speed_scale")
	if show(caps, "emotions", mode.emotion.is_empty()):
		result.append("emotion")
	if show(caps, "loudness", is_equal_approx(mode.loudness_scale, 1.0)):
		result.append("loudness_scale")
	return result


## The languages the project manifest declares for [param profile]'s model (empty when unknown).
static func declared_languages(profile: TryllVoiceProfile) -> PackedStringArray:
	if profile == null or profile.tts_model_name.is_empty():
		return PackedStringArray()
	var manifest := Env.manifest()
	return manifest.languages_of(profile.tts_model_name) if manifest != null else PackedStringArray()


## Entries of the speaker preset dropdown of [param profile] with [param caps].
static func speaker_entries(profile: TryllVoiceProfile, caps: Variant) -> Dictionary:
	var entries: Array[Dictionary] = []
	var presets: Array = (caps as Dictionary).get("voice_presets", []) if caps is Dictionary else []
	for i in presets.size():
		var preset: Dictionary = presets[i] if presets[i] is Dictionary else {}
		var label := str(preset.get("label", ""))
		if label.is_empty():
			label = str(preset.get("id", ""))
		entries.append({"label": "%d: %s" % [i, label], "value": i, "tooltip": str(preset.get("description", ""))})
	var current := profile.speaker_id
	var selected := current
	if current < 0 or current >= presets.size():
		entries.append({"label": "%d: (out of range)" % current, "value": null})
		selected = presets.size()
	return {"entries": entries, "selected": selected}


## Entries of the Lang dropdown of [param profile] for the [param declared] languages.
static func lang_entries(profile: TryllVoiceProfile, declared: PackedStringArray) -> Dictionary:
	var values: Array[String] = [""]
	var entries: Array[Dictionary] = [{"label": PROJECT_LANGUAGE_LABEL, "value": ""}]
	for code: String in declared:
		if code.is_empty() or values.has(code):
			continue
		values.append(code)
		entries.append({"label": "%s (%s)" % [TryllLanguages.display_name(code), code], "value": code})
	var current := profile.lang
	if not values.has(current):
		values.append(current)
		var spoken := declared.has(TryllLanguages.language_of(current))
		entries.append({"label": current if spoken else "%s (not a language of this model)" % current, "value": current})
	return {"entries": entries, "selected": values.find(current)}


## Entries of the Emotion dropdown of [param mode] with [param caps]; the field tooltip is the
## selected emotion's guide.
static func emotion_entries(mode: TryllDeliveryMode, caps: Variant) -> Dictionary:
	var values: Array[String] = [""]
	var entries: Array[Dictionary] = [{"label": "(neutral)", "value": ""}]
	var listed: Variant = (caps as Dictionary).get("emotions", []) if caps is Dictionary else []
	if listed is Array:
		for emotion: Variant in listed:
			var emotion_name := str(emotion.get("name", "")) if emotion is Dictionary else str(emotion)
			var guide := str(emotion.get("guide", "")) if emotion is Dictionary else ""
			if emotion_name.is_empty() or values.has(emotion_name):
				continue
			values.append(emotion_name)
			entries.append({"label": emotion_name, "value": emotion_name, "tooltip": guide})
	var current := mode.emotion
	if not values.has(current):
		values.append(current)
		entries.append({"label": "%s (not an emotion of this voice)" % current, "value": current})
	var selected := values.find(current)
	var guide_text := str(entries[selected].get("tooltip", "")) if selected > 0 else ""
	return {"entries": entries, "selected": selected, "field_tooltip": guide_text}


## Entries of the Default Delivery Mode dropdown of [param profile]: [code]neutral (built in)[/code], the
## mode names, and a stale current value (a stored [code]neutral[/code] reads as the built-in entry).
static func default_mode_entries(profile: TryllVoiceProfile) -> Dictionary:
	var values: Array[String] = [""]
	for mode: TryllDeliveryMode in profile.delivery_modes:
		if mode != null and not mode.mode_name.is_empty() and not values.has(mode.mode_name):
			values.append(mode.mode_name)
	var current := profile.default_delivery_mode
	if current == TryllVoiceProfile.NEUTRAL_MODE:
		current = ""
	if not values.has(current):
		values.append(current)
	var entries: Array[Dictionary] = []
	for i in values.size():
		entries.append({"label": NEUTRAL_LABEL if i == 0 else values[i], "value": values[i]})
	return {"entries": entries, "selected": values.find(current)}


## The name a new mode at [param index] gets ([code]angry[/code] first, then [code]mode_<i>[/code]).
static func new_mode_name(index: int) -> String:
	return "angry" if index == 0 else "mode_%d" % index


## Appends a new delivery mode to [param profile] as one undo step and returns it.
static func add_delivery_mode(profile: TryllVoiceProfile) -> TryllDeliveryMode:
	var mode := TryllDeliveryMode.new()
	mode.mode_name = new_mode_name(profile.delivery_modes.size())
	var grown := profile.delivery_modes.duplicate()
	grown.append(mode)
	Util.commit(UNDO_ADD_MODE, [Util.change(profile, "delivery_modes", grown)], profile, [profile])
	return mode


## What forces a rebuild of a profile inspector: model, capability shape, shown fields, speaker row,
## declared languages and which delivery modes the list holds (their instance ids). A mode's name is
## typed by the user, so it is left out (a rebuild would take the focus of the Name field); the
## Default Delivery Mode dropdown rebuilds its entries by itself.
static func profile_signature(profile: TryllVoiceProfile) -> Array:
	var caps: Variant = caps_for(profile)
	var modes := PackedInt64Array()
	for mode: TryllDeliveryMode in profile.delivery_modes:
		modes.append(mode.get_instance_id() if mode != null else 0)
	return [profile.tts_model_name, caps, visible_profile_fields(profile, caps), speaker_mode(profile, caps),
			declared_languages(profile), modes]


## What forces a rebuild of a mode inspector.
static func mode_signature(mode: TryllDeliveryMode, owner: TryllVoiceProfile) -> Array:
	var caps: Variant = caps_for(owner)
	return [caps, visible_mode_fields(mode, caps)]


## The profile (inspected recently, or the inspector's edited object) that lists [param mode], or null.
func owner_profile_of(mode: TryllDeliveryMode) -> TryllVoiceProfile:
	if mode == null:
		return null
	var candidates: Array[Object] = []
	for ref: WeakRef in _recent_profiles:
		candidates.append(ref.get_ref())
	if Engine.is_editor_hint():
		var inspector := EditorInterface.get_inspector()
		if inspector != null:
			candidates.append(inspector.get_edited_object())
	for candidate: Object in candidates:
		if candidate is TryllVoiceProfile and (candidate as TryllVoiceProfile).delivery_modes.has(mode):
			return candidate as TryllVoiceProfile
	return null


# ── Rows ────────────────────────────────────────────────────────────────────

func _profile_property(plugin: Object, profile: TryllVoiceProfile, name: String, state: Dictionary) -> bool:
	var caps: Variant = state["caps"]
	match name:
		"tts_model_name":
			plugin.call(&"add_custom_control", Util.header("Model"))
			return false
		"speaker_id":
			# A stock slider must exist before any control is added in this call (see Util.stock_editor).
			var slider: EditorProperty = null
			if speaker_mode(profile, caps) == "slider":
				var count := int((caps as Dictionary).get("num_speakers", 1))
				slider = Util.stock_editor(profile, "speaker_id", PROPERTY_HINT_RANGE, "0,%d,1" % (count - 1))
			if not profile.tts_model_name.is_empty() and not caps is Dictionary:
				plugin.call(&"add_custom_control", Util.message_box(NO_CAPS_INFO, Util.Severity.INFO, "NoCapabilities"))
			plugin.call(&"add_custom_control", Util.header("Identity"))
			return _speaker_row(plugin, profile, caps, slider)
		"reference_voice", "voice_description", "speed", "loudness", "expressiveness":
			return not visible_profile_fields(profile, caps).has(name)
		"lang":
			if not visible_profile_fields(profile, caps).has(name):
				return true
			var declared := declared_languages(profile)
			if declared.is_empty():
				return false
			var editor: EditorProperty = ChoiceProperty.new()
			var provider := func(object: Object) -> Dictionary:
				var held := object as TryllVoiceProfile
				return lang_entries(held, declared_languages(held))
			editor.call(&"setup", provider)
			plugin.call(&"add_property_editor", name, editor, false, "Lang")
			return true
		"sentence_gap_ms":
			# Moved under the Speech header (placed at "prepare").
			return true
		"prepare":
			var gap := Util.stock_editor(profile, "sentence_gap_ms")
			plugin.call(&"add_custom_control", Util.header("Speech"))
			Util.add_editor(plugin, "sentence_gap_ms", gap, SENTENCE_GAP_LABEL)
			return false
		"default_delivery_mode":
			var add := Button.new()
			add.name = "AddDeliveryMode"
			add.text = ADD_MODE_TEXT
			add.tooltip_text = MODES_TOOLTIP
			add.pressed.connect(func() -> void: add_delivery_mode(profile))
			plugin.call(&"add_custom_control", add)
			var editor: EditorProperty = ChoiceProperty.new()
			var provider := func(object: Object) -> Dictionary: return default_mode_entries(object as TryllVoiceProfile)
			editor.call(&"setup", provider)
			plugin.call(&"add_property_editor", name, editor, false, "Default Delivery Mode")
			return true
	return false


func _speaker_row(plugin: Object, profile: TryllVoiceProfile, caps: Variant, slider: EditorProperty) -> bool:
	match speaker_mode(profile, caps):
		"presets":
			var editor: EditorProperty = ChoiceProperty.new()
			var provider := func(object: Object) -> Dictionary:
				var owner := object as TryllVoiceProfile
				return speaker_entries(owner, caps_for(owner))
			editor.call(&"setup", provider)
			plugin.call(&"add_property_editor", "speaker_id", editor, false, "Speaker")
			return true
		"slider":
			if slider == null:
				return false
			Util.add_editor(plugin, "speaker_id", slider, "Speaker Id")
			return true
		"hidden":
			return true
	return false


func _mode_property(plugin: Object, mode: TryllDeliveryMode, name: String, state: Dictionary) -> bool:
	if not MODE_FIELDS.has(name):
		return false
	var caps: Variant = state["caps"]
	if not visible_mode_fields(mode, caps).has(name):
		return true
	if name == "emotion" and supports(caps, "emotions") and caps is Dictionary:
		var editor: EditorProperty = ChoiceProperty.new()
		var provider := func(object: Object) -> Dictionary:
			var held := object as TryllDeliveryMode
			return emotion_entries(held, caps_for(owner_profile_of(held)))
		editor.call(&"setup", provider)
		plugin.call(&"add_property_editor", name, editor, false, "Emotion")
		return true
	return false


func _refresh_issues(state: Dictionary, profile: TryllVoiceProfile) -> void:
	var list: Variant = state.get("issues")
	if list is Container and is_instance_valid(list):
		Util.fill_issue_list(list, VoiceValidator.validate_voice_profile(profile))


func _remember(profile: TryllVoiceProfile) -> void:
	var kept: Array[WeakRef] = [weakref(profile)]
	for ref: WeakRef in _recent_profiles:
		var held: Variant = ref.get_ref()
		if held != null and held != profile and kept.size() < MAX_RECENT:
			kept.append(ref)
	_recent_profiles = kept
