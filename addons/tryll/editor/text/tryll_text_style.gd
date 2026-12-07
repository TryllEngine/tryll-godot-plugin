# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Fixed look of the Tryll text tools (spec 04 7.10, Unity [code]TryllLocalizableDrawer[/code]).
##
## Holds the one colour of Unity's localizable drawer that is not a theme role: the colour of the
## [code]{{…}}[/code] spans in a text preview ([code]#c586c0[/code]). Every other colour of the text
## tools comes from [code]editor/ui/tryll_theme.gd[/code]. Sizes are unscaled pixels; multiply them
## with [code]TryllTheme.px[/code].

## Colour of a [code]{{…}}[/code] span in a text preview (Unity [code]#c586c0[/code]).
const MUSTACHE := Color(0.772549, 0.52549, 0.752941)
## Height of one text line, unscaled pixels (the theme's line height).
const LINE_HEIGHT := 17.0
## Indent of the content block under the field name, unscaled pixels.
const CONTENT_INDENT := 12.0
## Size of the square "edit in a window" button, unscaled pixels.
const OPEN_WINDOW_SIZE := 20.0
## Heading size of the Text Edit window, unscaled pixels.
const HEADING_SIZE := 14.0
