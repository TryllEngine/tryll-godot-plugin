# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The client's "agents" service: creates agents, keeps the live handles and dispatches their node events.
##
## [TryllClientNode] loads this script when it exists and forwards [method TryllClientNode.request_create_agent],
## [method TryllClientNode.try_get_agent] and [method TryllClientNode.snapshot_registered_agents] to it (master design
## 6.5). Game code never talks to it directly.
## [br][br]
## [b]Create[/b] (spec 01 2.8): the voice is copied before anything waits; a graph with ticked localized fields is
## resolved on a copy with the client's text provider (a failure returns its error and sends nothing); diagnostics
## are turned on while the client's diagnostics demand is active; then the agent is created. The new
## [TryllAgentHandle] gets a params baseline per node (a copy of what was sent), its text source, and is tracked for
## language changes when it has localized fields.
## [br][br]
## [b]Node events[/b] (spec 01 2.13) are decoded once per event, raise the client's typed signals
## ([signal TryllClientNode.tool_call] always; [signal TryllClientNode.intent_classified],
## [signal TryllClientNode.intent_llm_classified] and [signal TryllClientNode.paused] when connected), then
## [signal TryllClientNode.node_event] when no connected typed signal took the event, and finally reach the handle.
## Client [signal TryllClientNode.paused] listeners run before the handle's automatic tool resume.
## [br][br]
## [b]Teardown[/b]: when the connection closes or drops, every handle becomes invalid and is dropped without a destroy
## request; the server releases those agents with the session.

## Option keys [method create] understands.
const OPTION_KEYS := [
	"enable_diagnostics", "maintain_dialogue_history", "variables", "kv_cache_initialization", "workload",
	"text_table", "asset_name", "voice", "timeout_sec", "display_name",
]

## The client this service belongs to.
var client: TryllClientNode = null

var _agents: TryllNativeAgents = null
var _bound_connection: TryllNativeConnection = null
# agent id -> TryllAgentHandle
var _handles: Dictionary = {}
# agent id -> TryllNativeAgent, kept until its destroyed signal arrived
var _destroying: Dictionary = {}
var _had_connection: bool = false
var _teardown_generation: int = 0


## Service contract: made by the client with itself.
func _init(owner_client: TryllClientNode = null) -> void:
	client = owner_client

# -- Service contract ---------------------------------------------------------


## Service contract: a connection is ready; agents are created on it from now on.
func on_connected(conn: TryllNativeConnection) -> void:
	_bind(conn)


## Service contract: the connection closed, dropped or was replaced. Every handle becomes invalid and is released
## one frame later, after the client closed the connection, so dropping it sends no destroy request.
func on_teardown(_reason: TryllError) -> void:
	_teardown_generation += 1
	var retired: Array = []
	for handle: TryllAgentHandle in _handles.values():
		handle.invalidate_for_teardown()
		retired.append(handle)
	_handles.clear()
	_agents = null
	_bound_connection = null
	_release_later(retired)


## True while handles of the current connection are registered (the client's "had a session" rule).
func has_live_handles() -> bool:
	return not _handles.is_empty()

# -- Forwarded calls ----------------------------------------------------------


## Creates an agent from [param graph]. Awaitable; the reply value is a [TryllAgentHandle]. [param options]:
## [code]enable_diagnostics: bool, maintain_dialogue_history: bool = true, variables: Array[TryllVariableDecl],
## kv_cache_initialization: int, workload: int, text_table: String (absent keeps the graph's), asset_name: String
## (used in Text ID errors), voice: TryllVoiceProfile[/code], plus [code]timeout_sec: float[/code] (creation bound,
## default 300) and [code]display_name: String[/code] (the handle's label). A failure is returned, never raised on
## the client's error signal.
func create(graph: TryllGraphDescription, options: Dictionary = {}) -> TryllReply:
	for key: Variant in options:
		if not OPTION_KEYS.has(str(key)):
			TryllLog.warning("request_create_agent: unknown option '%s' is ignored" % key)
	if graph == null:
		await _next_frame()
		return TryllReply.fail(TryllErrorCode.INVALID_PARAM_VALUE, "request_create_agent: graph is null")
	var bad_type := _option_type_error(options)
	if not bad_type.is_empty():
		await _next_frame()
		return TryllReply.fail(-1, "request_create_agent: %s" % bad_type)

	# The voice is copied before anything waits, so later edits of the asset cannot change what is sent.
	var voice_option: Variant = options.get("voice", null)
	var voice_snapshot: TryllVoiceProfile = (voice_option as TryllVoiceProfile).clone_deep() if voice_option is TryllVoiceProfile else null
	var voice_data: Variant = voice_snapshot.to_native() if voice_snapshot != null else null
	var asset_name := str(options.get("asset_name", ""))
	var text_table_option: Variant = options.get("text_table", null)
	var text_table := str(text_table_option) if text_table_option != null else graph.text_table

	var to_send := graph
	var track := false
	var resolved_locale := ""
	if TryllTextResolver.graph_has_ticked_fields(graph):
		# The asset graph is shared: resolve a copy, so the asset keeps its Text IDs and the wire sees plain text.
		to_send = graph.clone_deep()
		to_send.text_table = text_table
		var provider := client.get_text_provider() if _client_alive() else null
		resolved_locale = _locale_of(provider)
		var generation := _teardown_generation
		var resolved: TryllTextResolver.Result = await TryllTextResolver.resolve(to_send, provider, asset_name, false)
		if not resolved.error.is_ok():
			return TryllReply.fail(resolved.error.code, resolved.error.message)
		track = resolved.any_ticked
		if generation != _teardown_generation:
			return _drop_reply()

	var diagnostics := bool(options.get("enable_diagnostics", false))
	if _client_alive() and client.diagnostics_demand != null and client.diagnostics_demand.is_active():
		diagnostics = true
	var native_options := {
		"enable_diagnostics": diagnostics,
		"maintain_dialogue_history": bool(options.get("maintain_dialogue_history", true)),
		"variables": _native_variables(options.get("variables", null)),
		"kv_cache_initialization": int(options.get("kv_cache_initialization", 0)),
		"workload": int(options.get("workload", 0)),
		"voice": voice_data,
	}
	if options.has("timeout_sec"):
		native_options["timeout_sec"] = float(options["timeout_sec"])

	var agents := _current_agents()
	if agents == null:
		await _next_frame()
		return _drop_reply() if _had_connection else TryllReply.fail(TryllErrorCode.CONNECTION_FAILED, TryllClientNode.NOT_CONNECTED_MESSAGE)
	var generation_at_send := _teardown_generation
	var reply: TryllReply = await TryllAsync.wait(agents.create_agent(to_send.to_native(), native_options))
	if not reply.is_ok():
		return reply
	var native := reply.value as TryllNativeAgent
	if native == null:
		return TryllReply.fail(-1, "request_create_agent: the native layer returned no agent")
	if generation_at_send != _teardown_generation or not native.is_valid():
		# The connection closed while the create was in flight: the agent went with it.
		return _drop_reply()

	var handle := TryllAgentHandle.new(native, client, diagnostics, voice_snapshot)
	handle.display_name = str(options.get("display_name", ""))
	handle.attach_registry(self)
	_register(handle, native)
	for node: TryllNodeDescription in to_send.nodes:
		if node != null and node.params != null:
			handle.set_node_params_baseline(node.node_name, node.params.clone_deep() as TryllNodeParams)
	handle.set_text_source(text_table, asset_name)
	if track and _client_alive():
		client.track_localized_agent(handle, resolved_locale)
	return TryllReply.ok(handle)


## The live handle with [param agent_id], or null.
func try_get(agent_id: int) -> Object:
	return _handles.get(agent_id, null)


## The registered agents as [code]{agent_id, label_hint, created_with_diagnostics,
## created_before_diagnostics_capture}[/code] ([code]label_hint[/code] is the handle's display name, empty when unset).
func snapshot() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for handle: TryllAgentHandle in _handles.values():
		result.append({
			"agent_id": handle.get_agent_id(),
			"label_hint": handle.display_name,
			"created_with_diagnostics": handle.created_with_diagnostics,
			"created_before_diagnostics_capture": handle.created_before_diagnostics_capture,
		})
	return result

# -- Called by TryllAgentHandle -----------------------------------------------


## [TryllAgentHandle.dispose]: forgets the handle at once and keeps [param native] until the server answered the
## destroy, which then emits [signal TryllClientNode.agent_destroyed] (or reports the error).
func note_disposed(handle: TryllAgentHandle, agent_id: int, native: Object) -> void:
	if _handles.get(agent_id, null) == handle:
		_handles.erase(agent_id)
	if _client_alive() and client.localized_agents != null:
		client.localized_agents.forget(handle)
	if native == null or not native.has_signal(&"destroyed"):
		return
	_destroying[agent_id] = native
	var on_destroyed := _on_native_destroyed.bind(agent_id)
	if not native.is_connected(&"destroyed", on_destroyed):
		native.connect(&"destroyed", on_destroyed, CONNECT_ONE_SHOT)

# -- Internals ----------------------------------------------------------------


func _bind(conn: TryllNativeConnection) -> void:
	if conn == null:
		return
	if conn == _bound_connection and _agents != null:
		return
	_had_connection = true
	_bound_connection = conn
	_agents = TryllNativeAgents.new()
	_agents.bind(conn)


# The natives bound to the client's current connection (bound now when a connection is still being opened).
func _current_agents() -> TryllNativeAgents:
	if not _client_alive():
		return null
	var conn := client.get_connection()
	if conn == null:
		return null
	_bind(conn)
	return _agents


func _register(handle: TryllAgentHandle, native: TryllNativeAgent) -> void:
	var agent_id := handle.get_agent_id()
	if agent_id == 0:
		return
	_handles[agent_id] = handle
	native.node_event.connect(_on_native_node_event.bind(agent_id))


func _on_native_node_event(node_name: String, event_type: String, kv: Dictionary, agent_id: int) -> void:
	var decoded := TryllNodeEventDecoder.decode(node_name, event_type, kv)
	var kind := int(decoded["kind"])
	var tool_listener := false
	var paused_listener := false
	if _client_alive():
		var dispatched := false
		match kind:
			TryllNodeEventDecoder.Kind.TOOL_CALL:
				tool_listener = _client_listens(&"tool_call")
				client.tool_call.emit(agent_id, decoded["tool_call"])
				dispatched = tool_listener
			TryllNodeEventDecoder.Kind.INTENT_CLASSIFIED:
				if _client_listens(&"intent_classified"):
					client.intent_classified.emit(agent_id, decoded["intent"])
					dispatched = true
			TryllNodeEventDecoder.Kind.INTENT_LLM_CLASSIFIED:
				if _client_listens(&"intent_llm_classified"):
					client.intent_llm_classified.emit(agent_id, decoded["intent_llm"])
					dispatched = true
			TryllNodeEventDecoder.Kind.PAUSED:
				# Client listeners run first, before the handle's automatic resume.
				paused_listener = _client_listens(&"paused")
				if paused_listener:
					client.paused.emit(agent_id, node_name, str(decoded["pending_exit"]))
					dispatched = true
		if not dispatched and _client_alive():
			client.node_event.emit(agent_id, node_name, event_type, decoded["kv"])
	var handle: TryllAgentHandle = _handles.get(agent_id, null)
	if handle == null:
		return
	var session_listener := false
	if kind == TryllNodeEventDecoder.Kind.PAUSED:
		session_listener = paused_listener
	elif kind == TryllNodeEventDecoder.Kind.TOOL_CALL:
		session_listener = tool_listener
	handle.handle_node_event(decoded, session_listener)


func _on_native_destroyed(err: TryllError, agent_id: int) -> void:
	_destroying.erase(agent_id)
	if not _client_alive():
		return
	if err == null or err.is_ok():
		client.agent_destroyed.emit(agent_id)
	elif not TryllAgentHandle.is_local_terminal(err):
		client.raise_error(err)


func _client_listens(signal_name: StringName) -> bool:
	return client.get_signal_connection_list(signal_name).size() > 0


func _client_alive() -> bool:
	return client != null and is_instance_valid(client)


func _drop_reply() -> TryllReply:
	return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, TryllClientNode.DROPPED_MESSAGE)


func _next_frame() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.process_frame


# Keeps [param items] until the next frame. Static, so the release does not depend on this service still existing.
static func _release_later(items: Array) -> void:
	if items.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	tree.process_frame.connect(func() -> void: items.clear(), CONNECT_ONE_SHOT)


static func _native_variables(value: Variant) -> Array:
	var result: Array = []
	if not value is Array:
		return result
	for entry: Variant in value:
		if entry is TryllVariableDecl:
			result.append((entry as TryllVariableDecl).to_native())
		elif entry is Dictionary:
			result.append((entry as Dictionary).duplicate(true))
	return result


static func _option_type_error(options: Dictionary) -> String:
	var voice: Variant = options.get("voice", null)
	if voice != null and not voice is TryllVoiceProfile:
		return "option 'voice' must be a TryllVoiceProfile"
	var variables: Variant = options.get("variables", null)
	if variables != null and not variables is Array:
		return "option 'variables' must be an Array of TryllVariableDecl"
	var table: Variant = options.get("text_table", null)
	if table != null and not (table is String or table is StringName):
		return "option 'text_table' must be a String"
	for key: String in ["kv_cache_initialization", "workload"]:
		if options.has(key) and not options[key] is int:
			return "option '%s' must be an int" % key
	return ""


static func _locale_of(provider: Object) -> String:
	if provider == null or not provider.has_method(&"get_current_locale"):
		return ""
	var value: Variant = provider.call(&"get_current_locale")
	return "" if value == null else str(value)
