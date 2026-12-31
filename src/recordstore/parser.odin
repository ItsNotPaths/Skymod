package recordstore

import "base:intrinsics"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:thread"
import "core:unicode/utf8"

Op_Type :: enum u8 {
	Define,
	Patch,
	Delete,
	Clear,
}

@(rodata)
OP_NAMES := [Op_Type]string {
	.Define = "define",
	.Patch  = "patch",
	.Delete = "delete",
	.Clear  = "clear",
}

// Value of `after` that puts a record first.
FIRST :: "^"

NO_FIELD :: max(Field_ID)

// A clear op holds nil values.
Field_Write :: struct {
	field: Field_ID,
	val:   Value,
}

Op :: struct {
	id:     string,
	parent: string,
	after:  string,
	fields: []Field_Write,
	line:   int, // 1-based
	kind:   Kind_ID,
	type:   Op_Type,
}

Parse_Error_Code :: enum u8 {
	None,
	Syntax,
	Null,
	Comment,
	Trailing_Comma,
	Too_Deep,
	Bad_String,
	Bad_Number,
	Duplicate_Key,
	Type_Mismatch,
	Invalid_Id,
	Bad_Op,
	Unknown_Kind,
	Unknown_Field,
	Kind_Not_First, // a record field or `fields` came before `kind`
	Missing_Key,
	Unexpected_Key,
	Empty_Op, // a patch or clear that changes nothing
}

Parse_Error :: struct {
	code:   Parse_Error_Code,
	line:   int, // 1-based
	column: int, // 1-based, in bytes
}

// Strings in the ops point into `source` or the arenas, so keep the pack while you use the ops.
Parsed_Pack :: struct {
	allocator: mem.Allocator,
	source:    []byte,
	arenas:    []mem.Dynamic_Arena, // one per chunk
	ops:       []Op,
}

Source_Mode :: enum u8 {
	Copy,
	Take, // the pack frees the source with its own allocator, also after an error
}

@(private = "file")
MIN_CHUNK :: 64 * mem.Kilobyte

@(private = "file")
Chunk :: struct {
	schema:     ^Schema,
	arena:      ^mem.Dynamic_Arena,
	text:       string,
	first_line: int,
	ops:        []Op, // room for one op per line
	op_count:   int,
	err:        Parse_Error,
}

@(private = "file")
Parser :: struct {
	schema:     ^Schema,
	arena:      mem.Allocator,
	src:        string,
	pos:        int,
	line:       int,
	line_start: int,
	err:        Parse_Error,
	seen:       []u64, // bit per Field_ID
	// Scratch space, reused for each record.
	writes:     [dynamic]Field_Write,
	values:     [dynamic]Value,
	pairs:      [dynamic]KV,
	text:       [dynamic]byte,
}

parse_jsonl :: proc(
	schema: ^Schema,
	source: []byte,
	mode := Source_Mode.Copy,
	allocator := context.allocator,
) -> (
	pack: Parsed_Pack,
	err: Parse_Error,
) {
	return parse_jsonl_parallel(schema, source, 1, mode, allocator)
}

// `threads` = 0 uses every core. Small sources use fewer threads.
// The allocator must be thread-safe.
parse_jsonl_parallel :: proc(
	schema: ^Schema,
	source: []byte,
	threads := 0,
	mode := Source_Mode.Copy,
	allocator := context.allocator,
) -> (
	pack: Parsed_Pack,
	err: Parse_Error,
) {
	context.allocator = allocator
	pack.allocator = allocator
	pack.source = mode == .Take ? source : slice.clone(source)

	max_chunks := threads > 0 ? threads : max(os.get_processor_core_count(), 1)
	chunks := make([]Chunk, clamp(len(source) / MIN_CHUNK, 1, max_chunks))
	defer delete(chunks)
	pack.arenas = make([]mem.Dynamic_Arena, len(chunks))
	split_lines(&pack, schema, chunks)

	workers := make([]^thread.Thread, len(chunks) - 1)
	defer delete(workers)
	for &worker, i in workers {
		worker = thread.create_and_start_with_poly_data(&chunks[i + 1], parse_chunk)
	}
	parse_chunk(&chunks[0])
	for worker in workers {
		thread.join(worker)
		thread.destroy(worker)
	}

	// Close the gaps that blank lines left.
	count := 0
	for chunk in chunks {
		if chunk.err.code != .None {
			destroy_pack(&pack)
			return {}, chunk.err
		}
		count += copy(pack.ops[count:], chunk.ops[:chunk.op_count])
	}
	pack.ops = pack.ops[:count]
	return
}

destroy_pack :: proc(pack: ^Parsed_Pack) {
	for &arena in pack.arenas {
		mem.dynamic_arena_destroy(&arena)
	}
	delete(pack.arenas, pack.allocator)
	delete(pack.source, pack.allocator)
	pack^ = {}
}

// Returns the index of the first `"`, `\` or control byte at or after `start`, or len(s).
scan_string :: proc(s: string, start: int) -> int {
	ONES :: 0x0101010101010101
	HIGH :: 0x8080808080808080
	i := start
	for ; i + 8 <= len(s); i += 8 {
		word := u64(intrinsics.unaligned_load((^u64le)(raw_data(s[i:]))))
		quote := word ~ (ONES * '"')
		slash := word ~ (ONES * '\\')
		hits := (quote - ONES) & ~quote
		hits |= (slash - ONES) & ~slash
		hits |= (word - ONES * 0x20) & ~word
		hits &= HIGH
		if hits != 0 {
			return i + int(intrinsics.count_trailing_zeros(hits) / 8)
		}
	}
	for ; i < len(s); i += 1 {
		if s[i] == '"' || s[i] == '\\' || s[i] < 0x20 {
			break
		}
	}
	return i
}

// Cuts the source at newlines and gives each chunk its own range of `pack.ops`.
@(private = "file")
split_lines :: proc(pack: ^Parsed_Pack, schema: ^Schema, chunks: []Chunk) {
	text := string(pack.source)
	start, line := 0, 1
	for &chunk, i in chunks {
		mem.dynamic_arena_init(&pack.arenas[i], pack.allocator, pack.allocator)
		end := max(start, len(text) * (i + 1) / len(chunks))
		if newline := strings.index_byte(text[end:], '\n'); newline >= 0 && i + 1 < len(chunks) {
			end += newline + 1
		} else {
			end = len(text)
		}
		chunk = {
			schema     = schema,
			arena      = &pack.arenas[i],
			text       = text[start:end],
			first_line = line,
		}
		line += strings.count(chunk.text, "\n")
		start = end
	}

	pack.ops = make([]Op, line, mem.dynamic_arena_allocator(&pack.arenas[0]))
	for &chunk in chunks {
		chunk.ops = pack.ops[chunk.first_line - 1:]
	}
}

@(private = "file")
parse_chunk :: proc(chunk: ^Chunk) {
	arena := mem.dynamic_arena_allocator(chunk.arena)
	p := Parser {
		schema = chunk.schema,
		arena  = arena,
		src    = chunk.text,
		line   = chunk.first_line,
		seen   = make([]u64, (chunk.schema.max_fields + 63) / 64, arena),
		writes = make([dynamic]Field_Write, 0, chunk.schema.max_fields, arena),
		values = make([dynamic]Value, arena),
		pairs  = make([dynamic]KV, arena),
		text   = make([dynamic]byte, arena),
	}
	for p.pos < len(p.src) {
		op, found, ok := parse_line(&p)
		if !ok {
			chunk.err = p.err
			return
		}
		if found {
			chunk.ops[chunk.op_count] = op
			chunk.op_count += 1
		}
	}
}

@(private = "file")
parse_line :: proc(p: ^Parser) -> (op: Op, found: bool, ok: bool) {
	p.line_start = p.pos
	skip_space(p) or_return
	if !at_line_end(p) {
		op = parse_record(p) or_return
		found = true
		skip_space(p) or_return
		if !at_line_end(p) {
			fail(p, .Syntax) or_return
		}
	}
	p.pos += 1
	p.line += 1
	return op, found, true
}

@(private = "file")
parse_record :: proc(p: ^Parser) -> (op: Op, ok: bool) {
	start := p.pos
	op.line = p.line
	kind: ^Kind
	metas: bit_set[Meta_Key]
	next_field_idx: u16
	clear(&p.writes)

	if peek(p) != '{' {
		fail(p, .Syntax) or_return
	}
	p.pos += 1
	first := true
	for next_item(p, '}', &first) or_return {
		key_pos := p.pos
		key := parse_key(p) or_return

		field := Field_ID(next_field_idx)
		if kind == nil || int(field) >= len(kind.fields) || kind.fields[field].name != key {
			if meta, is_meta := meta_key(key); is_meta {
				if meta in metas {
					fail_at(p, .Duplicate_Key, key_pos) or_return
				}
				metas += {meta}
				parse_meta(p, meta, &op, &kind) or_return
				continue
			}
			field = find_field(p, kind, key, key_pos) or_return
		}
		mark_seen(p, field, key_pos) or_return
		val := parse_field_value(p, kind.fields[field].type) or_return
		append(&p.writes, Field_Write{field, val})
		next_field_idx = u16(field) + 1
	}

	if code := check_op(op, kind, metas, p.writes[:]); code != .None {
		fail_at(p, code, start) or_return
	}
	op.fields = slice.clone(p.writes[:], p.arena)
	return op, true
}

@(private = "file")
parse_meta :: proc(p: ^Parser, meta: Meta_Key, op: ^Op, kind: ^^Kind) -> bool {
	start := p.pos
	if meta == .Fields {
		return parse_clear_list(p, kind^)
	}
	text := parse_text(p) or_return
	switch meta {
	case .Op:
		for name, type in OP_NAMES {
			if name == text {
				op.type = type
				return true
			}
		}
		return fail_at(p, .Bad_Op, start)
	case .Kind:
		op.kind = kind_id(p.schema, text)
		if op.kind == 0 {
			return fail_at(p, .Unknown_Kind, start)
		}
		kind^ = &p.schema.kinds[op.kind]
		slice.zero(p.seen)
		return true
	case .Id:
		op.id = text
	case .Parent:
		op.parent = text
	case .After:
		op.after = text
		if text == FIRST {
			return true
		}
	case .Fields:
	}
	return valid_id(text) || fail_at(p, .Invalid_Id, start)
}

@(private = "file")
parse_clear_list :: proc(p: ^Parser, kind: ^Kind) -> bool {
	if peek(p) != '[' {
		return wrong_type(p)
	}
	p.pos += 1
	first := true
	for next_item(p, ']', &first) or_return {
		start := p.pos
		name := parse_text(p) or_return
		field := find_field(p, kind, name, start) or_return
		mark_seen(p, field, start) or_return
		append(&p.writes, Field_Write{field = field})
	}
	return true
}

@(private = "file")
check_op :: proc(op: Op, kind: ^Kind, metas: bit_set[Meta_Key], writes: []Field_Write) -> Parse_Error_Code {
	if metas & {.Op, .Kind, .Id} != {.Op, .Kind, .Id} {
		return .Missing_Key
	}
	if (kind.parent_id != 0) != (.Parent in metas) {
		return kind.parent_id != 0 ? .Missing_Key : .Unexpected_Key
	}
	if (op.type == .Clear) != (.Fields in metas) {
		return op.type == .Clear ? .Missing_Key : .Unexpected_Key
	}
	if .After in metas && (!kind.ordered || op.type == .Delete || op.type == .Clear) {
		return .Unexpected_Key
	}

	switch op.type {
	case .Define:
	case .Delete:
		if len(writes) > 0 {
			return .Unexpected_Key
		}
	case .Patch:
		if len(writes) == 0 && .After not_in metas {
			return .Empty_Op
		}
	case .Clear:
		if len(writes) == 0 {
			return .Empty_Op
		}
		for w in writes {
			if w.val != nil {
				return .Unexpected_Key
			}
		}
	}
	return .None
}

@(private = "file")
find_field :: proc(p: ^Parser, kind: ^Kind, name: string, name_pos: int) -> (field: Field_ID, ok: bool) {
	if kind == nil {
		return 0, fail_at(p, .Kind_Not_First, name_pos)
	}
	field, ok = kind.field_ids[name]
	if !ok {
		fail_at(p, .Unknown_Field, name_pos)
	}
	return
}

@(private = "file")
mark_seen :: proc(p: ^Parser, field: Field_ID, name_pos: int) -> bool {
	word, bit := field / 64, u64(1) << (field % 64)
	if p.seen[word] & bit != 0 {
		return fail_at(p, .Duplicate_Key, name_pos)
	}
	p.seen[word] |= bit
	return true
}

@(private = "file")
parse_field_value :: proc(p: ^Parser, type: Field_Type) -> (v: Value, ok: bool) {
	#partial switch type {
	case .Vec2:
		return parse_vector(p, 2)
	case .Vec3:
		return parse_vector(p, 3)
	case .Vec4:
		return parse_vector(p, 4)
	}
	start := p.pos
	v = parse_any(p, FIELD_DEPTH) or_return
	if i, is_int := v.(i64); is_int && type == .Float {
		v = f64(i)
	}
	if !value_fits(v, type) {
		_, is_text := v.(string)
		return nil, fail_at(p, is_text && type == .Ref ? .Invalid_Id : .Type_Mismatch, start)
	}
	return v, true
}

@(private = "file")
parse_vector :: proc(p: ^Parser, $N: int) -> (v: Value, ok: bool) {
	if peek(p) != '[' {
		return nil, wrong_type(p)
	}
	start := p.pos
	p.pos += 1
	out: [N]f32
	count := 0
	first := true
	for next_item(p, ']', &first) or_return {
		item_pos := p.pos
		number, is_number := as_float(parse_any(p, FIELD_DEPTH + 1) or_return)
		if !is_number || count == N {
			return nil, fail_at(p, .Type_Mismatch, item_pos)
		}
		out[count] = f32(number)
		if !finite(out[count]) {
			return nil, fail_at(p, .Bad_Number, item_pos)
		}
		count += 1
	}
	if count != N {
		return nil, fail_at(p, .Type_Mismatch, start)
	}
	return out, true
}

@(private = "file")
parse_any :: proc(p: ^Parser, depth: int) -> (v: Value, ok: bool) {
	switch peek(p) {
	case '"':
		return parse_string(p)
	case '-', '0' ..= '9':
		return parse_number(p)
	case '[':
		return parse_array(p, depth)
	case '{':
		return parse_object(p, depth)
	case 't':
		if skip_word(p, "true") {
			return true, true
		}
	case 'f':
		if skip_word(p, "false") {
			return false, true
		}
	case 'n':
		if strings.has_prefix(p.src[p.pos:], "null") {
			return nil, fail(p, .Null)
		}
	}
	return nil, fail(p, .Syntax)
}

@(private = "file")
open_nested :: proc(p: ^Parser, depth: int) -> bool {
	if depth > MAX_DEPTH {
		return fail(p, .Too_Deep)
	}
	p.pos += 1
	return true
}

@(private = "file")
parse_array :: proc(p: ^Parser, depth: int) -> (v: Value, ok: bool) {
	open_nested(p, depth) or_return
	base := len(p.values)
	first := true
	for next_item(p, ']', &first) or_return {
		item := parse_any(p, depth + 1) or_return
		append(&p.values, item)
	}
	v = slice.clone(p.values[base:], p.arena)
	resize(&p.values, base)
	return v, true
}

@(private = "file")
parse_object :: proc(p: ^Parser, depth: int) -> (v: Value, ok: bool) {
	open_nested(p, depth) or_return
	base := len(p.pairs)
	first := true
	for next_item(p, '}', &first) or_return {
		key_pos := p.pos
		key := parse_key(p) or_return
		if !valid_id(key) {
			return nil, fail_at(p, .Invalid_Id, key_pos)
		}
		if _, duplicate := object_get(p.pairs[base:], key); duplicate {
			return nil, fail_at(p, .Duplicate_Key, key_pos)
		}
		val := parse_any(p, depth + 1) or_return
		append(&p.pairs, KV{key, val})
	}
	v = slice.clone(p.pairs[base:], p.arena)
	resize(&p.pairs, base)
	return v, true
}

// Moves to the next item of an object or array. Returns more = false after the closing byte.
@(private = "file")
next_item :: proc(p: ^Parser, close: byte, first: ^bool) -> (more: bool, ok: bool) {
	skip_space(p) or_return
	if peek(p) == close {
		p.pos += 1
		return false, true
	}
	if first^ {
		first^ = false
		return true, true
	}
	if peek(p) != ',' {
		return false, fail(p, .Syntax)
	}
	comma := p.pos
	p.pos += 1
	skip_space(p) or_return
	if peek(p) == close {
		return false, fail_at(p, .Trailing_Comma, comma)
	}
	return true, true
}

@(private = "file")
parse_key :: proc(p: ^Parser) -> (key: string, ok: bool) {
	if peek(p) != '"' {
		return "", fail(p, .Syntax)
	}
	key = parse_string(p) or_return
	skip_space(p) or_return
	if peek(p) != ':' {
		return "", fail(p, .Syntax)
	}
	p.pos += 1
	return key, skip_space(p)
}

// A value that must be a string.
@(private = "file")
parse_text :: proc(p: ^Parser) -> (text: string, ok: bool) {
	if peek(p) != '"' {
		return "", wrong_type(p)
	}
	return parse_string(p)
}

// Without escapes, the result points into the source.
@(private = "file")
parse_string :: proc(p: ^Parser) -> (s: string, ok: bool) {
	start := p.pos + 1
	p.pos = scan_string(p.src, start)
	if peek(p) == '"' {
		p.pos += 1
		return p.src[start:p.pos - 1], true
	}
	clear(&p.text)
	for peek(p) == '\\' {
		append(&p.text, p.src[start:p.pos])
		parse_escape(p) or_return
		start = p.pos
		p.pos = scan_string(p.src, start)
	}
	if peek(p) != '"' {
		return "", fail(p, .Bad_String)
	}
	append(&p.text, p.src[start:p.pos])
	p.pos += 1
	return strings.clone(string(p.text[:]), p.arena), true
}

@(private = "file")
parse_escape :: proc(p: ^Parser) -> bool {
	start := p.pos
	p.pos += 1
	c := peek(p)
	p.pos += 1
	switch c {
	case '"', '\\', '/':
		append(&p.text, c)
	case 'b':
		append(&p.text, '\b')
	case 'f':
		append(&p.text, '\f')
	case 'n':
		append(&p.text, '\n')
	case 'r':
		append(&p.text, '\r')
	case 't':
		append(&p.text, '\t')
	case 'u':
		r := parse_hex4(p) or_return
		if r >= 0xD800 && r < 0xDC00 && skip_word(p, `\u`) {
			low := parse_hex4(p) or_return
			if low < 0xDC00 || low > 0xDFFF {
				return fail_at(p, .Bad_String, start)
			}
			r = 0x10000 + (r - 0xD800) << 10 + (low - 0xDC00)
		}
		if r >= 0xD800 && r <= 0xDFFF {
			return fail_at(p, .Bad_String, start)
		}
		bytes, n := utf8.encode_rune(r)
		append(&p.text, ..bytes[:n])
	case:
		return fail_at(p, .Bad_String, start)
	}
	return true
}

@(private = "file")
parse_hex4 :: proc(p: ^Parser) -> (r: rune, ok: bool) {
	for _ in 0 ..< 4 {
		digit: byte
		switch c := peek(p); c {
		case '0' ..= '9':
			digit = c - '0'
		case 'a' ..= 'f':
			digit = c - 'a' + 10
		case 'A' ..= 'F':
			digit = c - 'A' + 10
		case:
			return 0, fail(p, .Bad_String)
		}
		r = r << 4 | rune(digit)
		p.pos += 1
	}
	return r, true
}

// Gives an i64, or an f64 when the text has a fraction or an exponent, or does not fit an i64.
@(private = "file")
parse_number :: proc(p: ^Parser) -> (v: Value, ok: bool) {
	@(static, rodata)
	POWERS_OF_10 := [10]f64{1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9}

	start := p.pos
	negative := peek(p) == '-'
	if negative {
		p.pos += 1
	}
	digits: u64 // wraps on long numbers, which do not use it
	whole := skip_digits(p, &digits) or_return
	if whole > 1 && p.src[p.pos - whole] == '0' {
		return nil, fail_at(p, .Bad_Number, start)
	}
	fraction := 0
	if peek(p) == '.' {
		p.pos += 1
		fraction = skip_digits(p, &digits) or_return
	}
	scientific := peek(p) == 'e' || peek(p) == 'E'
	if scientific {
		p.pos += 1
		if peek(p) == '+' || peek(p) == '-' {
			p.pos += 1
		}
		exponent: u64
		skip_digits(p, &exponent) or_return
	}

	if !scientific && fraction == 0 && whole <= 19 {
		limit := u64(max(i64)) + u64(negative)
		if digits <= limit {
			return i64(negative ? 0 - digits : digits), true
		}
	}
	if !scientific && fraction > 0 && whole + fraction <= 9 {
		f := f64(digits) / POWERS_OF_10[fraction]
		return negative ? -f : f, true
	}
	f, parsed := strconv.parse_f64(p.src[start:p.pos])
	if !parsed || !finite(f) {
		return nil, fail_at(p, .Bad_Number, start)
	}
	return f, true
}

// Needs at least one digit.
@(private = "file")
skip_digits :: proc(p: ^Parser, digits: ^u64) -> (count: int, ok: bool) {
	start := p.pos
	for (.Digit in CHARS[peek(p)]) {
		digits^ = digits^ * 10 + u64(peek(p) - '0')
		p.pos += 1
	}
	if p.pos == start {
		return 0, fail(p, .Bad_Number)
	}
	return p.pos - start, true
}

@(private = "file")
skip_space :: proc(p: ^Parser) -> bool {
	for (.Space in CHARS[peek(p)]) {
		p.pos += 1
	}
	return peek(p) != '/' || fail(p, .Comment)
}

@(private = "file")
skip_word :: proc(p: ^Parser, word: string) -> bool {
	if !strings.has_prefix(p.src[p.pos:], word) {
		return false
	}
	p.pos += len(word)
	return true
}

// Returns 0 at the end. No rule accepts a 0 byte.
@(private = "file")
peek :: #force_inline proc(p: ^Parser) -> byte {
	return p.src[p.pos] if p.pos < len(p.src) else 0
}

@(private = "file")
at_line_end :: proc(p: ^Parser) -> bool {
	return p.pos >= len(p.src) || p.src[p.pos] == '\n'
}

// Reports a syntax error inside the value first, for example `null`.
@(private = "file")
wrong_type :: proc(p: ^Parser) -> bool {
	start := p.pos
	parse_any(p, FIELD_DEPTH) or_return
	return fail_at(p, .Type_Mismatch, start)
}

@(private = "file")
fail :: proc(p: ^Parser, code: Parse_Error_Code) -> bool {
	return fail_at(p, code, p.pos)
}

// Always returns false.
@(private = "file")
fail_at :: proc(p: ^Parser, code: Parse_Error_Code, pos: int) -> bool {
	p.err = {code, p.line, pos - p.line_start + 1}
	return false
}
