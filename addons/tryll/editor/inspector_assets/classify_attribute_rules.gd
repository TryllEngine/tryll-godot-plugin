# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Rules of the ClassifyAttributesLLM attribute rows (spec 04 7.12, Unity
## [code]TryllClassifyAttributeDefDrawer[/code]), without UI.
##
## [method visible_fields] lists the fields an attribute of each kind shows; [method coerce_changes]
## puts the fields its kind hides back to their defaults, because the validator (spec 04 section 6
## rule 12) rejects a hidden field that is off its default. [method uncertain_entries] builds the
## [code]Uncertain[/code] dropdown. The attribute is read through its generated properties
## ([code]name, kind, choices, statement, system_prompt, threshold, margin, uncertain_choice,
## boolean_trigger, score_trigger, score_threshold[/code]), so any object with them works.

## Reserved choice id of the "no confident answer" result (keep in sync with [code]nodes.fbs[/code]
## [code]uncertain_choice[/code]).
const UNCERTAIN_ID := "#uncertain"
## Default [code]threshold[/code].
const DEFAULT_THRESHOLD := 0.5
## Default [code]score_threshold[/code].
const DEFAULT_SCORE_THRESHOLD := 0.5
## Default [code]margin[/code].
const DEFAULT_MARGIN := 0.15
## Float tolerance of the coercion (Unity 0.0001).
const TOLERANCE := 0.0001

## Display names of the kinds, indexed by value ([code]TryllEnums.ATTRIBUTE_KIND_*[/code]).
const KIND_NAMES: Array[String] = ["Choice", "Boolean", "Score"]
## Every field whose visibility depends on the kind.
const KIND_FIELDS: Array[String] = [
	"name", "kind", "choices", "statement", "system_prompt", "threshold", "margin", "uncertain_choice",
	"boolean_trigger", "score_trigger", "score_threshold",
]
## Suffixes of the helper properties of a localizable field; they follow the field.
const HELPER_SUFFIXES: Array[String] = ["_localized", "_text_id"]
## Undo action name of a kind change.
const UNDO_SET_KIND := "Set Tryll Attribute Kind"
## Undo action name of an attribute rename.
const UNDO_RENAME_ATTRIBUTE := "Rename Tryll Attribute"
## Undo action name of the coercion an inspector parse commits.
const UNDO_COERCE := "Coerce Hidden Tryll Attribute Fields"


## The fields an attribute of [param kind] shows, in Unity's order.
static func visible_fields(kind: int) -> PackedStringArray:
	match kind:
		TryllEnums.ATTRIBUTE_KIND_BOOLEAN:
			return PackedStringArray(["name", "kind", "statement", "system_prompt", "threshold", "boolean_trigger"])
		TryllEnums.ATTRIBUTE_KIND_SCORE:
			return PackedStringArray(["name", "kind", "choices", "system_prompt", "score_trigger", "score_threshold"])
	return PackedStringArray(["name", "kind", "choices", "system_prompt", "threshold", "margin", "uncertain_choice"])


## True when [param property] is shown for an attribute of [param kind]. Properties outside
## [constant KIND_FIELDS] (and their helpers) are always shown.
static func is_visible(property: String, kind: int) -> bool:
	var base := base_field(property)
	if not KIND_FIELDS.has(base):
		return true
	return visible_fields(kind).has(base)


## The field a localizable helper ([code]<f>_localized[/code], [code]<f>_text_id[/code]) belongs to,
## else [param property] itself.
static func base_field(property: String) -> String:
	for suffix: String in HELPER_SUFFIXES:
		if property.ends_with(suffix):
			var base := property.substr(0, property.length() - suffix.length())
			if KIND_FIELDS.has(base):
				return base
	return property


## The change list ([code]{object, property, old_value, new_value}[/code]) that puts the fields
## [param kind] hides back to their defaults on [param attribute]: kind other than Boolean ->
## [code]boolean_trigger = Never[/code]; other than Score -> [code]score_trigger = Never[/code],
## [code]score_threshold = 0.5[/code]; other than Choice -> [code]margin = 0.15[/code]; Score ->
## [code]threshold = 0.5[/code]. Floats within [constant TOLERANCE] count as equal.
static func coerce_changes(attribute: Object, kind: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if attribute == null:
		return changes
	if kind != TryllEnums.ATTRIBUTE_KIND_BOOLEAN:
		_int_default(changes, attribute, "boolean_trigger", TryllEnums.BOOLEAN_TRIGGER_NEVER)
	if kind != TryllEnums.ATTRIBUTE_KIND_SCORE:
		_int_default(changes, attribute, "score_trigger", TryllEnums.SCORE_TRIGGER_NEVER)
		_float_default(changes, attribute, "score_threshold", DEFAULT_SCORE_THRESHOLD)
	if kind != TryllEnums.ATTRIBUTE_KIND_CHOICE:
		_float_default(changes, attribute, "margin", DEFAULT_MARGIN)
	if kind == TryllEnums.ATTRIBUTE_KIND_SCORE:
		_float_default(changes, attribute, "threshold", DEFAULT_THRESHOLD)
	return changes


## The change list of a kind change on [param attribute] to [param kind]: the kind itself first, then
## [method coerce_changes] for the new kind.
static func kind_changes(attribute: Object, kind: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if attribute == null:
		return changes
	var old_kind := int(attribute.get("kind"))
	if old_kind != kind:
		changes.append({"object": attribute, "property": "kind", "old_value": old_kind, "new_value": kind})
	changes.append_array(coerce_changes(attribute, kind))
	return changes


## Applies [method coerce_changes] for the attribute's own kind directly, with no undo step and
## without marking the resource edited (the inspector commits [method coerce_changes] instead).
## Returns true when a field changed.
static func coerce_in_place(attribute: Object) -> bool:
	if attribute == null:
		return false
	var changes := coerce_changes(attribute, int(attribute.get("kind")))
	for entry: Dictionary in changes:
		attribute.set(entry["property"], entry["new_value"])
	return not changes.is_empty()


## The entries of the [code]Uncertain[/code] dropdown of [param attribute]: [constant UNCERTAIN_ID],
## then each distinct non-empty choice id, then the current value when it is not listed. Returns
## [code]{entries: [{label, value}], selected}[/code]; an empty current value selects nothing (-1).
static func uncertain_entries(attribute: Object) -> Dictionary:
	var values: Array[String] = [UNCERTAIN_ID]
	if attribute != null:
		var choices: Variant = attribute.get("choices")
		if choices is Array:
			for choice: Variant in choices:
				if not (choice is Object) or choice == null:
					continue
				var id := str((choice as Object).get("id"))
				if not id.is_empty() and not values.has(id):
					values.append(id)
	var current := str(attribute.get("uncertain_choice")) if attribute != null else ""
	if not current.is_empty() and not values.has(current):
		values.append(current)
	var entries: Array[Dictionary] = []
	for value: String in values:
		entries.append({"label": value, "value": value})
	return {"entries": entries, "selected": values.find(current) if not current.is_empty() else -1}


static func _int_default(changes: Array[Dictionary], attribute: Object, property: String, value: int) -> void:
	var current := int(attribute.get(property))
	if current != value:
		changes.append({"object": attribute, "property": property, "old_value": current, "new_value": value})


static func _float_default(changes: Array[Dictionary], attribute: Object, property: String, value: float) -> void:
	var current := float(attribute.get(property))
	if absf(current - value) > TOLERANCE:
		changes.append({"object": attribute, "property": property, "old_value": current, "new_value": value})
