# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckAttributeEquals
extends TryllDialogCheck
## A ClassifyAttributesLLM slot equals a value exactly.
##
## Type id [code]attribute_equals[/code]. Menu path Attribute/Attribute equals.

## ClassifyAttributesLLM node name. Empty = any such node.
@export var node: String = ""

## Attribute name.
@export var name: String = ""

## Expected slot value.
@export var value: String = ""


func get_type_id() -> String:
	return TYPE_ATTRIBUTE_EQUALS
