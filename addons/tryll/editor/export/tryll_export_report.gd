# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The messages one export step produced, in order, for the export plugin to pass on.
##
## The checks, the bake and the staging never print by themselves: they add their lines here, and the
## export plugin ([code]tryll_export_plugin.gd[/code]) prints them and adds them to the export dialog's
## message list. Tests read them back with [method texts]. A step that fails returns its error text
## instead of adding it here. Each text already starts with [code][Tryll] [/code] where the original
## Unity message does.

## Kind of an entry.
enum Level {
	## A caption of a long blocking step (printed only; Unity shows it in a progress bar).
	PROGRESS = 0,
	## Information.
	INFO = 1,
	## A warning.
	WARNING = 2,
	## An error that does not stop the export (Unity logs it with Debug.LogError and continues).
	ERROR = 3,
}

## Entries in the order they were added: [code]{level: Level, text: String}[/code].
var entries: Array[Dictionary] = []


## Adds the caption of a long blocking step.
func progress(text: String) -> void:
	entries.append({"level": Level.PROGRESS, "text": text})


## Adds an information line.
func info(text: String) -> void:
	entries.append({"level": Level.INFO, "text": text})


## Adds a warning.
func warning(text: String) -> void:
	entries.append({"level": Level.WARNING, "text": text})


## Adds an error that does not stop the export.
func error_log(text: String) -> void:
	entries.append({"level": Level.ERROR, "text": text})


## The texts of the entries at [param level] ([enum Level]), or of every entry when it is -1.
func texts(level: int = -1) -> PackedStringArray:
	var result := PackedStringArray()
	for entry: Dictionary in entries:
		if level < 0 or int(entry["level"]) == level:
			result.append(str(entry["text"]))
	return result


## Removes every entry.
func clear() -> void:
	entries.clear()
