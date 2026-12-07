# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllIntentLlmClassification
extends RefCounted
## Result of a ClassifyIntentLLM node ([code]event_type = "intent_llm_classified"[/code]).
##
## Delivered by the [code]intent_llm_classified[/code] signals. [member label_probs] lists every
## [code]<label>.prob[/code] value the node reported, in the order received. [member accepted] is true when
## there is no not-found reason.

## Name of the node that classified.
var node_name: String = ""
## The label that was chosen (may be set when not accepted).
var intent: String = ""
## Probability of the top label.
var top_prob: float = 0.0
## Probability of the second label.
var second_prob: float = 0.0
## Why nothing was accepted; empty when accepted.
var not_found_reason: String = ""
## One [code]{label: String, prob: float}[/code] per reported label.
var label_probs: Array[Dictionary] = []

## True when [member not_found_reason] is empty.
var accepted: bool:
	get:
		return not_found_reason.is_empty()


## The probability reported for [param label], or [param default_value] when it was not reported.
func prob_of(label: String, default_value: float = 0.0) -> float:
	for entry: Dictionary in label_probs:
		if str(entry.get("label", "")) == label:
			return float(entry.get("prob", 0.0))
	return default_value


## The fields as a Dictionary (property names as keys, plus [code]accepted[/code]).
func to_dictionary() -> Dictionary:
	var probs: Array = []
	for entry: Dictionary in label_probs:
		probs.append(entry.duplicate())
	return {
		"node_name": node_name,
		"intent": intent,
		"top_prob": top_prob,
		"second_prob": second_prob,
		"not_found_reason": not_found_reason,
		"label_probs": probs,
		"accepted": accepted,
	}


## A classification built from [param data] (the keys of [method to_dictionary]; missing keys keep defaults).
static func from_dictionary(data: Dictionary) -> TryllIntentLlmClassification:
	var c := TryllIntentLlmClassification.new()
	c.node_name = str(data.get("node_name", ""))
	c.intent = str(data.get("intent", ""))
	c.top_prob = float(data.get("top_prob", 0.0))
	c.second_prob = float(data.get("second_prob", 0.0))
	c.not_found_reason = str(data.get("not_found_reason", ""))
	var probs: Variant = data.get("label_probs", [])
	if probs is Array:
		for entry: Variant in probs:
			if entry is Dictionary:
				c.label_probs.append({"label": str(entry.get("label", "")), "prob": float(entry.get("prob", 0.0))})
	return c


## [code]<node>: <intent> (top <p>)[/code] when accepted, else [code]<node>: <intent> (<reason>)[/code];
## the probability has at most three decimals.
func _to_string() -> String:
	if accepted:
		return "%s: %s (top %s)" % [node_name, intent, _num3(top_prob)]
	return "%s: %s (%s)" % [node_name, intent, not_found_reason]


# A number with at most three decimals and no trailing zeros (the .NET "0.###" format).
static func _num3(value: float) -> String:
	var text := String.num(value, 3)
	if text.contains("."):
		text = text.rstrip("0").rstrip(".")
	return "0" if text == "-0" else text
