# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Deterministic Dialog Lab checks (spec 06 3.4): identity, labels, evaluation, the tool-call gate.
##
## No model is involved. [method evaluate_step] evaluates one turn: the step's applicable checks, the
## script's applicable global checks (generated turns only) and the built-in "no unexpected tool
## call" gate (generated turns only), and returns every outcome, passes included.
## [method authored_checks] lists exactly the rows those outcomes land on; [method matches] ties an
## outcome to its row by scope and index, never by label.
## [br][br]
## Kinds, arguments, labels and "actual" texts are part of the JSONL export and must equal the Unity
## and Unreal strings ([code]tryll/schema/dialog-lab-intent-vectors.json[/code]). Regex checks run on Godot's
## PCRE2 [RegEx] in Unicode mode ([code](*UCP)[/code], like .NET's Unicode classes); the shared vectors in
## [code]tryll/schema/dialog-lab-regex-vectors.json[/code] pin the verdicts against .NET.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabIntent := preload("res://addons/tryll/editor/dialog_lab/core/lab_intent.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

const KIND_MUST_CONTAIN := "must_contain"
const KIND_MUST_NOT_CONTAIN := "must_not_contain"
const KIND_REGEX_FORBID := "regex_forbid"
const KIND_REGEX_MATCH := "regex_match"
const KIND_WORD_COUNT := "word_count"
## Pre-typed-check kind; only the format-3 import still reads it.
const KIND_MAX_WORDS := "max_words"
const KIND_INVALID_REGEX := "invalid_regex"
const KIND_INTENT_IS := "intent_is"
const KIND_INTENT_NOT_FOUND := "intent_not_found"
const KIND_INTENT_UNSURE := "intent_unsure"
const KIND_INTENT_UNAVAILABLE := "intent_unavailable"
const KIND_ATTRIBUTE_IS := "attribute_is"
const KIND_ATTRIBUTE_SCORE := "attribute_score"
const KIND_ATTRIBUTE_UNAVAILABLE := "attribute_unavailable"
const KIND_TOOL_CALL := "tool_call"
## Gate argument when the step has canned results: "must not call other tools".
const TOOL_CALL_OTHER_ARG := "*"
## Check type of the built-in gate outcome.
const GATE_UNEXPECTED_TOOL_CALL := "unexpected_tool_call"
## [code]_type[/code] of the attribute classifier node.
const TYPE_ATTRIBUTES := "ClassifyAttributesLLMNode"

## Where a tool call's result comes from ([method resolve_tool_source]).
enum ToolSource { CANNED, LIVE, MISSING }

const _TEXT_ONLY_TYPES: PackedStringArray = [
	"must_contain", "must_not_contain", "regex_forbid", "regex_match", "word_count",
]

static var _regex_cache: Dictionary = {}
static var _word_re: RegEx = null


# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

## Argument of an attribute-equals check: [code]node|name|value[/code].
static func attribute_arg(node: String, name: String, value: String) -> String:
	return node + "|" + name + "|" + value


## Argument of an attribute-in-range check: [code]node|name|min|max[/code], bounds as [code]0.0000[/code].
static func attribute_score_arg(node: String, name: String, min_value: float, max_value: float) -> String:
	return node + "|" + name + "|" + TextFormat.fixed(min_value, 4) + "|" + TextFormat.fixed(max_value, 4)


## Splits an attribute argument into [code]{ok, node, name, rest}[/code] (at most three parts; [code]rest[/code] is the
## value, or [code]min|max[/code] verbatim).
static func parse_attribute_arg(arg: String) -> Dictionary:
	var parts := arg.split("|", true, 2)
	if parts.size() < 3:
		return {"ok": false, "node": "", "name": "", "rest": arg}
	return {"ok": true, "node": parts[0], "name": parts[1], "rest": parts[2]}


## Argument of an intent-is check: the intent, or [code]node|intent[/code] when a node is named.
static func intent_arg(node: String, intent: String) -> String:
	return intent if node.is_empty() else node + "|" + intent


## Splits an intent argument at the first [code]|[/code] into [code]{node, intent}[/code].
static func parse_intent_arg(arg: String) -> Dictionary:
	var bar := arg.find("|")
	if arg.is_empty() or bar < 0:
		return {"node": "", "intent": arg}
	return {"node": arg.substr(0, bar), "intent": arg.substr(bar + 1)}


## Argument of a word-count check: [code]min|max[/code].
static func word_count_arg(min_words: int, max_words: int) -> String:
	return "%d|%d" % [min_words, max_words]


# ---------------------------------------------------------------------------
# Labels and identity
# ---------------------------------------------------------------------------

## The chip text of a check kind and argument, with [code] (actual)[/code] when [param actual] is set.
static func label_for(kind: String, arg: String, actual: String = "") -> String:
	match kind:
		KIND_MUST_CONTAIN:
			return "must contain \"%s\"" % arg
		KIND_MUST_NOT_CONTAIN:
			return "must not contain \"%s\"" % arg
		KIND_REGEX_FORBID:
			return "forbidden /%s/" % arg
		KIND_REGEX_MATCH:
			return "must match /%s/" % arg
		KIND_INVALID_REGEX:
			return "invalid regex /%s/" % arg
		KIND_MAX_WORDS:
			return ("≤ %s words" % arg) if actual.is_empty() else ("≤ %s words (got %s)" % [arg, actual])
		KIND_WORD_COUNT:
			var parts := arg.split("|")
			var min_words := int(TextFormat.try_parse_int(parts[0] if parts.size() > 0 else "").value)
			var max_words := int(TextFormat.try_parse_int(parts[1] if parts.size() > 1 else "").value)
			var range_text := ""
			if min_words > 0 and max_words > 0:
				range_text = "%d–%d words" % [min_words, max_words]
			elif max_words > 0:
				range_text = "≤ %d words" % max_words
			else:
				range_text = "≥ %d words" % min_words
			return range_text if actual.is_empty() else "%s (got %s)" % [range_text, actual]
		KIND_INTENT_IS:
			var parsed := parse_intent_arg(arg)
			var node := String(parsed.node)
			var base := ("intent is \"%s\"" % parsed.intent) if node.is_empty() \
					else ("%s: intent is \"%s\"" % [node, parsed.intent])
			return _with_actual(base, actual)
		KIND_INTENT_NOT_FOUND:
			return _with_actual("intent not found" if arg.is_empty() else arg + ": intent not found", actual)
		KIND_INTENT_UNSURE:
			return _with_actual("intent is unsure" if arg.is_empty() else arg + ": intent is unsure", actual)
		KIND_INTENT_UNAVAILABLE:
			return _with_actual("intent unavailable", actual)
		KIND_ATTRIBUTE_IS:
			var attr := parse_attribute_arg(arg)
			var attr_node := String(attr.node)
			var attr_base := ("%s is \"%s\"" % [attr.name, attr.rest]) if attr_node.is_empty() \
					else ("%s: %s is \"%s\"" % [attr_node, attr.name, attr.rest])
			return _with_actual(attr_base, actual)
		KIND_ATTRIBUTE_SCORE:
			var score := parse_attribute_arg(arg)
			var who := String(score.name) if String(score.node).is_empty() else "%s: %s" % [score.node, score.name]
			return _with_actual(who + " in " + String(score.rest), actual)
		KIND_ATTRIBUTE_UNAVAILABLE:
			return _with_actual("attribute unavailable", actual)
		KIND_TOOL_CALL:
			var tool_base := ""
			if arg == TOOL_CALL_OTHER_ARG:
				tool_base = "must not call other tools"
			elif arg.is_empty():
				tool_base = "must not call a tool"
			else:
				tool_base = "must call " + arg
			return _with_actual(tool_base, actual)
	return kind


## The kind and argument a check reports under: [code]{kind: String, arg: String}[/code].
static func identity(check: TryllDialogCheck) -> Dictionary:
	if check == null:
		return {"kind": "", "arg": ""}
	match check.get_type_id():
		TryllDialogCheck.TYPE_MUST_CONTAIN:
			return {"kind": KIND_MUST_CONTAIN, "arg": str(check.get("text"))}
		TryllDialogCheck.TYPE_MUST_NOT_CONTAIN:
			return {"kind": KIND_MUST_NOT_CONTAIN, "arg": str(check.get("text"))}
		TryllDialogCheck.TYPE_REGEX_FORBID:
			return {"kind": KIND_REGEX_FORBID, "arg": str(check.get("pattern"))}
		TryllDialogCheck.TYPE_REGEX_MATCH:
			return {"kind": KIND_REGEX_MATCH, "arg": str(check.get("pattern"))}
		TryllDialogCheck.TYPE_WORD_COUNT:
			return {"kind": KIND_WORD_COUNT, "arg": word_count_arg(int(check.get("min")), int(check.get("max")))}
		TryllDialogCheck.TYPE_INTENT_IS:
			return {"kind": KIND_INTENT_IS, "arg": intent_arg(str(check.get("node")), str(check.get("intent")))}
		TryllDialogCheck.TYPE_INTENT_NOT_FOUND:
			return {"kind": KIND_INTENT_NOT_FOUND, "arg": str(check.get("node"))}
		TryllDialogCheck.TYPE_INTENT_UNSURE:
			return {"kind": KIND_INTENT_UNSURE, "arg": str(check.get("node"))}
		TryllDialogCheck.TYPE_ATTRIBUTE_EQUALS:
			return {"kind": KIND_ATTRIBUTE_IS, "arg": attribute_arg(
					str(check.get("node")), str(check.get("name")), str(check.get("value")))}
		TryllDialogCheck.TYPE_ATTRIBUTE_IN_RANGE:
			return {"kind": KIND_ATTRIBUTE_SCORE, "arg": attribute_score_arg(
					str(check.get("node")), str(check.get("name")), float(check.get("min")), float(check.get("max")))}
		TryllDialogCheck.TYPE_CALLS_TOOL:
			return {"kind": KIND_TOOL_CALL, "arg": str(check.get("tool_name"))}
		TryllDialogCheck.TYPE_CALLS_NO_TOOL:
			return {"kind": KIND_TOOL_CALL, "arg": ""}
	return {"kind": check.get_type_id(), "arg": ""}


## The label an authored row shows: the author's note when set, else the generated label.
static func authored_label(check: TryllDialogCheck) -> String:
	if check != null and not check.note.is_empty():
		return check.note
	var id := identity(check)
	return label_for(String(id.kind), String(id.arg))


## Whether [param check] runs on a turn: never when null or disabled; global checks and tool checks
## skip seeded turns; a check with nothing to compare (blank text or pattern, a word count with no
## bound) checks nothing.
static func applies_to(check: TryllDialogCheck, scope: int, seeded: bool) -> bool:
	if check == null or not check.enabled:
		return false
	var type_id := check.get_type_id()
	if seeded and scope == LabData.CheckScope.GLOBAL:
		return false
	if seeded and (type_id == TryllDialogCheck.TYPE_CALLS_TOOL or type_id == TryllDialogCheck.TYPE_CALLS_NO_TOOL):
		return false
	match type_id:
		TryllDialogCheck.TYPE_MUST_CONTAIN, TryllDialogCheck.TYPE_MUST_NOT_CONTAIN:
			return not str(check.get("text")).is_empty()
		TryllDialogCheck.TYPE_REGEX_FORBID, TryllDialogCheck.TYPE_REGEX_MATCH:
			return not str(check.get("pattern")).is_empty()
		TryllDialogCheck.TYPE_WORD_COUNT:
			return int(check.get("min")) > 0 or int(check.get("max")) > 0
	return true


## The authored rows of one turn ([LabCheck]s), in evaluation order: applicable step checks,
## applicable global checks, then (generated turns only) the gate row.
static func authored_checks(script: LabData.ScriptData, step: LabData.StepData, seeded: bool) -> Array:
	var rows: Array = []
	var step_checks: Array = step.checks if step != null else []
	for i in step_checks.size():
		if applies_to(step_checks[i], LabData.CheckScope.STEP, seeded):
			rows.append(_row(LabData.CheckScope.STEP, i, step_checks[i]))
	var globals: Array = script.global_checks if script != null else []
	for i in globals.size():
		if applies_to(globals[i], LabData.CheckScope.GLOBAL, seeded):
			rows.append(_row(LabData.CheckScope.GLOBAL, i, globals[i]))
	if not seeded:
		var gate := LabData.LabCheck.new()
		gate.scope = LabData.CheckScope.GATE
		gate.index = 0
		gate.kind = KIND_TOOL_CALL
		gate.arg = "" if canned_tool_names(step).is_empty() else TOOL_CALL_OTHER_ARG
		gate.label = label_for(KIND_TOOL_CALL, gate.arg)
		rows.append(gate)
	return rows


## True when [param outcome] belongs to [param row]: same scope and same index.
static func matches(outcome: LabData.CheckOutcome, row: LabData.LabCheck) -> bool:
	return outcome != null and row != null and outcome.scope == row.scope and outcome.index == row.index


## Number of white-space separated words (0 for blank text).
static func count_words(text: String) -> int:
	if _word_re == null:
		_word_re = RegEx.new()
		_word_re.compile("(*UCP)\\S+", false)
	return _word_re.search_all(text).size()


## Unique non-empty tool names of the step's canned results, in order.
static func canned_tool_names(step: LabData.StepData) -> PackedStringArray:
	var names := PackedStringArray()
	if step == null:
		return names
	for item: LabData.CannedToolResultData in step.tool_results:
		if item != null and not item.tool_name.is_empty() and not names.has(item.tool_name):
			names.append(item.tool_name)
	return names


## Unique non-empty [code]debug_info.tool_calls[].name[/code], in order.
static func actual_tool_names(debug_info: Variant) -> PackedStringArray:
	var names := PackedStringArray()
	for tool_call: Variant in Json.jarr(Json.jget(debug_info, "tool_calls")):
		var name := Json.jstr(Json.jget(tool_call, "name"))
		if not name.is_empty() and not names.has(name):
			names.append(name)
	return names


# ---------------------------------------------------------------------------
# Evaluation
# ---------------------------------------------------------------------------

## Evaluates one turn. [param absence] is a [code]lab_data.gd[/code] [code]Absence[/code] value ([code]SEEDED[/code] for a
## seeded turn, [code]NONE[/code] when diagnostics are usable). [param use_live_tools] lets the gate accept a call a live
## handler answered; names in [param missing_resumed_tools] were resumed empty and still fail it.
## Returns [code]{status: int (CellStatus OK or CHECK_FAIL), outcomes: Array[CheckOutcome]}[/code].
static func evaluate_step(script: LabData.ScriptData, step: LabData.StepData, answer_text: String,
		debug_info: Variant, absence: int, use_live_tools: bool = false,
		missing_resumed_tools: PackedStringArray = PackedStringArray()) -> Dictionary:
	var seeded := absence == LabData.Absence.SEEDED
	var ctx := _context(answer_text, debug_info, absence)
	var outcomes: Array = []
	var step_checks: Array = step.checks if step != null else []
	for i in step_checks.size():
		if applies_to(step_checks[i], LabData.CheckScope.STEP, seeded):
			outcomes.append(_at(_evaluate_one(step_checks[i], ctx), LabData.CheckScope.STEP, i))
	var globals: Array = script.global_checks if script != null else []
	for i in globals.size():
		if applies_to(globals[i], LabData.CheckScope.GLOBAL, seeded):
			outcomes.append(_at(_evaluate_one(globals[i], ctx), LabData.CheckScope.GLOBAL, i))
	if not seeded:
		outcomes.append(_evaluate_gate(step, ctx, use_live_tools, missing_resumed_tools))
	var status := LabData.CellStatus.OK
	for o: LabData.CheckOutcome in outcomes:
		if not o.passed:
			status = LabData.CellStatus.CHECK_FAIL
			break
	return {"status": status, "outcomes": outcomes}


## One check against plain text, for the types that need nothing else (contain, regex, word count);
## [code]null[/code] for the other types.
static func evaluate_text_only(check: TryllDialogCheck, text: String) -> LabData.CheckOutcome:
	if check == null or not _TEXT_ONLY_TYPES.has(check.get_type_id()):
		return null
	return _evaluate_one(check, _context(text, null, LabData.Absence.SEEDED))


## .NET [code]Regex.IsMatch[/code] verdict of [param pattern] anywhere in [param text]: 1 = match,
## 0 = no match, -1 = the pattern does not compile. Patterns are compiled once and cached.
static func regex_is_match(pattern: String, text: String) -> int:
	var regex := compile_regex(pattern)
	if regex == null:
		return -1
	return 1 if regex.search(text) != null else 0


## [param pattern] compiled the way the Dialog Lab runs it (PCRE2 with [code](*UCP)[/code]), or [code]null[/code]
## when it does not compile. Cached per pattern.
static func compile_regex(pattern: String) -> RegEx:
	if _regex_cache.has(pattern):
		return _regex_cache[pattern]
	var regex := RegEx.new()
	var result: RegEx = regex if regex.compile("(*UCP)" + pattern, false) == OK and regex.is_valid() else null
	_regex_cache[pattern] = result
	return result


## Where a tool call's result comes from: canned always wins; live only when the variant opted in
## and the agent has a handler; otherwise missing (resumed empty, and the gate fails the turn).
static func resolve_tool_source(has_canned: bool, use_live_tools: bool, has_live_handler: bool) -> ToolSource:
	if has_canned:
		return ToolSource.CANNED
	if use_live_tools and has_live_handler:
		return ToolSource.LIVE
	return ToolSource.MISSING


static func _context(text: String, debug_info: Variant, absence: int) -> Dictionary:
	return {
		"text": text,
		"lower": text.to_lower(),
		"words": count_words(text),
		"debug": debug_info,
		"absence": absence,
		"tools": actual_tool_names(debug_info),
		"has_diagnostics": absence == LabData.Absence.NONE and not Json.is_null(debug_info),
	}


static func _row(scope: int, index: int, check: TryllDialogCheck) -> LabData.LabCheck:
	var id := identity(check)
	var row := LabData.LabCheck.new()
	row.scope = scope
	row.index = index
	row.kind = id.kind
	row.arg = id.arg
	row.label = authored_label(check)
	return row


static func _at(o: LabData.CheckOutcome, scope: int, index: int) -> LabData.CheckOutcome:
	o.scope = scope
	o.index = index
	return o


static func _evaluate_one(check: TryllDialogCheck, ctx: Dictionary) -> LabData.CheckOutcome:
	var id := identity(check)
	var kind := String(id.kind)
	var arg := String(id.arg)
	match check.get_type_id():
		TryllDialogCheck.TYPE_MUST_CONTAIN:
			return _result(check, kind, arg, _contains(ctx, str(check.get("text")), bool(check.get("case_sensitive"))))
		TryllDialogCheck.TYPE_MUST_NOT_CONTAIN:
			return _result(check, kind, arg, not _contains(ctx, str(check.get("text")), bool(check.get("case_sensitive"))))
		TryllDialogCheck.TYPE_REGEX_FORBID:
			return _evaluate_regex(check, kind, arg, ctx, str(check.get("pattern")), true)
		TryllDialogCheck.TYPE_REGEX_MATCH:
			return _evaluate_regex(check, kind, arg, ctx, str(check.get("pattern")), false)
		TryllDialogCheck.TYPE_WORD_COUNT:
			var words := int(ctx.words)
			var min_words := int(check.get("min"))
			var max_words := int(check.get("max"))
			var ok := (max_words <= 0 or words <= max_words) and (min_words <= 0 or words >= min_words)
			return _result(check, kind, arg, ok, "" if ok else str(words))
		TryllDialogCheck.TYPE_INTENT_IS:
			return _evaluate_intent(check, kind, arg, ctx, str(check.get("node")), str(check.get("intent")), false)
		TryllDialogCheck.TYPE_INTENT_NOT_FOUND:
			return _evaluate_intent(check, kind, arg, ctx, str(check.get("node")), "", true)
		TryllDialogCheck.TYPE_INTENT_UNSURE:
			return _evaluate_unsure(check, kind, arg, ctx, str(check.get("node")))
		TryllDialogCheck.TYPE_ATTRIBUTE_EQUALS:
			return _evaluate_attribute(check, kind, arg, ctx, str(check.get("node")), str(check.get("name")),
					func(value: String) -> bool: return value == str(check.get("value")))
		TryllDialogCheck.TYPE_ATTRIBUTE_IN_RANGE:
			# Unity compares 32-bit floats; round the bounds the same way so 0.7 accepts "0.7000".
			var lo := TextFormat.to_f32(float(check.get("min")))
			var hi := TextFormat.to_f32(float(check.get("max")))
			return _evaluate_attribute(check, kind, arg, ctx, str(check.get("node")), str(check.get("name")),
					func(value: String) -> bool:
						var parsed := TextFormat.try_parse_float(value)
						var number := TextFormat.to_f32(float(parsed.value))
						return bool(parsed.ok) and number >= lo and number <= hi)
		TryllDialogCheck.TYPE_CALLS_TOOL:
			var called := (ctx.tools as PackedStringArray).has(str(check.get("tool_name")))
			return _result(check, kind, arg, called, "" if called else "not called")
		TryllDialogCheck.TYPE_CALLS_NO_TOOL:
			var tools: PackedStringArray = ctx.tools
			return _result(check, kind, arg, tools.is_empty(), "" if tools.is_empty() else "got " + ", ".join(tools))
	return _result(check, kind, arg, false, "unknown check type")


static func _contains(ctx: Dictionary, needle: String, case_sensitive: bool) -> bool:
	if case_sensitive:
		return String(ctx.text).contains(needle)
	return String(ctx.lower).contains(needle.to_lower())


static func _evaluate_regex(check: TryllDialogCheck, kind: String, arg: String, ctx: Dictionary,
		pattern: String, forbid: bool) -> LabData.CheckOutcome:
	var verdict := regex_is_match(pattern, String(ctx.text))
	if verdict < 0:
		return _result(check, KIND_INVALID_REGEX, arg, false)
	var matched := verdict == 1
	return _result(check, kind, arg, not matched if forbid else matched)


static func _evaluate_gate(step: LabData.StepData, ctx: Dictionary, use_live_tools: bool,
		missing_resumed_tools: PackedStringArray) -> LabData.CheckOutcome:
	var canned := canned_tool_names(step)
	var violations := PackedStringArray()
	for name: String in ctx.tools:
		if not canned.has(name) and (not use_live_tools or missing_resumed_tools.has(name)):
			violations.append(name)
	var o := LabData.CheckOutcome.new()
	o.scope = LabData.CheckScope.GATE
	o.index = 0
	o.check_type = GATE_UNEXPECTED_TOOL_CALL
	o.kind = KIND_TOOL_CALL
	o.arg = "" if canned.is_empty() else TOOL_CALL_OTHER_ARG
	o.passed = violations.is_empty()
	o.actual = "" if violations.is_empty() else ("got " if canned.is_empty() else "unexpected ") + ", ".join(violations)
	o.label = label_for(KIND_TOOL_CALL, o.arg, o.actual)
	return o


static func _evaluate_attribute(check: TryllDialogCheck, kind: String, arg: String, ctx: Dictionary,
		node: String, name: String, accept: Callable) -> LabData.CheckOutcome:
	if not bool(ctx.has_diagnostics):
		return _result(check, KIND_ATTRIBUTE_UNAVAILABLE, arg, false, "diagnostics absent")
	var found := _find_attribute(ctx.debug, node, name)
	if not bool(found.ok):
		return _result(check, KIND_ATTRIBUTE_UNAVAILABLE, arg, false, String(found.unavailable))
	var value := String(found.value)
	var ok := bool(accept.call(value))
	return _result(check, kind, arg, ok, "" if ok else "got " + value)


static func _evaluate_intent(check: TryllDialogCheck, kind: String, arg: String, ctx: Dictionary,
		node: String, intent: String, expect_not_found: bool) -> LabData.CheckOutcome:
	if not bool(ctx.has_diagnostics):
		return _result(check, KIND_INTENT_UNAVAILABLE, arg, false, _absence_actual(int(ctx.absence)))
	var addressed := _address(ctx.debug, node)
	if not bool(addressed.ok):
		return _result(check, KIND_INTENT_UNAVAILABLE, arg, false, String(addressed.unavailable))
	var executions: Array = addressed.executions
	if expect_not_found:
		var accepted: LabIntent.IntentExecution = null
		for e: LabIntent.IntentExecution in executions:
			if e.accepted:
				accepted = e
				break
		if accepted == null:
			return _result(check, kind, arg, true)
		var got := LabIntent.resolve_label(accepted)
		var at := ""
		if accepted.distance != null:
			at = " @ " + LabIntent.format_distance(accepted.distance)
		elif accepted.top_prob != null:
			at = " @ " + LabIntent.format_prob(accepted.top_prob)
		return _result(check, kind, arg, false, "got " + ("found" if got.is_empty() else got) + at)
	var last: LabIntent.IntentExecution = null
	for e: LabIntent.IntentExecution in executions:
		last = e
		if e.accepted and LabIntent.resolve_label(e) == intent:
			return _result(check, kind, arg, true)
	return _result(check, kind, arg, false, _intent_is_actual(last))


static func _evaluate_unsure(check: TryllDialogCheck, kind: String, arg: String, ctx: Dictionary,
		node: String) -> LabData.CheckOutcome:
	if not bool(ctx.has_diagnostics):
		return _result(check, KIND_INTENT_UNAVAILABLE, arg, false, _absence_actual(int(ctx.absence)))
	var addressed := _address(ctx.debug, node)
	if not bool(addressed.ok):
		return _result(check, KIND_INTENT_UNAVAILABLE, arg, false, String(addressed.unavailable))
	var last: LabIntent.IntentExecution = null
	for e: LabIntent.IntentExecution in addressed.executions:
		last = e
		if e.exit_route == "unsure" or e.status == "unsure":
			return _result(check, kind, arg, true)
	return _result(check, kind, arg, false, _intent_is_actual(last))


# A check's outcome. A failing check with an author note keeps the note and appends what happened.
static func _result(check: TryllDialogCheck, kind: String, arg: String, passed: bool,
		actual: String = "") -> LabData.CheckOutcome:
	var o := LabData.CheckOutcome.new()
	o.check_type = check.get_type_id() if check != null else ""
	o.kind = kind
	o.arg = arg
	o.passed = passed
	o.actual = actual
	if check == null or check.note.is_empty():
		o.label = label_for(kind, arg, actual)
	else:
		o.label = check.note if actual.is_empty() else "%s (%s)" % [check.note, actual]
	return o


# Value text of a diagnostics attribute: a string as-is, a bool true|false, a number 0.0000.
static func _attribute_value_text(value: Variant) -> String:
	match Json.kind(value):
		Json.Kind.STRING:
			return String(value)
		Json.Kind.BOOL:
			return "true" if bool(value) else "false"
		Json.Kind.NUMBER:
			return TextFormat.fixed(float(value), 4)
	return ""


static func _find_attribute(debug_info: Variant, node_name: String, attribute_name: String) -> Dictionary:
	var unavailable := "attribute \"%s\" did not run" % attribute_name
	var saw_node := false
	for node: Variant in Json.jarr(Json.jget(debug_info, "nodes")):
		if Json.is_null(node):
			continue
		var name := Json.jstr(Json.jget(node, "name"))
		if not node_name.is_empty() and name != node_name:
			continue
		var type_name := Json.jstr(Json.jget(node, "_type"))
		if not node_name.is_empty() and type_name != TYPE_ATTRIBUTES:
			var what := "unknown node" if type_name.is_empty() else type_name
			return {"ok": false, "value": "", "unavailable": "node \"%s\" is a %s" % [node_name, what]}
		if type_name != TYPE_ATTRIBUTES:
			continue
		saw_node = true
		var attributes: Variant = Json.jpath(node, "diagnostics.output.classification.attributes")
		for attribute: Variant in Json.jarr(attributes):
			if Json.jstr(Json.jget(attribute, "name")) != attribute_name:
				continue
			return {"ok": true, "value": _attribute_value_text(Json.jget(attribute, "value")), "unavailable": ""}
	if not saw_node and not node_name.is_empty():
		unavailable = "node \"%s\" did not run" % node_name
	return {"ok": false, "value": "", "unavailable": unavailable}


static func _address(debug_info: Variant, node: String) -> Dictionary:
	var executions: Array = []
	var nodes := Json.jarr(Json.jget(debug_info, "nodes"))
	if not node.is_empty():
		var any := false
		for i in nodes.size():
			var n: Variant = nodes[i]
			if Json.jstr(Json.jget(n, "name")) != node:
				continue
			any = true
			var type_name := Json.jstr(Json.jget(n, "_type"))
			if not LabIntent.is_classifier_type(type_name):
				var what := "unknown node" if type_name.is_empty() else type_name
				return {"ok": false, "executions": [], "unavailable": "node \"%s\" is a %s" % [node, what]}
			executions.append(LabIntent.parse_one(i, n))
		if not any:
			return {"ok": false, "executions": [], "unavailable": "no classifier ran this turn"}
		return {"ok": true, "executions": executions, "unavailable": ""}
	for i in nodes.size():
		var n: Variant = nodes[i]
		if not LabIntent.is_classifier_type(Json.jstr(Json.jget(n, "_type"))):
			continue
		executions.append(LabIntent.parse_one(i, n))
	if executions.is_empty():
		return {"ok": false, "executions": [], "unavailable": "no classifier ran this turn"}
	return {"ok": true, "executions": executions, "unavailable": ""}


static func _absence_actual(absence: int) -> String:
	if absence == LabData.Absence.NONE:
		return "diagnostics absent"
	return "diagnostics absent: " + LabData.absence_name(absence)


static func _intent_is_actual(e: LabIntent.IntentExecution) -> String:
	if e == null:
		return "got nothing"
	if not e.accepted:
		var rejected := LabIntent.resolve_label(e)
		var reason := "not_found" if e.not_found_reason.is_empty() else e.not_found_reason
		if rejected.is_empty():
			return "got not_found: " + reason
		var text := "got not_found: %s, top-1 \"%s\"" % [reason, rejected]
		if e.distance != null:
			text += " @ " + LabIntent.format_distance(e.distance)
		return text
	var got := LabIntent.resolve_label(e)
	return "got " + ("found" if got.is_empty() else got)


static func _with_actual(base: String, actual: String) -> String:
	return base if actual.is_empty() else base + " (" + actual + ")"
