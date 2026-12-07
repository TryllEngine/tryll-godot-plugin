# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_text_provider.svg")
class_name TryllLocaleFile
extends Resource
## One language of a [TryllJsonTextProvider]: a BCP-47 tag and the JSON file that holds its texts.
##
## The file is a flat JSON object of strings, [code]{ "greeting": "Hello!" }[/code]. Changing either
## property emits [signal Resource.changed], so the owning provider drops its parsed copy.

## BCP-47 tag, for example en or de-DE.
@export var locale: String = "en":
	set(value):
		if locale == value:
			return
		locale = value
		emit_changed()
## The flat JSON file (id to text) for this language, as a res:// path.
@export_custom(PROPERTY_HINT_FILE_PATH, "*.json") var file: String = "":
	set(value):
		if file == value:
			return
		file = value
		emit_changed()


## [member file] as a plain path: a [code]uid://[/code] value is turned into its [code]res://[/code] path
## (an unknown uid gives [code]""[/code]); any other value is returned unchanged.
func resolved_path() -> String:
	var path := file.strip_edges()
	if not path.begins_with("uid://"):
		return path
	var id := ResourceUID.text_to_id(path)
	if id == ResourceUID.INVALID_ID or not ResourceUID.has_id(id):
		return ""
	return ResourceUID.get_id_path(id)


## The file name without folder and extension ([code]prompts.en[/code] for
## [code]res://text/prompts.en.json[/code]), as used in messages; [code]""[/code] when no file is set.
func display_name() -> String:
	var path := resolved_path()
	if path.is_empty():
		path = file.strip_edges()
	return path.get_file().get_basename()
