# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends SceneTree
## CI smoke entry for a released addon: downloads the pinned server, verifies and installs it, and exits 0.
##
## Port of Unity's [code]TryllInstallSmoke[/code] (spec 04 24.6). Run it headless in a fresh project that holds
## the released addon:
## [codeblock]
## godot --headless --path <project> --import   # run twice; ignore the first exit code (spec 08: registers the GDExtension and builds the global script class cache)
## godot --headless --path <project> -s addons/tryll/editor/install/tryll_install_smoke.gd
## [/codeblock]
## Without the import the script fails to parse (global class_name scripts such as [code]TryllServerCache[/code]
## are unknown) and Godot exits without any of the codes below. Run the second command
## with [code]TRYLL_SERVER_BASE_URL[/code] pointing at the server zips (a local web server) and
## [code]TRYLL_SERVER_CACHE[/code] at a scratch folder. Env [code]TRYLL_SMOKE_VARIANT[/code] picks the variant
## (default [code]lite[/code]). Env [code]TRYLL_SMOKE_EXPECT_TYPES[/code] ([code];[/code]-separated) fails the run
## when a type is missing: a native or extension class ([code]ClassDB.class_exists[/code]), a global script class
## ([code]class_name[/code]) or a resource path ([code]ResourceLoader.exists[/code]). Not used by the editor UI.
## [br][br]
## Exit codes: 0 installed; 2 the addon has no server pin; 3 the download timed out (30 min); 4 the install failed
## ([code]<code>: <message>[/code]); 5 the server is not in the cache afterwards; 6 an expected type is missing.
## Failures are logged as [code][TryllInstallSmoke] FAILED (<code>): <reason>[/code], success as
## [code][TryllInstallSmoke] OK: <variant> <version> installed in <dir> (<bytes> bytes, <s> s)[/code].
## [br][br]
## The steps are [method run_smoke] (static, so the unit tests drive it through the installer's transport seam
## without quitting); [method _initialize] runs it and quits with its code. A download needs the network: with
## [code]TRYLL_GODOT_NO_NETWORK=1[/code] it fails with exit 4.

const Installer := preload("res://addons/tryll/editor/install/tryll_server_installer.gd")
const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")

## Log prefix.
const PREFIX := "[TryllInstallSmoke] "
## Env: variant to install.
const VARIANT_ENV := "TRYLL_SMOKE_VARIANT"
## Env: [code];[/code]-separated types that must exist.
const EXPECT_TYPES_ENV := "TRYLL_SMOKE_EXPECT_TYPES"
## Exit code: installed.
const EXIT_OK := 0
## Exit code: no server pin.
const EXIT_NO_PIN := 2
## Exit code: the download timed out.
const EXIT_TIMEOUT := 3
## Exit code: the install failed.
const EXIT_INSTALL_FAILED := 4
## Exit code: the server is not in the cache after the install.
const EXIT_NOT_IN_CACHE := 5
## Exit code: an expected type is missing.
const EXIT_TYPE_MISSING := 6
## Download timeout, in seconds (Unity: 30 minutes).
const DEFAULT_TIMEOUT_SEC := 1800.0

## Test seam: the download timeout in seconds; 0 or less uses [constant DEFAULT_TIMEOUT_SEC].
static var timeout_override_sec: float = 0.0


func _initialize() -> void:
	_main()


func _main() -> void:
	# The root window enters the tree only after _initialize returns; the installer's HTTPRequest needs it there.
	await process_frame
	var outcome: Dictionary = await run_smoke(root)
	quit(int(outcome["code"]))


## Runs the smoke steps with requests under [param request_host]. Awaitable. Returns
## [code]{code: int, message: String, result}[/code] ([code]result[/code] is the installer's Result, or null) and
## logs the outcome; it does not quit.
static func run_smoke(request_host: Node) -> Dictionary:
	for raw: String in OS.get_environment(EXPECT_TYPES_ENV).split(";", false):
		var type_name := raw.strip_edges()
		if type_name.is_empty():
			continue
		if not has_type(type_name):
			return _fail(EXIT_TYPE_MISSING, "type %s was not compiled" % type_name)
		print(PREFIX + "compiled: " + type_name)

	var pin := ServerPin.load_for_package() as ServerPin
	if pin == null:
		return _fail(EXIT_NO_PIN, "the package has no server pin (editor/install/TryllServerPin.json)")
	var variant := OS.get_environment(VARIANT_ENV)
	if variant.is_empty():
		variant = TryllServerCache.LITE_VARIANT

	var installer := Installer.new()
	installer.host = request_host
	var box := {"done": false, "result": null}
	_download(installer, pin, variant, box)
	var timeout_sec := timeout_override_sec if timeout_override_sec > 0.0 else DEFAULT_TIMEOUT_SEC
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	var tree := Engine.get_main_loop() as SceneTree
	while not bool(box["done"]):
		if Time.get_ticks_msec() >= deadline or tree == null:
			installer.cancel()
			return _fail(EXIT_TIMEOUT, "timed out")
		await tree.process_frame
	var result := box["result"] as Installer.Result
	if result == null or not result.ok:
		var code_text := result.code if result != null else Installer.CODE_EXTRACT_FAILED
		var message := result.message if result != null else "the installer returned no result"
		var failed := _fail(EXIT_INSTALL_FAILED, "%s: %s" % [code_text, message])
		failed["result"] = result
		return failed
	var installed := TryllServerCache.find_installed_with_variant(pin.version)
	var dir := str(installed["dir"])
	if dir.is_empty() or str(installed["variant"]) != variant:
		var missing := _fail(EXIT_NOT_IN_CACHE, "the %s server is not in the cache after install" % variant)
		missing["result"] = result
		return missing
	var message := "OK: %s %s installed in %s (%d bytes, %.1f s)" % [variant, pin.version, dir, result.bytes,
		result.seconds]
	print(PREFIX + message)
	return {"code": EXIT_OK, "message": message, "result": result}


## True when [param type_name] names a native or extension class, a global script class or an existing resource.
static func has_type(type_name: String) -> bool:
	if ClassDB.class_exists(type_name):
		return true
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if str(entry.get("class", "")) == type_name:
			return true
	return type_name.contains("://") and ResourceLoader.exists(type_name)


static func _download(installer: Installer, pin: ServerPin, variant: String, box: Dictionary) -> void:
	box["result"] = await installer.download(pin, variant)
	box["done"] = true


static func _fail(code: int, reason: String) -> Dictionary:
	push_error(PREFIX + "FAILED (%d): %s" % [code, reason])
	return {"code": code, "message": reason, "result": null}
