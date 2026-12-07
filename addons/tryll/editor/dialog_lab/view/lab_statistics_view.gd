# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Dialog Lab Statistics view (spec 06 3.9 "Statistics"; Unity [code]TryllDialogLabWindow.BuildStatistics[/code]):
## per-variant pass rates with seed-based intervals, optionally as differences from the first variant, then where the
## failures are.
##
## Numbers come from [code]lab_statistics.gd[/code], the same function the export header uses, over the completed run
## or the partial run trimmed to the dialogues already shown. Top to bottom: the controls (dialogue filter with more
## than one dialogue, [code]Absolute | vs {baseline}[/code] with more than one variant, the [code]95% interval[/code]
## toggle and its hint), three metric blocks ([code]Turns passed[/code], [code]Checks passed[/code],
## [code]Clean dialogues[/code]) with one row per variant (name, a drawn track, the value text), the shape hint line,
## the [code]Where turns fail[/code] table (a failing cell jumps to the Grid) and the [code]Failing checks by type[/code]
## table.
## [br][br]
## The dock owns the state; this builder reads the members below and reports interaction through the callables.
## [method metric_rows] and [method table_cells] describe what was built, for tests.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabStatistics := preload("res://addons/tryll/editor/dialog_lab/core/lab_statistics.gd")
const LabChecks := preload("res://addons/tryll/editor/dialog_lab/core/lab_checks.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const LabDataset := preload("res://addons/tryll/editor/dialog_lab/io/lab_dataset.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Segmented := preload("res://addons/tryll/editor/ui/tryll_segmented.gd")

## Metric block titles, hints and keys, in order.
const METRICS: Array[Dictionary] = [
	{"title": "Turns passed", "hint": "generated turns with every check passing", "key": LabStatistics.METRIC_TURNS},
	{"title": "Checks passed", "hint": "authored checks on generated turns", "key": LabStatistics.METRIC_CHECKS},
	{"title": "Clean dialogues", "hint": "dialogue × seed runs with no failed turn", "key": LabStatistics.METRIC_CLEAN_DIALOGUES},
]
## Value text of a rate with no data.
const NO_DATA := "no data"
## Text of the interval toggle.
const INTERVAL_TEXT := "95% interval"
## Tooltip of the interval toggle when intervals are available.
const INTERVAL_TOOLTIP := "Computed across seeds: each seed's rate is one sample."
## Tooltip of the interval toggle when they are not (%d = the minimum seeds).
const INTERVAL_UNAVAILABLE_TOOLTIP := "Needs at least %d seeds per variant (Repeats)."
## Hint when intervals are not available (%d, %d = the minimum, this run's seeds).
const INTERVAL_HINT := "Intervals need %d+ seeds per variant; this run has %d."
## Title and hint of the per-turn table.
const WHERE_TITLE := "Where turns fail"
const WHERE_HINT := "failed seeds / seeds per generated turn · click a cell to open it in the Grid"
## Title and hint of the per-type table.
const TYPES_TITLE := "Failing checks by type"
const TYPES_HINT := "failed / evaluated"
## Empty texts of the two tables.
const NO_TURNS := "No generated turns."
const NO_CHECKS := "No checks ran."
## Display name of the built-in tool-call gate.
const GATE_NAME := "unexpected tool call (built-in)"
## Range of the delta track: ± 40 points.
const DELTA_RANGE := 0.4
## Widths (unscaled px) of the variant name and the value columns.
const NAME_WIDTH := 170.0
const VALUE_WIDTH := 210.0
## Width (unscaled px) of a table column.
const TABLE_COLUMN_WIDTH := 76.0

## The [code]lab_dataset.gd[/code] Dataset shown (dialogue names and shown count).
var dataset: LabDataset.Dataset = null
## The completed or partial [code]RunResult[/code].
var run: LabData.RunResult = null
## Dialogue filter: -1 = every dialogue.
var dialogue_filter: int = -1
## Show differences from the first variant.
var delta: bool = false
## The user's interval toggle (shown only when available).
var intervals: bool = true
## [code]func(dialogue: int)[/code] (-1 = all).
var on_filter: Callable = Callable()
## [code]func(delta: bool)[/code].
var on_delta: Callable = Callable()
## [code]func()[/code]: the interval toggle was pressed.
var on_toggle_intervals: Callable = Callable()
## [code]func(flat_index: int, variant_index: int)[/code]: a failing table cell was clicked.
var on_jump: Callable = Callable()

var _metric_rows: Array[Dictionary] = []
var _table_cells: Array[Dictionary] = []
var _stats: LabStatistics.Stats = null


## A drawn rate track: ticks, bar and whisker (absolute), or centre tick, whisker and dot (delta).
class RateTrack:
	extends Control
	## True for the delta form.
	var delta_mode: bool = false
	## Absolute: the rate; delta: unused.
	var rate: float = 0.0
	## Interval bounds (absolute) or the difference ± half width (delta).
	var low: float = 0.0
	var high: float = 0.0
	## Delta: the difference.
	var difference: float = 0.0
	## Draw the whisker.
	var show_interval: bool = false
	## The variant colour.
	var swatch: Color = Color.WHITE

	func _init() -> void:
		custom_minimum_size = Vector2(TryllTheme.px(60.0), TryllTheme.px(14.0))
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	## Track x of a delta value [param d] (0..1).
	static func delta_x(d: float) -> float:
		return 0.5 + clampf(d, -DELTA_RANGE, DELTA_RANGE) / DELTA_RANGE * 0.5

	func _draw() -> void:
		var w := size.x
		var unit := TryllTheme.editor_scale()
		if not delta_mode:
			for at: float in [0.25, 0.5, 0.75]:
				draw_rect(Rect2(w * at, 0, maxf(1.0, unit), size.y), TryllTheme.line())
			draw_rect(Rect2(0, 3.0 * unit, w * clampf(rate, 0.0, 1.0), 8.0 * unit), swatch)
			if show_interval:
				_whisker(w * clampf(low, 0.0, 1.0), w * clampf(high, 0.0, 1.0), TryllTheme.txt(), unit)
		else:
			draw_rect(Rect2(w * 0.5, 0, maxf(1.0, unit), size.y), TryllTheme.dim())
			if show_interval:
				_whisker(w * delta_x(low), w * delta_x(high), swatch, unit)
			draw_circle(Vector2(w * delta_x(difference), 7.0 * unit), 5.0 * unit, swatch)

	func _whisker(x0: float, x1: float, color: Color, unit: float) -> void:
		draw_rect(Rect2(x0, 6.0 * unit, maxf(0.0, x1 - x0), 2.0 * unit), color)
		draw_rect(Rect2(x0, 2.0 * unit, 2.0 * unit, 10.0 * unit), color)
		draw_rect(Rect2(x1 - 2.0 * unit, 2.0 * unit, 2.0 * unit, 10.0 * unit), color)


## Builds the view into [param parent].
func build(parent: VBoxContainer) -> void:
	_metric_rows.clear()
	_table_cells.clear()
	if run == null or dataset == null:
		return
	var source := run
	# While a run is still publishing, count only the dialogues already shown.
	if dataset.dialogues.size() < dataset.total_dialogues:
		source = trim_to_shown(run, dataset.dialogues.size())
	var filter := dialogue_filter if dialogue_filter >= 0 and dialogue_filter < dataset.dialogues.size() else -1
	_stats = LabStatistics.compute(source, filter)
	var available := _stats.intervals_available()
	var show_intervals := intervals and available
	var show_delta := delta and _stats.variants.size() > 1

	var margin := MarginContainer.new()
	margin.name = "Statistics"
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(8.0))
	margin.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(24.0))
	parent.add_child(margin)
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override(&"separation", TryllTheme.pxi(3.0))
	margin.add_child(wrap)

	var controls := HFlowContainer.new()
	controls.name = "Controls"
	controls.add_theme_constant_override(&"h_separation", TryllTheme.pxi(10.0))
	if dataset.dialogues.size() > 1:
		var names := PackedStringArray(["All (%d)" % dataset.dialogues.size()])
		for d: LabDataset.LabDialogue in dataset.dialogues:
			names.append(d.name)
		var filter_seg: Segmented = Segmented.new()
		filter_seg.name = "DialogueFilter"
		filter_seg.setup(names, filter + 1)
		filter_seg.selection_changed.connect(func(index: int) -> void:
			if on_filter.is_valid():
				on_filter.call(index - 1))
		controls.add_child(filter_seg)
	if _stats.variants.size() > 1:
		var mode_seg: Segmented = Segmented.new()
		mode_seg.name = "Mode"
		mode_seg.setup(PackedStringArray(["Absolute", "vs " + (_stats.variants[0] as LabStatistics.VariantStats).label]),
				1 if delta else 0)
		mode_seg.selection_changed.connect(func(index: int) -> void:
			if on_delta.is_valid():
				on_delta.call(index == 1))
		controls.add_child(mode_seg)
	var toggle := Button.new()
	toggle.name = "Intervals"
	toggle.text = INTERVAL_TEXT
	toggle.toggle_mode = true
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.button_pressed = show_intervals
	toggle.disabled = not available
	toggle.tooltip_text = INTERVAL_TOOLTIP if available else INTERVAL_UNAVAILABLE_TOOLTIP % LabStatistics.MIN_SEEDS_FOR_INTERVAL
	var on := show_intervals
	TryllTheme.style_button(toggle, TryllTheme.segment_on_bg() if on else TryllTheme.panel2(),
			TryllTheme.segment_on_bg() if on else TryllTheme.chip_hover_bg(),
			TryllTheme.segment_on_text() if on else TryllTheme.txt(), TryllTheme.line2(), 3.0, Vector4(9, 2, 9, 2))
	toggle.pressed.connect(func() -> void:
		if on_toggle_intervals.is_valid():
			on_toggle_intervals.call())
	controls.add_child(toggle)
	if not available:
		var hint := _hint(INTERVAL_HINT % [LabStatistics.MIN_SEEDS_FOR_INTERVAL, _stats.min_seeds()])
		hint.name = "IntervalHint"
		hint.autowrap_mode = TextServer.AUTOWRAP_OFF
		hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		controls.add_child(hint)
	wrap.add_child(controls)

	for metric: Dictionary in METRICS:
		_metric(wrap, metric, show_intervals, show_delta)

	var parts := PackedStringArray()
	for v: LabStatistics.VariantStats in _stats.variants:
		parts.append(shape_text(v))
	var shape := _hint("   ·   ".join(parts))
	shape.name = "Shape"
	var shape_box := MarginContainer.new()
	shape_box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(6.0))
	shape_box.add_child(shape)
	wrap.add_child(shape_box)

	wrap.add_child(_section_title(WHERE_TITLE, WHERE_HINT))
	wrap.add_child(_where_turns_fail())
	wrap.add_child(_section_title(TYPES_TITLE, TYPES_HINT))
	wrap.add_child(_check_types())


## The statistics the last [method build] computed, or null.
func get_stats() -> LabStatistics.Stats:
	return _stats


## Every metric row built: [code]{metric: String (title), label: String, value: String, tooltip: String}[/code].
func metric_rows() -> Array[Dictionary]:
	return _metric_rows.duplicate(true)


## Every table cell built: [code]{table: "where" | "types", row: String, variant: int, text: String, tooltip: String,
## clickable: bool, control: Control}[/code].
func table_cells() -> Array[Dictionary]:
	return _table_cells.duplicate()


## A copy of [param source] keeping only the turns of the first [param shown] dialogues.
static func trim_to_shown(source: LabData.RunResult, shown: int) -> LabData.RunResult:
	var copy := LabData.RunResult.new()
	copy.snapshot = source.snapshot
	copy.server = source.server
	copy.status = source.status
	for sample_item: Variant in source.samples:
		var s := sample_item as LabData.SampleResult
		if s == null:
			continue
		var trimmed := LabData.SampleResult.new()
		trimmed.sample_id = s.sample_id
		trimmed.variant_index = s.variant_index
		trimmed.variant_label = s.variant_label
		trimmed.variant_swatch = s.variant_swatch
		trimmed.repeat = s.repeat
		trimmed.seed = s.seed
		for t: Variant in s.turns:
			if t is LabData.TurnRecord and (t as LabData.TurnRecord).dialogue_index < shown:
				trimmed.turns.append(t)
		copy.samples.append(trimmed)
	return copy


## Absolute value text of [param rate]: [code]{rate% 0.0}% · {passed}/{total}[/code] (+ [code] ± {half% 0.0}[/code]
## with intervals), or [constant NO_DATA].
static func absolute_text(rate: LabStatistics.Rate, with_interval: bool) -> String:
	if rate.total == 0:
		return NO_DATA
	var text := "%s%% · %d/%d" % [TextFormat.fixed(rate.rate() * 100.0, 1), rate.passed, rate.total]
	if with_interval:
		text += " ± %s" % TextFormat.fixed(rate.half_width() * 100.0, 1)
	return text


## Delta value text: [code]{+|-}{diff*100 0.0} pts[/code] (+ [code] ± {half*100 0.0}[/code] and a verdict with
## intervals).
static func delta_text(difference: float, half_width: float, with_interval: bool) -> String:
	var text := "%s%s pts" % ["+" if difference >= 0.0 else "", TextFormat.fixed(difference * 100.0, 1)]
	if not with_interval:
		return text
	text += " ± %s" % TextFormat.fixed(half_width * 100.0, 1)
	if is_clear(difference, half_width):
		return text + (" · higher" if difference > 0.0 else " · lower")
	return text + " · no clear difference"


## True when the interval [code]difference ± half_width[/code] excludes 0.
static func is_clear(difference: float, half_width: float) -> bool:
	return difference - half_width > 0.0 or difference + half_width < 0.0


## The shape hint of one variant: errors, not run, median words and TTFT with their p90.
static func shape_text(v: LabStatistics.VariantStats) -> String:
	return "%s: %d error, %d not run, %s words median (p90 %s), TTFT %s ms (p90 %s)" % [v.label, v.errors, v.not_run,
		_fmt(v.median_words), _fmt(v.p90_words), _fmt(v.median_ttft_ms), _fmt(v.p90_ttft_ms)]


## The table name of a check type: the gate's display name, else the id with [code]_[/code] as spaces.
static func check_type_name(check_type: String) -> String:
	return GATE_NAME if check_type == LabChecks.GATE_UNEXPECTED_TOOL_CALL else check_type.replace("_", " ")


func _metric(parent: VBoxContainer, metric: Dictionary, show_intervals: bool, show_delta: bool) -> void:
	var title := str(metric.title)
	var key := str(metric.key)
	var baseline := (_stats.variants[0] as LabStatistics.VariantStats).label if not _stats.variants.is_empty() else ""
	parent.add_child(_section_title(title, "points vs %s" % baseline if show_delta else str(metric.hint)))
	for vi in _stats.variants.size():
		if show_delta and vi == 0:
			continue
		var v: LabStatistics.VariantStats = _stats.variants[vi]
		var rate := v.metric(key)
		var row := HBoxContainer.new()
		row.name = "%s_%d" % [key, vi]
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(_variant_name(v))
		var track := RateTrack.new()
		track.swatch = v.swatch
		track.show_interval = show_intervals
		row.add_child(track)
		var value := Label.new()
		value.name = "Value"
		value.custom_minimum_size = Vector2(TryllTheme.px(VALUE_WIDTH), 0)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(value)
		if not show_delta:
			track.rate = rate.rate()
			track.low = rate.low()
			track.high = rate.high()
			value.text = absolute_text(rate, show_intervals)
			TryllTheme.style_label(value, TryllTheme.txt())
			row.tooltip_text = "%s — %s: %d of %d%s over %d seeds" % [v.label, title, rate.passed, rate.total,
				", 95%% interval %s–%s%%" % [TextFormat.fixed(rate.low() * 100.0, 1), TextFormat.fixed(rate.high() * 100.0, 1)]
					if show_intervals else "", v.seeds]
		else:
			var diff: Dictionary = _stats.difference_from_baseline(key, vi)
			var difference := float(diff.difference)
			var half := float(diff.half_width)
			track.delta_mode = true
			track.difference = difference
			track.low = difference - half
			track.high = difference + half
			value.text = delta_text(difference, half, show_intervals)
			TryllTheme.style_label(value, TryllTheme.txt() if show_intervals and is_clear(difference, half) else TryllTheme.dim())
			row.tooltip_text = "%s minus %s: %s points" % [v.label, baseline, TextFormat.fixed(difference * 100.0, 1)]
		value.tooltip_text = row.tooltip_text
		parent.add_child(row)
		_metric_rows.append({"metric": title, "label": v.label, "value": value.text, "tooltip": row.tooltip_text})


func _variant_name(v: LabStatistics.VariantStats) -> Control:
	var box := HBoxContainer.new()
	box.custom_minimum_size = Vector2(TryllTheme.px(NAME_WIDTH), 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var swatch := TryllTheme.swatch(v.swatch)
	swatch.custom_minimum_size = Vector2(TryllTheme.px(10.0), TryllTheme.px(10.0))
	box.add_child(swatch)
	var label := Label.new()
	label.text = "%s  (%d seeds)" % [v.label, v.seeds]
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TryllTheme.style_label(label, TryllTheme.txt())
	box.add_child(label)
	return box


func _table_header() -> Control:
	var head := PanelContainer.new()
	head.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color.TRANSPARENT, TryllTheme.line2()))
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 0)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(TryllTheme.px(80.0), 0)
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	for v: LabStatistics.VariantStats in _stats.variants:
		var label := Label.new()
		label.text = v.label
		label.custom_minimum_size = Vector2(TryllTheme.px(TABLE_COLUMN_WIDTH), 0)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		TryllTheme.style_label(label, TryllTheme.dim())
		var underline := TryllTheme.bottom_line_box(Color.TRANSPARENT, v.swatch)
		underline.border_width_bottom = TryllTheme.pxi(2.0)
		label.add_theme_stylebox_override(&"normal", underline)
		row.add_child(label)
	head.add_child(row)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(4.0))
	margin.add_child(head)
	return margin


func _table_row() -> Array:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color.TRANSPARENT, TryllTheme.line()))
	panel.custom_minimum_size = Vector2(0, TryllTheme.px(22.0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 0)
	panel.add_child(row)
	return [panel, row]


func _where_turns_fail() -> Control:
	var table := VBoxContainer.new()
	table.name = "WhereTurnsFail"
	table.add_theme_constant_override(&"separation", 0)
	table.add_child(_table_header())
	var last_dialogue := -1
	for r: LabStatistics.TurnFailRow in _stats.where_turns_fail:
		if dataset.dialogues.size() > 1 and _stats.dialogue < 0 and r.dialogue_index != last_dialogue \
				and r.dialogue_index < dataset.dialogues.size():
			var group := _hint((dataset.dialogues[r.dialogue_index] as LabDataset.LabDialogue).name.to_upper())
			group.name = "Group%d" % r.dialogue_index
			var group_box := MarginContainer.new()
			group_box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(6.0))
			group_box.add_child(group)
			table.add_child(group_box)
		last_dialogue = r.dialogue_index
		var parts := _table_row()
		var row: HBoxContainer = parts[1]
		var user := Label.new()
		user.text = "%d. %s" % [r.step_index + 1, r.user]
		user.custom_minimum_size = Vector2(TryllTheme.px(80.0), 0)
		user.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		user.clip_text = true
		user.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		user.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		user.tooltip_text = r.user
		user.mouse_filter = Control.MOUSE_FILTER_PASS
		TryllTheme.style_label(user, TryllTheme.summary_user())
		row.add_child(user)
		for vi in _stats.variants.size():
			var failed := r.failed[vi]
			var seeds := r.seeds[vi]
			var tooltip := "%s · turn %d: %d of %d seeds failed" % [(_stats.variants[vi] as LabStatistics.VariantStats).label,
				r.step_index + 1, failed, seeds]
			var cell := _ratio_cell(failed, seeds, tooltip)
			var flat := r.flat_index
			var variant := vi
			if failed > 0:
				cell.mouse_filter = Control.MOUSE_FILTER_STOP
				cell.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
				cell.gui_input.connect(func(event: InputEvent) -> void:
					var button := event as InputEventMouseButton
					if button != null and button.pressed and button.button_index == MOUSE_BUTTON_LEFT and on_jump.is_valid():
						on_jump.call(flat, variant))
			row.add_child(cell)
			_table_cells.append({"table": "where", "row": user.text, "variant": vi, "text": cell.text,
				"tooltip": tooltip, "clickable": failed > 0, "control": cell, "flat_index": flat})
		table.add_child(parts[0])
	if _stats.where_turns_fail.is_empty():
		var empty := _hint(NO_TURNS)
		empty.name = "NoTurns"
		table.add_child(empty)
	return table


func _check_types() -> Control:
	var table := VBoxContainer.new()
	table.name = "CheckTypes"
	table.add_theme_constant_override(&"separation", 0)
	table.add_child(_table_header())
	for r: LabStatistics.CheckTypeRow in _stats.by_check_type:
		var parts := _table_row()
		var row: HBoxContainer = parts[1]
		var type_name := check_type_name(r.check_type)
		var label := Label.new()
		label.text = type_name
		label.custom_minimum_size = Vector2(TryllTheme.px(80.0), 0)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		TryllTheme.style_label(label, TryllTheme.txt())
		row.add_child(label)
		for vi in _stats.variants.size():
			var tooltip := "%s · %s: %d failed of %d" % [(_stats.variants[vi] as LabStatistics.VariantStats).label,
				type_name, r.failed[vi], r.evaluated[vi]]
			var cell := _ratio_cell(r.failed[vi], r.evaluated[vi], tooltip)
			row.add_child(cell)
			_table_cells.append({"table": "types", "row": type_name, "variant": vi, "text": cell.text,
				"tooltip": tooltip, "clickable": false, "control": cell, "flat_index": -1})
		table.add_child(parts[0])
	if _stats.by_check_type.is_empty():
		var empty := _hint(NO_CHECKS)
		empty.name = "NoChecks"
		table.add_child(empty)
	return table


func _ratio_cell(failed: int, of: int, tooltip: String) -> Label:
	var cell := Label.new()
	cell.text = "%d/%d" % [failed, of] if failed > 0 else "·"
	cell.custom_minimum_size = Vector2(TryllTheme.px(TABLE_COLUMN_WIDTH), TryllTheme.px(21.0))
	cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cell.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cell.tooltip_text = tooltip
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	var share := float(failed) / float(of) if of > 0 else 0.0
	var fill := TryllTheme.wash(TryllTheme.warn(), 0.15 + 0.6 * share) if failed > 0 else Color.TRANSPARENT
	var box := TryllTheme.flat_box(fill)
	box.border_color = TryllTheme.line()
	box.border_width_left = TryllTheme.pxi(1.0)
	cell.add_theme_stylebox_override(&"normal", box)
	TryllTheme.style_label(cell, TryllTheme.txt() if failed > 0 else TryllTheme.faint())
	return cell


static func _section_title(title: String, hint: String) -> Control:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(14.0))
	margin.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(2.0))
	var row := HFlowContainer.new()
	row.add_theme_constant_override(&"h_separation", TryllTheme.pxi(8.0))
	var label := Label.new()
	label.name = "Title"
	label.text = title
	TryllTheme.style_label(label, TryllTheme.txt(), 0.0, true)
	row.add_child(label)
	var hint_label := _hint(hint)
	hint_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	hint_label.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(hint_label)
	margin.add_child(row)
	return margin


static func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, TryllTheme.faint(), 10.0)
	return label


static func _fmt(value: Variant) -> String:
	return TextFormat.fixed(float(value), 0) if value != null else "–"
