# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## Downloads popover of the Model Manager dock: running, queued and recent downloads, newest first.
##
## Port of [code]BuildDownloadsOverlay[/code] / [code]DownloadCard[/code] of Unity's
## [code]TryllModelManagerWindow[/code] (spec 05 section 2.2). A floating panel anchored top-right under the
## toolbar (8 px from the right edge, 32 px from the top), width 340, at most 460 high, Panel fill, hairline border,
## radius 6. Header [code]Downloads[/code] with [code]Clear[/code] (removes finished jobs; the dock does it on
## [signal clear_requested]); [code]No recent downloads.[/code] when empty. Each card: the glyph ([code]●[/code]
## Warn queued or active, [code]✗[/code] Err failed, [code]✓[/code] Ok done) and the name; an active card adds a
## progress bar and the Dim line [code]<bytes> / <total> · <speed> · ETA <eta>[/code]; a queued card the Dim
## [code]Queued[/code]; a finished card [code]<size> · done[/code] or [code]Failed — <error>[/code].
## [br][br]
## It is a plain [PanelContainer] in the dock (not a [PopupPanel]), so it stays open while downloads tick; the
## dock adds it last so it draws above the body. Cards are the dictionaries of [code]Jobs.cards()[/code].

## Emitted when Clear is pressed.
signal clear_requested()

const Jobs := preload("res://addons/tryll/editor/models/logic/tryll_download_jobs.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Width of the popover (unscaled pixels).
const WIDTH := 340.0
## Maximum height of the popover (unscaled pixels).
const MAX_HEIGHT := 460.0
## Distance from the dock's right edge (unscaled pixels).
const RIGHT_INSET := 8.0
## Distance from the dock's top edge, under the toolbar (unscaled pixels).
const TOP_INSET := 32.0
## Node name of the Clear button.
const NAME_CLEAR := "Clear"

var _head: PanelContainer
var _title: Label
var _clear: Button
var _scroll: ScrollContainer
var _list: VBoxContainer
var _cards: Array[Dictionary] = []


func _init() -> void:
	name = "DownloadsPopover"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_END
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override(&"separation", 0)
	add_child(column)
	_head = PanelContainer.new()
	_head.name = "Head"
	column.add_child(_head)
	var head_row := HBoxContainer.new()
	head_row.name = "Row"
	_head.add_child(head_row)
	_title = Label.new()
	_title.name = "Title"
	_title.text = Jobs.POPOVER_TITLE
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head_row.add_child(_title)
	_clear = Button.new()
	_clear.name = NAME_CLEAR
	_clear.text = Jobs.CLEAR_TEXT
	_clear.focus_mode = Control.FOCUS_NONE
	_clear.pressed.connect(func() -> void: clear_requested.emit())
	head_row.add_child(_clear)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.name = "Cards"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", 0)
	_scroll.add_child(_list)
	_restyle()
	_rebuild()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Shows [param cards] ([code]Jobs.cards()[/code], newest first).
func set_cards(cards: Array[Dictionary]) -> void:
	_cards = cards.duplicate()
	_rebuild()


## Shows the popover.
func open() -> void:
	visible = true
	_fit_height.call_deferred()


## Hides the popover.
func close() -> void:
	visible = false


## Shows the popover when hidden, hides it when shown.
func toggle() -> void:
	if visible:
		close()
	else:
		open()


## The card captions shown: [code][{name, glyph, caption, bar}][/code] (empty when there are no jobs).
func debug_cards() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for card: Dictionary in _cards:
		result.append({"name": card["name"], "glyph": card["glyph"], "caption": card["caption"], "bar": card["show_bar"]})
	return result


## The empty-state text, or [code]""[/code] when there are cards.
func debug_empty_text() -> String:
	var label := _list.get_node_or_null("Empty/Label") as Label
	return label.text if label != null else ""


## Presses Clear.
func debug_clear_for_tests() -> void:
	_clear.pressed.emit()


# ── Building ────────────────────────────────────────────────────────────────

func _rebuild() -> void:
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	if _cards.is_empty():
		var box := MarginContainer.new()
		box.name = "Empty"
		box.add_theme_constant_override(&"margin_left", TryllTheme.pxi(14.0))
		box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(16.0))
		box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(16.0))
		var empty := Label.new()
		empty.name = "Label"
		empty.text = Jobs.EMPTY_TEXT
		TryllTheme.style_label(empty, TryllTheme.dim())
		box.add_child(empty)
		_list.add_child(box)
	else:
		for i in _cards.size():
			var card := _make_card(_cards[i])
			card.name = "Card%d" % i
			_list.add_child(card)
	if visible:
		_fit_height.call_deferred()


func _make_card(card: Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(12, 8, 12, 8)))
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	panel.add_child(column)
	var top := HBoxContainer.new()
	top.name = "Top"
	top.add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	column.add_child(top)
	var glyph := Label.new()
	glyph.name = "Glyph"
	glyph.text = str(card["glyph"])
	TryllTheme.style_label(glyph, TryllTheme.color(StringName(str(card["glyph_role"]))))
	top.add_child(glyph)
	var name_label := Label.new()
	name_label.name = "Name"
	name_label.text = str(card["name"])
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.add_theme_color_override(&"font_color", TryllTheme.txt())
	top.add_child(name_label)
	if bool(card["show_bar"]):
		var bar := ProgressBar.new()
		bar.name = "Bar"
		bar.min_value = 0.0
		bar.max_value = 100.0
		bar.show_percentage = false
		bar.value = float(card["fraction"]) * 100.0
		bar.custom_minimum_size = Vector2(0.0, TryllTheme.px(8.0))
		column.add_child(bar)
	var caption := Label.new()
	caption.name = "Caption"
	caption.text = str(card["caption"])
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(caption, TryllTheme.color(StringName(str(card["caption_role"]))), 11.0)
	column.add_child(caption)
	return panel


## Sizes the scroll to its content, capped so the whole popover stays within [constant MAX_HEIGHT].
func _fit_height() -> void:
	if not is_instance_valid(self):
		return
	var cap := TryllTheme.px(MAX_HEIGHT) - _head.get_combined_minimum_size().y - TryllTheme.px(2.0)
	var wanted := _list.get_combined_minimum_size().y
	_scroll.custom_minimum_size = Vector2(0.0, clampf(wanted, 0.0, maxf(0.0, cap)))
	reset_size()


func _on_host_colors_changed() -> void:
	_restyle()
	_rebuild()


func _restyle() -> void:
	add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel(), 6.0, TryllTheme.hairline(), 1))
	_head.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.hairline(), Vector4(12, 8, 8, 6)))
	TryllTheme.style_label(_title, TryllTheme.txt(), 0.0, true)
	_clear.add_theme_font_size_override(&"font_size", TryllTheme.pxi(11.0))
	custom_minimum_size = Vector2(TryllTheme.px(WIDTH), 0.0)
	offset_left = -TryllTheme.px(WIDTH + RIGHT_INSET)
	offset_right = -TryllTheme.px(RIGHT_INSET)
	offset_top = TryllTheme.px(TOP_INSET)
	offset_bottom = TryllTheme.px(TOP_INSET)
