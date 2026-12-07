# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Node
## Game end of the Agent Log's debugger channel: forwards the game client's observations to the editor
## (master design 7.9, spec 06 1.10).
##
## [code]TryllClientNode[/code] creates this node (as its child) only when the game runs under the Godot debugger
## ([method EngineDebugger.is_active]), with [code]script.new(client)[/code]. It registers the message capture
## [code]tryll[/code] and talks to the editor's [code]editor/agent_log/view/tryll_debugger_bridge.gd[/code]:
## [br]- sends [code]tryll:hello [{project, pid, protocol, fingerprint, server_version, server_run_id,
## server_build_config, server_mode, epoch}][/code] when it is ready and after every connect;
## [br]- on [code]tryll:capture [true][/code] takes a lease on the client's observation hub and on its diagnostics
## demand (agents created while it is held report diagnostics), sends the agent snapshots at once, then forwards
## every envelope in [code]tryll:obs_batch [envelopes][/code] messages: one message per frame with at most
## [constant MAX_BATCH_ENVELOPES] envelopes or about [constant MAX_BATCH_BYTES] bytes; the rest stays queued for
## the next frames. [code]tryll:capture [false][/code] releases both leases and drops the queue;
## [br]- sends [code]tryll:agents [snapshots, epoch][/code] when an agent is created, destroyed or renamed (the
## snapshots are compared every frame while capturing) and on [code]tryll:request_agents[/code].
## [br][br]
## It references no editor class and does nothing when no debugger is attached. Test seam: [member sender]
## replaces [method EngineDebugger.send_message].

## Capture name of the channel.
const CAPTURE := "tryll"
## Most envelopes in one [code]tryll:obs_batch[/code] message.
const MAX_BATCH_ENVELOPES := 256
## Byte budget of one [code]tryll:obs_batch[/code] message (encoded Variant size); a single larger envelope is
## still sent alone.
const MAX_BATCH_BYTES := 512 * 1024
## Message sent when the bridge is ready and after every connect.
const MSG_HELLO := "tryll:hello"
## Message carrying a batch of envelopes.
const MSG_OBS_BATCH := "tryll:obs_batch"
## Message carrying the agent snapshots.
const MSG_AGENTS := "tryll:agents"

## Test seam: when valid, called with [code](message: String, data: Array)[/code] instead of
## [method EngineDebugger.send_message].
var sender: Callable = Callable()

var _client: Object = null
var _hub: Object = null
var _hub_lease: Variant = null
var _demand: Object = null
var _diagnostics_lease: Variant = null
var _capturing: bool = false
var _queue: Array[Dictionary] = []
var _queue_head: int = 0
var _last_agents: String = ""
var _registered: bool = false
var _sent_batches: int = 0


## A bridge for [param client] (a [code]TryllClientNode[/code]: [code]observation_hub[/code],
## [code]diagnostics_demand[/code], [code]snapshot_registered_agents()[/code] and the server facts are read from it).
func _init(client: Object = null) -> void:
	name = "TryllDebugBridge"
	_client = client


func _ready() -> void:
	if Engine.is_editor_hint() and not sender.is_valid():
		set_process(false)
		return
	if EngineDebugger.is_active() and not EngineDebugger.has_capture(CAPTURE):
		EngineDebugger.register_message_capture(CAPTURE, handle_message)
		_registered = true
	if _client != null and _client.has_signal(&"connection_changed"):
		_client.connect(&"connection_changed", _on_connection_changed)
	send_hello()


func _exit_tree() -> void:
	set_capture(false)
	if _registered and EngineDebugger.has_capture(CAPTURE):
		EngineDebugger.unregister_message_capture(CAPTURE)
	_registered = false
	if _client != null and is_instance_valid(_client) and _client.has_signal(&"connection_changed") \
			and _client.is_connected(&"connection_changed", _on_connection_changed):
		_client.disconnect(&"connection_changed", _on_connection_changed)


func _process(_delta: float) -> void:
	if not _capturing:
		return
	send_agents(false)
	flush_batch()


## Handles an editor command (the capture callback). [param message] may carry the [code]tryll:[/code] prefix or
## not. Returns true for [code]capture[/code] and [code]request_agents[/code].
func handle_message(message: String, data: Array) -> bool:
	match message.trim_prefix(CAPTURE + ":"):
		"capture":
			set_capture(not data.is_empty() and bool(data[0]))
			return true
		"request_agents":
			send_agents(true)
			return true
	return false


## Starts or stops capture (see the class description). Starting twice does nothing.
func set_capture(enabled: bool) -> void:
	if enabled == _capturing:
		return
	if enabled:
		if _client == null or not is_instance_valid(_client):
			return
		var hub: Object = _client.get(&"observation_hub")
		if hub == null or not hub.has_signal(&"observation"):
			return
		_hub = hub
		_hub.connect(&"observation", _on_observation)
		if _hub.has_method(&"acquire"):
			_hub_lease = _hub.call(&"acquire")
		var demand: Object = _client.get(&"diagnostics_demand")
		if demand != null and demand.has_method(&"acquire"):
			_demand = demand
			_diagnostics_lease = demand.call(&"acquire")
		_capturing = true
		send_agents(true)
		return
	_capturing = false
	if _hub != null and is_instance_valid(_hub):
		if _hub.is_connected(&"observation", _on_observation):
			_hub.disconnect(&"observation", _on_observation)
		if _hub_lease != null and _hub.has_method(&"release"):
			_hub.call(&"release", _hub_lease)
	_hub = null
	_hub_lease = null
	if _demand != null and is_instance_valid(_demand) and _diagnostics_lease != null and _demand.has_method(&"release"):
		_demand.call(&"release", _diagnostics_lease)
	_demand = null
	_diagnostics_lease = null
	_queue.clear()
	_queue_head = 0
	_last_agents = ""


## True while capturing.
func is_capturing() -> bool:
	return _capturing


## Envelopes waiting to be sent.
func queued_count() -> int:
	return _queue.size() - _queue_head


## Number of [code]tryll:obs_batch[/code] messages sent so far.
func sent_batch_count() -> int:
	return _sent_batches


## The hello dictionary of this game now.
func hello_data() -> Dictionary:
	return {
		"project": str(ProjectSettings.get_setting("application/config/name", "")),
		"pid": OS.get_process_id(),
		"protocol": TryllNative.get_protocol_version(),
		"fingerprint": TryllNative.get_codegen_fingerprint(),
		"server_version": _client_text(&"server_version"),
		"server_run_id": _client_text(&"server_run_id"),
		"server_build_config": _client_text(&"server_build_config"),
		"server_mode": _client_text(&"server_mode"),
		"epoch": _hub_epoch(),
	}


## Sends [code]tryll:hello[/code].
func send_hello() -> void:
	_send(MSG_HELLO, [hello_data()])


## Sends [code]tryll:agents[/code] when the snapshots changed since the last send, or always with [param force].
func send_agents(force: bool) -> void:
	var snapshots := _snapshots()
	var key := var_to_str(snapshots)
	if not force and key == _last_agents:
		return
	_last_agents = key
	_send(MSG_AGENTS, [snapshots, _hub_epoch()])


## Sends the next batch of queued envelopes (one message). Returns the number of envelopes sent.
func flush_batch() -> int:
	if queued_count() <= 0:
		return 0
	var batch: Array = []
	var bytes := 0
	while _queue_head < _queue.size() and batch.size() < MAX_BATCH_ENVELOPES:
		var env: Dictionary = _queue[_queue_head]
		var size := estimate_bytes(env)
		if not batch.is_empty() and bytes + size > MAX_BATCH_BYTES:
			break
		batch.append(env)
		bytes += size
		_queue_head += 1
	if _queue_head >= _queue.size():
		_queue.clear()
		_queue_head = 0
	elif _queue_head > 1024:
		_queue = _queue.slice(_queue_head)
		_queue_head = 0
	_send(MSG_OBS_BATCH, [batch])
	_sent_batches += 1
	return batch.size()


## The encoded size of [param env] in a debugger message, in bytes.
static func estimate_bytes(env: Dictionary) -> int:
	return var_to_bytes(env).size()


func _on_observation(env: Dictionary) -> void:
	if _capturing:
		_queue.append(env)


func _on_connection_changed(connected: bool) -> void:
	if connected:
		send_hello()


func _snapshots() -> Array:
	var result: Array = []
	if _client == null or not is_instance_valid(_client) or not _client.has_method(&"snapshot_registered_agents"):
		return result
	var snapshots: Variant = _client.call(&"snapshot_registered_agents")
	if snapshots is Array:
		for item: Variant in snapshots:
			if item is Dictionary:
				result.append((item as Dictionary).duplicate())
	return result


func _hub_epoch() -> int:
	if _client == null or not is_instance_valid(_client):
		return 0
	var hub: Object = _client.get(&"observation_hub")
	if hub == null or not hub.has_method(&"get_connection_epoch"):
		return 0
	return int(hub.call(&"get_connection_epoch"))


func _client_text(property: StringName) -> String:
	if _client == null or not is_instance_valid(_client):
		return ""
	var value: Variant = _client.get(property)
	return "" if value == null else str(value)


func _send(message: String, data: Array) -> void:
	if sender.is_valid():
		sender.call(message, data)
	elif EngineDebugger.is_active():
		EngineDebugger.send_message(message, data)
