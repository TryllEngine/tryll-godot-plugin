# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## One dock's lease on the shared editor connection: launch the server, connect, create the session and (optionally)
## wait for the registered models (spec 05 0.7, Unity [code]TryllEditorSession[/code]).
##
## One instance per dock. Chat and Dialog Lab pass [code]require_registered_models = true[/code] (they create agents);
## Model Manager, Memory and Knowledge pass false, because they must work while registered models are missing.
## [codeblock]
## const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")
## var session := Session.new(ctx, true)
## session.state_changed.connect(_on_state)
## session.session_ready.connect(_on_ready)
## session.start()      # in on_dock_opened()
## session.stop()       # in on_dock_closed()
## [/codeblock]
## The services come from the editor context: [code]editor_client[/code] (the shared [TryllClientNode]),
## [code]server_restart[/code] (a settings-driven restart restarts every running session), [code]model_guard[/code]
## and [code]prompts[/code]. [method start] is a coroutine (it awaits the server launch); calling it without
## [code]await[/code] is fine, the state machine reports through [signal state_changed]. [method stop] never kills
## the server: it runs in managed mode and exits by itself when idle, and other docks may still use it.
## [br][br]
## Godot settings are the global [code]tryll/[/code] project settings, so there is no settings asset to assign.
## Instead [method start] refuses an invalid storage folder, and a dock whose game name or storage folder differs
## from the settings the shared session was created with gets the settings-mismatch error.

## Emitted whenever [member current_state] or [member status_text] changes.
signal state_changed(state: int, status_text: String)
## Emitted once per [method start] when the session is created (and, when [member requires_registered_models] is
## true, the registered models are on disk): from here the dock may create agents.
signal session_ready()

## Session states, in bring-up order.
enum State { IDLE, LAUNCHING_SERVER, CONNECTING, CONFIGURING, CHECKING_MODELS, READY, ERROR }

const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const UiContract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const ConnectionPolicy := preload("res://addons/tryll/editor/core/tryll_editor_connection_policy.gd")
const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")

## Status while the server is launched (also the owner detail of that state).
const STATUS_LAUNCHING := "Launching server…"
## Status while a lost connection waits for the client's next connect attempt.
const STATUS_WAITING_FOR_SERVER := "Waiting for server…"
## Status while the session is being created.
const STATUS_CONFIGURING_SESSION := "Configuring session…"
## Status while the registered-model guard runs.
const STATUS_CHECKING_MODELS := "Checking required models…"
## Error of a [method start] while a bring-up already runs.
const ERROR_ALREADY_STARTING := "Session already starting"
## Error when the editor client cannot be created.
const ERROR_NO_CLIENT := "Failed to create TryllClient"
## Error when the connection dropped and no connect attempt is left.
const ERROR_DISCONNECTED := "Disconnected"
## Error of a model check the user cancelled.
const ERROR_MODELS_CANCELLED := "Model download cancelled."
## Error when the shared session was created with other settings.
const ERROR_SETTINGS_MISMATCH := "Shared Tryll client is already configured with different session settings. Stop the other Tryll editor window (or wait for its idle disconnect) and retry."
## Prefix of a failed server launch.
const LAUNCH_FAILED_PREFIX := "Server launch failed: "
## Prefix of a failed session creation.
const CREATE_SESSION_FAILED_PREFIX := "CreateSession failed: "
## Title of the dialog of a failed server launch.
const LAUNCH_FAILED_TITLE := "Tryll — cannot start server"
## Window id of the Welcome window (opened when the server is not installed).
const WELCOME_ID := "welcome"
## The Welcome feature; the window is opened only when it exists.
const WELCOME_FEATURE_PATH := "res://addons/tryll/editor/welcome/feature.gd"

## Test seam (Unity [code]DebugInhibitLaunchForTests[/code]): when true, [method start] skips the launch and the
## connect and binds the shared client in Connecting, as [method debug_enter_connecting_for_tests] does.
static var debug_inhibit_launch_for_tests: bool = false

## Test seam: when valid, replaces [method TryllServerLauncher.try_launch]; called with no arguments, may await,
## returns a [TryllReply].
static var debug_launch_override: Callable = Callable()

## Test seam (spec 04 section 11 settings lookup): when not empty, [method find_settings] returns it. Set it before
## [method start].
static var debug_settings_override_for_tests: Dictionary = {}

## The editor context, or null (then only the test seams work).
var ctx: RefCounted = null

## True when [signal session_ready] waits for the run model guard.
var requires_registered_models: bool = true

## The current [enum State].
var current_state: int = State.IDLE

## Text of the current state (the error message in [constant State].ERROR).
var status_text: String = UiContract.STATUS_IDLE

## The shared editor client while a bring-up runs or the session is ready, else null.
var client: Object = null

## Owner phase for the status bar ([code]tryll_status_presentation.gd[/code] OwnerPhase).
var owner_phase: int = Status.OwnerPhase.IDLE

## Owner caption for the status bar, or [code]""[/code] when compose should use its default.
var owner_detail: String = ""

## True while this session holds one lease on the shared connection.
var holds_lease: bool:
	get:
		return _acquired

## The settings this session was started with ([code]{game_name, storage_data_folder}[/code]).
var settings: Dictionary = {}

var _acquired: bool = false
var _hooked: bool = false
var _hooked_client: Object = null
var _lease_host: RefCounted = null
var _generation: int = 0
var _session_ready_emitted: bool = false
var _create_session_requested: bool = false
var _restart_source: Object = null


## [param context] is the editor context ([code]ctx[/code] of a feature's setup). [param require_registered_models]:
## true for Chat and Dialog Lab, false for Model Manager, Memory and Knowledge.
func _init(context: RefCounted = null, require_registered_models: bool = true) -> void:
	ctx = context
	requires_registered_models = require_registered_models


## The settings a session is created with: [code]{game_name, storage_data_folder}[/code] from the project settings
## ([member debug_settings_override_for_tests] when set).
static func find_settings() -> Dictionary:
	if not debug_settings_override_for_tests.is_empty():
		return debug_settings_override_for_tests.duplicate()
	return {
		"game_name": TryllSettings.game_name(),
		"storage_data_folder": TryllSettings.storage_data_folder(),
	}


## The message of a failed server launch: the licence text itself (the licence gate already opened Welcome), else
## [code]Server launch failed: <error>[/code].
static func launch_failure_message(launch_error: String) -> String:
	if launch_error == UiContract.SERVER_NEEDS_LICENCE:
		return launch_error
	return LAUNCH_FAILED_PREFIX + launch_error


## Name of [param state] for logs and tests ([code]Idle[/code], [code]LaunchingServer[/code], ...).
static func state_name(state: int) -> String:
	match state:
		State.IDLE:
			return "Idle"
		State.LAUNCHING_SERVER:
			return "LaunchingServer"
		State.CONNECTING:
			return "Connecting"
		State.CONFIGURING:
			return "Configuring"
		State.CHECKING_MODELS:
			return "CheckingModels"
		State.READY:
			return "Ready"
		State.ERROR:
			return "Error"
	return str(state)


## True in [constant State].IDLE.
func is_idle() -> bool:
	return current_state == State.IDLE


## True in [constant State].READY.
func is_ready() -> bool:
	return current_state == State.READY


## Brings the session up: launch (or find) the server, take the editor client and one lease, connect, create the
## session and, when [member requires_registered_models] is true, run the registered-model guard. Works from Idle
## and Error; any other state fails with [constant ERROR_ALREADY_STARTING]. A coroutine; the outcome arrives through
## [signal state_changed] and [signal session_ready].
func start() -> void:
	if current_state != State.IDLE and current_state != State.ERROR:
		_fail(ERROR_ALREADY_STARTING)
		return
	settings = find_settings()
	var storage: Dictionary = TryllSettings.validate_storage_data_folder()
	if not bool(storage.get("ok", false)):
		_fail(str(storage.get("error", "")))
		return

	_generation += 1
	var generation := _generation
	_session_ready_emitted = false
	_create_session_requested = false
	# A retry from Error: drop the earlier attempt's client hooks (the lease stays) so no event of that attempt can
	# move the state while the launch is awaited. They are hooked again once the launch is back.
	_unhook_events()

	# A settings change restarts the server under every open dock: come back on the new one. Stays subscribed in
	# Error too, so a failed session recovers.
	_subscribe_restart()

	if debug_inhibit_launch_for_tests:
		var shared := _ensure_client()
		if shared != null:
			debug_enter_connecting_for_tests(shared)
		else:
			_fail(ERROR_NO_CLIENT)
		return

	_set_state(State.LAUNCHING_SERVER, STATUS_LAUNCHING)
	# Always launch: is_running() is also true for a hung idle-exit zombie, and the launcher reaps it.
	var reply: TryllReply = await _launch()
	if generation != _generation:
		return
	if not reply.is_ok():
		var err := reply.error.message if reply.error != null else ""
		if err == UiContract.SERVER_NEEDS_LICENCE:
			# The licence gate has already opened the Welcome window. No dialog: several docks can be blocked at
			# once. Retry works once the licence is accepted.
			_fail(err)
			return
		_fail(LAUNCH_FAILED_PREFIX + err)
		# err already carries the fix: build the server (development checkout) or download it (released addon).
		await _notify(LAUNCH_FAILED_TITLE, err)
		open_welcome_if_server_missing()
		return

	client = _ensure_client()
	if client == null:
		_fail(ERROR_NO_CLIENT)
		return

	# Already-configured shared client: create_session is one-shot and reports ok at once to every listener. Accept
	# that only with the same settings.
	if bool(client.call(&"is_session_ready")) and not _settings_match():
		_fail(ERROR_SETTINGS_MISMATCH)
		return

	# The launcher may have fallen back to a free port (a stranger held the known port): adopt the actual port
	# before connecting, or this dock would connect to the stale known port.
	if TryllServerLauncher.actual_port > 0:
		client.set(&"server_port", TryllServerLauncher.actual_port)
	_acquire_once(client)
	_hook_events()

	_set_state(State.CONNECTING, UiContract.STATUS_CONNECTING)
	if bool(client.call(&"is_connection_open")):
		_on_connection_changed(true)
	else:
		client.call(&"open_connection")


## Drops this dock's lease and goes back to Idle. Never kills the server (other docks may still use it; it exits by
## itself once idle). Every coroutine of an earlier [method start] is ignored from here.
func stop() -> void:
	_unsubscribe_restart()
	# Invalidate every in-flight continuation (launch, model guard).
	_generation += 1
	_session_ready_emitted = false
	_create_session_requested = false
	_unhook_events()
	if _acquired and client != null and is_instance_valid(client):
		_release(client)
	_acquired = false
	_lease_host = null
	client = null
	_set_state(State.IDLE, UiContract.STATUS_IDLE)


## Opens the Welcome window when the server is not installed for this addon version (not in headless runs, and
## only when the Welcome feature exists).
func open_welcome_if_server_missing() -> void:
	if ctx == null or DisplayServer.get_name() == "headless" or not ResourceLoader.exists(WELCOME_FEATURE_PATH):
		return
	if server_missing():
		ctx.call(&"open", WELCOME_ID)


## True when the server is not installed for this addon version: no bundled [code].Server/[/code] layout, no
## per-user install of the pinned version, and the addon names a server build (install state NotInstalled).
static func server_missing() -> bool:
	var pin := ServerPin.load_for_package() as ServerPin
	return Installer.state(pin) == Installer.InstallState.NOT_INSTALLED


## Test snapshot: [code]{state, state_name, status_text, owner_phase, owner_detail, holds_lease, has_client}[/code].
func debug_snapshot() -> Dictionary:
	return {
		"state": current_state,
		"state_name": state_name(current_state),
		"status_text": status_text,
		"owner_phase": owner_phase,
		"owner_detail": owner_detail,
		"holds_lease": _acquired,
		"has_client": client != null and is_instance_valid(client),
	}


## Binds [param shared] and enters Connecting without launching a server (Unity
## [code]DebugEnterConnectingForTests[/code]); tests then inject the client's signals.
func debug_enter_connecting_for_tests(shared: Object) -> void:
	client = shared
	_acquire_once(client)
	_hook_events()
	_set_state(State.CONNECTING, UiContract.STATUS_CONNECTING)


## Binds [param shared] and enters Configuring with the session already requested (Unity
## [code]DebugEnterConfiguringForTests[/code]); tests then inject [signal TryllClientNode.create_session_complete].
func debug_enter_configuring_for_tests(shared: Object) -> void:
	client = shared
	_acquire_once(client)
	_hook_events()
	_create_session_requested = true
	if settings.is_empty():
		settings = find_settings()
	_set_state(State.CONFIGURING, UiContract.STATUS_CONFIGURING)


# -- Event handlers -----------------------------------------------------------


func _on_connection_changed(is_connected: bool) -> void:
	if current_state == State.IDLE:
		return
	if not is_connected:
		if current_state == State.ERROR:
			return
		var starting := current_state == State.CONNECTING or current_state == State.LAUNCHING_SERVER
		var retries := client != null and is_instance_valid(client) and bool(client.call(&"has_connect_retries_remaining"))
		if ConnectionPolicy.should_wait_for_owner_retry(starting, retries):
			_set_state(State.CONNECTING, STATUS_WAITING_FOR_SERVER)
			return
		_fail(ERROR_DISCONNECTED)
		return

	# Only the session that is bringing the session up may ask for it or accept the immediate 'already configured'.
	if current_state != State.CONNECTING and current_state != State.CONFIGURING:
		return
	if _create_session_requested:
		return
	_create_session_requested = true

	_set_state(State.CONFIGURING, STATUS_CONFIGURING_SESSION)
	var manifest := TryllModelManifest.load_or_null()
	var engines: Array = []
	var placement: Array = []
	var hotwords: Array = []
	if manifest != null:
		engines = manifest.build_engine_declarations()
		placement = manifest.build_placement_hints()
		hotwords = manifest.build_hotword_hints()
	var host := _host()
	if host != null:
		host.call(&"note_session_settings", settings)
	client.call(&"create_session", engines, str(settings.get("game_name", "")), null, placement, hotwords)


func _on_create_session_complete(err: TryllError) -> void:
	var generation := _generation
	# Ignore completions for other sessions and stale starts: only accept one while this start configures or checks.
	if current_state != State.CONFIGURING and current_state != State.CHECKING_MODELS:
		return
	if not _create_session_requested:
		return

	if err == null or not err.is_ok():
		_fail(CREATE_SESSION_FAILED_PREFIX + (err.message if err != null else ""))
		return

	if client != null and is_instance_valid(client) and bool(client.call(&"is_session_ready")) and not _settings_match():
		_fail(ERROR_SETTINGS_MISMATCH)
		return

	# Make sure every registered (Production/Experimental) model is on disk before any agent is created, the same
	# treatment a run gets. Docks that create no agent skip it.
	if requires_registered_models:
		_set_state(State.CHECKING_MODELS, STATUS_CHECKING_MODELS)
		var guard := _service(&"model_guard")
		if guard != null and guard.has_method(&"ensure_registered_models_ready"):
			var result: Variant = await guard.call(&"ensure_registered_models_ready")
			if generation != _generation:
				return
			var outcome: Dictionary = result if result is Dictionary else {}
			if not bool(outcome.get("success", false)):
				var guard_error: Variant = outcome.get("error", null)
				var text := "" if guard_error == null else str(guard_error)
				_fail(ERROR_MODELS_CANCELLED if text.is_empty() else text)
				return

	if _session_ready_emitted:
		return
	_session_ready_emitted = true
	_set_state(State.READY, UiContract.STATUS_READY)
	session_ready.emit()


func _on_server_restarted() -> void:
	if current_state == State.IDLE:
		return
	stop()
	start()


# -- Internals ----------------------------------------------------------------


func _launch() -> TryllReply:
	if debug_launch_override.is_valid():
		var replaced: Variant = await debug_launch_override.call()
		return replaced if replaced is TryllReply else TryllReply.fail(-1, "the launch override returned no reply")
	var reply: TryllReply = await TryllServerLauncher.try_launch()
	return reply


func _ensure_client() -> Object:
	var host := _host()
	if host != null and host.has_method(&"ensure_client"):
		return host.call(&"ensure_client") as Object
	var instance := TryllClientNode.editor_instance
	if instance != null and is_instance_valid(instance) and not instance.is_inert():
		return instance
	return null


func _settings_match() -> bool:
	var host := _host()
	if host == null or not host.has_method(&"settings_match"):
		return true
	return bool(host.call(&"settings_match", settings))


func _acquire_once(shared: Object) -> void:
	if _acquired:
		return
	var host := _host()
	if host != null and host.has_method(&"acquire"):
		_acquired = bool(host.call(&"acquire", shared))
		_lease_host = host if _acquired else null
	else:
		_acquired = ConnectionPolicy.acquire_once(shared, false)


func _release(shared: Object) -> void:
	if _lease_host != null and _lease_host.has_method(&"release"):
		_lease_host.call(&"release", shared)
	elif shared.has_method(&"release_connection"):
		shared.call(&"release_connection")


func _hook_events() -> void:
	if _hooked or client == null or not is_instance_valid(client):
		return
	client.connect(&"connection_changed", _on_connection_changed)
	client.connect(&"create_session_complete", _on_create_session_complete)
	_hooked_client = client
	_hooked = true


func _unhook_events() -> void:
	if not _hooked:
		return
	if _hooked_client != null and is_instance_valid(_hooked_client):
		if _hooked_client.is_connected(&"connection_changed", _on_connection_changed):
			_hooked_client.disconnect(&"connection_changed", _on_connection_changed)
		if _hooked_client.is_connected(&"create_session_complete", _on_create_session_complete):
			_hooked_client.disconnect(&"create_session_complete", _on_create_session_complete)
	_hooked_client = null
	_hooked = false


func _subscribe_restart() -> void:
	_unsubscribe_restart()
	var restart := _service(&"server_restart")
	if restart == null or not restart.has_signal(&"restarted"):
		return
	restart.connect(&"restarted", _on_server_restarted)
	_restart_source = restart


func _unsubscribe_restart() -> void:
	if _restart_source != null and is_instance_valid(_restart_source) \
			and _restart_source.is_connected(&"restarted", _on_server_restarted):
		_restart_source.disconnect(&"restarted", _on_server_restarted)
	_restart_source = null


func _notify(title: String, message: String) -> void:
	var prompts := _service(&"prompts")
	if prompts != null and prompts.has_method(&"notify"):
		await prompts.call(&"notify", title, message, "OK")
	else:
		TryllLog.error("%s: %s" % [title, message])


func _host() -> Object:
	return _service(&"editor_client")


func _service(service_name: StringName) -> Object:
	if ctx == null:
		return null
	return ctx.call(&"get_service", String(service_name)) as Object


func _fail(reason: String) -> void:
	_set_state(State.ERROR, reason)


func _set_state(state: int, status: String) -> void:
	current_state = state
	status_text = status
	_map_owner_phase(state, status)
	state_changed.emit(state, status)


func _map_owner_phase(state: int, status: String) -> void:
	match state:
		State.IDLE:
			owner_phase = Status.OwnerPhase.IDLE
			owner_detail = ""
		State.LAUNCHING_SERVER:
			owner_phase = Status.OwnerPhase.CONNECTING
			owner_detail = STATUS_LAUNCHING
		State.CONNECTING:
			owner_phase = Status.OwnerPhase.CONNECTING
			owner_detail = "" if status.is_empty() or status == UiContract.STATUS_CONNECTING else status
		State.CONFIGURING:
			owner_phase = Status.OwnerPhase.CONFIGURING
			owner_detail = "" if status.is_empty() or status == UiContract.STATUS_CONFIGURING else status
		State.CHECKING_MODELS:
			# Dock-local; the owner chrome stays Configuring so other docks never see a CheckingModels phase.
			owner_phase = Status.OwnerPhase.CONFIGURING
			owner_detail = ""
		State.READY:
			owner_phase = Status.OwnerPhase.READY
			owner_detail = ""
		State.ERROR:
			owner_phase = Status.OwnerPhase.ERROR
			owner_detail = status
		_:
			owner_phase = Status.OwnerPhase.IDLE
			owner_detail = ""
