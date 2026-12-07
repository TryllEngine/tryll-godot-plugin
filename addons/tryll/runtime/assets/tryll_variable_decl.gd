# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_workflow.svg")
class_name TryllVariableDecl
extends Resource
## One declared per-agent variable: name, type and initial value.
##
## Authored in [member TryllWorkflow.variables]. The complete list is sent once when the agent is
## created and locks each variable's type for the agent's lifetime. Only one of the value fields is
## meaningful, selected by [member type]; the Inspector shows only that one.
## [br][br]
## Templates read a variable as [code]{{var.<name>}}[/code]; Retrieve and ClassifyIntent filters as
## [code]{"var": "<name>"}[/code].

## Int: a 64-bit integer (the wire VarInt).
const TYPE_INT := 0
## Float: a double (the wire VarFloat).
const TYPE_FLOAT := 1
## String (the wire VarString).
const TYPE_STRING := 2
## Bool (the wire VarBool).
const TYPE_BOOL := 3
## StringSet: a set of strings (the wire VarStringSet).
const TYPE_STRING_SET := 4

## Display name of each type, indexed by the type value (Unity enum names).
const TYPE_NAMES: Array[String] = ["Int", "Float", "String", "Bool", "StringSet"]

## Variable name, unique within the workflow.
@export var var_name: String = ""
## Wire type of the variable; selects which value field is used.
@export_enum("Int:0", "Float:1", "String:2", "Bool:3", "StringSet:4") var type: int = TYPE_INT
## Initial value when the type is Int.
@export var int_value: int = 0
## Initial value when the type is Float.
@export var float_value: float = 0.0
## Initial value when the type is String.
@export var string_value: String = ""
## Initial value when the type is Bool.
@export var bool_value: bool = false
## Initial value when the type is StringSet.
@export var string_set_value: PackedStringArray = PackedStringArray()
## Whether the server may substitute this variable into generated output text.
@export var allow_output_substitution: bool = false


## The value selected by [member type]: [int], [float], [String], [bool] or a copy of
## [member string_set_value]. [code]null[/code] for an unknown type.
func get_value() -> Variant:
	match type:
		TYPE_INT:
			return int_value
		TYPE_FLOAT:
			return float_value
		TYPE_STRING:
			return string_value
		TYPE_BOOL:
			return bool_value
		TYPE_STRING_SET:
			return PackedStringArray(string_set_value)
	return null


## The CreateAgent form of this declaration:
## [code]{name: String, type: int, value: Variant, allow_output_substitution: bool}[/code]
## (the [code]variables[/code] entries of [code]TryllNativeAgents.create_agent[/code] options).
func to_native() -> Dictionary:
	return {
		"name": var_name,
		"type": type,
		"value": get_value(),
		"allow_output_substitution": allow_output_substitution,
	}


## Copy of this declaration (the string set is copied too).
func clone() -> TryllVariableDecl:
	var copy := TryllVariableDecl.new()
	copy.resource_name = resource_name
	copy.var_name = var_name
	copy.type = type
	copy.int_value = int_value
	copy.float_value = float_value
	copy.string_value = string_value
	copy.bool_value = bool_value
	copy.string_set_value = PackedStringArray(string_set_value)
	copy.allow_output_substitution = allow_output_substitution
	return copy


## Unity display name of [param variable_type] ([code]Int[/code], [code]StringSet[/code], ...), or
## the number as text when it is unknown.
static func type_display_name(variable_type: int) -> String:
	if variable_type >= 0 and variable_type < TYPE_NAMES.size():
		return TYPE_NAMES[variable_type]
	return str(variable_type)
