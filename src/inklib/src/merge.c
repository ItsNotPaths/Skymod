/* Mods, load order, the merged view with its problems, and output. */
#include "ink_internal.h"

/* ---- records and entries ---- */

static size_t record_bucket(const ink_state *state, const inki_shape *kind, ink_str id, uint32_t hash)
{
    size_t bucket = hash & state->bucket_mask;
    for (; state->buckets[bucket]; bucket = (bucket + 1) & state->bucket_mask) {
        const ink_record *record = &state->records[state->buckets[bucket] - 1];
        if (record->hash == hash && record->shape == kind && inki_same(record->id, id)) break;
    }
    return bucket;
}

static uint32_t record_hash(const ink_state *state, const inki_shape *kind, ink_str id)
{
    return inki_hash((uint32_t)(kind - state->shapes), id);
}

ink_record *inki_find_record(const ink_state *state, const inki_shape *kind, ink_str id)
{
    if (!id.data) return NULL;
    uint32_t index = state->buckets[record_bucket(state, kind, id, record_hash(state, kind, id))];
    return index ? &state->records[index - 1] : NULL;
}

ink_record *inki_intern_record(ink_state *state, inki_shape *kind, ink_str id, bool copy_id)
{
    uint32_t hash = record_hash(state, kind, id);
    size_t   bucket = record_bucket(state, kind, id, hash);
    if (state->buckets[bucket]) return &state->records[state->buckets[bucket] - 1];
    if (state->record_count == state->config.record_cap) return NULL;
    if (copy_id && !(id.data = inki_copy_text(state, id))) return NULL;

    ink_record *record = &state->records[state->record_count++];
    memset(record, 0, sizeof *record);
    record->shape = kind;
    record->id = id;
    record->hash = hash;
    state->buckets[bucket] = state->record_count;
    return record;
}

inki_entry *inki_add_entry(ink_state *state, ink_mod *mod, ink_record *record, ink_verb verb)
{
    if (state->entry_count == state->config.entry_cap) return NULL;
    inki_entry *entry = &state->entries[state->entry_count++];
    *entry = (inki_entry){ .mod = mod, .record = record, .next_in_record = record->entries, .verb = verb };
    record->entries = entry;
    if (mod->last)
        mod->last->next_in_mod = entry;
    else
        mod->first = entry;
    mod->last = entry;
    return entry;
}

inki_entry *inki_find_entry(const ink_record *record, const ink_mod *mod)
{
    inki_entry *entry = record->entries;
    while (entry && entry->mod != mod) entry = entry->next_in_record;
    return entry;
}

inki_cell *inki_find_cell(const inki_cells *cells, const inki_field *field)
{
    for (uint32_t i = 0; i < cells->count; i++)
        if (cells->items[i].field == field) return &cells->items[i];
    return NULL;
}

/* ---- loading mods ---- */

/* What a failed load has to give back. */
typedef struct {
    size_t   low, high;
    uint32_t entry_count, record_count, problem_count, lost_problems;
} mark;

static mark set_mark(const ink_state *state)
{
    return (mark){ state->low,          state->high,          state->entry_count,
                   state->record_count, state->problem_count, state->lost_load_problems };
}

static void roll_back(ink_state *state, mark to)
{
    /* The newest entry is always first in its record's list. */
    while (state->entry_count > to.entry_count) {
        const inki_entry *entry = &state->entries[--state->entry_count];
        entry->record->entries = entry->next_in_record;
    }
    /* Newest first, so no other record's probe chain goes through the freed bucket. */
    while (state->record_count > to.record_count) {
        const ink_record *record = &state->records[--state->record_count];
        state->buckets[record_bucket(state, record->shape, record->id, record->hash)] = 0;
    }
    state->low = to.low;
    state->high = to.high;
    state->problem_count = to.problem_count;
    state->lost_load_problems = to.lost_problems;
}

/* Call after roll_back: the source's id can be in the freed area, so it moves down first. */
static void report_failed_mod(ink_state *state, const inki_source *source, ink_str name)
{
    size_t   low = state->low;
    ink_str  id = source->id;
    ink_mod *mod = NULL;
    if (state->problem_count < state->config.problem_cap) {
        char *id_copy = inki_alloc(state, id.len, 1);
        if (id_copy && id.len) memmove(id_copy, id.data, id.len);
        id = (ink_str){ id_copy, id_copy ? id.len : 0 };
        char *name_copy = inki_copy_text(state, name);
        mod = name_copy ? inki_alloc(state, 1, sizeof *mod) : NULL;
        if (mod) {
            *mod = (ink_mod){ .name = { name_copy, name.len } };
        } else {
            state->low = low;
            id = (ink_str){ 0 };
        }
    }
    inki_report(state, true, mod, source->fail_line, source->kind, id, "%s", source->message);
}

static ink_result read_verb(inki_source *source, const inki_token *token, ink_verb *verb)
{
    static const ink_str names[] = { { "define", 6 }, { "patch", 5 }, { "delete", 6 } };
    for (int i = 0; i < 3; i++) {
        if (!inki_same(names[i], inki_token_text(token))) continue;
        *verb = (ink_verb)i;
        return INK_DONE;
    }
    return inki_fail(source, token->line, INK_MALFORMED, "unknown verb '%.*s'", INKI_ARG(inki_token_text(token)));
}

static ink_result read_record(inki_source *source, const inki_token *tokens, uint32_t at)
{
    enum { VERB, KIND, ID, CLEAR, KEYS };
    static const inki_key keys[KEYS] = {
        INKI_KEY("verb", INKI_TOKEN_STRING, true),
        INKI_KEY("kind", INKI_TOKEN_STRING, true),
        INKI_KEY("id", INKI_TOKEN_STRING, true),
        INKI_KEY("clear", INKI_TOKEN_ARRAY, false),
    };
    ink_state *state = source->state;
    uint32_t   found[KEYS], fields, line = tokens[at].line;
    ink_verb   verb = INK_DEFINE;
    source->kind = source->id = (ink_str){ 0 };
    ink_result result = inki_read_object(source, tokens, at, "a record", keys, KEYS, found, &fields);
    if (result == INK_DONE) result = read_verb(source, &tokens[found[VERB]], &verb);
    if (result != INK_DONE) return result;

    ink_str     kind_name = inki_token_text(&tokens[found[KIND]]), id = inki_token_text(&tokens[found[ID]]);
    inki_shape *kind = inki_find_kind(state, kind_name);
    if (!kind) return inki_fail(source, line, INK_MISMATCH, "unknown kind '%.*s'", INKI_ARG(kind_name));
    source->kind = kind->name;
    if (!inki_valid_id(id, state->config.id_length))
        return inki_fail(source, line, INK_MALFORMED, "the id '%.*s' breaks the id rules", INKI_ARG(id));
    source->id = id;

    bool has_clear = found[CLEAR] && tokens[found[CLEAR]].count > 0;
    if (verb == INK_DELETE && (fields || found[CLEAR]))
        return inki_fail(source, line, INK_MALFORMED, "a delete takes no fields and no 'clear'");
    if (verb == INK_DEFINE && found[CLEAR])
        return inki_fail(source, line, INK_MALFORMED, "a define takes no 'clear'");
    if (verb == INK_PATCH && !fields && !has_clear)
        return inki_fail(source, line, INK_MALFORMED, "a patch needs a field or a 'clear' list");

    ink_record *record = inki_intern_record(state, kind, id, false);
    if (!record) return inki_fail(source, line, INK_FULL, "more than %u records", (unsigned)state->config.record_cap);
    if (inki_find_entry(record, source->mod))
        return inki_fail(source, line, INK_MALFORMED, "this mod already has an entry for this record");

    inki_cells cells = { 0 };
    if (verb != INK_DELETE) result = inki_build_cells(source, kind, tokens, at, found[CLEAR], &cells);
    if (result != INK_DONE) return result;
    if (verb == INK_PATCH && cells.count == 0) return INK_DONE; /* only retired fields: nothing is left */

    inki_entry *entry = inki_add_entry(state, source->mod, record, verb);
    if (!entry) return inki_fail(source, line, INK_FULL, "more than %u entries", (unsigned)state->config.entry_cap);
    entry->cells = cells;
    entry->line = line;
    return INK_DONE;
}

static ink_result read_masters(inki_source *source, const inki_token *tokens, uint32_t list)
{
    ink_state *state = source->state;
    uint32_t   count = tokens[list].count, line = tokens[list].line;
    if (count > state->config.master_cap)
        return inki_fail(source, line, INK_FULL, "more than %u masters", (unsigned)state->config.master_cap);
    inki_master *masters = inki_alloc(state, count, sizeof *masters);
    if (!masters) return inki_no_room(source, line);
    source->mod->masters = masters;
    source->mod->master_count = count;
    INKI_EACH_ITEM(tokens, list, at) {
        if (tokens[at].type != INKI_TOKEN_STRING)
            return inki_fail(source, tokens[at].line, INK_MALFORMED, "a master must be a string");
        *masters++ = (inki_master){ inki_token_text(&tokens[at]), NULL };
    }
    return INK_DONE;
}

static ink_result read_mod(inki_source *source, ink_str text)
{
    enum { MASTERS, RECORDS, ABOUT, KEYS };
    static const inki_key keys[KEYS] = {
        INKI_KEY("masters", INKI_TOKEN_ARRAY, true),
        INKI_KEY("records", INKI_TOKEN_ARRAY, true),
        INKI_KEY("about", INKI_TOKEN_OBJECT, false),
    };
    ink_state  *state = source->state;
    inki_token *tokens;
    uint32_t    found[KEYS];
    if (text.len > state->config.mod_bytes || text.len >= INKI_NONE)
        return inki_fail(source, 0, INK_FULL, "the file is too big");
    char *copy = inki_copy_text(state, text);
    if (!copy) return inki_no_room(source, 0);

    inki_stream records = { .key = keys[RECORDS].name, .read = read_record, .source = *source };
    ink_result  result = inki_tokenize(source, copy, text.len, 0, &records, &tokens);
    if (result == INK_DONE) result = inki_read_object(source, tokens, 0, "a mod", keys, KEYS, found, NULL);
    if (result == INK_DONE) result = read_masters(source, tokens, found[MASTERS]);
    if (result != INK_DONE) return result;
    if (found[ABOUT]) {
        /* The tokenizer decoded strings in place, so take the original bytes again. */
        const inki_token *about = &tokens[found[ABOUT]];
        size_t            start = (size_t)(about->data - copy);
        memcpy(copy + start, text.data + start, about->len);
        source->mod->about = inki_token_text(about);
    }
    if (records.result != INK_DONE) *source = records.source;
    return records.result;
}

static ink_result start_mod(ink_state *state, ink_str name, ink_mod **mod)
{
    if (!inki_valid_text(name)) return INK_MALFORMED;
    for (uint32_t i = 0; i < state->mod_count; i++)
        if (inki_same(state->order[i]->name, name)) return INK_REFUSED;
    if (state->mod_count == state->config.mod_cap) return INK_FULL;
    char *copy = inki_copy_text(state, name);
    if (!copy) return INK_FULL;
    *mod = &state->mods[state->mod_count];
    **mod = (ink_mod){ .state = state, .name = { copy, name.len }, .position = state->mod_count };
    return INK_DONE;
}

static ink_result finish_mod(ink_state *state, ink_mod *mod, ink_mod **out)
{
    state->order[state->mod_count++] = mod;
    if (out) *out = mod;
    return INK_DONE;
}

ink_result ink_add_mod(ink_state *state, ink_str name, ink_str text, ink_mod **mod)
{
    if (!state || (!text.data && text.len)) return INK_MISSING;
    mark        before = set_mark(state);
    inki_source source = { .state = state, .from_file = true };
    ink_result  result = start_mod(state, name, &source.mod);
    if (result != INK_DONE) return result;
    result = read_mod(&source, text);
    if (result == INK_DONE) {
        state->high = before.high;
        return finish_mod(state, source.mod, mod);
    }
    roll_back(state, before);
    report_failed_mod(state, &source, name);
    return result;
}

ink_result ink_new_mod(ink_state *state, ink_str name, ink_mod **mod)
{
    if (!state) return INK_MISSING;
    ink_mod   *made;
    ink_result result = start_mod(state, name, &made);
    return result == INK_DONE ? finish_mod(state, made, mod) : result;
}

/* ---- load order ---- */

ink_result ink_mod_count(const ink_state *state, uint32_t *count)
{
    if (!state || !count) return INK_MISSING;
    *count = state->mod_count;
    return INK_DONE;
}

ink_result ink_mod_at(const ink_state *state, uint32_t index, ink_mod **mod)
{
    if (!state || !mod || index >= state->mod_count) return INK_MISSING;
    *mod = state->order[index];
    return INK_DONE;
}

ink_result ink_move(ink_state *state, ink_mod *mod, uint32_t index)
{
    if (!state || !mod || mod->state != state || index >= state->mod_count) return INK_MISSING;
    while (mod->position != index) {
        uint32_t from = mod->position, to = from < index ? from + 1 : from - 1;
        state->order[from] = state->order[to];
        state->order[from]->position = from;
        state->order[to] = mod;
        mod->position = to;
    }
    return INK_DONE;
}

static ink_mod *find_mod(const ink_state *state, ink_str name)
{
    for (uint32_t i = 0; i < state->mod_count; i++)
        if (inki_same(state->order[i]->name, name)) return state->order[i];
    return NULL;
}

static void report_mod(ink_state *state, const ink_mod *mod, const char *format, ink_str name)
{
    inki_report(state, false, mod, 1, (ink_str){ 0 }, (ink_str){ 0 }, format, INKI_ARG(name));
}

/* Sets each master's mod. False when one is missing. */
static bool find_masters(ink_state *state)
{
    bool all = true;
    for (uint32_t i = 0; i < state->mod_count; i++) {
        const ink_mod *mod = state->order[i];
        for (uint32_t m = 0; m < mod->master_count; m++) {
            mod->masters[m].mod = find_mod(state, mod->masters[m].name);
            if (mod->masters[m].mod) continue;
            report_mod(state, mod, "the master '%.*s' is missing", mod->masters[m].name);
            all = false;
        }
    }
    return all;
}

/* The first master that is not in the first `placed` places of the order, or NULL. */
static const ink_mod *unplaced_master(const ink_mod *mod, uint32_t placed)
{
    for (uint32_t m = 0; m < mod->master_count; m++) {
        const ink_mod *master = mod->masters[m].mod;
        if (master && master->position >= placed) return master;
    }
    return NULL;
}

static void report_master_cycle(ink_state *state, uint32_t placed)
{
    /* Every mod left waits for another one left, so this many steps end inside a cycle. */
    const ink_mod *mod = state->order[placed];
    for (uint32_t i = placed; i < state->mod_count; i++) mod = unplaced_master(mod, placed);
    report_mod(state, mod, "its master '%.*s' depends on it: a master cycle", unplaced_master(mod, placed)->name);
}

/* Each step takes the first mod in the caller's order whose masters are all placed. */
ink_result ink_sort(ink_state *state)
{
    if (!state) return INK_MISSING;
    inki_drop_view_problems(state);
    if (!find_masters(state)) return INK_ORDER;

    size_t    low = state->low;
    ink_mod **original = inki_alloc(state, state->mod_count, sizeof(ink_mod *));
    if (!original) return INK_FULL;
    state->low = low;
    if (state->mod_count) memcpy(original, state->order, state->mod_count * sizeof(ink_mod *));

    for (uint32_t placed = 0; placed < state->mod_count; placed++) {
        uint32_t next = placed;
        while (next < state->mod_count && unplaced_master(state->order[next], placed)) next++;
        if (next < state->mod_count) {
            ink_move(state, state->order[next], placed);
            continue;
        }
        report_master_cycle(state, placed);
        for (uint32_t i = 0; i < state->mod_count; i++) {
            state->order[i] = original[i];
            state->order[i]->position = i;
        }
        return INK_ORDER;
    }
    return INK_DONE;
}

ink_str ink_mod_name(const ink_mod *mod)
{
    return mod ? mod->name : (ink_str){ 0 };
}

ink_result ink_master_count(const ink_mod *mod, uint32_t *count)
{
    if (!mod || !count) return INK_MISSING;
    *count = mod->master_count;
    return INK_DONE;
}

ink_result ink_master_at(const ink_mod *mod, uint32_t index, ink_str *name)
{
    if (!mod || !name || index >= mod->master_count) return INK_MISSING;
    *name = mod->masters[index].name;
    return INK_DONE;
}

ink_result ink_about(const ink_mod *mod, ink_str *json)
{
    if (!mod || !json || !mod->about.data) return INK_MISSING;
    *json = mod->about;
    return INK_DONE;
}

/* ---- merge ---- */

void inki_forget_view(ink_state *state)
{
    for (uint32_t i = 0; i < state->record_count; i++) state->records[i].view = (inki_view){ 0 };
    for (uint32_t i = 0; i < state->shape_count; i++) {
        inki_shape *shape = &state->shapes[i];
        shape->records = NULL;
        shape->record_count = 0;
        shape->first_defined = shape->last_defined = NULL;
    }
    state->conflicts = NULL;
    state->conflict_count = 0;
    state->merged = false;
    state->high = state->arena_size;
}

static bool in_view(const ink_record *record)
{
    return record && record->view.state != INKI_VIEW_ABSENT;
}

static bool check_order(ink_state *state)
{
    bool right = find_masters(state);
    for (uint32_t i = 0; i < state->mod_count; i++) {
        const ink_mod *master = unplaced_master(state->order[i], i);
        if (!master) continue;
        report_mod(state, state->order[i], "the master '%.*s' must load earlier", master->name);
        right = false;
    }
    return right;
}

/* Puts each record's entries in load order. Walks the mods backwards because it pushes at the front. */
static void relink_entries(ink_state *state)
{
    for (uint32_t i = 0; i < state->record_count; i++) state->records[i].entries = NULL;
    for (uint32_t i = state->mod_count; i-- > 0;) {
        for (inki_entry *entry = state->order[i]->first; entry; entry = entry->next_in_mod) {
            entry->applied = false;
            entry->next_in_record = entry->record->entries;
            entry->record->entries = entry;
        }
    }
}

static bool apply_define(ink_state *state, const inki_entry *entry)
{
    ink_record *record = entry->record;
    inki_shape *kind = record->shape;
    inki_view  *view = &record->view;
    if (in_view(record)) {
        if (kind->field_count) memset(view->slots, 0, kind->field_count * sizeof *view->slots);
    } else {
        view->slots = inki_alloc_view(state, kind->field_count, sizeof *view->slots);
        if (!view->slots) return false;
        if (kind->last_defined)
            kind->last_defined->view.next_defined = record;
        else
            kind->first_defined = record;
        kind->last_defined = record;
        kind->record_count++;
    }
    view->state = INKI_VIEW_PRESENT;
    view->source = entry->mod;
    return true;
}

static ink_result apply_entry(ink_state *state, inki_entry *entry)
{
    static const char *const verbs[] = { "define", "patch", "delete" };
    ink_record *record = entry->record;
    inki_view  *view = &record->view;
    if (entry->verb != INK_DEFINE && view->state != INKI_VIEW_PRESENT) {
        inki_report(state, false, entry->mod, entry->line, record->shape->name, record->id, "%s of a %s record",
                    verbs[entry->verb], view->state == INKI_VIEW_DELETED ? "deleted" : "missing");
        return INK_DONE;
    }
    if (entry->verb == INK_DEFINE && !apply_define(state, entry)) return INK_FULL;
    if (entry->verb == INK_DELETE) {
        if (record->shape->field_count) memset(view->slots, 0, record->shape->field_count * sizeof *view->slots);
        view->state = INKI_VIEW_DELETED;
        view->source = entry->mod;
    }
    for (uint32_t i = 0; i < entry->cells.count; i++)
        view->slots[entry->cells.items[i].field->index] = (inki_slot){ entry->cells.items[i].value, entry->mod };
    entry->applied = true;
    return INK_DONE;
}

static ink_result apply_mods(ink_state *state)
{
    for (uint32_t i = 0; i < state->mod_count; i++) {
        for (inki_entry *entry = state->order[i]->first; entry; entry = entry->next_in_mod) {
            ink_result result = apply_entry(state, entry);
            if (result != INK_DONE) return result;
        }
    }
    return INK_DONE;
}

/* Gives each kind its record array, and each record room for its child lists. */
static ink_result index_records(ink_state *state)
{
    for (uint32_t i = state->struct_count; i < state->shape_count; i++) {
        inki_shape *kind = &state->shapes[i];
        kind->records = inki_alloc_view(state, kind->record_count, sizeof *kind->records);
        if (!kind->records) return INK_FULL;
        uint32_t count = 0;
        for (ink_record *record = kind->first_defined; record; record = record->view.next_defined) {
            kind->records[count++] = record;
            record->view.children = inki_alloc_view(state, kind->child_kinds, sizeof *record->view.children);
            if (!record->view.children) return INK_FULL;
        }
    }
    return INK_DONE;
}

/* ---- validation ---- */

typedef struct {
    const ink_record *from;
    const inki_field *field;
    ink_record       *to;
} link;

/* One present record's field while its value is checked. */
typedef struct {
    ink_state        *state;
    ink_record       *record;
    const inki_field *field;
    const inki_slot  *slot;
    uint32_t          link_count;
} checker;

static void report_required(const checker *c, const inki_field *missing, uint32_t line)
{
    const ink_mod    *mod = c->slot->source ? c->slot->source : c->record->view.source;
    const inki_entry *entry = inki_find_entry(c->record, mod);
    bool              nested = missing != c->field;
    if (line == 0 && entry) line = entry->line;
    inki_report(c->state, false, mod, line, c->record->shape->name, c->record->id,
                "the required field '%.*s%s%.*s' is not set", INKI_ARG(c->field->name), nested ? "." : "",
                nested ? inki_clip(missing->name) : 0, missing->name.data);
}

static const inki_shape *kind_with_id(const ink_state *state, ink_str id)
{
    for (uint32_t i = state->struct_count; i < state->shape_count; i++)
        if (in_view(inki_find_record(state, &state->shapes[i], id))) return &state->shapes[i];
    return NULL;
}

static void report_bad_reference(const checker *c, const inki_field *field, const ink_value *value, bool deleted)
{
    ink_str           id = value->as.text, name = field->name, wanted = field->shape->name;
    const inki_shape *other = deleted ? NULL : kind_with_id(c->state, id);
    const char       *what = field->role == INKI_PARENT_FIELD ? "parent" : "record";
    ink_str           kind = c->record->shape->name;
    if (other)
        inki_report(c->state, false, c->slot->source, value->line, kind, c->record->id,
                    "'%.*s' points at '%.*s', which is a %.*s and not a %.*s", INKI_ARG(name), INKI_ARG(id),
                    INKI_ARG(other->name), INKI_ARG(wanted));
    else
        inki_report(c->state, false, c->slot->source, value->line, kind, c->record->id,
                    "'%.*s' points at the %s %s '%.*s' of kind '%.*s'", INKI_ARG(name), deleted ? "deleted" : "missing",
                    what, INKI_ARG(id), INKI_ARG(wanted));
}

/* Links go one after the other in the free area, so together they are an array. */
static bool check_reference(checker *c, const inki_field *field, const ink_value *value)
{
    ink_record *target = inki_find_record(c->state, field->shape, value->as.text);
    if (!in_view(target)) {
        report_bad_reference(c, field, value, false);
        return true;
    }
    if (target->view.state == INKI_VIEW_DELETED) report_bad_reference(c, field, value, true);
    if (field->role == INKI_PARENT_FIELD) c->record->view.parent = target;
    if (field->role == INKI_AFTER_FIELD && target->view.state == INKI_VIEW_PRESENT) c->record->view.after = target;
    if (target->view.last_referring == c->slot) return true;

    link *made = inki_alloc(c->state, 1, sizeof *made);
    if (!made) return false;
    *made = (link){ c->record, c->field, target };
    target->view.last_referring = c->slot;
    target->view.referrer_count++;
    c->link_count++;
    return true;
}

/* False: no room. */
static bool check_value(checker *c, const inki_field *field, const ink_value *value)
{
    if (value->type == INK_LIST) {
        for (uint32_t i = 0; i < value->as.list.count; i++)
            if (!check_value(c, field, &value->as.list.items[i])) return false;
        return true;
    }
    if (field->type == INKI_REFERENCE) return check_reference(c, field, value);
    if (field->type != INKI_STRUCT) return true;

    const inki_cells *cells = &value->as.cells;
    uint32_t          next = 0;
    for (uint32_t i = 0; i < field->shape->field_count; i++) {
        const inki_field *inner = &field->shape->fields[i];
        if (next < cells->count && cells->items[next].field == inner) {
            if (!check_value(c, inner, cells->items[next++].value)) return false;
        } else if (inner->required) {
            report_required(c, inner, value->line);
        }
    }
    return true;
}

static bool check_record(checker *c)
{
    const inki_shape *kind = c->record->shape;
    for (uint32_t i = 0; i < kind->field_count; i++) {
        c->field = &kind->fields[i];
        c->slot = &c->record->view.slots[i];
        if (c->slot->value) {
            if (!check_value(c, c->field, c->slot->value)) return false;
        } else if (c->field->required) {
            report_required(c, c->field, 0);
        }
    }
    return true;
}

/* Turns the links into one referrer array per target. */
static bool group_referrers(ink_state *state, const link *links, uint32_t count)
{
    for (uint32_t i = 0; i < count; i++) {
        inki_view *view = &links[i].to->view;
        if (!view->referrers) {
            view->referrers = inki_alloc_view(state, view->referrer_count, sizeof *view->referrers);
            if (!view->referrers) return false;
            view->referrer_count = 0;
        }
        view->referrers[view->referrer_count++] = (ink_referrer){ links[i].from, links[i].field->name };
    }
    return true;
}

static ink_result check_records(ink_state *state)
{
    size_t      low = state->low;
    const link *links = (const void *)(state->arena + low);
    checker     c = { .state = state };
    bool        fits = true;
    for (uint32_t i = state->struct_count; fits && i < state->shape_count; i++) {
        for (uint32_t r = 0; fits && r < state->shapes[i].record_count; r++) {
            c.record = state->shapes[i].records[r];
            if (c.record->view.state == INKI_VIEW_PRESENT) fits = check_record(&c);
        }
    }
    fits = fits && group_referrers(state, links, c.link_count);
    state->low = low;
    return fits ? INK_DONE : INK_FULL;
}

/* ---- children ---- */

static void report_after(ink_state *state, const ink_record *record, const char *format)
{
    const inki_slot *slot = &record->view.slots[1]; /* parent, then `after` */
    inki_report(state, false, slot->source, slot->value->line, record->shape->name, record->id, format,
                INKI_ARG(slot->value->as.text));
}

/* An `after` that cannot be followed counts as no `after`. */
static void settle_after(ink_state *state, const inki_shape *kind)
{
    for (uint32_t i = 0; i < kind->record_count; i++) {
        inki_view *view = &kind->records[i]->view;
        if (!view->after || view->after->view.parent == view->parent) continue;
        if (view->parent) report_after(state, kind->records[i], "'after' points at '%.*s', which has a different parent");
        view->after = NULL;
    }
    for (uint32_t i = 0; i < kind->record_count; i++) {
        ink_record *record = kind->records[i];
        for (; record && !record->view.walk; record = record->view.after) record->view.walk = i + 1;
        if (!record || record->view.walk != i + 1) continue;
        report_after(state, record, "'after' points at '%.*s', which makes a cycle");
        while (record->view.after) {
            ink_record *next = record->view.after;
            record->view.after = NULL;
            record = next;
        }
    }
}

static void add_child(ink_record *child)
{
    inki_children *children = &child->view.parent->view.children[child->shape->child_slot];
    children->items[children->count++] = child;
}

static ink_result group_children(ink_state *state, const inki_shape *kind)
{
    const inki_shape *parents = kind->parent;
    if (kind->ordered) settle_after(state, kind);
    for (uint32_t i = 0; i < kind->record_count; i++) {
        const ink_record *parent = kind->records[i]->view.parent;
        if (parent) parent->view.children[kind->child_slot].count++;
    }
    for (uint32_t i = 0; i < parents->record_count; i++) {
        inki_children *children = &parents->records[i]->view.children[kind->child_slot];
        children->items = inki_alloc_view(state, children->count, sizeof *children->items);
        if (!children->items) return INK_FULL;
        children->count = 0;
    }

    /* Backwards, because it pushes at the front. */
    for (uint32_t i = kind->record_count; i-- > 0;) {
        ink_record *record = kind->records[i], *after = record->view.after;
        if (!after) continue;
        record->view.next_follower = after->view.first_follower;
        after->view.first_follower = record;
    }
    for (uint32_t i = 0; i < kind->record_count; i++)
        if (kind->records[i]->view.parent && !kind->records[i]->view.after) add_child(kind->records[i]);
    /* Each list grows while it is walked: a child's followers join after all children placed so far. */
    for (uint32_t i = 0; kind->ordered && i < parents->record_count; i++) {
        const inki_children *children = &parents->records[i]->view.children[kind->child_slot];
        for (uint32_t c = 0; c < children->count; c++)
            for (ink_record *next = children->items[c]->view.first_follower; next; next = next->view.next_follower)
                add_child(next);
    }
    return INK_DONE;
}

/* ---- conflicts ---- */

static bool same_value(const ink_value *a, const ink_value *b)
{
    if (a->type != b->type) return false;
    switch (a->type) {
    case INK_TEXT: return inki_same(a->as.text, b->as.text);
    case INK_INTEGER: return a->as.integer == b->as.integer;
    case INK_DECIMAL: return a->as.decimal == b->as.decimal;
    case INK_BOOLEAN: return a->as.boolean == b->as.boolean;
    case INK_LIST:
        if (a->as.list.count != b->as.list.count) return false;
        for (uint32_t i = 0; i < a->as.list.count; i++)
            if (!same_value(&a->as.list.items[i], &b->as.list.items[i])) return false;
        return true;
    case INK_STRUCT:
        if (a->as.cells.count != b->as.cells.count) return false;
        for (uint32_t i = 0; i < a->as.cells.count; i++)
            if (a->as.cells.items[i].field != b->as.cells.items[i].field ||
                !same_value(a->as.cells.items[i].value, b->as.cells.items[i].value))
                return false;
        return true;
    }
    return false;
}

static bool in_conflict(const ink_record *record, const inki_field *field)
{
    const ink_value *first = NULL;
    for (const inki_entry *entry = record->entries; entry; entry = entry->next_in_record) {
        if (!entry->applied || entry->mod == record->view.source) continue;
        const inki_cell *cell = inki_find_cell(&entry->cells, field);
        if (!cell || !cell->value) continue;
        if (first && !same_value(first, cell->value)) return true;
        if (!first) first = cell->value;
    }
    return false;
}

/* Counts when state->conflicts is NULL, fills it otherwise. */
static void scan_conflicts(ink_state *state)
{
    state->conflict_count = 0;
    for (uint32_t i = state->struct_count; i < state->shape_count; i++) {
        const inki_shape *kind = &state->shapes[i];
        for (uint32_t r = 0; r < kind->record_count; r++) {
            const ink_record *record = kind->records[r];
            const inki_entry *entry = record->entries;
            /* A conflict takes the define and two more entries. */
            if (record->view.state != INKI_VIEW_PRESENT || !entry->next_in_record || !entry->next_in_record->next_in_record) continue;
            for (uint32_t f = 0; f < kind->field_count; f++) {
                if (!in_conflict(record, &kind->fields[f])) continue;
                if (state->conflicts)
                    state->conflicts[state->conflict_count] = (ink_conflict){ record, kind->fields[f].name };
                state->conflict_count++;
            }
        }
    }
}

static ink_result find_conflicts(ink_state *state)
{
    scan_conflicts(state);
    if (state->conflict_count == 0) return INK_DONE;
    state->conflicts = inki_alloc_view(state, state->conflict_count, sizeof *state->conflicts);
    if (!state->conflicts) return INK_FULL;
    scan_conflicts(state);
    return INK_DONE;
}

ink_result ink_merge(ink_state *state)
{
    if (!state) return INK_MISSING;
    inki_drop_view_problems(state);
    if (!check_order(state)) return INK_ORDER;

    inki_forget_view(state);
    relink_entries(state);
    ink_result result = apply_mods(state);
    if (result == INK_DONE) result = index_records(state);
    if (result == INK_DONE) result = check_records(state);
    for (uint32_t i = state->struct_count; result == INK_DONE && i < state->shape_count; i++)
        if (state->shapes[i].parent) result = group_children(state, &state->shapes[i]);
    if (result == INK_DONE) result = find_conflicts(state);
    if (result == INK_DONE)
        state->merged = true;
    else
        inki_forget_view(state);
    return result;
}

/* ---- output ---- */

static void put_record_start(inki_writer *writer, bool first, const char *verb, const ink_record *record)
{
    inki_put_cstr(writer, first ? "\n    {\n      \"verb\": \"" : ",\n    {\n      \"verb\": \"");
    inki_put_cstr(writer, verb);
    inki_put_cstr(writer, "\",\n      \"kind\": ");
    inki_put_string(writer, record->shape->name);
    inki_put_cstr(writer, ",\n      \"id\": ");
    inki_put_string(writer, record->id);
}

static void put_field(inki_writer *writer, const inki_field *field, const ink_value *value)
{
    inki_put_cstr(writer, ",\n      ");
    inki_put_string(writer, field->name);
    inki_put_cstr(writer, ": ");
    inki_put_value(writer, value);
}

static ink_result finish_output(inki_writer *writer, bool any_records, size_t *length)
{
    inki_put_cstr(writer, any_records ? "\n  ]\n}\n" : "]\n}\n");
    *length = writer->length;
    return writer->length > writer->capacity ? INK_FULL : INK_DONE;
}

ink_result ink_write_merged(const ink_state *state, char *out, size_t capacity, size_t *length)
{
    if (!state || !state->merged || !length || (!out && capacity)) return INK_MISSING;
    inki_writer writer = { out, capacity, 0 };
    bool        any = false;
    inki_put_cstr(&writer, "{\n  \"masters\": [],\n  \"records\": [");
    for (uint32_t i = state->struct_count; i < state->shape_count; i++) {
        const inki_shape *kind = &state->shapes[i];
        for (uint32_t r = 0; r < kind->record_count; r++) {
            const ink_record *record = kind->records[r];
            if (record->view.state != INKI_VIEW_PRESENT) continue;
            put_record_start(&writer, !any, "define", record);
            for (uint32_t f = 0; f < kind->field_count; f++)
                if (record->view.slots[f].value) put_field(&writer, &kind->fields[f], record->view.slots[f].value);
            inki_put_cstr(&writer, "\n    }");
            any = true;
        }
    }
    return finish_output(&writer, any, length);
}

static void put_clear(inki_writer *writer, const inki_cells *cells)
{
    bool any = false;
    for (uint32_t i = 0; i < cells->count; i++) {
        if (cells->items[i].value) continue;
        inki_put_cstr(writer, any ? ", " : ",\n      \"clear\": [");
        inki_put_string(writer, cells->items[i].field->name);
        any = true;
    }
    if (any) inki_put_cstr(writer, "]");
}

ink_result ink_write_mod(const ink_state *state, const ink_mod *mod, char *out, size_t capacity, size_t *length)
{
    static const char *const verbs[] = { "define", "patch", "delete" };
    if (!state || !mod || mod->state != state || !length || (!out && capacity)) return INK_MISSING;
    inki_writer writer = { out, capacity, 0 };
    inki_put_cstr(&writer, "{\n  \"masters\": [");
    for (uint32_t i = 0; i < mod->master_count; i++) {
        if (i > 0) inki_put_cstr(&writer, ", ");
        inki_put_string(&writer, mod->masters[i].name);
    }
    inki_put_cstr(&writer, "]");
    if (mod->about.data) {
        inki_put_cstr(&writer, ",\n  \"about\": ");
        inki_put(&writer, mod->about.data, mod->about.len);
    }
    inki_put_cstr(&writer, ",\n  \"records\": [");
    for (const inki_entry *entry = mod->first; entry; entry = entry->next_in_mod) {
        put_record_start(&writer, entry == mod->first, verbs[entry->verb], entry->record);
        for (uint32_t i = 0; i < entry->cells.count; i++)
            if (entry->cells.items[i].value) put_field(&writer, entry->cells.items[i].field, entry->cells.items[i].value);
        put_clear(&writer, &entry->cells);
        inki_put_cstr(&writer, "\n    }");
    }
    return finish_output(&writer, mod->first != NULL, length);
}

/* ---- reading the merged view ---- */

ink_result ink_kind_count(const ink_state *state, uint32_t *count)
{
    if (!state || !count) return INK_MISSING;
    *count = state->shape_count - state->struct_count;
    return INK_DONE;
}

ink_result ink_kind_at(const ink_state *state, uint32_t index, ink_str *name)
{
    if (!state || !name || index >= state->shape_count - state->struct_count) return INK_MISSING;
    *name = state->shapes[state->struct_count + index].name;
    return INK_DONE;
}

ink_result ink_record_count(const ink_state *state, ink_str kind, uint32_t *count)
{
    const inki_shape *shape = state ? inki_find_kind(state, kind) : NULL;
    if (!shape || !count) return INK_MISSING;
    *count = shape->record_count;
    return INK_DONE;
}

ink_result ink_record_at(const ink_state *state, ink_str kind, uint32_t index, const ink_record **record)
{
    const inki_shape *shape = state ? inki_find_kind(state, kind) : NULL;
    if (!shape || !record || index >= shape->record_count) return INK_MISSING;
    *record = shape->records[index];
    return INK_DONE;
}

ink_result ink_find(const ink_state *state, ink_str kind, ink_str id, const ink_record **record)
{
    const inki_shape *shape = state ? inki_find_kind(state, kind) : NULL;
    const ink_record *found = shape ? inki_find_record(state, shape, id) : NULL;
    if (!record || !in_view(found)) return INK_MISSING;
    *record = found;
    return INK_DONE;
}

ink_str ink_record_kind(const ink_record *record)
{
    return record ? record->shape->name : (ink_str){ 0 };
}

ink_str ink_record_id(const ink_record *record)
{
    return record ? record->id : (ink_str){ 0 };
}

ink_record_state ink_record_status(const ink_record *record)
{
    return record && record->view.state == INKI_VIEW_PRESENT ? INK_PRESENT : INK_DELETED;
}

const ink_mod *ink_record_source(const ink_record *record)
{
    return record ? record->view.source : NULL;
}

static const inki_field *view_field(const ink_record *record, ink_str name)
{
    return in_view(record) ? inki_find_field(record->shape, name) : NULL;
}

ink_result ink_field(const ink_record *record, ink_str field, const ink_value **value, ink_field_state *state,
                     const ink_mod **source)
{
    const inki_field *found = view_field(record, field);
    if (!found) return INK_MISSING;
    const inki_slot *slot = &record->view.slots[found->index];
    if (value) *value = slot->value;
    if (state) *state = slot->value ? INK_SET : slot->source ? INK_CLEARED : INK_UNSET;
    if (source) *source = slot->source;
    return INK_DONE;
}

static const inki_children *find_children(const ink_record *record, ink_str kind)
{
    if (!in_view(record) || !record->view.children) return NULL;
    const inki_shape *shape = inki_find_kind(record->shape->state, kind);
    return shape && shape->parent == record->shape ? &record->view.children[shape->child_slot] : NULL;
}

ink_result ink_child_count(const ink_record *record, ink_str kind, uint32_t *count)
{
    const inki_children *children = find_children(record, kind);
    if (!children || !count) return INK_MISSING;
    *count = children->count;
    return INK_DONE;
}

ink_result ink_child_at(const ink_record *record, ink_str kind, uint32_t index, const ink_record **child)
{
    const inki_children *children = find_children(record, kind);
    if (!children || !child || index >= children->count) return INK_MISSING;
    *child = children->items[index];
    return INK_DONE;
}

ink_result ink_referrer_count(const ink_state *state, const ink_record *record, uint32_t *count)
{
    if (!state || !count || !in_view(record)) return INK_MISSING;
    *count = record->view.referrer_count;
    return INK_DONE;
}

ink_result ink_referrer_at(const ink_state *state, const ink_record *record, uint32_t index, ink_referrer *referrer)
{
    if (!state || !referrer || !in_view(record) || index >= record->view.referrer_count) return INK_MISSING;
    *referrer = record->view.referrers[index];
    return INK_DONE;
}

/* Returns the number of steps, and fills *step with the one at index. */
static uint32_t walk_history(const ink_record *record, const inki_field *field, uint32_t index, ink_step *step)
{
    ink_field_state state = INK_UNSET;
    uint32_t        count = 0;
    for (const inki_entry *entry = record->entries; entry; entry = entry->next_in_record) {
        const inki_cell *cell = inki_find_cell(&entry->cells, field);
        bool             drops = entry->verb != INK_PATCH && state != INK_UNSET;
        if (!entry->applied || (!cell && !drops)) continue;
        state = !cell ? INK_UNSET : cell->value ? INK_SET : INK_CLEARED;
        if (step && count == index) *step = (ink_step){ entry->mod, entry->verb, state, cell ? cell->value : NULL };
        count++;
    }
    return count;
}

ink_result ink_history_count(const ink_record *record, ink_str field, uint32_t *count)
{
    const inki_field *found = view_field(record, field);
    if (!found || !count) return INK_MISSING;
    *count = walk_history(record, found, 0, NULL);
    return INK_DONE;
}

ink_result ink_history_at(const ink_record *record, ink_str field, uint32_t index, ink_step *step)
{
    const inki_field *found = view_field(record, field);
    if (!found || !step) return INK_MISSING;
    return index < walk_history(record, found, index, step) ? INK_DONE : INK_MISSING;
}

ink_result ink_conflict_count(const ink_state *state, uint32_t *count)
{
    if (!state || !count) return INK_MISSING;
    *count = state->conflict_count;
    return INK_DONE;
}

ink_result ink_conflict_at(const ink_state *state, uint32_t index, ink_conflict *conflict)
{
    if (!state || !conflict || index >= state->conflict_count) return INK_MISSING;
    *conflict = state->conflicts[index];
    return INK_DONE;
}

/* ---- values ---- */

ink_type ink_value_type(const ink_value *value)
{
    return value ? value->type : INK_TEXT;
}

ink_result ink_text(const ink_value *value, ink_str *text)
{
    if (!value || !text) return INK_MISSING;
    if (value->type != INK_TEXT) return INK_MISMATCH;
    *text = value->as.text;
    return INK_DONE;
}

ink_result ink_integer(const ink_value *value, int64_t *number)
{
    if (!value || !number) return INK_MISSING;
    if (value->type != INK_INTEGER) return INK_MISMATCH;
    *number = value->as.integer;
    return INK_DONE;
}

ink_result ink_decimal(const ink_value *value, double *number)
{
    if (!value || !number) return INK_MISSING;
    if (value->type != INK_DECIMAL) return INK_MISMATCH;
    *number = value->as.decimal;
    return INK_DONE;
}

ink_result ink_boolean(const ink_value *value, bool *truth)
{
    if (!value || !truth) return INK_MISSING;
    if (value->type != INK_BOOLEAN) return INK_MISMATCH;
    *truth = value->as.boolean;
    return INK_DONE;
}

ink_result ink_list_length(const ink_value *value, uint32_t *length)
{
    if (!value || !length) return INK_MISSING;
    if (value->type != INK_LIST) return INK_MISMATCH;
    *length = value->as.list.count;
    return INK_DONE;
}

ink_result ink_list_item(const ink_value *value, uint32_t index, const ink_value **item)
{
    if (!value || !item) return INK_MISSING;
    if (value->type != INK_LIST) return INK_MISMATCH;
    if (index >= value->as.list.count) return INK_MISSING;
    *item = &value->as.list.items[index];
    return INK_DONE;
}

ink_result ink_struct_field(const ink_value *value, ink_str field, const ink_value **item)
{
    if (!value || !item) return INK_MISSING;
    if (value->type != INK_STRUCT) return INK_MISMATCH;
    for (uint32_t i = 0; i < value->as.cells.count; i++) {
        if (!inki_same(value->as.cells.items[i].field->name, field)) continue;
        *item = value->as.cells.items[i].value;
        return INK_DONE;
    }
    return INK_MISSING;
}
