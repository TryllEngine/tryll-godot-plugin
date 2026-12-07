# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckIntentUnsure
extends TryllDialogCheck
## An addressed classifier took its unsure exit.
##
## Type id [code]intent_unsure[/code]. Menu path Intent/Intent is unsure. The logprob classifier (ClassifyIntentLLM) has no unsure
## exit, so a near-tie there stays not_found.

## Classifier node name. Empty = any classifier that ran this turn.
@export var node: String = ""


func get_type_id() -> String:
	return TYPE_INTENT_UNSURE
