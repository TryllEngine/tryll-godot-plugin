# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends GraphNode
## One node on the Workflow Graph canvas (Unity [code]TryllWorkflowNodeView[/code]; spec 06 4.3, 4.6).
##
## Its [member Node.name] is a stable internal id given by the canvas, never the workflow node name
## (names change). A workflow node ([method setup_node]) shows its name as the title, its type as a dim
## italic label in the title bar, one row [code]in[/code] with the input port on the left, and one
## row per exit field with a right-aligned exit name and an output port on the right, in declaration
## order. The output port index of an exit is its index in that order; [method exit_at_port] and
## [method port_of_exit] translate. The synthetic Entry node ([method setup_entry]) has the title
## [code]Entry[/code], no input and one output row [code]start[/code].
## [br][br]
## A double click on the title bar emits [signal rename_requested]; a right click emits
## [signal context_requested] (the canvas offers [code]Open Documentation[/code] there when the params
## have a docs URL).

const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Title of the synthetic Entry node.
const ENTRY_TITLE := "Entry"
## Port name of the Entry node's output.
const ENTRY_PORT_NAME := "start"
## Label of a workflow node's input row.
const INPUT_PORT_NAME := "in"
## Opacity of the type label (Unity 70%).
const TYPE_LABEL_ALPHA := 0.7
## Port type of every slot (all ports are compatible).
const PORT_TYPE := 0

## The user double-clicked the title bar.
signal rename_requested(view: GraphNode)
## The user right-clicked the node; [param screen_position] is in screen coordinates.
signal context_requested(view: GraphNode, screen_position: Vector2)

## The workflow node shown, or null for Entry.
var desc: TryllNodeDescription = null
## True for the synthetic Entry node.
var is_entry: bool = false

var _exits: Array[Dictionary] = []
var _params_id: int = 0
var _type_label: Label = null
var _swatch: Panel = null


func _init() -> void:
	gui_input.connect(_on_gui_input)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Builds the Entry node: title [constant ENTRY_TITLE], one output row [constant ENTRY_PORT_NAME].
func setup_entry() -> void:
	is_entry = true
	desc = null
	title = ENTRY_TITLE
	tooltip_text = "Entry: wire 'start' to the node each turn starts at."
	var row := _add_row(ENTRY_PORT_NAME, HORIZONTAL_ALIGNMENT_RIGHT)
	row.name = "StartRow"
	set_slot(0, false, PORT_TYPE, TryllTheme.accent(), true, PORT_TYPE, TryllTheme.accent())
	_exits = [{"field": "", "exit_name": ENTRY_PORT_NAME}]


## Builds the view of [param p_desc]: input row, then one row per exit field.
func setup_node(p_desc: TryllNodeDescription) -> void:
	is_entry = false
	desc = p_desc
	_params_id = p_desc.params.get_instance_id() if p_desc != null and p_desc.params != null else 0
	_type_label = Label.new()
	_type_label.name = "TypeLabel"
	_type_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_swatch = Panel.new()
	_swatch.name = "TypeSwatch"
	_swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var titlebar := get_titlebar_hbox()
	titlebar.add_child(_type_label)
	titlebar.add_child(_swatch)
	var input_row := _add_row(INPUT_PORT_NAME, HORIZONTAL_ALIGNMENT_LEFT)
	input_row.name = "InputRow"
	set_slot(0, true, PORT_TYPE, TryllTheme.accent(), false, PORT_TYPE, TryllTheme.accent())
	_exits.clear()
	if p_desc != null and p_desc.params != null:
		for exit_field: Dictionary in Registry.get_exit_fields(p_desc.params):
			var row := _add_row(str(exit_field["exit_name"]), HORIZONTAL_ALIGNMENT_RIGHT)
			row.name = "Exit_" + str(exit_field["exit_name"])
			set_slot(get_child_count() - 1, false, PORT_TYPE, TryllTheme.accent(), true, PORT_TYPE, TryllTheme.accent())
			_exits.append(exit_field.duplicate())
	refresh()


## Re-reads the title (node name) and the type label from the description.
func refresh() -> void:
	if is_entry or desc == null:
		return
	title = desc.node_name
	var type_name := Registry.display_name(desc.params) if desc.params != null else Registry.NULL_DISPLAY_NAME
	if _type_label != null:
		_type_label.text = type_name
	if _swatch != null:
		_swatch.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.node_color(type_name), TryllTheme.RADIUS_BAR))


## The name this view stands for: [constant ENTRY_TITLE] for Entry, else the node name.
func node_name() -> String:
	if is_entry:
		return ENTRY_TITLE
	return desc.node_name if desc != null else ""


## Instance id of the params the rows were built for (0 for none); the canvas rebuilds the view when
## the node's params object changes.
func params_id() -> int:
	return _params_id


## The exit of output port [param port] ([code]{field, exit_name}[/code]), or an empty dictionary.
## Entry's port 0 is [code]{field: "", exit_name: "start"}[/code].
func exit_at_port(port: int) -> Dictionary:
	return _exits[port] if port >= 0 and port < _exits.size() else {}


## The output port index of the exit named [param exit_name], or -1.
func port_of_exit(exit_name: String) -> int:
	for i in _exits.size():
		if str(_exits[i]["exit_name"]) == exit_name:
			return i
	return -1


## Number of output ports.
func exit_count() -> int:
	return _exits.size()


## The params' documentation URL, or [code]""[/code].
func docs_url() -> String:
	if desc == null or desc.params == null:
		return ""
	return desc.params.get_docs_url()


func _add_row(text: String, alignment: HorizontalAlignment) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = alignment
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)
	return label


func _restyle() -> void:
	var accent := TryllTheme.accent()
	for i in get_child_count():
		if is_slot_enabled_left(i):
			set_slot_color_left(i, accent)
		if is_slot_enabled_right(i):
			set_slot_color_right(i, accent)
	if _type_label != null:
		var dim := TryllTheme.dim()
		_type_label.add_theme_color_override(&"font_color", Color(dim.r, dim.g, dim.b, dim.a * TYPE_LABEL_ALPHA))
		var italic := _italic_font()
		if italic != null:
			_type_label.add_theme_font_override(&"font", italic)
	if _swatch != null:
		_swatch.custom_minimum_size = Vector2(TryllTheme.px(8.0), TryllTheme.px(8.0))
	refresh()


func _on_gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return
	if button.button_index == MOUSE_BUTTON_LEFT and button.double_click and not is_entry:
		if get_titlebar_hbox().get_rect().has_point(button.position):
			accept_event()
			rename_requested.emit(self)
	elif button.button_index == MOUSE_BUTTON_RIGHT and not is_entry:
		accept_event()
		context_requested.emit(self, get_screen_transform() * button.position)


static func _italic_font() -> Font:
	if not Engine.is_editor_hint():
		return null
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme == null:
		return null
	for font_name: String in ["doc_italic", "italic", "main_italic"]:
		if editor_theme.has_font(font_name, "EditorFonts"):
			return editor_theme.get_font(font_name, "EditorFonts")
	return null
