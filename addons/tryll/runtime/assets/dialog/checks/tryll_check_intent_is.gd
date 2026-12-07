# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckIntentIs
extends TryllDialogCheck
## An addressed classifier accepted an intent.
##
## Type id [code]intent_is[/code]. Menu path Intent/Intent is.

## Classifier node name. Empty = any classifier that ran this turn.
@export var node: String = ""

## Intent label the classifier must accept.
@export var intent: String = ""


func get_type_id() -> String:
	return TYPE_INTENT_IS
