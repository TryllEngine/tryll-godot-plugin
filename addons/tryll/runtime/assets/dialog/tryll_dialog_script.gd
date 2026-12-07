# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllDialogScript
extends Resource
## A durable, version-controlled dialog test case for the Dialog Lab.
##
## Holds an ordered list of [member steps]. The leading [member seed_turn_count] steps are injected
## as history (append_interactions, no graph run); the rest are sent through the workflow and their
## answers checked. [member global_checks] apply to every generated turn on top of each step's own
## checks.
## [br][br]
## This is the durable half of the Dialog Lab's two-tier authoring model: variants (parameter
## sweeps) usually live in the Lab itself, and a script is the reusable test case they run against.
## Several scripts run together through a [TryllDialogSuite].

## Short description of what this dialog tests.
@export_multiline var description: String = ""
## Number of leading steps that are seeded (both sides supplied, injected with no graph run) rather than generated. Must be <= the number of steps.
@export_range(0, 1000, 1, "or_greater") var seed_turn_count: int = 0
## Checks applied to every generated turn, on top of each step's own checks. Seeded turns are skipped.
@export var global_checks: Array[TryllDialogCheck] = []
## The steps, in order.
@export var steps: Array[TryllDialogStep] = []


## True when the step at [param index] is seeded (its index is below [member seed_turn_count]).
func is_seeded(index: int) -> bool:
	return index >= 0 and index < seed_turn_count


## Number of generated (not seeded) steps; never negative.
func generated_step_count() -> int:
	return maxi(0, steps.size() - maxi(0, seed_turn_count))


## Deep copy: steps, checks and tool results are copied too; null entries are kept as null.
func clone_deep() -> TryllDialogScript:
	var copy := TryllDialogScript.new()
	copy.resource_name = resource_name
	copy.description = description
	copy.seed_turn_count = seed_turn_count
	for check: TryllDialogCheck in global_checks:
		copy.global_checks.append(check.clone() if check != null else null)
	for step: TryllDialogStep in steps:
		copy.steps.append(step.clone_deep() if step != null else null)
	return copy
