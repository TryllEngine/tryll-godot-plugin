# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## One [EditorUndoRedoManager] action for a set of property changes that were already applied
## (design 7.4: rename widgets snapshot every property they change).
##
## The rename rules of [code]tryll_rename_propagation.gd[/code] mutate the graph directly. The
## widget captures the state first, runs the rule, takes
## [code]changed_properties(state)[/code] ([code][{object, property, old_value, new_value}][/code]) and
## passes it to [method commit]. [method commit] puts the old values back, then commits an action
## whose do side sets every new value and whose undo side restores every old value, so one undo
## reverts the whole rename. Every touched resource emits [signal Resource.changed] on both
## sides, and every touched object plus the [param refresh] objects get a deferred
## [method Object.notify_property_list_changed] so open inspectors show the new values.

## Commits [param changes] as one undo step named [param action_name]. [param history_context]
## picks the undo history (the graph, so all objects share one). Returns false when there is
## nothing to commit or no editor undo manager (the changes then stay applied).
static func commit(action_name: String, changes: Array[Dictionary], history_context: Object,
		refresh: Array = []) -> bool:
	if changes.is_empty():
		return false
	if not Engine.is_editor_hint():
		return false
	var undo_redo := EditorInterface.get_editor_undo_redo()
	if undo_redo == null:
		return false
	for i in range(changes.size() - 1, -1, -1):
		var change: Dictionary = changes[i]
		(change["object"] as Object).set(change["property"], change["old_value"])

	var touched: Array[Object] = []
	for change: Dictionary in changes:
		var object: Object = change["object"]
		if not touched.has(object):
			touched.append(object)

	undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE, history_context)
	for change: Dictionary in changes:
		undo_redo.add_do_property(change["object"], change["property"], change["new_value"])
	for i in range(changes.size() - 1, -1, -1):
		var change: Dictionary = changes[i]
		undo_redo.add_undo_property(change["object"], change["property"], change["old_value"])
	for object: Object in touched:
		if object is Resource:
			undo_redo.add_do_method(object, &"emit_changed")
			undo_redo.add_undo_method(object, &"emit_changed")
	var to_refresh: Array[Object] = touched.duplicate()
	for object: Variant in refresh:
		if object is Object and is_instance_valid(object) and not to_refresh.has(object):
			to_refresh.append(object)
	for object: Object in to_refresh:
		undo_redo.add_do_method(object, &"call_deferred", &"notify_property_list_changed")
		undo_redo.add_undo_method(object, &"call_deferred", &"notify_property_list_changed")
	undo_redo.commit_action(true)
	return true


## The history id [param object]'s undo steps go to (for tests: undo with
## [code]get_history_undo_redo(id).undo()[/code]).
static func history_id_of(object: Object) -> int:
	return EditorInterface.get_editor_undo_redo().get_object_history_id(object)
