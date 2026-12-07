# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Loads a Dialog Lab JSONL file, format 4 or the legacy format 3, into a read-only run (spec 06 3.8).
##
## [method try_load] returns a [code]lab_data.gd[/code] [code]RunResult[/code] for display only: it does not recreate
## assets, agents or a runnable config. Every error text is the Unity one, word for word. The
## statistics block of the header is never trusted; callers recompute it from the samples
## ([code]lab_statistics.gd[/code] [code]compute[/code]).
## [br][br]
## Format 3 predates typed checks. Its fixed step fields ([code]must_contain[][/code], [code]max_words[/code],
## [code]intent_checks[][/code], ...) migrate to typed checks exactly as an old Unity asset does
## ([method from_legacy_step], [method from_legacy_global]), and its recorded failures are tied to the
## migrated checks ([method map_v3_outcomes]): on a turn whose checks ran, every check with no failure
## passed, because format 3 evaluated all of them.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabChecks := preload("res://addons/tryll/editor/dialog_lab/core/lab_checks.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const LabCheckJson := preload("res://addons/tryll/editor/dialog_lab/io/lab_check_json.gd")
const LabExport := preload("res://addons/tryll/editor/dialog_lab/io/lab_export.gd")

## The pre-typed-check format, still readable.
const LEGACY_FORMAT_VERSION := 3
## Title of the import file dialog.
const DIALOG_TITLE := "Import Dialog Lab run"

static var _blank_re: RegEx = null


## Parses [param text]. Returns [code]{ok: bool, run: RunResult or null, error: String}[/code]; on failure
## [code]error[/code] is one of the spec 06 3.8 messages ([code]File is empty.[/code],
## [code]Line 3: duplicate cell A1:0:2.[/code], ...).
static func try_load(text: String) -> Dictionary:
	if _is_blank(text):
		return _fail("File is empty.")
	var lines := PackedStringArray()
	for line: String in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		if not line.is_empty():
			lines.append(line)
	if lines.is_empty():
		return _fail("File has no JSONL lines.")

	var parsed_header := Json.parse(lines[0])
	var header: Variant = parsed_header.value
	if not bool(parsed_header.ok) or not (header is Dictionary):
		var reason := String(parsed_header.error) if not bool(parsed_header.ok) else "expected object"
		return _fail("Line 1: invalid header JSON (%s)." % reason)

	var format := Json.jint(Json.jget(header, "format_version"), 0)
	if format != LabExport.FORMAT_VERSION and format != LEGACY_FORMAT_VERSION:
		if format < LEGACY_FORMAT_VERSION:
			return _fail("Unsupported format_version %d. Re-export from a current Dialog Lab (format %d)." % [
				format, LabExport.FORMAT_VERSION])
		return _fail("Unsupported format_version %d (this Lab reads formats %d and %d)." % [
			format, LEGACY_FORMAT_VERSION, LabExport.FORMAT_VERSION])
	var legacy := format == LEGACY_FORMAT_VERSION
	if Json.jstr(Json.jget(header, "kind"), "") != LabExport.KIND:
		return _fail("Line 1: kind must be \"dialog_lab_run\".")

	var dialogues: Array = []
	if legacy:
		var script_obj: Variant = Json.jget(header, "script")
		if not (script_obj is Dictionary):
			return _fail("Line 1: missing script object.")
		var v3 := _parse_script_v3(script_obj)
		if v3.script == null:
			return _fail(String(v3.error))
		dialogues.append(v3.script)
	else:
		var dialogue_arr := Json.jarr(Json.jget(header, "dialogues"))
		if dialogue_arr.is_empty():
			return _fail("Line 1: dialogues array is empty.")
		for d in dialogue_arr.size():
			var v4 := _parse_script_v4(dialogue_arr[d])
			if v4.script == null:
				var message := String(v4.error)
				if dialogue_arr.size() > 1:
					message = message.replace("Line 1: ", "Line 1: dialogue %d: " % (d + 1))
				return _fail(message)
			dialogues.append(v4.script)

	var variants_arr := Json.jarr(Json.jget(header, "variants"))
	if variants_arr.is_empty():
		return _fail("Line 1: variants array is empty.")

	var started := _parse_time(Json.jstr(Json.jget(header, "started_at"), ""))
	var snapshot := LabData.RunSnapshot.new()
	snapshot.run_id = Json.jstr(Json.jget(header, "run_id"), "")
	snapshot.captured_at_ticks = started
	snapshot.dialogues = dialogues
	snapshot.repeats = maxi(1, Json.jint(Json.jget(header, "repeats"), 1))
	snapshot.base_seed = maxi(1, Json.jint(Json.jget(header, "base_seed"), 1))
	snapshot.default_agent_name = Json.jstr(Json.jget(header, "default_agent_name"), "")
	snapshot.settings_asset_name = Json.jstr(Json.jget(header, "settings_asset_name"), "")
	for i in variants_arr.size():
		snapshot.variants.append(_parse_variant(variants_arr[i], i))

	var server_obj: Variant = Json.jget(header, "server")
	var server := LabData.ServerIdentity.new()
	server.exe_path = Json.jstr(Json.jget(server_obj, "exe_path"), "")
	server.build_config = Json.jstr(Json.jget(server_obj, "build_config"), "")
	server.version = Json.jstr(Json.jget(server_obj, "version"), "")
	server.run_id = Json.jstr(Json.jget(server_obj, "run_id"), "")
	server.managed = Json.jbool(Json.jget(server_obj, "managed"), false)

	var run := LabData.RunResult.new()
	run.snapshot = snapshot
	run.server = server
	run.started_at_ticks = started
	run.completed_at_ticks = _parse_time(Json.jstr(Json.jget(header, "completed_at"), ""))
	run.status = LabData.parse_run_status(Json.jstr(Json.jget(header, "status"), "completed"))
	var issues := PackedStringArray()
	for item: Variant in Json.jarr(Json.jget(header, "issues")):
		var issue := Json.jstr(item, "")
		if not issue.is_empty():
			issues.append(issue)
	run.issues = issues

	var samples_by_id: Dictionary = {}
	var seen_keys: Dictionary = {}
	var total_steps := snapshot.total_steps()
	for li in range(1, lines.size()):
		var line_no := li + 1
		var parsed_turn := Json.parse(lines[li])
		var turn_obj: Variant = parsed_turn.value
		if not bool(parsed_turn.ok) or not (turn_obj is Dictionary):
			var turn_reason := String(parsed_turn.error) if not bool(parsed_turn.ok) else "expected object"
			return _fail("Line %d: invalid turn JSON (%s)." % [line_no, turn_reason])

		var sample_id := Json.jstr(Json.jget(turn_obj, "sample_id"), "")
		# Absent in format 3, which had one script.
		var dialogue_index := Json.jint(Json.jget(turn_obj, "dialogue_index"), 0)
		if dialogue_index < 0 or dialogue_index >= dialogues.size():
			return _fail("Line %d: dialogue_index out of range." % line_no)
		var script: LabData.ScriptData = dialogues[dialogue_index]
		var turn_index := Json.jint(Json.jget(turn_obj, "turn_index"), -1)
		if sample_id.is_empty() or turn_index < 0 or turn_index >= script.steps.size():
			return _fail("Line %d: invalid sample_id/turn_index." % line_no)
		var flat_index := snapshot.turn_offset(dialogue_index) + turn_index

		var key := "%s:%d:%d" % [sample_id, dialogue_index, turn_index]
		if seen_keys.has(key):
			return _fail("Line %d: duplicate cell %s." % [line_no, key])
		seen_keys[key] = true

		var sample: LabData.SampleResult = samples_by_id.get(sample_id)
		if sample == null:
			var variant_index := Json.jint(Json.jget(turn_obj, "variant_index"), 0)
			if variant_index < 0 or variant_index >= snapshot.variants.size():
				return _fail("Line %d: variant_index out of range." % line_no)
			var variant: LabData.VariantSnapshot = snapshot.variants[variant_index]
			sample = LabData.SampleResult.new()
			sample.sample_id = sample_id
			sample.variant_index = variant_index
			sample.variant_label = Json.jstr(Json.jget(turn_obj, "variant_label"), variant.label)
			sample.variant_swatch = variant.swatch
			sample.repeat = Json.jint(Json.jget(turn_obj, "repeat"), 0)
			sample.seed = Json.jint(Json.jget(turn_obj, "seed"), 0)
			sample.turns = []
			sample.turns.resize(total_steps)
			samples_by_id[sample_id] = sample

		var record := LabData.TurnRecord.new()
		record.dialogue_index = dialogue_index
		record.turn_index = turn_index
		record.seeded = Json.jbool(Json.jget(turn_obj, "seeded"), false)
		record.user_text = Json.jstr(Json.jget(turn_obj, "user_text"), "")
		record.answer_text = Json.jstr(Json.jget(turn_obj, "answer_text"), "")
		record.status = LabData.parse_cell_status(Json.jstr(Json.jget(turn_obj, "status"), "Ok"))
		record.error_message = Json.jstr(Json.jget(turn_obj, "error"), "") if Json.has_key(turn_obj, "error") else ""
		record.duration_ms = Json.jint(Json.jget(turn_obj, "duration_ms"), 0)
		record.ttft_ms = Json.jint(Json.jget(turn_obj, "ttft_ms"), 0)
		record.tokens_generated = Json.jint(Json.jget(turn_obj, "tokens_generated"), 0)
		record.words = LabChecks.count_words(record.answer_text)
		if legacy:
			record.check_outcomes = map_v3_outcomes(script, turn_index, record, _parse_v3_failures(turn_obj))
		else:
			record.check_outcomes = LabCheckJson.read_outcomes(Json.jget(turn_obj, "check_outcomes"))
		var debug: Variant = Json.jget(turn_obj, "debug_info")
		if not Json.is_null(debug):
			record.debug_info = debug
			record.debug_info_raw = Json.stringify(debug)
		sample.turns[flat_index] = record

	# Rectangular completeness: every sample must have every turn of every dialogue.
	var samples: Array = []
	for sample_key: Variant in samples_by_id:
		var sample: LabData.SampleResult = samples_by_id[sample_key]
		for d in dialogues.size():
			var offset := snapshot.turn_offset(d)
			for ti in (dialogues[d] as LabData.ScriptData).steps.size():
				if sample.turns[offset + ti] == null:
					if dialogues.size() > 1:
						return _fail("Sample %s is missing dialogue_index %d turn_index %d." % [sample.sample_id, d, ti])
					return _fail("Sample %s is missing turn_index %d." % [sample.sample_id, ti])
		samples.append(sample)

	# Stable order (an insertion sort, like Unity's OrderBy): by variant index, then repeat.
	var ordered: Array = []
	for sample: LabData.SampleResult in samples:
		var at := ordered.size()
		while at > 0 and _sample_before(sample, ordered[at - 1]):
			at -= 1
		ordered.insert(at, sample)
	run.samples = ordered

	if run.samples.is_empty():
		return _fail("File has a header but no turn records.")
	return {"ok": true, "run": run, "error": ""}


## Reads [param path] as UTF-8 and runs [method try_load] on it. A file that cannot be opened gives
## [code]{ok: false, error: "Cannot read '<path>': <error name>"}[/code].
static func load_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _fail("Cannot read '%s': %s" % [path, error_string(ERR_FILE_NOT_FOUND)])
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty() and FileAccess.get_open_error() != OK:
		return _fail("Cannot read '%s': %s" % [path, error_string(FileAccess.get_open_error())])
	return try_load(bytes.get_string_from_utf8())


## Ties format-3 failures ([param failures], identified by kind and argument) to the authored check
## rows of turn [param turn_index] of [param script]. The first remaining failure that matches a row
## takes that row's scope, index and check type and stays failed; a row with no failure becomes a
## passing outcome only when the turn's checks ran (status Ok or CheckFail); failures that match no row
## (a label-only record, or a global pattern on a seeded turn) are appended with scope step and index -1
## so the cell stays failed. Returns the outcomes ([code]CheckOutcome[/code]s) in row order.
static func map_v3_outcomes(script: LabData.ScriptData, turn_index: int, record: LabData.TurnRecord,
		failures: Array) -> Array:
	var step: LabData.StepData = script.steps[turn_index]
	var evaluated := record.status == LabData.CellStatus.OK or record.status == LabData.CellStatus.CHECK_FAIL
	var remaining: Array = failures.duplicate()
	var outcomes: Array = []
	for row: LabData.LabCheck in LabChecks.authored_checks(script, step, record.seeded):
		var check_type := _check_type_at(script, step, row)
		var failure: LabData.CheckOutcome = null
		for candidate: LabData.CheckOutcome in remaining:
			if _v3_failure_matches(candidate, row):
				failure = candidate
				break
		if failure != null:
			remaining.erase(failure)
			failure.scope = row.scope
			failure.index = row.index
			failure.check_type = check_type
			failure.passed = false
			outcomes.append(failure)
		elif evaluated:
			var passed := LabData.CheckOutcome.new()
			passed.scope = row.scope
			passed.index = row.index
			passed.check_type = check_type
			passed.kind = row.kind
			passed.arg = row.arg
			passed.passed = true
			passed.label = row.label
			outcomes.append(passed)
	for f: LabData.CheckOutcome in remaining:
		f.scope = LabData.CheckScope.STEP
		f.index = -1
		f.passed = false
		outcomes.append(f)
	return outcomes


## The typed checks of a format-3 step object, in migration order: [code]must_contain[][/code],
## [code]must_not_contain[][/code], [code]regex_forbid[][/code] (empty strings skipped), a word count with that maximum
## when [code]max_words[/code] > 0, the intent checks ([code]expect_not_found[/code] gives an intent-not-found check),
## the attribute checks ([code]score_range[/code] gives an in-range check), and on a generated step
## ([param generated]) one calls-tool check per unique non-empty canned tool name.
static func from_legacy_step(step: Variant, generated: bool) -> Array:
	var checks: Array = []
	for text: String in _strings(Json.jget(step, "must_contain")):
		if not text.is_empty():
			checks.append(_make_check(TryllDialogCheck.TYPE_MUST_CONTAIN, {"text": text}))
	for text: String in _strings(Json.jget(step, "must_not_contain")):
		if not text.is_empty():
			checks.append(_make_check(TryllDialogCheck.TYPE_MUST_NOT_CONTAIN, {"text": text}))
	for pattern: String in _strings(Json.jget(step, "regex_forbid")):
		if not pattern.is_empty():
			checks.append(_make_check(TryllDialogCheck.TYPE_REGEX_FORBID, {"pattern": pattern}))
	var max_words := Json.jint(Json.jget(step, "max_words"), 0)
	if max_words > 0:
		checks.append(_make_check(TryllDialogCheck.TYPE_WORD_COUNT, {"max": max_words}))
	for c: Variant in Json.jarr(Json.jget(step, "intent_checks")):
		var node := Json.jstr(Json.jget(c, "node"), "")
		if Json.jbool(Json.jget(c, "expect_not_found"), false):
			checks.append(_make_check(TryllDialogCheck.TYPE_INTENT_NOT_FOUND, {"node": node}))
		else:
			checks.append(_make_check(TryllDialogCheck.TYPE_INTENT_IS, {
				"node": node, "intent": Json.jstr(Json.jget(c, "intent"), "")}))
	for c: Variant in Json.jarr(Json.jget(step, "attribute_checks")):
		var node := Json.jstr(Json.jget(c, "node"), "")
		var attribute := Json.jstr(Json.jget(c, "name"), "")
		if Json.jbool(Json.jget(c, "score_range"), false):
			checks.append(_make_check(TryllDialogCheck.TYPE_ATTRIBUTE_IN_RANGE, {
				"node": node, "name": attribute,
				"min": TextFormat.to_f32(Json.jnum(Json.jget(c, "score_min"), 0.0)),
				"max": TextFormat.to_f32(Json.jnum(Json.jget(c, "score_max"), 0.0))}))
		else:
			checks.append(_make_check(TryllDialogCheck.TYPE_ATTRIBUTE_EQUALS, {
				"node": node, "name": attribute, "value": Json.jstr(Json.jget(c, "value"), "")}))
	if generated:
		var seen: Dictionary = {}
		for t: Variant in Json.jarr(Json.jget(step, "tool_results")):
			var tool_name := Json.jstr(Json.jget(t, "tool_name"), "")
			if not tool_name.is_empty() and not seen.has(tool_name):
				seen[tool_name] = true
				checks.append(_make_check(TryllDialogCheck.TYPE_CALLS_TOOL, {"tool_name": tool_name}))
	return checks


## The typed global checks of a format-3 script's [code]global_regex_forbid[][/code]: one regex-forbid check
## per non-empty pattern.
static func from_legacy_global(patterns: Variant) -> Array:
	var checks: Array = []
	for pattern: String in _strings(patterns):
		if not pattern.is_empty():
			checks.append(_make_check(TryllDialogCheck.TYPE_REGEX_FORBID, {"pattern": pattern}))
	return checks


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

static func _parse_script_v4(script_obj: Variant) -> Dictionary:
	var script := LabData.ScriptData.new()
	script.name = Json.jstr(Json.jget(script_obj, "name"), "")
	script.description = Json.jstr(Json.jget(script_obj, "description"), "")
	script.seed_turn_count = Json.jint(Json.jget(script_obj, "seed_turn_count"), 0)
	var check_error := LabCheckJson.try_read_list(Json.jget(script_obj, "global_checks"), script.global_checks)
	if not check_error.is_empty():
		return {"script": null, "error": "Line 1: global_checks: %s." % check_error}
	var steps := Json.jarr(Json.jget(script_obj, "steps"))
	for i in steps.size():
		var s: Variant = steps[i]
		var step := LabData.StepData.new()
		step.user = Json.jstr(Json.jget(s, "user"), "")
		step.assistant = Json.jstr(Json.jget(s, "assistant"), "")
		step.tool_results = _parse_tool_results(s)
		check_error = LabCheckJson.try_read_list(Json.jget(s, "checks"), step.checks)
		if not check_error.is_empty():
			return {"script": null, "error": "Line 1: step %d checks: %s." % [i + 1, check_error]}
		script.steps.append(step)
	return _validate_shape(script)


static func _parse_script_v3(script_obj: Variant) -> Dictionary:
	var script := LabData.ScriptData.new()
	script.name = Json.jstr(Json.jget(script_obj, "name"), "")
	script.description = Json.jstr(Json.jget(script_obj, "description"), "")
	script.seed_turn_count = Json.jint(Json.jget(script_obj, "seed_turn_count"), 0)
	# Absent in files written before script-level patterns existed; empty is what those runs used.
	script.global_checks = from_legacy_global(Json.jget(script_obj, "global_regex_forbid"))
	var steps := Json.jarr(Json.jget(script_obj, "steps"))
	for i in steps.size():
		var s: Variant = steps[i]
		var step := LabData.StepData.new()
		step.user = Json.jstr(Json.jget(s, "user"), "")
		step.assistant = Json.jstr(Json.jget(s, "assistant"), "")
		step.checks = from_legacy_step(s, i >= script.seed_turn_count)
		step.tool_results = _parse_tool_results(s)
		script.steps.append(step)
	return _validate_shape(script)


static func _validate_shape(script: LabData.ScriptData) -> Dictionary:
	if script.steps.is_empty():
		return {"script": null, "error": "Line 1: script.steps is empty."}
	if script.seed_turn_count < 0 or script.seed_turn_count > script.steps.size():
		return {"script": null, "error": "Line 1: invalid script.seed_turn_count."}
	return {"script": script, "error": ""}


static func _parse_tool_results(step: Variant) -> Array:
	var result: Array = []
	for t: Variant in Json.jarr(Json.jget(step, "tool_results")):
		var canned := LabData.CannedToolResultData.new()
		canned.tool_name = Json.jstr(Json.jget(t, "tool_name"), "")
		canned.result = Json.jstr(Json.jget(t, "result"), "")
		result.append(canned)
	return result


static func _parse_variant(v: Variant, i: int) -> LabData.VariantSnapshot:
	var vs := LabData.VariantSnapshot.new()
	vs.index = Json.jint(Json.jget(v, "index"), i)
	vs.label = Json.jstr(Json.jget(v, "label"), "Variant %d" % (i + 1))
	vs.swatch = LabData.variant_swatch(i)
	vs.agent_name = Json.jstr(Json.jget(v, "agent"), "")
	vs.agent_is_override = Json.jbool(Json.jget(v, "agent_is_override"), false)
	vs.workflow_asset_name = Json.jstr(Json.jget(v, "workflow_asset"), "")
	vs.graph_start_node = Json.jstr(Json.jget(v, "graph_start_node"), "")
	vs.default_model_name = Json.jstr(Json.jget(v, "default_model_name"), "")
	var model_names := PackedStringArray()
	for item: Variant in Json.jarr(Json.jget(v, "model_names")):
		model_names.append(Json.jstr(item, ""))
	vs.model_names = model_names
	# Absent in files written before the Lab honoured the agent's setting; true is what they ran with.
	vs.maintain_dialogue_history = Json.jbool(Json.jget(v, "maintain_dialogue_history"), true)
	# Absent before the live-tools opt-in; false is what those runs used.
	vs.use_live_tools = Json.jbool(Json.jget(v, "use_live_tools"), false)
	# Absent before per-variant models; empty means default_model_name is the workflow's.
	vs.model_override = Json.jstr(Json.jget(v, "model_override"), "")
	for n: Variant in Json.jarr(Json.jget(v, "nodes")):
		var summary := LabData.NodeSummary.new()
		summary.name = Json.jstr(Json.jget(n, "name"), "")
		summary.type = Json.jstr(Json.jget(n, "type"), "")
		vs.nodes.append(summary)
	for o: Variant in Json.jarr(Json.jget(v, "overrides")):
		vs.overrides.append(LabData.ParamOverride.make(
			Json.jstr(Json.jget(o, "node"), ""), Json.jstr(Json.jget(o, "field"), ""), Json.jstr(Json.jget(o, "value"), "")))
	return vs


static func _parse_v3_failures(turn_obj: Variant) -> Array:
	var result: Array = []
	var details := Json.jarr(Json.jget(turn_obj, "failed_check_details"))
	if not details.is_empty():
		for d: Variant in details:
			var o := LabData.CheckOutcome.new()
			o.kind = Json.jstr(Json.jget(d, "kind"), "")
			o.arg = Json.jstr(Json.jget(d, "arg"), "")
			o.actual = Json.jstr(Json.jget(d, "actual"), "") if Json.has_key(d, "actual") else ""
			o.label = Json.jstr(Json.jget(d, "label"), "")
			result.append(o)
		return result
	# Fallback: labels only (format-3 writers did not produce this, but older files might).
	for item: Variant in Json.jarr(Json.jget(turn_obj, "failed_checks")):
		var label_only := LabData.CheckOutcome.new()
		label_only.label = Json.jstr(item, "")
		result.append(label_only)
	return result


static func _check_type_at(script: LabData.ScriptData, step: LabData.StepData, row: LabData.LabCheck) -> String:
	match row.scope:
		LabData.CheckScope.GATE:
			return LabChecks.GATE_UNEXPECTED_TOOL_CALL
		LabData.CheckScope.GLOBAL:
			return (script.global_checks[row.index] as TryllDialogCheck).get_type_id()
	return (step.checks[row.index] as TryllDialogCheck).get_type_id()


# The format-3 kind folds: a malformed pattern failed as invalid_regex, an absent classifier as
# *_unavailable, a word limit as max_words, and both "must not call" forms of the tool assertion are
# now the gate.
static func _v3_failure_matches(f: LabData.CheckOutcome, row: LabData.LabCheck) -> bool:
	if row.scope == LabData.CheckScope.GATE:
		return f.kind == LabChecks.KIND_TOOL_CALL and (f.arg.is_empty() or f.arg == LabChecks.TOOL_CALL_OTHER_ARG)
	if _arg_for(f) != row.arg:
		return false
	match f.kind:
		LabChecks.KIND_INVALID_REGEX:
			return row.kind == LabChecks.KIND_REGEX_FORBID
		LabChecks.KIND_MAX_WORDS:
			return row.kind == LabChecks.KIND_WORD_COUNT
		LabChecks.KIND_INTENT_UNAVAILABLE:
			return row.kind == LabChecks.KIND_INTENT_IS or row.kind == LabChecks.KIND_INTENT_NOT_FOUND \
					or row.kind == LabChecks.KIND_INTENT_UNSURE
		LabChecks.KIND_ATTRIBUTE_UNAVAILABLE:
			return row.kind == LabChecks.KIND_ATTRIBUTE_IS or row.kind == LabChecks.KIND_ATTRIBUTE_SCORE
		LabChecks.KIND_TOOL_CALL:
			return row.kind == LabChecks.KIND_TOOL_CALL and not f.arg.is_empty()
	return f.kind == row.kind


# A max_words failure's arg is the bare limit; the migrated word count check reports as "0|limit".
static func _arg_for(f: LabData.CheckOutcome) -> String:
	if f.kind == LabChecks.KIND_MAX_WORDS:
		var parsed := TextFormat.try_parse_int(f.arg)
		if bool(parsed.ok):
			return LabChecks.word_count_arg(0, int(parsed.value))
	return f.arg


static func _make_check(type_id: String, fields: Dictionary) -> TryllDialogCheck:
	var check := TryllDialogCheck.create(type_id)
	for key: String in fields:
		check.set(key, fields[key])
	return check


static func _strings(value: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	for item: Variant in Json.jarr(value):
		result.append(Json.jstr(item, ""))
	return result


# Round-trip date to ticks; an empty or unreadable date reads as now (Unity's fallback).
static func _parse_time(text: String) -> int:
	if not text.is_empty():
		var parsed := TextFormat.parse_iso_utc(text)
		if bool(parsed.ok):
			return int(parsed.ticks)
	return TextFormat.now_ticks()


# Strictly before (equal keys keep their order).
static func _sample_before(a: LabData.SampleResult, b: LabData.SampleResult) -> bool:
	if a.variant_index != b.variant_index:
		return a.variant_index < b.variant_index
	return a.repeat < b.repeat


# .NET string.IsNullOrWhiteSpace: empty, or only Unicode white space (no-break space included).
static func _is_blank(text: String) -> bool:
	if _blank_re == null:
		_blank_re = RegEx.new()
		_blank_re.compile("(*UCP)^\\s*$", false)
	return _blank_re.search(text) != null


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "run": null, "error": message}
