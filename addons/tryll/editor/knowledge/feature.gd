# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Knowledge feature: the [code]Tryll Knowledge[/code] dock (design 7.3, spec 05 section 4).
##
## [method setup] registers the lazy dock [constant DOCK_ID] ([constant DOCK_TITLE], min 760 x 520) with the menu item
## [constant MENU_LABEL] (Unity [code]Window > Tryll > Knowledge[/code], here
## [code]Project > Tools > Tryll > Knowledge[/code]). The content ([code]tryll_knowledge_dock.gd[/code]) is built the
## first time the dock is shown; it starts its editor session in [code]on_dock_opened()[/code] and stops it in
## [code]on_dock_closed()[/code]. [method teardown] shuts the content down (the context removes the dock itself).

const Dock := preload("res://addons/tryll/editor/knowledge/tryll_knowledge_dock.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "knowledge"
## Dock title.
const DOCK_TITLE := "Tryll Knowledge"
## Menu label.
const MENU_LABEL := "Knowledge"
## Minimum dock size (unscaled pixels): the contract's panel minimum.
const MIN_SIZE := Vector2(Contract.PANEL_MIN_WIDTH, Contract.PANEL_MIN_HEIGHT)

var _ctx: RefCounted = null


## Registers the dock.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	ctx.call(&"register_dock", DOCK_ID, DOCK_TITLE, MIN_SIZE, _create_content, MENU_LABEL)


## Stops the dock's session and forgets the context.
func teardown(ctx: RefCounted) -> void:
	var content: Object = ctx.call(&"get_content", DOCK_ID) if ctx != null else null
	if content != null and is_instance_valid(content) and content.has_method(&"shutdown"):
		content.call(&"shutdown")
	_ctx = null


func _create_content() -> Control:
	var dock := Dock.new()
	dock.setup(_ctx)
	return dock
