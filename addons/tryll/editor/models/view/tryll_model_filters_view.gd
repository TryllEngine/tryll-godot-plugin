# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Filters column of the Model Manager dock: search, the four filter dimensions, project totals, Reset filters.
##
## Port of [code]BuildLeft[/code] of Unity's [code]TryllModelManagerWindow[/code] (spec 05 section 2.1). PanelTint
## background with a hairline on the right, the header [code]FILTERS[/code], then a scrolling column: the search
## field (no label; lower-cased substring match on the model name or HuggingFace repo), the foldouts
## [code]Model type[/code], [code]Engine[/code], [code]Download status[/code] (folded) and
## [code]Project registration[/code] with one row per value (checkbox, a label that toggles it when clicked, the
## count of rows with that value), the foldout [code]Project totals[/code] and the [code]Reset filters[/code] button.
## [br][br]
## The view edits the dock's [code]Rows.Filters[/code] object directly and emits [signal filters_changed]
## afterwards; [signal reset_requested] asks the dock to reset everything (it calls [method sync_from_filters]
## when done). Counts and totals come from the dock through [method set_counts] and [method set_totals].

## Emitted after the search text or a checkbox changed the filters.
signal filters_changed()
## Emitted when Reset filters is pressed (the dock resets the filters and the sort).
signal reset_requested()

const P := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")
const Rows := preload("res://addons/tryll/editor/models/logic/tryll_model_rows.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Filter dimensions in foldout order (the first four entries of [code]P.FILTER_FOLDOUTS[/code]).
const DIMENSIONS: Array[String] = ["type", "engine", "status", "registration"]
## Minimum width of a count label (unscaled pixels).
const COUNT_MIN_WIDTH := 24.0
## Node name of the search field.
const NAME_SEARCH := "Search"
## Node name of the Reset filters button.
const NAME_RESET := "ResetFilters"

var _filters: Rows.Filters = null
var _header: PanelContainer
var _search_box: PanelContainer
var _search: LineEdit
var _foldouts: Array[FoldableContainer] = []
var _checks: Dictionary = {}       # "dimension:value" -> CheckBox
var _values: Dictionary = {}       # "dimension:value" -> value (int or String)
var _counts: Dictionary = {}       # "dimension:value" -> Label
var _row_labels: Array[Label] = []
var _total_keys: Array[Label] = []
var _total_values: Array[Label] = []
var _reset: Button
var _syncing: bool = false


func _init() -> void:
	name = "Filters"
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override(&"separation", 0)
	add_child(column)

	_header = TryllTheme.panel_header(P.FILTERS_HEADER)
	_header.name = "Header"
	column.add_child(_header)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var body := VBoxContainer.new()
	body.name = "Body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)

	_search_box = PanelContainer.new()
	_search_box.name = "SearchBox"
	body.add_child(_search_box)
	_search = LineEdit.new()
	_search.name = NAME_SEARCH
	_search.clear_button_enabled = true
	_search.text_changed.connect(_on_search_changed)
	_search_box.add_child(_search)

	for i in DIMENSIONS.size():
		var spec: Array = P.FILTER_FOLDOUTS[i]
		var foldout := _make_foldout(str(spec[0]), bool(spec[1]), DIMENSIONS[i])
		var rows := VBoxContainer.new()
		rows.name = "Rows"
		foldout.add_child(rows)
		for value: Variant in Rows.filter_values(DIMENSIONS[i]):
			rows.add_child(_make_filter_row(DIMENSIONS[i], value))
		body.add_child(foldout)

	var totals_spec: Array = P.FILTER_FOLDOUTS[DIMENSIONS.size()]
	var totals := _make_foldout(str(totals_spec[0]), bool(totals_spec[1]), "totals")
	var lines := VBoxContainer.new()
	lines.name = "Lines"
	totals.add_child(lines)
	for label_text: String in ["Production", "Experimental", "Downloaded on disk", "Disk usage", "Ships in build"]:
		lines.add_child(_make_total_line(label_text))
	body.add_child(totals)

	var reset_box := MarginContainer.new()
	reset_box.name = "ResetBox"
	body.add_child(reset_box)
	_reset = Button.new()
	_reset.name = NAME_RESET
	_reset.text = P.RESET_FILTERS_TEXT
	_reset.pressed.connect(func() -> void: reset_requested.emit())
	reset_box.add_child(_reset)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Binds the filters object the view edits and shows its state.
func set_filters(filters: Rows.Filters) -> void:
	_filters = filters
	sync_from_filters()


## Puts the search text and every checkbox back in line with the filters object (after a reset). Emits nothing.
func sync_from_filters() -> void:
	if _filters == null:
		return
	_syncing = true
	if _search.text.to_lower() != _filters.search:
		_search.text = _filters.search
	for key: String in _checks.keys():
		var dimension := key.get_slice(":", 0)
		(_checks[key] as CheckBox).set_pressed_no_signal(_filters.is_checked(dimension, _values[key]))
	_syncing = false


## Shows the per-value counts of [code]Rows.counts()[/code].
func set_counts(counts: Dictionary) -> void:
	for key: String in _counts.keys():
		var dimension := key.get_slice(":", 0)
		var by_value: Dictionary = counts.get(dimension, {})
		(_counts[key] as Label).text = str(int(by_value.get(_values[key], 0)))


## Shows the project totals of [code]Rows.totals()[/code] ([code]texts[/code], in display order).
func set_totals(totals: Dictionary) -> void:
	var texts: Array = totals.get("texts", [])
	for i in mini(texts.size(), _total_values.size()):
		var pair: Array = texts[i]
		_total_values[i].text = str(pair[1])


## The count shown next to [param value] of [param dimension] ([code]-1[/code] when there is no such row).
func debug_count(dimension: String, value: Variant) -> int:
	var key := _key(dimension, value)
	return int((_counts[key] as Label).text) if _counts.has(key) else -1


## Whether the checkbox of [param value] in [param dimension] is checked.
func debug_is_checked(dimension: String, value: Variant) -> bool:
	var key := _key(dimension, value)
	return _checks.has(key) and (_checks[key] as CheckBox).button_pressed


## Toggles the checkbox of [param value] in [param dimension] as a click would.
func debug_set_checked_for_tests(dimension: String, value: Variant, checked: bool) -> void:
	var key := _key(dimension, value)
	if _checks.has(key):
		(_checks[key] as CheckBox).button_pressed = checked


## Clicks the label of a filter row (it toggles the checkbox, as in Unity).
func debug_click_label_for_tests(dimension: String, value: Variant) -> void:
	var key := _key(dimension, value)
	if _checks.has(key):
		var check := _checks[key] as CheckBox
		check.button_pressed = not check.button_pressed


## Types [param text] into the search field.
func debug_set_search_for_tests(text: String) -> void:
	_search.text = text
	_on_search_changed(text)


## Presses Reset filters.
func debug_reset_for_tests() -> void:
	_reset.pressed.emit()


## The totals texts shown, in display order.
func debug_totals() -> PackedStringArray:
	var result := PackedStringArray()
	for label: Label in _total_values:
		result.append(label.text)
	return result


## The foldout titles with their folded state: [code][[title, folded], ...][/code].
func debug_foldouts() -> Array:
	var result: Array = []
	for foldout: FoldableContainer in _foldouts:
		result.append([foldout.title, foldout.folded])
	return result


# ── Building ────────────────────────────────────────────────────────────────

func _make_foldout(title: String, open: bool, id: String) -> FoldableContainer:
	var foldout := FoldableContainer.new()
	foldout.name = "Foldout_" + id
	foldout.title = title
	foldout.folded = not open
	_foldouts.append(foldout)
	return foldout


func _make_filter_row(dimension: String, value: Variant) -> Control:
	var key := _key(dimension, value)
	var row := HBoxContainer.new()
	row.name = "Row_" + key.replace(":", "_").validate_node_name()
	var check := CheckBox.new()
	check.name = "Check"
	check.focus_mode = Control.FOCUS_NONE
	check.toggled.connect(_on_check_toggled.bind(dimension, value))
	row.add_child(check)
	var label := Label.new()
	label.name = "Label"
	label.text = Rows.filter_label(dimension, value)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.gui_input.connect(_on_label_input.bind(check))
	row.add_child(label)
	var count := Label.new()
	count.name = "Count"
	count.text = "0"
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(count)
	_checks[key] = check
	_values[key] = value
	_counts[key] = count
	_row_labels.append(label)
	return row


func _make_total_line(label_text: String) -> Control:
	var row := HBoxContainer.new()
	row.name = "Total_" + label_text.validate_node_name().replace(" ", "")
	var key := Label.new()
	key.name = "Key"
	key.text = label_text
	key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(key)
	var value := Label.new()
	value.name = "Value"
	value.text = "0"
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value)
	_total_keys.append(key)
	_total_values.append(value)
	return row


# ── Events ──────────────────────────────────────────────────────────────────

func _on_search_changed(text: String) -> void:
	if _syncing or _filters == null:
		return
	if text.to_lower() == _filters.search:
		return
	_filters.set_search(text)
	filters_changed.emit()


func _on_check_toggled(checked: bool, dimension: String, value: Variant) -> void:
	if _syncing or _filters == null:
		return
	_filters.set_checked(dimension, value, checked)
	filters_changed.emit()


func _on_label_input(event: InputEvent, check: CheckBox) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		check.button_pressed = not check.button_pressed


func _restyle() -> void:
	var fill := TryllTheme.flat_box(TryllTheme.panel_tint())
	fill.border_color = TryllTheme.hairline()
	fill.border_width_right = TryllTheme.pxi(1.0)
	add_theme_stylebox_override(&"panel", fill)
	_header.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(12, 7, 12, 7)))
	TryllTheme.style_label(_header.get_node("Label") as Label, TryllTheme.dim(), 10.0, true)
	_search_box.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(8, 8, 8, 8)))
	for label: Label in _row_labels:
		label.add_theme_color_override(&"font_color", TryllTheme.txt())
	for count: Label in _counts.values():
		TryllTheme.style_label(count, TryllTheme.dim(), 11.0)
		count.custom_minimum_size = Vector2(TryllTheme.px(COUNT_MIN_WIDTH), 0.0)
	for key: Label in _total_keys:
		TryllTheme.style_label(key, TryllTheme.dim(), 11.0)
	for i in _total_values.size():
		var is_ship := i == _total_values.size() - 1
		TryllTheme.style_label(_total_values[i], TryllTheme.ok() if is_ship else TryllTheme.txt(), 11.0, true)
	var reset_box := _reset.get_parent() as MarginContainer
	for side: StringName in [&"margin_left", &"margin_top", &"margin_right", &"margin_bottom"]:
		reset_box.add_theme_constant_override(side, TryllTheme.pxi(8.0))


static func _key(dimension: String, value: Variant) -> String:
	return "%s:%s" % [dimension, str(value)]
