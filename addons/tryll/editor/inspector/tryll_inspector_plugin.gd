# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorInspectorPlugin
## The only Tryll [EditorInspectorPlugin] (design 7.4; spec 04 section 7; spec 03 B5).
##
## [method _can_handle] accepts every [TryllParamsTable] and the classes in [constant HANDLED_CLASSES].
## Two fixed tables route the work; their entries are script paths, loaded only when the file exists,
## so features can land one by one:
## [br]- [b]Property table[/b] ([constant PROPERTY_TABLE], first match wins): a property's tag set comes
## from its [code]tryll:[/code] hint string ([method parse_hint_tags]) merged with the generated
## [method TryllParamsTable.get_field_meta] row (needed where the hint string is taken, e.g. a
## multiline localizable text). A nullable scalar's [code]override_<f>[/code] + [code]<f>[/code] pair
## becomes one optional row ([code]add_property_editor_for_multiple_properties[/code]). The helper
## properties [code]<f>_localized[/code] and [code]<f>_text_id[/code] are hidden while the
## localizable editor exists.
## [br]- [b]Object table[/b] ([constant OBJECT_TABLE]): a handler script per class, with optional
## [code]parse_begin(plugin, object)[/code],
## [code]parse_property(plugin, object, type, name, hint_type, hint_string, usage_flags, wide) -> bool[/code]
## (true = handled) and [code]parse_end(plugin, object)[/code]. One handler instance per script; it
## adds controls through [method EditorInspectorPlugin.add_custom_control] on the plugin and reads
## the editor context from [member ctx].
## [br][br]
## Property editors are created with [code]new()[/code] and set up with [code]setup(info)[/code]
## ([method route_property] gives [code]info[/code]; [member ctx] is added as [code]info.ctx[/code]).
## [br][br]
## Embedded graph inspector: when the [EditorInspector] showing the object has the meta
## [code]tryll_graph_embedded[/code] (or the object was flagged with
## [code]tryll_inspector_context.gd mark_embedded[/code]), the [code]Exits[/code] group is hidden (the
## graph edits exits through ports) and the other groups start open, once per inspector and object.
## [code]Advanced[/code] follows one flag per editor session ([method advanced_open], closed by
## default): every parse applies it and a user's fold or unfold writes it back, so the next node
## opens the same way (spec 06 4.2). Folding needs [member EditorInspector.use_folding] on.
## [br][br]
## Nested parses: Godot builds an unfolded sub-resource's sub-inspector synchronously in the middle of
## the outer object's property loop, so this one instance gets the inner object's
## [method _parse_begin] / [method _parse_end] between the outer [method _parse_property] calls. The
## per-parse state is pushed on a stack in [method _parse_begin] and restored in [method _parse_end].

const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")
const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")
const ExitProperty := preload("res://addons/tryll/editor/inspector/properties/exit_property.gd")

## Classes (besides every [TryllParamsTable]) the plugin handles; checked by name, so classes of
## packages that are not installed yet cost nothing.
const HANDLED_CLASSES: PackedStringArray = [
	"TryllWorkflow", "TryllGraphDescription", "TryllNodeDescription", "TryllVariableDecl",
	"TryllVariableOverride", "TryllVoiceProfile", "TryllDeliveryMode", "TryllDialogScript",
	"TryllDialogStep", "TryllAgent", "TryllVoiceInput", "TryllLipSync",
]

## Script of the localizable text editor (package E-inspector-text).
const LOCALIZABLE_SCRIPT := "res://addons/tryll/editor/text/localizable_property.gd"
## Script of the optional scalar row.
const OPTIONAL_SCRIPT := "res://addons/tryll/editor/inspector/properties/optional_property.gd"

## Property routes in priority order: [code]{tag, script}[/code]. The tag is a token of the
## property's tag set ([code]exit[/code] matches [code]exit=default[/code]).
const PROPERTY_TABLE: Array[Dictionary] = [
	{"tag": "localizable", "script": "res://addons/tryll/editor/text/localizable_property.gd"},
	{"tag": "exit", "script": "res://addons/tryll/editor/inspector/properties/exit_property.gd"},
	{"tag": "node_name", "script": "res://addons/tryll/editor/inspector/properties/node_name_property.gd"},
	{"tag": "node_rename", "script": "res://addons/tryll/editor/inspector/properties/node_rename_property.gd"},
	{"tag": "slot_name", "script": "res://addons/tryll/editor/inspector/properties/slot_name_property.gd"},
	{"tag": "slot_input", "script": "res://addons/tryll/editor/inspector/properties/slot_input_property.gd"},
	{"tag": "model", "script": "res://addons/tryll/editor/inspector/properties/model_property.gd"},
	{"tag": "schema", "script": "res://addons/tryll/editor/inspector/properties/schema_property.gd"},
	{"tag": "file_picker", "script": "res://addons/tryll/editor/inspector/properties/file_picker_property.gd"},
]

## Object handlers by class name (most derived class wins).
const OBJECT_TABLE: Dictionary = {
	"TryllWorkflow": "res://addons/tryll/editor/inspector/handlers/workflow_handler.gd",
	"TryllGraphDescription": "res://addons/tryll/editor/inspector/handlers/workflow_handler.gd",
	"TryllNodeDescription": "res://addons/tryll/editor/inspector/handlers/workflow_handler.gd",
	"TryllClassifyAttributeDef": "res://addons/tryll/editor/inspector_assets/classify_attribute_handler.gd",
	"TryllClassifyAttributeChoice": "res://addons/tryll/editor/inspector_assets/classify_attribute_handler.gd",
	"TryllVariableDecl": "res://addons/tryll/editor/inspector_assets/variable_decl_handler.gd",
	"TryllVariableOverride": "res://addons/tryll/editor/inspector_assets/variable_decl_handler.gd",
	"TryllAgent": "res://addons/tryll/editor/inspector_assets/agent_handler.gd",
	"TryllVoiceProfile": "res://addons/tryll/editor/inspector_assets/voice_profile_handler.gd",
	"TryllDeliveryMode": "res://addons/tryll/editor/inspector_assets/voice_profile_handler.gd",
	"TryllLipSync": "res://addons/tryll/editor/inspector_assets/lip_sync_handler.gd",
	"TryllVoiceInput": "res://addons/tryll/editor/inspector_assets/voice_input_handler.gd",
	"TryllDialogScript": "res://addons/tryll/editor/inspector_assets/dialog_script_handler.gd",
	"TryllDialogStep": "res://addons/tryll/editor/inspector_assets/dialog_script_handler.gd",
}

## Prefix of a hint string that carries Tryll tags.
const TAG_PREFIX := "tryll:"
## Prefix of the switch property of a nullable field.
const OVERRIDE_PREFIX := "override_"
## Suffix of a localizable field's tick helper.
const LOCALIZED_SUFFIX := "_localized"
## Suffix of a localizable field's Text ID helper.
const TEXT_ID_SUFFIX := "_text_id"
## Group hidden in the embedded graph inspector.
const GROUP_EXITS := "Exits"
## Group whose open state in the embedded graph inspector is one flag per editor session.
const GROUP_ADVANCED := "Advanced"
## Engine meta holding the embedded inspector's Advanced open state for the editor session (spec 06
## 4.2; Unity's SessionState key [code]Tryll.WorkflowGraph.AdvancedOpen[/code], spelled as a valid
## meta identifier). Engine meta lasts as long as the editor process.
const ADVANCED_OPEN_KEY := &"tryll_workflow_graph_advanced_open"
## Section meta: the Advanced open state last applied to or seen on that section.
const ADVANCED_APPLIED_META := &"tryll_adv_applied"
## Section meta: the section's toggle is already written back to [constant ADVANCED_OPEN_KEY].
const ADVANCED_HOOKED_META := &"tryll_adv_hooked"
## Route kinds that are not a table tag.
const KIND_NONE := ""
const KIND_HIDE := "hide"
const KIND_OPTIONAL := "optional"

## The editor context ([code]editor/core/tryll_editor_context.gd[/code]); handlers and editors read it.
var ctx: Object = null

var _scripts: Dictionary = {}
var _handlers: Dictionary = {}
var _object: Object = null
var _handler: Object = null
var _probe: Control = null
var _embedded: bool = false
var _embedded_known: bool = false
var _probed_groups: Dictionary = {}
var _stack: Array[Dictionary] = []
var _section_states: Dictionary = {}


## Stores the editor context.
func setup(p_ctx: Object) -> void:
	ctx = p_ctx


## Drops the context, cached scripts and handlers (plugin unload).
func dispose() -> void:
	ctx = null
	_scripts.clear()
	_handlers.clear()
	_object = null
	_handler = null
	_probe = null
	_stack.clear()
	_section_states.clear()


# ── Session state ───────────────────────────────────────────────────────────

## True when the embedded graph inspector's Advanced section is open for this editor session
## (closed by default).
static func advanced_open() -> bool:
	return bool(Engine.get_meta(ADVANCED_OPEN_KEY, false))


## Stores the embedded graph inspector's Advanced open state for this editor session.
static func set_advanced_open(open: bool) -> void:
	Engine.set_meta(ADVANCED_OPEN_KEY, open)


# ── Routing (pure) ──────────────────────────────────────────────────────────

## True for the objects this plugin handles.
static func handles(object: Object) -> bool:
	if object == null:
		return false
	if object is TryllParamsTable:
		return true
	for class_name_text: String in class_names_of(object):
		if HANDLED_CLASSES.has(class_name_text):
			return true
	return false


## The class names of [param object], most derived first: script global names, then native classes.
static func class_names_of(object: Object) -> PackedStringArray:
	var result := PackedStringArray()
	if object == null:
		return result
	var script := object.get_script() as Script
	while script != null:
		var global_name := str(script.get_global_name())
		if not global_name.is_empty():
			result.append(global_name)
		script = script.get_base_script()
	var native := object.get_class()
	while not native.is_empty():
		result.append(native)
		native = ClassDB.get_parent_class(native)
	return result


## The object-handler script path of [param object], or [code]""[/code].
static func handler_script_for(object: Object) -> String:
	for class_name_text: String in class_names_of(object):
		if OBJECT_TABLE.has(class_name_text):
			return str(OBJECT_TABLE[class_name_text])
	return ""


## The tags of a [code]tryll:a,b=c[/code] hint string as [code]{token: argument}[/code] (argument
## [code]""[/code] for a bare token). Empty for any other hint string.
static func parse_hint_tags(hint_string: String) -> Dictionary:
	var tags := {}
	if not hint_string.begins_with(TAG_PREFIX):
		return tags
	for raw: String in hint_string.substr(TAG_PREFIX.length()).split(",", false):
		var token := raw.strip_edges()
		if token.is_empty():
			continue
		var cut := token.find("=")
		if cut < 0:
			tags[token] = ""
		else:
			tags[token.substr(0, cut)] = token.substr(cut + 1)
	return tags


## The generated metadata row of [param property] on [param object], or an empty dictionary.
static func meta_row(object: Object, property: String) -> Dictionary:
	if not object is TryllParamsTable:
		return {}
	var row: Variant = Registry.field_meta(object).get(property)
	return row if row is Dictionary else {}


## The tag set of a property: hint-string tags (only with [constant PROPERTY_HINT_NONE]) merged
## with the field metadata (localizable, exit, node slot, model, schema, file picker, nullable).
static func tags_for(object: Object, property: String, hint_type: int, hint_string: String) -> Dictionary:
	var tags := parse_hint_tags(hint_string) if hint_type == PROPERTY_HINT_NONE else {}
	var row := meta_row(object, property)
	if row.is_empty():
		return tags
	if bool(row.get("localizable", false)):
		tags["localizable"] = "multiline" if bool(row.get("multiline", false)) else ""
	if not str(row.get("exit", "")).is_empty():
		tags["exit"] = str(row["exit"])
	if bool(row.get("slot_input", false)):
		tags["slot_input"] = ""
	if bool(row.get("slot_name", false)):
		tags["slot_name"] = ""
	if not str(row.get("model_kind", "")).is_empty():
		tags["model"] = str(row["model_kind"])
	if bool(row.get("schema", false)):
		tags["schema"] = ""
	if not str(row.get("file_picker", "")).is_empty():
		tags["file_picker"] = str(row["file_picker"])
	if bool(row.get("nullable", false)):
		tags["nullable"] = ""
	return tags


## How the plugin treats one property: [code]{kind, script, available, arg, label, tags, group, ...}[/code].
## [code]kind[/code] is a [constant PROPERTY_TABLE] tag, [constant KIND_OPTIONAL] (with
## [code]properties[/code], [code]override_property[/code], [code]value_property[/code],
## [code]value_kind[/code], [code]range_min[/code], [code]range_max[/code]), [constant KIND_HIDE]
## (a helper the combined editor covers) or [constant KIND_NONE] (the stock editor).
## [code]available[/code] says whether the editor script exists in this tree.
static func route_property(object: Object, property: String, type: int, hint_type: int, hint_string: String) -> Dictionary:
	var tags := tags_for(object, property, hint_type, hint_string)
	var row := meta_row(object, property)
	var route := {
		"kind": KIND_NONE, "script": "", "available": false, "arg": "", "label": "",
		"property": property, "tags": tags, "group": str(row.get("group", "")),
	}
	# Localizable helpers.
	for suffix: String in [LOCALIZED_SUFFIX, TEXT_ID_SUFFIX]:
		if property.ends_with(suffix):
			var base := property.substr(0, property.length() - suffix.length())
			var base_row := meta_row(object, base)
			if bool(base_row.get("localizable", false)):
				route["group"] = str(base_row.get("group", ""))
				if ResourceLoader.exists(LOCALIZABLE_SCRIPT):
					route["kind"] = KIND_HIDE
					route["script"] = LOCALIZABLE_SCRIPT
					route["available"] = true
				return route
	# Nullable scalar pairs: the switch carries the combined row, the value is hidden.
	if property.begins_with(OVERRIDE_PREFIX):
		var value_property := property.substr(OVERRIDE_PREFIX.length())
		var value_row := meta_row(object, value_property)
		if bool(value_row.get("nullable", false)):
			route["group"] = str(value_row.get("group", ""))
			route["kind"] = KIND_OPTIONAL
			route["script"] = OPTIONAL_SCRIPT
			route["available"] = ResourceLoader.exists(OPTIONAL_SCRIPT)
			route["label"] = TryllNaming.nicify(value_property)
			route["properties"] = PackedStringArray([property, value_property])
			route["override_property"] = property
			route["value_property"] = value_property
			route["value_kind"] = str(value_row.get("kind", ""))
			route["range_min"] = value_row.get("range_min")
			route["range_max"] = value_row.get("range_max")
			return route
	if bool(row.get("nullable", false)):
		if ResourceLoader.exists(OPTIONAL_SCRIPT):
			route["kind"] = KIND_HIDE
			route["script"] = OPTIONAL_SCRIPT
			route["available"] = true
		return route
	if type != TYPE_STRING:
		return route
	for entry: Dictionary in PROPERTY_TABLE:
		var tag := str(entry["tag"])
		if not tags.has(tag):
			continue
		route["kind"] = tag
		route["script"] = str(entry["script"])
		route["available"] = ResourceLoader.exists(route["script"])
		route["arg"] = str(tags[tag])
		if tag == "exit":
			route["label"] = ExitProperty.label_for(property)
		if tag == "localizable":
			route["localized_property"] = property + LOCALIZED_SUFFIX
			route["text_id_property"] = property + TEXT_ID_SUFFIX
			route["multiline"] = str(tags[tag]) == "multiline"
		return route
	return route


# ── EditorInspectorPlugin ───────────────────────────────────────────────────

func _can_handle(object: Object) -> bool:
	return handles(object)


func _parse_begin(object: Object) -> void:
	# A sub-inspector parse inside an outer one: keep the outer state for _parse_end to restore.
	if _object != null:
		_stack.push_back({
			"object": _object, "handler": _handler, "probe": _probe, "embedded": _embedded,
			"embedded_known": _embedded_known, "probed_groups": _probed_groups,
		})
	_object = object
	_embedded = Context.is_embedded(object)
	_embedded_known = _embedded
	_probed_groups = {}
	_handler = _handler_for(object)
	# The probe lands in the inspector right after this call; the first property reads its parents.
	_probe = Control.new()
	_probe.name = "TryllInspectorProbe"
	_probe.visible = false
	_probe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_custom_control(_probe)
	if _handler != null and _handler.has_method(&"parse_begin"):
		_handler.call(&"parse_begin", self, object)


func _parse_property(object: Object, type: Variant.Type, name: String, hint_type: PropertyHint,
		hint_string: String, usage_flags: int, wide: bool) -> bool:
	_resolve_embedded()
	if _handler != null and _handler.has_method(&"parse_property"):
		if bool(_handler.call(&"parse_property", self, object, type, name, hint_type, hint_string, usage_flags, wide)):
			return true
	var route := route_property(object, name, type, hint_type, hint_string)
	var group := str(route["group"])
	if _embedded and not group.is_empty() and not _probed_groups.has(group):
		_probed_groups[group] = true
		_add_section_probe(object, group, section_action(group))
	if _embedded and group == GROUP_EXITS:
		return true
	match str(route["kind"]):
		KIND_NONE:
			return false
		KIND_HIDE:
			return bool(route["available"])
	if not bool(route["available"]):
		return false
	var editor := _make_editor(route)
	if editor == null:
		return false
	if str(route["kind"]) == KIND_OPTIONAL:
		add_property_editor_for_multiple_properties(str(route["label"]), route["properties"], editor)
	else:
		add_property_editor(name, editor, false, str(route["label"]))
	return true


func _parse_end(object: Object) -> void:
	if _handler != null and _handler.has_method(&"parse_end"):
		_handler.call(&"parse_end", self, object)
	if not _stack.is_empty():
		var outer: Dictionary = _stack.pop_back()
		_object = outer["object"]
		_handler = outer["handler"]
		_probe = outer["probe"]
		_embedded = bool(outer["embedded"])
		_embedded_known = bool(outer["embedded_known"])
		_probed_groups = outer["probed_groups"]
		return
	_object = null
	_handler = null
	_probe = null
	_probed_groups = {}


# ── Internals ───────────────────────────────────────────────────────────────

## What the embedded graph inspector does with the section of [param group]: [code]hide[/code] for
## [constant GROUP_EXITS], [code]fold[/code] for [constant GROUP_ADVANCED] (folded unless
## [method advanced_open] says the user opened it this session), [code]unfold[/code] for the others. Folding needs an inspector with [member EditorInspector.use_folding] on; without it
## every section stays open.
static func section_action(group: String) -> String:
	if group == GROUP_EXITS:
		return "hide"
	if group == GROUP_ADVANCED:
		return "fold"
	return "unfold"


## A set-up editor for [param route], or null when its script does not load.
func _make_editor(route: Dictionary) -> EditorProperty:
	var script := _script(str(route["script"]))
	if script == null:
		return null
	var editor := script.new() as EditorProperty
	if editor == null:
		return null
	var info := route.duplicate()
	info["ctx"] = ctx
	if str(route["kind"]) == KIND_OPTIONAL:
		info["kind"] = route["value_kind"]
	if editor.has_method(&"setup"):
		editor.call(&"setup", info)
	return editor


func _script(path: String) -> Script:
	if path.is_empty():
		return null
	if _scripts.has(path):
		return _scripts[path]
	var script: Script = null
	if ResourceLoader.exists(path):
		script = load(path) as Script
		if script != null and not script.can_instantiate():
			push_error("Tryll: could not load the inspector script %s." % path)
			script = null
	_scripts[path] = script
	return script


func _handler_for(object: Object) -> Object:
	var path := handler_script_for(object)
	if path.is_empty():
		return null
	if _handlers.has(path):
		return _handlers[path]
	var script := _script(path)
	var handler: Object = script.new() if script != null else null
	_handlers[path] = handler
	return handler


func _resolve_embedded() -> void:
	if _embedded_known:
		return
	if _probe != null and is_instance_valid(_probe) and _probe.get_parent() != null:
		_embedded_known = true
		_embedded = Context.is_in_embedded_inspector(_probe)


## Adds a hidden probe in the section of [param group] and, one frame later, applies
## [param action] to that section (see [method section_action]).
func _add_section_probe(object: Object, group: String, action: String) -> void:
	var probe := Control.new()
	probe.name = "TryllSectionProbe_" + action
	probe.visible = false
	probe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_custom_control(probe)
	_apply_section_probe.call_deferred(probe, object.get_instance_id(), group, action)


# The probe is typed Variant: a deferred call on a probe freed in the same frame (the inspector
# rebuilt or switched objects) must reach the validity check. Any Object-derived parameter type,
# Object included, rejects a freed instance before the body runs.
func _apply_section_probe(probe: Variant, object_id: int, group: String, action: String) -> void:
	if not is_instance_valid(probe):
		return
	var control := probe as Control
	if control == null:
		return
	var section: Node = null
	var body: Node = null
	var inspector: Node = null
	var child: Node = control
	var node: Node = control.get_parent()
	while node != null:
		if section == null and node.get_class() == "EditorInspectorSection":
			section = node
			body = child
		if node is EditorInspector:
			inspector = node
			break
		child = node
		node = node.get_parent()
	if section == null:
		return
	if action == "hide":
		(section as CanvasItem).visible = false
		return
	if group == GROUP_ADVANCED and action == "fold":
		_apply_advanced_state(section, body as CanvasItem)
		return
	# Fold state is the user's after the first time this inspector shows this object.
	var key := "%d:%d:%s" % [inspector.get_instance_id() if inspector != null else 0, object_id, group]
	if _section_states.has(key):
		return
	_section_states[key] = true
	if section.has_method(StringName(action)):
		section.call(StringName(action))


## Applies the session-wide Advanced state ([method advanced_open]) to the embedded inspector's
## Advanced [param section] on every parse, and hooks [param body] (the section's content container,
## which the section shows and hides on unfold and fold) once so the user's toggle is written back.
static func _apply_advanced_state(section: Node, body: CanvasItem) -> void:
	var open := advanced_open()
	var method := &"unfold" if open else &"fold"
	if not section.has_method(method):
		return
	# Recorded before the call: the handler ignores the visibility change the call itself causes.
	section.set_meta(ADVANCED_APPLIED_META, open)
	section.call(method)
	if body == null or section.has_meta(ADVANCED_HOOKED_META):
		return
	section.set_meta(ADVANCED_HOOKED_META, true)
	body.visibility_changed.connect(func() -> void:
		if not is_instance_valid(section) or not is_instance_valid(body):
			return
		# Visibility changes of an ancestor reach the body too; only a change of its own flag
		# (a fold or unfold) is a toggle.
		if bool(section.get_meta(ADVANCED_APPLIED_META, false)) == body.visible:
			return
		section.set_meta(ADVANCED_APPLIED_META, body.visible)
		set_advanced_open(body.visible))
