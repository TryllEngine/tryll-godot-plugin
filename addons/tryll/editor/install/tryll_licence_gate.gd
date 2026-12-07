# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Connects the licence to the server launch: the editor starts no Tryll server until the current licence is
## accepted.
##
## Port of Unity's [code]TryllLicenceGate[/code] (spec 04 24.4, spec 05 5.1). Runtime code cannot reference the
## editor, so [method install] sets the runtime hook [code]TryllServerLauncher.editor_launch_block_reason[/code] to
## [method block_reason] when the plugin loads; the install feature keeps this object alive while the plugin is
## enabled and calls [method uninstall] on teardown (the launcher then fails closed with its own message). The hook
## is a static variable, so a reload of the launcher script empties it; the install feature calls [method install]
## again when it finds the hook empty (as Unity's [code][InitializeOnLoad][/code] does after a domain reload).
## [br][br]
## [method block_reason] returns [code]null[/code] when the licence is accepted
## ([code]TryllLicenceState.is_accepted()[/code], the same check a game run from the editor uses). Otherwise it
## returns [code]Accept the Tryll Runtime Licence in the Tryll Welcome window first.[/code] and schedules opening
## the Welcome window once on the next frame: several windows that fail to start in one frame open it only once,
## and a headless editor never opens it. Headless runs, [code]tryll-dev[/code] mode and exported games are never
## gated (the launcher decides that before it asks). No editor classes.

const UiContract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## The message of a blocked start (editor UI contract [code]SERVER_NEEDS_LICENCE[/code]).
const BLOCK_MESSAGE := UiContract.SERVER_NEEDS_LICENCE

## Test seam: replaces opening the Welcome window after a blocked start ([code]func()[/code]); called at once,
## with no coalescing.
static var debug_open_welcome: Callable = Callable()

var _open_welcome: Callable = Callable()
var _headless: bool = false
var _open_pending: bool = false


## Sets the launcher hook to [method block_reason]. [param open_welcome] ([code]func()[/code]) opens the Welcome
## window; [param headless] true never opens it.
func install(open_welcome: Callable, headless: bool) -> void:
	_open_welcome = open_welcome
	_headless = headless
	TryllServerLauncher.editor_launch_block_reason = block_reason


## Clears the launcher hook when it is still this gate's (a later gate's hook is left alone).
func uninstall() -> void:
	if is_installed():
		TryllServerLauncher.editor_launch_block_reason = Callable()
	_open_welcome = Callable()
	_open_pending = false


## True while the launcher hook is this gate's [method block_reason].
func is_installed() -> bool:
	return TryllServerLauncher.editor_launch_block_reason == Callable(self, &"block_reason")


## [code]null[/code] when the licence is accepted. Otherwise [constant BLOCK_MESSAGE], and the Welcome window opens
## (or comes to the front) once, on the next frame.
func block_reason() -> Variant:
	if TryllLicenceState.is_accepted():
		return null
	_schedule_open_welcome()
	return BLOCK_MESSAGE


## True while an open of the Welcome window is scheduled for the next frame.
func is_open_pending() -> bool:
	return _open_pending


func _schedule_open_welcome() -> void:
	if debug_open_welcome.is_valid():
		debug_open_welcome.call()
		return
	if _open_pending or _headless or not _open_welcome.is_valid():
		return
	_open_pending = true
	_open_now.call_deferred()


func _open_now() -> void:
	if not _open_pending:
		return
	_open_pending = false
	if _open_welcome.is_valid():
		_open_welcome.call()
