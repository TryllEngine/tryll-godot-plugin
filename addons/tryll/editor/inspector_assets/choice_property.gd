# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorProperty
## A dropdown property editor whose entries are computed from the edited object (Unity
## [code]EditorGUILayout.Popup[/code] rows of the custom inspectors).
##
## [member provider] is called with the edited object each time the editor refreshes and each time
## the dropdown opens. It returns [code]{entries: [{label, value, tooltip?}], selected: int,
## field_tooltip?: String}[/code]; [code]selected[/code] -1 shows no selection. Picking an entry writes
## its [code]value[/code] through [method EditorProperty.emit_changed] (one undo step); an entry whose
## value is [code]null[/code] (a stale value shown for information) writes nothing.

## Computes the entries; see the class description.
var provider: Callable = Callable()

var _option: OptionButton
var _values: Array = []
var _updating: bool = false
var _default_tooltip: String = ""
var _tooltip_from_provider: bool = false


func _init() -> void:
	_option = OptionButton.new()
	_option.name = "Choice"
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_option.clip_text = true
	_option.fit_to_longest_item = false
	add_child(_option)
	add_focusable(_option)
	_option.item_selected.connect(_on_item_selected)
	_option.get_popup().about_to_popup.connect(_on_about_to_popup)


## Sets the entry provider and the tooltip shown when the provider gives none.
func setup(p_provider: Callable, field_tooltip: String = "") -> void:
	provider = p_provider
	_default_tooltip = field_tooltip
	if not field_tooltip.is_empty():
		tooltip_text = field_tooltip


func _update_property() -> void:
	_rebuild()


## Rebuilds the entries from [member provider].
func _rebuild() -> void:
	if _updating:
		return
	_updating = true
	var result: Dictionary = {}
	var object := get_edited_object()
	if provider.is_valid() and object != null:
		result = provider.call(object)
	var entries: Array = result.get("entries", [])
	_values.clear()
	_option.clear()
	for i in entries.size():
		var entry: Dictionary = entries[i]
		_option.add_item(str(entry.get("label", "")), i)
		if entry.has("tooltip") and not str(entry["tooltip"]).is_empty():
			_option.set_item_tooltip(i, str(entry["tooltip"]))
		_values.append(entry.get("value"))
	var selected := int(result.get("selected", -1))
	_option.select(selected if selected >= 0 and selected < entries.size() else -1)
	var field_tooltip := str(result.get("field_tooltip", ""))
	if not field_tooltip.is_empty():
		tooltip_text = field_tooltip
		_tooltip_from_provider = true
	elif _tooltip_from_provider or not _default_tooltip.is_empty():
		tooltip_text = _default_tooltip
		_tooltip_from_provider = false
	_updating = false


func _on_about_to_popup() -> void:
	_rebuild()


func _on_item_selected(index: int) -> void:
	if _updating or index < 0 or index >= _values.size():
		return
	var value: Variant = _values[index]
	if value == null:
		_rebuild()
		return
	emit_changed(get_edited_property(), value)


## Test view: [code]{labels, values, selected, tooltip, disabled}[/code].
func debug_snapshot() -> Dictionary:
	var labels := PackedStringArray()
	for i in _option.item_count:
		labels.append(_option.get_item_text(i))
	return {"labels": labels, "values": _values.duplicate(), "selected": _option.selected,
			"tooltip": tooltip_text, "disabled": _option.disabled}


## Test hook: picks entry [param index] as a user would.
func debug_select_for_tests(index: int) -> void:
	_option.select(index)
	_on_item_selected(index)
