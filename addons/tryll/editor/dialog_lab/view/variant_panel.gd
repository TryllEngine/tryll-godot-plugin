# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## The override editor of one Dialog Lab variant (spec 06 3.9 "override editor"; Unity [code]TryllVariantPanel[/code]).
##
## Built against the graph of the variant's effective agent. Top to bottom: a [code]Node[/code] dropdown (the graph's
## node names) and a [code]Field[/code] dropdown (the display names of that node's overridable fields, from
## [code]lab_node_fields.gd[/code]; structural fields never appear), a value editor chosen by the field's kind and
## prefilled with the node's current value (text, multiline text 40-160 px, int, float, toggle or enum dropdown) with
## [code]Add override[/code], the validation error line, the note on structural fields, then one row per override
## ([code]{node} · {field} = {value}[/code], with [code]  ⚠ {problem}[/code] in the warning colour when it no longer
## applies) with a remove button.
## [br][br]
## [code]Add override[/code] validates the value ([method LabNodeFields.validate_value]) and replaces an existing
## override for the same node and field. Every change calls the [code]on_changed[/code] callable given to
## [method setup] (the dock persists and refreshes its run text).

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabNodeFields := preload("res://addons/tryll/editor/dialog_lab/core/lab_node_fields.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## The note under the value editor.
const STRUCTURAL_NOTE := "Model / context-size / graph-wiring fields are not offered here — they require a fresh agent (ChangeParams rejects them: 3006). To compare models or context sizes, assign a different Agent on this variant."
## Text of the add button.
const ADD_TEXT := "Add override"
## Text of a row's remove button.
const REMOVE_TEXT := "✕"
## Problem of an override whose node is not in the graph.
const PROBLEM_NOT_IN_WORKFLOW := "not in this agent's workflow"
## Problem of an override whose field the node type does not offer.
const PROBLEM_NOT_OVERRIDABLE := "field not overridable on this node type"
## Minimum height (unscaled px) of the multiline value editor.
const MULTILINE_MIN_HEIGHT := 40.0
## Maximum height (unscaled px) of the multiline value editor.
const MULTILINE_MAX_HEIGHT := 160.0

var _graph: TryllGraphDescription = null
var _variant: LabData.ExperimentVariant = null
var _on_changed: Callable = Callable()
var _pending_value: String = ""

var _node_option: OptionButton
var _field_option: OptionButton
var _value_host: HBoxContainer
var _add_error: Label
var _list_host: VBoxContainer


## Builds the editor for [param variant] (a [code]lab_data.gd[/code] [code]ExperimentVariant[/code]) against
## [param graph]. [param on_changed] is called after every change to the variant's overrides.
func setup(graph: TryllGraphDescription, variant: LabData.ExperimentVariant, on_changed: Callable) -> Control:
	_graph = graph
	_variant = variant
	_on_changed = on_changed
	name = "VariantPanel"
	_build()
	return self


## The node names offered by the [code]Node[/code] dropdown.
func node_names() -> PackedStringArray:
	var names := PackedStringArray()
	if _graph == null:
		return names
	for node: TryllNodeDescription in _graph.nodes:
		if node != null:
			names.append(node.node_name)
	return names


## Selects node [param node_name] and field [param display_name] as the dropdowns would. Returns false when either
## is not offered.
func select(node_name: String, display_name: String) -> bool:
	var node_index := _index_of(_node_option, node_name)
	if node_index < 0:
		return false
	_node_option.select(node_index)
	_refresh_fields()
	var field_index := _index_of(_field_option, display_name)
	if field_index < 0:
		return false
	_field_option.select(field_index)
	_refresh_value_editor()
	return true


## The display names the [code]Field[/code] dropdown offers for the selected node.
func field_names() -> PackedStringArray:
	var names := PackedStringArray()
	for i in _field_option.item_count:
		names.append(_field_option.get_item_text(i))
	return names


## The value [code]Add override[/code] would add.
func get_pending_value() -> String:
	return _pending_value


## Sets the value [code]Add override[/code] adds, as typing it would.
func set_pending_value(value: String) -> void:
	_pending_value = value


## Presses [code]Add override[/code]. Returns the validation error, or [code]""[/code] when the override was added.
func add_override() -> String:
	var node := _selected_node()
	var field := _selected_field()
	if node == null or field == null:
		return ""
	return _add(node.node_name, field)


## The error line text ([code]""[/code] while hidden).
func get_add_error() -> String:
	return _add_error.text if _add_error.visible else ""


## The override rows as shown, one string per row.
func row_texts() -> PackedStringArray:
	var texts := PackedStringArray()
	for row: Node in _list_host.get_children():
		var label := row.get_node_or_null("Text") as Label
		if label != null:
			texts.append(label.text)
	return texts


## Presses the remove button of row [param index].
func remove_row(index: int) -> void:
	if _variant == null or index < 0 or index >= _variant.overrides.size():
		return
	_variant.overrides.remove_at(index)
	_refresh_list()
	_notify()


## The problem shown for [param o] (a [code]ParamOverride[/code]) against [param graph], or [code]""[/code].
static func problem_of(graph: TryllGraphDescription, o: LabData.ParamOverride) -> String:
	var node: TryllNodeDescription = null
	if graph != null:
		for candidate: TryllNodeDescription in graph.nodes:
			if candidate != null and candidate.node_name == o.node_name:
				node = candidate
				break
	if node == null:
		return PROBLEM_NOT_IN_WORKFLOW
	if node.params == null:
		return PROBLEM_NOT_OVERRIDABLE
	var field := LabNodeFields.find_field(node.params.get_class(), o.field_path)
	if field == null:
		return PROBLEM_NOT_OVERRIDABLE
	return LabNodeFields.validate_value(field, o.value)


## The row text of [param o] with its [param problem] ([code]""[/code] = none).
static func row_text(o: LabData.ParamOverride, problem: String) -> String:
	var text := "%s · %s = %s" % [o.node_name, o.field_path, o.value]
	return text if problem.is_empty() else "%s  %s %s" % [text, Contract.ICON_WARNING, problem]


func _build() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))

	var add_row := HBoxContainer.new()
	add_row.name = "AddRow"
	add_child(add_row)
	add_row.add_child(_caption("Node"))
	_node_option = OptionButton.new()
	_node_option.name = "Node"
	_node_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_node_option.clip_text = true
	for node_name: String in node_names():
		_node_option.add_item(node_name)
	if _node_option.item_count > 0:
		_node_option.select(0)
	_node_option.item_selected.connect(func(_index: int) -> void: _refresh_fields())
	add_row.add_child(_node_option)
	add_row.add_child(_caption("Field"))
	_field_option = OptionButton.new()
	_field_option.name = "Field"
	_field_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field_option.clip_text = true
	_field_option.item_selected.connect(func(_index: int) -> void: _refresh_value_editor())
	add_row.add_child(_field_option)

	_value_host = HBoxContainer.new()
	_value_host.name = "ValueRow"
	add_child(_value_host)

	_add_error = Label.new()
	_add_error.name = "AddError"
	_add_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	TryllTheme.style_label(_add_error, TryllTheme.warn(), 10.0)
	_add_error.visible = false
	add_child(_add_error)

	var note := Label.new()
	note.name = "StructuralNote"
	note.text = STRUCTURAL_NOTE
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	TryllTheme.style_label(note, TryllTheme.txt(), 10.0)
	note.modulate.a = 0.6
	add_child(note)

	_list_host = VBoxContainer.new()
	_list_host.name = "Overrides"
	add_child(_list_host)

	_refresh_fields()
	_refresh_list()


func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	TryllTheme.style_label(label, TryllTheme.dim())
	return label


func _selected_node() -> TryllNodeDescription:
	if _graph == null or _node_option.selected < 0:
		return null
	var wanted := _node_option.get_item_text(_node_option.selected)
	for node: TryllNodeDescription in _graph.nodes:
		if node != null and node.node_name == wanted:
			return node
	return null


func _fields_of(node: TryllNodeDescription) -> Array:
	if node == null or node.params == null:
		return []
	return LabNodeFields.overridable_fields(node.params)


func _selected_field() -> LabNodeFields.OverridableField:
	if _field_option.selected < 0:
		return null
	var wanted := _field_option.get_item_text(_field_option.selected)
	for field: LabNodeFields.OverridableField in _fields_of(_selected_node()):
		if field.display_name == wanted:
			return field
	return null


func _refresh_fields() -> void:
	_field_option.clear()
	for field: LabNodeFields.OverridableField in _fields_of(_selected_node()):
		_field_option.add_item(field.display_name)
	if _field_option.item_count > 0:
		_field_option.select(0)
	_refresh_value_editor()


func _refresh_value_editor() -> void:
	for child: Node in _value_host.get_children():
		_value_host.remove_child(child)
		child.queue_free()
	_add_error.visible = false
	var node := _selected_node()
	var field := _selected_field()
	if node == null or field == null or node.params == null:
		return
	_pending_value = LabNodeFields.get_value(node.params, field)
	var editor: Control
	match field.kind:
		LabNodeFields.FieldKind.BOOL:
			editor = _bool_editor()
		LabNodeFields.FieldKind.ENUM:
			editor = _enum_editor(field)
		LabNodeFields.FieldKind.INT:
			editor = _int_editor()
		LabNodeFields.FieldKind.FLOAT:
			editor = _float_editor()
		LabNodeFields.FieldKind.MULTILINE_STRING:
			editor = _text_editor(true)
		_:
			editor = _text_editor(false)
	editor.name = "Value"
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_value_host.add_child(editor)
	var add := Button.new()
	add.name = "Add"
	add.text = ADD_TEXT
	add.size_flags_horizontal = Control.SIZE_SHRINK_END
	if field.kind == LabNodeFields.FieldKind.MULTILINE_STRING:
		add.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add.pressed.connect(func() -> void: _add(node.node_name, field))
	_value_host.add_child(add)


func _text_editor(multiline: bool) -> Control:
	if multiline:
		var area := TextEdit.new()
		area.text = _pending_value
		area.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		_fit_text_area(area)
		area.text_changed.connect(func() -> void:
			_pending_value = area.text
			_fit_text_area(area))
		area.resized.connect(_fit_text_area.bind(area))
		return area
	var line := LineEdit.new()
	line.text = _pending_value
	line.text_changed.connect(func(text: String) -> void: _pending_value = text)
	return line


# Grows the text area with its wrapped lines between the minimum and the cap, then scrolls (Unity's
# [TextArea(3, 10)] with a 40-160 px height).
static func _fit_text_area(area: TextEdit) -> void:
	var lines := 0
	for i in area.get_line_count():
		lines += area.get_line_wrap_count(i) + 1
	var wanted := float(lines * maxi(1, area.get_line_height())) + TryllTheme.px(10.0)
	var height := clampf(wanted, TryllTheme.px(MULTILINE_MIN_HEIGHT), TryllTheme.px(MULTILINE_MAX_HEIGHT))
	if not is_equal_approx(area.custom_minimum_size.y, height):
		area.custom_minimum_size = Vector2(0, height)


func _int_editor() -> Control:
	var parsed: Dictionary = TextFormat.try_parse_int(_pending_value)
	var spin := SpinBox.new()
	spin.step = 1.0
	spin.rounded = true
	spin.allow_greater = true
	spin.allow_lesser = true
	spin.min_value = -2147483648.0
	spin.max_value = 2147483647.0
	spin.value = float(parsed.value) if bool(parsed.ok) else 0.0
	_pending_value = str(int(spin.value))
	spin.value_changed.connect(func(value: float) -> void: _pending_value = str(int(value)))
	return spin


func _float_editor() -> Control:
	var parsed: Dictionary = TextFormat.try_parse_float(_pending_value)
	var line := LineEdit.new()
	line.text = TextFormat.shortest_f32(float(parsed.value) if bool(parsed.ok) else 0.0)
	_pending_value = line.text
	line.text_changed.connect(func(text: String) -> void: _pending_value = text.strip_edges())
	return line


func _bool_editor() -> Control:
	var toggle := CheckBox.new()
	toggle.button_pressed = _pending_value == "true"
	toggle.toggled.connect(func(on: bool) -> void: _pending_value = "true" if on else "false")
	return toggle


func _enum_editor(field: LabNodeFields.OverridableField) -> Control:
	var names: PackedStringArray = LabNodeFields.enum_members(field.enum_name).names
	var option := OptionButton.new()
	for member: String in names:
		option.add_item(member)
	var at := names.find(_pending_value)
	if option.item_count > 0:
		option.select(at if at >= 0 else 0)
		_pending_value = option.get_item_text(option.selected)
	option.item_selected.connect(func(index: int) -> void: _pending_value = option.get_item_text(index))
	return option


func _add(node_name: String, field: LabNodeFields.OverridableField) -> String:
	var error := LabNodeFields.validate_value(field, _pending_value)
	if not error.is_empty():
		_add_error.text = error
		_add_error.visible = true
		return error
	_add_error.visible = false
	var existing: LabData.ParamOverride = null
	for o: LabData.ParamOverride in _variant.overrides:
		if o != null and o.node_name == node_name and o.field_path == field.field_path:
			existing = o
			break
	if existing != null:
		existing.value = _pending_value
	else:
		_variant.overrides.append(LabData.ParamOverride.make(node_name, field.field_path, _pending_value))
	_refresh_list()
	_notify()
	return ""


func _refresh_list() -> void:
	for child: Node in _list_host.get_children():
		_list_host.remove_child(child)
		child.queue_free()
	if _variant == null:
		return
	for i in _variant.overrides.size():
		var o: LabData.ParamOverride = _variant.overrides[i]
		if o == null:
			continue
		var problem := problem_of(_graph, o)
		var row := HBoxContainer.new()
		row.name = "Override%d" % i
		var label := Label.new()
		label.name = "Text"
		label.text = row_text(o, problem)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.tooltip_text = label.text
		label.mouse_filter = Control.MOUSE_FILTER_PASS
		if not problem.is_empty():
			TryllTheme.style_label(label, TryllTheme.warn())
		row.add_child(label)
		var remove := Button.new()
		remove.name = "Remove"
		remove.text = REMOVE_TEXT
		remove.pressed.connect(remove_row.bind(i))
		row.add_child(remove)
		_list_host.add_child(row)


func _notify() -> void:
	if _on_changed.is_valid():
		_on_changed.call()


static func _index_of(option: OptionButton, text: String) -> int:
	for i in option.item_count:
		if option.get_item_text(i) == text:
			return i
	return -1
