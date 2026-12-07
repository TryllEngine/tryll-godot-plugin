# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCannedToolResult
extends Resource
## A canned tool answer of one Dialog Lab step, keyed by tool name.
##
## Used when the workflow pauses on the step waiting for [code]await_result[/code] tool calls. The
## key is the [b]tool name[/b], not the call id: the server allocates each call id at dispatch time,
## so it cannot be authored ahead of a run. A result here is fixture data only; to assert that the
## tool was called, add a [TryllCheckCallsTool] check.

## Name of the tool this result answers.
@export var tool_name: String = ""
## Text sent back as the tool's result.
@export_multiline var result: String = ""


## Copy of this result.
func clone() -> TryllCannedToolResult:
	return duplicate(true) as TryllCannedToolResult
