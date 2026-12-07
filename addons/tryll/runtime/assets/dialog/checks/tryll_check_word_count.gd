# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckWordCount
extends TryllDialogCheck
## The whitespace-delimited word count of the answer lies within [min, max].
##
## Type id [code]word_count[/code]. Menu path Length/Word count. A bound of 0 is not checked.

@warning_ignore("shadowed_global_identifier")
## Least number of words. 0 = no lower bound.
@export_range(0, 100000, 1, "or_greater") var min: int = 0

@warning_ignore("shadowed_global_identifier")
## Largest number of words. 0 = no upper bound.
@export_range(0, 100000, 1, "or_greater") var max: int = 0


func get_type_id() -> String:
	return TYPE_WORD_COUNT
