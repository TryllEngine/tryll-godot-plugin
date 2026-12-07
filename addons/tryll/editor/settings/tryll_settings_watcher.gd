# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Gives every change of the Tryll project settings the validation and server restarts of the Unity page, wherever
## the change was made: the Tryll Settings window or Godot's own Project Settings dialog.
##
## Godot cannot host the Unity page inside Project Settings, so the plain values are also editable there (spec 05
## section 11, Godot note 2). The watcher listens to [signal ProjectSettings.settings_changed] (emitted at most once
## per frame), compares the keys below with the values it saw last, and acts on the difference:
## [br]- [code]tryll/storage/data_folder[/code]: a valid value is rewritten to its canonical project-relative form
## and the storage root gets its [code].gdignore[/code]; an invalid value is kept and logged with the check's
## message. A changed stored value restarts the editor's server ([code]"Storage data folder"[/code]), as Unity's
## page does for any change.
## [br]- [code]tryll/lingotion/enabled[/code]: turning it on or off restarts ([code]"Lingotion setting"[/code]).
## [br]- [code]tryll/lingotion/folder[/code] while Lingotion is on: a valid value is normalised and, when it names
## another folder, restarts ([code]"Lingotion folder"[/code]); an invalid value is logged and restarts nothing (the
## launch ignores it).
## [br]- [code]tryll/models/user_catalog_path[/code]: a valid value is rewritten to its project-relative form, an
## invalid one is logged. Like a typed value on Unity's page this restarts nothing; the next auto-launch loads it,
## and the Browse button goes through [method TryllSettings.try_set_user_models_catalog_path].
## [br][br]
## Restarts go to the editor service [code]server_restart[/code] ([code]restart(what)[/code], awaitable), one at a
## time in request order; a reason already waiting is not queued twice. The window writes through the feature, which
## calls [method process_now] at once, so a change made there is handled in the same frame.

const Logic := preload("res://addons/tryll/editor/settings/tryll_settings_logic.gd")
const Migration := preload("res://addons/tryll/editor/settings/tryll_storage_migration.gd")

## Emitted after a settings change was processed (the window refreshes on it).
signal processed

## Returns the [code]server_restart[/code] service object, or null (called for each restart).
var restart_provider: Callable = Callable()

var _snapshot: Dictionary = {}
var _queue: PackedStringArray = PackedStringArray()
var _draining: bool = false
var _started: bool = false
var _warned_storage: String = ""
var _warned_lingotion: String = ""


## [param provider] returns the [code]server_restart[/code] service (or null) when called with no arguments.
func _init(provider: Callable = Callable()) -> void:
	restart_provider = provider


## Takes the current values as the baseline and starts listening to [signal ProjectSettings.settings_changed].
func start() -> void:
	_snapshot = read_values()
	if not ProjectSettings.settings_changed.is_connected(_on_settings_changed):
		ProjectSettings.settings_changed.connect(_on_settings_changed)
	_started = true


## Stops listening and drops waiting restarts (a restart already running finishes).
func stop() -> void:
	if ProjectSettings.settings_changed.is_connected(_on_settings_changed):
		ProjectSettings.settings_changed.disconnect(_on_settings_changed)
	_queue.clear()
	_started = false


## True between [method start] and [method stop].
func is_started() -> bool:
	return _started


## The values the watcher compares: [code]{storage, lingotion_enabled, lingotion_folder, catalog}[/code], as stored.
static func read_values() -> Dictionary:
	return {
		"storage": TryllSettings.storage_data_folder(),
		"lingotion_enabled": TryllSettings.lingotion_enabled(),
		"lingotion_folder": TryllSettings.lingotion_folder(),
		"catalog": TryllSettings.user_models_catalog_path(),
	}


## Takes the current values as the baseline without acting on them.
func resync() -> void:
	_snapshot = read_values()


## Compares the settings with the baseline now and acts on every difference (see the class doc). Called on
## [signal ProjectSettings.settings_changed] and by the feature right after each write.
func process_now() -> void:
	var now := read_values()
	var before := _snapshot
	if before.is_empty():
		_snapshot = now
		return
	now["storage"] = _process_storage(str(before["storage"]), str(now["storage"]))
	now["catalog"] = _process_catalog(str(before["catalog"]), str(now["catalog"]))
	now["lingotion_folder"] = _process_lingotion(before, now)
	_snapshot = now
	processed.emit()


## Queues a restart of the editor's server with reason [param what] (see the class doc).
func request_restart(what: String) -> void:
	if _queue.has(what):
		return
	_queue.append(what)
	if not _draining:
		_drain()


## Restart reasons waiting to run (tests).
func pending_restarts() -> PackedStringArray:
	return _queue.duplicate()


## True while a restart is running.
func is_restarting() -> bool:
	return _draining


func _on_settings_changed() -> void:
	process_now()


func _process_storage(previous: String, current: String) -> String:
	if current == previous:
		return current
	var stored := current
	var check := Logic.check_storage_folder(TryllPathUtil.project_root(), current)
	if bool(check["ok"]):
		_warned_storage = ""
		var relative: String = check["relative"]
		if relative != current:
			Logic.write_setting(TryllSettings.KEY_STORAGE_DATA_FOLDER, relative)
			stored = relative
		var ignored := Migration.ensure_gdignore(TryllPathUtil.project_root().path_join(relative))
		if not ignored.is_empty():
			TryllLog.warning(ignored)
	elif current != _warned_storage:
		_warned_storage = current
		TryllLog.warning("%s %s" % [check["error"], Logic.STORAGE_INVALID_HINT])
	if stored != previous:
		request_restart(Logic.REASON_STORAGE)
	return stored


func _process_catalog(previous: String, current: String) -> String:
	if current == previous:
		return current
	var result := TryllPathUtil.normalize_user_models_catalog_path(TryllPathUtil.project_root(), current)
	if not bool(result["ok"]):
		TryllLog.warning(str(result["error"]))
		return current
	var relative := str(result["relative"])
	if relative != current:
		Logic.write_setting(TryllSettings.KEY_USER_CATALOG_PATH, relative)
	return relative


# Returns the folder the baseline keeps: the stored value when it is valid, else the previous baseline (the folder
# the running server was started with), so going back to it restarts nothing.
func _process_lingotion(before: Dictionary, now: Dictionary) -> String:
	var previous := str(before["lingotion_folder"])
	var folder := str(now["lingotion_folder"])
	var enabled := bool(now["lingotion_enabled"])
	var folder_changed := folder != previous
	var normalized := Logic.normalized_lingotion_folder(folder)
	if folder_changed and not normalized.is_empty() and normalized != folder:
		Logic.write_setting(TryllSettings.KEY_LINGOTION_FOLDER, normalized)
		folder = normalized
	if normalized.is_empty():
		if enabled and folder_changed and folder != _warned_lingotion:
			_warned_lingotion = folder
			TryllLog.warning(Logic.LINGOTION_FOLDER_ERROR)
		folder = previous
	else:
		_warned_lingotion = ""
	if enabled != bool(before["lingotion_enabled"]):
		request_restart(Logic.REASON_LINGOTION_SETTING)
		return folder
	if enabled and not normalized.is_empty() and normalized != Logic.normalized_lingotion_folder(previous):
		request_restart(Logic.REASON_LINGOTION_FOLDER)
	return folder


func _drain() -> void:
	_draining = true
	while not _queue.is_empty():
		var what := _queue[0]
		_queue.remove_at(0)
		var service: Object = restart_provider.call() if restart_provider.is_valid() else null
		if service != null and is_instance_valid(service) and service.has_method(&"restart"):
			await service.call(&"restart", what)
	_draining = false
