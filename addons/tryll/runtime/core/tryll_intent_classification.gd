# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllIntentClassification
extends RefCounted
## Result of an embedding ClassifyIntent node ([code]event_type = "intent_classified"[/code]).
##
## Delivered by the [code]intent_classified[/code] signals. [member status] is [code]found[/code],
## [code]unsure[/code] or [code]not_found[/code]; an older server that omits it gets it derived from
## [member not_found_reason]. [member accepted] is true when there is no not-found reason.

## Status: a record matched.
const STATUS_FOUND := "found"
## Status: the best match was too close to the runner-up.
const STATUS_UNSURE := "unsure"
## Status: nothing matched.
const STATUS_NOT_FOUND := "not_found"

## Name of the node that classified.
var node_name: String = ""
## The intent that was chosen (may be set when not accepted).
var intent: String = ""
## Id of the matched knowledge record.
var record_id: String = ""
## Index of the matched record (unsigned 64-bit on the wire).
var record_index: int = 0
## Embedding distance of the match.
var distance: float = 0.0
## Why nothing was accepted; empty when accepted.
var not_found_reason: String = ""
## [constant STATUS_FOUND], [constant STATUS_UNSURE] or [constant STATUS_NOT_FOUND].
var status: String = ""
## Intent of the runner-up record.
var runner_up_intent: String = ""
## True when the server reported a runner-up distance.
var has_runner_up: bool = false
## Distance of the runner-up record.
var runner_up_distance: float = 0.0
## True when the server reported a margin.
var has_margin: bool = false
## Distance margin between the match and the runner-up.
var margin: float = 0.0
## Threshold policy class that decided the result.
var policy_class: String = ""
## True when the server reported a winner probability (LinearHead match mode only).
var has_probability: bool = false
## The winner's probability (LinearHead match mode only).
var probability: float = 0.0
## True when the server reported a runner-up probability (LinearHead match mode only).
var has_runner_up_probability: bool = false
## The runner-up's probability (LinearHead match mode only).
var runner_up_probability: float = 0.0

## True when [member not_found_reason] is empty.
var accepted: bool:
	get:
		return not_found_reason.is_empty()

## True when [member status] is [constant STATUS_UNSURE].
var unsure: bool:
	get:
		return status == STATUS_UNSURE


## The fields as a Dictionary (property names as keys, plus [code]accepted[/code] and [code]unsure[/code]).
func to_dictionary() -> Dictionary:
	return {
		"node_name": node_name,
		"intent": intent,
		"record_id": record_id,
		"record_index": record_index,
		"distance": distance,
		"not_found_reason": not_found_reason,
		"status": status,
		"runner_up_intent": runner_up_intent,
		"has_runner_up": has_runner_up,
		"runner_up_distance": runner_up_distance,
		"has_margin": has_margin,
		"margin": margin,
		"policy_class": policy_class,
		"has_probability": has_probability,
		"probability": probability,
		"has_runner_up_probability": has_runner_up_probability,
		"runner_up_probability": runner_up_probability,
		"accepted": accepted,
		"unsure": unsure,
	}


## A classification built from [param data] (the keys of [method to_dictionary]; missing keys keep defaults).
static func from_dictionary(data: Dictionary) -> TryllIntentClassification:
	var c := TryllIntentClassification.new()
	c.node_name = str(data.get("node_name", ""))
	c.intent = str(data.get("intent", ""))
	c.record_id = str(data.get("record_id", ""))
	c.record_index = int(data.get("record_index", 0))
	c.distance = float(data.get("distance", 0.0))
	c.not_found_reason = str(data.get("not_found_reason", ""))
	c.status = str(data.get("status", ""))
	c.runner_up_intent = str(data.get("runner_up_intent", ""))
	c.has_runner_up = bool(data.get("has_runner_up", false))
	c.runner_up_distance = float(data.get("runner_up_distance", 0.0))
	c.has_margin = bool(data.get("has_margin", false))
	c.margin = float(data.get("margin", 0.0))
	c.policy_class = str(data.get("policy_class", ""))
	c.has_probability = bool(data.get("has_probability", false))
	c.probability = float(data.get("probability", 0.0))
	c.has_runner_up_probability = bool(data.get("has_runner_up_probability", false))
	c.runner_up_probability = float(data.get("runner_up_probability", 0.0))
	return c


## [code]<node>: <intent> (distance <d>)[/code] when accepted, else [code]<node>: <intent> (<reason>)[/code];
## the distance has at most three decimals.
func _to_string() -> String:
	if accepted:
		return "%s: %s (distance %s)" % [node_name, intent, _num3(distance)]
	return "%s: %s (%s)" % [node_name, intent, not_found_reason]


# A number with at most three decimals and no trailing zeros (the .NET "0.###" format).
static func _num3(value: float) -> String:
	var text := String.num(value, 3)
	if text.contains("."):
		text = text.rstrip("0").rstrip(".")
	return "0" if text == "-0" else text
