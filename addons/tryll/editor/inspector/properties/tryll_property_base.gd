# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorProperty
## Shared plumbing of the Tryll property editors (spec 04 section 7).
##
## The inspector plugin creates an editor with [code]new()[/code], calls [method setup] with the
## routing [code]info[/code] dictionary, then hands it to [method EditorInspectorPlugin.add_property_editor].
## [code]info[/code] keys: [code]property[/code] (String), [code]tags[/code] (Dictionary token -> argument,
## see [code]tryll_inspector_plugin.gd[/code]), [code]arg[/code] (the routed tag's argument, e.g. the
## model kind), [code]ctx[/code] (the editor context or null) and, for paired editors,
## [code]properties[/code].
## [br][br]
## Editors read the value from [method EditorProperty.get_edited_object] in
## [method EditorProperty._update_property] and write through [method EditorProperty.emit_changed]
## (the inspector applies it with undo), except the rename widgets, which build their own undo
## action. [method set_invalid] draws the invalid tint behind the row. Every editor offers
## [code]debug_snapshot()[/code] for tests.

const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")
const Style := preload("res://addons/tryll/editor/inspector/tryll_inspector_style.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")

## Routing info given to [method setup].
var info: Dictionary = {}

var _invalid: bool = false
var _updating: bool = false
var _own_prompts: RefCounted = null


## Stores [param p_info] and builds the controls. Call once, before the editor enters the inspector.
func setup(p_info: Dictionary) -> void:
	info = p_info
	_build()


## The property name this editor writes ([code]info.property[/code], else the edited property).
func property_name() -> StringName:
	var named := str(info.get("property", ""))
	return StringName(named) if not named.is_empty() else get_edited_property()


## The current value of the edited property as text ([code]""[/code] for null).
func read_text() -> String:
	var object := get_edited_object()
	if object == null:
		return ""
	var value: Variant = object.get(property_name())
	return "" if value == null else str(value)


## Reports a new value to the inspector (one undo step there).
func write_value(value: Variant) -> void:
	emit_changed(property_name(), value)


## Shows or hides the invalid tint.
func set_invalid(invalid: bool) -> void:
	if _invalid == invalid:
		return
	_invalid = invalid
	queue_redraw()


## True while the invalid tint is shown.
func is_invalid() -> bool:
	return _invalid


## The awaitable prompts service ([code]ctx.get_service("prompts")[/code]), or an own instance.
func prompts() -> Object:
	var ctx: Object = info.get("ctx")
	if ctx != null and is_instance_valid(ctx) and ctx.has_method(&"get_service"):
		var service: Object = ctx.call(&"get_service", "prompts")
		if service != null:
			return service
	if _own_prompts == null:
		_own_prompts = Prompts.new()
	return _own_prompts


## Graph context of the edited object: [code]{graph, node, workflow}[/code].
func resolve_context() -> Dictionary:
	return Context.resolve(get_edited_object())


## Builds the controls. Override.
func _build() -> void:
	pass


func _draw() -> void:
	if _invalid:
		draw_rect(Rect2(Vector2.ZERO, size), Style.INVALID_TINT)


## Fills [param option] with [param entries] ([code][{label, value}][/code]) and selects
## [param selected] without emitting [signal OptionButton.item_selected].
static func fill_option(option: OptionButton, entries: Array, selected: int) -> void:
	option.clear()
	for i in entries.size():
		var entry: Dictionary = entries[i]
		option.add_item(str(entry["label"]), i)
		if entry.has("tooltip"):
			option.set_item_tooltip(i, str(entry["tooltip"]))
	option.select(selected if selected >= 0 and selected < entries.size() else -1)
