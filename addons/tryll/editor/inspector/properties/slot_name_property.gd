# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Slot name commit widget for [code]output_name[/code] (tag [code]slot_name[/code]; spec 04 5.2,
## Unity [code]TryllSlotNameDrawer[/code]).
##
## A text field that commits on Enter or focus loss. Empty stays empty: the node then writes the
## slot under its own name (shown as the placeholder). A commit runs
## [code]tryll_rename_propagation.gd rename_slot[/code]: a non-empty name with bad grammar or the
## reserved [code]user_message[/code] logs [code][Tryll] Invalid slot name ...[/code] and reverts;
## a name another node already writes is kept (never made unique) and logs one warning; when the
## effective slot changed, every slot reference in the graph follows. One undo step named
## [code]Rename Tryll Slot[/code]. Without a graph or owning node the raw value is written.

const Rename := preload("res://addons/tryll/editor/graph_logic/tryll_rename_propagation.gd")
const Undo := preload("res://addons/tryll/editor/inspector/tryll_inspector_undo.gd")

var _edit: LineEdit
var _committing: bool = false


func _build() -> void:
	_edit = LineEdit.new()
	_edit.name = "SlotNameEdit"
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.select_all_on_focus = true
	add_child(_edit)
	add_focusable(_edit)
	_edit.text_submitted.connect(_on_text_submitted)
	_edit.focus_exited.connect(_on_focus_exited)


func _update_property() -> void:
	if _committing:
		return
	_updating = true
	var current := read_text()
	if not _edit.has_focus() or _edit.text == current:
		_edit.text = current
	var owner: TryllNodeDescription = resolve_context()["node"]
	_edit.placeholder_text = owner.node_name if owner != null else ""
	_updating = false


## Commits [param requested] as the slot override. Returns the rule result
## [code]{status, value, message, warning}[/code] of [code]rename_slot[/code].
func commit(requested: String) -> Dictionary:
	var params := get_edited_object()
	if params == null:
		return {"status": Rename.STATUS_UNCHANGED, "value": requested, "message": "", "warning": ""}
	var field := property_name()
	var old_override := read_text()
	if requested == old_override:
		return {"status": Rename.STATUS_UNCHANGED, "value": old_override, "message": "", "warning": ""}
	_committing = true
	var resolved := Context.resolve(params)
	var graph: TryllGraphDescription = resolved["graph"]
	var node: TryllNodeDescription = resolved["node"]
	var state: Array[Dictionary] = []
	var result: Dictionary
	if graph != null and node != null:
		state = Rename.capture_state(graph)
		result = Rename.rename_slot(graph, node, requested)
	else:
		state.append({"object": params, "property": field, "value": old_override})
		params.set(field, requested)
		result = {"status": Rename.STATUS_RAW, "value": requested, "message": "", "warning": ""}
	match str(result["status"]):
		Rename.STATUS_INVALID:
			TryllLog.warning(str(result["message"]))
		Rename.STATUS_RAW, Rename.STATUS_RENAMED:
			if not str(result.get("warning", "")).is_empty():
				TryllLog.warning(str(result["warning"]))
			var context: Object = graph if graph != null else params
			Undo.commit(Rename.UNDO_RENAME_SLOT, Rename.changed_properties(state), context,
					Context.rename_refresh_targets(graph, [params]))
	_committing = false
	_edit.text = read_text()
	return result


func _on_text_submitted(text: String) -> void:
	commit(text)


func _on_focus_exited() -> void:
	if _updating or _committing:
		return
	if _edit.text != read_text():
		commit(_edit.text)


## Test view: [code]{text, placeholder}[/code].
func debug_snapshot() -> Dictionary:
	return {"text": _edit.text, "placeholder": _edit.placeholder_text}


## Test hook: types [param text] and presses Enter.
func debug_commit_for_tests(text: String) -> Dictionary:
	_edit.text = text
	return commit(text)
