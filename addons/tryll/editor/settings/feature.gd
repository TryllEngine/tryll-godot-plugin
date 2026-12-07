# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]settings[/code]: the Tryll Settings window, the settings watcher and the storage migration.
##
## Set up by [code]plugin.gd[/code] after [code]core[/code], [code]install[/code], [code]session[/code] and
## [code]welcome[/code] (design 7.1, 7.3). [method setup]:
## [br]- registers the window [code]settings[/code] ([code]Tryll Settings[/code], min 520x480, first open 680x820)
## with the menu item "Settings" (Project > Tools > Tryll, the toolbar menu and the command palette). It is the
## Godot form of Unity's [code]Project Settings > Tryll Client[/code] page;
## [br]- starts the settings watcher ([code]tryll_settings_watcher.gd[/code]), so changes made in Godot's own Project
## Settings dialog get the same validation and server restarts as changes made in the window;
## [br]- makes sure the storage root has its [code].gdignore[/code] (design 6.3) when the storage setting is valid;
## [br]- publishes itself as the service [code]settings[/code] (additive): [method write_setting],
## [method request_restart], [method move_to_tryll_storage], [method get_watcher] and [method open_settings].
## [br][br]
## Server restarts go to the service [code]server_restart[/code] of the session feature, looked up for each restart;
## without it nothing restarts.

const Dialog := preload("res://addons/tryll/editor/settings/tryll_settings_dialog.gd")
const Watcher := preload("res://addons/tryll/editor/settings/tryll_settings_watcher.gd")
const Migration := preload("res://addons/tryll/editor/settings/tryll_storage_migration.gd")
const Logic := preload("res://addons/tryll/editor/settings/tryll_settings_logic.gd")

## Service name of this feature.
const SERVICE := "settings"
## Service that restarts the editor's server.
const RESTART_SERVICE := "server_restart"

var _ctx: RefCounted = null
var _watcher: Watcher = null


## Registers the window and the service, starts the watcher and checks the storage root's [code].gdignore[/code].
func setup(ctx: RefCounted) -> void:
	_ctx = ctx
	ctx.call(&"register_window", Dialog.WINDOW_ID, Dialog.TITLE, Dialog.MIN_SIZE, Dialog.INITIAL_SIZE, Callable(self, &"_make_dialog"), Dialog.MENU_LABEL)
	_watcher = Watcher.new(Callable(self, &"_restart_service"))
	_watcher.start()
	ensure_storage_gdignore()
	ctx.call(&"set_service", SERVICE, self)


## Stops the watcher and removes the service. The window is removed by the context's [code]dispose()[/code].
func teardown(ctx: RefCounted) -> void:
	if _watcher != null:
		_watcher.stop()
	if is_same(ctx.call(&"get_service", SERVICE), self):
		ctx.call(&"set_service", SERVICE, null)
	_ctx = null


## Opens the Tryll Settings window.
func open_settings() -> void:
	if _ctx != null:
		_ctx.call(&"open", Dialog.WINDOW_ID)


## The settings watcher (null before [method setup]).
func get_watcher() -> Watcher:
	return _watcher


## Stores [param value] under [param key], saves [code]project.godot[/code] and lets the watcher act on the change
## at once (validation, canonical form, restarts). Returns the save result.
func write_setting(key: String, value: Variant) -> Error:
	var saved := Logic.write_setting(key, value)
	if _watcher != null:
		_watcher.process_now()
	return saved


## Queues a restart of the editor's server with reason [param what] (for a change that is not a project setting,
## such as the Lingotion licence key).
func request_restart(what: String) -> void:
	if _watcher != null:
		_watcher.request_restart(what)


## Runs "Move to TryllStorage" on the configured storage folder ([code]tryll_storage_migration.gd[/code]). On success
## the setting becomes [code]TryllStorage[/code] (the watcher then restarts the server when the value changed) and,
## after a real move, the editor rescans its file system. Returns [code]{ok, error, action}[/code].
func move_to_tryll_storage() -> Dictionary:
	var result := Migration.try_move_to_tryll_storage(TryllPathUtil.project_root(), TryllSettings.storage_data_folder())
	if not bool(result["ok"]):
		return result
	write_setting(TryllSettings.KEY_STORAGE_DATA_FOLDER, TryllSettings.DEFAULT_STORAGE_DATA_FOLDER)
	ensure_storage_gdignore()
	if str(result["action"]) == Migration.ACTION_MOVED:
		_rescan()
	return result


## Creates the storage root and its [code].gdignore[/code] when the storage setting is valid and they are missing.
## Returns an error text, or [code]""[/code] (also when the setting is invalid: nothing is created then).
func ensure_storage_gdignore() -> String:
	var check := Logic.check_storage_folder(TryllPathUtil.project_root(), TryllSettings.storage_data_folder())
	if not bool(check["ok"]):
		return ""
	var error := Migration.ensure_gdignore(TryllPathUtil.project_root().path_join(str(check["relative"])))
	if not error.is_empty():
		TryllLog.warning(error)
	return error


func _restart_service() -> Object:
	return _ctx.call(&"get_service", RESTART_SERVICE) if _ctx != null else null


func _rescan() -> void:
	if not Engine.has_singleton(&"EditorInterface"):
		return
	var editor_interface := Engine.get_singleton(&"EditorInterface")
	var file_system: Object = editor_interface.call(&"get_resource_filesystem") if editor_interface != null else null
	if file_system != null and not bool(file_system.call(&"is_scanning")):
		file_system.call(&"scan")


func _make_dialog() -> Control:
	return Dialog.new().setup(_ctx, self)
