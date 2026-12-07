# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllAgentHandle
extends RefCounted
## One agent on the Tryll server: turns, pause and resume, tools, params, voice, KV cache and dialog.
##
## Create it with [method TryllClientNode.request_create_agent] (a [code]TryllAgent[/code] node does that for
## you). The caller owns a handle made that way and must call [method dispose] when done; a handle that is
## dropped without [method dispose] keeps its server agent until the session closes.
## [codeblock]
## var reply: TryllReply = await TryllClientNode.get_instance().request_create_agent(workflow.graph, {
##     "variables": workflow.variables, "text_table": workflow.text_table})
## if not reply.is_ok():
##     push_warning(reply.error.message)
##     return
## var agent: TryllAgentHandle = reply.value
## agent.answer_text.connect(func(node: String, text: String, is_delta: bool, is_final: bool) -> void: print(text))
## agent.register_tool("open_door", func(call: TryllToolCall) -> String: return "the door is open")
## agent.variables.set_int("gold", 12)
## agent.send_message("Hello")
## [/codeblock]
## [b]Turns.[/b] [method send_message] starts a turn; staged variable writes are sent first. The answer arrives on
## [signal answer_text] and the turn ends with [signal turn_complete]. A turn the server refuses (for example
## [code]AGENT_BUSY[/code] while a turn runs or is paused) reports [signal error] only; a turn that fails on the
## server reports [signal error] and then [signal turn_complete] with [code]TryllEnums.TURN_STATUS_ERROR[/code].
## [br][br]
## [b]Pause and tools.[/b] A Pause node or a pausing tool call holds the turn open until [method resume] (or
## [method resume_with_tool_results]). [method register_tool] installs a handler per tool name: when every call of a
## paused batch has a handler and every handler returns a [String], the batch resumes by itself. A batch with a
## call that has no handler stays entirely manual. A handler failure is reported on [signal tool_handler_error]
## and [signal error] and the turn stays paused; [method retry_paused_tool_batch] tries again without re-running
## the handlers that already succeeded. When nothing can resume a pause, a warning is logged.
## [br][br]
## [b]Results.[/b] Methods that return [TryllError] or [TryllReply] are awaitable. A call on a handle that is not
## valid returns [code]TryllErrorCode.INVALID_AGENT_ID[/code] [code]"Agent not ready"[/code] at once; calls still
## pending when the handle is disposed end with [code]"Agent destroyed"[/code]. A dropped or closed connection
## invalidates the handle ([method is_valid] false, [member agent_id] 0) without destroying anything on the server;
## pending calls then end with [code]CONNECTION_DROPPED[/code]. Resume, params and variable failures are also
## reported on the client's [signal TryllClientNode.error] signal, except for such drain errors.
## [br][br]
## Every signal arrives on the main thread. Call every method from the main thread.

## Answer text of node [param node_name]: [param is_delta] [code]true[/code] means [param text] is the next chunk,
## [code]false[/code] the whole text so far; [param is_final] marks the node's last chunk.
signal answer_text(node_name: String, text: String, is_delta: bool, is_final: bool)
## The turn ended. [param status] is a [code]TryllEnums.TURN_STATUS_*[/code] value; [param debug_info] is the
## per-node diagnostics JSON when the agent was created with diagnostics, else empty.
signal turn_complete(status: int, debug_info: String, tokens_generated: int)
## An error of this agent: a refused or failed turn, a rejected variable flush, a tool handler failure, or the
## connection dropping during a turn. Not emitted for the results of awaited calls (they return their error).
signal error(error: TryllError)
## Emitted once per speaking turn, before the first [signal tts_audio] chunk.
signal tts_audio_format(node_name: String, sample_rate: int, channels: int, bits_per_sample: int)
## One chunk of synthesized speech: 16-bit little-endian PCM at the rate of [signal tts_audio_format]. The stream
## ends with [signal turn_complete].
signal tts_audio(node_name: String, pcm16: PackedByteArray)
## Viseme events after each synthesized sentence, as an Array of [code]{sample_offset, viseme, weight}[/code].
signal tts_visemes(node_name: String, events: Array)
## A registered tool handler failed, or the automatic resume of its batch was rejected. The turn stays paused.
## Also emitted on [signal error].
signal tool_handler_error(error: TryllError)
## A ToolCall node of this agent asked the game to run a tool. A connection here suppresses [signal node_event]
## for that event.
signal tool_call(tool_call: TryllToolCall)
## An embedding ClassifyIntent node of this agent picked an intent.
signal intent_classified(classification: TryllIntentClassification)
## A ClassifyIntentLLM node of this agent picked an intent.
signal intent_llm_classified(classification: TryllIntentLlmClassification)
## This agent's turn paused after [param node_name]; [param pending_exit] is the route it takes on [method resume].
signal paused(node_name: String, pending_exit: String)
## A node event that no typed signal of this handle handled ([param kv] maps String keys to String values). The
## client's own [signal TryllClientNode.node_event] does not suppress it, and the reverse.
signal node_event(node_name: String, event_type: String, kv: Dictionary)

## Message of a call on a handle that is not valid.
const AGENT_NOT_READY := "Agent not ready"
## Message of the calls still pending when the handle is disposed.
const AGENT_DESTROYED := "Agent destroyed"
## Message of a tool handler failure (%s = why).
const TOOL_HANDLER_FAILED := "Tool handler failed; turn remains paused: %s"
## Asset name used in Text ID errors when none was given.
const DEFAULT_TEXT_ASSET_NAME := "workflow"
## Warning logged when a pause cannot be resumed by anything (%s = node name).
const UNRESUMABLE_WARNING := "Turn paused at node '%s' and nothing can resume it: no paused handler is connected, " + \
	"no tool-call handler received a call for this pause, and no registered tool handler covers it. The turn stays " + \
	"open and further send_message calls fail with AgentBusy. Connect to the paused signal of TryllAgent, " + \
	"TryllAgentHandle or TryllClientNode and call resume(), handle the tool call and call resume_with_tool_result(s), " + \
	"or register_tool a handler for every tool in the batch."

## Optional editor label of this agent (the [code]TryllAgent[/code] node sets its node name). Not sent to the server.
var display_name: String = ""

## True when the Agent Log started capturing after this agent was created (its first turns have no diagnostics).
var created_before_diagnostics_capture: bool = false

## Optional [code]func(signal_name: StringName) -> bool[/code] asked by the "has a listener" rules: true when the
## owner of this callable listens to that signal by other means. Connections whose target is the probe's own
## object are not counted; the probe answers for that object (the [code]TryllAgent[/code] node forwards the
## signals of its handle this way).
var listener_probe: Callable = Callable()

## Server id of this agent; 0 once the handle was disposed or its connection closed.
var agent_id: int:
	get:
		return _agent_id

## The local mirror of this agent's declared variables.
var variables: TryllAgentVariables:
	get:
		return _variables

## Delivery mode last accepted by the server; empty means the voice's neutral delivery.
var delivery_mode: String:
	get:
		return _delivery_mode

## Copy of the voice last accepted by the server, or null for an agent without voice.
var voice: TryllVoiceProfile:
	get:
		return _voice.clone_deep() if _voice != null else null

## Node the current turn is paused after; empty when the turn is not paused. Covers Pause nodes and pausing tool
## calls.
var paused_node: String:
	get:
		return _paused_node

## True when the agent was created with diagnostics (its turns carry debug info).
var created_with_diagnostics: bool:
	get:
		return _created_with_diagnostics

var _native: Object = null
var _client: Object = null
var _registry_ref: WeakRef = null
var _agent_id: int = 0
var _disposed: bool = false
var _created_with_diagnostics: bool = false
var _variables: TryllAgentVariables = null
var _delivery_mode: String = ""
var _voice: TryllVoiceProfile = null
var _paused_node: String = ""

var _params_baseline: Dictionary = {}
var _text_table: String = ""
var _text_asset_name: String = DEFAULT_TEXT_ASSET_NAME

var _inflight_lifecycle: int = 0
var _tool_handlers: Dictionary = {}
var _paused_batch_generation: int = 0
var _pending_tool_calls: Array[TryllToolCall] = []
var _pending_batch_observed: bool = false
var _paused_tool_calls: Array[TryllToolCall] = []
# call_id -> result text produced by a handler for the retained batch.
var _paused_tool_results: Dictionary = {}


# One call of a tool handler.
class _HandlerRun:
	extends RefCounted
	signal finished
	var done: bool = false
	var value: Variant = null


# The handlers of one paused batch that did not finish in the call that started them.
class _PendingBatch:
	extends RefCounted
	var generation: int = 0
	var calls: Array[TryllToolCall] = []
	# call_id -> handler result
	var values: Dictionary = {}
	var remaining: int = 0


## Made by the agents service. [param native] is the [TryllNativeAgent] (any object with its methods and signals
## works, which tests use), [param client] the owning client (may be null), [param voice] the voice the agent was
## created with (copied).
func _init(native: Object = null, client: Object = null, with_diagnostics: bool = false,
		created_voice: TryllVoiceProfile = null) -> void:
	_native = native
	_client = client
	_created_with_diagnostics = with_diagnostics
	_variables = TryllAgentVariables.new(self)
	_voice = created_voice.clone_deep() if created_voice != null else null
	_delivery_mode = _initial_mode_of(_voice)
	if native == null:
		return
	_agent_id = int(native.call(&"get_agent_id"))
	_connect_native(&"answer_text", _on_native_answer_text)
	_connect_native(&"turn_complete", _on_native_turn_complete)
	_connect_native(&"error", _on_native_error)
	_connect_native(&"tts_audio_format", _on_native_tts_audio_format)
	_connect_native(&"tts_audio", _on_native_tts_audio)
	_connect_native(&"tts_visemes", _on_native_tts_visemes)

# -- State --------------------------------------------------------------------


## The server id of this agent (0 once the handle is no longer valid).
func get_agent_id() -> int:
	return _agent_id


## True until [method dispose] or until the connection closes or drops.
func is_valid() -> bool:
	return not _disposed and _agent_id != 0 and _native != null


## The native agent behind this handle (a [TryllNativeAgent]); null for a handle made without one.
func get_native() -> Object:
	return _native


## True while a paused tool-call batch is retained: surfaced by the current pause and not yet cleared by a
## successful resume, the turn's end, [method dispose] or a closed connection.
func has_paused_tool_batch() -> bool:
	return not _paused_tool_calls.is_empty()


## True when no resume, params, voice, KV, dialog or variables call is in flight, the turn is not paused and no
## tool call waits for its pause. A running [method send_message] turn is not counted.
func is_lifecycle_idle() -> bool:
	return _paused_node.is_empty() and _paused_tool_calls.is_empty() and _inflight_lifecycle == 0 \
		and _pending_tool_calls.is_empty()


## Number of resume, params, voice, KV, dialog and variables calls in flight.
func get_inflight_lifecycle_count() -> int:
	return _inflight_lifecycle

# -- Turns --------------------------------------------------------------------


## Sends a user message and starts a turn. Staged variable writes are sent first. Does nothing when the handle is
## not valid or [param text] is empty.
func send_message(text: String) -> void:
	if not is_valid() or text.is_empty():
		return
	_native.call(&"send_text", text)


## Stops the running turn; it ends with [signal turn_complete] and [code]TryllEnums.TURN_STATUS_CANCELLED[/code].
## [param mode] is a [code]TryllEnums.CANCEL_MODE_*[/code] value (keep or discard the interrupted interaction).
## Staged variable writes are not sent. Does nothing when the handle is not valid or the agent is idle.
func cancel(mode: int = TryllEnums.CANCEL_MODE_STOP_AND_KEEP) -> void:
	if not is_valid():
		return
	_native.call(&"cancel", mode)

# -- Pause, resume and tools --------------------------------------------------


## Continues a paused turn. An empty [param resume_node] follows the paused node's pending exit; a node name
## jumps to that node. Staged variable writes are sent first. Awaitable; fails with
## [code]AGENT_NOT_PAUSED[/code] when the turn is not paused and [code]UNKNOWN_NODE[/code] for an unknown node.
func resume(resume_node: String = "") -> TryllError:
	if not is_valid():
		return _not_ready()
	var err := await _ack(_native.call(&"resume", resume_node), true)
	if err.is_ok():
		_paused_node = ""
	return err


## Continues a turn paused by a tool call with one result [param result]
## ([code]{call_id: String, result: String}[/code]; an empty Dictionary sends no result). Awaitable.
func resume_with_tool_result(result: Dictionary, resume_node: String = "") -> TryllError:
	var results: Array = [] if result.is_empty() else [result]
	var err: TryllError = await resume_with_tool_results(results, resume_node)
	return err


## Continues a turn paused by a tool call with the results of the whole batch: an Array of
## [code]{call_id: String, result: String}[/code] ([code]null[/code] entries are skipped). Awaitable; results the
## server cannot match fail with [code]INVALID_TOOL_RESULTS[/code].
func resume_with_tool_results(results: Array, resume_node: String = "") -> TryllError:
	if not is_valid():
		return _not_ready()
	var wire: Array = []
	for entry: Variant in results:
		if entry != null:
			wire.append(entry)
	var err := await _ack(_native.call(&"resume_with_tool_results", wire, resume_node), true)
	if err.is_ok():
		_paused_node = ""
	return err


## Installs [param handler] for the tool [param tool_name] (the last registration per name wins). The handler is
## [code]func(call: TryllToolCall) -> String[/code] and may [code]await[/code]. It runs when a paused batch in which
## every call has a handler arrives; once every handler of the batch returned a [String], the batch resumes with
## the results. Returning anything else (a not-ok [TryllError] gives its message) is a handler failure. Returns
## [code]INVALID_PARAM_VALUE[/code] for an empty name or an invalid callable.
func register_tool(tool_name: String, handler: Callable) -> TryllError:
	if tool_name.is_empty():
		var empty := TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE, "Tool name must not be empty")
		TryllLog.error("register_tool: %s" % empty.message)
		return empty
	if not handler.is_valid():
		var invalid := TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE, "Tool handler for '%s' is not a valid Callable" % tool_name)
		TryllLog.error("register_tool: %s" % invalid.message)
		return invalid
	_tool_handlers[tool_name] = handler
	return TryllError.ok()


## Removes the handler of [param tool_name]. Returns false when none was registered.
func unregister_tool(tool_name: String) -> bool:
	return _tool_handlers.erase(tool_name)


## True when a handler is registered for [param tool_name].
func has_tool(tool_name: String) -> bool:
	return _tool_handlers.has(tool_name)


## Tries the retained paused batch again: handlers that already produced a result are skipped, the others run,
## and a new resume is sent. Does nothing without a retained batch ([method has_paused_tool_batch]).
func retry_paused_tool_batch() -> void:
	if _paused_tool_calls.is_empty():
		return
	_run_paused_batch()

# -- Params -------------------------------------------------------------------


## Replaces the params of node [param node_name] with [param params] (the whole params of that node). Allowed while
## idle or paused; a running turn fails with [code]AGENT_BUSY[/code], a structural change with
## [code]PARAM_NOT_MUTABLE[/code]. Ticked localized fields are resolved first on a copy, with the client's text
## provider and this agent's text table. On success the node's baseline becomes a copy of what was sent. Awaitable.
## Start from [method get_node_params_baseline]:
## [codeblock]
## var params := agent.get_node_params_baseline("Answer") as TryllGenerateParams
## params.system_prompt = "You are grumpy."
## var err: TryllError = await agent.change_params("Answer", params)
## [/codeblock]
func change_params(node_name: String, params: TryllNodeParams) -> TryllError:
	if not is_valid():
		return _not_ready()
	if params != null and TryllTextResolver.has_ticked_fields(params):
		var copy := params.clone_deep() as TryllNodeParams
		var graph := TryllGraphDescription.new()
		graph.text_table = _text_table
		var node := TryllNodeDescription.new()
		node.node_name = node_name
		node.params = copy
		graph.nodes.append(node)
		var resolved: TryllTextResolver.Result = await TryllTextResolver.resolve(graph, _text_provider(), _text_asset_name, false)
		if not resolved.error.is_ok():
			_raise(resolved.error)
			return resolved.error
		if not is_valid():
			return _not_ready()
		var sent: TryllError = await _send_change_params(node_name, copy, true)
		return sent
	var err: TryllError = await _send_change_params(node_name, params, true)
	return err


## A deep copy of the params last sent for [param node_name] (at creation or by [method change_params]), or null.
func get_node_params_baseline(node_name: String) -> TryllNodeParams:
	var params: Variant = _params_baseline.get(node_name, null)
	if params is TryllNodeParams:
		return (params as TryllNodeParams).clone_deep() as TryllNodeParams
	return null


## Names of the nodes that have a params baseline.
func get_baseline_node_names() -> PackedStringArray:
	return PackedStringArray(_params_baseline.keys())


## Table the text provider gets with every Text ID of this agent.
func get_text_table() -> String:
	return _text_table


## Asset name used in this agent's Text ID errors.
func get_text_asset_name() -> String:
	return _text_asset_name


## Sends params the localized-text tracker already resolved: no second resolve, no client error (an
## [code]AGENT_BUSY[/code] answer is expected there). Calls [param on_complete] with the [TryllError] once.
func send_resolved_params(node_name: String, params: TryllNodeParams, on_complete: Callable) -> void:
	var err: TryllError = await _send_change_params(node_name, params, false)
	if on_complete.is_valid():
		on_complete.call(err)

# -- Voice --------------------------------------------------------------------


## Replaces this agent's voice. Allowed while idle or paused (a running turn fails with [code]AGENT_BUSY[/code]);
## a profile the loaded model cannot use fails with [code]INVALID_VOICE_PROFILE[/code] and the old voice stays.
## The active delivery mode survives when the new profile has a mode of that name, else the new default applies.
## Awaitable.
func set_voice(profile: TryllVoiceProfile) -> TryllError:
	if profile == null:
		return TryllError.make(TryllErrorCode.INVALID_VOICE_PROFILE, "Voice profile is null")
	var snapshot := profile.clone_deep()
	var err: TryllError = await set_voice_native(snapshot.to_native())
	if not err.is_ok():
		return err
	var previous := _delivery_mode
	_voice = snapshot
	if not previous.is_empty() and previous != TryllVoiceProfile.NEUTRAL_MODE and _voice.find_mode(previous) == null:
		_delivery_mode = _initial_mode_of(_voice)
	return err


## Replaces this agent's voice with a voice Dictionary ([method TryllVoiceProfile.to_native] form). Unlike
## [method set_voice] it does not update [member voice]. Staged variable writes are sent right before the voice
## request, as for a message. Awaitable.
func set_voice_native(voice_data: Dictionary) -> TryllError:
	if not is_valid():
		return _not_ready()
	# Unity flushes staged variables before SetAgentVoice (a lifecycle call, spec 01 2.x); tryll_client's
	# SetVoiceAsync does not, so flush here on the same connection, right before the voice request. Not marked
	# standalone: the observation hub takes the voice request as the flush's carrier (design 4.12). A rejected
	# flush is reported on the native agent's error() signal, which the handle forwards.
	if bool(_native.call(&"var_is_dirty")):
		_native.call(&"var_flush")
	var reply := await run_lifecycle(_native.call(&"set_voice", voice_data))
	var err := _error_of(reply)
	if err.is_ok() and reply.value is String and not str(reply.value).is_empty():
		TryllLog.verbose("SetAgentVoice (agent %d): %s" % [_agent_id, reply.value])
	return err


## Picks the delivery mode [param mode] of the voice (one of its delivery modes, or [code]"neutral"[/code]) with
## [param intensity] (0 to 1). It applies from the next sentence, also during a turn; staged variables are not sent.
## Fails with [code]UNKNOWN_DELIVERY_MODE[/code] or [code]AGENT_VOICE_REQUIRED[/code]. Awaitable.
func set_delivery_mode(mode: String, intensity: float = 1.0) -> TryllError:
	if not is_valid():
		return _not_ready()
	var reply: TryllReply = await TryllAsync.wait(_native.call(&"set_delivery_mode", mode, intensity))
	var err := _error_of(reply)
	if err.is_ok():
		_delivery_mode = "" if mode == TryllVoiceProfile.NEUTRAL_MODE else mode
	return err

# -- KV cache -----------------------------------------------------------------


## Builds the agent's KV-cache contexts now. Awaitable; the reply value is the KV Dictionary of
## [method TryllNativeAgent.get_kv_cache_status] with [code]contexts_created, tokens_decoded, tokens_reused[/code].
func prefill_kv_cache() -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"prefill_kv_cache", [])
	return reply


## Frees the agent's KV-cache contexts. Awaitable; the reply value is the KV Dictionary with
## [code]contexts_evicted[/code].
func evict_kv_cache() -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"evict_kv_cache", [])
	return reply


## Reads the agent's KV-cache state. Awaitable; the reply value is
## [code]{agent_id, applicable, residency, prefix_status, eligible_node_count, debug_info, ...}[/code].
func get_kv_cache_status() -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"get_kv_cache_status", [])
	return reply

# -- Dialog -------------------------------------------------------------------


## Appends finished exchanges without running the graph: an Array of
## [code]{user_message: String, assistant_message: String}[/code]. Idle agents only. Awaitable; the reply value is
## the number appended.
func append_interactions(interactions: Array) -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"append_interactions", [interactions.duplicate(true)])
	return reply


## Removes the last [param count] interactions (0 does nothing; at least the dialog length clears it). Idle agents
## only. Awaitable; the reply value is the number removed. A negative count fails with
## [code]INVALID_PARAM_VALUE[/code] [code]"count must be >= 0"[/code] one frame later.
func remove_interactions_from_end(count: int) -> TryllReply:
	if count < 0:
		await _next_frame()
		return TryllReply.fail(TryllErrorCode.INVALID_PARAM_VALUE, "count must be >= 0")
	var reply: TryllReply = await _lifecycle_call(&"remove_interactions_from_end", [count])
	return reply


## Exports the agent's dialog. Idle agents only. Awaitable; the reply value is the snapshot as a
## [PackedByteArray] (see [code]TryllSnapshotUtil[/code] for the Dictionary form).
func export_dialog() -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"export_dialog", [])
	return reply


## Replaces the agent's dialog with [param snapshot] (bytes from [method export_dialog]; empty imports an empty
## dialog). [param compatibility] is a [code]TryllNativeAgent.DIALOG_COMPATIBILITY_*[/code] value. Idle agents only.
## Awaitable; the reply value is [code]{interaction_count, warnings}[/code].
func import_dialog(snapshot: PackedByteArray, compatibility: int = 0) -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"import_dialog", [snapshot, compatibility])
	return reply


## Writes the dialog to the server-side file [param path] (relative to the server's save folder), tagged
## [param save_id]. Idle agents only. Awaitable; the reply value is [code]{saved_at_ms}[/code].
func save_dialog(path: String, save_id: String) -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"save_dialog", [path, save_id])
	return reply


## Replaces the dialog with the server-side file [param path]. Idle agents only. Awaitable; the reply value is
## [code]{interaction_count, warnings}[/code].
func load_dialog(path: String, compatibility: int = 0) -> TryllReply:
	var reply: TryllReply = await _lifecycle_call(&"load_dialog", [path, compatibility])
	return reply

# -- Variables ----------------------------------------------------------------


## Sends the staged variable writes now ([method TryllAgentVariables.flush_if_dirty]). Awaitable.
func flush_variables() -> TryllError:
	var err: TryllError = await _variables.flush_if_dirty()
	return err

# -- Lifecycle ----------------------------------------------------------------


## Destroys the agent on the server and invalidates this handle. Calls still pending end with
## [code]"Agent destroyed"[/code]. A second call does nothing. The client emits
## [signal TryllClientNode.agent_destroyed] when the server confirms.
func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	if _agent_id == 0:
		return
	_drain()
	var id := _agent_id
	var native := _native
	var registry := _registry()
	if registry != null:
		registry.call(&"note_disposed", self, id, native)
	if native != null and native.has_method(&"destroy"):
		native.call(&"destroy")
	_agent_id = 0

# -- Called by the agents service ---------------------------------------------


## Agents service: links this handle to its service (kept weakly).
func attach_registry(registry: Object) -> void:
	_registry_ref = weakref(registry) if registry != null else null


## Agents service: where ticked Text IDs of this agent are looked up.
func set_text_source(table: String, asset_name: String) -> void:
	_text_table = table
	_text_asset_name = asset_name if not asset_name.is_empty() else DEFAULT_TEXT_ASSET_NAME


## Agents service: stores [param params] (kept as given) as the baseline of [param node_name].
func set_node_params_baseline(node_name: String, params: TryllNodeParams) -> void:
	if params == null:
		_params_baseline.erase(node_name)
	else:
		_params_baseline[node_name] = params


## Agents service: the connection closed or dropped. The handle becomes invalid and its paused state is cleared;
## nothing is sent to the server.
func invalidate_for_teardown() -> void:
	_drain()
	_agent_id = 0


## Agents service: the agent-scope half of node-event dispatch. The service already raised the client signals.
## [param decoded] is a [method TryllNodeEventDecoder.decode] result; [param session_listener] is true when the
## client signal of that event kind ([signal TryllClientNode.paused] for a pause, [signal TryllClientNode.tool_call]
## for a tool call) has a listener.
func handle_node_event(decoded: Dictionary, session_listener: bool) -> void:
	if decoded.is_empty():
		return
	var node_name := str(decoded.get("node_name", ""))
	var event_type := str(decoded.get("event_type", ""))
	var kv: Dictionary = decoded.get("kv", {}) if decoded.get("kv") is Dictionary else {}
	match int(decoded.get("kind", TryllNodeEventDecoder.Kind.UNKNOWN)):
		TryllNodeEventDecoder.Kind.TOOL_CALL:
			var tc := decoded.get("tool_call") as TryllToolCall
			if tc == null:
				tc = TryllToolCall.new("", node_name)
			_pending_tool_calls.append(tc)
			var typed := _has_listener(&"tool_call")
			_pending_batch_observed = _pending_batch_observed or session_listener or typed
			if typed:
				tool_call.emit(tc)
			else:
				node_event.emit(node_name, event_type, kv)
		TryllNodeEventDecoder.Kind.INTENT_CLASSIFIED:
			if _has_listener(&"intent_classified"):
				intent_classified.emit(decoded.get("intent") as TryllIntentClassification)
			else:
				node_event.emit(node_name, event_type, kv)
		TryllNodeEventDecoder.Kind.INTENT_LLM_CLASSIFIED:
			if _has_listener(&"intent_llm_classified"):
				intent_llm_classified.emit(decoded.get("intent_llm") as TryllIntentLlmClassification)
			else:
				node_event.emit(node_name, event_type, kv)
		TryllNodeEventDecoder.Kind.PAUSED:
			var agent_paused := _has_listener(&"paused")
			var agent_generic := _has_listener(&"node_event")
			if agent_paused:
				paused.emit(node_name, str(decoded.get("pending_exit", "")))
			else:
				node_event.emit(node_name, event_type, kv)
			_handle_paused(node_name, session_listener or agent_paused or agent_generic)
		_:
			node_event.emit(node_name, event_type, kv)


## True when [param signal_name] of this handle has a listener: a connection whose target is not the
## [member listener_probe]'s object, or the probe answering true.
func has_listener(signal_name: StringName) -> bool:
	return _has_listener(signal_name)

# -- Internals: paused batch --------------------------------------------------


func _handle_paused(node_name: String, external_listener_bound: bool) -> void:
	_paused_node = node_name
	var batch_observed := _pending_batch_observed
	_pending_batch_observed = false
	if not _pending_tool_calls.is_empty():
		if not _paused_tool_calls.is_empty():
			# A fresh batch should never surface while an older one is retained; drop the stale one rather than the
			# new calls.
			_paused_tool_calls.clear()
			_paused_tool_results.clear()
		_paused_tool_calls.append_array(_pending_tool_calls)
		_pending_tool_calls.clear()
	if _paused_tool_calls.is_empty():
		# A Pause node: only game code can resume it.
		_warn_if_unresumable(node_name, external_listener_bound)
		return
	for tc: TryllToolCall in _paused_tool_calls:
		if tc.node_name != node_name:
			# A mixed or foreign batch stays entirely manual.
			_warn_if_unresumable(node_name, external_listener_bound or batch_observed)
			return
	if not _run_paused_batch():
		_warn_if_unresumable(node_name, external_listener_bound or batch_observed)


static func _warn_if_unresumable(node_name: String, external_listener_bound: bool) -> void:
	if external_listener_bound:
		return
	TryllLog.warning(UNRESUMABLE_WARNING % node_name)


# Runs the registered handlers of the retained batch; true when the batch was taken over by its handlers (also when
# one failed), false when a call has no handler (the batch stays manual and no handler runs).
func _run_paused_batch() -> bool:
	for tc: TryllToolCall in _paused_tool_calls:
		if not _tool_handlers.has(tc.tool_name):
			return false
	var pending := _PendingBatch.new()
	var runs: Array[_HandlerRun] = []
	for tc: TryllToolCall in _paused_tool_calls:
		if _paused_tool_results.has(tc.call_id):
			continue
		var handler: Callable = _tool_handlers[tc.tool_name]
		if not handler.is_valid():
			_report_tool_handler_error(TryllError.make(TryllErrorCode.INVALID_TOOL_RESULTS,
				TOOL_HANDLER_FAILED % "the handler is not a valid Callable"))
			return true
		var run := _HandlerRun.new()
		# Finishes inside this call for a plain handler; an awaiting handler finishes later.
		_invoke_handler(handler, tc, run)
		if run.done:
			if not _try_cache_result(tc, run.value):
				return true
		else:
			pending.calls.append(tc)
			runs.append(run)
	if pending.calls.is_empty():
		_send_paused_batch_resume()
		return true
	_paused_batch_generation += 1
	pending.generation = _paused_batch_generation
	pending.remaining = pending.calls.size()
	for i in pending.calls.size():
		_await_handler(pending, pending.calls[i], runs[i])
	return true


# Calls [param handler] and records its result in [param run]. Awaiting a plain value does not suspend, so a handler
# that does not await completes the run before this returns.
func _invoke_handler(handler: Callable, tc: TryllToolCall, run: _HandlerRun) -> void:
	var value: Variant = await handler.call(tc)
	run.value = value
	run.done = true
	run.finished.emit()


# Waits for one awaiting handler of [param pending]; the last one to finish continues the batch.
func _await_handler(pending: _PendingBatch, tc: TryllToolCall, run: _HandlerRun) -> void:
	if not run.done:
		await run.finished
	pending.values[tc.call_id] = run.value
	pending.remaining -= 1
	if pending.remaining > 0:
		return
	if pending.generation != _paused_batch_generation:
		return
	for each: TryllToolCall in pending.calls:
		if _paused_tool_results.has(each.call_id):
			continue
		if not _try_cache_result(each, pending.values.get(each.call_id)):
			return
	_send_paused_batch_resume()


func _try_cache_result(tc: TryllToolCall, value: Variant) -> bool:
	if value is String or value is StringName:
		_paused_tool_results[tc.call_id] = str(value)
		return true
	var why := ""
	if value is TryllError and not (value as TryllError).is_ok():
		why = (value as TryllError).message
	elif value == null:
		why = "the handler returned null, not a String"
	else:
		why = "the handler returned %s, not a String" % type_string(typeof(value))
	_report_tool_handler_error(TryllError.make(TryllErrorCode.INVALID_TOOL_RESULTS, TOOL_HANDLER_FAILED % why))
	return false


func _send_paused_batch_resume() -> void:
	var results: Array = []
	var needs_native_results := false
	for tc: TryllToolCall in _paused_tool_calls:
		if _paused_tool_results.has(tc.call_id):
			results.append({"call_id": tc.call_id, "result": str(_paused_tool_results[tc.call_id])})
		if tc.requires_native_results():
			needs_native_results = true
	_finish_paused_batch_resume(results, needs_native_results)


func _finish_paused_batch_resume(results: Array, needs_native_results: bool) -> void:
	var err: TryllError
	# Acknowledge and pause dispositions already have their results; sending tool results there is rejected (3016).
	if needs_native_results:
		err = await resume_with_tool_results(results)
	else:
		err = await resume()
	if err.is_ok():
		# Cleared only on a successful resume: a rejected one keeps the batch and its results for a retry.
		_paused_tool_calls.clear()
		_paused_tool_results.clear()
		_paused_node = ""
	else:
		_report_tool_handler_error(err)


func _report_tool_handler_error(err: TryllError) -> void:
	tool_handler_error.emit(err)
	error.emit(err)

# -- Internals: native signals ------------------------------------------------


func _connect_native(signal_name: StringName, method: Callable) -> void:
	if _native.has_signal(signal_name) and not _native.is_connected(signal_name, method):
		_native.connect(signal_name, method)


func _on_native_answer_text(node_name: String, text: String, is_delta: bool, is_final: bool) -> void:
	answer_text.emit(node_name, text, is_delta, is_final)


func _on_native_turn_complete(status: int, debug_info: String, tokens_generated: int) -> void:
	_paused_batch_generation += 1
	_pending_tool_calls.clear()
	_pending_batch_observed = false
	_paused_tool_calls.clear()
	_paused_tool_results.clear()
	_paused_node = ""
	# Before the signal: a listener that sends the next message at once would keep a deferred language update busy.
	if _client_alive() and _client.has_method(&"note_localized_turn_ended"):
		_client.call(&"note_localized_turn_ended", self)
	turn_complete.emit(status, debug_info, tokens_generated)


func _on_native_error(err: TryllError) -> void:
	error.emit(err)


func _on_native_tts_audio_format(node_name: String, sample_rate: int, channels: int, bits_per_sample: int) -> void:
	tts_audio_format.emit(node_name, sample_rate, channels, bits_per_sample)


func _on_native_tts_audio(node_name: String, pcm16: PackedByteArray) -> void:
	if not pcm16.is_empty():
		tts_audio.emit(node_name, pcm16)


func _on_native_tts_visemes(node_name: String, events: Array) -> void:
	if not events.is_empty():
		tts_visemes.emit(node_name, events)

# -- Internals: calls ---------------------------------------------------------


func _send_change_params(node_name: String, params: TryllNodeParams, global_error: bool) -> TryllError:
	if not is_valid():
		return _not_ready()
	var err := await _ack(_native.call(&"change_params", node_name, params), global_error)
	if err.is_ok() and params != null:
		_params_baseline[node_name] = params.clone_deep()
	return err


# A lifecycle call that returns a reply (KV and dialog): never raised on the client's error signal.
func _lifecycle_call(method: StringName, args: Array) -> TryllReply:
	if not is_valid():
		return TryllReply.fail(TryllErrorCode.INVALID_AGENT_ID, AGENT_NOT_READY)
	var reply: TryllReply = await run_lifecycle(_native.callv(method, args))
	return reply


# A lifecycle call that completes with an error only (resume, params): raised on the client's error signal when
# [param global_error] is true, unless it only reports a closed connection or a disposed handle.
func _ack(op: Variant, global_error: bool) -> TryllError:
	var reply: TryllReply = await run_lifecycle(op)
	var err := _error_of(reply)
	finish_ack(err, global_error)
	return err


## Variables and internal calls: raises [param err] on the client's error signal when [param global_error] is true
## and the error is not a drain or [code]"Agent destroyed"[/code].
func finish_ack(err: TryllError, global_error: bool) -> void:
	if not err.is_ok() and global_error and not is_local_terminal(err):
		_raise(err)


## Variables and internal calls: counts one lifecycle call ([method is_lifecycle_idle]) while the [TryllOp]
## [param op] is pending, and returns its reply.
func run_lifecycle(op: Variant) -> TryllReply:
	_inflight_lifecycle += 1
	var reply: TryllReply = await TryllAsync.wait(op as TryllOp)
	if _inflight_lifecycle > 0:
		_inflight_lifecycle -= 1
	return reply


## Variables: announces an explicit variables flush to the client's observation hub, so the hub does not take the
## next command of this agent as the flush's carrier. Does nothing when the native agent's own
## [code]var_flush()[/code] already announces it (it then has [code]var_flush_announces_standalone()[/code]
## returning true), so one flush never leaves two marks on the hub.
func mark_standalone_flush() -> void:
	if not _client_alive() or native_flush_announces_standalone():
		return
	var hub: Variant = _client.get(&"observation_hub")
	if hub is Object and is_instance_valid(hub) and (hub as Object).has_method(&"mark_standalone_flush"):
		(hub as Object).call(&"mark_standalone_flush", _agent_id)


## True when the native agent's [code]var_flush()[/code] announces the flush to the observation hub itself (through
## its connection, design 4.12). The native side states it with a [code]var_flush_announces_standalone()[/code]
## method; without that method the handle marks the flush ([method mark_standalone_flush]).
func native_flush_announces_standalone() -> bool:
	if _native == null or not is_instance_valid(_native):
		return false
	return _native.has_method(&"var_flush_announces_standalone") and bool(_native.call(&"var_flush_announces_standalone"))


## True for errors that only say the connection is gone or the handle was disposed
## ([code]CONNECTION_DROPPED[/code], [code]CONNECTION_FAILED[/code], [code]INVALID_AGENT_ID[/code]
## [code]"Agent destroyed"[/code]).
static func is_local_terminal(err: TryllError) -> bool:
	if err == null:
		return false
	return err.code == TryllErrorCode.CONNECTION_DROPPED or err.code == TryllErrorCode.CONNECTION_FAILED \
		or (err.code == TryllErrorCode.INVALID_AGENT_ID and err.message == AGENT_DESTROYED)


func _drain() -> void:
	_paused_batch_generation += 1
	_paused_tool_calls.clear()
	_paused_tool_results.clear()
	_paused_node = ""


func _raise(err: TryllError) -> void:
	if _client_alive() and _client.has_method(&"raise_error"):
		_client.call(&"raise_error", err)


func _text_provider() -> Object:
	if _client_alive() and _client.has_method(&"get_text_provider"):
		var provider: Variant = _client.call(&"get_text_provider")
		return provider as Object if provider is Object else null
	return null


func _client_alive() -> bool:
	return _client != null and is_instance_valid(_client)


func _registry() -> Object:
	if _registry_ref == null:
		return null
	var registry: Variant = _registry_ref.get_ref()
	return registry as Object if registry is Object else null


func _has_listener(signal_name: StringName) -> bool:
	var probe_owner: Object = listener_probe.get_object() if listener_probe.is_valid() else null
	for connection: Dictionary in get_signal_connection_list(signal_name):
		var callable: Callable = connection.get("callable", Callable())
		if probe_owner != null and callable.get_object() == probe_owner:
			continue
		return true
	if listener_probe.is_valid():
		return bool(listener_probe.call(signal_name))
	return false


func _next_frame() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		await tree.process_frame


static func _not_ready() -> TryllError:
	return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, AGENT_NOT_READY)


static func _error_of(reply: TryllReply) -> TryllError:
	if reply == null:
		return TryllError.make(-1, TryllAsync.NO_OP_MESSAGE)
	if reply.error != null:
		return reply.error
	return TryllError.ok() if reply.is_ok() else TryllError.make(-1, "")


static func _initial_mode_of(profile: TryllVoiceProfile) -> String:
	if profile == null or profile.default_delivery_mode == TryllVoiceProfile.NEUTRAL_MODE:
		return ""
	return profile.default_delivery_mode
