# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_text_provider.svg")
class_name TryllJsonTextProvider
extends TryllTextProvider
## Text provider with one JSON file per language, each a flat object [code]{ "id": "text" }[/code].
##
## For demos and prototypes that have no localization pipeline. The workflow's table name is ignored;
## the file is the table. Create it with the New Resource dialog, add one [TryllLocaleFile] per language to
## [member languages] and set the provider in Project Settings ([code]tryll/language/text_provider[/code]).
## [br][br]
## Lookup order: the current locale, then a language-only match ([code]de-DE[/code] -> [code]de[/code]),
## then the first other file that has the key. The last step uses another language, so it logs a warning
## once per locale and key. A key missing from every file returns [code]""[/code]. A file that is not valid
## JSON logs an error and counts as empty. The file text is sent as authored; there is no formatting step.
## [br][br]
## [method set_locale] switches the language at run time without changing the saved [member locale], and
## emits [signal TryllTextProvider.locale_changed] so live prompts are re-resolved. Each file is parsed
## once; the copy is dropped when the file's modification time changes, when a property of this provider
## or of one of its [TryllLocaleFile] entries changes, or when [method TryllTextEditorHooks.bump_revision]
## runs.

## Language at startup. set_locale changes the language at runtime without changing this asset.
@export var locale: String = "en":
	set(value):
		if locale == value:
			return
		locale = value
		_invalidate()
## One entry per language: a BCP-47 tag and the JSON file with that language's texts.
@export var languages: Array[TryllLocaleFile] = []:
	set(value):
		_disconnect_entries()
		languages = value
		_connect_entries()
		_invalidate()

# Runtime language from set_locale(). Not exported, so it is never saved into the resource.
var _runtime_locale: String = ""
var _has_runtime_locale: bool = false
# resolved path -> {revision: int, mtime: int, map: Dictionary, error: String}
var _parsed: Dictionary = {}
# "locale|id" keys that already logged the other-language warning.
var _warned: Dictionary = {}
var _connected: Array[TryllLocaleFile] = []


## The active locale ([method set_locale] value, else [member locale]), or [code]""[/code] when empty.
func get_current_locale() -> String:
	return _active()


## Switches the language to [param new_locale] for this run and emits
## [signal TryllTextProvider.locale_changed]. The saved [member locale] does not change.
func set_locale(new_locale: String) -> void:
	_runtime_locale = new_locale
	_has_runtime_locale = true
	raise_locale_changed()


## Drops the [method set_locale] value, so [member locale] is active again. Does not emit a signal.
func clear_runtime_locale() -> void:
	_runtime_locale = ""
	_has_runtime_locale = false


## Text for [param id] in the active language with the lookup order of the class description;
## [code]""[/code] when no file has it. [param table] is ignored.
func get_text(table: String, id: String) -> String:
	var active := _active()
	var found := _lookup(active, id)
	var text: String = found["text"]
	if not text.is_empty() and bool(found["other_language"]):
		var key := "%s|%s" % [active, id]
		if not _warned.has(key):
			_warned[key] = true
			TryllLog.warning("Text ID '%s' has no '%s' entry; using another language's text." % [id, active])
	return text


## The locales of [member languages], in order (entries with an empty tag are skipped).
func list_locales() -> PackedStringArray:
	var result := PackedStringArray()
	for entry: TryllLocaleFile in languages:
		if entry != null and not entry.locale.is_empty():
			result.append(entry.locale)
	return result


## Every key of every readable file, without duplicates, sorted (ordinal). [param table] is ignored.
func list_ids(table: String) -> PackedStringArray:
	var seen: Dictionary = {}
	var result := PackedStringArray()
	for entry: TryllLocaleFile in languages:
		var parsed := _parse_entry(entry)
		if parsed.is_empty() or not str(parsed["error"]).is_empty():
			continue
		for key: String in parsed["map"]:
			if not seen.has(key):
				seen[key] = true
				result.append(key)
	result.sort()
	return result


## Text for [param id] in exactly [param preview_locale] (no language-only match, no other language), or
## [code]""[/code] when that locale has no entry. [param table] is ignored.
func get_text_for_preview(table: String, id: String, preview_locale: String) -> String:
	var parsed := _parse_entry(_find(preview_locale, false))
	if parsed.is_empty() or not str(parsed["error"]).is_empty():
		return ""
	return str(parsed["map"].get(id, ""))


## Asks the editor to show the file that holds [param id] (through [method TryllTextEditorHooks.request_open]).
func open_in_editor(table: String, id: String) -> void:
	TryllTextEditorHooks.request_open(self, table, id)


## Why a lookup in [param diagnose_locale] fails, or [code]""[/code] when the file for that language is
## readable. [param table] is ignored.
func diagnose(table: String, diagnose_locale: String) -> String:
	var entry := _find(diagnose_locale, true)
	if entry == null:
		return "no JSON file is set for '%s'" % diagnose_locale
	if entry.file.strip_edges().is_empty():
		return "the '%s' entry has no file" % entry.locale
	var parsed := _parse_entry(entry)
	var error := str(parsed.get("error", ""))
	if error.is_empty():
		return ""
	if bool(parsed.get("missing", false)):
		return "'%s' was not found" % entry.display_name()
	return "'%s' is not valid JSON: %s" % [entry.display_name(), error]


## The [code]res://[/code] path of the first file that holds [param id] (for the editor's "open" action);
## when none has it, the first entry's file; [code]""[/code] when there are no entries.
func file_for(id: String) -> String:
	for entry: TryllLocaleFile in languages:
		var parsed := _parse_entry(entry)
		if parsed.is_empty() or not str(parsed["error"]).is_empty():
			continue
		if parsed["map"].has(id):
			return entry.resolved_path()
	if languages.size() > 0 and languages[0] != null:
		return languages[0].resolved_path()
	return ""


func _active() -> String:
	return _runtime_locale if _has_runtime_locale else locale


# {text: String, other_language: bool}
func _lookup(active: String, id: String) -> Dictionary:
	var none := {"text": "", "other_language": false}
	if id.is_empty():
		return none
	var exact := _parse_entry(_find(active, false))
	if _has_key(exact, id):
		return {"text": str(exact["map"][id]), "other_language": false}
	var language := _language_of(active)
	if not language.is_empty() and language.to_lower() != active.to_lower():
		var by_language := _parse_entry(_find(language, false))
		if _has_key(by_language, id):
			return {"text": str(by_language["map"][id]), "other_language": false}
	for entry: TryllLocaleFile in languages:
		var parsed := _parse_entry(entry)
		if _has_key(parsed, id):
			return {"text": str(parsed["map"][id]), "other_language": true}
	return none


func _has_key(parsed: Dictionary, id: String) -> bool:
	return not parsed.is_empty() and str(parsed["error"]).is_empty() and parsed["map"].has(id)


func _find(wanted: String, prefix: bool) -> TryllLocaleFile:
	if wanted.is_empty():
		return null
	var lowered := wanted.to_lower()
	for entry: TryllLocaleFile in languages:
		if entry == null or entry.locale.is_empty():
			continue
		if entry.locale.to_lower() == lowered:
			return entry
	if not prefix:
		return null
	var language := _language_of(wanted).to_lower()
	for entry: TryllLocaleFile in languages:
		if entry != null and entry.locale.to_lower() == language:
			return entry
	return null


# The parsed file of [param entry], or {} when the entry or its file is not set.
func _parse_entry(entry: TryllLocaleFile) -> Dictionary:
	if entry == null:
		return {}
	if not _connected.has(entry):
		# Entries added in place (languages.append) never ran the setter.
		entry.changed.connect(_on_entry_changed)
		_connected.append(entry)
	if entry.file.strip_edges().is_empty():
		return {}
	var path := entry.resolved_path()
	var revision := TryllTextEditorHooks.get_revision()
	var mtime := 0
	if not path.is_empty() and FileAccess.file_exists(path):
		mtime = FileAccess.get_modified_time(path)
	var cached: Variant = _parsed.get(path)
	if cached is Dictionary and int(cached["revision"]) == revision and int(cached["mtime"]) == mtime:
		return cached

	var parsed := {"revision": revision, "mtime": mtime, "map": {}, "error": "", "missing": false}
	if path.is_empty() or not FileAccess.file_exists(path):
		parsed["error"] = "file not found"
		parsed["missing"] = true
		TryllLog.error("Text file '%s' was not found (%s)." % [entry.display_name(), entry.file])
	else:
		var text := FileAccess.get_file_as_string(path)
		var result := TryllFlatJson.parse_object(text)
		if bool(result.get("ok", false)):
			parsed["map"] = result["map"]
		else:
			var error := str(result.get("error", ""))
			parsed["error"] = error if not error.is_empty() else "parse error"
			TryllLog.error("Text file '%s' is not valid JSON: %s" % [entry.display_name(), parsed["error"]])
	_parsed[path] = parsed
	return parsed


func _invalidate() -> void:
	_parsed.clear()
	if Engine.is_editor_hint():
		TryllTextEditorHooks.bump_revision()


func _on_entry_changed() -> void:
	_invalidate()


func _connect_entries() -> void:
	for entry: TryllLocaleFile in languages:
		if entry != null and not _connected.has(entry):
			entry.changed.connect(_on_entry_changed)
			_connected.append(entry)


func _disconnect_entries() -> void:
	for entry: TryllLocaleFile in _connected:
		if entry != null and entry.changed.is_connected(_on_entry_changed):
			entry.changed.disconnect(_on_entry_changed)
	_connected.clear()


static func _language_of(tag: String) -> String:
	if tag.is_empty():
		return ""
	var dash := tag.find("-")
	return tag if dash < 0 else tag.substr(0, dash)
