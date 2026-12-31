/* State memory, problems, and the schema: kinds, structs and field types. */
#include "ink_internal.h"

#include <float.h>
#include <stdarg.h>
#include <stdio.h>

/* ---- memory ---- */

typedef struct {
    size_t shapes, fields, mods, order, entries, records, buckets, problems, total;
    size_t bucket_count;
} layout;

static size_t align_up(size_t size)
{
    return (size + INKI_ALIGN - 1) & ~(size_t)(INKI_ALIGN - 1);
}

/* Returns the table's offset. The cursor stays at SIZE_MAX after an overflow. */
static size_t reserve(size_t *cursor, size_t count, size_t size)
{
    size_t offset = *cursor;
    if (offset == SIZE_MAX || count > (SIZE_MAX - 2 * INKI_ALIGN - offset) / size) {
        *cursor = SIZE_MAX;
        return 0;
    }
    *cursor = align_up(offset + count * size);
    return offset;
}

size_t inki_bucket_count(size_t items)
{
    size_t count = 8;
    while (count / 2 < items) {
        if (count > SIZE_MAX / 2) return 0;
        count *= 2;
    }
    return count;
}

/* Two more than the cap: the parent and `after` fields come on top of the declared ones. */
static size_t field_run(const ink_config *config)
{
    return (size_t)config->field_cap + 2;
}

static layout plan(const ink_config *config)
{
    layout l;
    size_t cursor = align_up(sizeof(ink_state));
    l.bucket_count = inki_bucket_count(config->record_cap);
    l.shapes = reserve(&cursor, config->kind_cap, sizeof(inki_shape));
    l.fields = 0;
    if (field_run(config) > SIZE_MAX / sizeof(inki_field))
        cursor = SIZE_MAX;
    else
        l.fields = reserve(&cursor, config->kind_cap, field_run(config) * sizeof(inki_field));
    l.mods = reserve(&cursor, config->mod_cap, sizeof(ink_mod));
    l.order = reserve(&cursor, config->mod_cap, sizeof(ink_mod *));
    l.entries = reserve(&cursor, config->entry_cap, sizeof(inki_entry));
    l.records = reserve(&cursor, config->record_cap, sizeof(ink_record));
    l.buckets = reserve(&cursor, l.bucket_count, sizeof(uint32_t));
    l.problems = reserve(&cursor, config->problem_cap, sizeof(inki_problem));
    l.total = l.bucket_count ? cursor : SIZE_MAX;
    return l;
}

ink_config ink_default_config(void)
{
    return (ink_config){
        .mod_cap = 256,
        .master_cap = 32,
        .mod_bytes = (size_t)16 << 20,
        .kind_cap = 64,
        .field_cap = 64,
        .record_cap = 65536,
        .entry_cap = 262144,
        .depth_cap = 32,
        .id_length = 128,
        .problem_cap = 1024,
        .token_cap = 0,
    };
}

static ink_config with_defaults(const ink_config *cfg)
{
    ink_config config = ink_default_config();
    if (!cfg) return config;
    if (cfg->mod_cap) config.mod_cap = cfg->mod_cap;
    if (cfg->master_cap) config.master_cap = cfg->master_cap;
    if (cfg->mod_bytes) config.mod_bytes = cfg->mod_bytes;
    if (cfg->kind_cap) config.kind_cap = cfg->kind_cap;
    if (cfg->field_cap) config.field_cap = cfg->field_cap;
    if (cfg->record_cap) config.record_cap = cfg->record_cap;
    if (cfg->entry_cap) config.entry_cap = cfg->entry_cap;
    if (cfg->depth_cap) config.depth_cap = cfg->depth_cap;
    if (cfg->id_length) config.id_length = cfg->id_length;
    if (cfg->problem_cap) config.problem_cap = cfg->problem_cap;
    config.token_cap = cfg->token_cap;
    return config;
}

/* The extra bytes let ink_open align any block. */
size_t ink_state_size(const ink_config *cfg)
{
    ink_config config = with_defaults(cfg);
    size_t     total = plan(&config).total;
    return total > SIZE_MAX - (INKI_ALIGN - 1) ? SIZE_MAX : total + INKI_ALIGN - 1;
}

ink_result ink_open(void *memory, size_t size, const ink_config *cfg, ink_state **state)
{
    if (!memory || !state) return INK_MISSING;
    ink_config config = with_defaults(cfg);
    layout     l = plan(&config);
    size_t     skip = (size_t)(-(uintptr_t)memory & (INKI_ALIGN - 1));
    if (l.total == SIZE_MAX || size < skip || size - skip < l.total) return INK_FULL;

    char      *base = (char *)memory + skip;
    ink_state *s = (void *)base;
    memset(s, 0, sizeof *s);
    s->config = config;
    s->shapes = (void *)(base + l.shapes);
    s->fields = (void *)(base + l.fields);
    s->mods = (void *)(base + l.mods);
    s->order = (void *)(base + l.order);
    s->entries = (void *)(base + l.entries);
    s->records = (void *)(base + l.records);
    s->buckets = (void *)(base + l.buckets);
    s->bucket_mask = l.bucket_count - 1;
    s->problems = (void *)(base + l.problems);
    s->arena = base + l.total;
    s->arena_size = (size - skip - l.total) & ~(size_t)(INKI_ALIGN - 1);
    ink_reset(s);
    *state = s;
    return INK_DONE;
}

void ink_reset(ink_state *state)
{
    if (!state) return;
    inki_forget_view(state);
    state->mod_count = state->entry_count = state->record_count = 0;
    state->problem_count = state->lost_load_problems = state->lost_view_problems = 0;
    memset(state->buckets, 0, (state->bucket_mask + 1) * sizeof *state->buckets);
    state->low = state->schema_low;
}

void *inki_alloc(ink_state *state, size_t count, size_t size)
{
    if (count > (state->high - state->low) / size) return NULL;
    void *memory = state->arena + state->low;
    state->low += align_up(count * size);
    return memory;
}

void *inki_alloc_view(ink_state *state, size_t count, size_t size)
{
    if (count > (state->high - state->low) / size) return NULL;
    state->high -= align_up(count * size);
    return memset(state->arena + state->high, 0, count * size);
}

char *inki_copy_text(ink_state *state, ink_str text)
{
    if (text.len == SIZE_MAX) return NULL;
    char *copy = inki_alloc(state, text.len + 1, 1);
    if (!copy) return NULL;
    if (text.len) memcpy(copy, text.data, text.len);
    copy[text.len] = '\0';
    return copy;
}

/* ---- problems ---- */

static void format_message(char *text, const char *format, va_list arguments)
{
    vsnprintf(text, INKI_MESSAGE_SIZE, format, arguments);
}

void inki_report(ink_state *state, bool from_load, const ink_mod *mod, uint32_t line, ink_str kind, ink_str id,
                 const char *format, ...)
{
    if (state->problem_count == state->config.problem_cap) {
        ++*(from_load ? &state->lost_load_problems : &state->lost_view_problems);
        return;
    }
    inki_problem *kept = &state->problems[state->problem_count++];
    va_list       arguments;
    va_start(arguments, format);
    format_message(kept->text, format, arguments);
    va_end(arguments);
    kept->from_load = from_load;
    kept->problem = (ink_problem){ mod, line, kind, id, ink_str_from_cstr(kept->text) };
}

/* Load problems stay until ink_reset. */
void inki_drop_view_problems(ink_state *state)
{
    uint32_t kept = 0;
    for (uint32_t i = 0; i < state->problem_count; i++) {
        if (!state->problems[i].from_load) continue;
        if (kept != i) {
            state->problems[kept] = state->problems[i];
            state->problems[kept].problem.message.data = state->problems[kept].text;
        }
        kept++;
    }
    state->problem_count = kept;
    state->lost_view_problems = 0;
}

ink_result ink_problem_count(const ink_state *state, uint32_t *count)
{
    if (!state || !count) return INK_MISSING;
    *count = state->problem_count + state->lost_load_problems + state->lost_view_problems;
    return INK_DONE;
}

ink_result ink_problem_at(const ink_state *state, uint32_t index, const ink_problem **problem)
{
    uint32_t count;
    if (!problem || ink_problem_count(state, &count) != INK_DONE || index >= count) return INK_MISSING;
    if (index >= state->problem_count) return INK_FULL;
    *problem = &state->problems[index].problem;
    return INK_DONE;
}

ink_result inki_fail(inki_source *source, uint32_t line, ink_result result, const char *format, ...)
{
    va_list arguments;
    va_start(arguments, format);
    format_message(source->message, format, arguments);
    va_end(arguments);
    source->fail_line = line;
    return result;
}

ink_result inki_no_room(inki_source *source, uint32_t line)
{
    return inki_fail(source, line, INK_FULL, "the state's memory is full");
}

/* ---- lookup ---- */

uint32_t inki_hash(uint32_t seed, ink_str text)
{
    uint32_t hash = (seed ^ 2166136261u) * 16777619u;
    for (size_t i = 0; i < text.len; i++) hash = (hash ^ (uint8_t)text.data[i]) * 16777619u;
    return hash ^ hash >> 15;
}

static inki_shape *find_shape(inki_shape *shapes, uint32_t count, ink_str name)
{
    for (uint32_t i = 0; i < count; i++)
        if (inki_same(shapes[i].name, name)) return &shapes[i];
    return NULL;
}

inki_shape *inki_find_kind(const ink_state *state, ink_str name)
{
    return find_shape(state->shapes + state->struct_count, state->shape_count - state->struct_count, name);
}

static size_t first_name_bucket(const inki_shape *shape, ink_str name)
{
    return inki_hash((uint32_t)(shape - shape->state->shapes), name) & shape->state->name_mask;
}

/* Finds old names too. */
static const inki_field *find_any_name(const inki_shape *shape, ink_str name)
{
    const ink_state *state = shape->state;
    for (size_t bucket = first_name_bucket(shape, name); state->names[bucket]; bucket = (bucket + 1) & state->name_mask) {
        const inki_field *field = state->names[bucket];
        if (field->owner == shape && inki_same(field->name, name)) return field;
    }
    return NULL;
}

const inki_field *inki_find_field(const inki_shape *shape, ink_str name)
{
    if (!name.data) return NULL;
    const inki_field *field = find_any_name(shape, name);
    return field && field->target == field ? field : NULL;
}

/* False when the shape already has the name. */
static bool add_name(ink_state *state, inki_field *field)
{
    if (find_any_name(field->owner, field->name)) return false;
    size_t bucket = first_name_bucket(field->owner, field->name);
    while (state->names[bucket]) bucket = (bucket + 1) & state->name_mask;
    state->names[bucket] = field;
    return true;
}

static bool is_record_key(ink_str name)
{
    switch (name.len) {
    case 2: return memcmp(name.data, "id", 2) == 0;
    case 4: return memcmp(name.data, "verb", 4) == 0 || memcmp(name.data, "kind", 4) == 0;
    case 5: return memcmp(name.data, "clear", 5) == 0;
    default: return false;
    }
}

/* ---- reading the schema ---- */

static const ink_str type_names[] = {
    [INKI_TEXT] = { "text", 4 },       [INKI_SYMBOL] = { "symbol", 6 },   [INKI_INTEGER] = { "integer", 7 },
    [INKI_DECIMAL] = { "decimal", 7 }, [INKI_BOOLEAN] = { "boolean", 7 }, [INKI_CHOICE] = { "choice", 6 },
    [INKI_REFERENCE] = { "reference", 9 },
};
enum { TYPE_COUNT = sizeof type_names / sizeof type_names[0] };

static uint32_t find_type(ink_str name)
{
    uint32_t i = 0;
    while (i < TYPE_COUNT && !inki_same(type_names[i], name)) i++;
    return i;
}

static ink_result check_field_name(inki_source *source, const inki_shape *shape, const inki_token *token)
{
    ink_str name = inki_token_text(token);
    if (!inki_valid_name(name))
        return inki_fail(source, token->line, INK_MALFORMED, "bad field name '%.*s': use a-z 0-9 _", INKI_ARG(name));
    if (is_record_key(name) || (shape->ordered && inki_same(name, INK_STR("after"))))
        return inki_fail(source, token->line, INK_MISMATCH, "the field name '%.*s' is reserved", INKI_ARG(name));
    return INK_DONE;
}

static ink_result read_choices(inki_source *source, const inki_token *tokens, uint32_t list, inki_field *field)
{
    uint32_t count = 0;
    ink_str *items = inki_alloc(source->state, tokens[list].count, sizeof *items);
    if (!items) return inki_no_room(source, tokens[list].line);
    INKI_EACH_ITEM(tokens, list, at) {
        ink_str choice = inki_token_text(&tokens[at]);
        if (tokens[at].type != INKI_TOKEN_STRING)
            return inki_fail(source, tokens[at].line, INK_MALFORMED, "a choice must be a string");
        for (uint32_t i = 0; i < count; i++)
            if (inki_same(items[i], choice))
                return inki_fail(source, tokens[at].line, INK_MALFORMED, "choice '%.*s' is listed twice", INKI_ARG(choice));
        items[count++] = choice;
    }
    if (count == 0) return inki_fail(source, tokens[list].line, INK_MISMATCH, "a choice field needs choices");
    field->limit.choices.items = items;
    field->limit.choices.count = count;
    return INK_DONE;
}

static bool is_number(const inki_token *token)
{
    return token->type == INKI_TOKEN_INTEGER || token->type == INKI_TOKEN_DECIMAL;
}

/* low and high are token indexes, or 0. */
static ink_result read_limits(inki_source *source, const inki_token *tokens, uint32_t low, uint32_t high,
                              inki_field *field)
{
    const uint32_t bounds[] = { low, high };
    bool           whole = field->type == INKI_INTEGER, backwards;
    if (whole) {
        field->limit.integer.low = INT64_MIN;
        field->limit.integer.high = INT64_MAX;
    } else {
        field->limit.decimal.low = -DBL_MAX;
        field->limit.decimal.high = DBL_MAX;
    }
    for (int i = 0; i < 2; i++) {
        const inki_token *token = &tokens[bounds[i]];
        if (!bounds[i]) continue;
        if (whole ? token->type != INKI_TOKEN_INTEGER : !is_number(token))
            return inki_fail(source, token->line, INK_MISMATCH, "'low' and 'high' must fit the field's type");
        if (whole)
            inki_parse_integer(inki_token_text(token), i ? &field->limit.integer.high : &field->limit.integer.low);
        else
            inki_parse_decimal(inki_token_text(token), i ? &field->limit.decimal.high : &field->limit.decimal.low);
    }
    backwards = whole ? field->limit.integer.low > field->limit.integer.high
                      : field->limit.decimal.low > field->limit.decimal.high;
    if (backwards) return inki_fail(source, tokens[low].line, INK_MISMATCH, "'low' is more than 'high'");
    return INK_DONE;
}

static inki_field *add_field(inki_shape *shape, ink_str name, inki_field_type type)
{
    inki_field *field = &shape->fields[shape->field_count];
    memset(field, 0, sizeof *field);
    field->name = name;
    field->owner = shape;
    field->target = field;
    field->type = type;
    field->index = shape->field_count++;
    return field;
}

static ink_result read_field(inki_source *source, const inki_token *tokens, uint32_t at, inki_shape *shape)
{
    enum { NAME, TYPE, MANY, REQUIRED, LOW, HIGH, CHOICES, KIND, KEYS };
    static const inki_key keys[KEYS] = {
        INKI_KEY("name", INKI_TOKEN_STRING, true),      INKI_KEY("type", INKI_TOKEN_STRING, true),
        INKI_KEY("many", INKI_TOKEN_BOOLEAN, false),    INKI_KEY("required", INKI_TOKEN_BOOLEAN, false),
        INKI_KEY("low", INKI_TOKEN_ANY, false),         INKI_KEY("high", INKI_TOKEN_ANY, false),
        INKI_KEY("choices", INKI_TOKEN_ARRAY, false),   INKI_KEY("kind", INKI_TOKEN_STRING, false),
    };
    ink_state *state = source->state;
    uint32_t   found[KEYS];
    ink_result result = inki_read_object(source, tokens, at, "a field", keys, KEYS, found, NULL);
    if (result == INK_DONE) result = check_field_name(source, shape, &tokens[found[NAME]]);
    if (result != INK_DONE) return result;

    uint32_t line = tokens[at].line;
    ink_str  name = inki_token_text(&tokens[found[NAME]]), type_name = inki_token_text(&tokens[found[TYPE]]);
    uint32_t type = find_type(type_name);
    inki_field *field = add_field(shape, name, (inki_field_type)type);
    field->many = found[MANY] && tokens[found[MANY]].data[0] == 't';
    field->required = found[REQUIRED] && tokens[found[REQUIRED]].data[0] == 't';

    if (type == TYPE_COUNT) {
        field->type = INKI_STRUCT;
        field->shape = find_shape(state->shapes, state->struct_count, type_name);
        if (!field->shape)
            return inki_fail(source, line, INK_MISMATCH, "field '%.*s' has the unknown type '%.*s'", INKI_ARG(name),
                             INKI_ARG(type_name));
    }
    bool numeric = field->type == INKI_INTEGER || field->type == INKI_DECIMAL;
    if (((found[LOW] || found[HIGH]) && !numeric) || (found[CHOICES] && field->type != INKI_CHOICE) ||
        (found[KIND] && field->type != INKI_REFERENCE))
        return inki_fail(source, line, INK_MISMATCH, "field '%.*s' has an option its type does not take", INKI_ARG(name));

    if (numeric) return read_limits(source, tokens, found[LOW], found[HIGH], field);
    if (field->type == INKI_CHOICE) {
        if (!found[CHOICES]) return inki_fail(source, line, INK_MISMATCH, "field '%.*s' needs 'choices'", INKI_ARG(name));
        return read_choices(source, tokens, found[CHOICES], field);
    }
    if (field->type == INKI_REFERENCE) {
        if (!found[KIND]) return inki_fail(source, line, INK_MISMATCH, "field '%.*s' needs 'kind'", INKI_ARG(name));
        ink_str kind = inki_token_text(&tokens[found[KIND]]);
        field->shape = inki_find_kind(state, kind);
        if (!field->shape)
            return inki_fail(source, line, INK_MISMATCH, "field '%.*s' refers to the unknown kind '%.*s'", INKI_ARG(name),
                             INKI_ARG(kind));
    }
    return INK_DONE;
}

enum { SHAPE_NAME, SHAPE_FIELDS, SHAPE_PARENT, SHAPE_ORDERED, SHAPE_KEYS };
static const inki_key shape_keys[SHAPE_KEYS] = {
    INKI_KEY("name", INKI_TOKEN_STRING, true),
    INKI_KEY("fields", INKI_TOKEN_ARRAY, true),
    INKI_KEY("parent", INKI_TOKEN_STRING, false),
    INKI_KEY("ordered", INKI_TOKEN_BOOLEAN, false),
};

static ink_result read_shape_keys(inki_source *source, const inki_token *tokens, uint32_t at, bool is_kind,
                                  uint32_t *found)
{
    found[SHAPE_PARENT] = found[SHAPE_ORDERED] = 0;
    return inki_read_object(source, tokens, at, is_kind ? "a kind" : "a struct", shape_keys,
                            is_kind ? SHAPE_KEYS : SHAPE_PARENT, found, NULL);
}

/* First pass: names only, so that fields can refer to any kind or struct. */
static ink_result add_shapes(inki_source *source, const inki_token *tokens, uint32_t list, bool is_kind)
{
    ink_state *state = source->state;
    uint32_t   first = state->shape_count;
    INKI_EACH_ITEM(tokens, list, at) {
        uint32_t   found[SHAPE_KEYS], line = tokens[at].line;
        ink_result result = read_shape_keys(source, tokens, at, is_kind, found);
        if (result != INK_DONE) return result;
        ink_str name = inki_token_text(&tokens[found[SHAPE_NAME]]);
        if (!inki_valid_name(name))
            return inki_fail(source, line, INK_MALFORMED, "bad name '%.*s': use a-z 0-9 _", INKI_ARG(name));
        if (find_shape(state->shapes + first, state->shape_count - first, name))
            return inki_fail(source, line, INK_MALFORMED, "the name '%.*s' is used twice", INKI_ARG(name));
        if (!is_kind && find_type(name) < TYPE_COUNT)
            return inki_fail(source, line, INK_MISMATCH, "'%.*s' is a built-in type", INKI_ARG(name));
        if (state->shape_count == state->config.kind_cap)
            return inki_fail(source, line, INK_FULL, "more than %u kinds and structs", (unsigned)state->config.kind_cap);
        inki_shape *shape = &state->shapes[state->shape_count];
        memset(shape, 0, sizeof *shape);
        shape->state = state;
        shape->name = name;
        shape->line = line;
        shape->fields = state->fields + state->shape_count * field_run(&state->config);
        shape->is_kind = is_kind;
        state->shape_count++;
    }
    return INK_DONE;
}

static ink_result read_relationships(inki_source *source, const inki_token *tokens, const uint32_t *found,
                                     inki_shape *shape)
{
    shape->ordered = found[SHAPE_ORDERED] && tokens[found[SHAPE_ORDERED]].data[0] == 't';
    if (!found[SHAPE_PARENT]) {
        if (!shape->ordered) return INK_DONE;
        return inki_fail(source, tokens[found[SHAPE_ORDERED]].line, INK_MISMATCH, "an ordered kind needs a parent");
    }
    const inki_token *token = &tokens[found[SHAPE_PARENT]];
    inki_shape       *parent = inki_find_kind(source->state, inki_token_text(token));
    if (!parent)
        return inki_fail(source, token->line, INK_MISMATCH, "unknown parent kind '%.*s'", INKI_ARG(inki_token_text(token)));
    ink_result result = check_field_name(source, shape, token);
    if (result != INK_DONE) return result;

    shape->parent = parent;
    shape->child_slot = parent->child_kinds++;
    inki_field *field = add_field(shape, parent->name, INKI_REFERENCE);
    field->shape = parent;
    field->role = INKI_PARENT_FIELD;
    field->required = true;
    if (shape->ordered) {
        field = add_field(shape, INK_STR("after"), INKI_REFERENCE);
        field->shape = shape;
        field->role = INKI_AFTER_FIELD;
    }
    return INK_DONE;
}

static ink_result read_shapes(inki_source *source, const inki_token *tokens, uint32_t list, inki_shape *shape)
{
    INKI_EACH_ITEM(tokens, list, at) {
        uint32_t   found[SHAPE_KEYS];
        ink_result result = read_shape_keys(source, tokens, at, shape->is_kind, found);
        source->kind = shape->name;
        if (result == INK_DONE) result = read_relationships(source, tokens, found, shape);
        if (result != INK_DONE) return result;

        const uint32_t fields = found[SHAPE_FIELDS];
        if (tokens[fields].count > source->state->config.field_cap)
            return inki_fail(source, tokens[fields].line, INK_FULL, "more than %u fields",
                             (unsigned)source->state->config.field_cap);
        INKI_EACH_ITEM(tokens, fields, field) {
            result = read_field(source, tokens, field, shape);
            if (result != INK_DONE) return result;
        }
        shape++;
    }
    source->kind = (ink_str){ 0 };
    return INK_DONE;
}

/* Settles structs whose struct fields are all settled. What stays is in a cycle or holds one. */
static ink_result check_struct_cycles(inki_source *source)
{
    ink_state *state = source->state;
    bool      *settled = inki_alloc_view(state, state->struct_count, sizeof *settled);
    if (!settled) return inki_no_room(source, 0);
    for (bool progress = true; progress;) {
        progress = false;
        for (uint32_t i = 0; i < state->struct_count; i++) {
            const inki_shape *shape = &state->shapes[i];
            uint32_t          f = 0;
            while (f < shape->field_count && (!shape->fields[f].shape || shape->fields[f].type != INKI_STRUCT ||
                                              settled[shape->fields[f].shape - state->shapes]))
                f++;
            if (settled[i] || f < shape->field_count) continue;
            settled[i] = progress = true;
        }
    }
    for (uint32_t i = 0; i < state->struct_count; i++) {
        if (settled[i]) continue;
        source->kind = state->shapes[i].name;
        return inki_fail(source, state->shapes[i].line, INK_MISMATCH, "struct '%.*s' contains itself", INKI_ARG(source->kind));
    }
    return INK_DONE;
}

static ink_result init_old_name(inki_source *source, const inki_token *tokens, uint32_t kind_tok, uint32_t name_tok,
                                uint32_t line, inki_field *field)
{
    ink_str           kind = inki_token_text(&tokens[kind_tok]), name = inki_token_text(&tokens[name_tok]);
    const inki_shape *shape = inki_find_kind(source->state, kind);
    if (!shape) return inki_fail(source, line, INK_MISMATCH, "unknown kind '%.*s'", INKI_ARG(kind));
    source->kind = shape->name;
    ink_result result = check_field_name(source, shape, &tokens[name_tok]);
    if (result != INK_DONE) return result;
    *field = (inki_field){ .name = name, .owner = shape };
    return INK_DONE;
}

static ink_result add_old_name(inki_source *source, inki_field *field, uint32_t line)
{
    if (add_name(source->state, field)) return INK_DONE;
    return inki_fail(source, line, INK_MISMATCH, "the old name '%.*s' is still a field or is listed twice",
                     INKI_ARG(field->name));
}

static ink_result add_renamed_names(inki_source *source, const inki_token *tokens, uint32_t list, inki_field *field)
{
    static const inki_key keys[] = { INKI_KEY("kind", INKI_TOKEN_STRING, true),
                                     INKI_KEY("from", INKI_TOKEN_STRING, true),
                                     INKI_KEY("to", INKI_TOKEN_STRING, true) };
    INKI_EACH_ITEM(tokens, list, at) {
        uint32_t   found[3], line = tokens[at].line;
        ink_result result = inki_read_object(source, tokens, at, "a renamed entry", keys, 3, found, NULL);
        if (result == INK_DONE) result = init_old_name(source, tokens, found[0], found[1], line, field);
        if (result != INK_DONE) return result;
        ink_str to = inki_token_text(&tokens[found[2]]);
        field->target = inki_find_field(field->owner, to);
        if (!field->target)
            return inki_fail(source, line, INK_MISMATCH, "'%.*s' is renamed to the unknown field '%.*s'",
                             INKI_ARG(field->name), INKI_ARG(to));
        result = add_old_name(source, field++, line);
        if (result != INK_DONE) return result;
    }
    source->kind = (ink_str){ 0 };
    return INK_DONE;
}

static ink_result add_retired_names(inki_source *source, const inki_token *tokens, uint32_t list, inki_field *field)
{
    static const inki_key keys[] = { INKI_KEY("kind", INKI_TOKEN_STRING, true),
                                     INKI_KEY("field", INKI_TOKEN_STRING, true) };
    INKI_EACH_ITEM(tokens, list, at) {
        uint32_t   found[2], line = tokens[at].line;
        ink_result result = inki_read_object(source, tokens, at, "a retired entry", keys, 2, found, NULL);
        if (result == INK_DONE) result = init_old_name(source, tokens, found[0], found[1], line, field);
        if (result == INK_DONE) result = add_old_name(source, field++, line);
        if (result != INK_DONE) return result;
    }
    source->kind = (ink_str){ 0 };
    return INK_DONE;
}

static ink_result index_names(inki_source *source, const inki_token *tokens, uint32_t renamed, uint32_t retired)
{
    ink_state *state = source->state;
    uint32_t   renamed_count = renamed ? tokens[renamed].count : 0, retired_count = retired ? tokens[retired].count : 0;
    size_t     total = (size_t)renamed_count + retired_count;
    inki_field *old = inki_alloc(state, total, sizeof *old);
    for (uint32_t i = 0; i < state->shape_count; i++) total += state->shapes[i].field_count;
    size_t buckets = inki_bucket_count(total);
    state->names = buckets ? inki_alloc(state, buckets, sizeof *state->names) : NULL;
    if (!old || !state->names) return inki_no_room(source, 0);
    memset(state->names, 0, buckets * sizeof *state->names);
    state->name_mask = buckets - 1;

    for (uint32_t i = 0; i < state->shape_count; i++) {
        inki_shape *shape = &state->shapes[i];
        for (uint32_t f = 0; f < shape->field_count; f++) {
            if (add_name(state, &shape->fields[f])) continue;
            source->kind = shape->name;
            return inki_fail(source, shape->line, INK_MALFORMED, "field '%.*s' is declared twice",
                             INKI_ARG(shape->fields[f].name));
        }
    }
    ink_result result = INK_DONE;
    if (renamed) result = add_renamed_names(source, tokens, renamed, old);
    if (retired && result == INK_DONE) result = add_retired_names(source, tokens, retired, old + renamed_count);
    return result;
}

static ink_result read_schema(inki_source *source, ink_str text)
{
    enum { STRUCTS, KINDS, RENAMED, RETIRED, KEYS };
    static const inki_key keys[KEYS] = {
        INKI_KEY("structs", INKI_TOKEN_ARRAY, true),
        INKI_KEY("kinds", INKI_TOKEN_ARRAY, true),
        INKI_KEY("renamed", INKI_TOKEN_ARRAY, false),
        INKI_KEY("retired", INKI_TOKEN_ARRAY, false),
    };
    ink_state  *state = source->state;
    inki_token *tokens;
    uint32_t    found[KEYS];
    if (text.len > state->config.mod_bytes || text.len >= INKI_NONE)
        return inki_fail(source, 0, INK_FULL, "the schema file is too big");
    char *copy = inki_copy_text(state, text);
    if (!copy) return inki_no_room(source, 0);

    ink_result result = inki_tokenize(source, copy, text.len, 0, NULL, &tokens);
    if (result == INK_DONE) result = inki_read_object(source, tokens, 0, "the schema", keys, KEYS, found, NULL);
    if (result == INK_DONE) result = add_shapes(source, tokens, found[STRUCTS], false);
    if (result != INK_DONE) return result;
    state->struct_count = state->shape_count;
    result = add_shapes(source, tokens, found[KINDS], true);
    if (result == INK_DONE) result = read_shapes(source, tokens, found[STRUCTS], state->shapes);
    if (result == INK_DONE) result = read_shapes(source, tokens, found[KINDS], state->shapes + state->struct_count);
    if (result == INK_DONE) result = check_struct_cycles(source);
    if (result == INK_DONE) result = index_names(source, tokens, found[RENAMED], found[RETIRED]);
    return result;
}

ink_result ink_load_schema(ink_state *state, ink_str text)
{
    if (!state || (!text.data && text.len)) return INK_MISSING;
    if (state->mod_count) return INK_REFUSED;
    state->schema_low = 0;
    ink_reset(state);
    state->shape_count = state->struct_count = 0;

    inki_source source = { .state = state, .from_file = true };
    ink_result  result = read_schema(&source, text);
    state->high = state->arena_size;
    if (result != INK_DONE) {
        /* The text stays: the problem's strings point into it. */
        state->shape_count = state->struct_count = 0;
        inki_report(state, true, NULL, source.fail_line, source.kind, (ink_str){ 0 }, "%s", source.message);
    }
    state->schema_low = state->low;
    return result;
}

/* ---- values against the schema ---- */

static ink_result mismatch(inki_source *source, const inki_field *field, uint32_t line, const char *wants)
{
    return inki_fail(source, line, INK_MISMATCH, "field '%.*s' wants %s", INKI_ARG(field->name), wants);
}

static ink_result build_text(inki_source *source, const inki_field *field, const inki_token *token, ink_value *value)
{
    if (token->type != INKI_TOKEN_STRING) return mismatch(source, field, token->line, "a string");
    ink_str text = inki_token_text(token);
    value->type = INK_TEXT;
    value->as.text = text;
    if ((field->type == INKI_SYMBOL || field->type == INKI_REFERENCE) && !inki_valid_id(text, source->state->config.id_length))
        return inki_fail(source, token->line, INK_MISMATCH, "field '%.*s': '%.*s' breaks the id rules",
                         INKI_ARG(field->name), INKI_ARG(text));
    if (field->type != INKI_CHOICE) return INK_DONE;
    for (uint32_t i = 0; i < field->limit.choices.count; i++)
        if (inki_same(field->limit.choices.items[i], text)) return INK_DONE;
    return inki_fail(source, token->line, INK_MISMATCH, "field '%.*s': '%.*s' is not one of its choices",
                     INKI_ARG(field->name), INKI_ARG(text));
}

static ink_result build_number(inki_source *source, const inki_field *field, const inki_token *token, ink_value *value)
{
    bool inside;
    if (field->type == INKI_INTEGER) {
        if (token->type != INKI_TOKEN_INTEGER) return mismatch(source, field, token->line, "an integer");
        value->type = INK_INTEGER;
        inki_parse_integer(inki_token_text(token), &value->as.integer);
        inside = value->as.integer >= field->limit.integer.low && value->as.integer <= field->limit.integer.high;
    } else {
        if (!is_number(token)) return mismatch(source, field, token->line, "a decimal");
        value->type = INK_DECIMAL;
        inki_parse_decimal(inki_token_text(token), &value->as.decimal);
        inside = value->as.decimal >= field->limit.decimal.low && value->as.decimal <= field->limit.decimal.high;
    }
    return inside ? INK_DONE : mismatch(source, field, token->line, "a number between its 'low' and 'high'");
}

static ink_result build_one(inki_source *source, const inki_field *field, const inki_token *tokens, uint32_t at,
                            ink_value *value)
{
    const inki_token *token = &tokens[at];
    value->line = token->line;
    switch (field->type) {
    case INKI_INTEGER:
    case INKI_DECIMAL:
        return build_number(source, field, token, value);
    case INKI_BOOLEAN:
        if (token->type != INKI_TOKEN_BOOLEAN) return mismatch(source, field, token->line, "true or false");
        value->type = INK_BOOLEAN;
        value->as.boolean = token->data[0] == 't';
        return INK_DONE;
    case INKI_STRUCT:
        if (token->type != INKI_TOKEN_OBJECT) return mismatch(source, field, token->line, "an object");
        value->type = INK_STRUCT;
        return inki_build_cells(source, field->shape, tokens, at, 0, &value->as.cells);
    default:
        return build_text(source, field, token, value);
    }
}

ink_result inki_build_value(inki_source *source, const inki_field *field, const inki_token *tokens, uint32_t at,
                            ink_value *value)
{
    if (!field->many) return build_one(source, field, tokens, at, value);
    if (tokens[at].type != INKI_TOKEN_ARRAY) return mismatch(source, field, tokens[at].line, "a list");
    ink_value *items = inki_alloc(source->state, tokens[at].count, sizeof *items);
    if (!items) return inki_no_room(source, tokens[at].line);
    value->type = INK_LIST;
    value->line = tokens[at].line;
    value->as.list = (inki_list){ items, tokens[at].count };
    INKI_EACH_ITEM(tokens, at, item) {
        ink_result result = build_one(source, field, tokens, item, items++);
        if (result != INK_DONE) return result;
    }
    return INK_DONE;
}

/* Sets *field to NULL for a retired name. */
static ink_result resolve_name(inki_source *source, const inki_shape *shape, const inki_token *token, uint32_t guess,
                               const inki_field **field)
{
    ink_str name = inki_token_text(token);
    /* Files mostly list fields in schema order. */
    if (guess < shape->field_count && inki_same(shape->fields[guess].name, name)) {
        *field = &shape->fields[guess];
        return INK_DONE;
    }
    const inki_field *named = find_any_name(shape, name);
    if (!named)
        return inki_fail(source, token->line, INK_MISMATCH, "'%.*s' has no field '%.*s'", INKI_ARG(shape->name),
                         INKI_ARG(name));
    *field = named->target;
    if (!named->target)
        inki_report(source->state, true, source->mod, token->line, source->kind, source->id,
                    "field '%.*s' is retired and was dropped", INKI_ARG(name));
    return INK_DONE;
}

static ink_result insert_cell(inki_source *source, inki_cells *cells, const inki_field *field, ink_value *value,
                              uint32_t line)
{
    uint32_t at = cells->count;
    while (at > 0 && cells->items[at - 1].field->index > field->index) {
        cells->items[at] = cells->items[at - 1];
        at--;
    }
    if (at > 0 && cells->items[at - 1].field == field)
        return inki_fail(source, line, INK_MALFORMED, "field '%.*s' is listed twice", INKI_ARG(field->name));
    cells->items[at] = (inki_cell){ field, value };
    cells->count++;
    return INK_DONE;
}

ink_result inki_build_cells(inki_source *source, const inki_shape *shape, const inki_token *tokens, uint32_t object,
                            uint32_t clear, inki_cells *cells)
{
    ink_state *state = source->state;
    size_t     most = tokens[object].count;
    ink_value *values = inki_alloc(state, most, sizeof *values);
    inki_cell *items = inki_alloc(state, most + (clear ? tokens[clear].count : 0), sizeof *items);
    if (!values || !items) return inki_no_room(source, tokens[object].line);
    *cells = (inki_cells){ items, 0 };

    const inki_field *field = NULL;
    ink_result        result;
    INKI_EACH_MEMBER(tokens, object, key) {
        if (shape->is_kind && is_record_key(inki_token_text(&tokens[key]))) continue;
        result = resolve_name(source, shape, &tokens[key], field ? field->index + 1 : 0, &field);
        if (result != INK_DONE) return result;
        if (!field) continue;
        result = inki_build_value(source, field, tokens, key + 1, values);
        if (result == INK_DONE) result = insert_cell(source, cells, field, values++, tokens[key].line);
        if (result != INK_DONE) return result;
    }
    if (!clear) return INK_DONE;
    INKI_EACH_ITEM(tokens, clear, at) {
        if (tokens[at].type != INKI_TOKEN_STRING)
            return inki_fail(source, tokens[at].line, INK_MALFORMED, "'clear' must be a list of field names");
        result = resolve_name(source, shape, &tokens[at], INKI_NONE, &field);
        if (result == INK_DONE && field) result = insert_cell(source, cells, field, NULL, tokens[at].line);
        if (result != INK_DONE) return result;
    }
    return INK_DONE;
}
