# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllDocs
extends RefCounted
## Links to the Tryll documentation site.
##
## The site serves only versioned paths, so every link is built under the base URL that codegen pins to the
## repo [code]VERSION[/code] ([code]TryllNative.get_docs_base_url()[/code], for example
## [code]https://docs.tryllengine.com/v0.11/vX.Y/[/code]). The constants are page paths relative to that base;
## [method url] joins them: [code]TryllDocs.url(TryllDocs.TRYLL_CLIENT)[/code].

## Base used when the native library reports no docs base (a build without generated sources).
const FALLBACK_BASE_URL := "https://docs.tryllengine.com/v0.11/"

## The [code]TryllClient[/code] autoload ([code]TryllClientNode[/code]).
const TRYLL_CLIENT := "reference/client-api/godot/tryll-client.html"
## The [code]TryllAgent[/code] node.
const TRYLL_AGENT := "reference/client-api/godot/tryll-agent.html"
## The [code]TryllVoiceInput[/code] node.
const TRYLL_VOICE_INPUT := "reference/client-api/godot/tryll-voice-input.html"
## The [code]TryllWorkflow[/code] resource.
const TRYLL_WORKFLOW := "reference/client-api/godot/tryll-workflow.html"
## The [code]TryllVoiceProfile[/code] resource.
const TRYLL_VOICE_PROFILE := "reference/client-api/godot/tryll-voice-profile.html"
## The [code]tryll/[/code] project settings ([code]TryllSettings[/code]).
const TRYLL_SETTINGS := "reference/client-api/godot/tryll-settings.html"
## How to use voice input.
const USE_VOICE_INPUT := "how-to/use-voice-input.html"
## First inference in Godot.
const GETTING_STARTED := "getting-started/first-inference-godot.html"
## What telemetry the server sends.
const TELEMETRY := "reference/telemetry.html"
## How to report a bug.
const REPORT_A_BUG := "how-to/report-a-bug.html"
## The Tryll Engine licence.
const LICENCE := "reference/legal/licence.html"


## The versioned docs root, ending with [code]/[/code].
static func base_url() -> String:
	var base := TryllNative.get_docs_base_url()
	if base.is_empty():
		base = FALLBACK_BASE_URL
	if not base.ends_with("/"):
		base += "/"
	return base


## Absolute URL of [param page] (one of the page constants, or any path relative to the docs root).
static func url(page: String) -> String:
	return base_url() + page.trim_prefix("/")
