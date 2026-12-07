# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllToolCall
extends RefCounted
## One tool call surfaced by a ToolCall node.
##
## Delivered by the [code]tool_call[/code] signals of the client, the agent handle and the [code]TryllAgent[/code]
## node. A handler registered with [code]register_tool[/code] gets it and returns the result text. Null
## strings become [code]""[/code].

## Disposition that makes the turn wait for tool results ([method requires_native_results]).
const DISPOSITION_AWAIT_RESULT := "await_result"

## Id that correlates this call with its result.
var call_id: String = ""
## Name of the ToolCall node that raised the call.
var node_name: String = ""
## Name of the tool the model chose.
var tool_name: String = ""
## Arguments as a JSON text.
var arguments_json: String = ""
## Snapshot of the node's disposition ([code]route_only[/code], [code]acknowledge[/code], [code]notify[/code],
## [code]notify_and_acknowledge[/code], [code]pause[/code], [code]pause_and_acknowledge[/code],
## [code]await_result[/code]).
var disposition: String = ""


func _init(p_call_id: String = "", p_node_name: String = "", p_tool_name: String = "", p_arguments_json: String = "", p_disposition: String = "") -> void:
	call_id = p_call_id
	node_name = p_node_name
	tool_name = p_tool_name
	arguments_json = p_arguments_json
	disposition = p_disposition


## True when the turn waits for a result for this call (disposition [code]await_result[/code]); a registered
## tool handler's auto-resume then carries the results.
func requires_native_results() -> bool:
	return disposition == DISPOSITION_AWAIT_RESULT


## The fields as a Dictionary ([code]call_id, node_name, tool_name, arguments_json, disposition[/code]).
func to_dictionary() -> Dictionary:
	return {
		"call_id": call_id,
		"node_name": node_name,
		"tool_name": tool_name,
		"arguments_json": arguments_json,
		"disposition": disposition,
	}


## A call built from [param data] (the keys of [method to_dictionary]; missing keys become [code]""[/code]).
static func from_dictionary(data: Dictionary) -> TryllToolCall:
	return TryllToolCall.new(
		_text(data.get("call_id")), _text(data.get("node_name")), _text(data.get("tool_name")),
		_text(data.get("arguments_json")), _text(data.get("disposition")))


func _to_string() -> String:
	return "TryllToolCall(%s: %s %s)" % [node_name, tool_name, call_id]


static func _text(value: Variant) -> String:
	return "" if value == null else str(value)
