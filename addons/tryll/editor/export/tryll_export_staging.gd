# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Stages the server payload and the storage root next to an exported Windows game (Unity
## [code]TryllServerBuildPostprocessor[/code], spec 04 19.3; layout of design 6.8).
##
## [codeblock]
## <export dir>/Game.exe, Game.pck, the GDExtension DLL     (written by Godot)
## <export dir>/Server/   flattened server payload, tryll_server.exe (Client Prod), tryll_server.build.json, data/...
## <export dir>/Tryll/    storage root copy; models/ holds the Production models only, plus downloads.json
## [/codeblock]
## The exported game finds both folders next to its executable ([TryllServerLauncher] and [TryllSettings]).
## [method stage] runs the whole sequence; every step is also a static function so it can be tested on
## temporary folders. Nothing here uses an editor class. On any failure both destination folders are deleted
## (a half-staged export must look visibly broken, not runnable), then the error is returned.

const ExportInputs := preload("res://addons/tryll/editor/export/tryll_export_inputs.gd")
const ExportReport := preload("res://addons/tryll/editor/export/tryll_export_report.gd")
const Files := preload("res://addons/tryll/editor/export/tryll_export_files.gd")
const ModelPlan := preload("res://addons/tryll/editor/export/tryll_export_model_plan.gd")
const Lingotion := preload("res://addons/tryll/editor/export/tryll_lingotion_staging.gd")

## Server folder next to the exported executable.
const BUILD_SERVER_DIR := "Server"
## Storage folder next to the exported executable.
const BUILD_STORAGE_DIR := "Tryll"
## Windows server executable name.
const SERVER_EXE_NAME := "tryll_server.exe"
## Windows Client Prod executable name of a server release.
const CLIENT_PROD_EXE_NAME := "tryll_server_client_prod.exe"
## POSIX server executable name.
const POSIX_SERVER_EXE_NAME := "tryll_server"
## POSIX Client Prod executable name.
const POSIX_CLIENT_PROD_EXE_NAME := "tryll_server_client_prod"
## Build manifest of a server build folder.
const BUILD_MANIFEST_NAME := "tryll-build.json"
## Build manifest beside the release's Client Prod executable.
const CLIENT_PROD_MANIFEST_NAME := "tryll_server_client_prod.build.json"
## Name of the build manifest in the staged server folder.
const STAGED_MANIFEST_NAME := "tryll_server.build.json"
## The build configuration a staged server must have.
const CLIENT_PROD_CONFIG := "ClientProd"
## Server caches of Tryll Dev that never ship (relative to the payload).
const SKIPPED_PAYLOAD_DIRS: Array[String] = ["data/.app-data", "data/.models"]
## Bookkeeping files of the payload that never ship.
const SKIPPED_PAYLOAD_FILES: Array[String] = [".gitignore", "README.md"]
## The llama.cpp CUDA DLLs (staged only when the backend is Auto).
const LLAMA_CUDA_DLLS: Array[String] = ["ggml-cuda.dll", "cudart64_12.dll", "cublas64_12.dll", "cublasLt64_12.dll"]
## ONNX Runtime CUDA extras of an older payload (never staged without CUDA).
const ORT_CUDA_EXTRA_DLLS: Array[String] = [
	"onnxruntime_providers_cuda.dll", "cufft64_11.dll", "cufftw64_11.dll", "cudnn64_9.dll", "cudnn_ops64_9.dll",
	"cudnn_cnn64_9.dll", "cudnn_adv64_9.dll", "cudnn_graph64_9.dll", "cudnn_heuristic64_9.dll",
	"cudnn_engines_precompiled64_9.dll", "cudnn_engines_runtime_compiled64_9.dll",
]
## Server config in the staged payload.
const SERVER_CONFIG_RELATIVE := "data/server-config.json"
## Drop-in catalogs of the staged payload.
const STAGED_MODELS_D_RELATIVE := "data/models.d"
## Folder of the chat templates copied with the custom catalog.
const SIDECARS_DIR := "sidecars"


## Stages everything into [code]<export_dir>/Server[/code] and [code]<export_dir>/Tryll[/code]. [param inputs]
## is a [code]tryll_export_inputs.gd[/code] instance; messages go to [param report]. Returns the error that
## failed the export (both folders are then deleted), or [code]""[/code]. With
## [code]inputs.auto_launch[/code] off, a missing server or a server that is not Client Prod only warns and
## nothing is staged. An unsafe [param export_dir] ([method export_dir_error]) is refused before anything is
## copied or deleted.
static func stage(inputs: ExportInputs, export_dir: String, report: ExportReport) -> String:
	var unsafe := export_dir_error(export_dir, inputs)
	if not unsafe.is_empty():
		return unsafe
	var dest := export_dir.path_join(BUILD_SERVER_DIR)
	var dest_storage := export_dir.path_join(BUILD_STORAGE_DIR)
	var error := _stage(inputs, dest, dest_storage, report)
	if not error.is_empty():
		delete_partial_staging(PackedStringArray([dest, dest_storage]), report)
	return error


## Best-effort removal of [param dirs]; a folder that cannot be removed is a warning.
static func delete_partial_staging(dirs: PackedStringArray, report: ExportReport) -> void:
	for dir: String in dirs:
		var removed := Files.remove_tree(dir)
		if not removed.is_empty() and report != null:
			report.warning("[Tryll] Could not remove partially staged '%s': %s" % [dir, removed])


## The error that refuses the export folder [param export_dir], or [code]""[/code] when it is safe. Staging
## replaces [code]<export_dir>/Server[/code] and [code]<export_dir>/Tryll[/code] (and a failure deletes both), so
## the export is refused when: [param export_dir] is the project folder itself (its [code]Tryll/[/code] holds the
## project's [code]Tryll/models.d[/code] catalogs); either folder is, or contains, the project folder, the storage
## root or the server payload of [param inputs]; or either folder lies inside the storage root, the server payload
## or the project's [code]addons/[/code] folder. Paths are compared case-insensitively. An export folder elsewhere
## inside the project (for example [code]<project>/build[/code]) is allowed.
static func export_dir_error(export_dir: String, inputs: ExportInputs) -> String:
	var dir := TryllPathUtil.clean(export_dir)
	var project := TryllPathUtil.clean(str(inputs.project_root))
	var storage := TryllPathUtil.clean(str(inputs.storage_root))
	var server := TryllPathUtil.clean(str(inputs.server_source))
	if dir.is_empty():
		return ""
	if not project.is_empty() and dir.to_lower() == project.to_lower():
		return ("[Tryll] Cannot export into the project folder '%s': the build's %s/ and %s/ folders would replace " +
			"the project's own (its Tryll/models.d holds the project's model catalogs). Choose an export folder " +
			"outside the project, or a subfolder such as build/.") % [project, BUILD_STORAGE_DIR, BUILD_SERVER_DIR]
	var kept := [[project, "the project folder"], [storage, "the storage root"], [server, "the bundled server payload"]]
	var no_write := [[storage, "the storage root"], [server, "the bundled server payload"],
		[project.path_join("addons") if not project.is_empty() else "", "the project's addons/ folder"]]
	for name: String in [BUILD_SERVER_DIR, BUILD_STORAGE_DIR]:
		var dest := dir.path_join(name)
		for pair: Array in kept:
			var protected: String = pair[0]
			if not protected.is_empty() and TryllPathUtil.is_inside_or_equal(dest, protected):
				return _unsafe_export_message(dir, dest, "would delete " + str(pair[1]), protected)
		for pair: Array in no_write:
			var protected: String = pair[0]
			if not protected.is_empty() and TryllPathUtil.is_inside_or_equal(protected, dest):
				return _unsafe_export_message(dir, dest, "would be written inside " + str(pair[1]), protected)
	return ""


static func _unsafe_export_message(dir: String, dest: String, what: String, protected: String) -> String:
	return "[Tryll] Cannot export to '%s': staging its '%s' folder %s ('%s'). Choose another export folder." % [
		dir, dest, what, protected]


## The missing-server message of [param variant] (spec 04 19.3 step 2).
static func missing_server_message(variant: String) -> String:
	return ("[Tryll] Bundled server variant '%s/' not found under .Server/; the packaged build will have no server " +
		"to launch. Copy the server build there, or set tryll/server/auto_launch = false and manage the server yourself.") % variant


## The message when CUDA is wanted but the payload has no [code]ggml-cuda.dll[/code].
static func missing_cuda_message() -> String:
	return ("[Tryll] Llama.cpp backend is Auto but ggml-cuda.dll is missing from the bundled server payload. " +
		"Build the server with TRYLL_CUDA=PREBUILT, or set Project > Tools > Tryll > Settings > Llama Cpp Backend to Vulkan.")


## Picks the Client Prod server of [param source]: [code]tryll_server_client_prod.exe[/code] with
## [code]tryll_server_client_prod.build.json[/code] when that exe exists, else [code]tryll_server.exe[/code] with
## [code]tryll-build.json[/code]. The manifest's [code]build_config[/code] must be [code]ClientProd[/code].
## Returns [code]{ok: bool, exe: String, manifest: String, error: String}[/code].
static func try_resolve_client_prod(source: String) -> Dictionary:
	var renamed_exe := source.path_join(CLIENT_PROD_EXE_NAME)
	var exe := renamed_exe
	var manifest := source.path_join(CLIENT_PROD_MANIFEST_NAME)
	if not FileAccess.file_exists(renamed_exe):
		exe = source.path_join(SERVER_EXE_NAME)
		manifest = source.path_join(BUILD_MANIFEST_NAME)
	if not FileAccess.file_exists(exe) or not FileAccess.file_exists(manifest):
		return {"ok": false, "exe": "", "manifest": "", "error": ("[Tryll] Player builds require a ClientProd server " +
			"(%s plus %s, or %s whose %s says ClientProd).") % [CLIENT_PROD_EXE_NAME, CLIENT_PROD_MANIFEST_NAME, SERVER_EXE_NAME, BUILD_MANIFEST_NAME]}
	var read := Files.read_text(manifest)
	var regex := RegEx.new()
	regex.compile("\"build_config\"\\s*:\\s*\"([^\"]*)\"")
	var found := regex.search(str(read["text"])) if read["ok"] else null
	if found == null or found.get_string(1) != CLIENT_PROD_CONFIG:
		return {"ok": false, "exe": "", "manifest": "", "error": "[Tryll] Refusing to stage '%s': its build manifest is not ClientProd." % exe}
	return {"ok": true, "exe": exe, "manifest": manifest, "error": ""}


## True for the server executables and build manifests of any flavour (any case): they are never copied with
## the payload; the selected Client Prod pair is copied under fixed names instead.
static func is_flavor_executable_or_manifest(file_name: String) -> bool:
	var lower := file_name.to_lower()
	for flavor: String in [SERVER_EXE_NAME, CLIENT_PROD_EXE_NAME, POSIX_SERVER_EXE_NAME, POSIX_CLIENT_PROD_EXE_NAME,
			BUILD_MANIFEST_NAME, STAGED_MANIFEST_NAME, CLIENT_PROD_MANIFEST_NAME]:
		if lower == flavor.to_lower():
			return true
	return false


## True for a CUDA DLL of llama.cpp or of the ONNX Runtime extras (any case).
static func is_cuda_dll(file_name: String) -> bool:
	var lower := file_name.to_lower()
	for dll: String in LLAMA_CUDA_DLLS + ORT_CUDA_EXTRA_DLLS:
		if lower == dll.to_lower():
			return true
	return false


## True when [param relative_path] is [param prefix] or inside it (any case, either separator).
static func is_under_relative_prefix(relative_path: String, prefix: String) -> bool:
	var norm := relative_path.replace("\\", "/").to_lower()
	var pref := prefix.replace("\\", "/").trim_suffix("/").to_lower()
	return norm == pref or norm.begins_with(pref + "/")


## Whether the payload file at [param relative_path] (relative to the server folder) is copied: never the
## bookkeeping files, the flavour executables and manifests, anything under [code]data/.app-data[/code] or
## [code]data/.models[/code], or, unless [param include_cuda], a CUDA DLL.
static func should_copy_server_file(relative_path: String, include_cuda: bool) -> bool:
	var file_name := relative_path.replace("\\", "/").get_file()
	if SKIPPED_PAYLOAD_FILES.has(file_name):
		return false
	if is_flavor_executable_or_manifest(file_name):
		return false
	if not include_cuda and is_cuda_dll(file_name):
		return false
	for skipped: String in SKIPPED_PAYLOAD_DIRS:
		if is_under_relative_prefix(relative_path, skipped):
			return false
	return true


## Copies the payload of [param source] into [param dest] with [method should_copy_server_file]. Returns
## [code]{error: String, count: int}[/code].
static func copy_server_payload(source: String, dest: String, include_cuda: bool) -> Dictionary:
	var made := Files.ensure_dir(dest)
	if not made.is_empty():
		return {"error": made, "count": 0}
	var skip_dir := func(rel: String) -> bool:
		for skipped: String in SKIPPED_PAYLOAD_DIRS:
			if is_under_relative_prefix(rel, skipped):
				return true
		return false
	var count := 0
	for rel: String in Files.list_files(source, skip_dir):
		if not should_copy_server_file(rel, include_cuda):
			continue
		var copied := Files.copy_file(source.path_join(rel), dest.path_join(rel))
		if not copied.is_empty():
			return {"error": copied, "count": count}
		count += 1
	return {"error": "", "count": count}


## True for a temporary or partially downloaded file ([code].part[/code], [code].tmp[/code],
## [code].temp[/code] in any case, or a name ending with [code]~[/code]).
static func is_temp_or_part_file(file_name: String) -> bool:
	return Files.is_temp_or_part_file(file_name)


## Whether a storage-relative path is copied into the staged storage: never the [code]models/[/code] tree,
## temporary files, or anything inside one of [param excluded_prefixes] (storage-relative folders, any case).
static func should_copy_storage_file(relative_path: String, excluded_prefixes: PackedStringArray) -> bool:
	if relative_path.is_empty():
		return false
	var norm := relative_path.replace("\\", "/")
	if is_under_relative_prefix(norm, ModelPlan.MODELS_DIR_NAME):
		return false
	if is_temp_or_part_file(norm.get_file()):
		return false
	for excluded: String in excluded_prefixes:
		if not excluded.is_empty() and is_under_relative_prefix(norm, excluded):
			return false
	return true


## True when the storage-relative folder [param relative_dir] is left out as a whole: the [code]models/[/code]
## tree or a folder inside one of [param excluded_prefixes]. The copy does not even list such a folder.
static func is_excluded_storage_folder(relative_dir: String, excluded_prefixes: PackedStringArray) -> bool:
	if is_under_relative_prefix(relative_dir, ModelPlan.MODELS_DIR_NAME):
		return true
	for excluded: String in excluded_prefixes:
		if not excluded.is_empty() and is_under_relative_prefix(relative_dir, excluded):
			return true
	return false


## Copies the storage root into [param dest_storage] (wiped first) with [method should_copy_storage_file],
## then executes [param plan] into its [code]models/[/code] folder. Returns
## [code]{error: String, files: int, models: int}[/code].
static func stage_storage_directory(storage_root: String, dest_storage: String, excluded_prefixes: PackedStringArray,
		plan: ModelPlan.Plan) -> Dictionary:
	var removed := Files.remove_tree(dest_storage)
	if not removed.is_empty():
		return {"error": removed, "files": 0, "models": 0}
	var made := Files.ensure_dir(dest_storage)
	if not made.is_empty():
		return {"error": made, "files": 0, "models": 0}
	var copied := 0
	if DirAccess.dir_exists_absolute(storage_root):
		var skip_dir := func(rel: String) -> bool:
			return is_excluded_storage_folder(rel, excluded_prefixes)
		for rel: String in Files.list_files(storage_root, skip_dir):
			if not should_copy_storage_file(rel, excluded_prefixes):
				continue
			var error := Files.copy_file(storage_root.path_join(rel), dest_storage.path_join(rel))
			if not error.is_empty():
				return {"error": error, "files": copied, "models": 0}
			copied += 1
	var executed := ModelPlan.execute(plan, dest_storage.path_join(ModelPlan.MODELS_DIR_NAME))
	return {"error": executed["error"], "files": copied, "models": executed["count"]}


## Copies every file of [code]<project_root>/Tryll/models.d[/code] (not recursive) to
## [code]<dest_server>/data/models.d[/code]. Returns [code]{error: String, count: int}[/code].
static func stage_project_user_models_dir(project_root: String, dest_server: String) -> Dictionary:
	var source := project_root.path_join(ModelPlan.PROJECT_DROP_IN_RELATIVE)
	if not DirAccess.dir_exists_absolute(source):
		return {"error": "", "count": 0}
	var dest := dest_server.path_join(STAGED_MODELS_D_RELATIVE)
	var made := Files.ensure_dir(dest)
	if not made.is_empty():
		return {"error": made, "count": 0}
	var access := DirAccess.open(source)
	if access == null:
		return {"error": "could not open the folder '%s'" % source, "count": 0}
	access.include_hidden = true
	var names := access.get_files()
	# JSON catalogs first, then everything else (Unity order).
	var ordered := PackedStringArray()
	for file_name: String in names:
		if file_name.get_extension().to_lower() == "json":
			ordered.append(file_name)
	for file_name: String in names:
		if file_name.get_extension().to_lower() != "json":
			ordered.append(file_name)
	var count := 0
	for file_name: String in ordered:
		var copied := Files.copy_file(source.path_join(file_name), dest.path_join(file_name))
		if not copied.is_empty():
			return {"error": copied, "count": count}
		count += 1
	return {"error": "", "count": count}


## Rewrites every relative [code]"chat_template_file": "<value>"[/code] (any case) of the catalog text
## [param json] read from [param catalog_path]: a template inside [param project_root] that exists is copied to
## [code]<dest_dir>/sidecars/<n>_<file name>[/code] (n counts from 0) and the value becomes that relative path; any
## other relative value is left unchanged with a warning. Blank and absolute values are left as they are.
## Returns [code]{error: String, json: String}[/code].
static func rewrite_catalog_chat_templates(json: String, catalog_path: String, project_root: String, dest_dir: String,
		report: ExportReport) -> Dictionary:
	var regex := RegEx.new()
	regex.compile("(?i)\"chat_template_file\"\\s*:\\s*\"([^\"]*)\"")
	var catalog_dir := catalog_path.get_base_dir()
	var root_prefix := TryllPathUtil.clean(project_root).trim_suffix("/").to_lower() + "/"
	var result := ""
	var last := 0
	var n := 0
	for found: RegExMatch in regex.search_all(json):
		result += json.substr(last, found.get_start() - last)
		last = found.get_end()
		var value := found.get_string(1)
		if value.strip_edges().is_empty() or Files.is_rooted(value):
			result += found.get_string()
			continue
		var source := TryllPathUtil.clean(catalog_dir.path_join(value.replace("\\", "/")))
		if not source.to_lower().begins_with(root_prefix) or not FileAccess.file_exists(source):
			if report != null:
				report.warning("[Tryll] chat_template_file '%s' in '%s' is missing or outside the project; left unchanged in the staged catalog." % [value, catalog_path])
			result += found.get_string()
			continue
		var dest_rel := "%s/%d_%s" % [SIDECARS_DIR, n, source.get_file()]
		n += 1
		var copied := Files.copy_file(source, dest_dir.path_join(dest_rel))
		if not copied.is_empty():
			return {"error": copied, "json": json}
		result += "\"chat_template_file\": \"%s\"" % dest_rel
	result += json.substr(last)
	return {"error": "", "json": result}


## Stages the custom models catalog [param catalog_path] (an existing file) into
## [code]<dest_server>/data/user-catalog/<file name>[/code] as UTF-8 without a byte order mark, after
## [method rewrite_catalog_chat_templates]. Returns [code]{error: String, dest: String}[/code].
static func stage_user_catalog(catalog_path: String, project_root: String, dest_server: String, report: ExportReport) -> Dictionary:
	var dest_dir := dest_server.path_join(TryllSettings.STAGED_USER_CATALOG_DIRECTORY)
	var made := Files.ensure_dir(dest_dir)
	if not made.is_empty():
		return {"error": made, "dest": ""}
	var read := Files.read_text(catalog_path)
	if not read["ok"]:
		return {"error": read["error"], "dest": ""}
	var rewritten := rewrite_catalog_chat_templates(read["text"], catalog_path, project_root, dest_dir, report)
	if not str(rewritten["error"]).is_empty():
		return {"error": rewritten["error"], "dest": ""}
	var dest := dest_dir.path_join(catalog_path.get_file())
	var written := Files.write_text(dest, rewritten["json"])
	return {"error": written, "dest": dest}


## [param cfg] with its [code]"telemetry": { ... }[/code] object (brace-matched from the first [code]{[/code]
## after the key) replaced by [code]"telemetry": { "enabled": false, "level": "off" }[/code]. Unchanged when there
## is no such key.
static func disable_telemetry(cfg: String) -> String:
	if cfg.is_empty():
		return cfg
	var key := cfg.find("\"telemetry\"")
	if key < 0:
		return cfg
	var brace := cfg.find("{", key)
	if brace < 0:
		return cfg
	var depth := 0
	var end := brace
	while end < cfg.length():
		var c := cfg[end]
		if c == "{":
			depth += 1
		elif c == "}":
			depth -= 1
			if depth == 0:
				end += 1
				break
		end += 1
	return cfg.substr(0, key) + "\"telemetry\": { \"enabled\": false, \"level\": \"off\" }" + cfg.substr(end)


## [param cfg] set to production logging: [code]log_mode[/code] [code]production[/code], [code]log_level[/code]
## [code]info[/code], telemetry off ([method disable_telemetry]). Other settings are left as they are.
static func production_logging_config(cfg: String) -> String:
	var mode := RegEx.new()
	mode.compile("\"log_mode\"\\s*:\\s*\"[^\"]*\"")
	var level := RegEx.new()
	level.compile("\"log_level\"\\s*:\\s*\"[^\"]*\"")
	var text := mode.sub(cfg, "\"log_mode\": \"production\"", true)
	text = level.sub(text, "\"log_level\": \"info\"", true)
	return disable_telemetry(text)


## Rewrites [code]<dest_server>/data/server-config.json[/code] with [method production_logging_config] when it
## exists. Returns [code]{error: String, applied: bool}[/code].
static func apply_production_logging(dest_server: String) -> Dictionary:
	var path := dest_server.path_join(SERVER_CONFIG_RELATIVE)
	if not FileAccess.file_exists(path):
		return {"error": "", "applied": false}
	var read := Files.read_text(path)
	if not read["ok"]:
		return {"error": read["error"], "applied": false}
	var written := Files.write_text(path, production_logging_config(read["text"]))
	return {"error": written, "applied": written.is_empty()}


static func _stage(inputs: ExportInputs, dest: String, dest_storage: String, report: ExportReport) -> String:
	var source: String = inputs.server_source
	if source.is_empty() or not DirAccess.dir_exists_absolute(source):
		var missing := missing_server_message(inputs.server_variant)
		if inputs.auto_launch:
			return missing
		report.warning(missing)
		return ""

	var include_cuda: bool = inputs.include_cuda
	if include_cuda and not FileAccess.file_exists(source.path_join("ggml-cuda.dll")):
		return missing_cuda_message()

	# Resolve every Production model before anything is deleted or copied, so a missing one fails in seconds
	# instead of after gigabytes of copying. The pre-export check runs the same plan.
	var storage_root: String = inputs.storage_root
	var split := Lingotion.split_voices(inputs.production_names())
	var voices: PackedStringArray = split["voices"]
	var layers := ModelPlan.catalog_layers(source, inputs.user_catalog, inputs.project_root)
	var plan := ModelPlan.plan_manifest_models(layers, storage_root.path_join(ModelPlan.MODELS_DIR_NAME), split["models"], report)
	var incomplete := ModelPlan.failure_message(plan)
	if not incomplete.is_empty():
		return incomplete
	var lingotion_check := Lingotion.check(inputs, voices, report)
	if not lingotion_check.is_empty():
		return lingotion_check

	var prod := try_resolve_client_prod(source)
	if not prod["ok"]:
		if inputs.auto_launch:
			return prod["error"]
		report.warning(prod["error"])
		return ""

	# Wipe any previous Server/ so demoted models and stale variant DLLs from earlier exports never ship.
	var removed := Files.remove_tree(dest)
	if not removed.is_empty():
		return _failed(removed)
	var payload := copy_server_payload(source, dest, include_cuda)
	if not str(payload["error"]).is_empty():
		return _failed(payload["error"])
	var copied: int = payload["count"]
	var exe_copied := Files.copy_file(prod["exe"], dest.path_join(SERVER_EXE_NAME))
	if not exe_copied.is_empty():
		return _failed(exe_copied)
	var manifest_copied := Files.copy_file(prod["manifest"], dest.path_join(STAGED_MANIFEST_NAME))
	if not manifest_copied.is_empty():
		return _failed(manifest_copied)
	copied += 2
	report.info("[Tryll] Copied bundled server payload '%s' (%d files) to '%s'%s" % [inputs.server_variant, copied, dest,
		" (including llama.cpp CUDA DLLs)." if include_cuda else " (Vulkan: CUDA DLLs omitted)."])

	var models_d := stage_project_user_models_dir(inputs.project_root, dest)
	if not str(models_d["error"]).is_empty():
		return _failed(models_d["error"])
	if int(models_d["count"]) > 0:
		report.info("[Tryll] Staged %d file(s) from project Tryll/models.d into '%s'." % [models_d["count"], dest.path_join(STAGED_MODELS_D_RELATIVE)])

	var catalog: String = inputs.user_catalog
	if not catalog.is_empty() and FileAccess.file_exists(catalog):
		var staged_catalog := stage_user_catalog(catalog, inputs.project_root, dest, report)
		if not str(staged_catalog["error"]).is_empty():
			return _failed(staged_catalog["error"])
		report.info("[Tryll] Staged custom models catalog '%s' into '%s'." % [inputs.user_catalog_setting, staged_catalog["dest"]])

	var logging := apply_production_logging(dest)
	if not str(logging["error"]).is_empty():
		return _failed(logging["error"])
	if logging["applied"]:
		report.info("[Tryll] Staged server-config.json set to production logging (log_mode=production, log_level=info).")

	var catalog_models := ModelPlan.read_merged_catalog(layers, null)
	if not catalog_models["ok"]:
		return catalog_models["error"]
	var excluded := ModelPlan.local_path_folders_to_exclude(catalog_models["models"], storage_root)
	var lingotion_folder := Lingotion.storage_folder_to_exclude(inputs.lingotion_folder_setting)
	if not lingotion_folder.is_empty():
		excluded.append(lingotion_folder)
	var storage := stage_storage_directory(storage_root, dest_storage, excluded, plan)
	if not str(storage["error"]).is_empty():
		return _failed(storage["error"])
	if int(storage["models"]) > 0:
		report.info("[Tryll] Staged %d Production model(s) into '%s'." % [storage["models"], dest_storage.path_join(ModelPlan.MODELS_DIR_NAME)])
	report.info("[Tryll] Staged storage (%d files) to '%s'." % [storage["files"], dest_storage])

	return Lingotion.stage(inputs, dest_storage, voices, report)


static func _failed(message: String) -> String:
	return "[Tryll] Failed to stage bundled server payload: %s" % message
