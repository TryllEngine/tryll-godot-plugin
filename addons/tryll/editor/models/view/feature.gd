# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Model Manager feature: registers the [code]Tryll Models[/code] dock (design 7.3, spec 05 section 2).
##
## [method setup] registers the lazy dock [constant DOCK_ID] ([constant DOCK_TITLE], min 900 x 480) with the menu
## item [constant MENU_LABEL] (Unity Window > Tryll > Model Manager). The content is
## [code]tryll_model_manager_dock.gd[/code]; it starts its editor session (registered-model guard off) when the
## dock opens and stops it when the dock closes. [method teardown] (plugin disable, script reload or editor exit)
## calls the content's [code]shutdown()[/code], which stops the session; the context removes the dock itself.

const Dock := preload("res://addons/tryll/editor/models/view/tryll_model_manager_dock.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "models"
## Dock title (Unity window title).
const DOCK_TITLE := "Tryll Models"
## Menu label (Unity Window > Tryll > Model Manager).
const MENU_LABEL := "Model Manager"
## Minimum dock size (unscaled pixels).
const MIN_SIZE := Vector2(900, 480)

var _ctx: RefCounted = null


## Registers the dock and its menu item.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	ctx.call(&"register_dock", DOCK_ID, DOCK_TITLE, MIN_SIZE, _create_content, MENU_LABEL)


## Stops the dock's session (the context removes the dock and the menu item).
func teardown(ctx: RefCounted) -> void:
	var content: Object = ctx.call(&"get_content", DOCK_ID) if ctx != null else null
	if content != null and is_instance_valid(content) and content.has_method(&"shutdown"):
		content.call(&"shutdown")
	_ctx = null


func _create_content() -> Control:
	var dock := Dock.new()
	dock.setup(_ctx)
	return dock
