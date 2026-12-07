# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_workflow.svg")
class_name TryllNodeDescription
extends Resource
## One workflow node: a graph-unique name and its typed params.
##
## [member params] is one of the 17 generated [code]Tryll<Type>Params[/code] classes (a
## [TryllNodeParams]). Wiring lives on the params: one [code]<exit>_exit[/code] string per declared
## exit, empty = end the turn. There is no separate routes list.

## Graph-unique node name. Renaming it here updates every reference in the graph.
@export_custom(PROPERTY_HINT_NONE, "tryll:node_rename") var node_name: String = ""
## Typed node parameters (one of the generated Tryll<Type>Params classes).
@export var params: TryllNodeParams


## Copy of this node with a deep copy of its params (null params stay null).
func clone_deep() -> TryllNodeDescription:
	var copy := TryllNodeDescription.new()
	copy.resource_name = resource_name
	copy.node_name = node_name
	copy.params = params.clone_deep() as TryllNodeParams if params != null else null
	return copy


## Short node type of [member params] ([code]Generate[/code]), or [code]""[/code] when no params are set.
func get_node_type_name() -> String:
	return params.get_node_type_name() if params != null else ""
