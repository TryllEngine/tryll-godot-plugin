# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllLog
extends RefCounted
## Logging helpers that prefix every Tryll message.
##
## [method info] prints [code][Tryll] <message>[/code]; [method warning] and [method error] send the same text
## through [method @GlobalScope.push_warning] and [method @GlobalScope.push_error], so the lines show in the
## Godot debugger and output with their level. [method verbose] prints [code][Tryll][V] <message>[/code] and
## stays silent unless [member verbose_enabled] is true.
## [br][br]
## [member capture] is a seam for tests and tools: while it holds a valid [Callable], every message
## goes to it instead of the engine log.

## Log levels passed to [member capture].
enum Level {
	VERBOSE = 0,
	INFO = 1,
	WARNING = 2,
	ERROR = 3,
}

## Prefix of every message.
const PREFIX := "[Tryll] "
## Prefix of verbose messages.
const VERBOSE_PREFIX := "[Tryll][V] "

## Turns [method verbose] on. Off by default.
static var verbose_enabled: bool = false

## When valid, receives [code]func(level: int, line: String)[/code] for every message (the line includes the
## prefix) instead of the engine log. Empty by default.
static var capture: Callable = Callable()


## Logs [param message] as information.
static func info(message: String) -> void:
	_emit(Level.INFO, PREFIX + message)


## Logs [param message] as a warning.
static func warning(message: String) -> void:
	_emit(Level.WARNING, PREFIX + message)


## Logs [param message] as an error.
static func error(message: String) -> void:
	_emit(Level.ERROR, PREFIX + message)


## Logs [param message] only when [member verbose_enabled] is true.
static func verbose(message: String) -> void:
	if not verbose_enabled:
		return
	_emit(Level.VERBOSE, VERBOSE_PREFIX + message)


static func _emit(level: int, line: String) -> void:
	if capture.is_valid():
		capture.call(level, line)
		return
	match level:
		Level.WARNING:
			push_warning(line)
		Level.ERROR:
			push_error(line)
		_:
			print(line)
