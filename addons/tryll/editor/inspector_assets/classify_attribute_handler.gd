# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for ClassifyAttributesLLM attribute and choice rows: [code]TryllClassifyAttributeDef[/code]
## and [code]TryllClassifyAttributeChoice[/code] (design 7.4 object table; spec 04 7.12).
##
## An attribute shows only the fields of its [code]kind[/code]
## ([code]classify_attribute_rules.gd visible_fields[/code]: Boolean = name, kind, statement,
## system prompt, threshold, boolean trigger; Score = name, kind, choices, system prompt, score
## trigger, score threshold; Choice = name, kind, choices, system prompt, threshold, margin,
## uncertain choice). Each parse first puts the fields the kind hides back to their defaults, as
## Unity does on every draw (the validator rejects a hidden field off its default), as a committed
## undo step so an external resource saves the fix. [code]Kind[/code]
## is [code]attribute_kind_property.gd[/code] (the kind change and the coercion are one undo step),
## [code]Name[/code] is [code]attribute_name_property.gd[/code] (rename propagation) and
## [code]Uncertain Choice[/code] is a dropdown labelled [code]Uncertain[/code] of [code]#uncertain[/code]
## and the choice ids. The localizable [code]statement[/code] and [code]system_prompt[/code] keep the
## text editor of the property table. A choice row keeps the stock fields (its prompt is localizable).

const Rules := preload("res://addons/tryll/editor/inspector_assets/classify_attribute_rules.gd")
const KindProperty := preload("res://addons/tryll/editor/inspector_assets/attribute_kind_property.gd")
const NameProperty := preload("res://addons/tryll/editor/inspector_assets/attribute_name_property.gd")
const ChoiceProperty := preload("res://addons/tryll/editor/inspector_assets/choice_property.gd")
const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")

## Class of an attribute row.
const ATTRIBUTE_CLASS := "TryllClassifyAttributeDef"
## Label of the uncertain-choice dropdown.
const UNCERTAIN_LABEL := "Uncertain"


## Coerces the hidden fields of an attribute before its fields are listed. The coercion is committed
## as one undo step ([constant Rules.UNDO_COERCE]), so the resource is marked edited and saved; the
## next parse finds nothing left to change.
func parse_begin(_plugin: Object, object: Object) -> void:
	if not is_attribute(object):
		return
	Util.commit(Rules.UNDO_COERCE, Rules.coerce_changes(object, int(object.get("kind"))), object)


## Hides the fields the attribute's kind does not use and replaces Kind, Name and Uncertain Choice.
func parse_property(plugin: Object, object: Object, _type: int, name: String, _hint_type: int,
		_hint_string: String, _usage_flags: int, _wide: bool) -> bool:
	if Util.is_instantiating():
		return true
	if not is_attribute(object):
		return false
	var kind := int(object.get("kind"))
	if not Rules.is_visible(name, kind):
		return true
	match name:
		"kind":
			plugin.call(&"add_property_editor", name, KindProperty.new(), false, "")
			return true
		"name":
			plugin.call(&"add_property_editor", name, NameProperty.new(), false, "")
			return true
		"uncertain_choice":
			var editor: EditorProperty = ChoiceProperty.new()
			editor.call(&"setup", Rules.uncertain_entries)
			plugin.call(&"add_property_editor", name, editor, false, UNCERTAIN_LABEL)
			return true
	return false


## True for a [code]TryllClassifyAttributeDef[/code].
static func is_attribute(object: Object) -> bool:
	return object != null and object.is_class(ATTRIBUTE_CLASS)
