# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The server the editor would start, read from its own files.
##
## Port of Unity's [code]TryllServerInfo[/code] (spec 04 24.3, spec 05 5.4). A release zip carries
## [code]manifest.json[/code] (version, protocol, variant, GPU backends); a local build carries
## [code]tryll-build.json[/code] (version, build config). [method read] merges both, the first non-empty value
## winning, so the Help & Community window never needs editing for a release.
## [br][br]
## [method for_editor] follows the editor's server folder rule ([code]TryllServerLauncher[/code]): the addon's own
## [code].Server/[/code] layout ([constant SourceKind.BUNDLED]), else the per-user install for
## [code]TryllVersion.VERSION[/code] ([constant SourceKind.INSTALLED]; the variant comes from the cache folder when
## the manifests name none), else [constant SourceKind.MISSING]. No editor classes.

## Where the server comes from.
enum SourceKind {
	## No server folder was found.
	MISSING = 0,
	## The addon's own [code].Server/[/code] folder (development links, partner archives).
	BUNDLED = 1,
	## The per-user download ([code]TryllServerCache[/code]).
	INSTALLED = 2,
}

## Manifest of a release zip.
const RELEASE_MANIFEST_NAME := "manifest.json"
## Manifest of a local server build.
const BUILD_MANIFEST_NAME := "tryll-build.json"
## Separator of [method describe] and [method details].
const SEPARATOR := " · "

## Where this server comes from ([enum SourceKind]).
var source: int = SourceKind.MISSING
## Server version from the manifests, or [code]""[/code].
var version: String = ""
## Source commit from the manifests, or [code]""[/code].
var commit: String = ""
## Variant ([code]full[/code], [code]lite[/code]), or [code]""[/code].
var variant: String = ""
## Build configuration of a local build ([code]Debug[/code], [code]Release[/code]), or [code]""[/code].
var build_config: String = ""
## Wire protocol version a release manifest records; 0 when unknown (local builds do not record it).
var protocol_version: int = 0
## GPU backends of a release build ([code]cuda[/code], [code]vulkan[/code], [code]cpu[/code]), as written.
var gpu_backends: PackedStringArray = PackedStringArray()


## The server [code]TryllServerLauncher.editor_server_dir()[/code] would start.
static func for_editor() -> RefCounted:
	if TryllServerLauncher.editor_has_bundled_server():
		return read(TryllServerLauncher.editor_server_dir(), SourceKind.BUNDLED)
	var installed := TryllServerCache.find_installed_with_variant(TryllVersion.VERSION)
	var dir := str(installed["dir"])
	if dir.is_empty():
		return _make(SourceKind.MISSING)
	var info = read(dir, SourceKind.INSTALLED)
	if str(info.variant).is_empty():
		info.variant = str(installed["variant"])
	return info


## Reads [constant RELEASE_MANIFEST_NAME] then [constant BUILD_MANIFEST_NAME] in [param dir]; a missing or broken
## file is skipped (it only hides detail, the server may still run). An empty [param dir] gives an empty info.
static func read(dir: String, source_kind: int) -> RefCounted:
	var info = _make(source_kind)
	if dir.is_empty():
		return info
	for file_name: String in [RELEASE_MANIFEST_NAME, BUILD_MANIFEST_NAME]:
		var path := dir.path_join(file_name)
		if not FileAccess.file_exists(path):
			continue
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(path)) != OK:
			continue
		if json.data is Dictionary:
			info._merge(json.data)
	return info


## Technical values only, joined with [code] · [/code] ([code]0.9.0 · lite · Vulkan[/code]); [code]""[/code] when
## nothing is known. The sentences around it come from the editor UI contract.
func describe() -> String:
	var shown_details := details()
	if version.is_empty():
		return shown_details
	return version if shown_details.is_empty() else version + SEPARATOR + shown_details


## Like [method describe] without the version: variant, build config and backend names ([code]lite · Vulkan[/code]).
func details() -> String:
	var parts := PackedStringArray()
	if not variant.is_empty():
		parts.append(variant)
	if not build_config.is_empty():
		parts.append(build_config)
	for backend: String in gpu_backends:
		if not backend.is_empty():
			parts.append(backend_name(backend))
	return SEPARATOR.join(parts)


## Display name of a GPU backend: [code]cuda[/code] -> [code]CUDA[/code], [code]cpu[/code] -> [code]CPU[/code],
## [code]vulkan[/code] -> [code]Vulkan[/code] (any case); other names unchanged.
static func backend_name(backend: String) -> String:
	match backend.to_lower():
		"cuda":
			return "CUDA"
		"cpu":
			return "CPU"
		"vulkan":
			return "Vulkan"
	return backend


static func _make(source_kind: int) -> RefCounted:
	var script := load("res://addons/tryll/editor/install/tryll_server_info.gd") as Script
	var info = script.new()
	info.source = source_kind
	return info


# Fills the fields that are still unknown from one manifest (first non-empty value wins).
func _merge(m: Dictionary) -> void:
	if version.is_empty():
		version = _text(m, "version")
	if commit.is_empty():
		commit = _text(m, "commit")
	if variant.is_empty():
		variant = _text(m, "variant")
	if build_config.is_empty():
		build_config = _text(m, "build_config")
	if protocol_version == 0:
		var value: Variant = m.get("protocol_version")
		if value is float or value is int:
			protocol_version = int(value)
	if gpu_backends.is_empty():
		var backends: Variant = m.get("gpu_backends")
		if backends is Array:
			for backend: Variant in backends:
				gpu_backends.append(backend if backend is String else "")


static func _text(m: Dictionary, key: String) -> String:
	var value: Variant = m.get(key)
	return value if value is String else ""
