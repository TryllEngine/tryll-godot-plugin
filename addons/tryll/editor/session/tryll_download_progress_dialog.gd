# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends AcceptDialog
## Cancelable progress dialog of the run model guard (spec 04 section 17): title [code]Tryll[/code], a caption,
## a progress bar and one [code]Cancel[/code] button.
##
## Godot has no global cancelable progress bar for plugins (Unity uses
## [code]EditorUtility.DisplayCancelableProgressBar[/code]), so the guard shows this dialog while it downloads the
## missing registered models. [method set_progress] updates it; pressing [code]Cancel[/code], closing the window or
## pressing Escape emits [signal cancel_requested] once. The dialog never closes itself on cancel: the guard closes
## it with [method close] when its wait ends.

## Emitted once when the user cancels (button, close button or Escape).
signal cancel_requested

## Dialog title (Unity's progress bar title).
const TITLE := "Tryll"
## Text of the only button.
const CANCEL_TEXT := "Cancel"
## Minimum width in unscaled editor pixels.
const MIN_WIDTH := 420.0

var _caption: Label = null
var _bar: ProgressBar = null
var _cancelled: bool = false


func _init() -> void:
	title = TITLE
	name = "TryllDownloadProgress"
	ok_button_text = CANCEL_TEXT
	dialog_hide_on_ok = false
	exclusive = false
	var box := VBoxContainer.new()
	box.name = "Body"
	_caption = Label.new()
	_caption.name = "Caption"
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_caption)
	_bar = ProgressBar.new()
	_bar.name = "Progress"
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.step = 0.001
	_bar.show_percentage = true
	box.add_child(_bar)
	add_child(box)
	confirmed.connect(_on_cancel)
	canceled.connect(_on_cancel)


## Shows [param text] and the fraction [param fraction] (0..1, clamped).
func set_progress(fraction: float, text: String) -> void:
	if _caption != null:
		_caption.text = text
	if _bar != null:
		_bar.value = clampf(fraction, 0.0, 1.0)


## Adds the dialog under [param parent] and shows it centred, [constant MIN_WIDTH] times [param scale] wide.
func open_under(parent: Node, scale: float = 1.0) -> void:
	if parent == null:
		return
	if get_parent() == null:
		parent.add_child(self)
	popup_centered(Vector2i(roundi(MIN_WIDTH * maxf(scale, 0.1)), 0))


## Hides and frees the dialog.
func close() -> void:
	if is_inside_tree():
		hide()
	queue_free()


## True once the user cancelled.
func is_cancelled() -> bool:
	return _cancelled


## The caption text (tests).
func debug_caption() -> String:
	return _caption.text if _caption != null else ""


## The progress fraction 0..1 (tests).
func debug_fraction() -> float:
	return float(_bar.value) if _bar != null else 0.0


## Presses [code]Cancel[/code] (tests).
func debug_press_cancel_for_tests() -> void:
	_on_cancel()


func _on_cancel() -> void:
	if _cancelled:
		return
	_cancelled = true
	cancel_requested.emit()
