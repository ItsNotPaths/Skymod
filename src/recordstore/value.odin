package recordstore

import "core:slice"
import "core:strconv"
import "core:strings"

// Levels of nesting in one line. The record object is level 1, and its field values are level 2.
MAX_DEPTH :: 4
FIELD_DEPTH :: 2

KV :: struct {
	key: string,
	val: Value,
}

// A Ref is a string that is also a valid ID. Arrays and objects hold a vector as a plain array.
Value :: union {
	bool,
	i64,
	f64,
	string,
	[2]f32,
	[3]f32,
	[4]f32,
	[]Value,
	[]KV,
}

as_bool :: proc(v: Value) -> (x: bool, ok: bool) #optional_ok {return v.(bool)}
as_int :: proc(v: Value) -> (x: i64, ok: bool) #optional_ok {return v.(i64)}
as_string :: proc(v: Value) -> (x: string, ok: bool) #optional_ok {return v.(string)}
as_vec2 :: proc(v: Value) -> (x: [2]f32, ok: bool) #optional_ok {return v.([2]f32)}
as_vec3 :: proc(v: Value) -> (x: [3]f32, ok: bool) #optional_ok {return v.([3]f32)}
as_vec4 :: proc(v: Value) -> (x: [4]f32, ok: bool) #optional_ok {return v.([4]f32)}
as_array :: proc(v: Value) -> (x: []Value, ok: bool) #optional_ok {return v.([]Value)}
as_object :: proc(v: Value) -> (x: []KV, ok: bool) #optional_ok {return v.([]KV)}

// Also accepts an int, because arrays can mix `1` and `1.5`.
as_float :: proc(v: Value) -> (x: f64, ok: bool) #optional_ok {
	if i, is_int := v.(i64); is_int {
		return f64(i), true
	}
	return v.(f64)
}

object_get :: proc(object: []KV, key: string) -> (val: Value, ok: bool) #optional_ok {
	for pair in object {
		if pair.key == key {
			return pair.val, true
		}
	}
	return
}

// Object key order does not matter.
value_equal :: proc(a, b: Value) -> bool {
	switch x in a {
	case bool:
		y, ok := b.(bool)
		return ok && x == y
	case i64:
		y, ok := b.(i64)
		return ok && x == y
	case f64:
		y, ok := b.(f64)
		return ok && x == y
	case string:
		y, ok := b.(string)
		return ok && x == y
	case [2]f32:
		y, ok := b.([2]f32)
		return ok && x == y
	case [3]f32:
		y, ok := b.([3]f32)
		return ok && x == y
	case [4]f32:
		y, ok := b.([4]f32)
		return ok && x == y
	case []Value:
		y, ok := b.([]Value)
		if !ok || len(x) != len(y) {
			return false
		}
		for item, i in x {
			value_equal(item, y[i]) or_return
		}
		return true
	case []KV:
		y, ok := b.([]KV)
		if !ok || len(x) != len(y) {
			return false
		}
		for pair in x {
			other := object_get(y, pair.key) or_return
			value_equal(pair.val, other) or_return
		}
		return true
	}
	return b == nil
}

clone_value :: proc(v: Value, allocator := context.allocator) -> Value {
	#partial switch x in v {
	case string:
		return strings.clone(x, allocator)
	case []Value:
		items := make([]Value, len(x), allocator)
		for item, i in x {
			items[i] = clone_value(item, allocator)
		}
		return items
	case []KV:
		pairs := make([]KV, len(x), allocator)
		for pair, i in x {
			pairs[i] = {strings.clone(pair.key, allocator), clone_value(pair.val, allocator)}
		}
		return pairs
	}
	return v
}

// Checks the outer type only.
value_fits :: proc(v: Value, type: Field_Type) -> bool {
	switch x in v {
	case bool:
		return type == .Bool
	case i64:
		return type == .Int
	case f64:
		return type == .Float
	case string:
		return type == .String || (type == .Ref && valid_id(x))
	case [2]f32:
		return type == .Vec2
	case [3]f32:
		return type == .Vec3
	case [4]f32:
		return type == .Vec4
	case []Value:
		return type == .Array
	case []KV:
		return type == .Object
	}
	return false
}

// True when the parser would accept the text form of `v` in a field of this type.
check_value :: proc(v: Value, type: Field_Type) -> bool {
	return value_fits(v, type) && check_nested(v, FIELD_DEPTH)
}

finite :: proc(x: $T) -> bool {
	return abs(x) <= max(T)
}

@(private = "file")
check_nested :: proc(v: Value, depth: int) -> bool {
	switch x in v {
	case bool, i64, string:
		return true
	case f64:
		return finite(x)
	case [2]f32:
		return depth == FIELD_DEPTH && finite(x.x) && finite(x.y)
	case [3]f32:
		return depth == FIELD_DEPTH && finite(x.x) && finite(x.y) && finite(x.z)
	case [4]f32:
		return depth == FIELD_DEPTH && finite(x.x) && finite(x.y) && finite(x.z) && finite(x.w)
	case []Value:
		for item in x {
			check_nested(item, depth + 1) or_return
		}
		return depth <= MAX_DEPTH
	case []KV:
		for pair, i in x {
			if _, duplicate := object_get(x[:i], pair.key); duplicate || !valid_id(pair.key) {
				return false
			}
			check_nested(pair.val, depth + 1) or_return
		}
		return depth <= MAX_DEPTH
	}
	return false
}

// Writes one op as a JSON line. Sorts `op.fields` in place into schema order.
write_op :: proc(sb: ^strings.Builder, schema: ^Schema, op: Op) {
	kind := &schema.kinds[op.kind]
	strings.write_string(sb, `{"op":`)
	write_string(sb, OP_NAMES[op.type])
	write_member(sb, META_NAMES[.Kind], kind.name)
	write_member(sb, META_NAMES[.Id], op.id)
	if op.parent != "" {
		write_member(sb, META_NAMES[.Parent], op.parent)
	}
	if op.after != "" {
		write_member(sb, META_NAMES[.After], op.after)
	}

	slice.sort_by(op.fields, proc(a, b: Field_Write) -> bool {return a.field < b.field})
	if op.type == .Clear {
		write_key(sb, META_NAMES[.Fields])
		strings.write_byte(sb, '[')
		for w, i in op.fields {
			write_comma(sb, i)
			write_string(sb, kind.fields[w.field].name)
		}
		strings.write_byte(sb, ']')
	} else {
		for w in op.fields {
			write_member(sb, kind.fields[w.field].name, w.val)
		}
	}
	strings.write_string(sb, "}\n")
}

write_value :: proc(sb: ^strings.Builder, v: Value) {
	switch x in v {
	case bool:
		strings.write_string(sb, x ? "true" : "false")
	case i64:
		strings.write_i64(sb, x)
	case f64:
		write_float(sb, x, 64)
	case string:
		write_string(sb, x)
	case [2]f32:
		write_vector(sb, x)
	case [3]f32:
		write_vector(sb, x)
	case [4]f32:
		write_vector(sb, x)
	case []Value:
		strings.write_byte(sb, '[')
		for item, i in x {
			write_comma(sb, i)
			write_value(sb, item)
		}
		strings.write_byte(sb, ']')
	case []KV:
		strings.write_byte(sb, '{')
		for pair, i in x {
			write_comma(sb, i)
			write_string(sb, pair.key)
			strings.write_byte(sb, ':')
			write_value(sb, pair.val)
		}
		strings.write_byte(sb, '}')
	}
}

@(private = "file")
write_comma :: proc(sb: ^strings.Builder, index: int) {
	if index > 0 {
		strings.write_byte(sb, ',')
	}
}

@(private = "file")
write_key :: proc(sb: ^strings.Builder, key: string) {
	strings.write_byte(sb, ',')
	write_string(sb, key)
	strings.write_byte(sb, ':')
}

@(private = "file")
write_member :: proc(sb: ^strings.Builder, key: string, val: Value) {
	write_key(sb, key)
	write_value(sb, val)
}

@(private = "file")
write_vector :: proc(sb: ^strings.Builder, v: [$N]f32) {
	strings.write_byte(sb, '[')
	for c, i in v {
		write_comma(sb, i)
		write_float(sb, f64(c), 32)
	}
	strings.write_byte(sb, ']')
}

// Shortest text that reads back as the same number. Always has a `.` or an `e`, so it stays a float.
@(private = "file")
write_float :: proc(sb: ^strings.Builder, f: f64, bits: int) {
	magnitude := abs(f)
	plain := magnitude == 0 || (magnitude >= 1e-5 && magnitude < 1e15)
	buf: [64]byte
	text := strconv.write_float(buf[:], f, plain ? 'f' : 'e', -1, bits)
	text = strings.trim_prefix(text, "+")
	strings.write_string(sb, text)
	if !strings.contains_any(text, ".e") {
		strings.write_string(sb, ".0")
	}
}

@(private = "file")
write_string :: proc(sb: ^strings.Builder, s: string) {
	@(static, rodata)
	HEX := "0123456789abcdef"
	strings.write_byte(sb, '"')
	start := 0
	for {
		at := scan_string(s, start)
		strings.write_string(sb, s[start:at])
		if at == len(s) {
			break
		}
		switch c := s[at]; c {
		case '"', '\\':
			strings.write_byte(sb, '\\')
			strings.write_byte(sb, c)
		case '\n':
			strings.write_string(sb, `\n`)
		case '\r':
			strings.write_string(sb, `\r`)
		case '\t':
			strings.write_string(sb, `\t`)
		case:
			strings.write_string(sb, `\u00`)
			strings.write_byte(sb, HEX[c >> 4])
			strings.write_byte(sb, HEX[c & 15])
		}
		start = at + 1
	}
	strings.write_byte(sb, '"')
}
