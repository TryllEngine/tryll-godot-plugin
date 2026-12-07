# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Makes sure every registered model is on disk before the game runs or an editor dock creates an agent: the editor
## service [code]model_guard[/code] (spec 04 section 17, Unity [code]TryllPlayModeModelGuard[/code], design 7.6).
##
## [method ensure_registered_models_ready] connects the editor client (launching the server and creating the session
## when no session is ready yet), lists the server's models and compares them with the project's
## [code]res://tryll_model_manifest.tres[/code]: every entry registered Experimental or Production that the server
## reports Absent is downloaded behind a cancelable progress dialog. It returns [code]{success, error}[/code]:
## [code]{true, null}[/code] when every model is ready, [code]{false, null}[/code] when the user cancelled, and
## [code]{false, "<message>"}[/code] on an error.
## [br][br]
## Run hook: Godot calls [method EditorPlugin._build] before every run (Run Project, Run Current Scene, Run Specific
## Scene) and a false return aborts the run. [method on_build] cannot wait, so when the models are not verified yet it
## returns false at once, runs the check, and on success runs the game again with
## [method EditorInterface.play_main_scene] (or [method EditorInterface.play_current_scene] when the project has no
## main scene; [code]_build()[/code] does not say which button was pressed). The result is remembered until
## [method invalidate] (call it after a manifest edit or a model deletion) or the next plugin reload. Turning off
## [code]tryll/editor/run_model_guard[/code] lets every run through unchecked.
## [br][br]
## Exports: Godot 4 calls [code]_build()[/code] from its run commands; the export paths do not call it (that is why
## the C# tools build inside their own export plugin). Should an export ever call it, the hook lets the call
## through while an export runs (an [code]--export-*[/code] command line or a visible export dialog), so a blocked
## export can never start a game.

const Dialog := preload("res://addons/tryll/editor/session/tryll_download_progress_dialog.gd")
const UiContract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const ConnectionPolicy := preload("res://addons/tryll/editor/core/tryll_editor_connection_policy.gd")

## Error when the editor client cannot be created.
const ERROR_NO_CLIENT := "Failed to create TryllClient."
## Error when the connect failed before the session existed.
const ERROR_CONNECT_FAILED := "Failed to connect to the Tryll server."
## Prefix of a failed server launch.
const LAUNCH_FAILED_PREFIX := "Server launch failed: "
## Prefix of a failed session creation.
const CREATE_SESSION_FAILED_PREFIX := "CreateSession failed: "
## Prefix of a failed model list.
const LIST_FAILED_PREFIX := "ListModels failed: "
## Error of a model list that never answered.
const LIST_TIMEOUT_MESSAGE := "ListModels timed out waiting for the server."
## Error of a model list whose connection dropped.
const LIST_DROPPED_MESSAGE := "Connection dropped"
## Head of the non-downloadable error; one [code]  • <name>[/code] line per model follows.
const NON_DOWNLOADABLE_HEAD := "The following registered models are missing and have no download source (no HuggingFace repo configured):\n\n"
## Tail of the non-downloadable error.
const NON_DOWNLOADABLE_TAIL := "\n\nProvide them via a local path or update the catalog."
## Progress caption ([code]%d[/code] = models still downloading).
const DOWNLOADING_TEXT := "Downloading %d required model(s)…"
## Error when the connection dropped during the downloads.
const DOWNLOAD_DROPPED_MESSAGE := "Connection dropped while downloading required models."
## Head of the failed-download error; one [code]<name>: <error>[/code] line per model follows.
const DOWNLOAD_FAILED_HEAD := "Failed to download:\n\n"
## Toast when the check passed and the game is started again.
const READY_TOAST := "Models ready — starting the game."
## Log prefix when the licence blocked the run (the licence gate already opened Welcome).
const LICENCE_BLOCKED_PREFIX := "The game was not started. "
## Title of the dialog of a failed check before a run.
const RUN_FAILED_TITLE := "Tryll — cannot run the game"
## Seconds the model list may take.
const LIST_TIMEOUT_SECONDS := 60.0
## Seconds between progress updates while downloading.
const POLL_SECONDS := 0.1
## Project setting that names the main scene.
const MAIN_SCENE_SETTING := "application/run/main_scene"
## Command-line options of a headless export.
const EXPORT_ARGS: PackedStringArray = ["--export-release", "--export-debug", "--export-pack", "--export-patch"]
## Class of the editor's export dialog.
const EXPORT_DIALOG_CLASS := "ProjectExportDialog"

## The editor client host ([code]tryll_editor_client_host.gd[/code]).
var host: RefCounted = null

## The editor context (for the [code]prompts[/code] service), or null.
var ctx: RefCounted = null

## Seconds the model list may take before [constant LIST_TIMEOUT_MESSAGE] (tests shorten it).
var list_timeout_seconds: float = LIST_TIMEOUT_SECONDS

## Test seam: when not null, used instead of the host's editor client (duck-typed like [TryllClientNode]).
var debug_client_override: Object = null

## Test seam: when valid, returns the manifest to check (a [TryllModelManifest] or null) instead of the project file.
var debug_manifest_provider: Callable = Callable()

## Test seam: when valid, replaces [method TryllServerLauncher.try_launch] (no arguments, may await, returns a
## [TryllReply]).
var debug_launch_override: Callable = Callable()

## Test seam: when valid, called with [code]"main"[/code] or [code]"current"[/code] instead of starting the game.
var debug_run_game: Callable = Callable()

## Test seam: when not null, [method on_build] treats an export as running ([code]true[/code]) or not
## ([code]false[/code]) instead of looking at the editor.
var debug_export_running: Variant = null

var _verified_ready: bool = false
var _resume_pending: bool = false
var _running: bool = false
var _cancel_requested: bool = false
var _disposed: bool = false
var _dialog: Dialog = null
# The check that runs now: later callers wait for its result instead of starting a second download loop, so there is
# one progress dialog and one cancel flag per real check.
var _in_flight: _Race = null


## [param client_host] provides the editor client; [param context] the editor context.
func _init(client_host: RefCounted = null, context: RefCounted = null) -> void:
	host = client_host
	ctx = context


## The next run checks the models again. Call it after a manifest edit or a model deletion.
func invalidate() -> void:
	_verified_ready = false


## True once a check passed and nothing invalidated it.
func is_verified() -> bool:
	return _verified_ready


## True while a check started by [method on_build] runs.
func is_running() -> bool:
	return _running


## The progress dialog while downloads run, else null (tests).
func get_progress_dialog() -> Dialog:
	return _dialog if _dialog != null and is_instance_valid(_dialog) else null


## Cancels the downloads of the running check: it returns [code]{false, null}[/code]. The server keeps downloading.
func cancel() -> void:
	_cancel_requested = true


## The run hook ([method EditorPlugin._build] through the session feature). True lets the run go ahead: the guard is
## off, the models were verified, this is the run the guard itself started, or an export runs. Otherwise it starts
## the check and returns false; the game is started again when the check passes. A disposed guard (plugin unloaded)
## lets every run through and starts nothing.
func on_build() -> bool:
	if _disposed:
		return true
	if _resume_pending:
		_resume_pending = false
		return true
	if not TryllSettings.run_model_guard():
		return true
	if _verified_ready:
		return true
	if _export_running():
		return true
	if _running:
		# A check already runs and starts the game when it passes.
		return false
	_run_guard_then_resume()
	return false


## Connects the editor client and makes sure every registered model is downloaded. Returns
## [code]{success: bool, error: Variant}[/code]: [code]{true, null}[/code] ready, [code]{false, null}[/code] the user
## cancelled, [code]{false, String}[/code] an error. Awaitable. A call made while a check runs (two docks, or a dock
## and a run) waits for that check and gets a copy of its result; [method cancel] and [method dispose] end it for every
## waiter. A disposed guard returns [code]{false, null}[/code].
func ensure_registered_models_ready() -> Dictionary:
	if _in_flight != null:
		var shared: Variant = await _in_flight.wait()
		return (shared as Dictionary).duplicate()
	if _disposed:
		return _result(false, null)
	var race := _Race.new()
	_in_flight = race
	var result: Dictionary = await _ensure_impl()
	_in_flight = null
	race.resolve(result)
	return result


func _ensure_impl() -> Dictionary:
	var client := _client()
	if client == null:
		return _result(false, ERROR_NO_CLIENT)

	# A session that is already up owns its server: never launch again under it (the second launch could pick another
	# server and the caller would never leave the model check).
	if not bool(client.call(&"is_session_ready")):
		var launch: TryllReply = await _launch()
		if _disposed:
			return _result(false, null)
		if not launch.is_ok():
			return _result(false, launch_failure_message(launch.error.message if launch.error != null else ""))
		if TryllServerLauncher.actual_port > 0 and debug_client_override == null:
			client.set(&"server_port", TryllServerLauncher.actual_port)
		var session_error: TryllError = await _start_session(client)
		if _disposed:
			return _result(false, null)
		if not session_error.is_ok():
			return _result(false, CREATE_SESSION_FAILED_PREFIX + session_error.message)

	var manifest := _manifest()
	if manifest == null:
		# Nothing registered, nothing to ensure.
		return _result(true, null)

	var listed: Dictionary = await _list_models(client)
	if _disposed:
		return _result(false, null)
	var list_error: TryllError = listed["error"]
	if not list_error.is_ok():
		return _result(false, LIST_FAILED_PREFIX + list_error.message)

	var by_name := {}
	for model: Variant in listed["models"]:
		if model is Dictionary:
			by_name[str((model as Dictionary).get("name", ""))] = model
	var missing := PackedStringArray()
	var non_downloadable := PackedStringArray()
	for entry: TryllModelManifestEntry in manifest.entries:
		if entry == null or entry.registration == TryllModelManifestEntry.REGISTRATION_NONE:
			continue
		if not by_name.has(entry.model_name):
			continue
		var info: Dictionary = by_name[entry.model_name]
		if int(info.get("status", -1)) != TryllEnums.MODEL_STATUS_ABSENT:
			continue
		if str(info.get("huggingface_repo", "")).is_empty():
			non_downloadable.append(entry.model_name)
		elif not missing.has(entry.model_name):
			missing.append(entry.model_name)

	if not non_downloadable.is_empty():
		return _result(false, non_downloadable_message(non_downloadable))
	if missing.is_empty():
		return _result(true, null)
	var downloaded: Dictionary = await _download_all_blocking(client, missing)
	return downloaded


## The message of a failed server launch: the licence text itself, else [code]Server launch failed: <error>[/code].
static func launch_failure_message(launch_error: String) -> String:
	if launch_error == UiContract.SERVER_NEEDS_LICENCE:
		return launch_error
	return LAUNCH_FAILED_PREFIX + launch_error


## The error for registered models that are missing and have no download source.
static func non_downloadable_message(names: PackedStringArray) -> String:
	var lines := PackedStringArray()
	for model_name: String in names:
		lines.append("  • " + model_name)
	return NON_DOWNLOADABLE_HEAD + "\n".join(lines) + NON_DOWNLOADABLE_TAIL


## The download progress fraction 0..1: finished models count 100 %, pending ones their last percent.
static func progress_fraction(total: int, pending: PackedStringArray, percent_by_name: Dictionary) -> float:
	if total <= 0:
		return 1.0
	var done := total - pending.size()
	var sum := float(done) * 100.0
	for model_name: String in pending:
		sum += float(percent_by_name.get(model_name, 0.0))
	return (sum / float(total)) / 100.0


## Plugin unload: closes a progress dialog that is still open and ends a running check as cancelled
## ([code]{false, null}[/code]) at its next step. A disposed guard never opens a dialog, notifies or starts the game
## again; nothing undoes the disposal.
func dispose() -> void:
	_disposed = true
	_cancel_requested = true
	_close_dialog()


## True once [method dispose] ran.
func is_disposed() -> bool:
	return _disposed


# -- Run hook -----------------------------------------------------------------


func _run_guard_then_resume() -> void:
	_running = true
	# Let the aborted run finish first: the game is never started from inside _build().
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.process_frame
	if _disposed:
		_running = false
		return
	var result: Dictionary = await ensure_registered_models_ready()
	_running = false
	if _disposed:
		return
	var error: Variant = result.get("error", null)
	if bool(result.get("success", false)):
		_verified_ready = true
		_resume_pending = true
		_toast(READY_TOAST)
		_run_game()
	elif error != null and str(error) == UiContract.SERVER_NEEDS_LICENCE:
		# The licence gate has already opened the Welcome window: no second dialog, and a licence wait is not a
		# failure (Unreal logs it at Log level).
		TryllLog.info(LICENCE_BLOCKED_PREFIX + str(error))
	elif error != null and not str(error).is_empty():
		await _notify(RUN_FAILED_TITLE, str(error))
	# Cancelled (error null): stay in the editor quietly.


func _run_game() -> void:
	var main_scene := str(ProjectSettings.get_setting(MAIN_SCENE_SETTING, "")).strip_edges()
	var kind := "main" if not main_scene.is_empty() else "current"
	if debug_run_game.is_valid():
		debug_run_game.call(kind)
		return
	if kind == "main":
		EditorInterface.play_main_scene()
	else:
		EditorInterface.play_current_scene()


func _export_running() -> bool:
	if debug_export_running != null:
		return bool(debug_export_running)
	for arg: String in OS.get_cmdline_args():
		if EXPORT_ARGS.has(arg):
			return true
	if not Engine.is_editor_hint():
		return false
	var base := EditorInterface.get_base_control()
	if base == null:
		return false
	for child: Node in base.get_children():
		if child is Window and child.get_class() == EXPORT_DIALOG_CLASS and (child as Window).visible:
			return true
	return false


func _toast(text: String) -> void:
	TryllLog.info(text)
	if not Engine.is_editor_hint():
		return
	var toaster := EditorInterface.get_editor_toaster()
	if toaster != null:
		toaster.push_toast(text, EditorToaster.SEVERITY_INFO)


func _notify(title: String, message: String) -> void:
	var prompts: Object = ctx.call(&"get_service", "prompts") as Object if ctx != null else null
	if prompts != null and prompts.has_method(&"notify"):
		await prompts.call(&"notify", title, message, "OK")
	else:
		TryllLog.error("%s: %s" % [title, message])


# -- Steps --------------------------------------------------------------------


func _client() -> Object:
	if debug_client_override != null:
		return debug_client_override if is_instance_valid(debug_client_override) else null
	if host != null and host.has_method(&"ensure_client"):
		return host.call(&"ensure_client") as Object
	return null


func _manifest() -> TryllModelManifest:
	if debug_manifest_provider.is_valid():
		return debug_manifest_provider.call() as TryllModelManifest
	if not ResourceLoader.exists(TryllModelManifest.RESOURCE_PATH):
		return null
	return ResourceLoader.load(TryllModelManifest.RESOURCE_PATH) as TryllModelManifest


func _launch() -> TryllReply:
	if debug_launch_override.is_valid():
		var replaced: Variant = await debug_launch_override.call()
		return replaced if replaced is TryllReply else TryllReply.fail(-1, "the launch override returned no reply")
	var reply: TryllReply = await TryllServerLauncher.try_launch()
	return reply


# Starts the session and waits for create_session_complete, raced against a connect that fails with no attempt left.
func _start_session(client: Object) -> TryllError:
	var race := _Race.new()
	var on_complete := func(err: TryllError) -> void:
		race.resolve(err if err != null else TryllError.make(-1, ""))
	var on_connection := func(is_connected: bool) -> void:
		if is_connected:
			return
		# The editor client tries the connect several times; only the last failure is final.
		if ConnectionPolicy.should_wait_for_owner_retry(true, bool(client.call(&"has_connect_retries_remaining"))):
			return
		race.resolve(TryllError.make(TryllErrorCode.CONNECTION_FAILED, ERROR_CONNECT_FAILED))
	client.connect(&"create_session_complete", on_complete)
	client.connect(&"connection_changed", on_connection)
	client.call(&"start_session")
	var result: Variant = await race.wait()
	if is_instance_valid(client):
		client.disconnect(&"create_session_complete", on_complete)
		client.disconnect(&"connection_changed", on_connection)
	return result as TryllError


# The model list raced against a dropped connection and the timeout. Returns {models: Array, error: TryllError}.
func _list_models(client: Object) -> Dictionary:
	var race := _Race.new()
	var on_connection := func(is_connected: bool) -> void:
		if not is_connected:
			race.resolve({"models": [], "error": TryllError.make(TryllErrorCode.CONNECTION_DROPPED, LIST_DROPPED_MESSAGE)})
	var on_error := func(err: TryllError) -> void:
		if err != null and (err.code == TryllErrorCode.CONNECTION_DROPPED or err.code == TryllErrorCode.CONNECTION_FAILED):
			race.resolve({"models": [], "error": err})
	client.connect(&"connection_changed", on_connection)
	client.connect(&"error", on_error)
	var tree := Engine.get_main_loop() as SceneTree
	var timer: SceneTreeTimer = null
	if tree != null and list_timeout_seconds > 0.0:
		timer = tree.create_timer(list_timeout_seconds, true, false, true)
		timer.timeout.connect(func() -> void:
			race.resolve({"models": [], "error": TryllError.make(TryllErrorCode.CONNECTION_FAILED, LIST_TIMEOUT_MESSAGE)}))
	_request_list(client, race)
	var result: Variant = await race.wait()
	if is_instance_valid(client):
		client.disconnect(&"connection_changed", on_connection)
		client.disconnect(&"error", on_error)
	return result as Dictionary


func _request_list(client: Object, race: _Race) -> void:
	var reply: Variant = await client.call(&"request_list_models")
	if not reply is TryllReply:
		race.resolve({"models": [], "error": TryllError.make(-1, TryllAsync.NO_OP_MESSAGE)})
		return
	var typed := reply as TryllReply
	if not typed.is_ok():
		race.resolve({"models": [], "error": typed.error if typed.error != null else TryllError.make(-1, "")})
		return
	race.resolve({"models": typed.value if typed.value is Array else [], "error": TryllError.ok()})


func _download_all_blocking(client: Object, missing: PackedStringArray) -> Dictionary:
	if _disposed:
		return _result(false, null)
	var total := missing.size()
	var tracker := _Downloads.new(missing)
	var on_progress := func(model_name: String, _bytes: int, _total: int, percent: float) -> void:
		tracker.progress(model_name, percent)
	var on_complete := func(model_name: String, success: bool, error_message: String) -> void:
		tracker.complete(model_name, success, error_message)
	var on_connection := func(is_connected: bool) -> void:
		if not is_connected:
			tracker.drop()
	client.connect(&"download_progress", on_progress)
	client.connect(&"download_complete", on_complete)
	client.connect(&"connection_changed", on_connection)
	_cancel_requested = false
	var cancelled := false
	_open_dialog()
	for model_name: String in missing:
		client.call(&"request_download_model", model_name)
	while not tracker.finished:
		var fraction := progress_fraction(total, tracker.pending, tracker.percent_by_name)
		if _dialog != null and is_instance_valid(_dialog):
			_dialog.set_progress(fraction, DOWNLOADING_TEXT % tracker.pending.size())
		if _cancel_requested or _disposed:
			cancelled = true
			break
		await _sleep(POLL_SECONDS)
	if is_instance_valid(client):
		client.disconnect(&"download_progress", on_progress)
		client.disconnect(&"download_complete", on_complete)
		client.disconnect(&"connection_changed", on_connection)
	_close_dialog()
	if cancelled:
		return _result(false, null)
	if tracker.dropped:
		return _result(false, DOWNLOAD_DROPPED_MESSAGE)
	if not tracker.failed.is_empty():
		return _result(false, DOWNLOAD_FAILED_HEAD + "\n".join(tracker.failed))
	return _result(true, null)


func _open_dialog() -> void:
	_close_dialog()
	_dialog = Dialog.new()
	_dialog.cancel_requested.connect(cancel)
	var parent: Node = null
	var scale := 1.0
	if Engine.is_editor_hint():
		parent = EditorInterface.get_base_control()
		scale = EditorInterface.get_editor_scale()
	if parent == null:
		var tree := Engine.get_main_loop() as SceneTree
		parent = tree.root if tree != null else null
	_dialog.open_under(parent, scale)


func _close_dialog() -> void:
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.close()
	_dialog = null


static func _result(success: bool, error: Variant) -> Dictionary:
	return {"success": success, "error": error}


static func _sleep(seconds: float) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	await tree.create_timer(seconds, true, false, true).timeout


# Delivers the first result once; wait() also returns a result that arrived before the caller waited.
class _Race:
	extends RefCounted

	signal finished(value: Variant)

	var done: bool = false
	var value: Variant = null

	func resolve(result: Variant) -> void:
		if done:
			return
		done = true
		value = result
		finished.emit(result)

	func wait() -> Variant:
		if done:
			return value
		var result: Variant = await finished
		return result


# Bookkeeping of one batch of downloads.
class _Downloads:
	extends RefCounted

	var pending: PackedStringArray = PackedStringArray()
	var percent_by_name: Dictionary = {}
	var failed: PackedStringArray = PackedStringArray()
	var dropped: bool = false
	var finished: bool = false

	func _init(names: PackedStringArray) -> void:
		pending = names.duplicate()
		finished = pending.is_empty()

	func progress(model_name: String, percent: float) -> void:
		if pending.has(model_name):
			percent_by_name[model_name] = percent

	func complete(model_name: String, success: bool, error_message: String) -> void:
		var index := pending.find(model_name)
		if index < 0:
			return
		pending.remove_at(index)
		percent_by_name.erase(model_name)
		if not success:
			failed.append("%s: %s" % [model_name, error_message])
		if pending.is_empty():
			finished = true

	func drop() -> void:
		dropped = true
		finished = true
