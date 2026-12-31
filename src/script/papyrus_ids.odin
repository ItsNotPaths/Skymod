package script

// The form ids that legacy scripts write as numbers (Game.GetFormFromFile), read from the <mod>.ids files
// the importer makes: a line "<hex6>\t<kind>\t<ink_id>" for each of a plugin's own forms. They work with no
// plugin loaded.

import "base:runtime"
import "core:encoding/json"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"

// Papyrus_IDs is lower-case plugin file name -> its forms by local id.
Papyrus_IDs :: map[string]map[u32]Form_ID

// Id_Resolver finds the form of an inklib record.
Id_Resolver :: #type proc(user: rawptr, kind, ink_id: string) -> (Form_ID, bool)

@(private = "file")
LOCAL_ID :: 0x00FF_FFFF // a script may write its plugin's slot above these bits

// load_ids_text adds the forms of one .ids file, and returns how many it resolved.
load_ids_text :: proc(reg: ^Registry, plugin_file: string, ids_text: string, resolve: Id_Resolver, user: rawptr) -> (loaded: int) {
	key := strings.to_lower(plugin_file, context.temp_allocator)
	if key not_in reg.ids {reg.ids[strings.clone(key, reg.allocator)] = make(map[u32]Form_ID, reg.allocator)}
	forms := &reg.ids[key]
	rest := ids_text
	for line in strings.split_lines_iterator(&rest) {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD() // Skyrim.ids has a line for each of its forms
		hex, _, named := strings.partition(line, "\t")
		kind, _, ink_id := strings.partition(named, "\t")
		local := strconv.parse_uint(hex, 16) or_continue
		if ink_id == "" {continue}
		forms[u32(local) & LOCAL_ID] = resolve(user, kind, ink_id) or_continue
		loaded += 1
	}
	return
}

// load_ids_dir is load_ids_text for each <mod>.ids in `dir`. The <mod>.json beside it names the plugin.
load_ids_dir :: proc(reg: ^Registry, dir: string, resolve: Id_Resolver, user: rawptr) -> (loaded: int) {
	infos, _ := os.read_all_directory_by_path(dir, context.temp_allocator)
	slice.sort_by(infos, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
	for fi in infos {
		if filepath.ext(fi.name) != ".ids" {continue}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		text, err := os.read_entire_file(fi.fullpath, context.allocator)
		if err != nil {
			log.warnf("script: cannot read %s: %v", fi.fullpath, err)
			continue
		}
		defer delete(text)
		mod := filepath.stem(fi.name)
		body := string(text)
		plugin := header_plugin(body)
		if plugin == "" {
			path, _ := filepath.join({dir, strings.concatenate({mod, ".json"}, context.temp_allocator)}, context.temp_allocator)
			plugin = about_plugin(path)
		}
		loaded += load_ids_text(reg, plugin if plugin != "" else mod, body, resolve, user)
	}
	return
}

// header_plugin reads line 1 when an .ids file begins with its plugin filename (no tabs).
@(private = "file")
header_plugin :: proc(text: string) -> string {
	rest := text
	first, ok := strings.split_lines_iterator(&rest)
	if !ok || first == "" || strings.contains_rune(first, '\t') {return ""}
	return first
}

// resolve_plugin_form is the form `local_id` names in `plugin_file`, in any case. A file that no <mod>.json
// named is known by its stem.
resolve_plugin_form :: proc(reg: ^Registry, local_id: u32, plugin_file: string) -> (form: Form_ID, ok: bool) {
	file := strings.to_lower(plugin_file, context.temp_allocator)
	forms, known := reg.ids[file]
	if !known {forms = reg.ids[filepath.stem(file)]}
	form, ok = forms[local_id & LOCAL_ID]
	return
}

@(private)
destroy_ids :: proc(reg: ^Registry) {
	for file, forms in reg.ids {
		delete(file, reg.allocator)
		delete(forms)
	}
	delete(reg.ids)
}

// about_plugin is a mod file's about.plugin, "" for none. It reads only what stands before the records,
// which can be hundreds of MB.
@(private = "file")
about_plugin :: proc(path: string) -> string {
	file, err := os.open(path)
	if err != nil {return ""}
	defer os.close(file)
	buf := make([]u8, 64 * runtime.Kilobyte, context.temp_allocator)
	n, _ := os.read(file, buf)
	head, records, _ := strings.partition(string(buf[:n]), `"records":`)
	if records != "" {head = strings.concatenate({strings.trim_right(head, ", \t\r\n"), "}"}, context.temp_allocator)}
	mod: struct {
		about: struct {
			plugin: string,
		},
	}
	if json.unmarshal_string(head, &mod, allocator = context.temp_allocator) != nil {return ""}
	return mod.about.plugin
}
