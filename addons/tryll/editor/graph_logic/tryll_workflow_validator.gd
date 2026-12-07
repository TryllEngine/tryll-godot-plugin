# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Authoring checks for a workflow graph (Unity [code]TryllWorkflowValidator.Validate[/code], spec 04
## section 6).
##
## [method validate] runs every rule in the fixed order of the spec and returns all findings as
## [code]tryll_validation_issue.gd[/code] objects (no short-circuit): start node, names, exits,
## orphans, pauses without a timeout, name and slot grammar, duplicate slots, slot availability,
## storage file-picker paths, variables, Branch, ClassifyIntent margins, Summarize and
## ClassifyAttributesLLM. Messages are Unity's, word for word, with the Godot API names in the pause
## advisory and PCRE2 in the regex hint.
## [br][br]
## The storage existence checks resolve the storage root from the Project Settings unless a root is
## passed. [method report] logs the result the way the "Validate Workflow" entry point does.

const Issue := preload("res://addons/tryll/editor/graph_logic/tryll_validation_issue.gd")
const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")
const Slots := preload("res://addons/tryll/editor/graph_logic/tryll_slot_graph_analysis.gd")
const Rename := preload("res://addons/tryll/editor/graph_logic/tryll_rename_propagation.gd")
const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")

## Reserved choice id of ClassifyAttributesLLM ([code]nodes.fbs[/code] [code]uncertain_choice[/code]).
const UNCERTAIN_CHOICE_ID := "#uncertain"
## Most file-picker nesting levels walked by [method file_picker_values].
const MAX_FILE_PICKER_DEPTH := 6
## Largest output-substitution string value, in UTF-8 bytes.
const MAX_SUBSTITUTION_BYTES := 2048
## Field name of the embedded-storage config field (Retrieve, ClassifyIntent).
const EMBEDDED_STORAGE_FIELD := "embedded_string_storage"
## Sub-table class whose path field holds a LoRA adapter file.
const LORA_ADAPTER_CLASS := "TryllLoraAdapter"
## Branch test names, indexed by the [code]BranchTest[/code] enum value.
const BRANCH_TEST_NAMES: Array[String] = ["NonEmpty", "IsTrue", "Equals", "EqualsIgnoreCase", "Contains", "Regex", "Expression"]
## Rule 5b advisory after the node name (Godot API names in place of Unity's).
const PAUSE_ADVISORY := " pauses the turn and has no Pause Timeout Ms: your game must call resume (connect to the TryllClient paused signal, or register_tool a handler for a pausing Tool Call). An unresumed pause holds the agent open and rejects further send_message calls with AgentBusy. Set a Pause Timeout Ms (with a Timeout Exit for a fallback line) if the game cannot guarantee a resume."
## Message of a validation run that found nothing (after the asset label).
const OK_SUFFIX := ": OK — no issues found."

const _DEFAULT_ATTRIBUTE_THRESHOLD := 0.5
const _DEFAULT_ATTRIBUTE_SCORE_THRESHOLD := 0.5
const _DEFAULT_ATTRIBUTE_MARGIN := 0.15
const _FLOAT_TOLERANCE := 0.0001


## Validates [param workflow]'s graph against its declared variables. A null workflow gives
## [code]Graph is null.[/code].
static func validate_workflow(workflow: TryllWorkflow, storage_root: Variant = null) -> Array:
	if workflow == null:
		return validate(null)
	return validate(workflow.graph, workflow.variables, storage_root)


## Every finding for [param graph], in rule order. [param declared_variables] is the workflow's
## [TryllVariableDecl] list; [code]null[/code] means "none declared", so every
## [code]{{var.x}}[/code] reference is reported (Unity behaviour). [param storage_root] replaces the
## configured storage root for the file checks; [code]null[/code] resolves it from the settings and
## [code]""[/code] skips the existence checks.
static func validate(graph: TryllGraphDescription, declared_variables: Variant = null, storage_root: Variant = null) -> Array:
	var issues: Array = []
	if graph == null:
		_error(issues, "Graph is null.")
		return issues
	var nodes: Array = graph.nodes

	# 1. Start node.
	var start := graph.start_node
	var start_blank := start.strip_edges().is_empty()
	if start_blank:
		_error(issues, "StartNode is empty.")

	# 2. Names.
	var name_to_index := {}
	for i in nodes.size():
		var node: TryllNodeDescription = nodes[i]
		var node_name := node.node_name if node != null else ""
		if node_name.strip_edges().is_empty():
			_error(issues, "Nodes[%d] has an empty name." % i)
			continue
		if name_to_index.has(node_name):
			_error(issues, "Duplicate node name '%s' at indices %d and %d." % [node_name, name_to_index[node_name], i])
		else:
			name_to_index[node_name] = i

	# 3. Start node must resolve.
	if not start_blank and not name_to_index.has(start):
		_error(issues, "StartNode '%s' is not present in Nodes." % start)

	# 4. Exits.
	var has_incoming := {}
	if not start_blank:
		has_incoming[start] = true
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null:
			continue
		for exit_field: Dictionary in Registry.get_exit_fields(node.params):
			var target := Registry.read_exit(node.params, exit_field["field"])
			if target.is_empty():
				continue
			if not name_to_index.has(target):
				_error(issues, "Node '%s' exit '%s' references unknown node '%s'." % [node.node_name, exit_field["exit_name"], target])
			else:
				has_incoming[target] = true

	# 5. Orphans.
	for node: TryllNodeDescription in nodes:
		var node_name := node.node_name if node != null else ""
		if node_name.strip_edges().is_empty():
			continue
		if not has_incoming.has(node_name):
			_warning(issues, "Node '%s' is an orphan (no incoming exits and not the start node)." % node_name)

	# 5b. Pauses with no timeout.
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or not node.params.is_class("TryllPauseParams"):
			continue
		if int(node.params.get("pause_timeout_ms")) > 0:
			continue
		_warning(issues, "Node '%s'%s" % [node.node_name, PAUSE_ADVISORY])

	# 6. Name grammar, slot override grammar, duplicate slots.
	var producers_by_slot := {}
	var slot_order: Array[String] = []
	for node: TryllNodeDescription in nodes:
		var node_name := node.node_name if node != null else ""
		if not node_name.strip_edges().is_empty() and (not Rename.is_valid_grammar(node_name) or Rename.is_reserved(node_name)):
			_error(issues, "Node name '%s' must match [A-Za-z_][A-Za-z0-9_]* and not be the reserved '%s'." % [node_name, Rename.RESERVED_USER_MESSAGE])
		if node == null or node.params == null:
			continue
		var slot_field := Registry.get_slot_name_field(node.params)
		if slot_field.is_empty():
			continue
		var override_value := Registry.read_string(node.params, slot_field)
		if not override_value.is_empty() and (not Rename.is_valid_grammar(override_value) or Rename.is_reserved(override_value)):
			_error(issues, "Node '%s' slot override '%s' must match [A-Za-z_][A-Za-z0-9_]* and not be the reserved '%s'." % [node_name, override_value, Rename.RESERVED_USER_MESSAGE])
		for slot: String in Slots.get_effective_write_slots(node):
			if slot.is_empty():
				continue
			if not producers_by_slot.has(slot):
				producers_by_slot[slot] = PackedStringArray()
				slot_order.append(slot)
			var producers: PackedStringArray = producers_by_slot[slot]
			producers.append(node_name)
			producers_by_slot[slot] = producers
	for slot: String in slot_order:
		var producers: PackedStringArray = producers_by_slot[slot]
		if producers.size() > 1:
			_warning(issues, "Slot '%s' is produced by multiple nodes (%s); the effective value is whichever branch executes." % [slot, ", ".join(producers)])

	# 7. Slot availability.
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or node.node_name.is_empty():
			continue
		var upstream := {}
		for slot: String in Slots.get_upstream_slots(graph, node.node_name):
			upstream[slot] = true
		var refs := PackedStringArray()
		for field: String in Registry.get_slot_input_fields(node.params):
			var value := Registry.read_string(node.params, field)
			if not value.is_empty():
				refs.append(value)
		for field: String in Registry.get_template_fields(node.params):
			var template := Registry.read_string(node.params, field)
			if not template.is_empty():
				refs.append_array(TryllRefs.extract_slot_refs(template))
		for field: String in Registry.get_filter_json_fields(node.params):
			var filter_json := Registry.read_string(node.params, field)
			if not filter_json.is_empty():
				refs.append_array(TryllRefs.extract_filter_slot_refs(filter_json))
		for slot: String in refs:
			if not upstream.has(slot):
				_error(issues, "Node '%s' references slot '%s', which is not producible on any path reaching this node." % [node.node_name, slot])
			elif not Slots.is_must_available(graph, node.node_name, slot):
				_warning(issues, "Node '%s' references slot '%s', which is only produced on some branches reaching this node (may be empty at runtime)." % [node.node_name, slot])

	# 8. Storage file-picker fields.
	var root := Env.storage_root() if storage_root == null else str(storage_root)
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null:
			continue
		_check_file_pickers(issues, node, root)

	# 9. Variables.
	var declared := {}
	var enabled_folds := {}
	if declared_variables is Array:
		for decl_value: Variant in declared_variables:
			var decl := decl_value as TryllVariableDecl
			if decl != null and not decl.var_name.is_empty():
				declared[decl.var_name] = true
			if decl == null or not decl.allow_output_substitution:
				continue
			if decl.type == TryllVariableDecl.TYPE_STRING_SET:
				_error(issues, "Variable '%s' cannot enable output substitution on a StringSet." % decl.var_name)
				continue
			if decl.var_name.contains("__") or decl.var_name.ends_with("_"):
				_error(issues, "Variable '%s' allows output substitution, so its name must not contain '__' or end with '_'." % decl.var_name)
			if decl.type == TryllVariableDecl.TYPE_STRING:
				var utf8_bytes := decl.string_value.to_utf8_buffer().size()
				if utf8_bytes > MAX_SUBSTITUTION_BYTES:
					_error(issues, "Variable '%s' allows output substitution, so its string value must be at most 2048 UTF-8 bytes (got %d)." % [decl.var_name, utf8_bytes])
			if not decl.var_name.is_empty():
				var fold := decl.var_name.to_lower()
				if enabled_folds.has(fold):
					_error(issues, "Variables '%s' and '%s' both allow output substitution and collide under ASCII case-folding." % [enabled_folds[fold], decl.var_name])
				else:
					enabled_folds[fold] = decl.var_name
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or node.node_name.is_empty():
			continue
		for field: String in Registry.get_template_fields(node.params):
			var template := Registry.read_string(node.params, field)
			if template.is_empty():
				continue
			for var_name: String in TryllRefs.extract_var_refs(template):
				if not declared.has(var_name):
					_error(issues, "Node '%s' template references undeclared variable 'var.%s'." % [node.node_name, var_name])
		for field: String in Registry.get_filter_json_fields(node.params):
			var filter_json := Registry.read_string(node.params, field)
			if filter_json.is_empty():
				continue
			for var_name: String in TryllRefs.extract_filter_var_refs(filter_json):
				if not declared.has(var_name):
					_error(issues, "Node '%s' filter references undeclared variable '{\"var\": \"%s\"}'." % [node.node_name, var_name])

	# 10. Branch.
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or node.node_name.is_empty() or not node.params.is_class("TryllBranchParams"):
			continue
		_check_branch(issues, node, declared)

	# 10b. ClassifyIntent margins and class table.
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or node.node_name.is_empty() or not node.params.is_class("TryllClassifyIntentParams"):
			continue
		_check_classify_intent(issues, node)

	# 11. Summarize.
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or node.node_name.is_empty() or not node.params.is_class("TryllSummarizeParams"):
			continue
		_check_summarize(issues, node, nodes)

	# 12. ClassifyAttributesLLM.
	for node: TryllNodeDescription in nodes:
		if node == null or node.params == null or node.node_name.is_empty() or not node.params.is_class("TryllClassifyAttributesLLMParams"):
			continue
		_check_classify_attributes(issues, node)

	return issues


## Every non-empty storage file-picker string under [param table]: its own fields, sub-tables and
## table-array elements up to [constant MAX_FILE_PICKER_DEPTH] levels. Each entry is
## [code]{path, owner, field, value}[/code]; [code]path[/code] uses the Unity field names
## ([code]Adaptation.Loras[0].Path[/code]) and [code]owner[/code] is the table that declares the field.
static func file_picker_values(table: TryllParamsTable) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	_collect_file_pickers(table, "", 0, result)
	return result


## True for a path that starts with [code]/[/code] or [code]\[/code], or has a drive letter
## ([code]C:[/code]).
static func is_absolute_storage_path(path: String) -> bool:
	if path.is_empty():
		return false
	if path[0] == "/" or path[0] == "\\":
		return true
	return path.length() >= 2 and path[1] == ":"


## The log lines of a validation of the workflow [param asset_name] (Unity "Validate Workflow"):
## [code][{level: int, text: String}][/code] with [code]text[/code] without the [code][Tryll][/code]
## prefix. One info line ([code]level = -1[/code]) when there are no issues.
static func report_lines(issues: Array, asset_name: String) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	if issues.is_empty():
		lines.append({"level": -1, "text": "Workflow '%s'%s" % [asset_name, OK_SUFFIX]})
		return lines
	for issue: Variant in issues:
		lines.append({"level": int(issue.level), "text": "Workflow '%s': %s" % [asset_name, issue.message]})
	return lines


## Logs [method report_lines] through [TryllLog]: errors as errors, warnings as warnings, the OK line
## as information.
static func report(issues: Array, asset_name: String) -> void:
	for line: Dictionary in report_lines(issues, asset_name):
		_log_line(line)


## Logs one [method report_lines] entry.
static func _log_line(line: Dictionary) -> void:
	match int(line["level"]):
		Issue.Level.ERROR:
			TryllLog.error(line["text"])
		Issue.Level.WARNING:
			TryllLog.warning(line["text"])
		_:
			TryllLog.info(line["text"])


static func _error(issues: Array, message: String) -> void:
	issues.append(Issue.new(Issue.Level.ERROR, message))


static func _warning(issues: Array, message: String) -> void:
	issues.append(Issue.new(Issue.Level.WARNING, message))


static func _check_file_pickers(issues: Array, node: TryllNodeDescription, root: String) -> void:
	var src := node.node_name
	for entry: Dictionary in file_picker_values(node.params):
		var path: String = entry["path"]
		var value: String = entry["value"]
		if is_absolute_storage_path(value):
			_error(issues, "Node '%s' field '%s' has an absolute path '%s'; must be relative to storage_root." % [src, path, value])
			continue
		if value.contains(".."):
			_error(issues, "Node '%s' field '%s' path '%s' contains '..'; directory traversal is not allowed." % [src, path, value])
			continue
		var owner: Object = entry["owner"]
		var lower := value.to_lower()
		if owner != node.params:
			# Paths inside sub-tables (LoRA adapters today) are model files, not string storages.
			if owner.is_class(LORA_ADAPTER_CLASS) and not lower.ends_with(".gguf"):
				_warning(issues, "Node '%s' field '%s': '%s' is not a .gguf file; LoRA adapters are GGUF files." % [src, path, value])
			if not root.is_empty() and not FileAccess.file_exists(root.path_join(value)):
				_warning(issues, "Node '%s' field '%s': file '%s' not found under storage root '%s'." % [src, path, value, root])
			continue
		var is_embedded: bool = entry["field"] == EMBEDDED_STORAGE_FIELD
		var is_kb := lower.ends_with(".kb.json")
		var is_json := lower.ends_with(".json")
		var is_txt := lower.ends_with(".txt")
		if is_json or is_txt:
			if is_embedded and is_txt:
				_warning(issues, "Node '%s' field '%s': '%s' looks like plain storage; expected a .json config for embedded fields." % [src, path, value])
			elif not is_embedded and is_kb:
				_warning(issues, "Node '%s' field '%s': '%s' looks like embedded storage records; expected .txt or .json for plain fields." % [src, path, value])
			if not root.is_empty() and not FileAccess.file_exists(root.path_join(value)):
				_warning(issues, "Node '%s' field '%s': file '%s' not found under storage root '%s'." % [src, path, value, root])
		else:
			_warning(issues, "Node '%s' field '%s' value '%s' has no recognized extension; if this is a virtual name it must be registered via CreateStringStorageRequest before CreateAgent." % [src, path, value])


static func _collect_file_pickers(table: TryllParamsTable, prefix: String, depth: int, result: Array[Dictionary]) -> void:
	if table == null or depth > MAX_FILE_PICKER_DEPTH:
		return
	var meta := table.get_field_meta()
	for field: String in meta:
		var row: Dictionary = meta[field]
		var unity_name := str(row.get("unity_name", TryllNaming.pascal(field)))
		match str(row.get("kind", "")):
			"string":
				if str(row.get("file_picker", "")).is_empty():
					continue
				var value := Registry.read_string(table, field)
				if not value.is_empty():
					result.append({"path": prefix + unity_name, "owner": table, "field": field, "value": value})
			"table":
				var sub: Variant = table.get(field)
				if sub is TryllParamsTable:
					_collect_file_pickers(sub, "%s%s." % [prefix, unity_name], depth + 1, result)
			"table_array":
				var items: Variant = table.get(field)
				if items is Array:
					for i in (items as Array).size():
						var item: Variant = items[i]
						if item is TryllParamsTable:
							_collect_file_pickers(item, "%s%s[%d]." % [prefix, unity_name, i], depth + 1, result)


static func _branch_test_name(test: int) -> String:
	return BRANCH_TEST_NAMES[test] if test >= 0 and test < BRANCH_TEST_NAMES.size() else str(test)


static func _check_branch(issues: Array, node: TryllNodeDescription, declared: Dictionary) -> void:
	var params := node.params
	var n := node.node_name
	var test := int(params.get("test"))
	var test_name := _branch_test_name(test)
	var input := Registry.read_string(params, "input")
	var variable := Registry.read_string(params, "variable")
	var condition := Registry.read_string(params, "condition")
	var values_value: Variant = params.get("values")
	var values := PackedStringArray(values_value) if values_value != null else PackedStringArray()
	var values_empty := values.is_empty()
	var is_text_test := test == TryllEnums.BRANCH_TEST_EQUALS or test == TryllEnums.BRANCH_TEST_EQUALS_IGNORE_CASE \
			or test == TryllEnums.BRANCH_TEST_CONTAINS or test == TryllEnums.BRANCH_TEST_REGEX
	var is_expression := test == TryllEnums.BRANCH_TEST_EXPRESSION

	if is_text_test and values_empty:
		_error(issues, "Node '%s': test=%s requires a non-empty 'values' list." % [n, test_name])
	if is_expression and condition.is_empty():
		_error(issues, "Node '%s': test=Expression requires a non-empty 'condition'." % n)
	if not is_expression and not input.is_empty() and not variable.is_empty():
		_error(issues, "Node '%s': set either 'input' or 'variable', not both." % n)
	if not variable.is_empty() and not declared.has(variable):
		_error(issues, "Node '%s' references undeclared variable '%s'." % [n, variable])
	if not is_expression and not condition.is_empty():
		_warning(issues, "Node '%s': 'condition' is ignored under test=%s (only used by Expression)." % [n, test_name])
	var values_ignored := test == TryllEnums.BRANCH_TEST_IS_TRUE or test == TryllEnums.BRANCH_TEST_NON_EMPTY or is_expression
	if values_ignored and not values_empty:
		_warning(issues, "Node '%s': 'values' is ignored under test=%s." % [n, test_name])
	var then_exit := Registry.read_string(params, "then_exit")
	var else_exit := Registry.read_string(params, "else_exit")
	if then_exit == else_exit:
		_warning(issues, "Node '%s': then_exit and else_exit both target '%s'; the branch never changes routing." % [n, "END" if then_exit.is_empty() else then_exit])
	if test == TryllEnums.BRANCH_TEST_REGEX:
		for i in values.size():
			var regex := RegEx.new()
			if regex.compile(values[i], false) != OK:
				_warning(issues, "Node '%s': values[%d] '%s' does not compile as a regex (PCRE2); the server uses ECMAScript std::regex, which is similar but not identical, so this is a hint, not a guarantee." % [n, i, values[i]])


static func _check_classify_intent(issues: Array, node: TryllNodeDescription) -> void:
	var params := node.params
	# LinearHead decides Unsure by the probability margins; the other modes by the distance margins.
	var head := int(params.get("match_mode")) == TryllEnums.INTENT_MATCH_MODE_LINEAR_HEAD
	var margin_field := "probability_margin" if head else "margin"
	var margin_set := float(params.get(margin_field)) > 0.0
	var thresholds: Variant = params.get("class_thresholds")
	if thresholds is Array:
		for entry: Variant in thresholds:
			if entry is Object and float(entry.get(margin_field)) > 0.0:
				margin_set = true
	if margin_set and Registry.read_string(params, "unsure_exit").is_empty():
		_warning(issues, "Node '%s': a margin is set but unsure_exit is empty, so a near-tie ends the turn." % node.node_name)
	if bool(params.get("per_class_thresholds")) and Registry.read_string(params, "class_field").is_empty():
		_error(issues, "Node '%s': per_class_thresholds is on but class_field is empty." % node.node_name)


static func _check_summarize(issues: Array, node: TryllNodeDescription, nodes: Array) -> void:
	var params := node.params
	var n := node.node_name
	var trigger_tokens := int(params.get("trigger_tokens"))
	var trigger_turns := int(params.get("trigger_turns"))
	if trigger_tokens < 0 or trigger_turns < 0:
		_error(issues, "Node '%s': trigger_tokens and trigger_turns must be >= 0." % n)
	elif trigger_tokens == 0 and trigger_turns == 0:
		_warning(issues, "Node '%s': both trigger_tokens and trigger_turns are 0, so this node never folds and the dialogue is still trimmed." % n)
	var keep_recent := int(params.get("keep_recent_turns"))
	if keep_recent < 0 or keep_recent > 512:
		_error(issues, "Node '%s': keep_recent_turns must be between 0 and 512." % n)
	var max_summary := int(params.get("max_summary_tokens"))
	var context_size := int(params.get("context_size"))
	if max_summary < 16:
		_error(issues, "Node '%s': max_summary_tokens must be >= 16." % n)
	elif context_size > 0 and max_summary + 64 >= context_size:
		_error(issues, "Node '%s': max_summary_tokens must leave at least 64 tokens in context_size for the summarizer prompt." % n)
	if not bool(params.get("run_inline")):
		_error(issues, "Node '%s': run_inline=false is reserved but not implemented; enable run_inline." % n)
	var has_consumer := false
	for other: TryllNodeDescription in nodes:
		if other != null and other.params != null \
				and (other.params.is_class("TryllGenerateParams") or other.params.is_class("TryllGenerateAndSpeakParams")):
			has_consumer = true
			break
	if not has_consumer:
		_warning(issues, "Node '%s': the graph has no Generate or GenerateAndSpeak node, so nothing ever reads the summary this node produces." % n)


static func _off_default(value: float, default_value: float) -> bool:
	return absf(value - default_value) > _FLOAT_TOLERANCE


static func _check_classify_attributes(issues: Array, node: TryllNodeDescription) -> void:
	var params := node.params
	var n := node.node_name
	var attributes_value: Variant = params.get("attributes")
	var attributes: Array = attributes_value if attributes_value is Array else []
	if attributes.size() < 1 or attributes.size() > 16:
		_error(issues, "Node '%s': attributes must contain 1 to 16 entries." % n)
	var names := {}
	var can_trigger := false
	for i in attributes.size():
		var attribute: Object = attributes[i] if attributes[i] is Object else null
		var prefix := "Node '%s' attributes[%d]" % [n, i]
		if attribute == null:
			_error(issues, prefix + ": is missing.")
			continue
		var attribute_name := Registry.read_string(attribute, "name")
		if attribute_name.is_empty() or not Rename.is_valid_grammar(attribute_name):
			_error(issues, prefix + ": name must match [A-Za-z_][A-Za-z0-9_]*.")
		elif names.has(attribute_name):
			_error(issues, prefix + ": duplicate name '%s'." % attribute_name)
		else:
			names[attribute_name] = true
		var system_prompt := Registry.read_string(attribute, "system_prompt")
		if not system_prompt.is_empty() and not system_prompt.contains("{{intents_block}}"):
			_error(issues, prefix + ": system_prompt must reference {{intents_block}}.")
		var kind := int(attribute.get("kind"))
		var choices_value: Variant = attribute.get("choices")
		var choices: Array = choices_value if choices_value is Array else []
		var statement := Registry.read_string(attribute, "statement")
		var uncertain := Registry.read_string(attribute, "uncertain_choice")
		var boolean_trigger := int(attribute.get("boolean_trigger"))
		var score_trigger := int(attribute.get("score_trigger"))
		var threshold := float(attribute.get("threshold"))
		var score_threshold := float(attribute.get("score_threshold"))
		var margin := float(attribute.get("margin"))
		if kind == TryllEnums.ATTRIBUTE_KIND_BOOLEAN:
			if not choices.is_empty():
				_error(issues, prefix + ": Boolean cannot define choices.")
			if statement.is_empty():
				_error(issues, prefix + ": statement is required for Boolean.")
			if not system_prompt.is_empty() and not system_prompt.contains("{{statement}}"):
				_error(issues, prefix + ": Boolean system_prompt must reference {{statement}}.")
			if boolean_trigger != TryllEnums.BOOLEAN_TRIGGER_NEVER:
				can_trigger = true
			if not uncertain.is_empty() or score_trigger != TryllEnums.SCORE_TRIGGER_NEVER \
					or _off_default(score_threshold, _DEFAULT_ATTRIBUTE_SCORE_THRESHOLD) \
					or _off_default(margin, _DEFAULT_ATTRIBUTE_MARGIN):
				_error(issues, prefix + ": only statement, threshold, and boolean_trigger apply.")
			continue
		if not statement.is_empty():
			_error(issues, prefix + ": statement is only valid for Boolean.")
		if choices.size() < 2 or choices.size() > 26:
			_error(issues, prefix + ": needs 2 to 26 choices.")
		var ids := {}
		for choice_value: Variant in choices:
			var choice: Object = choice_value if choice_value is Object else null
			var choice_id := Registry.read_string(choice, "id")
			if choice == null or choice_id.is_empty() or Registry.read_string(choice, "prompt").is_empty():
				_error(issues, prefix + ": each choice needs an id and a prompt.")
				continue
			if choice_id == UNCERTAIN_CHOICE_ID:
				_error(issues, prefix + ": choice id '%s' is reserved." % choice_id)
			elif ids.has(choice_id):
				_error(issues, prefix + ": duplicate choice id '%s'." % choice_id)
			else:
				ids[choice_id] = true
			var triggers := bool(choice.get("triggers"))
			if kind == TryllEnums.ATTRIBUTE_KIND_SCORE and triggers:
				_error(issues, prefix + ": Score choice triggers are not used.")
			if kind == TryllEnums.ATTRIBUTE_KIND_CHOICE and triggers:
				can_trigger = true
		if kind == TryllEnums.ATTRIBUTE_KIND_CHOICE and uncertain != UNCERTAIN_CHOICE_ID \
				and (uncertain.is_empty() or not ids.has(uncertain)):
			_error(issues, prefix + ": uncertain_choice must name one of its choices or '%s'." % UNCERTAIN_CHOICE_ID)
		if kind == TryllEnums.ATTRIBUTE_KIND_SCORE and score_trigger != TryllEnums.SCORE_TRIGGER_NEVER:
			can_trigger = true
		if kind == TryllEnums.ATTRIBUTE_KIND_SCORE:
			if not uncertain.is_empty() or boolean_trigger != TryllEnums.BOOLEAN_TRIGGER_NEVER \
					or _off_default(threshold, _DEFAULT_ATTRIBUTE_THRESHOLD) \
					or _off_default(margin, _DEFAULT_ATTRIBUTE_MARGIN):
				_error(issues, prefix + ": only the ladder, score_trigger, and score_threshold apply.")
		elif boolean_trigger != TryllEnums.BOOLEAN_TRIGGER_NEVER or score_trigger != TryllEnums.SCORE_TRIGGER_NEVER \
				or _off_default(score_threshold, _DEFAULT_ATTRIBUTE_SCORE_THRESHOLD):
			_error(issues, prefix + ": boolean_trigger, score_trigger, and score_threshold do not apply.")
	var wired := not Registry.read_string(params, "triggered_exit").is_empty()
	if wired != can_trigger:
		_error(issues, "Node '%s': triggered_exit must be set exactly when an attribute can trigger." % n)
