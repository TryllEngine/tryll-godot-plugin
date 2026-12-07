# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Pre-run validation of a dialog script and its non-blocking warnings (spec 06 3.4).
##
## [method try_validate] returns the first error ([code]""[/code] when the script can run), with the Unity
## messages verbatim. Disabled checks are not validated; a malformed regex is not an error here (it
## fails its turns as [code]invalid regex[/code], which is visible in the results).
## [method try_validate_for_agent] is the part that needs the agent (seeded history on a stateless
## agent). The warnings name intent checks that address missing or ambiguous classifier nodes or
## unknown LLM intents, and seeded assistant lines that break a global check.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabChecks := preload("res://addons/tryll/editor/dialog_lab/core/lab_checks.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## Check types that need the graph to run (not allowed on seeded steps).
const GRAPH_CHECK_TYPES: PackedStringArray = [
	"intent_is", "intent_not_found", "intent_unsure", "attribute_equals", "attribute_in_range",
	"calls_tool", "calls_no_tool",
]


## The first error of [param script] (a [code]lab_data.gd[/code] [code]ScriptData[/code], or a [TryllDialogScript]
## which is projected first), or [code]""[/code] when it is valid.
static func try_validate(script: Variant) -> String:
	var data := _as_data(script)
	if data == null:
		return "Assign a Dialog Script."
	var steps: Array = data.steps
	if data.seed_turn_count < 0:
		return "Dialog Script: SeedTurnCount cannot be negative."
	if data.seed_turn_count > steps.size():
		return "Dialog Script: SeedTurnCount exceeds the number of steps."
	if steps.size() - data.seed_turn_count <= 0:
		return "Dialog Script: add at least one generated step (a user line after the seeded history)."
	for i in steps.size():
		var step: LabData.StepData = steps[i] if steps[i] != null else LabData.StepData.new()
		var seeded := i < data.seed_turn_count
		if step.user.strip_edges().is_empty():
			if seeded:
				return "Dialog Script: seeded step %d needs a user line." % (i + 1)
			return "Dialog Script: generated step %d needs a user line." % (i + 1)
		if seeded and step.assistant.strip_edges().is_empty():
			return "Dialog Script: seeded step %d needs an assistant line." % (i + 1)
		var kind := "seeded" if seeded else "generated"
		for ci in step.checks.size():
			var error := _validate_check(step.checks[ci], "%s step %d, check %d" % [kind, i + 1, ci + 1], seeded)
			if not error.is_empty():
				return error
	for ci in data.global_checks.size():
		var error := _validate_check(data.global_checks[ci], "global check %d" % (ci + 1), false)
		if not error.is_empty():
			return error
	return ""


## The agent half of validation: a stateless agent ([param maintain_dialogue_history] off) cannot keep
## seeded history. Returns the error, or [code]""[/code].
static func try_validate_for_agent(script: Variant, maintain_dialogue_history: bool, agent_name: String) -> String:
	if maintain_dialogue_history:
		return ""
	var data := _as_data(script)
	if data == null or data.seed_turn_count <= 0:
		return ""
	return ("agent '%s' is stateless (Maintain Dialogue History is off), but the script seeds %d turn(s) of history. "
			+ "The server clears a stateless agent's dialogue after every turn, so the seed would only reach the first "
			+ "generated turn. Set SeedTurnCount to 0, or run this script against a stateful agent.") \
			% [agent_name, data.seed_turn_count]


## Warnings for the enabled intent checks of generated steps against [param graph] (a variant's
## effective graph): a named node not in the workflow, an unscoped check that addresses several
## classifier nodes, an intent missing from a ClassifyIntentLLM node's intents.
static func collect_intent_check_warnings(script: Variant, graph: TryllGraphDescription) -> PackedStringArray:
	var warnings := PackedStringArray()
	var data := _as_data(script)
	if data == null:
		return warnings
	var node_names: Dictionary = {}
	var classifier_count := 0
	var llm_labels: Dictionary = {}
	if graph != null:
		for node: TryllNodeDescription in graph.nodes:
			if node == null or node.node_name.is_empty():
				continue
			node_names[node.node_name] = true
			var type_name := node.params.get_node_type_name() if node.params != null else ""
			if type_name == "ClassifyIntent" or type_name == "ClassifyIntentLLM":
				classifier_count += 1
			if type_name == "ClassifyIntentLLM":
				var ids := _llm_intent_ids(node.params)
				if not ids.is_empty():
					llm_labels[node.node_name] = ids
	for i in data.steps.size():
		if i < data.seed_turn_count:
			continue
		var step: LabData.StepData = data.steps[i]
		if step == null:
			continue
		for check: TryllDialogCheck in step.checks:
			if check == null or not check.enabled:
				continue
			var type_id := check.get_type_id()
			var node := ""
			var intent := ""
			var expect_not_found := true
			match type_id:
				TryllDialogCheck.TYPE_INTENT_IS:
					node = str(check.get("node"))
					intent = str(check.get("intent"))
					expect_not_found = false
				TryllDialogCheck.TYPE_INTENT_NOT_FOUND, TryllDialogCheck.TYPE_INTENT_UNSURE:
					node = str(check.get("node"))
				_:
					continue
			if not node.is_empty() and not node_names.has(node):
				warnings.append("generated step %d: intent check names node \"%s\" which is not in this workflow." % [i + 1, node])
			if node.is_empty() and classifier_count > 1:
				warnings.append("generated step %d: unscoped intent check will address all %d classifier nodes." % [i + 1, classifier_count])
			if not expect_not_found and not intent.is_empty() and not node.is_empty() and llm_labels.has(node) \
					and not (llm_labels[node] as Dictionary).has(intent):
				warnings.append("generated step %d: intent \"%s\" is not in node \"%s\" intents." % [i + 1, intent, node])
	return warnings


## Warnings for seeded assistant lines that fail a global check evaluated on the text alone (an
## invalid regex is left to fail its generated turns).
static func collect_seeded_global_check_warnings(script: Variant) -> PackedStringArray:
	var warnings := PackedStringArray()
	var data := _as_data(script)
	if data == null:
		return warnings
	var seeded := mini(maxi(0, data.seed_turn_count), data.steps.size())
	for i in seeded:
		var step: LabData.StepData = data.steps[i]
		var line := step.assistant if step != null else ""
		for g in data.global_checks.size():
			var check: TryllDialogCheck = data.global_checks[g]
			if not LabChecks.applies_to(check, LabData.CheckScope.STEP, true):
				continue
			var outcome := LabChecks.evaluate_text_only(check, line)
			if outcome == null or outcome.passed or outcome.kind == LabChecks.KIND_INVALID_REGEX:
				continue
			warnings.append(seeded_global_check_warning(i, g, LabChecks.authored_label(check)))
	return warnings


## The warning text for seeded step [param step] (0-based) breaking global check [param check] (0-based).
static func seeded_global_check_warning(step: int, check: int, label: String) -> String:
	return ("seeded step %d: the assistant line breaks global check %d (%s). " % [step + 1, check + 1, label]) \
			+ "Global checks skip seeded turns, so this is not counted; edit the line if the check should hold there too."


static func _validate_check(check: TryllDialogCheck, where: String, seeded: bool) -> String:
	if check == null or not check.enabled:
		return ""
	var prefix := "Dialog Script: " + where
	var type_id := check.get_type_id()
	if seeded and GRAPH_CHECK_TYPES.has(type_id):
		return ("%s (%s) needs the graph to run, but a seeded turn is injected with AppendInteractions and never runs it, "
				+ "so there is nothing to check. Move the check to a generated step.") % [prefix, type_id.replace("_", " ")]
	match type_id:
		TryllDialogCheck.TYPE_MUST_CONTAIN, TryllDialogCheck.TYPE_MUST_NOT_CONTAIN:
			if str(check.get("text")).is_empty():
				return prefix + ": the text is empty."
		TryllDialogCheck.TYPE_REGEX_FORBID, TryllDialogCheck.TYPE_REGEX_MATCH:
			if str(check.get("pattern")).is_empty():
				return prefix + ": the pattern is empty."
		TryllDialogCheck.TYPE_WORD_COUNT:
			var min_words := int(check.get("min"))
			var max_words := int(check.get("max"))
			if min_words <= 0 and max_words <= 0:
				return prefix + ": set Min, Max, or both (0 leaves a bound unchecked)."
			if max_words > 0 and min_words > max_words:
				return "%s: Min (%d) is greater than Max (%d)." % [prefix, min_words, max_words]
		TryllDialogCheck.TYPE_INTENT_IS:
			if str(check.get("intent")).strip_edges().is_empty():
				return prefix + " has an intent check with no expected label."
			if str(check.get("node")).contains("|") or str(check.get("intent")).contains("|"):
				return prefix + ": intent check names must not contain \"|\"."
		TryllDialogCheck.TYPE_INTENT_NOT_FOUND, TryllDialogCheck.TYPE_INTENT_UNSURE:
			if str(check.get("node")).contains("|"):
				return prefix + ": intent check names must not contain \"|\"."
		TryllDialogCheck.TYPE_ATTRIBUTE_EQUALS:
			if str(check.get("name")).strip_edges().is_empty():
				return prefix + ": the attribute name is empty."
		TryllDialogCheck.TYPE_ATTRIBUTE_IN_RANGE:
			if str(check.get("name")).strip_edges().is_empty():
				return prefix + ": the attribute name is empty."
			var lo := float(check.get("min"))
			var hi := float(check.get("max"))
			if lo > hi:
				return "%s: Min (%s) is greater than Max (%s)." % [prefix, TextFormat.shortest(lo), TextFormat.shortest(hi)]
		TryllDialogCheck.TYPE_CALLS_TOOL:
			if str(check.get("tool_name")).strip_edges().is_empty():
				return prefix + ": the tool name is empty."
	return ""


static func _llm_intent_ids(params: TryllNodeParams) -> Dictionary:
	var ids: Dictionary = {}
	var entries: Variant = params.get("intents")
	if not (entries is Array):
		return ids
	for entry: Variant in entries:
		if entry is Object and entry != null:
			var id := str((entry as Object).get("id")).strip_edges()
			if not id.is_empty():
				ids[id] = true
	return ids


static func _as_data(script: Variant) -> LabData.ScriptData:
	if script is LabData.ScriptData:
		return script
	if script is TryllDialogScript:
		return LabData.ScriptData.from_asset(script)
	return null
