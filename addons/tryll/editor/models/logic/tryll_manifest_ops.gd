# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Model Manager manifest operations and the prompts that go with them, as data.
##
## Port of the manifest part of Unity's [code]TryllModelManagerWindow[/code] (spec 05 section 2.2):
## applying the project manifest to the rows (and re-writing each registered model's cached type,
## languages and engine), registration, memory placement and hotword-bias changes, the Lingotion
## registrations (imported voices become Experimental, a deleted voice loses its registration), and the
## texts of the confirm and notify prompts: missing registered models, VAD companions for download and
## for registration, delete, and Lingotion import. The dock shows the prompts through the
## [code]prompts[/code] service and calls back here with the answers.
## [br][br]
## One object holds the manifest for one dock. It is the resource at [member path]
## ([code]res://tryll_model_manifest.tres[/code]), created and saved there on the first registration.
## Every write returns whether the manifest changed; the dock then invalidates the run guard (service
## [code]model_guard[/code]) for registration changes and deletes, as Unity does.
## [br][br]
## A prompt is a [Dictionary] [code]{kind, title, message, ok, cancel, model_name}[/code]: [code]kind[/code] is
## [code]confirm[/code] or [code]notify[/code]; [code]cancel[/code] is [code]""[/code] for a notify;
## [code]model_name[/code] is the model the answer applies to ([code]""[/code] when it covers several).

const Presentation := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")
const Rows := preload("res://addons/tryll/editor/models/logic/tryll_model_rows.gd")

## Title of the notify listing registered models that cannot be downloaded.
const MISSING_NOTIFY_TITLE := "Tryll — registered models missing"
## Title of the confirm offering to download missing registered models.
const MISSING_CONFIRM_TITLE := "Tryll — download missing registered models?"
## Title of the confirm offering a VAD companion download.
const VAD_DOWNLOAD_TITLE := "Tryll — download VAD companion?"
## Title of the confirm offering a VAD companion registration.
const VAD_REGISTER_TITLE := "Tryll — register VAD companion?"
## Shared sentence of both VAD companion prompts.
const VAD_SELF_MANAGED := "Choose No if you control utterance boundaries yourself (push-to-talk / hands-free)."
## Title of the delete confirm for a catalog model.
const DELETE_TITLE := "Delete model files"
## Title of the delete confirm for a Lingotion voice.
const DELETE_LINGOTION_TITLE := "Delete Lingotion voice"
## Title of the Lingotion import file picker and confirm (and of its error notify).
const LINGOTION_IMPORT_TITLE := "Import Lingotion voice"
## File extension of the Lingotion import picker ([code]prompts.open_file(LINGOTION_IMPORT_TITLE, "", ...)[/code]).
const LINGOTION_IMPORT_EXTENSION := "lingotion"

## Where the manifest is loaded from and saved to. Tests point it at a scratch file.
var path: String = TryllModelManifest.RESOURCE_PATH
## The manifest in use, or [code]null[/code] until one exists (see [method load_existing]).
var manifest: TryllModelManifest = null
## Names of imported Lingotion voices to register as Experimental once a list shows them.
var pending_lingotion: Dictionary = {}
## How many times [method save] wrote the file (tests).
var save_count: int = 0


## Loads the manifest at [member path] when there is one and none is held yet. Returns it or [code]null[/code].
## A held manifest whose file was deleted is dropped first (as Unity's destroyed asset compares equal to
## null), so a deleted file is never written back with its old entries. Without a [member path] the held
## manifest is kept: it lives in memory only.
func load_existing() -> TryllModelManifest:
	if manifest != null and not path.is_empty() and not _file_exists():
		manifest = null
	if manifest == null and _file_exists():
		manifest = ResourceLoader.load(path) as TryllModelManifest
	return manifest


## The manifest, created at [member path] and saved when the project has none yet (first registration).
## Returns [code]null[/code] and logs an error when a file exists at [member path] but does not load as a
## [TryllModelManifest] (for example after a bad merge): that file is never overwritten.
func ensure() -> TryllModelManifest:
	if load_existing() != null:
		return manifest
	if _file_exists():
		TryllLog.error("Model Manager: %s exists but could not be loaded as a TryllModelManifest; fix or delete it. Not overwriting it." % path)
		return null
	manifest = TryllModelManifest.new()
	if not path.is_empty():
		var err := ResourceSaver.save(manifest, path)
		if err != OK:
			TryllLog.error("Model Manager: could not create the model manifest at %s (%s)." % [path, error_string(err)])
		else:
			manifest.take_over_path(path)
			save_count += 1
	return manifest


## Writes the manifest to [member path]. Does nothing without a manifest or path.
func save() -> Error:
	if manifest == null or path.is_empty():
		return OK
	var err := ResourceSaver.save(manifest, path)
	if err != OK:
		TryllLog.error("Model Manager: could not save the model manifest at %s (%s)." % [path, error_string(err)])
		return err
	if manifest.resource_path != path:
		manifest.take_over_path(path)
	save_count += 1
	return OK


## Stored registration of [param model_name] (None without a manifest).
func registration_of(model_name: String) -> int:
	return manifest.get_registration(model_name) if manifest != null else Presentation.Registration.NONE


## Stored placement of [param model_name] (Auto when unlisted or without a manifest).
func placement_of(model_name: String) -> int:
	if manifest == null:
		return Presentation.PLACEMENT_AUTO
	var entry := manifest.find_entry(model_name)
	return entry.placement if entry != null else Presentation.PLACEMENT_AUTO


## Stored hotword bias of [param model_name] (Default when unlisted or without a manifest).
func hotwords_of(model_name: String) -> int:
	if manifest == null:
		return Presentation.HOTWORDS_DEFAULT
	var entry := manifest.find_entry(model_name)
	return entry.hotwords if entry != null else Presentation.HOTWORDS_DEFAULT


## After a list: sets every row's registration from the manifest (None without one) and, for every
## registered row, re-writes the cached type, languages and engine. Saves when anything moved and
## returns whether it did. Never creates a manifest.
func apply_manifest(rows: Array[Rows.Row]) -> bool:
	load_existing()
	var changed := false
	for row: Rows.Row in rows:
		row.registration = Presentation.resolve_registration(manifest != null, registration_of(row.name))
		if manifest == null or row.registration == Presentation.Registration.NONE:
			continue
		changed = manifest.set_entry(row.name, row.model_type, row.registration, row.languages,
				Presentation.parse_engine(row.catalog_engine)) or changed
	if changed:
		save()
	return changed


## Sets [param row]'s registration (creating the manifest on the first one), caching its catalog type,
## languages and engine (unknown engines map to LlamaCpp, never Mock). Saves when changed. The VAD
## companion question is separate: [method vad_register_prompts] after a registration of an STT model.
## Returns [code]false[/code] and leaves the row unchanged when the manifest file exists but cannot be loaded.
func set_registration(row: Rows.Row, registration: int) -> bool:
	if ensure() == null:
		return false
	row.registration = registration
	var changed := manifest.set_entry(row.name, row.model_type, registration, row.languages,
			Presentation.parse_engine(row.catalog_engine))
	if changed:
		save()
	return changed


## Sets a registered model's memory placement (keeps its hotword bias). Never adds or removes an entry:
## returns [code]false[/code] for an unregistered model.
func set_placement(row: Rows.Row, placement: int) -> bool:
	if registration_of(row.name) == Presentation.Registration.NONE:
		return false
	var changed := manifest.set_entry(row.name, row.model_type, registration_of(row.name), row.languages,
			Presentation.parse_engine(row.catalog_engine), placement, hotwords_of(row.name))
	if changed:
		save()
	return changed


## Sets a registered model's hotword bias (keeps its placement). Never adds or removes an entry:
## returns [code]false[/code] for an unregistered model.
func set_hotwords(row: Rows.Row, hotwords: int) -> bool:
	if registration_of(row.name) == Presentation.Registration.NONE:
		return false
	var changed := manifest.set_entry(row.name, row.model_type, registration_of(row.name), row.languages,
			Presentation.parse_engine(row.catalog_engine), placement_of(row.name), hotwords)
	if changed:
		save()
	return changed


# ── Missing registered models ─────────────────────────────────────────────────

## Registered rows that are Absent, split into [code]{downloadable, not_downloadable}[/code] (with and
## without a HuggingFace repo), each in row order. Empty without a manifest.
func missing_registered(rows: Array[Rows.Row]) -> Dictionary:
	var downloadable: Array[Rows.Row] = []
	var not_downloadable: Array[Rows.Row] = []
	if manifest != null:
		for row: Rows.Row in rows:
			if not Presentation.is_missing_registered(row.registration, row.status):
				continue
			if row.huggingface_repo.is_empty():
				not_downloadable.append(row)
			else:
				downloadable.append(row)
	return {"downloadable": downloadable, "not_downloadable": not_downloadable}


## The prompts of the first successful list per connection, in the order to show them: a notify for
## registered models that cannot be downloaded, then a confirm ([code]Download[/code] / [code]Not now[/code])
## for those that can. On yes the dock requests every model of [code]missing_registered().downloadable[/code].
func missing_registered_prompts(rows: Array[Rows.Row]) -> Array[Dictionary]:
	var prompts: Array[Dictionary] = []
	var missing := missing_registered(rows)
	var not_downloadable: Array = missing["not_downloadable"]
	var downloadable: Array = missing["downloadable"]
	if not not_downloadable.is_empty():
		prompts.append(_notify(MISSING_NOTIFY_TITLE,
				"The following registered models are missing and cannot be downloaded automatically (no HuggingFace source configured):\n\n%s\n\nProvide them via a local path or update the catalog." % _bullets(not_downloadable)))
	if not downloadable.is_empty():
		prompts.append(_confirm(MISSING_CONFIRM_TITLE,
				"%d registered (Production/Experimental) model(s) are not downloaded yet:\n\n%s\n\nDownload them now?" % [downloadable.size(), _bullets(downloadable)],
				"Download", "Not now", ""))
	return prompts


# ── VAD companions ───────────────────────────────────────────────────────────

## Confirms to show after a download of [param stt_row] was requested: one per VAD row that is Absent and
## has a HuggingFace repo ([code]Yes[/code] / [code]No[/code]; [code]model_name[/code] = the VAD to download
## on yes). Empty when [param stt_row] is not an STT model.
static func vad_download_prompts(rows: Array[Rows.Row], stt_row: Rows.Row) -> Array[Dictionary]:
	var prompts: Array[Dictionary] = []
	if stt_row == null or stt_row.catalog_type != Presentation.CatalogType.STT:
		return prompts
	for vad: Rows.Row in Rows.vad_rows(rows):
		if vad.status != Presentation.STATUS_ABSENT or vad.huggingface_repo.is_empty():
			continue
		var size_hint := Presentation.fmt_decimal_bytes(vad.size_bytes) if vad.size_bytes > 0 else "size unknown until downloaded"
		prompts.append(_confirm(VAD_DOWNLOAD_TITLE,
				"Also download \"%s\" (%s) for automatic end-of-speech detection?\n\n%s\n\nLearn more: %s" % [vad.name, size_hint, VAD_SELF_MANAGED, vad_docs_url()],
				"Yes", "No", vad.name))
	return prompts


## Confirms to show after [param stt_row] was registered as [param registration]: one per VAD row that is
## not registered ([code]Yes[/code] / [code]No[/code]; on yes call [method register_vad_companion] with the
## prompt's [code]model_name[/code]). Empty unless an STT model became Experimental or Production.
static func vad_register_prompts(rows: Array[Rows.Row], stt_row: Rows.Row, registration: int) -> Array[Dictionary]:
	var prompts: Array[Dictionary] = []
	if stt_row == null:
		return prompts
	var tier := "Production" if registration == Presentation.Registration.PRODUCTION else "Experimental"
	for vad: Rows.Row in Rows.vad_rows(rows):
		if not Presentation.should_prompt_vad_companion(stt_row.catalog_type, registration, vad.registration):
			continue
		prompts.append(_confirm(VAD_REGISTER_TITLE,
				"\"%s\" uses \"%s\" for automatic end-of-speech detection.\n\nAlso register \"%s\" as %s?\n\n%s\n\nLearn more: %s" % [stt_row.name, vad.name, vad.name, tier, VAD_SELF_MANAGED, vad_docs_url()],
				"Yes", "No", vad.name))
	return prompts


## Registers the VAD row [param vad_name] as [param registration] after a yes to a VAD companion prompt.
## Returns whether the manifest changed (and was saved).
func register_vad_companion(rows: Array[Rows.Row], vad_name: String, registration: int) -> bool:
	var vad := Rows.find_row(rows, vad_name)
	if vad == null:
		return false
	return set_registration(vad, registration)


## The docs page linked from the VAD companion prompts (how-to/use-voice-input).
static func vad_docs_url() -> String:
	return TryllDocs.url(TryllDocs.USE_VOICE_INPUT)


# ── Delete ──────────────────────────────────────────────────────────────────

## The delete confirm of [param row] ([code]Delete[/code] / [code]Cancel[/code]); Lingotion voices get their
## own title and text.
static func delete_prompt(row: Rows.Row) -> Dictionary:
	if row.is_lingotion:
		return _confirm(DELETE_LINGOTION_TITLE,
				"Delete the Lingotion voice \"%s\"?\n\nIt is removed from the Lingotion folder and its registration is cleared. Files other voices still use are kept. Import the .lingotion file again to restore it." % row.name,
				"Delete", "Cancel", row.name)
	return _confirm(DELETE_TITLE,
			"Delete the downloaded files for \"%s\"?\n\nThis removes them from disk; the model can be re-downloaded later." % row.name,
			"Delete", "Cancel", row.name)


## After a delete finished: a deleted Lingotion voice is gone for good, so a successful delete also clears
## its registration. Returns whether the manifest changed.
func on_delete_complete(rows: Array[Rows.Row], model_name: String, success: bool) -> bool:
	if not success:
		return false
	var row := Rows.find_row(rows, model_name)
	if row == null or not row.is_lingotion or row.registration == Presentation.Registration.NONE:
		return false
	return set_registration(row, Presentation.Registration.NONE)


# ── Lingotion import ─────────────────────────────────────────────────────────

## The confirm shown after a [code].lingotion[/code] file was picked ([code]Import[/code] / [code]Cancel[/code]).
static func lingotion_import_prompt(file_path: String) -> Dictionary:
	return _confirm(LINGOTION_IMPORT_TITLE,
			"Import \"%s\" into the Lingotion folder?\n\nNew voices are registered as Experimental: usable in the editor, not shipped. Register a voice as Production to ship it (an XL voice is over 200 MB). Lingotion voices are licensed per game title." % file_path.get_file(),
			"Import", "Cancel", "")


## The notify for a failed import: the server's message under the import title.
static func lingotion_import_error_prompt(message: String) -> Dictionary:
	return _notify(LINGOTION_IMPORT_TITLE, message)


## The log line after an import (without the [code][Tryll] [/code] prefix TryllLog adds):
## [code]Imported Lingotion voice(s): a, b[/code], or [code]<file>: every voice in it was already installed.[/code]
static func lingotion_import_log_line(file_path: String, added: PackedStringArray) -> String:
	if added.is_empty():
		return "%s: every voice in it was already installed." % file_path.get_file()
	return "Imported Lingotion voice(s): %s" % ", ".join(added)


## Remembers the voices an import added; the next list registers them (see [method register_imported_lingotion]).
func note_imported_lingotion(added: PackedStringArray) -> void:
	for voice_name: String in added:
		pending_lingotion[voice_name] = true


## After a list: registers each remembered imported voice that the rows now show as Experimental, unless
## it already has a registration. A voice is forgotten once a list showed it. Returns whether the manifest changed.
func register_imported_lingotion(rows: Array[Rows.Row]) -> bool:
	if pending_lingotion.is_empty():
		return false
	var changed := false
	for row: Rows.Row in rows:
		if not pending_lingotion.has(row.name):
			continue
		pending_lingotion.erase(row.name)
		if row.registration == Presentation.Registration.NONE:
			changed = set_registration(row, Presentation.Registration.EXPERIMENTAL) or changed
	return changed


## Whether the manifest file is on disk. Checks the file itself: [code]ResourceLoader.exists[/code] is also
## true for a path still held in the resource cache, which the manifest is after [code]take_over_path[/code].
func _file_exists() -> bool:
	return not path.is_empty() and FileAccess.file_exists(path)


static func _bullets(rows: Array) -> String:
	var lines := PackedStringArray()
	for row: Variant in rows:
		lines.append("  • %s" % (row as Rows.Row).name)
	return "\n".join(lines)


static func _confirm(title: String, message: String, ok: String, cancel: String, model_name: String) -> Dictionary:
	return {"kind": "confirm", "title": title, "message": message, "ok": ok, "cancel": cancel, "model_name": model_name}


static func _notify(title: String, message: String) -> Dictionary:
	return {"kind": "notify", "title": title, "message": message, "ok": "OK", "cancel": "", "model_name": ""}
