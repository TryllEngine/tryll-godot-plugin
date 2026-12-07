# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Every modal dialog and file picker of the Tryll editor tools (spec 04 section 10, spec 05 section 0.3).
##
## Published as the editor service [code]prompts[/code] by [code]editor/core/feature.gd[/code]
## ([code]ctx.get_service("prompts")[/code]); code without the context may create its own instance (the
## state that matters is static). Godot dialogs are not blocking, so every method is awaitable:
## [codeblock]
## var prompts = ctx.get_service("prompts")
## if await prompts.confirm("Delete model", "Delete it from disk?", "Delete", "Cancel"):
##     ...
## [/codeblock]
## Headless rules ([code]DisplayServer.get_name() == "headless"[/code], batch runs and CI): nobody can answer,
## so [method confirm] logs the warning [code]<title>: <message> (batch mode: declined)[/code] and returns false,
## [method notify] logs the error [code]<title>: <message>[/code], and the file pickers log a warning and return
## [code]""[/code] (cancelled).
## [br][br]
## Tests replace the implementation with [member debug_override]: an object with any of the methods
## [code]confirm, notify, save_file, open_file, open_file_filters, open_dir[/code] (same arguments; they may
## await). A method the override lacks falls through to the normal behaviour.

## Minimum width, in unscaled editor pixels, of the [method confirm] and [method notify] dialogs.
const TEXT_DIALOG_WIDTH := 420.0

## Test-only replacement; null means the real dialogs (or the headless rules).
static var debug_override: Object = null

## Dialogs still waiting for an answer; [method dispose] closes them.
var _open_dialogs: Array[Window] = []


## Asks a yes/no question. Returns true only when the user pressed [param ok].
func confirm(title: String, message: String, ok: String = "OK", cancel: String = "Cancel") -> bool:
	if _overrides(&"confirm"):
		return bool(await debug_override.call(&"confirm", title, message, ok, cancel))
	if is_headless():
		push_warning("%s: %s (batch mode: declined)" % [title, message])
		return false
	var dialog := ConfirmationDialog.new()
	dialog.title = title
	dialog.dialog_text = message
	dialog.dialog_autowrap = true
	dialog.ok_button_text = ok
	dialog.cancel_button_text = cancel
	var waiter := _Waiter.new()
	dialog.confirmed.connect(waiter.finish.bind(true))
	dialog.canceled.connect(waiter.finish.bind(false))
	if not _show(dialog):
		return false
	var answer: Variant = await waiter.done
	_close(dialog)
	return bool(answer)


## Shows a message with one [param ok] button and waits until it is closed.
func notify(title: String, message: String, ok: String = "OK") -> void:
	if _overrides(&"notify"):
		await debug_override.call(&"notify", title, message, ok)
		return
	if is_headless():
		push_error("%s: %s" % [title, message])
		return
	var dialog := AcceptDialog.new()
	dialog.title = title
	dialog.dialog_text = message
	dialog.dialog_autowrap = true
	dialog.ok_button_text = ok
	var waiter := _Waiter.new()
	dialog.confirmed.connect(waiter.finish.bind(true))
	dialog.canceled.connect(waiter.finish.bind(false))
	if not _show(dialog):
		return
	await waiter.done
	_close(dialog)


## Asks for a file to write. [param directory] may be a [code]res://[/code] or absolute folder,
## [param extension] has no dot ([code]"json"[/code]; empty = any file). Returns the absolute path, or
## [code]""[/code] when cancelled.
func save_file(title: String, directory: String, default_name: String, extension: String) -> String:
	if _overrides(&"save_file"):
		return str(await debug_override.call(&"save_file", title, directory, default_name, extension))
	var filters := PackedStringArray()
	if not extension.is_empty():
		filters.append(extension.to_upper())
		filters.append(extension)
	return await _pick(title, directory, default_name, filters, FileDialog.FILE_MODE_SAVE_FILE)


## Asks for an existing file with [param extension] (no dot; empty = any file). Returns the absolute path,
## or [code]""[/code] when cancelled.
func open_file(title: String, directory: String, extension: String) -> String:
	if _overrides(&"open_file"):
		return str(await debug_override.call(&"open_file", title, directory, extension))
	var filters := PackedStringArray()
	if not extension.is_empty():
		filters.append(extension.to_upper())
		filters.append(extension)
	return await _pick(title, directory, "", filters, FileDialog.FILE_MODE_OPEN_FILE)


## Asks for an existing file. [param filters] are pairs as in Unity's [code]OpenFilePanelWithFilters[/code]:
## a label, then comma-separated extensions without dots ([code]["Model files", "gguf,onnx", "All files", "*"][/code]).
## Returns the absolute path, or [code]""[/code] when cancelled.
func open_file_filters(title: String, directory: String, filters: PackedStringArray) -> String:
	if _overrides(&"open_file_filters"):
		return str(await debug_override.call(&"open_file_filters", title, directory, filters))
	return await _pick(title, directory, "", filters, FileDialog.FILE_MODE_OPEN_FILE)


## Asks for a folder. Returns the absolute path, or [code]""[/code] when cancelled.
func open_dir(title: String, directory: String) -> String:
	if _overrides(&"open_dir"):
		return str(await debug_override.call(&"open_dir", title, directory))
	return await _pick(title, directory, "", PackedStringArray(), FileDialog.FILE_MODE_OPEN_DIR)


## True when no one can answer a dialog ([code]--headless[/code]).
static func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


## The size [method confirm] and [method notify] pass to [method Window.popup_centered]: [constant TEXT_DIALOG_WIDTH]
## times the editor scale, and no height (the message decides it).
static func text_dialog_min_size() -> Vector2i:
	return Vector2i(roundi(TEXT_DIALOG_WIDTH * _editor_scale()), 0)


## Godot filter strings ([code]"*.gguf,*.onnx ; Model files"[/code]) of Unity-style label/extension pairs.
## A trailing label without extensions is ignored; [code]*[/code] means any file.
static func filters_to_godot(pairs: PackedStringArray) -> PackedStringArray:
	var result := PackedStringArray()
	var i := 0
	while i + 1 < pairs.size():
		var label := pairs[i].strip_edges()
		var patterns := PackedStringArray()
		for raw: String in pairs[i + 1].split(",", false):
			var ext := raw.strip_edges().trim_prefix(".")
			if ext.is_empty():
				continue
			patterns.append("*" if ext == "*" else "*." + ext)
		if not patterns.is_empty():
			result.append(",".join(patterns) + (" ; " + label if not label.is_empty() else ""))
		i += 2
	return result


## Closes every dialog that is still open; their callers get the cancel answer. Called on plugin unload.
func dispose() -> void:
	for dialog: Window in _open_dialogs.duplicate():
		# AcceptDialog is the base of ConfirmationDialog and FileDialog; its canceled answers the caller.
		if is_instance_valid(dialog) and dialog is AcceptDialog:
			(dialog as AcceptDialog).canceled.emit()
	_open_dialogs.clear()


# ── Internals ───────────────────────────────────────────────────────────────

func _pick(title: String, directory: String, default_name: String, filters: PackedStringArray, mode: FileDialog.FileMode) -> String:
	if is_headless():
		push_warning("%s: no file dialog in headless mode (batch mode: cancelled)" % title)
		return ""
	var dialog := _new_file_dialog()
	dialog.title = title
	dialog.file_mode = mode
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = filters_to_godot(filters)
	var folder := _absolute_dir(directory)
	if not folder.is_empty():
		dialog.current_dir = folder
	if not default_name.is_empty():
		dialog.current_file = default_name
	var waiter := _Waiter.new()
	dialog.file_selected.connect(waiter.finish)
	dialog.dir_selected.connect(waiter.finish)
	dialog.canceled.connect(waiter.finish.bind(""))
	if not _show(dialog, true):
		return ""
	var chosen: Variant = await waiter.done
	_close(dialog)
	return str(chosen)


func _new_file_dialog() -> FileDialog:
	if ClassDB.class_exists(&"EditorFileDialog") and ClassDB.can_instantiate(&"EditorFileDialog"):
		var editor_dialog := ClassDB.instantiate(&"EditorFileDialog") as FileDialog
		if editor_dialog != null:
			return editor_dialog
	return FileDialog.new()


func _show(dialog: Window, file_dialog: bool = false) -> bool:
	var parent := _parent()
	if parent == null:
		push_warning("%s: no editor window to show the dialog in." % dialog.title)
		dialog.free()
		return false
	parent.add_child(dialog)
	_open_dialogs.append(dialog)
	if file_dialog:
		dialog.popup_centered_ratio(0.6)
	else:
		# An autowrapping message Label reports a 1 px minimum width, so without a width the dialog
		# would open as narrow as its button row. popup_centered treats the size as a minimum, so a
		# long message still grows the dialog taller.
		dialog.popup_centered(text_dialog_min_size())
	return true


func _close(dialog: Window) -> void:
	_open_dialogs.erase(dialog)
	if is_instance_valid(dialog):
		dialog.hide()
		dialog.queue_free()


func _parent() -> Node:
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var editor_interface := Engine.get_singleton(&"EditorInterface")
		if editor_interface != null:
			var base := editor_interface.call(&"get_base_control") as Node
			if base != null:
				return base
	var loop := Engine.get_main_loop() as SceneTree
	return loop.root if loop != null else null


## The editor's display scale (Editor Settings > Interface > Editor > Display Scale); 1.0 outside the editor.
static func _editor_scale() -> float:
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var editor_interface := Engine.get_singleton(&"EditorInterface")
		if editor_interface != null:
			return float(editor_interface.call(&"get_editor_scale"))
	return 1.0


static func _overrides(method: StringName) -> bool:
	return debug_override != null and is_instance_valid(debug_override) and debug_override.has_method(method)


static func _absolute_dir(directory: String) -> String:
	if directory.is_empty():
		return ""
	if directory.begins_with("res://") or directory.begins_with("user://"):
		return ProjectSettings.globalize_path(directory)
	return directory


## One-shot bridge from a dialog's signals to an awaitable [signal done].
class _Waiter extends RefCounted:
	signal done(value: Variant)
	var _finished := false

	func finish(value: Variant) -> void:
		if _finished:
			return
		_finished = true
		done.emit(value)
