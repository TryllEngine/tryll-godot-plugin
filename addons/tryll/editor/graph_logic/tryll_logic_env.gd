# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Project lookups shared by the graph logic: storage root, server folder, project root, custom
## models catalog and the project's model manifest.
##
## Every lookup reads the current settings each time (nothing is cached here), so a changed
## Project Setting is seen at once. Tests and tools replace a lookup through
## [member debug_override_for_tests]: a key that is present wins over the real lookup.
## [br][br]
## The server folder comes from [code]TryllServerLauncher.resolve_server_dir()[/code] (package
## R-launch). The launcher is loaded by path only when it exists, so this file also loads in a
## tree that does not have it yet; the folder is then [code]""[/code] (catalogs report
## "unavailable").

## Script of the runtime launcher that owns the server folder rule (design 6.6).
const LAUNCHER_PATH := "res://addons/tryll/runtime/launch/tryll_server_launcher.gd"
## Static method of the launcher that answers the server folder.
const RESOLVE_SERVER_DIR_METHOD := "resolve_server_dir"

## Test seam. Keys: [code]storage_root[/code] (String), [code]server_dir[/code] (String),
## [code]project_root[/code] (String), [code]user_catalog[/code] (String, absolute file or
## [code]""[/code]) and [code]manifest[/code] ([TryllModelManifest] or [code]null[/code]).
## A present key replaces the real lookup; an empty dictionary means "use the project".
static var debug_override_for_tests: Dictionary = {}


## Absolute storage root (forward slashes): [method TryllSettings.resolve_storage_root].
static func storage_root() -> String:
	if debug_override_for_tests.has("storage_root"):
		return str(debug_override_for_tests["storage_root"])
	return TryllSettings.resolve_storage_root()


## Absolute folder of the server this project launches (the folder that holds
## [code]data/models.json[/code]), or [code]""[/code] when it cannot be resolved.
static func server_dir() -> String:
	if debug_override_for_tests.has("server_dir"):
		return str(debug_override_for_tests["server_dir"])
	if not ResourceLoader.exists(LAUNCHER_PATH):
		return ""
	var script := load(LAUNCHER_PATH) as Script
	if script == null:
		return ""
	for method: Dictionary in script.get_script_method_list():
		if str(method.get("name", "")) != RESOLVE_SERVER_DIR_METHOD:
			continue
		if (int(method.get("flags", 0)) & METHOD_FLAG_STATIC) == 0:
			return ""
		var dir: Variant = script.call(RESOLVE_SERVER_DIR_METHOD)
		return "" if dir == null else str(dir)
	return ""


## Absolute project root (forward slashes): [method TryllPathUtil.project_root].
static func project_root() -> String:
	if debug_override_for_tests.has("project_root"):
		return str(debug_override_for_tests["project_root"])
	return TryllPathUtil.project_root()


## Absolute path of the project's custom models catalog, or [code]""[/code] when none is set:
## [method TryllSettings.resolve_user_models_catalog_for_launch].
static func user_catalog() -> String:
	if debug_override_for_tests.has("user_catalog"):
		return str(debug_override_for_tests["user_catalog"])
	return TryllSettings.resolve_user_models_catalog_for_launch()


## The project's model manifest at [constant TryllModelManifest.RESOURCE_PATH], or [code]null[/code]
## when there is none. Quiet: unlike [method TryllModelManifest.load_or_null] it logs nothing,
## because a missing manifest is a normal state for the validators.
static func manifest() -> TryllModelManifest:
	if debug_override_for_tests.has("manifest"):
		return debug_override_for_tests["manifest"] as TryllModelManifest
	if not ResourceLoader.exists(TryllModelManifest.RESOURCE_PATH):
		return null
	return load(TryllModelManifest.RESOURCE_PATH) as TryllModelManifest


## Clears every test override.
static func reset_overrides() -> void:
	debug_override_for_tests = {}
