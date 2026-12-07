# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Editor feature [code]dialog_lab/run[/code]: the headless Dialog Lab batch entry (spec 06 3.10, design 7.10).
##
## [code]plugin.gd[/code] calls [method on_user_args] once, deferred, with [code]OS.get_cmdline_user_args()[/code].
## When they hold [code]--tryll-lab-config <path>[/code] (or [code]-tryllLabConfig <path>[/code]) this feature runs
## [code]lab_batch.gd[/code] on the editor client and quits the editor with the batch's exit code:
## [codeblock]
## godot --headless --editor --path <project> -- --tryll-lab-config <run.json>
## [/codeblock]
## A watchdog ends a run that passes its safety limit (planned turns x turn timeout + 300 s) with exit code 2,
## so a CI job never hangs. The runner ([code]lab_runner.gd[/code]) and the persisted dock config
## ([code]lab_config.gd[/code]) of this folder are used by the Dialog Lab dock directly.

const LabBatch := preload("res://addons/tryll/editor/dialog_lab/run/lab_batch.gd")
const LabBatchSummary := preload("res://addons/tryll/editor/dialog_lab/io/lab_batch_summary.gd")

## Test seam: when valid, called with the exit code instead of quitting the editor.
var quit_override: Callable = Callable()

var _ctx: RefCounted = null
var _batch: RefCounted = null
var _tree: SceneTree = null
var _deadline_msec: int = -1
var _finished: bool = false


## Keeps the editor context for the batch's session.
func setup(ctx: RefCounted) -> void:
	_ctx = ctx


## Stops a batch still running and drops the context.
func teardown(_ctx_arg: RefCounted) -> void:
	_stop_watchdog()
	if _batch != null:
		_batch.call(&"stop")
	_batch = null
	_ctx = null


## Starts the headless batch when [param args] name a Dialog Lab config. Returns true when it did (the editor
## then quits once the run ends).
func on_user_args(args: PackedStringArray) -> bool:
	var found := LabBatch.config_path_from_args(args)
	if not bool(found.found):
		return false
	_run_batch(str(found.path))
	return true


## True while a batch started by [method on_user_args] has not finished.
func is_batch_running() -> bool:
	return _batch != null and not _finished


func _run_batch(config_path: String) -> void:
	_finished = false
	_tree = Engine.get_main_loop() as SceneTree
	if config_path.is_empty():
		printerr(LabBatchSummary.LOG_PREFIX + LabBatch.MISSING_PATH_MESSAGE)
		_finish(LabBatchSummary.EXIT_RUN_FAILED)
		return
	var batch := LabBatch.new(_ctx)
	_batch = batch
	_deadline_msec = -1
	if _tree != null and not _tree.process_frame.is_connected(_watch):
		_tree.process_frame.connect(_watch)
	var code: int = await batch.run_core(config_path)
	if _batch == batch:
		_finish(code)


# Belt and braces over the turn timeout: a batch job must never hang.
func _watch() -> void:
	if _finished or _batch == null:
		_stop_watchdog()
		return
	var limit := float(_batch.get(&"safety_timeout_seconds"))
	if _deadline_msec < 0 and limit > 0.0:
		_deadline_msec = Time.get_ticks_msec() + int(limit * 1000.0)
	if _deadline_msec >= 0 and Time.get_ticks_msec() > _deadline_msec:
		printerr(LabBatchSummary.LOG_PREFIX + LabBatch.safety_message(limit))
		_batch.call(&"stop")
		_finish(LabBatchSummary.EXIT_RUN_FAILED)


func _finish(code: int) -> void:
	if _finished:
		return
	_finished = true
	_stop_watchdog()
	if quit_override.is_valid():
		quit_override.call(code)
		return
	var tree := _tree if _tree != null else Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.quit(code)


func _stop_watchdog() -> void:
	if _tree != null and _tree.process_frame.is_connected(_watch):
		_tree.process_frame.disconnect(_watch)
