# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorProperty
## [code]Name[/code] of a ClassifyAttributesLLM attribute, with rename propagation (spec 04 7.12, 5).
##
## A text field that commits on Enter or focus loss. When the old and the new name are both non-empty
## and the attribute's graph and owning node are known ([code]tryll_inspector_context.gd resolve[/code]),
## every reference to the attribute's output slot [code]<prefix>_<old>[/code] is rewritten to
## [code]<prefix>_<new>[/code] ([code]tryll_rename_propagation.gd propagate_attribute_rename[/code]).
## The name and every rewritten field are one undo step named [code]Rename Tryll Attribute[/code].

const Rules := preload("res://addons/tryll/editor/inspector_assets/classify_attribute_rules.gd")
const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")
const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")
const Rename := preload("res://addons/tryll/editor/graph_logic/tryll_rename_propagation.gd")

var _edit: LineEdit
var _committing: bool = false


func _init() -> void:
	_edit = LineEdit.new()
	_edit.name = "AttributeNameEdit"
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.select_all_on_focus = true
	add_child(_edit)
	add_focusable(_edit)
	_edit.text_submitted.connect(_on_text_submitted)
	_edit.focus_exited.connect(_on_focus_exited)


func _update_property() -> void:
	if _committing:
		return
	var current := _current()
	if not _edit.has_focus() or _edit.text == current:
		_edit.text = current


## Renames the edited attribute to [param requested] and propagates the slot rename. Returns true when
## anything changed.
func commit(requested: String) -> bool:
	var attribute := get_edited_object()
	if attribute == null:
		return false
	var old_name := _current()
	if requested == old_name:
		return false
	_committing = true
	var resolved := Context.resolve(attribute)
	var graph := resolved["graph"] as TryllGraphDescription
	var owner := resolved["node"] as TryllNodeDescription
	var state: Array[Dictionary] = []
	if graph != null:
		state = Rename.capture_state(graph)
	attribute.set(get_edited_property(), requested)
	if graph != null and owner != null and not old_name.is_empty() and not requested.is_empty():
		Rename.propagate_attribute_rename(graph, owner, old_name, requested)
	var changes: Array[Dictionary] = [{
		"object": attribute, "property": str(get_edited_property()), "old_value": old_name, "new_value": requested,
	}]
	changes.append_array(Rename.changed_properties(state))
	# Util.commit applies the new values itself; start from the old ones.
	for i in range(changes.size() - 1, -1, -1):
		(changes[i]["object"] as Object).set(changes[i]["property"], changes[i]["old_value"])
	var context: Object = graph if graph != null else attribute
	var refresh: Array = Context.rename_refresh_targets(graph, [attribute]) if graph != null else [attribute]
	var done := Util.commit(Rules.UNDO_RENAME_ATTRIBUTE, changes, context, refresh)
	_committing = false
	_edit.text = _current()
	return done


func _current() -> String:
	var attribute := get_edited_object()
	if attribute == null:
		return ""
	var value: Variant = attribute.get(get_edited_property())
	return "" if value == null else str(value)


func _on_text_submitted(text: String) -> void:
	commit(text)


func _on_focus_exited() -> void:
	if _committing:
		return
	if _edit.text != _current():
		commit(_edit.text)


## Test view: [code]{text}[/code].
func debug_snapshot() -> Dictionary:
	return {"text": _edit.text}


## Test hook: types [param text] and presses Enter.
func debug_commit_for_tests(text: String) -> bool:
	_edit.text = text
	return commit(text)
