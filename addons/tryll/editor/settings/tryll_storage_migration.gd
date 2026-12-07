# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Moves a project's storage folder to [code]TryllStorage/[/code] at the project root, and keeps a
## [code].gdignore[/code] file in the storage root.
##
## Port of Unity's [code]TryllStorageMigration[/code] (spec 04 section 20). [method try_move_to_tryll_storage] is the
## file-system part on plain absolute paths, so it is tested on temporary folders: it checks the safety rules,
## copies the tree without Godot's [code].import[/code] and [code].uid[/code] sidecars (Unity drops [code].meta[/code]),
## deletes the source and makes sure the destination has a [code].gdignore[/code]. It never touches the setting; the
## caller ([code]editor/settings/feature.gd[/code]) stores [constant TryllSettings.DEFAULT_STORAGE_DATA_FOLDER]
## afterwards, rescans the file system after a real move and lets the settings watcher restart the server.
## [br][br]
## Results are [code]{ok: bool, error: String, action: String}[/code]. [code]action[/code] is
## [constant ACTION_SAME] (the folder already is [code]TryllStorage[/code]: only the setting changes),
## [constant ACTION_RETARGET] (the configured folder does not exist: only the setting changes) or
## [constant ACTION_MOVED] (the tree was copied and the source deleted).
## [br][br]
## Safety rules (Godot wording of Unity's): the source must be inside the project and must not be the project root,
## [code]addons/[/code], the Tryll addon folder, a folder inside the addon or a folder that contains the addon, and the
## destination must not lie inside the source. Two Godot additions guard against links: the source itself and every
## folder between it and the project root must not be a link or junction, and the source tree must not contain one.
## Following a link could copy or delete a folder outside the storage root, such as a shared models tree. Every check
## runs before anything is written. No editor class is used.

## Result action: source and destination are the same folder.
const ACTION_SAME := "same"
## Result action: the configured folder does not exist; only the setting is retargeted.
const ACTION_RETARGET := "retarget"
## Result action: the folder was copied to the destination and the source deleted.
const ACTION_MOVED := "moved"

## Error: the configured storage folder is blank.
const EMPTY_ERROR := "Storage data folder is empty; nothing to move."
## Error: the source is outside the project.
const OUTSIDE_ERROR := "Refusing to move a storage folder outside the Godot project."
## Error: the source is the project root.
const PROJECT_ROOT_ERROR := "Refusing to move the Godot project root."
## Error: the source is [code]addons/[/code], the Tryll addon folder or a folder inside it, or contains the addon.
const PROTECTED_ERROR := "Refusing to move addons or any part of the Tryll addon (addons/tryll). Move the storage files to TryllStorage in the file system instead."
## Error: the destination lies inside the source.
const INTO_ITSELF_ERROR := "Refusing to move a folder into itself."
## Error: the source, a folder above it inside the project, or a file or folder in its tree is a link or junction
## (format argument: the absolute path of that link).
const LINK_ERROR := "Refusing to move a storage folder that is, is inside or contains a link or junction ('%s'). Move it in Explorer instead."
## Error: a file could not be copied (format arguments: source file, destination file, engine error).
const COPY_ERROR := "Could not copy '%s' to '%s' (%s)."
## Error: a folder could not be created (format arguments: folder, engine error).
const MKDIR_ERROR := "Could not create the folder '%s' (%s)."
## Error: a file could not be written (format arguments: file, engine error).
const WRITE_ERROR := "Could not write '%s' (%s)."
## Error: a file or folder could not be deleted (format arguments: path, engine error).
const DELETE_ERROR := "Could not delete '%s' (%s)."
## Error: a folder could not be listed (format arguments: folder, engine error).
const OPEN_ERROR := "Could not open the folder '%s' (%s)."

## Name of the file that keeps Godot from importing anything in its folder.
const GDIGNORE := ".gdignore"
## File endings dropped by the move: Godot's per-file import and uid sidecars (compared without case).
const SIDECAR_SUFFIXES: Array[String] = [".import", ".uid"]
## Project-relative folder of the addons.
const ADDONS_FOLDER := "addons"
## Project-relative folder of the Tryll addon.
const ADDON_FOLDER := "addons/tryll"


## Moves the storage folder [param configured] (project-relative, absolute or [code]res://[/code]) of the project at
## [param project_root] to [code]<project_root>/TryllStorage[/code]. Returns [code]{ok, error, action}[/code] (see the
## class doc). On failure nothing was deleted; a copy that failed part-way may leave files in the destination.
static func try_move_to_tryll_storage(project_root: String, configured: String) -> Dictionary:
	var trimmed := configured.strip_edges()
	if trimmed.is_empty():
		return _result(false, EMPTY_ERROR, "")
	var root := TryllPathUtil.clean(project_root)
	var source := TryllPathUtil.full_path(root, trimmed)
	var dest := TryllPathUtil.clean(root.path_join(TryllSettings.DEFAULT_STORAGE_DATA_FOLDER))
	if source.to_lower() == dest.to_lower():
		return _result(true, "", ACTION_SAME)
	if not DirAccess.dir_exists_absolute(source):
		return _result(true, "", ACTION_RETARGET)
	var safety := is_safe_to_move(root, source, dest)
	if not bool(safety["ok"]):
		return safety
	var made := DirAccess.make_dir_recursive_absolute(dest)
	if made != OK:
		return _result(false, MKDIR_ERROR % [dest, error_string(made)], "")
	var copied := copy_tree_dropping_sidecars(source, dest)
	if not copied.is_empty():
		return _result(false, copied, "")
	var removed := remove_tree(source)
	if not removed.is_empty():
		return _result(false, removed, "")
	var ignored := ensure_gdignore(dest)
	if not ignored.is_empty():
		return _result(false, ignored, "")
	return _result(true, "", ACTION_MOVED)


## The safety rules of a move from [param source] to [param dest] in the project at [param project_root] (absolute
## paths; compared without case and without trailing slashes). Returns [code]{ok, error, action}[/code] with an empty
## action. Order: project root, outside the project, [code]addons/[/code], the Tryll addon or a folder inside it (or
## a folder that contains the addon), destination inside the source, the source itself or a folder between it and the
## project root being a link or junction ([method find_link_above]), a link or junction in the source tree
## ([method find_link]). Unity checks "outside" first, which hides its project-root message; here the project root has
## its own message.
static func is_safe_to_move(project_root: String, source: String, dest: String) -> Dictionary:
	var root := TryllPathUtil.clean(project_root).to_lower()
	var src := TryllPathUtil.clean(source).to_lower()
	var dst := TryllPathUtil.clean(dest).to_lower()
	if src == root:
		return _result(false, PROJECT_ROOT_ERROR, "")
	if not src.begins_with(root.trim_suffix("/") + "/"):
		return _result(false, OUTSIDE_ERROR, "")
	var addons := TryllPathUtil.clean(project_root.path_join(ADDONS_FOLDER)).to_lower()
	var addon := TryllPathUtil.clean(project_root.path_join(ADDON_FOLDER)).to_lower()
	if src == addons or src == addon or src.begins_with(addon + "/") or addon.begins_with(src + "/"):
		return _result(false, PROTECTED_ERROR, "")
	if dst.begins_with(src + "/"):
		return _result(false, INTO_ITSELF_ERROR, "")
	var above := find_link_above(project_root, source)
	if not above.is_empty():
		return _result(false, LINK_ERROR % above, "")
	var link := find_link(TryllPathUtil.clean(source))
	if not link.is_empty():
		return _result(false, LINK_ERROR % link, "")
	return _result(true, "", "")


## The absolute path of the first link or junction among [param source] itself and the folders between it and
## [param project_root] (the root itself is not checked), walking upwards, or [code]""[/code] when there is none.
## [method find_link] only looks below a folder; a source that is a junction, or sits under one, would otherwise
## pass and [method remove_tree] would delete the files of the junction's target. Only the path text is compared
## with the root (no link is resolved), so a project root that itself sits under a junction or a subst drive is fine.
static func find_link_above(project_root: String, source: String) -> String:
	var root_prefix := TryllPathUtil.clean(project_root).to_lower().trim_suffix("/") + "/"
	var current := TryllPathUtil.clean(source)
	while current.to_lower().begins_with(root_prefix):
		var parent := current.get_base_dir()
		var access := DirAccess.open(parent)
		if access != null and access.is_link(current):
			return current
		if parent == current:
			break
		current = parent
	return ""


## The absolute path of the first link or junction inside [param folder] (files and folders, depth first), or
## [code]""[/code] when there is none. Links are never entered.
static func find_link(folder: String) -> String:
	var access := DirAccess.open(folder)
	if access == null:
		return ""
	access.include_hidden = true
	access.include_navigational = false
	for sub: String in access.get_directories():
		var child := folder.path_join(sub)
		if access.is_link(child):
			return child
		var inner := find_link(child)
		if not inner.is_empty():
			return inner
	for file_name: String in access.get_files():
		var file_path := folder.path_join(file_name)
		if access.is_link(file_path):
			return file_path
	return ""


## True when [param file_name] is a Godot sidecar the move drops ([constant SIDECAR_SUFFIXES]).
static func is_sidecar(file_name: String) -> bool:
	var lower := file_name.to_lower()
	for suffix: String in SIDECAR_SUFFIXES:
		if lower.ends_with(suffix):
			return true
	return false


## Copies every file under [param source] to the same relative path under [param dest], replacing existing files
## and skipping sidecars ([method is_sidecar]). Hidden files are copied. Returns an error text, or [code]""[/code].
static func copy_tree_dropping_sidecars(source: String, dest: String) -> String:
	var access := DirAccess.open(source)
	if access == null:
		return OPEN_ERROR % [source, error_string(DirAccess.get_open_error())]
	access.include_hidden = true
	access.include_navigational = false
	if not DirAccess.dir_exists_absolute(dest):
		var made := DirAccess.make_dir_recursive_absolute(dest)
		if made != OK:
			return MKDIR_ERROR % [dest, error_string(made)]
	for file_name: String in access.get_files():
		if is_sidecar(file_name):
			continue
		var from := source.path_join(file_name)
		var to := dest.path_join(file_name)
		var copied := DirAccess.copy_absolute(from, to)
		if copied != OK:
			return COPY_ERROR % [from, to, error_string(copied)]
	for sub: String in access.get_directories():
		var inner := copy_tree_dropping_sidecars(source.path_join(sub), dest.path_join(sub))
		if not inner.is_empty():
			return inner
	return ""


## Deletes [param folder] and everything in it. A link or junction inside is removed as a link only, never what it
## points to. A missing folder is not an error. Returns an error text, or [code]""[/code].
static func remove_tree(folder: String) -> String:
	if not DirAccess.dir_exists_absolute(folder):
		return ""
	var access := DirAccess.open(folder)
	if access == null:
		return OPEN_ERROR % [folder, error_string(DirAccess.get_open_error())]
	access.include_hidden = true
	access.include_navigational = false
	for sub: String in access.get_directories():
		var child := folder.path_join(sub)
		if access.is_link(child):
			var unlinked := DirAccess.remove_absolute(child)
			if unlinked != OK:
				return DELETE_ERROR % [child, error_string(unlinked)]
			continue
		var inner := remove_tree(child)
		if not inner.is_empty():
			return inner
	for file_name: String in access.get_files():
		var file_path := folder.path_join(file_name)
		var deleted := DirAccess.remove_absolute(file_path)
		if deleted != OK:
			return DELETE_ERROR % [file_path, error_string(deleted)]
	var gone := DirAccess.remove_absolute(folder)
	if gone != OK:
		return DELETE_ERROR % [folder, error_string(gone)]
	return ""


## Creates [param folder] (with its parents) and an empty [constant GDIGNORE] file in it when they are missing, so
## Godot never imports models, clips or knowledge-base files. Returns an error text, or [code]""[/code].
static func ensure_gdignore(folder: String) -> String:
	if folder.strip_edges().is_empty():
		return ""
	if not DirAccess.dir_exists_absolute(folder):
		var made := DirAccess.make_dir_recursive_absolute(folder)
		if made != OK:
			return MKDIR_ERROR % [folder, error_string(made)]
	var marker := folder.path_join(GDIGNORE)
	if FileAccess.file_exists(marker):
		return ""
	var file := FileAccess.open(marker, FileAccess.WRITE)
	if file == null:
		return WRITE_ERROR % [marker, error_string(FileAccess.get_open_error())]
	file.close()
	return ""


static func _result(ok: bool, error: String, action: String) -> Dictionary:
	return {"ok": ok, "error": error, "action": action}
