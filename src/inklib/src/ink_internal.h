/* Shared by the library's own files. Not part of the API. */
#ifndef INK_INTERNAL_H
#define INK_INTERNAL_H

#include "inkwell.h"

#include <string.h>

#define INKI_ALIGN 8u
#define INKI_MESSAGE_SIZE 320
#define INKI_NONE UINT32_MAX

typedef struct inki_shape inki_shape;
typedef struct inki_field inki_field;
typedef struct inki_entry inki_entry;

/* ---- values ---- */

typedef struct {
    const inki_field *field;
    ink_value        *value;  /* NULL: the field is in `clear` */
} inki_cell;

/* Always in schema order. */
typedef struct {
    inki_cell *items;
    uint32_t   count;
} inki_cells;

typedef struct {
    ink_value *items;
    uint32_t   count;
} inki_list;

struct ink_value {
    ink_type type;
    uint32_t line;
    union {
        ink_str    text;
        int64_t    integer;
        double     decimal;
        bool       boolean;
        inki_list  list;
        inki_cells cells;
    } as;
};

/* ---- schema ---- */

typedef enum {
    INKI_TEXT, INKI_SYMBOL, INKI_INTEGER, INKI_DECIMAL, INKI_BOOLEAN, INKI_CHOICE, INKI_REFERENCE, INKI_STRUCT
} inki_field_type;

typedef enum { INKI_PLAIN_FIELD, INKI_PARENT_FIELD, INKI_AFTER_FIELD } inki_role;

struct inki_field {
    ink_str           name;
    const inki_shape *owner;
    const inki_field *target;  /* itself; the new field for a renamed name; NULL for a retired one */
    const inki_shape *shape;   /* the struct, or the kind a reference points at */
    inki_field_type   type;
    inki_role         role;
    uint32_t          index;
    bool              many, required;
    union {
        struct { int64_t low, high; } integer;
        struct { double low, high; } decimal;
        struct { const ink_str *items; uint32_t count; } choices;
    } limit;
};

/* A kind or a struct. */
struct inki_shape {
    ink_state        *state;
    ink_str           name;
    inki_field       *fields;
    uint32_t          field_count;
    uint32_t          line;
    bool              is_kind, ordered;
    const inki_shape *parent;
    uint32_t          child_slot;   /* this kind's place in its parent's record->view.children */
    uint32_t          child_kinds;

    /* merged view */
    ink_record      **records;      /* in first-defined order */
    uint32_t          record_count;
    ink_record       *first_defined, *last_defined;
};

/* ---- mods and records ---- */

typedef struct {
    ink_str  name;
    ink_mod *mod;  /* set by ink_sort and ink_merge while they run */
} inki_master;

struct ink_mod {
    ink_state   *state;  /* NULL for a mod that failed to load */
    ink_str      name;
    inki_master *masters;
    uint32_t     master_count;
    uint32_t     position;  /* in the load order */
    ink_str      about;
    inki_entry  *first, *last;
};

/* One mod's record for one (kind, id). */
struct inki_entry {
    ink_mod    *mod;
    ink_record *record;
    inki_entry *next_in_mod;     /* file order */
    inki_entry *next_in_record;  /* load order after a merge */
    inki_cells  cells;
    uint32_t    line;
    ink_verb    verb;
    bool        applied;
};

/* Unset: both NULL. Cleared: only the source. */
typedef struct {
    const ink_value *value;
    const ink_mod   *source;
} inki_slot;

typedef struct {
    ink_record **items;
    uint32_t     count;
} inki_children;

typedef enum { INKI_VIEW_ABSENT, INKI_VIEW_PRESENT, INKI_VIEW_DELETED } inki_view_state;

typedef struct {
    inki_view_state   state;
    const ink_mod    *source;
    inki_slot        *slots;             /* one per field */
    ink_record       *next_defined;
    inki_children    *children;          /* one per child kind */
    ink_referrer     *referrers;
    uint32_t          referrer_count;
    uint32_t          walk;              /* cycle search mark */
    const inki_slot  *last_referring;
    ink_record       *parent, *after;
    ink_record       *first_follower, *next_follower;
} inki_view;

/* One per distinct (kind, id). It lives until ink_reset; only its view is rebuilt. */
struct ink_record {
    inki_shape *shape;
    ink_str     id;
    uint32_t    hash;
    inki_entry *entries;
    inki_view   view;
};

typedef struct {
    ink_problem problem;
    bool        from_load;
    char        text[INKI_MESSAGE_SIZE];
} inki_problem;

/* ---- state ---- */

struct ink_state {
    ink_config    config;

    inki_shape   *shapes;  /* structs first, then kinds in schema order */
    uint32_t      struct_count, shape_count;
    inki_field   *fields;  /* a fixed run per shape */
    inki_field  **names;   /* hash of (shape, field name), old names too */
    size_t        name_mask;

    ink_mod      *mods;
    ink_mod     **order;
    uint32_t      mod_count;

    inki_entry   *entries;
    uint32_t      entry_count;
    ink_record   *records;
    uint32_t      record_count;
    uint32_t     *buckets;  /* record index + 1 */
    size_t        bucket_mask;

    inki_problem *problems;
    uint32_t      problem_count;
    uint32_t      lost_load_problems, lost_view_problems;

    ink_conflict *conflicts;
    uint32_t      conflict_count;
    bool          merged;

    /* Files and edits grow up from low. The merged view grows down from high. */
    char         *arena;
    size_t        arena_size, low, high;
    size_t        schema_low;
};

/* The text being read, and the first thing wrong with it. */
typedef struct {
    ink_state *state;
    ink_mod   *mod;        /* NULL for the schema */
    ink_str    kind, id;   /* the record being read */
    bool       from_file;  /* edits have no line numbers */
    uint32_t   fail_line;
    char       message[INKI_MESSAGE_SIZE];
} inki_source;

/* For "%.*s". */
#define INKI_ARG(s) inki_clip(s), ((s).data ? (s).data : "")
int inki_clip(ink_str s);

/* ---- json.c ---- */

enum { INKI_SPACE = 1, INKI_DIGIT = 2, INKI_NAME_CHAR = 4, INKI_ID_CHAR = 8, INKI_PLAIN_CHAR = 16 };
extern const uint8_t inki_class[256];
#define INKI_IS(c, bits) (inki_class[(uint8_t)(c)] & (bits))

typedef enum {
    INKI_TOKEN_OBJECT, INKI_TOKEN_ARRAY, INKI_TOKEN_STRING, INKI_TOKEN_INTEGER, INKI_TOKEN_DECIMAL,
    INKI_TOKEN_BOOLEAN,
    INKI_TOKEN_ANY  /* only in inki_key */
} inki_token_type;

typedef struct {
    const char     *data;   /* decoded for a string, raw for the rest */
    uint32_t        len;
    uint32_t        line;
    uint32_t        count;  /* items or members */
    uint32_t        end;    /* index after this value and all in it; the parent while it is open */
    inki_token_type type;
} inki_token;

#define INKI_EACH_ITEM(tokens, array, item) \
    for (uint32_t item = (array) + 1; item < (tokens)[array].end; item = (tokens)[item].end)
/* The value of a key is at key + 1. */
#define INKI_EACH_MEMBER(tokens, object, key) \
    for (uint32_t key = (object) + 1; key < (tokens)[object].end; key = (tokens)[key + 1].end)

typedef struct {
    ink_str         name;
    inki_token_type type;
    bool            required;
} inki_key;
#define INKI_KEY(lit, type, required) { { lit, sizeof(lit) - 1 }, type, required }

typedef struct {
    char  *out;
    size_t capacity, length;
} inki_writer;

ink_str    inki_token_text(const inki_token *token);
bool       inki_same(ink_str a, ink_str b);
bool       inki_valid_text(ink_str text);
bool       inki_valid_name(ink_str name);
bool       inki_valid_id(ink_str id, uint32_t longest);
bool       inki_parse_integer(ink_str text, int64_t *number);
bool       inki_parse_decimal(ink_str text, double *number);

/* A top-level list that is read one item at a time, so that a long list needs little room. The list has
   no items in the tokens that inki_tokenize gives. */
typedef struct {
    ink_str     key;
    ink_result (*read)(inki_source *source, const inki_token *tokens, uint32_t at);
    inki_source source;  /* for `read` */
    ink_result  result;  /* the first failure of `read`, which ends the reading */
} inki_stream;

/* Decodes strings inside text, which must have a NUL at text[length]. The tokens sit on top of the
   free area: the caller saves state->high before and restores it after. `stream` may be NULL. */
ink_result inki_tokenize(inki_source *source, char *text, size_t length, uint32_t outer_depth, inki_stream *stream,
                         inki_token **tokens);
/* Sets found[i] to the value of keys[i], or 0. With others == NULL an unknown key is an error. */
ink_result inki_read_object(inki_source *source, const inki_token *tokens, uint32_t object, const char *what,
                            const inki_key *keys, uint32_t key_count, uint32_t *found, uint32_t *others);

void       inki_put(inki_writer *writer, const char *data, size_t len);
void       inki_put_cstr(inki_writer *writer, const char *text);
void       inki_put_string(inki_writer *writer, ink_str text);
void       inki_put_value(inki_writer *writer, const ink_value *value);

/* ---- schema.c ---- */

void      *inki_alloc(ink_state *state, size_t count, size_t size);
void      *inki_alloc_view(ink_state *state, size_t count, size_t size);  /* zeroed */
char      *inki_copy_text(ink_state *state, ink_str text);                /* adds a NUL */

void       inki_report(ink_state *state, bool from_load, const ink_mod *mod, uint32_t line, ink_str kind, ink_str id,
                       const char *format, ...);
void       inki_drop_view_problems(ink_state *state);
ink_result inki_fail(inki_source *source, uint32_t line, ink_result result, const char *format, ...);
ink_result inki_no_room(inki_source *source, uint32_t line);

uint32_t          inki_hash(uint32_t seed, ink_str text);
size_t            inki_bucket_count(size_t items);  /* a power of two, at least twice the items; 0: too many */
inki_shape       *inki_find_kind(const ink_state *state, ink_str name);
const inki_field *inki_find_field(const inki_shape *shape, ink_str name);
ink_result inki_build_value(inki_source *source, const inki_field *field, const inki_token *tokens, uint32_t at,
                            ink_value *value);
/* Fields of the object plus the names in `clear` (an array token, or 0). */
ink_result inki_build_cells(inki_source *source, const inki_shape *shape, const inki_token *tokens, uint32_t object,
                            uint32_t clear, inki_cells *cells);

/* ---- merge.c ---- */

void        inki_forget_view(ink_state *state);
inki_entry *inki_find_entry(const ink_record *record, const ink_mod *mod);
ink_record *inki_find_record(const ink_state *state, const inki_shape *kind, ink_str id);
/* Finds or makes the record. NULL: no room. */
ink_record *inki_intern_record(ink_state *state, inki_shape *kind, ink_str id, bool copy_id);
inki_entry *inki_add_entry(ink_state *state, ink_mod *mod, ink_record *record, ink_verb verb);
inki_cell  *inki_find_cell(const inki_cells *cells, const inki_field *field);

#endif
