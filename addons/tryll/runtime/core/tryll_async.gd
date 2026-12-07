# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllAsync
extends RefCounted
## Await helpers for [TryllOp].
##
## Every native request returns a [TryllOp] at once and completes it later from the main-thread pump.
## [method wait] turns that into one [code]await[/code] that yields the [TryllReply]:
## [codeblock]
## var reply: TryllReply = await TryllAsync.wait(models.list_models())
## if not reply.is_ok():
##     TryllLog.error(reply.error.message)
## [/codeblock]
## [method with_timeout] does the same with a deadline: the first of the reply and the timeout wins.

## Message of the reply when [method wait] or [method with_timeout] gets no operation.
const NO_OP_MESSAGE := "No operation to wait for"


## The reply of [param op]. Returns at once when the op is already done, else awaits its
## [signal TryllOp.completed]. A null op gives a failed reply with code -1.
static func wait(op: TryllOp) -> TryllReply:
	if op == null:
		return TryllReply.fail(-1, NO_OP_MESSAGE)
	if op.is_done():
		return op.get_reply()
	var reply: TryllReply = await op.completed
	return reply


## The reply of [param op], or a failed reply with code [code]TryllErrorCode.TIMEOUT[/code] when
## [param timeout_sec] passes first. [param message] is the timeout message (empty =
## [code]Timed out after <n> s[/code]). The timer ignores the time scale and runs while the tree is paused.
## A timeout does not cancel the op; its later reply is dropped. A [param timeout_sec] of 0 or less
## waits without a deadline.
static func with_timeout(op: TryllOp, timeout_sec: float, message: String = "") -> TryllReply:
	if op == null:
		return TryllReply.fail(-1, NO_OP_MESSAGE)
	if op.is_done():
		return op.get_reply()
	var tree := Engine.get_main_loop() as SceneTree
	if timeout_sec <= 0.0 or tree == null:
		var only: TryllReply = await op.completed
		return only
	var seconds := String.num(timeout_sec, 3)
	if seconds.contains("."):
		seconds = seconds.rstrip("0").rstrip(".")
	var text := message if not message.is_empty() else "Timed out after %s s" % seconds
	var race := _Race.new()
	var timer := tree.create_timer(timeout_sec, true, false, true)
	op.completed.connect(race.resolve, CONNECT_ONE_SHOT)
	timer.timeout.connect(func() -> void: race.resolve(TryllReply.fail(TryllErrorCode.TIMEOUT, text)), CONNECT_ONE_SHOT)
	var reply: TryllReply = await race.finished
	if op.completed.is_connected(race.resolve):
		op.completed.disconnect(race.resolve)
	return reply


# Delivers the first of two results once.
class _Race:
	extends RefCounted

	signal finished(reply: TryllReply)

	var _done: bool = false

	func resolve(reply: TryllReply) -> void:
		if _done:
			return
		_done = true
		finished.emit(reply)
