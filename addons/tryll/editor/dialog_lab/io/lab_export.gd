# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Writes a Dialog Lab run as JSONL [code]dialog_lab_run[/code], format 4 (spec 06 3.7), byte-compatible with
## Unity and Unreal.
##
## Line 1 is the header: provenance, every dialogue's full script with its typed checks, the variants,
## the statistics block (recomputed by every reader, written for people), the server identity and the
## run's issues. Then one line per cell: every sample (variant-major, repeat order) times every turn of
## its flat turn list, seeded, generated and skipped turns alike. Every line is compact JSON followed
## by [code]\n[/code], the last one included; keys come in the fixed order of the spec. Text is UTF-8
## without a BOM.
## [br][br]
## Lines are built by concatenation with the shared escaping ([code]lab_text_format.gd[/code]
## [code]quote[/code]); [method JSON.stringify] is never used. Dates are the .NET round-trip form
## ([code]2026-11-19T10:15:30.1234567+00:00[/code]). A turn's [code]debug_info[/code] is the server's raw text
## spliced in verbatim when it parses as JSON, the raw text as a JSON string when it does not, and
## [code]null[/code] when there is none ([method debug_info_json]).
## [br][br]
## Export always reads an immutable [code]lab_data.gd[/code] [code]RunResult[/code], never window state.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabStatistics := preload("res://addons/tryll/editor/dialog_lab/core/lab_statistics.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const LabCheckJson := preload("res://addons/tryll/editor/dialog_lab/io/lab_check_json.gd")

## The format this writer produces. A reader accepts exactly this and the legacy format 3. Fields
## added later without a bump must default, when absent, to exactly what older files ran with.
const FORMAT_VERSION := 4
## The [code]kind[/code] of every Dialog Lab run file.
const KIND := "dialog_lab_run"
## Default file name of the Export button.
const DEFAULT_FILE_NAME := "dialog-lab-run.jsonl"
## Title of the export file dialog.
const DIALOG_TITLE := "Export Dialog Lab run"
## Extension of a run file.
const FILE_EXTENSION := "jsonl"


## The whole JSONL text of [param run]. Returns [code]""[/code] when the run is null or has no dialogues
## (Unity throws there; nothing is written).
static func export_to_jsonl(run: LabData.RunResult) -> String:
	if run == null or run.snapshot == null or run.snapshot.dialogues.is_empty():
		return ""
	var lines := PackedStringArray()
	lines.append(header_json(run))
	for sample_item: Variant in run.samples:
		if not (sample_item is LabData.SampleResult):
			continue
		var sample: LabData.SampleResult = sample_item
		for turn_item: Variant in sample.turns:
			if turn_item is LabData.TurnRecord:
				lines.append(turn_json(sample, turn_item))
	return "\n".join(lines) + "\n"


## Writes [method export_to_jsonl] to [param path] (UTF-8, no BOM). Returns [constant OK], the open error,
## or [constant ERR_INVALID_DATA] when there is nothing to export.
static func write_file(run: LabData.RunResult, path: String) -> Error:
	var text := export_to_jsonl(run)
	if text.is_empty():
		return ERR_INVALID_DATA
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(text.to_utf8_buffer())
	file.close()
	return OK


## The header line (no trailing newline): [code]format_version, kind, run_id, started_at, completed_at,
## status, default_agent_name, settings_asset_name, repeats, base_seed, dialogues, variants, stats,
## server, issues[/code].
static func header_json(run: LabData.RunResult) -> String:
	var snapshot := run.snapshot
	var dialogues := PackedStringArray()
	for script_item: Variant in snapshot.dialogues:
		if script_item is LabData.ScriptData:
			dialogues.append(script_json(script_item))
	var parts := PackedStringArray()
	parts.append("{")
	parts.append(_kv_int("format_version", FORMAT_VERSION, true))
	parts.append(_kv_str("kind", KIND))
	parts.append(_kv_str("run_id", snapshot.run_id))
	parts.append(_kv_str("started_at", TextFormat.iso_utc(run.started_at_ticks)))
	parts.append(_kv_str("completed_at", TextFormat.iso_utc(run.completed_at_ticks)))
	parts.append(_kv_str("status", LabData.run_status_name(run.status)))
	parts.append(_kv_str("default_agent_name", snapshot.default_agent_name))
	parts.append(_kv_str("settings_asset_name", snapshot.settings_asset_name))
	parts.append(_kv_int("repeats", snapshot.repeats))
	parts.append(_kv_int("base_seed", snapshot.base_seed))
	parts.append(_kv_raw("dialogues", "[" + ",".join(dialogues) + "]"))
	parts.append(_kv_raw("variants", variants_json(snapshot.variants)))
	# Derived, for readers of the file; import recomputes rather than trusting it.
	parts.append(_kv_raw("stats", LabStatistics.compute(run).to_json()))
	parts.append(_kv_raw("server", server_json(run.server)))
	parts.append(_kv_raw("issues", strings_json(run.issues)))
	parts.append("}")
	return "".join(parts)


## One cell line (no trailing newline): [code]sample_id, variant_index, variant_label, repeat, seed,
## dialogue_index, turn_index, seeded, user_text, answer_text, status, failed_checks, check_outcomes,
## error[/code] (only when non-empty), [code]duration_ms, ttft_ms, tokens_generated, debug_info[/code].
static func turn_json(sample: LabData.SampleResult, turn: LabData.TurnRecord) -> String:
	var failed_labels := PackedStringArray()
	for o: LabData.CheckOutcome in turn.failed_checks():
		failed_labels.append(o.label)
	var parts := PackedStringArray()
	parts.append("{")
	parts.append(_kv_str("sample_id", sample.sample_id, true))
	parts.append(_kv_int("variant_index", sample.variant_index))
	parts.append(_kv_str("variant_label", sample.variant_label))
	parts.append(_kv_int("repeat", sample.repeat))
	parts.append(_kv_int("seed", sample.seed))
	parts.append(_kv_int("dialogue_index", turn.dialogue_index))
	parts.append(_kv_int("turn_index", turn.turn_index))
	parts.append(_kv_bool("seeded", turn.seeded))
	parts.append(_kv_str("user_text", turn.user_text))
	parts.append(_kv_str("answer_text", turn.answer_text))
	parts.append(_kv_str("status", LabData.cell_status_name(turn.status)))
	parts.append(_kv_raw("failed_checks", strings_json(failed_labels)))
	parts.append(_kv_raw("check_outcomes", LabCheckJson.write_outcomes(turn.check_outcomes)))
	if not turn.error_message.is_empty():
		parts.append(_kv_str("error", turn.error_message))
	parts.append(_kv_int("duration_ms", turn.duration_ms))
	parts.append(_kv_int("ttft_ms", turn.ttft_ms))
	parts.append(_kv_int("tokens_generated", turn.tokens_generated))
	parts.append(_kv_raw("debug_info", debug_info_json(turn.debug_info_raw)))
	parts.append("}")
	return "".join(parts)


## One dialogue: [code]{"name","description","seed_turn_count","global_checks":[...],"steps":[{"user",
## "assistant","checks":[...],"tool_results":[{"tool_name","result"}...]}...]}[/code].
static func script_json(script: LabData.ScriptData) -> String:
	var steps := PackedStringArray()
	for step_item: Variant in script.steps:
		if not (step_item is LabData.StepData):
			continue
		var step: LabData.StepData = step_item
		var tools := PackedStringArray()
		for tool_item: Variant in step.tool_results:
			if tool_item is LabData.CannedToolResultData:
				var canned: LabData.CannedToolResultData = tool_item
				tools.append("{\"tool_name\":%s,\"result\":%s}" % [
					TextFormat.quote(canned.tool_name), TextFormat.quote(canned.result)])
		steps.append("{\"user\":%s,\"assistant\":%s,\"checks\":%s,\"tool_results\":[%s]}" % [
			TextFormat.quote(step.user), TextFormat.quote(step.assistant),
			LabCheckJson.write_list(step.checks), ",".join(tools)])
	return "{\"name\":%s,\"description\":%s,\"seed_turn_count\":%d,\"global_checks\":%s,\"steps\":[%s]}" % [
		TextFormat.quote(script.name), TextFormat.quote(script.description), script.seed_turn_count,
		LabCheckJson.write_list(script.global_checks), ",".join(steps)]


## The variants array: per variant [code]{"index","label","agent","agent_is_override","workflow_asset",
## "graph_start_node","default_model_name","model_names":[...],"maintain_dialogue_history","use_live_tools",
## "model_override","nodes":[{"name","type"}...],"overrides":[{"node","field","value"}...]}[/code].
## [code]default_model_name[/code] is the effective model; [code]model_override[/code] says whether it came from the
## variant.
static func variants_json(variants: Array) -> String:
	var items := PackedStringArray()
	for item: Variant in variants:
		if not (item is LabData.VariantSnapshot):
			continue
		var v: LabData.VariantSnapshot = item
		var nodes := PackedStringArray()
		for node_item: Variant in v.nodes:
			if node_item is LabData.NodeSummary:
				var n: LabData.NodeSummary = node_item
				nodes.append("{\"name\":%s,\"type\":%s}" % [TextFormat.quote(n.name), TextFormat.quote(n.type)])
		var overrides := PackedStringArray()
		for override_item: Variant in v.overrides:
			if override_item is LabData.ParamOverride:
				var o: LabData.ParamOverride = override_item
				overrides.append("{\"node\":%s,\"field\":%s,\"value\":%s}" % [
					TextFormat.quote(o.node_name), TextFormat.quote(o.field_path), TextFormat.quote(o.value)])
		var parts := PackedStringArray()
		parts.append("{")
		parts.append(_kv_int("index", v.index, true))
		parts.append(_kv_str("label", v.label))
		parts.append(_kv_str("agent", v.agent_name))
		parts.append(_kv_bool("agent_is_override", v.agent_is_override))
		parts.append(_kv_str("workflow_asset", v.workflow_asset_name))
		parts.append(_kv_str("graph_start_node", v.graph_start_node))
		parts.append(_kv_str("default_model_name", v.default_model_name))
		parts.append(_kv_raw("model_names", strings_json(v.model_names)))
		parts.append(_kv_bool("maintain_dialogue_history", v.maintain_dialogue_history))
		parts.append(_kv_bool("use_live_tools", v.use_live_tools))
		parts.append(_kv_str("model_override", v.model_override))
		parts.append(_kv_raw("nodes", "[" + ",".join(nodes) + "]"))
		parts.append(_kv_raw("overrides", "[" + ",".join(overrides) + "]"))
		parts.append("}")
		items.append("".join(parts))
	return "[" + ",".join(items) + "]"


## The server object: [code]{"exe_path","build_config","version","run_id","managed"}[/code]. A null identity
## writes empty strings and [code]false[/code].
static func server_json(server: LabData.ServerIdentity) -> String:
	var s := server if server != null else LabData.ServerIdentity.new()
	return "{" + _kv_str("exe_path", s.exe_path, true) + _kv_str("build_config", s.build_config) \
			+ _kv_str("version", s.version) + _kv_str("run_id", s.run_id) + _kv_bool("managed", s.managed) + "}"


## A JSON array of strings ([Array] or [PackedStringArray]); non-string entries are written with [code]str()[/code].
static func strings_json(values: Variant) -> String:
	var items := PackedStringArray()
	for value: Variant in Json.jarr(values):
		items.append(TextFormat.quote(value if value is String else str(value)))
	return "[" + ",".join(items) + "]"


## The [code]debug_info[/code] value of a cell line for the raw server text [param raw]: [code]null[/code] when empty,
## [param raw] verbatim when it parses as JSON, else [param raw] as a JSON string.
static func debug_info_json(raw: String) -> String:
	if raw.is_empty():
		return "null"
	if bool(Json.parse(raw).ok):
		return raw
	return TextFormat.quote(raw)


## The server identity of a connected client (a [code]TryllClientNode[/code], read duck-typed through its
## [code]server_exe_path[/code], [code]server_build_config[/code], [code]server_version[/code], [code]server_run_id[/code] and
## [code]server_managed[/code] properties). A null client or a missing property gives empty values.
static func server_identity_from_client(client: Object) -> LabData.ServerIdentity:
	var identity := LabData.ServerIdentity.new()
	if client == null:
		return identity
	identity.exe_path = _prop_str(client, "server_exe_path")
	identity.build_config = _prop_str(client, "server_build_config")
	identity.version = _prop_str(client, "server_version")
	identity.run_id = _prop_str(client, "server_run_id")
	var managed: Variant = client.get("server_managed")
	identity.managed = managed is bool and bool(managed)
	return identity


static func _prop_str(obj: Object, property: String) -> String:
	var value: Variant = obj.get(property)
	return "" if value == null else str(value)


static func _kv_str(key: String, value: String, first: bool = false) -> String:
	return ("" if first else ",") + TextFormat.quote(key) + ":" + TextFormat.quote(value)


static func _kv_int(key: String, value: int, first: bool = false) -> String:
	return ("" if first else ",") + TextFormat.quote(key) + ":" + str(value)


static func _kv_bool(key: String, value: bool) -> String:
	return "," + TextFormat.quote(key) + ":" + ("true" if value else "false")


static func _kv_raw(key: String, raw_json: String) -> String:
	return "," + TextFormat.quote(key) + ":" + raw_json
