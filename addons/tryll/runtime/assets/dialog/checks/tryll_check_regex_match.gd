# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_dialog_script.svg")
class_name TryllCheckRegexMatch
extends TryllDialogCheck
## The answer matches a regular expression.
##
## Type id [code]regex_match[/code]. Menu path Regex/Match. The pattern uses the .NET regex syntax that the Unity and Unreal
## Dialog Labs share, so one script gives the same verdict in every engine.

## Regular expression the answer must match.
@export var pattern: String = ""


func get_type_id() -> String:
	return TYPE_REGEX_MATCH
