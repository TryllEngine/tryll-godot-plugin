# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Inspector feature: registers the single Tryll [EditorInspectorPlugin] (design 7.4).
##
## [method setup] creates [code]tryll_inspector_plugin.gd[/code], gives it the editor context and adds
## it through [code]ctx.add_inspector_plugin[/code] (removed again by [code]ctx.dispose()[/code]). When
## [constant VALIDATE_MENU_SCRIPT] (package E-inspector-assets) exists it is loaded too: an instance
## with [code]setup(ctx)[/code] registers itself (and gets [code]teardown(ctx)[/code]); otherwise an
## [EditorContextMenuPlugin] instance is added to the FileSystem dock's context menu.
## [method teardown] forgets the inspector context (graphs remembered for owner lookups).

const InspectorPlugin := preload("res://addons/tryll/editor/inspector/tryll_inspector_plugin.gd")
const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")

## The FileSystem "Tryll > Validate Workflow" entry (package E-inspector-assets).
const VALIDATE_MENU_SCRIPT := "res://addons/tryll/editor/inspector_assets/validate_context_menu.gd"

var _plugin: EditorInspectorPlugin = null
var _validate_menu: Object = null


## Registers the inspector plugin and, when installed, the Validate context menu.
func setup(ctx: RefCounted) -> void:
	_plugin = InspectorPlugin.new()
	_plugin.call(&"setup", ctx)
	ctx.call(&"add_inspector_plugin", _plugin)
	_load_validate_menu(ctx)


## Releases the plugin's state; the context removes the plugin itself.
func teardown(ctx: RefCounted) -> void:
	if _validate_menu != null and is_instance_valid(_validate_menu) and _validate_menu.has_method(&"teardown"):
		_validate_menu.call(&"teardown", ctx)
	_validate_menu = null
	if _plugin != null:
		_plugin.call(&"dispose")
	_plugin = null
	Context.reset()


## The registered inspector plugin (tests).
func get_plugin() -> EditorInspectorPlugin:
	return _plugin


func _load_validate_menu(ctx: RefCounted) -> void:
	if not ResourceLoader.exists(VALIDATE_MENU_SCRIPT):
		return
	var script := load(VALIDATE_MENU_SCRIPT) as Script
	if script == null or not script.can_instantiate():
		push_error("Tryll: could not load %s." % VALIDATE_MENU_SCRIPT)
		return
	var menu: Object = script.new()
	if menu == null:
		return
	_validate_menu = menu
	if menu.has_method(&"setup"):
		menu.call(&"setup", ctx)
	elif menu is EditorContextMenuPlugin:
		ctx.call(&"add_context_menu_plugin", EditorContextMenuPlugin.CONTEXT_SLOT_FILESYSTEM, menu)
