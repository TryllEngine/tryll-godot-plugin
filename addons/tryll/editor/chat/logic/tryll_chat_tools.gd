# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Tool handlers of the Tryll Chat dock's agent (Unity [code]TryllChatWindow[/code], whose agent is created by the
## scene component and so carries the handlers registered on it).
##
## Chat's agent is editor-owned, so it gets the handlers of the picked [code]TryllAgent[/code] node the way the Dialog
## Lab does: [method TryllAgent.lab_tool_handler_of] (the node's [code]tryll_lab_get_tool_handler[/code] hook first,
## then a handler registered with [method TryllAgent.register_tool]). [method tool_names_of] lists the tools of the
## graph's ToolCall nodes and the node's registered tools; [method handled_tool_names] keeps those that have a handler
## when the agent is created, and [method make_handler] wraps one so it is looked up again at call time. A tool with no
## handler is not registered: like Unity, its pause stays manual and the turn ends as PauseTimedOut with
## [code]PAUSE_TIMED_OUT_ERROR_TEXT[/code]. The handler's value goes to the agent handle unchanged (a [String]
## resumes the batch, anything else is a handler failure). [method reset_tool_state] calls the node's optional
## [code]reset_tool_state()[/code] when Chat creates its agent, as the Lab does before each conversation.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")

## Params class of ToolCall nodes.
const TOOL_CALL_PARAMS_CLASS := "TryllToolCallParams"
## Handler failure text when the agent node or its handler went away after Chat registered the tool.
const HANDLER_GONE := "Tool '%s': the agent node no longer offers a handler. Press Stop, then Start."


## Unique tool names of [param graph]'s ToolCall nodes, then those registered on [param agent_node] (in order).
static func tool_names_of(graph: TryllGraphDescription, agent_node: Object) -> PackedStringArray:
	var names := PackedStringArray()
	if graph != null:
		for node: TryllNodeDescription in graph.nodes:
			if node == null or node.params == null or node.params.get_class() != TOOL_CALL_PARAMS_CLASS:
				continue
			for tool: Variant in Json.jarr(node.params.get(&"tools")):
				if not (tool is Object) or tool == null:
					continue
				var tool_name := str((tool as Object).get(&"name"))
				if not tool_name.is_empty() and not names.has(tool_name):
					names.append(tool_name)
	if agent_node != null and is_instance_valid(agent_node) and agent_node.has_method(&"get_tool_names"):
		for tool_name: String in agent_node.call(&"get_tool_names"):
			if not tool_name.is_empty() and not names.has(tool_name):
				names.append(tool_name)
	return names


## The names of [method tool_names_of] for which [param agent_node] offers a handler now.
static func handled_tool_names(graph: TryllGraphDescription, agent_node: Object) -> PackedStringArray:
	var handled := PackedStringArray()
	for tool_name: String in tool_names_of(graph, agent_node):
		if TryllAgent.lab_tool_handler_of(agent_node, tool_name).is_valid():
			handled.append(tool_name)
	return handled


## A [code]func(call: TryllToolCall) -> Variant[/code] for the agent handle that looks up [param agent_node]'s
## handler of [param tool_name] when the call arrives and returns its value (awaited). Holds the node weakly; a node
## or handler that is gone gives a not-ok [TryllError] ([constant HANDLER_GONE]).
static func make_handler(agent_node: Object, tool_name: String) -> Callable:
	var node_ref := weakref(agent_node)
	return func(tc: TryllToolCall) -> Variant:
		var value: Variant = await answer(node_ref.get_ref(), tool_name, tc)
		return value


## Runs [param agent_node]'s handler of [param tool_name] on [param tc] and returns its value, or a not-ok
## [TryllError] when there is none. Awaitable.
static func answer(agent_node: Object, tool_name: String, tc: TryllToolCall) -> Variant:
	var handler := TryllAgent.lab_tool_handler_of(agent_node, tool_name)
	if not handler.is_valid():
		return TryllError.make(TryllErrorCode.INVALID_TOOL_RESULTS, HANDLER_GONE % tool_name)
	var value: Variant = await handler.call(tc)
	return value


## Calls [param agent_node]'s optional [code]reset_tool_state()[/code]. Returns false when it has none.
static func reset_tool_state(agent_node: Object) -> bool:
	return TryllAgent.reset_lab_tool_state(agent_node)
