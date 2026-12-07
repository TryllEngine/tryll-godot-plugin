# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## One validation finding: a level ([enum Level]) and a message.
##
## Returned by the workflow, agent and voice-profile validators. [method _to_string] gives
## [code][Warning] <message>[/code] or [code][Error] <message>[/code] (Unity
## [code]Issue.ToString()[/code]). Create one with
## [code]Issue.new(Issue.Level.ERROR, "text")[/code].

## Severity of a finding.
enum Level {
	WARNING = 0,
	ERROR = 1,
}

## Display names of [enum Level], indexed by value.
const LEVEL_NAMES: Array[String] = ["Warning", "Error"]

## Severity ([enum Level]).
var level: int = Level.ERROR
## Message text, without any log prefix.
var message: String = ""


func _init(p_level: int = Level.ERROR, p_message: String = "") -> void:
	level = p_level
	message = p_message


## True for an error, false for a warning.
func is_error() -> bool:
	return level == Level.ERROR


## [code]"Warning"[/code] or [code]"Error"[/code].
func level_name() -> String:
	return LEVEL_NAMES[level] if level >= 0 and level < LEVEL_NAMES.size() else str(level)


## The issue as a dictionary [code]{level: int, message: String}[/code].
func to_dictionary() -> Dictionary:
	return {"level": level, "message": message}


func _to_string() -> String:
	return "[%s] %s" % [level_name(), message]


## The messages of [param issues], in order.
static func messages(issues: Array) -> PackedStringArray:
	var result := PackedStringArray()
	for issue: Variant in issues:
		if issue != null:
			result.append(str(issue.message))
	return result


## Number of errors in [param issues].
static func count_errors(issues: Array) -> int:
	var count := 0
	for issue: Variant in issues:
		if issue != null and int(issue.level) == Level.ERROR:
			count += 1
	return count
