# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorExportPlugin
## The [EditorExportPlugin] "Tryll": makes a Windows export ship the Tryll server and its storage (design 7.7,
## spec 04 section 19).
##
## [method _export_begin] runs the pre-export checks ([code]tryll_export_checks.gd[/code]) and the bake
## ([code]tryll_export_bake.gd[/code]); [method _export_end] stages [code]<export dir>/Server[/code] and
## [code]<export dir>/Tryll[/code] ([code]tryll_export_staging.gd[/code], [code]tryll_lingotion_staging.gd[/code]),
## the layout of design 6.8. Only Windows exports are handled; a pack or zip export ([code].pck[/code],
## [code].zip[/code]) has no executable to stage next to and is left alone.
## [br][br]
## The export callbacks are synchronous: the exporter holds the main thread and continues as soon as a
## callback returns, so nothing here waits on a coroutine, a native operation or a server process object, and no prompt
## opens inside a callback. The bake and the Lingotion prune are blocking [method OS.execute] runs.
## [br][br]
## A failed step fails the export as far as a plugin can (Godot has no plugin call that aborts an export, unlike
## Unity's [code]BuildFailedException[/code]): it adds an [code]EXPORT_MESSAGE_ERROR[/code] message to the export,
## so the editor's export result dialog reads "Failed." and lists [code]Tryll: <message>[/code]; it prints the
## message with [method @GlobalScope.push_error]; it skips the later steps and deletes
## [code]<export dir>/Server[/code] and [code]<export dir>/Tryll[/code], so the export holds no Tryll folders; and
## on a command-line export ([code]--export-release[/code] / [code]--export-debug[/code]) it makes the editor exit
## with code 1 (Godot itself prints "completed with warnings" and would exit with 0). The [code].exe[/code] and
## [code].pck[/code] Godot wrote stay in the export folder. When the editor has a display, the same message also
## opens in a dialog after the export.

const ExportInputs := preload("res://addons/tryll/editor/export/tryll_export_inputs.gd")
const Checks := preload("res://addons/tryll/editor/export/tryll_export_checks.gd")
const Bake := preload("res://addons/tryll/editor/export/tryll_export_bake.gd")
const Staging := preload("res://addons/tryll/editor/export/tryll_export_staging.gd")
const Report := preload("res://addons/tryll/editor/export/tryll_export_report.gd")

## Name of the plugin (also the category of its export messages).
const PLUGIN_NAME := "Tryll"
## OS name of the platforms this plugin handles.
const WINDOWS_OS_NAME := "Windows"
## Export feature tag of a Windows export.
const WINDOWS_FEATURE := "windows"
## Extensions of exports that write no executable (pack and zip exports).
const PACK_EXTENSIONS: Array[String] = ["pck", "zip"]
## Title of the dialog shown after a failed export.
const FAILURE_TITLE := "Tryll — export failed"
## Service name of the editor prompts.
const PROMPTS_SERVICE := "prompts"
## [code]EditorExportPlatform.EXPORT_MESSAGE_INFO[/code].
const MESSAGE_INFO := 1
## [code]EditorExportPlatform.EXPORT_MESSAGE_WARNING[/code].
const MESSAGE_WARNING := 2
## [code]EditorExportPlatform.EXPORT_MESSAGE_ERROR[/code].
const MESSAGE_ERROR := 3
## Command-line options that export a project and then quit the editor.
const COMMAND_LINE_EXPORT_ARGS: Array[String] = ["--export-release", "--export-debug"]
## Exit code of a command-line export that a Tryll step failed.
const FAILURE_EXIT_CODE := 1

## The editor context (for the prompts service); set by [code]feature.gd[/code]. May be null.
var context: RefCounted = null

var _active: bool = false
var _failed: bool = false
var _export_dir: String = ""
var _inputs: ExportInputs = null


func _get_name() -> String:
	return PLUGIN_NAME


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform != null and platform.get_os_name() == WINDOWS_OS_NAME


func _export_begin(features: PackedStringArray, _is_debug: bool, path: String, _flags: int) -> void:
	_active = false
	_failed = false
	_inputs = null
	_export_dir = ""
	if not features.has(WINDOWS_FEATURE) and not _platform_is_windows():
		return
	if PACK_EXTENSIONS.has(path.get_extension().to_lower()):
		return
	_active = true
	_export_dir = export_dir_of(path)
	var inputs := ExportInputs.new()
	inputs.read_project(_scan_project())
	var unsafe := Staging.export_dir_error(_export_dir, inputs)
	if not unsafe.is_empty():
		# Nothing was staged, and <export dir>/Server and /Tryll are project files here: _fail must not delete them.
		_export_dir = ""
		_fail(unsafe)
		return
	inputs.manifest_exported = _manifest_exported(inputs.manifest_path)
	_inputs = inputs

	var report := Report.new()
	var error := Checks.run(inputs, report)
	if error.is_empty():
		Bake.prepare(inputs)
		error = Bake.bake(inputs, report)
	_publish(report)
	if not error.is_empty():
		_fail(error)


func _export_end() -> void:
	if not _active:
		return
	_active = false
	if _failed or _inputs == null:
		return
	var report := Report.new()
	var error := Staging.stage(_inputs, _export_dir, report)
	_publish(report)
	if not error.is_empty():
		_fail(error)
	_inputs = null


## The absolute export folder of the export target [param path]: a [code]res://[/code] path is globalised and a
## relative path is taken relative to the project folder (forward slashes).
static func export_dir_of(path: String) -> String:
	var target := path
	if target.begins_with("res://") or target.begins_with("user://"):
		target = ProjectSettings.globalize_path(target)
	elif not (target.begins_with("/") or (target.length() >= 2 and target[1] == ":")):
		target = TryllPathUtil.project_root().path_join(target)
	return TryllPathUtil.clean(target).get_base_dir()


func _platform_is_windows() -> bool:
	var platform := get_export_platform()
	return platform != null and platform.get_os_name() == WINDOWS_OS_NAME


## The project's manifests, workflows and voice profiles ([code]res://[/code] paths), found on disk by
## [code]scan_project[/code] of [code]tryll_export_checks.gd[/code]: the script class of each [code].tres[/code] and [code].res[/code] resource. The
## storage root is not entered. The editor's file system is not used: [EditorFileSystemDirectory] reports the
## class a script declares, not the script class of a resource file.
static func scan_project_resources() -> Dictionary:
	var storage := TryllSettings.resolve_storage_root()
	return Checks.scan_project(TryllPathUtil.project_root(), "res://", PackedStringArray([storage]))


func _scan_project() -> Dictionary:
	return scan_project_resources()


func _manifest_exported(manifest_path: String) -> bool:
	if manifest_path != ExportInputs.MANIFEST_PATH:
		return false
	var preset := get_export_preset()
	if preset == null:
		return true
	# A file without its own mode inherits its folder's; the manifest sits directly under res://.
	var inherited := int(preset.get_file_export_mode("res://"))
	return Checks.is_resource_exported(int(preset.get_export_filter()), preset.has_export_file(manifest_path),
		int(preset.get_file_export_mode(manifest_path, inherited)), preset.get_include_filter(), preset.get_exclude_filter(),
		manifest_path)


# Prints the report's lines and adds them to the export's message list.
func _publish(report: Report) -> void:
	for entry: Dictionary in report.entries:
		var text := str(entry["text"])
		match int(entry["level"]):
			Report.Level.WARNING:
				push_warning(text)
				_add_message(MESSAGE_WARNING, text)
			Report.Level.ERROR:
				push_error(text)
				_add_message(MESSAGE_WARNING, text)
			Report.Level.INFO:
				print(text)
				_add_message(MESSAGE_INFO, text)
			_:
				print(text)


func _fail(message: String) -> void:
	_failed = true
	report_failure(message, _export_dir, OS.get_cmdline_args(), _add_message, _set_failure_exit_code)
	if DisplayServer.get_name() == "headless" or context == null:
		return
	var prompts: Object = context.call(&"get_service", PROMPTS_SERVICE)
	if prompts != null and prompts.has_method(&"notify"):
		Callable(prompts, &"notify").call_deferred(FAILURE_TITLE, message)


func _add_message(type: int, text: String) -> void:
	var platform := get_export_platform()
	if platform != null and platform.has_method(&"add_message"):
		platform.call(&"add_message", type, PLUGIN_NAME, text)


## Fails the export for a step that returned [param message]: prints it as an error, adds it to the export as an
## [constant MESSAGE_ERROR] message through [param add_message] ([code](type: int, text: String)[/code]; the
## export dialog then reads "Failed."), deletes [code]<export_dir>/Server[/code] and
## [code]<export_dir>/Tryll[/code] (unless [param export_dir] is empty) and, on a command-line export
## ([param args]), calls [param set_exit_code] to make the editor exit with [constant FAILURE_EXIT_CODE].
static func report_failure(message: String, export_dir: String, args: PackedStringArray, add_message: Callable,
		set_exit_code: Callable) -> void:
	push_error(message)
	add_message.call(MESSAGE_ERROR, message)
	if not export_dir.is_empty():
		var cleanup := Report.new()
		Staging.delete_partial_staging(PackedStringArray([
			export_dir.path_join(Staging.BUILD_SERVER_DIR), export_dir.path_join(Staging.BUILD_STORAGE_DIR)]), cleanup)
		for line: String in cleanup.texts():
			push_warning(line)
	if is_command_line_export(args):
		set_exit_code.call()


## Whether the editor was started to export from the command line ([param args] are
## [method OS.get_cmdline_args]): it then quits once the export returns.
static func is_command_line_export(args: PackedStringArray) -> bool:
	for arg: String in args:
		if COMMAND_LINE_EXPORT_ARGS.has(arg):
			return true
	return false


# Godot ends a command-line export with SceneTree.quit(0) even when the export holds error messages. That call
# comes after the export callbacks return, in the same frame; a deferred quit runs after it, before the editor
# exits, and replaces the exit code.
func _set_failure_exit_code() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.quit.call_deferred(FAILURE_EXIT_CODE)
