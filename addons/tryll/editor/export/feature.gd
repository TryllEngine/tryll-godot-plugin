# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]export[/code]: registers the "Tryll" export plugin ([code]tryll_export_plugin.gd[/code]).
##
## The plugin stages the Tryll server and the storage root next to every Windows export. The editor context
## tracks it, so [code]dispose()[/code] removes it again when the addon unloads.

const ExportPlugin := preload("res://addons/tryll/editor/export/tryll_export_plugin.gd")

var _plugin: EditorExportPlugin = null


## Creates the export plugin and adds it through the context.
func setup(ctx: RefCounted) -> void:
	var plugin := ExportPlugin.new()
	plugin.context = ctx
	_plugin = plugin
	ctx.call(&"add_export_plugin", plugin)


## Drops the plugin's reference to the context; the context removes the plugin itself.
func teardown(_ctx: RefCounted) -> void:
	if _plugin != null:
		_plugin.set(&"context", null)
	_plugin = null
