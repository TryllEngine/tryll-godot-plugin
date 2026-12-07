# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_workflow.svg")
class_name TryllGraphDescription
extends Resource
## A complete workflow graph: nodes, start node and fallback language model.
##
## Wiring lives on each node's typed params, in the fields that name an exit
## ([code]<exit>_exit[/code]); an empty value ends the turn. There is no separate routes list.
## [br][br]
## [b]Clone before customising per agent.[/b] A [TryllWorkflow] holds a single graph instance; handing
## it to two agents and then changing per-agent fields would make them share the same params objects,
## so the last write would win for both. [method clone_deep] first, then customise the copy. Look a
## node up by the name a designer sees with [method find_params].
## [br][br]
## [method to_native] gives the graph dictionary that agent creation takes (design 4.6).

## Graph-unique node list. Order is the authoring order; the start node need not be first.
@export var nodes: Array[TryllNodeDescription] = []
## Name of the node each turn starts at.
@export_custom(PROPERTY_HINT_NONE, "tryll:node_name") var start_node: String = ""
## Fallback model name for nodes that do not specify their own model_name. Empty means every node that generates text must supply its own.
@export_custom(PROPERTY_HINT_NONE, "tryll:model=language") var default_model_name: String = ""
## Text table passed to the text provider for every localized field of this graph. Hidden: the owning TryllWorkflow sets it, and clones keep it.
@export_storage var text_table: String = ""


## Deep copy, including a deep copy of every node's params. Null node entries are skipped; nodes
## whose params are null are copied with null params (an asset can be mid-edit in the Inspector).
func clone_deep() -> TryllGraphDescription:
	var copy := TryllGraphDescription.new()
	copy.resource_name = resource_name
	copy.start_node = start_node
	copy.default_model_name = default_model_name
	copy.text_table = text_table
	for node: TryllNodeDescription in nodes:
		if node != null:
			copy.nodes.append(node.clone_deep())
	return copy


## The node called [param node_name], or [code]null[/code].
func find_node(node_name: String) -> TryllNodeDescription:
	if node_name.is_empty():
		return null
	for node: TryllNodeDescription in nodes:
		if node != null and node.node_name == node_name:
			return node
	return null


## The params of the node called [param node_name], or [code]null[/code] when there is no such node.
## When [param params_class] is given ([code]&"TryllGenerateParams"[/code]), params of another class
## also return [code]null[/code], so a renamed node or a changed type fails visibly.
func find_params(node_name: String, params_class: StringName = &"") -> TryllNodeParams:
	var node := find_node(node_name)
	if node == null or node.params == null:
		return null
	if params_class != &"" and not node.params.is_class(params_class):
		return null
	return node.params


## True when a node called [param node_name] exists, whatever its params type.
func has_node(node_name: String) -> bool:
	return find_node(node_name) != null


## Names of the nodes, in order (null entries skipped).
func node_names() -> PackedStringArray:
	var result := PackedStringArray()
	for node: TryllNodeDescription in nodes:
		if node != null:
			result.append(node.node_name)
	return result


## The graph shape of design 4.6 that [code]TryllNativeAgents.create_agent[/code] takes:
## [code]{start_node: String, default_model_name: String, nodes: [{name: String, params: TryllNodeParams}]}[/code].
## Null node entries are skipped; null params are passed on (the native side reports them). The
## params are the graph's own objects, not copies: localize a [method clone_deep] copy before
## calling this.
func to_native() -> Dictionary:
	var native_nodes: Array[Dictionary] = []
	for node: TryllNodeDescription in nodes:
		if node != null:
			native_nodes.append({"name": node.node_name, "params": node.params})
	return {
		"start_node": start_node,
		"default_model_name": default_model_name,
		"nodes": native_nodes,
	}
