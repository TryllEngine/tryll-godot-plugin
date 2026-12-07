# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_manifest.svg")
class_name TryllModelManifest
extends Resource
## The project's model manifest: which models the project uses and which ship in the exported game.
##
## One per project, at the fixed path [constant RESOURCE_PATH]. It stores a thin
## name -> {type, registration, engine, placement, hotwords, languages} list; the rest of the catalog
## stays server-owned and is read through the model list. The Model Manager writes it, session
## creation reads it (engine, placement and hotword hints: [method build_engine_declarations],
## [method build_placement_hints], [method build_hotword_hints]) and the export plugin reads it to
## decide which model files to stage. Models not listed here are unregistered.
## [br][br]
## Registration tiers: [code]Experimental[/code] models are usable in the editor but an export fails
## when a workflow references one; only [code]Production[/code] models are staged into an export. A
## VAD entry is download metadata only (it never gets a placement hint; its role maps to STT).

## Where the manifest lives. The editor creates it here; games load it from here.
const RESOURCE_PATH := "res://tryll_model_manifest.tres"

## Registration: not part of this project's build (unlisted).
const REGISTRATION_NONE := TryllModelManifestEntry.REGISTRATION_NONE
## Registration: usable in the editor, stripped from the exported game.
const REGISTRATION_EXPERIMENTAL := TryllModelManifestEntry.REGISTRATION_EXPERIMENTAL
## Registration: shipped in the exported game.
const REGISTRATION_PRODUCTION := TryllModelManifestEntry.REGISTRATION_PRODUCTION

## The registered models. Prefer [method set_entry] over editing this list directly.
@export var entries: Array[TryllModelManifestEntry] = []


## The entry for [param model_name], or [code]null[/code] when the model is unlisted.
func find_entry(model_name: String) -> TryllModelManifestEntry:
	for entry: TryllModelManifestEntry in entries:
		if entry != null and entry.model_name == model_name:
			return entry
	return null


## Registration of [param model_name], or [constant REGISTRATION_NONE] when it is unlisted.
func get_registration(model_name: String) -> int:
	var entry := find_entry(model_name)
	return entry.registration if entry != null else REGISTRATION_NONE


## Sets (or clears) a model's registration and returns [code]true[/code] only when the manifest
## actually changed, so a caller knows whether to save.
## [br][br]
## [param registration] [constant REGISTRATION_NONE] removes the entry ([code]true[/code] when it
## existed). For an existing entry, type and registration are updated; [param languages]
## ([PackedStringArray] or [Array] of [String]), [param engine], [param placement] and
## [param hotwords] are applied only when they are not [code]null[/code]: null means "no new
## information", so an offline re-registration keeps the cached values. A new entry defaults to no
## languages, engine LlamaCpp, placement Auto and hotwords Default. Languages compare in order.
## Emits [signal Resource.changed] when something changed.
func set_entry(model_name: String, model_type: String, registration: int, languages: Variant = null,
		engine: Variant = null, placement: Variant = null, hotwords: Variant = null) -> bool:
	for i in entries.size():
		var entry := entries[i]
		if entry == null or entry.model_name != model_name:
			continue
		if registration == REGISTRATION_NONE:
			entries.remove_at(i)
			emit_changed()
			return true
		var changed := entry.model_type != model_type or entry.registration != registration
		entry.model_type = model_type
		entry.registration = registration
		if languages != null:
			var new_languages := _to_languages(languages)
			if entry.languages != new_languages:
				changed = true
			entry.languages = new_languages
		if engine != null:
			if entry.engine != int(engine):
				changed = true
			entry.engine = int(engine)
		if placement != null:
			if entry.placement != int(placement):
				changed = true
			entry.placement = int(placement)
		if hotwords != null:
			if entry.hotwords != int(hotwords):
				changed = true
			entry.hotwords = int(hotwords)
		if changed:
			emit_changed()
		return changed
	if registration == REGISTRATION_NONE:
		return false
	var added := TryllModelManifestEntry.new()
	added.model_name = model_name
	added.model_type = model_type
	added.registration = registration
	added.languages = _to_languages(languages) if languages != null else PackedStringArray()
	added.engine = int(engine) if engine != null else TryllEnums.INFERENCE_ENGINE_LLAMA_CPP
	added.placement = int(placement) if placement != null else TryllEnums.MEMORY_PLACEMENT_AUTO
	added.hotwords = int(hotwords) if hotwords != null else TryllEnums.HOTWORD_BIAS_DEFAULT
	entries.append(added)
	emit_changed()
	return true


## Cached languages of [param model_name]; empty when the model is unlisted or declared none. Never null.
func languages_of(model_name: String) -> PackedStringArray:
	var entry := find_entry(model_name)
	return PackedStringArray(entry.languages) if entry != null else PackedStringArray()


## Every language any registered model declares, sorted (ordinal) and de-duplicated: the source of
## the language dropdown. A [b]union[/b] on purpose, not an intersection. [param model_types] filters
## by catalog type; empty = all types.
func declared_languages(model_types: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var seen := {}
	for entry: TryllModelManifestEntry in entries:
		if entry == null:
			continue
		if not model_types.is_empty() and not model_types.has(entry.model_type):
			continue
		for code: String in entry.languages:
			if not code.is_empty():
				seen[code] = true
	var result := PackedStringArray(seen.keys())
	result.sort()
	return result


## Registered models of [param model_types] (empty = all) that do [b]not[/b] declare
## [param language] (case-insensitive), ignoring models that declared nothing. Empty for an empty language.
func models_missing_language(language: String, model_types: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var result := PackedStringArray()
	if language.is_empty():
		return result
	for entry: TryllModelManifestEntry in entries:
		if entry == null:
			continue
		if not model_types.is_empty() and not model_types.has(entry.model_type):
			continue
		if entry.languages.is_empty():
			continue
		var found := false
		for code: String in entry.languages:
			if code.nocasecmp_to(language) == 0:
				found = true
				break
		if not found:
			result.append(entry.model_name)
	return result


## Names of the registered models of [param model_type], in entry order.
func models_of_type(model_type: String) -> PackedStringArray:
	var result := PackedStringArray()
	for entry: TryllModelManifestEntry in entries:
		if entry != null and entry.model_type == model_type:
			result.append(entry.model_name)
	return result


## The [code](role, engine)[/code] pairs this project expects to use, one per distinct pair over the
## registered entries, as [code][{role: int, engine: int}][/code] (the [code]engines[/code] of
## session creation). Advisory: it lets the server initialise those engines at session creation
## instead of at first use. Empty when nothing is registered, which is legal.
func build_engine_declarations() -> Array[Dictionary]:
	var seen := {}
	var result: Array[Dictionary] = []
	for entry: TryllModelManifestEntry in entries:
		if entry == null or entry.registration == REGISTRATION_NONE:
			continue
		var role := role_for_model_type(entry.model_type)
		var key := Vector2i(role, entry.engine)
		# The server rejects a duplicate pair, and several models legitimately share one.
		if seen.has(key):
			continue
		seen[key] = true
		result.append({"role": role, "engine": entry.engine})
	return result


## Per-model placement hints, omitting models left on Auto and VAD entries (a VAD detector is built
## per STT session and pinned to the CPU), as [code][{model_name: String, placement: int}][/code].
func build_placement_hints() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: TryllModelManifestEntry in entries:
		if entry == null or entry.registration == REGISTRATION_NONE:
			continue
		if entry.placement == TryllEnums.MEMORY_PLACEMENT_AUTO:
			continue
		if entry.model_type.nocasecmp_to("vad") == 0:
			continue
		result.append({"model_name": entry.model_name, "placement": entry.placement})
	return result


## Per-model hotword-bias hints, omitting models left on Default (Default and absent mean the same to
## the server), as [code][{model_name: String, hotwords: int}][/code]. Not filtered by model type: the
## server reads it only for STT models.
func build_hotword_hints() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: TryllModelManifestEntry in entries:
		if entry == null or entry.registration == REGISTRATION_NONE:
			continue
		if entry.hotwords == TryllEnums.HOTWORD_BIAS_DEFAULT:
			continue
		result.append({"model_name": entry.model_name, "hotwords": entry.hotwords})
	return result


## [method build_placement_hints] and [method build_hotword_hints] merged per model with
## [method merge_session_hints]: the [code]placement_hints[/code] of session creation.
func build_session_hints() -> Array[Dictionary]:
	return merge_session_hints(build_placement_hints(), build_hotword_hints())


## Merges placement and hotword hints for the same model into one
## [code]{model_name, placement, hotwords}[/code] entry (the missing half is 0 = Auto / Default),
## in first-seen order: placement models first, then models that only have a hotword hint.
static func merge_session_hints(placement_hints: Array, hotword_hints: Array) -> Array[Dictionary]:
	var by_model := {}
	for hint: Variant in placement_hints:
		if hint is Dictionary:
			var name := str(hint.get("model_name", ""))
			var merged: Dictionary = by_model.get(name, {"model_name": name, "placement": 0, "hotwords": 0})
			merged["placement"] = int(hint.get("placement", 0))
			by_model[name] = merged
	for hint: Variant in hotword_hints:
		if hint is Dictionary:
			var name := str(hint.get("model_name", ""))
			var merged: Dictionary = by_model.get(name, {"model_name": name, "placement": 0, "hotwords": 0})
			merged["hotwords"] = int(hint.get("hotwords", 0))
			by_model[name] = merged
	var result: Array[Dictionary] = []
	for name: String in by_model:
		result.append(by_model[name])
	return result


## Wire model-role ordinal ([code]TryllEnums.MODEL_ROLE_*[/code]) for a catalog model type:
## embedding 1, stt 2, tts 3, vad 2 (a VAD model is loaded as an STT dependency), anything else 0
## (language).
static func role_for_model_type(model_type: String) -> int:
	match model_type:
		"embedding":
			return TryllEnums.MODEL_ROLE_EMBEDDING
		"stt", "vad":
			return TryllEnums.MODEL_ROLE_STT
		"tts":
			return TryllEnums.MODEL_ROLE_TTS
	return TryllEnums.MODEL_ROLE_LANGUAGE


## The project manifest at [constant RESOURCE_PATH], or [code]null[/code] when there is none (or the
## file holds something else). Null is not fatal: the hints are advisory, so the session is still
## created and every model loads on the engine its catalog names. It is logged as an error because
## the pre-warm and any authored RAM/VRAM placement are then silently lost.
static func load_or_null() -> TryllModelManifest:
	var manifest: TryllModelManifest = null
	if ResourceLoader.exists(RESOURCE_PATH):
		manifest = ResourceLoader.load(RESOURCE_PATH) as TryllModelManifest
	if manifest == null:
		push_error("[Tryll] no TryllModelManifest found at %s. Without it this session sends no engine hint and no placement hints: models still load, but engine init is paid on first use and any authored RAM/VRAM placement is ignored." % RESOURCE_PATH)
	return manifest


static func _to_languages(value: Variant) -> PackedStringArray:
	if value is PackedStringArray:
		return PackedStringArray(value)
	var result := PackedStringArray()
	if value is Array:
		for item: Variant in value:
			result.append(str(item))
	return result
