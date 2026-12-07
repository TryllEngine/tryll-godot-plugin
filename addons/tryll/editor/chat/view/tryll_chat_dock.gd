# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends MarginContainer
## Content of the [code]Tryll Chat[/code] dock: talk to one agent from the editor without running the game and
## inspect each turn (spec 05 section 1 with the Godot mapping of master design 7.8; Unity [code]TryllChatWindow[/code]).
##
## Layout (8 px padding, top to bottom): the config box (agent picker, [code]Voice Input[/code] dropdown with the
## voice section: [code]Voice Component[/code] slot for the Actor component source, [code]STT Model[/code] with its
## tier badge and [code]Mic Device[/code] for the Chat source), the toolbar ([code]Start[/code]/[code]Stop[/code],
## status bar, server mode badge, [code]Compare in Lab…[/code], inspector toggle), the banner, and the split with the
## chat column (bubbles, then the input row: mic button, mode caret, text input, [code]Send[/code] /
## [code]Stop[/code]) and the shared Turn Inspector.
## [br][br]
## [b]The editor never touches the running game.[/b] Start reads the picked [code]TryllAgent[/code] node's exported
## configuration ([method TryllAgentConfig.from_node], with diagnostics on for this run) and creates an editor-owned
## agent on the editor client once the dock's editor session is Ready.
## [br][br]
## [b]Tools.[/b] Like Unity's Chat, whose agent carries the scene component's handlers, Chat's agent gets the picked
## node's tool handlers ([code]chat/logic/tryll_chat_tools.gd[/code]: the [code]tryll_lab_get_tool_handler[/code] hook
## of a [code]@tool[/code] script, else a handler registered on the node). They are the only scene-node methods Chat
## calls, with [code]reset_tool_state()[/code] when the agent is created. A tool with no handler stays paused until
## the turn ends as PauseTimedOut; a handler failure cancels the paused turn.
## Voice goes through an editor-owned voice input ([code]tryll_chat_voice.gd[/code]): for the [code]Chat[/code] source
## from the Chat fields, for [code]Actor component[/code] from a [code]TryllVoiceInput[/code] node read with
## [method TryllVoiceInputConfig.from_node]. The Voice Component slot fills itself with
## [method TryllVoiceInputConfig.find_for_agent] whenever the agent changes and the slot is empty or was filled
## automatically.
## [br][br]
## States: Idle, Connecting, Configuring, CheckingModels, CreatingAgent, CreatingVoiceInput, Ready, Error. Idle and
## Error are startable (the button reads [code]Start[/code] and the config box is enabled). A missing agent, or the
## Actor component source without a resolved voice node, rejects Start: the dock stays Idle, logs a warning and shows
## the text on the banner. Stop disposes the voice input, destroys the agent and stops the session; the turn history
## stays until the next Start. Hiding the dock (another bottom tab) keeps the chat running; closing the dock stops it.
## [br][br]
## The config is saved per user and project ([code]chat/logic/tryll_chat_config.gd[/code]); the Voice Component is
## saved with its own scene, so it resolves again only in that scene. [method live_agent_for_node] reports Chat's
## agent to the agent inspector (the [code]chat[/code] service of [code]feature.gd[/code]). [method debug_snapshot]
## and the [code]debug_*[/code] methods drive the dock in tests.

const Logic := preload("res://addons/tryll/editor/chat/logic/tryll_chat_turn_logic.gd")
const Voice := preload("res://addons/tryll/editor/chat/logic/tryll_chat_voice_state.gd")
const Config := preload("res://addons/tryll/editor/chat/logic/tryll_chat_config.gd")
const Tools := preload("res://addons/tryll/editor/chat/logic/tryll_chat_tools.gd")
const ChatVoice := preload("res://addons/tryll/editor/chat/view/tryll_chat_voice.gd")
const Bubbles := preload("res://addons/tryll/editor/chat/view/tryll_chat_bubbles.gd")
const NodeSlot := preload("res://addons/tryll/editor/chat/view/tryll_chat_node_slot.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const StatusBar := preload("res://addons/tryll/editor/ui/tryll_status_bar.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const ServerModeBadge := preload("res://addons/tryll/editor/ui/tryll_server_mode_badge.gd")
const InspectorSplit := preload("res://addons/tryll/editor/ui/tryll_inspector_split.gd")

## Dock states (Unity [code]TryllChatWindow.State[/code]).
enum State { IDLE, CONNECTING, CONFIGURING, CHECKING_MODELS, CREATING_AGENT, CREATING_VOICE_INPUT, READY, ERROR }

## Names of [enum State], for logs and tests.
const STATE_NAMES: PackedStringArray = [
	"Idle", "Connecting", "Configuring", "CheckingModels", "CreatingAgent", "CreatingVoiceInput", "Ready", "Error",
]

## Name of the editor client service (design 7.8).
const EDITOR_CLIENT_SERVICE := "editor_client"
## Name of the Turn Inspector service.
const TURN_INSPECTOR_SERVICE := "turn_inspector"
## Name of the Dialog Lab service (Compare in Lab).
const DIALOG_LAB_SERVICE := "dialog_lab"
## Method of the Dialog Lab service that opens the Lab seeded from Chat.
const DIALOG_LAB_METHOD := &"open_from_chat"

## Start button text while startable.
const START_TEXT := "Start"
## Start button text while running.
const STOP_TEXT := "Stop"
## Send button text.
const SEND_TEXT := "Send"
## Turn stop button text (shown instead of Send while a turn is in flight).
const TURN_STOP_TEXT := "Stop"
## Compare in Lab button text.
const COMPARE_TEXT := "Compare in Lab…"
## Inspector toggle text while the inspector is shown.
const INSPECTOR_SHOWN_TEXT := "Inspector ▸"
## Inspector toggle text while the inspector is hidden.
const INSPECTOR_HIDDEN_TEXT := "Inspector ◂"
## Mic button glyph.
const MIC_GLYPH := "●"
## Mode caret glyph.
const CARET_GLYPH := "▾"
## Config label: the agent picker.
const LABEL_AGENT := "Agent Component"
## Config label: the voice source dropdown.
const LABEL_VOICE_INPUT := "Voice Input"
## Config label: the Voice Component slot.
const LABEL_VOICE_COMPONENT := "Voice Component"
## Config label: the STT model dropdown.
const LABEL_STT_MODEL := "STT Model"
## Config label: the mic device dropdown.
const LABEL_MIC_DEVICE := "Mic Device"
## Caption of the empty agent picker.
const AGENT_EMPTY_TEXT := "None (TryllAgent) — click or drag a node here"
## Caption of the empty Voice Component slot.
const VOICE_EMPTY_TEXT := "None (TryllVoiceInput) — click or drag a node here"
## Tooltip of the agent picker.
const AGENT_TOOLTIP := "The TryllAgent node of the edited scene that Chat builds its own agent from. Click to pick one, or drag one here from the Scene dock."
## Start rejection when no agent is picked ([code]%s[/code] = the action).
const MISSING_AGENT := "Assign a TryllAgent before %s: a scene node of type TryllAgent (Add Child Node ▸ TryllAgent)."
## Start rejection when the picked agent's scene is not open ([code]%s[/code] = the scene, the action).
const LOST_AGENT := "Agent Component reference was lost: %s is not open in the editor. Re-assign it from the scene, then %s."
## Start rejection when the picked agent's scene is open but its saved path no longer leads to a TryllAgent (it was
## renamed, moved or deleted; [code]%s[/code] = the node path, the scene, the action).
const LOST_AGENT_NODE := "Agent Component reference was lost: no Agent Component at %s in %s. Re-assign it from the scene, then %s."
## Action word of the Start rejection.
const ACTION_STARTING := "starting"
## Warning banner when the project does not enable audio input.
const MIC_INPUT_OFF := "Microphone input is off. Turn on Project Settings > Audio > Driver > Enable Input and restart the editor."
## Log line when Compare in Lab finds no Dialog Lab.
const LAB_UNAVAILABLE := "Tryll Dialog Lab is not available in this editor."
## Message of an agent error without one.
const AGENT_ERROR_DEFAULT := "Agent error"
## Error of a turn that was in flight when the session came back after a server restart.
const CONNECTION_LOST_TEXT := "Connection lost: the server restarted."
## Prefix of the dock's log lines (after [code][Tryll] [/code]).
const LOG_PREFIX := "TryllChatWindow: "
## Width (unscaled px) of the config label column.
const LABEL_WIDTH := 150.0
## Width (unscaled px) of the voice section label column.
const VOICE_LABEL_WIDTH := 136.0
## Indent (unscaled px) of the voice section.
const VOICE_INDENT := 14.0
## Width (unscaled px) of the STT tier badge.
const TIER_BADGE_WIDTH := 92.0

var _ctx: Object = null
var _built: bool = false
var _shut_down: bool = false
var _open: bool = false
var _config: Config = Config.new()
var _state: int = State.IDLE
var _status: String = Contract.STATUS_IDLE
var _reject_text: String = ""
var _session: RefCounted = null
var _agent: TryllAgentHandle = null
var _hooked_client: Object = null
var _generation: int = 0
var _turns: Array[Logic.TurnRecord] = []
var _active_turn: Logic.TurnRecord = null
var _turn_sequence: int = 0
var _selected_key: String = ""
var _turn_in_flight: bool = false
var _typed: String = ""
var _voice: ChatVoice = ChatVoice.new()
var _agent_node: Node = null
var _voice_node: Node = null
var _voice_auto_picked: bool = false
var _last_agent_options: Dictionary = {}
var _last_lab_request: Dictionary = {}
var _inspector_factory: Object = null
var _plugin_hooked: Object = null

## Test seam: when valid, [code]debug_edited_root_for_tests.call()[/code] is used as the edited scene root instead
## of the editor's (a headless editor test cannot open its in-memory scenes as the edited scene).
var debug_edited_root_for_tests: Callable = Callable()

var _column: VBoxContainer
var _config_box: VBoxContainer
var _config_controls: Array[BaseButton] = []
var _agent_slot: NodeSlot
var _agent_clear: Button
var _voice_source_option: OptionButton
var _voice_section: MarginContainer
var _voice_component_row: HBoxContainer
var _voice_slot: NodeSlot
var _voice_clear: Button
var _stt_row: HBoxContainer
var _stt_option: OptionButton
var _stt_badge: Label
var _mic_row: HBoxContainer
var _mic_option: OptionButton
var _start_button: Button
var _status_bar: StatusBar
var _server_badge: ServerModeBadge
var _compare_button: Button
var _inspector_toggle: Button
var _banner: Banner
var _split: InspectorSplit
var _bubbles: Bubbles
var _inspector_view: Control
var _mic_button: Button
var _caret_button: MenuButton
var _input_field: LineEdit
var _send_button: Button
var _turn_stop_button: Button
var _labels: Array[Label] = []


func _init() -> void:
	name = "ChatDock"
	_voice.changed.connect(_refresh_input_row)
	_voice.utterance_final.connect(_on_utterance_final)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


func _process(_delta: float) -> void:
	if _built and _voice.ui.inline_capturing:
		_voice.pump()


## Builds the dock for [param ctx] (the editor context; may be null in tests). Loads the saved config and resolves
## the saved agent and voice nodes in the edited scene. Call once, after the dock entered the tree. Nothing connects
## until Start.
func setup(ctx: Object) -> void:
	if _built:
		return
	_ctx = ctx
	_config.reload_for_chat()
	_inspector_factory = _service(TURN_INSPECTOR_SERVICE)
	_build_ui()
	_built = true
	_hook_plugin()
	_resolve_saved_refs()
	if _config.voice_source == Voice.SOURCE_COMPONENT and _live_voice_node() == null:
		_assign_agent_voice(true)
	_refresh_stt_choices()
	_refresh_mic_choices()
	_rebuild_chat()
	_render_inspector()
	_refresh_ui()


## The dock became visible: re-resolve the saved scene references and refresh the device and model lists.
func on_dock_opened() -> void:
	if _shut_down or not _built:
		return
	_open = true
	_resolve_saved_refs()
	_refresh_stt_choices()
	_refresh_mic_choices()
	_refresh_ui()


## The dock was hidden (another tab) or closed: save the config. A running chat keeps running while hidden.
func on_dock_closed() -> void:
	if not _built:
		return
	_open = false
	_save_config()


## The dock was closed by the user ([signal EditorDock.closed]): Stop, then save the config (Unity window close).
func on_dock_closed_for_good() -> void:
	if not _built:
		return
	if _state != State.IDLE:
		stop()
	_save_config()


## Plugin teardown: stops the chat for good and saves the config.
func shutdown() -> void:
	if _shut_down:
		return
	if _built:
		if _state != State.IDLE:
			stop()
		_save_config()
	_unhook_plugin()
	_shut_down = true


# ── Public actions ──────────────────────────────────────────────────────────

## The Start/Stop button: Start from Idle or Error (Error stops first), else Stop.
func start_or_stop() -> void:
	if _is_startable():
		if _state == State.ERROR:
			stop()
		start()
	else:
		stop()


## Starts a chat run (see the class description). Rejects a missing agent and an Actor component source without a
## voice node. The run continues through the session's signals.
func start() -> void:
	if not _built or _shut_down:
		return
	_reject_text = ""
	var agent := _live_agent_node()
	if agent == null:
		_reject(_missing_agent_message(ACTION_STARTING))
		return
	if _config.voice_source == Voice.SOURCE_COMPONENT and _resolved_voice_node() == null:
		_reject(Voice.missing_component_message(str(agent.name)))
		return

	_generation += 1
	_turns.clear()
	_turn_sequence = 0
	_active_turn = null
	_turn_in_flight = false
	_selected_key = ""
	_last_agent_options = {}
	Voice.on_stop(_voice.ui)
	_rebuild_chat()
	_render_inspector()

	_session = _new_session()
	_session.connect(&"state_changed", _on_session_state_changed)
	_session.connect(&"session_ready", _on_session_ready)
	_session.call(&"start")


## Stops the run: hands-free off, capture off, the voice input disposed, the agent destroyed, the session stopped.
## The turn history stays. State Idle.
func stop() -> void:
	_generation += 1
	_voice.exit_hands_free()
	_voice.dispose()
	_unhook_client()
	_destroy_agent()
	_release_session()
	_active_turn = null
	_turn_in_flight = false
	Voice.on_stop(_voice.ui)
	_selected_key = Logic.sanitize_selection(_selected_key, _turns)
	_rebuild_chat()
	_render_inspector()
	_set_state(State.IDLE, Contract.STATUS_IDLE)


## Sends the typed text as a new turn (the Send button and Enter). Ignored when empty, without an agent, or while a
## turn is busy.
func send() -> void:
	var text := _typed.strip_edges()
	if text.is_empty() or _agent == null or not _agent.is_valid():
		return
	if not _begin_user_turn(text, false):
		return
	_typed = ""
	_input_field.text = ""
	_agent.send_message(text)


## Cancels the running turn (the turn Stop button); it ends through turn_complete with Cancelled, keeping the
## partial text.
func cancel_turn() -> void:
	if _agent == null or not _agent.is_valid():
		return
	_agent.cancel(TryllEnums.CANCEL_MODE_STOP_AND_KEEP)


## Picks [param node] (a TryllAgent node, or null) as the agent, as the picker and a drop do. The Voice Component
## slot is filled again from the new agent when it was empty, filled automatically, or held the old agent's node.
func bind_agent_node(node: Node) -> void:
	var previous := _live_agent_node()
	_agent_node = node if node != null and is_instance_valid(node) else null
	_store_agent_ref()
	var voice_node := _live_voice_node()
	# A kept voice node keeps its saved path: that path carries its own scene, so it does not depend on the agent's.
	if _config.voice_source == Voice.SOURCE_COMPONENT and (voice_node == null or _voice_auto_picked \
			or (previous != null and TryllVoiceInputConfig.find_for_agent(previous) == voice_node)):
		_assign_agent_voice(false)
	_save_config()
	_refresh_ui()


## Puts [param node] (a TryllVoiceInput node, or null) into the Voice Component slot, as a drop does.
func bind_voice_node(node: Node) -> void:
	_voice_auto_picked = false
	_voice_node = node if node != null and is_instance_valid(node) else null
	_store_voice_ref()
	_save_config()
	_refresh_ui()


## Switches the Voice Input dropdown to [param source]. The Chat source is refused (the dropdown snaps back, false
## returned) when the manifest has no STT model and none is saved; otherwise it keeps a registered saved model or
## picks the first registered one. Actor component fills an empty Voice Component slot from the agent.
func set_voice_source(source: int) -> bool:
	var wanted := Voice.clamp_source(source)
	if wanted == _config.voice_source:
		return true
	var choice := Voice.choose_source(wanted, _registered_stt(), _config.stt_model_name)
	if not bool(choice["allowed"]):
		_voice_source_option.select(_config.voice_source)
		return false
	_config.stt_model_name = str(choice["stt_model_name"])
	_config.voice_source = wanted
	if wanted == Voice.SOURCE_COMPONENT and _live_voice_node() == null:
		_assign_agent_voice(true)
	_refresh_stt_choices()
	_save_config()
	_refresh_ui()
	return true


## Sets the voice mode (0 push-to-talk, 1 hands-free; the caret menu). Blocked while a turn is busy. Leaving
## hands-free cancels its utterance; leaving push-to-talk while held ends the utterance.
func set_voice_mode(mode: int) -> void:
	if _turn_busy():
		return
	var wanted := Voice.clamp_mode(mode)
	if _voice.ui.hands_free_active and wanted != Voice.MODE_HANDS_FREE:
		_voice.exit_hands_free()
	if _voice.ui.ptt_held and wanted != Voice.MODE_PUSH_TO_TALK:
		_voice.ui.ptt_held = false
		_voice.end_utterance()
	_config.voice_mode = wanted
	_refresh_mode_menu()
	_save_config()
	_refresh_input_row()


## Shows or hides the Turn Inspector pane and saves the choice.
func toggle_inspector() -> void:
	_config.inspector_visible = not _config.inspector_visible
	if _config.inspector_visible:
		_split.restore()
	else:
		_split.collapse()
	_inspector_toggle.text = INSPECTOR_SHOWN_TEXT if _config.inspector_visible else INSPECTOR_HIDDEN_TEXT
	_save_config()


## Opens the Dialog Lab with the agent node and the conversation as seeded history (service
## [code]dialog_lab[/code], [code]open_from_chat(agent_node, history)[/code]; history items are
## [code]{is_user, text}[/code]). Warns when no agent is picked.
func compare_in_lab() -> void:
	var agent := _live_agent_node()
	if agent == null:
		TryllLog.warning(LOG_PREFIX + Logic.COMPARE_NEEDS_AGENT)
		return
	var history := Logic.build_lab_history(_turns)
	var skipped := Logic.lab_history_skipped_warning(history.skipped_turn_count)
	if not skipped.is_empty():
		TryllLog.warning(skipped.trim_prefix(TryllLog.PREFIX))
	_last_lab_request = {"agent": agent, "history": history.items.duplicate(true)}
	var lab := _service(DIALOG_LAB_SERVICE)
	if lab == null or not lab.has_method(DIALOG_LAB_METHOD):
		TryllLog.warning(LOG_PREFIX + LAB_UNAVAILABLE)
		return
	lab.call(DIALOG_LAB_METHOD, agent, history.items)


## Chat's live agent handle when Chat hosts an agent built from [param node] (the picked TryllAgent node), else
## null. The agent inspector reads it through the [code]chat[/code] service for its live section.
func live_agent_for_node(node: Node) -> TryllAgentHandle:
	if _agent != null and _agent.is_valid() and node != null and node == _live_agent_node():
		return _agent
	return null


# ── Session and agent ───────────────────────────────────────────────────────

func _on_session_state_changed(state: int, status_text: String) -> void:
	match state:
		Session.State.IDLE:
			_set_state(State.IDLE, status_text)
		Session.State.LAUNCHING_SERVER, Session.State.CONNECTING:
			_set_state(State.CONNECTING, status_text)
		Session.State.CONFIGURING:
			_set_state(State.CONFIGURING, status_text)
		Session.State.CHECKING_MODELS:
			_set_state(State.CHECKING_MODELS, status_text)
		Session.State.READY:
			pass
		Session.State.ERROR:
			# Release the failed session before showing Error, so a retry cannot stack another lease.
			_generation += 1
			_voice.dispose()
			_unhook_client()
			_release_session()
			_destroy_agent()
			_fail(status_text)


func _on_session_ready() -> void:
	if _agent != null and _agent.is_valid():
		return
	# A session that comes back after a server restart: the old connection took the agent and the voice input with it.
	# A self-initiated close runs no turn watchdog, so the old handle never settles a turn that was in flight: it is
	# settled here, or the input row would stay busy and the turn Stop would cancel on an agent with no turn.
	if _active_turn != null or _turn_in_flight:
		_settle_active_turn(Logic.TURN_STATUS_ERROR, "", 0, CONNECTION_LOST_TEXT)
	_destroy_agent()
	_create_agent()


func _create_agent() -> void:
	var generation := _generation
	_set_state(State.CREATING_AGENT, Contract.STATUS_CREATING_AGENT)
	var node := _live_agent_node()
	if node == null:
		_fail(_missing_agent_message(ACTION_STARTING))
		return
	var client := _session_client()
	if client == null:
		_fail(Session.ERROR_NO_CLIENT)
		return
	_hook_client(client)
	var cfg := TryllAgentConfig.from_node(node)
	if not cfg.is_ok():
		_fail("Agent error: %s" % cfg.error.message)
		return
	var options := cfg.to_create_options()
	# Transient diagnostics: Chat's own agent always carries turn debug info for the Turn Inspector.
	options["enable_diagnostics"] = true
	options["display_name"] = Logic.assistant_name(str(node.name))
	_last_agent_options = options
	var reply: TryllReply = await client.call(&"request_create_agent", cfg.graph, options)
	if generation != _generation or _shut_down:
		if reply != null and reply.is_ok() and reply.value is TryllAgentHandle:
			(reply.value as TryllAgentHandle).dispose()
		return
	if reply == null or not reply.is_ok():
		var message := reply.error.message if reply != null and reply.error != null else ""
		_fail("Agent error: %s" % (AGENT_ERROR_DEFAULT if message.is_empty() else message))
		return
	_adopt_agent(reply.value as TryllAgentHandle, node, cfg.graph)
	_on_agent_created(generation)


# Takes [param handle] as Chat's agent built from [param node] with [param graph], installs the node's tool handlers,
# and lets an open inspector of that node show it.
func _adopt_agent(handle: TryllAgentHandle, node: Node, graph: TryllGraphDescription) -> void:
	_agent = handle
	_agent.display_name = Logic.assistant_name(str(node.name))
	_agent.answer_text.connect(_on_answer_text)
	_agent.turn_complete.connect(_on_turn_complete)
	_agent.error.connect(_on_agent_error)
	_agent.tool_handler_error.connect(_on_tool_handler_error)
	Tools.reset_tool_state(node)
	for tool_name: String in Tools.handled_tool_names(graph, node):
		_agent.register_tool(tool_name, Tools.make_handler(node, tool_name))
	_refresh_inspected(node)


func _on_agent_created(generation: int) -> void:
	var source := _config.voice_source
	if source == Voice.SOURCE_OFF or (source == Voice.SOURCE_CHAT and _config.stt_model_name.strip_edges().is_empty()):
		_set_state(State.READY, Contract.STATUS_READY)
		return
	_set_state(State.CREATING_VOICE_INPUT, Contract.STATUS_CREATING_VOICE_INPUT)
	var voice_node: Node = null
	if source == Voice.SOURCE_COMPONENT:
		voice_node = _resolved_voice_node()
		if voice_node == null:
			var agent := _live_agent_node()
			_fail(Voice.missing_component_message(str(agent.name) if agent != null else "the agent"))
			return
	var failure: String = await _voice.create(_session_client(), source, _config.stt_model_name, voice_node, _config.mic_device_name)
	if generation != _generation or _shut_down:
		return
	if not failure.is_empty():
		_fail(failure)
		return
	_set_state(State.READY, Contract.STATUS_READY)


func _on_answer_text(_node_name: String, text: String, is_delta: bool, _is_final: bool) -> void:
	if _active_turn == null:
		return
	Logic.append_assistant_delta(_active_turn, text, is_delta)
	_bubbles.update_streaming(_active_turn, _assistant_name())


func _on_turn_complete(status: int, debug_info: String, tokens_generated: int) -> void:
	_settle_active_turn(status, debug_info, tokens_generated, Logic.turn_error_text(status, debug_info))
	if _voice.ui.hands_free_active and _state == State.READY:
		_begin_utterance(true)


func _on_agent_error(err: TryllError) -> void:
	var message := err.message if err != null and not err.message.is_empty() else AGENT_ERROR_DEFAULT
	_settle_active_turn(Logic.TURN_STATUS_ERROR, "", 0, message)
	_fail("Agent error: %s" % message)


# A failed tool handler leaves the turn paused on the server: cancel it (the agent's error signal settles the turn).
func _on_tool_handler_error(_err: TryllError) -> void:
	if _agent != null and _agent.is_valid() and _agent.has_paused_tool_batch():
		_agent.cancel(TryllEnums.CANCEL_MODE_STOP_AND_DISCARD)


func _on_client_error(err: TryllError) -> void:
	_fail("Client error: %s" % (err.message if err != null else ""))


func _settle_active_turn(status: int, debug_info: String, tokens: int, error_text: String) -> bool:
	_turn_in_flight = false
	if _active_turn == null:
		_refresh_input_row()
		return false
	var completed := _active_turn
	Logic.finalize_turn(completed, status, debug_info, tokens, error_text)
	_selected_key = Logic.on_turn_completed(_selected_key, _turns, completed)
	_active_turn = null
	_rebuild_chat()
	_render_inspector()
	_refresh_input_row()
	return true


func _begin_user_turn(text: String, from_voice: bool) -> bool:
	if not Logic.can_begin_turn(_active_turn, _turn_in_flight):
		return false
	_turn_sequence += 1
	_active_turn = Logic.begin_turn(_turn_sequence, text, from_voice)
	_turns.append(_active_turn)
	_bubbles.append_user(text)
	_bubbles.reset_following()
	_turn_in_flight = true
	_refresh_input_row()
	return true


func _destroy_agent() -> void:
	if _agent == null:
		return
	var node := _live_agent_node()
	if _agent.answer_text.is_connected(_on_answer_text):
		_agent.answer_text.disconnect(_on_answer_text)
	if _agent.turn_complete.is_connected(_on_turn_complete):
		_agent.turn_complete.disconnect(_on_turn_complete)
	if _agent.error.is_connected(_on_agent_error):
		_agent.error.disconnect(_on_agent_error)
	if _agent.tool_handler_error.is_connected(_on_tool_handler_error):
		_agent.tool_handler_error.disconnect(_on_tool_handler_error)
	_agent.dispose()
	_agent = null
	_refresh_inspected(node)


# Rebuilds the editor inspector when it shows [param node], so its live agent section appears or goes away at once.
func _refresh_inspected(node: Node) -> void:
	if node == null or not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return
	var inspector := Engine.get_singleton(&"EditorInterface").call(&"get_inspector") as EditorInspector
	if inspector == null or inspector.get_edited_object() != node:
		return
	inspector.edit(null)
	inspector.edit(node)


func _release_session() -> void:
	var session := _session
	_session = null
	if session == null:
		return
	if session.is_connected(&"state_changed", _on_session_state_changed):
		session.disconnect(&"state_changed", _on_session_state_changed)
	if session.is_connected(&"session_ready", _on_session_ready):
		session.disconnect(&"session_ready", _on_session_ready)
	session.call(&"stop")


func _hook_client(client: Object) -> void:
	if _hooked_client == client:
		return
	_unhook_client()
	if client != null and is_instance_valid(client) and client.has_signal(&"error"):
		client.connect(&"error", _on_client_error)
		_hooked_client = client


func _unhook_client() -> void:
	if _hooked_client != null and is_instance_valid(_hooked_client) and _hooked_client.is_connected(&"error", _on_client_error):
		_hooked_client.disconnect(&"error", _on_client_error)
	_hooked_client = null


func _session_client() -> Object:
	if _session == null:
		return null
	var client: Object = _session.get(&"client")
	return client if client != null and is_instance_valid(client) else null


func _new_session() -> RefCounted:
	var host := _service(EDITOR_CLIENT_SERVICE)
	if host != null and host.has_method(&"new_session"):
		return host.call(&"new_session", true) as RefCounted
	return Session.new(_ctx as RefCounted, true)


# ── Voice ───────────────────────────────────────────────────────────────────

func _can_drive_voice() -> bool:
	return Voice.voice_controls_ready(_config.voice_source, _state == State.READY, _voice.has_voice(), _turn_busy())


func _begin_utterance(auto_finish_on_silence: bool) -> void:
	if not _voice.has_voice() or _turn_busy():
		return
	if not Voice.can_begin_utterance(_voice.ui, _voice.is_voice_active(), _config.voice_source):
		return
	_voice.begin_utterance(auto_finish_on_silence)
	_refresh_input_row()


func _enter_hands_free() -> void:
	if _turn_busy():
		return
	_voice.ui.hands_free_active = true
	_begin_utterance(true)


func _on_mic_down() -> void:
	if not _can_drive_voice():
		return
	if _config.voice_mode == Voice.MODE_PUSH_TO_TALK:
		if _voice.ui.ptt_held or _voice.ui.awaiting_utterance_final:
			return
		Voice.on_ptt_press(_voice.ui)
		_begin_utterance(false)
	elif _voice.ui.hands_free_active:
		_voice.exit_hands_free()
	else:
		_enter_hands_free()
	_refresh_input_row()


func _on_mic_up() -> void:
	if _voice.ui.ptt_held:
		_voice.ui.ptt_held = false
		_voice.end_utterance()
		_refresh_input_row()


func _on_utterance_final(text: String) -> void:
	if not text.is_empty():
		if not _begin_user_turn(text, true):
			TryllLog.warning(Logic.OVERLAPPING_TRANSCRIPT_WARNING.trim_prefix(TryllLog.PREFIX))
		elif _agent != null and _agent.is_valid():
			_agent.send_message(text)
	elif _voice.ui.hands_free_active and _state == State.READY:
		_begin_utterance(true)
	_refresh_input_row()


func _shortcut_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.keycode != KEY_D or not key.pressed or key.echo or not key.ctrl_pressed:
		return
	if not _has_focus_inside():
		return
	if not Voice.can_press_ptt_key(_voice.ui, _config.voice_source, _state == State.READY, _voice.has_voice(), _turn_busy(),
			_config.voice_mode):
		return
	Voice.on_ptt_press(_voice.ui)
	_begin_utterance(false)
	accept_event()


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.keycode != KEY_D or key.pressed or not _voice.ui.ptt_held:
		return
	_voice.ui.ptt_held = false
	_voice.end_utterance()
	_refresh_input_row()
	get_viewport().set_input_as_handled()


func _has_focus_inside() -> bool:
	if not is_inside_tree():
		return false
	var focus_owner := get_viewport().gui_get_focus_owner()
	return focus_owner != null and (focus_owner == self or is_ancestor_of(focus_owner))


# ── Agent and voice node references ─────────────────────────────────────────

func _live_agent_node() -> Node:
	if _agent_node != null and is_instance_valid(_agent_node) and not _agent_node.is_queued_for_deletion():
		return _agent_node
	return null


func _live_voice_node() -> Node:
	if _voice_node != null and is_instance_valid(_voice_node) and not _voice_node.is_queued_for_deletion():
		return _voice_node
	return null


func _resolved_voice_node() -> Node:
	var agent := _live_agent_node()
	var sibling: Node = TryllVoiceInputConfig.find_for_agent(agent) if agent != null else null
	return Voice.resolve_component(_live_voice_node(), sibling) as Node


# Fills the Voice Component slot from the agent's TryllVoiceInput sibling. With [param keep_saved_path], a saved
# path is not erased when nothing was found: its node may only be missing for now (its scene is closed, or not
# loaded yet after an editor restart), and [method _resolve_saved_refs] tries it again on the next scene change.
# Re-binding the agent passes false: a slot that followed the old agent is cleared when the new one has no sibling.
func _assign_agent_voice(keep_saved_path: bool) -> void:
	var agent := _live_agent_node()
	var sibling: Node = TryllVoiceInputConfig.find_for_agent(agent) if agent != null else null
	_voice_auto_picked = sibling != null
	_voice_node = sibling
	if sibling != null or not keep_saved_path or _config.voice_component_path.is_empty():
		_store_voice_ref()


func _store_agent_ref() -> void:
	var agent := _live_agent_node()
	var root := _edited_root()
	if agent != null and root != null and (root == agent or root.is_ancestor_of(agent)):
		_config.agent_scene = root.scene_file_path
		_config.agent_path = str(root.get_path_to(agent))
	else:
		_config.agent_scene = ""
		_config.agent_path = ""


# Saves the Voice Component slot as the edited scene's file and the node's path relative to that scene's root,
# whatever scene the agent is in. A node outside the edited scene clears both (its path could not be found again).
func _store_voice_ref() -> void:
	var voice_node := _live_voice_node()
	var root := _edited_root()
	if voice_node != null and root != null and (root == voice_node or root.is_ancestor_of(voice_node)):
		_config.voice_component_path = str(root.get_path_to(voice_node))
		_config.voice_scene = root.scene_file_path
	else:
		_config.voice_component_path = ""
		_config.voice_scene = ""


# Resolves the saved agent and Voice Component in the edited scene, each only when that scene is the one it was saved
# in: another scene may hold an unrelated node at the same path.
func _resolve_saved_refs() -> void:
	var root := _edited_root()
	if root == null:
		return
	if _live_agent_node() == null and not _config.agent_path.is_empty() and root.scene_file_path == _config.agent_scene:
		var candidate := root.get_node_or_null(_config.agent_node_path())
		if candidate is TryllAgent:
			_agent_node = candidate
	if _live_voice_node() == null and not _config.voice_component_path.is_empty() and not _config.voice_scene.is_empty() \
			and root.scene_file_path == _config.voice_scene:
		var voice_candidate := root.get_node_or_null(_config.voice_component_node_path())
		if voice_candidate is TryllVoiceInput:
			_voice_node = voice_candidate
			_voice_auto_picked = false


func _missing_agent_message(action: String) -> String:
	if not _config.agent_path.is_empty():
		var root := _edited_root()
		if root != null and not _config.agent_scene.is_empty() and root.scene_file_path == _config.agent_scene:
			return LOST_AGENT_NODE % [_config.agent_path, _config.agent_scene, action]
		var scene := _config.agent_scene if not _config.agent_scene.is_empty() else _config.agent_path
		return LOST_AGENT % [scene, action]
	return MISSING_AGENT % action


func _edited_root() -> Node:
	if debug_edited_root_for_tests.is_valid():
		return debug_edited_root_for_tests.call() as Node
	return NodeSlot.edited_scene_root()


func _hook_plugin() -> void:
	var plugin: Variant = _ctx.get(&"plugin") if _ctx != null else null
	if plugin is EditorPlugin and is_instance_valid(plugin):
		var editor_plugin := plugin as EditorPlugin
		if not editor_plugin.scene_changed.is_connected(_on_scene_changed):
			editor_plugin.scene_changed.connect(_on_scene_changed)
		_plugin_hooked = editor_plugin


func _unhook_plugin() -> void:
	if _plugin_hooked != null and is_instance_valid(_plugin_hooked):
		var editor_plugin := _plugin_hooked as EditorPlugin
		if editor_plugin.scene_changed.is_connected(_on_scene_changed):
			editor_plugin.scene_changed.disconnect(_on_scene_changed)
	_plugin_hooked = null


func _on_scene_changed(_scene_root: Node) -> void:
	if _shut_down or not _built:
		return
	_resolve_saved_refs()
	if _config.voice_source == Voice.SOURCE_COMPONENT and _live_voice_node() == null:
		_assign_agent_voice(true)
	_refresh_ui()


static func _is_agent_node(node: Node) -> bool:
	return node is TryllAgent


static func _is_voice_input_node(node: Node) -> bool:
	return node is TryllVoiceInput


# ── State and chrome ────────────────────────────────────────────────────────

func _is_startable() -> bool:
	return _state == State.IDLE or _state == State.ERROR


func _turn_busy() -> bool:
	return _active_turn != null or _turn_in_flight


func _assistant_name() -> String:
	var agent := _live_agent_node()
	return Logic.assistant_name(str(agent.name) if agent != null else "")


func _set_state(state: int, status: String) -> void:
	_state = state
	_status = status
	if state != State.IDLE:
		_reject_text = ""
	_refresh_ui()


func _reject(message: String) -> void:
	TryllLog.warning(LOG_PREFIX + message)
	_state = State.IDLE
	_status = message
	_reject_text = message
	_refresh_ui()


func _fail(message: String) -> void:
	TryllLog.warning(LOG_PREFIX + message)
	_set_state(State.ERROR, message)


func _refresh_ui() -> void:
	if not _built:
		return
	var startable := _is_startable()
	for control: BaseButton in _config_controls:
		control.disabled = not startable
	_voice_source_option.select(Voice.clamp_source(_config.voice_source))
	var source := _config.voice_source
	_voice_section.visible = Voice.is_voice_enabled(source)
	_voice_component_row.visible = source == Voice.SOURCE_COMPONENT
	_stt_row.visible = source == Voice.SOURCE_CHAT
	_mic_row.visible = source == Voice.SOURCE_CHAT
	_agent_slot.show_node(_live_agent_node())
	_voice_slot.show_node(_live_voice_node())
	_start_button.text = START_TEXT if startable else STOP_TEXT
	_inspector_toggle.text = INSPECTOR_SHOWN_TEXT if _config.inspector_visible else INSPECTOR_HIDDEN_TEXT
	_refresh_status_chrome()
	_refresh_input_row()


func _refresh_status_chrome() -> void:
	var presentation: Dictionary
	if _state == State.CHECKING_MODELS:
		presentation = Status.make(Status.Severity.PROGRESS, Session.STATUS_CHECKING_MODELS)
	else:
		var local: Status.PanelOperation = Status.PanelOperation.NONE
		if _state == State.CREATING_AGENT:
			local = Status.PanelOperation.CREATING_AGENT
		elif _state == State.CREATING_VOICE_INPUT:
			local = Status.PanelOperation.CREATING_VOICE_INPUT
		var phase: Status.OwnerPhase = Status.OwnerPhase.IDLE
		var detail := ""
		if _session != null:
			phase = _session.get(&"owner_phase")
			detail = str(_session.get(&"owner_detail"))
		if _state == State.ERROR:
			phase = Status.OwnerPhase.ERROR
			detail = _status
		presentation = Status.compose(phase, detail, local, Status.EditorPanel.CHAT)
	var retry := int(presentation["action"]) == Status.ActionIntent.RETRY
	_status_bar.bind(presentation, start_or_stop if retry else Callable())

	if _state == State.ERROR and not _status.is_empty():
		_banner.bind(_status, Status.Severity.ERROR)
	elif not _reject_text.is_empty():
		_banner.bind(_reject_text, Status.Severity.WARNING)
	elif Voice.is_voice_enabled(_config.voice_source) and not TryllMicCapture.is_input_enabled():
		_banner.bind(MIC_INPUT_OFF, Status.Severity.WARNING)
	else:
		_banner.dismiss()


func _refresh_input_row() -> void:
	if not _built:
		return
	var busy := _turn_busy()
	var source := _config.voice_source
	var voice_enabled := Voice.is_voice_enabled(source)
	var voice_ready := Voice.voice_controls_ready(source, _state == State.READY, _voice.has_voice(), busy)
	var highlighted := _voice.is_mic_highlighted()
	var recording := _voice.is_recording()
	_mic_button.visible = voice_enabled
	_caret_button.visible = voice_enabled
	_mic_button.disabled = not voice_ready
	_caret_button.disabled = not voice_ready
	_style_mic(highlighted)
	_mic_button.tooltip_text = Voice.mic_tooltip(source, voice_ready, _config.voice_mode, _voice.ui.hands_free_active)

	var row := Logic.input_row_state(_state == State.READY, recording, busy, _turn_in_flight)
	_input_field.editable = bool(row["input_enabled"])
	_send_button.visible = bool(row["send_visible"])
	_send_button.disabled = not bool(row["send_enabled"])
	_turn_stop_button.visible = bool(row["stop_visible"])
	_turn_stop_button.disabled = not bool(row["stop_enabled"])
	var shown := Logic.input_display_text(recording, _voice.ui.partial, _typed)
	if _input_field.text != shown:
		_input_field.text = shown
		_input_field.caret_column = shown.length()


func _rebuild_chat() -> void:
	if _built:
		_bubbles.render(_turns, _active_turn, _selected_key, _assistant_name())


func _render_inspector() -> void:
	if not _built or _inspector_factory == null or not _inspector_view.has_method(&"render"):
		return
	var selected := Logic.find_turn(_turns, _selected_key)
	_inspector_view.call(&"render", Logic.to_inspection(selected, _inspector_factory))


func _select_turn(turn_key: String) -> void:
	_selected_key = turn_key
	_rebuild_chat()
	_render_inspector()


func _on_host_colors_changed() -> void:
	if not _built:
		return
	_restyle()
	_rebuild_chat()
	_render_inspector()
	_refresh_stt_badge()
	_refresh_ui()


# ── Config ──────────────────────────────────────────────────────────────────

func _save_config() -> void:
	_config.save()


func _manifest() -> TryllModelManifest:
	# load_or_null() logs an error when the file is missing; Chat only reads the manifest when it exists.
	if not ResourceLoader.exists(TryllModelManifest.RESOURCE_PATH):
		return null
	return ResourceLoader.load(TryllModelManifest.RESOURCE_PATH) as TryllModelManifest


func _registered_stt() -> PackedStringArray:
	var manifest := _manifest()
	return manifest.models_of_type("stt") if manifest != null else PackedStringArray()


func _refresh_stt_choices() -> void:
	if not _built:
		return
	var names := Voice.stt_dropdown_choices(_registered_stt(), _config.stt_model_name)
	_stt_option.clear()
	for model_name: String in names:
		_stt_option.add_item(model_name)
	_stt_option.select(maxi(0, names.find(_config.stt_model_name)))
	_refresh_stt_badge()


func _refresh_stt_badge() -> void:
	var manifest := _manifest()
	var registration := Voice.REGISTRATION_NONE
	if manifest != null and not _config.stt_model_name.is_empty():
		registration = manifest.get_registration(_config.stt_model_name)
	var fg := TryllTheme.color(StringName(Voice.tier_role(registration)))
	_stt_badge.text = Voice.tier_label(registration)
	TryllTheme.style_label(_stt_badge, fg, 10.0, true)
	_stt_badge.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(TryllTheme.wash(fg, 0.22), TryllTheme.RADIUS_CARD))


func _refresh_mic_choices() -> void:
	if not _built:
		return
	_mic_option.clear()
	_mic_option.add_item(Voice.DEFAULT_MIC_DEVICE_LABEL)
	var devices := TryllMicCapture.list_devices()
	for device: String in devices:
		_mic_option.add_item(device)
	var index := 0
	if not _config.mic_device_name.is_empty():
		index = maxi(0, devices.find(_config.mic_device_name) + 1)
	_mic_option.select(index)


func _refresh_mode_menu() -> void:
	var popup := _caret_button.get_popup()
	for i in popup.item_count:
		popup.set_item_checked(i, popup.get_item_id(i) == _config.voice_mode)


# ── UI construction ─────────────────────────────────────────────────────────

func _build_ui() -> void:
	_column = VBoxContainer.new()
	_column.name = "Column"
	add_child(_column)
	_column.add_child(_build_config())
	_column.add_child(_build_toolbar())
	_banner = Banner.new()
	_column.add_child(_banner)
	_column.add_child(_build_body())
	_restyle()


func _build_config() -> VBoxContainer:
	_config_box = VBoxContainer.new()
	_config_box.name = "Config"

	_agent_slot = NodeSlot.new()
	_agent_slot.name = "AgentSlot"
	_agent_slot.setup(AGENT_EMPTY_TEXT, [&"TryllAgent"], _is_agent_node)
	_agent_slot.tooltip_text = AGENT_TOOLTIP
	_agent_slot.node_picked.connect(bind_agent_node)
	_agent_clear = _clear_button("AgentClear")
	_agent_clear.pressed.connect(bind_agent_node.bind(null))
	var agent_row := _row(LABEL_AGENT, LABEL_WIDTH, _agent_slot)
	agent_row.add_child(_agent_clear)
	_config_box.add_child(agent_row)

	_voice_source_option = OptionButton.new()
	_voice_source_option.name = "VoiceSource"
	for i in Voice.SOURCE_LABELS.size():
		_voice_source_option.add_item(Voice.SOURCE_LABELS[i], i)
	_voice_source_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_voice_source_option.item_selected.connect(func(index: int) -> void: set_voice_source(_voice_source_option.get_item_id(index)))
	_config_box.add_child(_row(LABEL_VOICE_INPUT, LABEL_WIDTH, _voice_source_option))

	_voice_section = MarginContainer.new()
	_voice_section.name = "VoiceSection"
	var voice_column := VBoxContainer.new()
	_voice_section.add_child(voice_column)

	_voice_slot = NodeSlot.new()
	_voice_slot.name = "VoiceComponentSlot"
	_voice_slot.setup(VOICE_EMPTY_TEXT, [&"TryllVoiceInput"], _is_voice_input_node)
	_voice_slot.tooltip_text = Voice.VOICE_COMPONENT_TOOLTIP
	_voice_slot.node_picked.connect(bind_voice_node)
	_voice_clear = _clear_button("VoiceComponentClear")
	_voice_clear.pressed.connect(bind_voice_node.bind(null))
	_voice_component_row = _row(LABEL_VOICE_COMPONENT, VOICE_LABEL_WIDTH, _voice_slot)
	_voice_component_row.tooltip_text = Voice.VOICE_COMPONENT_TOOLTIP
	_voice_component_row.add_child(_voice_clear)
	voice_column.add_child(_voice_component_row)

	_stt_option = OptionButton.new()
	_stt_option.name = "SttModel"
	_stt_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stt_option.item_selected.connect(_on_stt_selected)
	_stt_row = _row(LABEL_STT_MODEL, VOICE_LABEL_WIDTH, _stt_option)
	_stt_badge = Label.new()
	_stt_badge.name = "SttTierBadge"
	_stt_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stt_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_stt_row.add_child(_stt_badge)
	voice_column.add_child(_stt_row)

	_mic_option = OptionButton.new()
	_mic_option.name = "MicDevice"
	_mic_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mic_option.item_selected.connect(_on_mic_selected)
	_mic_row = _row(LABEL_MIC_DEVICE, VOICE_LABEL_WIDTH, _mic_option)
	voice_column.add_child(_mic_row)

	_config_box.add_child(_voice_section)
	_config_controls = [_agent_slot, _agent_clear, _voice_source_option, _voice_slot, _voice_clear, _stt_option, _mic_option]
	return _config_box


func _build_toolbar() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Toolbar"
	_start_button = Button.new()
	_start_button.name = Contract.NAME_CHAT_START
	_start_button.text = START_TEXT
	_start_button.pressed.connect(start_or_stop)
	row.add_child(_start_button)

	_status_bar = StatusBar.new()
	_status_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_status_bar)

	_server_badge = ServerModeBadge.new()
	row.add_child(_server_badge)
	_server_badge.setup(_badge_client)

	_compare_button = Button.new()
	_compare_button.name = "CompareInLab"
	_compare_button.text = COMPARE_TEXT
	_compare_button.tooltip_text = Logic.COMPARE_TOOLTIP
	_compare_button.pressed.connect(compare_in_lab)
	row.add_child(_compare_button)

	_inspector_toggle = Button.new()
	_inspector_toggle.name = "InspectorToggle"
	_inspector_toggle.text = INSPECTOR_SHOWN_TEXT if _config.inspector_visible else INSPECTOR_HIDDEN_TEXT
	_inspector_toggle.pressed.connect(toggle_inspector)
	row.add_child(_inspector_toggle)
	return row


func _build_body() -> Control:
	var chat_column := VBoxContainer.new()
	chat_column.name = "ChatColumn"
	_bubbles = Bubbles.new()
	_bubbles.turn_selected.connect(_select_turn)
	chat_column.add_child(_bubbles)
	chat_column.add_child(_build_input_row())

	if _inspector_factory != null and _inspector_factory.has_method(&"new_view"):
		_inspector_view = _inspector_factory.call(&"new_view") as Control
	if _inspector_view == null:
		var empty := PanelContainer.new()
		empty.name = "TurnInspector"
		empty.add_child(TryllTheme.placeholder(Logic.INSPECTOR_EMPTY_TEXT))
		_inspector_view = empty

	_split = InspectorSplit.new()
	_split.name = "BodySplit"
	_split.setup(chat_column, _inspector_view, InspectorSplit.FixedSide.SECOND, Contract.CHAT_MIN_WIDTH,
		Contract.INSPECTOR_MIN_WIDTH, maxf(Contract.INSPECTOR_MIN_WIDTH, _config.inspector_width),
		_split_get_width, _split_set_width, _split_get_visible)
	return _split


func _build_input_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "InputRow"
	_mic_button = Button.new()
	_mic_button.name = "Mic"
	_mic_button.text = MIC_GLYPH
	_mic_button.button_down.connect(_on_mic_down)
	_mic_button.button_up.connect(_on_mic_up)
	row.add_child(_mic_button)

	_caret_button = MenuButton.new()
	_caret_button.name = "VoiceMode"
	_caret_button.text = CARET_GLYPH
	_caret_button.flat = false
	var popup := _caret_button.get_popup()
	for i in Voice.MODE_LABELS.size():
		popup.add_radio_check_item(Voice.MODE_LABELS[i], i)
	popup.id_pressed.connect(set_voice_mode)
	row.add_child(_caret_button)
	_refresh_mode_menu()

	_input_field = LineEdit.new()
	_input_field.name = Contract.NAME_CHAT_INPUT
	_input_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input_field.text_changed.connect(_on_input_changed)
	_input_field.text_submitted.connect(_on_input_submitted)
	row.add_child(_input_field)

	_send_button = Button.new()
	_send_button.name = Contract.NAME_CHAT_SEND
	_send_button.text = SEND_TEXT
	_send_button.pressed.connect(send)
	row.add_child(_send_button)

	_turn_stop_button = Button.new()
	_turn_stop_button.name = "TurnStop"
	_turn_stop_button.text = TURN_STOP_TEXT
	_turn_stop_button.visible = false
	_turn_stop_button.pressed.connect(cancel_turn)
	row.add_child(_turn_stop_button)
	return row


func _row(label_text: String, label_width: float, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = label_text.replace(" ", "") + "Row"
	var label := Label.new()
	label.name = "Label"
	label.text = label_text
	label.set_meta(&"label_width", label_width)
	row.add_child(label)
	_labels.append(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


func _clear_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
	button.text = "✕"
	button.tooltip_text = "Clear"
	return button


func _restyle() -> void:
	var pad := TryllTheme.pxi(8.0)
	for side: StringName in [&"margin_left", &"margin_top", &"margin_right", &"margin_bottom"]:
		add_theme_constant_override(side, pad)
	_column.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	_voice_section.add_theme_constant_override(&"margin_left", TryllTheme.pxi(VOICE_INDENT))
	for label: Label in _labels:
		label.custom_minimum_size = Vector2(TryllTheme.px(float(label.get_meta(&"label_width", LABEL_WIDTH))), 0.0)
		TryllTheme.style_label(label, TryllTheme.txt())
	_start_button.custom_minimum_size = Vector2(TryllTheme.px(80.0), TryllTheme.px(22.0))
	_stt_badge.custom_minimum_size = Vector2(TryllTheme.px(TIER_BADGE_WIDTH), 0.0)
	_mic_button.custom_minimum_size = Vector2(TryllTheme.px(28.0), TryllTheme.px(24.0))
	_mic_button.add_theme_font_size_override(&"font_size", TryllTheme.pxi(14.0))
	_caret_button.custom_minimum_size = Vector2(TryllTheme.px(16.0), TryllTheme.px(24.0))
	_input_field.custom_minimum_size = Vector2(0.0, TryllTheme.px(24.0))
	_input_field.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(TryllTheme.code_bg(), TryllTheme.RADIUS_CARD, TryllTheme.line(), 1, Vector4(6, 2, 6, 2)))
	_send_button.custom_minimum_size = Vector2(TryllTheme.px(64.0), TryllTheme.px(24.0))
	_turn_stop_button.custom_minimum_size = Vector2(TryllTheme.px(64.0), TryllTheme.px(24.0))
	_style_mic(_voice.is_mic_highlighted())


func _style_mic(highlighted: bool) -> void:
	var fill := TryllTheme.mic_active() if highlighted else TryllTheme.panel2()
	var fg := Color.WHITE if highlighted else TryllTheme.txt()
	TryllTheme.style_button(_mic_button, fill, fill, fg, TryllTheme.wash(Color.BLACK, 0.35), TryllTheme.RADIUS_CARD, Vector4.ZERO)
	_mic_button.add_theme_stylebox_override(&"disabled", TryllTheme.flat_box(TryllTheme.wash(fill, 0.5), TryllTheme.RADIUS_CARD,
		TryllTheme.wash(Color.BLACK, 0.35), 1))


# ── UI callbacks ────────────────────────────────────────────────────────────

func _on_input_changed(text: String) -> void:
	if not _voice.is_recording():
		_typed = text


func _on_input_submitted(_text: String) -> void:
	if Logic.can_submit_from_input(_state == State.READY, _voice.is_recording(), _turn_in_flight):
		send()


func _on_stt_selected(index: int) -> void:
	_config.stt_model_name = _stt_option.get_item_text(index)
	_refresh_stt_badge()
	_save_config()


func _on_mic_selected(index: int) -> void:
	_config.mic_device_name = "" if index <= 0 else _mic_option.get_item_text(index)
	_save_config()


func _split_get_width() -> float:
	return _config.inspector_width


func _split_set_width(width: float) -> void:
	_config.inspector_width = width


func _split_get_visible() -> bool:
	return _config.inspector_visible


func _badge_client() -> Object:
	var client := _session_client()
	if client != null:
		return client
	var host := _service(EDITOR_CLIENT_SERVICE)
	if host != null and host.has_method(&"get_client"):
		return host.call(&"get_client") as Object
	return null


func _service(service_name: String) -> Object:
	if _ctx == null:
		return null
	return _ctx.call(&"get_service", service_name) as Object


# ── Test seams ──────────────────────────────────────────────────────────────

## Binds [param agent_node] and the voice settings as the pickers would, without saving (Unity
## [code]DebugBindForTests[/code]): source [param voice_source], no STT model, [param voice_node] in the Voice
## Component slot (null = filled from the agent for the Actor component source).
func debug_bind_for_tests(agent_node: Node, voice_source: int = Voice.SOURCE_OFF, voice_node: Node = null) -> void:
	_agent_node = agent_node if agent_node != null and is_instance_valid(agent_node) else null
	_config.agent_scene = ""
	_config.agent_path = ""
	_config.voice_source = Voice.clamp_source(voice_source)
	_config.stt_model_name = ""
	_voice_node = voice_node
	_voice_auto_picked = false
	_config.voice_component_path = ""
	_config.voice_scene = ""
	if _config.voice_source == Voice.SOURCE_COMPONENT and _live_voice_node() == null:
		_assign_agent_voice(false)
	_refresh_stt_choices()
	_refresh_ui()


## Takes [param handle] as the agent Chat built from the bound agent node and [param graph], as a finished create
## does (no session), tool handlers included. [method stop] destroys it again.
func debug_adopt_agent_for_tests(handle: TryllAgentHandle, graph: TryllGraphDescription = null) -> void:
	var node := _live_agent_node()
	if handle == null or node == null:
		return
	_destroy_agent()
	_adopt_agent(handle, node, graph)


## Presses Start/Stop as a click would.
func debug_start_stop_for_tests() -> void:
	start_or_stop()


## Runs the editor plugin's [signal EditorPlugin.scene_changed] handling (a scene tab opened, closed or switched).
func debug_scene_changed_for_tests() -> void:
	_on_scene_changed(_edited_root())


## Runs the session-ready handling as a session that came back after a server restart does. The current agent handle
## must already be invalid (otherwise nothing happens).
func debug_session_ready_for_tests() -> void:
	_on_session_ready()


## Types [param text] and presses Send.
func debug_send_for_tests(text: String) -> void:
	_typed = text
	_input_field.text = text
	send()


## Clicks the assistant bubble of [param turn_key]. Returns false when there is none or it is not complete.
func debug_click_turn(turn_key: String) -> bool:
	return _bubbles.debug_click_turn(turn_key)


## Drops Scene-dock drag [param data] on the agent picker. Returns true when it was taken.
func debug_drop_agent_for_tests(data: Variant) -> bool:
	return _agent_slot.debug_drop_for_tests(data)


## Drops Scene-dock drag [param data] on the Voice Component slot. Returns true when it was taken.
func debug_drop_voice_for_tests(data: Variant) -> bool:
	return _voice_slot.debug_drop_for_tests(data)


## The dock's session, or null.
func debug_session() -> RefCounted:
	return _session


## The current [enum State].
func debug_state() -> int:
	return _state


## The agent handle Chat owns, or null.
func debug_agent() -> TryllAgentHandle:
	return _agent


## The voice controller.
func debug_voice() -> ChatVoice:
	return _voice


## The chat list.
func debug_bubbles() -> Bubbles:
	return _bubbles


## The Turn Inspector view (or the placeholder panel when the service is missing).
func debug_inspector_view() -> Control:
	return _inspector_view


## The turn records, oldest first.
func debug_turns() -> Array[Logic.TurnRecord]:
	return _turns


## The loaded config object.
func debug_config() -> Config:
	return _config


## The node in the Voice Component slot, or null.
func debug_voice_node() -> Node:
	return _live_voice_node()


## The voice node Start would use (the slot, else the agent's own), or null.
func debug_resolved_voice_node() -> Node:
	return _resolved_voice_node()


## The create config Start would send for the current voice source (empty for Off).
func debug_voice_config() -> Dictionary:
	return ChatVoice.build_config(_config.voice_source, _config.stt_model_name, _resolved_voice_node(), ChatVoice.native_rate())


## The options of the last agent creation request (empty before one).
func debug_last_agent_options() -> Dictionary:
	return _last_agent_options


## The last Compare in Lab request: [code]{agent, history}[/code] (empty before one).
func debug_last_lab_request() -> Dictionary:
	return _last_lab_request


## Delivers a final voice transcript as the voice input would.
func debug_final_transcript_for_tests(text: String) -> void:
	_voice.debug_transcript_for_tests(text, TryllEnums.TRANSCRIPT_UPDATE_KIND_UTTERANCE_FINAL)


## Test snapshot (spec 05 0.6): [code]owner_phase, local_state, status_caption, status_action, banner_text, rows
## (assistant texts), lease_held, list_generation (turn count)[/code], plus [code]status_text, start_text,
## start_enabled, config_enabled, turn_in_flight, selected_key, user_texts, bubble_texts, input_enabled,
## send_visible, send_enabled, stop_visible, mic_visible, mic_enabled, mic_tooltip, voice_source, agent_name,
## voice_node_name, has_agent, has_voice, inspector_visible[/code].
func debug_snapshot() -> Dictionary:
	var rows := PackedStringArray()
	for turn: Logic.TurnRecord in _turns:
		rows.append(turn.assistant_text)
	var agent := _live_agent_node()
	var voice_node := _live_voice_node()
	return {
		"owner_phase": int(_session.get(&"owner_phase")) if _session != null else Status.OwnerPhase.IDLE,
		"local_state": STATE_NAMES[_state],
		"status_caption": _status_bar.debug_caption(),
		"status_action": _status_bar.debug_action_text(),
		"banner_text": _banner.debug_text(),
		"rows": rows,
		"lease_held": bool(_session.get(&"holds_lease")) if _session != null else false,
		"list_generation": _turns.size(),
		"status_text": _status,
		"start_text": _start_button.text,
		"start_enabled": not _start_button.disabled,
		"config_enabled": not _agent_slot.disabled,
		"turn_in_flight": _turn_busy(),
		"selected_key": _selected_key,
		"user_texts": _bubbles.debug_user_texts(),
		"bubble_texts": _bubbles.debug_assistant_texts(),
		"input_enabled": _input_field.editable,
		"send_visible": _send_button.visible,
		"send_enabled": not _send_button.disabled,
		"stop_visible": _turn_stop_button.visible,
		"mic_visible": _mic_button.visible,
		"mic_enabled": not _mic_button.disabled,
		"mic_tooltip": _mic_button.tooltip_text,
		"voice_source": _config.voice_source,
		"agent_name": str(agent.name) if agent != null else "",
		"voice_node_name": str(voice_node.name) if voice_node != null else "",
		"has_agent": _agent != null and _agent.is_valid(),
		"has_voice": _voice.has_voice(),
		"inspector_visible": _config.inspector_visible,
	}
