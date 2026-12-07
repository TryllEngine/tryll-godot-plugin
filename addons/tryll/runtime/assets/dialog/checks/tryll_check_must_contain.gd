# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckMustContain
extends TryllDialogCheck
## The answer contains a text (case-insensitive by default).
##
## Type id [code]must_contain[/code]. Menu path Text/Must contain.

## Text the answer must contain. An empty text always passes.
@export var text: String = ""

## Compare with letter case. Off = case-insensitive.
@export var case_sensitive: bool = false


func get_type_id() -> String:
	return TYPE_MUST_CONTAIN
