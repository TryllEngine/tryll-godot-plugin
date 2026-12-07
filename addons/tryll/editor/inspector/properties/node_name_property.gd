# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Node-name picker (tag [code]node_name[/code]; used by [member TryllGraphDescription.start_node];
## spec 04 7.2, Unity [code]TryllNodeNameDrawer[/code]).
##
## Options: [constant UNSET_LABEL] (stores [code]""[/code]), then every node name of the graph (no
## owner is left out). A stale value that names no node is listed as
## [code]<value> (missing)[/code], selected, and the row gets the invalid tint.

## The option that clears the value.
const UNSET_LABEL := "<unset>"
## Suffix of a value that names no node.
const MISSING_SUFFIX := " (missing)"

var _option: OptionButton
var _entries: Array[Dictionary] = []


## The options for [param current] in [param graph]: [code][{label, value, missing}][/code].
static func options_for(graph: TryllGraphDescription, current: String) -> Array[Dictionary]:
	var entries: Array[Dictionary] = [{"label": UNSET_LABEL, "value": "", "missing": false}]
	var values := {}
	for node_name: String in Context.node_names(graph):
		if values.has(node_name):
			continue
		values[node_name] = true
		entries.append({"label": node_name, "value": node_name, "missing": false})
	if not current.is_empty() and not values.has(current):
		entries.append({"label": current + MISSING_SUFFIX, "value": current, "missing": true})
	return entries


func _build() -> void:
	_option = OptionButton.new()
	_option.name = "NodeNameOption"
	_option.clip_text = true
	_option.fit_to_longest_item = false
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_option)
	add_focusable(_option)
	_option.item_selected.connect(_on_item_selected)
	# Node names change elsewhere in the graph without touching this value: rebuild on open.
	_option.get_popup().about_to_popup.connect(_on_about_to_popup)


func _update_property() -> void:
	_updating = true
	var current := read_text()
	_entries = options_for(resolve_context()["graph"], current)
	var selected := 0
	var missing := false
	for i in _entries.size():
		if _entries[i]["value"] == current:
			selected = i
			missing = bool(_entries[i]["missing"])
			break
	fill_option(_option, _entries, selected)
	set_invalid(missing)
	_updating = false


## Recomputes the options (current node names, missing tint) right before the list opens.
func _on_about_to_popup() -> void:
	_update_property()


func _on_item_selected(index: int) -> void:
	if _updating or index < 0 or index >= _entries.size():
		return
	var value := str(_entries[index]["value"])
	if value != read_text():
		write_value(value)


## Test view: [code]{labels, values, selected, invalid}[/code].
func debug_snapshot() -> Dictionary:
	var labels := PackedStringArray()
	var values := PackedStringArray()
	for entry: Dictionary in _entries:
		labels.append(entry["label"])
		values.append(entry["value"])
	return {"labels": labels, "values": values, "selected": _option.selected, "invalid": is_invalid()}


## Test hook: picks option [param index] as a user would.
func debug_select_for_tests(index: int) -> void:
	_option.select(index)
	_on_item_selected(index)
