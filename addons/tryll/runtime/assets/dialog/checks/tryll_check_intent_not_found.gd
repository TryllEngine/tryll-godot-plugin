# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckIntentNotFound
extends TryllDialogCheck
## Every addressed classifier took its not_found exit.
##
## Type id [code]intent_not_found[/code]. Menu path Intent/Intent not found.

## Classifier node name. Empty = any classifier that ran this turn.
@export var node: String = ""


func get_type_id() -> String:
	return TYPE_INTENT_NOT_FOUND
