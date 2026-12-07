# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllPathUtil
extends RefCounted
## Path helpers: project root, process kind, canonical paths and the setting normalisers.
##
## Paths returned here use forward slashes and no trailing slash. The normalisers implement the rules of the
## [code]tryll/storage/data_folder[/code], [code]tryll/models/user_catalog_path[/code] and
## [code]tryll/lingotion/folder[/code] settings and return the exact messages the editor shows.
## A setting may be written as a project-relative path, an absolute path inside the project, or a
## [code]res://[/code] path; the stored form is always project-relative.
## [br][br]
## Process kind: the editor and a game run from the editor have the [code]editor[/code] feature
## ([code]OS.has_feature("editor")[/code]); an exported game does not ([method is_packaged]).

## Error: storage folder outside the project.
const STORAGE_OUTSIDE_ERROR := "Storage data folder must be inside the Godot project."
## Error: storage folder under [code]addons/[/code].
const STORAGE_UNDER_ADDONS_ERROR := "Storage data folder must be a folder of its own inside the project (default TryllStorage), not under addons/."
## Error: storage folder is the project root.
const STORAGE_PROJECT_ROOT_ERROR := "Storage data folder cannot be the project root itself; use a subfolder (default TryllStorage)."
## Error: custom models catalog outside the project.
const CATALOG_OUTSIDE_ERROR := "Custom models catalog must be inside the project. Use a path relative to the project folder, not a path outside it."
## Error: custom models catalog names the project folder.
const CATALOG_FOLDER_ERROR := "Custom models catalog must be a file inside the project, not the project folder itself."
## Error: no Lingotion folder was picked.
const LINGOTION_NOT_PICKED_ERROR := "No folder was picked."
## Error: the storage root itself was picked as the Lingotion folder.
const LINGOTION_IS_ROOT_ERROR := "Pick a folder inside the storage root, not the storage root itself."
## Error: a Lingotion folder outside the storage root (format argument: the storage root).
const LINGOTION_OUTSIDE_ERROR := "Pick a folder inside the storage root (%s)."
## Error: a Lingotion folder under [code]models/[/code].
const LINGOTION_UNDER_MODELS_ERROR := "The Lingotion folder cannot be under models/: that folder holds downloaded models."

## Default storage folder, relative to the project.
const DEFAULT_STORAGE_DATA_FOLDER := "TryllStorage"
## Folder (relative to the project) that may not hold the storage root.
const ADDONS_FOLDER := "addons"


## The project folder: [code]ProjectSettings.globalize_path("res://")[/code] in the editor and in a game run
## from the editor, the folder of the executable in an exported game.
static func project_root() -> String:
	if is_packaged():
		return clean(OS.get_executable_path().get_base_dir())
	return clean(ProjectSettings.globalize_path("res://"))


## True in an exported game (no [code]editor[/code] feature).
static func is_packaged() -> bool:
	return not OS.has_feature("editor")


## [param path] with symlinks and junctions resolved ([code]TryllNative.canonicalize_path[/code]), so it can be
## compared with the [code]exe_path[/code] a server reports. Returns the input when it cannot be resolved.
static func canonicalize(path: String) -> String:
	if path.is_empty():
		return path
	return TryllNative.canonicalize_path(path)


## True when [param a] and [param b] name the same file: both are canonicalised and compared without case,
## with [code]\[/code] and [code]/[/code] treated alike.
static func same_path(a: String, b: String) -> bool:
	if a.is_empty() or b.is_empty():
		return a.is_empty() and b.is_empty()
	return clean(canonicalize(a)).to_lower() == clean(canonicalize(b)).to_lower()


## [param path] with [code]\[/code] replaced by [code]/[/code], [code].[/code] and [code]..[/code] resolved and
## no trailing slash (a drive root keeps its slash: [code]C:/[/code]).
static func clean(path: String) -> String:
	var p := path.strip_edges().replace("\\", "/")
	if p.is_empty():
		return p
	p = p.simplify_path()
	while p.length() > 1 and p.ends_with("/") and not (p.length() == 3 and p[1] == ":"):
		p = p.substr(0, p.length() - 1)
	return p


## Absolute form of [param path]: an absolute path is cleaned, a [code]res://[/code] path or a relative
## path is resolved against [param root], and a [code]user://[/code] path becomes the matching file in the user
## data folder ([method ProjectSettings.globalize_path]).
static func full_path(root: String, path: String) -> String:
	var p := path.strip_edges().replace("\\", "/")
	if p.begins_with("res://"):
		return clean(clean(root).path_join(p.substr(6)))
	if p.begins_with("user://"):
		return clean(ProjectSettings.globalize_path(p))
	if _is_rooted(p):
		return clean(p)
	return clean(clean(root).path_join(p))


## True when [param path] is [param root] or inside it (without case, after [method clean]).
static func is_inside_or_equal(root: String, path: String) -> bool:
	var r := clean(root).to_lower()
	var p := clean(path).to_lower()
	return p == r or p.begins_with(r.trim_suffix("/") + "/")


## Normalises the storage data folder [param configured] against [param project_root]. Blank means
## [constant DEFAULT_STORAGE_DATA_FOLDER]. Returns [code]{ok: bool, relative: String, error: String}[/code]; on
## success [code]relative[/code] is the forward-slash project-relative folder. Rejected: a folder outside
## the project (including any [code]scheme://[/code] path other than [code]res://[/code], such as
## [code]user://[/code]), under [code]addons/[/code], or the project root itself.
static func normalize_storage_data_folder(project_root: String, configured: String) -> Dictionary:
	var trimmed := configured.strip_edges()
	if trimmed.is_empty():
		trimmed = DEFAULT_STORAGE_DATA_FOLDER
	if _has_non_project_scheme(trimmed):
		return _result(false, "", STORAGE_OUTSIDE_ERROR)
	var root := clean(project_root)
	var full := full_path(root, trimmed)
	if not is_inside_or_equal(root, full):
		return _result(false, "", STORAGE_OUTSIDE_ERROR)
	if is_inside_or_equal(root.path_join(ADDONS_FOLDER), full):
		return _result(false, "", STORAGE_UNDER_ADDONS_ERROR)
	var relative := _relative_to(root, full)
	if relative.is_empty():
		return _result(false, "", STORAGE_PROJECT_ROOT_ERROR)
	return _result(true, relative, "")


## Normalises the custom models catalog path [param configured] against [param project_root]. Blank is
## valid and gives an empty [code]relative[/code]. Returns [code]{ok: bool, relative: String, error: String}[/code];
## on success [code]relative[/code] is the forward-slash project-relative file. Rejected: a path outside the
## project (including any [code]scheme://[/code] path other than [code]res://[/code], such as
## [code]user://[/code]), or one that names a folder (a trailing slash, or the project folder itself).
static func normalize_user_models_catalog_path(project_root: String, configured: String) -> Dictionary:
	var trimmed := configured.strip_edges().replace("\\", "/")
	if trimmed.is_empty():
		return _result(true, "", "")
	if _has_non_project_scheme(trimmed):
		return _result(false, "", CATALOG_OUTSIDE_ERROR)
	var root := clean(project_root)
	var full := full_path(root, trimmed)
	var root_prefix := root.trim_suffix("/").to_lower() + "/"
	var names_folder := trimmed.ends_with("/") or trimmed == "res://"
	if full.to_lower() == root.to_lower() and names_folder:
		return _result(false, "", CATALOG_FOLDER_ERROR)
	if not full.to_lower().begins_with(root_prefix):
		return _result(false, "", CATALOG_OUTSIDE_ERROR)
	var relative := _relative_to(root, full)
	if relative.is_empty() or names_folder:
		return _result(false, "", CATALOG_FOLDER_ERROR)
	return _result(true, relative, "")


## The Lingotion folder [param value] as a storage-relative path with forward slashes, or [code]null[/code]
## when it is not a plain relative folder inside the storage root (rooted, contains [code]:[/code], has an
## empty, [code].[/code] or [code]..[/code] segment, or starts with [code]models[/code]). Blank gives [code]""[/code].
static func normalize_lingotion_folder(value: String) -> Variant:
	var trimmed := value.strip_edges().replace("\\", "/")
	while trimmed.begins_with("/"):
		trimmed = trimmed.substr(1)
	while trimmed.ends_with("/"):
		trimmed = trimmed.substr(0, trimmed.length() - 1)
	if trimmed.is_empty():
		return ""
	if trimmed.contains(":"):
		return null
	var parts := trimmed.split("/")
	for part: String in parts:
		if part.is_empty() or part == "." or part == "..":
			return null
	if parts[0].to_lower() == "models":
		return null
	return trimmed


## Turns a folder picked in a dialog into a Lingotion folder setting: [param picked] relative to
## [param storage_root]. Returns [code]{ok: bool, relative: String, error: String}[/code]. Rejected: nothing
## picked, the storage root itself, a folder outside it, or a folder under [code]models/[/code].
static func lingotion_folder_from_picked(storage_root: String, picked: String) -> Dictionary:
	if storage_root.strip_edges().is_empty() or picked.strip_edges().is_empty():
		return _result(false, "", LINGOTION_NOT_PICKED_ERROR)
	var root := full_path(project_root(), storage_root)
	var full := full_path(root, picked)
	if full.to_lower() == root.to_lower():
		return _result(false, "", LINGOTION_IS_ROOT_ERROR)
	if not full.to_lower().begins_with(root.trim_suffix("/").to_lower() + "/"):
		return _result(false, "", LINGOTION_OUTSIDE_ERROR % root)
	var normalized: Variant = normalize_lingotion_folder(_relative_to(root, full))
	if normalized == null or str(normalized).is_empty():
		return _result(false, "", LINGOTION_UNDER_MODELS_ERROR)
	return _result(true, str(normalized), "")


static func _relative_to(root: String, full: String) -> String:
	var prefix := root.trim_suffix("/") + "/"
	if full.length() <= prefix.length():
		return ""
	return full.substr(prefix.length()).trim_suffix("/")


## True when [param p] starts with a URI scheme ([code]name://[/code], the name two or more letters, digits,
## [code]+[/code], [code]-[/code] or [code].[/code] starting with a letter, so a drive letter never counts) other
## than [code]res://[/code]. Such a path ([code]user://[/code], [code]uid://[/code], ...) is never inside the project.
static func _has_non_project_scheme(p: String) -> bool:
	var at := p.find("://")
	if at < 2:
		return false
	var scheme := p.substr(0, at).to_lower()
	if scheme == "res":
		return false
	for i in scheme.length():
		var c := scheme.unicode_at(i)
		var is_letter := c >= 97 and c <= 122
		var is_digit := c >= 48 and c <= 57
		if not (is_letter or (i > 0 and (is_digit or c == 43 or c == 45 or c == 46))):
			return false
	return true


static func _is_rooted(p: String) -> bool:
	if p.begins_with("/"):
		return true
	return p.length() >= 2 and p[1] == ":"


static func _result(ok: bool, relative: String, error: String) -> Dictionary:
	return {"ok": ok, "relative": relative, "error": error}
