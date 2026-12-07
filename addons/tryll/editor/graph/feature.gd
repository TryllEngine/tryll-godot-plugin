# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Workflow Graph feature: registers the [code]Tryll Workflow[/code] dock and opens [TryllWorkflow]
## assets in it (design 7.3, 7.5; spec 06 4.6).
##
## [method setup] registers the lazy dock [constant DOCK_ID] (min 700 x 480) with the menu item
## [constant MENU_LABEL] (Project > Tools > Tryll > Workflow Graph, the toolbar menu and the command
## palette). [method handles] is true for a [TryllWorkflow], so editing one (a double click in the
## FileSystem dock) calls [method edit], which opens the dock on that asset; the workflow
## inspector's [code]Open in Workflow Graph[/code] button does the same through
## [code]ctx.open("workflow", {"workflow": workflow})[/code] and the dock's
## [code]on_open_args[/code]. A workflow requested before the dock content exists is loaded when the
## content is built.

const Dock := preload("res://addons/tryll/editor/graph/tryll_workflow_graph_dock.gd")

## Tool id of the dock (also the menu id).
const DOCK_ID := "workflow"
## Dock title.
const DOCK_TITLE := "Tryll Workflow"
## Menu label (Unity Window > Tryll > Workflow Graph).
const MENU_LABEL := "Workflow Graph"
## Minimum dock size (unscaled pixels).
const MIN_SIZE := Vector2(700, 480)

var _ctx: RefCounted = null
var _pending: TryllWorkflow = null


## Registers the dock and its menu item.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	ctx.call(&"register_dock", DOCK_ID, DOCK_TITLE, MIN_SIZE, _create_content, MENU_LABEL)


## Forgets the context; the context removes the dock itself.
func teardown(_p_ctx: RefCounted) -> void:
	_ctx = null
	_pending = null


## True for a [TryllWorkflow]: the editor then routes [method edit] here.
func handles(object: Object) -> bool:
	return object is TryllWorkflow


## Opens the dock on [param object] when it is a [TryllWorkflow].
func edit(object: Object) -> void:
	var workflow := object as TryllWorkflow
	if workflow != null:
		open_workflow(workflow)


## Shows the dock when the editor makes this feature's editor visible. Hiding leaves the dock as
## the user arranged it.
func make_visible(visible: bool) -> void:
	if visible and _ctx != null:
		_ctx.call(&"open", DOCK_ID)


## Opens the dock and loads [param workflow] into it.
func open_workflow(workflow: TryllWorkflow) -> void:
	if _ctx == null or workflow == null:
		return
	_pending = workflow
	_ctx.call(&"open", DOCK_ID, {"workflow": workflow})
	var content: Object = _ctx.call(&"get_content", DOCK_ID)
	if content != null and content.has_method(&"get_workflow") and content.call(&"get_workflow") == workflow:
		_pending = null


func _create_content() -> Control:
	var dock := Dock.new()
	dock.setup(_ctx)
	if _pending != null:
		dock.load_workflow(_pending)
		_pending = null
	return dock
