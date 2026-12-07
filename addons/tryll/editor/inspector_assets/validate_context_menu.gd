# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends EditorContextMenuPlugin
## FileSystem dock entry [code]Tryll ▸ Validate Workflow[/code] (spec 04 6.3, Unity menu
## [code]Assets/Tryll/Validate Workflow[/code]).
##
## [code]inspector/feature.gd[/code] adds an instance to [constant EditorContextMenuPlugin.CONTEXT_SLOT_FILESYSTEM].
## The entry appears when the selection holds a [code].tres[/code] / [code].res[/code] file whose resource
## is a [TryllWorkflow] or a [TryllVoiceProfile] (or a subclass). It validates each such file and logs the
## result like Unity: a workflow as [code][Tryll] Workflow '<asset>': OK — no issues found.[/code] or one
## [code][Tryll] Workflow '<asset>': <message>[/code] line per issue (error or warning by level); a voice
## profile as [code][Tryll] Voice profile '<name>': OK — no issues found.[/code] or one
## [code][Tryll] <message>[/code] line per issue. [method validate_paths] is the same check for scripts
## and headless runs.

const WorkflowHandler := preload("res://addons/tryll/editor/inspector/handlers/workflow_handler.gd")
const VoiceValidator := preload("res://addons/tryll/editor/graph_logic/tryll_voice_profile_validator.gd")
const ExportChecks := preload("res://addons/tryll/editor/export/tryll_export_checks.gd")

## Submenu label.
const SUBMENU_TEXT := "Tryll"
## Entry label.
const ENTRY_TEXT := "Validate Workflow"
## Resource classes the entry validates.
const VALIDATED_CLASSES: Array[String] = ["TryllWorkflow", "TryllVoiceProfile"]
## Extensions of resource files.
const RESOURCE_EXTENSIONS: Array[String] = ["tres", "res"]


func _popup_menu(paths: PackedStringArray) -> void:
	var targets := validatable_paths(paths)
	if targets.is_empty():
		return
	var submenu := PopupMenu.new()
	submenu.name = "TryllValidateMenu"
	submenu.add_item(ENTRY_TEXT, 0)
	submenu.id_pressed.connect(func(_id: int) -> void: validate_paths(targets))
	add_context_submenu_item(SUBMENU_TEXT, submenu)


## The entries of [param paths] the menu validates: resource files of a validated class, in order.
static func validatable_paths(paths: PackedStringArray) -> PackedStringArray:
	var result := PackedStringArray()
	for path: String in paths:
		if not RESOURCE_EXTENSIONS.has(path.get_extension().to_lower()):
			continue
		if is_validated_class(resource_class_of(path)):
			result.append(path)
	return result


## Validates every validatable file of [param paths] and logs the result. Returns how many files were
## validated.
static func validate_paths(paths: PackedStringArray) -> int:
	var count := 0
	for path: String in validatable_paths(paths):
		var resource := ResourceLoader.load(path)
		if resource is TryllWorkflow:
			WorkflowHandler.validate_and_report(resource as TryllWorkflow)
			count += 1
		elif resource is TryllVoiceProfile:
			var profile := resource as TryllVoiceProfile
			VoiceValidator.report(VoiceValidator.validate_voice_profile(profile), VoiceValidator.asset_label(profile))
			count += 1
	return count


## The script class recorded for the resource file [param path]
## ([code]tryll_export_checks.gd resource_script_class_of[/code]: a text resource's header, or the script
## of a binary resource whose native type is a plain [Resource], so meshes and textures are never
## loaded). [code]""[/code] when none.
static func resource_class_of(path: String) -> String:
	return ExportChecks.resource_script_class_of(path)


## True when [param class_name_text] is a validated class or a global script class that extends one.
static func is_validated_class(class_name_text: String) -> bool:
	if class_name_text.is_empty():
		return false
	var current := class_name_text
	var bases := {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		bases[str(entry.get("class", ""))] = str(entry.get("base", ""))
	for _depth in 32:
		if VALIDATED_CLASSES.has(current):
			return true
		if not bases.has(current):
			return false
		current = str(bases[current])
	return false
