# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Follow-tail adapter of a streaming list (Chat, Agent Log), spec 05 section 0.6.
##
## Port of Unity's [code]TryllTailFollow.cs[/code] over [code]editor/core/tryll_tail_follow_controller.gd[/code]
## with the contract threshold ([code]FOLLOW_TAIL_THRESHOLD[/code], 24 px). Build it for a [ScrollContainer]
## with [method for_scroll], or with your own measure and scroll functions:
## [codeblock]
## var tail = TryllTailFollow.for_scroll($Scroll)
## # after adding a row:
## tail.notify_append()
## # when the user sends:
## tail.reset_following()
## [/codeblock]
## [method for_scroll] listens to the vertical scroll bar itself; a programmatic scroll (its own scroll to the
## end, or one wrapped in [method begin_programmatic_scroll] / [method end_programmatic_scroll]) is not taken
## as a user scroll.

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Controller := preload("res://addons/tryll/editor/core/tryll_tail_follow_controller.gd")

var _controller := Controller.new()
var _distance_from_bottom: Callable
var _scroll_to_end: Callable
var _suppress_user_scroll: bool = false
var _scroll: ScrollContainer = null


## [param distance_from_bottom] returns the remaining scroll distance in unscaled pixels;
## [param scroll_to_end] scrolls the list to its end.
func _init(distance_from_bottom: Callable = Callable(), scroll_to_end: Callable = Callable()) -> void:
	_distance_from_bottom = distance_from_bottom
	_scroll_to_end = scroll_to_end


## An adapter bound to [param scroll]: measures its vertical bar, scrolls it to the end one frame after an
## append (so the new row is laid out), and treats bar changes it did not cause as user scrolls.
static func for_scroll(scroll: ScrollContainer) -> RefCounted:
	var script := load("res://addons/tryll/editor/ui/tryll_tail_follow.gd") as Script
	var tail: RefCounted = script.new()
	tail.call(&"_bind_scroll", scroll)
	return tail


## Remaining distance to the bottom; content shorter than the viewport counts as at the tail (0).
static func distance_from_bottom(content_height: float, viewport_height: float, offset: float) -> float:
	if content_height <= viewport_height:
		return 0.0
	return maxf(0.0, content_height - viewport_height - offset)


## [method distance_from_bottom] of [param scroll]'s vertical bar, in unscaled pixels.
static func scroll_distance_from_bottom(scroll: ScrollContainer) -> float:
	if scroll == null or not is_instance_valid(scroll):
		return 0.0
	var bar := scroll.get_v_scroll_bar()
	return distance_from_bottom(bar.max_value, bar.page, bar.value) / _scale()


## The follow state ([code]Controller.FollowState[/code]).
func get_state() -> int:
	return _controller.state


## True while following.
func is_following() -> bool:
	return _controller.is_following()


## The user scrolled: follow when within the threshold of the bottom, else suspend. Ignored during a
## programmatic scroll.
func notify_user_scroll() -> void:
	if _suppress_user_scroll:
		return
	var distance := float(_distance_from_bottom.call()) if _distance_from_bottom.is_valid() else 0.0
	_controller.on_user_scroll(distance, Contract.FOLLOW_TAIL_THRESHOLD)


## Content was appended: scroll to the end only while following.
func notify_append() -> void:
	if _controller.on_append():
		_do_scroll_to_end()


## A new stream started (send, agent switch): follow again and scroll to the end.
func reset_following() -> void:
	_controller.reset_following()
	_do_scroll_to_end()


## Marks the start of a scroll made by code, so bar changes are not taken as user scrolls.
func begin_programmatic_scroll() -> void:
	_suppress_user_scroll = true


## Marks the end of a scroll made by code.
func end_programmatic_scroll() -> void:
	_suppress_user_scroll = false


func _do_scroll_to_end() -> void:
	if _scroll_to_end.is_valid():
		_scroll_to_end.call()


func _bind_scroll(scroll: ScrollContainer) -> void:
	_scroll = scroll
	# Method callables, not lambdas: a lambda capturing self would make a reference cycle.
	_distance_from_bottom = _scroll_bound_distance
	_scroll_to_end = _scroll_bound_to_end
	scroll.get_v_scroll_bar().value_changed.connect(_on_bar_value_changed)


func _scroll_bound_distance() -> float:
	return scroll_distance_from_bottom(_scroll)


func _on_bar_value_changed(_value: float) -> void:
	notify_user_scroll()


## Scrolls the bound container to its end after the next frame (the appended row needs a layout pass).
func _scroll_bound_to_end() -> void:
	if _scroll == null or not is_instance_valid(_scroll) or not _scroll.is_inside_tree():
		return
	await _scroll.get_tree().process_frame
	if _scroll == null or not is_instance_valid(_scroll):
		return
	var bar := _scroll.get_v_scroll_bar()
	begin_programmatic_scroll()
	_scroll.scroll_vertical = int(bar.max_value)
	end_programmatic_scroll()


static func _scale() -> float:
	# EditorInterface exists only in the editor process (not in --script runs or games).
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return 1.0
	return maxf(0.01, float(Engine.get_singleton(&"EditorInterface").call(&"get_editor_scale")))
