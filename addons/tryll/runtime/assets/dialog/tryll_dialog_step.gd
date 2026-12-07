# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllDialogStep
extends Resource
## One step (player line, optional reply, checks) of a [TryllDialogScript].
##
## A step whose index is below [member TryllDialogScript.seed_turn_count] is [b]seeded[/b]: both
## [member user] and [member assistant] are injected as history with no graph run. Every later step
## is [b]generated[/b]: only [member user] is sent through the workflow and the answer is checked
## against [member checks].

## The player line. Always required.
@export_multiline var user: String = ""
## The reply. Required when this step is seeded; ignored for generated steps (the workflow produces the reply).
@export_multiline var assistant: String = ""
## Deterministic checks on this step's answer (no model involved). Any number, of any type.
@export var checks: Array[TryllDialogCheck] = []
## Canned results for a workflow that pauses on this step waiting for await_result tool calls, keyed by tool name.
@export var tool_results: Array[TryllCannedToolResult] = []


## Deep copy: checks and tool results are copied too; null entries are kept as null.
func clone_deep() -> TryllDialogStep:
	var copy := TryllDialogStep.new()
	copy.resource_name = resource_name
	copy.user = user
	copy.assistant = assistant
	for check: TryllDialogCheck in checks:
		copy.checks.append(check.clone() if check != null else null)
	for item: TryllCannedToolResult in tool_results:
		copy.tool_results.append(item.clone() if item != null else null)
	return copy


## The canned result for [param tool_name], or [code]null[/code] when the step has none.
func find_tool_result(tool_name: String) -> TryllCannedToolResult:
	for item: TryllCannedToolResult in tool_results:
		if item != null and item.tool_name == tool_name:
			return item
	return null
