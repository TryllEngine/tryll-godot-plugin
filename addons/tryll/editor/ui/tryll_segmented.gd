# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Segmented control: a row of joined buttons with one selected (Agent Log toolbar, Dialog Lab).
##
## Port of the Agent Log window's [code]Segmented[/code] helper: a 1 px Line2 border with radius 3 around
## buttons separated by 1 px Line2 rules; the selected segment is SegmentOnBg with SegmentOnText, the others
## Panel2 with Txt. Clicking a segment selects it and emits [signal selection_changed]; setting the
## selection from code does not emit.

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Emitted when the user picks segment [param index] (also when it was already selected).
signal selection_changed(index: int)

var _row: HBoxContainer
var _buttons: Array[Button] = []
var _selected: int = 0


func _init() -> void:
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_row = HBoxContainer.new()
	_row.name = "Row"
	add_child(_row)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Builds one segment per entry of [param labels] and selects [param selected]. Returns the control.
func setup(labels: PackedStringArray, selected: int = 0) -> Control:
	_buttons.clear()
	for child: Node in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	for i in labels.size():
		if i > 0:
			var rule := ColorRect.new()
			rule.name = "Rule%d" % i
			rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_row.add_child(rule)
		var button := Button.new()
		button.name = "Segment%d" % i
		button.text = labels[i]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_on_segment_pressed.bind(i))
		_row.add_child(button)
		_buttons.append(button)
	_selected = clampi(selected, 0, maxi(0, labels.size() - 1))
	_restyle()
	return self


## Selects segment [param index] without emitting [signal selection_changed].
func set_selected(index: int) -> void:
	if index < 0 or index >= _buttons.size():
		return
	_selected = index
	_restyle()


## The selected segment.
func get_selected() -> int:
	return _selected


## Number of segments.
func get_segment_count() -> int:
	return _buttons.size()


## Clicks segment [param index] as the user would.
func debug_click_for_tests(index: int) -> void:
	_on_segment_pressed(index)


func _on_segment_pressed(index: int) -> void:
	_selected = index
	_restyle()
	selection_changed.emit(index)


func _restyle() -> void:
	add_theme_stylebox_override(&"panel", TryllTheme.flat_box(Color(0, 0, 0, 0), 3.0, TryllTheme.line2(), 1))
	_row.add_theme_constant_override(&"separation", 0)
	for child: Node in _row.get_children():
		var rule := child as ColorRect
		if rule != null:
			rule.color = TryllTheme.line2()
			rule.custom_minimum_size = Vector2(TryllTheme.px(1.0), 0.0)
	for i in _buttons.size():
		var on := i == _selected
		var fill := TryllTheme.segment_on_bg() if on else TryllTheme.panel2()
		var fg := TryllTheme.segment_on_text() if on else TryllTheme.txt()
		TryllTheme.style_button(_buttons[i], fill, fill.lerp(TryllTheme.txt(), 0.06), fg, Color(0, 0, 0, 0), 0.0, Vector4(9, 2, 9, 2))
