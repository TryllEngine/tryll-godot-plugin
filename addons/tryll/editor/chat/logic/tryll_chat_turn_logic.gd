# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Turn records and turn rules of the Tryll Chat dock (spec 05 section 1.3).
##
## A port of Unity [code]TryllChatTurnLogic[/code], [code]TryllChatTurnRecord[/code], [code]TryllChatTurnDisplay[/code]
## and [code]TryllChatLabHistory[/code], plus the small pure rules the Unity window keeps inline: the error text of a
## failed turn (default [code]Turn failed[/code]), the input-row enablement, the Compare-in-Lab warning text and the
## bubble name. Everything here is plain data and static functions, so it loads headless and has no editor classes.
## [br][br]
## [b]Records.[/b] [method begin_turn] makes a [TurnRecord]; [method append_assistant_delta] adds streamed text
## (a delta appends, a non-delta replaces); [method finalize_turn] completes it with the wire [code]TurnStatus[/code]
## ([constant TURN_STATUS_SUCCESS], [constant TURN_STATUS_ERROR], [constant TURN_STATUS_CANCELLED],
## [constant TURN_STATUS_PAUSE_TIMED_OUT], the values of [code]TryllEnums.TURN_STATUS_*[/code]) and the raw
## [code]debug_info[/code] JSON, then sets [member TurnRecord.display].
## [br][br]
## [b]Selection.[/b] Turn keys are [code]chat:<sequence>[/code]; an empty string means "nothing selected" (Unity's
## [code]null[/code]). [method on_turn_completed] follows the newest completed turn unless an older one was picked.
## [br][br]
## [b]Turn Inspector.[/b] [method inspection_request] gives the [code]from_chat_turn[/code] arguments as data;
## [method to_inspection] hands them to a duck-typed factory with [code]empty(hint)[/code] and
## [code]from_chat_turn(turn_key, hint, answer, status, error_text, route, duration_ms, ttft_ms, debug_info,
## raw_text)[/code] (the [code]turn_inspector[/code] service), the same contract the Agent Log uses.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")

## How the assistant side of a turn is shown (Unity [code]TryllChatTurnDisplay[/code]).
enum Display {
	STREAMING, ## The turn is still running.
	SUCCESS, ## Completed with visible assistant text.
	CANCELLED, ## Cancelled (StopAndKeep keeps the partial text).
	ERROR, ## The turn failed.
	SILENT, ## Completed successfully but produced no visible assistant text.
	PAUSE_TIMED_OUT, ## A pause outlived its budget and the turn was abandoned (resume was never called).
}

## Wire [code]TurnStatus.Success[/code] ([code]TryllEnums.TURN_STATUS_SUCCESS[/code]).
const TURN_STATUS_SUCCESS := 0
## Wire [code]TurnStatus.Error[/code] ([code]TryllEnums.TURN_STATUS_ERROR[/code]).
const TURN_STATUS_ERROR := 1
## Wire [code]TurnStatus.Cancelled[/code] ([code]TryllEnums.TURN_STATUS_CANCELLED[/code]).
const TURN_STATUS_CANCELLED := 2
## Wire [code]TurnStatus.PauseTimedOut[/code] ([code]TryllEnums.TURN_STATUS_PAUSE_TIMED_OUT[/code]).
const TURN_STATUS_PAUSE_TIMED_OUT := 3

## Turn Inspector [code]TerminalStatus.Success[/code] (spec 06 2.2 order).
const TERMINAL_SUCCESS := 0
## Turn Inspector [code]TerminalStatus.Cancelled[/code].
const TERMINAL_CANCELLED := 1
## Turn Inspector [code]TerminalStatus.Error[/code].
const TERMINAL_ERROR := 2

## Prefix of every chat turn key.
const TURN_KEY_PREFIX := "chat:"
## Error text of a failed turn whose debug info names no error.
const DEFAULT_ERROR_TEXT := "Turn failed"
## Error text of a PauseTimedOut turn that carries none (Unity's text, reworded to the Godot API).
const PAUSE_TIMED_OUT_ERROR_TEXT := "Pause timed out — the turn was abandoned because resume was never called. Connect to the TryllClient paused signal (or register a tool handler), or raise the node's pause_timeout_ms."
## Hint of the empty Turn Inspector (no completed turn selected).
const NO_SELECTION_HINT := "select an answer"
## Empty text of the Turn Inspector pane in Chat.
const INSPECTOR_EMPTY_TEXT := "Select an assistant answer to inspect its turn."
## Bubble name when the agent node has no name.
const DEFAULT_ASSISTANT_NAME := "Assistant"
## Header of the user's bubbles.
const USER_BUBBLE_NAME := "You"
## Status-row and badge label of a cancelled turn.
const LABEL_CANCELLED := "Cancelled"
## Status-row and badge label of a PauseTimedOut turn.
const LABEL_PAUSE_TIMED_OUT := "Pause timed out"
## Status-row and badge label of a failed turn.
const LABEL_ERROR := "Error"
## Status-row label of a successful turn with no visible text.
const LABEL_SILENT := "No visible output"
## Input placeholder while recording with no partial transcript yet.
const LISTENING_TEXT := "Listening…"
## Warning of Compare in Lab without an agent.
const COMPARE_NEEDS_AGENT := "Assign a TryllAgent before comparing in Lab: a scene node of type TryllAgent (Add Child Node ▸ TryllAgent)."
## Tooltip of the Compare in Lab button.
const COMPARE_TOOLTIP := "Open Tryll Dialog Lab with this agent, the conversation as seeded history, and one blank generated step to fill in before Run"
## Log line when a final voice transcript arrives while a turn is busy.
const OVERLAPPING_TRANSCRIPT_WARNING := "[Tryll] Ignored overlapping final voice transcript."


## One retained chat turn (Unity [code]TryllChatTurnRecord[/code]).
class TurnRecord:
	extends RefCounted

	## [code]chat:<sequence>[/code].
	var turn_key: String = ""
	## 1-based turn number of this Chat session.
	var sequence: int = 0
	## The user's text.
	var user_text: String = ""
	## True when the user text came from a voice transcript.
	var from_voice: bool = false
	## Assistant text streamed so far (final once [member is_complete]).
	var assistant_text: String = ""
	## Wire TurnStatus of the completed turn.
	var status: int = 0
	## Error text of a failed or timed-out turn; "" otherwise.
	var error_text: String = ""
	## Parsed debug_info JSON, or null when absent or malformed.
	var debug_info: Variant = null
	## The raw debug_info text as received.
	var debug_info_raw: String = ""
	## Tokens the turn generated.
	var tokens_generated: int = 0
	## Turn duration in milliseconds (wall clock, or the server's duration_s).
	var duration_ms: int = 0
	## Time to first token in milliseconds (0 when unknown).
	var ttft_ms: int = 0
	## How the assistant side is shown ([enum Display] of the outer script).
	var display: int = 0
	## True once turn_complete settled the turn.
	var is_complete: bool = false
	## Start time, Unix seconds (UTC).
	var started_utc: float = 0.0
	## Start time, [code]Time.get_ticks_msec()[/code] (monotonic; used for the wall-clock duration).
	var started_ticks_msec: int = 0

	## A copy with the same values (debug_info is deep-copied).
	func clone() -> TurnRecord:
		var copy := TurnRecord.new()
		copy.turn_key = turn_key
		copy.sequence = sequence
		copy.user_text = user_text
		copy.from_voice = from_voice
		copy.assistant_text = assistant_text
		copy.status = status
		copy.error_text = error_text
		copy.debug_info = debug_info.duplicate(true) if (debug_info is Dictionary or debug_info is Array) else debug_info
		copy.debug_info_raw = debug_info_raw
		copy.tokens_generated = tokens_generated
		copy.duration_ms = duration_ms
		copy.ttft_ms = ttft_ms
		copy.display = display
		copy.is_complete = is_complete
		copy.started_utc = started_utc
		copy.started_ticks_msec = started_ticks_msec
		return copy


## Seeded history for Compare in Lab (Unity [code]TryllChatLabHistory[/code]).
class LabHistory:
	extends RefCounted

	## [code]{is_user: bool, text: String}[/code] in conversation order.
	var items: Array[Dictionary] = []
	## Completed turns left out because they had no assistant text.
	var skipped_turn_count: int = 0


## The key of turn [param sequence]: [code]chat:<sequence>[/code].
static func make_turn_key(sequence: int) -> String:
	return "%s%d" % [TURN_KEY_PREFIX, sequence]


## True when a new turn may start: no active turn and no turn in flight.
static func can_begin_turn(active_turn: TurnRecord, is_turn_in_flight: bool) -> bool:
	return active_turn == null and not is_turn_in_flight


## A new streaming record for [param sequence] with the user's [param user_text].
## [param now_ticks_msec] and [param now_unix] replace the clock (tests); negative means "now".
static func begin_turn(sequence: int, user_text: String, from_voice: bool, now_ticks_msec: int = -1,
		now_unix: float = -1.0) -> TurnRecord:
	var turn := TurnRecord.new()
	turn.turn_key = make_turn_key(sequence)
	turn.sequence = sequence
	turn.user_text = user_text
	turn.from_voice = from_voice
	turn.display = Display.STREAMING
	turn.is_complete = false
	turn.started_ticks_msec = now_ticks_msec if now_ticks_msec >= 0 else Time.get_ticks_msec()
	turn.started_utc = now_unix if now_unix >= 0.0 else Time.get_unix_time_from_system()
	return turn


## Adds streamed assistant text: a delta appends, a non-delta replaces. Ignored when [param turn] is null or
## already complete.
static func append_assistant_delta(turn: TurnRecord, text: String, is_delta: bool) -> void:
	if turn == null or turn.is_complete:
		return
	if is_delta:
		turn.assistant_text += text
	else:
		turn.assistant_text = text


## Completes [param turn]: status, tokens, raw debug info, error text (PauseTimedOut with none gets
## [constant PAUSE_TIMED_OUT_ERROR_TEXT]), duration (wall clock since start, replaced by
## [code]debug.duration_s * 1000[/code] when present), ttft ([code]debug.time_to_first_token_ms[/code]) and
## [member TurnRecord.display]. [param now_ticks_msec] replaces the clock (tests); negative means "now".
static func finalize_turn(turn: TurnRecord, status: int, debug_info_raw: String, tokens_generated: int,
		error_text: String = "", now_ticks_msec: int = -1) -> void:
	if turn == null:
		return
	turn.status = status
	turn.error_text = error_text
	if status == TURN_STATUS_PAUSE_TIMED_OUT and turn.error_text.is_empty():
		turn.error_text = PAUSE_TIMED_OUT_ERROR_TEXT
	turn.tokens_generated = tokens_generated
	turn.debug_info_raw = debug_info_raw
	turn.is_complete = true

	var now := now_ticks_msec if now_ticks_msec >= 0 else Time.get_ticks_msec()
	turn.duration_ms = maxi(0, now - turn.started_ticks_msec)

	var parsed := Json.parse(debug_info_raw) if not debug_info_raw.is_empty() else {"ok": false}
	if bool(parsed.get("ok", false)):
		turn.debug_info = parsed["value"]
		var duration_s: Variant = Json.jget(turn.debug_info, "duration_s")
		if not Json.is_null(duration_s):
			turn.duration_ms = _truncate(Json.jnum(duration_s) * 1000.0)
		var ttft: Variant = Json.jget(turn.debug_info, "time_to_first_token_ms")
		if not Json.is_null(ttft):
			turn.ttft_ms = _truncate(Json.jnum(ttft))
	else:
		turn.debug_info = null

	turn.display = classify_display(status, turn.assistant_text)


## The display of a completed turn: PauseTimedOut, Cancelled and Error by status; a successful turn with
## no text is Silent, else Success.
static func classify_display(status: int, assistant_text: String) -> Display:
	if status == TURN_STATUS_PAUSE_TIMED_OUT:
		return Display.PAUSE_TIMED_OUT
	if status == TURN_STATUS_CANCELLED:
		return Display.CANCELLED
	if status == TURN_STATUS_ERROR:
		return Display.ERROR
	if assistant_text.is_empty():
		return Display.SILENT
	return Display.SUCCESS


## The text of the compact status row of [param display] ("" for Streaming and Success).
static func status_row_label(display: int) -> String:
	match display:
		Display.CANCELLED:
			return LABEL_CANCELLED
		Display.PAUSE_TIMED_OUT:
			return LABEL_PAUSE_TIMED_OUT
		Display.ERROR:
			return LABEL_ERROR
		Display.SILENT:
			return LABEL_SILENT
	return ""


## True when the assistant side of [param turn] is a compact status row instead of a bubble: the turn is
## complete and has no assistant text.
static func uses_status_row(turn: TurnRecord) -> bool:
	return turn != null and turn.is_complete and turn.assistant_text.is_empty()


## The badge under a completed bubble that has text: [code]Cancelled[/code], [code]Pause timed out[/code] or
## [code]Error[/code]; "" for Success, an incomplete turn or a turn with no text.
static func terminal_badge_label(turn: TurnRecord) -> String:
	if turn == null or not turn.is_complete or turn.assistant_text.is_empty():
		return ""
	match turn.status:
		TURN_STATUS_CANCELLED:
			return LABEL_CANCELLED
		TURN_STATUS_PAUSE_TIMED_OUT:
			return LABEL_PAUSE_TIMED_OUT
		TURN_STATUS_ERROR:
			return LABEL_ERROR
	return ""


## Wire TurnStatus to the Turn Inspector's TerminalStatus: Cancelled and PauseTimedOut are Cancelled, Error is
## Error, everything else Success.
static func to_terminal_status(status: int) -> int:
	match status:
		TURN_STATUS_CANCELLED, TURN_STATUS_PAUSE_TIMED_OUT:
			return TERMINAL_CANCELLED
		TURN_STATUS_ERROR:
			return TERMINAL_ERROR
	return TERMINAL_SUCCESS


## The error named by parsed [param debug_info]: the first of [code]errors[0][/code] (a string),
## [code]errors[0].message[/code], [code]error[/code], [code]error_message[/code]. "" when none (Unity's null).
## As in Unity, a string [code]error[/code] key wins over [code]error_message[/code] even when it is empty.
static func extract_error_text(debug_info: Variant) -> String:
	if Json.is_null(debug_info):
		return ""
	var errors := Json.jarr(Json.jget(debug_info, "errors"))
	if errors.size() > 0:
		var text := Json.jstr(errors[0], "")
		if not text.is_empty():
			return text
		text = Json.jstr(Json.jget(errors[0], "message"), "")
		if not text.is_empty():
			return text
	var direct: Variant = Json.jstr_or_null(Json.jget(debug_info, "error"))
	if direct == null:
		direct = Json.jstr_or_null(Json.jget(debug_info, "error_message"))
	return "" if direct == null else String(direct)


## The error text Chat settles a turn with: for an Error turn, [method extract_error_text] of the parsed
## [param debug_info_raw], else [constant DEFAULT_ERROR_TEXT]; "" for every other status.
static func turn_error_text(status: int, debug_info_raw: String) -> String:
	if status != TURN_STATUS_ERROR:
		return ""
	var text := ""
	if not debug_info_raw.is_empty():
		var parsed := Json.parse(debug_info_raw)
		if bool(parsed["ok"]):
			text = extract_error_text(parsed["value"])
	return DEFAULT_ERROR_TEXT if text.is_empty() else text


## The route of parsed [param debug_info]: [code]debug.nodes[][/code] as
## [code]{name, type (_type), exit (exit_route), ms (duration_s * 1000)}[/code]. Empty without nodes.
static func extract_route(debug_info: Variant) -> Array[Dictionary]:
	var route: Array[Dictionary] = []
	if Json.is_null(debug_info):
		return route
	for node: Variant in Json.jarr(Json.jget(debug_info, "nodes")):
		route.append({
			"name": Json.jstr(Json.jget(node, "name"), ""),
			"type": Json.jstr(Json.jget(node, "_type"), ""),
			"exit": Json.jstr(Json.jget(node, "exit_route"), ""),
			"ms": _truncate(Json.jnum(Json.jget(node, "duration_s")) * 1000.0),
		})
	return route


## The Turn Inspector title of [param turn]: [code]turn <n>[/code], plus [code] · voice[/code] for a voice turn.
static func inspection_title(turn: TurnRecord) -> String:
	return "turn %d%s" % [turn.sequence, " · voice" if turn.from_voice else ""]


## The Turn Inspector input for [param turn], as data. No turn or an incomplete turn:
## [code]{kind: "empty", hint: "select an answer"}[/code]. A completed turn: [code]{kind: "turn", turn_key, hint
## (the title), answer_text, status (TerminalStatus), error_text, route, duration_ms, ttft_ms, debug_info,
## raw_text}[/code].
static func inspection_request(turn: TurnRecord) -> Dictionary:
	if turn == null or not turn.is_complete:
		return {"kind": "empty", "hint": NO_SELECTION_HINT}
	return {
		"kind": "turn",
		"turn_key": turn.turn_key,
		"hint": inspection_title(turn),
		"answer_text": turn.assistant_text,
		"status": to_terminal_status(turn.status),
		"error_text": turn.error_text,
		"route": extract_route(turn.debug_info),
		"duration_ms": turn.duration_ms,
		"ttft_ms": turn.ttft_ms,
		"debug_info": turn.debug_info,
		"raw_text": turn.debug_info_raw,
	}


## The Turn Inspector model of [param turn] built by [param factory] (see the class description), or null when
## [param factory] is null.
static func to_inspection(turn: TurnRecord, factory: Object) -> Object:
	if factory == null:
		return null
	var request := inspection_request(turn)
	if str(request["kind"]) == "empty":
		return factory.call(&"empty", request["hint"])
	return factory.call(&"from_chat_turn", request["turn_key"], request["hint"], request["answer_text"],
		request["status"], request["error_text"], request["route"], request["duration_ms"], request["ttft_ms"],
		request["debug_info"], request["raw_text"])


## The Compare-in-Lab history of [param turns]: every completed turn with user text adds (user, text) and
## (assistant, text); one with no assistant text is skipped and counted.
static func build_lab_history(turns: Array) -> LabHistory:
	var result := LabHistory.new()
	for item: Variant in turns:
		var turn := item as TurnRecord
		if turn == null or not turn.is_complete or turn.user_text.is_empty():
			continue
		if turn.assistant_text.is_empty():
			result.skipped_turn_count += 1
			continue
		result.items.append({"is_user": true, "text": turn.user_text})
		result.items.append({"is_user": false, "text": turn.assistant_text})
	return result


## The warning logged by Compare in Lab when [param skipped] turns were left out; "" when none.
static func lab_history_skipped_warning(skipped: int) -> String:
	if skipped <= 0:
		return ""
	return "[Tryll] Compare in Lab skipped %d turn(s) with no assistant text." % skipped


## Selection after [param completed] finished (it must already be in [param turns] and finalized):
## nothing selected -> the new turn; the selection was the previous latest completed turn (or there was
## none) -> the new turn; an older explicit selection stays.
static func on_turn_completed(selected_key: String, turns: Array, completed: TurnRecord) -> String:
	if completed == null or not completed.is_complete:
		return selected_key
	if selected_key.is_empty():
		return completed.turn_key
	var previous_latest := ""
	for i in range(turns.size() - 1, -1, -1):
		var turn := turns[i] as TurnRecord
		if turn == null or not turn.is_complete:
			continue
		if turn.turn_key == completed.turn_key:
			continue
		previous_latest = turn.turn_key
		break
	if previous_latest.is_empty() or selected_key == previous_latest:
		return completed.turn_key
	return selected_key


## True when [param selected_key] is the newest completed turn, or empty, or there are no completed turns.
static func is_following_latest(selected_key: String, turns: Array) -> bool:
	if selected_key.is_empty() or turns.is_empty():
		return true
	for i in range(turns.size() - 1, -1, -1):
		var turn := turns[i] as TurnRecord
		if turn != null and turn.is_complete:
			return turn.turn_key == selected_key
	return true


## [param selected_key] when a record with that key is still in [param turns], else "" (after reset or Stop).
static func sanitize_selection(selected_key: String, turns: Array) -> String:
	if selected_key.is_empty():
		return ""
	for item: Variant in turns:
		var turn := item as TurnRecord
		if turn != null and turn.turn_key == selected_key:
			return selected_key
	return ""


## The record with [param key] in [param turns], or null.
static func find_turn(turns: Array, key: String) -> TurnRecord:
	if key.is_empty():
		return null
	for item: Variant in turns:
		var turn := item as TurnRecord
		if turn != null and turn.turn_key == key:
			return turn
	return null


## The assistant bubble header: the agent node's name, or [constant DEFAULT_ASSISTANT_NAME].
static func assistant_name(agent_node_name: String) -> String:
	return DEFAULT_ASSISTANT_NAME if agent_node_name.is_empty() else agent_node_name


## Enablement of the input row (Unity [code]RefreshInputRow[/code]): [code]{input_enabled, send_visible,
## send_enabled, stop_visible, stop_enabled}[/code]. The input and Send need Ready, not recording and no busy
## turn; Stop replaces Send while a turn is in flight and is enabled whenever Chat is Ready.
static func input_row_state(ready: bool, recording: bool, turn_busy: bool, turn_in_flight: bool) -> Dictionary:
	var usable := ready and not recording and not turn_busy
	return {
		"input_enabled": usable,
		"send_visible": not turn_in_flight,
		"send_enabled": usable,
		"stop_visible": turn_in_flight,
		"stop_enabled": ready,
	}


## True when Enter in the input sends: Ready, not recording and no turn in flight.
static func can_submit_from_input(ready: bool, recording: bool, turn_in_flight: bool) -> bool:
	return ready and not recording and not turn_in_flight


## The text the input shows: while recording the live [param partial] transcript, or
## [constant LISTENING_TEXT] when it is empty; otherwise the typed [param input].
static func input_display_text(recording: bool, partial: String, input: String) -> String:
	if recording:
		return LISTENING_TEXT if partial.is_empty() else partial
	return input


static func _truncate(value: float) -> int:
	# C# (int) cast: truncation toward zero; NaN and out-of-range values read as 0 here.
	if is_nan(value) or is_inf(value) or absf(value) >= 2147483648.0:
		return 0
	return int(value)
