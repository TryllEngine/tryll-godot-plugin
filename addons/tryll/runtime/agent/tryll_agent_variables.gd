# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllAgentVariables
extends RefCounted
## The local mirror of one agent's declared variables, with deferred, coalesced writes.
##
## Reach it through [member TryllAgentHandle.variables]. Variables are declared on the workflow
## ([member TryllWorkflow.variables]), sent once when the agent is created, and keep their type for the agent's life.
## Templates read them as [code]{{var.<name>}}[/code]; Retrieve and ClassifyIntent filters as
## [code]{"var": "<name>"}[/code].
## [br][br]
## Reads ([method get_int], [method snapshot], ...) never go to the server. Writes are checked locally and staged:
## an undeclared name returns [code]TryllErrorCode.UNKNOWN_VARIABLE[/code]
## [code]"unknown agent variable '<name>'"[/code], a wrong type [code]TryllErrorCode.VARIABLE_TYPE_MISMATCH[/code]; nothing
## is sent then. Staged writes are sent in one batch right before the agent's next message, resume, params, voice,
## KV or dialog call (never before [method TryllAgentHandle.cancel] or a delivery-mode change), or at once with
## [method flush_if_dirty]. A batch the server refuses with [code]AGENT_BUSY[/code] is staged again; a batch it
## rejects otherwise is read back from the server.
## [codeblock]
## var vars := agent.variables
## vars.set_int("gold", vars.get_int("gold") + 5)
## vars.add_to_set("quests", "dragon")
## var err: TryllError = await vars.flush_if_dirty()   # optional: the next message sends it anyway
## [/codeblock]
## Values are [int], [float], [String], [bool] and, for string sets, a sorted [PackedStringArray] without duplicates.

var _handle_ref: WeakRef = null


## Made by [TryllAgentHandle] for itself (kept weakly).
func _init(handle: TryllAgentHandle = null) -> void:
	_handle_ref = weakref(handle) if handle != null else null

# -- Reads --------------------------------------------------------------------


## True when [param var_name] was declared when the agent was created.
func is_declared(var_name: String) -> bool:
	var native := _native()
	return native != null and bool(native.call(&"var_is_declared", var_name))


## The declared type of [param var_name] ([code]TryllVariableDecl.TYPE_*[/code]), or [code]-1[/code] when it is not
## declared.
func declared_type(var_name: String) -> int:
	var native := _native()
	return int(native.call(&"var_declared_type", var_name)) if native != null else -1


## True while a write is staged and not yet sent.
func is_dirty() -> bool:
	var native := _native()
	return native != null and bool(native.call(&"var_is_dirty"))


## Every declared variable and its current value, as [code]{name: value}[/code] sorted by name (a copy).
func snapshot() -> Dictionary:
	var native := _native()
	if native == null:
		return {}
	var values: Variant = native.call(&"var_snapshot")
	return (values as Dictionary).duplicate(true) if values is Dictionary else {}


## The current value of [param var_name], or [code]null[/code] when it is not declared.
func get_value(var_name: String) -> Variant:
	var native := _native()
	if native == null:
		return null
	var value: Variant = native.call(&"var_get", var_name)
	return PackedStringArray(value) if value is PackedStringArray else value


## The value of the int variable [param var_name]; 0 when it is not declared or not an int.
func get_int(var_name: String) -> int:
	var value: Variant = get_value(var_name)
	return value if value is int else 0


## The value of the float variable [param var_name]; 0.0 when it is not declared or not a float.
func get_float(var_name: String) -> float:
	var value: Variant = get_value(var_name)
	return value if value is float else 0.0


## The value of the string variable [param var_name]; empty when it is not declared or not a string.
func get_string(var_name: String) -> String:
	var value: Variant = get_value(var_name)
	return value if value is String else ""


## The value of the bool variable [param var_name]; false when it is not declared or not a bool.
func get_bool(var_name: String) -> bool:
	var value: Variant = get_value(var_name)
	return value if value is bool else false


## A sorted copy of the string-set variable [param var_name]; empty when it is not declared or not a set.
func get_string_set(var_name: String) -> PackedStringArray:
	var value: Variant = get_value(var_name)
	if not value is PackedStringArray:
		return PackedStringArray()
	var copy := PackedStringArray(value)
	copy.sort()
	return copy

# -- Writes -------------------------------------------------------------------


## Stages [param value] for the int variable [param var_name].
func set_int(var_name: String, value: int) -> TryllError:
	return _write(&"var_set_int", [var_name, value])


## Stages [param value] for the float variable [param var_name]. A variable declared with an int value is an int
## variable.
func set_float(var_name: String, value: float) -> TryllError:
	return _write(&"var_set_float", [var_name, value])


## Stages [param value] for the string variable [param var_name].
func set_string(var_name: String, value: String) -> TryllError:
	return _write(&"var_set_string", [var_name, value])


## Stages [param value] for the bool variable [param var_name].
func set_bool(var_name: String, value: bool) -> TryllError:
	return _write(&"var_set_bool", [var_name, value])


## Stages [param values] (a [PackedStringArray] or an Array of strings) as the whole content of the string-set
## variable [param var_name]; it is stored sorted and without duplicates, [code]null[/code] entries are dropped. An
## entry that is not a string returns [code]TryllErrorCode.INVALID_VARIABLE_VALUE[/code] and stages nothing.
func set_string_set(var_name: String, values: Variant) -> TryllError:
	var elements := PackedStringArray()
	var bad := false
	if values is PackedStringArray:
		elements = PackedStringArray(values)
	elif values is Array:
		for entry: Variant in values:
			if entry == null:
				continue
			if entry is String or entry is StringName:
				elements.append(str(entry))
			else:
				bad = true
	elif values != null:
		bad = true
	if bad:
		if declared_type(var_name) != TryllVariableDecl.TYPE_STRING_SET:
			# The name or type error comes first, as for every other write; an empty set stages nothing then.
			return _write(&"var_set_string_set", [var_name, PackedStringArray()])
		return TryllError.make(TryllErrorCode.INVALID_VARIABLE_VALUE, "set element must be a String")
	return _write(&"var_set_string_set", [var_name, elements])


## Adds [param element] to the string-set variable [param var_name] (nothing changes when it is already there).
func add_to_set(var_name: String, element: String) -> TryllError:
	return _write(&"var_add_to_set", [var_name, element])


## Removes [param element] from the string-set variable [param var_name] (nothing changes when it is not there).
func remove_from_set(var_name: String, element: String) -> TryllError:
	return _write(&"var_remove_from_set", [var_name, element])


## Stages a reset of [param var_name] to its value at creation.
func reset(var_name: String) -> TryllError:
	return _write(&"var_reset", [var_name])

# -- Flush and sync -----------------------------------------------------------


## Sends every staged write now as one batch and returns the server's answer. With nothing staged it returns ok at
## once. Awaitable. A handle that is not valid returns [code]INVALID_AGENT_ID[/code] [code]"Agent not ready"[/code].
## A rejection is also reported on the agent's [signal TryllAgentHandle.error] signal and, unless it is a drain
## error, on [signal TryllClientNode.error]. The flush is announced to the client's observation hub as standalone
## exactly once (by the native agent's [code]var_flush()[/code] through its connection when it does so, else by the
## handle), so the Agent Log never shows a later command as its carrier.
func flush_if_dirty() -> TryllError:
	var handle := _handle()
	var native := _native()
	if native == null or not bool(native.call(&"var_is_dirty")):
		return TryllError.ok()
	if handle == null or not handle.is_valid():
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	# Right before the native flush: the hub then gives this flush no carrier (design 4.12). The handle skips the
	# mark when the native var_flush announces the flush itself, so the hub gets one mark per flush.
	handle.mark_standalone_flush()
	var reply: TryllReply = await handle.run_lifecycle(native.call(&"var_flush"))
	var err := _error_of(reply)
	if not err.is_ok():
		TryllLog.warning("AgentVariables: flush rejected (agent %d): %d %s" % [handle.get_agent_id(), err.code, err.message])
	handle.finish_ack(err, true)
	return err


## Reads the server's current values of [param names] (empty = every declared variable) into the mirror; names
## with a staged or unsent local write keep it. Normal code never needs this: only the client writes variables.
## Awaitable. A failure that is not a drain error is also reported on [signal TryllClientNode.error].
func sync_from_server(names: PackedStringArray = PackedStringArray()) -> TryllError:
	var handle := _handle()
	var native := _native()
	if handle == null or native == null or not handle.is_valid():
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var reply: TryllReply = await handle.run_lifecycle(native.call(&"var_sync_from_server", names))
	var err := _error_of(reply)
	handle.finish_ack(err, true)
	return err

# -- Internals ----------------------------------------------------------------


func _write(method: StringName, args: Array) -> TryllError:
	var native := _native()
	if native == null:
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var result: Variant = native.callv(method, args)
	if result is TryllError:
		return result
	return TryllError.make(-1, "%s returned no error value" % method)


func _handle() -> TryllAgentHandle:
	if _handle_ref == null:
		return null
	return _handle_ref.get_ref() as TryllAgentHandle


func _native() -> Object:
	var handle := _handle()
	if handle == null:
		return null
	var native := handle.get_native()
	return native if native != null and is_instance_valid(native) else null


static func _error_of(reply: TryllReply) -> TryllError:
	if reply == null:
		return TryllError.make(-1, TryllAsync.NO_OP_MESSAGE)
	if reply.error != null:
		return reply.error
	return TryllError.ok() if reply.is_ok() else TryllError.make(-1, "")
