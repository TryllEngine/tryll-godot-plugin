# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Model-name references of workflow graphs and voice profiles, checked against the model manifest
## (Unity [code]TryllWorkflowModelRefs[/code], spec 04 8.4).
##
## [method collect] finds every non-empty model-name field: the graph's own model fields
## ([code]DefaultModelName[/code]) and the top-level model fields of each node's params.
## [method collect_voice] does the same for a voice profile ([code]TtsModelName[/code]).
## [method find_non_production_refs] lists the references the manifest does not mark Production,
## [method needs_production_vad] adds the VAD rule for STT, and [method format_build_failure] gives
## the text that aborts an export. Field names use the Unity spelling ([code]ModelName[/code]).

## [member ModelRef.node_name] of the references of a voice profile. Not a legal node name.
const VOICE_OWNER := "<voice>"
## Prefix of the model names the server gives Lingotion voices ([code]Lingotion: <voice> (<size>)[/code]).
const LINGOTION_VOICE_PREFIX := "Lingotion: "
## Hint-string prefix of Tryll property tags on hand-written properties (design 7.4).
const TAG_PREFIX := "tryll:"
## Tag token that marks a model-name property: [code]model=<kind>[/code].
const MODEL_TAG := "model="
## Reason of [method needs_production_vad].
const VAD_REASON := "A workflow references an STT model, but no VAD model is marked Production in the Tryll Model Manifest. Offline STT needs the server's default_vad_model (typically Silero VAD) staged into the build — mark a VAD model as Production in the Model Manager, or remove the STT reference."


## One model-name field found on a graph (node params or the graph itself) or a voice profile.
class ModelRef:
	extends RefCounted

	## Owning node name; [code]""[/code] for a graph field, [constant VOICE_OWNER] for a voice profile.
	var node_name: String = ""
	## Unity field name ([code]ModelName[/code], [code]DefaultModelName[/code], [code]TtsModelName[/code]).
	var field_name: String = ""
	## The referenced model.
	var model_name: String = ""
	## [code]language[/code], [code]embedding[/code], [code]stt[/code], [code]tts[/code] or [code]vad[/code].
	var model_type: String = ""

	func _init(p_node_name: String = "", p_field_name: String = "", p_model_name: String = "", p_model_type: String = "") -> void:
		node_name = p_node_name
		field_name = p_field_name
		model_name = p_model_name
		model_type = p_model_type

	func _to_string() -> String:
		return "%s.%s=%s (%s)" % [node_name, field_name, model_name, model_type]


## A referenced model that is not marked Production in the manifest.
class Violation:
	extends RefCounted

	## Caller-supplied asset label (path or name).
	var asset_label: String = ""
	## The reference.
	var ref: ModelRef = null
	## Manifest registration ([code]TryllModelManifestEntry.REGISTRATION_*[/code]).
	var registration: int = 0

	func _init(p_asset_label: String = "", p_ref: ModelRef = null, p_registration: int = 0) -> void:
		asset_label = p_asset_label
		ref = p_ref
		registration = p_registration

	func _to_string() -> String:
		var where: String
		if ref.node_name == VOICE_OWNER:
			where = "%s · Voice.%s" % [asset_label, ref.field_name]
		elif ref.node_name.is_empty():
			where = "%s · Graph.%s" % [asset_label, ref.field_name]
		else:
			where = "%s · node '%s' · %s" % [asset_label, ref.node_name, ref.field_name]
		return "%s → '%s' (%s)" % [where, ref.model_name, tier_label(registration)]

	## The tier word of a registration (see [method registration_label]).
	static func tier_label(value: int) -> String:
		match value:
			TryllModelManifestEntry.REGISTRATION_PRODUCTION:
				return "Production"
			TryllModelManifestEntry.REGISTRATION_EXPERIMENTAL:
				return "Experimental"
		return "Unregistered"


## The tier word of a registration: [code]Unregistered[/code], [code]Experimental[/code] or
## [code]Production[/code].
static func registration_label(registration: int) -> String:
	return Violation.tier_label(registration)


## True when [param model_name] is a Lingotion voice name.
static func is_lingotion_voice_name(model_name: String) -> bool:
	return model_name.begins_with(LINGOTION_VOICE_PREFIX)


## Every non-empty model reference of [param graph]: the graph's tagged model fields (node name
## [code]""[/code]) first, then each node's params fields in node order.
static func collect(graph: TryllGraphDescription) -> Array[ModelRef]:
	var result: Array[ModelRef] = []
	if graph == null:
		return result
	_collect_tagged(graph, "", result)
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null:
			continue
		var meta := node.params.get_field_meta()
		for field: String in meta:
			var row: Dictionary = meta[field]
			var kind := str(row.get("model_kind", ""))
			if kind.is_empty() or str(row.get("kind", "")) != "string":
				continue
			var value: Variant = node.params.get(field)
			var model := "" if value == null else str(value)
			if not model.is_empty():
				result.append(ModelRef.new(node.node_name, str(row.get("unity_name", TryllNaming.pascal(field))), model, kind))
	return result


## Every non-empty model reference of the voice profile [param voice] (node name [constant VOICE_OWNER]).
static func collect_voice(voice: TryllVoiceProfile) -> Array[ModelRef]:
	var result: Array[ModelRef] = []
	if voice != null:
		_collect_tagged(voice, VOICE_OWNER, result)
	return result


## A [Violation] for every reference of [param source] (a [TryllGraphDescription] or a
## [TryllVoiceProfile]) whose manifest registration is not Production. A null manifest makes every
## reference Unregistered.
static func find_non_production_refs(source: Resource, manifest: TryllModelManifest, asset_label: String) -> Array[Violation]:
	var refs: Array[ModelRef] = []
	if source is TryllVoiceProfile:
		refs = collect_voice(source)
	elif source is TryllGraphDescription:
		refs = collect(source)
	return non_production(refs, manifest, asset_label)


## The [Violation]s among [param refs] (see [method find_non_production_refs]).
static func non_production(refs: Array, manifest: TryllModelManifest, asset_label: String) -> Array[Violation]:
	var result: Array[Violation] = []
	for model_ref: Variant in refs:
		if model_ref == null or model_ref.model_name.is_empty():
			continue
		var registration := manifest.get_registration(model_ref.model_name) if manifest != null \
				else TryllModelManifestEntry.REGISTRATION_NONE
		if registration != TryllModelManifestEntry.REGISTRATION_PRODUCTION:
			result.append(Violation.new(asset_label, model_ref, registration))
	return result


## [constant VAD_REASON] when [param refs] holds an STT reference and [param manifest] marks no VAD
## model Production; [code]""[/code] otherwise.
static func needs_production_vad(refs: Array, manifest: TryllModelManifest) -> String:
	var has_stt := false
	for model_ref: Variant in refs:
		if model_ref != null and not model_ref.model_name.is_empty() and model_ref.model_type.to_lower() == "stt":
			has_stt = true
			break
	if not has_stt:
		return ""
	if manifest != null:
		for entry: TryllModelManifestEntry in manifest.entries:
			if entry != null and entry.registration == TryllModelManifestEntry.REGISTRATION_PRODUCTION \
					and entry.model_type.to_lower() == "vad":
				return ""
	return VAD_REASON


## The export-abort text: a header, one [code]  - <violation>[/code] line per violation, the VAD reason
## when given, and the closing advice.
static func format_build_failure(violations: Array, vad_reason: String) -> String:
	var text := "[Tryll] Build aborted: the player would ship without models it needs:\n"
	for violation: Variant in violations:
		text += "  - %s\n" % str(violation)
	if not vad_reason.is_empty():
		text += "  - %s\n" % vad_reason
	text += "Mark each required model Production in the Tryll Model Manager, or remove the reference from the workflow or voice profile, then build again."
	return text


## The model kind tagged in [param hint_string] ([code]tryll:model=tts[/code] gives [code]tts[/code]), or
## [code]""[/code].
static func model_kind_of_hint(hint_string: String) -> String:
	if not hint_string.begins_with(TAG_PREFIX):
		return ""
	for token: String in hint_string.substr(TAG_PREFIX.length()).split(","):
		var trimmed := token.strip_edges()
		if trimmed.begins_with(MODEL_TAG):
			return trimmed.substr(MODEL_TAG.length())
	return ""


static func _collect_tagged(object: Object, node_name: String, into: Array[ModelRef]) -> void:
	for info: Dictionary in object.get_property_list():
		if int(info.get("type", TYPE_NIL)) != TYPE_STRING:
			continue
		if (int(info.get("usage", 0)) & PROPERTY_USAGE_STORAGE) == 0:
			continue
		var kind := model_kind_of_hint(str(info.get("hint_string", "")))
		if kind.is_empty():
			continue
		var property := str(info["name"])
		var value: Variant = object.get(property)
		var model := "" if value == null else str(value)
		if not model.is_empty():
			into.append(ModelRef.new(node_name, TryllNaming.pascal(property), model, kind))
