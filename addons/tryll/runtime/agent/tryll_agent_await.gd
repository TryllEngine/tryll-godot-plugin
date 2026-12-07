# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllAgentAwait
extends RefCounted
## Deadline-bounded agent calls for save and load transactions (Unity [code]TryllAgentCoroutines[/code]).
##
## Every helper is a static awaitable function. It bounds its whole wait with a wall-clock deadline
## ([method Time.get_ticks_msec], so the time scale and a paused tree do not stretch it): a call that has not
## answered by then returns [code]TryllErrorCode.TIMEOUT[/code] [code]"<operation> did not complete within <t>s."[/code]
## instead of leaving the caller waiting. The call itself is not cancelled; its late answer is dropped.
## [br][br]
## The idle-only dialog helpers ([method export_dialog], [method import_dialog]) retry an
## [code]AGENT_BUSY[/code] answer every [constant BUSY_RETRY_DELAY_SECONDS] until the deadline; if the agent is still
## busy at the deadline, the last [code]AGENT_BUSY[/code] answer is returned. [method prefill_kv_cache] does not
## retry: a warm-up that cannot start now is usually better skipped than queued.
## [br][br]
## [param agent] is a [TryllAgentHandle], or a [code]TryllAgent[/code] node (its current handle is used). Null, or a
## node without an agent, gives [code]INVALID_AGENT_ID[/code] [code]"Agent not ready"[/code] at once.
## [codeblock]
## var reply: TryllReply = await TryllAgentAwait.export_dialog($Guard, 10.0)
## if reply.is_ok():
##     save_game.guard_dialog = reply.value
## var err: TryllError = await TryllAgentAwait.sync_variables_from_server($Guard)
## [/codeblock]

## Default wall-clock bound of one helper call, in seconds.
const DEFAULT_TIMEOUT_SECONDS := 60.0
## Delay between [code]AGENT_BUSY[/code] retries, in seconds.
const BUSY_RETRY_DELAY_SECONDS := 0.25
## Message of the timeout error (%s = operation, seconds).
const TIMEOUT_MESSAGE := "%s did not complete within %ss."


# The result of one call that runs while its caller waits with a deadline.
class _Pending:
	extends RefCounted
	var done: bool = false
	var value: Variant = null


## [method TryllAgentHandle.export_dialog] with [code]AGENT_BUSY[/code] retry and a deadline. Awaitable; the reply
## value is the snapshot bytes. On timeout the reply fails with [code]TIMEOUT[/code].
static func export_dialog(agent: Object, timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS) -> TryllReply:
	var handle := handle_of(agent)
	if handle == null:
		return TryllReply.fail(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var reply: TryllReply = await _reply_with_busy_retry(Callable(handle, &"export_dialog"), "export_dialog", timeout_seconds)
	return reply


## [method TryllAgentHandle.import_dialog] of [param snapshot] with [code]AGENT_BUSY[/code] retry and a deadline.
## [param compatibility] is a [code]TryllNativeAgent.DIALOG_COMPATIBILITY_*[/code] value. Awaitable; same timeout
## rules as [method export_dialog].
static func import_dialog(agent: Object, snapshot: PackedByteArray, compatibility: int = 0,
		timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS) -> TryllReply:
	var handle := handle_of(agent)
	if handle == null:
		return TryllReply.fail(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var call := Callable(handle, &"import_dialog").bind(snapshot, compatibility)
	var reply: TryllReply = await _reply_with_busy_retry(call, "import_dialog", timeout_seconds)
	return reply


## [method TryllAgentHandle.prefill_kv_cache] bounded by a deadline, without [code]AGENT_BUSY[/code] retry.
## Awaitable.
static func prefill_kv_cache(agent: Object, timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS) -> TryllReply:
	var handle := handle_of(agent)
	if handle == null:
		return TryllReply.fail(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var deadline := _deadline(timeout_seconds)
	var pending: _Pending = await _run_until(Callable(handle, &"prefill_kv_cache"), deadline)
	if not pending.done:
		return _timeout_reply("prefill_kv_cache", timeout_seconds)
	return _as_reply(pending.value)


## Sends the staged variable writes, then reads the server's values into the local mirror, under one deadline. Use
## it before a save that captures variable values. Awaitable; a rejected flush is returned without the read.
static func sync_variables_from_server(agent: Object, timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS) -> TryllError:
	var handle := handle_of(agent)
	if handle == null:
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var deadline := _deadline(timeout_seconds)
	var flushed: _Pending = await _run_until(Callable(handle.variables, &"flush_if_dirty"), deadline)
	if not flushed.done:
		return timeout_error("flush_variables", timeout_seconds)
	var flush_error := _as_error(flushed.value)
	if not flush_error.is_ok():
		return flush_error
	var synced: _Pending = await _run_until(Callable(handle.variables, &"sync_from_server"), deadline)
	if not synced.done:
		return timeout_error("sync_variables_from_server", timeout_seconds)
	return _as_error(synced.value)


## [method TryllAgentVariables.flush_if_dirty] bounded by a deadline. Use it after restoring variable values on
## load. Awaitable.
static func flush_variables(agent: Object, timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS) -> TryllError:
	var handle := handle_of(agent)
	if handle == null:
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, TryllAgentHandle.AGENT_NOT_READY)
	var pending: _Pending = await _run_until(Callable(handle.variables, &"flush_if_dirty"), _deadline(timeout_seconds))
	if not pending.done:
		return timeout_error("flush_variables", timeout_seconds)
	return _as_error(pending.value)


## The handle behind [param agent]: the [TryllAgentHandle] itself, or the current agent of a node with
## [code]get_agent()[/code] (or an [code]agent[/code] property). Null when there is none.
static func handle_of(agent: Object) -> TryllAgentHandle:
	if agent == null or not is_instance_valid(agent):
		return null
	if agent is TryllAgentHandle:
		return agent as TryllAgentHandle
	var value: Variant = null
	if agent.has_method(&"get_agent"):
		value = agent.call(&"get_agent")
	else:
		value = agent.get(&"agent")
	return value as TryllAgentHandle if value is TryllAgentHandle else null


## The timeout error of [param operation] after [param timeout_seconds]
## ([code]TIMEOUT[/code], [constant TIMEOUT_MESSAGE]).
static func timeout_error(operation: String, timeout_seconds: float) -> TryllError:
	return TryllError.make(TryllErrorCode.TIMEOUT, TIMEOUT_MESSAGE % [operation, format_seconds(timeout_seconds)])


## [param seconds] with at most one decimal and no trailing [code].0[/code] ([code]60[/code], [code]2.5[/code];
## Unity format [code]0.#[/code]).
@warning_ignore("integer_division")
static func format_seconds(seconds: float) -> String:
	var tenths := roundi(seconds * 10.0)
	var whole := absi(tenths) / 10
	var fraction := absi(tenths) % 10
	var text := str(whole) if fraction == 0 else "%d.%d" % [whole, fraction]
	return "-" + text if tenths < 0 else text


# Runs [param call] (a method returning a TryllReply) until it answers with anything but AGENT_BUSY, retrying every
# BUSY_RETRY_DELAY_SECONDS, or the deadline passes.
static func _reply_with_busy_retry(call: Callable, operation: String, timeout_seconds: float) -> TryllReply:
	var deadline := _deadline(timeout_seconds)
	var last_busy: TryllReply = null
	while true:
		var pending: _Pending = await _run_until(call, deadline)
		if not pending.done:
			# Still busy at the deadline: the last AGENT_BUSY answer says more than a timeout.
			return last_busy if last_busy != null else _timeout_reply(operation, timeout_seconds)
		var reply := _as_reply(pending.value)
		if reply.is_ok() or reply.error == null or reply.error.code != TryllErrorCode.AGENT_BUSY \
				or Time.get_ticks_msec() >= deadline:
			return reply
		last_busy = reply
		await _busy_delay(deadline)
	return _timeout_reply(operation, timeout_seconds)


# Starts [param call] and waits until it answered or [param deadline] (ticks msec) passed.
static func _run_until(call: Callable, deadline: int) -> _Pending:
	var pending := _Pending.new()
	# Not awaited: a call that answers at once completes the pending result before this line returns.
	_collect(call, pending)
	var tree := Engine.get_main_loop() as SceneTree
	while not pending.done and Time.get_ticks_msec() < deadline and tree != null:
		await tree.process_frame
	return pending


static func _collect(call: Callable, pending: _Pending) -> void:
	var value: Variant = await call.call()
	pending.value = value
	pending.done = true


static func _busy_delay(deadline: int) -> void:
	var until := mini(Time.get_ticks_msec() + roundi(BUSY_RETRY_DELAY_SECONDS * 1000.0), deadline)
	var tree := Engine.get_main_loop() as SceneTree
	while Time.get_ticks_msec() < until and tree != null:
		await tree.process_frame


static func _deadline(timeout_seconds: float) -> int:
	return Time.get_ticks_msec() + roundi(maxf(timeout_seconds, 0.0) * 1000.0)


static func _timeout_reply(operation: String, timeout_seconds: float) -> TryllReply:
	var err := timeout_error(operation, timeout_seconds)
	return TryllReply.fail(err.code, err.message)


static func _as_reply(value: Variant) -> TryllReply:
	if value is TryllReply:
		return value as TryllReply
	return TryllReply.fail(-1, TryllAsync.NO_OP_MESSAGE)


static func _as_error(value: Variant) -> TryllError:
	if value is TryllError:
		return value as TryllError
	return TryllError.make(-1, TryllAsync.NO_OP_MESSAGE)
