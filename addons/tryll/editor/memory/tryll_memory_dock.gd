# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends MarginContainer
## Content of the [code]Tryll Memory[/code] dock: an on-demand snapshot of the server's RAM and VRAM (spec 05
## section 3, Unity [code]TryllMemoryWindow[/code]).
##
## Layout (padding 10/6/10/8): a row with the status bar and [code]Refresh[/code] (bottom hairline), the stale
## banner, and a scrolling body. Nothing polls: the body changes only when the user presses Refresh or the session
## changes state. The body shows the not-connected note or the click-Refresh note above a System table that has
## only the Godot editor row, or, once a snapshot exists, four blocks: System memory, Devices, KV cache by agent and
## Components. Every table is a bordered column of weighted rows (weights from the contract's
## [code]memory_columns[/code]); numeric cells are right-aligned, chips carry the class and confidence tones, the
## Context used cell is a 7 px bar with a caption.
## [br][br]
## On open it starts its own editor session ([code]require_registered_models = false[/code]); on close it stops it.
## Refresh is enabled only while the session is Ready and no refresh is in flight. A failed refresh keeps the old
## snapshot and shows the stale banner; so does a session that goes Error or Idle while a snapshot is shown. The
## status bar's Retry starts the session again. [method debug_snapshot] and the [code]debug_*[/code] methods drive the
## dock in tests.

const Presentation := preload("res://addons/tryll/editor/memory/tryll_memory_presentation.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const StatusBar := preload("res://addons/tryll/editor/ui/tryll_status_bar.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")

## Button text of the refresh button.
const REFRESH_TEXT := "Refresh"
## Minimum width (unscaled px) of the refresh button.
const REFRESH_MIN_WIDTH := 80.0
## Name of the editor client service (design 7.8).
const EDITOR_CLIENT_SERVICE := "editor_client"

var _ctx: Object = null
var _session: RefCounted = null
var _state: Presentation.State = Presentation.State.new()
var _fetch_generation: int = 0
var _open: bool = false
var _shut_down: bool = false
var _last_body_state: Presentation.BodyState = Presentation.BodyState.NOT_CONNECTED
var _rendered: bool = false
var _last_headings: PackedStringArray = PackedStringArray()
var _last_system_sources: PackedStringArray = PackedStringArray()

var _column: VBoxContainer
var _chrome: PanelContainer
var _status_bar: StatusBar
var _refresh_button: Button
var _banner: Banner
var _scroll: ScrollContainer
var _body: VBoxContainer


func _init() -> void:
	name = "MemoryDock"
	_column = VBoxContainer.new()
	_column.add_theme_constant_override(&"separation", 0)
	add_child(_column)
	_chrome = PanelContainer.new()
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	_chrome.add_child(row)
	_status_bar = StatusBar.new()
	_status_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_status_bar)
	_refresh_button = Button.new()
	_refresh_button.name = Contract.NAME_REFRESH
	_refresh_button.text = REFRESH_TEXT
	_refresh_button.pressed.connect(_on_refresh_pressed)
	row.add_child(_refresh_button)
	_column.add_child(_chrome)
	_banner = Banner.new()
	_column.add_child(_banner)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_column.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_body)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Builds the dock for [param ctx] (the editor context; may be null in tests, then the session uses the editor
## client directly). Nothing connects until [method on_dock_opened].
func setup(ctx: Object) -> void:
	_ctx = ctx
	_refresh_chrome()
	_render_body()


## The dock became visible: create the session (once) and start it.
func on_dock_opened() -> void:
	if _shut_down or _open:
		return
	_open = true
	if _session == null:
		_session = _new_session()
	# The handlers are dropped on close (before stop), as Unity's OnDisable does, so connect them again here.
	if not _session.is_connected(&"state_changed", _on_session_state_changed):
		_session.connect(&"state_changed", _on_session_state_changed)
	if not _session.is_connected(&"session_ready", _on_session_ready):
		_session.connect(&"session_ready", _on_session_ready)
	_session.call(&"start")
	_refresh_chrome()
	_render_body()


## The dock was hidden or closed: drop any refresh in flight and stop the session (the server keeps running).
func on_dock_closed() -> void:
	if not _open:
		return
	_open = false
	_fetch_generation += 1
	_state.refresh_in_flight = false
	if _session != null:
		# Unsubscribe before stopping (Unity OnDisable order): our own stop emits Idle, which must not mark the
		# snapshot stale.
		if _session.is_connected(&"state_changed", _on_session_state_changed):
			_session.disconnect(&"state_changed", _on_session_state_changed)
		if _session.is_connected(&"session_ready", _on_session_ready):
			_session.disconnect(&"session_ready", _on_session_ready)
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


## Takes a snapshot (the Refresh button). Does nothing while the session is not Ready or a refresh is in flight.
## A coroutine; awaiting it waits for the answer.
func refresh() -> void:
	var client := _ready_client()
	if client == null or _state.refresh_in_flight:
		return
	Presentation.apply_refresh_started(_state)
	_fetch_generation += 1
	var generation := _fetch_generation
	_refresh_chrome()
	var reply: TryllReply = await client.call(&"request_get_memory_consumption")
	if generation != _fetch_generation or _shut_down:
		return
	if reply != null and reply.is_ok():
		var snapshot: Dictionary = reply.value if reply.value is Dictionary else {}
		Presentation.apply_refresh_succeeded(_state, snapshot)
	else:
		var message := ""
		if reply != null and reply.error != null:
			message = reply.error.message
		Presentation.apply_refresh_failed(_state, message)
	_refresh_chrome()
	_render_body()


## The dock's session (tests).
func debug_session() -> RefCounted:
	return _session


## True when the Refresh button is enabled.
func debug_refresh_enabled() -> bool:
	return not _refresh_button.disabled


## True once a snapshot arrived.
func debug_has_snapshot() -> bool:
	return _state.snapshot is Dictionary


## Presses Refresh as a click would (no-op while it is disabled). Awaitable.
func debug_refresh_for_tests() -> void:
	if debug_refresh_enabled():
		await refresh()


## The tables drawn from the last snapshot, or null before the first.
func debug_tables() -> Presentation.Tables:
	if not _state.snapshot is Dictionary:
		return null
	return Presentation.project(_state.snapshot, _now_ms())


## Presses the status bar's action button (Retry) as a click would.
func debug_click_status_action() -> void:
	_status_bar.debug_click_action_for_tests()


## Test snapshot (spec 05 0.6): [code]owner_phase, local_state, status_caption, status_action, banner_text, rows
## (component names), lease_held, list_generation[/code], plus [code]refresh_enabled, has_snapshot, body_state,
## body_note, headings[/code] (the block headings shown) and [code]system_sources[/code] (the System rows' Source
## cells).
func debug_snapshot() -> Dictionary:
	var rows := PackedStringArray()
	var tables := debug_tables()
	if tables != null:
		rows = Presentation.component_names(tables)
	return {
		"owner_phase": int(_session.get(&"owner_phase")) if _session != null else Status.OwnerPhase.IDLE,
		"local_state": Session.state_name(int(_session.get(&"current_state"))) if _session != null else "None",
		"status_caption": _status_bar.debug_caption(),
		"status_action": _status_bar.debug_action_text(),
		"banner_text": _banner.debug_text(),
		"rows": rows,
		"lease_held": bool(_session.get(&"holds_lease")) if _session != null else false,
		"list_generation": _fetch_generation,
		"refresh_enabled": debug_refresh_enabled(),
		"has_snapshot": debug_has_snapshot(),
		"body_state": _last_body_state if _rendered else -1,
		"body_note": Presentation.body_note(_last_body_state) if _rendered else "",
		"headings": _last_headings,
		"system_sources": _last_system_sources,
	}


# ── Session events ──────────────────────────────────────────────────────────

func _on_session_state_changed(state: int, status_text: String) -> void:
	_refresh_chrome()
	if state == Session.State.ERROR or state == Session.State.IDLE:
		Presentation.apply_disconnected(_state, status_text)
		_render_body()


func _on_session_ready() -> void:
	_refresh_chrome()
	_render_body()


func _on_refresh_pressed() -> void:
	refresh()


func _on_host_colors_changed() -> void:
	_restyle()
	_refresh_chrome()
	_render_body()


# ── Chrome ──────────────────────────────────────────────────────────────────

func _is_ready() -> bool:
	return _session != null and int(_session.get(&"current_state")) == Session.State.READY


func _ready_client() -> Object:
	if not _is_ready():
		return null
	var client: Object = _session.get(&"client")
	if client == null or not is_instance_valid(client) or not bool(client.call(&"is_session_ready")):
		return null
	return client


func _refresh_chrome() -> void:
	_refresh_button.disabled = not (_is_ready() and not _state.refresh_in_flight)
	var owner: Status.OwnerPhase = Status.OwnerPhase.IDLE
	var detail := ""
	if _session != null:
		owner = _session.get(&"owner_phase")
		detail = str(_session.get(&"owner_detail"))
	var local: Status.PanelOperation = Status.PanelOperation.REFRESHING if _state.refresh_in_flight else Status.PanelOperation.NONE
	var presentation := Status.compose(owner, detail, local, Status.EditorPanel.MEMORY)
	var retry := int(presentation["action"]) == Status.ActionIntent.RETRY
	_status_bar.bind(presentation, _on_retry if retry else Callable())


func _on_retry() -> void:
	if _session != null:
		_session.call(&"start")


func _restyle() -> void:
	add_theme_constant_override(&"margin_left", TryllTheme.pxi(10.0))
	add_theme_constant_override(&"margin_top", TryllTheme.pxi(6.0))
	add_theme_constant_override(&"margin_right", TryllTheme.pxi(10.0))
	add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(8.0))
	var chrome_box := TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(0, 0, 0, 8))
	_chrome.add_theme_stylebox_override(&"panel", chrome_box)
	_column.add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	_refresh_button.custom_minimum_size = Vector2(TryllTheme.px(REFRESH_MIN_WIDTH), 0.0)
	_body.add_theme_constant_override(&"separation", TryllTheme.pxi(16.0))


# ── Body ────────────────────────────────────────────────────────────────────

func _render_body() -> void:
	for child: Node in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_last_headings = PackedStringArray()
	_last_system_sources = PackedStringArray()

	var stale := Presentation.stale_banner_text(_state.snapshot, _state.stale_error)
	if stale.is_empty():
		_banner.dismiss()
	else:
		_banner.bind(stale, Status.Severity.WARNING)

	var has_snapshot := _state.snapshot is Dictionary
	var body_state := Presentation.body_state(_is_ready(), has_snapshot)
	_last_body_state = body_state
	_rendered = true
	if body_state != Presentation.BodyState.SNAPSHOT:
		_body.add_child(_note(Presentation.body_note(body_state)))
		_body.add_child(_system_block(null, PackedStringArray()))
		return

	var tables := Presentation.project(_state.snapshot, _now_ms())
	_body.add_child(_system_block(_state.snapshot, tables.system_notes))
	_body.add_child(_devices_block(tables))
	_body.add_child(_kv_block(tables))
	_body.add_child(_components_block(tables))


func _system_block(snapshot: Variant, notes: PackedStringArray) -> VBoxContainer:
	var block := _block(Presentation.HEADING_SYSTEM)
	var columns := Presentation.system_columns()
	var table := _table(columns)
	for row: Presentation.SystemRow in Presentation.system_rows(snapshot, OS.get_static_memory_usage()):
		_last_system_sources.append(row.source)
		_add_data_row(table, [
			_cell(row.source, columns[0]),
			_num_cell(row.bytes, columns[1]),
			_cell(row.note, columns[2], true),
		])
	block.add_child(table)
	for text: String in notes:
		block.add_child(_note(text))
	return block


func _devices_block(tables: Presentation.Tables) -> VBoxContainer:
	var block := _block(Presentation.HEADING_DEVICES)
	match tables.devices_kind:
		Presentation.DeviceSection.UNINITIALIZED:
			block.add_child(_note(Presentation.DEVICES_UNINITIALIZED_NOTE))
		Presentation.DeviceSection.EMPTY:
			block.add_child(_note(Presentation.DEVICES_EMPTY_NOTE))
		_:
			var columns := Presentation.device_columns()
			var table := _table(columns)
			for device: Presentation.DeviceRow in tables.devices:
				_add_data_row(table, [
					_cell(device.label, columns[0]),
					_pill_cell(device.kind, TryllTheme.dim(), columns[1]),
					_num_cell(device.self_bytes, columns[2]),
					_num_cell(device.other_bytes, columns[3]),
					_num_cell(device.free_bytes, columns[4]),
					_num_cell(device.total_bytes, columns[5]),
				])
			block.add_child(table)
			block.add_child(_note(Presentation.DEVICES_FOOTER_NOTE))
	return block


func _kv_block(tables: Presentation.Tables) -> VBoxContainer:
	var block := _block(Presentation.kv_heading(tables))
	block.add_child(_note(Presentation.CONTEXT_HEADROOM_NOTE))
	if tables.kv_rows.is_empty():
		block.add_child(_note(Presentation.EMPTY_KV_NOTE))
		return block
	var columns := Presentation.kv_columns()
	var table := _table(columns)
	for kv: Presentation.KvRow in tables.kv_rows:
		var row := _add_data_row(table, [
			_cell(kv.row_name, columns[0]),
			_pill_cell(kv.class_label, _tone_color(kv.class_tone), columns[1]),
			_cell(kv.when, columns[2], true),
			_context_cell(kv, columns[3]),
			_num_cell(kv.reserved, columns[4]),
		])
		if kv.is_background:
			var edge := Panel.new()
			edge.name = "BackgroundEdge"
			edge.custom_minimum_size = Vector2(TryllTheme.px(3.0), 0.0)
			edge.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.warn()))
			row.get_child(0).add_child(edge)
			row.get_child(0).move_child(edge, 0)
	block.add_child(table)
	if not tables.background_kv_note.is_empty():
		block.add_child(_note(tables.background_kv_note))
	return block


func _components_block(tables: Presentation.Tables) -> VBoxContainer:
	var block := _block(Presentation.HEADING_COMPONENTS)
	var columns := Presentation.component_columns()
	var table := _table(columns)
	for component: Presentation.ComponentRow in tables.component_rows:
		var row := _add_data_row(table, [
			_cell(component.kind, columns[0], true),
			_cell(component.row_name, columns[1]),
			_pill_cell(component.tier_label, _tone_color(component.tier_tone), columns[2]),
			_num_cell(component.ram, columns[3], component.ram_warn),
			_num_cell(component.vram, columns[4]),
		])
		if not component.tooltip.is_empty():
			row.tooltip_text = component.tooltip
	block.add_child(table)
	return block


# ── Table builders ──────────────────────────────────────────────────────────

func _block(title: String) -> VBoxContainer:
	var block := VBoxContainer.new()
	block.add_theme_constant_override(&"separation", 0)
	# Bold 13 px heading; the table follows 4 px below it.
	var heading_box := MarginContainer.new()
	heading_box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(4.0))
	var heading := Label.new()
	heading.name = "Heading"
	heading.text = title
	TryllTheme.style_label(heading, TryllTheme.txt(), 13.0, true)
	heading_box.add_child(heading)
	block.add_child(heading_box)
	_last_headings.append(title)
	return block


## A bordered table (PanelTint fill, hairline border, radius 4) whose first row is the header.
func _table(columns: Array[Dictionary]) -> PanelContainer:
	var table := PanelContainer.new()
	table.name = "Table"
	table.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel_tint(), TryllTheme.RADIUS_CARD, TryllTheme.hairline(), 1))
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.add_theme_constant_override(&"separation", 0)
	table.add_child(rows)
	# The header row: HeaderBg, 10 px bold Dim labels, padding 8/5, bottom hairline.
	var header := PanelContainer.new()
	header.name = "Header"
	var header_box := TryllTheme.bottom_line_box(TryllTheme.header_bg(), TryllTheme.hairline(), Vector4(8, 5, 8, 5))
	header.add_theme_stylebox_override(&"panel", header_box)
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override(&"separation", 0)
	header.add_child(cells)
	for column: Dictionary in columns:
		var cell := _weighted(column)
		var label := _cell_label(str(column["header"]), TryllTheme.dim(), 10.0, true)
		if bool(column["numeric"]):
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cell.add_child(label)
		cells.add_child(cell)
	rows.add_child(header)
	return table


## Adds a data row (padding 8/6, bottom hairline) with [param cells] to [param table]; returns the row panel.
func _add_data_row(table: PanelContainer, cells: Array) -> PanelContainer:
	var row := PanelContainer.new()
	row.name = "Row"
	row.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(8, 6, 8, 6)))
	var line := HBoxContainer.new()
	line.add_theme_constant_override(&"separation", 0)
	row.add_child(line)
	for cell: Control in cells:
		line.add_child(cell)
	table.get_node(^"Rows").add_child(row)
	return row


func _weighted(column: Dictionary) -> MarginContainer:
	var cell := MarginContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.size_flags_stretch_ratio = float(column["weight"])
	cell.custom_minimum_size = Vector2.ZERO
	cell.add_theme_constant_override(&"margin_right", TryllTheme.pxi(6.0))
	cell.clip_contents = true
	return cell


func _cell_label(text: String, fg: Color, size_px: float = 11.0, bold: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, fg, size_px, bold)
	return label


func _cell(text: String, column: Dictionary, muted: bool = false) -> Control:
	var cell := _weighted(column)
	cell.add_child(_cell_label(text, TryllTheme.dim() if muted else TryllTheme.txt()))
	return cell


func _num_cell(text: String, column: Dictionary, warn: bool = false) -> Control:
	var cell := _weighted(column)
	var label := _cell_label(text, TryllTheme.warn() if warn else TryllTheme.txt())
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cell.add_child(label)
	return cell


func _pill_cell(text: String, fg: Color, column: Dictionary) -> Control:
	var cell := _weighted(column)
	var line := HBoxContainer.new()
	line.add_child(TryllTheme.chip(text, fg))
	cell.add_child(line)
	return cell


## The Context used cell: [code]—[/code] without a capacity, else a 7 px track with the occupancy fill (Accent, Dim
## when stale) over a 10 px caption.
func _context_cell(kv: Presentation.KvRow, column: Dictionary) -> Control:
	var cell := _weighted(column)
	cell.custom_minimum_size = Vector2(TryllTheme.px(Presentation.CONTEXT_CELL_MIN_WIDTH), 0.0)
	if kv.capacity_tokens == 0:
		cell.add_child(_cell_label(Presentation.EMPTY_NAME, TryllTheme.dim()))
		return cell
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override(&"separation", TryllTheme.pxi(3.0))
	var bar := ProgressBar.new()
	bar.name = "Occupancy"
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.0
	bar.value = clampf(kv.occupancy_frac, 0.0, 1.0)
	bar.custom_minimum_size = Vector2(0.0, TryllTheme.px(7.0))
	bar.add_theme_stylebox_override(&"background", TryllTheme.flat_box(TryllTheme.track_bg(), TryllTheme.RADIUS_DOT))
	bar.add_theme_stylebox_override(&"fill", TryllTheme.flat_box(TryllTheme.dim() if kv.occupancy_stale else TryllTheme.accent(), TryllTheme.RADIUS_DOT))
	stack.add_child(bar)
	stack.add_child(_cell_label(kv.context_caption, TryllTheme.dim(), 10.0))
	cell.add_child(stack)
	return cell


func _note(text: String) -> MarginContainer:
	var box := MarginContainer.new()
	box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(6.0))
	box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(2.0))
	var label := Label.new()
	label.name = "Note"
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, TryllTheme.dim(), 11.0)
	box.add_child(label)
	return box


static func _tone_color(tone: Presentation.Tone) -> Color:
	match tone:
		Presentation.Tone.OK:
			return TryllTheme.ok()
		Presentation.Tone.ACCENT:
			return TryllTheme.accent()
		Presentation.Tone.WARN:
			return TryllTheme.warn()
		Presentation.Tone.ERR:
			return TryllTheme.err()
	return TryllTheme.dim()


# ── Helpers ─────────────────────────────────────────────────────────────────

func _new_session() -> RefCounted:
	var host: Object = _ctx.call(&"get_service", EDITOR_CLIENT_SERVICE) if _ctx != null else null
	if host != null and host.has_method(&"new_session"):
		return host.call(&"new_session", false) as RefCounted
	return Session.new(_ctx as RefCounted, false)


static func _now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)
