# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllLicenceState
extends RefCounted
## The Tryll Runtime Licence text and whether this person accepted it (read only, no UI).
##
## The text is [code]LICENSE.md[/code] in the addon folder ([code]res://addons/tryll/LICENSE.md[/code], added by the
## release). A development checkout (unstamped [constant TryllVersion.VERSION]) has no such file and reads
## [code]<repo>/docs/legal/LICENSE.md[/code] instead, where the repo is the first folder above the addon (at most six
## levels up) whose [code]VERSION[/code] file holds a version number.
## [br][br]
## The licence version ([method current_version]) is a hash of the text, so any change to the text asks again.
## The acceptance is user-global ([TryllUserStore], section [code]welcome[/code], key
## [code]licence_accepted_version[/code]), so the editor and a game it runs read the same value. The editor's
## licence code writes it; [TryllServerLauncher] reads [method is_accepted] for a game run from the editor.

## Name of the licence file.
const FILE_NAME := "LICENSE.md"
## Addon folder that holds [constant FILE_NAME] in a released addon.
const ADDON_ROOT := "res://addons/tryll"
## Licence file of a development checkout, relative to the repo root.
const REPO_LICENCE_PATH := "docs/legal/LICENSE.md"
## Version file at the repo root.
const REPO_VERSION_FILE := "VERSION"
## How many parent folders of the addon are searched for the repo root.
const REPO_SEARCH_DEPTH := 6
## Version reported when there is no licence file (evaluation only).
const EVALUATION_VERSION := "evaluation-draft"
## [TryllUserStore] section of the acceptance.
const SECTION := "welcome"
## [TryllUserStore] key of the accepted licence version.
const ACCEPTED_VERSION_KEY := "licence_accepted_version"
## [TryllUserStore] key of the acceptance time (UTC, ISO 8601).
const ACCEPTED_AT_KEY := "licence_accepted_at"

## Test and tool seam: absolute path of a substitute licence file. Empty uses the addon's (or the repo's) file.
static var file_override: String = ""

static var _version_line: RegEx = null


## Absolute path of the licence file (forward slashes): [member file_override] when set; else the addon's
## [code]LICENSE.md[/code] when it exists; else, in a development checkout, the repo's licence when it exists; else
## the addon path (which does not exist).
static func licence_path() -> String:
	if not file_override.is_empty():
		return TryllPathUtil.clean(file_override)
	var addon_dir := TryllPathUtil.clean(ProjectSettings.globalize_path(ADDON_ROOT))
	var addon_file := addon_dir.path_join(FILE_NAME)
	if FileAccess.file_exists(addon_file):
		return addon_file
	if not TryllVersion.is_stamped():
		var repo := repo_root_from(addon_dir)
		if repo.is_empty():
			repo = repo_root_from(TryllPathUtil.clean(TryllPathUtil.canonicalize(addon_dir)))
		if not repo.is_empty() and FileAccess.file_exists(repo.path_join(REPO_LICENCE_PATH)):
			return repo.path_join(REPO_LICENCE_PATH)
	return addon_file


## True when the licence file exists.
static func has_file() -> bool:
	return FileAccess.file_exists(licence_path())


## The licence text, or [code]""[/code] when there is no readable licence file.
static func licence_text() -> String:
	var text: Variant = _read_file()
	return "" if text == null else str(text)


## The version of the current licence text ([method version_of]), or [constant EVALUATION_VERSION] when there is
## no licence file.
static func current_version() -> String:
	var text: Variant = _read_file()
	return EVALUATION_VERSION if text == null else version_of(str(text))


## Stable version of a licence text: [code]sha256:[/code] and the first 16 lower-case hex digits of the SHA-256 of
## its UTF-8 bytes, after dropping leading byte order marks, turning CRLF and CR into LF and trimming trailing
## whitespace. A checkout's line endings never change the version.
static func version_of(text: String) -> String:
	var start := 0
	while start < text.length() and text.unicode_at(start) == 0xFEFF:
		start += 1
	var normalized := text.substr(start).replace("\r\n", "\n").replace("\r", "\n")
	var end := normalized.length()
	while end > 0 and _is_whitespace(normalized.unicode_at(end - 1)):
		end -= 1
	normalized = normalized.substr(0, end)
	return "sha256:" + normalized.sha256_text().substr(0, 16)


## The licence version this person accepted, or [code]""[/code].
static func accepted_version() -> String:
	return str(TryllUserStore.get_value(SECTION, ACCEPTED_VERSION_KEY, ""))


## True when the accepted version equals [method current_version].
static func is_accepted() -> bool:
	return accepted_version() == current_version()


## The repo root above [param start_dir]: the first of [param start_dir] and its parents (at most
## [constant REPO_SEARCH_DEPTH] levels up) whose [code]VERSION[/code] file holds a version number
## ([code]major.minor.patch[/code] with an optional [code]-pre[/code] or [code]+build[/code] tail). Returns
## [code]""[/code] when there is none.
static func repo_root_from(start_dir: String) -> String:
	var dir := TryllPathUtil.clean(start_dir)
	for i in REPO_SEARCH_DEPTH + 1:
		if dir.is_empty():
			return ""
		var version_file := dir.path_join(REPO_VERSION_FILE)
		if FileAccess.file_exists(version_file) and is_version_number(FileAccess.get_file_as_string(version_file).strip_edges()):
			return dir
		var parent := dir.get_base_dir()
		if parent == dir or parent.is_empty():
			return ""
		dir = parent
	return ""


## True when [param text] is a version number: [code]^\d+\.\d+\.\d+([-+][0-9A-Za-z.\-+]*)?$[/code].
static func is_version_number(text: String) -> bool:
	if _version_line == null:
		_version_line = RegEx.create_from_string("^[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.\\-+]*)?$")
	return _version_line.search(text) != null


# The file's text, or null when it does not exist or cannot be read.
static func _read_file() -> Variant:
	var path := licence_path()
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		TryllLog.warning("Could not read the licence '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return null
	var bytes := file.get_buffer(file.get_length())
	file.close()
	var text := bytes.get_string_from_utf8()
	# A UTF-8 byte order mark is an encoding detail, not text (File.ReadAllText drops it too).
	if not text.is_empty() and text.unicode_at(0) == 0xFEFF:
		text = text.substr(1)
	return text


# .NET char.IsWhiteSpace, which the Unity licence version trims with.
static func _is_whitespace(c: int) -> bool:
	if c == 0x20 or (c >= 0x09 and c <= 0x0D) or c == 0x85 or c == 0xA0 or c == 0x1680:
		return true
	if c >= 0x2000 and c <= 0x200A:
		return true
	return c == 0x2028 or c == 0x2029 or c == 0x202F or c == 0x205F or c == 0x3000
