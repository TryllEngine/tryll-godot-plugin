# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]core[/code]: the shared services every other Tryll editor feature uses.
##
## Set up first by [code]plugin.gd[/code]. It publishes the [code]prompts[/code] service
## ([code]tryll_editor_prompts.gd[/code]) and keeps the theme roles of [code]editor/ui/tryll_theme.gd[/code]
## in step with the editor: it re-reads the host colours when the editor theme or the editor settings
## change, and the theme emits [code]host_colors_changed[/code] only when a colour really changed.

const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Service name of the prompts.
const PROMPTS_SERVICE := "prompts"

var _ctx: RefCounted = null
var _prompts: RefCounted = null
var _base_control: Control = null
var _editor_settings: Object = null


## Publishes the services and starts following theme changes.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	_prompts = Prompts.new()
	ctx.call(&"set_service", PROMPTS_SERVICE, _prompts)
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var editor_interface := Engine.get_singleton(&"EditorInterface")
		_base_control = editor_interface.call(&"get_base_control") as Control
		_editor_settings = editor_interface.call(&"get_editor_settings")
	if _base_control != null and not _base_control.theme_changed.is_connected(_on_theme_changed):
		_base_control.theme_changed.connect(_on_theme_changed)
	if _editor_settings != null and _editor_settings.has_signal(&"settings_changed"):
		var changed := Callable(self, &"_on_theme_changed")
		if not _editor_settings.is_connected(&"settings_changed", changed):
			_editor_settings.connect(&"settings_changed", changed)
	TryllTheme.refresh_host_colors()


## Stops following theme changes, closes open dialogs and removes the services.
func teardown(ctx: RefCounted) -> void:
	if _base_control != null and is_instance_valid(_base_control) and _base_control.theme_changed.is_connected(_on_theme_changed):
		_base_control.theme_changed.disconnect(_on_theme_changed)
	if _editor_settings != null and is_instance_valid(_editor_settings):
		var changed := Callable(self, &"_on_theme_changed")
		if _editor_settings.is_connected(&"settings_changed", changed):
			_editor_settings.disconnect(&"settings_changed", changed)
	_base_control = null
	_editor_settings = null
	if _prompts != null:
		_prompts.call(&"dispose")
		if is_same(ctx.call(&"get_service", PROMPTS_SERVICE), _prompts):
			ctx.call(&"set_service", PROMPTS_SERVICE, null)
	_prompts = null
	_ctx = null


func _on_theme_changed() -> void:
	TryllTheme.refresh_host_colors()
