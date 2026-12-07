# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The client's [code]voice[/code] service: creates [TryllVoiceInputHandle]s and drops them when the session ends.
##
## [TryllClientNode] loads this script by path when it exists ([constant TryllClientNode.SERVICE_SCRIPTS]) and keeps
## one instance per client. Service contract (master design 6.5): [code]_init(client)[/code],
## [method on_connected], [method on_teardown], [method has_live_handles], plus [method create], which
## [method TryllClientNode.create_voice_input] forwards to.
## [br][br]
## On every connection it binds a fresh [TryllNativeVoice]. Handles are tracked weakly, so a handle the game drops
## is freed (and its server handle released). A teardown (close, drop, replaced attempt) invalidates every live
## handle without sending destroy requests. A destroy that the server refuses is raised on the client's
## [signal TryllClientNode.error], except when it only says the connection has gone.

var _client: TryllClientNode = null
var _voice: TryllNativeVoice = null
var _had_connection: bool = false
var _epoch: int = 0
var _handles: Array[WeakRef] = []


func _init(client: TryllClientNode) -> void:
	_client = client


## Service contract: [param conn] is connected and its session request was sent.
func on_connected(conn: TryllNativeConnection) -> void:
	_epoch += 1
	_had_connection = true
	_voice = TryllNativeVoice.new()
	_voice.bind(conn)


## Service contract: the connection closed, dropped or was replaced. Every handle is invalidated without a destroy
## request; pending requests fail through the connection.
func on_teardown(_reason: TryllError) -> void:
	_epoch += 1
	if _voice != null:
		_voice.bind(null)
	_voice = null
	var handles := _handles
	_handles = []
	for ref: WeakRef in handles:
		var handle := ref.get_ref() as TryllVoiceInputHandle
		if handle != null:
			handle.drain_after_teardown()


## Service contract (optional): true while a handle created on the current connection is still valid.
func has_live_handles() -> bool:
	for ref: WeakRef in _handles:
		var handle := ref.get_ref() as TryllVoiceInputHandle
		if handle != null and handle.is_valid():
			return true
	return false


## Number of handles of the current connection that are still referenced (diagnostics and tests).
func live_handle_count() -> int:
	_prune()
	return _handles.size()


## Creates a voice input from [param config] (the [TryllNativeVoice] create keys; the runtime keys of
## [method TryllVoiceInputConfig.from_node] are dropped). Awaitable; the reply value is a [TryllVoiceInputHandle].
## A call made while the client's connection is being opened waits for it
## ([method TryllClientNode.await_connection_open]) and fails with the client's reason when the opening ends without a
## connection. Without a connection the reply is posted: [code]TryllErrorCode.CONNECTION_FAILED[/code]
## [code]"Not connected"[/code] before the first connection, [code]TryllErrorCode.CONNECTION_DROPPED[/code]
## [code]"Connection dropped"[/code] afterwards. A connection that ends while the server loads the model also gives
## [code]TryllErrorCode.CONNECTION_DROPPED[/code].
func create(config: Dictionary) -> TryllReply:
	if is_instance_valid(_client) and _client.is_connection_opening():
		var opened: TryllReply = await _client.await_connection_open()
		if opened != null and not opened.is_ok():
			return opened
	if _voice == null:
		var missing: TryllReply = await _posted_no_connection()
		return missing
	var epoch := _epoch
	var reply: TryllReply = await TryllAsync.wait(_voice.create_voice_input(TryllVoiceInputConfig.to_native(config)))
	if reply == null:
		return TryllReply.fail(-1, "create_voice_input returned no reply")
	if not reply.is_ok():
		return reply
	var native := reply.value as TryllNativeVoiceInput
	if native == null:
		return TryllReply.fail(-1, "create_voice_input returned no voice input")
	if epoch != _epoch or not is_instance_valid(_client):
		# The session ended while the model loaded: the voice input belongs to a connection that is gone.
		native.destroy()
		return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, TryllClientNode.DROPPED_MESSAGE)
	native.destroyed.connect(_on_native_destroyed)
	var handle := TryllVoiceInputHandle.new(native, _forget)
	_prune()
	_handles.append(weakref(handle))
	return TryllReply.ok(handle)


func _forget(handle: TryllVoiceInputHandle) -> void:
	for i in range(_handles.size() - 1, -1, -1):
		var held := _handles[i].get_ref()
		if held == null or held == handle:
			_handles.remove_at(i)


func _prune() -> void:
	for i in range(_handles.size() - 1, -1, -1):
		if _handles[i].get_ref() == null:
			_handles.remove_at(i)


func _on_native_destroyed(err: TryllError) -> void:
	if err == null or err.is_ok() or TryllClientNode.is_drain_error(err):
		return
	if is_instance_valid(_client):
		_client.raise_error(err)


func _posted_no_connection() -> TryllReply:
	var tree := Engine.get_main_loop() as SceneTree
	if is_instance_valid(_client) and _client.is_inside_tree():
		tree = _client.get_tree()
	if tree != null:
		await tree.process_frame
	if _had_connection:
		return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, TryllClientNode.DROPPED_MESSAGE)
	return TryllReply.fail(TryllErrorCode.CONNECTION_FAILED, TryllClientNode.NOT_CONNECTED_MESSAGE)
