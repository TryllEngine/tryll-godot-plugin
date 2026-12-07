# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Model Manager rows: projection from [code]list_models[/code], filters, counts, sorts and project totals.
##
## Port of Unity's [code]TryllModelManagerPresentation.ProjectCatalog[/code] and of the row logic in
## [code]TryllModelManagerWindow[/code] (spec 05 sections 2.1 and 2.2). A [code]Row[/code] is built from one
## [code]TryllNativeModels.list_models()[/code] dictionary; the dock keeps the rows of the last list call and
## changes [code]status[/code] and [code]registration[/code] locally between lists (download started,
## manifest applied).
## [br][br]
## Every [method build_rows] must be followed by [method apply_jobs] with the dock's download jobs: the
## server only reports the transfers it is running, so a download that [code]TryllNativeModels[/code] still
## holds in its queue comes back Absent from [code]list_models[/code]. [method apply_jobs] marks every queued
## and active job Downloading again, so the rows, filter counts, totals and Download all agree with the
## downloads popover after a re-list.
## [br][br]
## Filters ([code]Filters[/code]): a row passes when its value is in every dimension's checked set (an
## empty set matches nothing) and the search matches. One Godot change to Unity: a Downloading row always
## passes the status filter (there is no Downloading checkbox, and in Unity such a row vanished from the
## list while it downloaded). A queued download is marked Downloading too, so it behaves the same.

const Presentation := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")
const Jobs := preload("res://addons/tryll/editor/models/logic/tryll_download_jobs.gd")


## One model row: the projected catalog fields plus the project's registration.
class Row:
	extends RefCounted
	## The [code]list_models[/code] dictionary this row was built from (unchanged).
	var info: Dictionary = {}
	## Model name ([code]""[/code] for a malformed entry).
	var name: String = ""
	## Model status ([code]Presentation.STATUS_*[/code]); changed locally while a download runs.
	var status: int = Presentation.STATUS_ABSENT
	## Catalog type ([code]Presentation.CatalogType[/code]).
	var catalog_type: int = Presentation.CatalogType.LANGUAGE
	## Raw catalog type string ([code]language[/code], [code]embedding[/code], [code]stt[/code], [code]tts[/code], [code]vad[/code]); what the manifest stores.
	var model_type: String = ""
	## Engine shown and filtered: [code]lingotion[/code] for a Lingotion voice, else the catalog engine.
	var engine: String = ""
	## Catalog engine string as the server sent it (the manifest's engine is parsed from it).
	var catalog_engine: String = ""
	## Audience, or [code](unset)[/code].
	var audience: String = ""
	## Project registration ([code]Presentation.Registration[/code]).
	var registration: int = Presentation.Registration.NONE
	## HuggingFace repo ([code]""[/code] for a local-only model).
	var huggingface_repo: String = ""
	## Size on disk in bytes.
	var size_bytes: int = 0
	## Provider footprint in bytes (Lingotion voices; 0 otherwise).
	var footprint_bytes: int = 0
	## Resolved on-disk folder ([code]""[/code] when not on disk).
	var local_path: String = ""
	## Declared languages (lowercase primary subtags).
	var languages: PackedStringArray = PackedStringArray()
	## Tool-call format ([code]""[/code] when none).
	var tool_format: String = ""
	## Advisory tool-call support ([code]supported[/code], [code]unsupported[/code] or [code]""[/code]).
	var tool_support: String = ""
	## Variant files.
	var files: PackedStringArray = PackedStringArray()
	## Context window in tokens (0 = engine default).
	var context_size: int = 0
	## Default-sampling summary ([code]""[/code] when the model has no defaults).
	var sampling: String = ""
	## Whether the model was imported from a [code].lingotion[/code] pack.
	var is_lingotion: bool = false
	## No HuggingFace repo: the model cannot be downloaded.
	var is_local_only: bool = false
	## Whether the server reported the model Incomplete.
	var is_incomplete: bool = false
	## Whether the server reported the model Absent.
	var is_absent: bool = false
	## The entry had no name.
	var is_malformed: bool = false

	func _to_string() -> String:
		return "Row(%s)" % name


## Filter and sort state of the list (all values checked, sort Name by default).
class Filters:
	extends RefCounted
	## Checked model types (keys; [code]Presentation.CatalogType[/code]).
	var types: Dictionary = {}
	## Checked engines (keys; engine strings).
	var engines: Dictionary = {}
	## Checked statuses (keys; [code]Presentation.STATUS_*[/code]).
	var statuses: Dictionary = {}
	## Checked registrations (keys; [code]Presentation.Registration[/code]).
	var registrations: Dictionary = {}
	## Search text, lower-cased.
	var search: String = ""
	## Sort key ([code]Presentation.SortKey[/code]).
	var sort: int = Presentation.SortKey.NAME

	func _init() -> void:
		reset()

	## Clears the search, sorts by Name and checks every value of every dimension.
	func reset() -> void:
		search = ""
		sort = Presentation.SortKey.NAME
		types = {}
		engines = {}
		statuses = {}
		registrations = {}
		for value: int in Presentation.ALL_TYPES:
			types[value] = true
		for value: String in Presentation.ALL_ENGINES:
			engines[value] = true
		for value: int in Presentation.ALL_STATUSES:
			statuses[value] = true
		for value: int in Presentation.ALL_REGISTRATIONS:
			registrations[value] = true

	## Sets the search from the text field (stored lower-cased).
	func set_search(text: String) -> void:
		search = text.to_lower()

	## Checks or unchecks [param value] in [param dimension] ([code]type[/code], [code]engine[/code],
	## [code]status[/code] or [code]registration[/code]).
	func set_checked(dimension: String, value: Variant, checked: bool) -> void:
		var target := _set_of(dimension)
		if checked:
			target[value] = true
		else:
			target.erase(value)

	## Whether [param value] is checked in [param dimension].
	func is_checked(dimension: String, value: Variant) -> bool:
		return _set_of(dimension).has(value)

	func _set_of(dimension: String) -> Dictionary:
		match dimension:
			"type":
				return types
			"engine":
				return engines
			"status":
				return statuses
			"registration":
				return registrations
		push_error("[Tryll] Model Manager filters: unknown dimension '%s'" % dimension)
		return {}


# ── Projection ──────────────────────────────────────────────────────────────

## A [code]Row[/code] from one [code]list_models[/code] dictionary (registration None; apply the
## manifest afterwards).
static func project(info: Dictionary) -> Row:
	var row := Row.new()
	row.info = info
	row.name = _text(info.get("name"))
	row.is_malformed = row.name.is_empty()
	row.status = int(info.get("status", Presentation.STATUS_ABSENT))
	row.model_type = _text(info.get("model_type"))
	row.catalog_type = Presentation.map_model_type(row.model_type)
	row.catalog_engine = _text(info.get("engine"))
	row.is_lingotion = _text(info.get("provider")) == Presentation.LINGOTION_PROVIDER
	# A Lingotion voice shows and filters as "lingotion": it runs on ONNX Runtime inside its own
	# library, but no onnx-runtime setting applies to it. The manifest keeps the real engine.
	row.engine = Presentation.LINGOTION_ENGINE if row.is_lingotion else row.catalog_engine
	row.audience = Presentation.audience_or_unset(_text(info.get("audience")))
	row.huggingface_repo = _text(info.get("huggingface_repo"))
	row.size_bytes = int(info.get("size_bytes", 0))
	row.footprint_bytes = int(info.get("footprint_bytes", 0))
	row.local_path = _text(info.get("local_path"))
	row.languages = _strings(info.get("languages"))
	row.tool_format = _text(info.get("tool_call_format"))
	row.tool_support = _text(info.get("tool_call_support"))
	row.files = _strings(info.get("files"))
	row.context_size = int(info.get("context_size", 0))
	row.sampling = Presentation.format_sampling(info.get("default_sampling"))
	row.is_local_only = row.huggingface_repo.is_empty()
	row.is_incomplete = row.status == Presentation.STATUS_INCOMPLETE
	row.is_absent = row.status == Presentation.STATUS_ABSENT
	return row


## Rows for every dictionary of a [code]list_models[/code] reply, in server order (non-dictionaries are skipped).
static func build_rows(models: Array) -> Array[Row]:
	var rows: Array[Row] = []
	for model: Variant in models:
		if model is Dictionary:
			rows.append(project(model))
	return rows


## The row named [param model_name], or [code]null[/code].
static func find_row(rows: Array[Row], model_name: String) -> Row:
	for row: Row in rows:
		if row.name == model_name:
			return row
	return null


## Selection after a list: the row named [param previous_name] when it is still there, else the first
## row in server order, else [code]null[/code].
static func pick_selection(rows: Array[Row], previous_name: String) -> Row:
	if not previous_name.is_empty():
		var kept := find_row(rows, previous_name)
		if kept != null:
			return kept
	return rows[0] if not rows.is_empty() else null


## The VAD rows (companions for offline STT end-of-speech detection), in server order.
static func vad_rows(rows: Array[Row]) -> Array[Row]:
	var result: Array[Row] = []
	for row: Row in rows:
		if row.catalog_type == Presentation.CatalogType.VAD:
			result.append(row)
	return result


# ── Local status changes ─────────────────────────────────────────────────────

## Marks the row of a requested, queued or running download as Downloading. Returns the row or [code]null[/code].
static func mark_downloading(rows: Array[Row], model_name: String) -> Row:
	var row := find_row(rows, model_name)
	if row != null:
		row.status = Presentation.status_after_download_progress()
	return row


## Re-marks every queued or active download of [param jobs] as Downloading (a job whose model has no row is
## skipped). Call it after each [method build_rows]: [code]list_models[/code] reports a download still in the
## native queue as Absent.
static func apply_jobs(rows: Array[Row], jobs: Jobs) -> void:
	if jobs == null:
		return
	for job: Jobs.Job in jobs.jobs:
		if job.phase == Jobs.QUEUED or job.phase == Jobs.ACTIVE:
			mark_downloading(rows, job.name)


## Applies the end of a download to its row (Downloaded on success, Absent on failure). Returns the row or [code]null[/code].
static func mark_download_complete(rows: Array[Row], model_name: String, success: bool) -> Row:
	var row := find_row(rows, model_name)
	if row != null:
		row.status = Presentation.status_after_download_complete(success)
	return row


# ── Filters and sorts ───────────────────────────────────────────────────────

## Whether [param row] passes [param filters]. A Downloading row always passes the status dimension.
static func passes(row: Row, filters: Filters) -> bool:
	var status_ok := row.status == Presentation.STATUS_DOWNLOADING \
			or Presentation.included(filters.statuses, row.status, false)
	return Presentation.matches_filters(
		Presentation.included(filters.types, row.catalog_type, false),
		Presentation.included(filters.engines, row.engine, false),
		status_ok,
		true,
		Presentation.included(filters.registrations, row.registration, false),
		row.name,
		row.huggingface_repo,
		filters.search)


## The rows that pass [param filters], sorted by [code]filters.sort[/code].
static func filtered(rows: Array[Row], filters: Filters) -> Array[Row]:
	var result: Array[Row] = []
	for row: Row in rows:
		if passes(row, filters):
			result.append(row)
	return sorted(result, filters.sort)


## [param rows] sorted by [param sort_key] ([code]Presentation.SortKey[/code]); stable, the input is not changed.
## Name: ascending. Type: type order (Language, Embedding, STT, TTS, VAD), then name. Size: largest first.
## Status: Downloading (no filter value; Unity's IndexOf gives it -1), then Loaded, Downloaded, Local,
## Incomplete, Absent, then name. Registration:
## Production, Experimental, None, then name. Names compare case-insensitively, lower case first on a tie.
static func sorted(rows: Array[Row], sort_key: int) -> Array[Row]:
	var keyed: Array = []
	for i in rows.size():
		keyed.append([rows[i], i])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		var order := _compare(a[0], b[0], sort_key)
		if order != 0:
			return order < 0
		return int(a[1]) < int(b[1]))
	var result: Array[Row] = []
	for pair: Array in keyed:
		result.append(pair[0])
	return result


## The rows that Download all requests: every Absent row of the current filtered list.
static func download_all_targets(rows: Array[Row], filters: Filters) -> Array[Row]:
	var result: Array[Row] = []
	for row: Row in filtered(rows, filters):
		if row.status == Presentation.STATUS_ABSENT:
			result.append(row)
	return result


## Per-value row counts shown right of each filter checkbox:
## [code]{type: {CatalogType: n}, engine: {engine: n}, status: {status: n}, registration: {Registration: n}}[/code].
## Counts are over all rows, independent of the filters; every filter value has an entry (0 when none).
static func counts(rows: Array[Row]) -> Dictionary:
	var by_type := {}
	var by_engine := {}
	var by_status := {}
	var by_registration := {}
	for value: int in Presentation.ALL_TYPES:
		by_type[value] = 0
	for value: String in Presentation.ALL_ENGINES:
		by_engine[value] = 0
	for value: int in Presentation.ALL_STATUSES:
		by_status[value] = 0
	for value: int in Presentation.ALL_REGISTRATIONS:
		by_registration[value] = 0
	for row: Row in rows:
		if by_type.has(row.catalog_type):
			by_type[row.catalog_type] += 1
		if by_engine.has(row.engine):
			by_engine[row.engine] += 1
		if by_status.has(row.status):
			by_status[row.status] += 1
		if by_registration.has(row.registration):
			by_registration[row.registration] += 1
	return {"type": by_type, "engine": by_engine, "status": by_status, "registration": by_registration}


## Project totals: [code]{production, experimental, on_disk, disk_bytes, ship_bytes}[/code] as numbers plus
## [code]texts[/code], the five value strings in display order ([code]Production[/code],
## [code]Experimental[/code], [code]Downloaded on disk[/code], [code]Disk usage[/code],
## [code]Ships in build[/code] = [code]<prod count> · <sum of prod sizes>[/code]). On disk = not Absent and
## not Downloading.
static func totals(rows: Array[Row]) -> Dictionary:
	var production := 0
	var experimental := 0
	var on_disk := 0
	var disk_bytes := 0
	var ship_bytes := 0
	for row: Row in rows:
		if row.registration == Presentation.Registration.PRODUCTION:
			production += 1
			ship_bytes += row.size_bytes
		elif row.registration == Presentation.Registration.EXPERIMENTAL:
			experimental += 1
		if row.status != Presentation.STATUS_ABSENT and row.status != Presentation.STATUS_DOWNLOADING:
			on_disk += 1
			disk_bytes += row.size_bytes
	return {
		"production": production,
		"experimental": experimental,
		"on_disk": on_disk,
		"disk_bytes": disk_bytes,
		"ship_bytes": ship_bytes,
		"texts": [
			["Production", str(production)],
			["Experimental", str(experimental)],
			["Downloaded on disk", str(on_disk)],
			["Disk usage", Presentation.fmt_decimal_bytes(disk_bytes)],
			["Ships in build", "%d · %s" % [production, Presentation.fmt_decimal_bytes(ship_bytes)]],
		],
	}


## The filter-list label of [param value] in [param dimension] (the engine string is its own label).
static func filter_label(dimension: String, value: Variant) -> String:
	match dimension:
		"type":
			return Presentation.type_label(int(value))
		"status":
			return Presentation.status_label(int(value))
		"registration":
			return Presentation.registration_label(int(value))
	return str(value)


## The filter values of [param dimension], in filter-list order.
static func filter_values(dimension: String) -> Array:
	match dimension:
		"type":
			return Presentation.ALL_TYPES.duplicate()
		"engine":
			return Presentation.ALL_ENGINES.duplicate()
		"status":
			return Presentation.ALL_STATUSES.duplicate()
		"registration":
			return Presentation.ALL_REGISTRATIONS.duplicate()
	return []


static func _compare(a: Row, b: Row, sort_key: int) -> int:
	match sort_key:
		Presentation.SortKey.TYPE:
			if a.catalog_type != b.catalog_type:
				return -1 if a.catalog_type < b.catalog_type else 1
			return _compare_names(a.name, b.name)
		Presentation.SortKey.SIZE:
			if a.size_bytes != b.size_bytes:
				return -1 if a.size_bytes > b.size_bytes else 1
			return 0
		Presentation.SortKey.STATUS:
			var sa := _rank(Presentation.ALL_STATUSES, a.status)
			var sb := _rank(Presentation.ALL_STATUSES, b.status)
			if sa != sb:
				return -1 if sa < sb else 1
			return _compare_names(a.name, b.name)
		Presentation.SortKey.REGISTRATION:
			var ra := _rank(Presentation.ALL_REGISTRATIONS, a.registration)
			var rb := _rank(Presentation.ALL_REGISTRATIONS, b.registration)
			if ra != rb:
				return -1 if ra < rb else 1
			return _compare_names(a.name, b.name)
	return _compare_names(a.name, b.name)


## Position of [param value] in [param order]; -1 (before every listed value) when it is not listed,
## as Unity's [code]Array.IndexOf[/code] sort key does.
static func _rank(order: Array, value: int) -> int:
	return order.find(value)


static func _compare_names(a: String, b: String) -> int:
	var order := a.nocasecmp_to(b)
	if order != 0:
		return order
	# Same letters: lower case first, as the culture-aware comparer of Unity's OrderBy does.
	return b.casecmp_to(a)


static func _text(value: Variant) -> String:
	return "" if value == null else str(value)


static func _strings(value: Variant) -> PackedStringArray:
	if value is PackedStringArray:
		return PackedStringArray(value)
	var result := PackedStringArray()
	if value is Array:
		for item: Variant in value:
			result.append(str(item))
	return result
