# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The config file of a headless Dialog Lab run ([code]--tryll-lab-config <path>[/code]), format 1 (spec 06 3.10).
##
## A public surface shared with Unity and Unreal: CI jobs script against it, so keys are never renamed,
## an unknown key is an error ([code]Unknown key 'agent.modle'.[/code]) rather than ignored, and a breaking
## change bumps [constant FORMAT]. Every error text is the Unity one.
## [codeblock]
## { "format": 1,
##   "agent": { "workflow": "res://npc.tres", "name": "", "variables": {"mood": "calm"},
##              "maintain_dialogue_history": true, "model": "" },
##   "dialogues": "res://npc_suite.tres", "seeds": 5, "base_seed": 1,
##   "output_dir": "Build/DialogLab", "turn_timeout_s": 120, "settings": "",
##   "thresholds": { "turns_passed": 0.8, "checks_passed": null, "clean_dialogues": null,
##                   "use_lower_bound": false } }
## [/codeblock]
## [method try_parse] checks the grammar and returns a [Config]. Variables are kept as raw JSON values in
## file order; [method Config.try_build_overrides] types them against the workflow's declarations. Godot
## uses the project's single Tryll settings, so [code]settings[/code] is read and validated but ignored.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const LabStatistics := preload("res://addons/tryll/editor/dialog_lab/core/lab_statistics.gd")

## The only config format this reader accepts.
const FORMAT := 1
## Top-level keys.
const TOP_KEYS: PackedStringArray = [
	"format", "agent", "dialogues", "seeds", "base_seed", "output_dir", "turn_timeout_s", "settings", "thresholds",
]
## Keys of [code]agent[/code].
const AGENT_KEYS: PackedStringArray = ["workflow", "name", "variables", "maintain_dialogue_history", "model"]
## Keys of [code]thresholds[/code].
const THRESHOLD_KEYS: PackedStringArray = ["turns_passed", "checks_passed", "clean_dialogues", "use_lower_bound"]
## Default output folder (relative to the project folder).
const DEFAULT_OUTPUT_DIR := "Build/DialogLab"
## Default per-turn timeout in seconds.
const DEFAULT_TURN_TIMEOUT_SECONDS := 120.0


## A parsed config.
class Config:
	extends RefCounted
	## [code]agent.workflow[/code]: [code]res://[/code] path of the [TryllWorkflow].
	var workflow: String = ""
	## [code]agent.name[/code]: name of the agent and of the run's only variant; [code]""[/code] = the workflow's asset name.
	var agent_name: String = ""
	## [code]agent.variables[/code] in file order: [code][[name, raw JSON value], ...][/code].
	var variables: Array = []
	## [code]agent.maintain_dialogue_history[/code].
	var maintain_dialogue_history: bool = true
	## [code]agent.model[/code]: model override, or [code]""[/code].
	var model: String = ""
	## [code]dialogues[/code]: [code]res://[/code] path of a [TryllDialogScript] or [TryllDialogSuite].
	var dialogues: String = ""
	## [code]seeds[/code]: repeats of the single variant (at least 1).
	var seeds: int = 0
	## [code]base_seed[/code] (at least 1).
	var base_seed: int = 1
	## [code]output_dir[/code]; relative paths are under the project folder.
	var output_dir: String = DEFAULT_OUTPUT_DIR
	## [code]turn_timeout_s[/code]; 0 = no timeout.
	var turn_timeout_seconds: float = DEFAULT_TURN_TIMEOUT_SECONDS
	## [code]settings[/code] (read for parity; Godot ignores it).
	var settings: String = ""
	## [code]thresholds.turns_passed[/code]: a rate from 0 to 1, or [code]null[/code].
	var turns_passed: Variant = null
	## [code]thresholds.checks_passed[/code]: a rate from 0 to 1, or [code]null[/code].
	var checks_passed: Variant = null
	## [code]thresholds.clean_dialogues[/code]: a rate from 0 to 1, or [code]null[/code].
	var clean_dialogues: Variant = null
	## [code]thresholds.use_lower_bound[/code]: gate on the 95% interval's lower bound instead of the rate.
	var use_lower_bound: bool = false

	## The variables as [TryllVariableOverride]s, typed against [param declared] (the workflow's
	## [TryllVariableDecl]s). Unlike a component's stale override (a warning), a name the workflow does not
	## declare or a value of the wrong type is an error: CI must not run a different NPC than the config
	## describes. Returns [code]{ok: bool, overrides: Array[TryllVariableOverride], error: String}[/code].
	func try_build_overrides(declared: Array) -> Dictionary:
		var overrides: Array[TryllVariableOverride] = []
		for pair: Array in variables:
			var key := String(pair[0])
			var v: Variant = pair[1]
			var where := "agent.variables.%s" % key
			var decl: TryllVariableDecl = null
			for d: Variant in declared:
				if d is TryllVariableDecl and (d as TryllVariableDecl).var_name == key:
					decl = d
					break
			if decl == null:
				return {"ok": false, "overrides": overrides,
					"error": "%s: the workflow declares no variable '%s'." % [where, key]}
			var value := TryllVariableDecl.new()
			value.var_name = decl.var_name
			value.type = decl.type
			var ok := false
			match decl.type:
				TryllVariableDecl.TYPE_INT:
					ok = Json.is_number(v) and float(v) == floorf(float(v))
					if ok:
						value.int_value = int(float(v))
				TryllVariableDecl.TYPE_FLOAT:
					ok = Json.is_number(v)
					if ok:
						value.float_value = float(v)
				TryllVariableDecl.TYPE_STRING:
					ok = Json.kind(v) == Json.Kind.STRING
					if ok:
						value.string_value = String(v)
				TryllVariableDecl.TYPE_BOOL:
					ok = Json.kind(v) == Json.Kind.BOOL
					if ok:
						value.bool_value = bool(v)
				TryllVariableDecl.TYPE_STRING_SET:
					ok = Json.kind(v) == Json.Kind.ARRAY
					var items := PackedStringArray()
					for e: Variant in Json.jarr(v):
						if Json.kind(e) != Json.Kind.STRING:
							ok = false
							break
						items.append(String(e))
					if ok:
						value.string_set_value = items
			if not ok:
				return {"ok": false, "overrides": overrides,
					"error": "%s: expected %s." % [where, BatchText.type_word(decl.type)]}
			var override_item := TryllVariableOverride.new()
			override_item.var_name = decl.var_name
			override_item.enabled = true
			override_item.value = value
			overrides.append(override_item)
		return {"ok": true, "overrides": overrides, "error": ""}


## Texts shared by the config and its inner class.
class BatchText:
	extends RefCounted

	## How a variable type is named in an error: [code]a whole number[/code], [code]a number[/code], [code]a string[/code],
	## [code]true or false[/code], [code]an array of strings[/code].
	static func type_word(variable_type: int) -> String:
		match variable_type:
			TryllVariableDecl.TYPE_INT:
				return "a whole number"
			TryllVariableDecl.TYPE_FLOAT:
				return "a number"
			TryllVariableDecl.TYPE_STRING:
				return "a string"
			TryllVariableDecl.TYPE_BOOL:
				return "true or false"
			TryllVariableDecl.TYPE_STRING_SET:
				return "an array of strings"
		return str(variable_type)


## Parses a config text. Returns [code]{ok: bool, config: Config or null, error: String}[/code].
static func try_parse(text: String) -> Dictionary:
	var parsed := Json.parse(text)
	if not bool(parsed.ok):
		return _fail("Config is not valid JSON: %s" % parsed.error)
	var root: Variant = parsed.value
	if not (root is Dictionary):
		return _fail("Config must be a JSON object.")
	var error := _only_keys(root, TOP_KEYS, "")
	if not error.is_empty():
		return _fail(error)

	var format: Variant = Json.jget(root, "format")
	if not Json.is_number(format) or float(format) != float(FORMAT):
		return _fail("format must be %d." % FORMAT)

	var c := Config.new()
	var agent: Variant = Json.jget(root, "agent")
	if not (agent is Dictionary):
		return _fail("agent must be an object with a workflow.")
	error = _only_keys(agent, AGENT_KEYS, "agent.")
	if not error.is_empty():
		return _fail(error)
	var r := _string(agent, "workflow", "agent.workflow", true, c.workflow)
	if not r.error.is_empty():
		return _fail(r.error)
	c.workflow = r.value
	r = _string(agent, "name", "agent.name", false, c.agent_name)
	if not r.error.is_empty():
		return _fail(r.error)
	c.agent_name = r.value
	r = _string(agent, "model", "agent.model", false, c.model)
	if not r.error.is_empty():
		return _fail(r.error)
	c.model = r.value
	r = _bool(agent, "maintain_dialogue_history", "agent.maintain_dialogue_history", c.maintain_dialogue_history)
	if not r.error.is_empty():
		return _fail(r.error)
	c.maintain_dialogue_history = r.value
	var variables: Variant = Json.jget(agent, "variables")
	if not Json.is_null(variables):
		if not (variables is Dictionary):
			return _fail("agent.variables must be an object.")
		for key: Variant in variables:
			c.variables.append([String(key), (variables as Dictionary)[key]])

	r = _string(root, "dialogues", "dialogues", true, c.dialogues)
	if not r.error.is_empty():
		return _fail(r.error)
	c.dialogues = r.value
	r = _int(root, "seeds", "seeds", true, 1, c.seeds)
	if not r.error.is_empty():
		return _fail(r.error)
	c.seeds = r.value
	r = _int(root, "base_seed", "base_seed", false, 1, c.base_seed)
	if not r.error.is_empty():
		return _fail(r.error)
	c.base_seed = r.value
	r = _string(root, "output_dir", "output_dir", false, c.output_dir)
	if not r.error.is_empty():
		return _fail(r.error)
	c.output_dir = r.value
	r = _string(root, "settings", "settings", false, c.settings)
	if not r.error.is_empty():
		return _fail(r.error)
	c.settings = r.value
	var timeout: Variant = Json.jget(root, "turn_timeout_s")
	if not Json.is_null(timeout):
		if not Json.is_number(timeout) or float(timeout) < 0.0:
			return _fail("turn_timeout_s must be a number of seconds, 0 or more (0 = no timeout).")
		c.turn_timeout_seconds = float(timeout)

	var thresholds: Variant = Json.jget(root, "thresholds")
	if not Json.is_null(thresholds):
		if not (thresholds is Dictionary):
			return _fail("thresholds must be an object.")
		error = _only_keys(thresholds, THRESHOLD_KEYS, "thresholds.")
		if not error.is_empty():
			return _fail(error)
		r = _rate(thresholds, "turns_passed", c.turns_passed)
		if not r.error.is_empty():
			return _fail(r.error)
		c.turns_passed = r.value
		r = _rate(thresholds, "checks_passed", c.checks_passed)
		if not r.error.is_empty():
			return _fail(r.error)
		c.checks_passed = r.value
		r = _rate(thresholds, "clean_dialogues", c.clean_dialogues)
		if not r.error.is_empty():
			return _fail(r.error)
		c.clean_dialogues = r.value
		r = _bool(thresholds, "use_lower_bound", "thresholds.use_lower_bound", c.use_lower_bound)
		if not r.error.is_empty():
			return _fail(r.error)
		c.use_lower_bound = r.value
	# Intervals start at MIN_SEEDS_FOR_INTERVAL seeds (the Lab and the stats block show none below it).
	# Gating on one there would fail on a bound the report leaves out, or, at one seed, quietly gate on
	# the plain rate.
	if c.use_lower_bound and c.seeds < LabStatistics.MIN_SEEDS_FOR_INTERVAL:
		return _fail(lower_bound_seeds_error(c.seeds))
	return {"ok": true, "config": c, "error": ""}


## Reads [param path] and runs [method try_parse]. A file that cannot be read gives
## [code]Cannot read config '<path>': <error>[/code].
static func load_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _fail("Cannot read config '%s': %s" % [path, error_string(ERR_FILE_NOT_FOUND)])
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _fail("Cannot read config '%s': %s" % [path, error_string(FileAccess.get_open_error())])
	var text := file.get_buffer(file.get_length()).get_string_from_utf8()
	file.close()
	return try_parse(text)


## The lower-bound error: [code]thresholds.use_lower_bound needs at least 5 seeds (intervals start there);
## this <what> has <seeds>.[/code] [param what] is [code]config[/code] before the run and [code]run[/code] in the summary's
## guard.
static func lower_bound_seeds_error(seeds: int, what: String = "config") -> String:
	return "thresholds.use_lower_bound needs at least %d seeds (intervals start there); this %s has %d." % [
		LabStatistics.MIN_SEEDS_FOR_INTERVAL, what, seeds]


## How a variable type is named in an error (see [method BatchText.type_word]).
static func type_word(variable_type: int) -> String:
	return BatchText.type_word(variable_type)


static func _only_keys(obj: Dictionary, allowed: PackedStringArray, prefix: String) -> String:
	for key: Variant in obj:
		if not allowed.has(String(key)):
			return "Unknown key '%s%s'." % [prefix, key]
	return ""


static func _string(obj: Variant, key: String, where: String, required: bool, current: String) -> Dictionary:
	var v: Variant = Json.jget(obj, key)
	if Json.is_null(v):
		return _value(current, ("%s is required." % where) if required else "")
	if Json.kind(v) != Json.Kind.STRING or (required and String(v).strip_edges().is_empty()):
		return _value(current, ("%s must be a non-empty string." % where) if required else ("%s must be a string." % where))
	return _value(String(v), "")


static func _int(obj: Variant, key: String, where: String, required: bool, min_value: int, current: int) -> Dictionary:
	var v: Variant = Json.jget(obj, key)
	if Json.is_null(v):
		return _value(current, ("%s is required." % where) if required else "")
	if not Json.is_number(v):
		return _value(current, "%s must be a whole number, %d or more." % [where, min_value])
	var number := float(v)
	if number != floorf(number) or number < float(min_value) or number > 2147483647.0:
		return _value(current, "%s must be a whole number, %d or more." % [where, min_value])
	return _value(int(number), "")


static func _bool(obj: Variant, key: String, where: String, current: bool) -> Dictionary:
	var v: Variant = Json.jget(obj, key)
	if Json.is_null(v):
		return _value(current, "")
	if Json.kind(v) != Json.Kind.BOOL:
		return _value(current, "%s must be true or false." % where)
	return _value(bool(v), "")


static func _rate(obj: Variant, key: String, current: Variant) -> Dictionary:
	var v: Variant = Json.jget(obj, key)
	if Json.is_null(v):
		return _value(current, "")
	if not Json.is_number(v) or float(v) < 0.0 or float(v) > 1.0:
		return _value(current, "thresholds.%s must be a rate from 0 to 1, or null." % key)
	return _value(float(v), "")


static func _value(value: Variant, error: String) -> Dictionary:
	return {"value": value, "error": error}


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "config": null, "error": message}
