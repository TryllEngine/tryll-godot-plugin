# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllDialogSuite
extends Resource
## An ordered set of [TryllDialogScript]s that the Dialog Lab runs together.
##
## Use it in the Lab instead of a single script: every variant and seed column then runs each
## dialogue in order, and the results group per dialogue. Each dialogue gets a fresh agent, so
## nothing one dialogue sets up leaks into the next.

## Short description of what this suite covers.
@export_multiline var description: String = ""
## The dialogues, run in this order. Each one gets a fresh agent.
@export var dialogues: Array[TryllDialogScript] = []


## The dialogues that are set (null entries skipped), in order.
func valid_dialogues() -> Array[TryllDialogScript]:
	var result: Array[TryllDialogScript] = []
	for dialogue: TryllDialogScript in dialogues:
		if dialogue != null:
			result.append(dialogue)
	return result
