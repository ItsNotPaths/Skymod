package converters

// Opens the records of every mod as one merged inklib state: those of BOOT_KINDS for gamedb.load_boot_records
// and worldstate.load_magic, or all of them (open_full_records) for gamedb.load_world_cells too.

import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import ink "../../inklib/bindings"

// Loaded_Records holds the state, and the plugin form ("File.esm:012FCD") behind each imported id.
Loaded_Records :: struct {
	state:  ^ink.State,
	forms:  map[string]string, // views into texts
	texts:  [dynamic][]u8, // what `forms` points into
	memory: []u8,
}

@(private = "file")
Mod_File :: struct {
	name:  string,
	text:  []u8,
	place: u32, // its plugin's place in the load order; an authored mod comes after every plugin
}

// open_records merges the mods of `dirs` (records folders, lowest priority first). A folder that the importer
// wrote gives the files of its BOOT_DIR, for the plugins in `order` (lower-case file name -> place in the load order);
// any other gives its own .json files.
open_records :: proc(dirs: []string, order: map[string]u32) -> (m: Loaded_Records, ok: bool) {return open_mods(dirs, order, BOOT_DIR)}

// open_full_records is open_records with every record of the plugins.
open_full_records :: proc(dirs: []string, order: map[string]u32) -> (m: Loaded_Records, ok: bool) {return open_mods(dirs, order, "")}

// open_mods: `part` is the folder, in a folder that the importer wrote, to read the plugins' mods from.
@(private = "file")
open_mods :: proc(dirs: []string, order: map[string]u32, part: string) -> (m: Loaded_Records, ok: bool) {
	mods := make([dynamic]Mod_File, context.temp_allocator)
	defer for mod in mods {delete(mod.text)} // the state holds its own copy
	for dir in dirs {
		boot, _ := filepath.join({dir, BOOT_DIR}, context.temp_allocator)
		is_imported := os.is_dir(boot)
		from, _ := filepath.join({dir, part}, context.temp_allocator)
		add_mods(&m, from if is_imported else dir, is_imported, order, &mods)
	}
	slice.stable_sort_by(mods[:], proc(a, b: Mod_File) -> bool {return a.place < b.place})
	if !merge_mods(&m, mods[:]) {
		close_records(&m)
		return
	}
	return m, true
}

close_records :: proc(m: ^Loaded_Records) {
	for t in m.texts {delete(t)}
	delete(m.texts)
	delete(m.forms)
	mem.free_bytes(m.memory)
	m^ = {}
}

@(private = "file")
add_mods :: proc(m: ^Loaded_Records, dir: string, imported: bool, order: map[string]u32, mods: ^[dynamic]Mod_File) {
	infos, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
	for fi in infos {
		if !strings.has_suffix(fi.name, ".json") {continue}
		mod := Mod_File{name = strings.trim_suffix(fi.name, ".json"), place = max(u32)}
		if imported {
			plugin := read_forms(m, dir, mod.name) or_continue
			mod.place = order[strings.to_lower(plugin, context.temp_allocator)] or_continue // its plugin is off
		}
		mod.text = read_file(fi.fullpath) or_continue
		append(mods, mod)
	}
}

// read_forms adds the forms of an imported mod, from its .forms or else from its .ids, and gives its plugin.
@(private = "file")
read_forms :: proc(m: ^Loaded_Records, dir, mod: string) -> (plugin: string, ok: bool) {
	path :: proc(dir, mod, ext: string) -> string {
		p, _ := filepath.join({dir, strings.concatenate({mod, ext}, context.temp_allocator)}, context.temp_allocator)
		return p
	}
	if named := path(dir, mod, ".forms"); os.exists(named) {
		text := read_file(named) or_return
		append(&m.texts, text)
		rest := string(text)
		plugin, _ = strings.split_lines_iterator(&rest)
		for line in strings.split_lines_iterator(&rest) {
			id, _, form := strings.partition(line, "\t")
			m.forms[id] = form
		}
		return plugin, true
	}
	text := read_file(path(dir, mod, ".ids")) or_return
	append(&m.texts, text)
	rest := string(text)
	plugin, _ = strings.split_lines_iterator(&rest)
	lines := rest
	bytes := 0
	for _ in strings.split_lines_iterator(&lines) {bytes += len(plugin) + len(":012FCD")}
	b := strings.builder_make(0, bytes)
	for line in strings.split_lines_iterator(&rest) {
		hex, _, named := strings.partition(line, "\t")
		_, _, id := strings.partition(named, "\t")
		at := strings.builder_len(b)
		strings.write_string(&b, plugin)
		strings.write_byte(&b, ':')
		strings.write_string(&b, hex)
		m.forms[id] = strings.to_string(b)[at:] // the builder never grows
	}
	append(&m.texts, b.buf[:])
	return plugin, true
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
merge_mods :: proc(m: ^Loaded_Records, mods: []Mod_File) -> bool {
	bytes, largest, records := len(RPG_SCHEMA_JSON), 0, 0
	for mod in mods {
		bytes += len(mod.text)
		largest = max(largest, len(mod.text))
		records += strings.count(string(mod.text), `"kind"`)
	}
	cap := u32(records + 1024)
	cfg := rpg_ink_config(cap, cap, uint(max(largest + 1, 1 * mem.Megabyte)))
	for room := bytes * 8 + 4 * mem.Megabyte;; room *= 2 {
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
		#partial switch r := ink.add_mod(m.state, mod.name, string(mod.text)); r {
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
	n: u32
	ink.problem_count(m.state, &n)
	for i in 0 ..< n {
		p: ^ink.Problem
		if ink.problem_at(m.state, i, &p) != .Done {break}
		log.warnf("records: %s line %d: %s %s: %s", ink.mod_name(p.mod) if p.mod != nil else "schema", p.line, p.kind, p.id, p.message)
	}
	return false
}
