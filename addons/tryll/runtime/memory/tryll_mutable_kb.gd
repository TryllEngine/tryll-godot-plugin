# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllMutableKb
extends RefCounted
## One named mutable knowledge base of the current Tryll session: a store of text records that agents search.
##
## Get one from [method TryllClientNode.ensure_mutable_kb]; the handle is bound to the name and schema the server
## reported. The server embeds every record with the embedding model of the store's schema, and Retrieve nodes (or
## [method query]) find the records nearest to a text. This is an experimental server feature.
## [br][br]
## Every operation is awaitable and returns a [TryllReply]; requests are sent in call order. A failed operation never
## raises [signal TryllClientNode.error]: check [code]reply.error[/code].
## [codeblock]
## var client := TryllClientNode.get_instance()
## var reply: TryllReply = await client.ensure_mutable_kb("npc.memory", "npc_memory")
## if not reply.is_ok():
##     push_warning(reply.error.message)
##     return
## var store: TryllMutableKb = reply.value
## await store.write([{"id": "fact-1", "text": "Calder prefers dark ale"}])
## reply = await store.query("what does Calder drink?", 3)
## for hit: Dictionary in reply.value:
##     print(hit.text, " ", hit.distance)
## [/codeblock]
## [b]Snapshots.[/b] [method export_snapshot] gives the whole store as bytes that a game can keep in its own save
## file; [method import_snapshot] puts them back. [TryllSnapshotUtil] converts the bytes to a [Dictionary] and back.
## To save or restore every store of the session at once, use [method TryllClientNode.save_game_memory] and
## [method TryllClientNode.load_game_memory].
## [br][br]
## [b]Lifetime.[/b] The handle is bound by name and schema, not by connection (as in Unity). While the client has no
## ready session, [method is_valid] is [code]false[/code] and every operation fails, on a later frame, with
## [code]TryllErrorCode.CONNECTION_DROPPED[/code]. Once a new session is ready the same handle is valid again: its
## first operation there ensures the store by name and schema (one ensure, shared by every call made meanwhile, so
## requests still go out in call order) and then runs. The server drops a session's stores with the session, so on the
## new session that ensure creates the store empty: reads see no records until something is written or imported
## (Unity's reads answer [code]UnknownMutableKb[/code] there instead). Call every method from the main thread.

## Message of an import whose snapshot names another store (%s = this store's name). Code
## [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code].
const NAME_MISMATCH_MESSAGE := "snapshot.name must match store name '%s'"
## Message of an import whose encoded snapshot is larger than
## [constant TryllNativeRuntime.MAX_MUTABLE_KB_SNAPSHOT_BYTES]. Code [code]TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE[/code].
const SNAPSHOT_TOO_LARGE_MESSAGE := "Encoded mutable KB snapshot exceeds MaxMutableKbSnapshotBytes"
## Message of an import whose snapshot is neither bytes nor a store [Dictionary]. Code
## [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code].
const SNAPSHOT_TYPE_MESSAGE := "import_snapshot: snapshot must be a PackedByteArray or a store Dictionary"
## Message of every operation while the client has no ready session. Code
## [code]TryllErrorCode.CONNECTION_DROPPED[/code].
const DROPPED_MESSAGE := "Connection dropped"
## Message of every operation of a handle made with [code]TryllMutableKb.new()[/code] instead of
## [method TryllClientNode.ensure_mutable_kb]. Code [code]-1[/code].
const UNBOUND_MESSAGE := "This TryllMutableKb was not created by TryllClientNode.ensure_mutable_kb"
## Message of an operation whose bind to a new session got no reply from the memory service. Code [code]-1[/code].
const NO_REBIND_REPLY_MESSAGE := "The Tryll memory service returned no reply"

## Name of the store, as the server reported it.
var store_name: String:
	get:
		return _store_name

## Schema name of the store, as the server reported it.
var schema: String:
	get:
		return _schema

# The native store of the current session; null before the first bind and after a teardown until the next bind.
var _native: TryllNativeMutableKb = null
var _client: WeakRef = null
var _store_name: String = ""
var _schema: String = ""
# False only for a handle made with new(): it never had a store and never binds.
var _ever_bound: bool = false
# The bind in flight, joined by every call made while it runs; null otherwise.
var _rebind: _Rebind = null


## Wraps [param native] (from [method TryllNativeMemory.ensure_mutable_kb]) for [param client]. The memory service
## creates handles; a game gets them from [method TryllClientNode.ensure_mutable_kb].
func _init(native: TryllNativeMutableKb = null, client: Node = null) -> void:
	_native = native
	_client = weakref(client) if client != null else null
	if native != null:
		_store_name = native.get_store_name()
		_schema = native.get_schema()
		_ever_bound = true


## True while the client's session is ready (also before the first operation of a new session binds the handle).
## Always [code]false[/code] for a handle made with [code]TryllMutableKb.new()[/code].
func is_valid() -> bool:
	if not _ever_bound:
		return false
	var client := _live_client()
	return client != null and client.is_session_ready()


## Drops the native store of a session that ended; nothing is sent to the server. [method is_valid] follows the
## client's session from then on, and the first operation once a new session is ready binds the handle again. The
## memory service calls it when the session ends; a game never needs to.
func unbind() -> void:
	_native = null


## Inserts or replaces records. [param records] is an [Array] of [Dictionary] with [code]id[/code] ([String]; missing or
## empty lets the server generate one) and [code]text[/code] ([String]); the array is copied before sending. Awaitable;
## the reply value is an [Array] with one [Dictionary] per record, in order: [code]id[/code] (the stored id),
## [code]inserted[/code] ([code]false[/code] when an existing record was replaced), [code]accepted[/code] and
## [code]error[/code] (empty when accepted). A wrong element completes with code [code]-1[/code]; records that cannot fit
## one wire frame complete with [code]TryllErrorCode.FRAME_TOO_LARGE[/code] without being sent.
func write(records: Array) -> TryllReply:
	var copied := records.duplicate(true)
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.write(copied))
	return reply


## Removes the records with the given [param ids] (unknown ids are ignored). Awaitable; the reply value is the number
## of records removed ([int]).
func delete_records(ids: PackedStringArray) -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.delete_records(PackedStringArray(ids)))
	return reply


## Removes every record. Awaitable; the reply value is the number of records removed ([int]).
func clear() -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.clear())
	return reply


## Finds at most [param top_k] records nearest to [param text]. [param mode] is a
## [code]TryllEnums.RETRIEVAL_MODE_*[/code] value (dense, lexical or hybrid; dense by default). Awaitable; the reply
## value is an [Array] of [Dictionary] with [code]id[/code], [code]text[/code] and [code]distance[/code] ([float],
## smaller is nearer), nearest first.
func query(text: String, top_k: int = 4, mode: int = 0) -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.query(text, top_k, mode))
	return reply


## Reads the record [param id]. Awaitable; the reply value is a [Dictionary] with [code]id[/code], [code]text[/code],
## [code]created_at_ms[/code] and [code]updated_at_ms[/code], or [code]null[/code] when no record has that id (the reply
## is still ok).
func get_record(id: String) -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.get_record(id))
	return reply


## Reads up to [param limit] records starting at [param offset]. Awaitable; the reply value is a [Dictionary] with
## [code]records[/code] (an [Array] of record dictionaries as in [method get_record]), [code]next_offset[/code] ([int])
## and [code]has_more[/code] ([bool]).
func list_records(offset: int = 0, limit: int = 50) -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.list_records(offset, limit))
	return reply


## Reads the store's counters. Awaitable; the reply value is a [Dictionary] with [code]live_count[/code],
## [code]tombstoned_count[/code], [code]slot_count[/code], [code]write_generation[/code], [code]bytes_estimate[/code] and
## [code]materialized[/code] ([bool], whether the embeddings are built).
func stats() -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.stats())
	return reply


## Exports every record of the store. Awaitable; the reply value is the store snapshot as TMKB bytes
## ([PackedByteArray]) to keep in a save file. [method TryllSnapshotUtil.store_from_bytes] turns them into a
## [Dictionary]. A reply that cannot be decoded completes with [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code].
func export_snapshot() -> TryllReply:
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.export_snapshot())
	return reply


## Replaces the store's records with [param snapshot]: TMKB bytes from [method export_snapshot] (or
## [method TryllSnapshotUtil.store_to_bytes]), or a store [Dictionary] (see [TryllSnapshotUtil]). [param compatibility]
## is a [code]TryllEnums.MUTABLE_KB_COMPATIBILITY_*[/code] value (strict by default). Awaitable; the reply value is a
## [Dictionary] with [code]name[/code] and [code]warnings[/code] ([PackedStringArray]).
## [br][br]
## Checked before anything is sent, and answered on a later frame: a missing snapshot, or one whose name is not
## [member store_name], fails with [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code] and
## [code]"snapshot.name must match store name '<name>'"[/code]; bytes that do not decode or a dictionary that does not
## encode fail with the same code and the codec's message; a snapshot above
## [constant TryllNativeRuntime.MAX_MUTABLE_KB_SNAPSHOT_BYTES] fails with
## [code]TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE[/code].
func import_snapshot(snapshot: Variant, compatibility: int = 0) -> TryllReply:
	var bytes := PackedByteArray()
	if snapshot == null:
		return await _posted(_name_mismatch())
	if snapshot is Dictionary:
		var dictionary: Dictionary = snapshot
		if str(dictionary.get("name", "")) != _store_name:
			return await _posted(_name_mismatch())
		var encoded := TryllSnapshots.encode_mutable_kb(dictionary)
		if not encoded.is_ok():
			if encoded.error.code == TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE:
				return await _posted(TryllReply.fail(TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE, SNAPSHOT_TOO_LARGE_MESSAGE))
			return await _posted(TryllReply.fail(TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID, encoded.error.message))
		bytes = encoded.value
	elif snapshot is PackedByteArray:
		bytes = snapshot
		if not _can_send_now():
			# The native store checks the bytes only once it can send them; keep the snapshot rules first.
			var local := _check_bytes(bytes)
			if local != null:
				return await _posted(local)
	else:
		return await _posted(TryllReply.fail(TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID, SNAPSHOT_TYPE_MESSAGE))
	var blocked: TryllReply = await _ensure_bound()
	if blocked != null:
		return blocked
	var reply: TryllReply = await TryllAsync.wait(_native.import_snapshot(bytes, compatibility))
	return reply


func _to_string() -> String:
	return "TryllMutableKb(%s, schema %s%s)" % [_store_name, _schema, "" if is_valid() else ", invalid"]


# Gives the handle the native store of the current session. Called by the memory service's rebind.
func _attach(native: TryllNativeMutableKb) -> void:
	if native == null:
		return
	_native = native
	_ever_bound = true


func _live_client() -> TryllClientNode:
	if _client == null:
		return null
	var client := _client.get_ref() as TryllClientNode
	if client == null or not is_instance_valid(client):
		return null
	return client


# True when an operation can go to the native store at once: it is bound to a live connection and no bind runs.
func _can_send_now() -> bool:
	return _rebind == null and _native != null and _native.is_valid()


# Null when the handle can send now. Otherwise, while the client's session is ready, it binds the handle to that
# session first (one bind, joined by every call made while it runs, so requests still go out in call order) and returns
# the failure when the bind fails. Without a ready session: CONNECTION_DROPPED on a later frame. A handle made with
# new(): code -1 and UNBOUND_MESSAGE on a later frame.
func _ensure_bound() -> TryllReply:
	if not _ever_bound:
		return await _posted(TryllReply.fail(-1, UNBOUND_MESSAGE))
	if _can_send_now():
		return null
	var pending := _rebind
	if pending == null:
		var client := _live_client()
		if client == null or not client.is_session_ready():
			return await _posted(TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE))
		pending = _Rebind.new()
		_rebind = pending
		_run_rebind(pending, client)
	var reply: TryllReply = pending.reply
	if not pending.done:
		reply = await pending.finished
	if reply != null and reply.is_ok():
		# A teardown between the bind and this call's turn leaves no store to send to.
		return null if _native != null else TryllReply.fail(TryllErrorCode.CONNECTION_DROPPED, DROPPED_MESSAGE)
	return reply if reply != null else TryllReply.fail(-1, NO_REBIND_REPLY_MESSAGE)


# Runs one bind through the client's memory service and hands its answer to every call waiting for it.
func _run_rebind(pending: _Rebind, client: TryllClientNode) -> void:
	var reply: TryllReply = null
	var service := client.get_service(TryllClientNode.SERVICE_MEMORY)
	if service == null or not service.has_method(&"rebind"):
		reply = await _posted(TryllReply.fail(-1, TryllClientNode.SERVICE_NOT_INSTALLED % TryllClientNode.SERVICE_MEMORY))
	else:
		var result: Variant = await service.call(&"rebind", self)
		reply = result as TryllReply if result is TryllReply else TryllReply.fail(-1, NO_REBIND_REPLY_MESSAGE)
	# Kept while the waiting calls resume, so a call made meanwhile joins this finished bind instead of overtaking them.
	pending.resolve(reply)
	if _rebind == pending:
		_rebind = null


func _name_mismatch() -> TryllReply:
	return TryllReply.fail(TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID, NAME_MISMATCH_MESSAGE % _store_name)


# The local snapshot rules of TryllNativeMutableKb.import_snapshot, in its order (empty, decode, name, size), for a
# handle that can no longer send: null when the bytes pass.
func _check_bytes(bytes: PackedByteArray) -> TryllReply:
	if bytes.is_empty():
		return _name_mismatch()
	var decoded := TryllSnapshots.decode_mutable_kb(bytes)
	if not decoded.is_ok():
		return TryllReply.fail(TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID, decoded.error.message)
	if str((decoded.value as Dictionary).get("name", "")) != _store_name:
		return _name_mismatch()
	if bytes.size() > TryllNativeRuntime.MAX_MUTABLE_KB_SNAPSHOT_BYTES:
		return TryllReply.fail(TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE, SNAPSHOT_TOO_LARGE_MESSAGE)
	return null


# Delivers a local answer on a later frame, never inside the call (design 6.2).
static func _posted(reply: TryllReply) -> TryllReply:
	var result: TryllReply = await TryllAsync.wait(TryllOp.completed_later(reply))
	return result


# One bind of the handle to the current session, shared by every operation called while it runs.
class _Rebind:
	extends RefCounted

	signal finished(reply: TryllReply)

	var done: bool = false
	var reply: TryllReply = null

	func resolve(result: TryllReply) -> void:
		if done:
			return
		done = true
		reply = result
		finished.emit(result)
