# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Control
## Content of the [code]Tryll Models[/code] dock: browse the server's model catalog, download, load, unload and
## delete models, and register them for the project (spec 05 section 2, Unity [code]TryllModelManagerWindow[/code]).
##
## Layout, top to bottom: the toolbar (bold [code]Tryll Model Manager[/code], Dim [code]live · server-backed[/code],
## the status bar, the server-mode badge, the downloads button [code]⤓[/code] with its active-count badge,
## [code]Download all[/code], [code]Import Lingotion voice…[/code] (only when Lingotion is enabled in the settings)
## and [code]Refresh[/code]), the banner, then nested inspector splits: filters (fixed first, min 250) | list
## (min 340) | properties (fixed second, min 280, default 360). Both widths persist per user and project
## ([code]ModelManager/FilterWidth[/code], [code]ModelManager/PropsWidth[/code]). The downloads popover floats
## top-right above the body.
## [br][br]
## Behaviour (spec 05 2.2): opening the dock starts an editor session with the registered-model guard off;
## when it is ready the dock hooks the shared client's model events and lists. [code]Refresh[/code] lists when
## Ready, else (re)connects. Each list has a generation number and stale replies are dropped; success rebuilds the
## rows ([code]Rows.build_rows[/code] then [code]Rows.apply_jobs[/code], so queued downloads stay Downloading),
## applies the manifest, registers newly imported Lingotion voices, keeps the selection by name, refreshes the
## Lingotion status and, on the first list per connect, offers to download missing registered models. Every
## action needs a connection and otherwise shows the banner [code]Not connected[/code]. Every confirm, notify and
## file picker goes through the [code]prompts[/code] service. Manifest writes go through
## [code]tryll_manifest_ops.gd[/code]; after each write the dock tells the editor file system
## ([code]update_file[/code]), and registration changes and deletes call the [code]model_guard[/code] service's
## [code]invalidate()[/code], as Unity does.
## [br][br]
## [method debug_snapshot] and the [code]debug_*_for_tests[/code] methods drive the dock in tests; stable node
## names come from the UI contract ([code]tryll-refresh[/code], [code]tryll-model-row[/code], the status bar and
## banner names).

const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")
const P := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")
const Rows := preload("res://addons/tryll/editor/models/logic/tryll_model_rows.gd")
const Jobs := preload("res://addons/tryll/editor/models/logic/tryll_download_jobs.gd")
const Ops := preload("res://addons/tryll/editor/models/logic/tryll_manifest_ops.gd")
const CatalogFile := preload("res://addons/tryll/editor/graph_logic/tryll_model_catalog_file.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const Prefs := preload("res://addons/tryll/editor/core/tryll_editor_prefs.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const StatusBar := preload("res://addons/tryll/editor/ui/tryll_status_bar.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const ModeBadge := preload("res://addons/tryll/editor/ui/tryll_server_mode_badge.gd")
const Split := preload("res://addons/tryll/editor/ui/tryll_inspector_split.gd")
const FiltersView := preload("res://addons/tryll/editor/models/view/tryll_model_filters_view.gd")
const ListView := preload("res://addons/tryll/editor/models/view/tryll_model_list_view.gd")
const PropertiesView := preload("res://addons/tryll/editor/models/view/tryll_model_properties_view.gd")
const Popover := preload("res://addons/tryll/editor/models/view/tryll_downloads_popover.gd")

## Prefs feature name (project metadata section [code]tryll_model_manager[/code]).
const PREFS_FEATURE := "ModelManager"
## Prefs key of the filters column width.
const PREF_FILTER_WIDTH := "FilterWidth"
## Prefs key of the properties column width.
const PREF_PROPS_WIDTH := "PropsWidth"
## Minimum width of the status bar in the toolbar (unscaled pixels), so its caption stays readable.
const STATUS_MIN_WIDTH := 170.0
## Node name of the downloads button.
const NAME_DOWNLOADS := "Downloads"
## Node name of the downloads count badge.
const NAME_DOWNLOADS_BADGE := "DownloadsBadge"
## Node name of the Download all button.
const NAME_DOWNLOAD_ALL := "DownloadAll"
## Node name of the Lingotion import button.
const NAME_LINGOTION := "ImportLingotion"

var _ctx: Object = null
var _session: Session = null
var _hooked_client: Object = null
var _rows: Array[Rows.Row] = []
var _filters: Rows.Filters = Rows.Filters.new()
var _jobs: Jobs = Jobs.new()
var _ops: Ops = Ops.new()
var _selected_name: String = ""
var _listing: bool = false
var _list_generation: int = 0
## Bumped by every connect and stop: a coroutine that awaited a prompt gives up when it changed.
var _session_epoch: int = 0
var _operational_error: String = ""
var _missing_checked: bool = false
var _lingotion_status: Variant = null
var _lingotion_importing: bool = false
var _lingotion_generation: int = 0
var _open: bool = false
var _local_prompts: Prompts = null
var _filter_width: float = Contract.MODEL_FILTER_DEFAULT_WIDTH
var _props_width: float = Contract.MODEL_PROPS_DEFAULT_WIDTH

var _column: VBoxContainer
var _toolbar: PanelContainer
var _title: Label
var _note: Label
var _status_bar: StatusBar
var _badge: ModeBadge
var _downloads_button: Button
var _downloads_badge: Label
var _download_all: Button
var _lingotion_button: Button
var _refresh: Button
var _banner: Banner
var _outer_split: Split
var _inner_split: Split
var _filters_view: FiltersView
var _list_view: ListView
var _properties_view: PropertiesView
var _popover: Popover


func _init() -> void:
	name = "ModelManager"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_filter_width = Prefs.project_width(PREFS_FEATURE, PREF_FILTER_WIDTH, Contract.MODEL_FILTER_DEFAULT_WIDTH, Contract.MODEL_FILTER_MIN_WIDTH)
	_props_width = Prefs.project_width(PREFS_FEATURE, PREF_PROPS_WIDTH, Contract.MODEL_PROPS_DEFAULT_WIDTH, Contract.MODEL_PROPS_MIN_WIDTH)
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_column.add_theme_constant_override(&"separation", 0)
	add_child(_column)
	_column.add_child(_build_toolbar())
	_banner = Banner.new()
	_column.add_child(_banner)
	_column.add_child(_build_body())
	_popover = Popover.new()
	_popover.clear_requested.connect(_on_clear_downloads)
	add_child(_popover)
	_restyle()
	_refresh_all()
	_refresh_downloads()
	_refresh_status()


## Binds the editor context (services [code]editor_client[/code], [code]prompts[/code], [code]model_guard[/code]).
func setup(ctx: Object) -> void:
	_ctx = ctx


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	if not ProjectSettings.settings_changed.is_connected(_on_project_settings_changed):
		ProjectSettings.settings_changed.connect(_on_project_settings_changed)
	_restyle()
	_update_lingotion_button()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)
	if ProjectSettings.settings_changed.is_connected(_on_project_settings_changed):
		ProjectSettings.settings_changed.disconnect(_on_project_settings_changed)


## Dock became visible: starts the session (Unity starts it when the window opens).
func on_dock_opened() -> void:
	_open = true
	if _session == null or _session.is_idle():
		connect_session()


## Dock was closed: stops the session (the server keeps running for other docks).
func on_dock_closed() -> void:
	_open = false
	stop_session()


## Plugin teardown: stops the session.
func shutdown() -> void:
	_open = false
	stop_session()


## True between [method on_dock_opened] and [method on_dock_closed].
func is_open() -> bool:
	return _open


# ── Session ─────────────────────────────────────────────────────────────────

## Starts (or restarts) the editor session; the status bar's Retry and Refresh outside Ready come here.
func connect_session() -> void:
	_session_epoch += 1
	_missing_checked = false
	_operational_error = ""
	if _session == null:
		_session = _new_session()
		_session.state_changed.connect(_on_session_state_changed)
		_session.session_ready.connect(_on_session_ready)
	_hook_client(_session.client)
	_session.start()
	_hook_client(_session.client)
	_refresh_status()


## Stops the session, unhooks the client and drops any list in flight. Every queued or active download job fails
## with [code]Not connected[/code]: the dock no longer hears its progress or completion (the last lease's release
## drains it before anyone could), so a reopen lists the server's real state and a new Download is accepted.
func stop_session() -> void:
	_session_epoch += 1
	_unhook_client()
	_end_unfinished_jobs()
	if _session != null:
		if _session.state_changed.is_connected(_on_session_state_changed):
			_session.state_changed.disconnect(_on_session_state_changed)
		if _session.session_ready.is_connected(_on_session_ready):
			_session.session_ready.disconnect(_on_session_ready)
		_session.stop()
		_session = null
	_listing = false
	_list_generation += 1
	_refresh_status()


## Fails every queued or active download job (and puts its row back to Absent). Called once the client is unhooked.
func _end_unfinished_jobs() -> void:
	var ended := false
	for job: Jobs.Job in _jobs.jobs.duplicate():
		if job.phase == Jobs.QUEUED or job.phase == Jobs.ACTIVE:
			_jobs.apply_complete(job.name, false, P.NOT_CONNECTED)
			Rows.mark_download_complete(_rows, job.name, false)
			ended = true
	if ended:
		_refresh_downloads()
		_refresh_all()


## Refresh: lists when the session is Ready, (re)connects when there is no session or it is Idle or in Error.
func reload_models() -> void:
	if _session != null and _session.is_ready():
		_load_models()
	elif _session == null or _session.is_idle() or _session.current_state == Session.State.ERROR:
		connect_session()


func _new_session() -> Session:
	var host := _service("editor_client")
	if host != null and host.has_method(&"new_session"):
		var made := host.call(&"new_session", false) as Session
		if made != null:
			return made
	return Session.new(_ctx as RefCounted, false)


func _on_session_state_changed(state: int, status_text: String) -> void:
	if state == Session.State.ERROR:
		_operational_error = status_text
	if _session != null:
		_hook_client(_session.client)
	_refresh_status()


func _on_session_ready() -> void:
	if _session != null:
		_hook_client(_session.client)
	_load_models()


func _hook_client(client: Object) -> void:
	if client == null or not is_instance_valid(client) or is_same(client, _hooked_client):
		return
	_unhook_client()
	client.connect(&"error", _on_client_error)
	client.connect(&"download_progress", _on_download_progress)
	client.connect(&"download_complete", _on_download_complete)
	client.connect(&"load_model_complete", _on_load_complete)
	client.connect(&"unload_model_complete", _on_unload_complete)
	client.connect(&"delete_model_complete", _on_delete_complete)
	_hooked_client = client


func _unhook_client() -> void:
	var client := _hooked_client
	_hooked_client = null
	if client == null or not is_instance_valid(client):
		return
	for pair: Array in [
			[&"error", _on_client_error], [&"download_progress", _on_download_progress],
			[&"download_complete", _on_download_complete], [&"load_model_complete", _on_load_complete],
			[&"unload_model_complete", _on_unload_complete], [&"delete_model_complete", _on_delete_complete]]:
		if client.is_connected(pair[0], pair[1]):
			client.disconnect(pair[0], pair[1])


## The client the dock talks to: the session's, else the host's existing one (never created here); without a
## host, [code]TryllClientNode.get_instance()[/code].
func _client() -> Object:
	if _session != null and _session.client != null and is_instance_valid(_session.client):
		return _session.client
	var host := _service("editor_client")
	if host != null:
		if host.has_method(&"get_client"):
			var held: Object = host.call(&"get_client")
			return held if held != null and is_instance_valid(held) else null
		return null
	return TryllClientNode.get_instance()


## The client when its connection is open, else null (the caller shows Not connected).
func _connected_client() -> Object:
	var client := _client()
	if client == null or not client.has_method(&"is_connection_open") or not bool(client.call(&"is_connection_open")):
		return null
	return client


# ── List ────────────────────────────────────────────────────────────────────

func _load_models() -> void:
	_list_generation += 1
	var generation := _list_generation
	_listing = true
	_refresh_status()
	var client := _client()
	if client == null:
		_listing = false
		_operational_error = P.NOT_CONNECTED
		_refresh_status()
		return
	var reply: Variant = await client.call(&"request_list_models")
	if not P.should_apply_list_generation(generation, _list_generation):
		return
	_listing = false
	var result := reply as TryllReply
	if result == null or not result.is_ok():
		var message := result.error.message if result != null and result.error != null else ""
		_operational_error = P.list_failed_text(message)
		_refresh_status()
		return
	var models: Array = result.value if result.value is Array else []
	_apply_list(models)
	_refresh_lingotion_status(client)
	if not _missing_checked:
		_missing_checked = true
		await _prompt_missing_registered()


## The success path of a list: rows, jobs, live capabilities, manifest, imported voices, selection.
func _apply_list(models: Array) -> void:
	_operational_error = ""
	var previous := _selected_name
	_rows = Rows.build_rows(models)
	Rows.apply_jobs(_rows, _jobs)
	CatalogFile.remember_live_capabilities(models)
	if _ops.apply_manifest(_rows):
		_manifest_written()
	if _ops.register_imported_lingotion(_rows):
		_manifest_written()
		_invalidate_guard()
	var picked := Rows.pick_selection(_rows, previous)
	_selected_name = picked.name if picked != null else ""
	_refresh_status()
	_refresh_all()


## Offers to download the registered models that are missing. A stop or reconnect while a prompt is open ends the
## offer, so nothing is requested from a dock that no longer listens to the client's download events.
func _prompt_missing_registered() -> void:
	var epoch := _session_epoch
	for prompt: Dictionary in _ops.missing_registered_prompts(_rows):
		var yes := await _show_prompt(prompt)
		if epoch != _session_epoch:
			return
		if str(prompt["kind"]) != "confirm" or not yes:
			continue
		var client := _connected_client()
		if client == null:
			_show_not_connected()
			return
		var missing := _ops.missing_registered(_rows)
		for row: Rows.Row in missing["downloadable"]:
			_request_download(client, row.name)
		_refresh_all()


func _refresh_lingotion_status(client: Object) -> void:
	if client == null or not client.has_method(&"request_lingotion_status"):
		return
	_lingotion_generation += 1
	var generation := _lingotion_generation
	var reply: Variant = await client.call(&"request_lingotion_status")
	if generation != _lingotion_generation:
		return
	var result := reply as TryllReply
	# An older server does not know the request: the button stays disabled.
	_lingotion_status = result.value if result != null and result.is_ok() and result.value is Dictionary else null
	_update_lingotion_button()


# ── Client events ───────────────────────────────────────────────────────────

func _on_client_error(err: TryllError) -> void:
	if err == null:
		return
	var starting := _session != null and (_session.current_state == Session.State.CONNECTING \
			or _session.current_state == Session.State.LAUNCHING_SERVER)
	var client := _client()
	var retries := client != null and client.has_method(&"has_connect_retries_remaining") \
			and bool(client.call(&"has_connect_retries_remaining"))
	var text := P.client_error_text(err.code, err.message, starting, retries)
	if text.is_empty():
		return
	_operational_error = text
	_refresh_status()


func _on_download_progress(model_name: String, bytes_downloaded: int, total_bytes: int, percent: float) -> void:
	var row := Rows.find_row(_rows, model_name)
	var was_downloading := row != null and row.status == P.STATUS_DOWNLOADING
	Rows.mark_downloading(_rows, model_name)
	if _jobs.apply_progress(model_name, bytes_downloaded, total_bytes, percent, _now()):
		_popover.open()
	_refresh_downloads()
	if row != null and not was_downloading:
		_refresh_all()
	else:
		_properties_view.update_progress(model_name, percent)


func _on_download_complete(model_name: String, success: bool, error_message: String) -> void:
	_jobs.apply_complete(model_name, success, error_message)
	Rows.mark_download_complete(_rows, model_name, success)
	_refresh_downloads()
	# Re-list so the real on-disk size (and any status the server corrected) shows.
	if success:
		_load_models()
		return
	_operational_error = P.download_failed_text(model_name, error_message)
	_refresh_status()
	_refresh_all()


func _on_load_complete(model_name: String, ok: bool) -> void:
	if ok:
		_load_models()
		return
	_operational_error = P.load_failed_text(model_name)
	_refresh_status()
	_refresh_all()


func _on_unload_complete(model_name: String, ok: bool) -> void:
	if ok:
		_load_models()
		return
	_operational_error = P.unload_failed_text(model_name)
	_refresh_status()
	_refresh_all()


func _on_delete_complete(model_name: String, ok: bool) -> void:
	# A deleted Lingotion voice is gone for good, so its registration goes too.
	if _ops.on_delete_complete(_rows, model_name, ok):
		_manifest_written()
		_invalidate_guard()
	if ok:
		_load_models()
	else:
		_refresh_all()


# ── Actions ─────────────────────────────────────────────────────────────────

## Download of [param model_name]; for an STT model, then offers each downloadable VAD companion.
func download_model(model_name: String) -> void:
	var client := _connected_client()
	if client == null:
		_show_not_connected()
		return
	var row := Rows.find_row(_rows, model_name)
	_request_download(client, model_name)
	if row != null:
		var epoch := _session_epoch
		for prompt: Dictionary in Ops.vad_download_prompts(_rows, row):
			if not await _show_prompt(prompt):
				continue
			# The dock stopped (or reconnected) while the prompt was open: its download events are not heard any more.
			if epoch != _session_epoch:
				break
			var still := _connected_client()
			if still == null:
				break
			_request_download(still, str(prompt["model_name"]))
	_refresh_all()


## Download all: every Absent row of the current filtered list.
func download_all() -> void:
	var client := _connected_client()
	if client == null:
		_show_not_connected()
		return
	for row: Rows.Row in Rows.download_all_targets(_rows, _filters):
		_request_download(client, row.name)
	_refresh_all()


## Delete of [param model_name] after the delete confirm.
func delete_model(model_name: String) -> void:
	var client := _connected_client()
	if client == null:
		_show_not_connected()
		return
	var row := Rows.find_row(_rows, model_name)
	if row == null:
		return
	if not await _show_prompt(Ops.delete_prompt(row)):
		return
	client = _connected_client()
	if client == null:
		_show_not_connected()
		return
	_jobs.forget(model_name)
	_refresh_downloads()
	client.call(&"request_delete_model", model_name)
	# Deleting files can turn a registered model back to Absent: the run guard must check again.
	_invalidate_guard()


## Load ([param should_load] true, with the manifest's current placement) or unload of [param model_name].
func load_model(model_name: String, should_load: bool) -> void:
	var client := _connected_client()
	if client == null:
		_show_not_connected()
		return
	if should_load:
		# The session's placement hints are a CreateSession-time snapshot: send the manifest's current value.
		client.call(&"request_load_model", model_name, _ops.placement_of(model_name))
	else:
		client.call(&"request_unload_model", model_name)


## Sets the project registration of [param model_name]; registering an STT model offers its VAD companions.
func set_registration(model_name: String, registration: int) -> void:
	var row := Rows.find_row(_rows, model_name)
	if row == null:
		return
	# set_registration leaves the row unchanged (and logged why) when the manifest file exists but cannot be
	# loaded; the refresh then shows the stored registration again.
	var existed := _manifest_file_exists()
	if _ops.set_registration(row, registration) or existed != _manifest_file_exists():
		_manifest_written()
	_refresh_all()
	for prompt: Dictionary in Ops.vad_register_prompts(_rows, row, registration):
		if not await _show_prompt(prompt):
			continue
		existed = _manifest_file_exists()
		if _ops.register_vad_companion(_rows, str(prompt["model_name"]), registration) or existed != _manifest_file_exists():
			_manifest_written()
		_refresh_all()
	# A newly registered model may be Absent and required now: the run guard must check again.
	_invalidate_guard()
	_refresh_all()


## Sets the memory placement of a registered [param model_name].
func set_placement(model_name: String, placement: int) -> void:
	var row := Rows.find_row(_rows, model_name)
	if row != null and _ops.set_placement(row, placement):
		_manifest_written()
	_refresh_all()


## Sets the hotword bias of a registered STT [param model_name].
func set_hotwords(model_name: String, hotwords: int) -> void:
	var row := Rows.find_row(_rows, model_name)
	if row != null and _ops.set_hotwords(row, hotwords):
		_manifest_written()
	_refresh_all()


## Import Lingotion voice: file picker, confirm, import, then a re-list that registers the new voices.
func import_lingotion() -> void:
	var client := _connected_client()
	if client == null:
		_show_not_connected()
		return
	var prompts := _prompts()
	var path := str(await prompts.call(&"open_file", Ops.LINGOTION_IMPORT_TITLE, "", Ops.LINGOTION_IMPORT_EXTENSION))
	if path.is_empty():
		return
	if not await _show_prompt(Ops.lingotion_import_prompt(path)):
		return
	client = _connected_client()
	if client == null:
		_show_not_connected()
		return
	_lingotion_importing = true
	_update_lingotion_button()
	var reply: Variant = await client.call(&"request_import_lingotion_pack", ProjectSettings.globalize_path(path))
	_lingotion_importing = false
	_update_lingotion_button()
	var result := reply as TryllReply
	if result == null or not result.is_ok():
		var message := result.error.message if result != null and result.error != null else ""
		await _show_prompt(Ops.lingotion_import_error_prompt(message))
		return
	var added := PackedStringArray(result.value) if result.value is PackedStringArray or result.value is Array else PackedStringArray()
	TryllLog.info(Ops.lingotion_import_log_line(path, added))
	_ops.note_imported_lingotion(added)
	_load_models()


func _request_download(client: Object, model_name: String) -> void:
	Rows.mark_downloading(_rows, model_name)
	if _jobs.note_requested(model_name, _now()):
		_popover.open()
	_refresh_downloads()
	client.call(&"request_download_model", model_name)


func _show_not_connected() -> void:
	_operational_error = P.NOT_CONNECTED
	_refresh_status()


func _on_action_requested(model_name: String, action: String) -> void:
	match action:
		"download":
			download_model(model_name)
		"delete":
			delete_model(model_name)
		"load":
			load_model(model_name, true)
		"unload":
			load_model(model_name, false)


func _on_clear_downloads() -> void:
	_jobs.clear_finished()
	_refresh_downloads()


# ── Services ────────────────────────────────────────────────────────────────

func _service(service_name: String) -> Object:
	if _ctx == null or not is_instance_valid(_ctx) or not _ctx.has_method(&"get_service"):
		return null
	return _ctx.call(&"get_service", service_name) as Object


func _prompts() -> Object:
	var prompts := _service("prompts")
	if prompts != null:
		return prompts
	if _local_prompts == null:
		_local_prompts = Prompts.new()
	return _local_prompts


## Shows a prompt dictionary of [code]tryll_manifest_ops.gd[/code]; true when a confirm was answered yes (a notify
## gives true once closed).
func _show_prompt(prompt: Dictionary) -> bool:
	var prompts := _prompts()
	if str(prompt.get("kind", "")) == "notify":
		await prompts.call(&"notify", str(prompt["title"]), str(prompt["message"]), str(prompt.get("ok", "OK")))
		return true
	return bool(await prompts.call(&"confirm", str(prompt["title"]), str(prompt["message"]), str(prompt["ok"]), str(prompt["cancel"])))


func _invalidate_guard() -> void:
	var guard := _service("model_guard")
	if guard != null and guard.has_method(&"invalidate"):
		guard.call(&"invalidate")


## Tells the editor file system that the manifest file changed (the logic files use no editor classes).
func _manifest_written() -> void:
	if _ops.path.is_empty() or not _ops.path.begins_with("res://"):
		return
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return
	var editor_interface := Engine.get_singleton(&"EditorInterface")
	var file_system: Object = editor_interface.call(&"get_resource_filesystem") if editor_interface != null else null
	if file_system != null:
		file_system.call(&"update_file", _ops.path)


func _manifest_file_exists() -> bool:
	return not _ops.path.is_empty() and FileAccess.file_exists(_ops.path)


static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


# ── Refresh ─────────────────────────────────────────────────────────────────

func _refresh_status() -> void:
	if _status_bar == null:
		return
	var owner_phase: Status.OwnerPhase = Status.OwnerPhase.IDLE
	if _session != null:
		owner_phase = _session.owner_phase as Status.OwnerPhase
	var owner_detail: String = _session.owner_detail if _session != null else ""
	var local_op: Status.PanelOperation = Status.PanelOperation.LISTING if _listing else Status.PanelOperation.NONE
	var presentation := Status.compose(owner_phase, owner_detail, local_op, Status.EditorPanel.MODEL_MANAGER, _rows.size())
	var retry := Callable(self, &"connect_session") if int(presentation["action"]) == Status.ActionIntent.RETRY else Callable()
	_status_bar.bind(presentation, retry)
	_update_lingotion_button()
	if _operational_error.is_empty():
		_banner.dismiss()
	else:
		_banner.bind(_operational_error, Status.Severity.ERROR)


func _refresh_all() -> void:
	_refresh_list()
	_refresh_counts()
	_refresh_properties()


func _refresh_list() -> void:
	if _list_view == null:
		return
	_list_view.show_rows(Rows.filtered(_rows, _filters), _rows.size(), _selected_name, Callable(_ops, &"placement_of"))


func _refresh_counts() -> void:
	if _filters_view == null:
		return
	_filters_view.set_counts(Rows.counts(_rows))
	_filters_view.set_totals(Rows.totals(_rows))


func _refresh_properties() -> void:
	if _properties_view == null:
		return
	var row := Rows.find_row(_rows, _selected_name)
	if row == null:
		var none: Array[Dictionary] = []
		_properties_view.show_sections("", none)
		return
	var sections := P.build_properties(row, _ops.placement_of(row.name), _ops.hotwords_of(row.name),
			_jobs.percent_of(row.name), TryllSettings.locale())
	_properties_view.show_sections(row.name, sections)


func _refresh_downloads() -> void:
	var text := _jobs.badge_text()
	_downloads_badge.text = text
	_downloads_badge.visible = not text.is_empty()
	_popover.set_cards(_jobs.cards())


func _update_lingotion_button() -> void:
	if _lingotion_button == null:
		return
	var state := P.lingotion_button(TryllSettings.lingotion_enabled(), _lingotion_status, _lingotion_importing)
	_lingotion_button.visible = bool(state["visible"])
	_lingotion_button.disabled = not bool(state["enabled"])
	_lingotion_button.text = str(state["text"])
	_lingotion_button.tooltip_text = str(state["tooltip"])


func _on_project_settings_changed() -> void:
	_update_lingotion_button()


func _on_host_colors_changed() -> void:
	_restyle()
	_refresh_all()


# ── Filters, list and selection ─────────────────────────────────────────────

func _on_filters_changed() -> void:
	_refresh_list()
	_refresh_counts()


func _on_reset_filters() -> void:
	_filters.reset()
	_filters_view.sync_from_filters()
	_list_view.set_sort(_filters.sort)
	_refresh_all()


func _on_sort_changed(sort_key: int) -> void:
	_filters.sort = sort_key
	_refresh_list()


func _on_row_selected(model_name: String) -> void:
	_selected_name = model_name
	_refresh_list()
	_refresh_properties()


# ── Building ────────────────────────────────────────────────────────────────

func _build_toolbar() -> Control:
	_toolbar = PanelContainer.new()
	_toolbar.name = "Toolbar"
	var bar := HBoxContainer.new()
	bar.name = "Bar"
	_toolbar.add_child(bar)

	_title = Label.new()
	_title.name = "Title"
	_title.text = P.TOOLBAR_TITLE
	_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_title)
	_note = Label.new()
	_note.name = "Note"
	_note.text = P.TOOLBAR_NOTE
	_note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_note)

	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)

	_status_bar = StatusBar.new()
	_status_bar.name = "Status"
	bar.add_child(_status_bar)

	_badge = ModeBadge.new()
	_badge.name = "ServerMode"
	_badge.setup(Callable(self, &"_client"))
	bar.add_child(_badge)

	_downloads_button = Button.new()
	_downloads_button.name = NAME_DOWNLOADS
	_downloads_button.text = Contract.ICON_DOWNLOAD
	_downloads_button.tooltip_text = P.DOWNLOADS_TOOLTIP
	_downloads_button.pressed.connect(func() -> void: _popover.toggle())
	bar.add_child(_downloads_button)
	_downloads_badge = Label.new()
	_downloads_badge.name = NAME_DOWNLOADS_BADGE
	_downloads_badge.text = ""
	_downloads_badge.visible = false
	_downloads_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_downloads_badge)

	_download_all = Button.new()
	_download_all.name = NAME_DOWNLOAD_ALL
	_download_all.text = P.DOWNLOAD_ALL_TEXT
	_download_all.tooltip_text = P.DOWNLOAD_ALL_TOOLTIP
	_download_all.pressed.connect(download_all)
	bar.add_child(_download_all)

	_lingotion_button = Button.new()
	_lingotion_button.name = NAME_LINGOTION
	_lingotion_button.text = P.LINGOTION_IMPORT_TEXT
	_lingotion_button.visible = false
	_lingotion_button.pressed.connect(import_lingotion)
	bar.add_child(_lingotion_button)

	_refresh = Button.new()
	_refresh.name = Contract.NAME_REFRESH
	_refresh.text = P.REFRESH_TEXT
	_refresh.pressed.connect(reload_models)
	bar.add_child(_refresh)
	return _toolbar


func _build_body() -> Control:
	_filters_view = FiltersView.new()
	_filters_view.set_filters(_filters)
	_filters_view.filters_changed.connect(_on_filters_changed)
	_filters_view.reset_requested.connect(_on_reset_filters)

	_list_view = ListView.new()
	_list_view.row_selected.connect(_on_row_selected)
	_list_view.sort_changed.connect(_on_sort_changed)

	_properties_view = PropertiesView.new()
	_properties_view.registration_requested.connect(set_registration)
	_properties_view.placement_requested.connect(set_placement)
	_properties_view.hotwords_requested.connect(set_hotwords)
	_properties_view.action_requested.connect(_on_action_requested)

	_inner_split = Split.new()
	_inner_split.name = "InnerSplit"
	_inner_split.setup(_list_view, _properties_view, Split.FixedSide.SECOND,
		Contract.MODEL_LIST_MIN_WIDTH, Contract.MODEL_PROPS_MIN_WIDTH, Contract.MODEL_PROPS_DEFAULT_WIDTH,
		Callable(self, &"_get_props_width"), Callable(self, &"_set_props_width"), Callable(self, &"_always_visible"))

	_outer_split = Split.new()
	_outer_split.name = "OuterSplit"
	_outer_split.setup(_filters_view, _inner_split, Split.FixedSide.FIRST,
		Contract.MODEL_FILTER_MIN_WIDTH,
		Contract.MODEL_LIST_MIN_WIDTH + Split.HANDLE_WIDTH + Contract.MODEL_PROPS_MIN_WIDTH,
		Contract.MODEL_FILTER_DEFAULT_WIDTH,
		Callable(self, &"_get_filter_width"), Callable(self, &"_set_filter_width"), Callable(self, &"_always_visible"))
	_outer_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return _outer_split


func _get_filter_width() -> float:
	return _filter_width


func _set_filter_width(width: float) -> void:
	if Prefs.set_project_width(PREFS_FEATURE, PREF_FILTER_WIDTH, width, Contract.MODEL_FILTER_MIN_WIDTH):
		_filter_width = width


func _get_props_width() -> float:
	return _props_width


func _set_props_width(width: float) -> void:
	if Prefs.set_project_width(PREFS_FEATURE, PREF_PROPS_WIDTH, width, Contract.MODEL_PROPS_MIN_WIDTH):
		_props_width = width


func _always_visible() -> bool:
	return true


func _restyle() -> void:
	_toolbar.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(8, 5, 8, 5)))
	(_toolbar.get_node("Bar") as HBoxContainer).add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	TryllTheme.style_label(_title, TryllTheme.txt(), 0.0, true)
	TryllTheme.style_label(_note, TryllTheme.dim(), 11.0)
	_status_bar.custom_minimum_size = Vector2(TryllTheme.px(STATUS_MIN_WIDTH), 0.0)
	TryllTheme.style_label(_downloads_badge, TryllTheme.warn(), 11.0, true)


# ── Tests ───────────────────────────────────────────────────────────────────

## Test snapshot (spec 05 0.6): [code]{owner_phase, local_state, status_caption, status_action, banner_text, rows,
## lease_held, list_generation}[/code] plus the dock's own [code]count_text, visible_rows, selected, sections,
## badge_text, popover_open, popover_cards, lingotion, sort, filter_width, props_width, listing[/code].
func debug_snapshot() -> Dictionary:
	var names := PackedStringArray()
	for row: Rows.Row in _rows:
		names.append(row.name)
	return {
		"owner_phase": _session.owner_phase if _session != null else Status.OwnerPhase.IDLE,
		"local_state": Session.state_name(_session.current_state) if _session != null else "None",
		"status_caption": _status_bar.debug_caption(),
		"status_action": _status_bar.debug_action_text(),
		"banner_text": _banner.debug_text(),
		"rows": names,
		"lease_held": _session.holds_lease if _session != null else false,
		"list_generation": _list_generation,
		"listing": _listing,
		"count_text": _list_view.debug_count_text(),
		"visible_rows": _list_view.debug_row_names(),
		"selected": _selected_name,
		"sections": _properties_view.debug_section_ids(),
		"badge_text": _downloads_badge.text if _downloads_badge.visible else "",
		"popover_open": _popover.visible,
		"popover_cards": _popover.debug_cards(),
		"lingotion": P.lingotion_button(TryllSettings.lingotion_enabled(), _lingotion_status, _lingotion_importing),
		"sort": _filters.sort,
		"filter_width": _filter_width,
		"props_width": _props_width,
	}


## The session (null while stopped).
func debug_session() -> Session:
	return _session


## The manifest operations object (tests point its [code]path[/code] at a scratch file).
func debug_ops() -> Ops:
	return _ops


## The download jobs.
func debug_jobs() -> Jobs:
	return _jobs


## The current rows.
func debug_rows() -> Array[Rows.Row]:
	return _rows


## The filters column.
func debug_filters_view() -> FiltersView:
	return _filters_view


## The list column.
func debug_list_view() -> ListView:
	return _list_view


## The properties column.
func debug_properties_view() -> PropertiesView:
	return _properties_view


## The downloads popover.
func debug_popover() -> Popover:
	return _popover


## The outer (filters) and inner (properties) splits: [code][outer, inner][/code].
func debug_splits() -> Array[Split]:
	return [_outer_split, _inner_split]


## Applies a [code]list_models[/code] result as a successful list would (no server; for layout and filter tests).
func debug_apply_list_for_tests(models: Array) -> void:
	_list_generation += 1
	_listing = false
	_apply_list(models)


## Hooks the model events of [param client] as a ready session's client would be hooked (fake clients in tests).
func debug_hook_client_for_tests(client: Object) -> void:
	_hook_client(client)


## Presses Refresh.
func debug_refresh_for_tests() -> void:
	_refresh.pressed.emit()


## Presses Download all.
func debug_download_all_for_tests() -> void:
	_download_all.pressed.emit()


## Presses the downloads button (toggles the popover).
func debug_toggle_downloads_for_tests() -> void:
	_downloads_button.pressed.emit()


## Presses Import Lingotion voice (even while hidden).
func debug_import_lingotion_for_tests() -> void:
	import_lingotion()


## Presses the status bar's action button.
func debug_click_status_action_for_tests() -> void:
	_status_bar.debug_click_action_for_tests()


## Selects the row of [param model_name] as a click would.
func debug_select_for_tests(model_name: String) -> void:
	_on_row_selected(model_name)
