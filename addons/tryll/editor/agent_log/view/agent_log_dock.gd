# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## Content of the [code]Tryll Agent Log[/code] dock: toolbar, banner, agent list, timeline and inspector
## (spec 06 1.9, Unity [code]TryllAgentLogWindow[/code]).
##
## Layout: a column of the toolbar, the banner and the body; the body is an outer split
## [code][inner split [agent list | timeline] | inspector][/code] ([code]editor/ui/tryll_inspector_split.gd[/code];
## widths and the inspector toggle persist in the Agent Log config). Toolbar, left to right: [code]Clear[/code],
## [code]Export[/code] (disabled while the journal is empty), [code]Pause[/code] / [code]Resume[/code], the segmented
## [code]Curated|Raw[/code], [code]Stream|Coalesce[/code] and [code]Expand|Collapse Completed[/code], a spacer, the
## server-mode badge, the status bar and the [code]Inspector ▸[/code] / [code]Inspector ◂[/code] toggle.
## [br][br]
## Capture is attach-only (design 7.8): while the dock is open and not paused it attaches the store to the shared
## editor client ([code]TryllClientNode[/code], from the [code]editor_client[/code] service or
## [code]TryllClientNode.get_instance()[/code]), which takes a hub lease and a diagnostics lease, and asks running
## games for their observations through the debugger bridge. It re-attaches on open, on a connection change and
## when the shared client is replaced; closing the dock detaches and saves the config. Every frame while open it
## applies the live agents' label hints.
## [br][br]
## Pause / Resume / Clear and the banner, empty-timeline and status texts follow spec 06 1.9 word for word (with
## "enter Play mode" replaced by "run the project"). The [code]debug_*[/code] methods drive the dock in tests.

const Store := preload("res://addons/tryll/editor/agent_log/core/agent_log_store.gd")
const RowProjection := preload("res://addons/tryll/editor/agent_log/core/agent_log_projection.gd")
const Collapse := preload("res://addons/tryll/editor/agent_log/core/agent_log_turn_collapse.gd")
const Inspection := preload("res://addons/tryll/editor/agent_log/core/agent_log_inspection.gd")
const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")
const Config := preload("res://addons/tryll/editor/agent_log/core/agent_log_config.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const SplitMath := preload("res://addons/tryll/editor/core/tryll_inspector_split_math.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const StatusBar := preload("res://addons/tryll/editor/ui/tryll_status_bar.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const ModeBadge := preload("res://addons/tryll/editor/ui/tryll_server_mode_badge.gd")
const Split := preload("res://addons/tryll/editor/ui/tryll_inspector_split.gd")
const Segmented := preload("res://addons/tryll/editor/ui/tryll_segmented.gd")
const Timeline := preload("res://addons/tryll/editor/agent_log/view/agent_log_timeline.gd")
const Inspectors := preload("res://addons/tryll/editor/agent_log/view/agent_log_inspectors.gd")
const Export := preload("res://addons/tryll/editor/agent_log/view/agent_log_export.gd")
const Style := preload("res://addons/tryll/editor/agent_log/view/agent_log_style.gd")

## Banner while paused.
const BANNER_PAUSED := "Capture paused — click Resume to continue recording observations."
## Banner before the first attach (spec wording with "run the project" for "enter Play mode").
const BANNER_NEVER_ATTACHED := "Capture has not started. Connect a client or run the project while this window is open."
## Banner after a reload discarded the journal.
const BANNER_DISCARDED := "History was discarded by an editor reload. New observations will appear from this point."
## Banner while capturing with an empty journal.
const BANNER_WAITING := "Waiting for observations…"
## Banner when an agent existed before capture began.
const BANNER_PRE_EXISTING := "Agents marked * existed before capture began — per-turn diagnostics may be unavailable."
## Empty timeline while paused.
const EMPTY_PAUSED := "Capture paused — resume to record new observations."
## Empty timeline after a reload discard.
const EMPTY_DISCARDED := "History discarded by reload."
## Empty timeline while capturing with an empty journal.
const EMPTY_WAITING := "Timeline empty — waiting for agent activity."
## Empty timeline when the filter hides every row.
const EMPTY_FILTERED := "No rows match the current filter."
## Tooltip of the Stream | Coalesce control.
const COALESCE_TOOLTIP := "Merge consecutive AnswerText tokens on the same turn into one row. TTS / other events still interrupt the stream."
## Tooltip of the Expand | Collapse Completed control.
const COLLAPSE_TOOLTIP := "Collapse completed turns you have not expanded. Manually expanded turns stay open."
## Inspector toggle text while the inspector is shown.
const INSPECTOR_SHOWN := "Inspector ▸"
## Inspector toggle text while the inspector is hidden.
const INSPECTOR_HIDDEN := "Inspector ◂"
## Name of the editor client service (design 7.8).
const EDITOR_CLIENT_SERVICE := "editor_client"

var _ctx: Object = null
var _store: Store = null
var _bridge: Object = null
var _config: Config = null
var _filter: RowProjection.Filter = RowProjection.Filter.new()
var _collapse: Collapse.State = Collapse.State.new()
var _rows: Array = []
var _selected_event_id: int = -1
var _show_all_agents: bool = true
var _selected_agent_id: int = -1
var _user_paused: bool = false
var _open: bool = false
var _shut_down: bool = false
var _bound_client: Object = null
var _last_client_error: String = ""
var _agent_entries: Array = []
var _agent_rows: Array[PanelContainer] = []
var _last_export_path: String = ""
var _status_key: String = ""

var _toolbar: PanelContainer
var _clear_button: Button
var _export_button: Button
var _pause_button: Button
var _seg_raw: Control
var _seg_coalesce: Control
var _seg_collapse: Control
var _badge: Label
var _status_bar: Control
var _inspect_toggle: Button
var _banner: Control
var _outer_split: Control
var _inner_split: Control
var _agent_pane: PanelContainer
var _agent_heading: Label
var _agent_list: VBoxContainer
var _timeline_host: Control
var _timeline: Timeline
var _empty_overlay: Label
var _inspectors: Inspectors


func _init() -> void:
	name = "AgentLogDock"
	add_theme_constant_override(&"separation", 0)
	_filter.all_agents = true
	set_process(false)


## Builds the dock for [param ctx] (the editor context), [param store] (the Agent Log store) and [param bridge] (the
## debugger bridge, may be null).
func setup(ctx: Object, store: Store, bridge: Object) -> void:
	_ctx = ctx
	_store = store
	_bridge = bridge
	_config = store.config if store != null else Config.new()
	_filter.coalesce_answer_text = _config.coalesce_answer_text
	add_child(_build_toolbar())
	_banner = Banner.new()
	add_child(_banner)
	add_child(_build_body())
	if _store != null:
		_store.changed.connect(_on_store_changed)
	refresh_all()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


# ---------------------------------------------------------------------------
# Dock lifecycle (editor context callbacks)
# ---------------------------------------------------------------------------

## The dock became visible: attach, ask games for their observations, refresh.
func on_dock_opened() -> void:
	if _shut_down:
		return
	_open = true
	set_process(true)
	attach_if_needed()
	if _bridge != null:
		_bridge.call(&"set_capture_wanted", not _user_paused)
	refresh_all()


## The dock was hidden or closed: capture stops (the data stays) and the config is saved.
func on_dock_closed() -> void:
	if _shut_down:
		return
	_open = false
	set_process(false)
	_unbind_client()
	if _store != null:
		_store.detach()
	if _bridge != null:
		_bridge.call(&"set_capture_wanted", false)
	_config.save()


## Feature teardown: detaches, saves the config and makes the dock inert.
func shutdown() -> void:
	if _shut_down:
		return
	if _open:
		on_dock_closed()
	_shut_down = true
	if _store != null and _store.changed.is_connected(_on_store_changed):
		_store.changed.disconnect(_on_store_changed)
	_store = null
	_bridge = null


## True while the dock is open (capture wanted unless paused).
func is_open() -> bool:
	return _open


func _process(_delta: float) -> void:
	if not _open or _store == null:
		return
	var live := _resolve_client(false)
	if not is_same(live, _bound_client):
		if live == null:
			_unbind_client()
			return
		attach_if_needed()
	if live != null and live.has_method(&"snapshot_registered_agents"):
		_store.apply_agent_snapshots(live.call(&"snapshot_registered_agents"), Store.SOURCE_EDITOR)
	# The owner phase follows the client's session (Configuring -> Ready) without a store change.
	_refresh_status()


# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

## Attaches the store to the shared editor client unless paused or already attached to it.
func attach_if_needed() -> void:
	if _shut_down or _store == null:
		return
	var client := _resolve_client(true)
	if client == null:
		return
	_bind_client(client)
	if _user_paused or _store.is_subscribed_to(client):
		return
	_store.attach(client)


## Clear: forgets everything (journal, agents, turn overrides, selection) and attaches again.
func clear() -> void:
	if _store == null:
		return
	_user_paused = false
	_store.clear()
	_collapse.clear()
	_selected_event_id = -1
	if _bridge != null:
		_bridge.call(&"on_store_cleared")
	if _open:
		attach_if_needed()
		if _bridge != null:
			_bridge.call(&"set_capture_wanted", true)
	refresh_all()


## Pause (when capturing) or Resume (when paused).
func toggle_pause() -> void:
	if _store == null:
		return
	if not _user_paused:
		_user_paused = true
		_store.detach()
		if _bridge != null:
			_bridge.call(&"set_capture_wanted", false)
	else:
		_user_paused = false
		if _open:
			attach_if_needed()
			if _bridge != null:
				_bridge.call(&"set_capture_wanted", true)
	_refresh_toolbar()
	_refresh_banner()
	_refresh_overlay()


## True after Pause until Resume or Clear.
func is_user_paused() -> bool:
	return _user_paused


## Export: asks for a file and writes the document. Awaitable; returns the path written or [code]""[/code].
func export_journal() -> String:
	if _store == null or _store.journal_size() == 0:
		return ""
	var prompts: Object = _ctx.call(&"get_service", "prompts") if _ctx != null else null
	if prompts == null:
		prompts = Prompts.new()
	var fallback: Dictionary = _bridge.call(&"last_hello") if _bridge != null else {}
	_last_export_path = await Export.export_interactive(prompts, _store, _selected_agent_filter(), _resolve_client(false), fallback)
	return _last_export_path


## The export document of the current journal (what Export writes).
func export_document() -> String:
	return Export.document(_store, _selected_agent_filter(), _resolve_client(false), _bridge.call(&"last_hello") if _bridge != null else {})


## Shows or hides the inspector pane.
func toggle_inspector() -> void:
	_config.inspector_expanded = not _config.inspector_expanded
	if _config.inspector_expanded:
		_outer_split.call(&"restore")
	else:
		_outer_split.call(&"collapse")
	_inspect_toggle.text = INSPECTOR_SHOWN if _config.inspector_expanded else INSPECTOR_HIDDEN
	_config.save()


## Shows every agent ([param agent_id] 0) or only [param agent_id].
func select_agent(agent_id: int) -> void:
	if agent_id == 0:
		_show_all_agents = true
		_selected_agent_id = -1
		_filter.all_agents = true
		_filter.single_agent_id = -1
	else:
		_show_all_agents = false
		_selected_agent_id = agent_id
		_filter.all_agents = false
		_filter.single_agent_id = agent_id
	_refresh_projection()
	_timeline.reset_following()
	_restyle_agent_rows()


## Re-reads the store and redraws everything now (instead of on the next coalesced change).
func refresh_all() -> void:
	_refresh_agent_list()
	_refresh_projection()
	_refresh_toolbar()
	_refresh_banner()
	_refresh_overlay()


# ---------------------------------------------------------------------------
# Test API
# ---------------------------------------------------------------------------

## The dock's state for tests: [code]{state, user_paused, banner, overlay, status_caption, pause_text,
## export_enabled, inspector_toggle, agent_titles, agent_statuses, row_count, raw, coalesce, collapse}[/code].
func debug_snapshot() -> Dictionary:
	var titles := PackedStringArray()
	var statuses := PackedStringArray()
	for entry: Dictionary in _agent_entries:
		if not bool(entry["is_all_agents"]):
			titles.append(str(entry["title"]))
		statuses.append(str(entry["status"]))
	return {
		"state": _store.state if _store != null else -1,
		"user_paused": _user_paused,
		"banner": str(_banner.call(&"debug_text")),
		"overlay": _empty_overlay.text if _empty_overlay.visible else "",
		"status_caption": str(_status_bar.call(&"debug_caption")),
		"pause_text": _pause_button.text,
		"export_enabled": not _export_button.disabled,
		"inspector_toggle": _inspect_toggle.text,
		"agent_titles": titles,
		"agent_statuses": statuses,
		"row_count": _rows.size(),
		"raw": _filter.raw_mode,
		"coalesce": _config.coalesce_answer_text,
		"collapse": _config.collapse_completed_turns,
	}


## The timeline control.
func get_timeline() -> Timeline:
	return _timeline


## The inspector pane.
func get_inspectors() -> Inspectors:
	return _inspectors


## The store shown.
func get_store() -> Store:
	return _store


## The debugger bridge (may be null).
func get_bridge() -> Object:
	return _bridge


## The rows shown (projected and collapsed).
func get_rows() -> Array:
	return _rows


## The event id of the selected row, or -1.
func get_selected_event_id() -> int:
	return _selected_event_id


## Presses Clear as the user would.
func debug_press_clear() -> void:
	_clear_button.pressed.emit()


## Presses Pause / Resume as the user would.
func debug_press_pause() -> void:
	_pause_button.pressed.emit()


## Presses Export as the user would. Awaitable; returns the path written or [code]""[/code].
func debug_press_export() -> String:
	if _export_button.disabled:
		return ""
	var path := await export_journal()
	return path


## Picks segment [param index] of [param control_name] ([code]"raw"[/code], [code]"coalesce"[/code] or
## [code]"collapse"[/code]) as the user would.
func debug_click_segment(control_name: String, index: int) -> void:
	var control: Control = {"raw": _seg_raw, "coalesce": _seg_coalesce, "collapse": _seg_collapse}.get(control_name)
	if control != null:
		control.call(&"debug_click_for_tests", index)


## Clicks the agent list entry [param index] (0 = All Agents) as the user would.
func debug_click_agent(index: int) -> void:
	if index >= 0 and index < _agent_entries.size():
		_on_agent_clicked(index)


## Presses the inspector toggle as the user would.
func debug_press_inspector_toggle() -> void:
	_inspect_toggle.pressed.emit()


# ---------------------------------------------------------------------------
# Building
# ---------------------------------------------------------------------------

func _build_toolbar() -> Control:
	_toolbar = PanelContainer.new()
	_toolbar.name = "Toolbar"
	var bar := HFlowContainer.new()
	bar.name = "Bar"
	_toolbar.add_child(bar)

	_clear_button = Button.new()
	_clear_button.name = "Clear"
	_clear_button.text = "Clear"
	_clear_button.pressed.connect(clear)
	bar.add_child(_clear_button)

	_export_button = Button.new()
	_export_button.name = "Export"
	_export_button.text = "Export"
	_export_button.disabled = true
	_export_button.pressed.connect(_on_export_pressed)
	bar.add_child(_export_button)

	_pause_button = Button.new()
	_pause_button.name = "Pause"
	_pause_button.text = "Pause"
	_pause_button.pressed.connect(toggle_pause)
	bar.add_child(_pause_button)

	_seg_raw = Segmented.new().setup(PackedStringArray(["Curated", "Raw"]), 1 if _filter.raw_mode else 0)
	_seg_raw.name = "CuratedRaw"
	_seg_raw.connect(&"selection_changed", _on_raw_selected)
	bar.add_child(_seg_raw)

	_seg_coalesce = Segmented.new().setup(PackedStringArray(["Stream", "Coalesce"]), 1 if _config.coalesce_answer_text else 0)
	_seg_coalesce.name = "StreamCoalesce"
	_seg_coalesce.tooltip_text = COALESCE_TOOLTIP
	_seg_coalesce.connect(&"selection_changed", _on_coalesce_selected)
	bar.add_child(_seg_coalesce)

	_seg_collapse = Segmented.new().setup(PackedStringArray(["Expand", "Collapse Completed"]), 1 if _config.collapse_completed_turns else 0)
	_seg_collapse.name = "ExpandCollapse"
	_seg_collapse.tooltip_text = COLLAPSE_TOOLTIP
	_seg_collapse.connect(&"selection_changed", _on_collapse_selected)
	bar.add_child(_seg_collapse)

	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)

	_badge = ModeBadge.new()
	_badge.call(&"setup", Callable(self, &"_badge_client"))
	bar.add_child(_badge)

	_status_bar = StatusBar.new()
	_status_bar.name = "Status"
	bar.add_child(_status_bar)

	_inspect_toggle = Button.new()
	_inspect_toggle.name = "InspectorToggle"
	_inspect_toggle.text = INSPECTOR_SHOWN if _config.inspector_expanded else INSPECTOR_HIDDEN
	_inspect_toggle.pressed.connect(toggle_inspector)
	bar.add_child(_inspect_toggle)
	return _toolbar


func _build_body() -> Control:
	_inner_split = Split.new()
	_inner_split.name = "InnerSplit"
	_inner_split.call(&"setup", _build_agent_pane(), _build_timeline_pane(), Split.FixedSide.FIRST,
		Contract.AGENT_LIST_MIN_WIDTH, Contract.TIMELINE_MIN_WIDTH,
		maxf(Contract.AGENT_LIST_MIN_WIDTH, _config.agent_list_width),
		Callable(self, &"_get_agent_list_width"), Callable(self, &"_set_agent_list_width"), Callable(self, &"_always_visible"))
	_inspectors = Inspectors.new()
	_inspectors.setup(_ctx.call(&"get_service", "turn_inspector") if _ctx != null else null)
	_outer_split = Split.new()
	_outer_split.name = "OuterSplit"
	_outer_split.call(&"setup", _inner_split, _inspectors, Split.FixedSide.SECOND,
		Contract.TIMELINE_MIN_WIDTH + Contract.AGENT_LIST_MIN_WIDTH + SplitMath.DEFAULT_HANDLE_WIDTH,
		Contract.INSPECTOR_MIN_WIDTH, maxf(Contract.INSPECTOR_MIN_WIDTH, _config.inspector_width),
		Callable(self, &"_get_inspector_width"), Callable(self, &"_set_inspector_width"), Callable(self, &"_inspector_visible"))
	return _outer_split


func _build_agent_pane() -> Control:
	_agent_pane = PanelContainer.new()
	_agent_pane.name = "AgentPane"
	_agent_pane.custom_minimum_size.x = TryllTheme.px(Contract.AGENT_LIST_MIN_WIDTH)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 0)
	_agent_pane.add_child(column)
	var heading_box := MarginContainer.new()
	heading_box.add_theme_constant_override(&"margin_left", TryllTheme.pxi(8.0))
	heading_box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(6.0))
	heading_box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(4.0))
	column.add_child(heading_box)
	_agent_heading = Label.new()
	_agent_heading.name = "Heading"
	_agent_heading.text = Inspection.AGENTS_HEADING
	heading_box.add_child(_agent_heading)
	var scroll := ScrollContainer.new()
	scroll.name = "AgentScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_agent_list = VBoxContainer.new()
	_agent_list.name = "AgentList"
	_agent_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_agent_list.add_theme_constant_override(&"separation", 0)
	scroll.add_child(_agent_list)
	return _agent_pane


func _build_timeline_pane() -> Control:
	_timeline_host = Control.new()
	_timeline_host.name = "TimelineHost"
	_timeline_host.custom_minimum_size.x = TryllTheme.px(Contract.TIMELINE_MIN_WIDTH)
	_timeline_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_timeline_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_timeline = Timeline.new()
	_timeline.name = "Timeline"
	_timeline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_timeline.row_selected.connect(_on_row_selected)
	_timeline.chevron_clicked.connect(_on_chevron_clicked)
	_timeline_host.add_child(_timeline)
	_empty_overlay = Label.new()
	_empty_overlay.name = "EmptyOverlay"
	_empty_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_empty_overlay.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_overlay.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_overlay.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty_overlay.visible = false
	_timeline_host.add_child(_empty_overlay)
	return _timeline_host


func _new_agent_row() -> PanelContainer:
	var row := PanelContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	row.custom_minimum_size.y = TryllTheme.px(Style.AGENT_ROW_HEIGHT)
	var column := VBoxContainer.new()
	column.name = "Column"
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_theme_constant_override(&"separation", 0)
	row.add_child(column)
	var title := Label.new()
	title.name = "Title"
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(title)
	var status := Label.new()
	status.name = "Status"
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(status)
	row.gui_input.connect(_on_agent_row_input.bind(row))
	return row


# ---------------------------------------------------------------------------
# Refresh
# ---------------------------------------------------------------------------

func _refresh_agent_list() -> void:
	if _agent_list == null or _store == null:
		return
	_agent_entries = Inspection.agent_list_entries(_store)
	while _agent_rows.size() < _agent_entries.size():
		var row := _new_agent_row()
		row.name = "AgentRow%d" % _agent_rows.size()
		_agent_list.add_child(row)
		_agent_rows.append(row)
	while _agent_rows.size() > _agent_entries.size():
		var extra: PanelContainer = _agent_rows.pop_back()
		_agent_list.remove_child(extra)
		extra.queue_free()
	for i in _agent_entries.size():
		var entry: Dictionary = _agent_entries[i]
		(_agent_rows[i].get_node("Column/Title") as Label).text = str(entry["title"])
		(_agent_rows[i].get_node("Column/Status") as Label).text = str(entry["status"])
	if not _show_all_agents and not _has_agent_entry(_selected_agent_id):
		# The selected agent is gone (Clear): fall back to All Agents.
		_show_all_agents = true
		_selected_agent_id = -1
		_filter.all_agents = true
		_filter.single_agent_id = -1
	_restyle_agent_rows()


func _has_agent_entry(agent_id: int) -> bool:
	for entry: Dictionary in _agent_entries:
		if not bool(entry["is_all_agents"]) and int(entry["agent_id"]) == agent_id:
			return true
	return false


func _restyle_agent_rows() -> void:
	for i in mini(_agent_rows.size(), _agent_entries.size()):
		var entry: Dictionary = _agent_entries[i]
		var selected := _show_all_agents if bool(entry["is_all_agents"]) else int(entry["agent_id"]) == _selected_agent_id
		var row := _agent_rows[i]
		row.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(Color(0, 0, 0, 0), 0.0, Color(0, 0, 0, 0), 0, Vector4(8, 3, 6, 3)))
		var title := row.get_node("Column/Title") as Label
		title.remove_theme_font_override(&"font")
		TryllTheme.style_label(title, TryllTheme.accent() if selected else TryllTheme.txt(), 0.0, selected)
		TryllTheme.style_label(row.get_node("Column/Status") as Label, TryllTheme.dim(), Style.AGENT_STATUS_FONT_SIZE)


func _refresh_projection() -> void:
	if _timeline == null or _store == null:
		return
	var journal := _store.journal()
	var full := RowProjection.project(journal, _filter)
	_rows = Collapse.apply(full, _collapse, _config.collapse_completed_turns)
	_timeline.set_rows(_rows, _store.descriptors, _filter.all_agents)
	if _selected_event_id >= 0:
		var index := _timeline.index_of_event(_selected_event_id)
		if index < 0:
			# The selection was a body row of a turn that collapsed: move it to that turn's header.
			index = _header_index_for_hidden_event(full, _selected_event_id)
			if index >= 0:
				_selected_event_id = (_rows[index] as RowProjection.Row).event_id
		if index >= 0:
			_timeline.select_event(_selected_event_id)
			_inspectors.render(_rows[index], journal, _store.descriptors)
		else:
			_selected_event_id = -1
			_timeline.select_event(-1)
			_inspectors.render(null, journal, _store.descriptors)
	else:
		_inspectors.render(null, journal, _store.descriptors)
	_refresh_overlay()


func _header_index_for_hidden_event(full: Array, event_id: int) -> int:
	var turn := ""
	for row: RowProjection.Row in full:
		if row.event_id == event_id:
			turn = row.turn
			break
	if turn.is_empty():
		return -1
	for i in _rows.size():
		var row: RowProjection.Row = _rows[i]
		if row.turn == turn and row.can_collapse_turn:
			return i
	return -1


func _refresh_toolbar() -> void:
	if _pause_button == null:
		return
	_pause_button.text = "Resume" if _user_paused else "Pause"
	_export_button.disabled = _store == null or _store.journal_size() == 0
	_seg_raw.call(&"set_selected", 1 if _filter.raw_mode else 0)
	_seg_coalesce.call(&"set_selected", 1 if _config.coalesce_answer_text else 0)
	_seg_collapse.call(&"set_selected", 1 if _config.collapse_completed_turns else 0)
	_inspect_toggle.text = INSPECTOR_SHOWN if _config.inspector_expanded else INSPECTOR_HIDDEN
	_refresh_status()


func _refresh_status() -> void:
	if _status_bar == null:
		return
	var owner := Status.owner_phase_from_client(_resolve_client(false), _last_client_error)
	var phase: Status.OwnerPhase = owner["phase"]
	var local: Status.PanelOperation = Status.PanelOperation.NONE
	if phase == Status.OwnerPhase.READY:
		if _store != null and _store.state == Store.CaptureState.CAPTURING and not _user_paused:
			local = Status.PanelOperation.CAPTURING
		elif _store == null or _store.state == Store.CaptureState.NEVER_ATTACHED:
			local = Status.PanelOperation.WAITING
	var presentation := Status.compose(phase, str(owner["detail"]), local, Status.EditorPanel.AGENT_LOG)
	var key := var_to_str(presentation)
	if key == _status_key:
		return
	_status_key = key
	_status_bar.call(&"bind", presentation)


## The banner text and severity for the current state: [code]{text, severity}[/code].
func banner_state() -> Dictionary:
	var message := ""
	var severity: Status.Severity = Status.Severity.NEUTRAL
	if _store == null:
		return {"text": message, "severity": severity}
	if _user_paused:
		message = BANNER_PAUSED
		severity = Status.Severity.WARNING
	else:
		match _store.state:
			Store.CaptureState.NEVER_ATTACHED:
				message = BANNER_NEVER_ATTACHED
			Store.CaptureState.PAUSED_UNSUBSCRIBED:
				message = BANNER_PAUSED
				severity = Status.Severity.WARNING
			Store.CaptureState.HISTORY_DISCARDED_BY_RELOAD:
				message = BANNER_DISCARDED
				severity = Status.Severity.WARNING
	if _store.history_was_discarded_by_reload and _store.state != Store.CaptureState.HISTORY_DISCARDED_BY_RELOAD:
		message = _combine(message, BANNER_DISCARDED)
		severity = Status.Severity.WARNING
	if _store.journal_size() == 0 and _store.state == Store.CaptureState.CAPTURING and not _user_paused:
		message = _combine(message, BANNER_WAITING)
	if _store.descriptors.any_created_before_capture():
		message = _combine(message, BANNER_PRE_EXISTING)
	return {"text": message, "severity": severity}


func _refresh_banner() -> void:
	if _banner == null:
		return
	var state := banner_state()
	if str(state["text"]).is_empty():
		_banner.call(&"dismiss")
	else:
		_banner.call(&"bind", str(state["text"]), int(state["severity"]))


## The empty-timeline text for the current state ([code]""[/code] when rows are shown).
func overlay_text() -> String:
	if not _rows.is_empty() or _store == null:
		return ""
	if _user_paused:
		return EMPTY_PAUSED
	match _store.state:
		Store.CaptureState.NEVER_ATTACHED:
			return Contract.AGENT_LOG_EMPTY
		Store.CaptureState.PAUSED_UNSUBSCRIBED:
			return EMPTY_PAUSED
		Store.CaptureState.HISTORY_DISCARDED_BY_RELOAD:
			return EMPTY_DISCARDED
	return EMPTY_WAITING if _store.journal_size() == 0 else EMPTY_FILTERED


func _refresh_overlay() -> void:
	if _empty_overlay == null:
		return
	var text := overlay_text()
	_empty_overlay.text = text
	_empty_overlay.visible = not text.is_empty()


static func _combine(a: String, b: String) -> String:
	if a.is_empty():
		return b
	if b.is_empty():
		return a
	return a + " " + b


# ---------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------

# The shared editor client: the editor_client service (the client itself, or a host with ensure_client() /
# get_client()), else TryllClientNode.get_instance(). With [param ensure] a host may create the client
# (Unity EnsureEditorInstance); the per-frame check never does.
func _resolve_client(ensure: bool) -> Object:
	var service: Object = _ctx.call(&"get_service", EDITOR_CLIENT_SERVICE) if _ctx != null else null
	if service != null and is_instance_valid(service):
		if service is TryllClientNode:
			return service
		if ensure and service.has_method(&"ensure_client"):
			var ensured: Variant = service.call(&"ensure_client")
			# is_instance_valid first: 'is' on a freed instance is a script error.
			if is_instance_valid(ensured) and ensured is Object:
				return ensured
		if service.has_method(&"get_client"):
			var existing: Variant = service.call(&"get_client")
			if is_instance_valid(existing) and existing is Object:
				return existing
	var instance := TryllClientNode.get_instance()
	return instance if instance != null and is_instance_valid(instance) else null


func _badge_client() -> Object:
	return _resolve_client(false)


func _bind_client(client: Object) -> void:
	if is_same(_bound_client, client):
		return
	_unbind_client()
	_bound_client = client
	if client.has_signal(&"connection_changed"):
		client.connect(&"connection_changed", _on_connection_changed)
	if client.has_signal(&"error"):
		client.connect(&"error", _on_client_error)


func _unbind_client() -> void:
	if _bound_client != null and is_instance_valid(_bound_client):
		if _bound_client.is_connected(&"connection_changed", _on_connection_changed):
			_bound_client.disconnect(&"connection_changed", _on_connection_changed)
		if _bound_client.is_connected(&"error", _on_client_error):
			_bound_client.disconnect(&"error", _on_client_error)
	_bound_client = null


func _on_connection_changed(connected: bool) -> void:
	if connected:
		_last_client_error = ""
	if _open:
		attach_if_needed()
	_refresh_toolbar()
	_refresh_banner()


func _on_client_error(error: TryllError) -> void:
	if error == null or error.is_ok():
		return
	_last_client_error = error.message
	_refresh_status()


# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------

func _on_store_changed() -> void:
	refresh_all()


func _on_export_pressed() -> void:
	await export_journal()


func _on_raw_selected(index: int) -> void:
	var raw := index == 1
	if _filter.raw_mode == raw:
		return
	_filter.raw_mode = raw
	_refresh_projection()


func _on_coalesce_selected(index: int) -> void:
	var coalesce := index == 1
	if _config.coalesce_answer_text == coalesce:
		return
	_config.coalesce_answer_text = coalesce
	_filter.coalesce_answer_text = coalesce
	_config.save()
	_refresh_projection()


func _on_collapse_selected(index: int) -> void:
	var collapse := index == 1
	if _config.collapse_completed_turns == collapse:
		return
	_config.collapse_completed_turns = collapse
	_config.save()
	_refresh_projection()


func _on_agent_row_input(event: InputEvent, row: PanelContainer) -> void:
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT:
		return
	var index := _agent_rows.find(row)
	if index >= 0:
		_on_agent_clicked(index)
		row.accept_event()


func _on_agent_clicked(index: int) -> void:
	var entry: Dictionary = _agent_entries[index]
	select_agent(0 if bool(entry["is_all_agents"]) else int(entry["agent_id"]))


func _on_row_selected(event_id: int) -> void:
	_selected_event_id = event_id
	var index := _timeline.index_of_event(event_id)
	var row: RowProjection.Row = _rows[index] if index >= 0 else null
	if row == null:
		_selected_event_id = -1
	_inspectors.render(row, _store.journal() if _store != null else [], _store.descriptors if _store != null else null)


func _on_chevron_clicked(event_id: int) -> void:
	var index := _timeline.index_of_event(event_id)
	if index < 0:
		return
	var row: RowProjection.Row = _rows[index]
	if not row.can_collapse_turn or not row.has_turn():
		return
	_collapse.toggle(row.turn, row.is_turn_collapsed)
	# Keep the header selected when collapsing hides a body selection.
	_selected_event_id = row.event_id
	_refresh_projection()


func _selected_agent_filter() -> int:
	return _filter.single_agent_id if _filter.single_agent_id > 0 else 0


func _get_agent_list_width() -> float:
	return _config.agent_list_width


func _set_agent_list_width(width: float) -> void:
	_config.agent_list_width = width


func _get_inspector_width() -> float:
	return _config.inspector_width


func _set_inspector_width(width: float) -> void:
	_config.inspector_width = width


func _inspector_visible() -> bool:
	return _config.inspector_expanded


func _always_visible() -> bool:
	return true


func _on_host_colors_changed() -> void:
	_restyle()
	_refresh_agent_list()


func _restyle() -> void:
	if _toolbar == null:
		return
	_toolbar.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(TryllTheme.panel2(), TryllTheme.line(), Vector4(10, 5, 10, 5)))
	var bar := _toolbar.get_node("Bar") as HFlowContainer
	bar.add_theme_constant_override(&"h_separation", TryllTheme.pxi(6.0))
	bar.add_theme_constant_override(&"v_separation", TryllTheme.pxi(4.0))
	var pane_box := TryllTheme.flat_box(TryllTheme.panel())
	pane_box.border_color = TryllTheme.line()
	pane_box.border_width_right = TryllTheme.pxi(1.0)
	_agent_pane.add_theme_stylebox_override(&"panel", pane_box)
	TryllTheme.style_label(_agent_heading, TryllTheme.txt(), 0.0, true)
	TryllTheme.style_label(_empty_overlay, TryllTheme.faint())
