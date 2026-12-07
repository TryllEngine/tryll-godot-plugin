# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Dialog Lab's run data model (spec 06 3.2): pure data, no scene or editor objects.
##
## [ScriptData] and [StepData] are deep copies of a [TryllDialogScript] taken at Run, so later edits to
## the asset never change a running or finished run. [RunSnapshot] is the immutable run input
## (dialogues, variants, repeats, base seed), captured before any await with [method RunSnapshot.capture]
## (window) or [method RunSnapshot.capture_from_spec] (headless). [RunResult] is a finished or imported
## run: per sample (one variant x one seed) a flat list of [TurnRecord]s holding every dialogue's
## steps back to back. [CheckOutcome] and [LabCheck] are one evaluated check and one authored check
## row (spec 06 3.4). [Experiment] and [ExperimentVariant] are the window-local authoring state.
## [br][br]
## Sample ids ([code]A1[/code], [code]B3[/code]) and the seed rule [code]base_seed + variant_index * 1000 + repeat[/code] are
## part of the exported file and identical on every engine. Times are .NET ticks since the Unix
## epoch (see [code]lab_text_format.gd[/code]).

const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## Status of one cell (one sample x one turn).
enum CellStatus { OK, CHECK_FAIL, ERROR, SKIPPED }
## Status of a whole run.
enum RunStatus { COMPLETED, STOPPED, FAILED }
## Where a check lives: on the step, in the script's global checks, or the built-in tool-call gate.
enum CheckScope { STEP, GLOBAL, GATE }
## Why a turn has no usable diagnostics (Unity [code]TryllDiagnosticsAbsenceReason[/code]; spec 06 2.2).
enum Absence { NONE, SEEDED, SKIPPED, UNAVAILABLE, UNSUPPORTED_SCHEMA, EMPTY, CREATED_BEFORE_DIAGNOSTICS_CAPTURE }

## Export spelling of each [enum CellStatus] (PascalCase).
const CELL_STATUS_NAMES: PackedStringArray = ["Ok", "CheckFail", "Error", "Skipped"]
## Export spelling of each [enum RunStatus].
const RUN_STATUS_NAMES: PackedStringArray = ["completed", "stopped", "failed"]
## Export spelling of each [enum CheckScope].
const CHECK_SCOPE_NAMES: PackedStringArray = ["step", "global", "gate"]
## Unity name of each [enum Absence] (used in [code]diagnostics absent: <name>[/code]).
const ABSENCE_NAMES: PackedStringArray = [
	"None", "Seeded", "Skipped", "Unavailable", "UnsupportedSchema", "Empty", "CreatedBeforeDiagnosticsCapture",
]
## Variant swatches, chosen by position (index mod 5).
const VARIANT_SWATCHES: Array[Color] = [
	Color(0.224, 0.529, 0.898),
	Color(0.565, 0.522, 0.914),
	Color(0.835, 0.318, 0.506),
	Color(0.851, 0.349, 0.149),
	Color(0.098, 0.620, 0.439),
]
## Default repeats per variant (must be above 1: one seed per variant is an anecdote, not a result).
const DEFAULT_REPEATS := 4
## Default base seed (never 0: seed 0 means a random seed on the wire).
const DEFAULT_BASE_SEED := 1
## Label of the first variant of a new experiment.
const BASELINE_LABEL := "Baseline"
## The field path the runner writes each sample's seed to.
const SEED_FIELD_PATH := "Sampling.Seed"


## A canned tool answer of one step.
class CannedToolResultData:
	extends RefCounted
	## Tool name the result answers.
	var tool_name: String = ""
	## Result text.
	var result: String = ""

	## Copy of this result.
	func clone() -> CannedToolResultData:
		var copy := CannedToolResultData.new()
		copy.tool_name = tool_name
		copy.result = result
		return copy


## One step of a [ScriptData].
class StepData:
	extends RefCounted
	## The player line.
	var user: String = ""
	## The reply (used only for seeded steps).
	var assistant: String = ""
	## The step's checks ([TryllDialogCheck] copies; never null).
	var checks: Array = []
	## Canned tool answers ([CannedToolResultData]).
	var tool_results: Array = []

	## A copy of [param step]; null gives an empty step. Null checks and tool results are dropped.
	static func from_asset(step: TryllDialogStep) -> StepData:
		var data := StepData.new()
		if step == null:
			return data
		data.user = step.user
		data.assistant = step.assistant
		data.checks = Helpers.clone_checks(step.checks)
		for item: TryllCannedToolResult in step.tool_results:
			if item == null:
				continue
			var canned := CannedToolResultData.new()
			canned.tool_name = item.tool_name
			canned.result = item.result
			data.tool_results.append(canned)
		return data

	## Deep copy.
	func clone() -> StepData:
		var copy := StepData.new()
		copy.user = user
		copy.assistant = assistant
		copy.checks = Helpers.clone_checks(checks)
		for item: CannedToolResultData in tool_results:
			copy.tool_results.append(item.clone())
		return copy


## A dialog script projection: no resource references, null check slots dropped.
class ScriptData:
	extends RefCounted
	## Asset name of the script.
	var name: String = ""
	## Description text.
	var description: String = ""
	## Number of leading seeded steps.
	var seed_turn_count: int = 0
	## Checks on every generated turn ([TryllDialogCheck] copies).
	var global_checks: Array = []
	## The steps ([StepData]).
	var steps: Array = []

	## Steps after the seeded history; never negative.
	func generated_step_count() -> int:
		return maxi(0, steps.size() - seed_turn_count)

	## A deep copy of [param asset], or [code]null[/code] for a null asset.
	static func from_asset(asset: TryllDialogScript) -> ScriptData:
		if asset == null:
			return null
		var data := ScriptData.new()
		data.name = Helpers.asset_name(asset)
		data.description = asset.description
		data.seed_turn_count = asset.seed_turn_count
		data.global_checks = Helpers.clone_checks(asset.global_checks)
		for step: TryllDialogStep in asset.steps:
			data.steps.append(StepData.from_asset(step))
		return data

	## Deep copy.
	func clone() -> ScriptData:
		var copy := ScriptData.new()
		copy.name = name
		copy.description = description
		copy.seed_turn_count = seed_turn_count
		copy.global_checks = Helpers.clone_checks(global_checks)
		for step: StepData in steps:
			copy.steps.append(step.clone())
		return copy


## One parameter override: node name, Unity field path ([code]SystemPrompt[/code], [code]Sampling.Seed[/code]),
## value in its round-trip text form.
class ParamOverride:
	extends RefCounted
	## Node instance name.
	var node_name: String = ""
	## Unity-form field path.
	var field_path: String = ""
	## Value text.
	var value: String = ""

	## A new override.
	static func make(node: String, field: String, text: String) -> ParamOverride:
		var o := ParamOverride.new()
		o.node_name = node
		o.field_path = field
		o.value = text
		return o

	## Copy.
	func clone() -> ParamOverride:
		return make(node_name, field_path, value)


## A node's name and params class name ([code]TryllGenerateParams[/code]).
class NodeSummary:
	extends RefCounted
	## Node name.
	var name: String = ""
	## Params class name, as Unity writes it.
	var type: String = ""


## One variant's execution input and provenance, captured before connecting.
class VariantSnapshot:
	extends RefCounted
	## Position in the run.
	var index: int = 0
	## Variant label.
	var label: String = ""
	## Positional swatch.
	var swatch: Color = Color.WHITE
	## Name of the agent the variant runs.
	var agent_name: String = ""
	## True when the variant set its own agent.
	var agent_is_override: bool = false
	## Workflow asset name.
	var workflow_asset_name: String = ""
	## Graph start node.
	var graph_start_node: String = ""
	## The effective default model: the override, else the graph default.
	var default_model_name: String = ""
	## Effective default plus every node's own model name; unique, sorted ordinal.
	var model_names: PackedStringArray = PackedStringArray()
	## The graph's nodes ([NodeSummary]).
	var nodes: Array = []
	## The variant's overrides ([ParamOverride]).
	var overrides: Array = []
	## The agent's Maintain Dialogue History flag.
	var maintain_dialogue_history: bool = true
	## The per-variant model, or [code]""[/code] for the workflow default.
	var model_override: String = ""
	## Uncanned tool calls may be answered by the scene agent's handler.
	var use_live_tools: bool = false
	## Execution only, never exported: a deep clone of the graph.
	var graph: TryllGraphDescription = null
	## Execution only: declared variables merged with the agent's overrides ([TryllVariableDecl]).
	var variables: Array = []
	## Execution only: the agent's create voice (the voice dictionary or profile), or [code]null[/code].
	var voice: Variant = null


## The immutable run input.
class RunSnapshot:
	extends RefCounted
	## 32 lower-case hex digits.
	var run_id: String = ""
	## Capture time (ticks since the Unix epoch, UTC).
	var captured_at_ticks: int = 0
	## The dialogues, in order ([ScriptData]).
	var dialogues: Array = []
	## Seeds per variant (at least 1).
	var repeats: int = 1
	## Base of the seed rule (at least 1).
	var base_seed: int = 1
	## Name of the window's default agent.
	var default_agent_name: String = ""
	## Name of the settings the run used.
	var settings_asset_name: String = ""
	## The variants ([VariantSnapshot]).
	var variants: Array = []

	## [code]base_seed + variant_index * 1000 + repeat[/code].
	func derive_seed(variant_index: int, repeat: int) -> int:
		return base_seed + variant_index * 1000 + repeat

	## Variants x repeats.
	func planned_cells() -> int:
		return variants.size() * maxi(1, repeats)

	## Generated steps over all dialogues.
	func generated_steps_per_sample() -> int:
		var total := 0
		for d: ScriptData in dialogues:
			total += d.generated_step_count()
		return total

	## Planned cells x generated steps per sample.
	func planned_generated_turns() -> int:
		return planned_cells() * generated_steps_per_sample()

	## Steps over all dialogues.
	func total_steps() -> int:
		var total := 0
		for d: ScriptData in dialogues:
			total += d.steps.size()
		return total

	## Index in a sample's flat turn list of dialogue [param dialogue]'s first step.
	func turn_offset(dialogue: int) -> int:
		var offset := 0
		for d in mini(dialogue, dialogues.size()):
			offset += (dialogues[d] as ScriptData).steps.size()
		return offset

	## Window capture. [param scripts] are [TryllDialogScript]s (null entries skipped). For each
	## experiment variant, [param effective_agent] is called with the [ExperimentVariant] and returns the agent
	## it runs as a dictionary, or an empty dictionary / [code]null[/code] when there is none:
	## [code]{name: String, workflow: TryllWorkflow, variables: Array[TryllVariableDecl] (declared merged with
	## the agent's overrides), voice: Variant, maintain_dialogue_history: bool}[/code].
	static func capture(settings_asset_name: String, default_agent_name: String, scripts: Array,
			experiment: Experiment, effective_agent: Callable) -> RunSnapshot:
		var snap := RunSnapshot.new()
		snap.run_id = TextFormat.new_run_id()
		snap.captured_at_ticks = TextFormat.now_ticks()
		snap.dialogues = _dialogues_of(scripts)
		snap.repeats = maxi(1, experiment.repeats)
		snap.base_seed = maxi(1, experiment.base_seed)
		snap.default_agent_name = default_agent_name
		snap.settings_asset_name = settings_asset_name
		for i in experiment.variants.size():
			var v: Variant = experiment.variants[i]
			var agent: Variant = effective_agent.call(v) if effective_agent.is_valid() else null
			var spec: Dictionary = agent if agent is Dictionary else {}
			var has_agent := not spec.is_empty()
			var workflow: TryllWorkflow = spec.get("workflow") as TryllWorkflow
			var variables: Array = spec.get("variables", []) if has_agent else []
			snap.variants.append(build_variant(i, v, str(spec.get("name", "")), workflow, variables,
					spec.get("voice"), (not has_agent) or bool(spec.get("maintain_dialogue_history", true))))
		return snap

	## Headless capture: one variant from a workflow instead of a scene agent. [param spec] is
	## [code]{workflow: TryllWorkflow, name: String, variable_overrides: Array[TryllVariableOverride],
	## maintain_dialogue_history: bool, model: String}[/code]. The voice is null.
	static func capture_from_spec(settings_asset_name: String, spec: Dictionary, scripts: Array,
			seeds: int, base_seed_value: int) -> RunSnapshot:
		var snap := RunSnapshot.new()
		var agent_name := str(spec.get("name", ""))
		snap.run_id = TextFormat.new_run_id()
		snap.captured_at_ticks = TextFormat.now_ticks()
		snap.dialogues = _dialogues_of(scripts)
		snap.repeats = maxi(1, seeds)
		snap.base_seed = maxi(1, base_seed_value)
		snap.default_agent_name = agent_name
		snap.settings_asset_name = settings_asset_name
		var variant := ExperimentVariant.new()
		variant.label = agent_name
		variant.model_override = str(spec.get("model", ""))
		var workflow: TryllWorkflow = spec.get("workflow") as TryllWorkflow
		var declared: Array = workflow.variables if workflow != null else []
		var merged := Helpers.merge_variable_overrides(declared, spec.get("variable_overrides", []))
		snap.variants.append(build_variant(0, variant, agent_name, workflow, merged, null,
				bool(spec.get("maintain_dialogue_history", true))))
		return snap

	## One [VariantSnapshot] from an [ExperimentVariant] and the agent it runs.
	static func build_variant(i: int, v: Variant, agent_name: String, workflow: TryllWorkflow,
			variables: Array, voice: Variant, maintain_dialogue_history: bool) -> VariantSnapshot:
		var graph: TryllGraphDescription = workflow.graph if workflow != null else null
		var experiment_variant := v as ExperimentVariant
		var model := experiment_variant.model_override.strip_edges() if experiment_variant != null else ""
		var snap := VariantSnapshot.new()
		snap.index = i
		snap.label = experiment_variant.label if experiment_variant != null else "Variant %d" % (i + 1)
		snap.swatch = Helpers.variant_swatch(i)
		snap.agent_name = agent_name
		snap.agent_is_override = experiment_variant != null and experiment_variant.agent_override != null
		snap.workflow_asset_name = Helpers.asset_name(workflow)
		snap.graph_start_node = graph.start_node if graph != null else ""
		snap.default_model_name = model if not model.is_empty() else (graph.default_model_name if graph != null else "")
		snap.model_override = model
		snap.graph = Helpers.clone_graph(graph)
		for decl: Variant in variables:
			if decl is TryllVariableDecl:
				snap.variables.append((decl as TryllVariableDecl).clone())
		snap.voice = voice
		snap.maintain_dialogue_history = maintain_dialogue_history
		snap.use_live_tools = experiment_variant.use_live_tools if experiment_variant != null else false
		if experiment_variant != null:
			for o: ParamOverride in experiment_variant.overrides:
				if o != null:
					snap.overrides.append(o.clone())
		_fill_node_provenance(snap, graph)
		return snap

	static func _fill_node_provenance(snap: VariantSnapshot, graph: TryllGraphDescription) -> void:
		var models: Dictionary = {}
		if not snap.default_model_name.is_empty():
			models[snap.default_model_name] = true
		if graph != null:
			for node: TryllNodeDescription in graph.nodes:
				if node == null:
					continue
				var summary := NodeSummary.new()
				summary.name = node.node_name
				summary.type = Helpers.params_type_name(node.params)
				snap.nodes.append(summary)
				if node.params == null:
					continue
				var row: Variant = node.params.get_field_meta().get("model_name")
				if row is Dictionary and str(row.get("kind", "")) == "string":
					var model_name := str(node.params.get("model_name"))
					if not model_name.is_empty():
						models[model_name] = true
		var names := PackedStringArray(models.keys())
		names.sort()
		snap.model_names = names

	static func _dialogues_of(scripts: Array) -> Array:
		var result: Array = []
		for script: Variant in scripts:
			if script is TryllDialogScript:
				result.append(ScriptData.from_asset(script))
		return result


## One evaluated check on one turn. Identity is [member scope] + [member index].
class CheckOutcome:
	extends RefCounted
	## [enum CheckScope].
	var scope: int = CheckScope.STEP
	## Position in the step's or the script's list; 0 for the gate; -1 for an unmatched imported failure.
	var index: int = 0
	## Check type id, or [code]unexpected_tool_call[/code] for the gate.
	var check_type: String = ""
	## How it passed or failed ([code]must_contain[/code], [code]intent_unavailable[/code], ...).
	var kind: String = ""
	## The check's argument.
	var arg: String = ""
	## True when the check passed.
	var passed: bool = false
	## What actually happened, or [code]""[/code] when nothing is reported.
	var actual: String = ""
	## Chip text.
	var label: String = ""

	## Copy.
	func clone() -> CheckOutcome:
		var copy := CheckOutcome.new()
		copy.scope = scope
		copy.index = index
		copy.check_type = check_type
		copy.kind = kind
		copy.arg = arg
		copy.passed = passed
		copy.actual = actual
		copy.label = label
		return copy


## One authored check row of a turn (what the Grid band and the Turn Inspector list).
class LabCheck:
	extends RefCounted
	## Row label (the author's note, else the generated label).
	var label: String = ""
	## Check kind.
	var kind: String = ""
	## Check argument.
	var arg: String = ""
	## [enum CheckScope].
	var scope: int = CheckScope.STEP
	## Position in its list (0 for the gate).
	var index: int = 0


## One turn of one sample.
class TurnRecord:
	extends RefCounted
	## Which dialogue of the snapshot.
	var dialogue_index: int = 0
	## Step index within that dialogue.
	var turn_index: int = 0
	## True for a seeded (injected) turn.
	var seeded: bool = false
	## The user line.
	var user_text: String = ""
	## The answer text.
	var answer_text: String = ""
	## Word count of the answer.
	var words: int = 0
	## [enum CellStatus].
	var status: int = CellStatus.OK
	## Every evaluated check, passes included ([CheckOutcome]).
	var check_outcomes: Array = []
	## Error text, or [code]""[/code].
	var error_message: String = ""
	## Wall-clock or server duration.
	var duration_ms: int = 0
	## Time to first token.
	var ttft_ms: int = 0
	## Tokens generated.
	var tokens_generated: int = 0
	## The server's diagnostics text exactly as received ([code]""[/code] when none).
	var debug_info_raw: String = ""
	## The parsed diagnostics, or [code]null[/code].
	var debug_info: Variant = null

	## The outcomes that failed.
	func failed_checks() -> Array:
		var failed: Array = []
		for o: CheckOutcome in check_outcomes:
			if not o.passed:
				failed.append(o)
		return failed


## One variant x one seed column.
class SampleResult:
	extends RefCounted
	## [code]A1[/code], [code]B3[/code], ...
	var sample_id: String = ""
	## Variant position.
	var variant_index: int = 0
	## Variant label.
	var variant_label: String = ""
	## Variant swatch.
	var variant_swatch: Color = Color.WHITE
	## Repeat (0-based).
	var repeat: int = 0
	@warning_ignore("shadowed_global_identifier")
	## The seed.
	var seed: int = 0
	## Every dialogue's steps back to back ([TurnRecord]).
	var turns: Array = []


## The server a run used.
class ServerIdentity:
	extends RefCounted
	## Server executable path.
	var exe_path: String = ""
	## Build configuration.
	var build_config: String = ""
	## Server version.
	var version: String = ""
	## Server run id.
	var run_id: String = ""
	## True when the client started (manages) the server.
	var managed: bool = false


## A completed, stopped or imported run.
class RunResult:
	extends RefCounted
	## The run input.
	var snapshot: RunSnapshot = null
	## The server identity.
	var server: ServerIdentity = ServerIdentity.new()
	## Start time (ticks since the Unix epoch, UTC).
	var started_at_ticks: int = 0
	## End time (ticks since the Unix epoch, UTC).
	var completed_at_ticks: int = 0
	## [enum RunStatus].
	var status: int = RunStatus.COMPLETED
	## Run notes.
	var issues: PackedStringArray = PackedStringArray()
	## Samples ([SampleResult]), variant-major then repeat.
	var samples: Array = []


## One variant of the window-local experiment.
class ExperimentVariant:
	extends RefCounted
	## User label.
	var label: String = "Variant"
	## Stored swatch (informational; swatches are positional).
	var swatch: Color = VARIANT_SWATCHES[0]
	## The agent node this variant runs, or [code]null[/code] for the window default.
	var agent_override: Object = null
	## Persisted id of [member agent_override] ([code]<scene path>::<node path>[/code]); kept when unresolved.
	var agent_override_id: String = ""
	## Per-variant model, or [code]""[/code] for the workflow default.
	var model_override: String = ""
	## Uncanned tool calls may be answered by the scene agent's handler.
	var use_live_tools: bool = false
	## Overrides ([ParamOverride]).
	var overrides: Array = []

	## A new variant labelled [param text].
	static func labelled(text: String) -> ExperimentVariant:
		var v := ExperimentVariant.new()
		v.label = text
		return v

	## Copy (the agent reference is shared).
	func clone() -> ExperimentVariant:
		var copy := ExperimentVariant.new()
		copy.label = label
		copy.swatch = swatch
		copy.agent_override = agent_override
		copy.agent_override_id = agent_override_id
		copy.model_override = model_override
		copy.use_live_tools = use_live_tools
		for o: ParamOverride in overrides:
			copy.overrides.append(o.clone())
		return copy


## The window-local run configuration.
class Experiment:
	extends RefCounted
	## The variants ([ExperimentVariant]); one Baseline by default.
	var variants: Array = [ExperimentVariant.labelled(BASELINE_LABEL)]
	## Seeds per variant (at least 1, default 4).
	var repeats: int = DEFAULT_REPEATS
	## Seed base (at least 1).
	var base_seed: int = DEFAULT_BASE_SEED

	## [code]base_seed + variant_index * 1000 + repeat[/code].
	func derive_seed(variant_index: int, repeat: int) -> int:
		return base_seed + variant_index * 1000 + repeat

	## Variants x repeats.
	func total_samples() -> int:
		return variants.size() * maxi(1, repeats)


## Shared helpers (inner classes cannot call this script's static functions directly).
class Helpers:
	extends RefCounted

	## The swatch of the variant at [param index] (positional).
	static func variant_swatch(index: int) -> Color:
		return VARIANT_SWATCHES[posmod(index, VARIANT_SWATCHES.size())]

	## The name of an asset as the Lab reports it: [member Resource.resource_name], else the file name of
	## its path without extension, else [code]""[/code].
	static func asset_name(resource: Resource) -> String:
		if resource == null:
			return ""
		if not resource.resource_name.is_empty():
			return resource.resource_name
		var path := resource.resource_path
		if path.is_empty() or path.contains("::"):
			return ""
		return path.get_file().get_basename()

	## The params class name Unity writes for a node ([code]TryllGenerateParams[/code]), or [code]""[/code] for null.
	static func params_type_name(params: Object) -> String:
		return params.get_class() if params != null else ""

	## A deep clone of [param graph] (params included) for baking, or [code]null[/code].
	static func clone_graph(graph: TryllGraphDescription) -> TryllGraphDescription:
		return graph.clone_deep() if graph != null else null

	## Deep copies of [param checks], null slots dropped.
	static func clone_checks(checks: Array) -> Array:
		var result: Array = []
		for check: Variant in checks:
			if check is TryllDialogCheck:
				result.append((check as TryllDialogCheck).clone())
		return result

	## The workflow's declared variables with an agent's overrides applied (Unity
	## [code]MergeVariableOverrides[/code]). The first override per name counts; a disabled one, or one whose
	## type differs (warned), keeps the declared value. Overrides that match no declaration are warned
	## about and ignored. Returns new [TryllVariableDecl] copies in declaration order.
	static func merge_variable_overrides(declared: Array, overrides: Array) -> Array:
		var result: Array = []
		var first_by_name: Dictionary = {}
		for o: Variant in overrides:
			if not (o is TryllVariableOverride):
				continue
			var override_item := o as TryllVariableOverride
			if override_item.var_name.is_empty() or first_by_name.has(override_item.var_name):
				continue
			first_by_name[override_item.var_name] = override_item
		var declared_names: Dictionary = {}
		for d: Variant in declared:
			if not (d is TryllVariableDecl):
				continue
			var decl := d as TryllVariableDecl
			if decl.var_name.is_empty():
				continue
			declared_names[decl.var_name] = true
			var ov: TryllVariableOverride = first_by_name.get(decl.var_name)
			if ov != null and ov.enabled and ov.value != null:
				if ov.value.type == decl.type:
					var merged := ov.value.clone()
					merged.var_name = decl.var_name
					merged.allow_output_substitution = decl.type != TryllVariableDecl.TYPE_STRING_SET \
							and decl.allow_output_substitution
					result.append(merged)
					continue
				TryllLog.warning("Dialog Lab: variable override '%s' type mismatch (declared %s, override %s) — using the declared initial value" % [
					decl.var_name, TryllVariableDecl.type_display_name(decl.type),
					TryllVariableDecl.type_display_name(ov.value.type)])
			result.append(decl.clone())
		for o: Variant in overrides:
			if not (o is TryllVariableOverride):
				continue
			var override_item := o as TryllVariableOverride
			if not override_item.enabled or override_item.var_name.is_empty():
				continue
			if not declared_names.has(override_item.var_name):
				TryllLog.warning("Dialog Lab: variable override '%s' does not match any declared variable — ignoring (stale?)" % override_item.var_name)
		return result


## Export name of a [enum CellStatus].
static func cell_status_name(status: int) -> String:
	return CELL_STATUS_NAMES[status] if status >= 0 and status < CELL_STATUS_NAMES.size() else CELL_STATUS_NAMES[0]


## [enum CellStatus] of an export name (exact spelling); unknown names read as [constant CellStatus.OK].
static func parse_cell_status(text: String) -> int:
	var index := CELL_STATUS_NAMES.find(text)
	return index if index >= 0 else CellStatus.OK


## Export name of a [enum RunStatus].
static func run_status_name(status: int) -> String:
	return RUN_STATUS_NAMES[status] if status >= 0 and status < RUN_STATUS_NAMES.size() else RUN_STATUS_NAMES[0]


## [enum RunStatus] of a name: [code]stopped[/code] and [code]failed[/code] (any case); anything else is completed.
static func parse_run_status(text: String) -> int:
	match text.to_lower():
		"stopped":
			return RunStatus.STOPPED
		"failed":
			return RunStatus.FAILED
	return RunStatus.COMPLETED


## Export name of a [enum CheckScope].
static func scope_name(scope: int) -> String:
	return CHECK_SCOPE_NAMES[scope] if scope >= 0 and scope < CHECK_SCOPE_NAMES.size() else CHECK_SCOPE_NAMES[0]


## [enum CheckScope] of an export name; unknown names read as [constant CheckScope.STEP].
static func parse_scope(text: String) -> int:
	var index := CHECK_SCOPE_NAMES.find(text)
	return index if index >= 0 else CheckScope.STEP


## Unity name of an [enum Absence].
static func absence_name(absence: int) -> String:
	return ABSENCE_NAMES[absence] if absence >= 0 and absence < ABSENCE_NAMES.size() else str(absence)


## Sample id: the variant letter ([code]A[/code] + index) and the 1-based repeat ([code]B3[/code]).
static func sample_id(variant_index: int, repeat: int) -> String:
	return char(0x41 + variant_index) + str(repeat + 1)


## A deep clone of [param graph] (params included) for baking, or [code]null[/code].
static func clone_graph(graph: TryllGraphDescription) -> TryllGraphDescription:
	return Helpers.clone_graph(graph)


## The swatch of the variant at [param index] (positional).
static func variant_swatch(index: int) -> Color:
	return Helpers.variant_swatch(index)


## The name of an asset as the Lab reports it: [member Resource.resource_name], else the file name of
## its path without extension, else [code]""[/code].
static func asset_name(resource: Resource) -> String:
	return Helpers.asset_name(resource)


## The params class name Unity writes for a node ([code]TryllGenerateParams[/code]), or [code]""[/code] for null.
static func params_type_name(params: Object) -> String:
	return Helpers.params_type_name(params)


## Deep copies of [param checks], null slots dropped.
static func clone_checks(checks: Array) -> Array:
	return Helpers.clone_checks(checks)


## The workflow's declared variables with an agent's overrides applied (see [method Helpers.merge_variable_overrides]).
static func merge_variable_overrides(declared: Array, overrides: Array) -> Array:
	return Helpers.merge_variable_overrides(declared, overrides)
