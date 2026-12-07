# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllUserStore
extends RefCounted
## Per-user values shared by every Tryll project on this machine and by the editor and game processes.
##
## A [ConfigFile] at [code]<user dir>/user.cfg[/code], where the user dir is [code]%LOCALAPPDATA%/Tryll/godot[/code],
## or env [code]TRYLL_GODOT_USER_DIR[/code] when it is set (tests and tools; never written by Tryll).
## The file is read on every call, so a value written by the editor is seen by a game it starts and the
## other way round. The same folder holds [code]launch-inputs.json[/code] ([method file_path]).
## [br][br]
## The accessors are [method get_value], [method set_value], [method erase_value] and [method has_value]
## ([code]get[/code] / [code]set[/code] are [Object] methods in Godot).

## Name of the config file inside [method user_dir].
const FILE_NAME := "user.cfg"
## Environment variable that replaces the default user dir.
const ENV_USER_DIR := "TRYLL_GODOT_USER_DIR"
## Folder under [code]%LOCALAPPDATA%[/code] used when [constant ENV_USER_DIR] is not set.
const DEFAULT_SUBFOLDER := "Tryll/godot"


## The per-user Tryll folder (forward slashes, no trailing slash): env [code]TRYLL_GODOT_USER_DIR[/code] when it is
## set, else [code]%LOCALAPPDATA%/Tryll/godot[/code] (falls back to [method OS.get_data_dir] when
## [code]LOCALAPPDATA[/code] is not set).
static func user_dir() -> String:
	var overridden := OS.get_environment(ENV_USER_DIR).strip_edges()
	if not overridden.is_empty():
		return TryllPathUtil.clean(overridden)
	var local := OS.get_environment("LOCALAPPDATA").strip_edges()
	if local.is_empty():
		local = OS.get_data_dir()
	return TryllPathUtil.clean(local).path_join(DEFAULT_SUBFOLDER)


## True when env [code]TRYLL_GODOT_USER_DIR[/code] replaces the default folder.
static func is_user_dir_overridden() -> bool:
	return not OS.get_environment(ENV_USER_DIR).strip_edges().is_empty()


## Absolute path of [param file_name] inside [method user_dir].
static func file_path(file_name: String = FILE_NAME) -> String:
	return user_dir().path_join(file_name)


## The value stored under [param section] / [param key], or [param default_value] when there is none.
static func get_value(section: String, key: String, default_value: Variant = null) -> Variant:
	var config := ConfigFile.new()
	if config.load(file_path()) != OK:
		return default_value
	return config.get_value(section, key, default_value)


## True when a value is stored under [param section] / [param key].
static func has_value(section: String, key: String) -> bool:
	var config := ConfigFile.new()
	if config.load(file_path()) != OK:
		return false
	return config.has_section_key(section, key)


## Stores [param value] under [param section] / [param key] and saves the file (creating the folder). A
## [code]null[/code] value erases the key. A file whose content cannot be parsed is kept as
## [code]user.cfg.bak[/code] (or [code]user.cfg.bak.<unix time>[/code] when that backup already exists) and
## replaced. Any other read failure (the file is locked, cannot be opened, ...) returns that error and leaves the
## file untouched. Returns the save result.
static func set_value(section: String, key: String, value: Variant) -> Error:
	var loaded := _load_for_write()
	if loaded["error"] != OK:
		return loaded["error"]
	var config: ConfigFile = loaded["config"]
	if value == null:
		if config.has_section_key(section, key):
			config.erase_section_key(section, key)
	else:
		config.set_value(section, key, value)
	return _save(config)


## Removes [param section] / [param key] and saves the file. Returns OK when the key did not exist. Reading
## follows [method set_value]: a read failure other than a parse error returns that error and saves nothing.
static func erase_value(section: String, key: String) -> Error:
	if not FileAccess.file_exists(file_path()):
		return OK
	var loaded := _load_for_write()
	if loaded["error"] != OK:
		return loaded["error"]
	var config: ConfigFile = loaded["config"]
	if not config.has_section_key(section, key):
		return OK
	config.erase_section_key(section, key)
	return _save(config)


# Returns {config: ConfigFile, error: Error}. A missing file gives an empty config. A parse error keeps the file
# as a backup and gives an empty config (error OK), so the write replaces it. Any other load error is returned
# with a null config: the file may be locked or briefly unreadable, and replacing it would lose every other key.
static func _load_for_write() -> Dictionary:
	var config := ConfigFile.new()
	var path := file_path()
	if not FileAccess.file_exists(path):
		return {"config": config, "error": OK}
	var err := config.load(path)
	if err == OK:
		return {"config": config, "error": OK}
	if err != ERR_PARSE_ERROR:
		TryllLog.warning("The Tryll user file '%s' could not be read (%s); nothing was written." % [path, error_string(err)])
		return {"config": null, "error": err}
	var backup := _backup_path(path)
	TryllLog.warning("The Tryll user file '%s' could not be parsed (%s); it is kept as '%s' and replaced." % [path, error_string(err), backup])
	var copied := DirAccess.copy_absolute(path, backup)
	if copied != OK:
		TryllLog.warning("Cannot back up the Tryll user file to '%s' (%s); nothing was written." % [backup, error_string(copied)])
		return {"config": null, "error": copied}
	return {"config": ConfigFile.new(), "error": OK}


# user.cfg.bak, or user.cfg.bak.<unix time> (with a counter if needed) when an older backup exists, so a second
# unreadable file never overwrites the first backup.
static func _backup_path(path: String) -> String:
	var backup := path + ".bak"
	if not FileAccess.file_exists(backup):
		return backup
	var stamped := "%s.%d" % [backup, int(Time.get_unix_time_from_system())]
	var candidate := stamped
	var n := 1
	while FileAccess.file_exists(candidate):
		candidate = "%s.%d" % [stamped, n]
		n += 1
	return candidate


static func _save(config: ConfigFile) -> Error:
	var dir := user_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var made := DirAccess.make_dir_recursive_absolute(dir)
		if made != OK:
			TryllLog.warning("Cannot create the Tryll user folder '%s' (%s)." % [dir, error_string(made)])
			return made
	var err := config.save(file_path())
	if err != OK:
		TryllLog.warning("Cannot save the Tryll user file '%s' (%s)." % [file_path(), error_string(err)])
	return err
