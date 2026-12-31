/* Edits of one mod's entries. Every edit allocates first and changes the mod last, so a failed one
   changes nothing. */
#include "ink_internal.h"

typedef struct {
    inki_shape  *kind;
    ink_record  *record;  /* NULL: nobody has named this id yet */
    inki_entry  *entry;   /* NULL: this mod has no entry */
} target;

static ink_result find_target(const ink_state *state, const ink_mod *mod, ink_str kind, ink_str id, target *t)
{
    if (!state || !mod || mod->state != state) return INK_MISSING;
    t->kind = inki_find_kind(state, kind);
    if (!t->kind) return INK_MISSING;
    t->record = inki_find_record(state, t->kind, id);
    t->entry = t->record ? inki_find_entry(t->record, mod) : NULL;
    return INK_DONE;
}

/* The entry of the target, made with this verb if the mod has none. */
static ink_result need_entry(ink_state *state, ink_mod *mod, ink_str id, ink_verb verb, target *t)
{
    if (t->entry) return INK_DONE;
    if (!inki_valid_id(id, state->config.id_length)) return INK_MALFORMED;
    if (state->entry_count == state->config.entry_cap) return INK_FULL;
    t->record = inki_intern_record(state, t->kind, id, true);
    if (!t->record) return INK_FULL;
    t->entry = inki_add_entry(state, mod, t->record, verb);
    return INK_DONE;
}

static void remove_entry(ink_mod *mod, inki_entry *entry)
{
    inki_entry **link = &mod->first, *before = NULL;
    for (; *link != entry; link = &before->next_in_mod) before = *link;
    *link = entry->next_in_mod;
    if (mod->last == entry) mod->last = before;

    link = &entry->record->entries;
    while (*link != entry) link = &(*link)->next_in_record;
    *link = entry->next_in_record;
}

static void drop_cell(inki_cells *cells, inki_cell *cell)
{
    size_t after = (size_t)(cells->items + cells->count - (cell + 1));
    memmove(cell, cell + 1, after * sizeof *cell);
    cells->count--;
}

/* Writes the cells plus one more to *grown. */
static ink_result grow_cells(ink_state *state, const inki_cells *cells, inki_cell cell, inki_cells *grown)
{
    uint32_t   at = 0;
    inki_cell *items = inki_alloc(state, (size_t)cells->count + 1, sizeof *items);
    if (!items) return INK_FULL;
    while (at < cells->count && cells->items[at].field->index < cell.field->index) at++;
    if (at > 0) memcpy(items, cells->items, at * sizeof *items);
    items[at] = cell;
    if (at < cells->count) memcpy(items + at + 1, cells->items + at, (cells->count - at) * sizeof *items);
    *grown = (inki_cells){ items, cells->count + 1 };
    return INK_DONE;
}

/* Sets the field, or clears it when value is NULL. Makes a patch if the mod has no entry. */
static ink_result put_cell(ink_state *state, ink_mod *mod, ink_str id, const inki_field *field, ink_value *value,
                           target *t)
{
    static const inki_cells none = { 0 };
    const inki_cells       *old = t->entry ? &t->entry->cells : &none;
    inki_cell              *cell = inki_find_cell(old, field);
    if (cell) {
        cell->value = value;
        return INK_DONE;
    }
    inki_cells grown;
    ink_result result = grow_cells(state, old, (inki_cell){ field, value }, &grown);
    if (result == INK_DONE) result = need_entry(state, mod, id, INK_PATCH, t);
    if (result == INK_DONE) t->entry->cells = grown;
    return result;
}

/* `outer_depth` is the nesting around the text in a written mod. */
static ink_result read_json(inki_source *source, ink_str json, uint32_t outer_depth, char **copy, inki_token **tokens)
{
    if (json.len > source->state->config.mod_bytes || json.len >= INKI_NONE) return INK_FULL;
    *copy = inki_copy_text(source->state, json);
    return *copy ? inki_tokenize(source, *copy, json.len, outer_depth, NULL, tokens) : INK_FULL;
}

ink_result ink_set(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str field, ink_str json)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    const inki_field *found = inki_find_field(t.kind, field);
    if (!found || (!json.data && json.len)) return INK_MISSING;
    if (t.entry && t.entry->verb == INK_DELETE) return INK_REFUSED;

    enum { VALUE_DEPTH = 3 }; /* the mod, `records` and the record */
    size_t      low = state->low, high = state->high;
    inki_source source = { .state = state, .mod = mod };
    char       *copy;
    inki_token *tokens;
    ink_value  *value = inki_alloc(state, 1, sizeof *value);
    result = value ? read_json(&source, json, VALUE_DEPTH, &copy, &tokens) : INK_FULL;
    if (result == INK_DONE) result = inki_build_value(&source, found, tokens, 0, value);
    state->high = high;
    if (result == INK_DONE) result = put_cell(state, mod, id, found, value, &t);
    if (result != INK_DONE) state->low = low;
    return result;
}

ink_result ink_clear(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str field)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    const inki_field *found = inki_find_field(t.kind, field);
    if (!found) return INK_MISSING;
    if (t.entry && t.entry->verb == INK_DELETE) return INK_REFUSED;
    if (t.entry && t.entry->verb == INK_DEFINE) {
        inki_cell *cell = inki_find_cell(&t.entry->cells, found);
        if (cell) drop_cell(&t.entry->cells, cell);
        return INK_DONE;
    }
    size_t low = state->low;
    result = put_cell(state, mod, id, found, NULL, &t);
    if (result != INK_DONE) state->low = low;
    return result;
}

ink_result ink_release(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str field)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    const inki_field *found = inki_find_field(t.kind, field);
    if (!found || !t.entry) return INK_MISSING;
    if (t.entry->verb != INK_PATCH) return INK_REFUSED;
    inki_cell *cell = inki_find_cell(&t.entry->cells, found);
    if (!cell) return INK_MISSING;
    drop_cell(&t.entry->cells, cell);
    if (t.entry->cells.count == 0) remove_entry(mod, t.entry);
    return INK_DONE;
}

ink_result ink_remove(ink_state *state, ink_mod *mod, ink_str kind, ink_str id)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    if (!t.entry) return INK_MISSING;
    remove_entry(mod, t.entry);
    return INK_DONE;
}

/* ---- define and delete ---- */

/* Copies the value tree and shares its strings. ink_rename changes values in place, so no two
   entries may share one. */
static bool copy_value(ink_state *state, const ink_value *from, ink_value *to)
{
    *to = *from;
    to->line = 0;
    if (from->type == INK_LIST) {
        const inki_list *list = &from->as.list;
        ink_value       *items = to->as.list.items = inki_alloc(state, list->count, sizeof *items);
        for (uint32_t i = 0; items && i < list->count; i++)
            if (!copy_value(state, &list->items[i], &items[i])) return false;
        return items != NULL;
    }
    if (from->type == INK_STRUCT) {
        const inki_cells *cells = &from->as.cells;
        inki_cell        *items = to->as.cells.items = inki_alloc(state, cells->count, sizeof *items);
        ink_value        *values = inki_alloc(state, cells->count, sizeof *values);
        if (!items || !values) return false;
        for (uint32_t i = 0; i < cells->count; i++) {
            items[i] = (inki_cell){ cells->items[i].field, &values[i] };
            if (!copy_value(state, cells->items[i].value, &values[i])) return false;
        }
    }
    return true;
}

static ink_result copy_merged(ink_state *state, const ink_record *record, inki_cells *cells)
{
    const inki_shape *kind = record->shape;
    uint32_t          count = 0;
    for (uint32_t i = 0; i < kind->field_count; i++) count += record->view.slots[i].value != NULL;
    ink_value *values = inki_alloc(state, count, sizeof *values);
    inki_cell *items = inki_alloc(state, count, sizeof *items);
    if (!values || !items) return INK_FULL;
    *cells = (inki_cells){ items, count };
    for (uint32_t i = 0; i < kind->field_count; i++) {
        const ink_value *value = record->view.slots[i].value;
        if (!value) continue;
        if (!copy_value(state, value, values)) return INK_FULL;
        *items++ = (inki_cell){ &kind->fields[i], values++ };
    }
    return INK_DONE;
}

/* A patch of a record that is not in the merged view keeps its own values. */
static void drop_cleared(inki_cells *cells)
{
    uint32_t kept = 0;
    for (uint32_t i = 0; i < cells->count; i++)
        if (cells->items[i].value) cells->items[kept++] = cells->items[i];
    cells->count = kept;
}

ink_result ink_define(ink_state *state, ink_mod *mod, ink_str kind, ink_str id)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    if (t.entry && t.entry->verb == INK_DEFINE) return INK_REFUSED;

    bool       was_delete = t.entry && t.entry->verb == INK_DELETE;
    bool       from_merged = !was_delete && t.record && t.record->view.state == INKI_VIEW_PRESENT;
    size_t     low = state->low;
    inki_cells cells = { 0 };
    if (from_merged) result = copy_merged(state, t.record, &cells);
    if (result == INK_DONE) result = need_entry(state, mod, id, INK_DEFINE, &t);
    if (result != INK_DONE) {
        state->low = low;
        return result;
    }
    if (from_merged || was_delete)
        t.entry->cells = cells;
    else
        drop_cleared(&t.entry->cells);
    t.entry->verb = INK_DEFINE;
    return INK_DONE;
}

ink_result ink_delete(ink_state *state, ink_mod *mod, ink_str kind, ink_str id)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    if (t.entry && t.entry->verb == INK_DELETE) return INK_REFUSED;
    size_t low = state->low;
    result = need_entry(state, mod, id, INK_DELETE, &t);
    if (result != INK_DONE) {
        state->low = low;
        return result;
    }
    t.entry->verb = INK_DELETE;
    t.entry->cells = (inki_cells){ 0 };
    return INK_DONE;
}

/* ---- rename ---- */

static void rename_references(const inki_field *field, ink_value *value, const ink_record *from, ink_str id)
{
    if (value->type == INK_LIST) {
        for (uint32_t i = 0; i < value->as.list.count; i++)
            rename_references(field, &value->as.list.items[i], from, id);
    } else if (value->type == INK_STRUCT) {
        for (uint32_t i = 0; i < value->as.cells.count; i++)
            rename_references(value->as.cells.items[i].field, value->as.cells.items[i].value, from, id);
    } else if (field->type == INKI_REFERENCE && field->shape == from->shape && inki_same(value->as.text, from->id)) {
        value->as.text = id;
    }
}

static bool earlier_mod_has(const ink_record *record, const ink_mod *mod)
{
    for (const inki_entry *entry = record->entries; entry; entry = entry->next_in_record)
        if (entry->mod->position < mod->position) return true;
    return false;
}

ink_result ink_rename(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str new_id)
{
    target     t;
    ink_result result = find_target(state, mod, kind, id, &t);
    if (result != INK_DONE) return result;
    if (!t.record || !t.record->entries) return INK_MISSING;
    if (!t.entry || t.entry->verb != INK_DEFINE || earlier_mod_has(t.record, mod)) return INK_REFUSED;
    if (!inki_valid_id(new_id, state->config.id_length)) return INK_MALFORMED;
    if (inki_same(id, new_id)) return INK_DONE;

    ink_record *renamed = inki_intern_record(state, t.kind, new_id, true);
    if (!renamed) return INK_FULL;
    if (inki_find_entry(renamed, mod) || earlier_mod_has(renamed, mod)) return INK_REFUSED;

    for (inki_entry *entry = mod->first; entry; entry = entry->next_in_mod) {
        for (uint32_t i = 0; i < entry->cells.count; i++) {
            const inki_cell *cell = &entry->cells.items[i];
            if (cell->value) rename_references(cell->field, cell->value, t.record, renamed->id);
        }
    }
    inki_entry **link = &t.record->entries;
    while (*link != t.entry) link = &(*link)->next_in_record;
    *link = t.entry->next_in_record;
    t.entry->next_in_record = renamed->entries;
    t.entry->record = renamed;
    t.entry->applied = false;
    renamed->entries = t.entry;
    return INK_DONE;
}

/* ---- the rest of the mod ---- */

ink_result ink_set_masters(ink_state *state, ink_mod *mod, const ink_str *names, uint32_t count)
{
    if (!state || !mod || mod->state != state || (!names && count)) return INK_MISSING;
    if (count > state->config.master_cap) return INK_FULL;
    for (uint32_t i = 0; i < count; i++)
        if (!inki_valid_text(names[i])) return INK_MALFORMED;

    size_t       low = state->low;
    inki_master *masters = inki_alloc(state, count, sizeof *masters);
    bool         fits = masters != NULL;
    for (uint32_t i = 0; fits && i < count; i++) {
        masters[i] = (inki_master){ { inki_copy_text(state, names[i]), names[i].len }, NULL };
        fits = masters[i].name.data != NULL;
    }
    if (!fits) {
        state->low = low;
        return INK_FULL;
    }
    mod->masters = masters;
    mod->master_count = count;
    return INK_DONE;
}

ink_result ink_set_about(ink_state *state, ink_mod *mod, ink_str json)
{
    if (!state || !mod || mod->state != state || (!json.data && json.len)) return INK_MISSING;
    if (json.len == 0) {
        mod->about = (ink_str){ 0 };
        return INK_DONE;
    }
    size_t      low = state->low, high = state->high;
    inki_source source = { .state = state, .mod = mod };
    char       *copy;
    inki_token *tokens;
    ink_result  result = read_json(&source, json, 1, &copy, &tokens);
    if (result == INK_DONE && tokens[0].type != INKI_TOKEN_OBJECT) result = INK_MISMATCH;
    if (result == INK_DONE) {
        mod->about = inki_token_text(&tokens[0]);
        /* The tokenizer decoded strings in place, so take the original bytes again. */
        memcpy(copy, json.data, json.len);
    } else {
        state->low = low;
    }
    state->high = high;
    return result;
}

ink_result ink_entry(const ink_mod *mod, ink_str kind, ink_str id, ink_verb *verb)
{
    target t;
    if (!mod || !verb || find_target(mod->state, mod, kind, id, &t) != INK_DONE || !t.entry) return INK_MISSING;
    *verb = t.entry->verb;
    return INK_DONE;
}

ink_result ink_entry_has_field(const ink_mod *mod, ink_str kind, ink_str id, ink_str field, bool *present)
{
    target t;
    if (!mod || !present || find_target(mod->state, mod, kind, id, &t) != INK_DONE || !t.entry) return INK_MISSING;
    const inki_field *found = inki_find_field(t.kind, field);
    if (!found) return INK_MISSING;
    *present = inki_find_cell(&t.entry->cells, found) != NULL;
    return INK_DONE;
}
