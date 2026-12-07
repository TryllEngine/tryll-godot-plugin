# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Node name commit widget for [member TryllNodeDescription.node_name] (tag [code]node_rename[/code];
## spec 04 5.1, Unity [code]TryllNodeRenameDrawer[/code]).
##
## A text field that commits on Enter or focus loss. A commit runs
## [code]tryll_rename_propagation.gd rename_node[/code] against the graph that holds the node (found
## by identity, so a fresh node with an empty name works): an invalid or reserved name logs
## [code][Tryll] Invalid node name ...[/code] and reverts; a valid one is made unique, renamed, and
## the start node, every exit and (when the node's slot was its own name) every slot reference
## follow. The whole change is one undo step named [code]Rename Tryll Node[/code]. Without a graph
## the raw value is written, also as one undo step.

const Rename := preload("res://addons/tryll/editor/graph_logic/tryll_rename_propagation.gd")
const Undo := preload("res://addons/tryll/editor/inspector/tryll_inspector_undo.gd")

var _edit: LineEdit
var _committing: bool = false


func _build() -> void:
	_edit = LineEdit.new()
	_edit.name = "NodeNameEdit"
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
	_updating = false


## Commits [param requested] as the node's new name. Returns the rule result
## [code]{status, name, message}[/code] of [code]rename_node[/code].
func commit(requested: String) -> Dictionary:
	var node := get_edited_object() as TryllNodeDescription
	if node == null:
		return {"status": Rename.STATUS_UNCHANGED, "name": "", "message": ""}
	_committing = true
	var graph := Context.find_graph(node)
	var old_name := node.node_name
	var state: Array[Dictionary] = []
	if graph != null:
		state = Rename.capture_state(graph)
	else:
		state.append({"object": node, "property": "node_name", "value": old_name})
	var result := Rename.rename_node(graph, node, requested)
	match str(result["status"]):
		Rename.STATUS_INVALID:
			TryllLog.warning(str(result["message"]))
		Rename.STATUS_RAW, Rename.STATUS_RENAMED:
			var changes := Rename.changed_properties(state)
			var context: Object = graph if graph != null else node
			Undo.commit(Rename.UNDO_RENAME_NODE, changes, context, Context.rename_refresh_targets(graph, [node]))
	_committing = false
	_edit.text = node.node_name
	return result


func _on_text_submitted(text: String) -> void:
	commit(text)


func _on_focus_exited() -> void:
	if _updating or _committing:
		return
	var node := get_edited_object() as TryllNodeDescription
	if node != null and _edit.text != node.node_name:
		commit(_edit.text)


## Test view: [code]{text}[/code].
func debug_snapshot() -> Dictionary:
	return {"text": _edit.text}


## Test hook: types [param text] and presses Enter.
func debug_commit_for_tests(text: String) -> Dictionary:
	_edit.text = text
	return commit(text)
