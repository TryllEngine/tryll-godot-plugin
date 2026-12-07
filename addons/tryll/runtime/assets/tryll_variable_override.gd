# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_workflow.svg")
class_name TryllVariableOverride
extends Resource
## A per-agent value override for one of the workflow's declared variables.
##
## The workflow owns the declaration (name and type); an agent node may only override the initial
## value. [member var_name] and [member value]'s type must match a variable declared on the
## workflow; a stale override (no such name, or a different type) is skipped with a warning when the
## agent is created. Only overrides with [member enabled] set are applied.

## Name of the workflow variable this override replaces.
@export var var_name: String = ""
## Apply this override. Off = the workflow's initial value is used.
@export var enabled: bool = false
## The overriding value; its type must match the declaration.
@export var value: TryllVariableDecl = TryllVariableDecl.new()


## Copy of this override (the value is copied too).
func clone() -> TryllVariableOverride:
	var copy := TryllVariableOverride.new()
	copy.resource_name = resource_name
	copy.var_name = var_name
	copy.enabled = enabled
	copy.value = value.clone() if value != null else null
	return copy
