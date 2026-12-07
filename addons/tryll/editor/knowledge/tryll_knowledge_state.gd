# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Testable reducer of the [code]Tryll Knowledge[/code] dock: the last good store list, the records, the query hits,
## the selection and the banner parts (spec 05 section 4.2).
##
## Port of Unity's [code]TryllKnowledgeWindowState.cs[/code], plus the text builders the dock shows (store and record
## button texts, the stats line, the empty texts and the banner composition), so they are unit-tested headless. No UI
## and no editor classes; network calls stay in the dock.
## [br][br]
## Data shapes are the runtime's dictionaries: a store is an entry of
## [method TryllClientNode.enumerate_mutable_kbs] ([code]name, schema, live_count, write_generation, materialized,
## bytes_estimate[/code]); a page is the value of [method TryllMutableKb.list_records] ([code]records[/code],
## [code]has_more[/code]); stats is the value of [method TryllMutableKb.stats]; a hit is an entry of
## [method TryllMutableKb.query] ([code]id, text, distance[/code]). A visible row is
## [code]{id: String, text: String, distance: float or null}[/code].

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Formatters := preload("res://addons/tryll/editor/core/tryll_formatters.gd")

## How the records pane browses: a local substring filter, or a server query.
enum BrowseMode { FILTER = 0, QUERY = 1 }

## Most records one List call asks for.
const LIST_LIMIT := 1024
## Stale text of a failure that gave no message.
const REFRESH_FAILED := "Refresh failed"
## Prefix of the stale part when a last good view exists.
const LAST_GOOD_VIEW_PREFIX := "Showing the last good view.\n"
## Store list empty text.
const NO_STORES := "No stores. Click Refresh or Ensure below."
## Records list empty text in Query mode.
const NO_QUERY_RESULTS := "No query results. Enter text and Run query."
## Records list empty text in Filter mode with a store selected.
const NO_RECORDS := "No records in this store."
## Warning of a query that found nothing.
const NO_MATCHING_RECORDS := "No matching records."
## Warning of a write the server refused without a message.
const WRITE_REJECTED := "Write rejected"
## Stats line while the selected store's stats are on their way.
const LOADING := "Loading…"
## Banner parts are joined with a blank line.
const BANNER_SEPARATOR := "\n\n"

## Bumped by [method begin_refresh]; an answer for an older generation is dropped.
var refresh_generation: int = 0
## The listed stores (dictionaries of [method TryllClientNode.enumerate_mutable_kbs]).
var stores: Array[Dictionary] = []
## Name of the selected store ([code]""[/code] = none).
var selected_name: String = ""
## The selected store's records page: [code]{records: Array, has_more: bool}[/code].
var page: Dictionary = {"records": [], "has_more": false}
## The selected store's stats, or null until they arrive.
var stats: Variant = null
## Substring filter of Filter mode (case-insensitive; empty = everything).
var filter: String = ""
## Id of the selected record ([code]""[/code] = none).
var selected_record_id: String = ""
## Text of the last failure while a good view is kept ([code]""[/code] = none).
var stale_banner: String = ""
## Warnings shown in the banner until the next refresh.
var warnings: PackedStringArray = PackedStringArray()
## True once any refresh, list or query succeeded.
var has_last_good_view: bool = false
## True when the selected store has more records than [constant LIST_LIMIT].
var list_truncated: bool = false
## The records pane's [enum BrowseMode].
var mode: BrowseMode = BrowseMode.FILTER
## The last query's hits (dictionaries of [method TryllMutableKb.query]).
var query_hits: Array[Dictionary] = []


## The rows the records pane shows: the query hits in Query mode, else the page records whose id or text contains
## [member filter] (case-insensitive).
func visible_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if mode == BrowseMode.QUERY:
		for hit: Dictionary in query_hits:
			rows.append(make_row(str(hit.get("id", "")), str(hit.get("text", "")), float(hit.get("distance", 0.0))))
		return rows
	var records: Variant = page.get("records", [])
	if not records is Array:
		return rows
	for entry: Variant in records:
		if not entry is Dictionary:
			continue
		var record: Dictionary = entry
		var id := str(record.get("id", ""))
		var text := str(record.get("text", ""))
		if not filter.is_empty() and id.findn(filter) < 0 and text.findn(filter) < 0:
			continue
		rows.append(make_row(id, text, null))
	return rows


## Starts a refresh: returns its generation.
func begin_refresh() -> int:
	refresh_generation += 1
	return refresh_generation


## True when [param generation] is still the latest refresh.
func is_current(generation: int) -> bool:
	return generation == refresh_generation


## Takes a new store list. It is a good view, so the stale text goes. A selected store that vanished adds the
## warning [code]Store '<name>' is no longer present.[/code]; with nothing selected the first store is selected.
func apply_enumerate(listed: Array) -> void:
	stores = []
	for entry: Variant in listed:
		if entry is Dictionary:
			stores.append(entry)
	has_last_good_view = true
	stale_banner = ""
	if not selected_name.is_empty():
		if find_store(selected_name).is_empty():
			add_warning("Store '%s' is no longer present." % selected_name)
	elif not stores.is_empty() and not str(stores[0].get("name", "")).is_empty():
		selected_name = str(stores[0].get("name", ""))


## Selects the store [param store_name]. Another store clears the record selection, the page, the stats, the
## truncation and the query hits.
func select_store(store_name: String) -> void:
	if selected_name == store_name:
		return
	selected_name = store_name
	selected_record_id = ""
	page = {"records": [], "has_more": false}
	stats = null
	list_truncated = false
	query_hits = []


## Takes the selected store's records [param new_page] and [param new_stats] (a good view).
func apply_list(new_page: Variant, new_stats: Variant) -> void:
	page = new_page if new_page is Dictionary else {"records": [], "has_more": false}
	stats = new_stats if new_stats is Dictionary else null
	list_truncated = bool(page.get("has_more", false))
	has_last_good_view = true
	stale_banner = ""
	_prune_selection_against_visible()


## Switches the browse mode; Filter clears the query hits.
func set_mode(new_mode: BrowseMode) -> void:
	if mode == new_mode:
		return
	mode = new_mode
	if new_mode == BrowseMode.FILTER:
		query_hits = []
	_prune_selection_against_visible()


## Takes the hits of a query (switches to Query mode; a good view).
func apply_query_hits(hits: Variant) -> void:
	mode = BrowseMode.QUERY
	query_hits = []
	if hits is Array:
		for entry: Variant in hits:
			if entry is Dictionary:
				query_hits.append(entry)
	has_last_good_view = true
	stale_banner = ""
	_prune_selection_against_visible()


## Keeps the view and shows [param message] as stale ([constant REFRESH_FAILED] when empty).
func mark_stale(message: String) -> void:
	stale_banner = REFRESH_FAILED if message.is_empty() else message


## Adds a banner warning (empty text is ignored).
func add_warning(warning: String) -> void:
	if warning.is_empty():
		return
	warnings.append(warning)


## Drops every warning.
func clear_warnings() -> void:
	warnings = PackedStringArray()


## True when the text of a failed call with [param error] is kept as stale rather than added as a warning: it is
## [code]StorageBusy[/code] or a good view exists (Unity [code]SurfaceError[/code]).
func should_mark_stale(error: TryllError) -> bool:
	return should_surface_busy(error) or has_last_good_view


## Applies a failed call: the text of [method format_warning] becomes stale or a warning (see
## [method should_mark_stale]).
func surface_error(error: TryllError, extra: PackedStringArray = PackedStringArray()) -> void:
	var text := format_warning(error, extra)
	if should_mark_stale(error):
		mark_stale(text)
	else:
		add_warning(text)


## The store [Dictionary] named [param store_name], or an empty one.
func find_store(store_name: String) -> Dictionary:
	for store: Dictionary in stores:
		if str(store.get("name", "")) == store_name:
			return store
	return {}


## The schema of the listed store [param store_name], else [param fallback] (the Ensure field).
func schema_of(store_name: String, fallback: String) -> String:
	var schema := str(find_store(store_name).get("schema", ""))
	return fallback if schema.is_empty() else schema


## Names of the listed stores, in list order.
func store_names() -> PackedStringArray:
	var names := PackedStringArray()
	for store: Dictionary in stores:
		names.append(str(store.get("name", "")))
	return names


## The banner text: the stale part ([constant LAST_GOOD_VIEW_PREFIX] + text when a good view exists, else the text),
## the truncation note, then every warning, joined by a blank line. [code]""[/code] when there is nothing to say
## (the banner is dismissed). The banner is always Warning severity.
func banner_text() -> String:
	return BANNER_SEPARATOR.join(banner_parts())


## The banner parts of [method banner_text], in order.
func banner_parts() -> PackedStringArray:
	var parts := PackedStringArray()
	if not stale_banner.is_empty():
		parts.append(LAST_GOOD_VIEW_PREFIX + stale_banner if has_last_good_view else stale_banner)
	if list_truncated:
		parts.append(Contract.format_knowledge_truncated(LIST_LIMIT))
	for warning: String in warnings:
		if not warning.is_empty():
			parts.append(warning)
	return parts


## The records pane's stats line: with stats
## [code]Records — <name>\nlive <n>  ·  tombstones <n>  ·  gen <n>  ·  materialized|lazy  ·  ~<bytes> bytes[/code];
## with a store but no stats [code]Records — <name>\nLoading…[/code]; else the select-a-store text.
func stats_text() -> String:
	if stats is Dictionary:
		var data: Dictionary = stats
		var head := "Records" if selected_name.is_empty() else "Records — %s" % selected_name
		return "%s\nlive %d  ·  tombstones %d  ·  gen %d  ·  %s  ·  ~%d bytes" % [
			head, _int(data, "live_count"), _int(data, "tombstoned_count"), _int(data, "write_generation"),
			"materialized" if bool(data.get("materialized", false)) else "lazy", _int(data, "bytes_estimate")]
	if not selected_name.is_empty():
		return "Records — %s\n%s" % [selected_name, LOADING]
	return Contract.KNOWLEDGE_SELECT_STORE


## The records pane's empty text (shown when [method visible_rows] is empty).
func records_empty_text() -> String:
	if selected_name.is_empty():
		return Contract.KNOWLEDGE_SELECT_STORE
	return NO_QUERY_RESULTS if mode == BrowseMode.QUERY else NO_RECORDS


## A visible row.
static func make_row(id: String, text: String, distance: Variant) -> Dictionary:
	return {"id": id, "text": text, "distance": distance}


## Two-line text of a store button: [code]<name>\n<schema>  ·  <live>  ·  gen <n>  ·  materialized|lazy[/code].
static func store_label(store: Dictionary) -> String:
	return "%s\n%s  ·  %d  ·  gen %d  ·  %s" % [
		str(store.get("name", "")), str(store.get("schema", "")), _int(store, "live_count"),
		_int(store, "write_generation"), "materialized" if bool(store.get("materialized", false)) else "lazy"]


## Two-line text of a record button: [code]<id>\n<text>[/code], or [code]<id>  d=<0.000>\n<text>[/code] for a hit.
static func record_label(row: Dictionary) -> String:
	var distance: Variant = row.get("distance", null)
	if distance == null:
		return "%s\n%s" % [str(row.get("id", "")), str(row.get("text", ""))]
	return "%s  d=%s\n%s" % [str(row.get("id", "")), Formatters.fixed(float(distance), 3), str(row.get("text", ""))]


## Clear is destructive: it runs only after the user confirmed.
static func is_destructive_clear_confirmed(user_confirmed: bool) -> bool:
	return user_confirmed


## True for a [code]StorageBusy[/code] error (kept as stale so the view stays).
static func should_surface_busy(error: TryllError) -> bool:
	return error != null and error.code == TryllErrorCode.STORAGE_BUSY


## The error's message (when it is an error) followed by every non-empty [param extra] warning, one per line.
static func format_warning(error: TryllError, extra: PackedStringArray = PackedStringArray()) -> String:
	var parts := PackedStringArray()
	if error != null and not error.is_ok() and not error.message.is_empty():
		parts.append(error.message)
	for warning: String in extra:
		if not warning.is_empty():
			parts.append(warning)
	return "\n".join(parts)


func _prune_selection_against_visible() -> void:
	if selected_record_id.is_empty():
		return
	for row: Dictionary in visible_rows():
		if str(row["id"]) == selected_record_id:
			return
	selected_record_id = ""


static func _int(data: Dictionary, key: String) -> int:
	var value: Variant = data.get(key, 0)
	if value is int or value is float or value is bool:
		return int(value)
	return 0
