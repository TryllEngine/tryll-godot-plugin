# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Which workflow nodes the Workflow Graph canvas shows, and where the auto-layout puts them
## (spec 06 4.3 step 3 and 4.4).
##
## [method visible_nodes] is the canvas node list: graph order, with null nodes, nodes with an empty
## name and every node whose name an earlier node already uses left out (first wins), exactly as
## Unity's [code]Populate[/code] skips them.
## [br][br]
## [method positions] is Unity's [code]AutoLayout[/code]: a breadth-first walk from the start node
## (depth 1) along each node's exit fields in declaration order, where the first visit fixes a node's
## depth; nodes the walk never reaches go to one extra column after the deepest one. Within a column,
## nodes keep their discovery order (the walk first, then the unreached ones in graph order) and stack
## downwards. A node sits at [code](depth * X_GAP, row * Y_GAP)[/code]; the synthetic Entry node is at
## the origin. Values are unscaled graph units; positions are never saved.
## [br][br]
## Pure logic: no editor classes, so it loads headless.

const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")

## Horizontal distance between two depth columns (Unity XGap).
const X_GAP := 260.0
## Vertical distance between two nodes of one column (Unity YGap).
const Y_GAP := 140.0
## Position of the synthetic Entry node.
const ENTRY_POSITION := Vector2.ZERO


## The nodes of [param graph] that get a canvas view, in graph order: null nodes, empty names and
## repeated names (after the first) are skipped.
static func visible_nodes(graph: TryllGraphDescription) -> Array[TryllNodeDescription]:
	var result: Array[TryllNodeDescription] = []
	if graph == null:
		return result
	var seen := {}
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.node_name.is_empty() or seen.has(node.node_name):
			continue
		seen[node.node_name] = true
		result.append(node)
	return result


## Depth of every visible node, keyed by node name, in discovery order: the breadth-first walk from
## the start node first (the start node has depth 1), then the unreached nodes in graph order with
## depth [code]max_depth + 1[/code] (1 when nothing was reached).
static func depths(graph: TryllGraphDescription) -> Dictionary:
	var result := {}
	var views := {}
	for node: TryllNodeDescription in visible_nodes(graph):
		views[node.node_name] = node
	if views.is_empty():
		return result
	var queue: Array[String] = []
	if not graph.start_node.is_empty() and views.has(graph.start_node):
		result[graph.start_node] = 1
		queue.append(graph.start_node)
	var head := 0
	while head < queue.size():
		var current_name := queue[head]
		head += 1
		var node: TryllNodeDescription = views[current_name]
		if node.params == null:
			continue
		for exit_field: Dictionary in Registry.get_exit_fields(node.params):
			var target := Registry.read_exit(node.params, exit_field["field"])
			if target.is_empty() or not views.has(target) or result.has(target):
				continue
			result[target] = int(result[current_name]) + 1
			queue.append(target)
	var max_depth := 0
	for value: Variant in result.values():
		max_depth = maxi(max_depth, int(value))
	for view_name: String in views:
		if not result.has(view_name):
			result[view_name] = max_depth + 1
	return result


## Canvas position (unscaled graph units) of every visible node, keyed by node name: column = depth,
## row = order of discovery within that column.
static func positions(graph: TryllGraphDescription) -> Dictionary:
	var by_depth := depths(graph)
	var result := {}
	if by_depth.is_empty():
		return result
	var max_depth := 0
	for value: Variant in by_depth.values():
		max_depth = maxi(max_depth, int(value))
	# A stable order by depth: each column lists its nodes in discovery order.
	for column in range(1, max_depth + 1):
		var row := 0
		for node_name: String in by_depth:
			if int(by_depth[node_name]) != column:
				continue
			result[node_name] = Vector2(column * X_GAP, row * Y_GAP)
			row += 1
	return result
