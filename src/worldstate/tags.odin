package worldstate

// A form's tags (magic.Tags): the ones content gave it (set_tags), and kw.<editor id> for each
// keyword it has (has_keyword: its base's, an actor's race's and its aliases' too).

import "core:slice"
import "core:strings"
import "../gamedb"
import "../magic"

// add_tag gives `form` one more tag.
@(private)
add_tag :: proc(ws: ^World_State, form: Form_ID, tag: string) {
	old := ws.content.tags[form]
	if slice.contains(old, tag) {return}
	tags := make([]string, len(old) + 1)
	copy(tags, old)
	tags[len(old)] = strings.clone(tag)
	delete(old)
	ws.content.tags[form] = tags
}

// set_tags gives `form` its authored tags, replacing any it had. Not saved: content sets them as
// it loads.
set_tags :: proc(ws: ^World_State, form: Form_ID, tags: []string) {
	if old, ok := ws.content.tags[form]; ok {free_tags(old)}
	ws.content.tags[form] = clone_tags(tags)
}

@(private)
clone_tags :: proc(tags: []string) -> []string {
	own := make([]string, len(tags))
	for t, i in tags {own[i] = strings.clone(t)}
	return own
}

// has_tag reports whether a tag of `form`, of a ref's base, or of any effect of a spell matches
// `pattern` (vanilla's SpellHasKeyword: Aspect of Terror reaches Fireball through its fear rider).
// A kw.<editor id> pattern names one keyword.
has_tag :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, pattern: string) -> bool {
	if own_tag(ws, db, form, pattern) {return true}
	v := spell_view(ws, db, form) or_return
	for e in v.entries {
		if own_tag(ws, db, e.effect, pattern) {return true}
	}
	return false
}

@(private = "file")
own_tag :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, pattern: string) -> bool {
	if strings.has_prefix(pattern, "kw.") {
		for t in ws.content.tags[form] {
			if strings.equal_fold(t, pattern) {return true}
		}
		kw, ok := gamedb.keyword_id(db, pattern[3:])
		return ok && has_keyword(ws, db, form, kw)
	}
	for f in ([]Form_ID{form, ref_base(ws, db, form)}) {
		for t in ws.content.tags[f] {
			if magic.matches(t, pattern) {return true}
		}
	}
	return false
}

@(private)
free_tags :: proc(tags: []string) {
	for t in tags {delete(t)}
	delete(tags)
}
