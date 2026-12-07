# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Text formats the Dialog Lab shares byte for byte with Unity and Unreal (spec 06 3.7, 3.11).
##
## Everything here is pure and loads headless. It reproduces the .NET invariant-culture formats the
## Unity Lab writes:
## [br]- [method quote]: the shared [code]TryllJsonWriter.Quote[/code] escaping ([code]\" \\ \n \r \t[/code], other
## characters below U+0020 as [code]\u00xx[/code] with lower-case hex, everything else verbatim).
## [br]- [method fixed] and [method num4]: custom formats such as [code]"0.0000"[/code] and [code]"0.####"[/code]
## (15 significant digits first, then rounding half away from zero, as .NET does).
## [br]- [method shortest]: [code]"R"[/code] / [code]double.ToString()[/code], the shortest text that reads back as the same
## double; [method shortest_f32] the same for a 32-bit float; [method g9] the [code]"G9"[/code] format of a float.
## [br]- [method iso_utc] / [method parse_iso_utc]: the round-trip date [code]"o"[/code] of a UTC
## [code]DateTimeOffset[/code] ([code]2026-11-19T10:15:30.1234567+00:00[/code]). Times are whole .NET ticks (100 ns) since the
## Unix epoch, so seven fraction digits survive a round trip.
## [br]- [method try_parse_int], [method try_parse_float], [method try_parse_bool]: the [code]TryParse[/code] rules of .NET.

## .NET ticks (100 ns units) per second.
const TICKS_PER_SECOND := 10000000

static var _float_re: RegEx = null
static var _int_re: RegEx = null
static var _iso_re: RegEx = null


# ---------------------------------------------------------------------------
# JSON string escaping
# ---------------------------------------------------------------------------

## [param text] as a JSON string literal, quotes included, with the escaping of the shared
## [code]TryllJsonWriter.Quote[/code].
static func quote(text: String) -> String:
	return "\"" + escape_inner(text) + "\""


## The escaped body of [method quote], without the surrounding quotes.
static func escape_inner(text: String) -> String:
	var needs := false
	for i in text.length():
		var code := text.unicode_at(i)
		if code < 0x20 or code == 0x22 or code == 0x5C:
			needs = true
			break
	if not needs:
		return text
	var parts := PackedStringArray()
	var start := 0
	for i in text.length():
		var code := text.unicode_at(i)
		var replacement := ""
		match code:
			0x22:
				replacement = "\\\""
			0x5C:
				replacement = "\\\\"
			0x0A:
				replacement = "\\n"
			0x0D:
				replacement = "\\r"
			0x09:
				replacement = "\\t"
			_:
				if code < 0x20:
					replacement = "\\u%04x" % code
		if replacement.is_empty():
			continue
		parts.append(text.substr(start, i - start))
		parts.append(replacement)
		start = i + 1
	parts.append(text.substr(start))
	return "".join(parts)


# ---------------------------------------------------------------------------
# Numbers
# ---------------------------------------------------------------------------

## .NET custom fixed-point format with [param decimals] decimals: [code]fixed(x, 4, false)[/code] is
## [code]"0.0000"[/code], [code]fixed(x, 4, true)[/code] is [code]"0.####"[/code] (trailing zeros and a trailing point dropped).
## The value is first reduced to 15 significant digits, then rounded half away from zero. A result
## that rounds to zero carries no minus sign. NaN and infinities give [code]NaN[/code], [code]Infinity[/code],
## [code]-Infinity[/code].
static func fixed(x: float, decimals: int, trim_zeros: bool = false) -> String:
	if is_nan(x):
		return "NaN"
	if is_inf(x):
		return "Infinity" if x > 0.0 else "-Infinity"
	decimals = maxi(0, decimals)
	var d := _decompose(x, 15)
	var digits: String = d.digits
	var point: int = int(d.exp) + 1 # digits before the decimal point
	var keep := point + decimals # digits kept after rounding
	var int_part := ""
	var frac_part := ""
	if keep < 0:
		int_part = "0"
		frac_part = "0".repeat(decimals)
	else:
		var kept := digits.substr(0, mini(keep, digits.length()))
		if keep < digits.length() and digits.unicode_at(keep) >= 0x35: # '5'
			var rounded := _increment_digits(kept)
			if rounded.length() > kept.length():
				point += 1
				keep += 1
			kept = rounded
		while kept.length() < keep:
			kept += "0"
		if point <= 0:
			int_part = "0"
			frac_part = "0".repeat(-point) + kept
		else:
			int_part = kept.substr(0, point)
			frac_part = kept.substr(point)
		frac_part = frac_part.substr(0, decimals)
		while frac_part.length() < decimals:
			frac_part += "0"
	int_part = int_part.lstrip("0")
	if int_part.is_empty():
		int_part = "0"
	if trim_zeros:
		frac_part = frac_part.rstrip("0")
	var all_zero := int_part == "0" and frac_part.replace("0", "").is_empty()
	var text := int_part
	if not frac_part.is_empty():
		text += "." + frac_part
	if bool(d.neg) and not all_zero:
		text = "-" + text
	return text


## [code]"0.####"[/code]: at most four decimals, no trailing zeros or point. The statistics JSON, the export
## header and the batch summary write numbers this way.
static func num4(x: float) -> String:
	return fixed(x, 4, true)


## [code]"R"[/code] (and plain [code]double.ToString()[/code]): the shortest text that parses back to [param x].
## Scientific notation ([code]1E-05[/code], [code]1.5E+20[/code]) when the decimal exponent is -5 or lower, or
## at least 15, as .NET does.
static func shortest(x: float) -> String:
	if is_nan(x):
		return "NaN"
	if is_inf(x):
		return "Infinity" if x > 0.0 else "-Infinity"
	if x == 0.0:
		return "-0" if _is_negative_zero(x) else "0"
	var sci := String.num_scientific(x)
	var parsed := _parse_decimal_text(sci)
	return _render_general(bool(parsed.neg), String(parsed.digits), int(parsed.exp), 15)


## The shortest text that reads back as the same 32-bit float ([code]float.ToString()[/code] of .NET Core):
## [code]0.7[/code] for the float nearest 0.7. Scientific notation when the exponent is -5 or lower, or at least 7.
static func shortest_f32(x: float) -> String:
	if is_nan(x):
		return "NaN"
	var target := to_f32(x)
	if is_inf(target):
		return "Infinity" if target > 0.0 else "-Infinity"
	if target == 0.0:
		return "-0" if _is_negative_zero(x) else "0"
	for precision in range(1, 10):
		var d := _decompose(target, precision)
		var text := _render_general(bool(d.neg), String(d.digits), int(d.exp), 99)
		if to_f32(text.to_float()) == target:
			return _render_general(bool(d.neg), String(d.digits), int(d.exp), 7)
	var d9 := _decompose(target, 9)
	return _render_general(bool(d9.neg), String(d9.digits), int(d9.exp), 7)


## [code]"G9"[/code] of a 32-bit float (the variant codec's swatch channels): nine significant digits, trailing
## zeros dropped, scientific notation ([code]E-07[/code]) when the exponent is -5 or lower, or at least 9.
static func g9(x: float) -> String:
	var value := to_f32(x)
	if is_nan(value):
		return "NaN"
	if is_inf(value):
		return "Infinity" if value > 0.0 else "-Infinity"
	if value == 0.0:
		return "-0" if _is_negative_zero(x) else "0"
	var d := _decompose(value, 9)
	return _render_general(bool(d.neg), String(d.digits), int(d.exp), 9)


## [param x] rounded to the nearest 32-bit float (as a GDScript float).
static func to_f32(x: float) -> float:
	var packed := PackedFloat32Array([x])
	return packed[0]


## A JSON number as text: integer form when [param x] is whole and below 1e15 in magnitude, else
## [method shortest]. Godot reads every JSON number as a float; this prints it as the server wrote it.
static func number_text(x: float) -> String:
	if not is_nan(x) and not is_inf(x) and x == floorf(x) and absf(x) < 1e15:
		return str(int(x))
	return shortest(x)


# ---------------------------------------------------------------------------
# Parsing (.NET TryParse rules)
# ---------------------------------------------------------------------------

## .NET [code]int.TryParse(text, NumberStyles.Integer, InvariantCulture)[/code]: optional surrounding white
## space, an optional sign, decimal digits, and a value inside the 32-bit range. Returns
## [code]{ok: bool, value: int}[/code].
static func try_parse_int(text: String) -> Dictionary:
	if _int_re == null:
		_int_re = RegEx.new()
		_int_re.compile("(*UCP)^\\s*([+-]?)0*(\\d+)\\s*$")
	var m := _int_re.search(text)
	if m == null:
		return {"ok": false, "value": 0}
	var digits := m.get_string(2)
	if digits.length() > 10:
		return {"ok": false, "value": 0}
	var value := digits.to_int()
	if m.get_string(1) == "-":
		value = -value
	if value < -2147483648 or value > 2147483647:
		return {"ok": false, "value": 0}
	return {"ok": true, "value": value}


## .NET [code]double.TryParse(text, NumberStyles.Float, InvariantCulture)[/code]: optional surrounding white
## space, a sign, digits with an optional decimal point, an optional exponent, or the symbols
## [code]Infinity[/code], [code]-Infinity[/code] and [code]NaN[/code]. Returns [code]{ok: bool, value: float}[/code].
static func try_parse_float(text: String) -> Dictionary:
	if _float_re == null:
		_float_re = RegEx.new()
		_float_re.compile("(*UCP)^\\s*([+-]?)(?:(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?|(infinity|nan))\\s*$")
	var m := _float_re.search(text.to_lower())
	if m == null:
		return {"ok": false, "value": 0.0}
	var negative := m.get_string(1) == "-"
	var symbol := m.get_string(4)
	if symbol == "nan":
		return {"ok": true, "value": NAN}
	if symbol == "infinity":
		return {"ok": true, "value": -INF if negative else INF}
	var body := m.get_string(2) + m.get_string(3)
	var value := body.to_float()
	return {"ok": true, "value": -value if negative else value}


## .NET [code]bool.TryParse[/code]: [code]true[/code] or [code]false[/code] in any letter case, surrounding white space
## ignored. Returns [code]{ok: bool, value: bool}[/code].
static func try_parse_bool(text: String) -> Dictionary:
	var trimmed := text.strip_edges().to_lower()
	if trimmed == "true":
		return {"ok": true, "value": true}
	if trimmed == "false":
		return {"ok": true, "value": false}
	return {"ok": false, "value": false}


# ---------------------------------------------------------------------------
# Dates and ids
# ---------------------------------------------------------------------------

## The current UTC time in .NET ticks since the Unix epoch.
static func now_ticks() -> int:
	return int(roundf(Time.get_unix_time_from_system() * float(TICKS_PER_SECOND)))


## [param ticks] (since the Unix epoch) as the round-trip date of a UTC [code]DateTimeOffset[/code]:
## [code]YYYY-MM-DDTHH:MM:SS.fffffff+00:00[/code] (always seven fraction digits).
static func iso_utc(ticks: int) -> String:
	var fraction := posmod(ticks, TICKS_PER_SECOND)
	@warning_ignore("integer_division")
	var seconds := (ticks - fraction) / TICKS_PER_SECOND
	var dt := Time.get_datetime_dict_from_unix_time(seconds)
	return "%04d-%02d-%02dT%02d:%02d:%02d.%07d+00:00" % [
		int(dt.year), int(dt.month), int(dt.day), int(dt.hour), int(dt.minute), int(dt.second), fraction]


## Parses a round-trip date ([code]2026-11-19T10:15:30.1234567+00:00[/code], also [code]Z[/code], another offset,
## fewer fraction digits or none). A date without an offset is read as UTC. Returns
## [code]{ok: bool, ticks: int}[/code] (ticks since the Unix epoch, UTC).
static func parse_iso_utc(text: String) -> Dictionary:
	if _iso_re == null:
		_iso_re = RegEx.new()
		_iso_re.compile("^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})(?:\\.(\\d{1,7}))?(Z|[+-]\\d{2}:\\d{2})?$")
	var m := _iso_re.search(text.strip_edges())
	if m == null:
		return {"ok": false, "ticks": 0}
	var year := m.get_string(1).to_int()
	var month := m.get_string(2).to_int()
	var day := m.get_string(3).to_int()
	var hour := m.get_string(4).to_int()
	var minute := m.get_string(5).to_int()
	var second := m.get_string(6).to_int()
	if month < 1 or month > 12 or day < 1 or day > _days_in_month(year, month) \
			or hour > 23 or minute > 59 or second > 59:
		return {"ok": false, "ticks": 0}
	var fraction_text := m.get_string(7)
	var fraction := 0
	if not fraction_text.is_empty():
		fraction = (fraction_text + "0000000").substr(0, 7).to_int()
	var unix := Time.get_unix_time_from_datetime_dict({
		"year": year, "month": month, "day": day, "hour": hour, "minute": minute, "second": second,
	})
	var offset_text := m.get_string(8)
	if not offset_text.is_empty() and offset_text != "Z":
		var direction := -1 if offset_text.begins_with("-") else 1
		var offset_minutes := offset_text.substr(1, 2).to_int() * 60 + offset_text.substr(4, 2).to_int()
		unix -= direction * offset_minutes * 60
	return {"ok": true, "ticks": unix * TICKS_PER_SECOND + fraction}


## A new run id: a random GUID in the .NET [code]"N"[/code] form (32 lower-case hex digits, no dashes,
## version 4).
static func new_run_id() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	bytes[6] = (bytes[6] & 0x0F) | 0x40
	bytes[8] = (bytes[8] & 0x3F) | 0x80
	return bytes.hex_encode()


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

# Splits |x| into `sig` significant decimal digits (rounded half away from zero) and the decimal
# exponent of the first digit: x = d.ddd * 10^exp. Accurate to about 15 digits.
static func _decompose(x: float, sig: int) -> Dictionary:
	var neg := x < 0.0 or _is_negative_zero(x)
	var ax := absf(x)
	if ax == 0.0:
		return {"neg": neg, "digits": "0".repeat(sig), "exp": 0}
	var e := floori(log(ax) / log(10.0))
	var n := _scaled_round(ax, sig - 1 - e)
	var low := _pow10_int(sig - 1)
	var high := _pow10_int(sig)
	if n < low:
		e -= 1
		n = _scaled_round(ax, sig - 1 - e)
	elif n >= high:
		e += 1
		n = _scaled_round(ax, sig - 1 - e)
	if n >= high:
		n = low
		e += 1
	var digits := str(n)
	while digits.length() < sig:
		digits = "0" + digits
	return {"neg": neg, "digits": digits, "exp": e}


# round(ax * 10^shift), multiplying by exact powers of ten where possible.
static func _scaled_round(ax: float, shift: int) -> int:
	var scaled := ax
	if shift > 0:
		while shift > 22:
			scaled *= 1e22
			shift -= 22
		scaled *= pow(10.0, shift)
	elif shift < 0:
		var down := -shift
		while down > 22:
			scaled /= 1e22
			down -= 22
		scaled /= pow(10.0, down)
	return int(roundf(scaled))


static func _pow10_int(n: int) -> int:
	var value := 1
	for i in n:
		value *= 10
	return value


# Adds one to a decimal digit string ("199" -> "200", "99" -> "100").
static func _increment_digits(digits: String) -> String:
	if digits.is_empty():
		return "1"
	var chars := digits.to_ascii_buffer()
	var i := chars.size() - 1
	while i >= 0:
		if chars[i] == 0x39: # '9'
			chars[i] = 0x30
			i -= 1
		else:
			chars[i] += 1
			return chars.get_string_from_ascii()
	return "1" + chars.get_string_from_ascii()


# Reads "1.5e-06", "-0.25", "123" into sign, significant digits and the exponent of the first digit.
static func _parse_decimal_text(text: String) -> Dictionary:
	var neg := text.begins_with("-")
	var body := text.trim_prefix("-").trim_prefix("+")
	var exp_part := 0
	var e_at := body.findn("e")
	if e_at >= 0:
		exp_part = body.substr(e_at + 1).to_int()
		body = body.substr(0, e_at)
	var point := body.find(".")
	var int_digits := body if point < 0 else body.substr(0, point)
	var frac_digits := "" if point < 0 else body.substr(point + 1)
	var all_digits := int_digits + frac_digits
	var lead := 0
	while lead < all_digits.length() and all_digits[lead] == "0":
		lead += 1
	var digits := all_digits.substr(lead).rstrip("0")
	if digits.is_empty():
		return {"neg": neg, "digits": "0", "exp": 0}
	var exponent := int_digits.length() - 1 - lead + exp_part
	return {"neg": neg, "digits": digits, "exp": exponent}


# .NET "G"-style rendering of significant digits: fixed notation for exponents in [-4, sci_from),
# scientific (d.dddE+XX, at least two exponent digits) otherwise. Trailing zeros are dropped.
static func _render_general(neg: bool, digits: String, exponent: int, sci_from: int) -> String:
	var trimmed := digits.rstrip("0")
	if trimmed.is_empty():
		trimmed = "0"
	var text := ""
	if exponent < -4 or exponent >= sci_from:
		text = trimmed.substr(0, 1)
		if trimmed.length() > 1:
			text += "." + trimmed.substr(1)
		text += "E" + ("-" if exponent < 0 else "+") + "%02d" % absi(exponent)
	elif exponent < 0:
		text = "0." + "0".repeat(-exponent - 1) + trimmed
	else:
		if trimmed.length() <= exponent + 1:
			text = trimmed + "0".repeat(exponent + 1 - trimmed.length())
		else:
			text = trimmed.substr(0, exponent + 1) + "." + trimmed.substr(exponent + 1)
	return "-" + text if neg else text


static func _is_negative_zero(x: float) -> bool:
	return x == 0.0 and 1.0 / x < 0.0


static func _days_in_month(year: int, month: int) -> int:
	match month:
		2:
			var leap := (year % 4 == 0 and year % 100 != 0) or year % 400 == 0
			return 29 if leap else 28
		4, 6, 9, 11:
			return 30
	return 31
