# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The pre-export checks (Unity [code]TryllWorkflowModelPreBuildCheck[/code], spec 04 19.1).
##
## [method run] stops an export before anything is built when the exported game would not work as the editor
## does. It uses files and the offline model catalog only, never a server connection. In order:
## [br]1. More than one model manifest: an error line that does not stop the export.
## [br]2. The storage data folder setting is invalid.
## [br]3. The model manifest is not reachable from the exported game (not at [code]res://tryll_model_manifest.tres[/code],
## or left out by the export preset's filters) while it has something to lose.
## [br]4. A workflow or voice profile references a model that is not Production, or STT is used without a
## Production VAD model ([code]tryll_workflow_model_refs.gd[/code]).
## [br]5. A Production model, a shared asset it needs, or a Production Lingotion voice cannot be staged (the model
## plan and the Lingotion check, run without copying).
## [br][method scan_project] finds the manifests, workflows and voice profiles on disk by their script class: the
## [code]script_class[/code] in the header of each [code].tres[/code] file, and the script of each binary
## [code].res[/code] file whose native type is [code]Resource[/code].

const ExportReport := preload("res://addons/tryll/editor/export/tryll_export_report.gd")
const ExportInputs := preload("res://addons/tryll/editor/export/tryll_export_inputs.gd")
const ModelPlan := preload("res://addons/tryll/editor/export/tryll_export_model_plan.gd")
const Lingotion := preload("res://addons/tryll/editor/export/tryll_lingotion_staging.gd")
const ModelRefs := preload("res://addons/tryll/editor/graph_logic/tryll_workflow_model_refs.gd")

## Script class of a model manifest resource.
const MANIFEST_CLASS := "TryllModelManifest"
## Script class of a workflow resource.
const WORKFLOW_CLASS := "TryllWorkflow"
## Script class of a voice profile resource.
const VOICE_CLASS := "TryllVoiceProfile"
## Native type, in a binary resource header, of a resource defined by a script (the three classes above).
const NATIVE_RESOURCE_TYPE := "Resource"
## What [method binary_type_of] returns for a compressed binary resource, whose type cannot be read.
const COMPRESSED_BINARY_TYPE := "<compressed>"
## The export preset's resource filter values (the editor enum ExportFilter, repeated so this file needs no editor class).
const EXPORT_ALL_RESOURCES := 0
## Only the selected scenes and what they depend on.
const EXPORT_SELECTED_SCENES := 1
## Only the selected resources and what they depend on.
const EXPORT_SELECTED_RESOURCES := 2
## Everything except the selected resources.
const EXCLUDE_SELECTED_RESOURCES := 3
## Per-file export modes.
const EXPORT_CUSTOMIZED := 4
## The per-file export mode "remove" of the preset (FileExportMode MODE_FILE_REMOVE).
const MODE_FILE_REMOVE := 3


## Runs the checks on [param inputs] ([code]tryll_export_inputs.gd[/code]). Returns the error that stops the
## export, or [code]""[/code]. Lines that do not stop it go to [param report].
static func run(inputs: ExportInputs, report: ExportReport) -> String:
	if inputs.manifest_paths.size() > 1:
		report.error_log(multi_manifest_message(inputs.manifest_paths, inputs.manifest_path))
	var storage := storage_folder_error(inputs.project_root, inputs.storage_setting)
	if not storage.is_empty():
		return storage
	var reachable: bool = inputs.manifest_exported and inputs.manifest_path == ExportInputs.MANIFEST_PATH
	var manifest_error := manifest_unreachable_error(inputs.manifest, inputs.manifest_path, reachable)
	if not manifest_error.is_empty():
		return manifest_error
	var refs_error := model_reference_error(inputs.workflow_paths, inputs.voice_paths, inputs.manifest)
	if not refs_error.is_empty():
		return refs_error
	return production_models_error(inputs, report)


## The non-blocking error of several manifests: [param paths] (all of them) and the one the export uses.
static func multi_manifest_message(paths: PackedStringArray, used: String) -> String:
	var text := "[Tryll] Multiple TryllModelManifest assets found (%d). Using '%s' for packaging; remove the extras:\n" % [paths.size(), used]
	for path: String in paths:
		text += "  • %s\n" % path
	return text


## The error of an invalid storage data folder [param configured] in [param project_root], or [code]""[/code].
static func storage_folder_error(project_root: String, configured: String) -> String:
	var result := TryllPathUtil.normalize_storage_data_folder(project_root, configured)
	if result["ok"]:
		return ""
	var error := str(result["error"])
	return "[Tryll] %s\nOpen Project > Tools > Tryll > Settings and use Move to TryllStorage." % (error if not error.is_empty() else "Invalid Storage Data Folder.")


## The error of a manifest the exported game cannot load ([param reachable] false), or [code]""[/code]: also
## when there is no manifest, or when it has nothing to lose (no registered model and no RAM/VRAM placement).
static func manifest_unreachable_error(manifest: TryllModelManifest, manifest_path: String, reachable: bool) -> String:
	if manifest == null or reachable:
		return ""
	var registered := 0
	var placed := 0
	for entry: TryllModelManifestEntry in manifest.entries:
		if entry == null or entry.registration == TryllModelManifestEntry.REGISTRATION_NONE:
			continue
		registered += 1
		if entry.placement != TryllEnums.MEMORY_PLACEMENT_AUTO:
			placed += 1
	if registered == 0 and placed == 0:
		return ""
	return ("[Tryll] The model manifest is not reachable from a built player.\n\n" +
		"  Asset:    %s\n" +
		"  Expected: %s  (exported by the export preset's resource filters)\n\n" +
		"An exported game loads the manifest only from %s, so building now would ship a game that ignores " +
		"%d authored RAM/VRAM placement setting(s) and pre-warms no engines, while the editor honours both — " +
		"a difference you would not see until someone profiled the shipped build.\n\n" +
		"Fix: keep the manifest at %s (the Model Manager creates it there) and make sure the export preset's " +
		"Resources tab does not leave it out.") % [manifest_path, ExportInputs.MANIFEST_PATH, ExportInputs.MANIFEST_PATH,
		placed, ExportInputs.MANIFEST_PATH]


## Whether the export preset exports the resource [param path]. [param filter_mode] is the preset's
## [code]ExportFilter[/code]; [param selected] whether the preset lists the file
## ([code]has_export_file[/code]); [param file_mode] its [code]FileExportMode[/code] in the customized mode;
## [param include_filter] and [param exclude_filter] the preset's comma-separated filters. The exclude filter wins,
## then the include filter. A resource the runtime loads by path is no scene dependency, so with "selected scenes"
## it must be selected itself.
static func is_resource_exported(filter_mode: int, selected: bool, file_mode: int, include_filter: String, exclude_filter: String, path: String) -> bool:
	if filter_matches(exclude_filter, path):
		return false
	if filter_matches(include_filter, path):
		return true
	match filter_mode:
		EXPORT_SELECTED_SCENES, EXPORT_SELECTED_RESOURCES:
			return selected
		EXCLUDE_SELECTED_RESOURCES:
			return not selected
		EXPORT_CUSTOMIZED:
			return file_mode != MODE_FILE_REMOVE
	return true


## True when one of the comma-separated [param filters] matches the resource [param path] the way Godot's export
## does: a filter that starts with [code]res://[/code] is matched against the whole path, any other one as
## [code]*/<filter>[/code]; case is ignored.
static func filter_matches(filters: String, path: String) -> bool:
	for raw: String in filters.split(","):
		var filter := raw.strip_edges()
		if filter.is_empty():
			continue
		var pattern := filter if filter.begins_with("res://") else "*/" + filter
		if path.matchn(pattern):
			return true
	return false


## The export-stopping text of the model references of every workflow in [param workflow_paths] and voice profile in
## [param voice_paths] against [param manifest]: references that are not Production and the STT-needs-VAD
## rule. [code]""[/code] when there is nothing to report. A path that does not load is skipped.
static func model_reference_error(workflow_paths: PackedStringArray, voice_paths: PackedStringArray, manifest: TryllModelManifest) -> String:
	var violations: Array = []
	var all_refs: Array = []
	for path: String in workflow_paths:
		var workflow := _load(path) as TryllWorkflow
		if workflow == null or workflow.graph == null:
			continue
		all_refs.append_array(ModelRefs.collect(workflow.graph))
		violations.append_array(ModelRefs.find_non_production_refs(workflow.graph, manifest, path))
	for path: String in voice_paths:
		var voice := _load(path) as TryllVoiceProfile
		if voice == null:
			continue
		all_refs.append_array(ModelRefs.collect_voice(voice))
		violations.append_array(ModelRefs.find_non_production_refs(voice, manifest, path))
	var vad_reason := ModelRefs.needs_production_vad(all_refs, manifest)
	if violations.is_empty() and vad_reason.is_empty():
		return ""
	return ModelRefs.format_build_failure(violations, vad_reason)


## The model plan and the Lingotion check of [param inputs] without copying (spec 04 19.1 step 5). Returns the
## error, or [code]""[/code]; also [code]""[/code] when the server payload is missing (the staging reports that).
static func production_models_error(inputs: ExportInputs, report: ExportReport) -> String:
	var source: String = inputs.server_source
	if source.is_empty() or not DirAccess.dir_exists_absolute(source):
		return ""
	var split := Lingotion.split_voices(inputs.production_names())
	var layers := ModelPlan.catalog_layers(source, inputs.user_catalog, inputs.project_root)
	var plan := ModelPlan.plan_manifest_models(layers, str(inputs.storage_root).path_join(ModelPlan.MODELS_DIR_NAME), split["models"], report)
	var incomplete := ModelPlan.failure_message(plan)
	if not incomplete.is_empty():
		return incomplete
	return Lingotion.check(inputs, split["voices"], report)


## Finds the Tryll resources of the project folder [param disk_root]: [code].tres[/code] and [code].res[/code]
## files whose script class ([method resource_script_class_of]) is [constant MANIFEST_CLASS],
## [constant WORKFLOW_CLASS] or [constant VOICE_CLASS]. Scripts are never listed, even the ones that declare those
## classes. Paths are
## returned as [param path_prefix] + the relative path ([code]res://[/code] for a project). Folders whose name
## starts with a dot, folders with a [code].gdignore[/code] file and [param skip_dirs] (absolute) are not entered.
## Returns [code]{manifests, workflows, voices}[/code], each a sorted [PackedStringArray].
static func scan_project(disk_root: String, path_prefix: String = "res://", skip_dirs: PackedStringArray = PackedStringArray()) -> Dictionary:
	var found := {"manifests": PackedStringArray(), "workflows": PackedStringArray(), "voices": PackedStringArray()}
	var skipped := PackedStringArray()
	for dir: String in skip_dirs:
		if not dir.is_empty():
			skipped.append(TryllPathUtil.clean(dir).to_lower())
	_scan_dir(TryllPathUtil.clean(disk_root), "", path_prefix, skipped, found)
	for key: String in found.keys():
		var list: PackedStringArray = found[key]
		list.sort()
		found[key] = list
	return found


## The [code]script_class[/code] named in the header line of the text resource [param path], or [code]""[/code].
static func script_class_of(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var header := file.get_line()
	file.close()
	if not header.begins_with("[gd_resource"):
		return ""
	var at := header.find("script_class=\"")
	if at < 0:
		return ""
	var start := at + "script_class=\"".length()
	var end := header.find("\"", start)
	return header.substr(start, end - start) if end > start else ""


## The script class of the resource file [param path] (absolute or [code]res://[/code]): for a [code].tres[/code]
## file the one in its header ([method script_class_of]); for a [code].res[/code] file whose native type
## ([method binary_type_of]) is [constant NATIVE_RESOURCE_TYPE], or that is compressed, the global name of the
## loaded resource's script. Any other file, or one that does not load, gives [code]""[/code].
static func resource_script_class_of(path: String) -> String:
	match path.get_extension().to_lower():
		"tres":
			return script_class_of(path)
		"res":
			var type := binary_type_of(path)
			if type != NATIVE_RESOURCE_TYPE and type != COMPRESSED_BINARY_TYPE:
				return ""
			var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
			if resource == null:
				return ""
			var script := resource.get_script() as Script
			return str(script.get_global_name()) if script != null else ""
	return ""


## The native type recorded in the header of the binary resource [param path] ([code]RSRC[/code] magic, the
## endianness flag, the real-size flag, three version numbers, then the type as a length-prefixed UTF-8 string);
## [constant COMPRESSED_BINARY_TYPE] for a compressed one ([code]RSCC[/code]); [code]""[/code] when the file
## is missing or no binary resource.
static func binary_type_of(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var type := _read_binary_type(file)
	file.close()
	return type


static func _read_binary_type(file: FileAccess) -> String:
	if file.get_length() < 28:
		return ""
	var magic := file.get_buffer(4).get_string_from_ascii()
	if magic == "RSCC":
		return COMPRESSED_BINARY_TYPE
	if magic != "RSRC":
		return ""
	file.big_endian = file.get_32() != 0
	for _field in 4:
		file.get_32()  # use_real64, version major, minor, format
	var length := file.get_32()
	if length == 0 or length > 1024 or file.get_position() + length > file.get_length():
		return ""
	var bytes := file.get_buffer(length)
	var end := bytes.find(0)
	if end >= 0:
		bytes = bytes.slice(0, end)
	return bytes.get_string_from_utf8()


## Adds the result of [param script_class] for [param path] to a scan dictionary [param found].
static func add_scanned(found: Dictionary, script_class: String, path: String) -> void:
	var key := ""
	match script_class:
		MANIFEST_CLASS:
			key = "manifests"
		WORKFLOW_CLASS:
			key = "workflows"
		VOICE_CLASS:
			key = "voices"
	if key.is_empty():
		return
	var list: PackedStringArray = found.get(key, PackedStringArray())
	list.append(path)
	found[key] = list


static func _scan_dir(dir: String, rel: String, prefix: String, skipped: PackedStringArray, found: Dictionary) -> void:
	var access := DirAccess.open(dir)
	if access == null:
		return
	access.include_hidden = false
	if FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	for file_name: String in access.get_files():
		var extension := file_name.get_extension().to_lower()
		if extension != "tres" and extension != "res":
			continue
		var script_class := resource_script_class_of(dir.path_join(file_name))
		if not script_class.is_empty():
			add_scanned(found, script_class, prefix + rel + file_name)
	for sub: String in access.get_directories():
		if sub.begins_with("."):
			continue
		var child := dir.path_join(sub)
		if skipped.has(child.to_lower()):
			continue
		_scan_dir(child, rel + sub + "/", prefix, skipped, found)


static func _load(path: String) -> Resource:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return load(path)
