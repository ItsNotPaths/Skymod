// Bindings for inkwell.h, one to one. Build ../build/libinkwell.a first with ../build.sh.
package inklib

import "core:c"

foreign import lib "../build/libinkwell.a"

// ink_str is { data, len }, the same as an Odin string.
#assert(size_of(string) == 16)
#assert(size_of(c.size_t) == size_of(int))
#assert(offset_of(Problem, kind) == 16 && size_of(Problem) == 64)
#assert(size_of(Config) == 48)

Result :: enum c.int {
	Done,
	Full, // a capacity or the output buffer ran out
	Missing, // no such kind, record, field, entry or index; or a nil argument
	Mismatch, // the value is not the asked type, or breaks the schema
	Malformed, // bad JSON or a broken file rule; see problems
	Order, // a master is missing, in a cycle, or loads after its dependent
	Refused, // the call does not fit the current state or this mod's entry
}

Verb :: enum c.int {
	Define,
	Patch,
	Delete,
}

Record_State :: enum c.int {
	Present,
	Deleted,
}

Field_State :: enum c.int {
	Unset,
	Set,
	Cleared,
}

Type :: enum c.int {
	Text,
	Integer,
	Decimal,
	Boolean,
	List,
	Struct,
}

State :: struct {}
Mod :: struct {}
Record :: struct {}
Value :: struct {}

// A zero field means its default.
Config :: struct {
	mod_cap:     u32, // 256: mods per state
	master_cap:  u32, // 32: masters per mod
	mod_bytes:   uint, // 16 MiB: size of one mod file or schema
	kind_cap:    u32, // 64: kinds and structs together
	field_cap:   u32, // 64: declared fields per kind or struct
	record_cap:  u32, // 65536: distinct (kind, id) pairs across all mods
	entry_cap:   u32, // 262144: records across all mods
	depth_cap:   u32, // 32: JSON nesting
	id_length:   u32, // 128: bytes in an id
	problem_cap: u32, // 1024: problems kept; the rest are only counted
	token_cap:   u32, // 0: JSON tokens per file, limited only by free memory
}

Problem :: struct {
	mod:     ^Mod, // nil for a schema problem
	line:    u32, // 0 when an edit made the value
	kind:    string,
	id:      string,
	message: string,
}

Referrer :: struct {
	record: ^Record,
	field:  string,
}

Step :: struct {
	mod:   ^Mod,
	verb:  Verb,
	state: Field_State,
	value: ^Value, // nil unless state is .Set
}

Conflict :: struct {
	record: ^Record,
	field:  string,
}

@(default_calling_convention = "c", link_prefix = "ink_")
foreign lib {
	// setup
	str_from_cstr :: proc(s: cstring) -> string ---
	default_config :: proc() -> Config ---
	state_size :: proc(cfg: ^Config = nil) -> uint --- // fixed tables only; add room for the text area
	open :: proc(memory: rawptr, size: uint, cfg: ^Config, state: ^^State) -> Result ---
	reset :: proc(state: ^State) --- // drops all mods and problems, keeps the schema
	load_schema :: proc(state: ^State, text: string) -> Result ---
	add_mod :: proc(state: ^State, name, text: string, mod: ^^Mod = nil) -> Result ---
	new_mod :: proc(state: ^State, name: string, mod: ^^Mod = nil) -> Result ---

	// load order
	mod_count :: proc(state: ^State, count: ^u32) -> Result ---
	mod_at :: proc(state: ^State, index: u32, mod: ^^Mod) -> Result ---
	move :: proc(state: ^State, mod: ^Mod, index: u32) -> Result ---
	sort :: proc(state: ^State) -> Result ---
	mod_name :: proc(mod: ^Mod) -> string ---
	master_count :: proc(mod: ^Mod, count: ^u32) -> Result ---
	master_at :: proc(mod: ^Mod, index: u32, name: ^string) -> Result ---
	set_masters :: proc(state: ^State, mod: ^Mod, names: [^]string, count: u32) -> Result ---
	about :: proc(mod: ^Mod, json: ^string) -> Result ---
	set_about :: proc(state: ^State, mod: ^Mod, json: string) -> Result ---

	// merge and output; when a write returns .Full, length is the size it needs
	merge :: proc(state: ^State) -> Result ---
	write_merged :: proc(state: ^State, out: [^]u8, capacity: uint, length: ^uint) -> Result ---
	write_mod :: proc(state: ^State, mod: ^Mod, out: [^]u8, capacity: uint, length: ^uint) -> Result ---
	problem_count :: proc(state: ^State, count: ^u32) -> Result ---
	problem_at :: proc(state: ^State, index: u32, problem: ^^Problem) -> Result ---

	// reading the merged view; deleted records are listed too
	kind_count :: proc(state: ^State, count: ^u32) -> Result ---
	kind_at :: proc(state: ^State, index: u32, name: ^string) -> Result ---
	record_count :: proc(state: ^State, kind: string, count: ^u32) -> Result ---
	record_at :: proc(state: ^State, kind: string, index: u32, record: ^^Record) -> Result ---
	find :: proc(state: ^State, kind, id: string, record: ^^Record) -> Result ---
	record_kind :: proc(record: ^Record) -> string ---
	record_id :: proc(record: ^Record) -> string ---
	record_status :: proc(record: ^Record) -> Record_State ---
	record_source :: proc(record: ^Record) -> ^Mod ---
	field :: proc(record: ^Record, field: string, value: ^^Value = nil, state: ^Field_State = nil, source: ^^Mod = nil) -> Result ---
	child_count :: proc(record: ^Record, kind: string, count: ^u32) -> Result ---
	child_at :: proc(record: ^Record, kind: string, index: u32, child: ^^Record) -> Result ---

	// relationships and history
	referrer_count :: proc(state: ^State, record: ^Record, count: ^u32) -> Result ---
	referrer_at :: proc(state: ^State, record: ^Record, index: u32, referrer: ^Referrer) -> Result ---
	history_count :: proc(record: ^Record, field: string, count: ^u32) -> Result ---
	history_at :: proc(record: ^Record, field: string, index: u32, step: ^Step) -> Result ---
	conflict_count :: proc(state: ^State, count: ^u32) -> Result ---
	conflict_at :: proc(state: ^State, index: u32, conflict: ^Conflict) -> Result ---

	// values
	value_type :: proc(value: ^Value) -> Type ---
	text :: proc(value: ^Value, text: ^string) -> Result ---
	integer :: proc(value: ^Value, number: ^i64) -> Result ---
	decimal :: proc(value: ^Value, number: ^f64) -> Result ---
	boolean :: proc(value: ^Value, truth: ^bool) -> Result ---
	list_length :: proc(value: ^Value, length: ^u32) -> Result ---
	list_item :: proc(value: ^Value, index: u32, item: ^^Value) -> Result ---
	struct_field :: proc(value: ^Value, field: string, item: ^^Value) -> Result ---

	// editing one mod; call merge after each edit. A failed edit changes nothing.
	define :: proc(state: ^State, mod: ^Mod, kind, id: string) -> Result ---
	delete :: proc(state: ^State, mod: ^Mod, kind, id: string) -> Result ---
	set :: proc(state: ^State, mod: ^Mod, kind, id, field, json: string) -> Result ---
	clear :: proc(state: ^State, mod: ^Mod, kind, id, field: string) -> Result ---
	release :: proc(state: ^State, mod: ^Mod, kind, id, field: string) -> Result ---
	remove :: proc(state: ^State, mod: ^Mod, kind, id: string) -> Result ---
	rename :: proc(state: ^State, mod: ^Mod, kind, id, new_id: string) -> Result ---
	entry :: proc(mod: ^Mod, kind, id: string, verb: ^Verb) -> Result ---
	entry_has_field :: proc(mod: ^Mod, kind, id, field: string, present: ^bool) -> Result ---
}
