# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Everything the Tryll export reads from the project, gathered once per export.
##
## [method read_project] reads the project settings ([TryllSettings]), the server location
## ([TryllServerLauncher]) and the model manifest. The checks, the bake and the staging then read only
## these fields, so tests build an instance by hand and point every path at a temporary folder.
## Paths are absolute with forward slashes unless a field says otherwise.

## The model manifest path the runtime loads.
const MANIFEST_PATH := "res://tryll_model_manifest.tres"

## Project folder.
var project_root: String = ""
## The storage data folder setting as stored ([code]tryll/storage/data_folder[/code]).
var storage_setting: String = TryllSettings.DEFAULT_STORAGE_DATA_FOLDER
## Storage root of the editor (the folder an export copies to [code]<export dir>/Tryll[/code]).
var storage_root: String = ""
## Folder of the editor's server payload, or [code]""[/code] when it does not exist.
var server_source: String = ""
## Name of the server folder for messages ([code]Default[/code], [code]Release[/code] or a cache folder).
var server_variant: String = TryllServerLauncher.DEFAULT_VARIANT_DIR
## The server executable the bake and the Lingotion prune run.
var server_exe: String = ""
## [code]tryll/server/auto_launch[/code]: when off, a missing server only warns and nothing is staged.
var auto_launch: bool = true
## True when the llama.cpp backend is Auto: the CUDA DLLs are staged too.
var include_cuda: bool = false
## The custom models catalog setting as stored (for messages).
var user_catalog_setting: String = ""
## The custom models catalog file when it is set and exists, else [code]""[/code].
var user_catalog: String = ""
## [code]tryll/lingotion/enabled[/code].
var lingotion_enabled: bool = false
## [code]tryll/lingotion/folder[/code] as stored.
var lingotion_folder_setting: String = TryllSettings.DEFAULT_LINGOTION_FOLDER
## The project's Lingotion licence key, or [code]""[/code] (given to the bake through the environment).
var lingotion_licence_key: String = ""
## Launch mode of the bake ([code]client-dev[/code] or [code]tryll-dev[/code]).
var launch_mode: String = TryllServerLauncher.CLIENT_DEV_MODE
## The arguments of the bake run, [code]--bake[/code] included (see [code]tryll_export_bake.gd[/code]).
var bake_arguments: PackedStringArray = PackedStringArray()
## Every model manifest found in the project ([code]res://[/code] paths, sorted).
var manifest_paths: PackedStringArray = PackedStringArray()
## The manifest the export uses: [constant MANIFEST_PATH] when it exists, else the first of
## [member manifest_paths]; [code]""[/code] when there is none.
var manifest_path: String = ""
## The loaded manifest of [member manifest_path], or null.
var manifest: TryllModelManifest = null
## False when the export preset's filters leave [constant MANIFEST_PATH] out of the game.
var manifest_exported: bool = true
## Workflow resources to check ([code]TryllWorkflow[/code]).
var workflow_paths: PackedStringArray = PackedStringArray()
## Voice profile resources to check ([code]TryllVoiceProfile[/code]).
var voice_paths: PackedStringArray = PackedStringArray()


## Fills every field from the project. [param scan] is the resource scan of
## [code]tryll_export_checks.gd[/code]: [code]{manifests, workflows, voices}[/code], each a
## [PackedStringArray] of resource paths. [member bake_arguments] is left to the bake step, which builds
## it after the project id is saved.
func read_project(scan: Dictionary) -> void:
	project_root = TryllPathUtil.project_root()
	storage_setting = TryllSettings.storage_data_folder()
	storage_root = TryllSettings.resolve_storage_root()
	var server_dir := TryllServerLauncher.editor_server_dir()
	server_variant = server_dir.get_file()
	server_source = server_dir if DirAccess.dir_exists_absolute(server_dir) else ""
	server_exe = TryllServerLauncher.resolve_exe_path()
	auto_launch = TryllSettings.auto_launch()
	include_cuda = TryllSettings.llama_cpp_backend() == TryllSettings.LlamaCppBackend.AUTO
	user_catalog_setting = TryllSettings.user_models_catalog_path()
	var catalog := TryllSettings.resolve_user_models_catalog_for_launch()
	user_catalog = catalog if not catalog.is_empty() and FileAccess.file_exists(catalog) else ""
	lingotion_enabled = TryllSettings.lingotion_enabled()
	lingotion_folder_setting = TryllSettings.lingotion_folder()
	lingotion_licence_key = TryllSettings.read_lingotion_licence_key()
	launch_mode = TryllServerLauncher.resolve_launch_mode()
	manifest_paths = _sorted(scan.get("manifests", PackedStringArray()))
	workflow_paths = _sorted(scan.get("workflows", PackedStringArray()))
	voice_paths = _sorted(scan.get("voices", PackedStringArray()))
	select_manifest()


## Picks [member manifest_path] from [member manifest_paths] (the fixed path wins) and loads it.
func select_manifest() -> void:
	manifest_path = ""
	manifest = null
	if manifest_paths.is_empty():
		return
	manifest_path = MANIFEST_PATH if manifest_paths.has(MANIFEST_PATH) else manifest_paths[0]
	if ResourceLoader.exists(manifest_path):
		manifest = load(manifest_path) as TryllModelManifest


## Names of the manifest's Production models, in manifest order, without duplicates or empty names.
func production_names() -> PackedStringArray:
	var names := PackedStringArray()
	if manifest == null:
		return names
	for entry: TryllModelManifestEntry in manifest.entries:
		if entry == null or entry.model_name.is_empty():
			continue
		if entry.registration == TryllModelManifestEntry.REGISTRATION_PRODUCTION and not names.has(entry.model_name):
			names.append(entry.model_name)
	return names


## The [TryllLaunchInputs] of the bake: what an editor server launch would use, in [member launch_mode].
func launch_inputs() -> TryllLaunchInputs:
	return TryllLaunchInputs.wanted(launch_mode, lingotion_licence_key)


static func _sorted(value: Variant) -> PackedStringArray:
	var list := PackedStringArray(value) if value is PackedStringArray or value is Array else PackedStringArray()
	list.sort()
	return list
