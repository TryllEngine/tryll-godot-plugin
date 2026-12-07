# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The server build a released addon expects: [code]editor/install/TryllServerPin.json[/code].
##
## Port of Unity's [code]TryllServerPin[/code] (spec 04 24.1, spec 05 5.2). The file is written by the release
## pipeline and never by hand. It names each server zip with its size and SHA-256, so a download is trusted
## because the addon the user installed says so, not because of the download host. A development addon has no
## pin; it runs the server bundled in [code].Server/[/code].
## [br][br]
## [codeblock]
## {"schema": 1, "version": "0.10.0", "protocol_version": 32, "base_url": "https://.../download/v0.10.0/",
##  "channel": "public", "variants": [{"name": "lite", "platform": "win64", "file": "x.zip", "size": 1, "sha256": "..."}]}
## [/codeblock]
## [method parse] returns [code]{pin, error}[/code] instead of throwing; [method load_for_package] logs
## [code]Ignoring unreadable server pin '<path>': <reason>[/code] and returns [code]null[/code] for a broken file.
## No editor classes.

## File name of the pin.
const FILE_NAME := "TryllServerPin.json"
## Where a released addon carries the pin.
const PACKAGE_PATH := "res://addons/tryll/editor/install/TryllServerPin.json"
## Env that replaces the pinned download folder (CI smoke runs, tests).
const BASE_URL_ENV := "TRYLL_SERVER_BASE_URL"
## Platform id of Windows x64 (the default of a variant without [code]platform[/code]).
const WIN64 := "win64"
## Platform id of Apple silicon macOS.
const MACOS_ARM64 := "macos-arm64"
## Parse error of a pin without a version or without variants.
const NO_VERSION_ERROR := "server pin has no version or no variants"
## Parse error of a pin whose JSON root is not an object.
const NOT_OBJECT_ERROR := "server pin is not a JSON object"

## One downloadable server zip of the pin.
class ServerVariant:
	extends RefCounted
	## Variant name ([code]full[/code], [code]lite[/code]).
	var name: String = ""
	## Platform id ([code]win64[/code], [code]macos-arm64[/code]); empty means [code]win64[/code].
	var platform: String = ""
	## Zip file name under the pin's base URL.
	var file: String = ""
	## Zip size in bytes; 0 when the pin does not say.
	var size: int = 0
	## Lower- or upper-case hex SHA-256 of the zip.
	var sha256: String = ""

	## [member platform], or [code]win64[/code] when the pin omits it.
	func effective_platform() -> String:
		return platform if not platform.is_empty() else "win64"

	## The variant as a dictionary with the pin's JSON keys.
	func to_dictionary() -> Dictionary:
		return {"name": name, "platform": platform, "file": file, "size": size, "sha256": sha256}

## Test and tool seam: absolute path of a substitute pin file. Empty uses [constant PACKAGE_PATH].
static var path_override: String = ""

## Pin format version.
var schema: int = 0
## Server version the addon expects.
var version: String = ""
## Wire protocol of that server.
var protocol_version: int = 0
## Folder URL the zips are downloaded from, ending with [code]/[/code]; empty in a staged-only tree.
var base_url: String = ""
## [code]public[/code], [code]test[/code] or [code]dev[/code]; tags the install event.
var channel: String = ""
## The zips, one per variant and platform.
var variants: Array[ServerVariant] = []

static var _github_release: RegEx = null


## The platform id of this editor: [constant MACOS_ARM64] on macOS, else [constant WIN64].
static func platform_id() -> String:
	return MACOS_ARM64 if OS.get_name() == "macOS" else WIN64


## The variant named [param variant_name] (exact) for [param platform] (any case; empty = [method platform_id]),
## or [code]null[/code].
func find(variant_name: String, platform: String = "") -> ServerVariant:
	var wanted := platform if not platform.is_empty() else platform_id()
	for v: ServerVariant in variants:
		if v != null and v.name == variant_name and v.effective_platform().nocasecmp_to(wanted) == 0:
			return v
	return null


## The variant whose SHA-256 is [param sha] (any case) for [param platform] (any case; empty =
## [method platform_id]), or [code]null[/code].
func find_by_sha256(sha: String, platform: String = "") -> ServerVariant:
	if sha.is_empty():
		return null
	var wanted := platform if not platform.is_empty() else platform_id()
	for v: ServerVariant in variants:
		if v != null and v.sha256.nocasecmp_to(sha) == 0 and v.effective_platform().nocasecmp_to(wanted) == 0:
			return v
	return null


## The download folder: env [code]TRYLL_SERVER_BASE_URL[/code] when set, else [member base_url], with a trailing
## [code]/[/code] ensured; [code]""[/code] when neither is set.
func effective_base_url() -> String:
	var overridden := OS.get_environment(BASE_URL_ENV)
	var url := overridden if not overridden.is_empty() else base_url
	if url.is_empty():
		return ""
	return url if url.ends_with("/") else url + "/"


## The GitHub repo a release download URL belongs to
## ([code]https://github.com/org/repo/releases/download/v1.2.3/[/code] gives [code]https://github.com/org/repo[/code],
## any case), or [code]""[/code] for any other URL.
static func repo_from_base_url(url: String) -> String:
	if url.is_empty():
		return ""
	if _github_release == null:
		_github_release = RegEx.create_from_string("(?i)^(https://github\\.com/[^/]+/[^/]+)/releases/")
	var found := _github_release.search(url)
	return found.get_string(1) if found != null else ""


## Parses pin JSON. Returns [code]{pin: <pin or null>, error: String}[/code]: [code]error[/code] is
## [code]""[/code] on success, the JSON error ([code]<message> at line <n>[/code]), [constant NOT_OBJECT_ERROR],
## or [constant NO_VERSION_ERROR] when the version is empty or there are no variants. Values of the wrong JSON
## type read as their defaults.
static func parse(json_text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(json_text) != OK:
		return {"pin": null, "error": "%s at line %d" % [json.get_error_message(), json.get_error_line()]}
	if not json.data is Dictionary:
		return {"pin": null, "error": NOT_OBJECT_ERROR}
	var data: Dictionary = json.data
	var script := load("res://addons/tryll/editor/install/tryll_server_pin.gd") as Script
	var pin = script.new()
	pin.schema = _int(data, "schema")
	pin.version = _text(data, "version")
	pin.protocol_version = _int(data, "protocol_version")
	pin.base_url = _text(data, "base_url")
	pin.channel = _text(data, "channel")
	var raw: Variant = data.get("variants")
	if raw is Array:
		for entry: Variant in raw:
			if not entry is Dictionary:
				continue
			var v := ServerVariant.new()
			v.name = _text(entry, "name")
			v.platform = _text(entry, "platform")
			v.file = _text(entry, "file")
			v.size = _int(entry, "size")
			v.sha256 = _text(entry, "sha256")
			pin.variants.append(v)
	if str(pin.version).is_empty() or pin.variants.is_empty():
		return {"pin": null, "error": NO_VERSION_ERROR}
	return {"pin": pin, "error": ""}


## The pin shipped in this addon ([member path_override] when set), or [code]null[/code] for a development addon
## (no file). A broken file logs [code]Ignoring unreadable server pin '<path>': <reason>[/code] and gives
## [code]null[/code].
static func load_for_package() -> RefCounted:
	return load_from(package_path())


## The pin in the file [param path], or [code]null[/code] when it does not exist or is broken (logged as for
## [method load_for_package]).
static func load_from(path: String) -> RefCounted:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		TryllLog.warning("Ignoring unreadable server pin '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return null
	var text := file.get_as_text()
	file.close()
	var parsed := parse(text)
	if not str(parsed["error"]).is_empty():
		TryllLog.warning("Ignoring unreadable server pin '%s': %s" % [path, parsed["error"]])
		return null
	return parsed["pin"]


## Absolute path of the addon's pin file (forward slashes), or [member path_override].
static func package_path() -> String:
	if not path_override.is_empty():
		return TryllPathUtil.clean(path_override)
	return TryllPathUtil.clean(ProjectSettings.globalize_path(PACKAGE_PATH))


static func _text(data: Dictionary, key: String) -> String:
	var value: Variant = data.get(key)
	return value if value is String else ""


static func _int(data: Dictionary, key: String) -> int:
	var value: Variant = data.get(key)
	if value is float or value is int:
		return int(value)
	return 0
