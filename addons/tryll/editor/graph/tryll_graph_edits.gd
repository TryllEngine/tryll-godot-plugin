# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Every edit the Workflow Graph makes to a [TryllWorkflow], each as one undoable action
## (spec 06 4.3 edit table, 4.5 rename rules; design 7.5).
##
## One instance edits one workflow. Each method computes the property changes first and then hands
## them to [method commit], which records them as one [EditorUndoRedoManager] action in the
## workflow's history with the Unity undo label:
## [br]- [constant UNDO_SET_START] / [constant UNDO_CLEAR_START]: the Entry edge
## ([member TryllGraphDescription.start_node]);
## [br]- [code]Wire '<exit>'[/code] / [code]Unwire '<exit>'[/code]: one exit field;
## [br]- [code]Add <name>[/code]: a new node with default params and a unique name ([code]Generate[/code],
## [code]Generate2[/code], ...);
## [br]- [code]Delete <name>[/code]: the nodes go (a multi-node delete is one action, labelled after the
## first node), the start node is cleared when it named one of them, and every exit of the remaining
## nodes that named one becomes empty (END);
## [br]- [code]Rename <old>[/code]: name grammar, uniquify and reference propagation of
## [code]tryll_rename_propagation.gd[/code];
## [br]- [method set_value]: a workflow-level field (default model, text table).
## [br][br]
## The action's do and undo sides call [method _apply], which writes the values (arrays as fresh
## copies, so a later in-place change cannot corrupt the history), emits [signal Resource.changed]
## on every touched resource and on the workflow, refreshes open inspectors, and tells the listener
## ([method set_listener]) through [code]on_graph_edit_applied(workflow, label, committing)[/code].
## [code]committing[/code] is true while the action is first committed (the canvas then updates in
## place and keeps the user's layout) and false on undo and redo (the canvas repopulates).
## Without an editor undo manager the changes are applied directly.

const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")
const Queries := preload("res://addons/tryll/editor/graph_logic/tryll_graph_queries.gd")
const Rename := preload("res://addons/tryll/editor/graph_logic/tryll_rename_propagation.gd")

## Undo label: an edge from Entry.
const UNDO_SET_START := "Set Start Node"
## Undo label: the Entry edge was deleted.
const UNDO_CLEAR_START := "Clear Start Node"
## Undo label format: an edge from an exit port ([code]%s[/code] = exit name).
const UNDO_WIRE := "Wire '%s'"
## Undo label format: an exit edge was deleted ([code]%s[/code] = exit name).
const UNDO_UNWIRE := "Unwire '%s'"
## Undo label format: a node was added ([code]%s[/code] = its name).
const UNDO_ADD := "Add %s"
## Undo label format: a node was deleted ([code]%s[/code] = its name).
const UNDO_DELETE := "Delete %s"
## Undo label format: a node was renamed ([code]%s[/code] = its old name).
const UNDO_RENAME := "Rename %s"
## Undo label of the workflow inspector's default model field.
const UNDO_SET_DEFAULT_MODEL := "Set Default Model Name"
## Undo label of the workflow inspector's text table field.
const UNDO_SET_TEXT_TABLE := "Set Text Table"

## The workflow this instance edits.
var workflow: TryllWorkflow = null
## Undo manager used instead of the editor's (tests); null = [method EditorInterface.get_editor_undo_redo].
var undo_redo_override: Object = null

var _listener: WeakRef = null
var _committing: bool = false


func _init(p_workflow: TryllWorkflow = null) -> void:
	workflow = p_workflow


## Sets the object told about every applied edit (held weakly). It must implement
## [code]on_graph_edit_applied(workflow: TryllWorkflow, label: String, committing: bool)[/code].
func set_listener(listener: Object) -> void:
	_listener = weakref(listener) if listener != null else null


## The graph being edited, or null.
func graph() -> TryllGraphDescription:
	return workflow.graph if workflow != null else null


## True while an action of this instance is being committed.
func is_committing() -> bool:
	return _committing


# ── Edges ────────────────────────────────────────────────────────────────────

## Makes [param target_name] the start node ([constant UNDO_SET_START]). False when nothing changed.
func set_start_node(target_name: String) -> bool:
	var target_graph := graph()
	if target_graph == null or target_graph.start_node == target_name:
		return false
	return commit(UNDO_SET_START, [_change(target_graph, "start_node", target_graph.start_node, target_name)])


## Clears the start node ([constant UNDO_CLEAR_START]). False when it was already empty.
func clear_start_node() -> bool:
	var target_graph := graph()
	if target_graph == null or target_graph.start_node.is_empty():
		return false
	return commit(UNDO_CLEAR_START, [_change(target_graph, "start_node", target_graph.start_node, "")])


## Points the exit [param exit_field] (wire name [param exit_name]) of [param node] at
## [param target_name] ([code]Wire '<exit>'[/code]). False when nothing changed.
func wire(node: TryllNodeDescription, exit_field: String, exit_name: String, target_name: String) -> bool:
	if node == null or node.params == null or exit_field.is_empty():
		return false
	var old := Registry.read_exit(node.params, exit_field)
	if old == target_name:
		return false
	return commit(UNDO_WIRE % exit_name, [_change(node.params, exit_field, old, target_name)])


## Empties the exit [param exit_field] of [param node] ([code]Unwire '<exit>'[/code]). False when it
## was already empty.
func unwire(node: TryllNodeDescription, exit_field: String, exit_name: String) -> bool:
	if node == null or node.params == null or exit_field.is_empty():
		return false
	var old := Registry.read_exit(node.params, exit_field)
	if old.is_empty():
		return false
	return commit(UNDO_UNWIRE % exit_name, [_change(node.params, exit_field, old, "")])


# ── Nodes ────────────────────────────────────────────────────────────────────

## A node of [param type] (params class, short type name or builder name) with default params and a
## name unique in the graph (the type's display name, then [code]2[/code], [code]3[/code], ...). Not
## added yet: pass it to [method add_node]. Null for an unknown type or without a graph.
func new_node(type: Variant) -> TryllNodeDescription:
	var target_graph := graph()
	if target_graph == null:
		return null
	var params := Registry.new_params(type)
	if params == null:
		return null
	var node := TryllNodeDescription.new()
	node.node_name = Queries.unique_node_name(target_graph, Registry.display_name(params))
	node.params = params
	return node


## Appends [param node] to the graph ([code]Add <name>[/code]).
func add_node(node: TryllNodeDescription) -> bool:
	var target_graph := graph()
	if target_graph == null or node == null or target_graph.nodes.has(node):
		return false
	var nodes: Array[TryllNodeDescription] = target_graph.nodes.duplicate()
	nodes.append(node)
	return commit(UNDO_ADD % node.node_name, [_change(target_graph, "nodes", target_graph.nodes.duplicate(), nodes)])


## Removes [param node] ([code]Delete <name>[/code]): the start node is cleared when it named the
## node, and every exit of the remaining nodes that named it becomes empty.
func delete_node(node: TryllNodeDescription) -> bool:
	var targets: Array[TryllNodeDescription] = [node]
	return delete_nodes(targets)


## Removes every node of [param targets] that is in the graph as one action, labelled
## [code]Delete <name>[/code] after the first of them (one Delete key press is one undo step, like
## Unity's grouped removal batch). The start node is cleared when it named a removed node, and every
## exit of the remaining nodes that named one becomes empty. False when none of them is in the graph.
func delete_nodes(targets: Array[TryllNodeDescription]) -> bool:
	var target_graph := graph()
	if target_graph == null:
		return false
	var valid: Array[TryllNodeDescription] = []
	var deleted_names: Dictionary = {}
	for node: TryllNodeDescription in targets:
		if node == null or valid.has(node) or not target_graph.nodes.has(node):
			continue
		valid.append(node)
		if not node.node_name.is_empty():
			deleted_names[node.node_name] = true
	if valid.is_empty():
		return false
	var kept: Array[TryllNodeDescription] = []
	for candidate: TryllNodeDescription in target_graph.nodes:
		if not valid.has(candidate):
			kept.append(candidate)
	var changes: Array[Dictionary] = [_change(target_graph, "nodes", target_graph.nodes.duplicate(), kept)]
	if deleted_names.has(target_graph.start_node):
		changes.append(_change(target_graph, "start_node", target_graph.start_node, ""))
	for other: TryllNodeDescription in kept:
		if other == null or other.params == null:
			continue
		for exit_field: Dictionary in Registry.get_exit_fields(other.params):
			var value := Registry.read_exit(other.params, exit_field["field"])
			if not value.is_empty() and deleted_names.has(value):
				changes.append(_change(other.params, exit_field["field"], value, ""))
	return commit(UNDO_DELETE % valid[0].node_name, changes)


## Renames [param node] to [param requested] by the rules of spec 06 4.5 ([code]Rename <old>[/code]):
## the name is made unique, the start node and every exit follow, and when the node's slot was its
## own name every slot reference follows too. An invalid or reserved name logs a warning and changes
## nothing; [param from_popup] picks the wording (the canvas popup has no "Reverted to" part).
## Returns the rule result [code]{status, name, message}[/code] of [code]rename_node[/code].
func rename_node(node: TryllNodeDescription, requested: String, from_popup: bool) -> Dictionary:
	var target_graph := graph()
	if target_graph == null or node == null:
		return {"status": Rename.STATUS_UNCHANGED, "name": "", "message": ""}
	var old_name := node.node_name
	if requested == old_name:
		return {"status": Rename.STATUS_UNCHANGED, "name": old_name, "message": ""}
	var state := Rename.capture_state(target_graph)
	var result := Rename.rename_node(target_graph, node, requested)
	match str(result["status"]):
		Rename.STATUS_INVALID:
			var message := Rename.invalid_node_name_popup_message(requested) if from_popup else str(result["message"])
			result["message"] = message
			TryllLog.warning(message)
		Rename.STATUS_RENAMED, Rename.STATUS_RAW:
			var changes := Rename.changed_properties(state)
			# The rule already wrote the new values; put the old ones back so the action applies them.
			for i in range(changes.size() - 1, -1, -1):
				var change: Dictionary = changes[i]
				(change["object"] as Object).set(change["property"], change["old_value"])
			commit(UNDO_RENAME % old_name, changes)
	return result


# ── Workflow fields ──────────────────────────────────────────────────────────

## Sets [param property] of [param object] (the workflow or its graph) to [param value] as one
## action named [param label]. False when the value did not change.
func set_value(object: Object, property: String, value: Variant, label: String) -> bool:
	if object == null:
		return false
	var old: Variant = object.get(property)
	if typeof(old) == typeof(value) and old == value:
		return false
	return commit(label, [_change(object, property, old, value)])


# ── Commit ───────────────────────────────────────────────────────────────────

## Records [param changes] ([code][{object, property, old_value, new_value}][/code], not applied yet) as
## one action named [param label] and applies them. Returns false when there is nothing to commit.
func commit(label: String, changes: Array[Dictionary]) -> bool:
	if changes.is_empty():
		return false
	var forward: Array = []
	for change: Dictionary in changes:
		forward.append([change["object"], change["property"], _frozen(change["new_value"])])
	var backward: Array = []
	for i in range(changes.size() - 1, -1, -1):
		var change: Dictionary = changes[i]
		backward.append([change["object"], change["property"], _frozen(change["old_value"])])
	var manager := _manager()
	_committing = true
	if manager == null:
		_apply(forward, label)
	else:
		var context: Object = workflow if workflow != null else changes[0]["object"]
		manager.call(&"create_action", label, UndoRedo.MERGE_DISABLE, context)
		manager.call(&"add_do_method", self, &"_apply", forward, label)
		manager.call(&"add_undo_method", self, &"_apply", backward, label)
		manager.call(&"commit_action", true)
	_committing = false
	return true


## The undo history this instance's actions go to (tests), or null outside the editor.
func history() -> UndoRedo:
	var manager := _manager()
	if manager == null or workflow == null:
		return null
	return manager.call(&"get_history_undo_redo", manager.call(&"get_object_history_id", workflow)) as UndoRedo


## Writes [param entries] ([code][[object, property, value], ...][/code]) and announces them. Called by
## the undo manager on both sides of an action; not for direct use.
func _apply(entries: Array, label: String) -> void:
	var touched: Array[Object] = []
	for entry: Array in entries:
		var object: Object = entry[0]
		if object == null or not is_instance_valid(object):
			continue
		var value: Variant = entry[2]
		object.set(entry[1], value.duplicate() if value is Array else value)
		if not touched.has(object):
			touched.append(object)
	if workflow != null and not touched.has(workflow):
		touched.append(workflow)
	for object: Object in touched:
		if object is Resource:
			(object as Resource).emit_changed()
		object.call_deferred(&"notify_property_list_changed")
	var listener: Object = _listener.get_ref() if _listener != null else null
	if listener != null and is_instance_valid(listener) and listener.has_method(&"on_graph_edit_applied"):
		listener.call(&"on_graph_edit_applied", workflow, label, _committing)


func _manager() -> Object:
	if undo_redo_override != null:
		return undo_redo_override
	if not Engine.is_editor_hint():
		return null
	return EditorInterface.get_editor_undo_redo()


static func _change(object: Object, property: String, old_value: Variant, new_value: Variant) -> Dictionary:
	return {"object": object, "property": property, "old_value": old_value, "new_value": new_value}


static func _frozen(value: Variant) -> Variant:
	return value.duplicate() if value is Array else value
