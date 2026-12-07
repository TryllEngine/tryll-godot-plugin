# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Dialog Lab Grid (spec 06 3.9 "Grid"; Unity [code]TryllDialogLabWindow.BuildColumnHeader[/code] /
## [code]BuildGrid[/code]): every sample side by side, turn by turn.
##
## [method build_header] makes the sticky column header that sits above the vertical scroll: row 1 one group per
## variant spanning its samples (swatch, label, dim [code]· {agent} · {diff_label}[/code]), row 2 one header per sample
## (id, [code]seed {n}[/code], pin button [code]⊙[/code]), then the horizontal scroll bar every row shares.
## [method build_body] fills the vertical stage: with several dialogues a header at each dialogue's first step (caret,
## [code]DIALOGUE {d+1} · {name}[/code], size, passed chip; click folds it), then per shown turn a full-width
## [b]band[/b] ([code]YOU · TURN {step+1}[/code], the user line, a chip per authored check) and a [b]cell row[/b].
## [br][br]
## Bands sit outside the horizontally scrolling rows, so they always span the visible width (the stand-in for
## [code]position: sticky[/code]). Each cell row and the header clip their content and move it by one shared offset,
## driven by the header's scroll bar (also Shift+wheel or a sideways wheel over any row); a plain wheel scrolls the page.
## A cell's background shows its status (Error, Skipped, CheckFail washes, else the assistant bubble; selected
## highlighted), its outline the pins (A accent, B warning), its body is clipped to the density's line count, its
## footer holds the chips and a 3 px timing bar (except Skipped). Click selects, Shift-click also pins the column.
## [br][br]
## The dock owns the state; this builder reads it from the members below and reports clicks through the callables.
## [method cell_meta] describes every built cell for tests.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabDataset := preload("res://addons/tryll/editor/dialog_lab/io/lab_dataset.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Tooltip of the pin button.
const PIN_TOOLTIP := "Pin this column for the A/B prompt diff"
## Tooltip of a folded dialogue header.
const EXPAND_TOOLTIP := "Expand this dialogue"
## Tooltip of an open dialogue header.
const COLLAPSE_TOOLTIP := "Collapse this dialogue"
## Node type of a canned answer (the [code]canned[/code] chip).
const CANNED_NODE_TYPE := "CannedResponseNode"
## Pixels (unscaled) one wheel step moves the columns.
const WHEEL_STEP := 60.0
## Horizontal padding (unscaled px) of the header and the rows.
const ROW_PADDING := 10.0

## The [code]lab_dataset.gd[/code] Dataset shown.
var dataset: LabDataset.Dataset = null
## Its cells by key ([code]LabCell[/code]s).
var cells: Dictionary = {}
## Key of the selected cell, or [code]""[/code].
var selected_key: String = ""
## Sample id pinned as A, or [code]""[/code].
var pin_a: String = ""
## Sample id pinned as B, or [code]""[/code].
var pin_b: String = ""
## Folded dialogue indices (keys).
var collapsed: Dictionary = {}
## Density 0..2 (index into [constant Contract.DENSITY_LINES]).
var density: int = 1
## Cell width (unscaled px).
var cell_width: float = Contract.CELL_WIDTH_MEDIUM
## The shared column offset (screen px).
var h_offset: float = 0.0
## [code]func(key: String, shift: bool)[/code]: a cell was clicked.
var on_select: Callable = Callable()
## [code]func(sample_id: String)[/code]: a pin button was pressed.
var on_pin: Callable = Callable()
## [code]func(dialogue: int)[/code]: a dialogue header was clicked.
var on_toggle_dialogue: Callable = Callable()
## [code]func(offset: float)[/code]: the shared column offset changed.
var on_h_offset: Callable = Callable()

var _rows: Array[ClipRow] = []
var _bar: HScrollBar = null
var _syncing: bool = false
var _meta: Dictionary = {}
var _band_by_turn: Dictionary = {}


## A row that clips its [member content] and moves it left by the shared offset.
class ClipRow:
	extends Control
	## The moving content.
	var content: Control = null
	var _grid: WeakRef = null

	func _init(row_content: Control, grid: RefCounted) -> void:
		content = row_content
		_grid = weakref(grid)
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_PASS
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(content)
		content.minimum_size_changed.connect(fit)
		resized.connect(_on_resized)

	func _ready() -> void:
		fit()

	## Sizes the content to its minimum and this row to the content's height.
	func fit() -> void:
		if content == null:
			return
		var wanted := content.get_combined_minimum_size()
		content.size = wanted
		if not is_equal_approx(custom_minimum_size.y, wanted.y):
			custom_minimum_size = Vector2(0, wanted.y)
		_on_resized()

	## Moves the content to [param offset] (screen px).
	func shift_to(offset: float) -> void:
		if content != null:
			content.position = Vector2(-offset, 0)

	## Width of the content (screen px).
	func content_width() -> float:
		return content.size.x if content != null else 0.0

	func _on_resized() -> void:
		var grid: Variant = _grid.get_ref() if _grid != null else null
		if grid != null:
			grid.call(&"_update_bar")

	func _gui_input(event: InputEvent) -> void:
		var button := event as InputEventMouseButton
		if button == null or not button.pressed:
			return
		var direction := 0
		match button.button_index:
			MOUSE_BUTTON_WHEEL_LEFT:
				direction = -1
			MOUSE_BUTTON_WHEEL_RIGHT:
				direction = 1
			MOUSE_BUTTON_WHEEL_UP:
				direction = -1 if button.shift_pressed else 0
			MOUSE_BUTTON_WHEEL_DOWN:
				direction = 1 if button.shift_pressed else 0
		if direction == 0:
			return
		var grid: Variant = _grid.get_ref() if _grid != null else null
		if grid != null:
			grid.call(&"scroll_by", float(direction) * TryllTheme.px(WHEEL_STEP) * maxf(1.0, button.factor))
		accept_event()


## The sticky header: variant groups, sample headers and the shared horizontal scroll bar.
func build_header() -> Control:
	_rows.clear()
	_meta.clear()
	_band_by_turn.clear()
	var box := VBoxContainer.new()
	box.name = "GridHeader"
	box.add_theme_constant_override(&"separation", TryllTheme.pxi(3.0))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(3.0))
	var groups := HBoxContainer.new()
	groups.name = "Variants"
	groups.add_theme_constant_override(&"separation", TryllTheme.pxi(TryllTheme.GAP))
	for v: LabDataset.LabVariant in dataset.variants:
		groups.add_child(_variant_group(v))
	column.add_child(groups)
	var heads := HBoxContainer.new()
	heads.name = "Samples"
	heads.add_theme_constant_override(&"separation", TryllTheme.pxi(TryllTheme.GAP))
	for s: LabDataset.LabSample in dataset.samples:
		heads.add_child(_sample_header(s))
	column.add_child(heads)
	box.add_child(_padded(_clip(column), 4.0))
	_bar = HScrollBar.new()
	_bar.name = "ColumnScroll"
	_bar.value_changed.connect(_on_bar_changed)
	box.add_child(_padded(_bar, 0.0))
	return box


## Adds the dialogue headers, bands and cell rows to [param parent]. Returns the band of flat turn
## [param jump_turn] (a Statistics jump target), or null.
func build_body(parent: VBoxContainer, jump_turn: int = -1) -> Control:
	var grouped := dataset.total_dialogues > 1
	var jump_target: Control = null
	for ti in dataset.turns.size():
		var t: LabDataset.LabTurn = dataset.turns[ti]
		if grouped and t.step_index == 0:
			parent.add_child(_dialogue_header(t.dialogue_index))
		if grouped and collapsed.has(t.dialogue_index):
			continue
		var band := _band(ti)
		_band_by_turn[ti] = band
		if ti == jump_turn:
			jump_target = band
		parent.add_child(band)
		parent.add_child(_padded(_clip(_cell_row(ti)), 0.0))
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(0, TryllTheme.px(24.0))
	parent.add_child(pad)
	return jump_target


## Moves every row to the shared offset [param offset] (screen px; clamped to the scroll range).
func set_h_offset(offset: float) -> void:
	h_offset = maxf(0.0, offset)
	if _bar != null and is_instance_valid(_bar) and _view_width() > 0.0:
		_syncing = true
		_bar.value = h_offset
		_syncing = false
	for row: ClipRow in _rows:
		if is_instance_valid(row):
			row.shift_to(h_offset)


## Scrolls the columns by [param delta] screen px.
func scroll_by(delta: float) -> void:
	_apply_offset(h_offset + delta)


## Scrolls so that sample column [param column] is fully visible (no change when it already is).
func reveal_column(column: int) -> void:
	if column < 0:
		return
	var width := TryllTheme.px(cell_width)
	var gap := TryllTheme.px(TryllTheme.GAP)
	var x := float(column) * (width + gap)
	var view := _view_width()
	if view <= 0.0 or (x >= h_offset and x + width <= h_offset + view):
		return
	_apply_offset(x)


## The band of flat turn [param turn_index] built by the last [method build_body], or null (folded).
func band_of(turn_index: int) -> Control:
	var band: Variant = _band_by_turn.get(turn_index)
	return band as Control if band != null and is_instance_valid(band) else null


## Every built cell by key: [code]{status: String (Ok, CheckFail, Error, Skipped), pin: "A" | "B" | "",
## selected: bool, text: String, chips: PackedStringArray, timing_bar: bool}[/code].
func cell_meta() -> Dictionary:
	return _meta.duplicate(true)


## The cell control of [param key] built by the last [method build_body], or null.
func cell_control(key: String) -> Control:
	var entry: Variant = _meta.get(key)
	if entry == null:
		return null
	var control: Variant = (entry as Dictionary).get("control")
	return control as Control if control != null and is_instance_valid(control) else null


## Lines a body of [param text] takes at [param width] unscaled px (Unity's estimate:
## [code]ceil(len / max(8, (width - 24) / 6.2))[/code]).
static func estimate_lines(text: String, width: float) -> int:
	var per_line := maxf(8.0, (width - 24.0) / 6.2)
	return ceili(float(text.length()) / per_line)


## The duration chip text of [param ms] milliseconds ([code]{ms/1000:0.00}s[/code]).
static func seconds_text(ms: int) -> String:
	return "%.2fs" % (float(ms) / 1000.0)


func _variant_group(v: LabDataset.LabVariant) -> Control:
	var count := 0
	for s: LabDataset.LabSample in dataset.samples:
		if s.variant_id == v.id:
			count += 1
	var group := PanelContainer.new()
	group.name = "Variant" + v.id
	var width := float(count) * TryllTheme.px(cell_width) + float(maxi(0, count - 1)) * TryllTheme.px(TryllTheme.GAP)
	group.custom_minimum_size = Vector2(width, 0)
	group.clip_contents = true
	group.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel2(), TryllTheme.RADIUS_HEADER,
			TryllTheme.line2(), 1, Vector4(8, 2, 8, 2)))
	var row := HBoxContainer.new()
	row.add_child(TryllTheme.swatch(v.color))
	var label := Label.new()
	label.name = "Label"
	label.text = v.label
	TryllTheme.style_label(label, TryllTheme.txt(), 0.0, true)
	row.add_child(label)
	var diff := Label.new()
	diff.name = "Diff"
	diff.text = "· %s" % v.diff_label if v.agent_name.is_empty() else "· %s · %s" % [v.agent_name, v.diff_label]
	diff.clip_text = true
	diff.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	diff.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	diff.tooltip_text = diff.text
	diff.mouse_filter = Control.MOUSE_FILTER_PASS
	TryllTheme.style_label(diff, TryllTheme.faint())
	row.add_child(diff)
	group.add_child(row)
	return group


func _sample_header(s: LabDataset.LabSample) -> Control:
	var head := PanelContainer.new()
	head.name = "Sample" + s.id
	head.custom_minimum_size = Vector2(TryllTheme.px(cell_width), 0)
	head.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel2(), TryllTheme.RADIUS_HEADER,
			TryllTheme.line2(), 1, Vector4(8, 2, 6, 2)))
	var row := HBoxContainer.new()
	var id := Label.new()
	id.text = s.id
	TryllTheme.style_label(id, TryllTheme.txt(), 0.0, true)
	row.add_child(id)
	var seed_label := Label.new()
	seed_label.text = "seed %d" % s.seed
	TryllTheme.style_label(seed_label, TryllTheme.faint())
	row.add_child(seed_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	var pinned := s.id == pin_a or s.id == pin_b
	var pin := Button.new()
	pin.name = "Pin"
	pin.text = "⊙"
	pin.flat = true
	pin.focus_mode = Control.FOCUS_NONE
	pin.tooltip_text = PIN_TOOLTIP
	var pin_color := TryllTheme.accent() if pinned else TryllTheme.faint()
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color"]:
		pin.add_theme_color_override(state, pin_color)
	pin.set_meta(&"tryll_pinned", pinned)
	pin.pressed.connect(func() -> void:
		if on_pin.is_valid():
			on_pin.call(s.id))
	row.add_child(pin)
	head.add_child(row)
	return head


func _dialogue_header(d: int) -> Control:
	var dlg: LabDataset.LabDialogue = dataset.dialogues[d]
	var is_collapsed := collapsed.has(d)
	var generated := 0
	var passed := 0
	for ti in range(dlg.first_turn, dlg.first_turn + dlg.turn_count):
		if (dataset.turns[ti] as LabDataset.LabTurn).seeded:
			continue
		for s: LabDataset.LabSample in dataset.samples:
			generated += 1
			var cell: Variant = cells.get(LabDataset.cell_key(s.id, ti))
			if cell != null and dataset.status_of(cell) == LabData.CellStatus.OK:
				passed += 1
	var margin := MarginContainer.new()
	margin.name = "Dialogue%d" % d
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(ROW_PADDING))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(ROW_PADDING))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(14.0))
	var head := PanelContainer.new()
	head.name = "Header"
	head.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel(), 6.0, TryllTheme.line(), 1,
			Vector4(6, 5, 10, 5)))
	head.tooltip_text = EXPAND_TOOLTIP if is_collapsed else COLLAPSE_TOOLTIP
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.gui_input.connect(func(event: InputEvent) -> void:
		var button := event as InputEventMouseButton
		if button != null and button.pressed and button.button_index == MOUSE_BUTTON_LEFT and on_toggle_dialogue.is_valid():
			on_toggle_dialogue.call(d))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var caret := Label.new()
	caret.name = "Caret"
	caret.text = "▸" if is_collapsed else "▾"
	caret.custom_minimum_size = Vector2(TryllTheme.px(14.0), 0)
	caret.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	TryllTheme.style_label(caret, TryllTheme.faint())
	row.add_child(caret)
	var title := Label.new()
	title.name = "Title"
	title.text = "DIALOGUE %d · %s" % [d + 1, dlg.name]
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	TryllTheme.style_label(title, TryllTheme.txt(), 0.0, true)
	row.add_child(title)
	var size_label := Label.new()
	size_label.name = "Size"
	size_label.text = "%d turns%s" % [dlg.turn_count, " (%d seeded)" % dlg.seeded_turns if dlg.seeded_turns > 0 else ""]
	TryllTheme.style_label(size_label, TryllTheme.dim())
	row.add_child(size_label)
	var all_ok := passed == generated
	var chip := TryllTheme.chip("%d/%d turns passed" % [passed, generated],
			TryllTheme.ok() if all_ok else TryllTheme.warn(),
			TryllTheme.ok_bg() if all_ok else TryllTheme.warn_bg(),
			TryllTheme.ok_border() if all_ok else TryllTheme.warn_border())
	chip.name = "Passed"
	row.add_child(chip)
	for child: Node in row.get_children():
		(child as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(row)
	margin.add_child(head)
	return margin


func _band(ti: int) -> Control:
	var t: LabDataset.LabTurn = dataset.turns[ti]
	var margin := MarginContainer.new()
	margin.name = "Band%d" % ti
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(ROW_PADDING))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(ROW_PADDING))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(6.0))
	var band := PanelContainer.new()
	band.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.user_bub(), TryllTheme.RADIUS_BAND,
			Color.TRANSPARENT, 0, Vector4(11, 5, 11, 6)))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	var who := Label.new()
	who.name = "Who"
	who.text = "YOU · TURN %d%s" % [t.step_index + 1, " · SEEDED" if t.seeded else ""]
	TryllTheme.style_label(who, TryllTheme.wash(Color.WHITE, 0.7), 10.0, true)
	column.add_child(who)
	var user := Label.new()
	user.name = "User"
	user.text = t.user
	user.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	TryllTheme.style_label(user, TryllTheme.band_text())
	column.add_child(user)
	var chips := HFlowContainer.new()
	chips.name = "Checks"
	chips.add_theme_constant_override(&"h_separation", TryllTheme.pxi(3.0))
	chips.add_theme_constant_override(&"v_separation", TryllTheme.pxi(3.0))
	for check: Variant in t.checks:
		chips.add_child(TryllTheme.chip(str((check as LabData.LabCheck).label), TryllTheme.dim(), TryllTheme.chip_bg(),
				TryllTheme.line2()))
	column.add_child(chips)
	band.add_child(column)
	margin.add_child(band)
	return margin


func _cell_row(ti: int) -> Control:
	var row := HBoxContainer.new()
	row.name = "Cells%d" % ti
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(TryllTheme.GAP))
	for s: LabDataset.LabSample in dataset.samples:
		var cell: Variant = cells.get(LabDataset.cell_key(s.id, ti))
		if cell != null:
			row.add_child(_cell(cell as LabDataset.LabCell))
	return row


func _cell(c: LabDataset.LabCell) -> Control:
	var status := dataset.status_of(c)
	var selected := selected_key == c.key
	var bg := TryllTheme.asst_bub()
	if selected:
		bg = TryllTheme.sel_bub()
	elif status == LabData.CellStatus.ERROR:
		bg = TryllTheme.err_cell()
	elif status == LabData.CellStatus.SKIPPED:
		bg = TryllTheme.skip_cell()
	elif status == LabData.CellStatus.CHECK_FAIL:
		bg = TryllTheme.warn_bg()
	var pin := "A" if c.sample_id == pin_a else ("B" if c.sample_id == pin_b else "")
	var outline := TryllTheme.accent() if pin == "A" else (TryllTheme.warn() if pin == "B" else TryllTheme.line2())

	var panel := PanelContainer.new()
	panel.name = "Cell_" + c.key.replace(":", "_")
	panel.custom_minimum_size = Vector2(TryllTheme.px(cell_width), 0)
	panel.clip_contents = true
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(bg, 10.0, outline, 1, Vector4(9, 6, 9, 5)))
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	panel.add_child(column)

	var max_lines: int = Contract.DENSITY_LINES[clampi(density, 0, Contract.DENSITY_LINES.size() - 1)]
	var body := Label.new()
	body.name = "Body"
	body.text = c.text
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if max_lines > 0:
		body.max_lines_visible = max_lines
		body.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var muted := status == LabData.CellStatus.ERROR or status == LabData.CellStatus.SKIPPED
	TryllTheme.style_label(body, TryllTheme.dim() if muted else TryllTheme.cell_body())
	if muted:
		var italic := _italic_font()
		if italic != null:
			body.add_theme_font_override(&"font", italic)
	column.add_child(body)

	var foot := HFlowContainer.new()
	foot.name = "Footer"
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	foot.add_theme_constant_override(&"h_separation", TryllTheme.pxi(3.0))
	foot.add_theme_constant_override(&"v_separation", TryllTheme.pxi(3.0))
	var chips := PackedStringArray()
	if status == LabData.CellStatus.ERROR:
		_add_chip(foot, chips, "⨯ ERROR", TryllTheme.err(), TryllTheme.err_bg(), TryllTheme.err_border())
	elif status == LabData.CellStatus.SKIPPED:
		_add_chip(foot, chips, "⊘ not run", TryllTheme.faint(), TryllTheme.chip_bg(), TryllTheme.line2())
	else:
		_add_chip(foot, chips, seconds_text(c.ms), TryllTheme.dim(), TryllTheme.chip_bg(), TryllTheme.line2())
		_add_chip(foot, chips, "%dw" % c.words, TryllTheme.dim(), TryllTheme.chip_bg(), TryllTheme.line2())
		for node: Variant in c.route:
			if str((node as LabDataset.LabRouteNode).type) == CANNED_NODE_TYPE:
				_add_chip(foot, chips, "canned", TryllTheme.warn(), TryllTheme.warn_bg(), TryllTheme.warn_border())
				break
		if not c.failed.is_empty():
			for f: Variant in c.failed:
				var outcome := f as LabData.CheckOutcome
				var label := outcome.label if not outcome.label.is_empty() else outcome.kind
				var chip := _add_chip(foot, chips, "✗ " + label, TryllTheme.warn(), TryllTheme.warn_bg(),
						TryllTheme.warn_border())
				# A check message can be a whole sentence: cut it at the card's width, keep it in the tooltip.
				_cap_chip_width(chip, TryllTheme.px(cell_width - 18.0))
				chip.tooltip_text = label
				chip.mouse_filter = Control.MOUSE_FILTER_PASS
		else:
			_add_chip(foot, chips, "✓ checks", TryllTheme.ok(), TryllTheme.ok_bg(), TryllTheme.ok_border())
		if max_lines > 0 and estimate_lines(c.text, cell_width) > max_lines:
			_add_chip(foot, chips, "⋯ more", TryllTheme.faint(), TryllTheme.chip_bg(), TryllTheme.line2())
	column.add_child(foot)

	var has_bar := status != LabData.CellStatus.SKIPPED
	if has_bar:
		var bar := TryllTheme.timing_bar(c.route, 3.0)
		bar.name = "TimingBar"
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(bar)

	panel.gui_input.connect(func(event: InputEvent) -> void:
		var button := event as InputEventMouseButton
		if button != null and button.pressed and button.button_index == MOUSE_BUTTON_LEFT and on_select.is_valid():
			on_select.call(c.key, button.shift_pressed))
	_meta[c.key] = {
		"status": LabData.cell_status_name(status), "pin": pin, "selected": selected, "text": c.text,
		"chips": chips, "timing_bar": has_bar, "control": panel,
	}
	return panel


func _add_chip(parent: Control, texts: PackedStringArray, text: String, fg: Color, fill: Color, border: Color) -> Label:
	var chip := TryllTheme.chip(text, fg, fill, border)
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(chip)
	texts.append(text)
	return chip


# Keeps [param chip] at its text width but never wider than [param limit] screen px; longer text ends in an ellipsis.
static func _cap_chip_width(chip: Label, limit: float) -> void:
	var font := chip.get_theme_font(&"font")
	if font == null:
		return
	var text_width := font.get_string_size(chip.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, chip.get_theme_font_size(&"font_size")).x
	var box := chip.get_theme_stylebox(&"normal")
	var padding := box.get_minimum_size().x if box != null else 0.0
	chip.clip_text = true
	chip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	chip.custom_minimum_size = Vector2(minf(text_width + padding + 1.0, maxf(0.0, limit)), 0)


func _clip(content: Control) -> ClipRow:
	var row := ClipRow.new(content, self)
	row.shift_to(h_offset)
	_rows.append(row)
	return row


func _padded(control: Control, top: float) -> MarginContainer:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(ROW_PADDING))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(ROW_PADDING))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(top))
	margin.mouse_filter = Control.MOUSE_FILTER_PASS
	margin.add_child(control)
	return margin


func _view_width() -> float:
	for row: ClipRow in _rows:
		if is_instance_valid(row) and row.size.x > 0.0:
			return row.size.x
	return 0.0


func _content_width() -> float:
	var width := 0.0
	for row: ClipRow in _rows:
		if is_instance_valid(row):
			width = maxf(width, row.content_width())
	return width


func _update_bar() -> void:
	if _bar == null or not is_instance_valid(_bar):
		return
	var view := _view_width()
	var content := _content_width()
	_syncing = true
	_bar.max_value = maxf(content, view)
	_bar.page = view
	_bar.visible = content > view + 0.5
	_bar.value = clampf(h_offset, 0.0, maxf(0.0, content - view))
	_syncing = false
	if not is_equal_approx(_bar.value, h_offset) and view > 0.0 and content > 0.0:
		_apply_offset(_bar.value)


func _apply_offset(offset: float) -> void:
	var view := _view_width()
	var content := _content_width()
	var clamped := clampf(offset, 0.0, maxf(0.0, content - view)) if view > 0.0 and content > 0.0 else maxf(0.0, offset)
	set_h_offset(clamped)
	if on_h_offset.is_valid():
		on_h_offset.call(h_offset)


func _on_bar_changed(value: float) -> void:
	if _syncing:
		return
	h_offset = value
	for row: ClipRow in _rows:
		if is_instance_valid(row):
			row.shift_to(value)
	if on_h_offset.is_valid():
		on_h_offset.call(value)


static func _italic_font() -> Font:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	var editor_theme := Engine.get_singleton(&"EditorInterface").call(&"get_editor_theme") as Theme
	if editor_theme != null and editor_theme.has_font(&"italic", &"EditorFonts"):
		return editor_theme.get_font(&"italic", &"EditorFonts")
	return null
