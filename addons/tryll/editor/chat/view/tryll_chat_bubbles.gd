# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends ScrollContainer
## The chat list of the Tryll Chat dock: one user bubble and one assistant bubble (or status row) per turn (spec 05
## 1.1 and 1.6).
##
## A [ScrollContainer] (Panel fill, radius 6, min height 200) over a column of rows. A user row is right-aligned, an
## assistant row left-aligned; each bubble takes 80 % of the width (a spacer holds the other 20 %). User bubbles:
## UserBub fill, radius 10, header [code]You[/code]. Assistant bubbles: AsstBub fill (SelBub when selected), 1 px
## Line border (2 px Accent when selected), header = the agent node's name. A completed turn without assistant text
## is a compact status row (Panel2, radius 6, 11 px italic at 0.75 opacity). A completed turn with text and a
## non-success status gets a 9 px bold badge. Clicking a completed assistant bubble emits [signal turn_selected].
## Model output is shown as plain text (no BBCode).
## [br][br]
## Each row is a holder named [code]Turn<n>User[/code] / [code]Turn<n>Assistant[/code] whose only child carries the
## contract name ([code]tryll-chat-user-bubble[/code], [code]tryll-chat-assistant-bubble[/code]); Godot renames
## duplicate sibling names, so the holders keep the contract names intact. The list follows its tail
## ([code]tryll_tail_follow.gd[/code]): appends scroll to the end only while the user has not scrolled away.

const Logic := preload("res://addons/tryll/editor/chat/logic/tryll_chat_turn_logic.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const TailFollow := preload("res://addons/tryll/editor/ui/tryll_tail_follow.gd")

## Emitted when the user clicks a completed assistant bubble.
signal turn_selected(turn_key: String)

## Name of the label holding a bubble's body text.
const BODY_NAME := "Body"
## Name of the label holding a bubble's header.
const HEADER_NAME := "Header"
## Name of the terminal badge label.
const BADGE_NAME := "Badge"
## Share of the row width a bubble may take.
const BUBBLE_RATIO := 0.8

var _rows: VBoxContainer
var _tail: RefCounted
var _streaming_label: Label = null
var _streaming_key: String = ""
var _row_count: int = 0


func _init() -> void:
	name = "ChatScroll"
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_rows)
	_tail = TailFollow.for_scroll(self)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


## The tail-follow adapter of the list.
func get_tail() -> RefCounted:
	return _tail


## Rebuilds every row from [param turns] ([code]TurnRecord[/code]s): [param active] is the streaming turn (or null),
## [param selected_key] the selected turn key ("" = none), [param assistant_name] the assistant header.
func render(turns: Array, active: Logic.TurnRecord, selected_key: String, assistant_name: String) -> void:
	_clear()
	for item: Variant in turns:
		var turn := item as Logic.TurnRecord
		if turn == null:
			continue
		if not turn.user_text.is_empty():
			_add_user_row(turn.user_text)
		var is_active := not turn.is_complete and turn == active
		if turn.is_complete or is_active or not turn.assistant_text.is_empty():
			var label := _add_assistant_row(turn, selected_key, assistant_name)
			if is_active:
				_streaming_label = label
				_streaming_key = turn.turn_key
	_tail.call(&"notify_append")


## Adds the user bubble of a new turn.
func append_user(text: String) -> void:
	_add_user_row(text)
	_streaming_label = null
	_streaming_key = ""


## Shows the streamed text of [param turn]: the first chunk adds its assistant bubble, later chunks update it.
func update_streaming(turn: Logic.TurnRecord, assistant_name: String) -> void:
	if turn == null:
		return
	if _streaming_label == null or not is_instance_valid(_streaming_label) or _streaming_key != turn.turn_key:
		_streaming_label = _add_assistant_row(turn, "", assistant_name)
		_streaming_key = turn.turn_key
	else:
		_streaming_label.text = turn.assistant_text
	_tail.call(&"notify_append")


## Follows the tail again and scrolls to the end (the user sent a message).
func reset_following() -> void:
	_tail.call(&"reset_following")


## Texts of the user bubbles, top to bottom.
func debug_user_texts() -> PackedStringArray:
	return _texts_of(Contract.NAME_CHAT_USER_BUBBLE)


## Texts of the assistant bubbles and status rows, top to bottom.
func debug_assistant_texts() -> PackedStringArray:
	return _texts_of(Contract.NAME_CHAT_ASSISTANT_BUBBLE)


## Badge texts of the assistant bubbles ("" where there is none), top to bottom.
func debug_badges() -> PackedStringArray:
	var badges := PackedStringArray()
	for bubble: Node in _bubbles(Contract.NAME_CHAT_ASSISTANT_BUBBLE):
		var badge := bubble.find_child(BADGE_NAME, true, false) as Label
		badges.append(badge.text if badge != null else "")
	return badges


## The assistant bubble panel of [param turn_key], or null.
func debug_bubble_of(turn_key: String) -> Control:
	for bubble: Node in _bubbles(Contract.NAME_CHAT_ASSISTANT_BUBBLE):
		if str(bubble.get_meta(&"turn_key", "")) == turn_key:
			return bubble as Control
	return null


## Clicks the assistant bubble of [param turn_key] as the user would. Returns false when it cannot be clicked.
func debug_click_turn(turn_key: String) -> bool:
	var bubble := debug_bubble_of(turn_key)
	if bubble == null or not bool(bubble.get_meta(&"selectable", false)):
		return false
	turn_selected.emit(turn_key)
	return true


# ── Rows ────────────────────────────────────────────────────────────────────

func _add_user_row(text: String) -> void:
	var holder := _row_holder("Turn%dUser" % _row_count)
	holder.add_child(_spacer())
	var bubble := PanelContainer.new()
	bubble.name = Contract.NAME_CHAT_USER_BUBBLE
	bubble.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bubble.size_flags_stretch_ratio = BUBBLE_RATIO * 10.0
	bubble.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.user_bub(), 10.0, Color(0, 0, 0, 0), 0, Vector4(10, 6, 10, 6)))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	bubble.add_child(column)
	column.add_child(_header(Logic.USER_BUBBLE_NAME))
	column.add_child(_body(text))
	holder.add_child(bubble)
	_rows.add_child(holder)


func _add_assistant_row(turn: Logic.TurnRecord, selected_key: String, assistant_name: String) -> Label:
	var status_row := turn.is_complete and Logic.uses_status_row(turn)
	var selected := turn.is_complete and not selected_key.is_empty() and turn.turn_key == selected_key
	var display_text := Logic.status_row_label(turn.display) if status_row else turn.assistant_text

	var holder := _row_holder("Turn%dAssistant" % _row_count)
	var bubble := PanelContainer.new()
	bubble.name = Contract.NAME_CHAT_ASSISTANT_BUBBLE
	bubble.set_meta(&"turn_key", turn.turn_key)
	bubble.set_meta(&"selectable", turn.is_complete)
	bubble.set_meta(&"selected", selected)
	bubble.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bubble.size_flags_stretch_ratio = BUBBLE_RATIO * 10.0
	var box: StyleBoxFlat
	if status_row:
		box = TryllTheme.flat_box(TryllTheme.panel2(), TryllTheme.RADIUS_CELL, TryllTheme.accent() if selected else TryllTheme.line(),
			2 if selected else 1, Vector4(8, 4, 8, 4))
	else:
		box = TryllTheme.flat_box(TryllTheme.sel_bub() if selected else TryllTheme.asst_bub(), 10.0,
			TryllTheme.accent() if selected else TryllTheme.line(), 2 if selected else 1, Vector4(10, 6, 10, 6))
	bubble.add_theme_stylebox_override(&"panel", box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.add_child(column)
	if not status_row:
		column.add_child(_header(assistant_name))
	var body := _body(display_text)
	if status_row:
		TryllTheme.style_label(body, TryllTheme.txt(), 11.0)
		var italic := _italic_font()
		if italic != null:
			body.add_theme_font_override(&"font", italic)
		body.self_modulate = Color(1, 1, 1, 0.75)
	column.add_child(body)
	var badge_text := Logic.terminal_badge_label(turn)
	if not badge_text.is_empty():
		var badge_box := MarginContainer.new()
		badge_box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(3.0))
		var badge := Label.new()
		badge.name = BADGE_NAME
		badge.text = badge_text
		TryllTheme.style_label(badge, TryllTheme.txt(), 9.0, true)
		badge.self_modulate = Color(1, 1, 1, 0.7)
		badge_box.add_child(badge)
		column.add_child(badge_box)
	if turn.is_complete:
		bubble.mouse_filter = Control.MOUSE_FILTER_STOP
		bubble.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		bubble.gui_input.connect(_on_bubble_input.bind(turn.turn_key))
	holder.add_child(bubble)
	holder.add_child(_spacer())
	_rows.add_child(holder)
	return body


func _row_holder(holder_name: String) -> HBoxContainer:
	_row_count += 1
	var holder := HBoxContainer.new()
	holder.name = holder_name
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_theme_constant_override(&"separation", 0)
	return holder


func _spacer() -> Control:
	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.size_flags_stretch_ratio = (1.0 - BUBBLE_RATIO) * 10.0
	return spacer


func _header(text: String) -> Label:
	var label := Label.new()
	label.name = HEADER_NAME
	label.text = text
	TryllTheme.style_label(label, TryllTheme.txt(), 10.0, true)
	label.self_modulate = Color(1, 1, 1, 0.65)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _body(text: String) -> Label:
	var label := Label.new()
	label.name = BODY_NAME
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TryllTheme.style_label(label, TryllTheme.txt())
	return label


func _on_bubble_input(event: InputEvent, turn_key: String) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		turn_selected.emit(turn_key)


func _clear() -> void:
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_streaming_label = null
	_streaming_key = ""
	_row_count = 0


func _bubbles(contract_name: String) -> Array[Node]:
	var result: Array[Node] = []
	for holder: Node in _rows.get_children():
		if holder.is_queued_for_deletion():
			continue
		var bubble := holder.get_node_or_null(NodePath(contract_name))
		if bubble != null:
			result.append(bubble)
	return result


func _texts_of(contract_name: String) -> PackedStringArray:
	var texts := PackedStringArray()
	for bubble: Node in _bubbles(contract_name):
		var body := bubble.find_child(BODY_NAME, true, false) as Label
		texts.append(body.text if body != null else "")
	return texts


func _restyle() -> void:
	add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel(), TryllTheme.RADIUS_CELL, Color(0, 0, 0, 0), 0, Vector4(6, 4, 6, 4)))
	custom_minimum_size = Vector2(0.0, TryllTheme.px(200.0))
	_rows.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))


static func _italic_font() -> Font:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	var editor_theme := Engine.get_singleton(&"EditorInterface").call(&"get_editor_theme") as Theme
	if editor_theme != null and editor_theme.has_font(&"italic", &"EditorFonts"):
		return editor_theme.get_font(&"italic", &"EditorFonts")
	return null
