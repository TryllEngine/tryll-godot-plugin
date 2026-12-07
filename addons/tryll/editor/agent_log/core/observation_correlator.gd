# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Assigns turn ids to fresh observation envelopes before they are journaled (spec 06 1.2.6).
##
## A port of Unity [code]TryllObservationCorrelator[/code]. Its state belongs to one connection epoch of one
## source, so the Agent Log store keeps one correlator per source and calls [method reset_for_epoch] when that
## source's epoch changes. [method correlate] writes [code]turn[/code] into the envelope (a turn id of
## [code]observation_util.gd[/code]) and, for a generic reply (Ack, ErrorResponse, a local error) to a stamped
## request, fills in [code]request_body[/code], [code]agent_id[/code] and [code]is_error[/code].
## [br][br]
## Rules: a SendMessage opens a logical turn for its agent; a ResumeAgent joins the agent's open turn; a
## standalone request ([code]IsStandaloneTurnRequest[/code]) gets its own turn without opening one; a scoped
## ack takes its request's turn; request-zero streaming (AnswerText, TurnComplete, TTS frames, NodeEvent, a failed
## SendMessage reply) joins the open turn or a synthetic turn, and a terminal one closes it.

const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")

# "epoch:agent" -> next synthetic sequence (advanced when a synthetic turn closes).
var _next_synth: Dictionary = {}
# "epoch:agent" -> open synthetic sequence while a request-zero turn is in flight.
var _open_synth: Dictionary = {}
# "epoch:agent" -> turn id of the open logical turn (Send, continued by Resume).
var _open_logical: Dictionary = {}
# "epoch:request" -> turn id (Resume request ids map onto the open Send turn).
var _request_turn: Dictionary = {}
# "epoch:request" -> [body, agent_id] of the outbound request, so Ack and ErrorResponse join it.
var _request_stamp: Dictionary = {}


## Drops all per-epoch state (Unity [code]ResetForEpoch[/code]). [param _epoch] is the new epoch (unused, kept
## for parity).
func reset_for_epoch(_epoch: int = 0) -> void:
	_next_synth.clear()
	_open_synth.clear()
	_open_logical.clear()
	_request_turn.clear()
	_request_stamp.clear()


## Sizes of the five state tables ([code]next_synth, open_synth, open_logical, request_turn, request_stamp[/code]),
## for tests and diagnostics.
func debug_state_sizes() -> Dictionary:
	return {
		"next_synth": _next_synth.size(),
		"open_synth": _open_synth.size(),
		"open_logical": _open_logical.size(),
		"request_turn": _request_turn.size(),
		"request_stamp": _request_stamp.size(),
	}


## Annotates [param env] in place (a normalised envelope, see [code]observation_util.gd[/code]). Capture gaps and
## synthetic markers are left alone. Never touches envelopes delivered earlier.
func correlate(env: Dictionary) -> void:
	if env.is_empty():
		return
	if bool(env["is_capture_gap"]) or bool(env["is_synthetic_marker"]):
		return
	var epoch := int(env["connection_epoch"])
	_stamp_request(env, epoch)
	_bind_reply(env, epoch)
	if int(env["direction"]) == Util.DIRECTION_OUTBOUND:
		_correlate_command(env, epoch)
	else:
		_correlate_event(env, epoch)


func _stamp_request(env: Dictionary, epoch: int) -> void:
	if int(env["direction"]) != Util.DIRECTION_OUTBOUND or int(env["request_id"]) == 0 or bool(env["is_local"]):
		return
	var body := int(env["body"])
	if body == 0 or body != int(env["request_body"]):
		return
	_request_stamp[_key(epoch, int(env["request_id"]))] = [body, int(env["agent_id"])]


func _bind_reply(env: Dictionary, epoch: int) -> void:
	if int(env["direction"]) != Util.DIRECTION_INBOUND or int(env["request_id"]) == 0:
		return
	if int(env["connection"]) != Util.CONNECTION_NONE:
		return
	var body := int(env["body"])
	var is_error_response := body == Util.body(&"ErrorResponse")
	var generic := body == Util.body(&"Ack") or is_error_response or bool(env["is_local"])
	if not generic:
		return
	var stamp: Variant = _request_stamp.get(_key(epoch, int(env["request_id"])))
	if stamp == null:
		return
	var request_body := int(env["request_body"])
	if request_body == 0 or request_body == body:
		env["request_body"] = int(stamp[0])
		env["request_body_name"] = Util.body_enum_name(int(stamp[0]))
	if int(env["agent_id"]) == 0:
		env["agent_id"] = int(stamp[1])
	if is_error_response or bool(env["is_local"]):
		env["is_error"] = true


func _correlate_command(env: Dictionary, epoch: int) -> void:
	if Util.is_request(env, Util.body(&"SendMessageRequest")):
		_open_logical_turn(env, epoch)
		return
	if Util.is_request(env, Util.body(&"ResumeAgentRequest")):
		# A tool-call Resume continues the in-flight Send turn, so NodeEvent -> Resume -> AnswerText ->
		# TurnComplete stay one narrative group (and one collapse unit).
		_continue_or_open_logical_turn(env, epoch)
		return
	if int(env["connection"]) == Util.CONNECTION_NONE \
			and int(env["body"]) == int(env["request_body"]) \
			and Util.is_standalone_turn_request(int(env["body"])):
		_record_request_turn(env, epoch)


func _correlate_event(env: Dictionary, epoch: int) -> void:
	if Util.is_scoped_ack(int(env["request_body"])):
		_apply_stored_or_request_turn(env, epoch)
		return
	if _is_request_zero_turn_event(env) and int(env["agent_id"]) != 0:
		_assign_turn_event_key(env, epoch)
		if Util.is_turn_terminal(env):
			_close_open_turns(epoch, int(env["agent_id"]), str(env["turn"]))


func _open_logical_turn(env: Dictionary, epoch: int) -> void:
	var request_id := int(env["request_id"])
	var agent_id := int(env["agent_id"])
	if request_id == 0 or agent_id == 0:
		return
	var turn := Util.request_turn_id(epoch, agent_id, request_id)
	env["turn"] = turn
	_request_turn[_key(epoch, request_id)] = turn
	_open_logical[_key(epoch, agent_id)] = turn


func _continue_or_open_logical_turn(env: Dictionary, epoch: int) -> void:
	var request_id := int(env["request_id"])
	var agent_id := int(env["agent_id"])
	if request_id == 0 or agent_id == 0:
		return
	var open := str(_open_logical.get(_key(epoch, agent_id), ""))
	if not open.is_empty():
		env["turn"] = open
		_request_turn[_key(epoch, request_id)] = open
		return
	_open_logical_turn(env, epoch)


func _record_request_turn(env: Dictionary, epoch: int) -> void:
	var request_id := int(env["request_id"])
	var agent_id := int(env["agent_id"])
	if request_id == 0 or agent_id == 0:
		return
	var turn := Util.request_turn_id(epoch, agent_id, request_id)
	env["turn"] = turn
	_request_turn[_key(epoch, request_id)] = turn


func _apply_stored_or_request_turn(env: Dictionary, epoch: int) -> void:
	var request_id := int(env["request_id"])
	var agent_id := int(env["agent_id"])
	if request_id == 0 or agent_id == 0:
		return
	var mapped := str(_request_turn.get(_key(epoch, request_id), ""))
	env["turn"] = mapped if not mapped.is_empty() else Util.request_turn_id(epoch, agent_id, request_id)


func _assign_turn_event_key(env: Dictionary, epoch: int) -> void:
	if int(env["request_id"]) != 0:
		_apply_stored_or_request_turn(env, epoch)
		return
	# Request-zero streaming after Send / Resume joins the open logical turn.
	var agent_id := int(env["agent_id"])
	var open := str(_open_logical.get(_key(epoch, agent_id), ""))
	if not open.is_empty():
		env["turn"] = open
		return
	env["turn"] = Util.synthetic_turn_id(epoch, agent_id, _get_or_open_synthetic(epoch, agent_id))


func _close_open_turns(epoch: int, agent_id: int, closed_turn: String) -> void:
	var agent_key := _key(epoch, agent_id)
	var open := str(_open_logical.get(agent_key, ""))
	if not open.is_empty() and open == closed_turn:
		_open_logical.erase(agent_key)
	_close_synthetic(agent_key)


func _get_or_open_synthetic(epoch: int, agent_id: int) -> int:
	var agent_key := _key(epoch, agent_id)
	if _open_synth.has(agent_key):
		return int(_open_synth[agent_key])
	# next_synth is not advanced here; the sequence is consumed when the turn closes.
	var sequence := int(_next_synth.get(agent_key, 1))
	_open_synth[agent_key] = sequence
	return sequence


func _close_synthetic(agent_key: String) -> void:
	if not _open_synth.has(agent_key):
		return
	var sequence := int(_open_synth[agent_key])
	_open_synth.erase(agent_key)
	_next_synth[agent_key] = sequence + 1


static func _is_request_zero_turn_event(env: Dictionary) -> bool:
	return Util.is_push(env, Util.body(&"AnswerText")) \
		or Util.is_push(env, Util.body(&"TurnComplete")) \
		or Util.is_reply_to(env, Util.body(&"SendMessageRequest"), false) \
		or Util.is_push(env, Util.body(&"TtsAudioFormatFrame")) \
		or Util.is_push(env, Util.body(&"TtsAudioFrame")) \
		or Util.is_push(env, Util.body(&"TtsVisemeFrame")) \
		or Util.is_push(env, Util.body(&"NodeEvent"))


static func _key(a: int, b: int) -> String:
	return "%d:%d" % [a, b]
