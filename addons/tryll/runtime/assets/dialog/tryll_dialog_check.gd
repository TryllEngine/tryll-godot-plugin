# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@abstract
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllDialogCheck
extends Resource
## One deterministic Dialog Lab assertion on a script step.
##
## A check sits on one [TryllDialogStep] (its [member TryllDialogStep.checks]) or, in
## [member TryllDialogScript.global_checks], on every generated turn. It is pure data: the
## Dialog Lab evaluates it. Each concrete subclass ([code]TryllCheck<Type>[/code]) returns a stable
## snake_case type id from [method get_type_id]; the JSONL export and the Python harness use that id,
## never the script or class name.
## [br][br]
## Make a blank check from an id with [method create]. The twelve ids are the [code]TYPE_*[/code]
## constants, listed in menu order in [constant TYPE_IDS]; [constant MENU_PATHS] holds the
## "Add check" menu path of each id.

const TYPE_MUST_CONTAIN := "must_contain"
const TYPE_MUST_NOT_CONTAIN := "must_not_contain"
const TYPE_REGEX_FORBID := "regex_forbid"
const TYPE_REGEX_MATCH := "regex_match"
const TYPE_WORD_COUNT := "word_count"
const TYPE_INTENT_IS := "intent_is"
const TYPE_INTENT_NOT_FOUND := "intent_not_found"
const TYPE_INTENT_UNSURE := "intent_unsure"
const TYPE_ATTRIBUTE_EQUALS := "attribute_equals"
const TYPE_ATTRIBUTE_IN_RANGE := "attribute_in_range"
const TYPE_CALLS_TOOL := "calls_tool"
const TYPE_CALLS_NO_TOOL := "calls_no_tool"

## Every type id, in "Add check" menu order.
const TYPE_IDS: Array[String] = [
	TYPE_MUST_CONTAIN,
	TYPE_MUST_NOT_CONTAIN,
	TYPE_REGEX_FORBID,
	TYPE_REGEX_MATCH,
	TYPE_WORD_COUNT,
	TYPE_INTENT_IS,
	TYPE_INTENT_NOT_FOUND,
	TYPE_INTENT_UNSURE,
	TYPE_ATTRIBUTE_EQUALS,
	TYPE_ATTRIBUTE_IN_RANGE,
	TYPE_CALLS_TOOL,
	TYPE_CALLS_NO_TOOL,
]

## "Add check" menu path of each type id (Unity [code]AddTypeMenu[/code]).
const MENU_PATHS := {
	TYPE_MUST_CONTAIN: "Text/Must contain",
	TYPE_MUST_NOT_CONTAIN: "Text/Must not contain",
	TYPE_REGEX_FORBID: "Regex/Forbid",
	TYPE_REGEX_MATCH: "Regex/Match",
	TYPE_WORD_COUNT: "Length/Word count",
	TYPE_INTENT_IS: "Intent/Intent is",
	TYPE_INTENT_NOT_FOUND: "Intent/Intent not found",
	TYPE_INTENT_UNSURE: "Intent/Intent is unsure",
	TYPE_ATTRIBUTE_EQUALS: "Attribute/Attribute equals",
	TYPE_ATTRIBUTE_IN_RANGE: "Attribute/Attribute in range",
	TYPE_CALLS_TOOL: "Tools/Calls tool",
	TYPE_CALLS_NO_TOOL: "Tools/Calls no tool",
}

## Off = kept in the asset but not evaluated, shown, or counted.
@export var enabled: bool = true
## Optional author label; replaces the generated label in the Dialog Lab.
@export var note: String = ""


## Stable snake_case id written to and read from the JSONL export. Every subclass overrides it.
func get_type_id() -> String:
	return ""


## "Add check" menu path of this check (for example [code]Text/Must contain[/code]).
func get_menu_path() -> String:
	return menu_path_of(get_type_id())


## Copy of this check. Every field is a value or a string, so the copy shares nothing.
func clone() -> TryllDialogCheck:
	return duplicate(true) as TryllDialogCheck


## A blank check for [param type_id], or [code]null[/code] for an unknown id.
static func create(type_id: String) -> TryllDialogCheck:
	match type_id:
		TYPE_MUST_CONTAIN:
			return TryllCheckMustContain.new()
		TYPE_MUST_NOT_CONTAIN:
			return TryllCheckMustNotContain.new()
		TYPE_REGEX_FORBID:
			return TryllCheckRegexForbid.new()
		TYPE_REGEX_MATCH:
			return TryllCheckRegexMatch.new()
		TYPE_WORD_COUNT:
			return TryllCheckWordCount.new()
		TYPE_INTENT_IS:
			return TryllCheckIntentIs.new()
		TYPE_INTENT_NOT_FOUND:
			return TryllCheckIntentNotFound.new()
		TYPE_INTENT_UNSURE:
			return TryllCheckIntentUnsure.new()
		TYPE_ATTRIBUTE_EQUALS:
			return TryllCheckAttributeEquals.new()
		TYPE_ATTRIBUTE_IN_RANGE:
			return TryllCheckAttributeInRange.new()
		TYPE_CALLS_TOOL:
			return TryllCheckCallsTool.new()
		TYPE_CALLS_NO_TOOL:
			return TryllCheckCallsNoTool.new()
	return null


## True when [param type_id] is one of the twelve known ids.
static func is_known_type(type_id: String) -> bool:
	return TYPE_IDS.has(type_id)


## "Add check" menu path of [param type_id], or [code]""[/code] for an unknown id.
static func menu_path_of(type_id: String) -> String:
	return String(MENU_PATHS.get(type_id, ""))
