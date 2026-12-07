# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllNodeEventDecoder
extends RefCounted
## Decodes one node event once, so the client and the agent handle share the typed result.
##
## [method decode] takes the raw [code]node_event(node_name, event_type, kv)[/code] of a native agent and returns
## a Dictionary:
## [codeblock]
## {kind: Kind, node_name: String, event_type: String, tool_call: TryllToolCall or null,
##  intent: TryllIntentClassification or null, intent_llm: TryllIntentLlmClassification or null,
##  pending_exit: String, kv: Dictionary}
## [/codeblock]
## [code]tool_call[/code] reads [code]call_id, tool_name, arguments_json, disposition[/code];
## [code]intent_classified[/code] reads [code]intent, record_id, record_index, distance, not_found_reason, status,
## runner_up_intent, runner_up_distance, margin, policy_class, probability, runner_up_probability[/code] (a missing
## status is derived from the reason; a present runner-up distance, margin or probability sets
## [code]has_runner_up[/code] / [code]has_margin[/code] / [code]has_probability[/code] /
## [code]has_runner_up_probability[/code]);
## [code]intent_llm_classified[/code] reads [code]intent, top_prob, second_prob, not_found_reason[/code] and every
## other key ending in [code].prob[/code] as a label probability; [code]paused[/code] reads [code]exit_route[/code].
## Any other event type is [constant UNKNOWN]. Numbers are parsed culture-independently; a value that is not
## a number reads as 0.

## What a decoded event is.
enum Kind {
	TOOL_CALL = 0,
	INTENT_CLASSIFIED = 1,
	INTENT_LLM_CLASSIFIED = 2,
	PAUSED = 3,
	UNKNOWN = 4,
}

## Event type of a tool call.
const EVENT_TOOL_CALL := "tool_call"
## Event type of an embedding intent classification.
const EVENT_INTENT_CLASSIFIED := "intent_classified"
## Event type of an LLM intent classification.
const EVENT_INTENT_LLM_CLASSIFIED := "intent_llm_classified"
## Event type of a pause.
const EVENT_PAUSED := "paused"
## Suffix of the label probability keys of an LLM classification.
const PROB_SUFFIX := ".prob"


## Decodes one event. [param kv] is the String -> String Dictionary of the native signal; an Array of
## [code][key, value][/code] pairs is also accepted (the first pair with a key wins). The result's [code]kv[/code]
## is the input as a Dictionary.
static func decode(node_name: String, event_type: String, kv: Variant) -> Dictionary:
	var pairs := _to_dictionary(kv)
	var result := {
		"kind": Kind.UNKNOWN,
		"node_name": node_name,
		"event_type": event_type,
		"tool_call": null,
		"intent": null,
		"intent_llm": null,
		"pending_exit": "",
		"kv": pairs,
	}
	match event_type:
		EVENT_TOOL_CALL:
			result.kind = Kind.TOOL_CALL
			result.tool_call = TryllToolCall.new(
				_value(pairs, "call_id"), node_name, _value(pairs, "tool_name"),
				_value(pairs, "arguments_json"), _value(pairs, "disposition"))
		EVENT_INTENT_CLASSIFIED:
			result.kind = Kind.INTENT_CLASSIFIED
			result.intent = _decode_intent(node_name, pairs)
		EVENT_INTENT_LLM_CLASSIFIED:
			result.kind = Kind.INTENT_LLM_CLASSIFIED
			result.intent_llm = _decode_intent_llm(node_name, pairs)
		EVENT_PAUSED:
			result.kind = Kind.PAUSED
			result.pending_exit = _value(pairs, "exit_route")
	return result


static func _decode_intent(node_name: String, pairs: Dictionary) -> TryllIntentClassification:
	var c := TryllIntentClassification.new()
	c.node_name = node_name
	c.intent = _value(pairs, "intent")
	c.record_id = _value(pairs, "record_id")
	c.record_index = _parse_index(_value(pairs, "record_index"))
	c.distance = _parse_float(_value(pairs, "distance"))
	c.not_found_reason = _value(pairs, "not_found_reason")
	var status := _value(pairs, "status")
	if status.is_empty():
		if c.not_found_reason.is_empty():
			status = TryllIntentClassification.STATUS_FOUND
		elif c.not_found_reason == "below_margin":
			status = TryllIntentClassification.STATUS_UNSURE
		else:
			status = TryllIntentClassification.STATUS_NOT_FOUND
	c.status = status
	c.runner_up_intent = _value(pairs, "runner_up_intent")
	var runner_up_text := _value(pairs, "runner_up_distance")
	c.has_runner_up = not runner_up_text.is_empty()
	if c.has_runner_up:
		c.runner_up_distance = _parse_float(runner_up_text)
	var margin_text := _value(pairs, "margin")
	c.has_margin = not margin_text.is_empty()
	if c.has_margin:
		c.margin = _parse_float(margin_text)
	c.policy_class = _value(pairs, "policy_class")
	var probability_text := _value(pairs, "probability")
	c.has_probability = not probability_text.is_empty()
	if c.has_probability:
		c.probability = _parse_float(probability_text)
	var runner_up_probability_text := _value(pairs, "runner_up_probability")
	c.has_runner_up_probability = not runner_up_probability_text.is_empty()
	if c.has_runner_up_probability:
		c.runner_up_probability = _parse_float(runner_up_probability_text)
	return c


static func _decode_intent_llm(node_name: String, pairs: Dictionary) -> TryllIntentLlmClassification:
	var c := TryllIntentLlmClassification.new()
	c.node_name = node_name
	c.intent = _value(pairs, "intent")
	c.top_prob = _parse_float(_value(pairs, "top_prob"))
	c.second_prob = _parse_float(_value(pairs, "second_prob"))
	c.not_found_reason = _value(pairs, "not_found_reason")
	for key: Variant in pairs:
		var name := str(key)
		if name.ends_with(PROB_SUFFIX) and name != "top_prob" and name != "second_prob":
			c.label_probs.append({
				"label": name.substr(0, name.length() - PROB_SUFFIX.length()),
				"prob": _parse_float(str(pairs[key])),
			})
	return c


static func _to_dictionary(kv: Variant) -> Dictionary:
	if kv is Dictionary:
		return kv
	var out: Dictionary = {}
	if kv is Array:
		for pair: Variant in kv:
			if pair is Array and (pair as Array).size() >= 2:
				var key := str(pair[0])
				if not out.has(key):
					out[key] = "" if pair[1] == null else str(pair[1])
	return out


static func _value(pairs: Dictionary, key: String) -> String:
	var value: Variant = pairs.get(key, null)
	return "" if value == null else str(value)


static func _parse_float(text: String) -> float:
	var t := text.strip_edges()
	if t.is_valid_float():
		return t.to_float()
	return 0.0


static func _parse_index(text: String) -> int:
	var t := text.strip_edges()
	if t.begins_with("+"):
		t = t.substr(1)
	if t.is_empty() or not t.is_valid_int() or t.begins_with("-"):
		return 0
	return t.to_int()
