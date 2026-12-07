# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllSnapshotUtil
extends RefCounted
## Helpers to keep Tryll dialog, knowledge-base and game-memory snapshots in a game's own save data.
##
## A dialog snapshot ([code]TryllNativeAgent.export_dialog()[/code]) and a store snapshot
## ([method TryllMutableKb.export_snapshot]) arrive as bytes. Keep the bytes as they are (in a file, or as Base64
## text inside a JSON save), or turn them into a [Dictionary] to read or change their content and back to bytes for
## the import. Every conversion is a thin wrapper over [TryllSnapshots]: synchronous, never raises an engine error,
## and returns a [TryllReply] whose [member TryllReply.value] is the result.
## [codeblock]
## var reply: TryllReply = await store.export_snapshot()
## if reply.is_ok():
##     save_data["npc_memory"] = TryllSnapshotUtil.to_base64(reply.value)
## # ... later, after loading the save:
## var bytes := TryllSnapshotUtil.from_base64(save_data["npc_memory"])
## if bytes.is_ok():
##     await store.import_snapshot(bytes.value)
## [/codeblock]
## The dictionary shapes are those of [TryllSnapshots]: a dialog has [code]format_version, graph_signature,
## interactions, next_tool_call_seq, next_exchange_id, projection_windows, save_id, saved_at_ms[/code]; a store has
## [code]name, schema_name, schema_fingerprint, embedding_model, write_generation, next_generated_id, records[/code]; a
## game memory has [code]format_version, saved_at_ms, save_id, stores[/code]. The file helpers accept
## [code]user://[/code], [code]res://[/code] (read-only in an exported game) and absolute paths.

## Error code of the file and Base64 helpers (they have no server error code).
const LOCAL_ERROR_CODE := -1
## Message of [method from_base64] for text that is not Base64.
const INVALID_BASE64_MESSAGE := "TryllSnapshotUtil: the text is not valid Base64"
## Message of [method to_bytes] / [method to_dictionary] for a value of the wrong type (%s = the kind).
const WRONG_VALUE_MESSAGE := "TryllSnapshotUtil: a %s snapshot must be a PackedByteArray or a Dictionary"

## Snapshot kind of [method to_bytes] and [method to_dictionary].
enum Kind {
	## A dialog snapshot (TDLG).
	DIALOG,
	## One mutable knowledge-base store (TMKB).
	STORE,
	## A game memory: every store of a session (TMKB).
	GAME_MEMORY,
}

const _KIND_NAMES := ["dialog", "store", "game memory"]


## Decodes dialog snapshot [param bytes] (from [code]TryllNativeAgent.export_dialog()[/code]) into the dialog
## [Dictionary]. Errors: [code]TryllErrorCode.DIALOG_SNAPSHOT_INVALID[/code] and
## [code]TryllErrorCode.DIALOG_FORMAT_UNSUPPORTED[/code].
static func decode_dialog(bytes: PackedByteArray) -> TryllReply:
	return TryllSnapshots.decode_dialog(bytes)


## Encodes the dialog [Dictionary] [param snapshot] to TDLG bytes ([PackedByteArray]) for
## [code]TryllNativeAgent.import_dialog()[/code]. A dictionary that does not fit fails with
## [code]TryllErrorCode.DIALOG_SNAPSHOT_INVALID[/code] and names the field.
static func encode_dialog(snapshot: Dictionary) -> TryllReply:
	return TryllSnapshots.encode_dialog(snapshot)


## Decodes store snapshot [param bytes] (from [method TryllMutableKb.export_snapshot]) into the store [Dictionary].
## Errors: [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code].
static func decode_mutable_kb(bytes: PackedByteArray) -> TryllReply:
	return TryllSnapshots.decode_mutable_kb(bytes)


## Encodes the store [Dictionary] [param snapshot] to TMKB bytes for [method TryllMutableKb.import_snapshot]. Errors:
## [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code] (a missing name or schema name, a record without an id,
## duplicate ids, a field of the wrong type) and [code]TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE[/code].
static func encode_mutable_kb(snapshot: Dictionary) -> TryllReply:
	return TryllSnapshots.encode_mutable_kb(snapshot)


## Decodes game-memory [param bytes] (a file written by [method TryllClientNode.save_game_memory]) into the
## game-memory [Dictionary]. Errors: [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code].
static func decode_game_memory(bytes: PackedByteArray) -> TryllReply:
	return TryllSnapshots.decode_game_memory(bytes)


## Encodes the game-memory [Dictionary] [param snapshot] to TMKB bytes. Errors:
## [code]TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID[/code] (the store rules, [code]format_version[/code] 0, duplicate
## store names) and [code]TryllErrorCode.STORAGE_SNAPSHOT_TOO_LARGE[/code].
static func encode_game_memory(snapshot: Dictionary) -> TryllReply:
	return TryllSnapshots.encode_game_memory(snapshot)


## Alias of [method encode_dialog]: the dialog [Dictionary] [param snapshot] as TDLG bytes.
static func dialog_to_bytes(snapshot: Dictionary) -> TryllReply:
	return encode_dialog(snapshot)


## Alias of [method decode_dialog]: dialog snapshot [param bytes] as the dialog [Dictionary].
static func dialog_from_bytes(bytes: PackedByteArray) -> TryllReply:
	return decode_dialog(bytes)


## Alias of [method encode_mutable_kb]: the store [Dictionary] [param snapshot] as TMKB bytes.
static func store_to_bytes(snapshot: Dictionary) -> TryllReply:
	return encode_mutable_kb(snapshot)


## Alias of [method decode_mutable_kb]: store snapshot [param bytes] as the store [Dictionary].
static func store_from_bytes(bytes: PackedByteArray) -> TryllReply:
	return decode_mutable_kb(bytes)


## Alias of [method encode_game_memory]: the game-memory [Dictionary] [param snapshot] as TMKB bytes.
static func game_memory_to_bytes(snapshot: Dictionary) -> TryllReply:
	return encode_game_memory(snapshot)


## Alias of [method decode_game_memory]: game-memory [param bytes] as the game-memory [Dictionary].
static func game_memory_from_bytes(bytes: PackedByteArray) -> TryllReply:
	return decode_game_memory(bytes)


## The bytes of a [param kind] snapshot ([enum Kind]) given as bytes (returned unchanged, not checked) or as a
## [Dictionary] (encoded). Use it where a game may hold either form.
static func to_bytes(snapshot: Variant, kind: Kind) -> TryllReply:
	if snapshot is PackedByteArray:
		return TryllReply.ok(snapshot)
	if not snapshot is Dictionary:
		return TryllReply.fail(_invalid_code(kind), WRONG_VALUE_MESSAGE % _KIND_NAMES[kind])
	match kind:
		Kind.DIALOG:
			return dialog_to_bytes(snapshot)
		Kind.STORE:
			return store_to_bytes(snapshot)
		_:
			return game_memory_to_bytes(snapshot)


## The [Dictionary] of a [param kind] snapshot ([enum Kind]) given as bytes (decoded) or as a [Dictionary] (returned
## as a deep copy, not checked).
static func to_dictionary(snapshot: Variant, kind: Kind) -> TryllReply:
	if snapshot is Dictionary:
		return TryllReply.ok((snapshot as Dictionary).duplicate(true))
	if not snapshot is PackedByteArray:
		return TryllReply.fail(_invalid_code(kind), WRONG_VALUE_MESSAGE % _KIND_NAMES[kind])
	match kind:
		Kind.DIALOG:
			return dialog_from_bytes(snapshot)
		Kind.STORE:
			return store_from_bytes(snapshot)
		_:
			return game_memory_from_bytes(snapshot)


## [param bytes] as Base64 text, for a JSON or text save file.
static func to_base64(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes)


## The bytes of the Base64 [param text] written by [method to_base64]. Text that is not Base64 fails with code
## [code]-1[/code] and [constant INVALID_BASE64_MESSAGE].
static func from_base64(text: String) -> TryllReply:
	var clean := text.strip_edges()
	if clean.is_empty():
		return TryllReply.ok(PackedByteArray())
	if not _is_base64(clean):
		return TryllReply.fail(LOCAL_ERROR_CODE, INVALID_BASE64_MESSAGE)
	return TryllReply.ok(Marshalls.base64_to_raw(clean))


## Writes [param bytes] to the file [param path], creating its folder. The file is written next to the target first
## ([code]<path>.tmp[/code]) and then moved over it, so an interrupted write never leaves half a snapshot. The temp
## file is removed on a failure only while the older file is still in place, so one complete copy always survives: if
## the final move fails after the older file was already removed (some platforms remove it before the move), the new
## snapshot stays in [code]<path>.tmp[/code], the error names that file, and [method read_file] loads it. Returns
## [method TryllError.ok], or an error with code [code]-1[/code] that names the path and the reason.
static func write_file(path: String, bytes: PackedByteArray) -> TryllError:
	var target := _global(path)
	if target.is_empty() or target.ends_with("/"):
		return TryllError.make(LOCAL_ERROR_CODE, "TryllSnapshotUtil: '%s' is not a file path" % path)
	var folder := target.get_base_dir()
	if not DirAccess.dir_exists_absolute(folder):
		var made := DirAccess.make_dir_recursive_absolute(folder)
		if made != OK:
			return _file_error("cannot create the folder of", path, made)
	var temp := target + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return _file_error("cannot write", path, FileAccess.get_open_error())
	file.store_buffer(bytes)
	var written := file.get_error()
	file.close()
	if written != OK:
		DirAccess.remove_absolute(temp)
		return _file_error("cannot write", path, written)
	var moved := DirAccess.rename_absolute(temp, target)
	if moved != OK and FileAccess.file_exists(target):
		# Some platforms do not replace an existing file on rename.
		var removed := DirAccess.remove_absolute(target)
		moved = DirAccess.rename_absolute(temp, target) if removed == OK else removed
	if moved != OK:
		if FileAccess.file_exists(target):
			# The older file is intact: drop the new copy.
			DirAccess.remove_absolute(temp)
			return _file_error("cannot replace", path, moved)
		# The older file is gone; the temp file is now the only copy, so keep it for read_file.
		return TryllError.make(LOCAL_ERROR_CODE, "TryllSnapshotUtil: cannot replace '%s': %s; the new snapshot was kept at '%s'"
			% [path, error_string(moved), temp])
	return TryllError.ok()


## Reads the file [param path] written by [method write_file] (or any snapshot file). Synchronous; the reply value is
## the file's bytes ([PackedByteArray]). When [param path] is missing but [code]<path>.tmp[/code] exists (a
## [method write_file] whose final move failed after the older file was removed), the bytes of that file are returned.
## A missing or unreadable file fails with code [code]-1[/code].
static func read_file(path: String) -> TryllReply:
	var target := _global(path)
	if target.is_empty():
		return TryllReply.fail(LOCAL_ERROR_CODE, "TryllSnapshotUtil: '%s' was not found" % path)
	if not FileAccess.file_exists(target):
		var kept := target + ".tmp"
		if not FileAccess.file_exists(kept):
			return TryllReply.fail(LOCAL_ERROR_CODE, "TryllSnapshotUtil: '%s' was not found" % path)
		target = kept
	var file := FileAccess.open(target, FileAccess.READ)
	if file == null:
		return _file_error_reply("cannot read", path, FileAccess.get_open_error())
	var bytes := file.get_buffer(file.get_length())
	var read := file.get_error()
	file.close()
	if read != OK and read != ERR_FILE_EOF:
		return _file_error_reply("cannot read", path, read)
	return TryllReply.ok(bytes)


static func _invalid_code(kind: Kind) -> int:
	return TryllErrorCode.DIALOG_SNAPSHOT_INVALID if kind == Kind.DIALOG else TryllErrorCode.MUTABLE_KB_SNAPSHOT_INVALID


static func _global(path: String) -> String:
	var trimmed := path.strip_edges()
	if trimmed.is_empty():
		return ""
	if trimmed.begins_with("res://") or trimmed.begins_with("user://"):
		trimmed = ProjectSettings.globalize_path(trimmed)
	return trimmed.replace("\\", "/")


static func _file_error(action: String, path: String, code: Error) -> TryllError:
	return TryllError.make(LOCAL_ERROR_CODE, "TryllSnapshotUtil: %s '%s': %s" % [action, path, error_string(code)])


static func _file_error_reply(action: String, path: String, code: Error) -> TryllReply:
	var err := _file_error(action, path, code)
	return TryllReply.fail(err.code, err.message)


# Standard alphabet, length a multiple of 4, at most two '=' at the end (the form Marshalls writes).
static func _is_base64(text: String) -> bool:
	if text.length() % 4 != 0:
		return false
	var padding := 0
	for i in text.length():
		var c := text.unicode_at(i)
		if c == 61: # '='
			padding += 1
			continue
		if padding > 0:
			return false
		var ok := (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 43 or c == 47
		if not ok:
			return false
	return padding <= 2
