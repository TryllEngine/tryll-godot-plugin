# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Properties column of the Model Manager dock: the sections of the selected model and its controls.
##
## Port of [code]BuildRight[/code] / [code]RefreshProps[/code] of Unity's [code]TryllModelManagerWindow[/code]
## (spec 05 section 2.1). PanelTint background with a hairline on the left, the header
## [code]MODEL PROPERTIES[/code], then a scrolling column. With nothing selected it shows the centred Dim
## [code]Select a model to view its details and controls.[/code]; otherwise it draws the section list of
## [code]P.build_properties()[/code] in order: header (name, outlined badges), languages, status (with the
## [code]<int>%[/code] progress bar while downloading), Lingotion voice, build registration, memory, memory
## placement, hotword biasing, controls, variant, licence and default sampling. Key/value rows use a 96 px Dim key.
## [br][br]
## The view only draws; the dock decides. A segment click emits [signal registration_requested],
## [signal placement_requested] or [signal hotwords_requested]; a control button emits [signal action_requested]
## with the action of [code]P.control_buttons()[/code]. Links open through [code]tryll_link.gd[/code].

## Emitted when a build-registration segment is clicked ([code]P.Registration[/code]).
signal registration_requested(model_name: String, registration: int)
## Emitted when a memory-placement segment is clicked ([code]P.PLACEMENT_*[/code]).
signal placement_requested(model_name: String, placement: int)
## Emitted when a hotword-bias segment is clicked ([code]P.HOTWORDS_*[/code]).
signal hotwords_requested(model_name: String, hotwords: int)
## Emitted when an enabled control button is pressed ([code]download[/code], [code]delete[/code],
## [code]load[/code] or [code]unload[/code]).
signal action_requested(model_name: String, action: String)

const P := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Link := preload("res://addons/tryll/editor/ui/tryll_link.gd")

## Width of a key column (unscaled pixels).
const KEY_WIDTH := 96.0
## Segment sections and the signal each one emits.
const SEGMENT_SECTIONS: Array[String] = ["registration", "placement", "hotwords"]

var _header: PanelContainer
var _scroll: ScrollContainer
var _content: VBoxContainer
var _model_name: String = ""
var _sections: Array[Dictionary] = []
var _bar: ProgressBar = null
var _bar_label: Label = null
var _segment_buttons: Dictionary = {}    # section id -> Array[Button] (in segment order)
var _control_buttons: Array[Button] = []


func _init() -> void:
	name = "Properties"
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override(&"separation", 0)
	add_child(column)
	_header = TryllTheme.panel_header(P.PROPERTIES_HEADER)
	_header.name = "Header"
	column.add_child(_header)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", 0)
	_scroll.add_child(_content)
	_restyle()
	_rebuild()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Shows the sections of [param model_name] ([code]P.build_properties()[/code]; an empty list shows the
## placeholder).
func show_sections(model_name: String, sections: Array[Dictionary]) -> void:
	_model_name = model_name
	_sections = sections.duplicate()
	_rebuild()


## Updates the progress bar in place while [param model_name] downloads (no rebuild).
func update_progress(model_name: String, percent: float) -> void:
	if _bar == null or model_name != _model_name or not is_instance_valid(_bar):
		return
	_bar.value = percent
	_bar_label.text = P.progress_title(percent)


## The model whose sections are shown ([code]""[/code] for the placeholder).
func debug_model_name() -> String:
	return _model_name


## Section ids shown, in order (empty for the placeholder).
func debug_section_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for section: Dictionary in _sections:
		ids.append(str(section.get("id", "")))
	return ids


## The placeholder text, or [code]""[/code] when a model is shown.
func debug_placeholder() -> String:
	if not _sections.is_empty():
		return ""
	var label := _content.find_child("Placeholder", true, false) as Label
	return label.text if label != null else ""


## The progress bar title, or [code]""[/code] when there is no bar.
func debug_progress_title() -> String:
	return _bar_label.text if _bar_label != null and is_instance_valid(_bar_label) else ""


## The control buttons: [code][{text, disabled}][/code].
func debug_controls() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for button: Button in _control_buttons:
		result.append({"text": button.text, "disabled": button.disabled})
	return result


## The selected segment label of section [param section_id], or [code]""[/code].
func debug_selected_segment(section_id: String) -> String:
	for button: Button in _segment_buttons.get(section_id, []):
		if button.button_pressed:
			return button.text
	return ""


## Clicks segment [param index] of section [param section_id] ([code]registration[/code],
## [code]placement[/code] or [code]hotwords[/code]) as the user would. False when there is no such segment.
func debug_click_segment_for_tests(section_id: String, index: int) -> bool:
	var buttons: Array = _segment_buttons.get(section_id, [])
	if index < 0 or index >= buttons.size():
		return false
	var button := buttons[index] as Button
	_on_segment_pressed(section_id, int(button.get_meta(&"value")))
	return true


## Presses the control button with [param action]. False when it is missing or disabled.
func debug_press_action_for_tests(action: String) -> bool:
	for button: Button in _control_buttons:
		if str(button.get_meta(&"action", "")) == action and not button.disabled:
			button.pressed.emit()
			return true
	return false


# ── Building ────────────────────────────────────────────────────────────────

func _rebuild() -> void:
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	_bar = null
	_bar_label = null
	_segment_buttons.clear()
	_control_buttons.clear()
	if _sections.is_empty():
		var box := MarginContainer.new()
		box.name = "Empty"
		box.add_theme_constant_override(&"margin_left", TryllTheme.pxi(16.0))
		box.add_theme_constant_override(&"margin_right", TryllTheme.pxi(16.0))
		box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(40.0))
		var label := Label.new()
		label.name = "Placeholder"
		label.text = Contract.MODEL_MANAGER_SELECT
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		TryllTheme.style_label(label, TryllTheme.dim())
		box.add_child(label)
		_content.add_child(box)
		return
	for section: Dictionary in _sections:
		_content.add_child(_build_section(section))


func _build_section(section: Dictionary) -> Control:
	var id := str(section.get("id", ""))
	var panel := TryllTheme.section_box(str(section.get("title", "")))
	panel.name = "Section_" + id
	var body := panel.get_node("Body") as VBoxContainer
	match id:
		"header":
			_fill_header(body, section)
		"languages":
			_fill_languages(body, section)
		"status":
			_fill_status(body, section)
		"lingotion_voice", "memory":
			body.add_child(_dim_text(str(section.get("text", ""))))
		"registration", "placement", "hotwords":
			_fill_segments(body, id, section)
		"controls":
			_fill_controls(body, section)
		"variant":
			_fill_variant(body, section)
		"licence":
			_fill_licence(body, section)
		"sampling":
			body.add_child(_wrapped(str(section.get("text", "")), TryllTheme.txt()))
	return panel


func _fill_header(body: VBoxContainer, section: Dictionary) -> void:
	var title := Label.new()
	title.name = "Name"
	title.text = str(section.get("name", ""))
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(title, TryllTheme.txt(), 15.0, true)
	body.add_child(title)
	var badges := HFlowContainer.new()
	badges.name = "Badges"
	badges.add_theme_constant_override(&"h_separation", TryllTheme.pxi(5.0))
	badges.add_theme_constant_override(&"v_separation", TryllTheme.pxi(3.0))
	for text: String in section.get("badges", PackedStringArray()):
		badges.add_child(_badge(text))
	body.add_child(_gap(6.0))
	body.add_child(badges)


func _fill_languages(body: VBoxContainer, section: Dictionary) -> void:
	var chips: PackedStringArray = section.get("chips", PackedStringArray())
	if chips.is_empty():
		body.add_child(_wrapped(str(section.get("empty_text", "")), TryllTheme.dim(), 0.0, "EmptyText"))
		return
	var flow := HFlowContainer.new()
	flow.name = "Chips"
	flow.add_theme_constant_override(&"h_separation", TryllTheme.pxi(5.0))
	flow.add_theme_constant_override(&"v_separation", TryllTheme.pxi(3.0))
	for chip: String in chips:
		flow.add_child(_badge(chip))
	body.add_child(flow)
	var note: Dictionary = section.get("note", {})
	if not note.is_empty():
		body.add_child(_gap(6.0))
		body.add_child(_wrapped(str(note.get("text", "")), TryllTheme.color(StringName(str(note.get("role", "dim")))), 0.0, "Note"))


func _fill_status(body: VBoxContainer, section: Dictionary) -> void:
	for entry: Dictionary in section.get("rows", []):
		body.add_child(_kv_row(entry))
	var progress := float(section.get("progress", -1.0))
	if progress < 0.0:
		return
	body.add_child(_gap(8.0))
	_bar = ProgressBar.new()
	_bar.name = "Progress"
	_bar.min_value = 0.0
	_bar.max_value = 100.0
	_bar.show_percentage = false
	_bar.value = progress
	_bar.custom_minimum_size = Vector2(0.0, TryllTheme.px(18.0))
	_bar_label = Label.new()
	_bar_label.name = "Title"
	_bar_label.text = str(section.get("progress_title", P.progress_title(progress)))
	_bar_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_bar_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	TryllTheme.style_label(_bar_label, TryllTheme.txt(), 11.0)
	_bar.add_child(_bar_label)
	body.add_child(_bar)


func _fill_segments(body: VBoxContainer, id: String, section: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.name = "Segments"
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	var group := ButtonGroup.new()
	var buttons: Array[Button] = []
	for segment: Dictionary in section.get("segments", []):
		var button := Button.new()
		button.name = "Segment_" + str(segment.get("label", "")).validate_node_name().replace(" ", "")
		button.text = str(segment.get("label", ""))
		button.toggle_mode = true
		button.button_group = group
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.set_meta(&"value", int(segment.get("value", 0)))
		var selected := bool(segment.get("selected", false))
		button.set_pressed_no_signal(selected)
		button.add_theme_font_size_override(&"font_size", TryllTheme.pxi(11.0))
		if selected:
			var fg := TryllTheme.color(StringName(str(segment.get("role", "dim"))))
			for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color", &"font_hover_pressed_color"]:
				button.add_theme_color_override(state, fg)
			var bold := TryllTheme.bold_font()
			if bold != null:
				button.add_theme_font_override(&"font", bold)
		button.pressed.connect(_on_segment_pressed.bind(id, int(segment.get("value", 0))))
		row.add_child(button)
		buttons.append(button)
	_segment_buttons[id] = buttons
	body.add_child(row)
	var hint := str(section.get("hint", ""))
	if not hint.is_empty():
		body.add_child(_gap(6.0))
		body.add_child(_dim_text(hint, "Hint"))


func _fill_controls(body: VBoxContainer, section: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	for spec: Dictionary in section.get("buttons", []):
		var button := Button.new()
		var action := str(spec.get("action", ""))
		button.name = "Action_" + (action if not action.is_empty() else "none%d" % _control_buttons.size())
		button.text = str(spec.get("label", ""))
		button.disabled = not bool(spec.get("enabled", false))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_stretch_ratio = 1.0
		button.set_meta(&"action", action)
		if not action.is_empty():
			button.pressed.connect(_on_action_pressed.bind(action))
		row.add_child(button)
		_control_buttons.append(button)
	body.add_child(row)


func _fill_variant(body: VBoxContainer, section: Dictionary) -> void:
	for entry: Dictionary in section.get("rows", []):
		body.add_child(_kv_row(entry))
	var files_label := _dim_text("files", "FilesLabel")
	body.add_child(_gap(6.0))
	body.add_child(files_label)
	for file: String in section.get("files", PackedStringArray()):
		body.add_child(_dim_text(file))


func _fill_licence(body: VBoxContainer, section: Dictionary) -> void:
	var url := str(section.get("url", ""))
	if url.is_empty():
		body.add_child(_wrapped(str(section.get("missing", "")), TryllTheme.dim(), 0.0, "Missing"))
		return
	body.add_child(_wrapped(str(section.get("notice", "")), TryllTheme.txt(), 0.0, "Notice"))
	body.add_child(_gap(4.0))
	body.add_child(_link(url, url))


# ── Pieces ──────────────────────────────────────────────────────────────────

func _kv_row(entry: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.name = "Row_" + str(entry.get("key", "")).validate_node_name().replace(" ", "")
	row.add_theme_constant_override(&"separation", 0)
	var key := Label.new()
	key.name = "Key"
	key.text = str(entry.get("key", ""))
	key.custom_minimum_size = Vector2(TryllTheme.px(KEY_WIDTH), 0.0)
	key.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	TryllTheme.style_label(key, TryllTheme.dim())
	row.add_child(key)
	var url := str(entry.get("url", ""))
	if url.is_empty():
		row.add_child(_wrapped(str(entry.get("value", "")), TryllTheme.txt(), 0.0, "Value"))
	else:
		row.add_child(_link(str(entry.get("value", "")), url))
	var holder := MarginContainer.new()
	holder.name = row.name
	row.name = "Line"
	holder.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(2.0))
	holder.add_child(row)
	return holder


func _link(text: String, url: String) -> Control:
	var link := LinkButton.new()
	link.name = "Value"
	link.text = text
	link.underline = LinkButton.UNDERLINE_MODE_ALWAYS
	link.tooltip_text = url
	link.focus_mode = Control.FOCUS_NONE
	link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	link.set_meta(&"url", url)
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color", &"font_hover_pressed_color"]:
		link.add_theme_color_override(state, TryllTheme.accent())
	link.pressed.connect(func() -> void: Link.open_url(url))
	return link


func _badge(text: String) -> Label:
	var badge := Label.new()
	badge.text = text
	TryllTheme.style_label(badge, TryllTheme.dim(), 10.0)
	badge.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(Color(0, 0, 0, 0), 8.0, TryllTheme.hairline(), 1, Vector4(6, 1, 6, 1)))
	badge.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return badge


func _wrapped(text: String, fg: Color, size: float = 0.0, node_name: String = "") -> Label:
	var label := Label.new()
	if not node_name.is_empty():
		label.name = node_name
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size = Vector2(TryllTheme.px(40.0), 0.0)
	TryllTheme.style_label(label, fg, size)
	return label


func _dim_text(text: String, node_name: String = "") -> Label:
	return _wrapped(text, TryllTheme.dim(), 11.0, node_name)


func _gap(height: float) -> Control:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, TryllTheme.px(height))
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return gap


# ── Events ──────────────────────────────────────────────────────────────────

func _on_segment_pressed(section_id: String, value: int) -> void:
	if _model_name.is_empty():
		return
	var model_name := _model_name
	# Deferred: the dock rebuilds this view in answer, which frees the button handling the click.
	match section_id:
		"registration":
			registration_requested.emit.call_deferred(model_name, value)
		"placement":
			placement_requested.emit.call_deferred(model_name, value)
		"hotwords":
			hotwords_requested.emit.call_deferred(model_name, value)


func _on_action_pressed(action: String) -> void:
	if not _model_name.is_empty():
		action_requested.emit.call_deferred(_model_name, action)


func _on_host_colors_changed() -> void:
	_restyle()
	_rebuild()


func _restyle() -> void:
	var fill := TryllTheme.flat_box(TryllTheme.panel_tint())
	fill.border_color = TryllTheme.hairline()
	fill.border_width_left = TryllTheme.pxi(1.0)
	add_theme_stylebox_override(&"panel", fill)
	_header.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(12, 7, 12, 7)))
	TryllTheme.style_label(_header.get_node("Label") as Label, TryllTheme.dim(), 10.0, true)
