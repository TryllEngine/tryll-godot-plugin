# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_workflow.svg")
class_name TryllWorkflow
extends Resource
## A Tryll workflow asset: the graph, its text table and its declared variables.
##
## Usage: create it with the New Resource dialog (TryllWorkflow), edit [member graph] in the
## Inspector or the Workflow Graph dock, then assign it to a [code]TryllAgent[/code] node.
## [br][br]
## Code-first alternative: build a [TryllGraphDescription] with [TryllGraphBuilder] and pass it to the
## client's agent creation directly.
## [br][br]
## [member text_table] is copied into [member TryllGraphDescription.text_table] whenever either
## property changes, so clones of the graph keep it.
## @tutorial(Tryll docs): https://docs.tryllengine.com/v0.11/reference/client-api/godot/tryll-workflow.html

## Workflow graph stored by this asset.
@export var graph: TryllGraphDescription = TryllGraphDescription.new():
	set(value):
		graph = value
		_sync_text_table()
## Table name passed to the text provider with every Text ID in this workflow.
@export var text_table: String = "":
	set(value):
		text_table = value
		_sync_text_table()
## Declared per-agent variables (name, type, initial value), sent once when the agent is created. An agent node may override initial values, not names or types.
@export var variables: Array[TryllVariableDecl] = []


## The declaration called [param var_name], or [code]null[/code].
func find_variable(var_name: String) -> TryllVariableDecl:
	for decl: TryllVariableDecl in variables:
		if decl != null and decl.var_name == var_name:
			return decl
	return null


## The [code]variables[/code] list of agent creation: [method TryllVariableDecl.to_native] of every
## declaration, in order (null entries skipped).
func variables_to_native() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for decl: TryllVariableDecl in variables:
		if decl != null:
			result.append(decl.to_native())
	return result


func _sync_text_table() -> void:
	if graph != null and graph.text_table != text_table:
		graph.text_table = text_table
