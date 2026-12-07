# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorDebuggerPlugin
## Editor end of the Agent Log's debugger channel: routes [code]tryll:*[/code] messages of running games into the
## Agent Log store (master design 7.9, spec 06 1.10).
##
## The game side is [code]runtime/debug/tryll_debug_bridge.gd[/code]. Each run of a debugger session is a source
## [code]game:<session_id>:<run>[/code] ([code]observation_util.gd[/code] [code]game_source_id[/code]); the run number
## goes up on every [signal EditorDebuggerSession.started]. Messages:
## [br]- [code]tryll:hello[/code] [code][{project, pid, protocol, fingerprint, server_version, server_run_id,
## server_build_config, server_mode, epoch}][/code]: the game's bridge is ready. While the Agent Log captures
## ([method set_capture_wanted]) the bridge answers [code]tryll:capture [true][/code].
## [br]- [code]tryll:agents [snapshots, epoch][/code]: the first one after a capture start begins the source in the
## store (an attach snapshot); later ones apply label hints.
## [br]- [code]tryll:obs_batch [envelopes][/code]: journaled with [code]store.observe(env, source)[/code]; the store
## remaps the game's epochs, so they never collide with the editor client's.
## [br]On [signal EditorDebuggerSession.stopped] the source ends ([code]store.end_source[/code]: a gap marker, and its
## agents are marked destroyed), also when the log was paused meanwhile. Pausing the log sends
## [code]tryll:capture [false][/code] and drops late batches. A session that is already running when the bridge is
## set up starts its run at once with a placeholder hello, so capture reaches it without waiting for a hello.
## [br][br]
## Test seam: [member debug_sender] receives [code](session_id, message, data)[/code] instead of
## [method EditorDebuggerSession.send_message]; sessions that never went through [method _setup_session] (a fake
## session id fed to [method _capture]) are only ever sent to through it. [method debug_adopt_running_session] runs
## the running-session path of [method _setup_session] for such a fake session.

const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")

## Capture name of the channel (messages are [code]tryll:<what>[/code]).
const CAPTURE := "tryll"
## Game to editor: the game bridge is ready (and after every game connect).
const MSG_HELLO := "tryll:hello"
## Game to editor: a batch of observation envelopes.
const MSG_OBS_BATCH := "tryll:obs_batch"
## Game to editor: the game's agent snapshots.
const MSG_AGENTS := "tryll:agents"
## Editor to game: start or stop capture ([code][enabled][/code]).
const MSG_CAPTURE := "tryll:capture"
## Editor to game: send the agent snapshots now.
const MSG_REQUEST_AGENTS := "tryll:request_agents"

## Test seam: when valid, called with [code](session_id: int, message: String, data: Array)[/code] instead of sending.
var debug_sender: Callable = Callable()

var _store: Object = null
var _capture_wanted: bool = false
var _sessions: Dictionary = {}  # session id -> GameSession
var _real_sessions: Dictionary = {}  # session id -> [started handler, stopped handler] for sessions set up by the editor
var _last_hello: Dictionary = {}


## State of one debugger session.
class GameSession:
	extends RefCounted
	## Debugger session id.
	var session_id: int = 0
	## Run number (1 for the first start).
	var run: int = 0
	## Store source id of the current run.
	var source_id: String = ""
	## The game's last hello ([code]{}[/code] until it arrives).
	var hello: Dictionary = {}
	## True after [code]tryll:capture [true][/code] was sent for this run.
	var active: bool = false
	## True once the store began this source (first agents or batch after the capture start).
	var begun: bool = false


## Routes into [param store] (an Agent Log store; null detaches the bridge from any store).
func setup(store: Object) -> void:
	_store = store


## True while the Agent Log wants game observations (the dock is open and not paused). Starting sends
## [code]tryll:capture [true][/code] to every game that said hello; stopping sends [code][false][/code].
func set_capture_wanted(wanted: bool) -> void:
	_capture_wanted = wanted
	for state: GameSession in _sessions.values():
		if state.hello.is_empty():
			continue
		if wanted and not state.active:
			_start_capture(state)
		elif not wanted and state.active:
			state.active = false
			state.begun = false
			_send(state.session_id, MSG_CAPTURE, [false])


## True while game capture is wanted.
func is_capture_wanted() -> bool:
	return _capture_wanted


## Call after the store was cleared: every capturing game source begins again with its next agent snapshot.
func on_store_cleared() -> void:
	for state: GameSession in _sessions.values():
		if state.active:
			state.begun = false
			_send(state.session_id, MSG_REQUEST_AGENTS, [])


## The store source id of [param session_id]'s current run, or [code]""[/code].
func source_of(session_id: int) -> String:
	var state: GameSession = _sessions.get(session_id)
	return state.source_id if state != null else ""


## The session state of [param session_id] (tests and diagnostics), or null.
func get_session_state(session_id: int) -> GameSession:
	return _sessions.get(session_id)


## The last [code]tryll:hello[/code] of any game ([code]{}[/code] when none), for the export's server keys.
func last_hello() -> Dictionary:
	return _last_hello.duplicate()


## Test seam: treats the fake [param session_id] as a debugger session that was already running when the bridge
## was set up (the path [method _setup_session] takes for an active session).
func debug_adopt_running_session(session_id: int) -> void:
	var state := _state(session_id)
	state.run = 0
	state.source_id = ""
	_adopt_running_session(state)


## Forgets every session (plugin teardown).
func dispose() -> void:
	for session_id: int in _real_sessions.keys():
		var session := get_session(session_id)
		var handlers: Array = _real_sessions[session_id]
		if session == null or handlers.size() != 2:
			continue
		if session.started.is_connected(handlers[0]):
			session.started.disconnect(handlers[0])
		if session.stopped.is_connected(handlers[1]):
			session.stopped.disconnect(handlers[1])
	_sessions.clear()
	_real_sessions.clear()
	_store = null


## A debugger session (game run) started: the next source run of [param session_id].
func on_session_started(session_id: int) -> void:
	var state := _state(session_id)
	_end_source(state)
	state.run += 1
	state.source_id = Util.game_source_id(session_id, state.run)
	state.hello = {}
	state.active = false
	state.begun = false


## A debugger session stopped: its source ends in the store.
func on_session_stopped(session_id: int) -> void:
	var state: GameSession = _sessions.get(session_id)
	if state == null:
		return
	_end_source(state)
	state.hello = {}
	state.active = false
	state.begun = false


# Ends the store source of [param state]'s run. It runs even when the log was paused in between (the pause keeps
# the source and its agents in the store); end_source ignores a source the store does not know.
func _end_source(state: GameSession) -> void:
	if _store != null and not state.source_id.is_empty():
		_store.call(&"end_source", state.source_id)


func _setup_session(session_id: int) -> void:
	if _real_sessions.has(session_id):
		return
	var handlers := [on_session_started.bind(session_id), on_session_stopped.bind(session_id)]
	_real_sessions[session_id] = handlers
	# The first started signal makes run 1.
	var state := _state(session_id)
	state.run = 0
	state.source_id = ""
	var session := get_session(session_id)
	if session == null:
		return
	session.started.connect(handlers[0])
	session.stopped.connect(handlers[1])
	if session.is_active():
		_adopt_running_session(state)


# A game that already runs when the bridge is set up (plugin enabled or reloaded mid-run) emits no further
# started signal and sends its hello only from _ready or on a reconnect. It gets its run now and a placeholder
# hello, so capture can start for it; the game's real hello replaces the placeholder later without starting a second
# capture, and the forced tryll:agents of the capture start carries the epoch.
func _adopt_running_session(state: GameSession) -> void:
	on_session_started(state.session_id)
	state.hello = {"project": ""}
	if _capture_wanted:
		_start_capture(state)


func _has_capture(capture: String) -> bool:
	return capture == CAPTURE


func _capture(message: String, data: Array, session_id: int) -> bool:
	match message:
		MSG_HELLO:
			_on_hello(session_id, data)
		MSG_OBS_BATCH:
			_on_obs_batch(session_id, data)
		MSG_AGENTS:
			_on_agents(session_id, data)
		_:
			return false
	return true


func _on_hello(session_id: int, data: Array) -> void:
	var state := _state(session_id)
	if state.run == 0:
		on_session_started(session_id)
	var hello: Dictionary = data[0] if not data.is_empty() and data[0] is Dictionary else {}
	state.hello = hello.duplicate()
	if state.hello.is_empty():
		state.hello = {"project": ""}
	_last_hello = state.hello.duplicate()
	if _capture_wanted and not state.active:
		_start_capture(state)


func _on_agents(session_id: int, data: Array) -> void:
	var state: GameSession = _sessions.get(session_id)
	if state == null or not state.active or _store == null:
		return
	var snapshots: Array = data[0] if not data.is_empty() and data[0] is Array else []
	if not state.begun:
		var epoch := int(data[1]) if data.size() > 1 and (data[1] is int or data[1] is float) else int(state.hello.get("epoch", 0))
		_store.call(&"begin_source", state.source_id, epoch, snapshots)
		state.begun = true
	else:
		_store.call(&"apply_agent_snapshots", snapshots, state.source_id)


func _on_obs_batch(session_id: int, data: Array) -> void:
	var state: GameSession = _sessions.get(session_id)
	if state == null or not state.active or _store == null:
		return
	if not state.begun:
		_store.call(&"begin_source", state.source_id, int(state.hello.get("epoch", 0)), [])
		state.begun = true
	var batch: Array = data[0] if not data.is_empty() and data[0] is Array else []
	for item: Variant in batch:
		if item is Dictionary:
			_store.call(&"observe", item, state.source_id)


func _start_capture(state: GameSession) -> void:
	state.active = true
	state.begun = false
	_send(state.session_id, MSG_CAPTURE, [true])


func _state(session_id: int) -> GameSession:
	var state: GameSession = _sessions.get(session_id)
	if state == null:
		state = GameSession.new()
		state.session_id = session_id
		state.run = 1
		state.source_id = Util.game_source_id(session_id, 1)
		_sessions[session_id] = state
	return state


func _send(session_id: int, message: String, data: Array) -> void:
	if debug_sender.is_valid():
		debug_sender.call(session_id, message, data)
		return
	# get_session() logs an error for an id the editor never set up, so only real sessions are sent to.
	if not _real_sessions.has(session_id):
		return
	var session := get_session(session_id)
	if session != null and session.is_active():
		session.send_message(message, data)
