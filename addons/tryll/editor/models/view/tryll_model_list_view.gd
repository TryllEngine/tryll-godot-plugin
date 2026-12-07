# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## List column of the Model Manager dock: count and sort header, the model rows and the status legend.
##
## Port of [code]BuildMiddle[/code], [code]MakeRow[/code] and [code]BuildLegend[/code] of Unity's
## [code]TryllModelManagerWindow[/code] (spec 05 section 2.1). The header shows
## [code]<filtered> of <total> models[/code] and the [code]Sort[/code] dropdown ([code]Name[/code] |
## [code]Type[/code] | [code]Size[/code] | [code]Status[/code] | [code]Registration[/code], width 130). Each row
## (padding 9/6, bottom hairline; the selected one SelBg with a 3 px Accent left edge) shows the status dot, the
## name over the Dim meta line [code]<Type label>  ·  <engine>[/code], the RAM / VRAM placement pill (registered,
## placement-capable, not Auto), the PROD / EXP / [code]—[/code] registration pill and the size
## ([code]—[/code] Absent, [code]…[/code] Downloading). The wrapping legend under the list explains the dots.
## [br][br]
## A row is a [PanelContainer] named [code]tryll-model-row[/code] (contract); it sits in a holder named
## [code]Row<i>[/code] so that every row keeps that exact name. Clicking a row emits [signal row_selected]; the
## dropdown emits [signal sort_changed]. The dock rebuilds the rows with [method show_rows] after every change.

## Emitted when a row is clicked.
signal row_selected(model_name: String)
## Emitted when the user picks a sort key ([code]P.SortKey[/code]).
signal sort_changed(sort_key: int)

const P := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")
const Rows := preload("res://addons/tryll/editor/models/logic/tryll_model_rows.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Width of the sort dropdown (unscaled pixels).
const SORT_WIDTH := 130.0
## Minimum width of the size column (unscaled pixels).
const SIZE_MIN_WIDTH := 56.0
## Width of the placement pill (unscaled pixels).
const PLACEMENT_PILL_WIDTH := 46.0
## Minimum width of the registration pill (unscaled pixels).
const REGISTRATION_PILL_MIN_WIDTH := 38.0
## Diameter of a status dot (unscaled pixels).
const DOT_SIZE := 9.0
## Node name of the count label.
const NAME_COUNT := "Count"
## Node name of the sort dropdown.
const NAME_SORT := "Sort"

var _header: PanelContainer
var _count_label: Label
var _sort_label: Label
var _sort: OptionButton
var _scroll: ScrollContainer
var _list: VBoxContainer
var _legend_box: PanelContainer
var _legend: HFlowContainer
var _shown: Array[Rows.Row] = []
var _total: int = 0
var _selected: String = ""
var _placement_of: Callable = Callable()


func _init() -> void:
	name = "List"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 0)

	_header = PanelContainer.new()
	_header.name = "Header"
	add_child(_header)
	var head := HBoxContainer.new()
	head.name = "Row"
	_header.add_child(head)
	_count_label = Label.new()
	_count_label.name = NAME_COUNT
	_count_label.text = P.list_count_text(0, 0)
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_count_label)
	_sort_label = Label.new()
	_sort_label.name = "SortLabel"
	_sort_label.text = P.SORT_LABEL
	_sort_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_sort_label)
	_sort = OptionButton.new()
	_sort.name = NAME_SORT
	_sort.focus_mode = Control.FOCUS_NONE
	for i in P.SORT_LABELS.size():
		_sort.add_item(P.SORT_LABELS[i], i)
	_sort.select(P.SortKey.NAME)
	_sort.item_selected.connect(func(index: int) -> void: sort_changed.emit(_sort.get_item_id(index)))
	head.add_child(_sort)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)
	_list = VBoxContainer.new()
	_list.name = "Rows"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", 0)
	_scroll.add_child(_list)

	_legend_box = PanelContainer.new()
	_legend_box.name = "Legend"
	add_child(_legend_box)
	_legend = HFlowContainer.new()
	_legend.name = "Items"
	_legend_box.add_child(_legend)
	_build_legend()
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Shows [param rows] (already filtered and sorted) out of [param total] rows, highlighting [param selected].
## [param placement_of] gives a model's manifest placement ([code]func(name: String) -> int[/code]).
func show_rows(rows: Array[Rows.Row], total: int, selected: String, placement_of: Callable) -> void:
	_shown = rows.duplicate()
	_total = total
	_selected = selected
	_placement_of = placement_of
	_rebuild()


## Selects [param sort_key] in the dropdown without emitting [signal sort_changed].
func set_sort(sort_key: int) -> void:
	var index := _sort.get_item_index(sort_key)
	if index >= 0:
		_sort.select(index)


## The count line shown ([code]<filtered> of <total> models[/code]).
func debug_count_text() -> String:
	return _count_label.text


## Names of the rows shown, in display order.
func debug_row_names() -> PackedStringArray:
	var names := PackedStringArray()
	for row: Rows.Row in _shown:
		names.append(row.name)
	return names


## The sort key selected in the dropdown.
func debug_sort() -> int:
	return _sort.get_selected_id()


## Picks [param sort_key] in the dropdown as the user would (emits [signal sort_changed]).
func debug_pick_sort_for_tests(sort_key: int) -> void:
	set_sort(sort_key)
	sort_changed.emit(sort_key)


## Clicks the row of [param model_name] (emits [signal row_selected]); false when it is not shown.
func debug_click_row_for_tests(model_name: String) -> bool:
	for row: Rows.Row in _shown:
		if row.name == model_name:
			row_selected.emit(model_name)
			return true
	return false


## The texts of one shown row: [code]{name, meta, placement, registration, size, dot_role, selected}[/code], or
## [code]{}[/code] when it is not shown.
func debug_row(model_name: String) -> Dictionary:
	for holder: Node in _list.get_children():
		var panel := holder.get_node_or_null(Contract.NAME_MODEL_ROW) as PanelContainer
		if panel == null or str(panel.get_meta(&"model_name", "")) != model_name:
			continue
		return {
			"name": str(panel.get_meta(&"model_name", "")),
			"meta": (panel.find_child("Meta", true, false) as Label).text,
			"placement": _label_text(panel.find_child("Placement", true, false)),
			"registration": _label_text(panel.find_child("Registration", true, false)),
			"size": _label_text(panel.find_child("Size", true, false)),
			"dot_role": str(panel.get_meta(&"dot_role", "")),
			"selected": bool(panel.get_meta(&"selected", false)),
		}
	return {}


## The legend labels, in display order.
func debug_legend() -> PackedStringArray:
	var labels := PackedStringArray()
	for item: Node in _legend.get_children():
		var label := item.get_node_or_null("Label") as Label
		if label != null:
			labels.append(label.text)
	return labels


## A 9 px status dot for model status [param status] (roles of [code]P.status_dot()[/code]; Local gets a
## 2 px Accent@0.35 ring). Shared with the legend.
static func make_dot(status: int) -> Panel:
	var style := P.status_dot(status)
	var dot := Panel.new()
	dot.name = "Dot"
	dot.custom_minimum_size = Vector2(TryllTheme.px(DOT_SIZE), TryllTheme.px(DOT_SIZE))
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := TryllTheme.flat_box(TryllTheme.color(StringName(str(style["role"]))), 5.0)
	if bool(style["ring"]):
		box.border_color = TryllTheme.wash(TryllTheme.accent(), 0.35)
		box.set_border_width_all(TryllTheme.pxi(2.0))
	dot.add_theme_stylebox_override(&"panel", box)
	dot.set_meta(&"role", str(style["role"]))
	return dot


# ── Building ────────────────────────────────────────────────────────────────

func _rebuild() -> void:
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	for i in _shown.size():
		var holder := MarginContainer.new()
		holder.name = "Row%d" % i
		holder.add_child(_make_row(_shown[i]))
		_list.add_child(holder)
	_count_label.text = P.list_count_text(_shown.size(), _total)


func _make_row(row: Rows.Row) -> Control:
	var selected := row.name == _selected
	# Outer box: the contract name, the click target and the bottom hairline. Inner box: the SelBg fill and the
	# 3 px Accent left edge of the selected row (a StyleBoxFlat has one border colour, so the two need two boxes).
	var panel := PanelContainer.new()
	panel.name = Contract.NAME_MODEL_ROW
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_meta(&"model_name", row.name)
	panel.set_meta(&"selected", selected)
	panel.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline()))
	panel.gui_input.connect(_on_row_input.bind(row.name))
	var body := PanelContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var edge := 3.0 if selected else 0.0
	var fill := TryllTheme.flat_box(TryllTheme.sel_bg() if selected else Color(0, 0, 0, 0), 0.0, Color(0, 0, 0, 0), 0,
		Vector4(9.0 + edge, 6, 10, 6))
	if selected:
		fill.border_color = TryllTheme.accent()
		fill.border_width_left = TryllTheme.pxi(edge)
	body.add_theme_stylebox_override(&"panel", fill)
	panel.add_child(body)

	var line := HBoxContainer.new()
	line.name = "Line"
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override(&"separation", 0)
	body.add_child(line)

	var dot := make_dot(row.status)
	line.add_child(dot)
	panel.set_meta(&"dot_role", str(dot.get_meta(&"role", "")))
	line.add_child(_spacer(9.0))

	var name_column := VBoxContainer.new()
	name_column.name = "NameColumn"
	name_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_column.add_theme_constant_override(&"separation", 0)
	line.add_child(name_column)
	var name_label := Label.new()
	name_label.name = "Name"
	name_label.text = row.name
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.add_theme_color_override(&"font_color", TryllTheme.txt())
	name_column.add_child(name_label)
	var meta := Label.new()
	meta.name = "Meta"
	meta.text = P.row_meta_text(row.catalog_type, row.engine)
	meta.clip_text = true
	meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	TryllTheme.style_label(meta, TryllTheme.dim(), 11.0)
	name_column.add_child(meta)

	# Placement sits left of the registration pill so PROD / EXP / — stay in one column; Auto shows nothing.
	line.add_child(_spacer(4.0))
	var registered := row.registration != P.Registration.NONE
	if P.shows_placement(registered, row.model_type) and _placement_of.is_valid():
		var pill_text := P.placement_pill_text(int(_placement_of.call(row.name)))
		if not pill_text.is_empty():
			line.add_child(_placement_pill(pill_text))
			line.add_child(_spacer(4.0))
	line.add_child(_registration_pill(row.registration))

	line.add_child(_spacer(8.0))
	var size_label := Label.new()
	size_label.name = "Size"
	size_label.text = P.row_size_text(row.status, row.size_bytes)
	size_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	size_label.custom_minimum_size = Vector2(TryllTheme.px(SIZE_MIN_WIDTH), 0.0)
	size_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	TryllTheme.style_label(size_label, TryllTheme.dim(), 11.0)
	line.add_child(size_label)
	return panel


func _placement_pill(text: String) -> Label:
	var pill := Label.new()
	pill.name = "Placement"
	pill.text = text
	pill.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pill.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pill.custom_minimum_size = Vector2(TryllTheme.px(PLACEMENT_PILL_WIDTH), 0.0)
	TryllTheme.style_label(pill, TryllTheme.ok(), 10.0)
	pill.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(TryllTheme.wash(TryllTheme.ok(), 0.12), 8.0))
	return pill


func _registration_pill(registration: int) -> Label:
	var spec := P.registration_pill(registration)
	var fg := TryllTheme.color(StringName(str(spec["role"])))
	var pill := Label.new()
	pill.name = "Registration"
	pill.text = str(spec["text"])
	pill.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pill.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pill.custom_minimum_size = Vector2(TryllTheme.px(REGISTRATION_PILL_MIN_WIDTH), 0.0)
	TryllTheme.style_label(pill, fg, 10.0, true)
	var fill := TryllTheme.wash(fg, 0.12) if bool(spec["filled"]) else Color(0, 0, 0, 0)
	pill.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(fill, 8.0, TryllTheme.wash(fg, 0.5), 1, Vector4(7, 1, 7, 1)))
	return pill


func _spacer(width: float) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(TryllTheme.px(width), 0.0)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer


func _build_legend() -> void:
	for child: Node in _legend.get_children():
		_legend.remove_child(child)
		child.queue_free()
	for i in P.LEGEND.size():
		var entry: Array = P.LEGEND[i]
		var item := HBoxContainer.new()
		item.name = "Item%d" % i
		item.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
		item.add_child(make_dot(int(entry[0])))
		var label := Label.new()
		label.name = "Label"
		label.text = str(entry[1])
		TryllTheme.style_label(label, TryllTheme.dim(), 11.0)
		item.add_child(label)
		var tail := Control.new()
		tail.custom_minimum_size = Vector2(TryllTheme.px(8.0), 0.0)
		item.add_child(tail)
		_legend.add_child(item)


func _on_row_input(event: InputEvent, model_name: String) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		# Deferred: the dock rebuilds the rows on selection, which frees the row handling this event.
		row_selected.emit.call_deferred(model_name)


func _on_host_colors_changed() -> void:
	_restyle()
	_build_legend()
	_rebuild()


func _restyle() -> void:
	_header.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(8, 4, 8, 4)))
	_header.custom_minimum_size = Vector2(0.0, TryllTheme.px(28.0))
	TryllTheme.style_label(_count_label, TryllTheme.dim(), 11.0)
	TryllTheme.style_label(_sort_label, TryllTheme.dim(), 11.0)
	_sort.custom_minimum_size = Vector2(TryllTheme.px(SORT_WIDTH), 0.0)
	var legend_fill := TryllTheme.flat_box(Color(0, 0, 0, 0), 0.0, Color(0, 0, 0, 0), 0, Vector4(8, 4, 8, 4))
	legend_fill.border_color = TryllTheme.hairline()
	legend_fill.border_width_top = TryllTheme.pxi(1.0)
	_legend_box.add_theme_stylebox_override(&"panel", legend_fill)
	_legend.add_theme_constant_override(&"h_separation", TryllTheme.pxi(4.0))
	_legend.add_theme_constant_override(&"v_separation", TryllTheme.pxi(2.0))


static func _label_text(node: Node) -> String:
	var label := node as Label
	return label.text if label != null else ""
