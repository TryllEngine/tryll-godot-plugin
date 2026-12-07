# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## Collapsible section of the Turn Inspector and the Agent Log payload views (spec 06 section 1.7).
##
## Header row on Panel2: caret ([code]▾[/code] open, [code]▸[/code] closed), the UPPER-CASED bold 11 px title,
## optional dim trailing text, an optional extra header control and an optional [code]copy[/code] button
## (48 px wide) that puts the copy function's result on the clipboard and shows [code]copied[/code] for
## 900 ms. Clicking the header (not a button in it) toggles the body. Add content to [method get_body].

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

const CARET_OPEN := "▾"
const CARET_CLOSED := "▸"
const COPY_LABEL := "copy"
const COPIED_LABEL := "copied"
const COPY_TOOLTIP := "Copy to clipboard"
## Seconds the copy button shows [constant COPIED_LABEL].
const COPIED_SECONDS := 0.9

## Emitted when the body opens or closes.
signal toggled(open: bool)

## Test seam: when valid, receives the copied text instead of the system clipboard.
static var debug_clipboard: Callable = Callable()

var _header: PanelContainer
var _caret: Label
var _title: Label
var _trailing: Label
var _copy_button: Button = null
var _copy_source: Callable = Callable()
var _body_box: PanelContainer
var _body: VBoxContainer
var _open: bool = true
var _copy_generation: int = 0


func _init() -> void:
	add_theme_constant_override(&"separation", 0)
	_header = PanelContainer.new()
	_header.name = "Header"
	_header.mouse_filter = Control.MOUSE_FILTER_STOP
	_header.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_header.gui_input.connect(_on_header_input)
	add_child(_header)
	var row := HBoxContainer.new()
	row.name = "Row"
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	_header.add_child(row)
	_caret = Label.new()
	_caret.name = "Caret"
	_caret.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_caret)
	_title = Label.new()
	_title.name = "Title"
	_title.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(spacer)
	_trailing = Label.new()
	_trailing.name = "Trailing"
	_trailing.visible = false
	_trailing.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_trailing)
	_body_box = PanelContainer.new()
	_body_box.name = "BodyBox"
	add_child(_body_box)
	_body = VBoxContainer.new()
	_body.name = "Body"
	_body_box.add_child(_body)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## Sets the title, the trailing text, whether the body starts open, the copy function ([code]func() -> String[/code];
## invalid = no copy button) and an extra header control placed before the copy button. Returns the section.
func setup(title: String, trailing: String = "", open: bool = true, copy: Callable = Callable(), header_extra: Control = null) -> Control:
	_title.text = title.to_upper()
	set_trailing(trailing)
	var row := _header.get_node("Row") as HBoxContainer
	if header_extra != null:
		row.add_child(header_extra)
	_copy_source = copy
	if copy.is_valid() and _copy_button == null:
		_copy_button = Button.new()
		_copy_button.name = "Copy"
		_copy_button.text = COPY_LABEL
		_copy_button.tooltip_text = COPY_TOOLTIP
		_copy_button.focus_mode = Control.FOCUS_NONE
		_copy_button.pressed.connect(_on_copy_pressed)
		row.add_child(_copy_button)
	set_open(open)
	_restyle()
	return self


## The container that holds the section's content.
func get_body() -> VBoxContainer:
	return _body


## Sets the dim text at the right of the header ("" hides it).
func set_trailing(text: String) -> void:
	_trailing.text = text
	_trailing.visible = not text.is_empty()


## Opens or closes the body.
func set_open(open: bool) -> void:
	var changed := open != _open
	_open = open
	_body_box.visible = open
	_caret.text = CARET_OPEN if open else CARET_CLOSED
	if changed:
		toggled.emit(open)


## True while the body is shown.
func is_open() -> bool:
	return _open


## Flips the body, as a header click does.
func toggle() -> void:
	set_open(not _open)


## The copy button's current text ("" when the section has none).
func debug_copy_text() -> String:
	return _copy_button.text if _copy_button != null else ""


## Presses the copy button as a click would.
func debug_click_copy_for_tests() -> void:
	_on_copy_pressed()


func _on_header_input(event: InputEvent) -> void:
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
		toggle()
		_header.accept_event()


func _on_copy_pressed() -> void:
	if not _copy_source.is_valid():
		return
	var text := str(_copy_source.call())
	if debug_clipboard.is_valid():
		debug_clipboard.call(text)
	else:
		DisplayServer.clipboard_set(text)
	# A silent clipboard write looks like a dead button.
	_copy_button.text = COPIED_LABEL
	_copy_generation += 1
	var generation := _copy_generation
	if not is_inside_tree():
		return
	await get_tree().create_timer(COPIED_SECONDS).timeout
	if is_instance_valid(self) and _copy_button != null and generation == _copy_generation:
		_copy_button.text = COPY_LABEL


func _restyle() -> void:
	_header.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel2(), 0.0, Color(0, 0, 0, 0), 0, Vector4(10, 4, 10, 4)))
	_body_box.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.line(), Vector4(10, 6, 10, 8)))
	TryllTheme.style_label(_caret, TryllTheme.faint())
	_caret.custom_minimum_size.x = TryllTheme.px(12.0)
	TryllTheme.style_label(_title, TryllTheme.dim(), 11.0, true)
	TryllTheme.style_label(_trailing, TryllTheme.faint(), 11.0)
	if _copy_button != null:
		_copy_button.custom_minimum_size = Vector2(TryllTheme.px(48.0), 0.0)
		_copy_button.add_theme_font_size_override(&"font_size", TryllTheme.pxi(10.0))
