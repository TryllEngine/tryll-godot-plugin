# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Runs one immutable Dialog Lab [code]RunSnapshot[/code] against the server (spec 06 3.5): for each dialogue,
## for each variant, a fresh agent; for each repeat (seed) on it, the same agent reseeded and rewound.
##
## Serial by design, and everything runs on the main thread as a coroutine. The client is any object with
## the [TryllClientNode] members the runner uses ([code]request_create_agent(graph, options)[/code], the signals
## [code]paused(agent_id, node_name, pending_exit)[/code] and [code]connection_changed(is_connected)[/code], and the
## [code]server_*[/code] identity properties); the agents it creates are [TryllAgentHandle]s, read duck-typed.
## [codeblock]
## const Runner := preload("res://addons/tryll/editor/dialog_lab/run/lab_runner.gd")
## var runner := Runner.new()
## runner.turn_timeout_seconds = 120.0
## runner.progress.connect(func(done: int, total: int) -> void: print("%d/%d" % [done, total]))
## var result = await runner.run(session.client, snapshot)
## [/codeblock]
## [b]Flow.[/b] Every sample (variant x repeat, variant-major, ids [code]A1[/code], [code]B2[/code], ...) is created up
## front with all turns "not run". The loop is dialogue-major: a dialogue finishes across every column before
## the next one starts, and [signal dialogue_completed] then publishes the growing result. Per variant the
## overrides and the first seed are baked into a clone of the graph, so [code]CreateAgent[/code] carries structural
## fields; later seeds go through [code]ChangeParams[/code] on every node with a sampling table, and a
## [code]PARAM_NOT_MUTABLE[/code] (3006) answer recreates the agent with the seed baked in instead. Seeded steps
## are injected with [code]AppendInteractions[/code] and evaluated from the script's own text; generated steps
## are sent one by one; between repeats the dialogue is rewound with [code]RemoveInteractionsFromEnd[/code].
## [br][br]
## [b]Tools.[/b] A handler is registered for every tool named by a step's canned results or a ToolCall node.
## At call time the current step's canned result wins; otherwise, when the variant uses live tools and the
## scene agent offers a handler ([method TryllAgent.lab_tool_handler_of]), that handler answers; otherwise the
## call resumes with an empty result and the built-in gate fails the cell. Plain Pause nodes are resumed at
## once; the headless batch never uses live tools.
## [br][br]
## [method stop] cancels the running turn and ends the run as Stopped. With [member turn_timeout_seconds]
## set, a turn that runs longer fails as Error and ends the run as Failed (a hung server or model would hang
## every later turn too).

## Units done so far out of all planned units; a unit is one generated step of one sample.
signal progress(done: int, total: int)
## Every variant and seed has run the dialogue [code]completed_dialogue_count - 1[/code]. [param result] is the live,
## still-growing [code]RunResult[/code]: dialogues before [param completed_dialogue_count] are final, later ones are not.
signal dialogue_completed(result: RefCounted, completed_dialogue_count: int)

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabChecks := preload("res://addons/tryll/editor/dialog_lab/core/lab_checks.gd")
const LabNodeFields := preload("res://addons/tryll/editor/dialog_lab/core/lab_node_fields.gd")
const LabScriptValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_script_validation.gd")
const LabRunValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_run_validation.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const LabExport := preload("res://addons/tryll/editor/dialog_lab/io/lab_export.gd")

## Issue of a second [method run] while one is in progress.
const ALREADY_RUNNING := "A Dialog Lab run is already in progress."
## Error of every turn before it runs.
const NOT_RUN := "Not run"
## Error of a turn cancelled by [method stop].
const CANCELLED := "Cancelled"
## Error of a turn whose connection dropped.
const DISCONNECTED := "Disconnected"
## Error of an agent error without a message.
const AGENT_ERROR := "Agent error"
## Error of a tool handler failure without a message.
const TOOL_HANDLER_FAILED := "Tool handler failed"
## Error of a generated step with no user line.
const EMPTY_USER_LINE := "Empty user line"
## Error of a turn the server failed without naming an error.
const TURN_FAILED := "Turn failed"
## Error of the turns of a variant without a graph.
const NO_WORKFLOW_GRAPH := "No workflow graph"
## Reason of the repeats skipped after a seeding failure.
const PRIOR_SEEDING_FAILED := "Prior seeding failed"
## Reason of the repeats skipped after a rewind failure.
const PRIOR_REWIND_FAILED := "Prior rewind failed"
## Params class of ToolCall nodes (their pauses are answered by the tool handlers, not resumed blindly).
const TOOL_CALL_PARAMS_CLASS := "TryllToolCallParams"
## Settings name a Godot run records ([code]settings_asset_name[/code]): the project's single Tryll settings.
const SETTINGS_ASSET_NAME := "TryllSettings"
## Count that removes every interaction (the server saturates it to the dialog length).
const REMOVE_ALL_INTERACTIONS := 2147483647

## Seconds a generated turn may take before the run gives up on it; 0 waits forever (the interactive Lab).
var turn_timeout_seconds: float = 0.0

## True while [method run] runs.
var is_running: bool:
	get:
		return _is_running

## True when the last run ended because a turn ran past [member turn_timeout_seconds].
var timed_out: bool:
	get:
		return _timed_out

var _is_running: bool = false
var _timed_out: bool = false
var _stop_requested: bool = false
var _client: Object = null
var _current_agent: Object = null
var _current_graph: TryllGraphDescription = null
var _current_step: LabData.StepData = null
var _live_tool_agent: Object = null
var _current_variant_uses_live_tools: bool = false
var _turn_failure: String = ""
var _missing_resumed_tools: PackedStringArray = PackedStringArray()
var _answer_buffer: String = ""
var _turn: _TurnWait = null
var _total_units: int = 0
var _done_units: int = 0


# The pending end of one generated turn: settled once by the agent's turn end, an error, a drop, a stop or
# the timeout, whichever comes first.
class _TurnWait:
	extends RefCounted
	signal done
	var settled: bool = false
	var status: int = TryllEnums.TURN_STATUS_SUCCESS
	var debug_info: String = ""
	var tokens: int = 0

	func settle(p_status: int, p_debug_info: String, p_tokens: int) -> void:
		if settled:
			return
		settled = true
		status = p_status
		debug_info = p_debug_info
		tokens = p_tokens
		done.emit()


## Turn timeout text: [code]Turn timed out after 120 s[/code] ([code]0.###[/code] seconds, the same on every engine).
static func timeout_message(seconds: float) -> String:
	return "Turn timed out after %s s" % TextFormat.fixed(seconds, 3, true)


## The first entry of [code]debug_info.errors[/code] as text (a string as is, anything else as JSON), or
## [code]""[/code] when there is none.
static func first_error(debug_info: Variant) -> String:
	var errors := Json.jarr(Json.jget(debug_info, "errors"))
	if errors.is_empty():
		return ""
	var first: Variant = errors[0]
	return str(first) if Json.kind(first) == Json.Kind.STRING else Json.stringify(first)


## Bakes the variant's model override and parameter overrides into [param graph] (a clone the runner owns).
## Returns [code]""[/code] or the error: [code]override targets node '<node>', which is not in <agent>'s workflow[/code]
## or [code]node '<node>': <message>[/code]. An overridden localizable text loses its Text ID in this copy.
static func bake_overrides(graph: TryllGraphDescription, variant: LabData.VariantSnapshot) -> String:
	if not variant.model_override.is_empty():
		graph.default_model_name = variant.model_override
	if variant.overrides.is_empty():
		return ""
	var by_name: Dictionary = {}
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and not by_name.has(node.node_name):
			by_name[node.node_name] = node.params
	var groups: Dictionary = {}
	var order: PackedStringArray = PackedStringArray()
	for o: LabData.ParamOverride in variant.overrides:
		if o == null:
			continue
		if not groups.has(o.node_name):
			groups[o.node_name] = []
			order.append(o.node_name)
		(groups[o.node_name] as Array).append(o)
	for node_name: String in order:
		if not by_name.has(node_name):
			return "override targets node '%s', which is not in %s's workflow" % [node_name, variant.agent_name]
		var error := LabNodeFields.try_apply(by_name[node_name] as TryllParamsTable, groups[node_name])
		if not error.is_empty():
			return "node '%s': %s" % [node_name, error]
	return ""


## Writes [param seed] into [code]Sampling.Seed[/code] of every node of [param graph] that has a sampling table.
## Returns [code]""[/code] or [code]node '<node>': <message>[/code].
static func bake_seed(graph: TryllGraphDescription, seed_value: int) -> String:
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null or not LabNodeFields.has_sampling(node.params):
			continue
		var error := LabNodeFields.try_apply(node.params,
				[LabData.ParamOverride.make(node.node_name, LabData.SEED_FIELD_PATH, str(seed_value))])
		if not error.is_empty():
			return "node '%s': %s" % [node.node_name, error]
	return ""


## The unique non-empty tool names the runner registers handlers for: every canned result of every step of
## [param script], then every tool of every ToolCall node of [param graph], in that order.
static func tool_names_of(graph: TryllGraphDescription, script: LabData.ScriptData) -> PackedStringArray:
	var names := PackedStringArray()
	if script != null:
		for step: LabData.StepData in script.steps:
			for item: LabData.CannedToolResultData in step.tool_results:
				if item != null and not item.tool_name.is_empty() and not names.has(item.tool_name):
					names.append(item.tool_name)
	if graph != null:
		for node: TryllNodeDescription in graph.nodes:
			if node == null or node.params == null or node.params.get_class() != TOOL_CALL_PARAMS_CLASS:
				continue
			for tool: Variant in Json.jarr(node.params.get(&"tools")):
				if not (tool is Object) or tool == null:
					continue
				var tool_name := str((tool as Object).get(&"name"))
				if not tool_name.is_empty() and not names.has(tool_name):
					names.append(tool_name)
	return names


## Runs [param snapshot] on [param client]. [param live_tool_agents] holds, per variant index, the scene agent
## node whose live tool handlers may answer that variant's uncanned calls (or null). Awaitable; returns the
## [code]RunResult[/code]. A second call while a run is in progress returns a Failed result at once.
func run(client: Object, snapshot: LabData.RunSnapshot, live_tool_agents: Array = []) -> LabData.RunResult:
	if _is_running:
		var refused := LabData.RunResult.new()
		refused.snapshot = snapshot
		refused.status = LabData.RunStatus.FAILED
		refused.issues = PackedStringArray([ALREADY_RUNNING])
		refused.started_at_ticks = TextFormat.now_ticks()
		refused.completed_at_ticks = refused.started_at_ticks
		return refused

	_is_running = true
	_stop_requested = false
	_timed_out = false
	_client = client
	var result := LabData.RunResult.new()
	result.snapshot = snapshot
	result.server = LabExport.server_identity_from_client(client)
	result.started_at_ticks = TextFormat.now_ticks()
	result.status = LabData.RunStatus.COMPLETED

	var repeats := maxi(1, snapshot.repeats)
	_total_units = snapshot.planned_generated_turns()
	_done_units = 0

	# One sample per variant x seed column, created up front with every dialogue's turns as "not run": the
	# dialogue loop fills its own slice of each column.
	var samples: Array = []
	for vi in snapshot.variants.size():
		var row: Array = []
		var variant: LabData.VariantSnapshot = snapshot.variants[vi]
		for r in repeats:
			var sample := _new_sample(variant, vi, r, snapshot.derive_seed(vi, r))
			for d in snapshot.dialogues.size():
				_append_dialogue_turns(sample, snapshot.dialogues[d], d, NOT_RUN)
			row.append(sample)
			result.samples.append(sample)
		samples.append(row)

	_subscribe(client)
	await _run_dialogues(client, snapshot, result, samples, live_tool_agents)

	if _timed_out:
		result.status = LabData.RunStatus.FAILED
		_add_issue(result, "Run stopped: %s." % timeout_message(turn_timeout_seconds))
	elif _stop_requested:
		result.status = LabData.RunStatus.STOPPED
	elif not result.issues.is_empty() and _every_turn_errored(result):
		result.status = LabData.RunStatus.FAILED

	_unsubscribe(client)
	_dispose_current_agent()
	_current_graph = null
	_current_step = null
	_live_tool_agent = null
	_current_variant_uses_live_tools = false
	_turn = null
	_client = null
	_is_running = false
	result.completed_at_ticks = TextFormat.now_ticks()
	return result


## Stops the run: the current turn is cancelled (and settled here as Cancelled, because a dead connection or a
## disposed agent would never end it), the remaining turns are not run, and the run ends as Stopped.
func stop() -> void:
	_stop_requested = true
	if _agent_valid(_current_agent):
		_current_agent.call(&"cancel", TryllEnums.CANCEL_MODE_STOP_AND_DISCARD)
	_settle(TryllEnums.TURN_STATUS_CANCELLED, "", 0, CANCELLED)


# -- Run ----------------------------------------------------------------------


func _run_dialogues(client: Object, snapshot: LabData.RunSnapshot, result: LabData.RunResult, samples: Array,
		live_tool_agents: Array) -> void:
	for d in snapshot.dialogues.size():
		if _stop_requested:
			break
		var script: LabData.ScriptData = snapshot.dialogues[d]
		var offset := snapshot.turn_offset(d)
		var prefix := LabRunValidation.dialogue_prefix(d, script.name, snapshot.dialogues.size())
		# Script-level, so once per dialogue rather than once per variant.
		for warn: String in LabScriptValidation.collect_seeded_global_check_warnings(script):
			_add_issue(result, prefix + warn)
		for vi in snapshot.variants.size():
			if _stop_requested:
				break
			var variant: LabData.VariantSnapshot = snapshot.variants[vi]
			var who := "%sVariant '%s'" % [prefix, variant.label]
			var live: Object = live_tool_agents[vi] if vi < live_tool_agents.size() else null
			await _run_variant_dialogue(client, snapshot, result, samples, script, d, offset, vi, who, live)
		if not _stop_requested:
			dialogue_completed.emit(result, d + 1)


# One variant through one dialogue: a fresh agent (so nothing an earlier dialogue set leaks in), then every
# repeat on it, reseeded and rewound in between.
func _run_variant_dialogue(client: Object, snapshot: LabData.RunSnapshot, result: LabData.RunResult,
		samples: Array, script: LabData.ScriptData, d: int, offset: int, vi: int, who: String,
		live_tool_agent: Object) -> void:
	var variant: LabData.VariantSnapshot = snapshot.variants[vi]
	var columns: Array = samples[vi]
	var generated := script.generated_step_count()
	_live_tool_agent = live_tool_agent if live_tool_agent != null and is_instance_valid(live_tool_agent) else null
	_current_variant_uses_live_tools = variant.use_live_tools

	if variant.graph == null or variant.graph.nodes.is_empty():
		_add_issue(result, "%s: no workflow graph." % who)
		result.status = LabData.RunStatus.FAILED
		_skip_variant(columns, script, d, offset, generated, NO_WORKFLOW_GRAPH)
		return

	# Defence in depth: the dock refuses this combination before Run, but an imported or synthesised snapshot
	# could still carry it.
	var stateless_error := LabScriptValidation.try_validate_for_agent(script, variant.maintain_dialogue_history,
			variant.agent_name)
	if not stateless_error.is_empty():
		_add_issue(result, "%s: %s" % [who, stateless_error])
		result.status = LabData.RunStatus.FAILED
		_skip_variant(columns, script, d, offset, generated, stateless_error)
		return

	# The snapshot graph stays pristine: overrides and seeds are baked onto clones, so CreateAgent carries
	# structural fields such as tools (ChangeParams rejects those with ParamNotMutable, 3006).
	var base_graph := LabData.clone_graph(variant.graph)
	var bake_error := bake_overrides(base_graph, variant)
	if not bake_error.is_empty():
		_add_issue(result, "%s: %s" % [who, bake_error])
		_skip_variant(columns, script, d, offset, generated, bake_error)
		return

	var working_graph := LabData.clone_graph(base_graph)
	bake_error = bake_seed(working_graph, snapshot.derive_seed(vi, 0))
	if not bake_error.is_empty():
		_add_issue(result, "%s: %s" % [who, bake_error])
		_skip_variant(columns, script, d, offset, generated, bake_error)
		return

	for warn: String in LabScriptValidation.collect_intent_check_warnings(script, base_graph):
		_add_issue(result, "%s: %s" % [who, warn])

	var created: Dictionary = await _create_lab_agent(client, working_graph, variant, script)
	if _stop_requested:
		_dispose_current_agent()
		return
	var create_error: TryllError = created.error
	if not create_error.is_ok():
		var message := "CreateAgent failed — %s" % create_error.message
		_add_issue(result, "%s: %s" % [who, message])
		_skip_variant(columns, script, d, offset, generated, message)
		return

	await _run_repeats(client, snapshot, result, columns, script, d, offset, vi, who, base_graph)
	_dispose_current_agent()


func _run_repeats(client: Object, snapshot: LabData.RunSnapshot, result: LabData.RunResult, columns: Array,
		script: LabData.ScriptData, d: int, offset: int, vi: int, who: String,
		base_graph: TryllGraphDescription) -> void:
	var variant: LabData.VariantSnapshot = snapshot.variants[vi]
	var generated := script.generated_step_count()
	var sampling_nodes := LabNodeFields.sampling_node_names(base_graph)
	var repeats := columns.size()
	for r in repeats:
		if _stop_requested:
			return
		var seed_value := snapshot.derive_seed(vi, r)
		var sample: LabData.SampleResult = columns[r]
		_mark_dialogue_turns(sample, script, d, offset, LabData.CellStatus.SKIPPED, "")

		var seed_error := ""
		if r > 0:
			# Prefer ChangeParams (keeps the warm KV cache). A node can still refuse it with ParamNotMutable when
			# its structural fields do not round-trip byte for byte: then recreate the agent with the seed baked
			# into the graph (same effective params, cold cache).
			var change_error: TryllError = await _change_seed(_current_agent, sampling_nodes, seed_value)
			if _stop_requested:
				return
			if not change_error.is_ok():
				if change_error.code == TryllErrorCode.PARAM_NOT_MUTABLE:
					_dispose_current_agent()
					var fresh_graph := LabData.clone_graph(base_graph)
					var bake_error := bake_seed(fresh_graph, seed_value)
					if not bake_error.is_empty():
						seed_error = bake_error
					else:
						var recreated: Dictionary = await _create_lab_agent(client, fresh_graph, variant, script)
						if _stop_requested:
							_dispose_current_agent()
							return
						var recreate_error: TryllError = recreated.error
						if not recreate_error.is_ok():
							seed_error = "RecreateAgent failed — %s" % recreate_error.message
				else:
					seed_error = change_error.message
		if _stop_requested:
			return

		# One agent serves every repeat of a variant, so a live handler that keeps per-conversation state is told
		# here that the dialogue restarted. Only when this variant opted into live tools: otherwise the scene
		# handler is not consulted and resetting it would change state the Lab is not using.
		if variant.use_live_tools and _live_tool_agent != null and is_instance_valid(_live_tool_agent):
			TryllAgent.reset_lab_tool_state(_live_tool_agent)

		if seed_error.is_empty() and script.seed_turn_count > 0:
			var interactions: Array = []
			for ti in mini(script.seed_turn_count, script.steps.size()):
				var seeded_step: LabData.StepData = script.steps[ti]
				interactions.append({"user_message": seeded_step.user, "assistant_message": seeded_step.assistant})
			var append_reply: Variant = await _current_agent.call(&"append_interactions", interactions)
			if _stop_requested:
				return
			var append_error := _error_of(append_reply)
			if not append_error.is_ok():
				seed_error = "AppendInteractions failed — %s" % append_error.message
			else:
				var count := int((append_reply as TryllReply).value) if (append_reply as TryllReply).value != null else 0
				if count != script.seed_turn_count:
					seed_error = "AppendInteractions applied %d of %d seeded turns" % [count, script.seed_turn_count]

		if not seed_error.is_empty():
			_mark_dialogue_turns(sample, script, d, offset, LabData.CellStatus.ERROR, seed_error)
			_advance(generated)
			# The history may be partial: no further repeat runs on this agent.
			_add_issue(result, "%s sample %s: %s" % [who, sample.sample_id, seed_error])
			_skip_variant(columns, script, d, offset, generated, PRIOR_SEEDING_FAILED, LabData.CellStatus.SKIPPED, r + 1)
			return

		# Seeded cells: the script's own text, evaluated as seeded.
		for ti in mini(script.seed_turn_count, script.steps.size()):
			var step: LabData.StepData = script.steps[ti]
			var record: LabData.TurnRecord = sample.turns[offset + ti]
			record.seeded = true
			record.user_text = step.user
			record.answer_text = step.assistant
			record.words = LabChecks.count_words(record.answer_text)
			var evaluated := LabChecks.evaluate_step(script, step, record.answer_text, null, LabData.Absence.SEEDED)
			record.status = int(evaluated.status)
			record.check_outcomes = evaluated.outcomes

		var column_failed := false
		for ti in range(script.seed_turn_count, script.steps.size()):
			var step: LabData.StepData = script.steps[ti]
			var record: LabData.TurnRecord = sample.turns[offset + ti]
			record.seeded = false
			record.user_text = step.user
			if _stop_requested or column_failed:
				record.status = LabData.CellStatus.SKIPPED
				if _stop_requested and not column_failed:
					record.error_message = CANCELLED
				_advance(1)
				continue
			await _run_generated_step(_current_agent, step, record)
			if record.status == LabData.CellStatus.OK:
				var evaluated := LabChecks.evaluate_step(script, step, record.answer_text, record.debug_info,
						LabData.Absence.NONE, variant.use_live_tools, _missing_resumed_tools)
				record.status = int(evaluated.status)
				record.check_outcomes = evaluated.outcomes
			if record.status == LabData.CellStatus.ERROR:
				column_failed = true
			_advance(1)

		# A stateless agent has nothing to rewind (the server cleared its dialogue after every turn), and the
		# last repeat's agent is disposed next anyway.
		if not variant.maintain_dialogue_history or r == repeats - 1:
			continue
		var remove_reply: Variant = await _current_agent.call(&"remove_interactions_from_end", REMOVE_ALL_INTERACTIONS)
		if _stop_requested:
			return
		var remove_error := _error_of(remove_reply)
		if not remove_error.is_ok():
			_add_issue(result, "%s sample %s: RemoveInteractionsFromEnd failed — %s" % [who, sample.sample_id,
					remove_error.message])
			# The remaining repeats would see contaminated history.
			_skip_variant(columns, script, d, offset, generated, PRIOR_REWIND_FAILED, LabData.CellStatus.SKIPPED, r + 1)
			return


# Sends one generated step and waits for its end (or the timeout), then fills [param record].
func _run_generated_step(agent: Object, step: LabData.StepData, record: LabData.TurnRecord) -> void:
	_current_step = step
	_turn_failure = ""
	_missing_resumed_tools = PackedStringArray()
	_answer_buffer = ""
	var wait := _TurnWait.new()
	_turn = wait

	if step.user.is_empty():
		record.status = LabData.CellStatus.ERROR
		record.error_message = EMPTY_USER_LINE
		return

	var started := Time.get_ticks_msec()
	if _agent_valid(agent):
		agent.call(&"send_message", step.user)
	else:
		_settle(TryllEnums.TURN_STATUS_ERROR, "", 0, DISCONNECTED)
	if turn_timeout_seconds > 0.0 and not wait.settled:
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			var timer := tree.create_timer(turn_timeout_seconds, true, false, true)
			timer.timeout.connect(_on_turn_timeout.bind(wait, agent), CONNECT_ONE_SHOT)
	if not wait.settled:
		await wait.done

	record.answer_text = _answer_buffer
	record.words = LabChecks.count_words(record.answer_text)
	record.tokens_generated = wait.tokens
	record.debug_info_raw = wait.debug_info
	record.duration_ms = Time.get_ticks_msec() - started
	if not wait.debug_info.is_empty():
		var parsed := Json.parse(wait.debug_info)
		if bool(parsed.ok):
			record.debug_info = parsed.value
			var duration_s: Variant = Json.jget(parsed.value, "duration_s")
			if Json.is_number(duration_s):
				record.duration_ms = int(float(duration_s) * 1000.0)
			var ttft: Variant = Json.jget(parsed.value, "time_to_first_token_ms")
			if Json.is_number(ttft):
				record.ttft_ms = int(float(ttft))

	if not _turn_failure.is_empty():
		record.status = LabData.CellStatus.ERROR
		record.error_message = _turn_failure
	elif wait.status == TryllEnums.TURN_STATUS_ERROR:
		record.status = LabData.CellStatus.ERROR
		var first := first_error(record.debug_info)
		record.error_message = first if not first.is_empty() else TURN_FAILED
	elif wait.status == TryllEnums.TURN_STATUS_CANCELLED:
		record.status = LabData.CellStatus.ERROR
		record.error_message = CANCELLED
	else:
		record.status = LabData.CellStatus.OK


func _on_turn_timeout(wait: _TurnWait, agent: Object) -> void:
	if wait.settled or wait != _turn:
		return
	_timed_out = true
	_stop_requested = true
	if _agent_valid(agent):
		agent.call(&"cancel", TryllEnums.CANCEL_MODE_STOP_AND_DISCARD)
	_settle(TryllEnums.TURN_STATUS_ERROR, "", 0, timeout_message(turn_timeout_seconds))


# -- Agents -------------------------------------------------------------------


# Creates the agent of one variant from [param graph] and wires it. Returns {agent, error: TryllError}.
func _create_lab_agent(client: Object, graph: TryllGraphDescription, variant: LabData.VariantSnapshot,
		script: LabData.ScriptData) -> Dictionary:
	_current_graph = graph
	var variables: Array[TryllVariableDecl] = []
	for decl: Variant in variant.variables:
		if decl is TryllVariableDecl:
			variables.append((decl as TryllVariableDecl).clone())
	var options := {
		"enable_diagnostics": true,
		"maintain_dialogue_history": variant.maintain_dialogue_history,
		"variables": variables,
		"text_table": graph.text_table if graph != null else "",
		"asset_name": variant.workflow_asset_name,
	}
	if variant.voice is TryllVoiceProfile:
		options["voice"] = variant.voice
	if client == null or not client.has_method(&"request_create_agent"):
		return {"agent": null, "error": TryllError.make(TryllErrorCode.CONNECTION_FAILED, "Not connected")}
	var reply: Variant = await client.call(&"request_create_agent", graph, options)
	var err := _error_of(reply)
	if not err.is_ok():
		return {"agent": null, "error": err}
	var agent: Object = (reply as TryllReply).value as Object
	if agent == null:
		return {"agent": null, "error": TryllError.make(-1, "request_create_agent returned no agent")}
	if _stop_requested:
		# The run stopped while the create was in flight: nothing will use this agent.
		agent.call(&"dispose")
		return {"agent": null, "error": TryllError.ok()}
	_current_agent = agent
	agent.connect(&"answer_text", _on_answer_text.bind(agent))
	agent.connect(&"turn_complete", _on_turn_complete.bind(agent))
	agent.connect(&"error", _on_agent_error.bind(agent))
	if agent.has_signal(&"tool_handler_error"):
		agent.connect(&"tool_handler_error", _on_tool_handler_error.bind(agent))
	for tool_name: String in tool_names_of(graph, script):
		agent.call(&"register_tool", tool_name, _make_tool_handler(tool_name))
	return {"agent": agent, "error": TryllError.ok()}


func _make_tool_handler(tool_name: String) -> Callable:
	return func(tc: TryllToolCall) -> Variant:
		var answer: Variant = await _answer_tool_call(tool_name, tc)
		return answer


# The result of one tool call (spec 06 3.4 tool-source decision).
func _answer_tool_call(tool_name: String, tc: TryllToolCall) -> Variant:
	var canned := _canned_result_of(_current_step, tool_name)
	var live := Callable()
	if _live_tool_agent != null and is_instance_valid(_live_tool_agent):
		live = TryllAgent.lab_tool_handler_of(_live_tool_agent, tool_name)
	match LabChecks.resolve_tool_source(canned != null, _current_variant_uses_live_tools, live.is_valid()):
		LabChecks.ToolSource.CANNED:
			return canned.result
		LabChecks.ToolSource.LIVE:
			var value: Variant = await live.call(tc)
			if value == null:
				return ""
			if value is TryllError:
				# A failed live handler is a handler failure; the agent reports it and the turn fails.
				return value
			return str(value)
	# Missing is a check, not a handler error: resume with an empty result so the turn completes and the
	# built-in gate marks the cell CheckFail.
	if not _missing_resumed_tools.has(tool_name):
		_missing_resumed_tools.append(tool_name)
	return ""


static func _canned_result_of(step: LabData.StepData, tool_name: String) -> LabData.CannedToolResultData:
	if step == null:
		return null
	for item: LabData.CannedToolResultData in step.tool_results:
		if item != null and item.tool_name == tool_name:
			return item
	return null


# Sets Sampling.Seed on each sampling node's baseline and sends it with ChangeParams.
func _change_seed(agent: Object, node_names: PackedStringArray, seed_value: int) -> TryllError:
	if not _agent_valid(agent):
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, "Agent not ready")
	for node_name: String in node_names:
		var baseline: Variant = agent.call(&"get_node_params_baseline", node_name)
		if not (baseline is TryllNodeParams):
			return TryllError.make(TryllErrorCode.UNKNOWN_NODE, "no baseline for '%s'" % node_name)
		var params := baseline as TryllNodeParams
		var apply_error := LabNodeFields.try_apply(params,
				[LabData.ParamOverride.make(node_name, LabData.SEED_FIELD_PATH, str(seed_value))])
		if not apply_error.is_empty():
			return TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE, apply_error)
		var sent: Variant = await agent.call(&"change_params", node_name, params)
		var err: TryllError = sent if sent is TryllError else TryllError.make(-1, "change_params returned no result")
		if not err.is_ok():
			return err
	return TryllError.ok()


func _dispose_current_agent() -> void:
	if _current_agent != null and is_instance_valid(_current_agent):
		_release_agent(_current_agent)
	_current_agent = null


# Disposes [param agent] and drops this runner's connections to it: they bind the agent itself, so they would
# keep a RefCounted handle alive forever.
func _release_agent(agent: Object) -> void:
	for signal_name: StringName in [&"answer_text", &"turn_complete", &"error", &"tool_handler_error"]:
		if not agent.has_signal(signal_name):
			continue
		for connection: Dictionary in agent.get_signal_connection_list(signal_name):
			var callable: Callable = connection.get("callable", Callable())
			if callable.get_object() == self:
				agent.disconnect(signal_name, callable)
	agent.call(&"dispose")


static func _agent_valid(agent: Object) -> bool:
	return agent != null and is_instance_valid(agent) and bool(agent.call(&"is_valid"))


# -- Agent and client events --------------------------------------------------


func _on_answer_text(_node_name: String, text: String, _is_delta: bool, _is_final: bool, agent: Object) -> void:
	if agent != _current_agent:
		return
	if not text.is_empty():
		_answer_buffer += text


func _on_turn_complete(status: int, debug_info: String, tokens_generated: int, agent: Object) -> void:
	if agent != _current_agent:
		return
	_settle(status, debug_info, tokens_generated)


func _on_agent_error(err: TryllError, agent: Object) -> void:
	if agent != _current_agent:
		return
	if bool(agent.call(&"has_paused_tool_batch")):
		agent.call(&"cancel", TryllEnums.CANCEL_MODE_STOP_AND_DISCARD)
	_settle(TryllEnums.TURN_STATUS_ERROR, "", 0, err.message if err != null else AGENT_ERROR)


func _on_tool_handler_error(err: TryllError, agent: Object) -> void:
	if agent != _current_agent:
		return
	_turn_failure = err.message if err != null and not err.message.is_empty() else TOOL_HANDLER_FAILED
	if _agent_valid(agent):
		agent.call(&"cancel", TryllEnums.CANCEL_MODE_STOP_AND_DISCARD)
	else:
		_settle(TryllEnums.TURN_STATUS_ERROR, "", 0, _turn_failure)


# Plain Pause nodes are resumed at once; a ToolCall pause is answered by the registered tool handlers.
func _on_client_paused(agent_id: int, node_name: String, _pending_exit: String) -> void:
	var agent := _current_agent
	if agent == null or not is_instance_valid(agent) or agent_id != int(agent.call(&"get_agent_id")):
		return
	if _current_graph != null:
		for node: TryllNodeDescription in _current_graph.nodes:
			if node != null and node.node_name == node_name:
				if node.params != null and node.params.get_class() == TOOL_CALL_PARAMS_CLASS:
					return
				break
	_resume_detached(agent)


func _resume_detached(agent: Object) -> void:
	await agent.call(&"resume")


func _on_connection_changed(is_connected: bool) -> void:
	if not is_connected and _turn != null and not _turn.settled:
		_settle(TryllEnums.TURN_STATUS_ERROR, "", 0, DISCONNECTED)


func _settle(status: int, debug_info: String, tokens: int, failure: String = "") -> void:
	if not failure.is_empty():
		_turn_failure = failure
	if _turn != null:
		_turn.settle(status, debug_info, tokens)


func _subscribe(client: Object) -> void:
	if client == null:
		return
	if client.has_signal(&"paused") and not client.is_connected(&"paused", _on_client_paused):
		client.connect(&"paused", _on_client_paused)
	if client.has_signal(&"connection_changed") and not client.is_connected(&"connection_changed", _on_connection_changed):
		client.connect(&"connection_changed", _on_connection_changed)


func _unsubscribe(client: Object) -> void:
	if client == null or not is_instance_valid(client):
		return
	if client.has_signal(&"paused") and client.is_connected(&"paused", _on_client_paused):
		client.disconnect(&"paused", _on_client_paused)
	if client.has_signal(&"connection_changed") and client.is_connected(&"connection_changed", _on_connection_changed):
		client.disconnect(&"connection_changed", _on_connection_changed)


# -- Samples and cells --------------------------------------------------------


func _advance(units: int) -> void:
	_done_units += units
	progress.emit(_done_units, _total_units)


# Marks this dialogue's slice of the variant's columns from [param from_repeat] on and advances its units.
func _skip_variant(columns: Array, script: LabData.ScriptData, d: int, offset: int, generated: int, reason: String,
		status: int = LabData.CellStatus.ERROR, from_repeat: int = 0) -> void:
	for r in range(from_repeat, columns.size()):
		_mark_dialogue_turns(columns[r], script, d, offset, status, reason)
		_advance(generated)


static func _new_sample(variant: LabData.VariantSnapshot, vi: int, r: int, seed_value: int) -> LabData.SampleResult:
	var sample := LabData.SampleResult.new()
	sample.sample_id = LabData.sample_id(vi, r)
	sample.variant_index = vi
	sample.variant_label = variant.label
	sample.variant_swatch = variant.swatch
	sample.repeat = r
	sample.seed = seed_value
	return sample


# Appends one dialogue's steps to a column, every turn "not run" yet.
static func _append_dialogue_turns(sample: LabData.SampleResult, script: LabData.ScriptData, d: int, reason: String) -> void:
	for ti in script.steps.size():
		sample.turns.append(_fresh_record(script, d, ti, LabData.CellStatus.SKIPPED, reason))


# Resets one dialogue's slice of a column to [param status].
static func _mark_dialogue_turns(sample: LabData.SampleResult, script: LabData.ScriptData, d: int, offset: int,
		status: int, error: String) -> void:
	for ti in script.steps.size():
		sample.turns[offset + ti] = _fresh_record(script, d, ti, status, error)


static func _fresh_record(script: LabData.ScriptData, d: int, ti: int, status: int, error: String) -> LabData.TurnRecord:
	var step: LabData.StepData = script.steps[ti]
	var seeded := ti < script.seed_turn_count
	var record := LabData.TurnRecord.new()
	record.dialogue_index = d
	record.turn_index = ti
	record.seeded = seeded
	record.user_text = step.user
	record.answer_text = step.assistant if seeded else ""
	record.status = status
	record.error_message = error
	return record


static func _every_turn_errored(result: LabData.RunResult) -> bool:
	for sample: LabData.SampleResult in result.samples:
		for turn: LabData.TurnRecord in sample.turns:
			if turn.status != LabData.CellStatus.ERROR:
				return false
	return true


static func _add_issue(result: LabData.RunResult, issue: String) -> void:
	var issues := result.issues
	issues.append(issue)
	result.issues = issues


static func _error_of(reply: Variant) -> TryllError:
	if reply is TryllReply:
		var typed := reply as TryllReply
		if typed.is_ok():
			return TryllError.ok()
		return typed.error if typed.error != null else TryllError.make(-1, "")
	if reply is TryllError:
		return reply
	return TryllError.make(-1, "no reply")
