# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_client.svg")
class_name TryllClientNode
extends Node
## The Tryll session manager: one connection to the Tryll server, its session, models, storages and services.
##
## There is one client per process. In a game it is the autoload [code]TryllClient[/code] (added when the addon is
## enabled); the editor has its own instance for its tools. Always reach it with [method get_instance], never through
## the autoload name, so scripts also parse in a project without the autoload.
## [br][br]
## [b]Start-up.[/b] In a game the client logs its version, waits one frame (so every autoload and the first scene can
## connect [signal before_auto_launch]), emits [signal before_auto_launch], then starts or finds the server when
## [code]tryll/server/auto_launch[/code] is on. [method open_connection] and [method start_session] called meanwhile wait
## for that launch. Nothing connects by itself unless [code]tryll/runtime/auto_start_session[/code] (or
## [member auto_start_session]) is on: call [method start_session] to connect and create the session in one step, or
## [method open_connection] and then [method create_session].
## [codeblock]
## func _ready() -> void:
##     var client := TryllClientNode.get_instance()
##     client.create_session_complete.connect(_on_session)
##     client.start_session()
##
## func _on_session(err: TryllError) -> void:
##     if not err.is_ok():
##         push_warning(err.message)
##         return
##     var reply: TryllReply = await TryllClientNode.get_instance().request_list_models()
##     if reply.is_ok():
##         for model: Dictionary in reply.value:
##             print(model["name"])
## [/codeblock]
## [b]Session rules.[/b] [method start_session] owns the bring-up until [method close_connection]: a game retries a failed
## or dropped connection every 2 s and creates the session again after each reconnect. The editor instance retries a
## failed connect up to [code]tryll/connection/connect_max_attempts[/code] times instead. A dropped connection
## invalidates every agent and voice-input handle; agent nodes create new ones when the next session is ready.
## [br][br]
## [b]Results.[/b] Methods that return [TryllReply] or [TryllError] are awaitable ([code]await[/code] them). Model
## loads, downloads and the session language report through signals. The global [signal error] signal carries
## session-level errors only; it is never emitted for a request that failed because the connection dropped or could
## not be made ([signal connection_changed] already reported that). A request made while a connection is being opened
## waits for it and is sent once it is ready ([method await_connection_open]). An awaited request is a coroutine of
## this node: do not free the client while one is awaited.
## [br][br]
## [b]Services.[/b] Agents, voice input and the mutable knowledge base are optional services loaded from their scripts
## when they exist. Without one, its forwarding methods ([method request_create_agent], [method create_voice_input],
## [method ensure_mutable_kb], ...) return a failed reply [code]"Tryll <name> service is not installed"[/code].
## [br][br]
## A [TryllClientNode] placed in a scene by hand hands its [member auto_start_session], [member server_host] and
## [member server_port] to an idle autoload and removes itself; when the autoload is already connecting or connected
## it only logs a warning and removes itself. In the edited scene such a node does nothing, so its values are saved.
## [br][br]
## Every signal and every awaited result arrives on the main thread. Call every method from the main thread.
## @tutorial(Tryll docs): https://docs.tryllengine.com/v0.11/reference/client-api/godot/tryll-client.html

## Emitted when the connection opens ([code]true[/code], after the server announced itself) or closes, fails or
## drops ([code]false[/code]).
signal connection_changed(is_connected: bool)
## Session-level or unroutable error. Never emitted for a request that ended because the connection dropped or
## failed ([code]TryllErrorCode.CONNECTION_DROPPED[/code] / [code]CONNECTION_FAILED[/code]); a failed connect attempt
## itself is reported here once.
signal error(error: TryllError)
## Emitted when session creation finished. [code]error.is_ok()[/code] means the session is ready
## ([method is_session_ready]); a session that already existed also reports ok.
signal create_session_complete(error: TryllError)
## Progress of a download started with [method request_download_model]; [param percent] is 0 to 100.
signal download_progress(model_name: String, bytes_downloaded: int, total_bytes: int, percent: float)
## A download ended. [param error_message] is the failure text (empty on success).
signal download_complete(model_name: String, success: bool, error_message: String)
## [method request_load_model] finished.
signal load_model_complete(model_name: String, ok: bool)
## [method request_unload_model] finished.
signal unload_model_complete(model_name: String, ok: bool)
## [method request_delete_model] finished (used by the editor's Model Manager).
signal delete_model_complete(model_name: String, ok: bool)
## [method request_set_session_locale] finished. [param locale] is the requested tag (empty when clearing).
signal set_session_locale_complete(locale: String, ok: bool)
## The server confirmed that an agent was destroyed.
signal agent_destroyed(agent_id: int)
## A Tool Call node of any agent asked the game to run a tool. Emitted by the agents service.
signal tool_call(agent_id: int, tool_call: TryllToolCall)
## An embedding ClassifyIntent node of any agent picked an intent. Emitted by the agents service.
signal intent_classified(agent_id: int, classification: TryllIntentClassification)
## A ClassifyIntentLLM node of any agent picked an intent. Emitted by the agents service.
signal intent_llm_classified(agent_id: int, classification: TryllIntentLlmClassification)
## A turn of any agent paused between nodes; [param pending_exit] is the route it takes on resume.
## Emitted by the agents service before the agent's own handling.
signal paused(agent_id: int, node_name: String, pending_exit: String)
## A node event that no typed signal above handled ([param kv] maps String keys to String values).
## Emitted by the agents service.
signal node_event(agent_id: int, node_name: String, event_type: String, kv: Dictionary)
## A string storage was created or destroyed (or the request failed: [param ok] false).
signal string_storage_changed(storage_name: String, ok: bool)
## An embedded string storage was created or destroyed (or the request failed: [param ok] false).
signal embedded_string_storage_changed(storage_name: String, record_count: int, ok: bool)
## A language change could not update the localized prompts of [param agent]. If a Text ID is missing in the new
## language nothing was sent and the agent keeps its previous prompts; if the server rejected an update, the error is
## the first rejection. The session language has changed either way.
signal localized_text_failed(agent: Object, error: TryllError)
## A language change reached [param agent]: the server accepted every localized prompt that changed.
signal localized_text_applied(agent: Object)
## Emitted once in a game, one frame after start-up and before the server is launched. A handler may still change
## launch settings, for example with [method TryllSettings.try_set_user_models_catalog_path].
signal before_auto_launch()

## Seconds between reconnect attempts of a game while [method start_session] is pending.
const CONNECT_RETRY_SECONDS := 2.0
## Warning logged by a second client found in a scene.
const DUPLICATE_WARNING := "A second TryllClientNode was found in the scene; it was removed without applying its inspector configuration."
## Message of the failed reply of a forwarding method whose service is missing (%s = service name).
const SERVICE_NOT_INSTALLED := "Tryll %s service is not installed"
## Message of requests made before any connection exists.
const NOT_CONNECTED_MESSAGE := "Not connected"
## Message of requests made on a dropped or closed connection, and the reason of [method close_connection].
const DROPPED_MESSAGE := "Connection dropped"
## Reason of the teardown when a new connect attempt replaces the current connection.
const REPLACED_MESSAGE := "Connection replaced"
## Reason given to [method relaunch_spawned_server] when the custom models catalog changed.
const CATALOG_SAVED_REASON := "Custom models catalog was saved"
## Name of the agents service.
const SERVICE_AGENTS := "agents"
## Name of the voice service.
const SERVICE_VOICE := "voice"
## Name of the memory service.
const SERVICE_MEMORY := "memory"
## Script of each optional service, loaded when the file exists.
const SERVICE_SCRIPTS := {
	SERVICE_AGENTS: "res://addons/tryll/runtime/agent/tryll_agent_registry.gd",
	SERVICE_VOICE: "res://addons/tryll/runtime/voice/tryll_voice_registry.gd",
	SERVICE_MEMORY: "res://addons/tryll/runtime/memory/tryll_memory_service.gd",
}
## Game-side debugger bridge of the Agent Log, created only while the game runs under the Godot debugger.
const DEBUG_BRIDGE_SCRIPT := "res://addons/tryll/runtime/debug/tryll_debug_bridge.gd"
## Seconds a closed connection and its model and storage objects are kept, so their last failures still arrive.
const RETIRED_KEEP_SECONDS := 2.0
## Seconds between checks of an unresolved [code]tryll/language/text_provider[/code] file (missing or not loadable);
## it is loaded again only when the file changed.
const TEXT_PROVIDER_RECHECK_SECONDS := 1.0

## The editor's own client, or null. Set by that instance while it is in the tree.
static var editor_instance: TryllClientNode = null

## Test and tooling seam: service name -> script path that replaces the entry of [constant SERVICE_SCRIPTS]. An empty
## or missing path means the service is not installed. Read when a client is set up.
static var service_script_overrides: Dictionary = {}

static var _instance: TryllClientNode = null

## Server host to connect to. Empty uses [code]tryll/connection/host[/code] from the Project Settings.
@export var server_host: String = ""
## Server port to connect to. 0 uses [code]tryll/connection/port[/code]; a server launched by this game sets it.
@export_range(0, 65535) var server_port: int = 0
## Automatically start the session (connect + create_session from the project settings) on startup.
@export var auto_start_session: bool = false

## True for the client the editor creates for its tools. Set it before the node enters the tree.
var is_editor_instance: bool = false

## Leases that make every new agent report diagnostics (null on an inert duplicate).
var diagnostics_demand: TryllDiagnosticsDemand = null

## Journal source of this client: every wire frame and connection event (null on an inert duplicate).
var observation_hub: TryllObservationHub = null

## Agents created from localized prompts, refreshed when the language changes.
var localized_agents: TryllLocalizedAgentTracker = TryllLocalizedAgentTracker.new()

## Text provider used to resolve Text IDs: a value set here (also null) wins over [code]tryll/language/text_provider[/code].
## [method reset_text_provider_override] goes back to the project setting.
var text_provider: Object:
	get:
		return get_text_provider()
	set(value):
		_text_provider_override = value
		_text_provider_overridden = true
		_bind_text_provider()

## Session id of the current session, 0 when there is none.
var session_id: int:
	get:
		return _conn.get_session_id() if _conn != null else 0

## Canonical path of the connected server executable, empty when unknown.
var server_exe_path: String:
	get:
		return _server_exe_path

## Build configuration of the connected server ([code]Debug[/code], [code]Release[/code], [code]ClientDev[/code] or
## [code]ClientProd[/code]).
var server_build_config: String:
	get:
		return _server_build_config

## Deployment mode of the connected server ([code]tryll-dev[/code], [code]client-dev[/code] or [code]client-prod[/code]).
var server_mode: String:
	get:
		return _server_mode

## Version of the connected server.
var server_version: String:
	get:
		return _server_version

## Run id of the connected server process.
var server_run_id: String:
	get:
		return _server_run_id

## True when the connected server exits by itself once idle (a server launched by a client).
var server_managed: bool:
	get:
		return _server_managed

## Idle self-exit delay of the connected server in seconds, 0 when it runs standalone.
var server_idle_timeout_seconds: int:
	get:
		return _server_idle_timeout_seconds

var _inert: bool = false
var _primary: bool = false
var _is_autoload: bool = false
var _bootstrapped: bool = false
var _bootstrap_pending: bool = false
var _bootstrap_acquired: bool = false
var _open_after_bootstrap: bool = false
var _shut_down: bool = false

var _conn: TryllNativeConnection = null
var _models: TryllNativeModels = null
var _storages: TryllNativeStorages = null
var _had_connection: bool = false
var _retired: Array[Dictionary] = []

var _start_requested: bool = false
var _configure_in_flight: bool = false
# Config of a create_session made while a connection is being opened; sent once it is ready (Unity queues the frame).
var _deferred_create: Dictionary = {}
# Requests made while a connection is being opened, in call order; answered once it opens or the opening ends
# (Unity keeps such calls in its command queue until ConnectionReady).
var _open_waits: Array[_OpenWait] = []
var _configured: bool = false
var _announced_connected: bool = false
var _session_locale_explicit: bool = false

var _connection_ref_count: int = 0
var _retry_due_msec: int = 0
var _retry_scheduled: bool = false
var _remaining_connect_attempts: int = 0
var _editor_connect_retry_pending: bool = false
var _connect_retry_due_msec: int = 0

var _server_exe_path: String = ""
var _server_build_config: String = ""
var _server_mode: String = ""
var _server_version: String = ""
var _server_run_id: String = ""
var _server_managed: bool = false
var _server_idle_timeout_seconds: int = 0

var _services: Dictionary = {}
var _debug_bridge: Object = null
var _catalog_hook: Callable = Callable()

var _close_generation: int = 0
var _relaunch_running: bool = false
var _relaunch_again: bool = false

var _text_provider_override: Object = null
var _text_provider_overridden: bool = false
var _bound_text_provider: Object = null
var _resolved_provider_path: String = ""
# True once _resolve_text_provider has resolved the current setting; cleared on exit and while re-resolving.
var _provider_path_resolved: bool = false
var _resolved_provider_stamp: int = 0
var _provider_recheck_due_msec: int = 0
var _localized_refresh_running: bool = false
var _localized_refresh_queued: bool = false

# -- Instances ----------------------------------------------------------------


## The client of this process: the editor's instance inside the editor, else the game's client (the autoload).
## Null when none exists.
static func get_instance() -> TryllClientNode:
	if Engine.is_editor_hint():
		return editor_instance if _is_live(editor_instance) else null
	return _instance if _is_live(_instance) else null


## True when [param err] only says that the connection dropped or could not be made
## ([code]CONNECTION_DROPPED[/code] or [code]CONNECTION_FAILED[/code]).
static func is_drain_error(err: TryllError) -> bool:
	return err != null and (err.code == TryllErrorCode.CONNECTION_DROPPED or err.code == TryllErrorCode.CONNECTION_FAILED)


static func _is_live(node: TryllClientNode) -> bool:
	return node != null and is_instance_valid(node) and not node.is_queued_for_deletion() and not node._inert

# -- Node lifecycle -----------------------------------------------------------


func _enter_tree() -> void:
	if _inert:
		return
	if Engine.is_editor_hint() and not is_editor_instance:
		# The autoload inside the editor, or a node in the edited scene: keep the exported values, do nothing.
		_make_inert(false)
		return
	if is_editor_instance:
		if _is_live(editor_instance) and editor_instance != self:
			TryllLog.warning(DUPLICATE_WARNING)
			_make_inert(true)
			return
		editor_instance = self
	else:
		if _is_live(_instance) and _instance != self:
			_adopt_or_warn(_instance)
			_make_inert(true)
			return
		_instance = self
		_is_autoload = _detect_autoload()
	_set_up_primary()


func _ready() -> void:
	if _inert or not _primary or is_editor_instance or _bootstrapped:
		return
	_bootstrapped = true
	_bootstrap()
	if auto_start_session:
		start_session()


func _exit_tree() -> void:
	if _inert or not _primary:
		return
	if _catalog_hook.is_valid() and TryllSettings.user_catalog_changed == _catalog_hook:
		TryllSettings.user_catalog_changed = Callable()
	_unbind_text_provider()
	_provider_path_resolved = false
	_resolved_provider_path = ""
	if _bootstrap_acquired:
		_bootstrap_acquired = false
		release_connection()
	if _instance == self:
		_instance = null
	if editor_instance == self:
		editor_instance = null


func _notification(what: int) -> void:
	# PREDELETE reaches the script before Node removes the client from the tree, so this runs before _exit_tree for a
	# client freed in the tree. A client freed with queue_free() or free() tells its listeners that the connection
	# closed (Unity OnDestroy). At quit the tree has already removed the client (_exit_tree ran) and it is not queued,
	# so that teardown stays silent.
	if what == NOTIFICATION_PREDELETE and _primary and not _inert:
		_shutdown(is_queued_for_deletion() or is_inside_tree())


func _process(_delta: float) -> void:
	if _inert or not _primary:
		return
	_poll_text_provider()
	_maybe_fire_connect_retry()
	_maybe_fire_editor_connect_retry()
	_sweep_open_waits()
	_prune_retired()

# -- State queries ------------------------------------------------------------


## True while the connection is established (the server announced itself) and has not dropped.
func is_connection_open() -> bool:
	return _conn != null and _conn.is_open()


## True when the connection is open and the session was created on it.
func is_session_ready() -> bool:
	return is_connection_open() and _configured


## True while a [method start_session] bring-up is in progress: requested, but not yet connected and configured.
func is_session_start_pending() -> bool:
	return _start_requested and not is_session_ready()


## True while the editor's connect retry budget is not used up (a retry is scheduled or about to be). False after a
## successful connect, after the budget ran out, after a dropped session and when no connect was started.
func has_connect_retries_remaining() -> bool:
	return _remaining_connect_attempts > 0


## True while a connect attempt is in flight (started, not yet connected or failed).
func is_worker_alive() -> bool:
	return _conn != null and _conn.get_state() == TryllNativeConnection.STATE_CONNECTING


## True while the game's start-up launch of the server has not finished; connecting waits for it.
func is_auto_launch_pending() -> bool:
	return _bootstrap_pending


## True while a connection is on its way but not ready yet: [method open_connection] waits for the start-up launch, a
## connect attempt is in flight (also while the server has answered but [signal connection_changed] has not reported
## it yet), or a game or editor retry is scheduled. Requests made meanwhile wait for it ([method await_connection_open]).
func is_connection_opening() -> bool:
	if _inert:
		return false
	if _conn != null and _conn.is_open():
		return not _announced_connected
	return _is_connection_opening()


## Waits for the connection that is being opened ([method is_connection_opening]). Awaitable; the reply is ok once
## the connection is ready, before [signal connection_changed] reports [code]true[/code], and at once when it already
## is. Every request of this client and of its memory and voice services waits here first, so a request made while
## connecting is sent once the connection is ready, in call order, after a held [method create_session].
## [br][br]
## It fails when the opening ends without a connection: [code]TryllErrorCode.CONNECTION_FAILED[/code] with the connect
## message after a failed attempt that no retry follows (a scheduled retry keeps it waiting), and
## [code]TryllErrorCode.CONNECTION_DROPPED[/code] with [constant DROPPED_MESSAGE] on [method close_connection] or when
## the client is freed, or with [constant REPLACED_MESSAGE] when a new attempt replaces the one in flight. With no
## connection and none on its way it fails on a later frame: [code]CONNECTION_FAILED[/code]
## [constant NOT_CONNECTED_MESSAGE] before any connection, [code]CONNECTION_DROPPED[/code] [constant DROPPED_MESSAGE]
## afterwards.
func await_connection_open() -> TryllReply:
	if _inert:
		return _dropped_reply()
	if is_connection_open() and _announced_connected:
		return TryllReply.ok()
	if not is_connection_opening():
		var posted: TryllReply = await TryllAsync.wait(TryllOp.completed_later(_no_connection_reply()))
		return posted
	var held: TryllReply = await _wait_for_open()
	return held if held != null else TryllReply.ok()


## True for a client that does nothing: a second client found in a scene, the autoload inside the editor, or a
## client in the edited scene. Its requests fail with [code]CONNECTION_DROPPED[/code] and it emits no signal.
func is_inert() -> bool:
	return _inert


## The current connection, or null between connections.
func get_connection() -> TryllNativeConnection:
	return _conn


## The service named [param service_name] ([constant SERVICE_AGENTS], [constant SERVICE_VOICE] or
## [constant SERVICE_MEMORY]), or null when it is not installed.
func get_service(service_name: String) -> RefCounted:
	return _services.get(service_name, null) as RefCounted

# -- Connection ---------------------------------------------------------------


## Opens a connection to [member server_host]:[member server_port]. Does nothing when connected, when a retry is
## already scheduled, or while an attempt is in flight with retries left. During the game's start-up launch it waits
## for the launch to finish.
func open_connection() -> void:
	if _inert or _shut_down:
		return
	if is_connection_open():
		return
	if _bootstrap_pending:
		_open_after_bootstrap = true
		return
	if _editor_connect_retry_pending:
		return
	if is_worker_alive() and _remaining_connect_attempts > 0:
		return
	_start_connect_attempt(true)


## Closes the connection: stops every retry, fails every pending request with [code]CONNECTION_DROPPED[/code],
## invalidates every agent and voice-input handle and ends [method start_session]'s bring-up.
func close_connection() -> void:
	if _inert:
		return
	_close_generation += 1
	_stop_connect_retry()
	_clear_editor_connect_retry()
	_remaining_connect_attempts = 0
	_open_after_bootstrap = false
	_teardown_live_session(TryllError.make(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE), true, true)
	_end_open_waits(TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE))


## Connects and, once connected, creates the session from the project settings (engines, placement and hotword
## hints of the model manifest, game name, language). In a game, failed and dropped connections are retried every
## [constant CONNECT_RETRY_SECONDS] seconds until [method close_connection]. Watch [signal create_session_complete] or
## [method is_session_ready].
func start_session() -> void:
	if _inert or _shut_down:
		return
	_start_requested = true
	if not is_connection_open():
		open_connection()
	elif not _configured and not _configure_in_flight:
		_create_session_from_settings()


## Registers a user of this client. Pair it with [method release_connection]: the connection closes only when the
## last user released it.
func acquire_connection() -> void:
	_connection_ref_count += 1


## Releases a use registered with [method acquire_connection]; the last release closes the connection. A release
## without a matching acquire only logs a warning.
func release_connection() -> void:
	if _connection_ref_count == 0:
		TryllLog.warning("release_connection called without a matching acquire_connection")
		return
	_connection_ref_count -= 1
	if _connection_ref_count == 0:
		close_connection()

# -- Session ------------------------------------------------------------------


## Creates the session (once per connection). [param engines] is an Array of [code]{role, engine}[/code]
## ([code]TryllEnums.MODEL_ROLE_*[/code], [code]TryllEnums.INFERENCE_ENGINE_*[/code]), engines the server may start
## early (empty is fine). [param locale] [code]null[/code] uses the text provider's language, else
## [code]tryll/language/locale[/code]; [code]""[/code] sets no language; a tag such as [code]"de"[/code] overrides both, also
## on later provider changes. [param placement_hints] ([code]{model_name, placement}[/code]) and [param hotword_hints]
## ([code]{model_name, hotwords}[/code]) are merged per model. When the session already exists,
## [signal create_session_complete] is emitted with ok at once; while one is being created, nothing more is sent.
## [br][br]
## Called while a connection is being opened (after [method open_connection], also while it waits for the start-up
## launch or for a scheduled retry), the request is held and sent as soon as the connection is ready, before
## [signal connection_changed] reports [code]true[/code]. When that connection fails or is closed first,
## [signal create_session_complete] reports the error (a [method start_session] bring-up keeps it for its next
## attempt instead). Called with no connection and none being opened, it fails with [code]CONNECTION_FAILED[/code]
## [code]"Not connected"[/code]. Other requests made while connecting wait as well ([method await_connection_open]) and
## are sent after the held session request.
func create_session(engines: Array, game_name: String = "", locale: Variant = null, placement_hints: Array = [],
		hotword_hints: Array = []) -> void:
	if _inert:
		return
	if _configured:
		create_session_complete.emit(TryllError.ok())
		return
	if _configure_in_flight or not _deferred_create.is_empty():
		return
	_session_locale_explicit = locale != null
	var tag := _provider_or_settings_locale() if locale == null else str(locale)
	_configure_in_flight = true
	var config := {
		"engines": engines.duplicate(true),
		"placement_hints": TryllModelManifest.merge_session_hints(placement_hints, hotword_hints),
		"game_name": game_name,
		"locale": tag,
	}
	if _is_connection_opening():
		_deferred_create = config
		return
	var conn := _conn
	_finish_create_session(conn, _native_op(conn, &"create_session", [config]))


## Tells the server how strongly to yield the GPU to the game: [code]0.0[/code] full speed (the default),
## [code]1.0[/code] the most yielding. Fire-and-forget; ignored while not connected. Never sent automatically.
func set_inference_throttle(level: float) -> void:
	if _inert or _conn == null:
		return
	_conn.set_inference_throttle(level)


## Changes the session language (BCP-47 tag; [code]null[/code] or [code]""[/code] clears it). It applies to every agent
## from its next turn. Completion arrives on [signal set_session_locale_complete]; a malformed tag fails with
## [code]TryllErrorCode.INVALID_LOCALE[/code] and is also reported on [signal error].
func request_set_session_locale(locale: Variant) -> void:
	var tag := "" if locale == null else str(locale)
	_run_set_session_locale(tag)


## Sends a development-only debug command to the server. Awaitable; the reply value is
## [code]{disconnected, acknowledged, error_code, message}[/code] (see [method TryllNativeConnection.send_debug_command]).
func send_debug_command(command: String, payload: String = "") -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return held
	var reply: TryllReply = await TryllAsync.wait(_native_op(_conn, &"send_debug_command", [command, payload]))
	return reply


## Emits [signal error] with [param err] (used by the services for errors that belong to the session).
func raise_error(err: TryllError) -> void:
	if _inert or err == null:
		return
	error.emit(err)


## Journals an error that never reached the wire on [member observation_hub] (only while something captures).
## [param origin] is a [code]TryllAgentLog.ERROR_ORIGIN_*[/code] value.
func note_local_error(request_id: int, agent_id: int, code: int, code_name: String, message: String, origin: int) -> void:
	if observation_hub == null or not observation_hub.has_subscribers():
		return
	observation_hub.observe_local_error(code, code_name, message, origin, request_id, agent_id)


## Restarts the server this process launched, for a launch setting that changed ([param reason] prefixes the error when
## that fails), and moves an open connection to the new server. Does nothing unless this process spawned a server
## that is still running. A call made while a relaunch runs makes it launch once more when it ends, with the settings
## of that moment. A [method close_connection] during the relaunch is kept: the client does not reconnect. Awaitable.
func relaunch_spawned_server(reason: String) -> void:
	if _inert or _shut_down:
		return
	# Checked before is_running(): the relaunch in progress may have released or stopped the old server already.
	if _relaunch_running:
		_relaunch_again = true
		return
	if not TryllServerLauncher.is_running():
		return
	_relaunch_running = true
	var was_connected := is_connection_open()
	var resume_session := _start_requested
	var generation := _close_generation
	var launched := false
	while true:
		_relaunch_again = false
		# A fresh launch reads the launch settings of this moment, so a repeated pass applies the latest change.
		var reply: TryllReply = await TryllServerLauncher.try_launch()
		launched = reply.is_ok() and TryllServerLauncher.actual_port > 0
		if not reply.is_ok():
			TryllLog.error("%s, but the server did not restart: %s" % [reason, reply.error.message])
		elif launched:
			server_port = TryllServerLauncher.actual_port
		# No is_running() check here: a pass may have reused a verified server this process holds no handle to, and
		# the change made meanwhile still needs its own launch.
		if not _relaunch_again or _inert or _shut_down:
			break
	_relaunch_running = false
	if not launched or not was_connected or generation != _close_generation or _inert or _shut_down:
		return
	close_connection()
	if resume_session:
		start_session()
	else:
		open_connection()

# -- Models -------------------------------------------------------------------


## Lists the models the server knows. Awaitable; the reply value is an Array of Dictionary (see
## [method TryllNativeModels.list_models]).
func request_list_models() -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return held
	var reply: TryllReply = await TryllAsync.wait(_native_op(_models, &"list_models", []))
	return reply


## Reads the server-wide RAM and VRAM snapshot. Awaitable; the reply value is a Dictionary (empty when the server
## sent none). Never fails with an agent-busy error.
func request_get_memory_consumption() -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return held
	var reply: TryllReply = await TryllAsync.wait(_native_op(_models, &"get_memory_consumption", []))
	if reply.is_ok() and reply.value == null:
		return TryllReply.ok({})
	return reply


## Asks the server to download a catalog model. Progress arrives on [signal download_progress], the end on
## [signal download_complete]; a failure that is not a dropped connection is also reported on [signal error].
func request_download_model(model_name: String) -> void:
	if _inert:
		return
	_run_download_model(model_name)


## Loads a model and pins it in memory. [param placement] [code]-1[/code] is no opinion (the session's hint applies),
## else a [code]TryllEnums.MEMORY_PLACEMENT_*[/code] value; an explicit Auto is a real request for the host policy.
## Completion arrives on [signal load_model_complete]; a request the server downgraded logs a warning.
func request_load_model(model_name: String, placement: int = -1) -> void:
	_run_load_model(model_name, placement)


## Unpins a model loaded with [method request_load_model]. Completion arrives on [signal unload_model_complete].
func request_unload_model(model_name: String) -> void:
	_run_named_ack(model_name, &"unload_model", "UnloadModel", unload_model_complete)


## Deletes a downloaded model on the server's machine (editor Model Manager). Completion arrives on
## [signal delete_model_complete].
func request_delete_model(model_name: String) -> void:
	_run_named_ack(model_name, &"delete_model", "DeleteModel", delete_model_complete)


## Imports a [code].lingotion[/code] voice pack ([param pack_path] is a path on the server's machine). Awaitable; the
## reply value is a PackedStringArray of the models added.
func request_import_lingotion_pack(pack_path: String) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return held
	var reply: TryllReply = await TryllAsync.wait(_native_op(_models, &"import_lingotion_pack", [pack_path]))
	return reply


## Lingotion availability and licence status. Awaitable; the reply value is
## [code]{enabled, available, unavailable_reason, folder, licence, voice_count}[/code].
func request_lingotion_status() -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return held
	var reply: TryllReply = await TryllAsync.wait(_native_op(_models, &"get_lingotion_status", []))
	return reply

# -- String storages ----------------------------------------------------------


## Creates a list storage holding [param strings]. Awaitable; also emits [signal string_storage_changed].
func request_create_string_storage(storage_name: String, strings: PackedStringArray) -> TryllError:
	if _inert:
		return _dropped_reply().error
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return _finish_string_storage(storage_name, held.error)
	var reply: TryllReply = await TryllAsync.wait(
		_native_op(_storages, &"create_string_storage", [storage_name, PackedStringArray(strings)]))
	return _finish_string_storage(storage_name, _error_of(reply))


## Creates a storage from a file on the server's machine, relative to its storage root ([param kind] is a
## [code]TryllEnums.STRING_STORAGE_KIND_*[/code] value). Awaitable; also emits [signal string_storage_changed].
func request_create_string_storage_from_file(storage_name: String, file_path: String,
		kind: int = TryllEnums.STRING_STORAGE_KIND_LIST) -> TryllError:
	if _inert:
		return _dropped_reply().error
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return _finish_string_storage(storage_name, held.error)
	var reply: TryllReply = await TryllAsync.wait(
		_native_op(_storages, &"create_string_storage_from_file", [storage_name, file_path, kind]))
	return _finish_string_storage(storage_name, _error_of(reply))


## Creates a keyed storage from [param keys] and [param values] (same length). Awaitable; also emits
## [signal string_storage_changed].
func request_create_keyed_string_storage(storage_name: String, keys: PackedStringArray, values: PackedStringArray,
		kind: int = TryllEnums.STRING_STORAGE_KIND_MAP) -> TryllError:
	if _inert:
		return _dropped_reply().error
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return _finish_string_storage(storage_name, held.error)
	var reply: TryllReply = await TryllAsync.wait(_native_op(_storages, &"create_keyed_string_storage",
		[storage_name, PackedStringArray(keys), PackedStringArray(values), kind]))
	return _finish_string_storage(storage_name, _error_of(reply))


## Removes the session's name for a list or keyed storage (a storage made from a file is named by its file path).
## Awaitable; also emits [signal string_storage_changed].
func request_destroy_string_storage(storage_name: String) -> TryllError:
	if _inert:
		return _dropped_reply().error
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return _finish_string_storage(storage_name, held.error)
	var reply: TryllReply = await TryllAsync.wait(_native_op(_storages, &"destroy_string_storage", [storage_name]))
	return _finish_string_storage(storage_name, _error_of(reply))


## Creates an embedded storage from a [code]*.json[/code] config on the server's machine. Awaitable; the reply value is
## [code]{name, record_count, embedding_dim}[/code]. Also emits [signal embedded_string_storage_changed].
func request_create_embedded_string_storage(storage_name: String, config_path: String,
		embedding_model: String = "") -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return _finish_embedded(storage_name, held)
	var reply: TryllReply = await TryllAsync.wait(
		_native_op(_storages, &"create_embedded_string_storage", [storage_name, config_path, embedding_model]))
	return _finish_embedded(storage_name, reply)


## Creates an embedded storage by embedding [param strings] with [param embedding_model]. Awaitable; the reply value
## is [code]{name, record_count, embedding_dim}[/code]. Also emits [signal embedded_string_storage_changed].
func request_create_embedded_string_storage_from_strings(storage_name: String, strings: PackedStringArray,
		embedding_model: String) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var held: TryllReply = await _await_open_connection()
	if held != null:
		return _finish_embedded(storage_name, held)
	var reply: TryllReply = await TryllAsync.wait(_native_op(_storages,
		&"create_embedded_string_storage_from_strings", [storage_name, PackedStringArray(strings), embedding_model]))
	return _finish_embedded(storage_name, reply)


## Removes the session's name for an embedded storage. Awaitable; also emits [signal embedded_string_storage_changed].
func request_destroy_embedded_string_storage(storage_name: String) -> TryllError:
	if _inert:
		return _dropped_reply().error
	var reply: TryllReply = await _await_open_connection()
	if reply == null:
		reply = await TryllAsync.wait(_native_op(_storages, &"destroy_embedded_string_storage", [storage_name]))
	var err := _error_of(reply)
	if _inert:
		return err
	embedded_string_storage_changed.emit(storage_name, 0, err.is_ok())
	if not err.is_ok():
		_raise_unless_drain(err)
	return err

# -- Service forwarding -------------------------------------------------------


## Creates an agent from [param graph] through the agents service. Awaitable; the reply value is a
## [code]TryllAgentHandle[/code]. [param options]: [code]enable_diagnostics, maintain_dialogue_history, variables,
## kv_cache_initialization, workload, text_table, asset_name, voice[/code].
func request_create_agent(graph: TryllGraphDescription, options: Dictionary = {}) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var service := _service_for_call(SERVICE_AGENTS)
	if service == null:
		var missing: TryllReply = await _missing_service_reply(SERVICE_AGENTS)
		return missing
	var result: Variant = await service.call(&"create", graph, options)
	return _as_reply(result, SERVICE_AGENTS)


## The live agent handle with [param agent_id], or null.
func try_get_agent(agent_id: int) -> Object:
	var service := _service_for_call(SERVICE_AGENTS)
	if service == null:
		return null
	var result: Variant = service.call(&"try_get", agent_id)
	return result as Object if result is Object else null


## The registered agents as [code]{agent_id, label_hint, created_with_diagnostics,
## created_before_diagnostics_capture}[/code] (Agent Log registration); empty without the agents service.
func snapshot_registered_agents() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var service := _service_for_call(SERVICE_AGENTS)
	if service == null:
		return result
	var snapshot: Variant = service.call(&"snapshot")
	if snapshot is Array:
		for entry: Variant in snapshot:
			if entry is Dictionary:
				result.append(entry)
	return result


## Creates a speech-to-text voice input through the voice service ([param config]: the create_voice_input keys of
## [TryllNativeVoice]). Awaitable; the reply value is a [code]TryllVoiceInputHandle[/code].
func create_voice_input(config: Dictionary) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var service := _service_for_call(SERVICE_VOICE)
	if service == null:
		var missing: TryllReply = await _missing_service_reply(SERVICE_VOICE)
		return missing
	var result: Variant = await service.call(&"create", config)
	return _as_reply(result, SERVICE_VOICE)


## Opens (or creates) the mutable knowledge base [param kb_name] with [param schema] through the memory service.
## Awaitable; the reply value is a [code]TryllMutableKb[/code].
func ensure_mutable_kb(kb_name: String, schema: String) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var reply: TryllReply = await _forward_memory(&"ensure_mutable_kb", [kb_name, schema])
	return reply


## Lists the session's mutable knowledge bases through the memory service. Awaitable.
func enumerate_mutable_kbs() -> TryllReply:
	if _inert:
		return _dropped_reply()
	var reply: TryllReply = await _forward_memory(&"enumerate_mutable_kbs", [])
	return reply


## Saves every mutable knowledge base of the session to [param path] through the memory service. Awaitable.
func save_game_memory(path: String, save_id: String) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var reply: TryllReply = await _forward_memory(&"save_game_memory", [path, save_id])
	return reply


## Loads the game memory saved at [param path] through the memory service ([param embed_timing] Now or Lazy,
## [param compatibility] a [code]TryllEnums.MUTABLE_KB_COMPATIBILITY_*[/code] value). Awaitable.
func load_game_memory(path: String, embed_timing: int, compatibility: int = 0) -> TryllReply:
	if _inert:
		return _dropped_reply()
	var reply: TryllReply = await _forward_memory(&"load_game_memory", [path, embed_timing, compatibility])
	return reply

# -- Localized text -----------------------------------------------------------


## The effective text provider: the value set on [member text_provider], else the resource named by
## [code]tryll/language/text_provider[/code], else null.
func get_text_provider() -> Object:
	if _text_provider_overridden:
		return _text_provider_override
	# The provider this client already loaded for the current setting; no disk access.
	if _bound_text_provider != null and _provider_path_resolved \
			and TryllSettings.text_provider_path() == _resolved_provider_path:
		return _bound_text_provider
	return TryllSettings.text_provider()


## Drops a provider set on [member text_provider] and uses the project setting again.
func reset_text_provider_override() -> void:
	_text_provider_override = null
	_text_provider_overridden = false
	_resolve_text_provider()


## Tracks an agent created from localized prompts ([param resolved_locale] is the language its prompts were resolved
## in). When the provider's language changed meanwhile, the agent is refreshed at once.
func track_localized_agent(target: Object, resolved_locale: String) -> void:
	if target == null:
		return
	localized_agents.track(target)
	var provider := get_text_provider()
	if provider == null:
		return
	if _locale_of(provider) != resolved_locale:
		_refresh_one_localized(target, provider)


## An agent's turn ended: localized updates that came back AgentBusy during the turn are sent again.
func note_localized_turn_ended(target: Object) -> void:
	if target == null or not localized_agents.has_pending(target):
		return
	var provider := get_text_provider()
	if provider == null:
		return
	_note_turn_ended_async(target, provider)

# -- Internals: start-up ------------------------------------------------------


func _make_inert(free_self: bool) -> void:
	_inert = true
	set_process(false)
	if free_self:
		queue_free()


func _set_up_primary() -> void:
	if _primary:
		_hook_catalog()
		return
	_primary = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	diagnostics_demand = TryllDiagnosticsDemand.new()
	observation_hub = TryllObservationHub.new()
	if server_host.strip_edges().is_empty():
		server_host = TryllSettings.host()
	if server_port <= 0:
		server_port = TryllSettings.connection_port()
	if not is_editor_instance and TryllSettings.auto_start_session():
		auto_start_session = true
	_load_services()
	if not is_editor_instance and EngineDebugger.is_active():
		_load_debug_bridge()
	_hook_catalog()
	_resolve_text_provider()


func _hook_catalog() -> void:
	_catalog_hook = Callable(self, &"_on_user_catalog_changed")
	TryllSettings.user_catalog_changed = _catalog_hook


func _bootstrap() -> void:
	TryllLog.info("Tryll Client addon v%s (protocol v%d)" % [TryllVersion.VERSION, TryllVersion.protocol_version()])
	acquire_connection()
	_bootstrap_acquired = true
	_bootstrap_pending = true
	await get_tree().process_frame
	if not _shut_down:
		before_auto_launch.emit()
	if not _shut_down and TryllSettings.auto_launch():
		var reply: TryllReply = await TryllServerLauncher.try_launch()
		if not reply.is_ok():
			# An unaccepted licence is not an installation failure: the editor's licence gate already opened the
			# Welcome window (Unreal logs it at Log level too).
			if reply.error.message == TryllServerLauncher.LICENCE_NOT_ACCEPTED_ERROR:
				TryllLog.info("AutoLaunchServer waits for the licence - %s" % reply.error.message)
			else:
				TryllLog.error("AutoLaunchServer failed - %s" % reply.error.message)
		elif reply.value is Dictionary and int(reply.value.get("port", 0)) > 0:
			server_port = int(reply.value["port"])
	_bootstrap_pending = false
	if _open_after_bootstrap and not _shut_down:
		_open_after_bootstrap = false
		open_connection()


func _detect_autoload() -> bool:
	var parent := get_parent()
	if parent == null or not is_inside_tree() or parent != get_tree().root:
		return false
	var key := "autoload/" + String(name)
	if not ProjectSettings.has_setting(key):
		return false
	var path := str(ProjectSettings.get_setting(key)).trim_prefix("*")
	if path.begins_with("uid://"):
		var id := ResourceUID.text_to_id(path)
		path = ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else ""
	var script := get_script() as Script
	return script != null and not path.is_empty() and path == script.resource_path


# Unity AdoptSceneConfiguration: a scene-placed client hands its inspector values to an idle autoload.
func _adopt_or_warn(existing: TryllClientNode) -> void:
	if existing._is_autoload and not existing.is_connection_open() and not existing.is_session_start_pending():
		existing.auto_start_session = auto_start_session
		var host := server_host.strip_edges()
		if not host.is_empty() and host != TryllSettings.host():
			existing.server_host = host
		if server_port > 0 and server_port != TryllSettings.connection_port() and TryllServerLauncher.actual_port <= 0:
			existing.server_port = server_port
		if existing.auto_start_session:
			existing.start_session()
		return
	TryllLog.warning(DUPLICATE_WARNING)


func _load_services() -> void:
	for service_name: String in SERVICE_SCRIPTS:
		var path := str(service_script_overrides.get(service_name, SERVICE_SCRIPTS[service_name]))
		if path.is_empty() or not ResourceLoader.exists(path):
			continue
		var script := load(path) as GDScript
		if script == null or not script.can_instantiate():
			TryllLog.warning("The Tryll %s service script '%s' could not be loaded." % [service_name, path])
			continue
		var service: Variant = script.new(self)
		if service is Object and service != null:
			_services[service_name] = service


func _load_debug_bridge() -> void:
	if not ResourceLoader.exists(DEBUG_BRIDGE_SCRIPT):
		return
	var script := load(DEBUG_BRIDGE_SCRIPT) as GDScript
	if script == null or not script.can_instantiate():
		TryllLog.warning("The Tryll debugger bridge '%s' could not be loaded." % DEBUG_BRIDGE_SCRIPT)
		return
	var bridge: Variant = script.new(self)
	if bridge is Node:
		add_child(bridge as Node)
	if bridge is Object:
		_debug_bridge = bridge


func _shutdown(notify: bool) -> void:
	if _shut_down:
		return
	_shut_down = true
	_stop_connect_retry()
	_clear_editor_connect_retry()
	_remaining_connect_attempts = 0
	_open_after_bootstrap = false
	_unbind_text_provider()
	_teardown_live_session(TryllError.make(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE), true, notify)
	_end_open_waits(TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE))
	if _debug_bridge is Node and is_instance_valid(_debug_bridge) and not (_debug_bridge as Node).is_inside_tree():
		(_debug_bridge as Node).queue_free()
	_debug_bridge = null

# -- Internals: connection state machine --------------------------------------


# True while a connection is on its way but not open: the start-up launch holds an open_connection, an attempt is in
# flight, or a game or editor retry is scheduled.
func _is_connection_opening() -> bool:
	if is_connection_open():
		return false
	return (_bootstrap_pending and _open_after_bootstrap) or is_worker_alive() or _retry_scheduled \
		or _editor_connect_retry_pending


func _start_connect_attempt(reset_retry_budget: bool) -> void:
	# Requests waiting for an attempt that is still in flight end with it (Unity drains them with "Connection
	# replaced"); after a failed attempt they wait for this one.
	var replaced := _take_waits_of_live_attempt()
	# A dead or connecting attempt must not leave its session flags to the new connection. A held create_session
	# belongs to no connection yet: it moves to the new attempt and is no sign of a live session to tear down.
	var held := _deferred_create
	if not held.is_empty():
		_deferred_create = {}
		_configure_in_flight = false
	_teardown_live_session(TryllError.make(TryllErrorCode.CONNECTION_DROPPED, REPLACED_MESSAGE), false, true)
	if not held.is_empty():
		_deferred_create = held
		_configure_in_flight = true
	if reset_retry_budget:
		_arm_editor_connect_retry_budget()
	var conn := TryllNativeConnection.new()
	var models := TryllNativeModels.new()
	var storages := TryllNativeStorages.new()
	models.bind(conn)
	storages.bind(conn)
	models.download_progress.connect(_on_download_progress)
	models.download_complete.connect(_on_download_complete)
	conn.connected.connect(_on_connected.bind(conn))
	conn.connect_failed.connect(_on_connect_failed.bind(conn))
	conn.disconnected.connect(_on_disconnected.bind(conn))
	_conn = conn
	_models = models
	_storages = storages
	_had_connection = true
	conn.start(server_host, server_port, {
		"ready_timeout_sec": TryllSettings.ready_timeout_seconds(),
		"hub": observation_hub,
	})
	_resolve_waits(replaced, TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, REPLACED_MESSAGE))


func _on_connected(info: Dictionary, conn: TryllNativeConnection) -> void:
	if conn != _conn or _inert:
		return
	TryllLog.info("Connection ready (no session yet — call create_session)")
	# The one-shot create may already be on its way on this connection; only an older flag is cleared.
	if not _configure_in_flight:
		_configured = false
	if not _capture_and_verify_server_identity(info):
		return
	# Created before listeners hear of the connection, so what they send is ordered after it on the wire.
	if not _deferred_create.is_empty():
		# A create_session made while this connection was being opened (Unity sends its queued frame now).
		var held := _deferred_create
		_deferred_create = {}
		_configured = false
		_configure_in_flight = true
		_finish_create_session(conn, _native_op(conn, &"create_session", [held]))
	elif _start_requested:
		_create_session_from_settings()
	_announced_connected = true
	_on_editor_connect_retry_state_changed(true)
	for service: Object in _services.values():
		if service.has_method(&"on_connected"):
			service.call(&"on_connected", conn)
	# Requests made while connecting go out now, in call order, after the session request (Unity's queued frames).
	_end_open_waits(TryllReply.ok())
	connection_changed.emit(true)


func _on_connect_failed(err: TryllError, conn: TryllNativeConnection) -> void:
	if conn != _conn or _inert:
		return
	TryllLog.warning("Connect failed: %s" % err.message)
	_configured = false
	_configure_in_flight = false
	_retire_connection(err.message)
	_announced_connected = false
	# The retry budget moves before the broadcast, so listeners can tell a retryable miss from a final one.
	if _start_requested and not is_editor_instance:
		_schedule_connect_retry()
	elif _has_editor_connect_consumers():
		_on_editor_connect_retry_state_changed(false)
	else:
		_remaining_connect_attempts = 0
	# A held create_session waits for the next attempt when one is scheduled; else this failure is its answer.
	var held_failed := not _deferred_create.is_empty() and not _retry_scheduled and not _editor_connect_retry_pending
	if held_failed:
		_deferred_create = {}
	connection_changed.emit(false)
	error.emit(TryllError.make(err.code, err.message))
	if held_failed:
		create_session_complete.emit(TryllError.make(err.code, err.message))
	# Waiting requests stay for a scheduled retry (or an attempt a listener started); else this failure answers them
	# with Unity's drain code and the connect message.
	if not is_connection_opening():
		_end_open_waits(TryllReply.fail(TryllErrorCode.CONNECTION_FAILED, err.message))


func _on_disconnected(err: TryllError, conn: TryllNativeConnection) -> void:
	if conn != _conn or _inert:
		return
	TryllLog.info("Disconnected")
	# The death of an established session is final for the editor's connect budget.
	_clear_editor_connect_retry()
	_remaining_connect_attempts = 0
	var reason := err.message if not err.message.is_empty() else DROPPED_MESSAGE
	_teardown_live_session(TryllError.make(TryllErrorCode.CONNECTION_DROPPED, reason), false, true)
	if _start_requested and not is_editor_instance:
		_schedule_connect_retry()


func _teardown_live_session(reason: TryllError, clear_start_requested: bool, notify_disconnected: bool) -> void:
	var had_epoch := _announced_connected or is_connection_open() or _configured or _configure_in_flight \
		or _services_have_live_handles()
	if clear_start_requested:
		_start_requested = false
	_configured = false
	_configure_in_flight = false
	# A held create_session ends here unless a start_session bring-up goes on: its next attempt sends it.
	var held_failed := not _deferred_create.is_empty() and not _start_requested
	if held_failed:
		_deferred_create = {}
	localized_agents.forget_all()
	for service: Object in _services.values():
		if service.has_method(&"on_teardown"):
			service.call(&"on_teardown", reason)
	_retire_connection(reason.message)
	if notify_disconnected and had_epoch:
		_announced_connected = false
		connection_changed.emit(false)
	# Like every request that ends with the connection, this is not raised on the global error signal.
	if held_failed:
		create_session_complete.emit(TryllError.make(reason.code, reason.message))


# Closes the current connection (no signal follows a close) and keeps its objects for a moment, so the failures
# of its pending requests and downloads still reach this client.
func _retire_connection(reason: String) -> void:
	if _conn == null:
		return
	_conn.close(reason)
	_retired.append({
		"conn": _conn,
		"models": _models,
		"storages": _storages,
		"until": Time.get_ticks_msec() + int(RETIRED_KEEP_SECONDS * 1000.0),
	})
	_conn = null
	_models = null
	_storages = null


func _prune_retired() -> void:
	if _retired.is_empty():
		return
	var now := Time.get_ticks_msec()
	var kept: Array[Dictionary] = []
	for entry: Dictionary in _retired:
		var models := entry["models"] as TryllNativeModels
		var busy := models != null and (not models.get_running_downloads().is_empty() or not models.get_queued_downloads().is_empty())
		if now < int(entry["until"]) or busy:
			kept.append(entry)
	_retired = kept


# The game retry (Unity's ConnectRetry coroutine). Timed on the wall clock in _process: a scene-tree timer would
# count a long first frame (for example after a blocking call) against the 2 s.
func _schedule_connect_retry() -> void:
	if _retry_scheduled:
		return
	_retry_scheduled = true
	_retry_due_msec = Time.get_ticks_msec() + int(CONNECT_RETRY_SECONDS * 1000.0)


func _maybe_fire_connect_retry() -> void:
	if not _retry_scheduled or Time.get_ticks_msec() < _retry_due_msec:
		return
	_retry_scheduled = false
	if _inert or _shut_down or not _start_requested or is_connection_open():
		return
	# Unity stops the previous worker first; a still-connecting attempt is replaced, with the requests waiting for it.
	var replaced := _take_waits_of_live_attempt()
	_retire_connection(REPLACED_MESSAGE)
	open_connection()
	_resolve_waits(replaced, TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, REPLACED_MESSAGE))


func _stop_connect_retry() -> void:
	_retry_scheduled = false
	_retry_due_msec = 0


func _arm_editor_connect_retry_budget() -> void:
	_clear_editor_connect_retry()
	_remaining_connect_attempts = maxi(1, TryllSettings.connect_max_attempts())


func _clear_editor_connect_retry() -> void:
	_editor_connect_retry_pending = false
	_connect_retry_due_msec = 0


func _has_editor_connect_consumers() -> bool:
	return _connection_ref_count > 0 or _start_requested


func _on_editor_connect_retry_state_changed(connected: bool) -> void:
	if connected:
		_clear_editor_connect_retry()
		_remaining_connect_attempts = 0
		return
	_remaining_connect_attempts -= 1
	if _remaining_connect_attempts <= 0:
		_clear_editor_connect_retry()
		return
	var delay := maxf(0.0, TryllSettings.connect_retry_delay_seconds())
	_editor_connect_retry_pending = true
	_connect_retry_due_msec = Time.get_ticks_msec() + int(delay * 1000.0)


func _maybe_fire_editor_connect_retry() -> void:
	if not _editor_connect_retry_pending:
		return
	if Time.get_ticks_msec() < _connect_retry_due_msec:
		return
	if is_connection_open():
		_clear_editor_connect_retry()
		return
	# Keep the retry until the previous attempt has really ended.
	if is_worker_alive():
		return
	if _remaining_connect_attempts <= 0:
		_clear_editor_connect_retry()
		return
	if _connection_ref_count <= 0 and not _start_requested:
		_clear_editor_connect_retry()
		return
	_editor_connect_retry_pending = false
	_retire_connection(REPLACED_MESSAGE)
	_start_connect_attempt(false)


func _capture_and_verify_server_identity(info: Dictionary) -> bool:
	_server_exe_path = str(info.get("exe_path", ""))
	_server_build_config = str(info.get("build_config", ""))
	_server_mode = str(info.get("mode", ""))
	_server_version = str(info.get("version", ""))
	_server_run_id = str(info.get("run_id", ""))
	_server_managed = bool(info.get("managed", false))
	_server_idle_timeout_seconds = int(info.get("idle_timeout_seconds", 0))
	if _server_exe_path.is_empty():
		return true
	TryllLog.info("Server identity: exe='%s' config=%s version=%s mode=%s run_id=%s managed=%s idle_timeout=%ds" % [
		_server_exe_path, _server_build_config, _server_version, _server_mode, _server_run_id, _server_managed,
		_server_idle_timeout_seconds])
	# The server reports a canonical path, while the addon's server folder is usually a link: compare both canonical.
	var intended := TryllServerLauncher.resolve_exe_path()
	if intended.is_empty():
		return true
	if TryllPathUtil.same_path(intended, _server_exe_path):
		return true
	if TryllSettings.auto_launch():
		TryllLog.error(("Connected server exe '%s' does not match the intended exe '%s' — a different server instance is " +
			"holding the port. Disconnecting (tryll/server/auto_launch is on, so this connection must be ours).") % [
			_server_exe_path, intended])
		close_connection()
		return false
	TryllLog.warning("Connected server exe '%s' does not match the intended exe '%s' — reusing a different server instance." % [
		_server_exe_path, intended])
	return true


func _create_session_from_settings() -> void:
	# One manifest load for every hint list: a missing manifest logs once.
	var manifest := TryllModelManifest.load_or_null()
	var engines: Array = []
	var placement: Array = []
	var hotwords: Array = []
	if manifest != null:
		engines = manifest.build_engine_declarations()
		placement = manifest.build_placement_hints()
		hotwords = manifest.build_hotword_hints()
	create_session(engines, TryllSettings.game_name(), null, placement, hotwords)


func _finish_create_session(conn: TryllNativeConnection, op: TryllOp) -> void:
	var reply: TryllReply = await TryllAsync.wait(op)
	var err := _error_of(reply)
	if _inert:
		return
	if conn != _conn:
		# The connection was replaced or closed meanwhile; the flags already belong to the next one.
		if not err.is_ok() and err.code != TryllErrorCode.SESSION_ALREADY_EXISTS:
			create_session_complete.emit(err)
		return
	if err.is_ok() or err.code == TryllErrorCode.SESSION_ALREADY_EXISTS:
		_configure_in_flight = false
		_configured = true
		create_session_complete.emit(TryllError.ok())
		return
	TryllLog.warning("CreateSession error: %s" % err.message)
	_configure_in_flight = false
	create_session_complete.emit(err)
	_raise_unless_drain(err)


func _services_have_live_handles() -> bool:
	for service: Object in _services.values():
		if service.has_method(&"has_live_handles") and bool(service.call(&"has_live_handles")):
			return true
	return false

# -- Internals: requests ------------------------------------------------------


# The op of [param method] on [param target] (the connection or one of its area objects), or a failure posted to
# the next poll when this client is inert or has no connection.
func _native_op(target: Object, method: StringName, args: Array) -> TryllOp:
	if _inert:
		return TryllOp.completed_later(TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE))
	if target == null:
		return TryllOp.completed_later(_no_connection_reply())
	var op: Variant = target.callv(method, args)
	if op is TryllOp:
		return op
	return TryllOp.completed_later(TryllReply.fail(-1, "%s did not return an operation" % method))


# The answer of an inert client, returned before any await: such a node frees itself, and a coroutine suspended on
# a freed node never resumes its caller.
static func _dropped_reply() -> TryllReply:
	return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE)


func _no_connection_reply() -> TryllReply:
	if _inert or _had_connection:
		return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE)
	return TryllReply.fail(TryllErrorCode.CONNECTION_FAILED, NOT_CONNECTED_MESSAGE)


# Null when a request may go on now: the connection is ready, or none is on its way (the request then fails as it
# always did). While a connection is being opened it waits, and returns the failure when the opening ends without one.
func _await_open_connection() -> TryllReply:
	if not is_connection_opening():
		return null
	var held: TryllReply = await _wait_for_open()
	return held


# Waits for the connection that is being opened: null once it is ready, else the reason the opening ended.
func _wait_for_open() -> TryllReply:
	var wait := _OpenWait.new()
	_open_waits.append(wait)
	var reply: TryllReply = await wait.finished
	return null if reply.is_ok() else reply


# Removes and returns every waiting request, in call order.
func _take_open_waits() -> Array[_OpenWait]:
	var waits := _open_waits
	_open_waits = []
	return waits


# The waiting requests of the attempt in flight, taken when that attempt is about to be replaced; empty otherwise.
func _take_waits_of_live_attempt() -> Array[_OpenWait]:
	if is_worker_alive():
		return _take_open_waits()
	var none: Array[_OpenWait] = []
	return none


static func _resolve_waits(waits: Array[_OpenWait], reply: TryllReply) -> void:
	for wait: _OpenWait in waits:
		wait.resolve(reply)


# Answers every waiting request with [param reply] (ok when the connection is ready), in call order.
func _end_open_waits(reply: TryllReply) -> void:
	if _open_waits.is_empty():
		return
	_resolve_waits(_take_open_waits(), reply)


# Per frame: requests still waiting when nothing is opening any more (a retry that was dropped without a new attempt)
# get the answer they would get now.
func _sweep_open_waits() -> void:
	if _open_waits.is_empty() or is_connection_opening():
		return
	if is_connection_open():
		_end_open_waits(TryllReply.ok())
	else:
		_end_open_waits(_no_connection_reply())


static func _error_of(reply: TryllReply) -> TryllError:
	if reply == null:
		return TryllError.make(-1, TryllAsync.NO_OP_MESSAGE)
	if reply.error != null:
		return reply.error
	return TryllError.ok() if reply.is_ok() else TryllError.make(-1, "")


func _raise_unless_drain(err: TryllError) -> void:
	if not is_drain_error(err):
		error.emit(err)


func _run_set_session_locale(tag: String) -> void:
	var reply: TryllReply = await _await_open_connection()
	if reply == null:
		reply = await TryllAsync.wait(_native_op(_conn, &"set_session_locale", [tag]))
	var err := _error_of(reply)
	if _inert:
		return
	if not err.is_ok():
		TryllLog.warning("SetSessionLocale error: %s" % err.message)
		set_session_locale_complete.emit(tag, false)
		_raise_unless_drain(err)
		return
	set_session_locale_complete.emit(tag, true)


func _run_load_model(model_name: String, placement: int) -> void:
	var reply: TryllReply = await _await_open_connection()
	if reply == null:
		reply = await TryllAsync.wait(_native_op(_models, &"load_model", [model_name, placement]))
	var err := _error_of(reply)
	if _inert:
		return
	if not err.is_ok():
		TryllLog.warning("LoadModel error: %s" % err.message)
		load_model_complete.emit(model_name, false)
		_raise_unless_drain(err)
		return
	var value: Dictionary = reply.value if reply.value is Dictionary else {}
	_report_load_placement(model_name, placement, int(value.get("placement_resolved", 0)), str(value.get("backend", "")))
	load_model_complete.emit(model_name, true)


static func _report_load_placement(model_name: String, requested: int, resolved: int, backend: String) -> void:
	if requested >= 0 and requested != TryllEnums.MEMORY_PLACEMENT_AUTO and requested != resolved:
		TryllLog.warning(("LoadModel '%s': asked for %s, got %s (backend '%s'). An unsatisfiable request is downgraded " +
			"rather than failed, and a model another session already loaded keeps its resident placement.") % [
			model_name, placement_name(requested), placement_name(resolved), backend])
	else:
		TryllLog.verbose("LoadModel '%s': %s (backend '%s')" % [model_name, placement_name(resolved), backend])


## The name of a [code]TryllEnums.MEMORY_PLACEMENT_*[/code] value as the logs print it ([code]Auto[/code],
## [code]Ram[/code], [code]Vram[/code]).
static func placement_name(placement: int) -> String:
	match placement:
		TryllEnums.MEMORY_PLACEMENT_AUTO:
			return "Auto"
		TryllEnums.MEMORY_PLACEMENT_RAM:
			return "Ram"
		TryllEnums.MEMORY_PLACEMENT_VRAM:
			return "Vram"
	return str(placement)


func _run_named_ack(model_name: String, method: StringName, label: String, done: Signal) -> void:
	var reply: TryllReply = await _await_open_connection()
	if reply == null:
		reply = await TryllAsync.wait(_native_op(_models, method, [model_name]))
	var err := _error_of(reply)
	if _inert:
		return
	if not err.is_ok():
		TryllLog.warning("%s error: %s" % [label, err.message])
		done.emit(model_name, false)
		_raise_unless_drain(err)
		return
	done.emit(model_name, true)


func _on_download_progress(model_name: String, bytes_downloaded: int, total_bytes: int, percent: float) -> void:
	if _inert:
		return
	download_progress.emit(model_name, bytes_downloaded, total_bytes, percent)


func _on_download_complete(model_name: String, success: bool, err: TryllError) -> void:
	if _inert:
		return
	var message := "" if err == null or success else err.message
	download_complete.emit(model_name, success, message)
	if not success and err != null:
		_raise_unless_drain(err)


func _post_download_failure(model_name: String, err: TryllError) -> void:
	_on_download_complete(model_name, false, err)


# A download asked for while connecting starts once the connection is ready; a connection that never comes ends it
# with download_complete(false) carrying the reason.
func _run_download_model(model_name: String) -> void:
	var held: TryllReply = await _await_open_connection()
	if _inert:
		return
	if held != null:
		_on_download_complete(model_name, false, held.error)
		return
	if _models == null:
		_post_download_failure.call_deferred(model_name, _no_connection_reply().error)
		return
	_models.download_model(model_name)


func _finish_string_storage(storage_name: String, err: TryllError) -> TryllError:
	if _inert:
		return err
	string_storage_changed.emit(storage_name, err.is_ok())
	if not err.is_ok():
		_raise_unless_drain(err)
	return err


func _finish_embedded(storage_name: String, reply: TryllReply) -> TryllReply:
	var err := _error_of(reply)
	if _inert:
		return reply
	if not err.is_ok():
		embedded_string_storage_changed.emit(storage_name, 0, false)
		_raise_unless_drain(err)
		return reply
	var value: Dictionary = reply.value if reply.value is Dictionary else {}
	var reported := str(value.get("name", ""))
	if reported.is_empty():
		reported = storage_name
	embedded_string_storage_changed.emit(reported, int(value.get("record_count", 0)), true)
	return reply


func _service_for_call(service_name: String) -> Object:
	if _inert:
		return null
	var service: Variant = _services.get(service_name, null)
	return service as Object if service is Object and is_instance_valid(service) else null


func _missing_service_reply(service_name: String) -> TryllReply:
	var tree := get_tree() if is_inside_tree() else Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.process_frame
	if _inert:
		return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE)
	return TryllReply.fail(-1, SERVICE_NOT_INSTALLED % service_name)


static func _as_reply(result: Variant, service_name: String) -> TryllReply:
	if result is TryllReply:
		return result
	return TryllReply.fail(-1, "The Tryll %s service returned no reply" % service_name)


func _forward_memory(method: StringName, args: Array) -> TryllReply:
	var service := _service_for_call(SERVICE_MEMORY)
	if service == null:
		var missing: TryllReply = await _missing_service_reply(SERVICE_MEMORY)
		return missing
	var result: Variant = await service.callv(method, args)
	return _as_reply(result, SERVICE_MEMORY)

# -- Internals: localized text and catalog ------------------------------------


# Per frame: follows tryll/language/text_provider without loading it every frame. A changed path is resolved at once;
# a path that resolved to nothing (missing or not loadable file) is loaded again only after its file changed, checked
# every TEXT_PROVIDER_RECHECK_SECONDS. An override set on text_provider rebinds through its setter.
func _poll_text_provider() -> void:
	if _text_provider_overridden or _shut_down:
		return
	var path := TryllSettings.text_provider_path()
	if _provider_path_resolved and path == _resolved_provider_path:
		if path.is_empty() or _bound_text_provider != null:
			return
		var now := Time.get_ticks_msec()
		if now < _provider_recheck_due_msec:
			return
		_provider_recheck_due_msec = now + int(TEXT_PROVIDER_RECHECK_SECONDS * 1000.0)
		if _provider_file_stamp(path) == _resolved_provider_stamp:
			return
	_resolve_text_provider()


# Loads the provider of the current setting (or takes the override) and binds it, remembering what was resolved.
func _resolve_text_provider() -> void:
	var path := TryllSettings.text_provider_path()
	# Unset first, so get_text_provider loads the setting instead of returning the provider bound so far.
	_provider_path_resolved = false
	_bind_text_provider()
	_resolved_provider_path = path
	_provider_path_resolved = true
	_resolved_provider_stamp = _provider_file_stamp(path)
	_provider_recheck_due_msec = Time.get_ticks_msec() + int(TEXT_PROVIDER_RECHECK_SECONDS * 1000.0)


# Modification time of the provider file, 0 when it does not exist (or the path is empty or an unknown uid).
static func _provider_file_stamp(path: String) -> int:
	var file_path := path
	if file_path.begins_with("uid://"):
		var id := ResourceUID.text_to_id(file_path)
		file_path = ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else ""
	if file_path.is_empty() or not FileAccess.file_exists(file_path):
		return 0
	return FileAccess.get_modified_time(file_path)


func _bind_text_provider() -> void:
	if _inert or not _primary or _shut_down:
		return
	var current := get_text_provider()
	if current == _bound_text_provider:
		return
	_unbind_text_provider()
	_bound_text_provider = current
	if current != null and current.has_signal(&"locale_changed"):
		current.connect(&"locale_changed", _on_text_locale_changed)


func _unbind_text_provider() -> void:
	if _bound_text_provider == null:
		return
	if is_instance_valid(_bound_text_provider) and _bound_text_provider.has_signal(&"locale_changed") \
			and _bound_text_provider.is_connected(&"locale_changed", _on_text_locale_changed):
		_bound_text_provider.disconnect(&"locale_changed", _on_text_locale_changed)
	_bound_text_provider = null


# The provider's language, else tryll/language/locale.
func _provider_or_settings_locale() -> String:
	var from_provider := _locale_of(get_text_provider())
	if not from_provider.is_empty():
		return from_provider
	return TryllSettings.locale()


static func _locale_of(provider: Object) -> String:
	if provider == null or not provider.has_method(&"get_current_locale"):
		return ""
	var value: Variant = provider.call(&"get_current_locale")
	return "" if value == null else str(value)


func _on_text_locale_changed() -> void:
	var provider := _bound_text_provider
	if provider == null or _inert:
		return
	if is_session_ready() and not _session_locale_explicit:
		request_set_session_locale(_provider_or_settings_locale())
	_refresh_localized_texts(provider)


# One refresh at a time; a change during a refresh runs one more pass afterwards.
func _refresh_localized_texts(provider: Object) -> void:
	if _localized_refresh_running:
		_localized_refresh_queued = true
		return
	_localized_refresh_running = true
	while true:
		_localized_refresh_queued = false
		var current := _bound_text_provider if _bound_text_provider != null else provider
		if current == null:
			break
		await localized_agents.refresh_all(current, _on_localized_failed, _on_localized_applied)
		if not _localized_refresh_queued:
			break
	_localized_refresh_running = false


func _refresh_one_localized(target: Object, provider: Object) -> void:
	await localized_agents.refresh(target, provider, _on_localized_failed, _on_localized_applied)


func _note_turn_ended_async(target: Object, provider: Object) -> void:
	await localized_agents.note_turn_ended(target, provider, _on_localized_failed, _on_localized_applied)


func _on_localized_failed(target: Object, err: TryllError) -> void:
	if not _inert:
		localized_text_failed.emit(target, err)


func _on_localized_applied(target: Object) -> void:
	if not _inert:
		localized_text_applied.emit(target)


func _on_user_catalog_changed() -> void:
	relaunch_spawned_server(CATALOG_SAVED_REASON)


# One request waiting for the connection that is being opened; answered once.
class _OpenWait:
	extends RefCounted

	signal finished(reply: TryllReply)

	var _done: bool = false

	func resolve(reply: TryllReply) -> void:
		if _done:
			return
		_done = true
		finished.emit(reply)
