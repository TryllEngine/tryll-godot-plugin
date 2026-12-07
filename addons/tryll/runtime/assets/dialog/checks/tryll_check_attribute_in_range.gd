# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckAttributeInRange
extends TryllDialogCheck
## A ClassifyAttributesLLM score lies in [min, max], inclusive.
##
## Type id [code]attribute_in_range[/code]. Menu path Attribute/Attribute in range.

## ClassifyAttributesLLM node name. Empty = any such node.
@export var node: String = ""

## Attribute name.
@export var name: String = ""

@warning_ignore("shadowed_global_identifier")
## Lowest accepted score (inclusive).
@export var min: float = 0.0

@warning_ignore("shadowed_global_identifier")
## Highest accepted score (inclusive).
@export var max: float = 1.0


func get_type_id() -> String:
	return TYPE_ATTRIBUTE_IN_RANGE
