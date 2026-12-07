# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## File helpers of the Tryll export: recursive listing, copying and removal on absolute paths.
##
## Every function works on absolute disk paths with forward slashes and returns an error text
## ([code]""[/code] = success) instead of raising, so the staging code can stop and clean up. Listings
## include hidden files (the server payload and the storage root are copied as they are). A folder
## link (a junction or symlink) is followed while copying, but [method remove_tree] removes only the
## link itself, never what it points to. No editor class is used, so the helpers unit-test headless.

## File-name endings of temporary and partial downloads ([method is_temp_or_part_file]).
const TEMP_SUFFIXES: Array[String] = [".part", ".tmp", ".temp"]


## True for a temporary or partially downloaded file: the name ends with [code].part[/code],
## [code].tmp[/code] or [code].temp[/code] (any case), or with [code]~[/code].
static func is_temp_or_part_file(file_name: String) -> bool:
	if file_name.is_empty():
		return false
	var lower := file_name.to_lower()
	for suffix: String in TEMP_SUFFIXES:
		if lower.ends_with(suffix):
			return true
	return file_name.ends_with("~")


## The relative paths (forward slashes, sorted) of every file under [param root], hidden files included.
## [param skip_dir], when valid, is called as [code]func(relative_dir: String) -> bool[/code] for each folder
## below the root; a folder it returns true for is not entered. A missing root gives an empty list.
static func list_files(root: String, skip_dir: Callable = Callable()) -> PackedStringArray:
	var result := PackedStringArray()
	if DirAccess.dir_exists_absolute(root):
		_list_into(root, "", skip_dir, result)
	result.sort()
	return result


## Creates [param path] and its parents. Returns an error text, or [code]""[/code].
static func ensure_dir(path: String) -> String:
	if DirAccess.dir_exists_absolute(path):
		return ""
	var made := DirAccess.make_dir_recursive_absolute(path)
	if made != OK:
		return "could not create the folder '%s' (%s)" % [path, error_string(made)]
	return ""


## Copies the file [param from] to [param to], creating the target folder and replacing an existing file.
## Returns an error text, or [code]""[/code].
static func copy_file(from: String, to: String) -> String:
	var made := ensure_dir(to.get_base_dir())
	if not made.is_empty():
		return made
	var copied := DirAccess.copy_absolute(from, to)
	if copied != OK:
		return "could not copy '%s' to '%s' (%s)" % [from, to, error_string(copied)]
	return ""


## Copies every file under [param source] to the same relative path under [param dest], skipping
## temporary and partial files ([method is_temp_or_part_file]). Returns
## [code]{error: String, count: int}[/code] with the number of files copied.
static func copy_tree(source: String, dest: String) -> Dictionary:
	var made := ensure_dir(dest)
	if not made.is_empty():
		return {"error": made, "count": 0}
	var count := 0
	for rel: String in list_files(source):
		if is_temp_or_part_file(rel.get_file()):
			continue
		var copied := copy_file(source.path_join(rel), dest.path_join(rel))
		if not copied.is_empty():
			return {"error": copied, "count": count}
		count += 1
	return {"error": "", "count": count}


## Deletes the folder [param path] and everything in it. A folder link is removed as a link (its
## target is left alone). A missing folder is not an error. Returns an error text, or [code]""[/code].
static func remove_tree(path: String) -> String:
	if not DirAccess.dir_exists_absolute(path):
		return ""
	var access := DirAccess.open(path.get_base_dir())
	if access != null and access.is_link(path):
		var unlinked := DirAccess.remove_absolute(path)
		return "" if unlinked == OK else "could not remove the link '%s' (%s)" % [path, error_string(unlinked)]
	return _remove_contents_and_self(path)


## Writes [param text] as UTF-8 without a byte order mark, creating the folder. Returns an error text,
## or [code]""[/code].
static func write_text(path: String, text: String) -> String:
	var made := ensure_dir(path.get_base_dir())
	if not made.is_empty():
		return made
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "could not write '%s' (%s)" % [path, error_string(FileAccess.get_open_error())]
	file.store_string(text)
	file.close()
	return ""


## Reads a UTF-8 text file. Returns [code]{ok: bool, text: String, error: String}[/code].
static func read_text(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "text": "", "error": "could not read '%s' (%s)" % [path, error_string(FileAccess.get_open_error())]}
	var text := file.get_as_text()
	file.close()
	return {"ok": true, "text": text, "error": ""}


## [param path] with Windows separators (for messages and command lines of Windows tools).
static func native(path: String) -> String:
	return path.replace("/", "\\")


## True when [param path] is absolute: it starts with a slash or a backslash, or has a drive letter.
static func is_rooted(path: String) -> bool:
	if path.begins_with("/") or path.begins_with("\\"):
		return true
	return path.length() >= 2 and path[1] == ":"


static func _list_into(dir: String, prefix: String, skip_dir: Callable, into: PackedStringArray) -> void:
	var access := DirAccess.open(dir)
	if access == null:
		return
	access.include_hidden = true
	access.include_navigational = false
	for file_name: String in access.get_files():
		into.append(prefix + file_name)
	for sub: String in access.get_directories():
		var rel := prefix + sub
		if skip_dir.is_valid() and bool(skip_dir.call(rel)):
			continue
		_list_into(dir.path_join(sub), rel + "/", skip_dir, into)


static func _remove_contents_and_self(path: String) -> String:
	var access := DirAccess.open(path)
	if access == null:
		return "could not open the folder '%s' (%s)" % [path, error_string(DirAccess.get_open_error())]
	access.include_hidden = true
	access.include_navigational = false
	for sub: String in access.get_directories():
		var child := path.path_join(sub)
		if access.is_link(child):
			var unlinked := DirAccess.remove_absolute(child)
			if unlinked != OK:
				return "could not remove the link '%s' (%s)" % [child, error_string(unlinked)]
			continue
		var removed := _remove_contents_and_self(child)
		if not removed.is_empty():
			return removed
	for file_name: String in access.get_files():
		var file_path := path.path_join(file_name)
		var deleted := DirAccess.remove_absolute(file_path)
		if deleted != OK:
			return "could not delete '%s' (%s)" % [file_path, error_string(deleted)]
	var gone := DirAccess.remove_absolute(path)
	if gone != OK:
		return "could not remove the folder '%s' (%s)" % [path, error_string(gone)]
	return ""
