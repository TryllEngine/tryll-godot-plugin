# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Button
## A scene-node slot of the Tryll Chat config box: the agent picker and the Voice Component slot (spec 05 1.6,
## master design 7.8).
##
## Clicking it opens the editor's node selector ([method EditorInterface.popup_node_selector]) limited to
## [member valid_types] on the edited scene. A node dragged from the Scene dock can be dropped on it as well; the
## first dragged node that [member accept] takes wins. Either way [signal node_picked] carries the node. The slot
## only shows a caption ([method show_node]); the dock owns the reference and what it means.
## [br][br]
## Drag data from the Scene dock is [code]{type: "nodes", nodes: [NodePath, ...]}[/code]; absolute paths resolve
## from the scene tree root, relative ones from the edited scene root (the node selector's callback gives those).

## Emitted with the node the user picked or dropped.
signal node_picked(node: Node)

## Caption while the slot is empty.
var empty_text: String = "None"
## Class names offered by the node selector (global script classes such as [code]TryllAgent[/code]).
var valid_types: Array[StringName] = []
## [code]func(node: Node) -> bool[/code]: true when [param node] may fill the slot. Invalid means any node.
var accept: Callable = Callable()

var _current: Node = null


func _init() -> void:
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	clip_text = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pressed.connect(_on_pressed)
	text = empty_text


## Sets the slot up: [param empty] caption, [param types] for the selector, [param filter] for drops.
func setup(empty: String, types: Array[StringName], filter: Callable) -> void:
	empty_text = empty
	valid_types = types
	accept = filter
	show_node(null)


## Shows [param node] (its path in the edited scene, else its name), or [member empty_text] for null.
func show_node(node: Node) -> void:
	_current = node if node != null and is_instance_valid(node) else null
	text = empty_text if _current == null else describe(_current)


## The caption of [param node]: its path relative to the edited scene root when it is inside that scene, else its
## name.
static func describe(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	var root := edited_scene_root()
	if root != null and (root == node or root.is_ancestor_of(node)):
		return str(root.get_path_to(node)) if root != node else str(node.name)
	return str(node.name)


## The edited scene root, or null (no scene open, or not in the editor).
static func edited_scene_root() -> Node:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	return Engine.get_singleton(&"EditorInterface").call(&"get_edited_scene_root") as Node


## The node [param path] names: absolute from the tree root, relative from the edited scene root.
func resolve_path(path: NodePath) -> Node:
	if path.is_empty():
		return null
	if path.is_absolute():
		return get_tree().root.get_node_or_null(path) if is_inside_tree() else null
	var root := edited_scene_root()
	return root.get_node_or_null(path) if root != null else null


## The first node of Scene-dock drag [param data] that [member accept] takes, or null.
func node_from_drag(data: Variant) -> Node:
	if not data is Dictionary or str((data as Dictionary).get("type", "")) != "nodes":
		return null
	var paths: Variant = (data as Dictionary).get("nodes", [])
	if not paths is Array:
		return null
	for entry: Variant in paths:
		var node: Node = null
		if entry is Node:
			node = entry
		elif entry is NodePath or entry is String:
			node = resolve_path(NodePath(str(entry)))
		if node != null and is_instance_valid(node) and _accepts(node):
			return node
	return null


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	return not disabled and node_from_drag(data) != null


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var node := node_from_drag(data)
	if node != null:
		node_picked.emit(node)


## Test seam: drops [param data] as the Scene dock would. Returns true when the slot took it.
func debug_drop_for_tests(data: Variant) -> bool:
	if not _can_drop_data(Vector2.ZERO, data):
		return false
	_drop_data(Vector2.ZERO, data)
	return true


func _on_pressed() -> void:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return
	if edited_scene_root() == null:
		return
	Engine.get_singleton(&"EditorInterface").call(&"popup_node_selector", _on_selector_closed, valid_types, _current)


func _on_selector_closed(path: NodePath) -> void:
	var node := resolve_path(path)
	if node != null and _accepts(node):
		node_picked.emit(node)


func _accepts(node: Node) -> bool:
	return not accept.is_valid() or bool(accept.call(node))
