# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Project > Tools > Tryll > Open Logs Folder: opens the folder where the editor's server writes its logs and
## crash dumps, [code]%LOCALAPPDATA%/Tryll/projects/<key>/logs[/code].
##
## Port of Unity's [code]TryllLogsFolder[/code] (spec 04 section 21, spec 05 5.4). The key is computed here
## rather than asked of the server, because the server is usually gone when someone needs its crash dump. It is
## the server's [code]ProjectKey.cpp[/code] rule, [code]<slug>-<first 16 hex of SHA-256(canonical dir)>[/code],
## from the one shared implementation [code]TryllProjectKey[/code] (native, tested against
## [code]tryll/schema/project-key-vectors.json[/code]). The project name is
## [code]TryllSettings.resolve_project_name()[/code] and the project dir [code]TryllPathUtil.project_root()[/code].
## [br][br]
## When the folder does not exist (no server run yet, or a path the server canonicalised differently), the
## parent [code]projects[/code] folder is created and opened instead, and the info line
## [code]This project has no Tryll logs yet. Opened <folder> instead.[/code] is logged. No editor classes.

const UiContract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## Menu id of the action (design 7.1 MENU_ORDER).
const MENU_ID := "logs"
## Menu label (Unity [code]Window/Tryll/Open Logs Folder[/code]).
const MENU_LABEL := "Open Logs Folder"
## Folder under the per-user Tryll root that holds one folder per project key.
const PROJECTS_FOLDER := "projects"
## Folder under a project key's folder that holds the server logs.
const LOGS_FOLDER := "logs"
## Per-user Tryll folder name under [code]%LOCALAPPDATA%[/code] (macOS: [code]~/Library/Application Support[/code]).
const APP_DATA_FOLDER := "Tryll"

## Test seam: receives the folder ([code]func(path: String)[/code]) instead of the file manager.
static var debug_open_override: Callable = Callable()
## Test seam: replaces [method app_data_root] when not empty.
static var app_data_root_override: String = ""


## Opens the logs folder of this project, or (when it does not exist) creates and opens the
## [code]projects[/code] folder and logs [constant UiContract.HELP_LOGS_NOT_CREATED]. Returns the folder that was
## opened (native separators).
static func open() -> String:
	var logs := logs_directory()
	if DirAccess.dir_exists_absolute(logs):
		var shown_logs := native_path(logs)
		_open_folder(shown_logs)
		return shown_logs
	var projects := projects_directory()
	var made := DirAccess.make_dir_recursive_absolute(projects)
	if made != OK and not DirAccess.dir_exists_absolute(projects):
		TryllLog.warning("Cannot create the Tryll logs folder '%s' (%s)." % [native_path(projects), error_string(made)])
	var shown := native_path(projects)
	_open_folder(shown)
	TryllLog.info(UiContract.HELP_LOGS_NOT_CREATED.replace("{folder}", shown))
	return shown


## The logs folder of this project (forward slashes): [method logs_directory_for] with the project name and the
## project root.
static func logs_directory() -> String:
	return logs_directory_for(TryllSettings.resolve_project_name(), TryllPathUtil.project_root())


## [code]<projects dir>/<key>/logs[/code] for [param project_name] and the project folder [param project_dir]
## (any spelling; it is canonicalised first).
static func logs_directory_for(project_name: String, project_dir: String) -> String:
	var key := project_key(project_name, canonical_project_dir(project_dir))
	return projects_directory().path_join(key).path_join(LOGS_FOLDER)


## [code]<app data root>/projects[/code] (forward slashes).
static func projects_directory() -> String:
	return app_data_root().path_join(PROJECTS_FOLDER)


## The per-user Tryll folder the server uses (forward slashes): [code]%LOCALAPPDATA%/Tryll[/code] on Windows,
## [code]~/Library/Application Support/Tryll[/code] on macOS; [member app_data_root_override] when set.
static func app_data_root() -> String:
	if not app_data_root_override.is_empty():
		return TryllPathUtil.clean(app_data_root_override)
	if OS.get_name() == "macOS":
		var home := OS.get_environment("HOME")
		return TryllPathUtil.clean(home).path_join("Library/Application Support").path_join(APP_DATA_FOLDER)
	var local := OS.get_environment("LOCALAPPDATA").strip_edges()
	if local.is_empty():
		local = OS.get_data_dir()
	return TryllPathUtil.clean(local).path_join(APP_DATA_FOLDER)


## The server's canonical project folder: absolute, [code]/[/code] separators, no trailing separator (a drive
## root keeps [code]c:/[/code]), ASCII lower-case ([code]TryllProjectKey.canonical_project_dir[/code]).
static func canonical_project_dir(dir: String) -> String:
	return TryllProjectKey.canonical_project_dir(dir)


## [code]<slug>-<first 16 hex of SHA-256(canonical_dir)>[/code] ([code]TryllProjectKey.make[/code]; must match the
## server's [code]ProjectKey.cpp[/code]).
static func project_key(project_name: String, canonical_dir: String) -> String:
	return TryllProjectKey.make(project_name, canonical_dir)


## [param path] with the separators of this OS (backslashes on Windows).
static func native_path(path: String) -> String:
	return path.replace("/", "\\") if OS.get_name() == "Windows" else path


static func _open_folder(path: String) -> void:
	if debug_open_override.is_valid():
		debug_open_override.call(path)
		return
	var err := OS.shell_open(path)
	if err != OK:
		TryllLog.warning("Cannot open the folder '%s' (%s)." % [path, error_string(err)])
