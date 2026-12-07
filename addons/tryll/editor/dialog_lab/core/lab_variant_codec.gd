# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Round-trips a Dialog Lab variant through its one-line JSON form (spec 06 3.3).
##
## The keys and their order match Unity's [code]TryllDialogLabVariantCodec[/code] and Unreal's
## [code]FTryllDialogLabVariantCodec[/code], with no white space:
## [code]{"label":"…","r":…,"g":…,"b":…,"model":"…","agent":"…","use_live_tools":false,"overrides":[{"node":"…","field":"…","value":"…"}]}[/code].
## Colour channels are written as [code]"G9"[/code] floats (informational: swatches are positional).
## [br][br]
## [code]agent[/code] is a persistent reference to the variant's agent node:
## [code]<scene_file_path>::<node path from the scene root>[/code] (for example
## [code]res://demo.tscn::UI/Guard/TryllAgent[/code]). Decoding resolves it through an optional resolver; an
## id that does not resolve is kept in [code]agent_override_id[/code], so the next save does not wipe it.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## Separator between the scene path and the node path of an agent id.
const AGENT_ID_SEPARATOR := "::"


## The one-line JSON of [param variant] (an experiment variant of [code]lab_data.gd[/code]).
static func encode(variant: LabData.ExperimentVariant) -> String:
	var parts := PackedStringArray()
	parts.append("{")
	parts.append(_string_member("label", variant.label))
	parts.append("," + _number_member("r", variant.swatch.r))
	parts.append("," + _number_member("g", variant.swatch.g))
	parts.append("," + _number_member("b", variant.swatch.b))
	parts.append("," + _string_member("model", variant.model_override))
	parts.append("," + _string_member("agent", agent_id(variant)))
	parts.append(",\"use_live_tools\":" + ("true" if variant.use_live_tools else "false"))
	parts.append(",\"overrides\":[")
	var first := true
	for o: LabData.ParamOverride in variant.overrides:
		if o == null:
			continue
		if not first:
			parts.append(",")
		first = false
		parts.append("{" + _string_member("node", o.node_name) + "," + _string_member("field", o.field_path)
				+ "," + _string_member("value", o.value) + "}")
	parts.append("]}")
	return "".join(parts)


## Reads [param line] into [param dest]. Returns false (and leaves [param dest] unchanged) when the
## line is empty or not a JSON object. Missing keys read as [code]""[/code], false or 0; override entries
## that are not objects are skipped. [param agent_resolver] ([code]Callable(id: String) -> Object[/code]) turns
## the agent id into a node; without it, or when it returns null, the agent stays unset and only the
## id is kept.
static func decode(line: String, dest: LabData.ExperimentVariant, agent_resolver: Callable = Callable()) -> bool:
	if dest == null or line.is_empty():
		return false
	var parsed := Json.parse(line)
	if not bool(parsed.ok) or Json.kind(parsed.value) != Json.Kind.OBJECT:
		return false
	var root: Variant = parsed.value
	dest.label = Json.jstr(Json.jget(root, "label"))
	dest.model_override = Json.jstr(Json.jget(root, "model"))
	dest.use_live_tools = Json.jbool(Json.jget(root, "use_live_tools"))
	dest.swatch = Color(
			TextFormat.to_f32(Json.jnum(Json.jget(root, "r"))),
			TextFormat.to_f32(Json.jnum(Json.jget(root, "g"))),
			TextFormat.to_f32(Json.jnum(Json.jget(root, "b"))))
	dest.agent_override_id = Json.jstr(Json.jget(root, "agent"))
	dest.agent_override = null
	if not dest.agent_override_id.is_empty() and agent_resolver.is_valid():
		var resolved: Variant = agent_resolver.call(dest.agent_override_id)
		dest.agent_override = resolved as Object
	dest.overrides = []
	for entry: Variant in Json.jarr(Json.jget(root, "overrides")):
		if Json.kind(entry) != Json.Kind.OBJECT:
			continue
		dest.overrides.append(LabData.ParamOverride.make(
				Json.jstr(Json.jget(entry, "node")),
				Json.jstr(Json.jget(entry, "field")),
				Json.jstr(Json.jget(entry, "value"))))
	return true


## The agent id written for [param variant]: the id of its agent node when set, else the kept id.
static func agent_id(variant: LabData.ExperimentVariant) -> String:
	if variant == null:
		return ""
	if variant.agent_override is Node and is_instance_valid(variant.agent_override):
		var id := agent_id_of(variant.agent_override as Node)
		if not id.is_empty():
			return id
	return variant.agent_override_id


## [code]<scene_file_path>::<node path>[/code] of [param node], or [code]""[/code] when its scene has never
## been saved. The scene root is the node's topmost owner (or the node itself when it has no owner):
## a node inside an instanced sub-scene is owned by that instance's root, so the owner chain is walked
## up to the edited scene's root, which matches [method resolve_agent_id] and keeps two instances of
## the same sub-scene apart. The root itself has the node path [code].[/code].
static func agent_id_of(node: Node) -> String:
	if node == null:
		return ""
	var root: Node = node
	while root.owner != null:
		root = root.owner
	if root.scene_file_path.is_empty():
		return ""
	return root.scene_file_path + AGENT_ID_SEPARATOR + str(root.get_path_to(node))


## The node an agent id names inside [param scene_root] (the edited scene's root), or [code]null[/code] when
## the id belongs to another scene or the path does not exist.
static func resolve_agent_id(id: String, scene_root: Node) -> Node:
	if scene_root == null or id.is_empty():
		return null
	var at := id.find(AGENT_ID_SEPARATOR)
	if at < 0:
		return null
	var scene_path := id.substr(0, at)
	var node_path := id.substr(at + AGENT_ID_SEPARATOR.length())
	if scene_path != scene_root.scene_file_path or node_path.is_empty():
		return null
	return scene_root.get_node_or_null(NodePath(node_path))


static func _string_member(key: String, value: String) -> String:
	return "\"" + key + "\":" + TextFormat.quote(value)


static func _number_member(key: String, value: float) -> String:
	return "\"" + key + "\":" + TextFormat.g9(value)
