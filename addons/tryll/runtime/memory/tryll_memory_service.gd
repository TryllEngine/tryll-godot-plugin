# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The "memory" service of [TryllClientNode]: mutable knowledge bases and game-memory save files.
##
## The client loads this script when it exists and forwards [method TryllClientNode.ensure_mutable_kb],
## [method TryllClientNode.enumerate_mutable_kbs], [method TryllClientNode.save_game_memory] and
## [method TryllClientNode.load_game_memory] to it (master design 6.5). Games call those client methods; they reach
## this object only through [code]TryllClientNode.get_instance().get_service("memory")[/code].
## [br][br]
## Service contract: [code]_init(client)[/code], [method on_connected] when a connection is ready and
## [method on_teardown] when it ends. Each connection gets its own [TryllNativeMemory]. At teardown every
## [TryllMutableKb] handed out loses its native store without sending anything (the server drops the session's stores
## with the session); the handle is bound by name and binds again through [method rebind] on its first operation once
## a new session is ready. Requests in flight fail with [code]TryllErrorCode.CONNECTION_DROPPED[/code] when the
## connection closes.
## [br][br]
## A request made while the client's connection is being opened waits for it
## ([method TryllClientNode.await_connection_open]) and fails with the client's reason when the opening ends without a
## connection. Every method is awaitable, returns a [TryllReply] and never raises [signal TryllClientNode.error].
## Local rejections arrive on a later frame, never inside the call. Main thread only.

## Message of [method load_game_memory] when the embed timing is neither Now nor Lazy. Code
## [code]TryllErrorCode.INVALID_EMBED_TIMING[/code].
const INVALID_EMBED_TIMING_MESSAGE := "LoadGameMemory requires embed_timing Now or Lazy"
## Message of a request made before any connection was attempted. Code [code]TryllErrorCode.CONNECTION_FAILED[/code].
const NOT_CONNECTED_MESSAGE := "Not connected"
## Message of a request made after the connection closed or dropped, while no new one exists. Code
## [code]TryllErrorCode.CONNECTION_DROPPED[/code].
const DROPPED_MESSAGE := "Connection dropped"
## Message of [method rebind] without a handle. Code [code]-1[/code].
const NO_STORE_MESSAGE := "rebind needs a TryllMutableKb"

var _client: TryllClientNode = null
var _memory: TryllNativeMemory = null
var _bound_connection: TryllNativeConnection = null
var _had_connection: bool = false
var _generation: int = 0
var _handles: Array[WeakRef] = []


## Creates the service for [param client] (called by the client when it loads its services).
func _init(client: TryllClientNode) -> void:
	_client = client
	if client != null:
		# A failed or dropped attempt reports connection_changed(false); from then on a missing connection is a drop.
		client.connection_changed.connect(_on_connection_changed)


## Service contract: [param conn] is connected and its session request was sent. Binds a new [TryllNativeMemory].
func on_connected(conn: TryllNativeConnection) -> void:
	_had_connection = true
	_memory_for(conn)


## Service contract: the session ended ([param reason] says why). Every [TryllMutableKb] handed out drops its native
## store ([method TryllMutableKb.unbind]) and stays tracked, so it can bind again in the next session; no destroy
## request is sent.
func on_teardown(_reason: TryllError) -> void:
	_generation += 1
	if _client != null and is_instance_valid(_client) and _client.get_connection() != null:
		_had_connection = true
	var kept: Array[WeakRef] = []
	for ref: WeakRef in _handles:
		var store := ref.get_ref() as TryllMutableKb
		if store != null:
			store.unbind()
			kept.append(ref)
	_handles = kept
	# Dropped, not unbound: requests still in flight end with the connection (CONNECTION_DROPPED).
	_memory = null
	_bound_connection = null


## Opens the mutable knowledge base [param kb_name], creating it with the server schema [param schema] (an entry of
## the server's schemas catalog, which fixes the embedding model) when it does not exist yet. Awaitable; the reply
## value is a [TryllMutableKb] bound to the name and schema the server reports. Errors include
## [code]TryllErrorCode.SCHEMA_MISMATCH[/code] (the store exists with another schema) and
## [code]TryllErrorCode.UNKNOWN_SCHEMA[/code]. A reply that arrives after the session ended still gives the handle,
## unbound; it binds again on its first operation once a new session is ready.
func ensure_mutable_kb(kb_name: String, schema: String) -> TryllReply:
	var waited: TryllReply = await _wait_for_connection()
	if waited != null:
		return waited
	var memory := _current_memory()
	if memory == null:
		return await _posted(_no_connection_reply())
	var generation := _generation
	var reply: TryllReply = await TryllAsync.wait(memory.ensure_mutable_kb(kb_name, schema))
	if not reply.is_ok():
		return reply
	var native := reply.value as TryllNativeMutableKb
	if native == null:
		return TryllReply.fail(-1, "ensure_mutable_kb returned no store")
	var store := TryllMutableKb.new(native, _client)
	if generation != _generation:
		# The connection ended while the answer was on its way: the native store belongs to a session that is gone.
		store.unbind()
	_track(store)
	return TryllReply.ok(store)


## Binds [param store] to the current session again: ensures the store by its name and schema (the server creates it
## empty when the new session does not have it) and gives the handle the new native store. [TryllMutableKb] calls it
## on its first operation after a reconnect; a game never needs to. Awaitable; the reply is ok with no value, or the
## failure (for example [code]TryllErrorCode.SCHEMA_MISMATCH[/code], or [code]TryllErrorCode.CONNECTION_DROPPED[/code]
## when the session ends meanwhile).
func rebind(store: TryllMutableKb) -> TryllReply:
	if store == null:
		return await _posted(TryllReply.fail(-1, NO_STORE_MESSAGE))
	var memory := _current_memory()
	if memory == null:
		return await _posted(_no_connection_reply())
	var generation := _generation
	var reply: TryllReply = await TryllAsync.wait(memory.ensure_mutable_kb(store.store_name, store.schema))
	if not reply.is_ok():
		return reply
	var native := reply.value as TryllNativeMutableKb
	if native == null:
		return TryllReply.fail(-1, "ensure_mutable_kb returned no store")
	if generation != _generation:
		return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE)
	store._attach(native)
	_track(store)
	return TryllReply.ok()


## Lists the mutable knowledge bases of the session. Awaitable; the reply value is an [Array] of [Dictionary] with
## [code]name[/code], [code]schema[/code], [code]live_count[/code], [code]write_generation[/code],
## [code]materialized[/code] and [code]bytes_estimate[/code].
func enumerate_mutable_kbs() -> TryllReply:
	var waited: TryllReply = await _wait_for_connection()
	if waited != null:
		return waited
	var memory := _current_memory()
	if memory == null:
		return await _posted(_no_connection_reply())
	var reply: TryllReply = await TryllAsync.wait(memory.enumerate_mutable_kbs())
	return reply


## Writes every mutable knowledge base of the session to [param path] (relative to the server's save folder) and
## tags the file with [param save_id]. Awaitable; the reply value is a [Dictionary] with [code]saved_at_ms[/code] and
## [code]store_count[/code]. [code]TryllErrorCode.SAVES_DISABLED[/code] when the server has no save folder.
func save_game_memory(path: String, save_id: String) -> TryllReply:
	var waited: TryllReply = await _wait_for_connection()
	if waited != null:
		return waited
	var memory := _current_memory()
	if memory == null:
		return await _posted(_no_connection_reply())
	var reply: TryllReply = await TryllAsync.wait(memory.save_game_memory(path, save_id))
	return reply


## Loads the game-memory file [param path] written by [method save_game_memory] and replaces the stores it holds.
## [param embed_timing] must be [code]TryllEnums.MUTABLE_KB_EMBED_TIMING_NOW[/code] or
## [code]TryllEnums.MUTABLE_KB_EMBED_TIMING_LAZY[/code]; any other value fails on a later frame, before anything else is
## checked, with [code]TryllErrorCode.INVALID_EMBED_TIMING[/code] and
## [code]"LoadGameMemory requires embed_timing Now or Lazy"[/code]. [param compatibility] is a
## [code]TryllEnums.MUTABLE_KB_COMPATIBILITY_*[/code] value. Awaitable; the reply value is a [Dictionary] with
## [code]store_count[/code] and [code]warnings[/code] ([PackedStringArray]).
func load_game_memory(path: String, embed_timing: int, compatibility: int = 0) -> TryllReply:
	if embed_timing != TryllEnums.MUTABLE_KB_EMBED_TIMING_NOW and embed_timing != TryllEnums.MUTABLE_KB_EMBED_TIMING_LAZY:
		return await _posted(TryllReply.fail(TryllErrorCode.INVALID_EMBED_TIMING, INVALID_EMBED_TIMING_MESSAGE))
	var waited: TryllReply = await _wait_for_connection()
	if waited != null:
		return waited
	var memory := _current_memory()
	if memory == null:
		return await _posted(_no_connection_reply())
	var reply: TryllReply = await TryllAsync.wait(memory.load_game_memory(path, embed_timing, compatibility))
	return reply


# Waits while the client's connection is being opened. Null when the call may go on (the connection is ready, or none
# is on its way and the service's own no-connection answer applies), else the reason the opening ended.
func _wait_for_connection() -> TryllReply:
	if _client == null or not is_instance_valid(_client) or not _client.is_connection_opening():
		return null
	var opened: TryllReply = await _client.await_connection_open()
	if opened == null or opened.is_ok():
		return null
	return opened


# The native memory of the client's current connection (bound on first use), or null while there is none.
func _current_memory() -> TryllNativeMemory:
	if _client == null or not is_instance_valid(_client):
		return null
	var conn := _client.get_connection()
	if conn == null:
		return null
	return _memory_for(conn)


func _memory_for(conn: TryllNativeConnection) -> TryllNativeMemory:
	if conn != _bound_connection or _memory == null:
		_memory = TryllNativeMemory.new()
		_memory.bind(conn)
		_bound_connection = conn
	return _memory


func _no_connection_reply() -> TryllReply:
	if _had_connection:
		return TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE)
	return TryllReply.fail(TryllErrorCode.CONNECTION_FAILED, NOT_CONNECTED_MESSAGE)


# Tracks [param store] weakly (once), dropping handles the game no longer holds.
func _track(store: TryllMutableKb) -> void:
	var kept: Array[WeakRef] = []
	var present := false
	for ref: WeakRef in _handles:
		var held := ref.get_ref()
		if held == null:
			continue
		if held == store:
			present = true
		kept.append(ref)
	if not present:
		kept.append(weakref(store))
	_handles = kept


func _on_connection_changed(_is_connected: bool) -> void:
	_had_connection = true


# Delivers a local answer on a later frame, never inside the call (design 6.2).
static func _posted(reply: TryllReply) -> TryllReply:
	var result: TryllReply = await TryllAsync.wait(TryllOp.completed_later(reply))
	return result
