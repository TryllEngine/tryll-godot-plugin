# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Button
## The Dialog Lab's agent picker: a [code]TryllAgent[/code] node of the edited scene (spec 06 3.9 and 3.11; Unity's
## agent [code]ObjectField[/code]).
##
## Clicking it opens the editor's node selector ([method EditorInterface.popup_node_selector]) limited to
## [code]TryllAgent[/code] nodes of the edited scene. A node dragged from the Scene dock can be dropped on it too.
## Either way [signal node_picked] carries the node; the Lab only reads that node's exported configuration
## ([method TryllAgentConfig.from_node]) and never calls its methods. The picker shows a caption only: the node's path
## in the edited scene, a remembered id whose scene is not open, or [constant EMPTY_TEXT].
## [br][br]
## Scene-dock drag data is [code]{type: "nodes", nodes: [NodePath, ...]}[/code]; absolute paths resolve from the scene
## tree root, relative ones from the edited scene root (the node selector's callback gives those).

## Emitted with the node the user picked or dropped.
signal node_picked(node: Node)

## Caption while nothing is picked.
const EMPTY_TEXT := "None (TryllAgent)"
## Suffix of a remembered agent id whose scene is not the edited one.
const UNRESOLVED_SUFFIX := " (scene not open)"
## Class names the node selector offers.
const VALID_TYPES: Array[StringName] = [&"TryllAgent"]
## Tooltip of the picker.
const TOOLTIP := "A TryllAgent node of the edited scene. Click to pick one, or drag one here from the Scene dock."

var _current: Node = null


func _init() -> void:
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	clip_text = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tooltip_text = TOOLTIP
	text = EMPTY_TEXT
	pressed.connect(_on_pressed)


## Shows [param node], or [param unresolved_id] (a remembered [code]<scene>::<path>[/code] id) when the node is not
## available, or [constant EMPTY_TEXT].
func show_node(node: Node, unresolved_id: String = "") -> void:
	_current = node if node != null and is_instance_valid(node) else null
	if _current != null:
		text = describe(_current)
	elif not unresolved_id.is_empty():
		text = unresolved_id + UNRESOLVED_SUFFIX
	else:
		text = EMPTY_TEXT


## The node shown, or null.
func get_node_shown() -> Node:
	return _current if _current != null and is_instance_valid(_current) else null


## True for a node the picker accepts: a [code]TryllAgent[/code] (by script class, so subclasses count too).
static func is_agent_node(node: Variant) -> bool:
	return node is TryllAgent


## The caption of [param node]: its path relative to the edited scene root when it is inside that scene, else its
## name.
static func describe(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	var root := edited_scene_root()
	if root != null and root.is_ancestor_of(node):
		return str(root.get_path_to(node))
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


## The first [code]TryllAgent[/code] of Scene-dock drag [param data], or null.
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
		if node != null and is_instance_valid(node) and is_agent_node(node):
			return node
	return null


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	return not disabled and node_from_drag(data) != null


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var node := node_from_drag(data)
	if node != null:
		node_picked.emit(node)


## Test seam: drops [param data] as the Scene dock would. Returns true when the picker took it.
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
	Engine.get_singleton(&"EditorInterface").call(&"popup_node_selector", _on_selector_closed, VALID_TYPES, _current)


func _on_selector_closed(path: NodePath) -> void:
	var node := resolve_path(path)
	if node != null and is_agent_node(node):
		node_picked.emit(node)
