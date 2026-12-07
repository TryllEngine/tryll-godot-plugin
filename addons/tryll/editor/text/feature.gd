# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Text feature: the localizable text tools of the editor (design 7.3; spec 04 7.10, section 16; spec 05
## sections 9, 10).
##
## [method setup] registers:
## [br]- window [constant TEXT_EDIT_ID] ([code]tryll_text_edit_window.gd[/code], min 360x240, first open
## 720x560) and the service [code]text_edit[/code] with
## [code]open(object: Object, property: String, field: String = "") -> bool[/code] and
## [code]can_open(object, property) -> bool[/code]; the localizable property editor's "edit in a window"
## button uses it;
## [br]- window [constant TEXT_CHECK_ID] ([code]tryll_text_check_window.gd[/code], title
## [code]Check texts[/code]) and the service [code]text_check[/code] with
## [code]open(workflow: TryllWorkflow)[/code]; the workflow inspector's Check texts button uses it;
## [br]- the revision watch ([code]tryll_text_revision_watch.gd[/code]) on the editor file system and the
## undo history;
## [br]- [member TryllTextEditorHooks.open]: the "open this Text ID" action of the providers
## ([method open_text_source]). A [TryllJsonTextProvider] selects the JSON file that holds the id in the
## FileSystem dock; any other provider selects the file named like the table. The hook lives in a static
## var that a script reload empties, so the feature puts it back on the next frame when it finds it empty
## (a hook another tool set is never replaced).
## [br][br]
## The localizable property editor itself ([code]localizable_property.gd[/code]) is created by the
## inspector plugin of the inspector feature, which finds it by path. [method teardown] undoes all of
## this; the context removes the windows.

const RevisionWatch := preload("res://addons/tryll/editor/text/tryll_text_revision_watch.gd")
const TextEditWindow := preload("res://addons/tryll/editor/text/tryll_text_edit_window.gd")
const TextCheckWindow := preload("res://addons/tryll/editor/text/tryll_text_check_window.gd")
const Cache := preload("res://addons/tryll/editor/text/tryll_text_preview_cache.gd")

## Window and service id of the Text Edit window.
const TEXT_EDIT_ID := "text_edit"
## Window and service id of the Check texts window.
const TEXT_CHECK_ID := "text_check"
## Title of the Text Edit window before a field is shown (the content sets "Edit <field>").
const TEXT_EDIT_TITLE := "Edit"
## Minimum and first-open size of the Text Edit window, unscaled pixels.
const TEXT_EDIT_MIN_SIZE := Vector2(360, 240)
const TEXT_EDIT_INITIAL_SIZE := Vector2(720, 560)
## Minimum and first-open size of the Check texts window, unscaled pixels.
const TEXT_CHECK_MIN_SIZE := Vector2(420, 300)
const TEXT_CHECK_INITIAL_SIZE := Vector2(640, 520)

## Test seam: when valid, [method open_text_source] calls it with the path instead of
## [method EditorInterface.select_file].
static var debug_select_override: Callable = Callable()

var _ctx: WeakRef = null
var _watch: RevisionWatch = null
var _edit_service: TextEditService = null
var _check_service: TextCheckService = null
var _hook: Callable = Callable()
var _heal: Callable = Callable()


## The [code]text_edit[/code] service.
class TextEditService:
	extends RefCounted
	## Window id this service opens.
	const WINDOW_ID := "text_edit"
	var _ctx: WeakRef

	func _init(ctx: Object) -> void:
		_ctx = weakref(ctx)

	## True when [param object] has a String property [param property] (a [code]a:b[/code] path works).
	func can_open(object: Object, property: String) -> bool:
		if object == null or not is_instance_valid(object) or property.is_empty():
			return false
		var base := property.get_slice(":", 0)
		for entry: Dictionary in object.get_property_list():
			if str(entry.get("name", "")) == base:
				var value: Variant = object.get_indexed(NodePath(property))
				return value == null or value is String or value is StringName
		return false

	## Opens (or retargets) the Text Edit window on [param property] of [param object], headed
	## [param field]. Returns false when the field cannot be opened.
	func open(object: Object, property: String, field: String = "") -> bool:
		var ctx: Object = _ctx.get_ref() if _ctx != null else null
		if ctx == null or not can_open(object, property):
			return false
		ctx.call(&"open", WINDOW_ID, {"object": object, "property": property, "field": field})
		return true


## The [code]text_check[/code] service.
class TextCheckService:
	extends RefCounted
	## Window id this service opens.
	const WINDOW_ID := "text_check"
	var _ctx: WeakRef

	func _init(ctx: Object) -> void:
		_ctx = weakref(ctx)

	## Opens the Check texts window on [param workflow].
	func open(workflow: TryllWorkflow) -> void:
		var ctx: Object = _ctx.get_ref() if _ctx != null else null
		if ctx == null:
			return
		ctx.call(&"open", WINDOW_ID, {"workflow": workflow})


## Registers the windows, services, revision watch and open hook.
func setup(ctx: RefCounted) -> void:
	_ctx = weakref(ctx)
	_watch = RevisionWatch.new()
	var plugin: Object = ctx.get(&"plugin")
	var undo_redo: Object = plugin.call(&"get_undo_redo") if plugin != null and is_instance_valid(plugin) else null
	_watch.attach(EditorInterface.get_resource_filesystem(), undo_redo)
	ctx.call(&"register_window", TEXT_EDIT_ID, TEXT_EDIT_TITLE, TEXT_EDIT_MIN_SIZE, TEXT_EDIT_INITIAL_SIZE, _make_text_edit)
	ctx.call(&"register_window", TEXT_CHECK_ID, TextCheckWindow.TITLE, TEXT_CHECK_MIN_SIZE, TEXT_CHECK_INITIAL_SIZE, _make_text_check)
	_edit_service = TextEditService.new(ctx)
	_check_service = TextCheckService.new(ctx)
	ctx.call(&"set_service", TEXT_EDIT_ID, _edit_service)
	ctx.call(&"set_service", TEXT_CHECK_ID, _check_service)
	_hook = Callable(self, &"_on_open_request")
	TryllTextEditorHooks.open = _hook
	_heal = Callable(self, &"restore_lost_hook")
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_heal):
		tree.process_frame.connect(_heal)


## Removes the services, the watch and the open hook.
func teardown(ctx: RefCounted) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and _heal.is_valid() and tree.process_frame.is_connected(_heal):
		tree.process_frame.disconnect(_heal)
	_heal = Callable()
	if _watch != null:
		_watch.detach()
	_watch = null
	if TryllTextEditorHooks.open == _hook:
		TryllTextEditorHooks.open = Callable()
	_hook = Callable()
	if ctx != null:
		if ctx.call(&"get_service", TEXT_EDIT_ID) == _edit_service:
			ctx.call(&"set_service", TEXT_EDIT_ID, null)
		if ctx.call(&"get_service", TEXT_CHECK_ID) == _check_service:
			ctx.call(&"set_service", TEXT_CHECK_ID, null)
	_edit_service = null
	_check_service = null
	_ctx = null
	Cache.clear()


## Puts the open hook back when a script reload emptied it. Returns true when it did. A hook another
## tool set is kept. Does nothing before [method setup] or after [method teardown].
func restore_lost_hook() -> bool:
	if not _hook.is_valid() or TryllTextEditorHooks.open.is_valid():
		return false
	TryllTextEditorHooks.open = _hook
	return true


## The revision watch (tests).
func get_watch() -> RevisionWatch:
	return _watch


## The "open this Text ID" action: selects the source of [param id] in the FileSystem dock. A
## [TryllJsonTextProvider] gives the JSON file that holds the id ([code]file_for[/code]); any other
## provider gives the project file named like [param table]. Returns the selected path, or
## [code]""[/code] when there is nothing to select.
static func open_text_source(provider: Object, table: String, id: String) -> String:
	var path := ""
	if provider is TryllJsonTextProvider:
		path = (provider as TryllJsonTextProvider).file_for(id)
	elif not table.is_empty():
		path = find_file_named(table)
	if path.is_empty():
		return ""
	if debug_select_override.is_valid():
		debug_select_override.call(path)
	elif Engine.is_editor_hint():
		EditorInterface.select_file(path)
	return path


## The first project file whose name without extension is [param base_name] (resources first), or
## [code]""[/code].
static func find_file_named(base_name: String) -> String:
	if base_name.is_empty() or not Engine.is_editor_hint():
		return ""
	var file_system := EditorInterface.get_resource_filesystem()
	if file_system == null:
		return ""
	var matches: Array[Dictionary] = []
	_find_named(file_system.get_filesystem(), base_name, matches, 0)
	for entry: Dictionary in matches:
		if str(entry["type"]) != "TextFile" and not str(entry["type"]).is_empty():
			return str(entry["path"])
	return str(matches[0]["path"]) if not matches.is_empty() else ""


static func _find_named(dir: EditorFileSystemDirectory, base_name: String, matches: Array[Dictionary], depth: int) -> void:
	if dir == null or depth > 64:
		return
	for i in dir.get_file_count():
		if dir.get_file(i).get_basename() == base_name:
			matches.append({"path": dir.get_file_path(i), "type": str(dir.get_file_type(i))})
	for i in dir.get_subdir_count():
		_find_named(dir.get_subdir(i), base_name, matches, depth + 1)


func _on_open_request(provider: Object, table: String, id: String) -> void:
	open_text_source(provider, table, id)


func _make_text_edit() -> Control:
	var content := TextEditWindow.new()
	var ctx: Object = _ctx.get_ref() if _ctx != null else null
	var plugin: Object = ctx.get(&"plugin") if ctx != null else null
	if plugin != null and is_instance_valid(plugin):
		content.undo_redo = plugin.call(&"get_undo_redo")
	return content


func _make_text_check() -> Control:
	return TextCheckWindow.new()
