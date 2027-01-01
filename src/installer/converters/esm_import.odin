package converters

// Plugins to inklib. Each .esm/.esp/.esl becomes <mod>.json (one mod in RPG_SCHEMA_JSON), <mod>.ids
// (its file name, then its form ids) and blobs/<mod>/ (LAND, NAVM and NAVI subrecords as stored, their
// form ids still local to the plugin: see gamedb.BLOB_PLUGINS). A record is expanded to rows twice, as the
// plugin's masters leave it and as the plugin leaves it; the mod file holds the difference.

import "core:bufio"
import "core:fmt"
import "core:io"
import "core:log"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "core:unicode/utf8"
import "../../formats/esm"
import strtab "../../formats/strings"
import "../../gamedb"
import "../../vfs"

Import_Stats :: struct {
	plugins:   int,
	records:   int, // defines, patches and deletes
	blobs:     int,
	skipped:   int, // records that lack a cell, a topic or a base, or do not decode
	lost_text: int, // string ids in no table
}

// Ink_Id names a record in inklib. The kind of a record type the schema does not hold is its
// signature in lower case.
Ink_Id :: struct {
	kind, id: string,
}

// Id_Map is a <mod>.ids file: a plugin's own forms by their low 24 bits. The first line is the plugin's file name.
Id_Map :: struct {
	text:  []u8,
	forms: map[u32]Ink_Id, // views into text
}

load_id_map :: proc(path: string, allocator := context.allocator) -> (m: Id_Map, ok: bool) {
	text, err := os.read_entire_file(path, allocator)
	if err != nil {return}
	m = {text, make(map[u32]Ink_Id, allocator)}
	rest := string(text)
	for line in strings.split_lines_iterator(&rest) {
		hex, _, named := strings.partition(line, "\t")
		kind, _, id := strings.partition(named, "\t")
		local, is_hex := strconv.parse_uint(hex, 16)
		if is_hex && id != "" {m.forms[u32(local)] = {kind, id}}
	}
	return m, true
}

destroy_id_map :: proc(m: ^Id_Map) {
	delete(m.text, m.forms.allocator)
	delete(m.forms)
	m^ = {}
}

// import_plugins converts `plugins` (file names in `data`, any order) into `out_dir`. Other masters come from
// `data`, then from `master_dirs`, and keep the ids of their .ids file in `out_dir`, then in `id_dirs`. In both
// lists a later folder wins. Localized text comes from Strings/ beside the plugins, then from `archives`.
import_plugins :: proc(
	data: string,
	plugins: []string,
	out_dir: string,
	progress: ^Progress = nil,
	archives: []string = nil,
	master_dirs: []string = nil,
	id_dirs: []string = nil,
) -> (st: Import_Stats, ok: bool) {
	im := Importer{out_dir = out_dir, id_dirs = id_dirs}
	defer for arena in ([]^virtual.Arena{&im.keep, &im.pass, &im.scratch}) {virtual.arena_destroy(arena)}
	if virtual.arena_init_growing(&im.keep) != nil ||
	   virtual.arena_init_growing(&im.pass) != nil ||
	   virtual.arena_init_growing(&im.scratch, 16 * mem.Megabyte) != nil {return}
	context.allocator = virtual.arena_allocator(&im.keep)
	context.temp_allocator = virtual.arena_allocator(&im.scratch)
	defer for p in im.opened {virtual.unmap_file(p.data)}
	defer vfs.destroy(&im.files)

	os.make_directory_all(out_dir)
	if !os.is_dir(out_dir) {
		log.errorf("records: could not create %q", out_dir)
		return
	}
	vfs.mount_loose(&im.files, data)
	#reverse for dir in master_dirs {vfs.mount_loose(&im.files, dir)}
	for a in archives {vfs.mount_archive(&im.files, a)}
	for dir in slice.concatenate([][]string{master_dirs, {data}}) {
		infos, _ := os.read_all_directory_by_path(dir, context.allocator)
		for fi in infos {im.disk[strings.to_lower(fi.name)] = fi.fullpath}
	}
	find_imported(&im)

	masters := make([][]string, len(plugins))
	for name, i in plugins {
		p := open_plugin(&im, name)
		p.converts = true
		masters[i] = p.header.masters
	}
	for i in esm.load_order(plugins, masters) {
		p := open_plugin(&im, plugins[i])
		load_plugin(&im, p)
		if p.data == nil {continue}
		progress_step(progress, "Converting records", len(p.order))
		progress_note(progress, p.name)
		write_plugin(&im, p, progress) or_return
		im.stats.plugins += 1
	}
	if im.stats.lost_text > 0 {log.warnf("records: %d string id(s) are in no string table", im.stats.lost_text)}
	return im.stats, true
}

// ensure_mod_records imports the plugins of `mod_dir` again when the records of one in `out_dir` are missing or
// older than the plugin. The authored .json files in `out_dir` stay as they are.
ensure_mod_records :: proc(
	mod_dir: string,
	plugins: []string,
	out_dir: string,
	archives: []string = nil,
	master_dirs: []string = nil,
	id_dirs: []string = nil,
) -> (imported: bool, ok: bool) {
	if records_are_current(mod_dir, plugins, out_dir) {return false, true}
	_, ok = import_plugins(mod_dir, plugins, out_dir, nil, archives, master_dirs, id_dirs)
	return true, ok
}

@(private = "file")
records_are_current :: proc(mod_dir: string, plugins: []string, out_dir: string) -> bool {
	context.allocator = context.temp_allocator
	ids_files: map[string]string
	add_ids_files(out_dir, &ids_files)
	for plugin in plugins {
		ids := ids_files[strings.to_lower(plugin)] or_return
		source, _ := filepath.join({mod_dir, plugin})
		changed, _ := os.modification_time_by_path(source)
		// The .ids is written last, so it is old or missing after an import that stopped.
		for path in ([]string{strings.concatenate({strings.trim_suffix(ids, ".ids"), ".json"}), ids}) {
			written, err := os.modification_time_by_path(path)
			if err != nil || time.diff(written, changed) > 0 {return false}
		}
	}
	return true
}

// add_ids_files adds each .ids file of `dir` under its plugin's file name, in lower case.
@(private = "file")
add_ids_files :: proc(dir: string, ids_files: ^map[string]string) {
	infos, _ := os.read_all_directory_by_path(dir, context.allocator)
	for fi in infos {
		if filepath.ext(fi.name) != ".ids" {continue}
		if plugin := ids_plugin(fi.fullpath); plugin != "" {ids_files[strings.to_lower(plugin)] = fi.fullpath}
	}
}

// ids_plugin is the plugin that an .ids file names. It reads only the start: Skyrim's file is large.
@(private = "file")
ids_plugin :: proc(path: string) -> string {
	file, err := os.open(path)
	if err != nil {return ""}
	defer os.close(file)
	head: [512]u8
	n, _ := os.read(file, head[:])
	rest := string(head[:max(n, 0)])
	plugin, _ := strings.split_lines_iterator(&rest)
	return "" if strings.contains_rune(plugin, '\t') else strings.clone(plugin)
}

@(private = "file")
Form_ID :: esm.Form_ID // here the slot is an index into Importer.plugins

@(private = "file")
Importer :: struct {
	out_dir:       string,
	id_dirs:       []string, // records folders of other mods
	keep:          virtual.Arena, // the whole import
	pass:          virtual.Arena, // one pass over a plugin
	scratch:       virtual.Arena, // one record
	files:         vfs.VFS,
	disk:          map[string]string, // lower-case file name in the data folder -> its path
	ids_files:     map[string]string, // lower-case file name of an imported plugin -> its .ids
	by_name:       map[string]^Plugin, // lower-case file name
	mods:          map[string]bool, // mod names taken
	opened:        [dynamic]^Plugin,
	plugins:       [dynamic]^Plugin, // masters before their dependents
	ids:           map[Form_ID]string,
	settled:       map[^Plugin][]^Row, // settled_rows of the form being written
	above:         map[Topic_Seen]map[Form_ID]Form_ID, // lines_above of a plugin's topics
	out:           bufio.Writer, // the mod file being written
	stats:         Import_Stats,
}

@(private = "file")
String_Table :: enum {
	Strings,
	DL_Strings,
	IL_Strings,
}

@(private = "file")
Plugin :: struct {
	name, mod: string,
	converts:  bool,
	loaded:    bool,
	index:     u32,
	data:      []u8, // nil for an empty or missing file
	header:    esm.Header,
	fm:        esm.Form_Map,
	masters:   [dynamic]^Plugin,
	view:      []^Plugin, // every master, direct or not, in load order
	text:      [String_Table]map[u32]string,
	records:   map[Form_ID]Located,
	order:     [dynamic]Form_ID, // file order
	children:  map[Form_ID][dynamic]Form_ID, // by cell or topic
	perks:     [dynamic]Form_ID,
}

@(private = "file")
Located :: struct {
	rec:        esm.Record,
	conv:       ^Converter, // nil: the schema has no kind for it
	parent:     Form_ID, // the cell or topic whose GRUP holds it
	world:      Form_ID,
	persistent: bool,
}

// --- loading ---

// find_imported finds the plugins that have an .ids file, and takes every mod name in use: inklib refuses a
// second mod of one name, and an authored mod must not be written over.
@(private = "file")
find_imported :: proc(im: ^Importer) {
	for dir in slice.concatenate([][]string{im.id_dirs, {im.out_dir}}) {
		add_ids_files(dir, &im.ids_files)
		infos, _ := os.read_all_directory_by_path(dir, context.allocator)
		for fi in infos {
			switch filepath.ext(fi.name) {
			case ".json", ".ids": im.mods[strings.to_lower(filepath.stem(fi.name))] = true
			}
		}
	}
}

@(private = "file")
open_plugin :: proc(im: ^Importer, file: string) -> ^Plugin {
	key := strings.to_lower(file)
	if p, seen := im.by_name[key]; seen {return p}
	p := new(Plugin)
	im.by_name[key] = p
	append(&im.opened, p)
	p.name = strings.clone(file)
	ids, imported := im.ids_files[key]
	p.mod = filepath.stem(ids) if imported else mod_name(im, file)
	p.index = esm.INVALID_SLOT
	path, found := im.disk[key]
	if !found {return p}
	data, err := virtual.map_file(path, {.Read})
	if err != nil {return p} // an empty file does not map
	header, ok := esm.parse_header(data)
	if !ok {
		log.warnf("records: %s is not a plugin", file)
		virtual.unmap_file(data)
		return p
	}
	p.data, p.header = data, header
	return p
}

// load_plugin reads a plugin's records and names its forms, masters first.
@(private = "file")
load_plugin :: proc(im: ^Importer, p: ^Plugin) {
	if p.loaded {return}
	p.loaded = true
	view := make([dynamic]^Plugin)
	for name, i in p.header.masters {
		m := open_plugin(im, name)
		load_plugin(im, m)
		if i < len(p.fm.slot) {p.fm.slot[i] = m.index}
		if m.index == esm.INVALID_SLOT || slice.contains(p.masters[:], m) {continue} // a master cycle
		append(&p.masters, m)
		for q in m.view {if !slice.contains(view[:], q) {append(&view, q)}}
		if !slice.contains(view[:], m) {append(&view, m)}
	}
	slice.sort_by(view[:], proc(a, b: ^Plugin) -> bool {return a.index < b.index})
	p.view = view[:]
	p.index = u32(len(im.plugins))
	append(&im.plugins, p)
	for i in len(p.header.masters) ..< len(p.fm.slot) {p.fm.slot[i] = p.index}

	esm.walk(p.data, locate, p, &p.fm)
	if p.header.localized {load_text(im, p)}
	if !p.converts && load_ids(im, p) {return}
	if p.data == nil {
		if !p.converts {log.warnf("records: master %s and its .ids are missing", p.name)}
		return
	}
	name_forms(im, p)
}

@(private = "file")
locate :: proc(rec: esm.Record, ctx: esm.Walk_Context, user: rawptr) -> bool {
	p := cast(^Plugin)user
	if rec.form_id == 0 {return true}
	loc := Located{rec = rec, conv = converter_of(rec.type), world = ctx.world_form_id, persistent = !ctx.temporary}
	switch rec.type {
	case "REFR", "ACHR", "PHZD", "LAND", "NAVM":
		loc.parent = ctx.cell_form_id
	case "INFO":
		loc.parent = ctx.topic_form_id
	case "PERK":
		append(&p.perks, rec.form_id)
	}
	earlier, again := p.records[rec.form_id]
	if !again {append(&p.order, rec.form_id)}
	if loc.parent != 0 && (!again || earlier.parent != loc.parent) {
		if loc.parent not_in p.children {p.children[loc.parent] = make([dynamic]Form_ID)}
		append(&p.children[loc.parent], rec.form_id)
	}
	p.records[rec.form_id] = loc
	return true
}

// children_of copies the list out of the map first: a range over a missing key's list reads nil.
@(private = "file")
children_of :: proc(p: ^Plugin, parent: Form_ID) -> []Form_ID {
	children := p.children[parent]
	return children[:]
}

@(private = "file")
load_text :: proc(im: ^Importer, p: ^Plugin) {
	suffixes := [String_Table]string{.Strings = "STRINGS", .DL_Strings = "DLSTRINGS", .IL_Strings = "ILSTRINGS"}
	for suffix, table in suffixes {
		path := fmt.tprintf("Strings/%s_English.%s", filepath.stem(p.name), suffix)
		data := vfs.read(&im.files, path, context.temp_allocator) or_continue
		p.text[table], _ = strtab.parse(data, .Plain if table == .Strings else .Lengthed)
	}
	free_all(context.temp_allocator)
}

@(private = "file")
load_ids :: proc(im: ^Importer, p: ^Plugin) -> bool {
	path := im.ids_files[strings.to_lower(p.name)] or_return
	map_ := load_id_map(path) or_return
	for local, named in map_.forms {im.ids[Form_ID(p.index) << 32 | Form_ID(local)] = named.id}
	return true
}

// name_forms gives each of the plugin's own forms its inklib id. A link holds no kind, so an id is
// unique in its mod.
@(private = "file")
name_forms :: proc(im: ^Importer, p: ^Plugin) {
	taken := make(map[string]bool, virtual.arena_allocator(&im.pass))
	defer virtual.arena_free_all(&im.pass)
	for form in p.order {
		if u32(form >> 32) != p.index {continue}
		defer free_all(context.temp_allocator)
		hex := fmt.tprintf("%06x", u32(form))
		name := hex
		if fl, _, ok := esm.fields(p.records[form].rec, context.temp_allocator); ok {
			if s := edid_slug(p.mod, esm.editor_id(fl), hex); s != "" {name = s}
		}
		id := fmt.tprintf("%s/%s", p.mod, name)
		for n := 1; taken[id]; n += 1 {
			id = fmt.tprintf("%s/%s_%s", p.mod, name, hex) if n == 1 else fmt.tprintf("%s/%s_%s_%d", p.mod, name, hex, n)
		}
		id = strings.clone(id)
		taken[id] = true
		im.ids[form] = id
	}
}

MAX_MOD_NAME :: 64
MAX_FORM_ID :: 128 // inklib's default id length

// mod_name is a file's stem as an inklib mod name. The second plugin of one stem adds its extension.
@(private = "file")
mod_name :: proc(im: ^Importer, file: string) -> string {
	base := slug(filepath.stem(file), "_-")
	base = base[:min(len(base), MAX_MOD_NAME)]
	name := base
	for n := 1; name == "" || im.mods[name]; n += 1 {
		ext := slug(strings.trim_prefix(filepath.ext(file), "."), "")
		name = fmt.aprintf("%s_%s", base, ext) if n == 1 else fmt.aprintf("%s_%s%d", base, ext, n)
	}
	im.mods[name] = true
	return name
}

@(private = "file")
edid_slug :: proc(mod, edid, hex: string) -> string {
	s := strings.trim(slug(edid, "_.-", context.temp_allocator), "./")
	if len(mod) + 1 + len(s) <= MAX_FORM_ID {return s}
	return fmt.tprintf("%s_%s", s[:MAX_FORM_ID - len(mod) - len(hex) - 2], hex)
}

// slug lowers `s` and turns each character outside a-z 0-9 and `extra` into '_'.
@(private = "file")
slug :: proc(s, extra: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for r in s {
		switch r {
		case 'a' ..= 'z', '0' ..= '9':
			strings.write_rune(&b, r)
		case 'A' ..= 'Z':
			strings.write_rune(&b, r + 'a' - 'A')
		case:
			strings.write_rune(&b, r if strings.contains_rune(extra, r) else '_')
		}
	}
	return strings.to_string(b)
}

// --- looking records up ---

// Seen is a point in the load order: after a plugin's masters, or after the plugin too.
@(private = "file")
Seen :: struct {
	by:   ^Plugin,
	self: bool,
}

// latest is the winning version of a form there, and the plugin that holds it.
@(private = "file")
latest :: proc(seen: Seen, form: Form_ID) -> (holder: ^Plugin, loc: Located, ok: bool) {
	if seen.self {
		if own, held := seen.by.records[form]; held {return seen.by, own, true}
	}
	#reverse for q in seen.by.view {
		if own, held := q.records[form]; held {return q, own, true}
	}
	return
}

@(private = "file")
is_deleted :: proc(loc: Located) -> bool {
	return loc.rec.flags & gamedb.REFR_DELETED != 0
}

// is_unread: the form's own plugin has no records here, so only its id is known.
@(private = "file")
is_unread :: proc(im: ^Importer, form: Form_ID) -> bool {
	slot := int(form >> 32)
	return slot < len(im.plugins) && im.plugins[slot].data == nil
}

@(private = "file")
is_alive :: proc(im: ^Importer, seen: Seen, form: Form_ID) -> bool {
	_, loc, ok := latest(seen, form)
	if !ok {return is_unread(im, form)}
	return !is_deleted(loc) && (loc.parent == 0 || is_alive(im, seen, loc.parent))
}

// id_of is a form's inklib id, "" for a null form. A form with no record gets the id an unnamed one has.
@(private = "file")
id_of :: proc(im: ^Importer, form: Form_ID) -> string {
	slot, local := int(form >> 32), u32(form) & 0xFFFFFF
	if form == 0 || local == 0xFFFFFF || slot >= len(im.plugins) {return ""}
	if id, named := im.ids[form]; named {return id}
	return fmt.aprintf("%s/%06x", im.plugins[slot].mod, local)
}

@(private = "file")
linked_form :: proc(holder: ^Plugin, loc: Located, tag: string) -> Form_ID {
	fl, _, _ := esm.fields(loc.rec)
	raw, _ := esm.subrecord_formid(fl, tag)
	return esm.remap_form(&holder.fm, raw)
}

MAX_CHAIN :: 64 // stops a loop of links

@(private = "file")
Topic_Seen :: struct {
	seen:  Seen,
	topic: Form_ID,
}

// line_above is the INFO that the game tries before `info`, 0 when it is the first of its topic. Inklib puts
// all lines with one `after` before the lines that follow those, so each line names the one right above it.
@(private = "file")
line_above :: proc(im: ^Importer, seen: Seen, topic, info: Form_ID) -> Form_ID {
	key := Topic_Seen{seen, topic}
	if key not_in im.above {im.above[key] = lines_above(im, seen, topic)}
	return im.above[key][info]
}

@(private = "file")
lines_above :: proc(im: ^Importer, seen: Seen, topic: Form_ID) -> map[Form_ID]Form_ID {
	lines := make([dynamic]Form_ID)
	add :: proc(seen: Seen, topic: Form_ID, children: []Form_ID, lines: ^[dynamic]Form_ID) {
		for info in children {
			_, loc, _ := latest(seen, info)
			if loc.parent == topic && !is_deleted(loc) && !slice.contains(lines[:], info) {append(lines, info)}
		}
	}
	for q in seen.by.view {add(seen, topic, children_of(q, topic), &lines)}
	if seen.self {add(seen, topic, children_of(seen.by, topic), &lines)}
	slice.sort(lines[:])

	previous := make(map[Form_ID]Form_ID)
	for info in lines {previous[info] = previous_info(im, seen, info)}
	above := make(map[Form_ID]Form_ID, virtual.arena_allocator(&im.pass))
	last: Form_ID
	for info in gamedb.chain_order(lines[:], previous) {
		unread := previous[info] != 0 && is_unread(im, previous[info]) // its master's order is not known
		above[info] = previous[info] if unread else last
		last = info
	}
	return above
}

// previous_info is the living INFO above `info` in its topic, 0 when it is first.
@(private = "file")
previous_info :: proc(im: ^Importer, seen: Seen, info: Form_ID) -> Form_ID {
	holder, loc, ok := latest(seen, info)
	if !ok {return 0}
	topic := loc.parent
	at := info
	for _ in 0 ..< MAX_CHAIN {
		prev := linked_form(holder, loc, "PNAM")
		if prev == 0 || prev == at {return 0}
		holder, loc, ok = latest(seen, prev)
		if !ok {return prev if is_unread(im, prev) && prev in im.ids else 0}
		if loc.parent != topic {return 0}
		if !is_deleted(loc) {return prev}
		at = prev
		#reverse for q in seen.by.view { // a deleted record has no fields: its last full version has the link
			old := q.records[prev] or_continue
			if !is_deleted(old) {
				holder, loc = q, old
				break
			}
		}
	}
	return 0
}

// rank_count is how many ranks a perk has from this one on. The authored count is not reliable (see
// esm.perk_header).
@(private = "file")
rank_count :: proc(im: ^Importer, seen: Seen, perk: Form_ID) -> (n: int) {
	at := perk
	for n < MAX_CHAIN {
		holder, loc, ok := latest(seen, at)
		if !ok || loc.rec.type != "PERK" || is_deleted(loc) {break}
		n += 1
		next := linked_form(holder, loc, "NNAM")
		if next == 0 || next == at {break}
		at = next
	}
	return
}

// --- rows ---

@(private = "file")
Json_Field :: struct {
	name, json: string,
}

@(private = "file")
Obj :: struct {
	fields: [dynamic]Json_Field,
}

@(private = "file")
Row :: struct {
	using obj: Obj,
	kind, id:  string, // id is "" until name_entries, for a list entry
	key:       string, // a list entry's item, or what a perk entry does; "" for a row that is neither
}

// View is one plugin's version of a record while its rows are made.
@(private = "file")
View :: struct {
	im:     ^Importer,
	seen:   Seen,
	holder: ^Plugin,
	form:   Form_ID,
	loc:    Located,
	fl:     []esm.Field,
	rows:   [dynamic]^Row, // the record's own row first
	broken: bool,
}

// expand is a form's rows at `seen`: none when it is missing or deleted there.
@(private = "file")
expand :: proc(im: ^Importer, seen: Seen, form: Form_ID) -> (rows: []^Row, broken: bool) {
	holder, loc, ok := latest(seen, form)
	if !ok || loc.conv == nil || !is_alive(im, seen, form) {return}
	v := View{im = im, seen = seen, holder = holder, form = form, loc = loc}
	v.fl, _, ok = esm.fields(loc.rec)
	if !ok {return nil, true}
	r := add_row(&v, loc.conv.kind, id_of(im, form))
	read_shared(&v, r)
	if loc.conv.read != nil {loc.conv.read(&v, r)}
	if v.broken {return nil, true}
	name_entries(&v)
	return v.rows[:], false
}

@(private = "file")
add_row :: proc(v: ^View, kind, id: string) -> ^Row {
	r := new(Row)
	r.kind, r.id = kind, id
	append(&v.rows, r)
	return r
}

// numbered_child is the child row of a record's own number (a stage, an alias), made once.
@(private = "file")
numbered_child :: proc(v: ^View, kind, number_field: string, #any_int number: int) -> ^Row {
	id := fmt.aprintf("%s/%d", v.rows[0].id, number)
	if r := find_row(v.rows[:], kind, id); r != nil {return r}
	r := add_row(v, kind, id)
	put_text(r, v.rows[0].kind, v.rows[0].id)
	put_int(r, number_field, number)
	return r
}

// list_entry adds a row of a list; an item with no id (a null form) adds none.
@(private = "file")
list_entry :: proc(v: ^View, kind, item_field, id: string) -> ^Row {
	if id == "" {return nil}
	r := add_row(v, kind, "")
	r.key = id
	put_text(r, v.rows[0].kind, v.rows[0].id)
	put_text(r, item_field, id)
	return r
}

// ORDERED_ENTRIES are the list entries whose place says something, a fragment's perk entry too.
@(private = "file")
ORDERED_ENTRIES := [?]string{"form_list_entry", "story_node_quest", "perk_entry"}

// name_entries gives list entries their ids: <list>/<n> in the plugin that defines the list. In an
// override, an entry the masters have keeps its id and a new one is <list>/<mod>-<n>, so two mods
// that add entries never write the same one.
@(private = "file")
name_entries :: proc(v: ^View) {
	entries := make([dynamic]^Row)
	for r in v.rows {if r.key != "" {append(&entries, r)}}
	if len(entries) == 0 {return}
	list := v.rows[0].id
	old: []^Row
	if u32(v.form >> 32) != v.holder.index {old = settled_rows(v.im, v.holder, v.form)}

	taken: map[string]bool
	for whole in ([]bool{true, false}) { // the same entry first, then the same item
		for r in entries {
			if r.id != "" {continue}
			for o in old {
				if o.key != r.key || taken[o.id] || (whole && !same_fields(r, o)) {continue}
				r.id = o.id
				taken[o.id] = true
				break
			}
		}
	}
	for r, i in entries {
		if r.id == "" {r.id = fmt.aprintf("%s/%d", list, i) if old == nil else fmt.aprintf("%s/%s-%d", list, v.holder.mod, i)}
		if i > 0 && slice.contains(ORDERED_ENTRIES[:], r.kind) {put_text(r, "after", entries[i - 1].id)}
	}
}

@(private = "file")
same_fields :: proc(r, o: ^Row) -> bool {
	for f in r.fields {if get(o, f.name) != f.json {return false}}
	return true
}

@(private = "file")
find_row :: proc(rows: []^Row, kind, id: string) -> ^Row {
	for r in rows {if r.id == id && r.kind == kind {return r}}
	return nil
}

// --- JSON values ---

@(private = "file")
get :: proc(o: ^Obj, name: string) -> string {
	for f in o.fields {if f.name == name {return f.json}}
	return ""
}

@(private = "file")
put :: proc(o: ^Obj, name, json: string) {
	for &f in o.fields {
		if f.name == name {
			f.json = json
			return
		}
	}
	append(&o.fields, Json_Field{name, json})
}

@(private = "file")
put_text :: proc(o: ^Obj, name, text: string) {
	if text != "" {put(o, name, quote(text))}
}

@(private = "file")
put_int :: proc(o: ^Obj, name: string, #any_int n: int) {put(o, name, fmt.aprint(n))}

// put_some leaves out 0, which an unset number reads as.
@(private = "file")
put_some :: proc {
	put_some_int,
	put_some_num,
}

@(private = "file")
put_some_int :: proc(o: ^Obj, name: string, #any_int n: int) {if n != 0 {put_int(o, name, n)}}

@(private = "file")
put_some_num :: proc(o: ^Obj, name: string, n: f32) {if n != 0 {put_num(o, name, n)}}

// put_index leaves out -1, which is none.
@(private = "file")
put_index :: proc(o: ^Obj, name: string, #any_int n: int) {if n != -1 {put_int(o, name, n)}}

@(private = "file")
put_num :: proc(o: ^Obj, name: string, n: f32) {put(o, name, number(n))}

@(private = "file")
put_bool :: proc(o: ^Obj, name: string, b: bool) {put(o, name, "true" if b else "false")}

@(private = "file")
put_true :: proc(o: ^Obj, name: string, b: bool) {if b {put(o, name, "true")}}

// put_choice leaves out an index the format does not define.
@(private = "file")
put_choice :: proc(o: ^Obj, name: string, #any_int i: int, choices: []string) {
	if i >= 0 && i < len(choices) {put_text(o, name, choices[i])}
}

@(private = "file")
put_enum :: proc(o: ^Obj, name: string, value: $E, names: ^[E]string) {put_choice(o, name, value, slice.enumerated_array(names))}

@(private = "file")
put_list :: proc(o: ^Obj, name: string, items: []string) {
	if len(items) > 0 {put(o, name, list(items))}
}

@(private = "file")
put_ints :: proc(o: ^Obj, name: string, values: []u8) {
	items := make([]string, len(values))
	for n, i in values {items[i] = fmt.aprint(n)}
	put_list(o, name, items)
}

@(private = "file")
put_form :: proc(v: ^View, o: ^Obj, name: string, form: $F) {put_text(o, name, form_id(v, form))}

@(private = "file")
put_link :: proc(v: ^View, o: ^Obj, name, tag: string) {put_link_in(v, o, name, tag, v.fl)}

@(private = "file")
put_link_in :: proc(v: ^View, o: ^Obj, name, tag: string, fields: []esm.Field) {
	raw, _ := esm.subrecord_formid(fields, tag)
	put_form(v, o, name, raw)
}

@(private = "file")
put_forms :: proc(v: ^View, o: ^Obj, name: string, forms: []$F) {
	items := make([dynamic]string)
	for form in forms {if id := form_id(v, form); id != "" {append(&items, quote(id))}}
	put_list(o, name, items[:])
}

@(private = "file")
put_vec3 :: proc(o: ^Obj, name: string, p: [3]f32) {
	xyz: Obj
	put_num(&xyz, "x", p.x)
	put_num(&xyz, "y", p.y)
	put_num(&xyz, "z", p.z)
	put(o, name, object(&xyz))
}

// put_decoded writes what gamedb decodes from the record: the fields of its struct.
@(private = "file")
put_decoded :: proc(v: ^View, r: ^Row, decode: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> ($T, bool)) {
	x, ok := decode(v.fl, &v.holder.fm, context.allocator)
	if ok {put_members(v, r, x)}
}

// put_members writes a struct's members as gamedb.read_fields reads them.
@(private = "file")
put_members :: proc(v: ^View, o: ^Obj, x: any) {
	for member in reflect.struct_fields_zipped(x.id) {
		value := any{rawptr(uintptr(x.data) + member.offset), member.type.id}
		if value.id == []gamedb.Condition {put_conditions(v, o, member.name, v.fl)} else {put_value(v, o, gamedb.field_key(member.name), value)}
	}
}

// put_object writes a struct also when all its members are zero.
@(private = "file")
put_object :: proc(v: ^View, o: ^Obj, name: string, x: any) {
	inner: Obj
	put_members(v, &inner, x)
	put(o, name, object(&inner))
}

// put_value leaves out a zero value.
@(private = "file")
put_value :: proc(v: ^View, o: ^Obj, name: string, x: any) {
	items := make([dynamic]string)
	#partial switch _ in reflect.type_info_base(type_info_of(x.id)).variant {
	case ^reflect.Type_Info_Struct:
		inner: Obj
		put_members(v, &inner, x)
		if len(inner.fields) > 0 {put(o, name, object(&inner))}
		return
	case ^reflect.Type_Info_Array, ^reflect.Type_Info_Enumerated_Array:
		if mem.check_zero(reflect.as_bytes(x)) {return}
		for item in gamedb.array_items(x) {append(&items, value_json(v, item))}
	case ^reflect.Type_Info_Slice:
		for i in 0 ..< reflect.length(x) {append(&items, value_json(v, reflect.index(x, i)))}
	case ^reflect.Type_Info_String:
		put_text(o, name, x.(string))
		return
	case:
		if !mem.check_zero(reflect.as_bytes(x)) {put(o, name, value_json(v, x))}
		return
	}
	put_list(o, name, items[:])
}

@(private = "file")
value_json :: proc(v: ^View, x: any) -> string {
	switch value in x {
	case Form_ID:
		id := form_id(v, value)
		return quote(id if id != "" else gamedb.NO_FORM)
	case string: return quote(value)
	case bool:   return "true" if value else "false"
	case f32:    return number(value)
	}
	#partial switch _ in reflect.type_info_base(type_info_of(x.id)).variant {
	case ^reflect.Type_Info_Enum:
		return quote(gamedb.enum_key(x))
	case ^reflect.Type_Info_Struct:
		o: Obj
		put_members(v, &o, x)
		return object(&o)
	}
	n, _ := reflect.as_i64(x)
	return fmt.aprint(n)
}

@(private = "file")
put_lstring :: proc(v: ^View, o: ^Obj, name, tag: string, table: String_Table) {
	if f, ok := esm.find_field(v.fl, tag); ok {put_text(o, name, lstring(v, f, table))}
}

// form_id is the inklib id of a form as the plugin stores it, or of a remapped one.
@(private = "file")
form_id :: proc {
	raw_form_id,
	global_form_id,
}

@(private = "file")
raw_form_id :: proc(v: ^View, raw: u32) -> string {return global_form_id(v, esm.remap_form(&v.holder.fm, raw))}

@(private = "file")
global_form_id :: proc(v: ^View, form: Form_ID) -> string {return id_of(v.im, form)}

// lstring reads a text subrecord. `table` is where its kind of text is; some ids are in another one.
@(private = "file")
lstring :: proc(v: ^View, f: esm.Field, table: String_Table) -> string {
	if !v.holder.header.localized {return esm.cstr(f.data)}
	id, ok := esm.lstring_id(f)
	if !ok || id == 0 {return ""}
	if text, found := v.holder.text[table][id]; found {return text}
	for t in v.holder.text {if text, found := t[id]; found {return text}}
	v.im.stats.lost_text += 1
	return ""
}

@(private = "file")
object :: proc(o: ^Obj) -> string {
	b := strings.builder_make()
	strings.write_byte(&b, '{')
	for f, i in o.fields {fmt.sbprintf(&b, "%s\"%s\": %s", ", " if i > 0 else "", f.name, f.json)}
	strings.write_byte(&b, '}')
	return strings.to_string(b)
}

@(private = "file")
list :: proc(items: []string) -> string {
	return strings.concatenate({"[", strings.join(items, ", "), "]"})
}

// number is the shortest text that reads back as `n`. JSON has no infinity or NaN: they are 0.
@(private = "file")
number :: proc(n: f32) -> string {
	if math.is_nan(n) || math.is_inf(n) {return "0"}
	buf: [64]u8
	return strings.clone(strings.trim_prefix(strconv.write_float(buf[:], f64(n), 'g', -1, 32), "+"))
}

@(private = "file")
quote :: proc(s: string) -> string {
	b := strings.builder_make(0, len(s) + 2)
	strings.write_byte(&b, '"')
	for c in transmute([]u8)(s if utf8.valid_string(s) else from_cp1252(s)) {
		switch c {
		case '"', '\\':
			strings.write_byte(&b, '\\')
			strings.write_byte(&b, c)
		case 0: // inklib refuses a mod with a NUL in it
		case 1 ..< ' ', 0x7F:
			fmt.sbprintf(&b, "\\u%04x", c)
		case:
			strings.write_byte(&b, c)
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

// LE plugins and string tables are Windows-1252. Its characters differ from Latin-1 at 0x80..0x9F.
@(private = "file")
from_cp1252 :: proc(s: string) -> string {
	@(static, rodata)
	high := [32]rune {
		0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
		0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
	}
	b := strings.builder_make()
	for c in transmute([]u8)s {strings.write_rune(&b, high[c - 0x80] if c >= 0x80 && c < 0xA0 else rune(c))}
	return strings.to_string(b)
}

// --- parts that several records share ---

@(private = "file")
Shared :: enum {
	Name, // FULL
	Description, // DESC
	Keywords,
	Worth, // gold value and weight
	Enchantment,
	Effects,
	Scripts,
	Base, // mesh, box, sounds and destruction
}

@(private = "file")
Converter :: struct {
	type, kind: string,
	shared:     bit_set[Shared],
	read:       proc(v: ^View, r: ^Row),
}

@(private = "file")
ITEM :: bit_set[Shared]{.Name, .Description, .Keywords, .Worth, .Scripts}

// OTHER is a record with no kind of its own that scripts or placements use.
@(private = "file")
OTHER :: ITEM + {.Base}

@(private = "file")
CONVERTERS := [?]Converter {
	{"REFR", "placement", {.Name, .Scripts}, read_placement},
	{"ACHR", "placement", {.Name, .Scripts}, read_placement},
	{"PHZD", "placement", {.Name, .Scripts}, read_placement},
	{"INFO", "dialogue_info", {.Scripts}, read_info},
	{"CELL", "cell", {.Name}, read_cell},
	{"WRLD", "worldspace", {.Name}, read_worldspace},
	{"LCTN", "location", {.Name, .Keywords}, read_location},
	{"ECZN", "encounter_zone", {}, read_encounter_zone},
	{"WTHR", "weather", {}, read_weather},
	{"CLMT", "climate", {}, read_climate},
	{"REGN", "region", {}, read_region},
	{"LTEX", "land_texture", {}, read_land_texture},
	{"TXST", "texture_set", {}, read_texture_set},
	{"GRAS", "grass", {}, read_grass},
	{"KYWD", "keyword", {}, nil},
	{"GLOB", "global", {}, read_global},
	{"EQUP", "equip_type", {}, read_equip_type},
	{"MOVT", "movement_type", {}, read_movement_type},
	{"VTYP", "voice_type", {}, read_voice_type},
	{"MGEF", "magic_effect", {.Name, .Keywords, .Scripts}, read_magic_effect},
	{"SPEL", "spell", {.Name, .Description, .Keywords, .Effects}, read_spell},
	{"SHOU", "shout", {.Name, .Description}, read_shout},
	{"ENCH", "enchantment", {.Name, .Effects}, read_enchantment},
	{"PERK", "perk", {.Name, .Scripts}, read_perk},
	{"RACE", "race", {.Name, .Description, .Keywords}, read_race},
	{"CLAS", "class", {.Name, .Description}, read_class},
	{"FACT", "faction", {.Name}, read_faction},
	{"NPC_", "actor_base", {.Name, .Keywords, .Scripts}, read_actor},
	{"WEAP", "weapon", ITEM + {.Base, .Enchantment}, read_weapon},
	{"AMMO", "weapon", ITEM + {.Base}, read_weapon},
	{"ARMO", "armor", ITEM + {.Base, .Enchantment}, read_armor},
	{"ALCH", "consumable", ITEM + {.Base, .Effects}, read_consumable},
	{"INGR", "consumable", ITEM + {.Base, .Effects}, read_consumable},
	{"SCRL", "consumable", ITEM + {.Base, .Effects}, read_consumable},
	{"CONT", "container", {.Name, .Base, .Scripts}, read_container},
	{"LVLI", "leveled_list", {}, read_leveled_list},
	{"LVLN", "leveled_list", {}, read_leveled_list},
	{"LVSP", "leveled_list", {}, read_leveled_list},
	{"FLST", "form_list", {}, read_form_list},
	{"OTFT", "outfit", {}, read_outfit},
	{"COBJ", "recipe", {}, read_recipe},
	{"QUST", "quest", {.Name, .Scripts}, read_quest},
	{"DLBR", "dialogue_branch", {}, read_branch},
	{"DIAL", "dialogue_topic", {.Name}, read_topic},
	{"SCEN", "scene", {.Scripts}, read_scene},
	{"SMBN", "story_node", {}, read_story_node},
	{"SMQN", "story_node", {}, read_story_node},
	{"SMEN", "story_node", {}, read_story_node},
	{"PACK", "ai_package", {.Scripts}, read_package},
	{"MESG", "message", {.Name, .Description}, read_message},
	{"ACTI", "other_form", OTHER, read_other},
	{"APPA", "other_form", OTHER, read_other},
	{"BOOK", "other_form", OTHER, read_other},
	{"DOOR", "other_form", OTHER, read_other},
	{"FLOR", "other_form", OTHER, read_other},
	{"FURN", "other_form", OTHER, read_other},
	{"KEYM", "other_form", OTHER, read_other},
	{"LIGH", "other_form", OTHER, read_other},
	{"MISC", "other_form", OTHER, read_other},
	{"MSTT", "other_form", OTHER, read_other},
	{"SLGM", "other_form", OTHER, read_other},
	{"STAT", "other_form", {.Base}, read_other},
	{"TACT", "other_form", OTHER, read_other},
	{"TREE", "other_form", OTHER, read_other},
	{"IDLM", "other_form", {}, read_other},
	{"SPGD", "other_form", {}, read_other},
	{"PROJ", "projectile", {.Name, .Base}, read_projectile},
	{"HAZD", "hazard", {.Name, .Base}, read_hazard},
	{"EFSH", "effect_shader", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.effect_shader_from)}},
	{"ARTO", "art_object", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.art_object_from)}},
	{"IPCT", "impact", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.impact_from)}},
	{"IPDS", "impact_set", {}, read_impact_set},
	{"IMAD", "imod", {}, read_imod},
	{"RFCT", "visual_effect", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.visual_effect_from)}},
	{"SNDR", "sound_descriptor", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.sound_from)}},
	{"SOUN", "sound_marker", {}, proc(v: ^View, r: ^Row) {put_link(v, r, "sound", "SDSC")}},
	{"SNCT", "sound_category", {}, read_sound_category},
	{"SOPM", "sound_output", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.sound_output_from)}},
	{"ASPC", "acoustic_space", {}, proc(v: ^View, r: ^Row) {put_link(v, r, "loop", "SNAM")}},
	{"MUSC", "music_type", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.music_type_from)}},
	{"MUST", "music_track", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.music_track_from)}},
	{"AVIF", "actor_value_info", {.Name, .Description}, read_actor_value},
	{"GMST", "game_setting", {}, read_game_setting},
	{"LSCR", "load_screen", {}, proc(v: ^View, r: ^Row) {put_lstring(v, r, "description", "DESC", .Strings)}},
	{"DOBJ", "default_objects", {}, read_default_objects},
	{"RELA", "relationship", {}, proc(v: ^View, r: ^Row) {put_decoded(v, r, gamedb.relationship_from)}},
	{"ASTP", "association", {}, read_association},
}

@(private = "file")
converter_of :: proc(type: string) -> ^Converter {
	for &c in CONVERTERS {if c.type == type {return &c}}
	return nil
}

@(private = "file")
read_shared :: proc(v: ^View, r: ^Row) {
	shared := v.loc.conv.shared
	if r.kind != "dialogue_info" {put_text(r, "editor_id", esm.editor_id(v.fl))}
	if .Name in shared {put_lstring(v, r, "name", "FULL", .Strings)}
	if .Description in shared {put_lstring(v, r, "description", "DESC", .DL_Strings)}
	if .Keywords in shared {put_forms(v, r, "keywords", esm.keywords(v.fl))}
	if .Worth in shared {
		if value, weight, ok := esm.item_value_weight(v.loc.rec.type, v.fl); ok {
			put_int(r, "value", value)
			put_num(r, "weight", weight)
		}
	}
	if .Enchantment in shared {put_link(v, r, "enchantment", "EITM")}
	if .Effects in shared {put_effects(v, r)}
	if .Base in shared {put_base(v, r)}
	if .Scripts in shared {
		scripts := scripts_of(v)
		put_scripts(v, r, scripts.scripts)
		put_fragments(v, r, scripts)
	}
}

@(private = "file")
put_base :: proc(v: ^View, r: ^Row) {
	type, fm := v.loc.rec.type, &v.holder.fm
	put_text(r, "model", gamedb.base_model(type, v.fl))
	if models, n := esm.lod_model_paths(v.fl); n > 0 {
		paths := make([]string, len(models)) // the place of a path is its distance
		for m, i in models {paths[i] = quote(m)}
		put_list(r, "lod_models", paths)
	}
	if box, ok := esm.object_box(v.fl); ok {
		put_vec3(r, "bounds_min", box[0])
		put_vec3(r, "bounds_max", box[1])
	}
	put_value(v, r, "base_sounds", gamedb.base_sounds_from(type, v.fl, fm))
	switch type {
	case "ACTI", "FURN", "MSTT", "CONT", "DOOR":
		if d, ok := gamedb.destructible_from(v.fl, fm); ok {put_object(v, r, "destructible", d)}
	}
}

@(private = "file")
put_effects :: proc(v: ^View, r: ^Row) {
	effects := esm.effect_items(v.fl)
	items := make([dynamic]string)
	for f, i in v.fl {
		if f.type != "EFID" || len(f.data) < 4 {continue}
		e := effects[0]
		effects = effects[1:]
		if form_id(v, e.effect) == "" {continue}
		o: Obj
		put_form(v, &o, "effect", e.effect)
		put_num(&o, "magnitude", e.magnitude)
		put_int(&o, "area", e.area)
		put_int(&o, "duration", e.duration)
		conditions_at := i + 2 if i + 1 < len(v.fl) && v.fl[i + 1].type == "EFIT" else i + 1
		put_conditions(v, &o, "conditions", esm.condition_run(v.fl, conditions_at))
		append(&items, object(&o))
	}
	put_list(r, "effects", items[:])
}

// put_conditions writes the CTDAs of `fields`: all of the groups must hold, and any item of a group.
// An Or flag joins a condition to the next one.
@(private = "file")
put_conditions :: proc(v: ^View, o: ^Obj, name: string, fields: []esm.Field, stop_at := "") {
	conditions := esm.conditions(fields, stop_at = stop_at)
	groups := make([dynamic]string)
	items := make([dynamic]string)
	for c, i in conditions {
		append(&items, condition_leaf(v, c))
		if .Or in c.flags && i + 1 < len(conditions) {continue}
		group: Obj
		put_text(&group, "mode", "any")
		put_list(&group, "items", items[:])
		append(&groups, object(&group))
		clear(&items)
	}
	if len(groups) == 0 {return}
	expr: Obj
	put_text(&expr, "mode", "all")
	put_list(&expr, "groups", groups[:])
	put(o, name, object(&expr))
}

// A parameter that is not a form is its number as text.
@(private = "file")
condition_leaf :: proc(v: ^View, c: esm.Condition) -> string {
	o: Obj
	fn := esm.condition_function(c.function)
	known := fn.name != ""
	put_text(&o, "pred", fn.name if known else fmt.aprintf("function_%d", c.function))
	put_enum(&o, "op", c.op, &esm.CONDITION_OP_NAMES)
	if .Use_Global in c.flags {put_form(v, &o, "global", c.global)} else {put_num(&o, "value", c.value)}
	put_enum(&o, "run_on", c.run_on, &esm.CONDITION_RUN_ON_NAMES)
	put_form(v, &o, "ref", c.reference)
	for raw, i in ([2]u32{c.param1, c.param2}) {
		name := "param1" if i == 0 else "param2"
		switch {
		case esm.condition_param_is_form(c, i):
			put_form(v, &o, name, raw)
		case !known, fn.params[i] == .Number, fn.params[i] == .Ref:
			put_text(&o, name, fmt.aprint(i32(raw)))
		}
	}
	if c.param3 != -1 {put_int(&o, "param3", c.param3)}
	put_text(&o, "text", c.text)
	put_true(&o, "swap", .Swap in c.flags)
	put_true(&o, "use_aliases", .Use_Aliases in c.flags)
	put_true(&o, "use_pack_data", .Use_Pack_Data in c.flags)
	return object(&o)
}

@(private = "file")
scripts_of :: proc(v: ^View) -> esm.Form_Scripts {
	if _, has := esm.find_field(v.fl, "VMAD"); !has {return {}}
	scripts, ok := esm.decode_vmad(v.loc.rec.type, v.fl, &v.holder.fm)
	if !ok {log.warnf("records: %s has a script block that does not decode", v.rows[0].id)}
	return scripts
}

@(private = "file")
put_scripts :: proc(v: ^View, r: ^Row, scripts: []esm.Script_Attach) {
	items := make([dynamic]string)
	for s in scripts {
		o: Obj
		put(&o, "name", quote(s.name))
		put_true(&o, "removed", s.status == gamedb.SCRIPT_REMOVED)
		put_true(&o, "inherited", s.status == gamedb.SCRIPT_INHERITED)
		props := make([dynamic]string)
		for p in s.props {append(&props, script_prop(v, p))}
		put_list(&o, "props", props[:])
		append(&items, object(&o))
	}
	put_list(r, "scripts", items[:])
}

// put_fragments names a fragment's script only when it is not the record's fragment file.
@(private = "file")
put_fragments :: proc(v: ^View, r: ^Row, scripts: esm.Form_Scripts) {
	put_text(r, "fragment_file", scripts.frag_file)
	items := make([]string, len(scripts.fragments))
	for f, i in scripts.fragments {
		f := f
		if f.script == scripts.frag_file {f.script = ""}
		items[i] = value_json(v, f)
	}
	put_list(r, "fragments", items)
}

// An object that goes through a quest alias has the quest in val_ref and the alias in val_int; in a
// list it is "<quest>#<alias>".
@(private = "file")
script_prop :: proc(v: ^View, p: esm.Script_Prop) -> string {
	o: Obj
	put(&o, "name", quote(p.name))
	put_text(&o, "prop_type", gamedb.enum_key(p.kind))
	put_true(&o, "removed", p.status == gamedb.PROP_REMOVED)
	items := make([dynamic]string)
	switch val in p.value {
	case esm.Prop_Object:
		put_text(&o, "val_ref", id_of(v.im, val.form))
		if val.alias >= 0 {put_int(&o, "val_int", val.alias)}
	case string:
		put(&o, "val_text", quote(val))
	case i32:
		put_int(&o, "val_int", val)
	case f32:
		put_num(&o, "val_float", val)
	case bool:
		put_bool(&o, "val_bool", val)
	case []esm.Prop_Object:
		for x in val {
			id := id_of(v.im, x.form)
			append(&items, quote(id if x.alias < 0 else fmt.aprintf("%s#%d", id, x.alias)))
		}
	case []string:
		for x in val {append(&items, quote(x))}
	case []i32:
		for x in val {append(&items, quote(fmt.aprint(x)))}
	case []f32:
		for x in val {append(&items, quote(number(x)))}
	case []bool:
		for x in val {append(&items, quote("true" if x else "false"))}
	}
	put_list(&o, "val_list", items[:])
	return object(&o)
}

@(private = "file")
put_casting :: proc(r: ^Row, cast_type: esm.Cast_Type, delivery: esm.Delivery) {
	put_enum(r, "cast_type", cast_type, &esm.CAST_TYPE_NAMES)
	put_enum(r, "delivery", delivery, &esm.DELIVERY_NAMES)
}

@(private = "file")
put_actor_value :: proc(r: ^Row, name: string, index: i32) {
	if index >= 0 && index < esm.ACTOR_VALUE_COUNT {put_text(r, name, esm.AV_NAMES[index])}
}

// put_parent sets the parent of a row whose GRUP names it.
@(private = "file")
put_parent :: proc(v: ^View, r: ^Row, kind: string) {
	put_text(r, kind, id_of(v.im, v.loc.parent))
	if get(r, kind) == "" {v.broken = true}
}

// --- world ---

// A scale or a count that is not there is 1.
@(private = "file")
read_placement :: proc(v: ^View, r: ^Row) {
	p := esm.decode_refr(v.fl)
	flags := v.loc.rec.flags
	put_parent(v, r, "cell")
	put_form(v, r, "base", p.base)
	if get(r, "base") == "" {v.broken = true}
	put_text(r, "ref_kind", strings.to_lower(v.loc.rec.type))
	put_vec3(r, "pos", p.pos)
	put_vec3(r, "rot", p.rot)
	if p.scale != 1 {put_num(r, "scale", p.scale)}
	if p.count != 1 {put_int(r, "count", p.count)}
	put_bool(r, "persistent", v.loc.persistent)
	put_true(r, "disabled", flags & gamedb.REFR_INITIALLY_DISABLED != 0)
	put_true(r, "starts_dead", v.loc.rec.type == "ACHR" && flags & gamedb.ACHR_STARTS_DEAD != 0)
	put_true(r, "no_respawn", flags & gamedb.REFR_NO_RESPAWN != 0)
	if e, ok := esm.refr_enable_parent(v.fl); ok {
		put_form(v, r, "enable_parent", e.parent)
		put_true(r, "enable_opposite", e.opposite)
	}
	if tp, ok := esm.refr_teleport(v.fl); ok && form_id(v, u32(tp.door)) != "" {
		put_form(v, r, "teleport_dest", u32(tp.door))
		put_vec3(r, "teleport_pos", tp.pos)
		put_vec3(r, "teleport_rot", tp.rot)
		put_some(r, "teleport_flags", esm.refr_teleport_flags(v.fl))
	}
	links := make([dynamic]Obj)
	for link in esm.linked_refs(v.fl) {
		o: Obj
		put_form(v, &o, "keyword", link.keyword)
		put_form(v, &o, "ref", link.ref)
		if get(&o, "ref") != "" {append(&links, o)}
	}
	put_objects(r, "linked_refs", links[:])
	if box, ok := esm.refr_primitive(v.fl); ok {
		o: Obj
		put_enum(&o, "shape", box.kind, &esm.PRIMITIVE_KIND_NAMES)
		put_some(&o, "half_x", box.half.x)
		put_some(&o, "half_y", box.half.y)
		put_some(&o, "half_z", box.half.z)
		put(r, "trigger", object(&o))
	}
	if lock, ok := esm.decode_xloc(v.fl); ok { // an empty lock is still locked
		o: Obj
		put_some(&o, "level", lock.level)
		put_form(v, &o, "key", u32(lock.key))
		put_some(&o, "flags", lock.flags)
		put(r, "lock", object(&o))
	}
	if f, ok := esm.find_field(v.fl, "XPRD"); ok {
		seconds, _ := esm.field_f32(f)
		put_num(r, "patrol_idle", seconds)
	}
	if level, ok := esm.subrecord_formid(v.fl, "XLCM"); ok {put_int(r, "level_mod", u8(level))} // 0 is easy, unset is none
	put_link(v, r, "zone", "XEZN")
	put_link(v, r, "owner", "XOWN")
	put_forms(v, r, "activate_parents", esm.activate_parents(v.fl))
}

@(private = "file")
read_cell :: proc(v: ^View, r: ^Row) {
	put_text(r, "worldspace", id_of(v.im, v.loc.world))
	put_bool(r, "interior", esm.cell_is_interior(v.fl))
	put_true(r, "public", esm.cell_flags(v.fl) & esm.CELL_PUBLIC != 0)
	if x, y, ok := esm.cell_grid(v.fl); ok {
		put_true(r, "has_grid", true)
		put_int(r, "gx", x)
		put_int(r, "gy", y)
	}
	if h, ok := cell_water(v); ok {put_num(r, "water_height", h)}
	put_link(v, r, "location", "XLCN")
	put_link(v, r, "water_type", "XCWT")
	put_link(v, r, "zone", "XEZN")
	put_link(v, r, "acoustic", "XCAS")
	put_link(v, r, "music", "XCMO")
	put_link(v, r, "owner", "XOWN")
	put_forms(v, r, "regions", esm.cell_regions(v.fl))

	land: Form_ID
	navms := make([dynamic]Form_ID)
	collect :: proc(q: ^Plugin, cell: Form_ID, land: ^Form_ID, navms: ^[dynamic]Form_ID) {
		for form in children_of(q, cell) {
			switch q.records[form].rec.type {
			case "LAND":
				land^ = form
			case "NAVM":
				if !slice.contains(navms[:], form) {append(navms, form)}
			}
		}
	}
	for q in v.seen.by.view {collect(q, v.form, &land, &navms)}
	if v.seen.self {collect(v.seen.by, v.form, &land, &navms)}
	put_text(r, "land_blob", geometry_path(v, land))
	paths := make([dynamic]string)
	for form in navms {if path := geometry_path(v, form); path != "" {append(&paths, quote(path))}}
	put_list(r, "navm_blobs", paths[:])
}

// cell_water is the cell's own height, or its world's where the cell defers to it.
@(private = "file")
cell_water :: proc(v: ^View) -> (height: f32, ok: bool) {
	height = esm.cell_water_height(v.fl) or_return
	if height == esm.WATER_NONE {
		holder, loc := latest(v.seen, v.loc.world) or_return
		_ = holder
		fl, _, _ := esm.fields(loc.rec)
		height = esm.world_water_height(fl) or_return
	}
	return height, abs(height) <= esm.WATER_MAX_PLAUSIBLE
}

@(private = "file")
geometry_path :: proc(v: ^View, form: Form_ID) -> string {
	holder, loc, ok := latest(v.seen, form)
	if !ok || is_deleted(loc) || loc.parent != v.form {return ""}
	return blob_path(holder, form, loc)
}

// blob_path is relative to the output folder. A file's name is the form id as the holder stores it.
@(private = "file")
blob_path :: proc(holder: ^Plugin, form: Form_ID, loc: Located) -> string {
	if loc.rec.type == "NAVI" {return fmt.aprintf("%s/%s/%s", gamedb.BLOB_DIR, holder.mod, gamedb.BLOB_NAV_INDEX)}
	index, _ := slice.linear_search(holder.fm.slot[:], u32(form >> 32))
	return fmt.aprintf("%s/%s/%02x%06x.%s", gamedb.BLOB_DIR, holder.mod, index, u32(form), strings.to_lower(loc.rec.type))
}

@(private = "file")
read_worldspace :: proc(v: ^View, r: ^Row) {
	parent, parent_climate := esm.world_parent(v.fl)
	put_form(v, r, "parent_world", parent)
	put_true(r, "parent_climate", parent_climate)
	put_link(v, r, "climate", "CNAM")
	put_link(v, r, "location", "XLCN")
	put_link(v, r, "music", "ZNAM")
	if h, ok := esm.world_water_height(v.fl); ok && abs(h) <= esm.WATER_MAX_PLAUSIBLE {put_num(r, "water_height", h)}
}

@(private = "file")
read_location :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "parent_location", "PNAM")
	put_link(v, r, "crime_faction", "FNAM")
	if color, ok := esm.location_marker_color(v.fl); ok {
		put_some(r, "marker_color", color)
		put_true(r, "has_marker_color", true)
	}
	refs := make([dynamic]Obj)
	for s in special_refs(v) {
		o: Obj
		put_form(v, &o, "ref_type", s.ref_type)
		put_form(v, &o, "ref", s.ref)
		if len(o.fields) == 2 {append(&refs, o)}
	}
	put_objects(r, "special_refs", refs[:])
}

// special_refs are the location's refs with the winning version's edits. The list that it edits is the one of
// the last version that has a whole list.
@(private = "file")
special_refs :: proc(v: ^View) -> []gamedb.Special_Ref {
	list_in :: proc(q: ^Plugin, form: Form_ID) -> []gamedb.Special_Ref {
		loc, held := q.records[form]
		if !held {return nil}
		fl, _, _ := esm.fields(loc.rec)
		master, _, _ := esm.location_special_refs(fl)
		return gamedb.remap_special_refs(&q.fm, master)
	}
	master := list_in(v.holder, v.form)
	#reverse for q in v.seen.by.view {
		if len(master) > 0 {break}
		master = list_in(q, v.form)
	}
	_, added, removed := esm.location_special_refs(v.fl)
	return gamedb.edit_special_refs(&v.holder.fm, master, added, removed)
}

@(private = "file")
read_encounter_zone :: proc(v: ^View, r: ^Row) {
	zone, _ := esm.encounter_zone(v.fl)
	put_form(v, r, "location", zone.location)
	put_some(r, "min_level", zone.min_level)
	put_some(r, "max_level", zone.max_level)
	put_some(r, "flags", zone.flags)
}

@(private = "file")
read_weather :: proc(v: ^View, r: ^Row) {
	if w, ok := esm.weather_info(v.fl); ok {
		put_some(r, "flags", w.flags)
		put_some(r, "wind_speed", w.wind_speed)
		put_some(r, "trans_delta", w.trans_delta)
		put_some(r, "sun_glare", w.sun_glare)
		put_some(r, "sun_damage", w.sun_damage)
		put_some(r, "precip_begin_fade_in", w.precip_begin_fade_in)
		put_some(r, "precip_end_fade_out", w.precip_end_fade_out)
		put_some(r, "thunder_begin_fade_in", w.thunder_begin_fade_in)
		put_some(r, "thunder_end_fade_out", w.thunder_end_fade_out)
		put_some(r, "thunder_freq", w.thunder_frequency)
		put_some(r, "wind_dir", w.wind_direction)
		put_some(r, "wind_dir_range", w.wind_direction_range)
		if w.lightning_color != {} {put_ints(r, "lightning_color", w.lightning_color[:])}
	}
	if fog, ok := esm.weather_fog(v.fl); ok {
		put_true(r, "has_fog", true)
		put_some(r, "fog_day_near", fog.day_near)
		put_some(r, "fog_day_far", fog.day_far)
		put_some(r, "fog_night_near", fog.night_near)
		put_some(r, "fog_night_far", fog.night_far)
		put_some(r, "fog_day_pow", fog.day_power)
		put_some(r, "fog_night_pow", fog.night_power)
		put_some(r, "fog_day_max", fog.day_max)
		put_some(r, "fog_night_max", fog.night_max)
	}
	colors: [esm.WTHR_COLOR_ROWS_MAX][esm.WTHR_TIMES][4]u8
	rows := esm.weather_colors(v.fl, &colors)
	put_ints(r, "colors", mem.slice_to_bytes(colors[:rows]))
	if spaces, ok := esm.weather_imagespaces(v.fl); ok && spaces != {} {
		items: [esm.WTHR_TIMES]string
		for raw, i in spaces {
			id := form_id(v, raw)
			items[i] = quote(id if id != "" else gamedb.NO_FORM)
		}
		put_list(r, "imagespaces", items[:])
	}
}

@(private = "file")
put_chances :: proc(v: ^View, r: ^Row, tag: string) {
	chances := make([dynamic]Obj)
	for c in esm.weather_chances(v.fl, tag) {
		o: Obj
		put_form(v, &o, "weather", c.weather)
		if len(o.fields) == 0 {continue}
		put_some(&o, "chance", c.chance)
		put_form(v, &o, "global", c.global)
		append(&chances, o)
	}
	put_objects(r, "weathers", chances[:])
}

@(private = "file")
read_climate :: proc(v: ^View, r: ^Row) {put_chances(v, r, "WLST")}

// read_region: a priority, also 0, says that the region has a weather block.
@(private = "file")
read_region :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "world", "WNAM")
	override, priority, ok := esm.region_weather(v.fl)
	if !ok {return}
	put_true(r, "override", override)
	put_int(r, "priority", priority)
	put_chances(v, r, "RDWT")
}

@(private = "file")
read_land_texture :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "texture_set", "TNAM")
	put_link(v, r, "grass", "GNAM")
}

@(private = "file")
read_texture_set :: proc(v: ^View, r: ^Row) {put_text(r, "diffuse", esm.texture_set_diffuse(v.fl))}

@(private = "file")
read_grass :: proc(v: ^View, r: ^Row) {
	put_text(r, "model", esm.model_path(v.fl))
	density, _ := esm.grass_density(v.fl)
	put_some(r, "density", density)
}

@(private = "file")
read_other :: proc(v: ^View, r: ^Row) {
	type, fm := v.loc.rec.type, &v.holder.fm
	put_text(r, "record_type", type)
	switch type {
	case "LIGH":
		put_true(r, "carried_light", esm.light_carried(v.fl))
		put_link(v, r, "equip_type", "ETYP")
	case "FURN":
		if bi, ok := gamedb.furniture_bench_info(v.fl); ok {
			put_true(r, "craft_bench", true)
			put_some(r, "bench_type", u8(bi.type))
			if bi.skill >= 0 {put_actor_value(r, "bench_skill", bi.skill)}
		}
	case "SLGM":
		if sg, ok := gamedb.soul_gem_from(v.fl); ok {
			put_some(r, "soul", sg.soul)
			put_some(r, "soul_capacity", sg.capacity)
		}
	case "IDLM":
		if f, ok := esm.find_field(v.fl, "IDLF"); ok && len(f.data) > 0 {put_some(r, "idle_flags", f.data[0])}
	case "BOOK":
		if book, teaches := gamedb.book_from(v.fl, fm); teaches {
			if book.skill >= 0 {put_actor_value(r, "book_skill", book.skill)} else {put_form(v, r, "book_spell", book.spell)}
		}
	}
	put_form(v, r, "produce", gamedb.produce_from(type, v.fl, fm))
}

// --- visuals, sounds and settings ---

@(private = "file")
read_projectile :: proc(v: ^View, r: ^Row) {
	if p, ok := gamedb.projectile_from(v.fl, &v.holder.fm); ok {put_object(v, r, "flight", p)}
}

@(private = "file")
read_hazard :: proc(v: ^View, r: ^Row) {
	if h, ok := gamedb.hazard_from(v.fl, &v.holder.fm); ok {put_object(v, r, "volume", h)}
}

@(private = "file")
read_impact_set :: proc(v: ^View, r: ^Row) {
	impacts, _ := gamedb.impact_set_from(v.fl, &v.holder.fm)
	put_value(v, r, "impacts", impacts)
}

@(private = "file")
read_imod :: proc(v: ^View, r: ^Row) {
	m, ok := gamedb.imod_from(v.fl, &v.holder.fm)
	if !ok {return}
	curves := make([dynamic]gamedb.Imod_Keys)
	for keys, curve in m.curves {if len(keys) > 0 {append(&curves, gamedb.Imod_Keys{curve, keys})}}
	put_object(v, r, "info", m.info)
	put_members(v, r, gamedb.Imod_Record{curves = curves[:], tint = m.tint, fade = m.fade})
}

@(private = "file")
read_sound_category :: proc(v: ^View, r: ^Row) {
	c, _ := gamedb.sound_category_from(v.fl, &v.holder.fm)
	put_form(v, r, "parent", c.parent)
	put_num(r, "volume", c.volume) // unset is 1
}

@(private = "file")
read_actor_value :: proc(v: ^View, r: ^Row) {
	if xp, ok := esm.skill_xp(v.fl); ok {
		put_true(r, "has_skill", true)
		put_value(v, r, "skill", xp)
	}
	put_value(v, r, "perk_tree", gamedb.perk_tree_from(v.fl, &v.holder.fm))
}

@(private = "file")
read_game_setting :: proc(v: ^View, r: ^Row) {
	_, kind, data, ok := esm.game_setting(v.fl)
	if !ok {return}
	value, whole := esm.setting_number(data)
	switch kind {
	case 'f': put_num(r, "val_float", value)
	case 'i': put_int(r, "val_int", whole)
	case 'b': put_bool(r, "val_bool", whole != 0)
	case 's': put_text(r, "val_text", lstring(v, data, .Strings))
	}
}

// read_default_objects reads every version, oldest first: one changes only the keys that it names.
@(private = "file")
read_default_objects :: proc(v: ^View, r: ^Row) {
	objects := make([dynamic]gamedb.Default_Object)
	for q in v.seen.by.view {add_default_objects(q, v.form, &objects)}
	if v.seen.self {add_default_objects(v.seen.by, v.form, &objects)}
	for o in objects {
		entry := add_row(v, "default_object", fmt.aprintf("%s/%s", r.id, slug(o.key, "_-")))
		put_text(entry, r.kind, r.id)
		put_text(entry, "key", o.key)
		put_form(v, entry, "form", o.form)
	}
}

@(private = "file")
add_default_objects :: proc(p: ^Plugin, form: Form_ID, objects: ^[dynamic]gamedb.Default_Object) {
	loc, held := p.records[form]
	if !held || is_deleted(loc) {return}
	fl, _, ok := esm.fields(loc.rec)
	if !ok {return}
	next: for o in gamedb.default_objects_from(fl, &p.fm) {
		for &old in objects {
			if old.key == o.key {
				old.form = o.form
				continue next
			}
		}
		append(objects, o)
	}
}

@(private = "file")
read_association :: proc(v: ^View, r: ^Row) {
	flags, _ := gamedb.association_from(v.fl, &v.holder.fm)
	put_some(r, "flags", flags)
}

// --- magic ---

@(private = "file")
read_global :: proc(v: ^View, r: ^Row) {
	value, kind, ok := esm.global_value(v.fl)
	switch kind {
	case 's': put_text(r, "value_type", "short")
	case 'l': put_text(r, "value_type", "long")
	case 'f': put_text(r, "value_type", "float")
	}
	if ok {put_num(r, "value", value)}
}

// put_stat_mods writes what the archetype does to actor values (esm.effect_stat_mods).
@(private = "file")
put_stat_mods :: proc(r: ^Row, info: esm.Magic_Effect_Info) {
	mods, count := esm.effect_stat_mods(info)
	items := make([dynamic]string)
	for m in mods[:count] {
		o: Obj
		put_text(&o, "stat", m.stat)
		switch m.knob {
		case .Auto:
		case .Amount:   put_text(&o, "knob", "amount")
		case .Capacity: put_text(&o, "knob", "capacity")
		}
		if m.flat != 0 {put_num(&o, "flat", m.flat)}
		if m.scale != 1 {put_num(&o, "scale", m.scale)}
		if m.taper_duration > 0 {
			put_num(&o, "taper_weight", m.taper_weight)
			put_num(&o, "taper_curve", m.taper_curve)
			put_num(&o, "taper_duration", m.taper_duration)
		}
		put_true(&o, "detrimental", m.detrimental)
		put_true(&o, "recover", m.recover)
		put_true(&o, "on_caster", m.on_caster)
		append(&items, object(&o))
	}
	put_list(r, "stat_mods", items[:])
}

// put_effect_rules writes what the archetype and flags mean when the effect lands: its stacking, who
// is immune, and the highest level its magnitude reaches (CK).
@(private = "file")
put_effect_rules :: proc(v: ^View, r: ^Row, info: esm.Magic_Effect_Info) {
	if info.flags & esm.MGEF_NO_RECAST != 0 {put_text(r, "stack", "keep")}
	put_true(r, "dispel_keywords", info.flags & esm.MGEF_DISPEL_WITH_KEYWORDS != 0)
	#partial switch info.archetype {
	case .Peak_Value_Modifier:
		put_form(v, r, "nostack", info.related)
	case .Calm, .Frenzy, .Demoralize, .Turn_Undead, .Rally, .Reanimate, .Command_Summoned, .Banish:
		put_bool(r, "level_cap", true)
	case .Paralysis:
		put_list(r, "immune", {quote("kw.ImmuneParalysis")})
	}
}

// put_effect_tags writes what an effect is, for the hooks and perks that look for it. Its keywords are
// tags too (kw.<editor id>), from the field `keywords`.
@(private = "file")
put_effect_tags :: proc(v: ^View, r: ^Row, info: esm.Magic_Effect_Info) {
	tags := make([dynamic]string)
	add :: proc(tags: ^[dynamic]string, parts: ..string) {append(tags, quote(strings.concatenate(parts)))}
	hostile := info.flags & esm.MGEF_HOSTILE != 0
	if hostile {add(&tags, "hostile")}
	if name, ok := reflect.enum_name_from_value(info.archetype); ok {add(&tags, "archetype.", strings.to_lower(name))}
	switch skill := esm.av_name(info.magic_skill); skill {
	case "Alteration", "Conjuration", "Destruction", "Illusion", "Restoration":
		TIERS := [?]string{"novice", "apprentice", "adept", "expert", "master"}
		add(&tags, "school.", strings.to_lower(skill))
		add(&tags, "tier.", TIERS[min(info.skill_level / 25, 4)])
	}
	resist := esm.av_name(info.resist_av)
	switch {
	case resist == "FireResist" || has_keyword_named(v, "MagicDamageFire"):      add(&tags, "magic.fire")
	case resist == "FrostResist" || has_keyword_named(v, "MagicDamageFrost"):    add(&tags, "magic.frost")
	case resist == "ElectricResist" || has_keyword_named(v, "MagicDamageShock"): add(&tags, "magic.shock")
	}
	#partial switch info.archetype {
	case .Value_Modifier, .Peak_Value_Modifier, .Dual_Value_Modifier:
		switch esm.av_name(info.primary_av) {
		case "Health", "Magicka", "Stamina":
			if !hostile && info.flags & (esm.MGEF_DETRIMENTAL | esm.MGEF_RECOVER) == 0 {add(&tags, "restore")}
		}
	case .Summon_Creature, .Reanimate:
		add(&tags, "summon")
	}
	BOTH :: esm.MGEF_POWER_AFFECTS_DURATION | esm.MGEF_POWER_AFFECTS_MAGNITUDE
	if info.flags & BOTH == esm.MGEF_POWER_AFFECTS_DURATION {add(&tags, "power.duration")}
	put_list(r, "tags", tags[:])
}

@(private = "file")
has_keyword_named :: proc(v: ^View, edid: string) -> bool {
	for raw in esm.keywords(v.fl) {
		_, loc, ok := latest(v.seen, esm.remap_form(&v.holder.fm, raw))
		if !ok {continue}
		fl, _, _ := esm.fields(loc.rec)
		if strings.equal_fold(esm.editor_id(fl), edid) {return true}
	}
	return false
}

@(private = "file")
read_magic_effect :: proc(v: ^View, r: ^Row) {
	put_lstring(v, r, "description", "DNAM", .Strings)
	put_conditions(v, r, "conditions", v.fl)
	m, ok := esm.magic_effect_info(v.fl)
	if !ok {return}
	put_int(r, "archetype", m.archetype)
	put_int(r, "flags", m.flags)
	put_num(r, "base_cost", m.base_cost)
	put_form(v, r, "related", m.related)
	put_actor_value(r, "magic_skill", m.magic_skill)
	put_int(r, "skill_level", m.skill_level)
	put_actor_value(r, "resist_value", m.resist_av)
	put_actor_value(r, "primary_value", m.primary_av)
	put_actor_value(r, "second_value", m.second_av)
	put_num(r, "second_weight", m.second_av_weight)
	put_int(r, "area", m.area)
	put_num(r, "casting_time", m.casting_time)
	put_num(r, "taper_weight", m.taper_weight)
	put_num(r, "taper_curve", m.taper_curve)
	put_num(r, "taper_duration", m.taper_duration)
	put_casting(r, m.cast_type, m.delivery)
	put_form(v, r, "projectile", m.projectile)
	put_form(v, r, "explosion", m.explosion)
	for art, slot in m.art {put_form(v, r, gamedb.enum_key(slot), art)}
	put_value(v, r, "sounds", gamedb.effect_sounds_from(v.fl, &v.holder.fm))
	put_stat_mods(r, m)
	put_effect_rules(v, r, m)
	put_effect_tags(v, r, m)
}

// put_spell_info writes the SPIT and the equip type of a spell or a scroll.
@(private = "file")
put_spell_info :: proc(v: ^View, r: ^Row) -> (s: esm.Spell_Info, ok: bool) {
	put_link(v, r, "equip_type", "ETYP")
	s = esm.spell_info(v.fl) or_return
	put_int(r, "spell_type", s.type)
	put_int(r, "cost", s.cost)
	put_int(r, "flags", s.flags)
	put_num(r, "charge_time", s.charge_time)
	put_casting(r, s.cast_type, s.delivery)
	put_num(r, "cast_duration", s.cast_duration)
	put_num(r, "range", s.range)
	put_form(v, r, "half_cost_perk", s.half_cost_perk)
	return s, true
}

@(private = "file")
read_spell :: proc(v: ^View, r: ^Row) {
	s, ok := put_spell_info(v, r)
	if !ok {return}
	#partial switch s.type {
	case .Ability:
		put_text(r, "use", "passive")
	case .Power:
		put_text(r, "use", "power")
		put_text(r, "cooldown", "24h") // once a game day
	case .Lesser_Power:
		put_text(r, "use", "power")
	case:
		put_text(r, "use", "held" if s.cast_type == .Concentration else "charged")
	}
	#partial switch s.type {
	case .Poison:  put_list(r, "tags", {quote("poison")})
	case .Disease: put_list(r, "tags", {quote("disease")})
	}
}

@(private = "file")
read_shout :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "equip_type", "ETYP")
	shout, _ := gamedb.shout_from(v.fl, &v.holder.fm)
	count := len(shout)
	for count > 0 && shout[count - 1].word == 0 && shout[count - 1].spell == 0 {count -= 1}
	words, spells, recovery := make([]Form_ID, count), make([]Form_ID, count), make([]f32, count)
	for w, i in shout[:count] {words[i], spells[i], recovery[i] = w.word, w.spell, w.recovery} // a creature's has no word
	put_value(v, r, "words", words)
	put_value(v, r, "spells", spells)
	put_value(v, r, "recovery", recovery)
}

@(private = "file")
read_enchantment :: proc(v: ^View, r: ^Row) {
	e, ok := esm.enchant_info(v.fl)
	if !ok {return}
	put_int(r, "enchant_type", e.type)
	put_int(r, "cost", e.cost)
	put_int(r, "flags", e.flags)
	put_int(r, "charge_amount", e.charge_amount)
	put_num(r, "charge_time", e.charge_time)
	put_casting(r, e.cast_type, e.delivery)
	put_form(v, r, "base_enchantment", e.base_enchantment)
	put_form(v, r, "worn_restrictions", e.worn_restrictions)
}

@(private = "file")
read_perk :: proc(v: ^View, r: ^Row) {
	put_lstring(v, r, "description", "DESC", .Strings)
	if h, ok := esm.perk_header(v.fl); ok {
		put_true(r, "trait", h.trait)
		put_true(r, "playable", h.playable)
		put_true(r, "hidden", h.hidden)
		put_int(r, "min_level", h.min_level)
		put_int(r, "num_ranks", h.num_ranks) // as authored; rank_count is the right one
	}
	put_link(v, r, "next_perk", "NNAM")
	put_int(r, "rank_count", rank_count(v.im, v.seen, v.form))
	put_conditions(v, r, "conditions", v.fl, stop_at = "PRKE") // later ones belong to entries
	for e in esm.perk_entries(v.fl) {read_perk_entry(v, e)}
}

@(private = "file")
read_perk_entry :: proc(v: ^View, e: esm.Raw_Perk_Entry) {
	r := add_row(v, "perk_entry", "")
	form := form_id(v, e.form)
	r.key = fmt.aprintf("%v %d %d %s", e.kind, e.point, e.function, form)
	put_text(r, "perk", v.rows[0].id)
	put_some(r, "rank", e.rank)
	put_int(r, "priority", e.priority)
	switch e.kind {
	case .Quest:
		put_text(r, "entry_kind", "quest")
		put_text(r, "quest", form)
		put_int(r, "stage", e.stage)
		return
	case .Ability:
		put_text(r, "entry_kind", "ability")
		put_text(r, "spell", form)
		return
	case .Entry_Point:
	}
	put_text(r, "entry_kind", "entry_point")
	put_text(r, "entry_point", gamedb.enum_key(gamedb.Entry_Point(e.point)))
	function := gamedb.Perk_Function(e.function)
	put_text(r, "func", gamedb.enum_key(function))
	#partial switch function {
	case .Add_AV_Mult, .Set_AV_Mult, .Multiply_AV_Mult, .Multiply_1_Plus_AV_Mult: // the first value is an actor value's index
		put_actor_value(r, "stat", i32(e.values[0]))
		put_num(r, "value", e.values[1])
	case .Select_Spell:
		put_text(r, "spell", form)
	case .Add_Leveled_List:
		put_text(r, "leveled_list", form)
	case:
		put_num(r, "value", e.values[0])
		if e.param_type == 2 {put_num(r, "value2", e.values[1])}
	}
	if e.has_text {put_text(r, "text", esm.cstr(e.text.data) if e.param_type == 6 else lstring(v, e.text, .Strings))}
	for t in e.tabs {
		if int(t.tab) < len(gamedb.PERK_TABS) {put_conditions(v, r, gamedb.PERK_TABS[t.tab], t.fields)}
	}
}

// --- actors and items ---

@(private = "file")
read_race :: proc(v: ^View, r: ^Row) {
	put_forms(v, r, "spells", esm.formid_list(v.fl, "SPLO"))
	skeletons, voices := esm.race_skeletons(v.fl), esm.race_voices(v.fl)
	put_text(r, "skeleton_male", skeletons[0])
	put_text(r, "skeleton_female", skeletons[1])
	put_form(v, r, "voice_male", voices[0])
	put_form(v, r, "voice_female", voices[1])
	put_link(v, r, "walk_move", "WKMV")
	put_link(v, r, "run_move", "RNMV")
	i, ok := esm.race_info(v.fl)
	if !ok {return}
	put_int(r, "flags", i.flags)
	put_num(r, "height_male", i.height_male)
	put_num(r, "height_female", i.height_female)
	put_num(r, "weight_male", i.weight_male)
	put_num(r, "weight_female", i.weight_female)
	put_num(r, "health", i.health)
	put_num(r, "magicka", i.magicka)
	put_num(r, "stamina", i.stamina)
	put_num(r, "carry_weight", i.carry_weight)
	put_num(r, "mass", i.mass)
	put_num(r, "health_rate", i.health_rate)
	put_num(r, "magicka_rate", i.magicka_rate)
	put_num(r, "stamina_rate", i.stamina_rate)
	put_num(r, "unarmed_damage", i.unarmed_damage)
	skills, points: [dynamic]string
	for b in i.bonuses[:i.bonus_count] {
		if int(b.skill) >= esm.ACTOR_VALUE_COUNT || b.bonus == 0 {continue}
		append(&skills, quote(esm.AV_NAMES[b.skill]))
		append(&points, fmt.aprint(b.bonus))
	}
	put_list(r, "bonus_skills", skills[:])
	put_list(r, "bonus_points", points[:])
}

@(private = "file")
read_class :: proc(v: ^View, r: ^Row) {
	c, ok := esm.class_info(v.fl)
	if !ok {return}
	put_int(r, "flags", c.flags)
	put_actor_value(r, "training_skill", i32(c.training_skill))
	put_int(r, "training_max", c.training_level)
	put_ints(r, "skill_weights", c.skill_weights[:])
	put_num(r, "bleedout", c.bleedout_default)
	put_int(r, "voice_points", c.voice_points)
	put_int(r, "health_weight", c.health_weight)
	put_int(r, "magicka_weight", c.magicka_weight)
	put_int(r, "stamina_weight", c.stamina_weight)
}

@(private = "file")
read_equip_type :: proc(v: ^View, r: ^Row) {
	parents, use_all := esm.equip_type(v.fl)
	put_forms(v, r, "parents", parents)
	put_true(r, "use_all", use_all)
}

@(private = "file")
read_movement_type :: proc(v: ^View, r: ^Row) {
	walk, run, ok := esm.movement_speeds(v.fl)
	if !ok {return}
	put_num(r, "walk_speed", walk)
	put_num(r, "run_speed", run)
}

@(private = "file")
read_voice_type :: proc(v: ^View, r: ^Row) {
	flags, _ := esm.voice_type_flags(v.fl)
	put_int(r, "flags", flags)
}

@(private = "file")
read_faction :: proc(v: ^View, r: ^Row) {
	flags, _ := esm.faction_flags(v.fl)
	put_int(r, "flags", flags)
	for rel in esm.faction_relations(v.fl) {
		e := list_entry(v, "faction_relation", "target", form_id(v, rel.faction))
		if e == nil {continue}
		put_int(e, "modifier", rel.modifier)
		put_choice(e, "combat", rel.combat, {"neutral", "enemy", "ally", "friend"})
	}
	put_link(v, r, "vendor_chest", "VENC")
	put_link(v, r, "jail", "JAIL")
	put_link(v, r, "follower_wait", "WAIT")
	put_link(v, r, "stolen_chest", "STOL")
	put_link(v, r, "player_chest", "PLCN")
	put_link(v, r, "crime_group", "CRGR")
	put_link(v, r, "jail_outfit", "JOUT")
	if start, end, has := esm.vendor_hours(v.fl); has {
		put_int(r, "vendor_start", start)
		put_int(r, "vendor_end", end)
	}
	read_faction_ranks(v, r)
	c, ok := esm.faction_crime(v.fl)
	if !ok {return}
	put_true(r, "has_crime", true)
	put_bool(r, "arrest", c.arrest)
	put_bool(r, "attack_on_detect", c.attack_on_detect)
	put_int(r, "murder_bounty", c.murder)
	put_int(r, "assault_bounty", c.assault)
	put_int(r, "trespass_bounty", c.trespass)
	put_int(r, "pickpocket_bounty", c.pickpocket)
	put_int(r, "escape_bounty", c.escape)
	put_int(r, "werewolf_bounty", c.werewolf)
	put_num(r, "steal_multiplier", c.steal_multiplier)
}

// read_faction_ranks: a title belongs to the last rank (RNAM) before it. The conditions are the vendor's.
@(private = "file")
read_faction_ranks :: proc(v: ^View, r: ^Row) {
	rank: ^Row
	for f, i in v.fl {
		switch f.type {
		case "RNAM":
			if n, ok := esm.field_u32(f); ok {rank = numbered_child(v, "faction_rank", "rank_index", n)}
		case "MNAM":
			if rank != nil {put_text(rank, "male_title", lstring(v, f, .Strings))}
		case "FNAM":
			if rank != nil {put_text(rank, "female_title", lstring(v, f, .Strings))}
		case "CTDA":
			if get(r, "vendor_conditions") == "" {put_conditions(v, r, "vendor_conditions", esm.condition_run(v.fl, i))}
		}
	}
}

@(private = "file")
read_actor :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "race", "RNAM")
	put_link(v, r, "class", "CNAM")
	put_link(v, r, "voice", "VTCK")
	put_link(v, r, "outfit", "DOFT")
	put_link(v, r, "sleep_outfit", "SOFT")
	put_link(v, r, "gift_filter", "GNAM")
	put_link(v, r, "crime_faction", "CRIF")
	put_link(v, r, "template", "TPLT")
	put_link(v, r, "default_packages", "DPLT")
	put_overrides(v, r, v.fl)
	if box, ok := esm.object_box(v.fl); ok && box != {} {
		put_vec3(r, "bounds_min", box[0])
		put_vec3(r, "bounds_max", box[1])
	}
	if c, ok := esm.actor_config(v.fl); ok {
		put_int(r, "flags", c.flags)
		put_int(r, "template_flags", c.template_flags)
		put_int(r, "level", c.level)
		put_int(r, "level_min", c.calc_min)
		put_int(r, "level_max", c.calc_max)
		put_int(r, "speed_mult", c.speed_mult)
		put_int(r, "health_offset", c.health_off)
		put_int(r, "magicka_offset", c.magicka_off)
		put_int(r, "stamina_offset", c.stamina_off)
	}
	if a, ok := esm.actor_attributes(v.fl); ok {
		put_int(r, "health", a.health)
		put_int(r, "magicka", a.magicka)
		put_int(r, "stamina", a.stamina)
		put_ints(r, "skills", a.skills[:])
		put_ints(r, "skill_offsets", a.skill_offsets[:])
	}
	if ai, ok := esm.actor_ai(v.fl); ok {
		for value, i in ai {put_int(r, strings.to_lower(esm.AV_NAMES[i]), value)}
	}
	if a, ok := esm.actor_aggro(v.fl); ok {
		put_true(r, "aggro_radius_behavior", a.on)
		put_int(r, "aggro_warn", int(a.warn))
		put_int(r, "aggro_warn_attack", int(a.warn_attack))
		put_int(r, "aggro_attack", int(a.attack))
	}
	factions := make([dynamic]string)
	for m in esm.faction_memberships(v.fl) {
		if form_id(v, m.faction) == "" {continue}
		o: Obj
		put_form(v, &o, "faction", m.faction)
		put_int(&o, "rank", m.rank)
		append(&factions, object(&o))
	}
	put_list(r, "factions", factions[:])
	put_forms(v, r, "spells", esm.formid_list(v.fl, "SPLO"))
	put_forms(v, r, "perks", esm.formid_list(v.fl, "PRKR"))
	put_forms(v, r, "packages", esm.formid_list(v.fl, "PKID"))
	put_contents(v, r, "items", v.fl)
}

// put_overrides writes the package lists of an actor or an alias.
@(private = "file")
put_overrides :: proc(v: ^View, r: ^Row, fields: []esm.Field) {
	put_link_in(v, r, "combat_override", "ECOR", fields)
	put_link_in(v, r, "spectator_override", "SPOR", fields)
	put_link_in(v, r, "corpse_override", "OCOR", fields)
	put_link_in(v, r, "guard_warn_override", "GWOR", fields)
}

@(private = "file")
put_contents :: proc(v: ^View, r: ^Row, name: string, fields: []esm.Field) {
	items := make([dynamic]string)
	for c in esm.container_contents(fields) {
		if form_id(v, c.item) == "" {continue}
		o: Obj
		put_form(v, &o, "item", c.item)
		put_int(&o, "count", c.count)
		append(&items, object(&o))
	}
	put_list(r, name, items[:])
}

@(private = "file")
read_weapon :: proc(v: ^View, r: ^Row) {
	type := v.loc.rec.type
	damage, projectile := esm.item_damage(type, v.fl)
	put_num(r, "damage", damage)
	put_form(v, r, "projectile", projectile)
	if type == "AMMO" {
		put_true(r, "ammo", true)
		return
	}
	put_int(r, "weapon_type", esm.weapon_type(v.fl))
	put_link(v, r, "equip_type", "ETYP")
	g := esm.gear(type, v.fl)
	put_num(r, "speed", g.speed)
	put_num(r, "reach", g.reach)
	put_actor_value(r, "skill", g.skill)
	put_int(r, "crit_damage", g.crit_damage)
	put_num(r, "crit_mult", g.crit_mult)
	put_form(v, r, "crit_spell", u32(g.crit_spell))
}

@(private = "file")
read_armor :: proc(v: ^View, r: ^Row) {
	g := esm.gear("ARMO", v.fl)
	put_choice(r, "armor_type", g.armor_type, {"light", "heavy", "clothing"})
	put_num(r, "armor_rating", g.armor_rating)
	slots, _ := esm.biped_slots(v.fl)
	put_int(r, "body_slots", slots)
	put_link(v, r, "equip_type", "ETYP")
}

@(private = "file")
read_consumable :: proc(v: ^View, r: ^Row) {
	switch v.loc.rec.type {
	case "INGR":
		put_text(r, "consumable_type", "ingredient")
	case "SCRL":
		put_text(r, "consumable_type", "scroll")
		put_spell_info(v, r)
	case:
		put_text(r, "consumable_type", "poison" if esm.potion_is_poison(v.fl) else "potion")
	}
}

@(private = "file")
read_container :: proc(v: ^View, r: ^Row) {
	put_true(r, "respawns", esm.container_respawns(v.fl))
	for c in esm.container_contents(v.fl) {
		if e := list_entry(v, "container_entry", "item", form_id(v, c.item)); e != nil {put_int(e, "count", c.count)}
	}
}

@(private = "file")
read_leveled_list :: proc(v: ^View, r: ^Row) {
	switch v.loc.rec.type {
	case "LVLI": put_text(r, "list_type", "item")
	case "LVLN": put_text(r, "list_type", "actor")
	case "LVSP": put_text(r, "list_type", "spell")
	}
	chance_none, flags, entries, chance_global := esm.leveled_list(v.fl)
	put_int(r, "chance_none", chance_none)
	put_form(v, r, "chance_global", chance_global)
	put_int(r, "flags", flags)
	for l in entries {
		e := list_entry(v, "leveled_entry", "item", form_id(v, l.item))
		if e == nil {continue}
		put_int(e, "level", l.level)
		put_int(e, "count", l.count)
	}
}

@(private = "file")
read_form_list :: proc(v: ^View, r: ^Row) {
	for member in esm.form_list_members(v.fl) {list_entry(v, "form_list_entry", "member", form_id(v, member))}
}

@(private = "file")
read_outfit :: proc(v: ^View, r: ^Row) {
	for item in esm.outfit_items(v.fl) {list_entry(v, "outfit_entry", "item", form_id(v, item))}
}

@(private = "file")
read_recipe :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "result", "CNAM")
	put_link(v, r, "bench", "BNAM")
	if q, ok := esm.find_field(v.fl, "NAM1"); ok && len(q.data) >= 2 {put_int(r, "quantity", u16_at(q.data, 0))}
	put_contents(v, r, "ingredients", v.fl)
	put_conditions(v, r, "conditions", v.fl)
}

// --- quests, dialogue and AI ---

// put_tag writes a four-letter code; one that is all zero is unset.
@(private = "file")
put_tag :: proc(o: ^Obj, name: string, tag: [4]u8) {
	tag := tag
	put_text(o, name, esm.cstr(tag[:]))
}

@(private = "file")
put_objects :: proc(o: ^Obj, name: string, objects: []Obj) {
	items := make([]string, len(objects))
	for &x, i in objects {items[i] = object(&x)}
	put_list(o, name, items)
}

@(private = "file")
read_quest :: proc(v: ^View, r: ^Row) {
	q := esm.quest_info(v.fl)
	put_true(r, "start_game_enabled", q.start_game_enabled)
	put_true(r, "run_once", q.run_once)
	put_int(r, "priority", q.priority)
	put_tag(r, "event", q.event)
	put_conditions(v, r, "conditions", q.conditions)
	put_conditions(v, r, "event_conditions", q.event_conditions)
	for s in q.stages {
		stage := numbered_child(v, "quest_stage", "stage_index", s.index)
		put_int(stage, "flags", s.flags)
		items := make([]Obj, len(s.items))
		for it, i in s.items {
			put_some(&items[i], "flags", it.flags)
			put_conditions(v, &items[i], "conditions", it.conditions)
		}
		put_objects(stage, "items", items)
		for f in s.logs {put_text(stage, "log", lstring(v, f, .DL_Strings))} // the last text stays
	}
	for goal in q.objectives {
		objective := numbered_child(v, "quest_objective", "obj_index", goal.index)
		put_text(objective, "text", lstring(v, goal.text, .Strings))
		targets := make([]Obj, len(goal.targets))
		for t, i in goal.targets {
			put_int(&targets[i], "alias", t.alias)
			put_some(&targets[i], "flags", t.flags)
			put_conditions(v, &targets[i], "conditions", t.conditions)
		}
		put_objects(objective, "targets", targets)
	}
	scripts := scripts_of(v)
	above := ""
	for a in esm.quest_aliases(v.fl) {
		if find_row(v.rows[:], "quest_alias", fmt.aprintf("%s/%d", r.id, a.id)) != nil {continue} // scripts reach the first of two with one id
		alias := numbered_child(v, "quest_alias", "alias_id", a.id)
		put_text(alias, "after", above)
		above = alias.id
		read_alias(v, alias, a)
		for s in scripts.aliases {if i32(s.owner.alias) == i32(a.id) {put_scripts(v, alias, s.scripts)}}
	}
}

@(private = "file")
read_alias :: proc(v: ^View, r: ^Row, a: esm.Quest_Alias) {
	put_text(r, "name", a.name)
	put_true(r, "location", a.location)
	put_int(r, "flags", a.flags)
	put_enum(r, "fill", a.fill, &esm.ALIAS_FILL_NAMES)
	put_form(v, r, "target", a.target)
	put_index(r, "alias", a.alias)
	put_index(r, "force_into", a.force_into)
	put_some(r, "event_member", i32(a.event_member))
	put_true(r, "create_in", a.create_in)
	put_some(r, "create_level", a.create_level)
	put_conditions(v, r, "conditions", a.match)
	put_forms(v, r, "factions", esm.formid_list(a.body, "ALFC"))
	put_forms(v, r, "keywords", esm.keywords(a.body))
	put_forms(v, r, "packages", esm.formid_list(a.body, "ALPC"))
	put_overrides(v, r, a.body)
	put_forms(v, r, "spells", esm.formid_list(a.body, "ALSP"))
	put_contents(v, r, "items", a.body)
	put_link_in(v, r, "display_name", "ALDN", a.body)
}

@(private = "file")
read_branch :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "quest", "QNAM")
	put_link(v, r, "start_topic", "SNAM")
	if f, ok := esm.find_field(v.fl, "TNAM"); ok {
		if n, nok := esm.field_u32(f); nok {put_int(r, "category", n)}
	}
	if f, ok := esm.find_field(v.fl, "DNAM"); ok {
		if n, nok := esm.field_u32(f); nok {put_int(r, "flags", n)}
	}
}

@(private = "file")
read_topic :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "quest", "QNAM")
	put_link(v, r, "branch", "BNAM")
	if f, ok := esm.find_field(v.fl, "PNAM"); ok {
		if n, nok := esm.field_f32(f); nok {put_num(r, "priority", n)}
	}
	if f, ok := esm.find_field(v.fl, "DATA"); ok && len(f.data) >= 4 {
		put_true(r, "do_all", f.data[0] != 0)
		put_int(r, "category", f.data[1])
		put_int(r, "subtype", u16_at(f.data, 2))
	}
	if f, ok := esm.find_field(v.fl, "SNAM"); ok && len(f.data) >= 4 {put_text(r, "subtype_name", esm.cstr(f.data[:4]))}
}

@(private = "file")
read_info :: proc(v: ^View, r: ^Row) {
	put_parent(v, r, "dialogue_topic")
	put_text(r, "after", id_of(v.im, line_above(v.im, v.seen, v.loc.parent, v.form)))
	info := esm.dialogue_info(v.fl, &v.holder.fm)
	put_some(r, "flags", info.flags)
	put_some(r, "reset_hours", info.reset_hours)
	put_some(r, "favor_level", info.favor_level)
	put_text(r, "prompt", lstring(v, info.prompt, .Strings))
	put_forms(v, r, "links", info.links)
	put_form(v, r, "shared", info.shared)
	put_form(v, r, "speaker", info.speaker)
	put_form(v, r, "walk_away", info.walk_away)
	put_conditions(v, r, "conditions", info.conditions)
	responses := make([]Obj, len(info.responses))
	for said, i in info.responses {
		o := &responses[i]
		put_some(o, "emotion", said.emotion)
		put_some(o, "emotion_value", said.emotion_value)
		put_some(o, "number", said.number)
		put_form(v, o, "sound", said.sound)
		put_text(o, "text", lstring(v, said.text, .IL_Strings))
		put_form(v, o, "speaker_idle", said.speaker_idle)
		put_form(v, o, "listener_idle", said.listener_idle)
	}
	put_objects(r, "responses", responses)
}

@(private = "file")
read_scene :: proc(v: ^View, r: ^Row) {
	s := esm.scene_info(v.fl, &v.holder.fm)
	put_form(v, r, "quest", s.quest)
	put_some(r, "flags", s.flags)
	put_conditions(v, r, "conditions", s.conditions)
	phases := make([]Obj, len(s.phases))
	for p, i in s.phases {
		put_conditions(v, &phases[i], "start", p.start)
		put_conditions(v, &phases[i], "completion", p.completion)
	}
	put_objects(r, "phases", phases)
	actors := make([]Obj, len(s.actors))
	for a, i in s.actors {
		put_int(&actors[i], "alias", a.alias)
		put_some(&actors[i], "flags", a.flags)
		put_some(&actors[i], "behavior", a.behavior)
	}
	put_objects(r, "actors", actors)
	actions := make([]Obj, len(s.actions))
	for a, i in s.actions {
		o := &actions[i]
		put_enum(o, "action_kind", a.kind, &esm.SCENE_ACTION_KIND_NAMES)
		put_int(o, "alias", a.alias)
		put_some(o, "index", a.index)
		put_some(o, "flags", a.flags)
		put_some(o, "start", a.start)
		put_some(o, "end", a.end)
		put_form(v, o, "topic", a.topic)
		put_some(o, "loop_min", a.loop_min)
		put_some(o, "loop_max", a.loop_max)
		put_forms(v, o, "packages", a.packages)
		put_some(o, "seconds", a.seconds)
	}
	put_objects(r, "actions", actions)
}

@(private = "file")
read_story_node :: proc(v: ^View, r: ^Row) {
	n := esm.story_node_info(v.loc.rec.type, v.fl, &v.holder.fm)
	put_enum(r, "node_kind", n.kind, &esm.STORY_NODE_KIND_NAMES)
	put_form(v, r, "parent_node", n.parent)
	put_form(v, r, "after_node", n.previous)
	put_some(r, "flags", n.flags)
	put_some(r, "max_concurrent", n.max_concurrent)
	put_conditions(v, r, "conditions", n.conditions)
	put_tag(r, "event", n.event)
	put_some(r, "quests_to_run", n.quests_to_run)
	for q in n.quests {
		if e := list_entry(v, "story_node_quest", "quest", form_id(v, q.quest)); e != nil {put_some(e, "reset_hours", q.reset_hours)}
	}
}

@(private = "file")
read_package :: proc(v: ^View, r: ^Row) {
	p := esm.package_info(v.fl, &v.holder.fm)
	put_int(r, "flags", p.flags)
	put_int(r, "package_type", p.type)
	put_enum(r, "interrupt", p.interrupt, &esm.PACKAGE_INTERRUPT_NAMES)
	put_enum(r, "speed", p.speed, &esm.PACKAGE_SPEED_NAMES)
	put_some(r, "interrupt_flags", p.interrupt_flags)
	schedule: Obj
	put_index(&schedule, "month", p.schedule.month)
	put_index(&schedule, "day_of_week", p.schedule.day_of_week)
	put_index(&schedule, "date", p.schedule.date)
	put_index(&schedule, "hour", p.schedule.hour)
	put_index(&schedule, "minute", p.schedule.minute)
	put_some(&schedule, "duration", p.schedule.duration)
	if len(schedule.fields) > 0 {put(r, "schedule", object(&schedule))}
	put_some(r, "idle_flags", p.idle.flags)
	put_some(r, "idle_timer", p.idle.timer)
	put_forms(v, r, "idles", p.idle.idles)
	put_form(v, r, "combat_style", p.combat_style)
	put_form(v, r, "quest", p.owner_quest)
	put_form(v, r, "template", p.template)
	put_conditions(v, r, "conditions", p.conditions)
	inputs := make([]Obj, len(p.inputs))
	for in_, i in p.inputs {read_package_input(v, &inputs[i], in_)}
	put_objects(r, "inputs", inputs)
	tree := make([]Obj, len(p.tree))
	for n, i in p.tree {read_package_node(v, &tree[i], n)}
	put_objects(r, "tree", tree)
}

@(private = "file")
read_package_input :: proc(v: ^View, o: ^Obj, in_: esm.Package_Input) {
	put_int(o, "index", in_.index)
	put_enum(o, "input_kind", in_.kind, &esm.PACKAGE_INPUT_KIND_NAMES)
	switch x in in_.value {
	case bool: put_bool(o, "val_bool", x)
	case i32:  put_int(o, "val_int", x)
	case f32:  put_num(o, "val_float", x)
	case esm.Package_Location:
		put_int(o, "loc_kind", i32(x.kind))
		put_form(v, o, "loc_form", x.form)
		put_some(o, "loc_value", x.value)
		put_some(o, "loc_radius", x.radius)
	case esm.Package_Target:
		put_int(o, "target_kind", i32(x.kind))
		put_form(v, o, "target_form", x.form)
		put_some(o, "target_value", x.value)
		put_some(o, "target_count", x.count)
	case esm.Package_Topic:
		put_form(v, o, "topic", x.topic)
		put_tag(o, "topic_subtype", x.subtype)
	}
}

@(private = "file")
read_package_node :: proc(v: ^View, o: ^Obj, n: esm.Package_Node) {
	put_enum(o, "branch", n.branch, &esm.PACKAGE_BRANCH_NAMES)
	put_text(o, "procedure", n.procedure)
	put_int(o, "end", n.end)
	put_some(o, "flags", n.flags)
	put_true(o, "success_completes", n.success_completes)
	put_ints(o, "inputs", n.inputs[:])
	put_conditions(v, o, "conditions", n.conditions)
	if over, has := n.override.?; has {
		put_true(o, "has_override", true)
		put_some(o, "set_flags", over.set_flags)
		put_some(o, "clear_flags", over.clear_flags)
		put_some(o, "set_interrupt", over.set_interrupt)
		put_some(o, "clear_interrupt", over.clear_interrupt)
		put_enum(o, "override_speed", over.speed, &esm.PACKAGE_SPEED_NAMES)
	}
}

@(private = "file")
read_message :: proc(v: ^View, r: ^Row) {
	put_link(v, r, "quest", "QNAM")
	if f, ok := esm.find_field(v.fl, "DNAM"); ok {
		if n, nok := esm.field_u32(f); nok {put_int(r, "flags", n)}
	}
	if f, ok := esm.find_field(v.fl, "TNAM"); ok {
		if n, nok := esm.field_u32(f); nok {put_some(r, "display_time", n)}
	}
	buttons := make([dynamic]string)
	for f in v.fl {if f.type == "ITXT" {append(&buttons, quote(lstring(v, f, .Strings)))}} // Show returns a button's place
	put_list(r, "buttons", buttons[:])
}

@(private = "file")
u16_at :: proc(b: []u8, at: int) -> u16 {return u16(b[at]) | u16(b[at + 1]) << 8}

// --- writing ---

@(private = "file")
out_path :: proc(im: ^Importer, p: ^Plugin, ext: string) -> string {
	path, _ := filepath.join({im.out_dir, strings.concatenate({p.mod, ext})})
	return path
}

@(private = "file")
write_plugin :: proc(im: ^Importer, p: ^Plugin, progress: ^Progress) -> bool {
	defer virtual.arena_free_all(&im.pass)
	context.allocator = virtual.arena_allocator(&im.pass)
	path := out_path(im, p, ".json")
	file := open_out(im, path) or_return
	defer os.close(file)
	forms := changed_forms(p)
	im.above = make(map[Topic_Seen]map[Form_ID]Form_ID)
	{
		context.allocator = context.temp_allocator
		masters := make([dynamic]string)
		for m in p.masters {append(&masters, quote(m.mod))}
		fmt.wprintf(writer(im), "{{\"masters\": %s,\n\"about\": {{\"plugin\": %s}},\n\"records\": [", list(masters[:]), quote(p.name), flush = false)
		first := true
		for form in forms {
			write_form(im, p, form, &first)
			loc, held := p.records[form]
			if held && !is_deleted(loc) && is_blob(loc.rec.type) {write_blob(im, p, form, loc) or_return}
			free_all(context.temp_allocator)
			progress_done(progress)
		}
		fmt.wprint(writer(im), "\n]}\n", flush = false)
	}
	flush_out(im, path) or_return
	return write_ids(im, p) && write_blob_plugins(im, p)
}

@(private = "file")
is_blob :: proc(type: string) -> bool {return type == "LAND" || type == "NAVM" || type == "NAVI"}

// write_blob_plugins writes gamedb.BLOB_PLUGINS for a plugin that has blobs.
@(private = "file")
write_blob_plugins :: proc(im: ^Importer, p: ^Plugin) -> bool {
	dir, _ := filepath.join({im.out_dir, gamedb.BLOB_DIR, p.mod})
	if !os.is_dir(dir) {return true}
	names := strings.builder_make()
	for name in p.header.masters {fmt.sbprintln(&names, name)}
	fmt.sbprintln(&names, p.name)
	path, _ := filepath.join({dir, gamedb.BLOB_PLUGINS})
	return write_text(path, strings.to_string(names))
}

@(private = "file")
write_text :: proc(path, text: string) -> bool {
	err := os.write_entire_file(path, transmute([]u8)text)
	if err != nil {log.errorf("records: cannot write %s: %v", path, err)}
	return err == nil
}

// open_out points im.out at a new file. The buffer lasts for the pass.
@(private = "file")
open_out :: proc(im: ^Importer, path: string) -> (file: ^os.File, ok: bool) {
	err: os.Error
	file, err = os.create(path)
	if err != nil {
		log.errorf("records: cannot write %s: %v", path, err)
		return
	}
	bufio.writer_init(&im.out, os.to_writer(file), mem.Megabyte)
	return file, true
}

@(private = "file")
flush_out :: proc(im: ^Importer, path: string) -> bool {
	err := bufio.writer_flush(&im.out)
	if err != nil {log.errorf("records: cannot write %s: %v", path, err)}
	return err == nil
}

@(private = "file")
writer :: proc(im: ^Importer) -> io.Writer {return bufio.writer_to_writer(&im.out)}

@(private = "file")
write_ids :: proc(im: ^Importer, p: ^Plugin) -> bool {
	path := out_path(im, p, ".ids")
	file := open_out(im, path) or_return
	defer os.close(file)
	fmt.wprintln(writer(im), p.name, flush = false)
	for form in p.order {
		if u32(form >> 32) != p.index {continue}
		loc := p.records[form]
		kind := loc.conv.kind if loc.conv != nil else strings.to_lower(loc.rec.type, context.temp_allocator)
		fmt.wprintf(writer(im), "%06x\t%s\t%s\n", u32(form), kind, im.ids[form], flush = false)
		free_all(context.temp_allocator)
	}
	return flush_out(im, path)
}

@(private = "file")
write_blob :: proc(im: ^Importer, p: ^Plugin, form: Form_ID, loc: Located) -> bool {
	_, inflated, ok := esm.fields(loc.rec)
	if !ok {
		im.stats.skipped += 1
		return true
	}
	path, _ := filepath.join({im.out_dir, blob_path(p, form, loc)})
	os.make_directory_all(filepath.dir(path))
	write_text(path, string(inflated if inflated != nil else loc.rec.data)) or_return
	im.stats.blobs += 1
	return true
}

// changed_forms are the forms `p` holds, then the masters' forms whose rows change with them: a
// deleted cell's or topic's children, a perk below a changed one, the lines of a topic with a changed
// one, and the cell of a changed LAND or NAVM.
@(private = "file")
changed_forms :: proc(p: ^Plugin) -> []Form_ID {
	forms := slice.clone_to_dynamic(p.order[:])
	added: map[Form_ID]bool
	add :: proc(p: ^Plugin, form: Form_ID, forms: ^[dynamic]Form_ID, added: ^map[Form_ID]bool) {
		if form in p.records || form in added {return}
		added[form] = true
		append(forms, form)
	}
	add_children :: proc(p: ^Plugin, parent: Form_ID, forms: ^[dynamic]Form_ID, added: ^map[Form_ID]bool) {
		for q in p.view {for child in children_of(q, parent) {add(p, child, forms, added)}}
	}
	for form in p.order {
		loc := p.records[form]
		_, old, overrides := latest({p, false}, form)
		switch loc.rec.type {
		case "LAND", "NAVM":
			add(p, loc.parent, &forms, &added)
			if overrides {add(p, old.parent, &forms, &added)}
		case "INFO":
			add_children(p, loc.parent, &forms, &added)
			if overrides {add_children(p, old.parent, &forms, &added)}
		case "CELL", "DIAL":
			if is_deleted(loc) {add_children(p, form, &forms, &added)}
		}
	}
	if len(p.perks) > 0 {
		for q in p.view {for perk in q.perks {add(p, perk, &forms, &added)}}
	}
	return forms[:]
}

// write_form writes what `p` changes of a form.
@(private = "file")
write_form :: proc(im: ^Importer, p: ^Plugin, form: Form_ID, first: ^bool) {
	im.settled = {}
	now, broken := expand(im, {p, true}, form)
	if broken {
		im.stats.skipped += 1
		return
	}
	todo := changes(settled_rows(im, p, form), now)
	if form not_in p.records && len(now) > 0 {todo = linked_changes(todo)}

	// Only the id of an unread master's record is known: patch every field, and define the entries.
	_, _, known := latest({p, false}, form)
	loc := p.records[form]
	if !known && loc.conv != nil && is_unread(im, form) {
		if len(todo) > 0 {
			todo[0].verb = .Patch
		} else if is_deleted(loc) {
			write_row(im, {.Delete, &Row{kind = loc.conv.kind, id = id_of(im, form)}}, first)
		}
	}
	for c in todo {
		if c.verb != .Patch || len(c.row.fields) > 0 {write_row(im, c, first)}
	}
}

@(private = "file")
Verb :: enum u8 {
	Define,
	Patch,
	Delete,
}

@(private = "file", rodata)
VERB_NAMES := [Verb]string {
	.Define = "define",
	.Patch  = "patch",
	.Delete = "delete",
}

// Change is one record of a mod file. A patch holds the fields that differ, "" for a cleared one.
@(private = "file")
Change :: struct {
	verb: Verb,
	row:  ^Row,
}

@(private = "file")
changes :: proc(old, now: []^Row) -> []Change {
	out := make([dynamic]Change)
	for r in now {
		o := find_row(old, r.kind, r.id)
		if o == nil {
			append(&out, Change{.Define, r})
			continue
		}
		patch := new(Row)
		patch.kind, patch.id = r.kind, r.id
		for f in r.fields {if get(o, f.name) != f.json {append(&patch.fields, f)}}
		for f in o.fields {if f.json != "" && get(r, f.name) == "" {append(&patch.fields, Json_Field{f.name, ""})}}
		if len(patch.fields) > 0 {append(&out, Change{.Patch, patch})}
	}
	for o in old {
		if find_row(now, o.kind, o.id) == nil {append(&out, Change{.Delete, o})}
	}
	return out[:]
}

// LINKED_FIELDS come from more records than the form's own.
@(private = "file")
LINKED_FIELDS := [?]string{"after", "rank_count", "land_blob", "navm_blobs"}

// linked_changes keeps what a plugin changes of a form that it does not hold.
@(private = "file")
linked_changes :: proc(todo: []Change) -> []Change {
	out := make([dynamic]Change)
	for c in todo {
		if c.verb != .Patch {continue}
		#reverse for f, i in c.row.fields {
			if !slice.contains(LINKED_FIELDS[:], f.name) {ordered_remove(&c.row.fields, i)}
		}
		if len(c.row.fields) > 0 {append(&out, c)}
	}
	return out[:]
}

// settled_rows are a form's rows as inklib holds them after `p`'s masters: the changes of each one, in
// order. The last master's version is not enough, because it can lack what an earlier one changed.
@(private = "file")
settled_rows :: proc(im: ^Importer, p: ^Plugin, form: Form_ID) -> []^Row {
	if rows, made := im.settled[p]; made {return rows}
	last, _ := expand(im, {p, false}, form)
	holders := 0
	for q in p.view {if form in q.records {holders += 1}}
	if holders < 2 || len(last) == 0 {return last}

	rows := make([dynamic]^Row)
	for q in p.view {
		if form not_in q.records {continue}
		after, broken := expand(im, {q, true}, form)
		if !broken {apply(&rows, changes(settled_rows(im, q, form), after))}
	}
	if main := find_row(rows[:], last[0].kind, last[0].id); main != nil {
		for name in LINKED_FIELDS {put(main, name, get(last[0], name))}
	}
	im.settled[p] = rows[:]
	return rows[:]
}

@(private = "file")
apply :: proc(rows: ^[dynamic]^Row, todo: []Change) {
	for c in todo {
		at := -1
		for r, i in rows {if r.id == c.row.id && r.kind == c.row.kind {at = i}}
		switch c.verb {
		case .Define:
			copied := new_clone(c.row^)
			copied.fields = slice.clone_to_dynamic(c.row.fields[:])
			if at < 0 {append(rows, copied)} else {rows[at] = copied}
		case .Patch:
			if at < 0 {continue}
			for f in c.row.fields {put(rows[at], f.name, f.json)}
		case .Delete:
			if at >= 0 {ordered_remove(rows, at)}
		}
	}
}

@(private = "file")
write_row :: proc(im: ^Importer, c: Change, first: ^bool) {
	b := strings.builder_make()
	fmt.sbprintf(&b, "\n{{\"verb\": \"%s\", \"kind\": \"%s\", \"id\": \"%s\"", VERB_NAMES[c.verb], c.row.kind, c.row.id)
	if c.verb != .Delete {
		cleared := make([dynamic]string)
		for f in c.row.fields {
			if f.json == "" {
				append(&cleared, quote(f.name))
			} else {
				fmt.sbprintf(&b, ", \"%s\": %s", f.name, f.json)
			}
		}
		if len(cleared) > 0 {fmt.sbprintf(&b, ", \"clear\": %s", list(cleared[:]))}
	}
	strings.write_byte(&b, '}')
	if !first^ {io.write_byte(writer(im), ',')}
	io.write_string(writer(im), strings.to_string(b))
	first^ = false
	im.stats.records += 1
}
