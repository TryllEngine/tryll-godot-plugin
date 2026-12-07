# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Input slot selector (tag [code]slot_input[/code]; spec 04 7.4, Unity [code]TryllSlotInputDrawer[/code]).
##
## A dropdown button, no free text. An empty value and an explicit [code]user_message[/code] are
## both the default and read [constant USER_MESSAGE_LABEL]; any other value reads
## [code]Slot <value>[/code], plus [constant NOT_IN_GRAPH_SUFFIX] and the invalid tint when no
## enabled producer slot matches it.
## [br][br]
## The menu is built fresh on every open from [code]classify_slots(graph, owner, current)[/code]:
## [constant USER_MESSAGE_LABEL] (stores [code]""[/code]), every enabled slot
## ([code]Slot <v>[/code] or [code]Slot <v>  <short reason>[/code]), then a separator and every
## disabled slot as a disabled item with the same label. Each item's tooltip is the long reason.
## Selecting applies at once. Without a graph only the default entry is offered.

const Slots := preload("res://addons/tryll/editor/graph_logic/tryll_slot_graph_analysis.gd")

## Label of the default entry (the turn's user message).
const USER_MESSAGE_LABEL := "User Message"
## Label prefix of a slot entry.
const SLOT_PREFIX := "Slot "
## Suffix of the button when the current value is not an enabled producer slot.
const NOT_IN_GRAPH_SUFFIX := "  (not in graph)"

var _button: MenuButton
var _entries: Array[Dictionary] = []


## True for the default value ([code]""[/code] or [code]user_message[/code]).
static func is_default_value(value: String) -> bool:
	return value.is_empty() or value == Slots.USER_MESSAGE


## Label of an option: [code]Slot <v>[/code] or [code]Slot <v>  <short reason>[/code].
static func option_label(option: Slots.SlotOption) -> String:
	var note := option.short_reason()
	return SLOT_PREFIX + option.value if note.is_empty() else SLOT_PREFIX + option.value + "  " + note


## True when [param current] is not the default and no enabled option matches it.
static func is_value_invalid(current: String, options: Array) -> bool:
	if is_default_value(current):
		return false
	for option: Slots.SlotOption in options:
		if option.value == current:
			return not option.is_enabled()
	return true


## The button text for [param current].
static func button_text(current: String, options: Array) -> String:
	if is_default_value(current):
		return USER_MESSAGE_LABEL
	var text := SLOT_PREFIX + current
	return text + NOT_IN_GRAPH_SUFFIX if is_value_invalid(current, options) else text


## The menu for [param current] read by node [param target] in [param graph], as
## [code][{label, value, checked, enabled, tooltip, separator}][/code].
static func menu_entries_for(graph: TryllGraphDescription, target: String, current: String) -> Array[Dictionary]:
	var options: Array = Slots.classify_slots(graph, target, current) if graph != null else []
	var entries: Array[Dictionary] = [{
		"label": USER_MESSAGE_LABEL, "value": "", "checked": is_default_value(current),
		"enabled": true, "tooltip": "", "separator": false,
	}]
	var disabled: Array = []
	for option: Slots.SlotOption in options:
		if not option.is_enabled():
			disabled.append(option)
			continue
		entries.append({
			"label": option_label(option), "value": option.value, "checked": option.value == current,
			"enabled": true, "tooltip": option.long_reason(target), "separator": false,
		})
	if not disabled.is_empty():
		entries.append({"label": "", "value": "", "checked": false, "enabled": false, "tooltip": "", "separator": true})
		for option: Slots.SlotOption in disabled:
			entries.append({
				"label": option_label(option), "value": option.value, "checked": option.value == current,
				"enabled": false, "tooltip": option.long_reason(target), "separator": false,
			})
	return entries


func _build() -> void:
	_button = MenuButton.new()
	_button.name = "SlotInputButton"
	_button.flat = false
	_button.clip_text = true
	_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_button)
	add_focusable(_button)
	_button.about_to_popup.connect(_rebuild_menu)
	_button.get_popup().id_pressed.connect(_on_id_pressed)


func _update_property() -> void:
	_updating = true
	var current := read_text()
	var context := _graph_and_target()
	var options: Array = Slots.classify_slots(context["graph"], context["target"], current) if context["graph"] != null else []
	_button.text = button_text(current, options)
	set_invalid(is_value_invalid(current, options))
	_updating = false


## The current menu entries (see [method menu_entries_for]).
func menu_entries() -> Array[Dictionary]:
	var context := _graph_and_target()
	return menu_entries_for(context["graph"], context["target"], read_text())


func _graph_and_target() -> Dictionary:
	var resolved := resolve_context()
	var node: TryllNodeDescription = resolved["node"]
	return {"graph": resolved["graph"], "target": node.node_name if node != null else ""}


func _rebuild_menu() -> void:
	var popup := _button.get_popup()
	popup.clear()
	_entries = menu_entries()
	for i in _entries.size():
		var entry: Dictionary = _entries[i]
		if bool(entry["separator"]):
			popup.add_separator()
			continue
		popup.add_check_item(str(entry["label"]), i)
		var index := popup.get_item_index(i)
		popup.set_item_checked(index, bool(entry["checked"]))
		popup.set_item_disabled(index, not bool(entry["enabled"]))
		if not str(entry["tooltip"]).is_empty():
			popup.set_item_tooltip(index, str(entry["tooltip"]))


func _on_id_pressed(id: int) -> void:
	if id < 0 or id >= _entries.size():
		return
	var entry: Dictionary = _entries[id]
	if not bool(entry["enabled"]) or bool(entry["separator"]):
		return
	var value := str(entry["value"])
	if value != read_text():
		write_value(value)


## Test view: [code]{text, invalid, entries}[/code].
func debug_snapshot() -> Dictionary:
	return {"text": _button.text, "invalid": is_invalid(), "entries": menu_entries()}


## Test hook: opens the menu and presses the entry labelled [param label]. Returns false when there
## is no enabled entry with that label.
func debug_pick_for_tests(label: String) -> bool:
	_rebuild_menu()
	for i in _entries.size():
		if str(_entries[i]["label"]) == label and bool(_entries[i]["enabled"]):
			_on_id_pressed(i)
			return true
	return false


## Test view of the popup as built: [code][{text, disabled, checked, separator, tooltip}][/code].
func debug_popup_items_for_tests() -> Array[Dictionary]:
	_rebuild_menu()
	var popup := _button.get_popup()
	var items: Array[Dictionary] = []
	for index in popup.item_count:
		items.append({
			"text": popup.get_item_text(index),
			"disabled": popup.is_item_disabled(index),
			"checked": popup.is_item_checked(index),
			"separator": popup.is_item_separator(index),
			"tooltip": popup.get_item_tooltip(index),
		})
	return items
