# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorProperty
## [code]Type[/code] of a [TryllVariableDecl] (spec 04 7.13).
##
## A dropdown of Int, Float, String, Bool and StringSet. Picking a type sets it and, for StringSet,
## turns [member TryllVariableDecl.allow_output_substitution] off in the same undo step; the inspector
## then rebuilds and shows the value field of the new type.

const Overrides := preload("res://addons/tryll/editor/inspector_assets/variable_override_list.gd")
const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")

var _option: OptionButton
var _updating: bool = false


func _init() -> void:
	_option = OptionButton.new()
	_option.name = "VariableType"
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in TryllVariableDecl.TYPE_NAMES.size():
		_option.add_item(TryllVariableDecl.TYPE_NAMES[i], i)
	add_child(_option)
	add_focusable(_option)
	_option.item_selected.connect(_on_item_selected)


func _update_property() -> void:
	var decl := get_edited_object() as TryllVariableDecl
	if decl == null:
		return
	_updating = true
	_option.select(_option.get_item_index(decl.type))
	_updating = false


## Sets the edited declaration's type to [param type] as one undo step. Returns true when anything
## changed.
func set_type(type: int) -> bool:
	var decl := get_edited_object() as TryllVariableDecl
	if decl == null:
		return false
	return Util.commit(Overrides.UNDO_SET_TYPE, Overrides.type_changes(decl, type), decl, [decl])


func _on_item_selected(index: int) -> void:
	if _updating:
		return
	set_type(_option.get_item_id(index))


## Test view: [code]{selected_text}[/code].
func debug_snapshot() -> Dictionary:
	return {"selected_text": _option.get_item_text(_option.selected) if _option.selected >= 0 else ""}


## Test hook: picks [param type] as a user would.
func debug_select_for_tests(type: int) -> void:
	var index := _option.get_item_index(type)
	_option.select(index)
	_on_item_selected(index)
