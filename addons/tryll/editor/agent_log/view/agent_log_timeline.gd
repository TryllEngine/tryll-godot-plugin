# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Tree
## The Agent Log timeline: one flat [Tree] row per projected row (spec 06 1.9 and 1.10).
##
## Five columns: chevron, marker, time, agent and summary. Only the summary column expands; the agent column
## is shown in All-Agents mode only. Turns are not folded with the Tree's own folding (a turn can be split into
## several runs): the chevron is a text cell ([code]▶[/code] collapsed, [code]▼[/code] expanded) and a click on it
## emits [signal chevron_clicked]; the dock then re-projects. Rows get the fixed tints of
## [code]agent_log_style.gd[/code] on every cell, the selected row the Selected tint, and the first row of a turn a
## 1 px separator line drawn by a custom cell draw callback.
## [br][br]
## [method set_rows] updates incrementally: it compares a signature of every row with the rows shown, updates
## the changed items in place, appends new items and frees the extra ones, so the common append (and the last
## row's text growing while AnswerText tokens are coalesced) writes only the new and changed items. Row tints are
## written only for those items, and a selection change re-tints just the old and the new selected row; untouched
## items keep their tint. Selection is kept by event id across updates. Tail-follow ([code]editor/ui/tryll_tail_follow.gd[/code]) keeps the view at the bottom
## while the user is there, stops when they scroll up and resumes when they return.

const RowProjection := preload("res://addons/tryll/editor/agent_log/core/agent_log_projection.gd")
const Inspection := preload("res://addons/tryll/editor/agent_log/core/agent_log_inspection.gd")
const Registry := preload("res://addons/tryll/editor/agent_log/core/agent_descriptor_registry.gd")
const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const TailFollow := preload("res://addons/tryll/editor/ui/tryll_tail_follow.gd")
const Style := preload("res://addons/tryll/editor/agent_log/view/agent_log_style.gd")

## The user selected the row of [param event_id] (-1: the selection was cleared).
signal row_selected(event_id: int)
## The user clicked the chevron of the turn header row [param event_id].
signal chevron_clicked(event_id: int)

## Column of the chevron.
const COLUMN_CHEVRON := 0
## Column of the gutter marker.
const COLUMN_MARKER := 1
## Column of the local time.
const COLUMN_TIME := 2
## Column of the agent label (All-Agents mode).
const COLUMN_AGENT := 3
## Column of the summary.
const COLUMN_SUMMARY := 4
## Number of columns.
const COLUMN_COUNT := 5
## Chevron of a collapsed turn.
const CHEVRON_COLLAPSED := "▶"
## Chevron of an expanded turn.
const CHEVRON_EXPANDED := "▼"

var _root: TreeItem
var _rows: Array = []
var _signatures: PackedStringArray = PackedStringArray()
var _items: Array[TreeItem] = []
var _selected_event_id: int = -1
var _suppress_select: bool = false
var _show_agent: bool = true
var _descriptors: Registry = null
var _tail: RefCounted = null
var _scroll_bar: VScrollBar = null
var _indent: PlaceholderTexture2D = null
var _last_update: Dictionary = {"updated": 0, "appended": 0, "removed": 0}


func _init() -> void:
	columns = COLUMN_COUNT
	hide_root = true
	column_titles_visible = false
	select_mode = Tree.SELECT_ROW
	allow_reselect = true
	scroll_horizontal_enabled = false
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root = create_item()
	_indent = PlaceholderTexture2D.new()
	_tail = TailFollow.new(_distance_from_bottom, _scroll_to_end)
	item_selected.connect(_on_item_selected)
	item_mouse_selected.connect(_on_item_mouse_selected)
	nothing_selected.connect(_on_nothing_selected)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	_hook_scroll_bar()
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Shows [param rows] (projected and collapsed rows). [param descriptors] gives the agent labels;
## [param show_agent_column] is the All-Agents mode. Only changed rows are touched (see the class description).
func set_rows(rows: Array, descriptors: Registry, show_agent_column: bool) -> void:
	_descriptors = descriptors
	var agent_mode_changed := show_agent_column != _show_agent
	_show_agent = show_agent_column
	if agent_mode_changed:
		_apply_column_widths()
	var signatures := PackedStringArray()
	signatures.resize(rows.size())
	for i in rows.size():
		signatures[i] = _signature(rows[i])
	var shared := mini(_signatures.size(), signatures.size())
	var first_change := shared
	for i in shared:
		if _signatures[i] != signatures[i]:
			first_change = i
			break
	var updated := 0
	for i in range(first_change, shared):
		if _signatures[i] != signatures[i]:
			_fill_item(_items[i], rows[i])
			updated += 1
	var appended := 0
	for i in range(_items.size(), rows.size()):
		var item := create_item(_root)
		_items.append(item)
		_fill_item(item, rows[i])
		appended += 1
	var removed := 0
	while _items.size() > rows.size():
		var item: TreeItem = _items.pop_back()
		item.free()
		removed += 1
	_rows = rows.duplicate()
	_signatures = signatures
	_last_update = {"updated": updated, "appended": appended, "removed": removed}
	# Items written above were tinted by _fill_item; the others already carry the right tint.
	if appended > 0 or updated > 0 or removed > 0:
		_tail.call(&"notify_append")


## Selects the row of [param event_id] without emitting [signal row_selected]; -1 or an unknown id clears the
## selection. Returns true when a row is selected.
func select_event(event_id: int) -> bool:
	var index := index_of_event(event_id)
	var previous := _selected_event_id
	_suppress_select = true
	if index < 0:
		_selected_event_id = -1
		deselect_all()
	else:
		_selected_event_id = event_id
		_items[index].select(0)
	_suppress_select = false
	_retint_selection_change(previous)
	return index >= 0


## The event id of the selected row, or -1.
func get_selected_event_id() -> int:
	return _selected_event_id


## The index of the row of [param event_id], or -1.
func index_of_event(event_id: int) -> int:
	if event_id < 0:
		return -1
	for i in _rows.size():
		if (_rows[i] as RowProjection.Row).event_id == event_id:
			return i
	return -1


## The rows shown, in order.
func get_rows() -> Array:
	return _rows


## Number of rows shown.
func row_count() -> int:
	return _rows.size()


## The tail-follow adapter ([code]tryll_tail_follow.gd[/code]).
func get_tail() -> RefCounted:
	return _tail


## Follows the tail again and scrolls to the last row (agent switch).
func reset_following() -> void:
	_tail.call(&"reset_following")


## The cell texts of row [param index] in column order, or an empty array.
func debug_row_texts(index: int) -> PackedStringArray:
	var result := PackedStringArray()
	if index < 0 or index >= _items.size():
		return result
	for column in COLUMN_COUNT:
		result.append(_items[index].get_text(column))
	return result


## The background colour of row [param index] (the summary cell).
func debug_row_color(index: int) -> Color:
	if index < 0 or index >= _items.size():
		return Color(0, 0, 0, 0)
	return _items[index].get_custom_bg_color(COLUMN_SUMMARY)


## How the last [method set_rows] changed the items: [code]{updated, appended, removed}[/code].
func debug_last_update() -> Dictionary:
	return _last_update.duplicate()


## The [TreeItem] of row [param index] (tests), or null.
func debug_item(index: int) -> TreeItem:
	return _items[index] if index >= 0 and index < _items.size() else null


## Clicks the chevron of row [param index] as the user would.
func debug_click_chevron(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var row: RowProjection.Row = _rows[index]
	if row.can_collapse_turn:
		chevron_clicked.emit(row.event_id)


## Selects row [param index] as a user click would (emits [signal row_selected]).
func debug_click_row(index: int) -> void:
	if index < 0 or index >= _items.size():
		return
	_items[index].select(0)


func _signature(row: RowProjection.Row) -> String:
	var agent := ""
	if _show_agent and row.show_agent_identity_in_gutter and row.agent_id != 0:
		agent = Inspection.agent_gutter_label(row.agent_id, _descriptors)
	return "%d|%d|%d|%d|%d|%s|%s|%s|%s" % [row.event_id, row.kind, int(row.can_collapse_turn), int(row.is_turn_collapsed),
		int(row.is_first_row_of_turn), row.gutter_marker, Util.format_local_time(row.wall_time_unix), agent, row.summary_text]


func _fill_item(item: TreeItem, row: RowProjection.Row) -> void:
	item.set_meta(&"event_id", row.event_id)
	item.set_meta(&"first_of_turn", row.is_first_row_of_turn)
	item.set_meta(&"kind", row.kind)
	item.custom_minimum_height = roundi(TryllTheme.px(Style.TIMELINE_ROW_HEIGHT))
	for column in COLUMN_COUNT:
		item.set_cell_mode(column, TreeItem.CELL_MODE_CUSTOM)
		item.set_editable(column, false)
		item.set_selectable(column, true)
		item.set_custom_draw_callback(column, _draw_cell)
		item.set_text_overrun_behavior(column, TextServer.OVERRUN_TRIM_ELLIPSIS)
	item.set_text(COLUMN_CHEVRON, (CHEVRON_COLLAPSED if row.is_turn_collapsed else CHEVRON_EXPANDED) if row.can_collapse_turn else "")
	item.set_text_alignment(COLUMN_CHEVRON, HORIZONTAL_ALIGNMENT_CENTER)
	item.set_text(COLUMN_MARKER, row.gutter_marker)
	item.set_text_alignment(COLUMN_MARKER, HORIZONTAL_ALIGNMENT_CENTER)
	item.set_text(COLUMN_TIME, Util.format_local_time(row.wall_time_unix))
	var agent := ""
	if _show_agent and row.show_agent_identity_in_gutter and row.agent_id != 0:
		agent = Inspection.agent_gutter_label(row.agent_id, _descriptors)
	item.set_text(COLUMN_AGENT, agent)
	item.set_text(COLUMN_SUMMARY, row.summary_text)
	item.set_tooltip_text(COLUMN_SUMMARY, row.summary_text)
	# A transparent placeholder icon indents the summary of a Received row; the time stays on its rail.
	item.set_icon(COLUMN_SUMMARY, _indent if row.kind == RowProjection.RowKind.RECEIVED else null)
	_style_item(item)


func _style_item(item: TreeItem) -> void:
	var small := TryllTheme.pxi(Style.SMALL_FONT_SIZE)
	item.set_custom_color(COLUMN_CHEVRON, TryllTheme.dim())
	item.set_custom_font_size(COLUMN_CHEVRON, small)
	item.set_custom_color(COLUMN_MARKER, TryllTheme.txt())
	item.set_custom_color(COLUMN_TIME, TryllTheme.dim())
	item.set_custom_font_size(COLUMN_TIME, small)
	item.set_custom_color(COLUMN_AGENT, TryllTheme.dim())
	item.set_custom_font_size(COLUMN_AGENT, small)
	item.set_custom_color(COLUMN_SUMMARY, TryllTheme.txt())
	item.set_custom_font_size(COLUMN_SUMMARY, TryllTheme.pxi(Style.SUMMARY_FONT_SIZE))
	_tint_item(item)


func _tint_item(item: TreeItem) -> void:
	var fill := _kind_color(int(item.get_meta(&"kind", RowProjection.RowKind.SYSTEM)))
	if _selected_event_id >= 0 and int(item.get_meta(&"event_id", -1)) == _selected_event_id:
		fill = Style.SELECTED_ROW_BG
	for column in COLUMN_COUNT:
		item.set_custom_bg_color(column, fill)


static func _kind_color(kind: int) -> Color:
	match kind:
		RowProjection.RowKind.SENT:
			return Style.SENT_ROW_BG
		RowProjection.RowKind.RECEIVED:
			return Style.RECEIVED_ROW_BG
	return Style.SYSTEM_ROW_BG


# Re-tints the row of the previous selection and the row of the current one when the selection moved.
func _retint_selection_change(previous_event_id: int) -> void:
	if previous_event_id == _selected_event_id:
		return
	_retint_event(previous_event_id)
	_retint_event(_selected_event_id)


func _retint_event(event_id: int) -> void:
	var index := index_of_event(event_id)
	if index >= 0:
		_tint_item(_items[index])


# Draws the first-row-of-turn separator along the top of every cell of that row.
func _draw_cell(item: TreeItem, rect: Rect2) -> void:
	if not bool(item.get_meta(&"first_of_turn", false)):
		return
	draw_rect(Rect2(rect.position, Vector2(rect.size.x, maxf(1.0, TryllTheme.px(1.0)))), Style.TURN_SEPARATOR)


func _apply_column_widths() -> void:
	var widths := [Style.CHEVRON_COLUMN_WIDTH, Style.MARKER_COLUMN_WIDTH, Style.TIMESTAMP_COLUMN_WIDTH,
		Style.AGENT_GUTTER_WIDTH if _show_agent else 0.0]
	for column in widths.size():
		set_column_expand(column, false)
		set_column_clip_content(column, true)
		set_column_custom_minimum_width(column, roundi(TryllTheme.px(widths[column])))
	set_column_expand(COLUMN_SUMMARY, true)
	set_column_clip_content(COLUMN_SUMMARY, true)
	set_column_custom_minimum_width(COLUMN_SUMMARY, 0)


func _restyle() -> void:
	_apply_column_widths()
	_indent.size = Vector2(TryllTheme.px(Style.RECEIVED_INDENT), 1.0)
	# Row colours come from the custom cell backgrounds (Unity binds the Selected tint per row), so the
	# Tree's own selection and cursor boxes are drawn empty.
	for box_name: StringName in [&"selected", &"selected_focus", &"cursor", &"cursor_unfocused", &"hovered", &"hovered_dimmed"]:
		add_theme_stylebox_override(box_name, StyleBoxEmpty.new())
	add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.bg()))
	add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	add_theme_constant_override(&"v_separation", 0)
	for item: TreeItem in _items:
		item.custom_minimum_height = roundi(TryllTheme.px(Style.TIMELINE_ROW_HEIGHT))
		_style_item(item)


func _on_host_colors_changed() -> void:
	_restyle()
	queue_redraw()


func _on_item_selected() -> void:
	if _suppress_select:
		return
	var item := get_selected()
	var previous := _selected_event_id
	_selected_event_id = int(item.get_meta(&"event_id", -1)) if item != null else -1
	_retint_selection_change(previous)
	row_selected.emit(_selected_event_id)


func _on_nothing_selected() -> void:
	if _suppress_select or _selected_event_id < 0:
		return
	var previous := _selected_event_id
	_selected_event_id = -1
	deselect_all()
	_retint_selection_change(previous)
	row_selected.emit(-1)


func _on_item_mouse_selected(mouse_position: Vector2, mouse_button_index: int) -> void:
	if mouse_button_index != MOUSE_BUTTON_LEFT or get_column_at_position(mouse_position) != COLUMN_CHEVRON:
		return
	var item := get_item_at_position(mouse_position)
	if item == null:
		return
	var index := _items.find(item)
	if index < 0:
		return
	var row: RowProjection.Row = _rows[index]
	if row.can_collapse_turn:
		# Re-projecting frees items; never do that inside the Tree's own input handling.
		chevron_clicked.emit.call_deferred(row.event_id)


func _hook_scroll_bar() -> void:
	if _scroll_bar != null and is_instance_valid(_scroll_bar):
		return
	for child: Node in get_children(true):
		if child is VScrollBar:
			_scroll_bar = child
			_scroll_bar.value_changed.connect(_on_scroll_value_changed)
			return


func _on_scroll_value_changed(_value: float) -> void:
	_tail.call(&"notify_user_scroll")


func _distance_from_bottom() -> float:
	if _scroll_bar == null or not is_instance_valid(_scroll_bar):
		return 0.0
	return TailFollow.distance_from_bottom(_scroll_bar.max_value, _scroll_bar.page, _scroll_bar.value) / TryllTheme.editor_scale()


func _scroll_to_end() -> void:
	if _items.is_empty() or not is_inside_tree():
		return
	_tail.call(&"begin_programmatic_scroll")
	await get_tree().process_frame
	if is_instance_valid(self) and not _items.is_empty():
		scroll_to_item(_items[_items.size() - 1])
	if is_instance_valid(self):
		_tail.call(&"end_programmatic_scroll")
