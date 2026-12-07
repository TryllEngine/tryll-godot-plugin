# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Memory feature: the [code]Tryll Memory[/code] dock (design 7.3, spec 05 section 3).
##
## [method setup] registers the lazy dock [constant DOCK_ID] ([constant DOCK_TITLE], min 640 x 460) with the menu item
## [constant MENU_LABEL] (Unity [code]Window > Tryll > Memory[/code], here [code]Project > Tools > Tryll > Memory[/code]).
## The content ([code]tryll_memory_dock.gd[/code]) is built the first time the dock is shown; it starts its editor
## session in [code]on_dock_opened()[/code] and stops it in [code]on_dock_closed()[/code]. [method teardown] shuts the
## content down (the context removes the dock itself).

const Dock := preload("res://addons/tryll/editor/memory/tryll_memory_dock.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "memory"
## Dock title.
const DOCK_TITLE := "Tryll Memory"
## Menu label.
const MENU_LABEL := "Memory"
## Minimum dock size (unscaled pixels).
const MIN_SIZE := Vector2(640, 460)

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
