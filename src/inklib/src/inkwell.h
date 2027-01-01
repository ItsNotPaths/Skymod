/* inkwell.h: layered game data. C99, no malloc, no file IO. */
#ifndef INKWELL_H
#define INKWELL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* A string slice. The library never needs a NUL after the last byte. */
typedef struct {
    const char *data;
    size_t      len;
} ink_str;

#define INK_STR(lit) ((ink_str){ (lit), sizeof(lit) - 1 })
ink_str ink_str_from_cstr(const char *s);

typedef enum {
    INK_DONE,
    INK_FULL,       /* a capacity or the output buffer ran out */
    INK_MISSING,    /* no such kind, record, field, entry or index; or a NULL argument */
    INK_MISMATCH,   /* the value is not the asked type, or breaks the schema */
    INK_MALFORMED,  /* bad JSON or a broken file rule; see problems */
    INK_ORDER,      /* a master is missing, in a cycle, or loads after its dependent */
    INK_REFUSED     /* the call does not fit the current state or this mod's entry */
} ink_result;

typedef enum { INK_DEFINE, INK_PATCH, INK_DELETE } ink_verb;
typedef enum { INK_PRESENT, INK_DELETED } ink_record_state;
typedef enum { INK_UNSET, INK_SET, INK_CLEARED } ink_field_state;
typedef enum { INK_TEXT, INK_INTEGER, INK_DECIMAL, INK_BOOLEAN, INK_LIST, INK_STRUCT } ink_type;

typedef struct ink_state  ink_state;
typedef struct ink_mod    ink_mod;
typedef struct ink_record ink_record;
typedef struct ink_value  ink_value;

/* A zero field means its default. */
typedef struct {
    uint32_t mod_cap;     /* 256: mods per state */
    uint32_t master_cap;  /* 32: masters per mod */
    size_t   mod_bytes;   /* 16 MiB: size of one mod file or schema */
    uint32_t kind_cap;    /* 64: kinds and structs together */
    uint32_t field_cap;   /* 64: declared fields per kind or struct */
    uint32_t record_cap;  /* 65536: distinct (kind, id) pairs across all mods */
    uint32_t entry_cap;   /* 262144: records across all mods */
    uint32_t depth_cap;   /* 32: JSON nesting */
    uint32_t id_length;   /* 128: bytes in an id; a longer id is INK_MALFORMED */
    uint32_t problem_cap; /* 1024: problems kept; the rest are only counted */
    uint32_t token_cap;   /* 0: JSON tokens held at once (a mod without its records, or one record); 0 is limited only by free memory */
} ink_config;

typedef struct {
    const ink_mod *mod;   /* NULL for a schema problem */
    uint32_t       line;  /* 0 when an edit made the value */
    ink_str        kind, id, message;
} ink_problem;

typedef struct {
    const ink_record *record;
    ink_str           field;  /* the record's own field, also when the reference is in a struct */
} ink_referrer;

typedef struct {
    const ink_mod   *mod;
    ink_verb         verb;
    ink_field_state  state;  /* INK_UNSET: this define or delete dropped the field */
    const ink_value *value;  /* NULL unless state is INK_SET */
} ink_step;

typedef struct {
    const ink_record *record;
    ink_str           field;
} ink_conflict;

/* setup */
ink_config ink_default_config(void);
size_t     ink_state_size(const ink_config *cfg);  /* fixed tables only; add room for the text area */
ink_result ink_open(void *memory, size_t size, const ink_config *cfg, ink_state **state);
void       ink_reset(ink_state *state);  /* drops all mods and problems, keeps the schema */
ink_result ink_load_schema(ink_state *state, ink_str text);  /* INK_REFUSED while mods are loaded */
ink_result ink_add_mod(ink_state *state, ink_str name, ink_str text, ink_mod **mod);
ink_result ink_new_mod(ink_state *state, ink_str name, ink_mod **mod);

/* load order */
ink_result ink_mod_count(const ink_state *state, uint32_t *count);
ink_result ink_mod_at(const ink_state *state, uint32_t index, ink_mod **mod);
ink_result ink_move(ink_state *state, ink_mod *mod, uint32_t index);
ink_result ink_sort(ink_state *state);
ink_str    ink_mod_name(const ink_mod *mod);
ink_result ink_master_count(const ink_mod *mod, uint32_t *count);
ink_result ink_master_at(const ink_mod *mod, uint32_t index, ink_str *name);
ink_result ink_set_masters(ink_state *state, ink_mod *mod, const ink_str *names, uint32_t count);
ink_result ink_about(const ink_mod *mod, ink_str *json);  /* INK_MISSING when there is none */
ink_result ink_set_about(ink_state *state, ink_mod *mod, ink_str json);  /* empty json removes it */

/* merge and output; when a write returns INK_FULL, *length is the size it needs */
ink_result ink_merge(ink_state *state);
ink_result ink_write_merged(const ink_state *state, char *out, size_t capacity, size_t *length);
ink_result ink_write_mod(const ink_state *state, const ink_mod *mod, char *out, size_t capacity, size_t *length);
ink_result ink_problem_count(const ink_state *state, uint32_t *count);
ink_result ink_problem_at(const ink_state *state, uint32_t index, const ink_problem **problem);  /* INK_FULL: counted, not kept */

/* reading the merged view; deleted records are listed too */
ink_result       ink_kind_count(const ink_state *state, uint32_t *count);
ink_result       ink_kind_at(const ink_state *state, uint32_t index, ink_str *name);
ink_result       ink_record_count(const ink_state *state, ink_str kind, uint32_t *count);
ink_result       ink_record_at(const ink_state *state, ink_str kind, uint32_t index, const ink_record **record);
ink_result       ink_find(const ink_state *state, ink_str kind, ink_str id, const ink_record **record);
ink_str          ink_record_kind(const ink_record *record);
ink_str          ink_record_id(const ink_record *record);
ink_record_state ink_record_status(const ink_record *record);
const ink_mod   *ink_record_source(const ink_record *record);
ink_result       ink_field(const ink_record *record, ink_str field, const ink_value **value,
                           ink_field_state *state, const ink_mod **source);  /* each output may be NULL */
ink_result       ink_child_count(const ink_record *record, ink_str kind, uint32_t *count);
ink_result       ink_child_at(const ink_record *record, ink_str kind, uint32_t index, const ink_record **child);

/* relationships and history */
ink_result ink_referrer_count(const ink_state *state, const ink_record *record, uint32_t *count);
ink_result ink_referrer_at(const ink_state *state, const ink_record *record, uint32_t index, ink_referrer *referrer);
ink_result ink_history_count(const ink_record *record, ink_str field, uint32_t *count);
ink_result ink_history_at(const ink_record *record, ink_str field, uint32_t index, ink_step *step);
ink_result ink_conflict_count(const ink_state *state, uint32_t *count);
ink_result ink_conflict_at(const ink_state *state, uint32_t index, ink_conflict *conflict);

/* values */
ink_type   ink_value_type(const ink_value *value);
ink_result ink_text(const ink_value *value, ink_str *text);
ink_result ink_integer(const ink_value *value, int64_t *number);
ink_result ink_decimal(const ink_value *value, double *number);
ink_result ink_boolean(const ink_value *value, bool *truth);
ink_result ink_list_length(const ink_value *value, uint32_t *length);
ink_result ink_list_item(const ink_value *value, uint32_t index, const ink_value **item);
ink_result ink_struct_field(const ink_value *value, ink_str field, const ink_value **item);  /* INK_MISSING when unset */

/* editing one mod; call ink_merge after each edit. A failed edit changes nothing. */
ink_result ink_define(ink_state *state, ink_mod *mod, ink_str kind, ink_str id);
ink_result ink_delete(ink_state *state, ink_mod *mod, ink_str kind, ink_str id);
ink_result ink_set(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str field, ink_str json);
ink_result ink_clear(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str field);
ink_result ink_release(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str field);
ink_result ink_remove(ink_state *state, ink_mod *mod, ink_str kind, ink_str id);
ink_result ink_rename(ink_state *state, ink_mod *mod, ink_str kind, ink_str id, ink_str new_id);
ink_result ink_entry(const ink_mod *mod, ink_str kind, ink_str id, ink_verb *verb);
ink_result ink_entry_has_field(const ink_mod *mod, ink_str kind, ink_str id, ink_str field, bool *present);

#ifdef __cplusplus
}
#endif

#endif
