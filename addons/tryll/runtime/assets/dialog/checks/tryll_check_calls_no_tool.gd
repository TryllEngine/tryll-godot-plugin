# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckCallsNoTool
extends TryllDialogCheck
## The turn called no tool at all, canned and live calls included.
##
## Type id [code]calls_no_tool[/code]. Menu path Tools/Calls no tool. Stricter than the Dialog Lab's built-in "no unexpected tool
## call" gate, which only fails calls that had no canned result.


func get_type_id() -> String:
	return TYPE_CALLS_NO_TOOL
