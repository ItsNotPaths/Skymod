package inklib

// Readers over the bindings. An unset value reads as the zero value, or as `unset`.

// get is a record's field or a struct's; nil when it is unset.
get :: proc {
	get_field,
	get_member,
}

get_field :: proc(r: ^Record, name: string) -> (v: ^Value) {
	field(r, name, &v)
	return
}

get_member :: proc(s: ^Value, name: string) -> (v: ^Value) {
	struct_field(s, name, &v)
	return
}

as_text :: proc(v: ^Value) -> (s: string) {
	text(v, &s)
	return
}

as_bool :: proc(v: ^Value) -> (b: bool) {
	boolean(v, &b)
	return
}

as_int :: proc(v: ^Value, unset: i64 = 0) -> i64 {
	n := unset
	integer(v, &n)
	return n
}

// as_choice is the enum value that `names` calls the text of `v`.
as_choice :: proc(v: ^Value, names: ^[$E]string) -> (e: E, ok: bool) #optional_ok {
	s := as_text(v)
	for name, member in names {
		if name == s {return member, true}
	}
	return
}

as_number :: proc(v: ^Value, unset: f32 = 0) -> f32 {
	return number(v) or_else unset
}

// number takes both number types: decimal refuses an integer value.
number :: proc(v: ^Value) -> (n: f32, ok: bool) {
	whole: i64
	if integer(v, &whole) == .Done {return f32(whole), true}
	d: f64
	ok = decimal(v, &d) == .Done
	return f32(d), ok
}

// items is a list's values.
items :: proc(list: ^Value, allocator := context.temp_allocator) -> []^Value {
	n: u32
	if list_length(list, &n) != .Done {return nil}
	out := make([]^Value, n, allocator)
	for &v, i in out {list_item(list, u32(i), &v)}
	return out
}

// present is the records of a kind that no mod deleted.
present :: proc(state: ^State, kind: string, allocator := context.temp_allocator) -> []^Record {
	return with_state(state, kind, .Present, allocator)
}

with_state :: proc(state: ^State, kind: string, wanted: Record_State, allocator := context.temp_allocator) -> []^Record {
	n: u32
	record_count(state, kind, &n)
	out := make([dynamic]^Record, 0, n, allocator)
	for i in 0 ..< n {
		r: ^Record
		if record_at(state, kind, i, &r) == .Done && record_status(r) == wanted {append(&out, r)}
	}
	return out[:]
}

// children is a record's child records that no mod deleted.
children :: proc(parent: ^Record, kind: string, allocator := context.temp_allocator) -> []^Record {
	n: u32
	child_count(parent, kind, &n)
	out := make([dynamic]^Record, 0, n, allocator)
	for i in 0 ..< n {
		r: ^Record
		if child_at(parent, kind, i, &r) == .Done && record_status(r) == .Present {append(&out, r)}
	}
	return out[:]
}
