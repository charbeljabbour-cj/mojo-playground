"""Reusable UTF-8 form decoding, validation, and HTML/JSON escaping."""

from std.collections import Dict


def url_encode(text: String) -> String:
    var result = String()
    var hex_digits = "0123456789ABCDEF"
    for byte in text.as_bytes():
        var n = Int(byte)
        if (
            (65 <= n <= 90)
            or (97 <= n <= 122)
            or (48 <= n <= 57)
            or n in (45, 46, 95, 126)
        ):
            result += String(
                unsafe_from_utf8=Span[UInt8](List[UInt8](length=1, fill=byte))
            )
        else:
            result += (
                "%"
                + String(hex_digits[byte=n // 16])
                + String(hex_digits[byte=n % 16])
            )
    return result


def hex_value(byte: UInt8) raises -> Int:
    var n = Int(byte)
    if 48 <= n <= 57:
        return n - 48
    if 65 <= n <= 70:
        return n - 55
    if 97 <= n <= 102:
        return n - 87
    raise Error("Invalid percent encoding")


def url_decode(text: String) raises -> String:
    var bytes = text.as_bytes()
    var result = List[UInt8]()
    var i = 0
    while i < len(bytes):
        if bytes[i] == 37:
            if i + 2 >= len(bytes):
                raise Error("Incomplete percent encoding")
            result.append(
                UInt8(hex_value(bytes[i + 1]) * 16 + hex_value(bytes[i + 2]))
            )
            i += 3
        else:
            result.append(32 if bytes[i] == 43 else bytes[i])
            i += 1
    var decoded = String(from_utf8=result)
    if 0 in decoded.as_bytes():
        raise Error("NUL bytes are not allowed")
    return decoded


def parse_fields(text: String) raises -> Dict[String, String]:
    var result = Dict[String, String]()
    for item in text.split("&"):
        var item_text = String(item)
        var pair = item_text.split("=", 1)
        var name = url_decode(String(pair[0]))
        if name == "":
            continue
        if name in result:
            raise Error("Duplicate form field")
        result[name] = (
            url_decode(String(pair[1])) if len(pair) == 2 else String()
        )
    return result^


def field(
    fields: Dict[String, String], name: String, default: String = ""
) raises -> String:
    if name in fields:
        return fields[name]
    return default


def required(
    fields: Dict[String, String], name: String, limit: Int
) raises -> String:
    var value = String(field(fields, name).strip())
    if value == "" or value.byte_length() > limit:
        raise Error("Missing or oversized field: ", name)
    return value


def choice(value: String, allowed: String) raises -> String:
    for item in allowed.split("|"):
        if value == item:
            return value
    raise Error("Invalid selection")


def html_escape(text: String) -> String:
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
        .replace("'", "&#39;")
    )


def json_string(text: String) -> String:
    var result = text.replace("\\", "\\\\").replace('"', '\\"')
    for i in range(1, 32):
        var control = String(
            unsafe_from_utf8=Span[UInt8](List[UInt8](length=1, fill=UInt8(i)))
        )
        var digits = "0123456789abcdef"
        result = result.replace(
            control,
            "\\u00"
            + String(digits[byte=i // 16])
            + String(digits[byte=i % 16]),
        )
    return '"' + result + '"'


def render_template(
    template: String, values: Dict[String, String]
) raises -> String:
    """Expand only markers in the original trusted template, never in values."""
    var result = String()
    var cursor = 0
    while True:
        var start = template.find("{{", cursor).or_else(-1)
        if start < 0:
            return result + String(template[byte=cursor:])
        var end = template.find("}}", start + 2).or_else(-1)
        if end < 0:
            raise Error("Unclosed template marker")
        var name = String(template[byte = start + 2 : end])
        result += String(template[byte=cursor:start]) + values[name]
        cursor = end + 2
