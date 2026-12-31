package converters

// Opens the magic records of every mod as one merged inklib state, for worldstate.load_magic.

import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import ink "../../inklib/bindings"

// Magic_Records holds the state, and the plugin form ("File.esm:012FCD") behind each imported id.
Magic_Records :: struct {
	state:  ^ink.State,
	forms:  map[string]string, // views into texts
	texts:  [dynamic][]u8,
	memory: []u8,
}

@(private = "file")
Mod_File :: struct {
	name, text: string,
	place:      u32, // its plugin's place in the load order; an authored mod comes after every plugin
}

// open_magic merges the mods of `dirs` (records folders, lowest priority first). A folder that the importer
// wrote gives the files of its MAGIC_DIR, for the plugins in `order` (lower-case file name -> place in the load order);
// any other gives its own .json files.
open_magic :: proc(dirs: []string, order: map[string]u32) -> (m: Magic_Records, ok: bool) {
	mods := make([dynamic]Mod_File, context.temp_allocator)
	for dir in dirs {
		imported, _ := filepath.join({dir, MAGIC_DIR}, context.temp_allocator)
		is_imported := os.is_dir(imported)
		add_mods(&m, imported if is_imported else dir, is_imported, order, &mods)
	}
	slice.stable_sort_by(mods[:], proc(a, b: Mod_File) -> bool {return a.place < b.place})
	if !merge_mods(&m, mods[:]) {
		close_magic(&m)
		return
	}
	return m, true
}

close_magic :: proc(m: ^Magic_Records) {
	for t in m.texts {delete(t)}
	delete(m.texts)
	delete(m.forms)
	mem.free_bytes(m.memory)
	m^ = {}
}

@(private = "file")
add_mods :: proc(m: ^Magic_Records, dir: string, imported: bool, order: map[string]u32, mods: ^[dynamic]Mod_File) {
	infos, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
	for fi in infos {
		if !strings.has_suffix(fi.name, ".json") {continue}
		mod := Mod_File{name = strings.trim_suffix(fi.name, ".json"), place = max(u32)}
		if imported {
			forms_path, _ := filepath.join({dir, strings.concatenate({mod.name, ".forms"}, context.temp_allocator)}, context.temp_allocator)
			forms := read_text(m, forms_path) or_continue
			plugin, _ := strings.split_lines_iterator(&forms)
			mod.place = order[strings.to_lower(plugin, context.temp_allocator)] or_continue // its plugin is off
			for line in strings.split_lines_iterator(&forms) {
				id, _, form := strings.partition(line, "\t")
				m.forms[id] = form
			}
		}
		mod.text = read_text(m, fi.fullpath) or_continue
		append(mods, mod)
	}
}

@(private = "file")
read_text :: proc(m: ^Magic_Records, path: string) -> (string, bool) {
	text, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		log.warnf("records: cannot read %s: %v", path, err)
		return "", false
	}
	append(&m.texts, text)
	return string(text), true
}

// merge_mods opens the state. inklib never allocates, so a state that runs out starts again with twice
// the room.
@(private = "file")
merge_mods :: proc(m: ^Magic_Records, mods: []Mod_File) -> bool {
	bytes, largest, records := len(RPG_SCHEMA_JSON), 0, 0
	for mod in mods {
		bytes += len(mod.text)
		largest = max(largest, len(mod.text))
		records += strings.count(mod.text, `"kind"`)
	}
	cap := u32(records + 1024)
	cfg := rpg_ink_config(cap, cap, uint(max(largest + 1, 1 * mem.Megabyte)))
	for room := bytes * 8 + 4 * mem.Megabyte;; room *= 2 {
		memory, err := mem.alloc_bytes(int(ink.state_size(&cfg)) + room, 16)
		if err != nil {
			log.errorf("records: no memory for %d records", records)
			return false
		}
		mem.free_bytes(m.memory)
		m.memory = memory
		switch open_state(m, &cfg, mods) {
		case .Full:
			if room < 1 * mem.Gigabyte {continue}
			log.errorf("records: %d records do not fit", records)
			return false
		case .Done:
			log.infof("records: %d mod(s), %d magic record(s)", len(mods), records)
			return true
		case .Missing, .Mismatch, .Malformed, .Order, .Refused:
			return report(m)
		}
	}
}

// open_state loads every mod; one that does not load is left out, with a warning.
@(private = "file")
open_state :: proc(m: ^Magic_Records, cfg: ^ink.Config, mods: []Mod_File) -> ink.Result {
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
report :: proc(m: ^Magic_Records) -> bool {
	n: u32
	ink.problem_count(m.state, &n)
	for i in 0 ..< n {
		p: ^ink.Problem
		if ink.problem_at(m.state, i, &p) != .Done {break}
		log.warnf("records: %s line %d: %s %s: %s", ink.mod_name(p.mod) if p.mod != nil else "schema", p.line, p.kind, p.id, p.message)
	}
	return false
}
