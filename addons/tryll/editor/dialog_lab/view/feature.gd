# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Dialog Lab feature: the [code]Tryll Dialog Lab[/code] dock and the [code]dialog_lab[/code] service (design 7.3 and
## 7.10, spec 06 3.9).
##
## [method setup] registers the lazy dock [constant DOCK_ID] ([constant DOCK_TITLE], min 760 x 520) with the menu item
## [constant MENU_LABEL] (Unity [code]Window > Tryll > Dialog Lab[/code], here [code]Project > Tools > Tryll > Dialog
## Lab[/code]) and publishes this object as the service [code]dialog_lab[/code]. The content
## ([code]dialog_lab_dock.gd[/code]) is built the first time the dock is shown. Hiding the dock behind another tab
## keeps a run going; closing it ([signal EditorDock.closed]) saves the config and stops the run and its session, as
## closing the Unity window does. [method teardown] shuts the content down and withdraws the service.
## [br][br]
## [b]Compare in Lab[/b] (Tryll Chat): [method open_from_chat] opens the dock with the picked agent node as the
## default agent and the chat history as a transient [code]Captured from Chat[/code] script. When the editor has not
## built the content yet (a headless editor may keep the dock hidden), the request is kept and applied as soon as
## the content exists.

const Dock := preload("res://addons/tryll/editor/dialog_lab/view/dialog_lab_dock.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "dialog_lab"
## Dock title.
const DOCK_TITLE := "Tryll Dialog Lab"
## Menu label.
const MENU_LABEL := "Dialog Lab"
## Name of the service this feature publishes.
const SERVICE_NAME := "dialog_lab"
## Minimum dock size (unscaled pixels; the contract's panel minimum).
const MIN_SIZE := Vector2(760, 520)

var _ctx: RefCounted = null
var _dock: EditorDock = null
var _pending_chat: Array = []


## Registers the dock, listens to its close button and publishes the [code]dialog_lab[/code] service.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_dock = ctx.call(&"register_dock", DOCK_ID, DOCK_TITLE, MIN_SIZE, _create_content, MENU_LABEL) as EditorDock
	if _dock != null and not _dock.closed.is_connected(_on_dock_closed):
		_dock.closed.connect(_on_dock_closed)
	ctx.call(&"set_service", SERVICE_NAME, self)


## Withdraws the service, stops a run for good and forgets the context (the context removes the dock itself).
func teardown(ctx: RefCounted) -> void:
	if ctx != null and ctx.call(&"get_service", SERVICE_NAME) == self:
		ctx.call(&"set_service", SERVICE_NAME, null)
	if _dock != null and is_instance_valid(_dock) and _dock.closed.is_connected(_on_dock_closed):
		_dock.closed.disconnect(_on_dock_closed)
	_dock = null
	var content := _content(ctx)
	if content != null and content.has_method(&"shutdown"):
		content.call(&"shutdown")
	_pending_chat = []
	_ctx = null


## Compare in Lab: opens the dock and seeds it from Tryll Chat. [param agent_node] is the picked [code]TryllAgent[/code]
## scene node (only its exported configuration is read); [param history] holds [code]{is_user: bool, text: String}[/code]
## items in conversation order.
func open_from_chat(agent_node: Node, history: Array) -> void:
	if _ctx == null:
		return
	_ctx.call(&"open", DOCK_ID)
	var content := _content(_ctx)
	if content != null and content.has_method(&"open_from_chat"):
		_pending_chat = []
		content.call(&"open_from_chat", agent_node, history)
	else:
		_pending_chat = [agent_node, history.duplicate()]


## True while a Compare-in-Lab request waits for the dock content to be built.
func has_pending_chat_request() -> bool:
	return not _pending_chat.is_empty()


## The dock content, or null until it was first shown.
func get_dock_content() -> Control:
	return _content(_ctx) as Control


func _create_content() -> Control:
	var dock := Dock.new()
	dock.setup(_ctx)
	if not _pending_chat.is_empty():
		var agent: Variant = _pending_chat[0]
		var history: Array = _pending_chat[1]
		_pending_chat = []
		dock.open_from_chat(agent as Node if is_instance_valid(agent) else null, history)
	return dock


func _on_dock_closed() -> void:
	var content := _content(_ctx)
	if content != null and content.has_method(&"on_dock_closed_for_good"):
		content.call(&"on_dock_closed_for_good")


static func _content(ctx: RefCounted) -> Object:
	if ctx == null:
		return null
	var content: Object = ctx.call(&"get_content", DOCK_ID)
	return content if content != null and is_instance_valid(content) else null
