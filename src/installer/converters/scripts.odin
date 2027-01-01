package converters

// PEX -> Lua, once, at install. The engine never reads Papyrus: it loads the Lua this writes
// to <content>/scripts, and mods ship their own Lua. The hand rewrites of latent functions ship
// in the binary and are written beside it (mydocs/script-api.md section 10).

import "core:fmt"
import "core:hash"
import "core:log"
import "core:mem/virtual"
import "core:os"
import "base:runtime"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "../../formats/bsa"
import "../../formats/pex"
import "../../transpile"

Script_Stats :: struct {
	converted: int,
	failed:    int, // parse failures; the file is skipped
	rewrites:  int,
}

// REWRITES are <name>[.<variant>].patch.lua files. The install writes the variant that fits this
// game as <name>.patch.lua, and the loader applies it over the transpiled <name>.lua.
REWRITES := #load_directory("../../script/patches")

// EFFECT_CLASSES are the scripts that play the engine's effect archetypes (Value Modifier, ...),
// shipped whole: the install writes each as <name>.lua, for mods to layer over.
EFFECT_CLASSES := #load_directory("../../script/effects")

// SPLIT_LIST names the bodies the transpiler splits at their waits (generated: pexlatent
// --emit-split).
SPLIT_LIST :: #load("split.tsv", string)

// TICK_RATES gives each split class its OnTick rate (generated: tools/tickrates).
TICK_RATES :: #load("tickrates.tsv", string)

// rewrites_hash identifies the shipped rewrites, effect classes, split list and tick rates, so an
// install made with others runs again.
rewrites_hash :: proc() -> u64 {
	h := hash.fnv64a(transmute([]u8)string(SPLIT_LIST))
	h = hash.fnv64a(transmute([]u8)string(TICK_RATES), h)
	for files in ([2][]runtime.Load_Directory_File{REWRITES, EFFECT_CLASSES}) {
		for f in files {
			h = hash.fnv64a(transmute([]u8)f.name, h)
			h = hash.fnv64a(f.data, h)
		}
	}
	return h
}

// convert_scripts transpiles every scripts\*.pex in `archives` into <out_dir>/<name>.lua, name
// lowercased. `archives` is in mount order and a later archive's copy wins, the VFS rule: the
// LE DLC archives ship 73 patched copies of base scripts. An archive that will not open is
// skipped with a warning.
convert_scripts :: proc(archives: []string, out_dir: string, progress: ^Progress = nil) -> (st: Script_Stats, ok: bool) {
	os.make_directory_all(out_dir)
	if !os.is_dir(out_dir) {
		log.errorf("scripts: could not create %q", out_dir)
		return st, false
	}

	opened := make([dynamic]bsa.Archive, 0, len(archives))
	defer {
		for &a in opened {bsa.close(&a)}
		delete(opened)
	}
	Source :: struct {arc, entry: int}
	winner := make(map[string]Source) // lowercased stem -> the copy that wins
	defer {
		for k in winner {delete(k)}
		delete(winner)
	}
	for path in archives {
		a, aok := bsa.open(path)
		if !aok {
			log.warnf("scripts: skipping unreadable archive %q", path)
			continue
		}
		append(&opened, a)
		for e, i in a.entries {
			stem, is_script := script_stem(e.path)
			if !is_script {continue}
			_, had := winner[stem]
			winner[stem] = {len(opened) - 1, i} // an existing entry keeps its own key
			if had {
				delete(stem)
			}
		}
	}

	// Parse and transpile allocate freely; a per-file arena keeps the corpus from piling up.
	scratch: virtual.Arena
	if virtual.arena_init_growing(&scratch) != nil {
		return st, false
	}
	defer virtual.arena_destroy(&scratch)
	context.temp_allocator = virtual.arena_allocator(&scratch)

	opt := transpile.Options {
		split      = transpile.parse_split_list(SPLIT_LIST),
		tick_rates = transpile.parse_tick_rates(TICK_RATES),
	}
	defer {
		for k, v in opt.split {
			delete(k)
			delete(v)
		}
		delete(opt.split)
		for k in opt.tick_rates {delete(k)}
		delete(opt.tick_rates)
	}

	// The first pass reads what the calls of the second need to know about every other script.
	idx: transpile.Class_Index
	transpile.index_init(&idx)
	defer transpile.index_destroy(&idx)
	for _, src in winner {
		p, pok := read_pex(&opened[src.arc], src.entry, context.temp_allocator)
		if pok {transpile.index_add(&idx, &p)}
		virtual.arena_free_all(&scratch)
	}
	transpile.index_finalize(&idx)
	opt.index = &idx

	progress_step(progress, "Converting scripts", len(winner))
	for stem, src in winner {
		progress_note(progress, stem)
		defer progress_done(progress)
		defer virtual.arena_free_all(&scratch)
		p, pok := read_pex(&opened[src.arc], src.entry, context.temp_allocator)
		if !pok {
			log.warnf("scripts: could not parse %s", opened[src.arc].entries[src.entry].path)
			st.failed += 1
			continue
		}
		lua, _ := transpile.transpile(&p, opt, context.temp_allocator)
		out, _ := filepath.join({out_dir, strings.concatenate({stem, ".lua"}, context.temp_allocator)}, context.temp_allocator)
		if err := os.write_entire_file(out, transmute([]u8)lua); err != nil {
			log.errorf("scripts: could not write %q: %v", out, err)
			return st, false
		}
		st.converted += 1
		if rewrite, found := rewrite_for(&p, stem); found {
			out, _ = filepath.join({out_dir, strings.concatenate({stem, ".patch.lua"}, context.temp_allocator)}, context.temp_allocator)
			if err := os.write_entire_file(out, rewrite); err != nil {
				log.errorf("scripts: could not write %q: %v", out, err)
				return st, false
			}
			st.rewrites += 1
		}
	}
	for f in EFFECT_CLASSES {
		out, _ := filepath.join({out_dir, f.name}, context.temp_allocator)
		if err := os.write_entire_file(out, f.data); err != nil {
			log.errorf("scripts: could not write %q: %v", out, err)
			return st, false
		}
	}
	return st, true
}

// rewrite_for picks the shipped rewrite of `stem` whose pinned bodies all match this game's code:
// `<stem>.patch.lua`, or a variant `<stem>.<name>.patch.lua` written for an edition that ships a
// different body. When none matches, the converted script runs as it is.
rewrite_for :: proc(p: ^pex.Pex, stem: string) -> (data: []u8, found: bool) {
	variants := make([dynamic]runtime.Load_Directory_File, context.temp_allocator)
	for f in REWRITES {
		name := strings.to_lower(f.name, context.temp_allocator)
		if !strings.has_suffix(name, ".patch.lua") {continue}
		base := name[:len(name) - len(".patch.lua")]
		if dot := strings.index_byte(base, '.'); dot >= 0 {base = base[:dot]}
		if base == stem {append(&variants, f)}
	}
	for f in variants {
		if rewrite_pins_match(p, f.name, string(f.data), false) {return f.data, true}
	}
	for f in variants {rewrite_pins_match(p, f.name, string(f.data), true)}
	if len(variants) > 0 {log.warnf("scripts: %s: no rewrite matches this game's code; the converted script runs", stem)}
	return nil, false
}

@(private = "file")
read_pex :: proc(a: ^bsa.Archive, entry: int, allocator: runtime.Allocator) -> (p: pex.Pex, ok: bool) {
	data := bsa.extract(a, a.entries[entry], allocator) or_return
	return pex.parse(data, allocator)
}

// script_stem reads an archive path as a script: "scripts\Foo.pex" -> "foo", owned by the caller.
@(private = "file")
script_stem :: proc(path: string) -> (stem: string, ok: bool) {
	lower := strings.to_lower(path)
	if !strings.has_prefix(lower, "scripts\\") || !strings.has_suffix(lower, ".pex") || strings.count(lower, "\\") != 1 {
		delete(lower)
		return "", false
	}
	stem = strings.clone(lower[len("scripts\\"):len(lower) - len(".pex")])
	delete(lower)
	return stem, true
}

// rewrite_pins_match reports whether every body a rewrite was written against ("-- pex:
// [state.]fn hash [hash...]" header lines, one hash per compiled form it fits) has one of its
// hashes here. `report` logs each mismatch.
rewrite_pins_match :: proc(p: ^pex.Pex, name, patch: string, report: bool) -> bool {
	PIN :: "-- pex: "
	ok := true
	text := patch
	for line in strings.split_lines_iterator(&text) {
		if !strings.has_prefix(line, PIN) {continue}
		fields := strings.fields(line[len(PIN):], context.temp_allocator)
		if len(fields) < 2 {
			if report {log.warnf("scripts: %s: bad pin line %q", name, line)}
			ok = false
			continue
		}
		key, want := fields[0], fields[1:]
		state, fn := "", key
		if dot := strings.index_byte(key, '.'); dot >= 0 {state, fn = key[:dot], key[dot + 1:]}
		got, found := u32(0), false
		for &o in p.objects {
			for &s in o.states {
				if !strings.equal_fold(s.name, state) {continue}
				for &f in s.functions {
					if strings.equal_fold(f.name, fn) {got, found = pex.function_hash(&f), true}
				}
			}
		}
		if !found {
			if report {log.warnf("scripts: %s: pinned body %s is not in this game's script", name, key)}
			ok = false
		} else if !slice.contains(want, fmt.tprintf("%08x", got)) {
			if report {log.warnf("scripts: %s: pinned body %s is %08x here, written against %v", name, key, got, want)}
			ok = false
		}
	}
	return ok
}
