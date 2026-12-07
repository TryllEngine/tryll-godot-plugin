# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Parsing and text helpers for ClassifyIntent and ClassifyIntentLLM diagnostics (spec 06 2.3).
##
## One parse ([method parse_one]) normalises both classifier node shapes into an [IntentExecution], so
## the Dialog Lab's intent checks and the Turn Inspector's Intent section agree on which label a
## node picked ([method resolve_label]). Input is one entry of [code]debug_info.nodes[][/code] as read by
## [code]tryll_json.gd[/code]. The [code]format_*[/code] functions give the strings the Unity Lab shows, verbatim; the
## shared vectors in [code]tryll/schema/dialog-lab-intent-vectors.json[/code] pin them.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## [code]_type[/code] of the embedding classifier node.
const TYPE_EMBED := "ClassifyIntentNode"
## [code]_type[/code] of the LLM classifier node.
const TYPE_LLM := "ClassifyIntentLLMNode"
## Shown for a missing number.
const DASH := "—"

## Which classifier produced an execution.
enum IntentKind { EMBEDDING, LLM }


## One top-k row of an embedding classifier.
class Candidate:
	extends RefCounted
	## Rank as the server reported it.
	var rank: int = 0
	## Intent label of the hit.
	var intent: String = ""
	## Distance of the hit, or [code]null[/code] when absent.
	var distance: Variant = null
	## LinearHead mode only: the classifier's probability for this label, or [code]null[/code].
	var probability: Variant = null


## One probability bar of an LLM classifier.
class LabelProb:
	extends RefCounted
	## The intent id at the same index, or [code]""[/code] when the ids are missing.
	var label: String = ""
	## The probability.
	var prob: float = 0.0
	## Index in the server's [code]probs[][/code] array (tie-break order).
	var source_index: int = 0


## One classifier execution, normalised from the two node shapes (Unity [code]TryllIntentExecution[/code]).
## Optional numbers are [code]null[/code] when the diagnostics do not carry them.
class IntentExecution:
	extends RefCounted
	## Index of the node in [code]debug_info.nodes[][/code].
	var node_index: int = 0
	## Node name.
	var node_name: String = ""
	## [enum IntentKind] of the node.
	var kind: int = IntentKind.EMBEDDING
	## The exit the node took ([code]found[/code], [code]not_found[/code], [code]unsure[/code]...).
	var exit_route: String = ""
	## True when the exit is [code]found[/code]; the route is authoritative.
	var accepted: bool = false
	## The accepted label; empty when not accepted.
	var intent: String = ""
	## The label that was rejected (with fallbacks) when not accepted.
	var rejected_intent: String = ""
	## [code]classification.not_found_reason[/code].
	var not_found_reason: String = ""
	## [code]classification.status[/code] (embedding).
	var status: String = ""
	## Match mode (embedding).
	var match_mode: String = ""
	## [code]classification.policy.class[/code] (embedding).
	var policy_class: String = ""
	## The classified text.
	var query: String = ""
	## Winner distance (or the rejected or top-1 distance).
	var distance: Variant = null
	## Runner-up distance.
	var runner_up_distance: Variant = null
	## Runner-up margin.
	var margin: Variant = null
	## [code]parameters.threshold[/code].
	var threshold: Variant = null
	## LinearHead mode only: the winner's (or best label's) probability.
	var probability: Variant = null
	## LinearHead mode only: the runner-up's probability.
	var runner_up_probability: Variant = null
	## LinearHead mode only: the probability lead required ([code]probability_margin[/code]).
	var probability_margin: Variant = null
	## Runner-up label.
	var runner_up_intent: String = ""
	## Winner record id.
	var record_id: String = ""
	## Winner record text.
	var record_text: String = ""
	## Winner record index ([int] or [code]null[/code]).
	var record_index: Variant = null
	## Top-k rows ([Candidate]).
	var topk: Array = []
	## Top probability (LLM).
	var top_prob: Variant = null
	## Second probability (LLM).
	var second_prob: Variant = null
	## Margin result (LLM).
	var margin_result: Variant = null
	## [code]parameters.margin[/code] (LLM).
	var margin_threshold: Variant = null
	## Predicted answer letter (LLM).
	var predicted_letter: String = ""
	## Model name (LLM).
	var model_name: String = ""
	## [code]parameters.history_turns[/code] ([int] or [code]null[/code]).
	var history_turns: Variant = null
	## Probability bars ([LabelProb]), highest first, ties in id order.
	var probs: Array = []
	## True when both counts are non-zero and differ.
	var probs_length_mismatch: bool = false
	## Number of numeric probabilities.
	var probs_count: int = 0
	## Number of intent ids.
	var intents_ids_count: int = 0
	## [code]parameters.intents_ids[][/code].
	var intents_ids: PackedStringArray = PackedStringArray()
	## Embedded string storage name (embedding).
	var storage_name: String = ""
	## Metadata field (embedding).
	var metadata_field: String = ""


## True for the two classifier node types.
static func is_classifier_type(type_name: String) -> bool:
	return type_name == TYPE_EMBED or type_name == TYPE_LLM


## A distance as [code]0.0000[/code], or [code]—[/code] for [code]null[/code].
static func format_distance(value: Variant) -> String:
	return TextFormat.fixed(float(value), 4) if value != null else DASH


## A probability as [code]0.000[/code], or [code]—[/code] for [code]null[/code].
static func format_prob(value: Variant) -> String:
	return TextFormat.fixed(float(value), 3) if value != null else DASH


## The label an execution picked: the intent when accepted, else the rejected intent. A label on a
## route other than [code]found[/code] never counts as accepted.
static func resolve_label(execution: IntentExecution) -> String:
	if execution == null:
		return ""
	return execution.intent if execution.accepted else execution.rejected_intent


## LinearHead mode: [code]p 0.812 · lead 0.722 (needs 0.25)[/code]. Empty when the execution carries no
## probability (the other match modes).
static func format_probability_lead(e: IntentExecution) -> String:
	if e == null or e.probability == null:
		return ""
	var text := "p " + format_prob(e.probability)
	if e.runner_up_probability != null:
		text += " · lead " + format_prob(float(e.probability) - float(e.runner_up_probability))
	if e.probability_margin != null:
		text += " (needs %s)" % TextFormat.fixed(float(e.probability_margin), 2)
	return text


## Header text of the Intent section for [param executions] ([IntentExecution]s).
static func format_header(executions: Array) -> String:
	if executions.is_empty():
		return ""
	if executions.size() == 1:
		var e: IntentExecution = executions[0]
		if e.accepted:
			var label := resolve_label(e) if e.intent.is_empty() else e.intent
			return "found" if label.is_empty() else label + " · found"
		if e.exit_route == "unsure" or e.status == "unsure":
			var reason := "below_margin" if e.not_found_reason.is_empty() else e.not_found_reason
			var text := "unsure · " + reason
			if not e.policy_class.is_empty():
				text += " · " + e.policy_class
			if not e.match_mode.is_empty():
				text += " · " + e.match_mode
			return text
		if not e.not_found_reason.is_empty():
			return "not_found · " + e.not_found_reason
		return "not_found"
	var classified := 0
	for item: IntentExecution in executions:
		if item.accepted:
			classified += 1
	return "%d nodes · %d classified" % [executions.size(), classified]


## The message shown when an execution has no candidates.
static func format_empty_message(execution: IntentExecution) -> String:
	var reason := execution.not_found_reason if execution != null else ""
	match reason:
		"empty_message":
			return "no query text to classify"
		"no_results":
			return "the storage returned no hits"
		"score_failed":
			return "scoring failed"
	if not reason.is_empty():
		return reason
	return "no classification candidates"


## The probs / intents_ids length warning, or [code]""[/code] when they match.
static func format_mismatch_warning(execution: IntentExecution) -> String:
	if execution == null or not execution.probs_length_mismatch:
		return ""
	return "probs/intents_ids length mismatch (%d vs %d) — labels may be misaligned" % [
		execution.probs_count, execution.intents_ids_count]


## Sub-header of an embedding execution: query, storage, metadata field, threshold, match mode, class.
static func format_embed_sub_header(e: IntentExecution) -> String:
	var text := "(no query)" if e.query.is_empty() else e.query
	text += " → " + ("storage" if e.storage_name.is_empty() else e.storage_name)
	if not e.metadata_field.is_empty():
		text += " · " + e.metadata_field
	text += " · threshold " + (TextFormat.fixed(float(e.threshold), 2) if e.threshold != null else DASH)
	if not e.match_mode.is_empty():
		text += " · " + e.match_mode
	if not e.policy_class.is_empty():
		text += " · class " + e.policy_class
	if e.probability_margin != null:
		text += " · p-margin " + TextFormat.fixed(float(e.probability_margin), 2)
	return text


## Sub-header of an LLM execution: model, threshold, margin, history turns.
static func format_llm_sub_header(e: IntentExecution) -> String:
	var text := "model" if e.model_name.is_empty() else e.model_name
	text += " · threshold " + (TextFormat.fixed(float(e.threshold), 2) if e.threshold != null else DASH)
	text += " · margin " + (TextFormat.fixed(float(e.margin_threshold), 2) if e.margin_threshold != null else DASH)
	text += " · history_turns " + (str(int(e.history_turns)) if e.history_turns != null else DASH)
	return text


## The classifier executions among [param scoped_nodes], each an [code][index, node][/code] pair, in order.
## Non-classifier and null nodes are skipped.
static func parse_executions(scoped_nodes: Array) -> Array:
	var list: Array = []
	for pair: Variant in scoped_nodes:
		if not (pair is Array) or (pair as Array).size() < 2:
			continue
		var node: Variant = pair[1]
		if Json.is_null(node):
			continue
		if not is_classifier_type(Json.jstr(Json.jget(node, "_type"))):
			continue
		list.append(parse_one(int(pair[0]), node))
	return list


## Every classifier execution of a turn's [param debug_info], in node order.
static func parse_all(debug_info: Variant) -> Array:
	var scoped: Array = []
	var nodes := Json.jarr(Json.jget(debug_info, "nodes"))
	for i in nodes.size():
		scoped.append([i, nodes[i]])
	return parse_executions(scoped)


## Normalises one classifier node of [code]debug_info.nodes[][/code] at [param node_index].
static func parse_one(node_index: int, node: Variant) -> IntentExecution:
	var e := IntentExecution.new()
	e.node_index = node_index
	e.node_name = Json.jstr(Json.jget(node, "name"))
	e.exit_route = Json.jstr(Json.jget(node, "exit_route"))
	e.accepted = e.exit_route == "found"
	e.kind = IntentKind.LLM if Json.jstr(Json.jget(node, "_type")) == TYPE_LLM else IntentKind.EMBEDDING

	var diag: Variant = Json.jget(node, "diagnostics")
	var parameters: Variant = Json.jget(diag, "parameters")
	var classification: Variant = Json.jget(Json.jget(diag, "output"), "classification")
	var input: Variant = Json.jget(diag, "input")

	e.query = Json.jstr(Json.jget(input, "query"))
	if e.query.is_empty():
		e.query = Json.jstr(Json.jget(classification, "query"))
	e.not_found_reason = Json.jstr(Json.jget(classification, "not_found_reason"))
	e.threshold = Json.opt_num(Json.jget(parameters, "threshold"))

	if e.kind == IntentKind.EMBEDDING:
		_parse_embed(e, parameters, classification)
	else:
		_parse_llm(e, parameters, classification)

	if e.accepted:
		if e.intent.is_empty():
			if e.kind == IntentKind.EMBEDDING:
				e.intent = Json.jstr(Json.jget(Json.jget(classification, "winner"), "intent"))
			else:
				e.intent = Json.jstr(Json.jget(classification, "intent"))
	else:
		e.intent = ""
		if e.rejected_intent.is_empty():
			e.rejected_intent = _recover_rejected(parameters, classification)
	return e


## The [code]intent[/code] of every [code]IntentionComponent[/code] in [code]debug_info.interaction.components[][/code]
## (non-empty ones, in order).
static func attached_intents(debug_info: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	var components: Variant = Json.jget(Json.jget(debug_info, "interaction"), "components")
	for component: Variant in Json.jarr(components):
		if Json.jstr(Json.jget(component, "_type")) != "IntentionComponent":
			continue
		var intent := Json.jstr(Json.jget(component, "intent"))
		if not intent.is_empty():
			result.append(intent)
	return result


## Index of a single answer letter A-Z (any case), or -1.
static func letter_index(letter: String) -> int:
	if letter.length() != 1:
		return -1
	var code := letter.to_upper().unicode_at(0)
	if code < 0x41 or code > 0x5A:
		return -1
	return code - 0x41


static func _parse_embed(e: IntentExecution, parameters: Variant, classification: Variant) -> void:
	e.storage_name = Json.jstr(Json.jget(parameters, "embedded_string_storage"))
	e.metadata_field = Json.jstr(Json.jget(parameters, "metadata_field"))
	e.status = Json.jstr(Json.jget(classification, "status"))
	e.match_mode = Json.jstr(Json.jget(classification, "match_mode"))
	if e.match_mode.is_empty():
		e.match_mode = Json.jstr(Json.jget(parameters, "match_mode"))
	e.policy_class = Json.jstr(Json.jget(Json.jget(classification, "policy"), "class"))
	e.probability_margin = Json.opt_num(Json.jget(Json.jget(classification, "policy"), "probability_margin"))
	if e.probability_margin == null:
		e.probability_margin = Json.opt_num(Json.jget(parameters, "probability_margin"))

	var winner: Variant = Json.jget(classification, "winner")
	if not Json.is_null(winner):
		e.intent = Json.jstr(Json.jget(winner, "intent"))
		e.record_id = Json.jstr(Json.jget(winner, "id"))
		e.record_text = Json.jstr(Json.jget(winner, "text"))
		e.distance = Json.opt_num(Json.jget(winner, "distance"))
		e.probability = Json.opt_num(Json.jget(winner, "probability"))
		var index: Variant = Json.jget(winner, "index")
		if Json.is_number(index):
			e.record_index = Json.jint(index)

	var runner: Variant = Json.jget(classification, "runner_up")
	if not Json.is_null(runner):
		e.runner_up_intent = Json.jstr(Json.jget(runner, "intent"))
		e.runner_up_distance = Json.opt_num(Json.jget(runner, "distance"))
		e.margin = Json.opt_num(Json.jget(runner, "margin"))
		e.runner_up_probability = Json.opt_num(Json.jget(runner, "probability"))

	for row: Variant in Json.jarr(Json.jget(classification, "topk")):
		if Json.is_null(row):
			continue
		var candidate := Candidate.new()
		candidate.rank = Json.jint(Json.jget(row, "rank"))
		candidate.intent = Json.jstr(Json.jget(row, "intent"))
		candidate.distance = Json.opt_num(Json.jget(row, "distance"))
		candidate.probability = Json.opt_num(Json.jget(row, "probability"))
		e.topk.append(candidate)

	e.rejected_intent = Json.jstr(Json.jget(classification, "rejected_intent"))
	var rejected_distance: Variant = Json.opt_num(Json.jget(classification, "rejected_distance"))
	if e.distance == null:
		e.distance = rejected_distance
	if e.distance == null and not e.topk.is_empty():
		e.distance = (e.topk[0] as Candidate).distance
	# Unsure and not_found carry no winner: the best label is topk[0].
	if e.probability == null and not e.topk.is_empty():
		e.probability = (e.topk[0] as Candidate).probability


static func _parse_llm(e: IntentExecution, parameters: Variant, classification: Variant) -> void:
	e.model_name = Json.jstr(Json.jget(parameters, "model_name"))
	e.margin_threshold = Json.opt_num(Json.jget(parameters, "margin"))
	var history: Variant = Json.jget(parameters, "history_turns")
	if Json.is_number(history):
		e.history_turns = Json.jint(history)

	e.intent = Json.jstr(Json.jget(classification, "intent"))
	e.rejected_intent = Json.jstr(Json.jget(classification, "rejected_intent"))
	e.predicted_letter = Json.jstr(Json.jget(classification, "predicted_letter"))
	e.top_prob = Json.opt_num(Json.jget(classification, "top_prob"))
	e.second_prob = Json.opt_num(Json.jget(classification, "second_prob"))
	e.margin_result = Json.opt_num(Json.jget(classification, "margin_result"))

	for id: Variant in Json.jarr(Json.jget(parameters, "intents_ids")):
		e.intents_ids.append(Json.jstr(id))

	var raw_probs: Array[float] = []
	for p: Variant in Json.jarr(Json.jget(classification, "probs")):
		if Json.is_number(p):
			raw_probs.append(float(p))

	e.probs_count = raw_probs.size()
	e.intents_ids_count = e.intents_ids.size()
	e.probs_length_mismatch = e.probs_count > 0 and e.intents_ids_count > 0 \
			and e.probs_count != e.intents_ids_count

	var common := mini(e.probs_count, e.intents_ids_count if e.intents_ids_count > 0 else e.probs_count)
	if e.intents_ids_count == 0:
		common = e.probs_count
	if e.probs_count == 0:
		common = 0

	for i in common:
		var bar := LabelProb.new()
		bar.label = e.intents_ids[i] if i < e.intents_ids.size() else ""
		bar.prob = raw_probs[i]
		bar.source_index = i
		e.probs.append(bar)
	e.probs.sort_custom(_prob_before)


static func _prob_before(a: LabelProb, b: LabelProb) -> bool:
	if a.prob != b.prob:
		return a.prob > b.prob
	return a.source_index < b.source_index


static func _recover_rejected(parameters: Variant, classification: Variant) -> String:
	var rejected := Json.jstr(Json.jget(classification, "rejected_intent"))
	if not rejected.is_empty():
		return rejected

	var topk := Json.jarr(Json.jget(classification, "topk"))
	if not topk.is_empty():
		var intent := Json.jstr(Json.jget(topk[0], "intent"))
		if not intent.is_empty():
			return intent

	var letter := letter_index(Json.jstr(Json.jget(classification, "predicted_letter")))
	var ids := Json.jarr(Json.jget(parameters, "intents_ids"))
	if letter >= 0 and letter < ids.size():
		var mapped := Json.jstr(ids[letter])
		if not mapped.is_empty():
			return mapped

	var best := -INF
	var best_index := -1
	var probs := Json.jarr(Json.jget(classification, "probs"))
	for i in probs.size():
		if not Json.is_number(probs[i]):
			continue
		var p := float(probs[i])
		if p > best:
			best = p
			best_index = i
	if best_index >= 0 and best_index < ids.size():
		return Json.jstr(ids[best_index])
	return ""
