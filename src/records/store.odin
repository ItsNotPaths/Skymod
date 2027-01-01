package records

// Opens the records of every mod as one merged inklib state, for gamedb.load_all_records and
// worldstate.load_magic.

import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import ink "../inklib/bindings"

// Loaded_Records holds the state, and the plugin form ("File.esm:012FCD") behind each imported id.
Loaded_Records :: struct {
	state:       ^ink.State,
	forms:       map[string]string, // views into texts
	texts:       [dynamic][]u8, // what `forms` points into
	blobs_roots: []string, // the records folders (gamedb.load_all_records)
	memory:      []u8,
	allocator:   mem.Allocator, // of everything here: the loader thread has its own
}

// Mod_Text is one mod as its JSON text.
Mod_Text :: struct {
	name, text: string,
}

@(private = "file")
Mod_File :: struct {
	using mod: Mod_Text,
	place:     u32, // its plugin's place in the load order; an authored mod comes after every plugin
}

// open_records merges the mods of `dirs` (records folders, lowest priority first). A mod with a <mod>.ids is
// an imported plugin: it loads when `order` (lower-case file name -> place in the load order) has the plugin.
// A mod with only a <mod>.json is authored, and loads after every plugin.
open_records :: proc(dirs: []string, order: map[string]u32) -> (Loaded_Records, bool) {
	return open_records_editable(dirs, order, 0, 0)
}

// EXTRA_RECORDS and EXTRA_BYTES are the room for edits. inklib takes back no space, so an edit that finds
// none left gives .Full.
EXTRA_RECORDS :: u32(4096)
EXTRA_BYTES :: 4 * mem.Megabyte

// open_records_editable is open_records with room for edits.
open_records_editable :: proc(dirs: []string, order: map[string]u32, extra_records := EXTRA_RECORDS, extra_bytes := EXTRA_BYTES) -> (m: Loaded_Records, ok: bool) {
	mods := make([dynamic]Mod_File, context.temp_allocator)
	defer for mod in mods {delete(mod.text)} // the state holds its own copy
	m.allocator = context.allocator
	m.blobs_roots = make([]string, len(dirs))
	for dir, i in dirs {
		m.blobs_roots[i] = strings.clone(dir)
		add_mods(&m, dir, order, &mods)
	}
	warn_missing(order, mods[:])
	slice.stable_sort_by(mods[:], proc(a, b: Mod_File) -> bool {return a.place < b.place})
	return finish_open(m, mods[:], extra_records, extra_bytes)
}

// open_memory_editable merges `mods` in their own order, with room for edits.
open_memory_editable :: proc(mods: []Mod_Text, extra_records := EXTRA_RECORDS, extra_bytes := EXTRA_BYTES) -> (Loaded_Records, bool) {
	files := make([]Mod_File, len(mods), context.temp_allocator)
	for mod, i in mods {files[i].mod = mod}
	return finish_open({allocator = context.allocator}, files, extra_records, extra_bytes)
}

@(private = "file")
finish_open :: proc(opened: Loaded_Records, mods: []Mod_File, extra_records: u32, extra_bytes: int) -> (m: Loaded_Records, ok: bool) {
	m = opened
	ok = merge_mods(&m, mods, extra_records, extra_bytes)
	if !ok {close_records(&m)}
	return
}

// write_mod_json is a mod as its file holds it, in `allocator`.
write_mod_json :: proc(state: ^ink.State, mod: ^ink.Mod, allocator := context.allocator) -> (string, ink.Result) {
	size: uint
	if r := ink.write_mod(state, mod, nil, 0, &size); r != .Full {return "", r}
	text := make([]u8, size, allocator)
	r := ink.write_mod(state, mod, raw_data(text), size, &size)
	return string(text), r
}

close_records :: proc(m: ^Loaded_Records) {
	if m.allocator.procedure == nil {return}
	context.allocator = m.allocator
	for t in m.texts {delete(t)}
	delete(m.texts)
	delete(m.forms)
	for root in m.blobs_roots {delete(root)}
	delete(m.blobs_roots)
	mem.free_bytes(m.memory)
	m^ = {}
}

@(private = "file")
warn_missing :: proc(order: map[string]u32, mods: []Mod_File) {
	next: for plugin, place in order {
		for mod in mods {if mod.place == place {continue next}}
		log.warnf("records: %s is not imported, so its records are not in the game", plugin)
	}
}

@(private = "file")
add_mods :: proc(m: ^Loaded_Records, dir: string, order: map[string]u32, mods: ^[dynamic]Mod_File) {
	infos, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
	for fi in infos {
		if !strings.has_suffix(fi.name, ".json") {continue}
		mod := Mod_File{mod = {name = strings.trim_suffix(fi.name, ".json")}, place = max(u32)}
		ids := strings.concatenate({strings.trim_suffix(fi.fullpath, ".json"), ".ids"}, context.temp_allocator)
		ids_data: []u8
		if os.exists(ids) {
			ids_data = read_file(ids) or_continue
			rest := string(ids_data)
			plugin, _ := strings.split_lines_iterator(&rest)
			place, active := order[strings.to_lower(plugin, context.temp_allocator)]
			if !active || plugin == "" || strings.contains_rune(plugin, '\t') {
				delete(ids_data)
				continue
			}
			mod.place = place
		}
		text, ok := read_file(fi.fullpath)
		if !ok {
			delete(ids_data)
			continue
		}
		if ids_data != nil {add_forms(m, ids_data)}
		mod.text = string(text)
		append(mods, mod)
	}
}

// add_forms records the forms of an active imported mod from its .ids bytes.
@(private = "file")
add_forms :: proc(m: ^Loaded_Records, text: []u8) {
	append(&m.texts, text)
	rest := string(text)
	plugin, _ := strings.split_lines_iterator(&rest)
	lines := rest
	bytes := 0
	for line in strings.split_lines_iterator(&lines) {
		hex, _, named := strings.partition(line, "\t")
		_, _, id := strings.partition(named, "\t")
		if id != "" {bytes += len(plugin) + 1 + len(hex)}
	}
	b := strings.builder_make(0, bytes)
	for line in strings.split_lines_iterator(&rest) {
		hex, _, named := strings.partition(line, "\t")
		_, _, id := strings.partition(named, "\t")
		if id == "" {continue}
		at := strings.builder_len(b)
		strings.write_string(&b, plugin)
		strings.write_byte(&b, ':')
		strings.write_string(&b, hex)
		m.forms[id] = strings.to_string(b)[at:] // exact capacity: the builder never grows
	}
	append(&m.texts, b.buf[:])
}

@(private = "file")
read_file :: proc(path: string) -> ([]u8, bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {log.warnf("records: cannot read %s: %v", path, err)}
	return data, err == nil
}

// merge_mods opens the state. inklib never allocates, so a state that runs out starts again with twice
// the room.
@(private = "file")
merge_mods :: proc(m: ^Loaded_Records, mods: []Mod_File, extra_records: u32, extra_bytes: int) -> bool {
	bytes, largest, records := len(RPG_SCHEMA_JSON), 0, 0
	for mod in mods {
		bytes += len(mod.text)
		largest = max(largest, len(mod.text))
		records += strings.count(mod.text, `"kind"`)
	}
	cap := u32(records + 1024) + extra_records
	cfg := rpg_ink_config(cap, cap, uint(max(largest + 1, 1 * mem.Megabyte)))
	for room := bytes * 8 + 4 * mem.Megabyte + extra_bytes;; room *= 2 {
		m.state = nil
		mem.free_bytes(m.memory)
		err: mem.Allocator_Error
		m.memory, err = mem.alloc_bytes(int(ink.state_size(&cfg)) + room, 16)
		if err != nil {
			log.errorf("records: no memory for %d records", records)
			return false
		}
		switch open_state(m, &cfg, mods) {
		case .Full:
			if room < 2 * mem.Gigabyte {continue}
			log.errorf("records: %d records do not fit", records)
			return false
		case .Done:
			log.infof("records: %d mod(s), %d record(s)", len(mods), records)
			return true
		case .Missing, .Mismatch, .Malformed, .Order, .Refused:
			return report(m)
		}
	}
}

// open_state loads every mod; one that does not load is left out, with a warning.
@(private = "file")
open_state :: proc(m: ^Loaded_Records, cfg: ^ink.Config, mods: []Mod_File) -> ink.Result {
	if r := ink.open(raw_data(m.memory), len(m.memory), cfg, &m.state); r != .Done {return r}
	if r := ink.load_schema(m.state, RPG_SCHEMA_JSON); r != .Done {return r}
	for mod in mods {
		#partial switch r := ink.add_mod(m.state, mod.name, mod.text); r {
		case .Done:
		case .Full: return r
		case:       log.warnf("records: mod %s does not load: %v", mod.name, r)
		}
	}
	if r := ink.sort(m.state); r != .Done {return r}
	r := ink.merge(m.state)
	if r == .Done {report(m)}
	return r
}

// report logs the problems inklib found; false, for a state that cannot be used.
@(private = "file")
report :: proc(m: ^Loaded_Records) -> bool {
	if m.state == nil {return false}
	n: u32
	ink.problem_count(m.state, &n)
	for i in 0 ..< n {
		p: ^ink.Problem
		if ink.problem_at(m.state, i, &p) != .Done {break}
		log.warnf("records: %s line %d: %s %s: %s", ink.mod_name(p.mod) if p.mod != nil else "schema", p.line, p.kind, p.id, p.message)
	}
	return false
}
