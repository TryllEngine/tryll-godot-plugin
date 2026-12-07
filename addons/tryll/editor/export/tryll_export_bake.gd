# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Bakes the derived files of the storage root before an export (Unity [code]TryllDerivedFileBake[/code],
## spec 04 19.2), and runs the server's command-line tools for the export.
##
## The bake runs the editor's server once with the editor's own launch arguments
## ([method TryllServerLauncher.build_launch_arguments] with port 0) plus [code]--bake[/code]. It writes each
## knowledge base's [code].usearch[/code], [code].bm25[/code] and [code].bake.json[/code] and each speech model's
## [code]bpe.vocab[/code] into the storage root: a packaged (Client Prod) server can only load them, so any
## bake failure stops the export.
## [br][br]
## The export callbacks are synchronous, so every run here blocks: [method run_tool] uses [method OS.execute]
## with stdout and stderr captured and no console window. [method OS.execute] has no working-directory and no
## environment parameter. The server reads [code]data/server-config.json[/code] relative to its working
## directory, so a tool runs through [code]cmd.exe /d /s /c "cd /d "<exe dir>" && "<exe>" "<arg>" ..."[/code]
## ([method shell_arguments]). cmd parses that line itself, so every part is quoted ([method shell_quote]): inside
## quotes [code]& | < > ^ ( )[/code] are plain characters, and the program still reads each argument back unchanged
## (spec 01 15.3). A part that contains a double quote or a line break cannot be passed safely and is refused
## ([method run_tool]). cmd still expands [code]%NAME%[/code] when NAME is a defined environment variable, even inside
## quotes. The Lingotion licence key reaches the bake through [method OS.set_environment]; the previous value is
## put back right after the run.

const ExportInputs := preload("res://addons/tryll/editor/export/tryll_export_inputs.gd")
const ExportReport := preload("res://addons/tryll/editor/export/tryll_export_report.gd")

## The flag that turns a server launch into a bake run.
const BAKE_FLAG := "--bake"
## Shell that sets the working directory of a tool run.
const SHELL := "cmd.exe"
## Progress caption of the bake (Unity shows it in a progress bar).
const PROGRESS_CAPTION := "Baking knowledge base indexes…"


## Quotes one Windows command-line argument (spec 01 15.3): an empty one becomes [code]""[/code]; one
## without space, tab or quote stays as it is; any other is wrapped in quotes with [code]"[/code] escaped as
## [code]\"[/code], and backslashes directly before an escaped quote or the closing quote are doubled, so the
## program reads the argument back unchanged.
static func quote_argument(arg: String) -> String:
	if arg.is_empty():
		return "\"\""
	if not (arg.contains(" ") or arg.contains("\t") or arg.contains("\"")):
		return arg
	return _quoted(arg)


## [param arg] always wrapped in quotes, by the rule of [method quote_argument] (backslashes before the closing
## quote doubled), for a command line that cmd parses: inside the quotes cmd takes its metacharacters literally.
## Callers refuse an [param arg] with a double quote first ([method unsafe_shell_part]).
static func shell_quote(arg: String) -> String:
	return _quoted(arg)


## The first of [param exe] and [param args] that cannot be passed through cmd: it holds a double quote, which
## would end cmd's quoting, or a line break, which would end the command. [code]null[/code] when all can.
static func unsafe_shell_part(exe: String, args: PackedStringArray) -> Variant:
	var parts := PackedStringArray([exe])
	parts.append_array(args)
	for part: String in parts:
		if part.contains("\"") or part.contains("\n") or part.contains("\r"):
			return part
	return null


static func _quoted(arg: String) -> String:
	var result := "\""
	var backslashes := 0
	for i in arg.length():
		var c := arg[i]
		if c == "\\":
			backslashes += 1
			continue
		if c == "\"":
			result += "\\".repeat(backslashes * 2 + 1) + "\""
		else:
			result += "\\".repeat(backslashes) + c
		backslashes = 0
	result += "\\".repeat(backslashes * 2) + "\""
	return result


## The command line of [param exe] with [param args]: every part quoted with [method quote_argument],
## separated by single spaces. The exe path uses Windows separators.
static func command_line(exe: String, args: PackedStringArray) -> String:
	var parts := PackedStringArray([quote_argument(exe.replace("/", "\\"))])
	for arg: String in args:
		parts.append(quote_argument(arg))
	return " ".join(parts)


## The arguments of [constant SHELL] that run [param exe] with [param args] in the exe's own folder:
## [code]/d /s /c "cd /d "<exe dir>" && "<exe>" "<arg>" ..."[/code], every part quoted with [method shell_quote]
## so cmd treats [code]& | < > ^[/code] in a path or an argument as plain characters. The shell strips the outer
## quotes ([code]/s[/code]) and runs the rest. Parts with a double quote or a line break must be refused first
## ([method unsafe_shell_part]).
static func shell_arguments(exe: String, args: PackedStringArray) -> PackedStringArray:
	var native_exe := exe.replace("/", "\\")
	var parts := PackedStringArray([shell_quote(native_exe)])
	for arg: String in args:
		parts.append(shell_quote(arg))
	var command := "cd /d %s && %s" % [shell_quote(native_exe.get_base_dir()), " ".join(parts)]
	return PackedStringArray(["/d", "/s", "/c", command])


## Runs [param exe] with [param args] in the exe's folder, blocking until it exits, and returns
## [code]{exit_code: int, output: String}[/code] (stdout and stderr together, line ends normalised to
## [code]\n[/code]). [param environment] maps variable names to values for this run only: a non-empty value
## is set, an empty one is removed; afterwards every listed variable gets its previous value back (or is
## removed again when it had none). [code]exit_code[/code] is -1 when the shell could not be started, or when the
## exe path or an argument holds a double quote or a line break ([method unsafe_shell_part]): nothing runs then
## and [code]output[/code] says why.
static func run_tool(exe: String, args: PackedStringArray, environment: Dictionary = {}) -> Dictionary:
	var unsafe: Variant = unsafe_shell_part(exe, args)
	if unsafe != null:
		return {"exit_code": -1, "output": ("[Tryll] Cannot run '%s': the value '%s' contains a double quote or a " +
			"line break, which cannot be passed through cmd.exe.") % [exe, str(unsafe).c_escape()]}
	var saved := {}
	for name: String in environment:
		saved[name] = OS.get_environment(name) if OS.has_environment(name) else null
		var value := str(environment[name])
		if value.is_empty():
			OS.unset_environment(name)
		else:
			OS.set_environment(name, value)
	var output: Array = []
	var exit_code := OS.execute(SHELL, shell_arguments(exe, args), output, true, false)
	for name: String in saved:
		var previous: Variant = saved[name]
		if previous == null:
			OS.unset_environment(name)
		else:
			OS.set_environment(name, str(previous))
	var text := ""
	for chunk: Variant in output:
		text += str(chunk)
	return {"exit_code": exit_code, "output": text.replace("\r\n", "\n").replace("\r", "\n")}


## The bake arguments for [param launch_inputs]: the editor launch arguments on port 0 plus
## [constant BAKE_FLAG].
static func bake_arguments(launch_inputs: TryllLaunchInputs) -> PackedStringArray:
	var args := TryllServerLauncher.build_launch_arguments(0, launch_inputs)
	args.append(BAKE_FLAG)
	return args


## Saves the project id when it is missing (editor only, as before every editor launch) and builds
## [code]inputs.bake_arguments[/code] from the project's launch inputs.
static func prepare(inputs: ExportInputs) -> void:
	TryllSettings.ensure_saved_project_id()
	inputs.bake_arguments = bake_arguments(inputs.launch_inputs())


## Runs the bake with [code]inputs.server_exe[/code] and [code]inputs.bake_arguments[/code]. Returns the error that
## stops the export, or [code]""[/code]. A missing server stops the export only when
## [code]inputs.auto_launch[/code] is on; otherwise it is a warning and nothing is baked. The Lingotion licence
## key is passed as [code]TRYLL_LINGOTION_LICENSE_KEY[/code] (removed for the run when there is none).
static func bake(inputs: ExportInputs, report: ExportReport) -> String:
	var exe: String = inputs.server_exe
	if exe.is_empty() or not FileAccess.file_exists(exe):
		var missing := "[Tryll] Cannot bake knowledge base indexes: no server at '%s'." % exe
		if inputs.auto_launch:
			return missing
		report.warning(missing)
		return ""
	report.progress(PROGRESS_CAPTION)
	var key: String = inputs.lingotion_licence_key
	var result := run_tool(exe, inputs.bake_arguments, {TryllServerLauncher.LINGOTION_LICENCE_KEY_ENV: key})
	var exit_code: int = result["exit_code"]
	var output: String = result["output"]
	if exit_code != 0:
		return ("[Tryll] Baking knowledge base indexes and speech vocabularies failed (exit code %d). " +
			"A packaged game cannot build them, so the build stops.\n%s") % [exit_code, output]
	report.info("[Tryll] Baked derived files for the build:\n%s" % output)
	return ""
