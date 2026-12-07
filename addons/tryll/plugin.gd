# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorPlugin
## The Tryll editor plugin: loads the editor features and hosts the feature registry.
##
## Tolerant on purpose: it names no Tryll type at file scope, so it still parses when the
## native library did not load, and then shows one clear error instead of a cascade of
## script errors. Every tool lives in [code]res://addons/tryll/editor/<area>/[/code] and
## exposes [code]feature.gd[/code]; the list below is fixed and a missing feature is
## skipped, so packages can land one by one.
##
## Feature contract (duck-typed; only [code]setup[/code] is required):
## [code]setup(ctx)[/code], [code]teardown(ctx)[/code], [code]build() -> bool[/code],
## [code]handles(object) -> bool[/code], [code]edit(object)[/code],
## [code]make_visible(visible)[/code], [code]on_user_args(args: PackedStringArray) -> bool[/code],
## [code]enable_plugin()[/code], [code]disable_plugin()[/code].
##
## Self-test: with the user argument [code]--tryll-selftest[/code] and
## [code]res://tests/framework/tryll_test_runner.gd[/code] present, the runner is started
## after every feature is set up and the editor quits with its exit code.
##
## Dialog Lab batch: with the user argument [code]--tryll-lab-config[/code] (or
## [code]-tryllLabConfig[/code]) the batch lives in [code]dialog_lab/run/feature.gd[/code], which
## quits the editor itself. When setup stops before that feature runs (native library missing,
## context or runner feature not loadable), this plugin prints the batch's error line
## [code][TryllDialogLab] Dialog Lab: ERROR, <reason> (exit 2)[/code] and quits with exit code 2,
## so a headless batch never idles forever.

const NATIVE_CLASS := &"TryllNativeRuntime"
const NATIVE_MISSING_MESSAGE := "Tryll: the native library did not load. Build tryll/clients/godot (cmake --preset template-debug) and restart the editor."
const CONTEXT_SCRIPT := "res://addons/tryll/editor/core/tryll_editor_context.gd"
const SETTINGS_SCRIPT := "res://addons/tryll/runtime/core/tryll_settings.gd"
const FEATURE_ROOT := "res://addons/tryll/editor/"
const FEATURE_FILE := "/feature.gd"
## Feature folders under FEATURE_ROOT, in setup order (teardown runs in reverse).
const FEATURES: PackedStringArray = [
	"core", "install", "session", "welcome", "settings", "inspector", "text", "graph",
	"turn_inspector", "models/view", "chat/view", "memory", "knowledge", "agent_log/view",
	"dialog_lab/run", "dialog_lab/view", "export",
]
const SELFTEST_ARG := "--tryll-selftest"
const SELFTEST_RUNNER := "res://tests/framework/tryll_test_runner.gd"
## Engine meta under which the self-test runner can also find the editor context.
const SELFTEST_CONTEXT_META := &"tryll_editor_context"
## User arguments that start a headless Dialog Lab batch (matched in any case; the first one
## also as [code]--tryll-lab-config=<path>[/code]). Same rule as LabBatch.config_path_from_args.
const LAB_CONFIG_ARGS: PackedStringArray = ["--tryll-lab-config", "-tryllLabConfig"]
## The feature that runs and finishes a Dialog Lab batch.
const LAB_RUN_FEATURE := "res://addons/tryll/editor/dialog_lab/run/feature.gd"
## Prefix of the batch's own lines (LabBatchSummary.LOG_PREFIX).
const LAB_LOG_PREFIX := "[TryllDialogLab] "
## Exit code of a batch that could not run (LabBatchSummary.EXIT_RUN_FAILED).
const LAB_EXIT_RUN_FAILED := 2
## Exit code of an editor self-test whose setup failed.
const SELFTEST_EXIT_SETUP_FAILED := 1
const AUTOLOAD_NAME := "TryllClient"
const AUTOLOAD_SCRIPT := "res://addons/tryll/runtime/client/tryll_client.gd"

var _ctx: RefCounted = null
var _features: Array[Object] = []
var _active_feature: Object = null
## Paths of the features whose setup(ctx) ran, as keys.
var _setup_paths: Dictionary = {}


func _enter_tree() -> void:
	if not ClassDB.class_exists(NATIVE_CLASS):
		push_error(NATIVE_MISSING_MESSAGE)
		_quit_failed_setup(NATIVE_MISSING_MESSAGE)
		return
	_define_settings()

	var context_script := load(CONTEXT_SCRIPT) as GDScript
	if context_script == null or not context_script.can_instantiate():
		push_error("Tryll: could not load %s; the editor tools are disabled." % CONTEXT_SCRIPT)
		_quit_failed_setup("could not load " + CONTEXT_SCRIPT)
		return
	_ctx = context_script.new(self)

	for entry: String in FEATURES:
		var path := FEATURE_ROOT + entry + FEATURE_FILE
		if not ResourceLoader.exists(path):
			continue
		var script := load(path) as Script
		if script == null or not script.can_instantiate():
			push_error("Tryll: could not load the editor feature %s." % path)
			continue
		var feature: Object = script.new()
		if feature == null:
			push_error("Tryll: could not create the editor feature %s." % path)
			continue
		if not feature.has_method(&"setup"):
			push_error("Tryll: the editor feature %s has no setup(ctx)." % path)
			_release_feature(feature)
			continue
		_features.append(feature)
		feature.call(&"setup", _ctx)
		_setup_paths[path] = true

	_after_setup.call_deferred()


func _exit_tree() -> void:
	if _ctx == null:
		return
	for i in range(_features.size() - 1, -1, -1):
		var feature := _features[i]
		if is_instance_valid(feature) and feature.has_method(&"teardown"):
			feature.call(&"teardown", _ctx)
	_ctx.call(&"dispose")
	for feature: Object in _features:
		_release_feature(feature)
	_features.clear()
	_setup_paths.clear()
	_active_feature = null
	if Engine.has_meta(SELFTEST_CONTEXT_META):
		Engine.remove_meta(SELFTEST_CONTEXT_META)
	_ctx = null


func _enable_plugin() -> void:
	if not ClassDB.class_exists(NATIVE_CLASS):
		push_error(NATIVE_MISSING_MESSAGE)
		return
	# The client autoload exists from the runtime client package on; until then there is
	# nothing to register.
	if ResourceLoader.exists(AUTOLOAD_SCRIPT) and not ProjectSettings.has_setting("autoload/" + AUTOLOAD_NAME):
		add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_SCRIPT)
	for feature: Object in _features:
		if is_instance_valid(feature) and feature.has_method(&"enable_plugin"):
			feature.call(&"enable_plugin")


func _disable_plugin() -> void:
	for feature: Object in _features:
		if is_instance_valid(feature) and feature.has_method(&"disable_plugin"):
			feature.call(&"disable_plugin")
	if ProjectSettings.has_setting("autoload/" + AUTOLOAD_NAME):
		remove_autoload_singleton(AUTOLOAD_NAME)


func _build() -> bool:
	var ok := true
	for feature: Object in _features:
		if is_instance_valid(feature) and feature.has_method(&"build"):
			if not bool(feature.call(&"build")):
				ok = false
	return ok


func _handles(object: Object) -> bool:
	return _feature_for(object) != null


func _edit(object: Object) -> void:
	if object == null:
		if _active_feature != null and is_instance_valid(_active_feature) and _active_feature.has_method(&"edit"):
			_active_feature.call(&"edit", null)
		return
	var feature := _feature_for(object)
	if feature == null:
		return
	_active_feature = feature
	if feature.has_method(&"edit"):
		feature.call(&"edit", object)


func _make_visible(visible: bool) -> void:
	if _active_feature != null and is_instance_valid(_active_feature) and _active_feature.has_method(&"make_visible"):
		_active_feature.call(&"make_visible", visible)


## Calls TryllSettings.define_all() when the runtime settings script exists, so every
## tryll/ project setting is registered with its default and property info.
func _define_settings() -> void:
	if not ResourceLoader.exists(SETTINGS_SCRIPT):
		return
	var script := load(SETTINGS_SCRIPT) as Script
	if script == null:
		push_error("Tryll: could not load %s." % SETTINGS_SCRIPT)
		return
	for method: Dictionary in script.get_script_method_list():
		if method.get("name", "") == "define_all":
			script.call(&"define_all")
			return
	push_error("Tryll: %s has no define_all()." % SETTINGS_SCRIPT)


func _after_setup() -> void:
	if _ctx == null:
		return
	var args := OS.get_cmdline_user_args()
	if _is_lab_batch(args) and not _setup_paths.has(LAB_RUN_FEATURE):
		_quit_failed_setup("the Dialog Lab runner feature did not load")
		return
	for feature: Object in _features:
		if is_instance_valid(feature) and feature.has_method(&"on_user_args"):
			feature.call(&"on_user_args", args)
	if SELFTEST_ARG in args and ResourceLoader.exists(SELFTEST_RUNNER):
		_run_selftest(args)


## Quits a headless run whose setup failed instead of letting it idle: an editor self-test
## with exit code 1 (so the editor tier fails fast instead of hanging until the runner's
## timeout), a Dialog Lab batch with exit code 2 after the batch's error line naming
## [param reason]. An interactive editor keeps running.
func _quit_failed_setup(reason: String) -> void:
	var args := OS.get_cmdline_user_args()
	var code := _failed_setup_exit_code(args, ResourceLoader.exists(SELFTEST_RUNNER))
	if code == LAB_EXIT_RUN_FAILED:
		print(_lab_setup_error_line(reason))
	if code != 0:
		get_tree().quit.call_deferred(code)


## The exit code a run with the user arguments [param args] quits with when setup failed:
## SELFTEST_EXIT_SETUP_FAILED for a self-test whose runner exists ([param selftest_runner_exists]),
## else LAB_EXIT_RUN_FAILED for a Dialog Lab batch, else 0 (keep running).
static func _failed_setup_exit_code(args: PackedStringArray, selftest_runner_exists: bool) -> int:
	if SELFTEST_ARG in args and selftest_runner_exists:
		return SELFTEST_EXIT_SETUP_FAILED
	if _is_lab_batch(args):
		return LAB_EXIT_RUN_FAILED
	return 0


## The Dialog Lab batch line printed when setup failed for [param reason] (the format of
## LabBatchSummary's error line).
static func _lab_setup_error_line(reason: String) -> String:
	return LAB_LOG_PREFIX + "Dialog Lab: ERROR, %s (exit %d)" % [reason, LAB_EXIT_RUN_FAILED]


## True when the user args start a headless Dialog Lab batch (same rule as
## LabBatch.config_path_from_args). LabBatch is not preloaded, so this script still parses
## when the lab scripts are broken.
static func _is_lab_batch(args: PackedStringArray) -> bool:
	var assign_prefix := LAB_CONFIG_ARGS[0].to_lower() + "="
	for arg: String in args:
		var lower := arg.to_lower()
		if lower.begins_with(assign_prefix):
			return true
		for option: String in LAB_CONFIG_ARGS:
			if lower == option.to_lower():
				return true
	return false


## Runs the editor-tier tests: the runner's run(user_args) may await and returns the exit
## code. The runner gets the context through an `editor_context` property (when it has
## one) and through the Engine meta SELFTEST_CONTEXT_META.
func _run_selftest(args: PackedStringArray) -> void:
	var script := load(SELFTEST_RUNNER) as Script
	if script == null or not script.can_instantiate():
		push_error("Tryll: could not load %s." % SELFTEST_RUNNER)
		get_tree().quit(1)
		return
	var runner: Object = script.new()
	if runner is Node:
		add_child(runner as Node)
	if &"editor_context" in runner:
		runner.set(&"editor_context", _ctx)
	Engine.set_meta(SELFTEST_CONTEXT_META, _ctx)
	var code := 1
	if runner.has_method(&"run"):
		code = int(await runner.call(&"run", args))
	else:
		push_error("Tryll: %s has no run(user_args)." % SELFTEST_RUNNER)
	if is_instance_valid(runner):
		_release_feature(runner)
	get_tree().quit(code)


func _feature_for(object: Object) -> Object:
	if object == null:
		return null
	for feature: Object in _features:
		if is_instance_valid(feature) and feature.has_method(&"handles") and bool(feature.call(&"handles", object)):
			return feature
	return null


## Frees a feature or runner that is a plain Object or Node; RefCounted ones free themselves.
func _release_feature(object: Object) -> void:
	if object == null or not is_instance_valid(object) or object is RefCounted:
		return
	if object is Node:
		(object as Node).queue_free()
	else:
		object.free()
