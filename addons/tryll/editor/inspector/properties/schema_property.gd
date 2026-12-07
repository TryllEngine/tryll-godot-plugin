# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Memory-schema picker (tag [code]schema[/code]; spec 04 7.9, Unity [code]TryllSchemaDrawer[/code]).
##
## Options: [constant NONE_LABEL] (stores [code]""[/code]), the names of the bundled server's schema
## catalog ([code]<server dir>/data/schemas.json[/code], read on every refresh), plus the current
## value when it is not in the catalog, shown as [code]<name>  (Unregistered)[/code]. A badge shows
## Catalog (green) or Unregistered (grey) for the current value. When the project does not launch
## its own server (Auto Launch off) a warning row says the server may list other schemas; the
## server stays authoritative.

const SchemaCatalog := preload("res://addons/tryll/editor/graph_logic/tryll_schema_catalog.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")

## The option that clears the value.
const NONE_LABEL := "(none)"
## Suffix of a value the catalog does not list.
const UNREGISTERED_SUFFIX := "  (Unregistered)"
## Warning shown when the project connects to an external server.
const EXTERNAL_SERVER_WARNING := "This picker reads the bundled server catalog. An external server may expose a different schema list; the server remains authoritative."

## Test seam: when set, replaces the Auto Launch setting for the warning.
static var debug_auto_launch_override: Variant = null

var _option: OptionButton
var _badge: Label
var _warning: Control
var _entries: Array[Dictionary] = []


## Options for [param current] in [param catalog]: [code][{label, value}][/code].
static func options_for(catalog: SchemaCatalog.Catalog, current: String) -> Array[Dictionary]:
	var entries: Array[Dictionary] = [{"label": NONE_LABEL, "value": ""}]
	var names := catalog.names if catalog != null else PackedStringArray()
	for schema_name: String in names:
		entries.append({"label": schema_name, "value": schema_name})
	if not current.is_empty() and not names.has(current):
		entries.append({"label": current + UNREGISTERED_SUFFIX, "value": current})
	return entries


## Badge text for [param current]: Catalog, Unregistered, or [code]""[/code] for an empty value.
static func badge_for(catalog: SchemaCatalog.Catalog, current: String) -> String:
	if current.is_empty():
		return ""
	return Style.TIER_CATALOG if catalog != null and catalog.contains(current) else Style.TIER_UNREGISTERED


## [constant EXTERNAL_SERVER_WARNING] when the project does not launch its own server, else [code]""[/code].
static func external_server_warning() -> String:
	var auto_launch: bool = bool(debug_auto_launch_override) if debug_auto_launch_override != null else TryllSettings.auto_launch()
	return "" if auto_launch else EXTERNAL_SERVER_WARNING


func _build() -> void:
	var row := HBoxContainer.new()
	row.name = "SchemaRow"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override(&"separation", Style.pxi(Style.BADGE_GAP))
	add_child(row)
	_option = OptionButton.new()
	_option.name = "SchemaOption"
	_option.clip_text = true
	_option.fit_to_longest_item = false
	_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_option)
	add_focusable(_option)
	_option.item_selected.connect(_on_item_selected)
	_badge = Style.make_badge()
	row.add_child(_badge)
	_warning = Style.make_warning_box()
	add_child(_warning)
	set_bottom_editor(_warning)


func _update_property() -> void:
	_updating = true
	var current := read_text()
	var catalog := SchemaCatalog.load_bundled()
	_entries = options_for(catalog, current)
	var selected := 0
	for i in _entries.size():
		if _entries[i]["value"] == current:
			selected = i
			break
	fill_option(_option, _entries, selected)
	Style.set_badge(_badge, badge_for(catalog, current))
	_warning.call(&"bind", external_server_warning(), Status.Severity.WARNING)
	_updating = false


func _on_item_selected(index: int) -> void:
	if _updating or index < 0 or index >= _entries.size():
		return
	var value := str(_entries[index]["value"])
	if value != read_text():
		write_value(value)


## Test view: [code]{labels, values, selected, badge, warning}[/code].
func debug_snapshot() -> Dictionary:
	var labels := PackedStringArray()
	var values := PackedStringArray()
	for entry: Dictionary in _entries:
		labels.append(entry["label"])
		values.append(entry["value"])
	return {
		"labels": labels,
		"values": values,
		"selected": _option.selected,
		"badge": _badge.text if _badge.visible else "",
		"warning": str(_warning.call(&"debug_text")),
	}


## Test hook: picks option [param index] as a user would.
func debug_select_for_tests(index: int) -> void:
	_option.select(index)
	_on_item_selected(index)
