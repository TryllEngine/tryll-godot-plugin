# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The headless Dialog Lab for CI (spec 06 3.10): one agent from a workflow against a Dialog Script or Suite
## for N seeds, judged against the config's thresholds.
##
## [codeblock]
## godot --headless --editor --path <project> -- --tryll-lab-config <run.json>
## [/codeblock]
## ([code]-tryllLabConfig <path>[/code] is accepted too.) The editor plugin's [code]dialog_lab/run/feature.gd[/code]
## starts [method run_core] from [code]on_user_args[/code] and quits the editor with its exit code: 0 every
## threshold met, 1 a threshold missed, 2 the run failed. The run writes [code]<run_id>.jsonl[/code] (the Dialog
## Lab export) and [code]<run_id>.summary.json[/code] into the config's [code]output_dir[/code] (a relative folder is
## under the project folder); a run that cannot start writes [code]failed.summary.json[/code] there once the
## config parsed. Every line goes to stdout with the [code][TryllDialogLab] [/code] prefix.
## [br][br]
## Asset paths in the config are [code]res://[/code] paths. Godot has one set of Tryll settings (the project
## settings), so the config's [code]settings[/code] key is read but ignored; live tools never run headless.
## [member safety_timeout_seconds] is set once the plan is known ([code]steps x seeds x turn_timeout_s + 300[/code]
## when a turn timeout is set) so the caller can end a run that hangs anyway.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabRunValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_run_validation.gd")
const LabBatchConfig := preload("res://addons/tryll/editor/dialog_lab/io/lab_batch_config.gd")
const LabBatchSummary := preload("res://addons/tryll/editor/dialog_lab/io/lab_batch_summary.gd")
const LabExport := preload("res://addons/tryll/editor/dialog_lab/io/lab_export.gd")
const Runner := preload("res://addons/tryll/editor/dialog_lab/run/lab_runner.gd")
const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")

## The Godot user argument that names the config.
const CONFIG_ARG := "--tryll-lab-config"
## The Unity spelling of the argument, accepted for parity.
const UNITY_CONFIG_ARG := "-tryllLabConfig"
## Logged when the argument has no path.
const MISSING_PATH_MESSAGE := "Pass the run config with --tryll-lab-config <path>."
## Extra seconds of the safety limit on top of the planned turns.
const SAFETY_MARGIN_SECONDS := 300.0
## Error of a session that failed without a status text.
const SESSION_FAILED := "Session failed"

## Seconds the whole run may take, set once the plan is known; 0 = no limit (no turn timeout).
var safety_timeout_seconds: float = 0.0

## Receives every log line without the prefix ([code]func(line: String)[/code]); when not valid the lines are
## printed to stdout with [constant LabBatchSummary.LOG_PREFIX].
var log_sink: Callable = Callable()

## Test seam: when valid, called with no arguments instead of creating an editor session; returns the session
## object to use ([code]tryll_editor_session.gd[/code] shape: [code]start()[/code], [code]stop()[/code],
## [code]client[/code], [code]current_state[/code], [code]status_text[/code], the [code]state_changed[/code] and
## [code]session_ready[/code] signals).
var session_factory: Callable = Callable()

## The runner of the current run, or null (exposed so a caller can stop it).
var runner: RefCounted = null

var _ctx: Object = null


# Waits for the first of session_ready and an Error state.
class _ReadyWait:
	extends RefCounted
	signal done
	var finished: bool = false
	var error: String = ""

	func finish(reason: String) -> void:
		if finished:
			return
		finished = true
		error = reason
		done.emit()


## [param ctx] is the editor context (its [code]editor_client[/code] service creates the session), or null.
func _init(ctx: Object = null) -> void:
	_ctx = ctx


## Finds the config argument in [param args] (the user arguments): [code]{found: bool, path: String}[/code].
## [code]--tryll-lab-config <path>[/code], [code]--tryll-lab-config=<path>[/code] and [code]-tryllLabConfig <path>[/code]
## (any case) are accepted; found with an empty path means the argument had no value.
static func config_path_from_args(args: PackedStringArray) -> Dictionary:
	for i in args.size():
		var arg := args[i]
		var lower := arg.to_lower()
		if lower.begins_with(CONFIG_ARG + "="):
			return {"found": true, "path": arg.substr(CONFIG_ARG.length() + 1).strip_edges()}
		if lower == CONFIG_ARG or lower == UNITY_CONFIG_ARG.to_lower():
			var value := args[i + 1].strip_edges() if i + 1 < args.size() else ""
			if value.begins_with("-"):
				value = ""
			return {"found": true, "path": value}
	return {"found": false, "path": ""}


## The output folder of [param config] as an absolute path (forward slashes): [code]output_dir[/code] (default
## [code]Build/DialogLab[/code]); [code]res://[/code] and [code]user://[/code] paths are globalized and a relative one
## is under the project folder, not the editor's working folder.
static func output_directory(config: LabBatchConfig.Config) -> String:
	var dir := config.output_dir.strip_edges() if config != null else ""
	if dir.is_empty():
		dir = LabBatchConfig.DEFAULT_OUTPUT_DIR
	dir = dir.replace("\\", "/")
	if dir.begins_with("res://") or dir.begins_with("user://"):
		dir = ProjectSettings.globalize_path(dir)
	elif not dir.is_absolute_path():
		dir = ProjectSettings.globalize_path("res://").path_join(dir)
	return dir.replace("\\", "/").simplify_path()


## The safety limit of a plan: [code]total_steps * repeats * turn_timeout + 300[/code] seconds, or 0 without a
## turn timeout.
static func safety_limit_seconds(total_steps: int, repeats: int, turn_timeout_seconds: float) -> float:
	if turn_timeout_seconds <= 0.0:
		return 0.0
	return float(total_steps * repeats) * turn_timeout_seconds + SAFETY_MARGIN_SECONDS


## The last log line of a run that passed its safety limit.
static func safety_message(seconds: float) -> String:
	return "Dialog Lab: ERROR, the run passed its %d s safety limit (exit %d)" % [roundi(seconds),
			LabBatchSummary.EXIT_RUN_FAILED]


## Config to snapshot (spec 06 3.10 flow): the agent name defaults to the workflow's asset name, the variables
## are typed against the workflow, and the same pre-run checks as the dock run. Returns
## [code]{ok: bool, snapshot: RunSnapshot or null, error: String}[/code].
static func prepare(config: LabBatchConfig.Config, workflow: TryllWorkflow, source: Resource) -> Dictionary:
	if config.agent_name.is_empty():
		config.agent_name = LabData.asset_name(workflow)
	var resolved := LabRunValidation.resolve_dialogues(source)
	if not bool(resolved.ok):
		return _not_prepared("dialogues: %s" % resolved.error)
	var built: Dictionary = config.try_build_overrides(workflow.variables)
	if not bool(built.ok):
		return _not_prepared(str(built.error))
	var scripts: Array = resolved.scripts
	var script_data: Array = []
	for script: TryllDialogScript in scripts:
		script_data.append(LabData.ScriptData.from_asset(script))
	var error := LabRunValidation.try_validate_scripts(script_data)
	if not error.is_empty():
		return _not_prepared(error)
	var variant := LabData.ExperimentVariant.labelled(config.agent_name)
	variant.model_override = config.model
	var agent := LabRunValidation.RunAgent.make(config.agent_name, workflow, config.maintain_dialogue_history)
	error = LabRunValidation.try_validate_variant(variant, agent, script_data)
	if not error.is_empty():
		return _not_prepared(error)
	var snapshot := LabData.RunSnapshot.capture_from_spec(Runner.SETTINGS_ASSET_NAME, {
		"workflow": workflow,
		"name": config.agent_name,
		"variable_overrides": built.overrides,
		"maintain_dialogue_history": config.maintain_dialogue_history,
		"model": config.model,
	}, scripts, config.seeds, config.base_seed)
	return {"ok": true, "snapshot": snapshot, "error": ""}


## Everything but the process exit: reads and parses [param config_path], loads the assets, runs, writes the
## results and logs the verdict. Awaitable; returns the exit code. Every failure is exit code 2 with a logged
## reason (and [code]failed.summary.json[/code] once the config parsed).
func run_core(config_path: String) -> int:
	safety_timeout_seconds = 0.0
	if config_path.strip_edges().is_empty():
		return _fail(null, MISSING_PATH_MESSAGE)
	if not FileAccess.file_exists(config_path):
		return _fail(null, "Cannot read config '%s': %s" % [config_path, error_string(ERR_FILE_NOT_FOUND)])
	var file := FileAccess.open(config_path, FileAccess.READ)
	if file == null:
		return _fail(null, "Cannot read config '%s': %s" % [config_path, error_string(FileAccess.get_open_error())])
	var text := file.get_buffer(file.get_length()).get_string_from_utf8()
	file.close()
	var parsed := LabBatchConfig.try_parse(text)
	if not bool(parsed.ok):
		return _fail(null, "%s: %s" % [config_path, parsed.error])
	var config: LabBatchConfig.Config = parsed.config

	var workflow: TryllWorkflow = null
	if ResourceLoader.exists(config.workflow):
		workflow = ResourceLoader.load(config.workflow) as TryllWorkflow
	if workflow == null:
		return _fail(config, "agent.workflow: no Tryll Workflow asset at '%s'." % config.workflow)
	var source: Resource = ResourceLoader.load(config.dialogues) if ResourceLoader.exists(config.dialogues) else null
	if source == null:
		return _fail(config, "dialogues: no asset at '%s'." % config.dialogues)
	var code: int = await run_loaded(config, workflow, source)
	return code


## The run itself, from loaded assets (tests call this with in-memory ones). Awaitable; returns the exit code.
func run_loaded(config: LabBatchConfig.Config, workflow: TryllWorkflow, source: Resource) -> int:
	var prepared := prepare(config, workflow, source)
	if not bool(prepared.ok):
		return _fail(config, str(prepared.error))
	var snapshot: LabData.RunSnapshot = prepared.snapshot
	safety_timeout_seconds = safety_limit_seconds(snapshot.total_steps(), snapshot.repeats, config.turn_timeout_seconds)
	_log("Running %d generated turns: %d dialogue(s) x %d seed(s), agent '%s'." % [
		snapshot.planned_generated_turns(), snapshot.dialogues.size(), snapshot.repeats, config.agent_name])

	var session: Object = _new_session()
	if session == null:
		return _fail(config, Session.ERROR_NO_CLIENT)
	var wait := _ReadyWait.new()
	var on_ready := func() -> void: wait.finish("")
	var on_state := func(state: int, status: String) -> void:
		if state == Session.State.ERROR:
			wait.finish(status if not status.is_empty() else SESSION_FAILED)
		elif not status.is_empty():
			_log(status)
	session.connect(&"session_ready", on_ready)
	session.connect(&"state_changed", on_state)
	session.call(&"start")
	if not wait.finished:
		await wait.done
	if not wait.error.is_empty():
		_disconnect_session(session, on_ready, on_state)
		session.call(&"stop")
		return _fail(config, wait.error)

	var run_runner := Runner.new()
	runner = run_runner
	run_runner.turn_timeout_seconds = config.turn_timeout_seconds
	run_runner.progress.connect(func(done: int, total: int) -> void:
		if done == total or done % 10 == 0:
			_log("%d/%d turns" % [done, total]))
	var result: LabData.RunResult = await run_runner.run(session.get(&"client") as Object, snapshot)
	runner = null
	_disconnect_session(session, on_ready, on_state)
	session.call(&"stop")

	var summary := LabBatchSummary.build(result, config)
	var dir := output_directory(config)
	var write_error := _write_results(dir, snapshot.run_id, result, summary.json)
	if not write_error.is_empty():
		return _fail(null, "Cannot write results to '%s': %s" % [dir, write_error])
	_log("Results: %s.jsonl / .summary.json" % dir.path_join(snapshot.run_id))
	for line: String in summary.lines:
		_log(line)
	return summary.exit_code


## Stops a run in progress (its turns end as Cancelled and the run as Stopped).
func stop() -> void:
	if runner != null:
		runner.call(&"stop")


func _new_session() -> Object:
	if session_factory.is_valid():
		return session_factory.call() as Object
	var host: Object = _ctx.call(&"get_service", "editor_client") as Object if _ctx != null else null
	if host != null and host.has_method(&"new_session"):
		return host.call(&"new_session", true) as Object
	return Session.new(_ctx as RefCounted, true)


static func _disconnect_session(session: Object, on_ready: Callable, on_state: Callable) -> void:
	if session.is_connected(&"session_ready", on_ready):
		session.disconnect(&"session_ready", on_ready)
	if session.is_connected(&"state_changed", on_state):
		session.disconnect(&"state_changed", on_state)


# Writes <run_id>.jsonl and <run_id>.summary.json (UTF-8, no BOM). Returns "" or the error text.
static func _write_results(dir: String, run_id: String, result: LabData.RunResult, summary_json: String) -> String:
	var made := DirAccess.make_dir_recursive_absolute(dir)
	if made != OK:
		return error_string(made)
	var err := LabExport.write_file(result, dir.path_join(run_id + ".jsonl"))
	if err != OK:
		return error_string(err)
	return _write_text(dir.path_join(run_id + ".summary.json"), summary_json)


static func _write_text(path: String, text: String) -> String:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return error_string(FileAccess.get_open_error())
	file.store_string(text)
	file.close()
	return ""


# A run that never produced results: logs the verdict and, when the config parsed, writes failed.summary.json.
func _fail(config: LabBatchConfig.Config, reason: String) -> int:
	var summary := LabBatchSummary.build(null, config if config != null else LabBatchConfig.Config.new(), reason)
	if config != null:
		var dir := output_directory(config)
		if DirAccess.make_dir_recursive_absolute(dir) == OK:
			# A failed write leaves the log line below as the only record, as in Unity.
			_write_text(dir.path_join(LabBatchSummary.FAILED_SUMMARY_FILE), summary.json)
	for line: String in summary.lines:
		_log(line)
	return summary.exit_code


func _log(line: String) -> void:
	if log_sink.is_valid():
		log_sink.call(line)
	else:
		print(LabBatchSummary.LOG_PREFIX + line)


static func _not_prepared(error: String) -> Dictionary:
	return {"ok": false, "snapshot": null, "error": error}
