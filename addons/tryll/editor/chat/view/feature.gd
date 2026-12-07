# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Chat feature: the [code]Tryll Chat[/code] dock (design 7.3 and 7.8, spec 05 section 1).
##
## [method setup] registers the lazy dock [constant DOCK_ID] ([constant DOCK_TITLE], min 720 x 480) with the menu item
## [constant MENU_LABEL] (Unity [code]Window > Tryll > Chat[/code], here [code]Project > Tools > Tryll > Chat[/code]).
## The content ([code]tryll_chat_dock.gd[/code]) is built the first time the dock is shown. Unlike the attach-style
## docks, Chat starts its editor session only when the user presses Start. Hiding the dock behind another tab keeps a
## running chat alive; closing the dock ([signal EditorDock.closed]) stops it, as closing the Unity window does.
## [method teardown] shuts the content down (the context removes the dock itself).
## [br][br]
## The feature publishes itself as the service [constant SERVICE]: [method live_agent_for_node] gives the agent
## inspector Chat's live agent for a TryllAgent node (its live variables section, Flush Now, live override staging and
## the live Voice Delivery apply).

const Dock := preload("res://addons/tryll/editor/chat/view/tryll_chat_dock.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "chat"
## Dock title.
const DOCK_TITLE := "Tryll Chat"
## Menu label.
const MENU_LABEL := "Chat"
## Minimum dock size (unscaled pixels).
const MIN_SIZE := Vector2(720, 480)
## Name of the published service: [code]live_agent_for_node(node: Node) -> TryllAgentHandle[/code].
const SERVICE := "chat"

var _ctx: RefCounted = null
var _dock: EditorDock = null


## Registers the dock, listens to its close button and publishes the [constant SERVICE] service.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_dock = ctx.call(&"register_dock", DOCK_ID, DOCK_TITLE, MIN_SIZE, _create_content, MENU_LABEL) as EditorDock
	if _dock != null and not _dock.closed.is_connected(_on_dock_closed):
		_dock.closed.connect(_on_dock_closed)
	ctx.call(&"set_service", SERVICE, self)


## Stops the chat for good, withdraws the service and forgets the context.
func teardown(ctx: RefCounted) -> void:
	if _dock != null and is_instance_valid(_dock) and _dock.closed.is_connected(_on_dock_closed):
		_dock.closed.disconnect(_on_dock_closed)
	_dock = null
	var content := _content(ctx)
	if content != null and content.has_method(&"shutdown"):
		content.call(&"shutdown")
	if ctx != null and is_same(ctx.call(&"get_service", SERVICE), self):
		ctx.call(&"set_service", SERVICE, null)
	_ctx = null


## Chat's live agent handle when the Chat dock hosts an agent built from [param node], else null (also while the dock
## has no content yet, or after [method teardown]).
func live_agent_for_node(node: Node) -> TryllAgentHandle:
	var content := _content(_ctx)
	if content == null or not content.has_method(&"live_agent_for_node"):
		return null
	return content.call(&"live_agent_for_node", node) as TryllAgentHandle


func _create_content() -> Control:
	var dock := Dock.new()
	dock.setup(_ctx)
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
