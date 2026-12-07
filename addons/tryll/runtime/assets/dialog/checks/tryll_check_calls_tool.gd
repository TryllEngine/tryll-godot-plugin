# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckCallsTool
extends TryllDialogCheck
## The turn called a tool at least once.
##
## Type id [code]calls_tool[/code]. Menu path Tools/Calls tool.

## Name of the tool the turn must call.
@export var tool_name: String = ""


func get_type_id() -> String:
	return TYPE_CALLS_TOOL
