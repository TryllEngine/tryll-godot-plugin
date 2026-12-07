# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Control
## Hidden poller that keeps a Tryll asset inspector in step with its object.
##
## Godot inspectors refresh only when told to (Unity's IMGUI redraws every frame), so an asset handler
## adds one of these as a custom control. Every [member interval] seconds, while its inspector is
## visible, it calls [member on_tick] (in-place refreshes such as validation boxes) and compares
## [member signature] with the value it saw last: when it differs, [member on_changed] runs once
## (typically [method Object.notify_property_list_changed], which rebuilds the inspector and with it
## this watcher). The signature must leave out values the user types, so a rebuild never steals the
## focus of a field being edited.

## Seconds between two polls.
const DEFAULT_INTERVAL := 0.25

## Returns the current signature (any Variant compared with [code]==[/code]).
var signature: Callable = Callable()
## Runs once each time the signature changes.
var on_changed: Callable = Callable()
## Runs on every poll, before the signature check.
var on_tick: Callable = Callable()
## Seconds between two polls.
var interval: float = DEFAULT_INTERVAL

var _last: Variant = null
var _elapsed: float = 0.0
var _primed: bool = false


func _init() -> void:
	name = "TryllAssetWatch"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	prime()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < interval:
		return
	_elapsed = 0.0
	var parent := get_parent() as CanvasItem
	if parent != null and not parent.is_visible_in_tree():
		return
	poll()


## Records the current signature as seen, without running [member on_changed].
func prime() -> void:
	_last = signature.call() if signature.is_valid() else null
	_primed = true


## Runs one poll now: [member on_tick], then [member on_changed] when the signature changed. Returns
## true when it changed.
func poll() -> bool:
	if not _primed:
		prime()
	if on_tick.is_valid():
		on_tick.call()
	if not signature.is_valid():
		return false
	var now: Variant = signature.call()
	if now == _last:
		return false
	_last = now
	if on_changed.is_valid():
		on_changed.call()
	return true
