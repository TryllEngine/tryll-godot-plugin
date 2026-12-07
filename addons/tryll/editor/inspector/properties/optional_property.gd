# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Optional scalar: one row for a nullable field's [code]override_<f>[/code] switch and its
## [code]<f>[/code] value (spec 04 7.5, Unity [code]TryllOptionalDrawer[/code]; codegen keeps a
## nullable scalar as this property pair, spec 03 B4).
##
## Row: [check box][value control]; the value control is read-only while the box is off (the
## server then uses its own default). Numbers use an [EditorSpinSlider]: with both bounds it is a
## slider over [code][min, max][/code]; with only a minimum the value is clamped to it; without
## bounds any value is allowed. Integers step by 1. A nullable bool uses a second check box.
## [br][br]
## The plugin adds it with [method EditorInspectorPlugin.add_property_editor_for_multiple_properties];
## [code]info[/code] carries [code]override_property[/code], [code]value_property[/code],
## [code]kind[/code] ([code]int[/code], [code]float[/code] or [code]bool[/code]),
## [code]range_min[/code] and [code]range_max[/code] (numbers or null).

## Step of a float value.
const FLOAT_STEP := 0.001
## Upper bound used when only a minimum is declared (the slider is hidden; allow_greater is on).
const OPEN_MAX := 1.0e9

## Prefix of the switch property of a nullable field.
const OVERRIDE_PREFIX := "override_"

var _toggle: CheckBox
var _spin: EditorSpinSlider
var _bool_value: CheckBox


## The value property paired with [param override_property] ([code]override_top_p[/code] ->
## [code]top_p[/code]), or [code]""[/code] when it is not a switch name.
static func value_property_of(override_property: String) -> String:
	return override_property.substr(OVERRIDE_PREFIX.length()) if override_property.begins_with(OVERRIDE_PREFIX) else ""


func _build() -> void:
	var row := HBoxContainer.new()
	row.name = "OptionalRow"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(row)
	_toggle = CheckBox.new()
	_toggle.name = "OptionalToggle"
	_toggle.custom_minimum_size = Vector2(Style.px(Style.OPTIONAL_TOGGLE_WIDTH), 0.0)
	row.add_child(_toggle)
	add_focusable(_toggle)
	_toggle.toggled.connect(_on_toggled)
	var kind := str(info.get("kind", "float"))
	if kind == "bool":
		_bool_value = CheckBox.new()
		_bool_value.name = "OptionalBool"
		row.add_child(_bool_value)
		add_focusable(_bool_value)
		_bool_value.toggled.connect(_on_bool_value_toggled)
		return
	_spin = EditorSpinSlider.new()
	_spin.name = "OptionalValue"
	_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var range_min: Variant = info.get("range_min")
	var range_max: Variant = info.get("range_max")
	var integer := kind == "int"
	_spin.step = 1.0 if integer else FLOAT_STEP
	_spin.rounded = integer
	_spin.editing_integer = integer
	if range_min != null and range_max != null:
		_spin.min_value = float(range_min)
		_spin.max_value = float(range_max)
		_spin.hide_slider = false
	else:
		_spin.hide_slider = true
		_spin.allow_greater = true
		_spin.max_value = OPEN_MAX
		if range_min != null:
			_spin.min_value = float(range_min)
		else:
			_spin.allow_lesser = true
			_spin.min_value = -OPEN_MAX
	row.add_child(_spin)
	add_focusable(_spin)
	_spin.value_changed.connect(_on_value_changed)


func _update_property() -> void:
	var object := get_edited_object()
	if object == null:
		return
	_updating = true
	var enabled := bool(object.get(_override_property()))
	_toggle.set_pressed_no_signal(enabled)
	var value: Variant = object.get(_value_property())
	if _bool_value != null:
		_bool_value.set_pressed_no_signal(bool(value))
		_bool_value.disabled = not enabled
	elif _spin != null:
		_spin.set_value_no_signal(float(value) if value != null else 0.0)
		_spin.read_only = not enabled
	_updating = false


func _override_property() -> StringName:
	return StringName(str(info.get("override_property", "")))


func _value_property() -> StringName:
	return StringName(str(info.get("value_property", "")))


func _on_toggled(pressed: bool) -> void:
	if _updating:
		return
	emit_changed(_override_property(), pressed)
	if _bool_value != null:
		_bool_value.disabled = not pressed
	elif _spin != null:
		_spin.read_only = not pressed


func _on_value_changed(value: float) -> void:
	if _updating:
		return
	var kind := str(info.get("kind", "float"))
	emit_changed(_value_property(), roundi(value) if kind == "int" else value)


func _on_bool_value_toggled(pressed: bool) -> void:
	if _updating:
		return
	emit_changed(_value_property(), pressed)


## Test view: [code]{enabled, value, value_editable, slider, min, max, allow_greater, allow_lesser}[/code].
func debug_snapshot() -> Dictionary:
	if _bool_value != null:
		return {"enabled": _toggle.button_pressed, "value": _bool_value.button_pressed, "value_editable": not _bool_value.disabled}
	return {
		"enabled": _toggle.button_pressed,
		"value": _spin.value,
		"value_editable": not _spin.read_only,
		"slider": not _spin.hide_slider,
		"min": _spin.min_value,
		"max": _spin.max_value,
		"allow_greater": _spin.allow_greater,
		"allow_lesser": _spin.allow_lesser,
	}


## Test hook: clicks the check box.
func debug_toggle_for_tests(pressed: bool) -> void:
	_toggle.button_pressed = pressed


## Test hook: types [param value] into the value control.
func debug_set_value_for_tests(value: Variant) -> void:
	if _bool_value != null:
		_bool_value.button_pressed = bool(value)
	else:
		_spin.value = float(value)
