# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Envelope helpers shared by the Agent Log core: keys, predicates, labels, turn ids and text formats.
##
## An observation envelope is the Dictionary that [code]TryllObservationHub[/code] emits (master design 4.12,
## spec 06 1.2.3). [method normalize] gives a private copy that has every key with the right type, so the
## rest of the core can read keys directly. The Agent Log store adds two keys: [code]turn[/code] (the turn id
## of spec 06 1.2.2, [code]""[/code] = none) and [code]source[/code] ([code]"editor"[/code] or
## [code]"game:<session>:<run>"[/code], [code]""[/code] for store-level markers).
## [br][br]
## [code]MessageBody[/code] values are never hard-coded: [method body] resolves a union member name through
## [code]TryllAgentLog.message_body_value[/code] once and caches it, and [method descriptor] caches
## [code]TryllAgentLog.message_descriptor[/code].
## [br][br]
## C# [code]??[/code] chains of the Unity code become [method first_text]: in envelope dictionaries every
## string key is present, and an empty string stands for the C# [code]null[/code].

const UiContract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## [code]direction[/code]: client to server.
const DIRECTION_OUTBOUND := 0
## [code]direction[/code]: server to client (and local events).
const DIRECTION_INBOUND := 1

## [code]scope[/code]: agent traffic shown in curated mode.
const SCOPE_CURATED_AGENT := 0
## [code]scope[/code]: session traffic shown in raw mode only.
const SCOPE_RAW_SESSION := 1
## [code]scope[/code]: audio buffers and throttle, raw mode only.
const SCOPE_METADATA_ONLY := 2

## [code]connection[/code]: not a connection event.
const CONNECTION_NONE := 0
## [code]connection[/code]: the connection opened.
const CONNECTION_CONNECTED := 1
## [code]connection[/code]: a connect attempt failed.
const CONNECTION_CONNECT_FAILED := 2
## [code]connection[/code]: the connection dropped.
const CONNECTION_DISCONNECTED := 3
## Enum names of [code]connection[/code] (Unity [code]TryllConnectionObservation[/code]), used by [method label_of].
const CONNECTION_NAMES: PackedStringArray = ["None", "Connected", "ConnectFailed", "Disconnected"]

## Wire [code]TranscriptUpdateKind.UtteranceFinal[/code].
const TRANSCRIPT_UTTERANCE_FINAL := 3
## Wire [code]TurnStatus.Success[/code].
const TURN_STATUS_SUCCESS := 0
## Wire [code]TurnStatus.Error[/code].
const TURN_STATUS_ERROR := 1
## Wire [code]TurnStatus.Cancelled[/code].
const TURN_STATUS_CANCELLED := 2

## Source id of the editor client's hub.
const SOURCE_EDITOR := "editor"
## Prefix of the source id of a running game ([code]game:<session_id>:<run>[/code]).
const GAME_SOURCE_PREFIX := "game:"

## Gutter glyph of a voice-final transcript row ([code]editor_ui.json[/code] icon [code]voice_input[/code], Unity glyph).
const ICON_VOICE_INPUT := UiContract.ICON_VOICE_INPUT
## Text shown for a missing value.
const DASH := "—"
## Label prefix of an agent whose CreateAgent reply has not arrived yet.
const PENDING_LABEL_PREFIX := "Pending agent (req "

## String keys of an envelope (default [code]""[/code]).
const STRING_KEYS: PackedStringArray = [
	"body_name", "request_body_name", "text", "text2", "message", "node_name", "binary_kind",
	"graph_default_model_name", "payload_summary", "turn", "source",
]
## Integer keys of an envelope (default 0).
const INT_KEYS: PackedStringArray = [
	"event_id", "connection_epoch", "direction", "scope", "monotonic_usec", "body", "request_body", "connection",
	"request_id", "agent_id", "voice_input_id", "carrier_request_id", "turn_status", "tokens_generated", "code",
	"binary_byte_count", "sample_rate", "channels", "bits_per_sample", "remove_interaction_count",
	"variable_update_count", "dialog_interaction_count", "transcript_kind", "audio_ms_consumed",
]
## Boolean keys of an envelope (default false).
const BOOL_KEYS: PackedStringArray = [
	"is_error", "is_local", "flag", "flag2", "enable_diagnostics", "maintain_dialogue_history",
	"is_synthetic_marker", "is_capture_gap",
]
## Float keys of an envelope (default 0.0).
const FLOAT_KEYS: PackedStringArray = ["wall_time_unix", "throttle_level"]

static var _body_by_name: Dictionary = {}
static var _descriptor_by_body: Dictionary = {}
static var _name_by_body: Dictionary = {}


# ---------------------------------------------------------------------------
# MessageBody and descriptors
# ---------------------------------------------------------------------------

## The [code]MessageBody[/code] value of the union member [param member] ([code]"SendMessageRequest"[/code]),
## or -1 for an unknown name (reported once with [code]push_error[/code]).
static func body(member: StringName) -> int:
	var cached: Variant = _body_by_name.get(member)
	if cached != null:
		return cached
	var value := int(TryllAgentLog.message_body_value(String(member)))
	if value < 0:
		push_error("[Tryll] Agent Log: unknown MessageBody member '%s'." % member)
	_body_by_name[member] = value
	return value


## The generated message descriptor of [param body_value] (cached; empty for NONE or an unknown value).
static func descriptor(body_value: int) -> Dictionary:
	var cached: Variant = _descriptor_by_body.get(body_value)
	if cached != null:
		return cached
	var row: Dictionary = TryllAgentLog.message_descriptor(body_value) if body_value > 0 else {}
	_descriptor_by_body[body_value] = row
	return row


## True when [param body_value] is a unary agent- or voice-scoped request whose reply joins the request row.
static func is_scoped_ack(body_value: int) -> bool:
	return bool(descriptor(body_value).get("is_scoped_ack", false))


## True when [param body_value] is an agent request that opens its own turn ([code](turn: "standalone")[/code]).
static func is_standalone_turn_request(body_value: int) -> bool:
	return bool(descriptor(body_value).get("is_standalone_turn_request", false))


## The raw union member name of [param body_value] ([code]"NONE"[/code] for 0, [code]""[/code] when unknown).
static func body_enum_name(body_value: int) -> String:
	var cached: Variant = _name_by_body.get(body_value)
	if cached != null:
		return cached
	var text := String(TryllAgentLog.message_body_name(body_value))
	_name_by_body[body_value] = text
	return text


## Unity [code]TryllObservationLabels.Name[/code]: the descriptor name, else the enum name, [code]"NONE"[/code]
## for 0, else the number.
static func label_name(body_value: int) -> String:
	if body_value == 0:
		return "NONE"
	var name := str(descriptor(body_value).get("name", ""))
	if not name.is_empty():
		return name
	var enum_name := body_enum_name(body_value)
	return enum_name if not enum_name.is_empty() else str(body_value)


## Unity [code]TryllObservationLabels.Of[/code]: the connection enum name for a connection event, else
## [method label_name] of the body (or of the request body when the body is NONE).
static func label_of(env: Dictionary) -> String:
	if env.is_empty():
		return ""
	var connection := int(env.get("connection", 0))
	if connection != CONNECTION_NONE:
		return CONNECTION_NAMES[connection] if connection > 0 and connection < CONNECTION_NAMES.size() else str(connection)
	var body_value := int(env.get("body", 0))
	return label_name(body_value if body_value != 0 else int(env.get("request_body", 0)))


## The generated [code]log_label[/code] of the envelope's wire frame, or [code]""[/code] (the C# null) when the
## frame is empty or local.
static func frame_label(env: Dictionary) -> String:
	if bool(env.get("is_local", false)):
		return ""
	var frame: Variant = env.get("frame")
	if not (frame is PackedByteArray) or (frame as PackedByteArray).is_empty():
		return ""
	return String(TryllAgentLog.frame_label(frame))


## The frame as JSON in the export writer's format ([code]TryllAgentLog.frame_to_json[/code]); [code]""[/code] when
## the envelope has no frame (Unity [code]TryllAgentLogPayloadModel.WriteJson[/code]).
static func payload_json(env: Dictionary, indent: bool = true) -> String:
	var frame: Variant = env.get("frame")
	if not (frame is PackedByteArray) or (frame as PackedByteArray).is_empty():
		return ""
	var omitted: Variant = env.get("omitted", [])
	return String(TryllAgentLog.frame_to_json(frame, bool(env.get("is_local", false)), omitted if omitted is Array else [], indent))


# ---------------------------------------------------------------------------
# Envelopes
# ---------------------------------------------------------------------------

## A new envelope with every key at its default (body names [code]"NONE"[/code], empty frame and omitted list).
static func new_envelope() -> Dictionary:
	var env := {}
	for key: String in STRING_KEYS:
		env[key] = ""
	for key: String in INT_KEYS:
		env[key] = 0
	for key: String in BOOL_KEYS:
		env[key] = false
	for key: String in FLOAT_KEYS:
		env[key] = 0.0
	env["body_name"] = "NONE"
	env["request_body_name"] = "NONE"
	env["frame"] = PackedByteArray()
	env["omitted"] = []
	return env


## A shallow copy of [param env] with every envelope key present and typed (numbers from JSON or a debugger
## message become int / float, a missing key gets its default). Extra keys are kept. This is the C#
## [code]Clone()[/code] plus the type rules of master design 6.2.
static func normalize(env: Dictionary) -> Dictionary:
	var out := env.duplicate()
	for key: String in STRING_KEYS:
		var value: Variant = out.get(key)
		out[key] = "" if value == null else str(value)
	for key: String in INT_KEYS:
		out[key] = _to_int(out.get(key))
	for key: String in BOOL_KEYS:
		out[key] = _to_bool(out.get(key))
	for key: String in FLOAT_KEYS:
		var number: Variant = out.get(key)
		out[key] = float(number) if (number is float or number is int) else 0.0
	if str(out["body_name"]).is_empty():
		out["body_name"] = body_enum_name(int(out["body"])) if int(out["body"]) != 0 else "NONE"
	if str(out["request_body_name"]).is_empty():
		out["request_body_name"] = body_enum_name(int(out["request_body"])) if int(out["request_body"]) != 0 else "NONE"
	if not (out.get("frame") is PackedByteArray):
		out["frame"] = PackedByteArray()
	if not (out.get("omitted") is Array):
		out["omitted"] = []
	return out


## [code]is_request(X)[/code]: an outbound command whose body and request body are [param body_value].
static func is_request(env: Dictionary, body_value: int) -> bool:
	return int(env.get("direction", 0)) == DIRECTION_OUTBOUND \
		and int(env.get("connection", 0)) == CONNECTION_NONE \
		and int(env.get("body", 0)) == body_value \
		and int(env.get("request_body", 0)) == body_value


## [code]is_reply_to(X, ok)[/code]: an inbound reply to request [param request_body] that succeeded ([param ok])
## or failed.
static func is_reply_to(env: Dictionary, request_body: int, ok: bool) -> bool:
	return int(env.get("direction", 0)) == DIRECTION_INBOUND \
		and int(env.get("connection", 0)) == CONNECTION_NONE \
		and int(env.get("request_body", 0)) == request_body \
		and bool(env.get("is_error", false)) == (not ok)


## [code]is_push(X)[/code]: an inbound frame whose body is [param body_value].
static func is_push(env: Dictionary, body_value: int) -> bool:
	return int(env.get("direction", 0)) == DIRECTION_INBOUND \
		and int(env.get("connection", 0)) == CONNECTION_NONE \
		and int(env.get("body", 0)) == body_value


## True for an envelope that ends a turn: a TurnComplete push or a failed SendMessage reply.
static func is_turn_terminal(env: Dictionary) -> bool:
	return is_push(env, body(&"TurnComplete")) or is_reply_to(env, body(&"SendMessageRequest"), false)


# ---------------------------------------------------------------------------
# Turn ids (spec 06 1.2.2: the export TurnId)
# ---------------------------------------------------------------------------

## The turn id of a request turn: [code]"<epoch>:<agent>:<request>"[/code].
static func request_turn_id(epoch: int, agent_id: int, request_id: int) -> String:
	return "%d:%d:%d" % [epoch, agent_id, request_id]


## The turn id of a synthetic (request-zero) turn: [code]"<epoch>:<agent>:s<sequence>"[/code].
static func synthetic_turn_id(epoch: int, agent_id: int, sequence: int) -> String:
	return "%d:%d:s%d" % [epoch, agent_id, sequence]


## The parts of a turn id: [code]{has_value, connection_epoch, agent_id, request_id, synthetic_sequence}[/code].
## [code]has_value[/code] is false for [code]""[/code] or a malformed id (all numbers 0).
static func parse_turn_id(turn: String) -> Dictionary:
	var result := {"has_value": false, "connection_epoch": 0, "agent_id": 0, "request_id": 0, "synthetic_sequence": 0}
	var parts := turn.split(":")
	if parts.size() != 3 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return result
	var last := parts[2]
	if last.begins_with("s"):
		if not last.substr(1).is_valid_int():
			return result
		result["synthetic_sequence"] = last.substr(1).to_int()
	elif last.is_valid_int():
		result["request_id"] = last.to_int()
	else:
		return result
	result["has_value"] = true
	result["connection_epoch"] = parts[0].to_int()
	result["agent_id"] = parts[1].to_int()
	return result


## The inspector's stable turn key: [code]"turn:" + turn id[/code], or [code]""[/code] for no turn.
static func turn_display_key(turn: String) -> String:
	return "" if turn.is_empty() else "turn:" + turn


## The source id of game run [param run] of debugger session [param session_id].
static func game_source_id(session_id: int, run: int) -> String:
	return "%s%d:%d" % [GAME_SOURCE_PREFIX, session_id, run]


# ---------------------------------------------------------------------------
# Text formats
# ---------------------------------------------------------------------------

## The first non-empty text of [param values] (C# [code]a ?? b ?? c[/code] with empty = null), else [code]""[/code].
static func first_text(values: Array) -> String:
	for value: Variant in values:
		if value == null:
			continue
		var text := str(value)
		if not text.is_empty():
			return text
	return ""


## A boolean as C# prints it: [code]True[/code] / [code]False[/code].
static func cs_bool(value: bool) -> String:
	return "True" if value else "False"


## Local wall-clock time [code]HH:mm:ss.fff[/code] of a Unix time in seconds, or [code]"—"[/code] when unset (0).
static func format_local_time(wall_time_unix: float) -> String:
	return format_clock(wall_time_unix, int(Time.get_time_zone_from_system().get("bias", 0)))


## [code]HH:mm:ss.fff[/code] of [param wall_time_unix] shifted by [param bias_minutes] (milliseconds truncated,
## as .NET [code]fff[/code]), or [code]"—"[/code] when the time is unset (0 or less).
static func format_clock(wall_time_unix: float, bias_minutes: int) -> String:
	if wall_time_unix <= 0.0:
		return DASH
	var usec := int(roundf(wall_time_unix * 1000000.0)) + bias_minutes * 60 * 1000000
	var seconds := floori(float(usec) / 1000000.0)
	var millis := int((usec - seconds * 1000000) / 1000)
	var parts := Time.get_datetime_dict_from_unix_time(seconds)
	return "%02d:%02d:%02d.%03d" % [int(parts["hour"]), int(parts["minute"]), int(parts["second"]), millis]


static func _to_int(value: Variant) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	if value is bool:
		return 1 if value else 0
	if value is String and (value as String).is_valid_int():
		return (value as String).to_int()
	return 0


static func _to_bool(value: Variant) -> bool:
	if value is bool:
		return value
	if value is int or value is float:
		return value != 0
	return false
