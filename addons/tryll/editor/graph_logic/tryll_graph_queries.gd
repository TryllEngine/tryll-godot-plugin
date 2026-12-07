# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Read-only queries over a [TryllGraphDescription]: node names, owner lookup, unique names and edges.
##
## Godot sub-resources have no parent pointer, so the inspector widgets find the node that owns a
## params object (or a sub-table of it, such as a ClassifyAttributesLLM attribute) by identity with
## [method owner_node]. [method node_names] lists the non-empty names in authoring order (Unity
## [code]TryllGraphIntrospection.GetNodeNames[/code]). [method edges] and
## [method edge_descriptions] give the wiring the Workflow Graph draws, with the debug format of
## spec 06 4.3 ([code]Entry.start->Greet[/code], [code]Greet.default->Answer[/code]).

const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")

## Name of the synthetic entry node of the Workflow Graph.
const ENTRY_NAME := "Entry"
## Port name of the entry node's single output.
const ENTRY_PORT := "start"

# Sub-tables nest at most three levels; this only stops a cyclic hand-built object.
const _MAX_DEPTH := 8


## The non-empty node names of [param graph] in authoring order (null nodes skipped; duplicates kept).
static func node_names(graph: TryllGraphDescription) -> PackedStringArray:
	var result := PackedStringArray()
	if graph == null:
		return result
	for node: TryllNodeDescription in graph.nodes:
		if node != null and not node.node_name.is_empty():
			result.append(node.node_name)
	return result


## [method node_names] without [param excluded] (exit pickers leave out the owning node).
static func other_node_names(graph: TryllGraphDescription, excluded: String) -> PackedStringArray:
	var result := PackedStringArray()
	for node_name: String in node_names(graph):
		if node_name != excluded:
			result.append(node_name)
	return result


## The first node called [param node_name], or [code]null[/code] (also for an empty name).
static func find_node(graph: TryllGraphDescription, node_name: String) -> TryllNodeDescription:
	if graph == null or node_name.is_empty():
		return null
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.node_name == node_name:
			return node
	return null


## Index of [param node] in [code]graph.nodes[/code] by identity, or -1.
static func node_index(graph: TryllGraphDescription, node: TryllNodeDescription) -> int:
	if graph == null or node == null:
		return -1
	for i in graph.nodes.size():
		if graph.nodes[i] == node:
			return i
	return -1


## The node whose params are [param object], or whose params hold [param object] as a sub-table or
## table-array element (any depth), found by identity. [code]null[/code] when no node owns it.
static func owner_node(graph: TryllGraphDescription, object: Object) -> TryllNodeDescription:
	if graph == null or object == null:
		return null
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and node.params == object:
			return node
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and _holds(node.params, object, 0):
			return node
	return null


## Name of [method owner_node], or [code]""[/code].
static func owner_node_name(graph: TryllGraphDescription, object: Object) -> String:
	var node := owner_node(graph, object)
	return node.node_name if node != null else ""


## The first node of [param graph] whose params are of [param type] (class, short type name or
## builder name), or [code]null[/code].
static func first_node_of_type(graph: TryllGraphDescription, type: Variant) -> TryllNodeDescription:
	var cls := Registry.class_of(type)
	if graph == null or cls.is_empty():
		return null
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and node.params.is_class(cls):
			return node
	return null


## [param base] when no node uses it, else [code]base2[/code], [code]base3[/code], ... (spec 06 4.3
## add-node rule). An empty base stays empty.
static func unique_node_name(graph: TryllGraphDescription, base: String) -> String:
	if base.is_empty():
		return base
	var taken := {}
	for node_name: String in node_names(graph):
		taken[node_name] = true
	if not taken.has(base):
		return base
	var i := 2
	while taken.has("%s%d" % [base, i]):
		i += 1
	return "%s%d" % [base, i]


## The exits of every node, in node order then exit order:
## [code][{source: String, exit_name: String, field: String, target: String}][/code]. Nodes with null
## params, an empty name or a name already used by an earlier node are skipped (first wins, as on the
## canvas). Empty exits (END) are never listed; exits naming no node are listed only when
## [param include_dangling] is true.
static func edges(graph: TryllGraphDescription, include_dangling: bool = false) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if graph == null:
		return result
	var names := {}
	for node_name: String in node_names(graph):
		names[node_name] = true
	var seen := {}
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.node_name.is_empty() or seen.has(node.node_name):
			continue
		seen[node.node_name] = true
		if node.params == null:
			continue
		for exit_field: Dictionary in Registry.get_exit_fields(node.params):
			var target := Registry.read_exit(node.params, exit_field["field"])
			if target.is_empty():
				continue
			if not include_dangling and not names.has(target):
				continue
			result.append({
				"source": node.node_name,
				"exit_name": exit_field["exit_name"],
				"field": exit_field["field"],
				"target": target,
			})
	return result


## The wiring as debug lines: [code]Entry.start-><start node>[/code] first (only when the start node
## exists), then [code]<source>.<exit>-><target>[/code] for each of [method edges].
static func edge_descriptions(graph: TryllGraphDescription) -> PackedStringArray:
	var result := PackedStringArray()
	if graph == null:
		return result
	if find_node(graph, graph.start_node) != null:
		result.append("%s.%s->%s" % [ENTRY_NAME, ENTRY_PORT, graph.start_node])
	for edge: Dictionary in edges(graph):
		result.append("%s.%s->%s" % [edge["source"], edge["exit_name"], edge["target"]])
	return result


static func _holds(table: Object, object: Object, depth: int) -> bool:
	if table == null or depth > _MAX_DEPTH or not table is TryllParamsTable:
		return false
	var meta := (table as TryllParamsTable).get_field_meta()
	for field: String in meta:
		match str(meta[field].get("kind", "")):
			"table":
				var sub: Variant = table.get(field)
				if sub is Object and (sub == object or _holds(sub, object, depth + 1)):
					return true
			"table_array":
				var items: Variant = table.get(field)
				if items is Array:
					for item: Variant in items:
						if item is Object and (item == object or _holds(item, object, depth + 1)):
							return true
	return false
