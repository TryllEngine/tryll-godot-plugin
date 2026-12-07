# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Bumps [method TryllTextEditorHooks.bump_revision] when text data may have changed (spec 04 section 16,
## Unity [code]TryllTextAssetPostprocessor[/code] and [code]Undo.undoRedoPerformed[/code]).
##
## Text previews are cached (see [code]tryll_text_preview_cache.gd[/code]); a revision bump drops them,
## so the inspector and the Check texts window show fresh text at their next refresh. The watch bumps:
## [br]- when the project's text files changed: on [signal EditorFileSystem.filesystem_changed] it lists
## every text file ([method is_text_file]) with its modification time and bumps when that list differs
## from the last one (a file was added, deleted, moved or saved);
## [br]- when [signal EditorFileSystem.resources_reimported] names a text file ([method touches_text]);
## [br]- after an undo or a redo ([signal EditorUndoRedoManager.version_changed], which the editor emits
## for undo and redo, not for a new action; an emission while an action is being committed is ignored
## as well), so an undone edit of a provider or a locale file shows at once. A new action does not bump:
## the providers bump themselves when one of their properties changes.
## [br][br]
## Text files are the extensions in [constant TEXT_EXTENSIONS], and [code].tres[/code] / [code].res[/code]
## resources that are a [Translation], a [TryllTextProvider] or a [TryllLocaleFile].

## Extensions of text data files (lower case, without the dot).
const TEXT_EXTENSIONS: PackedStringArray = ["json", "csv", "translation", "po"]
## Extensions of resources that may hold a provider or a translation.
const RESOURCE_EXTENSIONS: PackedStringArray = ["tres", "res"]
## Resource types that hold text.
const TEXT_TYPES: PackedStringArray = ["Translation", "OptimizedTranslation", "TranslationPO"]
## Script classes (and their subclasses) whose resources hold text.
const TEXT_SCRIPT_CLASSES: PackedStringArray = ["TryllTextProvider", "TryllLocaleFile"]

## Script classes read by [method resource_script_class], keyed by path: [code][modified time, class][/code].
static var _script_class_cache: Dictionary = {}

var _file_system: Object = null
var _undo_redo: Object = null
var _snapshot: Dictionary = {}
var _bumps: int = 0


## Starts watching [param file_system] (an [EditorFileSystem], or null) and [param undo_redo] (an
## [EditorUndoRedoManager], or null), and takes the first list of text files.
func attach(file_system: Object, undo_redo: Object) -> void:
	detach()
	_file_system = file_system
	_undo_redo = undo_redo
	if _file_system != null:
		_file_system.connect(&"filesystem_changed", _on_filesystem_changed)
		_file_system.connect(&"resources_reimported", _on_resources_reimported)
		_snapshot = scan(_file_system)
	if _undo_redo != null:
		_undo_redo.connect(&"version_changed", _on_version_changed)


## Stops watching.
func detach() -> void:
	if _file_system != null and is_instance_valid(_file_system):
		if _file_system.is_connected(&"filesystem_changed", _on_filesystem_changed):
			_file_system.disconnect(&"filesystem_changed", _on_filesystem_changed)
		if _file_system.is_connected(&"resources_reimported", _on_resources_reimported):
			_file_system.disconnect(&"resources_reimported", _on_resources_reimported)
	if _undo_redo != null and is_instance_valid(_undo_redo):
		if _undo_redo.is_connected(&"version_changed", _on_version_changed):
			_undo_redo.disconnect(&"version_changed", _on_version_changed)
	_file_system = null
	_undo_redo = null
	_snapshot = {}


## How many times this watch bumped the revision (tests).
func get_bump_count() -> int:
	return _bumps


## True when [param path] with resource type [param type] and script class [param script_class] holds
## text data (see the class description).
static func is_text_file(path: String, type: String = "", script_class: String = "") -> bool:
	var extension := path.get_extension().to_lower()
	if TEXT_EXTENSIONS.has(extension):
		return true
	if not RESOURCE_EXTENSIONS.has(extension):
		return false
	if TEXT_TYPES.has(type):
		return true
	return is_text_script_class(script_class)


## True when the global script class [param script_class] is one of [constant TEXT_SCRIPT_CLASSES] or
## extends one of them.
static func is_text_script_class(script_class: String) -> bool:
	if script_class.is_empty():
		return false
	var bases := {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		bases[str(entry.get("class", ""))] = str(entry.get("base", ""))
	var current := script_class
	var guard := 0
	while not current.is_empty() and guard < 64:
		if TEXT_SCRIPT_CLASSES.has(current):
			return true
		current = str(bases.get(current, ""))
		guard += 1
	return false


## True when one of [param paths] is a text data file by its extension ([constant TEXT_EXTENSIONS]).
static func touches_text(paths: PackedStringArray) -> bool:
	for path: String in paths:
		if TEXT_EXTENSIONS.has(path.get_extension().to_lower()):
			return true
	return false


## Every text file under [param file_system] (an [EditorFileSystem]) as [code]{path: modified time}[/code].
static func scan(file_system: Object) -> Dictionary:
	var found := {}
	if file_system == null or not is_instance_valid(file_system):
		return found
	var root: Object = file_system.call(&"get_filesystem")
	if root != null:
		_scan_dir(root, found, 0)
	return found


static func _scan_dir(dir: Object, found: Dictionary, depth: int) -> void:
	if dir == null or depth > 64:
		return
	for i in int(dir.call(&"get_file_count")):
		var path := str(dir.call(&"get_file_path", i))
		var type := str(dir.call(&"get_file_type", i))
		var script_class := str(dir.call(&"get_file_script_class_name", i))
		# EditorFileSystemDirectory reports a script class only for script files, never for a .tres or .res
		# that uses one, so a resource's script class is read from the file itself.
		if script_class.is_empty() and type == "Resource" and RESOURCE_EXTENSIONS.has(path.get_extension().to_lower()):
			script_class = resource_script_class(path)
		if is_text_file(path, type, script_class):
			found[path] = FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0
	for i in int(dir.call(&"get_subdir_count")):
		_scan_dir(dir.call(&"get_subdir", i), found, depth + 1)


## The global script class of the resource saved at [param path] ([code]""[/code] when it has none or
## cannot be read). A [code].tres[/code] is read from its header line ([code]script_class="..."[/code]);
## a binary [code].res[/code] is loaded (reusing the cache). Results are cached per modification time.
static func resource_script_class(path: String) -> String:
	var modified := FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0
	var cached: Variant = _script_class_cache.get(path)
	if cached is Array and (cached as Array).size() == 2 and int(cached[0]) == modified:
		return str(cached[1])
	var result := ""
	if path.get_extension().to_lower() == "tres":
		result = tres_header_script_class(path)
	elif ResourceLoader.exists(path):
		var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
		var script: Script = resource.get_script() as Script if resource != null else null
		result = str(script.get_global_name()) if script != null else ""
	_script_class_cache[path] = [modified, result]
	return result


## The [code]script_class[/code] attribute of the [code][gd_resource ...][/code] header of the text
## resource at [param path], or [code]""[/code].
static func tres_header_script_class(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var header := file.get_line()
	file.close()
	if not header.begins_with("[gd_resource"):
		return ""
	var key := "script_class=\""
	var at := header.find(key)
	if at < 0:
		return ""
	var start := at + key.length()
	var end := header.find("\"", start)
	return header.substr(start, end - start) if end > start else ""


func _bump() -> void:
	_bumps += 1
	TryllTextEditorHooks.bump_revision()


func _on_filesystem_changed() -> void:
	var fresh := scan(_file_system)
	if fresh != _snapshot:
		_snapshot = fresh
		_bump()


func _on_resources_reimported(resources: PackedStringArray) -> void:
	if touches_text(resources):
		_bump()


func _on_version_changed() -> void:
	if _undo_redo != null and is_instance_valid(_undo_redo) and _undo_redo.has_method(&"is_committing_action"):
		if bool(_undo_redo.call(&"is_committing_action")):
			return
	_bump()
