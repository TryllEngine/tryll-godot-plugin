# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllAgentConfig
extends RefCounted
## Everything agent creation needs, read from the exported properties of a [code]TryllAgent[/code] node.
##
## [method from_node] reads the node's exported values only, through [method Object.get]; it never calls a method
## on the node. It therefore works on a scene node that is not running: the editor's Chat and Dialog Lab build their
## own, editor-owned agent from the selected node this way. The [code]TryllAgent[/code] node uses it for its own
## creation too, so both paths send the same thing. [method from_values] takes the same values directly.
## [codeblock]
## var config := TryllAgentConfig.from_node(scene_agent_node)
## if not config.is_ok():
##     push_warning(config.error.message)
##     return
## var reply: TryllReply = await TryllClientNode.get_instance().request_create_agent(config.graph,
##     config.to_create_options())
## [/codeblock]
## [b]Variable overrides[/b] ([method merge_variable_overrides]): the workflow owns each declaration (name and type);
## an enabled override may replace only the initial value of the declaration with the same name and type. The first
## override per name counts. A type mismatch or an override that names no declared variable is skipped with a
## warning.
## [br][br]
## [b]Voice[/b] ([method resolve_create_voice]): the node's voice profile, or a copy of it whose default delivery mode
## is the node's delivery override. The shared profile resource is never changed.

## Start of the error when no workflow is assigned (code [code]GRAPH_COMPILATION_FAILED[/code]); the full text is
## [method missing_workflow_message].
const MISSING_WORKFLOW_MESSAGE := "TryllAgent.create_agent: workflow is not assigned"
## Warning when the workflow speaks and no voice is assigned (%s = node name, workflow name).
const NO_VOICE_WARNING := "TryllAgent '%s': workflow '%s' speaks but no Voice profile is assigned; the server will reject agent creation (AgentVoiceRequired)."
## Warning when an override has another type than its declaration (%s = name, declared type, override type).
const OVERRIDE_TYPE_MISMATCH_WARNING := "TryllAgent: variable override '%s' type mismatch (declared %s, override %s) — using the declared initial value"
## Warning when an enabled override names no declared variable (%s = name).
const OVERRIDE_STALE_WARNING := "TryllAgent: variable override '%s' does not match any declared variable — ignoring (stale?)"
## The exported properties [method from_node] reads.
const NODE_PROPERTIES: Array[StringName] = [
	&"workflow", &"variable_overrides", &"enable_diagnostics", &"maintain_dialogue_history",
	&"kv_cache_initialization", &"workload", &"voice", &"override_voice_delivery", &"voice_delivery",
]

## The workflow resource, or null.
var workflow: TryllWorkflow = null
## The workflow's graph (the resource itself, not a copy; agent creation copies it before resolving Text IDs).
var graph: TryllGraphDescription = null
## The declared variables with the overrides applied, as new [TryllVariableDecl] copies in declaration order.
var variables: Array[TryllVariableDecl] = []
## The voice sent at creation: the profile, a copy carrying the delivery override, or null.
var voice: TryllVoiceProfile = null
## Request server diagnostics at creation.
var enable_diagnostics: bool = false
## Keep the dialogue history across turns.
var maintain_dialogue_history: bool = true
## A [code]TryllEnums.AGENT_KV_CACHE_INITIALIZATION_*[/code] value.
var kv_cache_initialization: int = 0
## A [code]TryllEnums.AGENT_WORKLOAD_*[/code] value.
var workload: int = 0
## The workflow's text table (passed to the text provider with every Text ID).
var text_table: String = ""
## Name of the workflow used in Text ID errors.
var asset_name: String = ""
## Label of the agent (the node name); the Agent Log shows it.
var display_name: String = ""
## True when the graph has a speaking node (Speak, GenerateAndSpeak), so the agent needs a voice.
var uses_tts: bool = false
## Ok, or [code]GRAPH_COMPILATION_FAILED[/code] [method missing_workflow_message] when no workflow is assigned.
var error: TryllError = TryllError.ok()
## Warnings found while reading the values (stale or mismatched overrides, a speaking graph without a voice).
var warnings: PackedStringArray = PackedStringArray()


## The missing-workflow error: [constant MISSING_WORKFLOW_MESSAGE], the hint
## ([code]TryllAgent.MISSING_WORKFLOW_HINT[/code]) and the getting-started page (Unity
## [code]MissingWorkflowAssetError[/code]).
static func missing_workflow_message() -> String:
	return MISSING_WORKFLOW_MESSAGE + ". " + TryllAgent.MISSING_WORKFLOW_HINT + " Getting started: " \
		+ TryllDocs.url(TryllDocs.GETTING_STARTED)


## True when agent creation can be requested with this configuration (a workflow is assigned).
func is_ok() -> bool:
	return error == null or error.is_ok()


## The [code]options[/code] Dictionary of [method TryllClientNode.request_create_agent]: enable_diagnostics,
## maintain_dialogue_history, variables, kv_cache_initialization, workload, text_table, asset_name, voice and
## display_name.
func to_create_options() -> Dictionary:
	var decls: Array[TryllVariableDecl] = []
	for decl: TryllVariableDecl in variables:
		decls.append(decl.clone())
	return {
		"enable_diagnostics": enable_diagnostics,
		"maintain_dialogue_history": maintain_dialogue_history,
		"variables": decls,
		"kv_cache_initialization": kv_cache_initialization,
		"workload": workload,
		"text_table": text_table,
		"asset_name": asset_name,
		"voice": voice,
		"display_name": display_name,
	}


## The configuration of the agent node [param node], read from its exported properties only (see
## [constant NODE_PROPERTIES]); a missing or wrongly typed property reads as its default. The node name becomes
## [member display_name]. With [param log_warnings] the warnings are also logged.
static func from_node(node: Object, log_warnings: bool = true) -> TryllAgentConfig:
	if node == null:
		return from_values(null, [], null, false, "", true, 0, 0, false, "", log_warnings)
	var name_value: Variant = node.get(&"name")
	return from_values(
		node.get(&"workflow") as TryllWorkflow if node.get(&"workflow") is TryllWorkflow else null,
		_array_of(node.get(&"variable_overrides")),
		node.get(&"voice") as TryllVoiceProfile if node.get(&"voice") is TryllVoiceProfile else null,
		_bool_of(node.get(&"override_voice_delivery"), false),
		_string_of(node.get(&"voice_delivery")),
		_bool_of(node.get(&"maintain_dialogue_history"), true),
		_int_of(node.get(&"kv_cache_initialization")),
		_int_of(node.get(&"workload")),
		_bool_of(node.get(&"enable_diagnostics"), false),
		"" if name_value == null else str(name_value),
		log_warnings)


## The configuration made of these values (the exported properties of a [code]TryllAgent[/code] node).
## [param variable_overrides] holds [TryllVariableOverride] entries; other entries are ignored.
static func from_values(workflow_value: TryllWorkflow, variable_overrides: Array = [], voice_value: TryllVoiceProfile = null,
		override_voice_delivery: bool = false, voice_delivery: String = "", maintain_history: bool = true,
		kv_init: int = 0, workload_value: int = 0, diagnostics: bool = false, label: String = "",
		log_warnings: bool = true) -> TryllAgentConfig:
	var config := TryllAgentConfig.new()
	config.workflow = workflow_value
	config.enable_diagnostics = diagnostics
	config.maintain_dialogue_history = maintain_history
	config.kv_cache_initialization = kv_init
	config.workload = workload_value
	config.display_name = label
	config.voice = resolve_create_voice(voice_value, override_voice_delivery, voice_delivery)
	if workflow_value == null:
		config.error = TryllError.make(TryllErrorCode.GRAPH_COMPILATION_FAILED, missing_workflow_message())
		return config
	config.graph = workflow_value.graph
	config.text_table = workflow_value.text_table
	config.asset_name = asset_name_of(workflow_value)
	config.uses_tts = TryllNodeMeta.graph_uses_tts(config.graph)
	var found: Array = []
	config.variables = merge_variable_overrides(workflow_value.variables, variable_overrides, false, found)
	if config.voice == null and config.uses_tts:
		found.append(NO_VOICE_WARNING % [label, config.asset_name])
	config.warnings = PackedStringArray(found)
	if log_warnings:
		for text: String in config.warnings:
			TryllLog.warning(text)
	return config


## The [param declared] variables with the enabled [param overrides] applied (Unity
## [code]MergeVariableOverrides[/code]): one new [TryllVariableDecl] per declaration with a name, in order. The first
## override per name counts; a disabled first entry keeps the declared value. An enabled override of the same type
## gives the declaration's name and type with the override's values; a string-set variable never allows output
## substitution. A type mismatch keeps the declared value. With [param log_warnings] each skipped override is logged;
## the texts are also appended to [param warnings_out].
static func merge_variable_overrides(declared: Array, overrides: Array, log_warnings: bool = true,
		warnings_out: Array = []) -> Array[TryllVariableDecl]:
	var result: Array[TryllVariableDecl] = []
	var first_by_name: Dictionary = {}
	for entry: Variant in overrides:
		if not entry is TryllVariableOverride:
			continue
		var item := entry as TryllVariableOverride
		if item.var_name.is_empty() or first_by_name.has(item.var_name):
			continue
		first_by_name[item.var_name] = item
	var declared_names: Dictionary = {}
	for entry: Variant in declared:
		if not entry is TryllVariableDecl:
			continue
		var decl := entry as TryllVariableDecl
		if decl.var_name.is_empty():
			continue
		declared_names[decl.var_name] = true
		var item: TryllVariableOverride = first_by_name.get(decl.var_name, null)
		if item != null and item.enabled and item.value != null:
			if item.value.type == decl.type:
				var merged := item.value.clone()
				merged.resource_name = decl.resource_name
				merged.var_name = decl.var_name
				merged.type = decl.type
				merged.allow_output_substitution = decl.type != TryllVariableDecl.TYPE_STRING_SET \
					and decl.allow_output_substitution
				result.append(merged)
				continue
			_warn(OVERRIDE_TYPE_MISMATCH_WARNING % [decl.var_name, TryllVariableDecl.type_display_name(decl.type),
				TryllVariableDecl.type_display_name(item.value.type)], log_warnings, warnings_out)
		result.append(decl.clone())
	for entry: Variant in overrides:
		if not entry is TryllVariableOverride:
			continue
		var item := entry as TryllVariableOverride
		if item.enabled and not item.var_name.is_empty() and not declared_names.has(item.var_name):
			_warn(OVERRIDE_STALE_WARNING % item.var_name, log_warnings, warnings_out)
	return result


## The voice sent by the next agent creation: [param profile] itself, or (with [param override_delivery]) a deep copy
## whose default delivery mode is [param delivery] ([code]"neutral"[/code] and empty both mean neutral). Null when
## [param profile] is null.
static func resolve_create_voice(profile: TryllVoiceProfile, override_delivery: bool, delivery: String) -> TryllVoiceProfile:
	if profile == null or not override_delivery:
		return profile
	var resolved := profile.clone_deep()
	var mode := normalize_voice_delivery(delivery)
	resolved.default_delivery_mode = TryllVoiceProfile.NEUTRAL_MODE if mode.is_empty() else mode
	return resolved


## The delivery mode an agent made from these values starts with: the override when [param override_delivery] is
## on, else the profile's default. Empty means neutral.
static func effective_voice_delivery(profile: TryllVoiceProfile, override_delivery: bool, delivery: String) -> String:
	if override_delivery:
		return normalize_voice_delivery(delivery)
	return normalize_voice_delivery(profile.default_delivery_mode if profile != null else "")


## [param mode] with the built-in [code]"neutral"[/code] mapped to [code]""[/code] (Unity
## [code]NormalizeVoiceDelivery[/code]).
static func normalize_voice_delivery(mode: String) -> String:
	return "" if mode == TryllVoiceProfile.NEUTRAL_MODE else mode


## Name of [param resource] in messages: its [member Resource.resource_name], else its file name without extension,
## else [code]""[/code].
static func asset_name_of(resource: Resource) -> String:
	if resource == null:
		return ""
	if not resource.resource_name.is_empty():
		return resource.resource_name
	return resource.resource_path.get_file().get_basename()


static func _warn(text: String, log_warnings: bool, warnings_out: Array) -> void:
	warnings_out.append(text)
	if log_warnings:
		TryllLog.warning(text)


static func _array_of(value: Variant) -> Array:
	return value if value is Array else []


static func _bool_of(value: Variant, fallback: bool) -> bool:
	return bool(value) if value is bool else fallback


static func _int_of(value: Variant) -> int:
	return int(value) if value is int or value is float else 0


static func _string_of(value: Variant) -> String:
	return str(value) if value is String or value is StringName else ""
