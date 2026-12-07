# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorProperty
## [code]Kind[/code] of a ClassifyAttributesLLM attribute (spec 04 7.12).
##
## A dropdown of Choice, Boolean and Score. Picking a kind sets it and, in the same undo step, puts the
## fields the new kind hides back to their defaults ([code]classify_attribute_rules.gd
## coerce_changes[/code]); the inspector then rebuilds and shows the new kind's fields.

const Rules := preload("res://addons/tryll/editor/inspector_assets/classify_attribute_rules.gd")
const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")
const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")

var _option: OptionButton
var _updating: bool = false


func _init() -> void:
	_option = OptionButton.new()
	_option.name = "Kind"
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in Rules.KIND_NAMES.size():
		_option.add_item(Rules.KIND_NAMES[i], i)
	add_child(_option)
	add_focusable(_option)
	_option.item_selected.connect(_on_item_selected)


func _update_property() -> void:
	var object := get_edited_object()
	if object == null:
		return
	_updating = true
	_option.select(_option.get_item_index(int(object.get(get_edited_property()))))
	_updating = false


## Sets the edited attribute's kind to [param kind] with the hidden-field coercion, as one undo step.
## Returns true when anything changed.
func set_kind(kind: int) -> bool:
	var attribute := get_edited_object()
	if attribute == null:
		return false
	var graph := Context.find_graph(attribute)
	var context: Object = graph if graph != null else attribute
	return Util.commit(Rules.UNDO_SET_KIND, Rules.kind_changes(attribute, kind), context, [attribute])


func _on_item_selected(index: int) -> void:
	if _updating:
		return
	set_kind(_option.get_item_id(index))


## Test view: [code]{selected_text}[/code].
func debug_snapshot() -> Dictionary:
	return {"selected_text": _option.get_item_text(_option.selected) if _option.selected >= 0 else ""}


## Test hook: picks [param kind] as a user would.
func debug_select_for_tests(kind: int) -> void:
	var index := _option.get_item_index(kind)
	_option.select(index)
	_on_item_selected(index)
