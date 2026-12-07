# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Offline reader of the server's model catalogs (Unity [code]TryllModelCatalogFile[/code], spec 04
## section 8).
##
## Answers catalog questions with no server running: model count, models per language, TTS
## capabilities and licence URLs. It complements the live model list (authoritative, needs a
## server) and the project manifest (what the project registered).
## [br][br]
## Layers, in order (an earlier layer wins on a duplicate model [code]name[/code], as on the server):
## [br]1. [code]<server dir>/data/models.json[/code] (base; missing = no catalog at all).
## [br]2. The project's custom catalog (Project Settings), when the file exists.
## [br]3. [code]<server dir>/data/models.d/*.json[/code], sorted by name ignoring case.
## [br]4. [code]<project root>/Tryll/models.d/*.json[/code], sorted the same way.
## [br]A base that cannot be parsed makes the catalog unavailable; any other bad file is skipped
## with a warning. The merged result is cached and recomputed only when the list of layer files or
## a file's modification time, size or (for recently written files) content changes (settings
## panels redraw constantly).
## [br][br]
## Lingotion voices are in no catalog file: their capabilities are the ones the Model Manager saw
## this editor session ([method remember_live_capabilities]), else
## [method lingotion_tts_capabilities].

const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")
const ModelRefs := preload("res://addons/tryll/editor/graph_logic/tryll_workflow_model_refs.gd")

## Base catalog file under the server folder.
const BASE_CATALOG_RELATIVE := "data/models.json"
## Drop-in folder under the server folder.
const SERVER_DROP_IN_RELATIVE := "data/models.d"
## Drop-in folder under the project root.
const PROJECT_DROP_IN_RELATIVE := "Tryll/models.d"
## A layer whose modification time is at most this many seconds old is also hashed: Godot reports
## modification times in whole seconds, so a same-length rewrite within one second changes neither
## the time nor the size.
const RECENT_WRITE_SECONDS := 2

## Lingotion's 33 emotions, the offline fallback of the emotion picker.
const LINGOTION_EMOTION_NAMES: Array[String] = [
	"Ecstasy", "Admiration", "Terror", "Amazement", "Grief", "Loathing", "Rage",
	"Vigilance", "Joy", "Trust", "Fear", "Surprise", "Sadness", "Disgust", "Anger",
	"Anticipation", "Serenity", "Acceptance", "Apprehension", "Distraction",
	"Pensiveness", "Boredom", "Annoyance", "Interest", "Emotionless", "Contempt",
	"Remorse", "Disapproval", "Awe", "Submission", "Love", "Optimism", "Aggressiveness",
]

static var _cached_paths: PackedStringArray = PackedStringArray()
static var _cached_stamps: Array = []
static var _available: bool = false
static var _counts_by_language: Dictionary = {}
static var _tts_caps_by_name: Dictionary = {}
static var _licence_urls: Dictionary = {}
static var _model_count: int = 0
static var _live_lingotion_caps: Dictionary = {}
static var _parse_count: int = 0


## True when a catalog was found and its base file parsed.
static func is_available() -> bool:
	refresh()
	return _available


## Number of models in the merged catalog; 0 when it is unavailable.
static func model_count() -> int:
	refresh()
	return _model_count


## Number of catalog models (not variants) declaring each language code (codes compared ignoring
## case; the first spelling seen is the key). Empty when the catalog is unavailable: show no counts
## then, not zeros.
static func counts_by_language() -> Dictionary:
	refresh()
	return _counts_by_language.duplicate() if _available else {}


## The capabilities dictionary of the TTS model [param model_name] (see the voice-profile validator
## for the keys), or [code]null[/code] when unknown: empty name, no catalog, or no variant declares
## capabilities ([code]num_speakers >= 0[/code] or a preset). Lingotion voices always answer.
static func try_get_tts_capabilities(model_name: String) -> Variant:
	if model_name.is_empty():
		return null
	if ModelRefs.is_lingotion_voice_name(model_name):
		if _live_lingotion_caps.has(model_name):
			return (_live_lingotion_caps[model_name] as Dictionary).duplicate(true)
		return lingotion_tts_capabilities()
	refresh()
	if not _available or not _tts_caps_by_name.has(model_name):
		return null
	return (_tts_caps_by_name[model_name] as Dictionary).duplicate(true)


## What every Lingotion voice accepts: speed, loudness, a per-call language, one speaker and the
## [constant LINGOTION_EMOTION_NAMES] emotions (no guides offline).
static func lingotion_tts_capabilities() -> Dictionary:
	var emotions: Array[Dictionary] = []
	for emotion_name: String in LINGOTION_EMOTION_NAMES:
		emotions.append({"name": emotion_name, "guide": ""})
	return {
		"voice_description": false,
		"delivery_instruction": false,
		"reference_voice": false,
		"speed": true,
		"language_per_call": true,
		"expressiveness": false,
		"loudness": true,
		"num_speakers": 1,
		"voice_presets": [],
		"inline_tags": [],
		"emotions": emotions,
	}


## Keeps the server's capabilities of each Lingotion voice in [param models] (the
## [code]list_models[/code] dictionaries) for this editor session. A voice whose capabilities list no
## emotions (an older server) is ignored.
static func remember_live_capabilities(models: Array) -> void:
	for model: Variant in models:
		if not model is Dictionary:
			continue
		var model_name := str(model.get("name", ""))
		if not ModelRefs.is_lingotion_voice_name(model_name):
			continue
		var caps: Variant = model.get("tts_capabilities")
		if not caps is Dictionary:
			continue
		var emotions: Variant = caps.get("emotions", [])
		if not emotions is Array or (emotions as Array).is_empty():
			continue
		_live_lingotion_caps[model_name] = (caps as Dictionary).duplicate(true)


## Forgets every remembered Lingotion capability set.
static func clear_live_capabilities() -> void:
	_live_lingotion_caps = {}


## The catalog [code]licence_url[/code] of the [param engine] variant of [param model_name], else of
## the model's first variant that declares one; [code]""[/code] when none (typical for user catalogs).
static func try_get_licence_url(model_name: String, engine: String = "") -> String:
	refresh()
	if model_name.is_empty() or not _available:
		return ""
	if not engine.is_empty() and _licence_urls.has(_licence_key(model_name, engine)):
		return _licence_urls[_licence_key(model_name, engine)]
	return str(_licence_urls.get(_licence_key(model_name, ""), ""))


## The ordered layer files of the current project (absolute paths). Empty when there is no server
## folder or no base catalog.
static func layer_paths() -> PackedStringArray:
	var paths := PackedStringArray()
	var server_dir := Env.server_dir()
	if server_dir.is_empty():
		return paths
	var base := server_dir.path_join(BASE_CATALOG_RELATIVE)
	if not FileAccess.file_exists(base):
		return paths
	paths.append(base)
	var user_catalog := Env.user_catalog()
	if not user_catalog.is_empty() and FileAccess.file_exists(user_catalog):
		paths.append(user_catalog)
	_append_sorted_json(paths, server_dir.path_join(SERVER_DROP_IN_RELATIVE))
	var project_root := Env.project_root()
	if not project_root.is_empty():
		_append_sorted_json(paths, project_root.path_join(PROJECT_DROP_IN_RELATIVE))
	return paths


## Re-reads the layers when the file list, a modification time, a size or (for recently written
## files) the content changed. Called by every query; call it directly only to warm the cache.
static func refresh() -> void:
	var paths := layer_paths()
	if paths.is_empty():
		_clear_cache()
		return
	var stamps := _stamps_of(paths)
	if paths == _cached_paths and _same_stamps(paths, _cached_stamps, stamps):
		# Keep the newest stamps so that a layer that aged out of the hash window is not hashed again.
		_cached_stamps = stamps
		return
	_cached_paths = paths
	_cached_stamps = stamps
	_rebuild(paths)


## Drops the cache so that the next query parses every layer again.
static func invalidate() -> void:
	_clear_cache()


## How many times the layers were parsed since the editor started (cache tests).
static func debug_parse_count() -> int:
	return _parse_count


static func _clear_cache() -> void:
	_cached_paths = PackedStringArray()
	_cached_stamps = []
	_available = false
	_counts_by_language = {}
	_tts_caps_by_name = {}
	_licence_urls = {}
	_model_count = 0


# One [mtime, size, md5] stamp per layer. The md5 is computed only for files written in the last
# RECENT_WRITE_SECONDS (else it is empty), so constant repaints do not re-hash old files.
static func _stamps_of(paths: PackedStringArray) -> Array:
	var stamps: Array = []
	var now := int(Time.get_unix_time_from_system())
	for path: String in paths:
		var mtime := FileAccess.get_modified_time(path)
		var md5 := ""
		if now - mtime <= RECENT_WRITE_SECONDS:
			md5 = FileAccess.get_md5(path)
		stamps.append([mtime, FileAccess.get_size(path), md5])
	return stamps


# True when [param fresh] describes the same layer contents as [param cached]. A layer whose cached
# stamp carries a hash but whose fresh one does not (it aged out of the window) is hashed once more,
# because a same-second, same-length rewrite after the cached read is visible only in its content.
static func _same_stamps(paths: PackedStringArray, cached: Array, fresh: Array) -> bool:
	if cached.size() != fresh.size():
		return false
	for i in fresh.size():
		var old_stamp: Array = cached[i]
		var new_stamp: Array = fresh[i]
		if old_stamp[0] != new_stamp[0] or old_stamp[1] != new_stamp[1]:
			return false
		var old_md5: String = old_stamp[2]
		var new_md5: String = new_stamp[2]
		if old_md5 == new_md5:
			continue
		if old_md5.is_empty():
			# Hashed now but not before: only a clock that moved back gets here; re-read to be safe.
			return false
		if new_md5.is_empty():
			new_md5 = FileAccess.get_md5(paths[i])
		if new_md5 != old_md5:
			return false
	return true


static func _rebuild(paths: PackedStringArray) -> void:
	_parse_count += 1
	_available = false
	_counts_by_language = {}
	_tts_caps_by_name = {}
	_licence_urls = {}
	_model_count = 0
	var models_by_name := {}
	var model_order: Array[String] = []
	for i in paths.size():
		var problem := _merge_file(paths[i], i == 0, models_by_name, model_order)
		if not problem.is_empty():
			TryllLog.warning("Could not read the model catalog: %s" % problem)
			return

	var counts := {}
	var count_keys := {}
	var tts_caps := {}
	var licences := {}
	for model_name: String in model_order:
		var model: Dictionary = models_by_name[model_name]
		var variants: Array = _array(model.get("variants"))
		var declared := {}
		for variant: Variant in variants:
			if not variant is Dictionary:
				continue
			for code: Variant in _array(variant.get("languages")):
				var text := "" if code == null else str(code)
				if not text.is_empty() and not declared.has(text.to_lower()):
					declared[text.to_lower()] = text
		for folded: String in declared:
			if not count_keys.has(folded):
				count_keys[folded] = declared[folded]
				counts[declared[folded]] = 0
			var key: String = count_keys[folded]
			counts[key] = int(counts[key]) + 1
		for variant: Variant in variants:
			if not variant is Dictionary:
				continue
			var caps: Dictionary = _caps_of(variant.get("tts_capabilities"))
			if not caps.is_empty():
				tts_caps[model_name] = caps
				break
		for variant: Variant in variants:
			if not variant is Dictionary:
				continue
			var url := _text(variant.get("licence_url"))
			if url.is_empty():
				continue
			var fallback := _licence_key(model_name, "")
			if not licences.has(fallback):
				licences[fallback] = url
			var engine := _text(variant.get("engine"))
			if engine.is_empty():
				continue
			var key := _licence_key(model_name, engine)
			if not licences.has(key):
				licences[key] = url
	_counts_by_language = counts
	_tts_caps_by_name = tts_caps
	_licence_urls = licences
	_model_count = model_order.size()
	_available = true


# Merges one layer. Returns a problem text only for a base file that cannot be read (the whole
# catalog is then unavailable); problems of other layers are logged and the file is skipped.
static func _merge_file(path: String, is_base: bool, models_by_name: Dictionary, model_order: Array[String]) -> String:
	var parsed := _parse_file(path)
	if not parsed["ok"]:
		if is_base:
			return str(parsed["error"])
		TryllLog.warning("[user catalog] '%s' could not be parsed and was skipped: %s" % [path, parsed["error"]])
		return ""
	var root: Dictionary = parsed["value"]
	var models: Variant = root.get("models")
	if not models is Array:
		if not is_base:
			TryllLog.warning("[user catalog] '%s' has no models array and was skipped." % path)
		return ""
	for model: Variant in models:
		if not model is Dictionary:
			continue
		var model_name := _text(model.get("name"))
		if model_name.is_empty():
			continue
		if models_by_name.has(model_name):
			if not is_base:
				TryllLog.warning("[user catalog] '%s' defines model '%s', which an earlier catalog already defines. The earlier/base entry wins." % [path, model_name])
			continue
		models_by_name[model_name] = model
		model_order.append(model_name)
	return ""


static func _parse_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "error": "cannot open '%s' (%s)" % [path, error_string(FileAccess.get_open_error())]}
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		return {"ok": false, "error": "%s at line %d" % [json.get_error_message(), json.get_error_line()]}
	if not json.data is Dictionary:
		return {"ok": false, "error": "the file does not hold a JSON object"}
	return {"ok": true, "value": json.data}


# Capabilities of one variant, or {} when the variant declares none (no num_speakers >= 0 and no preset).
static func _caps_of(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	var c: Dictionary = value
	var num_speakers := int(c.get("num_speakers", -1)) if c.get("num_speakers") != null else -1
	var presets: Array[Dictionary] = []
	for preset: Variant in _array(c.get("voice_presets")):
		if preset is Dictionary:
			presets.append({
				"id": _text(preset.get("id")),
				"label": _text(preset.get("label")),
				"description": _text(preset.get("description")),
			})
		else:
			presets.append({"id": "", "label": "", "description": ""})
	if num_speakers < 0 and presets.is_empty():
		return {}
	return {
		"voice_description": bool(c.get("voice_description", false)),
		"delivery_instruction": bool(c.get("delivery_instruction", false)),
		"reference_voice": bool(c.get("reference_voice", false)),
		"speed": bool(c.get("speed", false)),
		"language_per_call": bool(c.get("language_per_call", false)),
		"expressiveness": bool(c.get("expressiveness", false)),
		"loudness": false,
		"num_speakers": num_speakers if num_speakers >= 0 else presets.size(),
		"voice_presets": presets,
		"inline_tags": [],
		"emotions": [],
	}


static func _append_sorted_json(paths: PackedStringArray, dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var files: Array = []
	for file_name: String in DirAccess.get_files_at(dir):
		if file_name.get_extension().to_lower() == "json":
			files.append(file_name)
	files.sort_custom(func(a: String, b: String) -> bool:
		var la := a.to_lower()
		var lb := b.to_lower()
		return la < lb if la != lb else a < b)
	for file_name: String in files:
		paths.append(dir.path_join(file_name))


static func _licence_key(model_name: String, engine: String) -> String:
	return model_name + "|" + engine


static func _array(value: Variant) -> Array:
	return value if value is Array else []


static func _text(value: Variant) -> String:
	return "" if value == null else str(value)
