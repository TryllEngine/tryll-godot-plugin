# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_agent.svg")
class_name TryllAgent
extends Node
## A scene node that owns one agent on the Tryll server: it creates it from a [TryllWorkflow], queues messages and
## forwards the agent's signals.
##
## Assign [member workflow] and connect the signals you need. With [member auto_create_on_connect] the agent is
## created as soon as the [TryllClientNode] session is ready (and again after every reconnect); otherwise call
## [method create_agent]. The node owns that agent: it is destroyed on the server when the node leaves the tree (also
## when it is moved to another parent) or is freed. For an agent that outlives a node, create it with
## [method TryllClientNode.request_create_agent] and manage the [TryllAgentHandle] yourself.
## [codeblock]
## @onready var guard: TryllAgent = $Guard
##
## func _ready() -> void:
##     guard.register_tool("open_gate", func(call: TryllToolCall) -> String: return "the gate is open")
##     guard.answer_text.connect(func(_node: String, text: String, is_delta: bool, _final: bool) -> void:
##         $Bubble.text = $Bubble.text + text if is_delta else text)
##     guard.message_queued.connect(func(_text: String) -> void: $Bubble.text = "...")
##
## func _on_player_said(line: String) -> void:
##     guard.send_message(line)
## [/codeblock]
## [b]Messages are queued, not dropped.[/b] An agent refuses a message with [code]AGENT_BUSY[/code] while a turn runs
## or a KV-cache operation is in flight, and a cache operation is exactly what happens when a game prefills the agent
## the player has just selected. [method send_message] therefore keeps the line and sends it when the agent is
## created, when a turn completes, when a KV-cache call or [method set_voice] finishes, or when a
## [TryllKvResidencyPolicy] finishes a prefill. Only the most recent line is kept: if two arrive before either is
## sent, the newer one is the one the player meant. [signal message_queued] tells the game that a line waits;
## [signal message_dequeued] that it was handed to the agent. If the server still refuses it with
## [code]AGENT_BUSY[/code], the line is put back and [signal message_queued] fires again. Once the turn has produced
## an event (text, a tool call, a pause, any node event, TTS audio) it is known to run, and a later
## [code]AGENT_BUSY[/code] on [signal error] (a variable flush refused during the turn) is only reported: the line
## stays in flight. Known gap, as in the native layer: a flush refused before the turn's first event cannot be told
## apart from a refused send, so it still puts the line back.
## [br][br]
## [b]Variables.[/b] [member variable_overrides] replace the initial values of the workflow's declared variables for
## this node. Assigning [member variable_overrides] while the agent is live stages the changed values on the agent's
## variables (they are sent before the next message), and assigning [member voice_delivery] or
## [member override_voice_delivery] switches the live agent's delivery mode, so edits in the Remote scene tree reach
## a running game. [method apply_variable_overrides_to_live_agent] stages them after an edit inside an override.
## [br][br]
## [b]Tools.[/b] [method register_tool] works before the agent exists; registrations are applied to every agent the
## node creates. The tool-call, intent, pause and node-event signals of the node are the agent's own: a connection to
## [signal tool_call] or [signal paused] here counts as a listener of the agent (see
## [member TryllAgentHandle.listener_probe]).
## [br][br]
## [b]Dialog Lab.[/b] The editor's Dialog Lab runs its own agent from this node's exported values
## ([TryllAgentConfig]), so tools registered at run time do not exist there. A [code]@tool[/code] subclass may
## implement [code]tryll_lab_get_tool_handler(tool_name: String) -> Callable[/code] and [code]reset_tool_state()[/code];
## the Lab reaches them with [method lab_tool_handler_of] and [method reset_lab_tool_state]. In-game code needs
## neither: a handler resets its state on [signal agent_created] and [signal interactions_removed] itself.
## [br][br]
## [b]Results.[/b] Methods that return [TryllError] or [TryllReply] are awaitable and also emit their signal. Without
## an agent they return (and emit) [code]INVALID_AGENT_ID[/code] [code]"Agent not ready"[/code] at once. If the node
## is freed while one of these calls is awaited, that await does not resume (Godot drops a coroutine whose instance
## is gone). Code that must never hang across a free, such as a save routine, awaits the same call on
## [member agent] or uses [TryllAgentAwait]: a [TryllAgentHandle] completes every call exactly once. The node's own
## internal work (agent creation, live delivery changes) does not depend on the node surviving. Every signal arrives
## on the main thread. In the
## editor the node does nothing; its configuration warnings report a missing workflow and a speaking workflow
## without a voice.
## @tutorial(Tryll docs): https://docs.tryllengine.com/v0.11/reference/client-api/godot/tryll-agent.html

## Answer text of node [param node_name]: [param is_delta] [code]true[/code] means [param text] is the next chunk,
## [code]false[/code] the whole text so far; [param is_final] marks the node's last chunk.
signal answer_text(node_name: String, text: String, is_delta: bool, is_final: bool)
## A turn ended. [param status] is a [code]TryllEnums.TURN_STATUS_*[/code] value.
signal turn_complete(status: int, debug_info: String, tokens_generated: int)
## An agent-level error: a refused or failed turn, a rejected variable flush, a tool handler failure, a failed
## creation, or a message sent with no agent.
signal error(error: TryllError)
## This node created its agent ([member agent] is set).
signal agent_created()
## This node's agent was destroyed, or dropped with its connection.
signal agent_destroyed()
## A [method change_params] call completed (check [method TryllError.is_ok]).
signal param_changed(error: TryllError)
## A [method resume], [method resume_with_tool_result] or [method resume_with_tool_results] call completed.
signal resumed(error: TryllError)
## [method prefill_kv_cache] completed; [param result] is the KV Dictionary ([code]{}[/code] on failure).
signal kv_cache_prefilled(result: Dictionary, error: TryllError)
## [method evict_kv_cache] completed; [param result] is the KV Dictionary ([code]{}[/code] on failure).
signal kv_cache_evicted(result: Dictionary, error: TryllError)
## [method get_kv_cache_status] completed; [param result] is the status Dictionary ([code]{}[/code] on failure).
signal kv_cache_status(result: Dictionary, error: TryllError)
## [method send_message] could not hand [param text] to the agent now and queued it (also after an
## [code]AGENT_BUSY[/code] refusal put it back).
signal message_queued(text: String)
## The queued [param text] was handed to the agent.
signal message_dequeued(text: String)
## [method append_interactions] completed with [param count] interactions appended.
signal interactions_appended(count: int, error: TryllError)
## [method remove_interactions_from_end] completed with [param count] interactions removed.
signal interactions_removed(count: int, error: TryllError)
## [method export_dialog] completed; [param snapshot] is the TDLG bytes (empty on failure).
signal dialog_exported(snapshot: PackedByteArray, error: TryllError)
## [method import_dialog] completed; [param result] is [code]{interaction_count, warnings}[/code].
signal dialog_imported(result: Dictionary, error: TryllError)
## [method save_dialog] completed; [param result] is [code]{saved_at_ms}[/code].
signal dialog_saved(result: Dictionary, error: TryllError)
## [method load_dialog] completed; [param result] is [code]{interaction_count, warnings}[/code].
signal dialog_loaded(result: Dictionary, error: TryllError)
## A ToolCall node of this agent asked the game to run a tool. A connection here suppresses [signal node_event] for
## that event.
signal tool_call(tool_call: TryllToolCall)
## An embedding ClassifyIntent node of this agent picked an intent.
signal intent_classified(classification: TryllIntentClassification)
## A ClassifyIntentLLM node of this agent picked an intent.
signal intent_llm_classified(classification: TryllIntentLlmClassification)
## This agent's turn paused after [param node_name]; [param pending_exit] is the route it takes on [method resume].
## A connection here counts as a listener that can resume the turn.
signal paused(node_name: String, pending_exit: String)
## A node event of this agent that no connected typed signal handled ([param kv] maps String to String).
signal node_event(node_name: String, event_type: String, kv: Dictionary)

## Message of the error reported when there is no agent.
const AGENT_NOT_READY := "Agent not ready"
## Group every TryllAgent joins while it is in the tree (see [method TryllKvResidencyPolicy.register_all]).
const GROUP := &"tryll_agents"
## The agent signals this node forwards; connections to them count as listeners of the agent.
const FORWARDED_SIGNALS: Array[StringName] = [&"tool_call", &"intent_classified", &"intent_llm_classified", &"paused", &"node_event"]
## How to clear a missing workflow; shared by the configuration warning and the create_agent error, so the
## Output panel names the same next step the inspector does (Unity [code]MissingWorkflowAssetHint[/code]).
const MISSING_WORKFLOW_HINT := "New Resource ▸ TryllWorkflow, then assign it to the node's Workflow property."
## Configuration warning without a workflow.
const MISSING_WORKFLOW_WARNING := "Assign a Workflow. The node cannot create an agent without one. " + MISSING_WORKFLOW_HINT
## Configuration warning for a speaking workflow without a voice (%s = workflow name).
const MISSING_VOICE_WARNING := "Workflow '%s' speaks (Speak / GenerateAndSpeak) but no Voice profile is assigned. Agent creation fails with AgentVoiceRequired. New Resource ▸ TryllVoiceProfile, then assign it as Voice."
## Warning when a live delivery-mode change is refused (%s = node name, mode, error code name, message).
const DELIVERY_NOT_APPLIED_WARNING := "TryllAgent '%s': voice delivery '%s' was not applied to the live agent: %s %s"
## Warning when a live variable override cannot be staged (%s = node name, variable, error code name, message).
const OVERRIDE_NOT_APPLIED_WARNING := "TryllAgent '%s': variable override '%s' was not applied to the live agent: %s %s"
## Name of the TryllSpeaker child the node adds for a speaking workflow that has none.
const SPEAKER_CHILD_NAME := "TryllSpeaker"

## Workflow graph asset to use when creating the agent. Required.
@export var workflow: TryllWorkflow = null:
	set(value):
		workflow = value
		if Engine.is_editor_hint():
			update_configuration_warnings()
## Per-instance value overrides for the workflow's declared variables (Material-Instance pattern — name/type come from the declaration; only the initial value can be overridden). The Inspector shows one optional row per declared variable. Stale entries (renamed/removed declarations) are skipped with a warning at agent creation.
@export var variable_overrides: Array[TryllVariableOverride] = []:
	set(value):
		variable_overrides = value
		apply_variable_overrides_to_live_agent()
## Request server diagnostics at creation. Not shown in the Inspector: the editor's Chat and Agent Log turn diagnostics on by themselves.
@export_storage var enable_diagnostics: bool = false
## Keep the agent's dialogue history across turns. Disable for a stateless agent (e.g. classification/routing) that discards its history after every turn.
@export var maintain_dialogue_history: bool = true
## How language-model KV contexts are materialised at agent creation.
@export_enum("AllocateOnly:0", "Prefill:1", "DeferAllocation:2") var kv_cache_initialization: int = 0
## Whether a human ever waits on this agent's turns. Set Background for world-logic/evaluator agents so the inference scheduler paces or defers their work first under GPU pressure. Purely a scheduling hint.
@export_enum("Interactive:0", "Background:1") var workload: int = 0
## Create the agent automatically when TryllClient connects and this node is in the scene tree.
@export var auto_create_on_connect: bool = true
## Optional. Plays streaming TTS audio frames for this agent. Leave empty to ignore TTS audio.
@export var speaker: NodePath = NodePath()
## The agent's voice: TTS model, identity, visemes and delivery modes. Required when the workflow has a Speak or GenerateAndSpeak node (agent creation fails with AgentVoiceRequired otherwise). Ignored by workflows that do not speak.
@export var voice: TryllVoiceProfile = null:
	set(value):
		voice = value
		if Engine.is_editor_hint():
			update_configuration_warnings()
## Override this agent instance's initial voice delivery without changing the shared Voice profile. Empty means neutral. The Inspector applies changes to a live agent.
@export var override_voice_delivery: bool = false:
	set(value):
		var changed := override_voice_delivery != value
		override_voice_delivery = value
		if changed:
			_apply_live_voice_delivery()
## Initial delivery mode of this agent when Override Voice Delivery is on: one of the voice's modes; empty or "neutral" means neutral.
@export var voice_delivery: String = "":
	set(value):
		var normalized := TryllAgentConfig.normalize_voice_delivery(value)
		var changed := voice_delivery != normalized
		voice_delivery = normalized
		if changed and override_voice_delivery:
			_apply_live_voice_delivery()

## The live agent, or null until [method create_agent] completed (and again after it was destroyed or dropped).
var agent: TryllAgentHandle:
	get:
		return _agent

## True after a message was handed to the agent and before its turn completed or it was put back.
var has_turn_in_flight: bool:
	get:
		return _turn_in_flight

## The queued message, or [code]""[/code] when none waits. For a "waiting to send" indicator.
var pending_message: String:
	get:
		return _pending_message

var _agent: TryllAgentHandle = null
var _client: TryllClientNode = null
var _pending_message: String = ""
var _in_flight_message: String = ""
var _turn_in_flight: bool = false
# An event of the in-flight turn arrived, so the server accepted it: a later AGENT_BUSY is not about this send.
var _turn_confirmed: bool = false
# The delivery mode of the last live change still waiting for its answer (String), or null when none is in flight.
var _pending_delivery: Variant = null
var _create_in_flight: bool = false
var _create_generation: int = 0
# tool name -> Callable
var _tool_handlers: Dictionary = {}
var _wired_speaker: TryllSpeaker = null
# variable name -> the value last staged on (or created with) the live agent
var _applied_values: Dictionary = {}


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	if not is_in_group(GROUP):
		add_to_group(GROUP)
	var client := TryllClientNode.get_instance()
	if client == null:
		return
	_client = client
	if not client.connection_changed.is_connected(_on_connection_changed):
		client.connection_changed.connect(_on_connection_changed)
	if not client.create_session_complete.is_connected(_on_create_session_complete):
		client.create_session_complete.connect(_on_create_session_complete)
	# Creation needs a session, not just a connection.
	if auto_create_on_connect and client.is_session_ready() and not has_agent():
		create_agent()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	_unsubscribe_client()
	destroy_agent()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _agent != null:
		destroy_agent()


func _get_configuration_warnings() -> PackedStringArray:
	return configuration_warnings_for(workflow, voice)

# -- State --------------------------------------------------------------------


## The live agent handle, or null ([member agent]).
func get_agent() -> TryllAgentHandle:
	return _agent


## True while the node has an agent whose handle is valid.
func has_agent() -> bool:
	return _agent != null and _agent.is_valid()


## True while a creation this node started has not answered.
func is_agent_creation_in_flight() -> bool:
	return _create_in_flight


## True while a turn this node started has not completed ([member has_turn_in_flight]).
func is_turn_in_flight() -> bool:
	return _turn_in_flight


## True while a message waits for the agent to become available.
func has_pending_message() -> bool:
	return not _pending_message.is_empty()


## True while the agent retains a paused tool-call batch ([method TryllAgentHandle.has_paused_tool_batch]); false
## without an agent.
func has_paused_tool_batch() -> bool:
	return has_agent() and _agent.has_paused_tool_batch()

# -- Lifecycle ----------------------------------------------------------------


## Requests the agent. Ignored while an agent exists or a creation is in flight, and (silently) while the session is
## not ready: the creation then happens on [signal TryllClientNode.create_session_complete] when
## [member auto_create_on_connect] is on. On success [member agent] is set, the registered tools and the speaker are
## attached, [signal agent_created] fires and a queued message is sent. A failure emits [signal error]; without a
## workflow that is [code]GRAPH_COMPILATION_FAILED[/code].
func create_agent() -> void:
	if has_agent() or _create_in_flight:
		return
	var client := TryllClientNode.get_instance()
	if client == null:
		TryllLog.error("TryllAgent.create_agent: TryllClientNode.get_instance() is null")
		return
	if not client.is_session_ready():
		TryllLog.verbose("TryllAgent '%s': session not ready; create_agent waits for create_session_complete" % name)
		return
	_create_in_flight = true
	_create_generation += 1
	var generation := _create_generation
	var config := TryllAgentConfig.from_node(self)
	if not config.is_ok():
		_create_in_flight = false
		TryllLog.error(config.error.message)
		error.emit(config.error)
		return
	# A speaking workflow without a speaker plays through a TryllSpeaker child (found, else added), so lip sync and
	# the audio follow the same speaker.
	if config.uses_tts and _resolve_speaker() == null:
		_provision_speaker()
	_applied_values.clear()
	for decl: TryllVariableDecl in config.variables:
		_applied_values[decl.var_name] = decl.get_value()
	_create_detached(client, config.graph, config.to_create_options(), weakref(self), generation)


## Destroys the agent on the server and drops it. Safe to call without an agent; an answer to a creation still in
## flight is destroyed when it arrives. Emits [signal agent_destroyed] when there was an agent.
func destroy_agent() -> void:
	_invalidate_create_state()
	_clear_send_queue()
	if _agent == null:
		return
	var handle := _agent
	_detach(handle)
	_agent = null
	_pending_delivery = null
	handle.dispose()
	agent_destroyed.emit()

# -- Messages -----------------------------------------------------------------


## Sends [param text] as a turn, or queues it when the agent cannot take it now (see the class description). Empty
## text is ignored. Without an agent it logs a warning and emits [signal error] with [code]INVALID_AGENT_ID[/code]
## [code]"Agent not ready"[/code]; that is a programming error, so nothing is queued.
func send_message(text: String) -> void:
	if text.is_empty():
		return
	if not has_agent():
		TryllLog.warning("TryllAgent.send_message: no agent ready")
		error.emit(_not_ready())
		return
	_pending_message = text
	if not try_flush_pending_message():
		message_queued.emit(text)


## Hands the queued message to the agent if it can take one now. Cheap to call repeatedly; returns true only when a
## message was handed over. Called by the node itself and by [TryllKvResidencyPolicy] every frame.
func try_flush_pending_message() -> bool:
	if _pending_message.is_empty():
		return false
	if not has_agent() or _turn_in_flight:
		return false
	var text := _pending_message
	_pending_message = ""
	_in_flight_message = text
	_turn_in_flight = true
	_turn_confirmed = false
	_agent.send_message(text)
	message_dequeued.emit(text)
	return true


## Stops the running turn; it ends with [signal turn_complete] and [code]TryllEnums.TURN_STATUS_CANCELLED[/code].
## [param mode] is a [code]TryllEnums.CANCEL_MODE_*[/code] value. Does nothing without an agent.
func cancel(mode: int = TryllEnums.CANCEL_MODE_STOP_AND_KEEP) -> void:
	if has_agent():
		_agent.cancel(mode)

# -- Params, pause and tools --------------------------------------------------


## Replaces the params of node [param node_name] ([method TryllAgentHandle.change_params]). Emits
## [signal param_changed] and returns the same error. Awaitable.
func change_params(node_name: String, params: TryllNodeParams) -> TryllError:
	if not has_agent():
		TryllLog.warning("TryllAgent.change_params: no agent ready")
		var missing := _not_ready()
		param_changed.emit(missing)
		return missing
	var err: TryllError = await _agent.change_params(node_name, params)
	param_changed.emit(err)
	return err


## Continues a paused turn ([method TryllAgentHandle.resume]). Emits [signal resumed] and returns the same error.
## Awaitable.
func resume(resume_node: String = "") -> TryllError:
	if not has_agent():
		TryllLog.warning("TryllAgent.resume: no agent ready")
		var missing := _not_ready()
		resumed.emit(missing)
		return missing
	var err: TryllError = await _agent.resume(resume_node)
	resumed.emit(err)
	return err


## Continues a turn paused by a tool call with one [code]{call_id, result}[/code] Dictionary
## ([method TryllAgentHandle.resume_with_tool_result]). Emits [signal resumed]. Awaitable.
func resume_with_tool_result(result: Dictionary, resume_node: String = "") -> TryllError:
	if not has_agent():
		var missing := _not_ready()
		resumed.emit(missing)
		return missing
	var err: TryllError = await _agent.resume_with_tool_result(result, resume_node)
	resumed.emit(err)
	return err


## Continues a turn paused by a tool call with the results of the whole batch
## ([method TryllAgentHandle.resume_with_tool_results]). Emits [signal resumed]. Awaitable.
func resume_with_tool_results(results: Array, resume_node: String = "") -> TryllError:
	if not has_agent():
		var missing := _not_ready()
		resumed.emit(missing)
		return missing
	var err: TryllError = await _agent.resume_with_tool_results(results, resume_node)
	resumed.emit(err)
	return err


## Registers [param handler] ([code]func(call: TryllToolCall) -> String[/code], may await) for [param tool_name]. It
## is kept by the node and applied to every agent it creates, also to the current one. Returns
## [code]INVALID_PARAM_VALUE[/code] for an empty name or an invalid callable.
func register_tool(tool_name: String, handler: Callable) -> TryllError:
	if tool_name.is_empty():
		var empty := TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE, "Tool name must not be empty")
		TryllLog.error("TryllAgent.register_tool: %s" % empty.message)
		return empty
	if not handler.is_valid():
		var invalid := TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE, "Tool handler for '%s' is not a valid Callable" % tool_name)
		TryllLog.error("TryllAgent.register_tool: %s" % invalid.message)
		return invalid
	_tool_handlers[tool_name] = handler
	if _agent != null:
		return _agent.register_tool(tool_name, handler)
	return TryllError.ok()


## Removes the handler of [param tool_name] from the node and its agent. Returns false when the node had none.
func unregister_tool(tool_name: String) -> bool:
	if _agent != null:
		_agent.unregister_tool(tool_name)
	return _tool_handlers.erase(tool_name)


## The handler registered for [param tool_name], or an empty [Callable]. An external driver that runs its own agent
## can call the same game-side handler with it.
func try_get_tool_handler(tool_name: String) -> Callable:
	if tool_name.is_empty():
		return Callable()
	var handler: Variant = _tool_handlers.get(tool_name, null)
	return handler if handler is Callable else Callable()


## The names of the registered tools.
func get_tool_names() -> PackedStringArray:
	return PackedStringArray(_tool_handlers.keys())


## Tries the agent's retained paused batch again ([method TryllAgentHandle.retry_paused_tool_batch]). Does nothing
## without an agent.
func retry_paused_tool_batch() -> void:
	if has_agent():
		_agent.retry_paused_tool_batch()


## A deep copy of the params last sent for [param node_name], or null without an agent or for an unknown node. Start
## a [method change_params] from it.
func get_node_params_baseline(node_name: String) -> TryllNodeParams:
	if not has_agent():
		return null
	return _agent.get_node_params_baseline(node_name)

# -- Voice --------------------------------------------------------------------


## Changes the agent's voice to [param profile] and, on success, makes it this node's [member voice], so a re-created
## agent keeps it. Without an agent the profile is only stored and used by the next creation (ok); while a creation
## is in flight it fails with [code]AGENT_BUSY[/code], because that creation already took the old voice. A null
## profile fails with [code]INVALID_VOICE_PROFILE[/code]. A queued message is sent afterwards. Awaitable.
func set_voice(profile: TryllVoiceProfile) -> TryllError:
	if profile == null:
		return TryllError.make(TryllErrorCode.INVALID_VOICE_PROFILE, "Voice profile is null")
	if not has_agent():
		if _create_in_flight:
			return TryllError.make(TryllErrorCode.AGENT_BUSY, "Agent creation in flight; set the voice after agent_created")
		voice = profile
		return TryllError.ok()
	var handle := _agent
	var err: TryllError = await handle.set_voice(profile)
	if err.is_ok() and handle == _agent:
		voice = profile
	try_flush_pending_message()
	return err


## Switches the live agent's delivery mode ([method TryllAgentHandle.set_delivery_mode]). Awaitable; without an agent
## it returns [code]INVALID_AGENT_ID[/code].
func set_delivery_mode(mode: String, intensity: float = 1.0) -> TryllError:
	if not has_agent():
		return _not_ready()
	var err: TryllError = await _agent.set_delivery_mode(mode, intensity)
	return err


## The delivery mode this node's next agent starts with: [member voice_delivery] when
## [member override_voice_delivery] is on, else the voice's default. Empty means neutral.
func effective_voice_delivery() -> String:
	return TryllAgentConfig.effective_voice_delivery(voice, override_voice_delivery, voice_delivery)

# -- KV cache -----------------------------------------------------------------


## Builds the agent's KV-cache contexts now. Emits [signal kv_cache_prefilled], then sends a queued message.
## Awaitable.
func prefill_kv_cache() -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		kv_cache_prefilled.emit({}, missing.error)
		return missing
	var reply: TryllReply = await _agent.prefill_kv_cache()
	kv_cache_prefilled.emit(_dictionary_of(reply), _error_of(reply))
	try_flush_pending_message()
	return reply


## Frees the agent's KV-cache contexts. Emits [signal kv_cache_evicted], then sends a queued message. Awaitable.
func evict_kv_cache() -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		kv_cache_evicted.emit({}, missing.error)
		return missing
	var reply: TryllReply = await _agent.evict_kv_cache()
	kv_cache_evicted.emit(_dictionary_of(reply), _error_of(reply))
	try_flush_pending_message()
	return reply


## Reads the agent's KV-cache state. Emits [signal kv_cache_status]. Awaitable.
func get_kv_cache_status() -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		kv_cache_status.emit({}, missing.error)
		return missing
	var reply: TryllReply = await _agent.get_kv_cache_status()
	kv_cache_status.emit(_dictionary_of(reply), _error_of(reply))
	return reply

# -- Dialog -------------------------------------------------------------------


## Appends finished exchanges ([code]{user_message, assistant_message}[/code] Dictionaries) without running the graph.
## Emits [signal interactions_appended]. Awaitable.
func append_interactions(interactions: Array) -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		interactions_appended.emit(0, missing.error)
		return missing
	var reply: TryllReply = await _agent.append_interactions(interactions)
	interactions_appended.emit(_count_of(reply), _error_of(reply))
	return reply


## Removes the last [param count] interactions. Emits [signal interactions_removed]. Awaitable.
func remove_interactions_from_end(count: int) -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		interactions_removed.emit(0, missing.error)
		return missing
	var reply: TryllReply = await _agent.remove_interactions_from_end(count)
	interactions_removed.emit(_count_of(reply), _error_of(reply))
	return reply


## Exports the agent's dialog as TDLG bytes. Emits [signal dialog_exported]. Awaitable.
func export_dialog() -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		dialog_exported.emit(PackedByteArray(), missing.error)
		return missing
	var reply: TryllReply = await _agent.export_dialog()
	var bytes: PackedByteArray = reply.value if reply.is_ok() and reply.value is PackedByteArray else PackedByteArray()
	dialog_exported.emit(bytes, _error_of(reply))
	return reply


## Replaces the agent's dialog with [param snapshot] (bytes from [method export_dialog]). [param compatibility] is a
## [code]TryllNativeAgent.DIALOG_COMPATIBILITY_*[/code] value. Emits [signal dialog_imported]. Awaitable.
func import_dialog(snapshot: PackedByteArray, compatibility: int = 0) -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		dialog_imported.emit({}, missing.error)
		return missing
	var reply: TryllReply = await _agent.import_dialog(snapshot, compatibility)
	dialog_imported.emit(_dictionary_of(reply), _error_of(reply))
	return reply


## Writes the dialog to the server-side file [param path], tagged [param save_id]. Emits [signal dialog_saved].
## Awaitable.
func save_dialog(path: String, save_id: String) -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		dialog_saved.emit({}, missing.error)
		return missing
	var reply: TryllReply = await _agent.save_dialog(path, save_id)
	dialog_saved.emit(_dictionary_of(reply), _error_of(reply))
	return reply


## Replaces the dialog with the server-side file [param path]. Emits [signal dialog_loaded]. Awaitable.
func load_dialog(path: String, compatibility: int = 0) -> TryllReply:
	if not has_agent():
		var missing := _not_ready_reply()
		dialog_loaded.emit({}, missing.error)
		return missing
	var reply: TryllReply = await _agent.load_dialog(path, compatibility)
	dialog_loaded.emit(_dictionary_of(reply), _error_of(reply))
	return reply

# -- Live edits ---------------------------------------------------------------


## Stages every declared variable whose value under the current [member variable_overrides] differs from what the
## live agent was last given (an enabled override's value, else the declared initial value). The writes go out
## before the next message, resume or params change, or with [method TryllAgentHandle.flush_variables]. Assigning
## [member variable_overrides] calls this; call it yourself after editing a value inside an override. Returns the
## first staging error, or ok (also without a live agent, when nothing is done).
func apply_variable_overrides_to_live_agent() -> TryllError:
	if Engine.is_editor_hint() or not has_agent() or workflow == null:
		return TryllError.ok()
	var first_error := TryllError.ok()
	var merged := TryllAgentConfig.merge_variable_overrides(workflow.variables, variable_overrides, false)
	for decl: TryllVariableDecl in merged:
		var value: Variant = decl.get_value()
		if _applied_values.has(decl.var_name) and _same_value(_applied_values[decl.var_name], value):
			continue
		var err := _stage_variable(_agent.variables, decl)
		if err.is_ok():
			_applied_values[decl.var_name] = value
			continue
		TryllLog.warning(OVERRIDE_NOT_APPLIED_WARNING % [name, decl.var_name, err.get_code_name(), err.message])
		if first_error.is_ok():
			first_error = err
	return first_error

# -- Statics ------------------------------------------------------------------


## The configuration warnings of an agent node with [param workflow_value] and [param voice_value]: a missing
## workflow, and a speaking workflow (Speak, GenerateAndSpeak) without a voice.
static func configuration_warnings_for(workflow_value: TryllWorkflow, voice_value: TryllVoiceProfile) -> PackedStringArray:
	var warnings := PackedStringArray()
	if workflow_value == null:
		warnings.append(MISSING_WORKFLOW_WARNING)
		return warnings
	if voice_value == null and TryllNodeMeta.graph_uses_tts(workflow_value.graph):
		warnings.append(MISSING_VOICE_WARNING % TryllAgentConfig.asset_name_of(workflow_value))
	return warnings


## The Dialog Lab tool handler of the agent node [param node] for [param tool_name]: what its optional
## [code]tryll_lab_get_tool_handler(tool_name)[/code] returns (a [code]@tool[/code] subclass), else the handler it has
## registered ([method try_get_tool_handler]). An empty [Callable] when neither gives a valid one.
static func lab_tool_handler_of(node: Object, tool_name: String) -> Callable:
	if node == null or not is_instance_valid(node) or tool_name.is_empty():
		return Callable()
	if node.has_method(&"tryll_lab_get_tool_handler"):
		var from_hook: Variant = node.call(&"tryll_lab_get_tool_handler", tool_name)
		if from_hook is Callable and (from_hook as Callable).is_valid():
			return from_hook
	if node.has_method(&"try_get_tool_handler"):
		var registered: Variant = node.call(&"try_get_tool_handler", tool_name)
		if registered is Callable and (registered as Callable).is_valid():
			return registered
	return Callable()


## Calls the optional [code]reset_tool_state()[/code] of the agent node [param node] (Dialog Lab, before each
## conversation). Returns false when the node has no such method.
static func reset_lab_tool_state(node: Object) -> bool:
	if node == null or not is_instance_valid(node) or not node.has_method(&"reset_tool_state"):
		return false
	node.call(&"reset_tool_state")
	return true

# -- Internals: creation ------------------------------------------------------


# Awaits the creation outside the node, so a node freed meanwhile still has its late agent destroyed.
static func _create_detached(client: TryllClientNode, graph: TryllGraphDescription, options: Dictionary,
		node_ref: WeakRef, generation: int) -> void:
	var reply: TryllReply = await client.request_create_agent(graph, options)
	var node: Variant = node_ref.get_ref()
	if node == null or not is_instance_valid(node):
		if reply != null and reply.is_ok() and reply.value is TryllAgentHandle:
			(reply.value as TryllAgentHandle).dispose()
		return
	(node as TryllAgent)._finish_create(reply, generation)


func _finish_create(reply: TryllReply, generation: int) -> void:
	if generation != _create_generation:
		# Destroyed, disconnected or replaced while the creation was in flight.
		if reply != null and reply.is_ok() and reply.value is TryllAgentHandle:
			(reply.value as TryllAgentHandle).dispose()
		return
	_create_in_flight = false
	if reply == null or not reply.is_ok() or not reply.value is TryllAgentHandle:
		var err := _error_of(reply) if reply != null and not reply.is_ok() else TryllError.make(-1, "request_create_agent returned no agent")
		TryllLog.error("TryllAgent: create_agent failed: %s" % err)
		error.emit(err)
		return
	var handle := reply.value as TryllAgentHandle
	_agent = handle
	_pending_delivery = null
	handle.display_name = str(name)
	handle.listener_probe = _listens
	handle.answer_text.connect(_on_answer_text)
	handle.turn_complete.connect(_on_turn_complete)
	handle.error.connect(_on_agent_error)
	handle.tool_call.connect(_on_tool_call)
	handle.intent_classified.connect(_on_intent_classified)
	handle.intent_llm_classified.connect(_on_intent_llm_classified)
	handle.paused.connect(_on_paused)
	handle.node_event.connect(_on_node_event)
	handle.tts_audio_format.connect(_on_tts_audio_format)
	for tool_name: String in _tool_handlers:
		handle.register_tool(tool_name, _tool_handlers[tool_name])
	var target := _resolve_speaker()
	if target != null:
		handle.tts_audio_format.connect(target.handle_format)
		handle.tts_audio.connect(target.handle_audio)
		_wired_speaker = target
	# variable_overrides assigned while the creation was in flight staged nothing (there was no agent): stage what
	# differs from the values the agent was created with. Before the queued message, so the writes go out with it.
	apply_variable_overrides_to_live_agent()
	agent_created.emit()
	# A message sent before the agent existed goes out now.
	try_flush_pending_message()


func _detach(handle: TryllAgentHandle) -> void:
	for pair: Array in [[&"answer_text", _on_answer_text], [&"turn_complete", _on_turn_complete],
			[&"error", _on_agent_error], [&"tool_call", _on_tool_call], [&"intent_classified", _on_intent_classified],
			[&"intent_llm_classified", _on_intent_llm_classified], [&"paused", _on_paused], [&"node_event", _on_node_event],
			[&"tts_audio_format", _on_tts_audio_format]]:
		if handle.is_connected(pair[0], pair[1]):
			handle.disconnect(pair[0], pair[1])
	if _wired_speaker != null and is_instance_valid(_wired_speaker):
		if handle.tts_audio_format.is_connected(_wired_speaker.handle_format):
			handle.tts_audio_format.disconnect(_wired_speaker.handle_format)
		if handle.tts_audio.is_connected(_wired_speaker.handle_audio):
			handle.tts_audio.disconnect(_wired_speaker.handle_audio)
	_wired_speaker = null
	if handle.listener_probe == Callable(self, &"_listens"):
		handle.listener_probe = Callable()


func _resolve_speaker() -> TryllSpeaker:
	if speaker.is_empty():
		return null
	return get_node_or_null(speaker) as TryllSpeaker


func _provision_speaker() -> void:
	var found: TryllSpeaker = null
	for child: Node in get_children():
		if child is TryllSpeaker:
			found = child
			break
	if found == null:
		found = TryllSpeaker.new()
		found.name = SPEAKER_CHILD_NAME
		add_child(found)
	speaker = get_path_to(found)


func _invalidate_create_state() -> void:
	_create_generation += 1
	_create_in_flight = false


func _clear_send_queue() -> void:
	_pending_message = ""
	_in_flight_message = ""
	_turn_in_flight = false
	_turn_confirmed = false


func _unsubscribe_client() -> void:
	if _client != null and is_instance_valid(_client):
		if _client.connection_changed.is_connected(_on_connection_changed):
			_client.connection_changed.disconnect(_on_connection_changed)
		if _client.create_session_complete.is_connected(_on_create_session_complete):
			_client.create_session_complete.disconnect(_on_create_session_complete)
	_client = null

# -- Internals: client and agent signals --------------------------------------


func _on_create_session_complete(err: TryllError) -> void:
	# The session is live: creating the agent is allowed now.
	if err != null and err.is_ok() and auto_create_on_connect and not has_agent():
		create_agent()


func _on_connection_changed(connected: bool) -> void:
	# Never create on a raw connect: the session does not exist yet.
	if connected:
		return
	_invalidate_create_state()
	_clear_send_queue()
	if _agent == null:
		return
	# The connection is gone, so nothing is sent: the handle was already invalidated by the agents service.
	_detach(_agent)
	_agent = null
	_pending_delivery = null
	agent_destroyed.emit()


func _on_answer_text(node_name: String, text: String, is_delta: bool, is_final: bool) -> void:
	_confirm_turn()
	answer_text.emit(node_name, text, is_delta, is_final)


func _on_turn_complete(status: int, debug_info: String, tokens_generated: int) -> void:
	_turn_in_flight = false
	_turn_confirmed = false
	_in_flight_message = ""
	turn_complete.emit(status, debug_info, tokens_generated)
	# A line sent during the turn goes out now.
	try_flush_pending_message()


func _on_agent_error(err: TryllError) -> void:
	# The handle's error signal also carries rejected variable flushes (explicit ones, set_voice's, automatic ones).
	# Once an event of the in-flight turn arrived, the server accepted that send, so neither AGENT_BUSY nor
	# FRAME_TOO_LARGE can be its refusal: the turn keeps running and the error is only reported. Known gap, the same
	# as the native layer's: a flush refused before the turn's first event looks like a refused send and requeues it.
	if err != null and err.code == TryllErrorCode.AGENT_BUSY and not _in_flight_message.is_empty() and not _turn_confirmed:
		# A refused send is not lost: put it back (a newer queued line wins) and wait for the next turn end, KV call
		# or policy flush. A refusal has no turn_complete, and it is not resent from here.
		if _pending_message.is_empty():
			_pending_message = _in_flight_message
		_in_flight_message = ""
		_turn_in_flight = false
		_turn_confirmed = false
		message_queued.emit(_pending_message)
	elif err != null and err.code == TryllErrorCode.FRAME_TOO_LARGE and _turn_in_flight and not _turn_confirmed:
		# A local size refusal has no turn_complete either: drop the oversized line and let a newer one go.
		_in_flight_message = ""
		_turn_in_flight = false
		_turn_confirmed = false
		try_flush_pending_message()
	error.emit(err)


func _on_tool_call(tc: TryllToolCall) -> void:
	_confirm_turn()
	tool_call.emit(tc)


func _on_intent_classified(classification: TryllIntentClassification) -> void:
	_confirm_turn()
	intent_classified.emit(classification)


func _on_intent_llm_classified(classification: TryllIntentLlmClassification) -> void:
	_confirm_turn()
	intent_llm_classified.emit(classification)


func _on_paused(node_name: String, pending_exit: String) -> void:
	_confirm_turn()
	paused.emit(node_name, pending_exit)


func _on_node_event(node_name: String, event_type: String, kv: Dictionary) -> void:
	_confirm_turn()
	node_event.emit(node_name, event_type, kv)


func _on_tts_audio_format(_node_name: String, _sample_rate: int, _channels: int, _bits_per_sample: int) -> void:
	_confirm_turn()


# An event of the in-flight turn arrived: the server runs it (the native layer's ConfirmTurn).
func _confirm_turn() -> void:
	if _turn_in_flight:
		_turn_confirmed = true


# The handle's listener probe: a connection to one of this node's forwarded signals listens to the agent's.
func _listens(signal_name: StringName) -> bool:
	return FORWARDED_SIGNALS.has(signal_name) and get_signal_connection_list(signal_name).size() > 0

# -- Internals: live edits ----------------------------------------------------


func _apply_live_voice_delivery() -> void:
	if Engine.is_editor_hint() or not has_agent():
		return
	var desired := effective_voice_delivery()
	# Compare with the request still in flight, not only with the last acknowledged mode: the server applies one
	# agent's requests in order, so the last one sent is the one that ends up live.
	var current: String = _pending_delivery if _pending_delivery is String \
		else TryllAgentConfig.normalize_voice_delivery(_agent.delivery_mode)
	if current == desired:
		return
	_pending_delivery = desired
	_send_delivery(_agent, desired, weakref(self), str(name))


# Static so the change completes (and is logged) even if the node is freed while it waits.
static func _send_delivery(handle: TryllAgentHandle, mode: String, node_ref: WeakRef, node_name: String) -> void:
	var wire := TryllVoiceProfile.NEUTRAL_MODE if mode.is_empty() else mode
	var err: TryllError = await handle.set_delivery_mode(wire)
	if not err.is_ok():
		TryllLog.warning(DELIVERY_NOT_APPLIED_WARNING % [node_name, wire, err.get_code_name(), err.message])
	var node := node_ref.get_ref() as TryllAgent
	# Clear the in-flight marker only when no newer request replaced it and the node still has this agent.
	if node != null and node._agent == handle and node._pending_delivery is String and node._pending_delivery == mode:
		node._pending_delivery = null


static func _stage_variable(vars: TryllAgentVariables, decl: TryllVariableDecl) -> TryllError:
	match decl.type:
		TryllVariableDecl.TYPE_INT:
			return vars.set_int(decl.var_name, decl.int_value)
		TryllVariableDecl.TYPE_FLOAT:
			return vars.set_float(decl.var_name, decl.float_value)
		TryllVariableDecl.TYPE_STRING:
			return vars.set_string(decl.var_name, decl.string_value)
		TryllVariableDecl.TYPE_BOOL:
			return vars.set_bool(decl.var_name, decl.bool_value)
		TryllVariableDecl.TYPE_STRING_SET:
			return vars.set_string_set(decl.var_name, decl.string_set_value)
	return TryllError.make(TryllErrorCode.INVALID_VARIABLE_VALUE, "Unsupported type %d" % decl.type)


static func _same_value(a: Variant, b: Variant) -> bool:
	return typeof(a) == typeof(b) and a == b

# -- Internals: results -------------------------------------------------------


static func _not_ready() -> TryllError:
	return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, AGENT_NOT_READY)


static func _not_ready_reply() -> TryllReply:
	return TryllReply.fail(TryllErrorCode.INVALID_AGENT_ID, AGENT_NOT_READY)


static func _error_of(reply: TryllReply) -> TryllError:
	if reply == null:
		return TryllError.make(-1, TryllAsync.NO_OP_MESSAGE)
	if reply.error != null:
		return reply.error
	return TryllError.ok() if reply.is_ok() else TryllError.make(-1, "")


static func _dictionary_of(reply: TryllReply) -> Dictionary:
	return reply.value if reply != null and reply.is_ok() and reply.value is Dictionary else {}


static func _count_of(reply: TryllReply) -> int:
	return int(reply.value) if reply != null and reply.is_ok() and (reply.value is int or reply.value is float) else 0
