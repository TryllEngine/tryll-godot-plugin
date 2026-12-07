# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The verdict of a headless Dialog Lab run (spec 06 3.10): exit code, summary JSON and log lines.
##
## [method build] is pure, so tests pin it without a server, and the JSON is byte-identical to Unity's
## [code]TryllDialogLabBatchSummary[/code] and Unreal's [code]FTryllDialogLabBatchSummary[/code]:
## [code]{"format":1,"status":"...","exit_code":n,"run_id":"...","stats":{...}|null,"thresholds":[{"metric":"...",
## "required":x,"actual":y,"basis":"point|lower_bound","passed":bool}...],"issues":["..."]}[/code], numbers as
## [code]0.####[/code].
## [br][br]
## Exit codes: [constant EXIT_PASSED] (0), [constant EXIT_THRESHOLD_MISSED] (1), [constant EXIT_RUN_FAILED] (2).
## A run that did not start, did not complete, had generated turns end in an error or not run, or asks
## for a lower-bound gate without intervals is a failure (exit 2); the failure is added to the issues
## and a [code]completed[/code] status becomes [code]failed[/code]. Otherwise each set threshold gates the
## [b]first[/b] variant: [code]actual = use_lower_bound ? rate.low : rate.rate[/code], passing when
## [code]actual >= required - 1e-12[/code].

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabStatistics := preload("res://addons/tryll/editor/dialog_lab/core/lab_statistics.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const LabBatchConfig := preload("res://addons/tryll/editor/dialog_lab/io/lab_batch_config.gd")

## Every threshold passed.
const EXIT_PASSED := 0
## At least one threshold was missed.
const EXIT_THRESHOLD_MISSED := 1
## The run could not start or finish, or its results are incomplete.
const EXIT_RUN_FAILED := 2
## Tolerance of the threshold comparison.
const THRESHOLD_EPSILON := 1e-12
## Log prefix of the headless batch.
const LOG_PREFIX := "[TryllDialogLab] "
## Name of the summary written when a run cannot start.
const FAILED_SUMMARY_FILE := "failed.summary.json"


## A run's verdict.
class Summary:
	extends RefCounted
	## [constant EXIT_PASSED], [constant EXIT_THRESHOLD_MISSED] or [constant EXIT_RUN_FAILED].
	var exit_code: int = EXIT_PASSED
	## The summary JSON written next to the JSONL ([code]<run_id>.summary.json[/code]).
	var json: String = ""
	## Log lines: one per gated threshold, then the final verdict line.
	var lines: PackedStringArray = PackedStringArray()


## The verdict of [param run] (a [code]lab_data.gd[/code] [code]RunResult[/code], or [code]null[/code] when the run never
## started) against [param config] (a [code]lab_batch_config.gd[/code] [code]Config[/code]; [code]null[/code] gates
## nothing). [param failure] is why the run could not start or finish, or [code]""[/code] when it ran.
static func build(run: LabData.RunResult, config: Variant, failure: String = "") -> Summary:
	var summary := Summary.new()
	var issues := PackedStringArray()
	if run != null:
		issues.append_array(run.issues)
	var status := "failed" if run == null else LabData.run_status_name(run.status)
	var stats: LabStatistics.Stats = LabStatistics.compute(run) if run != null else null
	var use_lower_bound := config != null and bool(config.use_lower_bound)

	var ran_to_end := failure.is_empty() and run != null and run.status == LabData.RunStatus.COMPLETED
	if not ran_to_end and failure.is_empty():
		failure = "The run did not start." if run == null else "The run ended as %s." % status
	# A run can complete with part of it broken: a dialogue whose agent could not be created, a failed
	# reseed or rewind, a turn the server errored. Those cells are Error or not run, never a check failure,
	# so they are the rig failing, not the NPC.
	if ran_to_end and failure.is_empty():
		failure = infrastructure_failure(stats)
	# The config refuses this up front; a run that still has fewer seeds per variant (an imported or
	# synthesised one) must not gate on a bound its own stats omit.
	if ran_to_end and failure.is_empty() and use_lower_bound and not stats.intervals_available():
		failure = LabBatchConfig.lower_bound_seeds_error(stats.min_seeds(), "run")
	if not failure.is_empty():
		ran_to_end = false
		issues.append(failure)
		if status == "completed":
			status = "failed"

	var checks := PackedStringArray()
	var lines := PackedStringArray()
	var missed := 0
	if ran_to_end and config != null:
		var basis := "lower_bound" if use_lower_bound else "point"
		var first: LabStatistics.VariantStats = stats.variants[0] if not stats.variants.is_empty() else null
		var gates := [
			["turns_passed", config.turns_passed, LabStatistics.METRIC_TURNS],
			["checks_passed", config.checks_passed, LabStatistics.METRIC_CHECKS],
			["clean_dialogues", config.clean_dialogues, LabStatistics.METRIC_CLEAN_DIALOGUES],
		]
		for gate: Array in gates:
			var required: Variant = gate[1]
			if required == null or first == null:
				continue
			var rate: LabStatistics.Rate = first.metric(String(gate[2]))
			var actual := rate.low() if use_lower_bound else rate.rate()
			var passed := actual >= float(required) - THRESHOLD_EPSILON
			if not passed:
				missed += 1
			checks.append("{\"metric\":\"%s\",\"required\":%s,\"actual\":%s,\"basis\":\"%s\",\"passed\":%s}" % [
				gate[0], num(float(required)), num(actual), basis, "true" if passed else "false"])
			lines.append("%s: %s %s %s (%s) %s" % [
				gate[0], num(actual), ">=" if passed else "<", num(float(required)), basis, "PASS" if passed else "FAIL"])

	if not ran_to_end:
		summary.exit_code = EXIT_RUN_FAILED
	elif missed > 0:
		summary.exit_code = EXIT_THRESHOLD_MISSED
	else:
		summary.exit_code = EXIT_PASSED
	match summary.exit_code:
		EXIT_PASSED:
			lines.append("Dialog Lab: PASS (exit %d)" % EXIT_PASSED)
		EXIT_THRESHOLD_MISSED:
			lines.append("Dialog Lab: FAIL, %d threshold%s missed (exit %d)" % [
				missed, "" if missed == 1 else "s", EXIT_THRESHOLD_MISSED])
		_:
			lines.append("Dialog Lab: ERROR, %s (exit %d)" % [failure, EXIT_RUN_FAILED])

	summary.lines = lines
	var quoted_issues := PackedStringArray()
	for issue: String in issues:
		quoted_issues.append(TextFormat.quote(issue))
	var run_id := run.snapshot.run_id if run != null and run.snapshot != null else ""
	summary.json = "{" \
			+ "\"format\":%d,\"status\":\"%s\",\"exit_code\":%d," % [LabBatchConfig.FORMAT, status, summary.exit_code] \
			+ "\"run_id\":%s," % TextFormat.quote(run_id) \
			+ "\"stats\":%s," % (stats.to_json() if stats != null else "null") \
			+ "\"thresholds\":[%s]," % ",".join(checks) \
			+ "\"issues\":[%s]" % ",".join(quoted_issues) \
			+ "}"
	return summary


## The infrastructure failure of a completed run, or [code]""[/code] when every generated turn ran and none
## errored: [code]<errors> generated turn(s) ended in an error and <not_run> did not run; the results are
## incomplete (see the other issues).[/code]
static func infrastructure_failure(stats: LabStatistics.Stats) -> String:
	var errors := 0
	var not_run := 0
	for v: LabStatistics.VariantStats in stats.variants:
		errors += v.errors
		not_run += v.not_run
	if errors == 0 and not_run == 0:
		return ""
	return "%d generated turn(s) ended in an error and %d did not run; " % [errors, not_run] \
			+ "the results are incomplete (see the other issues)."


## A summary number: [code]0.####[/code].
static func num(x: float) -> String:
	return TextFormat.num4(x)
