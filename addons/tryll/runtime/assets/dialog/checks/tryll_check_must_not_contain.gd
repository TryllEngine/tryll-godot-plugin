# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckMustNotContain
extends TryllDialogCheck
## The answer does not contain a text (case-insensitive by default).
##
## Type id [code]must_not_contain[/code]. Menu path Text/Must not contain.

## Text the answer must not contain. An empty text always passes.
@export var text: String = ""

## Compare with letter case. Off = case-insensitive.
@export var case_sensitive: bool = false


func get_type_id() -> String:
	return TYPE_MUST_NOT_CONTAIN
