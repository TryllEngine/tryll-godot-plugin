# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Agent Log feature: the store, the [code]Tryll Agent Log[/code] dock and the debugger bridge (design 7.3, 7.9).
##
## [method setup] creates the editor session's one Agent Log store ([code]agent_log/core/agent_log_store.gd[/code],
## config read from the editor prefs) and publishes it as the service [code]agent_log_store[/code]; registers the
## [EditorDebuggerPlugin] [code]tryll_debugger_bridge.gd[/code] that routes running games' observations into it; and
## registers the lazy dock [constant DOCK_ID] ([constant DOCK_TITLE], min 720 x 420) with the menu item
## [constant MENU_LABEL]. Capture runs only while the dock is open (the dock attaches and detaches).
## [br][br]
## [method teardown] (plugin disable, script reload or editor exit) calls the store's
## [code]discard_for_reload()[/code]: the journal is lost, and the next store starts with the
## "History was discarded by an editor reload" banner, as Unity does after a domain reload.

const Store := preload("res://addons/tryll/editor/agent_log/core/agent_log_store.gd")
const Bridge := preload("res://addons/tryll/editor/agent_log/view/tryll_debugger_bridge.gd")
const Dock := preload("res://addons/tryll/editor/agent_log/view/agent_log_dock.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "agent_log"
## Dock title.
const DOCK_TITLE := "Tryll Agent Log"
## Menu label (Unity Window > Tryll > Agent Log).
const MENU_LABEL := "Agent Log"
## Minimum dock size (unscaled pixels).
const MIN_SIZE := Vector2(720, 420)
## Service name of the store.
const SERVICE := "agent_log_store"

var _ctx: RefCounted = null
var _store: Store = null
var _bridge: Bridge = null


## Creates the store and the debugger bridge, and registers the dock.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_store = Store.new()
	ctx.call(&"set_service", SERVICE, _store)
	_bridge = Bridge.new()
	_bridge.setup(_store)
	ctx.call(&"add_debugger_plugin", _bridge)
	ctx.call(&"register_dock", DOCK_ID, DOCK_TITLE, MIN_SIZE, _create_content, MENU_LABEL)


## Discards the journal for the reload, removes the service and forgets the bridge (the context removes the
## debugger plugin and the dock itself).
func teardown(ctx: RefCounted) -> void:
	var content: Object = ctx.call(&"get_content", DOCK_ID) if ctx != null else null
	if content != null and is_instance_valid(content) and content.has_method(&"shutdown"):
		content.call(&"shutdown")
	if _store != null:
		_store.discard_for_reload()
		if ctx != null and is_same(ctx.call(&"get_service", SERVICE), _store):
			ctx.call(&"set_service", SERVICE, null)
	if _bridge != null:
		_bridge.dispose()
	_bridge = null
	_store = null
	_ctx = null


## The store (tests).
func get_store() -> Store:
	return _store


## The debugger bridge (tests).
func get_bridge() -> Bridge:
	return _bridge


func _create_content() -> Control:
	var dock := Dock.new()
	dock.setup(_ctx, _store, _bridge)
	return dock
