# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Turns the observation journal into timeline rows (spec 06 1.5).
##
## A port of Unity [code]AgentLogProjection[/code]. [method project] walks the journal once and builds one
## [Row] per shown envelope: it applies the scope filter (curated or raw), folds correlated replies onto their
## request row as its ack, folds deferred UpdateAgentVariables batches onto their carrier command, merges
## consecutive AnswerText tokens of one stream ([member Filter.coalesce_answer_text]), applies the agent filter and
## marks the first row of each turn. Row kind, gutter glyph and summary text follow the spec tables verbatim.
## [br][br]
## Rows never copy envelopes: [member Row.source], [member Row.correlated_ack] and the deferred batches point at
## the journal's dictionaries (read them, do not change them).

const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")

## Row kinds of the timeline.
enum RowKind {
	SENT, ## Outbound turn input (typed, voice, resume, params) or a voice-final transcript.
	RECEIVED, ## Turn output (AnswerText, TurnComplete, TTS frames, failed send).
	SYSTEM, ## Everything else.
	CAPTURE_GAP, ## A capture-gap marker.
}

## Unity names of [enum RowKind], by value.
const ROW_KIND_NAMES: PackedStringArray = ["Sent", "Received", "System", "CaptureGap"]
## Summary of a capture-gap row.
const GAP_SUMMARY := "Capture paused — observations may be missing."
## Gutter glyph of a Sent row.
const GUTTER_SENT := "→"
## Gutter glyph of a Received row.
const GUTTER_RECEIVED := "←"
## Gutter glyph of System and capture-gap rows.
const GUTTER_OTHER := "·"


## One timeline row (Unity [code]AgentLogRow[/code]).
class Row:
	extends RefCounted
	## Journal event id of [member source] (the selection key).
	var event_id: int = 0
	## A [enum RowKind] value.
	var kind: int = RowKind.SYSTEM
	## Turn id of the row ([code]""[/code] = none).
	var turn: String = ""
	## Agent id of the row (0 = none).
	var agent_id: int = 0
	## Wall time of the row's first envelope (Unix seconds, 0 = unknown).
	var wall_time_unix: float = 0.0
	## Marker column glyph.
	var gutter_marker: String = ""
	## Summary column text.
	var summary_text: String = ""
	## True for the first row seen of its turn (draws the separator).
	var is_first_row_of_turn: bool = false
	## True when the row ends a turn (TurnComplete or failed send).
	var is_turn_terminal: bool = false
	## The journal envelope (the latest one of a coalesced AnswerText run).
	var source: Dictionary = {}
	## The scoped ack folded onto an outbound request row; empty when none.
	var correlated_ack: Dictionary = {}
	## Deferred UpdateAgentVariables batches carried by this command (journal order).
	var deferred_variable_updates: Array = []
	## Ack of the first deferred batch; empty when none.
	var deferred_variables_ack: Dictionary = {}
	## True in All-Agents mode: the agent column shows the agent label.
	var show_agent_identity_in_gutter: bool = false
	## True for a turn header with at least one body row.
	var can_collapse_turn: bool = false
	## True when the turn's body rows are hidden.
	var is_turn_collapsed: bool = false
	## Body rows hidden while collapsed (the header not counted).
	var hidden_body_count: int = 0

	## True when the row belongs to a turn.
	func has_turn() -> bool:
		return not turn.is_empty()

	## A copy of this row (envelope references shared).
	func clone() -> Row:
		var copy := Row.new()
		copy.event_id = event_id
		copy.kind = kind
		copy.turn = turn
		copy.agent_id = agent_id
		copy.wall_time_unix = wall_time_unix
		copy.gutter_marker = gutter_marker
		copy.summary_text = summary_text
		copy.is_first_row_of_turn = is_first_row_of_turn
		copy.is_turn_terminal = is_turn_terminal
		copy.source = source
		copy.correlated_ack = correlated_ack
		copy.deferred_variable_updates = deferred_variable_updates
		copy.deferred_variables_ack = deferred_variables_ack
		copy.show_agent_identity_in_gutter = show_agent_identity_in_gutter
		copy.can_collapse_turn = can_collapse_turn
		copy.is_turn_collapsed = is_turn_collapsed
		copy.hidden_body_count = hidden_body_count
		return copy


## What the timeline shows (Unity [code]AgentLogFilter[/code]).
class Filter:
	extends RefCounted
	## Raw mode shows all three scopes; curated mode only agent traffic.
	var raw_mode: bool = false
	## Show only this agent (-1 = no single-agent filter, the C# null).
	var single_agent_id: int = -1
	## All-Agents mode (passes every agent and shows the agent column).
	var all_agents: bool = false
	## Merge consecutive AnswerText observations of one turn into one row; any other row breaks the run.
	var coalesce_answer_text: bool = true


## The rows of [param journal] (envelopes in journal order) under [param filter] (null = defaults).
static func project(journal: Array, filter: Filter = null) -> Array[Row]:
	if filter == null:
		filter = Filter.new()
	var rows: Array[Row] = []
	var ack_by_request := _build_ack_index(journal)
	var originating := _build_originating_index(journal)
	var deferred := _build_deferred_index(journal)
	for item: Variant in journal:
		var env: Dictionary = item
		if not _passes_scope(env, filter):
			continue
		if _should_skip(env, originating):
			continue
		if filter.coalesce_answer_text and _try_coalesce_answer_text(rows, env, filter):
			continue
		var row := build_row(env, filter)
		if row == null:
			continue
		_try_join_ack(row, env, ack_by_request)
		_try_attach_deferred(row, env, deferred, ack_by_request)
		rows.append(row)
	_mark_first_rows_of_turn(rows)
	return rows


## The row of one envelope, or null when the agent filter rejects it. No ack or deferred batches are joined.
static func build_row(env: Dictionary, filter: Filter) -> Row:
	if not _passes_agent_filter(env, filter):
		return null
	var row := Row.new()
	row.event_id = int(env.get("event_id", 0))
	row.wall_time_unix = float(env.get("wall_time_unix", 0.0))
	row.source = env
	row.show_agent_identity_in_gutter = filter.all_agents
	if bool(env.get("is_capture_gap", false)):
		row.kind = RowKind.CAPTURE_GAP
		row.gutter_marker = GUTTER_OTHER
		row.summary_text = GAP_SUMMARY
		return row
	row.kind = classify_kind(env)
	row.turn = str(env.get("turn", ""))
	row.agent_id = int(env.get("agent_id", 0))
	row.gutter_marker = gutter_for(env, row.kind)
	row.summary_text = summarize(env)
	row.is_turn_terminal = Util.is_turn_terminal(env)
	return row


## The [enum RowKind] of a non-gap envelope.
static func classify_kind(env: Dictionary) -> int:
	if is_voice_sent_final_transcript(env):
		return RowKind.SENT
	if Util.is_request(env, Util.body(&"SendMessageRequest")) \
			or Util.is_request(env, Util.body(&"ResumeAgentRequest")) \
			or Util.is_request(env, Util.body(&"ChangeAgentParamRequest")) \
			or Util.is_request(env, Util.body(&"BeginUtteranceRequest")):
		return RowKind.SENT
	if Util.is_push(env, Util.body(&"AnswerText")) \
			or Util.is_push(env, Util.body(&"TurnComplete")) \
			or Util.is_reply_to(env, Util.body(&"SendMessageRequest"), false) \
			or Util.is_push(env, Util.body(&"TtsAudioFormatFrame")) \
			or Util.is_push(env, Util.body(&"TtsAudioFrame")) \
			or Util.is_push(env, Util.body(&"TtsVisemeFrame")):
		return RowKind.RECEIVED
	return RowKind.SYSTEM


## True for the final transcript of a voice utterance that was sent as a turn (it has a carrier request).
static func is_voice_sent_final_transcript(env: Dictionary) -> bool:
	return Util.is_push(env, Util.body(&"WireTranscriptUpdate")) \
		and int(env.get("transcript_kind", 0)) == Util.TRANSCRIPT_UTTERANCE_FINAL \
		and int(env.get("carrier_request_id", 0)) != 0


## The marker glyph of an envelope of kind [param kind].
static func gutter_for(env: Dictionary, kind: int) -> String:
	if is_voice_sent_final_transcript(env):
		return Util.ICON_VOICE_INPUT
	match kind:
		RowKind.SENT:
			return GUTTER_SENT
		RowKind.RECEIVED:
			return GUTTER_RECEIVED
	return GUTTER_OTHER


## The summary text of a non-gap envelope (spec 06 1.5 table, first match).
static func summarize(env: Dictionary) -> String:
	var text := str(env.get("text", ""))
	var node_name := str(env.get("node_name", ""))
	if is_voice_sent_final_transcript(env):
		return "Voice sent" if text.is_empty() else text
	if int(env.get("direction", 0)) == Util.DIRECTION_OUTBOUND and not bool(env.get("is_capture_gap", false)):
		if Util.is_request(env, Util.body(&"SendMessageRequest")):
			return "SendMessage" if text.is_empty() else "Send: %s" % text
		if Util.is_request(env, Util.body(&"ResumeAgentRequest")):
			return "Resume" if text.is_empty() else "Resume: %s" % text
		if Util.is_request(env, Util.body(&"ChangeAgentParamRequest")):
			var change_label := Util.frame_label(env)
			if not change_label.is_empty():
				return change_label
			return "ChangeParams" if node_name.is_empty() else "ChangeParams: %s" % node_name
		if Util.is_request(env, Util.body(&"BeginUtteranceRequest")):
			return "BeginUtterance"
		if Util.is_request(env, Util.body(&"CreateAgentRequest")):
			var model := str(env.get("graph_default_model_name", ""))
			return "CreateAgent" if model.is_empty() else "CreateAgent (%s)" % model
		if Util.is_request(env, Util.body(&"DestroyAgentRequest")):
			return "DestroyAgent"
		if Util.is_request(env, Util.body(&"CancelRequest")):
			return "Cancel"
		if Util.is_request(env, Util.body(&"UpdateAgentVariablesRequest")):
			var payload := str(env.get("payload_summary", ""))
			if payload.is_empty():
				return "UpdateVariables (%d)" % int(env.get("variable_update_count", 0))
			return "UpdateVariables (%s)" % payload
		return Util.first_text([Util.frame_label(env), Util.label_of(env)])
	if Util.is_push(env, Util.body(&"AnswerText")):
		return "AnswerText" if text.is_empty() else text
	if Util.is_push(env, Util.body(&"TurnComplete")):
		return "TurnComplete"
	if Util.is_reply_to(env, Util.body(&"SendMessageRequest"), false):
		var message := str(env.get("message", ""))
		return "SendErr" if message.is_empty() else message
	if Util.is_push(env, Util.body(&"TtsAudioFormatFrame")):
		return "TTS format" if node_name.is_empty() else "TTS format (%s)" % node_name
	if Util.is_push(env, Util.body(&"TtsAudioFrame")):
		return "TTS audio" if node_name.is_empty() else "TTS audio (%s)" % node_name
	if Util.is_push(env, Util.body(&"TtsVisemeFrame")):
		return "TTS visemes" if node_name.is_empty() else "TTS visemes (%s)" % node_name
	if Util.is_push(env, Util.body(&"NodeEvent")):
		return "NodeEvent" if node_name.is_empty() else "NodeEvent: %s" % node_name
	return Util.first_text([Util.frame_label(env), Util.label_of(env)])


## True for an inbound reply to a scoped-ack request (it folds onto the request row).
static func is_correlated_reply(env: Dictionary) -> bool:
	if int(env.get("direction", 0)) != Util.DIRECTION_INBOUND or int(env.get("request_id", 0)) == 0:
		return false
	if int(env.get("connection", 0)) != Util.CONNECTION_NONE:
		return false
	return Util.is_scoped_ack(int(env.get("request_body", 0)))


## True for an outbound command that can carry deferred variable batches: SendMessage or a scoped-ack request.
static func is_carrier_command(env: Dictionary) -> bool:
	if int(env.get("direction", 0)) != Util.DIRECTION_OUTBOUND:
		return false
	if Util.is_request(env, Util.body(&"SendMessageRequest")):
		return true
	return Util.is_scoped_ack(int(env.get("body", 0)))


static func _try_coalesce_answer_text(rows: Array[Row], env: Dictionary, filter: Filter) -> bool:
	var answer := Util.body(&"AnswerText")
	if bool(env.get("is_capture_gap", false)) or not Util.is_push(env, answer):
		return false
	if rows.is_empty():
		return false
	var last: Row = rows[rows.size() - 1]
	if last == null or last.source.is_empty() or last.kind != RowKind.RECEIVED:
		return false
	if not Util.is_push(last.source, answer):
		return false
	if not _same_answer_stream(last, env):
		return false
	last.summary_text = _accumulate_answer_text(last.summary_text, env)
	last.source = env  # keep the latest payload (status / final flags) on the row
	last.is_turn_terminal = Util.is_turn_terminal(env)
	last.show_agent_identity_in_gutter = filter.all_agents
	return true


static func _same_answer_stream(last: Row, env: Dictionary) -> bool:
	if last.agent_id != int(env.get("agent_id", 0)):
		return false
	var turn := str(env.get("turn", ""))
	if last.has_turn() and not turn.is_empty():
		return last.turn == turn
	return int(last.source.get("connection_epoch", 0)) == int(env.get("connection_epoch", 0)) \
		and int(last.source.get("request_id", 0)) == int(env.get("request_id", 0))


static func _accumulate_answer_text(existing: String, env: Dictionary) -> String:
	var chunk := str(env.get("text", ""))
	# flag = is_delta.
	if bool(env.get("flag", false)):
		return existing + chunk
	if chunk.is_empty():
		return existing if not existing.is_empty() else "AnswerText"
	return chunk


static func _build_ack_index(journal: Array) -> Dictionary:
	var map := {}
	for item: Variant in journal:
		var env: Dictionary = item
		if is_correlated_reply(env):
			map[_key(int(env["connection_epoch"]), int(env["request_id"]))] = env
	return map


static func _build_originating_index(journal: Array) -> Dictionary:
	var requests := {}
	for item: Variant in journal:
		var env: Dictionary = item
		if int(env.get("direction", 0)) != Util.DIRECTION_OUTBOUND or int(env.get("request_id", 0)) == 0 \
				or bool(env.get("is_capture_gap", false)):
			continue
		requests[_key(int(env["connection_epoch"]), int(env["request_id"]))] = true
	return requests


static func _build_deferred_index(journal: Array) -> Dictionary:
	var map := {}
	var update := Util.body(&"UpdateAgentVariablesRequest")
	for item: Variant in journal:
		var env: Dictionary = item
		if not Util.is_request(env, update) or int(env.get("carrier_request_id", 0)) == 0:
			continue
		var key := _key(int(env["connection_epoch"]), int(env["carrier_request_id"]))
		if not map.has(key):
			map[key] = []
		(map[key] as Array).append(env)
	return map


static func _passes_scope(env: Dictionary, filter: Filter) -> bool:
	if bool(env.get("is_capture_gap", false)):
		return true
	var scope := int(env.get("scope", 0))
	if filter.raw_mode:
		return scope == Util.SCOPE_CURATED_AGENT or scope == Util.SCOPE_RAW_SESSION or scope == Util.SCOPE_METADATA_ONLY
	return scope == Util.SCOPE_CURATED_AGENT


static func _passes_agent_filter(env: Dictionary, filter: Filter) -> bool:
	if filter.all_agents:
		return true
	if filter.single_agent_id >= 0:
		return int(env.get("agent_id", 0)) == filter.single_agent_id
	return true


static func _should_skip(env: Dictionary, originating: Dictionary) -> bool:
	if bool(env.get("is_capture_gap", false)):
		return false
	if int(env.get("direction", 0)) == Util.DIRECTION_OUTBOUND:
		return Util.is_request(env, Util.body(&"UpdateAgentVariablesRequest")) and int(env.get("carrier_request_id", 0)) != 0
	if is_correlated_reply(env):
		return originating.has(_key(int(env["connection_epoch"]), int(env["request_id"])))
	return false


static func _try_join_ack(row: Row, env: Dictionary, ack_by_request: Dictionary) -> void:
	if int(env.get("direction", 0)) != Util.DIRECTION_OUTBOUND or int(env.get("request_id", 0)) == 0 \
			or bool(env.get("is_capture_gap", false)):
		return
	var ack: Variant = ack_by_request.get(_key(int(env["connection_epoch"]), int(env["request_id"])))
	if ack != null:
		row.correlated_ack = ack


static func _try_attach_deferred(row: Row, env: Dictionary, deferred: Dictionary, ack_by_request: Dictionary) -> void:
	if int(env.get("direction", 0)) != Util.DIRECTION_OUTBOUND or int(env.get("request_id", 0)) == 0 \
			or bool(env.get("is_capture_gap", false)):
		return
	if not is_carrier_command(env):
		return
	var updates: Variant = deferred.get(_key(int(env["connection_epoch"]), int(env["request_id"])))
	if updates == null or (updates as Array).is_empty():
		return
	row.deferred_variable_updates = updates
	# Unreal parity: only the first deferred batch's ack is joined.
	var first: Dictionary = (updates as Array)[0]
	if int(first.get("request_id", 0)) != 0:
		var first_ack: Variant = ack_by_request.get(_key(int(first["connection_epoch"]), int(first["request_id"])))
		if first_ack != null:
			row.deferred_variables_ack = first_ack


static func _mark_first_rows_of_turn(rows: Array[Row]) -> void:
	var seen := {}
	for row: Row in rows:
		if not row.has_turn():
			continue
		if not seen.has(row.turn):
			seen[row.turn] = true
			row.is_first_row_of_turn = true


static func _key(a: int, b: int) -> String:
	return "%d:%d" % [a, b]
