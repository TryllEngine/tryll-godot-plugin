# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Shared look of the Tryll inspector widgets (spec 04 section 7 intro, 7.7, 7.8, 7.9).
##
## The fixed inspector colours of Unity's drawers live here: the invalid-row tint, the model and
## schema badge colours and the translation underline. Everything else comes from
## [code]editor/ui/tryll_theme.gd[/code]. Sizes are unscaled pixels; [method px] multiplies by the
## editor scale.
## [br][br]
## A badge is a fixed-width label right of a picker: fill = badge colour at alpha 0.22, centred
## small text in the badge colour.

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")

## Tint drawn behind a row whose value is invalid (stale exit, missing slot, bad path).
const INVALID_TINT := Color(1.0, 0.35, 0.35, 0.4)
## Badge colour: Production model, schema in the catalog.
const BADGE_PRODUCTION := Color(0.30, 0.78, 0.45)
## Badge colour: Experimental model.
const BADGE_EXPERIMENTAL := Color(0.95, 0.70, 0.25)
## Badge colour: model or schema not registered.
const BADGE_UNREGISTERED := Color(0.55, 0.55, 0.58)
## Underline of a file path that links a translation inside [code]loc/<lang>/[/code] directly.
const LOCALE_PINNED_UNDERLINE := Color(0.95, 0.70, 0.25, 0.9)
## Alpha of a badge fill.
const BADGE_FILL_ALPHA := 0.22
## Badge width, unscaled pixels.
const BADGE_WIDTH := 92.0
## Gap between a picker and its badge, unscaled pixels.
const BADGE_GAP := 4.0
## Badge text size, unscaled pixels (Unity's mini label).
const BADGE_FONT_SIZE := 10.0
## Width of the file picker's browse button, unscaled pixels.
const BROWSE_WIDTH := 28.0
## Gap between the path field and the browse button, unscaled pixels.
const BROWSE_GAP := 2.0
## Height of the translation underline, unscaled pixels.
const UNDERLINE_HEIGHT := 2.0
## Width of the optional-value check box, unscaled pixels.
const OPTIONAL_TOGGLE_WIDTH := 18.0

## Tier label of a Production model.
const TIER_PRODUCTION := "Production"
## Tier label of an Experimental model.
const TIER_EXPERIMENTAL := "Experimental"
## Tier label of a model or schema that is not registered.
const TIER_UNREGISTERED := "Unregistered"
## Badge label of a schema that is in the bundled catalog.
const TIER_CATALOG := "Catalog"


## [param value] unscaled pixels in screen pixels.
static func px(value: float) -> float:
	return TryllTheme.px(value)


## [param value] unscaled pixels in whole screen pixels.
static func pxi(value: float) -> int:
	return TryllTheme.pxi(value)


## Badge colour of a tier label ([constant TIER_PRODUCTION], [constant TIER_CATALOG],
## [constant TIER_EXPERIMENTAL], anything else = unregistered).
static func badge_color(tier: String) -> Color:
	match tier:
		TIER_PRODUCTION, TIER_CATALOG:
			return BADGE_PRODUCTION
		TIER_EXPERIMENTAL:
			return BADGE_EXPERIMENTAL
	return BADGE_UNREGISTERED


## A new badge label: [constant BADGE_WIDTH] wide, hidden until [method set_badge] gives it text.
static func make_badge() -> Label:
	var badge := Label.new()
	badge.name = "TryllBadge"
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.custom_minimum_size = Vector2(px(BADGE_WIDTH), 0.0)
	badge.size_flags_horizontal = Control.SIZE_SHRINK_END
	badge.size_flags_vertical = Control.SIZE_FILL
	badge.clip_text = true
	badge.visible = false
	return badge


## Shows [param tier] on [param badge] in its colour, or hides the badge for an empty tier.
static func set_badge(badge: Label, tier: String) -> void:
	if badge == null:
		return
	if tier.is_empty():
		badge.text = ""
		badge.visible = false
		return
	var color := badge_color(tier)
	badge.text = tier
	badge.tooltip_text = tier
	TryllTheme.style_label(badge, color, BADGE_FONT_SIZE)
	badge.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(Color(color, BADGE_FILL_ALPHA), 2.0))
	badge.visible = true


## A warning box for the row below a picker (language warning, schema note): hidden until
## [code]bind(text, severity)[/code] is called on it.
static func make_warning_box() -> Control:
	var box: Control = Banner.new()
	box.name = "TryllWarningBox"
	return box
