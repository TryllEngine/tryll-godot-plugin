# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## Content of the [code]Tryll Knowledge[/code] dock: inspect and edit the session's mutable knowledge stores (spec 05
## section 4, Unity [code]TryllKnowledgeWindow[/code]).
##
## Layout: a toolbar ([code]Tryll Knowledge[/code], [code]live · session stores[/code], the status bar and
## [code]Refresh[/code]), the banner, and nested splits: Stores (fixed first; min 220, default 260) | [Records (min 280)
## | Modify (fixed second; min 280, default 320)] (widths persist as project metadata [code]tryll_knowledge[/code]
## [code]StoreWidth[/code] / [code]InspectorWidth[/code]). The Stores column lists the stores and holds the Ensure
## store and Session file sections; the Records column has the stats line, the Filter | Query modes and the record
## list; the Modify column has Add / update, Remove and Store snapshot.
## [br][br]
## The dock never polls and loads nothing on open. Its editor session ([code]require_registered_models = false[/code])
## starts when the dock opens and stops when it closes. Refresh is enabled only while the session is Ready and no
## refresh is in flight; every other action button is disabled unless the session is Ready (as in Unreal). Each call
## follows spec 05 4.2 and the state lives in [code]tryll_knowledge_state.gd[/code]: errors become the stale banner
## (StorageBusy or a good view exists) or a warning; the banner joins the stale part, the truncation note and the
## warnings. Clear asks for confirmation and the TMKB export/import go through the [code]prompts[/code] service's file
## pickers; the snapshot travels as TMKB bytes. The selected store and record survive a script reload within the
## editor session. [method debug_snapshot] and the [code]debug_*[/code] methods drive the dock in tests.

const State := preload("res://addons/tryll/editor/knowledge/tryll_knowledge_state.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const Prefs := preload("res://addons/tryll/editor/core/tryll_editor_prefs.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const SchemaCatalog := preload("res://addons/tryll/editor/graph_logic/tryll_schema_catalog.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const StatusBar := preload("res://addons/tryll/editor/ui/tryll_status_bar.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Split := preload("res://addons/tryll/editor/ui/tryll_inspector_split.gd")
const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")

## Feature name of the persisted widths (project metadata section [code]tryll_knowledge[/code]).
const PREFS_FEATURE := "Knowledge"
## Editor-session keys of the selection (survive a script reload).
const SESSION_STORE_KEY := "Tryll.Knowledge.SelectedStore"
const SESSION_RECORD_KEY := "Tryll.Knowledge.SelectedRecord"
## Name of the editor client service (design 7.8).
const EDITOR_CLIENT_SERVICE := "editor_client"
## Padding of the columns' content (unscaled px).
const CONTENT_PAD := 12.0
## Width of the field labels (unscaled px).
const FIELD_LABEL_WIDTH := 72.0
## Minimum height of the record Text field (unscaled px).
const TEXT_MIN_HEIGHT := 96.0
## Upper bound of Top K.
const TOP_K_MAX := 64

## Field defaults (Unity).
const DEFAULT_ENSURE_NAME := "npc.memory.nessa"
const DEFAULT_ENSURE_SCHEMA := "npc_memory"
const DEFAULT_TOP_K := 4
const DEFAULT_STORE_EXPORT_PATH := "memory/store.tmkb"
const DEFAULT_GAME_PATH := "memory/game.tmkb"
const DEFAULT_SAVE_ID := "slot-1"

## Dropdown choices.
const EMBED_CHOICES: PackedStringArray = ["Lazy", "Now"]
const COMPATIBILITY_CHOICES: PackedStringArray = ["Strict", "Allow schema drift"]

## Toolbar texts and tooltips.
const TITLE_TEXT := "Tryll Knowledge"
const TOOLBAR_NOTE := "live · session stores"
const REFRESH_TEXT := "Refresh"
const REFRESH_TOOLTIP := "Reload the session store list and the selected store's records. Knowledge never polls."
## Ensure store section.
const ENSURE_TITLE := "Ensure store"
const ENSURE_HINT := "Create the named store if it is missing. Schema must exist in the bundled catalog."
const ENSURE_NAME_TOOLTIP := "Store name, e.g. npc.memory.nessa"
const ENSURE_SCHEMA_TOOLTIP := "Catalog schema. Server validation stays authoritative."
const ENSURE_BUTTON := "Ensure"
const ENSURE_TOOLTIP := "Get-or-create this store in the current session."
## Session file section.
const SESSION_TITLE := "Session file"
const SESSION_HINT := "Save or load every store in this session. Paths are storage-root relative."
const GAME_PATH_TOOLTIP := "Storage-root-relative TMKB path, e.g. memory/game.tmkb"
const SAVE_ID_TOOLTIP := "Caller save_id stamped beside the snapshot."
const EMBED_TOOLTIP := "Required on load. Lazy rebuilds vectors on first use; Now embeds immediately."
const COMPATIBILITY_TOOLTIP := "Strict rejects schema mismatches. Allow schema drift imports with a warning."
const SAVE_BUTTON := "Save game memory"
const SAVE_TOOLTIP := "Write a session TMKB to the storage-root-relative path."
const LOAD_BUTTON := "Load game memory"
const LOAD_TOOLTIP := "Replace session stores from that path. Embed timing is required."
## Records column.
const TOP_K_TOOLTIP := "How many nearest records to return."
const RUN_QUERY_BUTTON := "Run query"
## Modify column.
const ADD_TITLE := "Add / update"
const ADD_HINT := "Empty Id lets the server generate one. Write upserts that text into the selected store."
const ID_TOOLTIP := "Record id. Leave empty to generate."
const TEXT_TOOLTIP := "Standalone memory sentence stored as the record text."
const WRITE_BUTTON := "Write"
const WRITE_TOOLTIP := "Upsert this id/text into the selected store."
const REMOVE_TITLE := "Remove"
const REMOVE_HINT := "Delete removes the selected record. Clear wipes every live record in the store."
const DELETE_BUTTON := "Delete selected"
const DELETE_TOOLTIP := "Delete the highlighted record. The store itself remains."
const CLEAR_BUTTON := "Clear store"
const CLEAR_TOOLTIP := "Delete every live record. Asks for confirmation."
const SNAPSHOT_TITLE := "Store snapshot"
const SNAPSHOT_HINT := "Export or import one store as a TMKB file. This is not the whole-session save on the left."
const HINT_NAME_TOOLTIP := "Suggested filename when the save dialog opens."
const EXPORT_BUTTON := "Export TMKB"
const EXPORT_TOOLTIP := "Download this store's snapshot to a .tmkb file."
const IMPORT_BUTTON := "Import TMKB"
const IMPORT_TOOLTIP := "Replace this store from a .tmkb file. Snapshot name must match."
## Clear confirmation.
const CLEAR_CONFIRM_TITLE := "Clear store"
const CLEAR_CONFIRM_MESSAGE := "Delete every live record in '%s'?"
const CLEAR_CONFIRM_OK := "Clear"
const CLEAR_CONFIRM_CANCEL := "Cancel"
## File pickers.
const EXPORT_DIALOG_TITLE := "Export TMKB"
const IMPORT_DIALOG_TITLE := "Import TMKB"
const TMKB_EXTENSION := "tmkb"

var _ctx: Object = null
var _session: RefCounted = null
var _state: State = State.new()
var _prompts: Object = null
var _refresh_in_flight: bool = false
var _listing: bool = false
var _open: bool = false
var _shut_down: bool = false
var _syncing: bool = false

var _ensure_name: String = DEFAULT_ENSURE_NAME
var _ensure_schema: String = DEFAULT_ENSURE_SCHEMA
var _query_text: String = ""
var _query_top_k: int = DEFAULT_TOP_K
var _upsert_id: String = ""
var _upsert_text: String = ""
var _store_export_path: String = DEFAULT_STORE_EXPORT_PATH
var _game_path: String = DEFAULT_GAME_PATH
var _save_id: String = DEFAULT_SAVE_ID
var _embed_timing: int = TryllEnums.MUTABLE_KB_EMBED_TIMING_LAZY
var _compatibility: int = TryllEnums.MUTABLE_KB_COMPATIBILITY_STRICT

var _toolbar: PanelContainer
var _title_label: Label
var _toolbar_note: Label
var _status_bar: StatusBar
var _refresh_button: Button
var _banner: Banner
var _outer_split: Split
var _inner_split: Split
var _left_pane: PanelContainer
var _right_pane: PanelContainer
var _store_list: VBoxContainer
var _record_list: VBoxContainer
var _stats_label: Label
var _records_head: PanelContainer
var _filter_mode_button: Button
var _query_mode_button: Button
var _filter_row: VBoxContainer
var _query_row: VBoxContainer
var _filter_field: LineEdit
var _query_field: LineEdit
var _top_k_field: SpinBox
var _ensure_name_field: LineEdit
var _ensure_schema_field: OptionButton
var _game_path_field: LineEdit
var _save_id_field: LineEdit
var _embed_field: OptionButton
var _compat_field: OptionButton
var _upsert_id_field: LineEdit
var _upsert_text_field: TextEdit
var _store_export_path_field: LineEdit
var _ensure_button: Button
var _save_button: Button
var _load_button: Button
var _run_query_button: Button
var _write_button: Button
var _delete_button: Button
var _clear_button: Button
var _export_button: Button
var _import_button: Button
var _sections: Array[PanelContainer] = []
var _section_titles: Array[Label] = []
var _hints: Array[Label] = []
var _field_labels: Array[Label] = []
var _pane_headers: Array[PanelContainer] = []


func _init() -> void:
	name = "KnowledgeDock"
	add_theme_constant_override(&"separation", 0)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Builds the dock for [param ctx] (the editor context; may be null in tests). Restores the selection of this editor
## session. Nothing connects until [method on_dock_opened].
func setup(ctx: Object) -> void:
	_ctx = ctx
	var prompts: Object = ctx.call(&"get_service", "prompts") if ctx != null else null
	_prompts = prompts if prompts != null else Prompts.new()
	_restore_persisted_selection()
	add_child(_build_toolbar())
	_banner = Banner.new()
	add_child(_banner)
	_inner_split = Split.new()
	_inner_split.setup(_build_center(), _build_right(), Split.FixedSide.SECOND,
		Contract.KNOWLEDGE_RECORDS_MIN_WIDTH, Contract.KNOWLEDGE_INSPECTOR_MIN_WIDTH,
		Contract.KNOWLEDGE_INSPECTOR_DEFAULT_WIDTH, _get_inspector_width, _set_inspector_width, _always_visible)
	_outer_split = Split.new()
	_outer_split.setup(_build_left(), _inner_split, Split.FixedSide.FIRST,
		Contract.KNOWLEDGE_STORE_MIN_WIDTH,
		Contract.KNOWLEDGE_RECORDS_MIN_WIDTH + Split.HANDLE_WIDTH + Contract.KNOWLEDGE_INSPECTOR_MIN_WIDTH,
		Contract.KNOWLEDGE_STORE_DEFAULT_WIDTH, _get_store_width, _set_store_width, _always_visible)
	add_child(_outer_split)
	_restyle()
	_refresh_chrome()
	_refresh_lists()


## The dock became visible: start the session unless it is already Ready.
func on_dock_opened() -> void:
	if _shut_down or _open:
		return
	_open = true
	_ensure_started()
	_refresh_chrome()


## The dock was hidden or closed: drop the calls in flight and stop the session (the server keeps running).
func on_dock_closed() -> void:
	if not _open:
		return
	_open = false
	_state.begin_refresh()
	_refresh_in_flight = false
	_listing = false
	if _session != null:
		_session.call(&"stop")
	_refresh_chrome()


## Plugin teardown: closes the dock for good.
func shutdown() -> void:
	on_dock_closed()
	_shut_down = true
	if _session != null:
		if _session.is_connected(&"state_changed", _on_session_state_changed):
			_session.disconnect(&"state_changed", _on_session_state_changed)
		if _session.is_connected(&"session_ready", _on_session_ready):
			_session.disconnect(&"session_ready", _on_session_ready)
	_session = null


# ── Actions (each a coroutine; awaiting one waits for its calls) ────────────

## Refresh: reload the store list, then the selected store's records and stats. Clears the warnings first.
func refresh() -> void:
	var client := _ready_client()
	if client == null or _refresh_in_flight:
		return
	_refresh_in_flight = true
	_listing = false
	var generation := _state.begin_refresh()
	_state.clear_warnings()
	_refresh_chrome()
	var reply: TryllReply = await client.call(&"enumerate_mutable_kbs")
	if not _alive_for(generation):
		return
	if not reply.is_ok():
		_refresh_in_flight = false
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	_state.apply_enumerate(reply.value if reply.value is Array else [])
	if not _state.selected_name.is_empty():
		_persist_selection()
	_listing = true
	_refresh_chrome()
	await _refresh_selected_list(generation)
	if not _alive_for(generation):
		return
	_listing = false
	_refresh_in_flight = false
	_refresh_chrome()
	_refresh_lists()


## Ensure: get or create the store named in the Ensure fields, select it and refresh.
func ensure_store() -> void:
	var client := _ready_client()
	if client == null:
		return
	var reply: TryllReply = await client.call(&"ensure_mutable_kb", _ensure_name, _ensure_schema)
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	var store := reply.value as TryllMutableKb
	_state.select_store(store.store_name if store != null else _ensure_name)
	_persist_selection()
	await refresh()


## Run query: dense retrieval on the selected store; the hits replace the list.
func run_query() -> void:
	var handle := await _require_selected()
	if handle == null:
		return
	_state.clear_warnings()
	var reply: TryllReply = await handle.query(_query_text, _query_top_k)
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	var hits: Array = reply.value if reply.value is Array else []
	_state.apply_query_hits(hits)
	if hits.is_empty():
		_state.add_warning(State.NO_MATCHING_RECORDS)
	_refresh_lists()


## Write: upsert the Id / Text fields into the selected store, then refresh.
func write_record() -> void:
	var handle := await _require_selected()
	if handle == null:
		return
	var reply: TryllReply = await handle.write([{"id": _upsert_id, "text": _upsert_text}])
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	if reply.value is Array:
		for entry: Variant in reply.value:
			if not entry is Dictionary:
				continue
			var result: Dictionary = entry
			if not bool(result.get("accepted", false)):
				var error_text := str(result.get("error", ""))
				_state.add_warning(State.WRITE_REJECTED if error_text.is_empty() else error_text)
			elif not str(result.get("id", "")).is_empty():
				_upsert_id = str(result.get("id", ""))
	await refresh()


## Delete selected: remove the highlighted record, then refresh (nothing without a selection).
func delete_selected() -> void:
	if _state.selected_record_id.is_empty():
		return
	var record_id := _state.selected_record_id
	var handle := await _require_selected()
	if handle == null:
		return
	var reply: TryllReply = await handle.delete_records(PackedStringArray([record_id]))
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	await refresh()


## Clear store: after the confirmation, delete every live record, then refresh.
func clear_store() -> void:
	var confirmed: bool = await _prompts.call(&"confirm", CLEAR_CONFIRM_TITLE,
		CLEAR_CONFIRM_MESSAGE % _state.selected_name, CLEAR_CONFIRM_OK, CLEAR_CONFIRM_CANCEL)
	if not State.is_destructive_clear_confirmed(confirmed) or _shut_down:
		return
	var handle := await _require_selected()
	if handle == null:
		return
	var reply: TryllReply = await handle.clear()
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	await refresh()


## Export TMKB: the selected store's snapshot bytes go to the file the save dialog picks; the Hint name becomes the
## chosen file name.
func export_store() -> void:
	var handle := await _require_selected()
	if handle == null:
		return
	var reply: TryllReply = await handle.export_snapshot()
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	var bytes: PackedByteArray = reply.value if reply.value is PackedByteArray else PackedByteArray()
	var destination := str(await _prompts.call(&"save_file", EXPORT_DIALOG_TITLE, "", _store_export_path.get_file(), TMKB_EXTENSION))
	if destination.is_empty() or _shut_down:
		return
	var written := TryllSnapshotUtil.write_file(destination, bytes)
	if written.is_ok():
		_store_export_path = destination.get_file()
	else:
		_state.add_warning(written.message)
	_refresh_lists()


## Import TMKB: replace the selected store from the file the open dialog picks (its name must match), then refresh.
func import_store() -> void:
	var handle := await _require_selected()
	if handle == null:
		return
	var source := str(await _prompts.call(&"open_file", IMPORT_DIALOG_TITLE, "", TMKB_EXTENSION))
	if source.is_empty() or _shut_down:
		return
	var read := TryllSnapshotUtil.read_file(source)
	if not read.is_ok():
		_state.add_warning(read.error.message)
	else:
		var bytes: PackedByteArray = read.value
		var decoded := TryllSnapshotUtil.decode_mutable_kb(bytes)
		if not decoded.is_ok():
			_state.add_warning(decoded.error.message)
		else:
			var reply: TryllReply = await handle.import_snapshot(bytes, _compatibility)
			if _shut_down:
				return
			if not reply.is_ok():
				_state.surface_error(reply.error, _warnings_of(reply.value))
				_refresh_chrome()
				_refresh_lists()
				return
			_state.add_warning(State.format_warning(TryllError.ok(), _warnings_of(reply.value)))
	await refresh()


## Save game memory: write every store of the session to the Path field.
func save_game_memory() -> void:
	var client := _ready_client()
	if client == null:
		return
	var path := _game_path
	var reply: TryllReply = await client.call(&"save_game_memory", path, _save_id)
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return
	var result: Dictionary = reply.value if reply.value is Dictionary else {}
	_state.add_warning("Saved %d stores at %d (path %s)." % [int(result.get("store_count", 0)), int(result.get("saved_at_ms", 0)), path])
	_refresh_lists()


## Load game memory: replace the session's stores from the Path field, then refresh.
func load_game_memory() -> void:
	var client := _ready_client()
	if client == null:
		return
	var reply: TryllReply = await client.call(&"load_game_memory", _game_path, _embed_timing, _compatibility)
	if _shut_down:
		return
	if not reply.is_ok():
		_state.surface_error(reply.error, _warnings_of(reply.value))
		_refresh_chrome()
		_refresh_lists()
		return
	_state.add_warning(State.format_warning(TryllError.ok(), _warnings_of(reply.value)))
	await refresh()


# ── Test hooks ──────────────────────────────────────────────────────────────

## The dock's session (tests).
func debug_session() -> RefCounted:
	return _session


## The dock's state (tests).
func debug_state() -> State:
	return _state


## True while a refresh or listing is in flight.
func debug_busy() -> bool:
	return _refresh_in_flight


## Presses Refresh as a click would (no-op while disabled). Awaitable.
func debug_refresh_for_tests() -> void:
	if not _refresh_button.disabled:
		await refresh()


## Fills the Ensure fields and presses Ensure. Awaitable.
func debug_ensure_for_tests(store_name: String, schema: String) -> void:
	_ensure_name = store_name
	_ensure_schema = schema
	_sync_fields()
	await ensure_store()


## Selects a store as a click would and waits for its records.
func debug_select_store_for_tests(store_name: String) -> void:
	_select_store(store_name)
	await _load_selected_store()


## Selects the visible record [param record_id] as a click would.
func debug_select_record_for_tests(record_id: String) -> void:
	for row: Dictionary in _state.visible_rows():
		if str(row["id"]) == record_id:
			_on_select_record(row)
			return


## Switches the browse mode as the Filter / Query buttons do.
func debug_set_mode_for_tests(mode: State.BrowseMode) -> void:
	_set_browse_mode(mode)


## Types [param text] into the Filter field.
func debug_set_filter_for_tests(text: String) -> void:
	_filter_field.text = text
	_on_filter_changed(text)


## Fills the Query fields and presses Run query. Awaitable.
func debug_query_for_tests(text: String, top_k: int) -> void:
	_query_text = text
	_query_top_k = maxi(1, top_k)
	_sync_fields()
	await run_query()


## Fills the Id / Text fields and presses Write. Awaitable.
func debug_write_for_tests(record_id: String, text: String) -> void:
	_upsert_id = record_id
	_upsert_text = text
	_sync_fields()
	await write_record()


## Presses Delete selected. Awaitable.
func debug_delete_for_tests() -> void:
	await delete_selected()


## Presses Clear store (the confirmation goes through the prompts service). Awaitable.
func debug_clear_for_tests() -> void:
	await clear_store()


## Sets the Hint name and presses Export TMKB. Awaitable.
func debug_export_for_tests(hint_name: String) -> void:
	_store_export_path = hint_name
	_sync_fields()
	await export_store()


## Presses Import TMKB. Awaitable.
func debug_import_for_tests() -> void:
	await import_store()


## Fills the Session file fields and presses Save game memory. Awaitable.
func debug_save_game_for_tests(path: String, save_id: String) -> void:
	_game_path = path
	_save_id = save_id
	_sync_fields()
	await save_game_memory()


## Fills the Session file fields and presses Load game memory. Awaitable.
func debug_load_game_for_tests(path: String, embed_timing: int, compatibility: int) -> void:
	_game_path = path
	_embed_timing = embed_timing
	_compatibility = compatibility
	_embed_field.select(1 if embed_timing == TryllEnums.MUTABLE_KB_EMBED_TIMING_NOW else 0)
	_compat_field.select(1 if compatibility == TryllEnums.MUTABLE_KB_COMPATIBILITY_ALLOW_SCHEMA_DRIFT else 0)
	_sync_fields()
	await load_game_memory()


## Presses the status bar's action button (Retry) as a click would.
func debug_click_status_action() -> void:
	_status_bar.debug_click_action_for_tests()


## Test snapshot (spec 05 0.6): [code]owner_phase, local_state, status_caption, status_action, banner_text, rows
## (store names), lease_held, list_generation[/code], plus [code]refresh_enabled, actions_enabled[/code] (button
## text -> enabled), [code]store_empty_text[/code] / [code]record_empty_text[/code] (the empty text shown, or
## [code]""[/code]), [code]stats_text, records[/code] (visible record ids), [code]selected_store, selected_record,
## mode, upsert_id, hint_name[/code] and [code]schema_choices[/code].
func debug_snapshot() -> Dictionary:
	var records := PackedStringArray()
	for row: Dictionary in _state.visible_rows():
		records.append(str(row["id"]))
	var actions := {}
	for button: Button in _action_buttons():
		actions[button.text] = not button.disabled
	var schemas := PackedStringArray()
	for index in _ensure_schema_field.item_count:
		schemas.append(_ensure_schema_field.get_item_text(index))
	return {
		"owner_phase": int(_session.get(&"owner_phase")) if _session != null else Status.OwnerPhase.IDLE,
		"local_state": Session.state_name(int(_session.get(&"current_state"))) if _session != null else "None",
		"status_caption": _status_bar.debug_caption(),
		"status_action": _status_bar.debug_action_text(),
		"banner_text": _banner.debug_text(),
		"rows": _state.store_names(),
		"lease_held": bool(_session.get(&"holds_lease")) if _session != null else false,
		"list_generation": _state.refresh_generation,
		"refresh_enabled": not _refresh_button.disabled,
		"actions_enabled": actions,
		"store_empty_text": _empty_text_of(_store_list),
		"record_empty_text": _empty_text_of(_record_list),
		"stats_text": _stats_label.text,
		"records": records,
		"selected_store": _state.selected_name,
		"selected_record": _state.selected_record_id,
		"mode": _state.mode,
		"upsert_id": _upsert_id,
		"hint_name": _store_export_path,
		"schema_choices": schemas,
	}


# ── Session ─────────────────────────────────────────────────────────────────

func _ensure_started() -> void:
	if _session != null and int(_session.get(&"current_state")) == Session.State.READY:
		return
	if _session == null:
		_session = _new_session()
		_session.connect(&"state_changed", _on_session_state_changed)
		_session.connect(&"session_ready", _on_session_ready)
	var state := int(_session.get(&"current_state"))
	if state == Session.State.IDLE or state == Session.State.ERROR:
		_session.call(&"start")


func _on_session_state_changed(_state_value: int, _status_text: String) -> void:
	_refresh_chrome()


func _on_session_ready() -> void:
	_refresh_chrome()


func _new_session() -> RefCounted:
	var host: Object = _ctx.call(&"get_service", EDITOR_CLIENT_SERVICE) if _ctx != null else null
	if host != null and host.has_method(&"new_session"):
		return host.call(&"new_session", false) as RefCounted
	return Session.new(_ctx as RefCounted, false)


func _is_ready() -> bool:
	return _session != null and int(_session.get(&"current_state")) == Session.State.READY


func _ready_client() -> Object:
	if not _is_ready():
		return null
	var client: Object = _session.get(&"client")
	if client == null or not is_instance_valid(client) or not bool(client.call(&"is_session_ready")):
		return null
	return client


func _alive_for(generation: int) -> bool:
	return not _shut_down and _state.is_current(generation)


# ── Store calls ─────────────────────────────────────────────────────────────

func _refresh_selected_list(generation: int) -> void:
	var client := _ready_client()
	if client == null or _state.selected_name.is_empty():
		return
	var store_name := _state.selected_name
	var ensured: TryllReply = await client.call(&"ensure_mutable_kb", store_name, _state.schema_of(store_name, _ensure_schema))
	if not _alive_for(generation):
		return
	if not ensured.is_ok():
		_state.surface_error(ensured.error)
		_refresh_lists()
		return
	var store := ensured.value as TryllMutableKb
	if store == null:
		return
	var listed: TryllReply = await store.list_records(0, State.LIST_LIMIT)
	if not _alive_for(generation):
		return
	if not listed.is_ok():
		_state.surface_error(listed.error)
		_refresh_lists()
		return
	var counted: TryllReply = await store.stats()
	if not _alive_for(generation):
		return
	if not counted.is_ok():
		_state.surface_error(counted.error)
		_refresh_lists()
		return
	_state.apply_list(listed.value, counted.value)


func _require_selected() -> TryllMutableKb:
	var client := _ready_client()
	if client == null or _state.selected_name.is_empty():
		return null
	var store_name := _state.selected_name
	var reply: TryllReply = await client.call(&"ensure_mutable_kb", store_name, _state.schema_of(store_name, _ensure_schema))
	if _shut_down:
		return null
	if not reply.is_ok():
		_state.surface_error(reply.error)
		_refresh_chrome()
		_refresh_lists()
		return null
	return reply.value as TryllMutableKb


func _load_selected_store() -> void:
	var generation := _state.begin_refresh()
	_refresh_in_flight = true
	_listing = true
	_refresh_chrome()
	await _refresh_selected_list(generation)
	if not _alive_for(generation):
		return
	_listing = false
	_refresh_in_flight = false
	_refresh_chrome()
	_refresh_lists()


static func _warnings_of(value: Variant) -> PackedStringArray:
	if value is Dictionary:
		var warnings: Variant = (value as Dictionary).get("warnings", PackedStringArray())
		if warnings is PackedStringArray:
			return warnings
		if warnings is Array:
			return PackedStringArray(warnings)
	return PackedStringArray()


# ── Selection ───────────────────────────────────────────────────────────────

func _select_store(store_name: String) -> void:
	_state.select_store(store_name)
	Prefs.session_set(SESSION_STORE_KEY, store_name)
	Prefs.session_set(SESSION_RECORD_KEY, "")
	_refresh_lists()


func _on_store_pressed(store_name: String) -> void:
	_select_store(store_name)
	_load_selected_store()


func _on_select_record(row: Dictionary) -> void:
	_state.selected_record_id = str(row["id"])
	Prefs.session_set(SESSION_RECORD_KEY, _state.selected_record_id)
	_upsert_id = str(row["id"])
	_upsert_text = str(row["text"])
	_sync_fields()
	_refresh_record_list()


func _persist_selection() -> void:
	Prefs.session_set(SESSION_STORE_KEY, _state.selected_name)


func _restore_persisted_selection() -> void:
	var store_name := str(Prefs.session_get(SESSION_STORE_KEY, ""))
	if not store_name.is_empty():
		_state.select_store(store_name)
	var record_id := str(Prefs.session_get(SESSION_RECORD_KEY, ""))
	if not record_id.is_empty():
		_state.selected_record_id = record_id


func _set_browse_mode(mode: State.BrowseMode) -> void:
	_state.set_mode(mode)
	_refresh_record_list()
	_refresh_mode_chrome()


# ── Chrome ──────────────────────────────────────────────────────────────────

func _refresh_chrome() -> void:
	if _refresh_button == null:
		return
	var session_ready := _is_ready()
	_refresh_button.disabled = not (session_ready and not _refresh_in_flight)
	for button: Button in _action_buttons():
		button.disabled = not session_ready
	var owner: Status.OwnerPhase = Status.OwnerPhase.IDLE
	var detail := ""
	if _session != null:
		owner = _session.get(&"owner_phase")
		detail = str(_session.get(&"owner_detail"))
	var local: Status.PanelOperation = Status.PanelOperation.NONE
	if _refresh_in_flight:
		local = Status.PanelOperation.LISTING if _listing else Status.PanelOperation.REFRESHING
	var presentation := Status.compose(owner, detail, local, Status.EditorPanel.KNOWLEDGE)
	var retry := int(presentation["action"]) == Status.ActionIntent.RETRY
	_status_bar.bind(presentation, _ensure_started if retry else Callable())
	_refresh_banner()


func _refresh_banner() -> void:
	_banner.bind(_state.banner_text(), Status.Severity.WARNING)


func _refresh_lists() -> void:
	if _store_list == null:
		return
	_refresh_store_list()
	_refresh_record_list()
	_refresh_mode_chrome()
	_refresh_banner()
	_sync_fields()


func _refresh_mode_chrome() -> void:
	var filter_mode := _state.mode == State.BrowseMode.FILTER
	_filter_row.visible = filter_mode
	_query_row.visible = not filter_mode
	_style_selectable(_filter_mode_button, filter_mode, true)
	_style_selectable(_query_mode_button, not filter_mode, true)


func _refresh_store_list() -> void:
	_clear_children(_store_list)
	if _state.stores.is_empty():
		_store_list.add_child(_centered_empty(State.NO_STORES))
		return
	var index := 0
	for store: Dictionary in _state.stores:
		var store_name := str(store.get("name", ""))
		var button := _list_button(State.store_label(store), store_name == _state.selected_name)
		button.name = "Store%d" % index
		button.set_meta(&"store_name", store_name)
		button.pressed.connect(_on_store_pressed.bind(store_name))
		_store_list.add_child(_list_margin(button, 6.0))
		index += 1


func _refresh_record_list() -> void:
	_clear_children(_record_list)
	_stats_label.text = _state.stats_text()
	var rows := _state.visible_rows()
	if rows.is_empty():
		_record_list.add_child(_centered_empty(_state.records_empty_text()))
		return
	var index := 0
	for row: Dictionary in rows:
		var button := _list_button(State.record_label(row), str(row["id"]) == _state.selected_record_id)
		button.name = "Record%d" % index
		button.set_meta(&"record_id", str(row["id"]))
		button.pressed.connect(_on_select_record.bind(row))
		_record_list.add_child(_list_margin(button, CONTENT_PAD))
		index += 1


func _sync_fields() -> void:
	if _upsert_id_field == null:
		return
	_syncing = true
	_set_line(_upsert_id_field, _upsert_id)
	if _upsert_text_field.text != _upsert_text:
		_upsert_text_field.text = _upsert_text
	_set_line(_ensure_name_field, _ensure_name)
	_select_schema(_ensure_schema)
	_set_line(_game_path_field, _game_path)
	_set_line(_save_id_field, _save_id)
	_set_line(_store_export_path_field, _store_export_path)
	_set_line(_filter_field, _state.filter)
	_set_line(_query_field, _query_text)
	_top_k_field.set_value_no_signal(_query_top_k)
	_syncing = false


func _action_buttons() -> Array[Button]:
	var buttons: Array[Button] = []
	for button: Button in [_ensure_button, _save_button, _load_button, _run_query_button, _write_button,
			_delete_button, _clear_button, _export_button, _import_button]:
		if button != null:
			buttons.append(button)
	return buttons


func _on_host_colors_changed() -> void:
	if _refresh_button == null:
		return
	_restyle()
	_refresh_chrome()
	_refresh_lists()


# ── Field events ────────────────────────────────────────────────────────────

func _on_filter_changed(text: String) -> void:
	if _syncing:
		return
	_state.filter = text
	_refresh_record_list()


func _on_top_k_changed(value: float) -> void:
	if _syncing:
		return
	_query_top_k = maxi(1, int(value))


func _on_upsert_text_changed() -> void:
	if _syncing:
		return
	_upsert_text = _upsert_text_field.text


func _on_schema_selected(index: int) -> void:
	_ensure_schema = _ensure_schema_field.get_item_text(index)


func _on_embed_selected(index: int) -> void:
	_embed_timing = TryllEnums.MUTABLE_KB_EMBED_TIMING_NOW if index == 1 else TryllEnums.MUTABLE_KB_EMBED_TIMING_LAZY


func _on_compat_selected(index: int) -> void:
	_compatibility = TryllEnums.MUTABLE_KB_COMPATIBILITY_ALLOW_SCHEMA_DRIFT if index == 1 else TryllEnums.MUTABLE_KB_COMPATIBILITY_STRICT


func _set_field(field: StringName, value: String) -> void:
	if _syncing:
		return
	set(field, value)


# ── Layout ──────────────────────────────────────────────────────────────────

func _build_toolbar() -> PanelContainer:
	_toolbar = PanelContainer.new()
	_toolbar.name = "Toolbar"
	var row := HBoxContainer.new()
	_toolbar.add_child(row)
	_title_label = Label.new()
	_title_label.text = TITLE_TEXT
	row.add_child(_title_label)
	_toolbar_note = Label.new()
	_toolbar_note.text = TOOLBAR_NOTE
	row.add_child(_toolbar_note)
	_status_bar = StatusBar.new()
	_status_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_status_bar)
	_refresh_button = Button.new()
	_refresh_button.name = Contract.NAME_REFRESH
	_refresh_button.text = REFRESH_TEXT
	_refresh_button.tooltip_text = REFRESH_TOOLTIP
	_refresh_button.pressed.connect(refresh)
	row.add_child(_refresh_button)
	return _toolbar


func _build_left() -> PanelContainer:
	_left_pane = PanelContainer.new()
	_left_pane.name = "Stores"
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 0)
	_left_pane.add_child(column)
	column.add_child(_pane_header("Stores"))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_store_list = VBoxContainer.new()
	_store_list.name = "StoreList"
	_store_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_store_list)
	column.add_child(scroll)

	var ensure := _section(ENSURE_TITLE)
	ensure.add_child(_hint(ENSURE_HINT))
	_ensure_name_field = _labeled_line(ensure, "Name", _ensure_name, &"_ensure_name", ENSURE_NAME_TOOLTIP)
	_ensure_schema_field = _labeled_option(ensure, "Schema", _schema_choices(), ENSURE_SCHEMA_TOOLTIP)
	_ensure_schema_field.item_selected.connect(_on_schema_selected)
	_ensure_button = _action_button(ensure, ENSURE_BUTTON, ENSURE_TOOLTIP, ensure_store)
	column.add_child(ensure.get_parent())

	var session := _section(SESSION_TITLE)
	session.add_child(_hint(SESSION_HINT))
	_game_path_field = _labeled_line(session, "Path", _game_path, &"_game_path", GAME_PATH_TOOLTIP)
	_save_id_field = _labeled_line(session, "Save id", _save_id, &"_save_id", SAVE_ID_TOOLTIP)
	_embed_field = _labeled_option(session, "Embed timing", EMBED_CHOICES, EMBED_TOOLTIP)
	_embed_field.select(1 if _embed_timing == TryllEnums.MUTABLE_KB_EMBED_TIMING_NOW else 0)
	_embed_field.item_selected.connect(_on_embed_selected)
	_compat_field = _labeled_option(session, "Compatibility", COMPATIBILITY_CHOICES, COMPATIBILITY_TOOLTIP)
	_compat_field.select(1 if _compatibility == TryllEnums.MUTABLE_KB_COMPATIBILITY_ALLOW_SCHEMA_DRIFT else 0)
	_compat_field.item_selected.connect(_on_compat_selected)
	var buttons := HBoxContainer.new()
	session.add_child(buttons)
	_save_button = _action_button(buttons, SAVE_BUTTON, SAVE_TOOLTIP, save_game_memory)
	_save_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_load_button = _action_button(buttons, LOAD_BUTTON, LOAD_TOOLTIP, load_game_memory)
	_load_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var footer := session.get_parent() as PanelContainer
	column.add_child(footer)
	return _left_pane


func _build_center() -> VBoxContainer:
	var column := VBoxContainer.new()
	column.name = "Records"
	column.add_theme_constant_override(&"separation", 0)
	_records_head = PanelContainer.new()
	var head := VBoxContainer.new()
	head.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	_records_head.add_child(head)
	_stats_label = Label.new()
	_stats_label.name = "Stats"
	_stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(_stats_label)

	var modes := HBoxContainer.new()
	_filter_mode_button = Button.new()
	_filter_mode_button.name = "FilterMode"
	_filter_mode_button.text = "Filter"
	_filter_mode_button.tooltip_text = Contract.KNOWLEDGE_FILTER_HINT
	_filter_mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_mode_button.pressed.connect(_set_browse_mode.bind(State.BrowseMode.FILTER))
	modes.add_child(_filter_mode_button)
	_query_mode_button = Button.new()
	_query_mode_button.name = "QueryMode"
	_query_mode_button.text = "Query"
	_query_mode_button.tooltip_text = Contract.KNOWLEDGE_QUERY_HINT
	_query_mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_query_mode_button.pressed.connect(_set_browse_mode.bind(State.BrowseMode.QUERY))
	modes.add_child(_query_mode_button)
	head.add_child(modes)

	_filter_row = VBoxContainer.new()
	_filter_row.name = "FilterRow"
	_filter_field = _labeled_line(_filter_row, "Filter", _state.filter, &"", Contract.KNOWLEDGE_FILTER_HINT)
	_filter_field.text_changed.connect(_on_filter_changed)
	_filter_row.add_child(_hint(Contract.KNOWLEDGE_FILTER_HINT))
	head.add_child(_filter_row)

	_query_row = VBoxContainer.new()
	_query_row.name = "QueryRow"
	_query_field = _labeled_line(_query_row, "Query", _query_text, &"_query_text", Contract.KNOWLEDGE_QUERY_HINT)
	var top_k_row := HBoxContainer.new()
	top_k_row.add_child(_field_label("Top K", TOP_K_TOOLTIP))
	_top_k_field = SpinBox.new()
	_top_k_field.name = "TopK"
	_top_k_field.min_value = 1
	_top_k_field.max_value = TOP_K_MAX
	_top_k_field.step = 1
	_top_k_field.rounded = true
	_top_k_field.value = _query_top_k
	_top_k_field.tooltip_text = TOP_K_TOOLTIP
	_top_k_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_top_k_field.value_changed.connect(_on_top_k_changed)
	top_k_row.add_child(_top_k_field)
	_query_row.add_child(top_k_row)
	_run_query_button = _action_button(_query_row, RUN_QUERY_BUTTON, Contract.KNOWLEDGE_QUERY_HINT, run_query)
	_query_row.add_child(_hint(Contract.KNOWLEDGE_QUERY_HINT))
	head.add_child(_query_row)
	column.add_child(_records_head)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_record_list = VBoxContainer.new()
	_record_list.name = "RecordList"
	_record_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_record_list)
	column.add_child(scroll)
	return column


func _build_right() -> PanelContainer:
	_right_pane = PanelContainer.new()
	_right_pane.name = "Modify"
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 0)
	_right_pane.add_child(column)
	column.add_child(_pane_header("Modify"))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override(&"separation", 0)
	scroll.add_child(content)
	column.add_child(scroll)

	var intro := MarginContainer.new()
	intro.name = "Intro"
	intro.add_child(_hint(Contract.KNOWLEDGE_SELECT_RECORD))
	content.add_child(intro)

	var add := _section(ADD_TITLE)
	add.add_child(_hint(ADD_HINT))
	_upsert_id_field = _labeled_line(add, "Id", _upsert_id, &"_upsert_id", ID_TOOLTIP)
	var text_row := HBoxContainer.new()
	var text_label := _field_label("Text", TEXT_TOOLTIP)
	text_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	text_row.add_child(text_label)
	_upsert_text_field = TextEdit.new()
	_upsert_text_field.name = "Text"
	_upsert_text_field.text = _upsert_text
	_upsert_text_field.tooltip_text = TEXT_TOOLTIP
	_upsert_text_field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_upsert_text_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_upsert_text_field.text_changed.connect(_on_upsert_text_changed)
	text_row.add_child(_upsert_text_field)
	add.add_child(text_row)
	_write_button = _action_button(add, WRITE_BUTTON, WRITE_TOOLTIP, write_record)
	content.add_child(add.get_parent())

	var remove := _section(REMOVE_TITLE)
	remove.add_child(_hint(REMOVE_HINT))
	_delete_button = _action_button(remove, DELETE_BUTTON, DELETE_TOOLTIP, delete_selected)
	_clear_button = _action_button(remove, CLEAR_BUTTON, CLEAR_TOOLTIP, clear_store)
	content.add_child(remove.get_parent())

	var snapshot := _section(SNAPSHOT_TITLE)
	snapshot.add_child(_hint(SNAPSHOT_HINT))
	_store_export_path_field = _labeled_line(snapshot, "Hint name", _store_export_path, &"_store_export_path", HINT_NAME_TOOLTIP)
	var io := HBoxContainer.new()
	snapshot.add_child(io)
	_export_button = _action_button(io, EXPORT_BUTTON, EXPORT_TOOLTIP, export_store)
	_export_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_import_button = _action_button(io, IMPORT_BUTTON, IMPORT_TOOLTIP, import_store)
	_import_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(snapshot.get_parent())
	return _right_pane


## A section (padding 12/12, bottom hairline, UPPERCASE 10 px bold dim title). Returns the body [VBoxContainer]; its
## parent is the section panel.
func _section(title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.name = title.to_pascal_case().replace("/", "")
	var body := VBoxContainer.new()
	body.name = "Body"
	panel.add_child(body)
	var heading := Label.new()
	heading.name = "Title"
	heading.text = title.to_upper()
	body.add_child(heading)
	_sections.append(panel)
	_section_titles.append(heading)
	return body


func _pane_header(text: String) -> PanelContainer:
	var header := TryllTheme.panel_header(text)
	_pane_headers.append(header)
	return header


func _hint(text: String) -> Label:
	var label := TryllTheme.muted(text)
	label.name = "Hint"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hints.append(label)
	return label


func _field_label(text: String, tooltip: String) -> Label:
	var label := Label.new()
	label.text = text
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.clip_text = true
	_field_labels.append(label)
	return label


## A [code]label | LineEdit[/code] row added to [param parent]. When [param member] is not empty, edits write that
## member of the dock.
func _labeled_line(parent: Control, label_text: String, value: String, member: StringName, tooltip: String) -> LineEdit:
	var row := HBoxContainer.new()
	row.add_child(_field_label(label_text, tooltip))
	var field := LineEdit.new()
	field.name = label_text.to_pascal_case()
	field.text = value
	field.tooltip_text = tooltip
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not member.is_empty():
		field.text_changed.connect(func(new_text: String) -> void: _set_field(member, new_text))
	row.add_child(field)
	parent.add_child(row)
	return field


func _labeled_option(parent: Control, label_text: String, choices: PackedStringArray, tooltip: String) -> OptionButton:
	var row := HBoxContainer.new()
	row.add_child(_field_label(label_text, tooltip))
	var field := OptionButton.new()
	field.name = label_text.to_pascal_case()
	field.tooltip_text = tooltip
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.clip_text = true
	for choice: String in choices:
		field.add_item(choice)
	row.add_child(field)
	parent.add_child(row)
	return field


func _action_button(parent: Control, text: String, tooltip: String, action: Callable) -> Button:
	var button := Button.new()
	button.name = text.to_pascal_case().replace("/", "")
	button.text = text
	button.tooltip_text = tooltip
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _list_button(text: String, selected: bool) -> Button:
	var button := Button.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_selectable(button, selected, false)
	return button


func _list_margin(button: Button, side: float) -> MarginContainer:
	var box := MarginContainer.new()
	box.add_theme_constant_override(&"margin_left", TryllTheme.pxi(side))
	box.add_theme_constant_override(&"margin_right", TryllTheme.pxi(side))
	box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(4.0))
	box.add_child(button)
	return box


func _centered_empty(text: String) -> MarginContainer:
	var box := MarginContainer.new()
	box.name = "Empty"
	box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(24.0))
	box.add_theme_constant_override(&"margin_left", TryllTheme.pxi(CONTENT_PAD))
	box.add_theme_constant_override(&"margin_right", TryllTheme.pxi(CONTENT_PAD))
	var label := Label.new()
	label.name = "Label"
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, TryllTheme.faint())
	box.add_child(label)
	return box


## Selected fill (SelBub) for a list or mode button; [param bold_when_on] also sets the bold font (mode buttons).
func _style_selectable(button: Button, selected: bool, bold_when_on: bool) -> void:
	if selected:
		TryllTheme.style_button(button, TryllTheme.sel_bub(), TryllTheme.sel_bub(), TryllTheme.txt(), Color(0, 0, 0, 0),
			TryllTheme.RADIUS_CARD, Vector4(6, 3, 6, 3))
	else:
		for style: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus"]:
			button.remove_theme_stylebox_override(style)
		for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color", &"font_hover_pressed_color"]:
			button.remove_theme_color_override(state)
	var font := TryllTheme.bold_font() if bold_when_on and selected else null
	if font != null:
		button.add_theme_font_override(&"font", font)
	else:
		button.remove_theme_font_override(&"font")


func _restyle() -> void:
	_toolbar.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(8, 5, 8, 5)))
	TryllTheme.style_label(_title_label, TryllTheme.txt(), 0.0, true)
	TryllTheme.style_label(_toolbar_note, TryllTheme.dim(), 11.0)
	(_toolbar.get_child(0) as HBoxContainer).add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	var left_box := TryllTheme.flat_box(TryllTheme.panel_tint())
	left_box.border_color = TryllTheme.hairline()
	left_box.border_width_right = TryllTheme.pxi(1.0)
	_left_pane.add_theme_stylebox_override(&"panel", left_box)
	var right_box := TryllTheme.flat_box(TryllTheme.panel_tint())
	right_box.border_color = TryllTheme.hairline()
	right_box.border_width_left = TryllTheme.pxi(1.0)
	_right_pane.add_theme_stylebox_override(&"panel", right_box)
	_records_head.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(),
		Vector4(CONTENT_PAD, 6, CONTENT_PAD, 6)))
	TryllTheme.style_label(_stats_label, TryllTheme.dim(), 11.0)
	for panel: PanelContainer in _sections:
		var box := TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(CONTENT_PAD, 12, CONTENT_PAD, 12))
		panel.add_theme_stylebox_override(&"panel", box)
		(panel.get_child(0) as VBoxContainer).add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	for heading: Label in _section_titles:
		TryllTheme.style_label(heading, TryllTheme.dim(), 10.0, true)
	for header: PanelContainer in _pane_headers:
		header.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(),
			Vector4(CONTENT_PAD, 7, CONTENT_PAD, 7)))
		TryllTheme.style_label(header.get_node(^"Label") as Label, TryllTheme.dim(), 10.0, true)
	for hint: Label in _hints:
		TryllTheme.style_label(hint, TryllTheme.faint(), 11.0)
	for label: Label in _field_labels:
		label.custom_minimum_size = Vector2(TryllTheme.px(FIELD_LABEL_WIDTH), 0.0)
	_upsert_text_field.custom_minimum_size = Vector2(0.0, TryllTheme.px(TEXT_MIN_HEIGHT))
	var intro := _right_pane.find_child("Intro", true, false) as MarginContainer
	if intro != null:
		intro.add_theme_constant_override(&"margin_left", TryllTheme.pxi(CONTENT_PAD))
		intro.add_theme_constant_override(&"margin_right", TryllTheme.pxi(CONTENT_PAD))
		intro.add_theme_constant_override(&"margin_top", TryllTheme.pxi(12.0))


# ── Small helpers ───────────────────────────────────────────────────────────

func _get_store_width() -> float:
	return Prefs.project_width(PREFS_FEATURE, "StoreWidth", Contract.KNOWLEDGE_STORE_DEFAULT_WIDTH, Contract.KNOWLEDGE_STORE_MIN_WIDTH)


func _set_store_width(width: float) -> void:
	Prefs.set_project_width(PREFS_FEATURE, "StoreWidth", width, Contract.KNOWLEDGE_STORE_MIN_WIDTH)


func _get_inspector_width() -> float:
	return Prefs.project_width(PREFS_FEATURE, "InspectorWidth", Contract.KNOWLEDGE_INSPECTOR_DEFAULT_WIDTH, Contract.KNOWLEDGE_INSPECTOR_MIN_WIDTH)


func _set_inspector_width(width: float) -> void:
	Prefs.set_project_width(PREFS_FEATURE, "InspectorWidth", width, Contract.KNOWLEDGE_INSPECTOR_MIN_WIDTH)


func _always_visible() -> bool:
	return true


## Schema names from the bundled catalog of the server this project launches; [code]npc_memory[/code] when it lists
## none.
func _schema_choices() -> PackedStringArray:
	var names := SchemaCatalog.load_bundled().names.duplicate()
	if names.is_empty():
		names.append(DEFAULT_ENSURE_SCHEMA)
	return names


func _select_schema(schema: String) -> void:
	for index in _ensure_schema_field.item_count:
		if _ensure_schema_field.get_item_text(index) == schema:
			_ensure_schema_field.select(index)
			return
	if schema.is_empty():
		return
	# A value that is not a catalog name (Unity inserts it first): keep it selectable.
	var names := PackedStringArray([schema])
	for index in _ensure_schema_field.item_count:
		names.append(_ensure_schema_field.get_item_text(index))
	_ensure_schema_field.clear()
	for choice: String in names:
		_ensure_schema_field.add_item(choice)
	_ensure_schema_field.select(0)


static func _set_line(field: LineEdit, value: String) -> void:
	if field.text != value:
		field.text = value


static func _clear_children(parent: Node) -> void:
	for child: Node in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


static func _empty_text_of(list: VBoxContainer) -> String:
	if list.get_child_count() == 1 and list.get_child(0).name == &"Empty":
		return (list.get_child(0).get_node(^"Label") as Label).text
	return ""
