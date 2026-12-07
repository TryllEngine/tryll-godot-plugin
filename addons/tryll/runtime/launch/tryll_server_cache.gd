# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllServerCache
extends RefCounted
## Per-user server installs shared by every Tryll project on this machine.
##
## When the addon does not bundle a server ([code]addons/tryll/.Server/[/code]), the editor installs one here
## (the Welcome window's download or "Install from zip"). Layout:
## [code]<root>/<version>/<variant>/tryll_server.exe[/code], with variant [code]full[/code] (CUDA + Vulkan) or
## [code]lite[/code] (CPU + Vulkan); [method find_installed] prefers [code]full[/code]. The version is the addon
## version ([constant TryllVersion.VERSION]).
## [br][br]
## Root ([method root]), first match wins: env [code]TRYLL_SERVER_CACHE[/code] (absolute); the folder
## [code]server-cache[/code] inside env [code]TRYLL_GODOT_USER_DIR[/code] when that is set (tests and tools);
## else [code]%LOCALAPPDATA%/Tryll/server[/code]. The folder is outside the project, so a server that writes next
## to its exe still works. Nothing here creates folders; the installer does.

## Env: absolute folder that replaces the cache root.
const ROOT_ENV := "TRYLL_SERVER_CACHE"
## Variant with CUDA and Vulkan.
const FULL_VARIANT := "full"
## Variant with CPU and Vulkan.
const LITE_VARIANT := "lite"
## Variants in preference order: a full install wins over lite.
const VARIANTS_BY_PREFERENCE := ["full", "lite"]
## Server executable inside a variant folder.
const EXE_NAME := "tryll_server.exe"
## Folder inside the [code]TRYLL_GODOT_USER_DIR[/code] override that holds the cache.
const USER_DIR_SUBFOLDER := "server-cache"
## Folder under [code]%LOCALAPPDATA%[/code] used when no override is set.
const DEFAULT_SUBFOLDER := "Tryll/server"

static var _version_pattern: RegEx = null


## The cache root (forward slashes, no trailing slash). It may not exist yet.
static func root() -> String:
	var overridden := OS.get_environment(ROOT_ENV).strip_edges()
	if not overridden.is_empty():
		return TryllPathUtil.clean(overridden)
	if TryllUserStore.is_user_dir_overridden():
		return TryllUserStore.user_dir().path_join(USER_DIR_SUBFOLDER)
	var local := OS.get_environment("LOCALAPPDATA").strip_edges()
	if local.is_empty():
		local = OS.get_data_dir()
	return TryllPathUtil.clean(local).path_join(DEFAULT_SUBFOLDER)


## Why [param version] cannot be used as a folder name, or [code]""[/code] when it can. Allowed: letters, digits,
## [code].[/code], [code]-[/code], [code]+[/code] and [code]_[/code]; [code].[/code] and [code]..[/code] are refused.
static func sanitize_error(version: String) -> String:
	if version.is_empty():
		return "version is empty"
	for i in version.length():
		var c := version.substr(i, 1)
		if not _allowed_char(c):
			return "version '%s' has an unsafe character '%s'" % [version, c]
	if version == "." or version == "..":
		return "version '%s' is not a folder name" % version
	return ""


## [param version] when it is safe as a folder name ([method sanitize_error] is empty), else [code]""[/code].
static func sanitize(version: String) -> String:
	return version if sanitize_error(version).is_empty() else ""


## [code]<root>/<version>[/code], or [code]""[/code] when [param version] is not safe ([method sanitize_error]).
static func version_dir(version: String) -> String:
	var safe := sanitize(version)
	if safe.is_empty():
		return ""
	return root().path_join(safe)


## [code]<root>/<version>/<variant>[/code], or [code]""[/code] when [param version] is not safe.
static func variant_dir(version: String, variant: String) -> String:
	var dir := version_dir(version)
	if dir.is_empty():
		return ""
	return dir.path_join(variant)


## Folder of an installed server for [param version] (full preferred), or [code]""[/code] when none is installed.
static func find_installed(version: String) -> String:
	return str(find_installed_with_variant(version)["dir"])


## The installed server for [param version] as [code]{dir: String, variant: String}[/code] (full preferred); both
## empty when none is installed or the version is not safe.
static func find_installed_with_variant(version: String) -> Dictionary:
	for candidate: String in VARIANTS_BY_PREFERENCE:
		var dir := variant_dir(version, candidate)
		if dir.is_empty():
			break
		if FileAccess.file_exists(dir.path_join(EXE_NAME)):
			return {"dir": dir, "variant": candidate}
	return {"dir": "", "variant": ""}


# .NET char.IsLetterOrDigit (Unicode letters and decimal digits) plus . - + _
static func _allowed_char(c: String) -> bool:
	if c == "." or c == "-" or c == "+" or c == "_":
		return true
	if _version_pattern == null:
		_version_pattern = RegEx.create_from_string("^[\\p{L}\\p{Nd}]$")
	return _version_pattern.search(c) != null
