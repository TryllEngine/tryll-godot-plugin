# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Inspector models of the Agent Log's right pane, with every string (spec 06 1.7).
##
## A port of Unity [code]AgentLogInspectionBuilder[/code], [code]TryllSentInspection[/code],
## [code]TryllSystemInspection[/code] and the strings of the Sent / System inspector views. [method view_kind] picks
## the pane for a row: Sent rows get [method build_sent], Received rows the Turn Inspector ([method turn_request] /
## [method build_turn]), System and capture-gap rows [method build_system].
## [br][br]
## The Turn Inspector model itself belongs to [code]editor/turn_inspector/turn_inspection.gd[/code] (spec 06 Part 2).
## [method turn_request] gathers everything [code]from_chat_turn[/code] needs as plain data; [method build_turn]
## hands it to a duck-typed factory (the [code]turn_inspector[/code] service or that script) with
## [code]empty(hint)[/code] and [code]from_chat_turn(turn_key, hint, answer, status, error_text, route, duration_ms,
## ttft_ms, debug_info, raw_text)[/code], then applies the CreatedBeforeDiagnosticsCapture override.
## [br][br]
## Text rules: an empty envelope string stands for the C# [code]null[/code] in [code]??[/code] chains; booleans print as
## [code]True[/code] / [code]False[/code]; times are local [code]HH:mm:ss.fff[/code].

const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")
const RowProjection := preload("res://addons/tryll/editor/agent_log/core/agent_log_projection.gd")
const Registry := preload("res://addons/tryll/editor/agent_log/core/agent_descriptor_registry.gd")

## Which inspector pane shows a row.
enum ViewKind {
	TURN, ## The shared Turn Inspector (Received rows, and no selection).
	SENT, ## The Sent payload view.
	SYSTEM, ## The System event view (System and capture-gap rows).
}

## Header title of the Sent pane.
const SENT_HEADER_TITLE := "Sent payload"
## Header title of the System pane.
const SYSTEM_HEADER_TITLE := "System event"
## Hint shown when no row is selected (also the Turn Inspector's empty hint).
const NO_SELECTION_HINT := "select a row"
## Placeholder of the Sent pane without a model.
const SENT_PLACEHOLDER := "Select a sent row to inspect the exact outbound payload."
## Placeholder of the System pane without a model.
const SYSTEM_PLACEHOLDER := "Select a system row to inspect lifecycle details."
## Notes text when there is nothing else to say.
const NO_DETAIL := "No additional detail"
## Notes of a capture gap without a summary.
const GAP_NOTES := "Observations may be missing while capture was detached."
## Title of a capture-gap inspection.
const GAP_TITLE := "Capture gap"
## Title of a row of an unknown kind.
const UNKNOWN_ROW_TITLE := "Unknown row"
## Deferred-variables summary when the command carried none.
const NO_DEFERRED := "None"

## Section titles of the Sent pane, in order (then [constant SECTION_RAW_JSON]).
const SENT_SECTIONS: PackedStringArray = ["Form", "Summary", "Deferred variables", "Request", "Agent", "Notes"]
## The one open section of the System pane.
const SECTION_DETAILS := "Details"
## Field labels of the System pane's Details section, in order.
const SYSTEM_FIELDS: PackedStringArray = ["Target", "Before", "After", "Ack / error", "Notes"]
## Last section of both panes (closed by default, with a copy button).
const SECTION_RAW_JSON := "Raw JSON"
## Copy button text of a section.
const COPY_LABEL := "copy"
## Copy button text right after copying.
const COPIED_LABEL := "copied"
## Copy button tooltip.
const COPY_TOOLTIP := "Copy to clipboard"
## How long the button shows [constant COPIED_LABEL], in milliseconds.
const COPIED_DURATION_MS := 900
## Title of the first agent list entry.
const ALL_AGENTS_TITLE := "All Agents"
## Heading of the agent list.
const AGENTS_HEADING := "Agents"

## Turn Inspector [code]TerminalStatus.Success[/code] (spec 06 2.2).
const TERMINAL_SUCCESS := 0
## Turn Inspector [code]TerminalStatus.Cancelled[/code].
const TERMINAL_CANCELLED := 1
## Turn Inspector [code]TerminalStatus.Error[/code].
const TERMINAL_ERROR := 2
## Turn Inspector [code]AbsenceReason.Unavailable[/code] (spec 06 2.2 order).
const ABSENCE_UNAVAILABLE := 3
## Turn Inspector [code]AbsenceReason.Empty[/code].
const ABSENCE_EMPTY := 5
## Turn Inspector [code]AbsenceReason.CreatedBeforeDiagnosticsCapture[/code].
const ABSENCE_CREATED_BEFORE_DIAGNOSTICS_CAPTURE := 6


## The Sent payload model (Unity [code]TryllSentInspection[/code]).
class SentInspection:
	extends RefCounted
	## [code]"Sent · <label>"[/code].
	var title: String = ""
	## [code]"req N · agent N · HH:mm:ss.fff"[/code] (parts only when set).
	var hint: String = ""
	## typed / voice / resume / params / injected / inbound / the label.
	var form: String = ""
	## Request id (0 = none).
	var request_id: int = 0
	## Agent id (0 = none).
	var agent_id: int = 0
	## Wall time (Unix seconds, 0 = unknown).
	var wall_time_unix: float = 0.0
	## The exact payload summary.
	var exact_payload_text: String = ""
	## Deferred UpdateAgentVariables batches, one line each, or [code]"None"[/code].
	var deferred_variables_summary: String = ""
	## Ack notes, or [code]"No additional detail"[/code].
	var extra_notes: String = ""

	## The sections of the Sent pane in order, as [code][title, text][/code] pairs (ids 0 shown as [code]"—"[/code]).
	func sections() -> Array:
		return [
			[SENT_SECTIONS[0], form],
			[SENT_SECTIONS[1], exact_payload_text],
			[SENT_SECTIONS[2], deferred_variables_summary],
			[SENT_SECTIONS[3], Util.DASH if request_id == 0 else str(request_id)],
			[SENT_SECTIONS[4], Util.DASH if agent_id == 0 else str(agent_id)],
			[SENT_SECTIONS[5], NO_DETAIL if extra_notes.is_empty() else extra_notes],
		]


## The System event model (Unity [code]TryllSystemInspection[/code]).
class SystemInspection:
	extends RefCounted
	## [code]"System · <label>"[/code], [code]"Capture gap"[/code] or [code]"Unknown row"[/code].
	var title: String = ""
	## Hint beside the title.
	var hint: String = ""
	## Node name, agent, [code]"variables"[/code] or the label.
	var target: String = ""
	## Value before the change.
	var before_text: String = ""
	## Value after the change.
	var after_text: String = ""
	## Formatted correlated ack.
	var ack_or_error: String = ""
	## Row summary, or [code]"No additional detail"[/code].
	var extra_notes: String = ""

	## The Details fields in order, as [code][label, text][/code] pairs (empty values shown as [code]"—"[/code]).
	func fields() -> Array:
		var notes := NO_DETAIL if extra_notes.is_empty() else extra_notes
		var values := [target, before_text, after_text, ack_or_error, notes]
		var result := []
		for i in SYSTEM_FIELDS.size():
			var text: String = values[i]
			result.append([SYSTEM_FIELDS[i], Util.DASH if text.is_empty() else text])
		return result


## The pane that shows [param row] (null = no selection, the Turn Inspector's empty state).
static func view_kind(row: RowProjection.Row) -> int:
	if row == null:
		return ViewKind.TURN
	match row.kind:
		RowProjection.RowKind.SENT:
			return ViewKind.SENT
		RowProjection.RowKind.RECEIVED:
			return ViewKind.TURN
	return ViewKind.SYSTEM


## The Sent model of [param row].
static func build_sent(row: RowProjection.Row) -> SentInspection:
	var model := SentInspection.new()
	if row == null or row.source.is_empty():
		model.title = "Sent"
		model.hint = "no row selected"
		model.extra_notes = NO_DETAIL
		return model
	var env := row.source
	model.title = "Sent · %s" % Util.label_of(env)
	model.request_id = int(env.get("request_id", 0))
	model.agent_id = int(env.get("agent_id", 0))
	model.wall_time_unix = float(env.get("wall_time_unix", 0.0))
	model.hint = format_hint(model.request_id, model.agent_id, model.wall_time_unix)
	model.form = classify_form(env)
	model.exact_payload_text = exact_payload(env)
	model.deferred_variables_summary = summarize_deferred(row.deferred_variable_updates)
	model.extra_notes = _sent_extra_notes(row)
	return model


## The System model of [param row] (also capture gaps).
static func build_system(row: RowProjection.Row) -> SystemInspection:
	var model := SystemInspection.new()
	if row == null:
		model.title = "System"
		model.hint = "no row selected"
		model.extra_notes = NO_DETAIL
		return model
	if row.kind == RowProjection.RowKind.CAPTURE_GAP:
		model.title = GAP_TITLE
		model.hint = Util.format_local_time(row.wall_time_unix)
		model.target = "session"
		model.before_text = Util.DASH
		model.after_text = Util.DASH
		model.ack_or_error = Util.DASH
		model.extra_notes = GAP_NOTES if row.summary_text.is_empty() else row.summary_text
		return model
	var env := row.source
	model.title = "System · %s" % Util.label_of(env)
	model.hint = format_hint(int(env.get("request_id", 0)), int(env.get("agent_id", 0)), float(env.get("wall_time_unix", 0.0)))
	model.target = _system_target(env)
	model.before_text = _system_before(env)
	model.after_text = _system_after(env)
	model.ack_or_error = format_ack(row.correlated_ack)
	model.extra_notes = NO_DETAIL if row.summary_text.is_empty() else row.summary_text
	return model


## The System model shown for a row of an unknown kind.
static func unknown_row(row: RowProjection.Row) -> SystemInspection:
	var model := SystemInspection.new()
	model.title = UNKNOWN_ROW_TITLE
	model.hint = row.summary_text if row != null else ""
	model.extra_notes = NO_DETAIL
	return model


## The Raw JSON section text of [param env]: the pretty-printed frame, or [code]"—"[/code] when there is none.
static func raw_json_text(env: Dictionary) -> String:
	var json := Util.payload_json(env, true)
	return Util.DASH if json.is_empty() else json


## The send form of an envelope: [code]inbound[/code], [code]typed[/code], [code]voice[/code], [code]resume[/code],
## [code]params[/code], [code]injected[/code], else the label.
static func classify_form(env: Dictionary) -> String:
	if int(env.get("direction", 0)) != Util.DIRECTION_OUTBOUND:
		return "inbound"
	if Util.is_request(env, Util.body(&"SendMessageRequest")):
		return "typed"
	if Util.is_request(env, Util.body(&"BeginUtteranceRequest")):
		return "voice"
	if Util.is_request(env, Util.body(&"ResumeAgentRequest")):
		return "resume"
	if Util.is_request(env, Util.body(&"ChangeAgentParamRequest")):
		return "params"
	if Util.is_request(env, Util.body(&"AppendInteractionsRequest")):
		return "injected"
	return Util.label_of(env)


## The exact payload summary of an envelope (spec 06 1.7, Sent).
static func exact_payload(env: Dictionary) -> String:
	var text := str(env.get("text", ""))
	var message := str(env.get("message", ""))
	var node_name := str(env.get("node_name", ""))
	if int(env.get("direction", 0)) != Util.DIRECTION_OUTBOUND:
		return Util.first_text([text, message, Util.label_of(env)])
	if Util.is_request(env, Util.body(&"SendMessageRequest")) or Util.is_request(env, Util.body(&"ResumeAgentRequest")):
		return text
	if Util.is_request(env, Util.body(&"ChangeAgentParamRequest")):
		return text if node_name.is_empty() else "%s: %s" % [node_name, text]
	if Util.is_request(env, Util.body(&"BeginUtteranceRequest")):
		return "auto_finish=%s, max_ms=%d" % [Util.cs_bool(bool(env.get("flag", false))), int(env.get("code", 0))]
	if Util.is_request(env, Util.body(&"CreateAgentRequest")):
		var diagnostics := Util.cs_bool(bool(env.get("enable_diagnostics", false)))
		var model := str(env.get("graph_default_model_name", ""))
		if model.is_empty():
			return "diagnostics=%s" % diagnostics
		return "%s (diagnostics=%s)" % [model, diagnostics]
	if Util.is_request(env, Util.body(&"UpdateAgentVariablesRequest")):
		return "%d variable update(s)" % int(env.get("variable_update_count", 0))
	if Util.is_request(env, Util.body(&"AppendInteractionsRequest")):
		return "%d interaction(s)" % int(env.get("dialog_interaction_count", 0))
	if Util.is_request(env, Util.body(&"CancelRequest")):
		return "mode=%d" % int(env.get("turn_status", 0))
	return Util.first_text([text, message, node_name, Util.label_of(env)])


## The deferred-variables summary: [code]"None"[/code], or one line per batch
## [code]"UpdateAgentVariables — <summary> (carrier req N)"[/code].
static func summarize_deferred(deferred: Array) -> String:
	if deferred.is_empty():
		return NO_DEFERRED
	var lines := PackedStringArray()
	for item: Variant in deferred:
		var batch: Dictionary = item
		var summary := str(batch.get("payload_summary", ""))
		if summary.is_empty():
			summary = "%d update(s)" % int(batch.get("variable_update_count", 0))
		lines.append("UpdateAgentVariables — %s (carrier req %d)" % [summary, int(batch.get("carrier_request_id", 0))])
	return "\n".join(lines)


## An ack as text: [code]"—"[/code] for none, [code]"Error: <message>"[/code] for an error, else its label.
static func format_ack(ack: Dictionary) -> String:
	if ack.is_empty():
		return Util.DASH
	if bool(ack.get("is_error", false)):
		return "Error: %s" % Util.first_text([ack.get("message", ""), ack.get("text", ""), Util.label_of(ack)])
	return Util.label_of(ack)


## The hint line: [code]"req N"[/code] (when set), [code]"agent N"[/code] (when set) and the local time, joined by
## [code]" · "[/code].
static func format_hint(request_id: int, agent_id: int, wall_time_unix: float) -> String:
	var parts := PackedStringArray()
	if request_id != 0:
		parts.append("req %d" % request_id)
	if agent_id != 0:
		parts.append("agent %d" % agent_id)
	parts.append(Util.format_local_time(wall_time_unix))
	return " · ".join(parts)


# ---------------------------------------------------------------------------
# Turn (Received rows)
# ---------------------------------------------------------------------------

## The answer, status and timing of turn [param turn] gathered from [param journal]: [code]{answer_text,
## turn_status (wire TurnStatus), error_text, raw_debug, tokens, duration_ms, ttft_ms, has_turn_complete,
## has_send_error}[/code]. AnswerText with [code]flag[/code] (is_delta) appends, without it replaces.
static func gather_turn(journal: Array, turn: String) -> Dictionary:
	var answer := ""
	var turn_complete := {}
	var send_error := {}
	var answer_body := Util.body(&"AnswerText")
	var complete_body := Util.body(&"TurnComplete")
	var send_body := Util.body(&"SendMessageRequest")
	for item: Variant in journal:
		var env: Dictionary = item
		if str(env.get("turn", "")) != turn:
			continue
		if Util.is_push(env, answer_body):
			if bool(env.get("flag", false)):
				answer += str(env.get("text", ""))
			else:
				answer = str(env.get("text", ""))
		elif Util.is_push(env, complete_body):
			turn_complete = env
		elif Util.is_reply_to(env, send_body, false):
			send_error = env
	var result := {
		"answer_text": answer,
		"turn_status": Util.TURN_STATUS_SUCCESS,
		"error_text": "",
		"raw_debug": "",
		"tokens": 0,
		"duration_ms": 0,
		"ttft_ms": 0,
		"has_turn_complete": not turn_complete.is_empty(),
		"has_send_error": not send_error.is_empty(),
	}
	if not send_error.is_empty():
		result["turn_status"] = Util.TURN_STATUS_ERROR
		result["error_text"] = Util.first_text([send_error.get("message", ""), send_error.get("text", ""), "SendErr"])
	elif not turn_complete.is_empty():
		result["turn_status"] = int(turn_complete.get("turn_status", 0))
		var raw := Util.first_text([turn_complete.get("text", ""), turn_complete.get("message", "")])
		result["raw_debug"] = raw
		result["tokens"] = int(turn_complete.get("tokens_generated", 0))
		var debug: Variant = parse_debug_json(raw)
		if debug is Dictionary:
			var duration: Variant = (debug as Dictionary).get("duration_s")
			if duration is float or duration is int:
				result["duration_ms"] = int(float(duration) * 1000.0)
			var ttft: Variant = (debug as Dictionary).get("time_to_first_token_ms")
			if ttft is float or ttft is int:
				result["ttft_ms"] = int(float(ttft))
	return result


## Everything the Turn Inspector needs for [param row], as data:
## [br]- [code]kind[/code] [code]"empty"[/code] (no row): [code]{kind, hint}[/code] for [code]empty(hint)[/code].
## [br]- [code]kind[/code] [code]"row"[/code] (not a Received row, or no turn): [code]{kind, turn_key (event id),
## hint, answer_text, absence_reason (Unavailable)}[/code].
## [br]- [code]kind[/code] [code]"turn"[/code]: the [code]from_chat_turn[/code] arguments [code]{turn_key, hint,
## answer_text, status (TerminalStatus), error_text, route, duration_ms, ttft_ms, debug_info, raw_text}[/code] plus
## [code]tokens[/code] and [code]created_before_diagnostics_capture[/code] (from the agent descriptor).
static func turn_request(row: RowProjection.Row, journal: Array, descriptors: Registry) -> Dictionary:
	if row == null:
		return {"kind": "empty", "hint": NO_SELECTION_HINT}
	if row.kind != RowProjection.RowKind.RECEIVED or not row.has_turn():
		return {
			"kind": "row",
			"turn_key": str(row.event_id),
			"hint": row.summary_text,
			"answer_text": row.summary_text,
			"absence_reason": ABSENCE_UNAVAILABLE,
		}
	var gathered := gather_turn(journal, row.turn)
	var parts := Util.parse_turn_id(row.turn)
	var turn_key := Util.turn_display_key(row.turn)
	var hint := turn_key
	if row.agent_id != 0:
		hint = "agent %d · req %d" % [row.agent_id, int(parts["request_id"])]
	var debug: Variant = parse_debug_json(str(gathered["raw_debug"]))
	var created_before := false
	if descriptors != null:
		var descriptor := descriptors.try_get(row.agent_id)
		created_before = descriptor != null and descriptor.created_before_diagnostics_capture
	return {
		"kind": "turn",
		"turn_key": turn_key,
		"hint": hint,
		"answer_text": str(gathered["answer_text"]),
		"status": terminal_status(int(gathered["turn_status"])),
		"error_text": str(gathered["error_text"]),
		"route": extract_route(debug),
		"duration_ms": int(gathered["duration_ms"]),
		"ttft_ms": int(gathered["ttft_ms"]),
		"debug_info": debug,
		"raw_text": str(gathered["raw_debug"]),
		"tokens": int(gathered["tokens"]),
		"created_before_diagnostics_capture": created_before,
	}


## The Turn Inspector model of [param row] built by [param factory] (see the class description), or null when
## [param factory] is null. Applies the CreatedBeforeDiagnosticsCapture absence override of spec 06 1.7.
static func build_turn(row: RowProjection.Row, journal: Array, descriptors: Registry, factory: Object) -> Object:
	if factory == null:
		return null
	var request := turn_request(row, journal, descriptors)
	match str(request["kind"]):
		"empty":
			return factory.call(&"empty", request["hint"])
		"row":
			var inspection: Object = factory.call(&"empty", request["hint"])
			if inspection != null:
				inspection.set(&"turn_key", request["turn_key"])
				inspection.set(&"hint", request["hint"])
				inspection.set(&"answer_text", request["answer_text"])
				inspection.set(&"absence_reason", request["absence_reason"])
			return inspection
	var turn: Object = factory.call(&"from_chat_turn", request["turn_key"], request["hint"], request["answer_text"],
		request["status"], request["error_text"], request["route"], request["duration_ms"], request["ttft_ms"],
		request["debug_info"], request["raw_text"])
	if turn != null:
		var absence := int(turn.get(&"absence_reason"))
		turn.set(&"absence_reason", absence_with_override(absence, bool(request["created_before_diagnostics_capture"])))
	return turn


## [param absence] after the agent rule: an Empty or Unavailable absence becomes CreatedBeforeDiagnosticsCapture
## when the agent existed before capture began.
static func absence_with_override(absence: int, created_before_diagnostics_capture: bool) -> int:
	if created_before_diagnostics_capture and (absence == ABSENCE_EMPTY or absence == ABSENCE_UNAVAILABLE):
		return ABSENCE_CREATED_BEFORE_DIAGNOSTICS_CAPTURE
	return absence


## Wire TurnStatus to the Turn Inspector's TerminalStatus: Cancelled and Error map 1:1, everything else Success.
static func terminal_status(wire_status: int) -> int:
	match wire_status:
		Util.TURN_STATUS_CANCELLED:
			return TERMINAL_CANCELLED
		Util.TURN_STATUS_ERROR:
			return TERMINAL_ERROR
	return TERMINAL_SUCCESS


## The parsed debug_info JSON of [param raw], or null when empty or malformed.
static func parse_debug_json(raw: String) -> Variant:
	if raw.is_empty():
		return null
	var json := JSON.new()
	if json.parse(raw) != OK:
		return null
	return json.data


## The route of a debug_info object: one [code]{name, type, exit, ms}[/code] per [code]nodes[i][/code]
## ([code]ms = int(duration_s * 1000)[/code]). Empty for anything else.
static func extract_route(debug: Variant) -> Array:
	var route := []
	if not (debug is Dictionary):
		return route
	var nodes: Variant = (debug as Dictionary).get("nodes")
	if not (nodes is Array):
		return route
	for item: Variant in nodes:
		var node: Dictionary = item if item is Dictionary else {}
		var duration: Variant = node.get("duration_s", 0.0)
		route.append({
			"name": _json_text(node.get("name")),
			"type": _json_text(node.get("_type")),
			"exit": _json_text(node.get("exit_route")),
			"ms": int(float(duration) * 1000.0) if (duration is float or duration is int) else 0,
		})
	return route


# ---------------------------------------------------------------------------
# Agent list
# ---------------------------------------------------------------------------

## The All-Agents timeline gutter label: the descriptor label, else [code]"Agent <id>"[/code].
static func agent_gutter_label(agent_id: int, descriptors: Registry) -> String:
	if descriptors != null:
		var descriptor := descriptors.try_get(agent_id)
		if descriptor != null and not descriptor.label.is_empty():
			return descriptor.label
	return Registry.default_label(agent_id)


## The dim status line under an agent: [code]"creating…"[/code] while pending, else the turn count,
## [code]"destroyed"[/code] and [code]"limited diag"[/code] joined by [code]" · "[/code].
static func agent_list_status(completed_turns: int, destroyed: bool, limited_diagnostics: bool, pending: bool) -> String:
	if pending:
		return "creating…"
	var parts := PackedStringArray([_turn_count_text(completed_turns)])
	if destroyed:
		parts.append("destroyed")
	if limited_diagnostics:
		parts.append("limited diag")
	return " · ".join(parts)


## The dim status line under All Agents: [code]"no agents"[/code], [code]"1 agent"[/code] or [code]"N agents"[/code],
## plus [code]" · <turns>"[/code] when turns were completed.
static func all_agents_status(agent_count: int, completed_turns: int) -> String:
	if agent_count <= 0:
		return "no agents"
	var agents := "1 agent" if agent_count == 1 else "%d agents" % agent_count
	if completed_turns <= 0:
		return agents
	return "%s · %s" % [agents, _turn_count_text(completed_turns)]


## The agent list of [param store] (an Agent Log store): first All Agents, then the agents by id, each
## [code]{is_all_agents, agent_id, title, status, pending}[/code].
static func agent_list_entries(store: Object) -> Array:
	var descriptors: Registry = store.get(&"descriptors")
	var ids := descriptors.ids_sorted()
	var entries := [{
		"is_all_agents": true,
		"agent_id": 0,
		"title": ALL_AGENTS_TITLE,
		"status": all_agents_status(ids.size(), int(store.call(&"get_total_completed_turn_count"))),
		"pending": false,
	}]
	for id: int in ids:
		var descriptor := descriptors.try_get(id)
		if descriptor == null:
			continue
		var title := Registry.default_label(id) if descriptor.label.is_empty() else descriptor.label
		var pending := Registry.is_pending_label(title)
		entries.append({
			"is_all_agents": false,
			"agent_id": id,
			"title": title,
			"status": agent_list_status(int(store.call(&"get_completed_turn_count", id)), descriptor.destroyed,
				descriptor.created_before_diagnostics_capture, pending),
			"pending": pending,
		})
	return entries


static func _turn_count_text(completed_turns: int) -> String:
	if completed_turns <= 0:
		return "no turns"
	return "1 turn" if completed_turns == 1 else "%d turns" % completed_turns


static func _sent_extra_notes(row: RowProjection.Row) -> String:
	var notes := PackedStringArray()
	if not row.deferred_variables_ack.is_empty():
		notes.append("Deferred vars: %s" % format_ack(row.deferred_variables_ack))
	if not row.correlated_ack.is_empty():
		notes.append(format_ack(row.correlated_ack))
	return " · ".join(notes) if not notes.is_empty() else NO_DETAIL


static func _system_target(env: Dictionary) -> String:
	var node_name := str(env.get("node_name", ""))
	if not node_name.is_empty():
		return node_name
	var agent_id := int(env.get("agent_id", 0))
	if agent_id != 0:
		return "agent %d" % agent_id
	if Util.is_request(env, Util.body(&"UpdateAgentVariablesRequest")):
		return "variables"
	return Util.label_of(env)


static func _system_before(env: Dictionary) -> String:
	if Util.is_request(env, Util.body(&"ChangeAgentParamRequest")):
		return Util.first_text([env.get("node_name", ""), Util.DASH])
	return Util.DASH


static func _system_after(env: Dictionary) -> String:
	var text := str(env.get("text", ""))
	var message := str(env.get("message", ""))
	if int(env.get("direction", 0)) == Util.DIRECTION_OUTBOUND:
		if Util.is_request(env, Util.body(&"ChangeAgentParamRequest")):
			return Util.first_text([text, Util.DASH])
		if Util.is_request(env, Util.body(&"UpdateAgentVariablesRequest")):
			return "%d update(s)" % int(env.get("variable_update_count", 0))
		if Util.is_request(env, Util.body(&"CreateAgentRequest")):
			return Util.first_text([env.get("graph_default_model_name", ""), Util.DASH])
		return Util.first_text([text, message, Util.DASH])
	if Util.is_push(env, Util.body(&"NodeEvent")):
		return Util.first_text([message, text, Util.DASH])
	return Util.first_text([text, message, Util.DASH])


static func _json_text(value: Variant) -> String:
	if value == null:
		return ""
	if value is String:
		return value
	return str(value)
