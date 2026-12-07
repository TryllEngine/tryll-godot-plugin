# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Fixed look of the Agent Log dock (spec 06 1.9, Unity [code]TryllAgentLogWindow[/code]).
##
## Holds the row tints of the timeline, which are fixed RGBA values in Unity and not theme roles, and the
## column and row sizes of the timeline and the agent list. Every other colour of the Agent Log comes from
## [code]editor/ui/tryll_theme.gd[/code]. Sizes are unscaled pixels; multiply them with
## [code]TryllTheme.px[/code].

## Background of a Sent row.
const SENT_ROW_BG := Color(0.180, 0.280, 0.380, 0.35)
## Background of a Received row.
const RECEIVED_ROW_BG := Color(0.160, 0.160, 0.180, 0.55)
## Background of a System or capture-gap row.
const SYSTEM_ROW_BG := Color(0.130, 0.130, 0.135, 0.65)
## Background of the selected row.
const SELECTED_ROW_BG := Color(0.240, 0.320, 0.420, 0.55)
## The 1 px line above the first row of a turn.
const TURN_SEPARATOR := Color(0.290, 0.306, 0.333, 0.9)

## Height of one timeline row.
const TIMELINE_ROW_HEIGHT := 28.0
## Height of one agent list row (title and status line).
const AGENT_ROW_HEIGHT := 38.0
## Width of the chevron column.
const CHEVRON_COLUMN_WIDTH := 14.0
## Width of the marker column.
const MARKER_COLUMN_WIDTH := 14.0
## Width of the time column ([code]HH:mm:ss.fff[/code]).
const TIMESTAMP_COLUMN_WIDTH := 84.0
## Width of the agent column (All Agents mode).
const AGENT_GUTTER_WIDTH := 108.0
## Indent of the summary of a Received row.
const RECEIVED_INDENT := 8.0
## Font size of the time and agent columns and of the chevron.
const SMALL_FONT_SIZE := 10.0
## Font size of the summary column and the inspector texts.
const SUMMARY_FONT_SIZE := 11.0
## Font size of an agent's status line.
const AGENT_STATUS_FONT_SIZE := 10.0
