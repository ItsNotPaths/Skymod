/* Tests for the rules in inklibdesign.md. An argument picks one group; see main. */
#include "inkwell.h"

#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int checks, failures;

#define CHECK(condition) check((condition), #condition, __LINE__)
#define EXPECT(call, wanted) expect((call), (wanted), #call, __LINE__)

static bool check(bool passed, const char *what, int line)
{
    checks++;
    if (!passed) {
        failures++;
        printf("FAIL line %d: %s\n", line, what);
    }
    return passed;
}

static void expect(ink_result got, ink_result wanted, const char *what, int line)
{
    static const char *const names[] = { "DONE", "FULL", "MISSING", "MISMATCH", "MALFORMED", "ORDER", "REFUSED" };
    checks++;
    if (got == wanted) return;
    failures++;
    printf("FAIL line %d: %s gave %s, not %s\n", line, what, names[got], names[wanted]);
}

#define S(text) ink_str_from_cstr(text)

static bool same(ink_str got, const char *wanted)
{
    return got.len == strlen(wanted) && memcmp(got.data, wanted, got.len) == 0;
}

/* ---- fixture ---- */

static const char SCHEMA[] =
    "{\"structs\": ["
    "  {\"name\": \"condition\", \"fields\": ["
    "    {\"name\": \"variable\", \"type\": \"reference\", \"kind\": \"variable\", \"required\": true},"
    "    {\"name\": \"compare\", \"type\": \"choice\", \"choices\": [\"==\", \">=\"]},"
    "    {\"name\": \"value\", \"type\": \"integer\"}]},"
    "  {\"name\": \"gate\", \"fields\": [{\"name\": \"tests\", \"type\": \"condition\", \"many\": true}]}],"
    " \"kinds\": ["
    "  {\"name\": \"variable\", \"fields\": []},"
    "  {\"name\": \"npc\", \"fields\": ["
    "    {\"name\": \"name\", \"type\": \"text\", \"required\": true},"
    "    {\"name\": \"level\", \"type\": \"integer\", \"low\": 1, \"high\": 100},"
    "    {\"name\": \"speed\", \"type\": \"decimal\", \"low\": 0, \"high\": 1e9},"
    "    {\"name\": \"alive\", \"type\": \"boolean\"},"
    "    {\"name\": \"voice\", \"type\": \"symbol\"},"
    "    {\"name\": \"mood\", \"type\": \"choice\", \"choices\": [\"calm\", \"angry\"]},"
    "    {\"name\": \"tags\", \"type\": \"text\", \"many\": true},"
    "    {\"name\": \"friend\", \"type\": \"reference\", \"kind\": \"npc\"}]},"
    "  {\"name\": \"topic\", \"parent\": \"npc\", \"ordered\": true, \"fields\": ["
    "    {\"name\": \"menu\", \"type\": \"text\"},"
    "    {\"name\": \"say\", \"type\": \"text\"},"
    "    {\"name\": \"conditions\", \"type\": \"condition\", \"many\": true},"
    "    {\"name\": \"gate\", \"type\": \"gate\"},"
    "    {\"name\": \"link\", \"type\": \"reference\", \"kind\": \"topic\"}]}],"
    " \"renamed\": [{\"kind\": \"topic\", \"from\": \"text\", \"to\": \"say\"}],"
    " \"retired\": [{\"kind\": \"topic\", \"field\": \"hidden\"}]}";

enum { TEXT_AREA = 1 << 20 };

static const ink_config SMALL = { .mod_cap = 16, .record_cap = 512, .entry_cap = 1024, .problem_cap = 64 };

typedef struct {
    void      *memory;
    ink_state *state;
} world;

static world open_sized(const ink_config *cfg, size_t text_area, const char *schema)
{
    world  w = { 0 };
    size_t size = ink_state_size(cfg) + text_area;
    w.memory = malloc(size);
    EXPECT(ink_open(w.memory, size, cfg, &w.state), INK_DONE);
    if (schema) EXPECT(ink_load_schema(w.state, S(schema)), INK_DONE);
    return w;
}

static world open_world(void)
{
    return open_sized(&SMALL, TEXT_AREA, SCHEMA);
}

static void close_world(world *w)
{
    free(w->memory);
}

static ink_result add_text(ink_state *state, const char *name, const char *text, size_t length)
{
    /* An exact heap copy: the sanitizer sees a read past the end or a use after the call. */
    char      *copy = malloc(length ? length : 1);
    memcpy(copy, text, length);
    ink_result result = ink_add_mod(state, S(name), (ink_str){ copy, length }, NULL);
    free(copy);
    return result;
}

static ink_result add_raw(ink_state *state, const char *name, const char *text)
{
    return add_text(state, name, text, strlen(text));
}

/* masters is JSON list content, records too. */
static ink_result add(ink_state *state, const char *name, const char *masters, const char *records)
{
    static char text[1 << 16];
    snprintf(text, sizeof text, "{\"masters\": [%s], \"records\": [%s]}", masters, records);
    return add_raw(state, name, text);
}

static ink_mod *mod_named(ink_state *state, const char *name)
{
    uint32_t count = 0;
    ink_mod_count(state, &count);
    for (uint32_t i = 0; i < count; i++) {
        ink_mod *mod = NULL;
        ink_mod_at(state, i, &mod);
        if (same(ink_mod_name(mod), name)) return mod;
    }
    return NULL;
}

static uint32_t problem_count(const ink_state *state)
{
    uint32_t count = 0;
    EXPECT(ink_problem_count(state, &count), INK_DONE);
    return count;
}

/* Is there a problem with this mod, record and message part? NULL matches any. */
static bool has_problem(const ink_state *state, const char *mod, const char *id, const char *part)
{
    for (uint32_t i = 0, count = problem_count(state); i < count; i++) {
        const ink_problem *problem;
        if (ink_problem_at(state, i, &problem) != INK_DONE) return false;
        if (mod && !(problem->mod && same(ink_mod_name(problem->mod), mod))) continue;
        if (id && !same(problem->id, id)) continue;
        if (!part || strstr(problem->message.data, part)) return true;
    }
    return false;
}

static const ink_record *find(const ink_state *state, const char *kind, const char *id)
{
    const ink_record *record = NULL;
    return ink_find(state, S(kind), S(id), &record) == INK_DONE ? record : NULL;
}

static ink_field_state field_state(const ink_record *record, const char *field)
{
    ink_field_state state = INK_UNSET;
    EXPECT(ink_field(record, S(field), NULL, &state, NULL), INK_DONE);
    return state;
}

static const ink_value *field_value(const ink_record *record, const char *field)
{
    const ink_value *value = NULL;
    EXPECT(ink_field(record, S(field), &value, NULL, NULL), INK_DONE);
    return value;
}

static bool field_is(const ink_record *record, const char *field, const char *wanted)
{
    ink_str text;
    return record && ink_text(field_value(record, field), &text) == INK_DONE && same(text, wanted);
}

static bool field_from(const ink_record *record, const char *field, const char *mod)
{
    const ink_mod *source = NULL;
    ink_field(record, S(field), NULL, NULL, &source);
    return mod ? same(ink_mod_name(source), mod) : source == NULL;
}

static char *written(ink_state *state, const ink_mod *mod)
{
    size_t length = 0, again = 0;
    EXPECT(mod ? ink_write_mod(state, mod, NULL, 0, &length) : ink_write_merged(state, NULL, 0, &length), INK_FULL);
    char *text = malloc(length + 1);
    EXPECT(mod ? ink_write_mod(state, mod, text, length, &again) : ink_write_merged(state, text, length, &again), INK_DONE);
    CHECK(length == again);
    text[length] = '\0';
    return text;
}

static bool writes(ink_state *state, const ink_mod *mod, const char *part)
{
    char *text = written(state, mod);
    bool  found = strstr(text, part) != NULL;
    free(text);
    return found;
}

static ink_result load_one(const char *text, size_t length, const ink_config *cfg)
{
    world      w = open_sized(cfg, TEXT_AREA, SCHEMA);
    ink_result result = add_text(w.state, "m", text, length);
    uint32_t   count = 0;
    ink_mod_count(w.state, &count);
    CHECK(count == (result == INK_DONE));
    CHECK((problem_count(w.state) > 0) == (result != INK_DONE));
    if (result != INK_DONE) CHECK(has_problem(w.state, "m", NULL, NULL));
    close_world(&w);
    return result;
}

static ink_result load_records(const char *records)
{
    char text[4096];
    snprintf(text, sizeof text, "{\"masters\": [], \"records\": [%s]}", records);
    return load_one(text, strlen(text), &SMALL);
}

static ink_result load_about(const char *about)
{
    char text[4096];
    snprintf(text, sizeof text, "{\"masters\": [], \"records\": [], \"about\": {\"x\": %s}}", about);
    return load_one(text, strlen(text), &SMALL);
}

#define DEFINE(kind, id, rest) "{\"verb\": \"define\", \"kind\": \"" kind "\", \"id\": \"" id "\"" rest "}"
#define PATCH(kind, id, rest) "{\"verb\": \"patch\", \"kind\": \"" kind "\", \"id\": \"" id "\"" rest "}"
#define DELETE(kind, id) "{\"verb\": \"delete\", \"kind\": \"" kind "\", \"id\": \"" id "\"}"
#define DAVE DEFINE("npc", "dave", ", \"name\": \"Dave\"")

/* ---- hostile JSON ---- */

static const char FULL_MOD[] =
    "{\"masters\": [], \"about\": {\"a\": [1, -2.5e3, true, \"\\u00e9\\ud83d\\ude00\"]}, \"records\": [\n"
    " {\"verb\": \"define\", \"kind\": \"variable\", \"id\": \"quest\"},\n"
    " {\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"dave\", \"name\": \"D\xC3\xA1ve \\\"x\\\"\", \"level\": 5,"
    "  \"speed\": 1.25, \"alive\": false, \"voice\": \"v/a\", \"mood\": \"calm\", \"tags\": [\"a\", \"b\"]},\n"
    " {\"verb\": \"define\", \"kind\": \"topic\", \"id\": \"dave/hi\", \"npc\": \"dave\", \"say\": \"Hi\","
    "  \"conditions\": [{\"variable\": \"quest\", \"compare\": \">=\", \"value\": 1}],"
    "  \"gate\": {\"tests\": [{\"variable\": \"quest\"}]}}\n]}";

static void test_hostile_json(void)
{
    EXPECT(load_one(FULL_MOD, strlen(FULL_MOD), &SMALL), INK_DONE);
    for (size_t length = 0; length < strlen(FULL_MOD); length++)
        EXPECT(load_one(FULL_MOD, length, &SMALL), INK_MALFORMED);

    static const char *const files[] = {
        " ", "[]", "[{\"masters\": [], \"records\": []}]", "1", "\"x\"", "null", "{}", "{\"masters\": []}", "{\"records\": []}",
        "{\"masters\": [], \"records\": [],}", "{\"masters\": [], \"records\": [], \"extra\": 1}",
        "{\"masters\": [], \"masters\": [], \"records\": []}", "{\"masters\": [], \"\\u006dasters\": [], \"records\": []}",
        "{\"masters\": [] \"records\": []}", "{\"masters\": [], \"records\": []} x", "{\"masters\": [], \"records\": []}{}",
        "// c\n{\"masters\": [], \"records\": []}", "{\"masters\": [], /* c */ \"records\": []}",
        "{\"masters\": [1], \"records\": []}", "{\"masters\": {}, \"records\": []}", "{\"masters\": [], \"records\": {}}",
        "{\"masters\": [], \"records\": [1]}", "{\"masters\": [], \"records\": [], \"about\": []}",
        "{\"masters\": [], \"records\": []]", "{\"masters\": [}, \"records\": []}", "{masters: [], \"records\": []}",
        "\xEF\xBB\xBF{\"masters\": [], \"records\": []}", "{\"masters\" [], \"records\": []}", "{,}", "}", "]", ",",
    };
    for (size_t i = 0; i < sizeof files / sizeof *files; i++)
        if (!CHECK(load_one(files[i], strlen(files[i]), &SMALL) == INK_MALFORMED)) printf("  file: %s\n", files[i]);

    static const char *const bad[] = {
        "null", "[null]", "9223372036854775808", "-9223372036854775809", "99999999999999999999999", "1e999", "-1e999",
        "1e99999999999999999999", "NaN", "Infinity", "-Infinity", "nan", "+1", "01", "-01", "1.", ".5", "-", "1e", "1e+", "1.e1", "0x10", "1_0", "--1",
        "True", "tru", "truex", "'a'", "\"a", "\"\\q\"", "\"\\u12\"", "\"\\u12g4\"", "\"\\u0000\"", "\"a\\u0000b\"",
        "\"\\ud800\"", "\"\\ud800x\"", "\"\\ud800\\u0041\"", "\"\\udc00\"", "\"\t\"", "\"\n\"",
        "\"\x80\"", "\"\xC0\xAF\"", "\"\xC1\x81\"", "\"\xC3\"", "\"\xC3(\"", "\"\xE0\x80\x80\"", "\"\xE2\x82\"", "\"\xED\xA0\x80\"",
        "\"\xF0\x80\x80\x80\"", "\"\xF4\x90\x80\x80\"", "\"\xF5\x80\x80\x80\"", "\"\xFF\"",
        "[1,]", "[,1]", "[1 2]", "{\"a\": 1,}", "{\"a\": 1, \"a\": 2}", "{\"a\": {\"b\": 1, \"b\": 1}}", "{\"a\"}", "{1: 2}", "[1}", "{\"a\": 1]",
    };
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++)
        if (!CHECK(load_about(bad[i]) == INK_MALFORMED)) printf("  value: %s\n", bad[i]);

    static const char *const good[] = {
        "9223372036854775807", "-9223372036854775808", "0", "-0", "0.0", "1e308", "1e-999", "1E+2", "0e99999999999", "\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"",
        "\"\\ud83d\\ude00\"", "\"\xF4\x8F\xBF\xBF\"", "\"\xEE\x80\x80\"", "[]", "{}", "[[], {}]", "{\"a\": 1, \"b\": {\"a\": 1}}", "\"\x7F\"",
    };
    for (size_t i = 0; i < sizeof good / sizeof *good; i++)
        if (!CHECK(load_about(good[i]) == INK_DONE)) printf("  value: %s\n", good[i]);

    static const char nul[] = "{\"masters\": [], \"records\": [], \"about\": {\"x\": \"a\0b\"}}";
    EXPECT(load_one(nul, sizeof nul - 1, &SMALL), INK_MALFORMED);
}

static void test_many_keys(void)
{
    static char about[1 << 16];
    for (int twice = 0; twice < 2; twice++) {
        size_t length = (size_t)snprintf(about, sizeof about, "{\"masters\": [], \"records\": [], \"about\": {");
        for (int i = 0; i < 3000; i++)
            length += (size_t)snprintf(about + length, sizeof about - length, "\"k%d\": 1, ", i);
        length += (size_t)snprintf(about + length, sizeof about - length, "\"%s\": 1}}", twice ? "k7" : "last");
        EXPECT(load_one(about, length, &SMALL), twice ? INK_MALFORMED : INK_DONE);
    }
}

/* Any bytes must give a result, and a file that loads must write out and load again. */
static void test_damaged_files(void)
{
    uint32_t seed = 12345;
    size_t   length = strlen(FULL_MOD);
    char    *text = malloc(length);
    world    w = open_world(), again = open_world();
    int      loaded = 0;
    for (int round = 0; round < 30000; round++) {
        memcpy(text, FULL_MOD, length);
        for (int i = 0; i < 1 + round % 3; i++) {
            static const char bytes[] = "{}[]\",:\\0123456789-.eutfn/ \x80\xC3\xE0";
            seed = seed * 1664525u + 1013904223u;
            size_t at = (seed >> 8) % length;
            seed = seed * 1664525u + 1013904223u;
            text[at] = seed & 0x80000000u ? bytes[(seed >> 8) % (sizeof bytes - 1)] : text[(seed >> 8) % length];
        }
        ink_reset(w.state);
        if (add_text(w.state, "m", text, length) != INK_DONE) continue;
        loaded++;
        EXPECT(ink_merge(w.state), INK_DONE);
        char *out = written(w.state, mod_named(w.state, "m"));
        ink_reset(again.state);
        EXPECT(add_raw(again.state, "m", out), INK_DONE);
        free(out);
    }
    CHECK(loaded > 100);
    free(text);
    close_world(&w);
    close_world(&again);
}

static void test_damaged_schemas(void)
{
    uint32_t seed = 99;
    size_t   length = strlen(SCHEMA);
    char    *text = malloc(length);
    world    w = open_sized(&SMALL, TEXT_AREA, NULL);
    for (size_t cut = 0; cut < length; cut++) EXPECT(ink_load_schema(w.state, (ink_str){ SCHEMA, cut }), INK_MALFORMED);
    for (int round = 0; round < 20000; round++) {
        memcpy(text, SCHEMA, length);
        for (int i = 0; i < 1 + round % 3; i++) {
            seed = seed * 1664525u + 1013904223u;
            size_t at = (seed >> 8) % length;
            seed = seed * 1664525u + 1013904223u;
            text[at] = text[(seed >> 8) % length];
        }
        ink_result result = ink_load_schema(w.state, (ink_str){ text, length });
        CHECK((problem_count(w.state) == 1) == (result != INK_DONE));
        if (result == INK_DONE) add_raw(w.state, "m", FULL_MOD), ink_merge(w.state);
        ink_reset(w.state);
    }
    free(text);
    close_world(&w);
}

/* ---- file rules ---- */

static void test_file_rules(void)
{
#define NPC "\"kind\": \"npc\", \"id\": \"dave\""
    EXPECT(load_records("{\"verb\": \"define\", " NPC "}"), INK_DONE);
    EXPECT(load_records("{\"level\": 3, \"id\": \"dave\", \"kind\": \"npc\", \"verb\": \"define\"}"), INK_DONE);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"level\": 3}"), INK_DONE);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"clear\": [\"level\"]}"), INK_DONE);
    EXPECT(load_records("{\"verb\": \"delete\", " NPC "}"), INK_DONE);

    EXPECT(load_records("{\"verb\": \"replace\", " NPC "}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": 1, " NPC "}"), INK_MALFORMED);
    EXPECT(load_records("{" NPC "}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"define\", \"id\": \"dave\"}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"define\", \"kind\": \"npc\"}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC "}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"clear\": []}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"clear\": [1]}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"clear\": \"level\"}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"clear\": [\"level\", \"level\"]}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"level\": 3, \"clear\": [\"level\"]}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"define\", " NPC ", \"clear\": [\"level\"]}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"delete\", " NPC ", \"level\": 3}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"delete\", " NPC ", \"clear\": [\"level\"]}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"delete\", " NPC ", \"clear\": []}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"define\", " NPC "}, {\"verb\": \"patch\", " NPC ", \"level\": 1}"), INK_MALFORMED);
    EXPECT(load_records("{\"verb\": \"define\", " NPC "}, {\"verb\": \"define\", \"kind\": \"variable\", \"id\": \"dave\"}"),
           INK_DONE);
    EXPECT(load_records("{\"verb\": \"define\", \"kind\": \"ghost\", \"id\": \"x\"}"), INK_MISMATCH);
    EXPECT(load_records("{\"verb\": \"define\", \"kind\": \"condition\", \"id\": \"x\"}"), INK_MISMATCH);
    EXPECT(load_records("{\"verb\": \"patch\", " NPC ", \"clear\": [\"ghost\"]}"), INK_MISMATCH);
#undef NPC
}

static void test_ids(void)
{
    char id[200], record[300], longest[129];
    memset(longest, 'a', 128);
    longest[128] = '\0';
    const char *good[] = { "a", "0", "a/b", "a.b/c-d_e", "..a", "a..", ".../x", ".a", longest };
    const char *bad[] = { "", ".", "..", "/a", "a/", "a//b", "./a", "../a", "a/..", "a/./b", "a/../b", "/", "A", "a b",
                          "a\\\\b", "\xC3\xA9", "a:b", "a\\u0001" };
    for (size_t i = 0; i < sizeof good / sizeof *good; i++) {
        snprintf(record, sizeof record, "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"%s\"}", good[i]);
        if (!CHECK(load_records(record) == INK_DONE)) printf("  id: %s\n", good[i]);
    }
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
        snprintf(record, sizeof record, "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"%s\"}", bad[i]);
        if (!CHECK(load_records(record) == INK_MALFORMED)) printf("  id: %s\n", bad[i]);
    }
    snprintf(id, sizeof id, "%sa", longest);
    snprintf(record, sizeof record, "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"%s\"}", id);
    EXPECT(load_records(record), INK_MALFORMED);
}

static void test_field_types(void)
{
    static const struct {
        const char *field;
        ink_result  result;
    } cases[] = {
        { "\"name\": \"\"", INK_DONE },           { "\"name\": 1", INK_MISMATCH },
        { "\"level\": 1", INK_DONE },             { "\"level\": 100", INK_DONE },
        { "\"level\": 0", INK_MISMATCH },         { "\"level\": 101", INK_MISMATCH },
        { "\"level\": 1.0", INK_MISMATCH },       { "\"level\": \"1\"", INK_MISMATCH },
        { "\"speed\": 1", INK_DONE },             { "\"speed\": 1.5", INK_DONE },
        { "\"speed\": -0.1", INK_MISMATCH },      { "\"speed\": 1.1e9", INK_MISMATCH },
        { "\"speed\": true", INK_MISMATCH },      { "\"alive\": true", INK_DONE },
        { "\"alive\": 1", INK_MISMATCH },         { "\"voice\": \"a/b\"", INK_DONE },
        { "\"voice\": \"A\"", INK_MISMATCH },     { "\"mood\": \"angry\"", INK_DONE },
        { "\"mood\": \"sad\"", INK_MISMATCH },    { "\"tags\": []", INK_DONE },
        { "\"tags\": \"a\"", INK_MISMATCH },      { "\"tags\": [\"a\", 1]", INK_MISMATCH },
        { "\"friend\": \"../x\"", INK_MISMATCH }, { "\"friend\": [\"a\"]", INK_MISMATCH },
        { "\"ghost\": 1", INK_MISMATCH },         { "\"name\": {}", INK_MISMATCH },
    };
    char record[256];
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        snprintf(record, sizeof record, "{\"verb\": \"patch\", \"kind\": \"npc\", \"id\": \"x\", %s}", cases[i].field);
        if (!CHECK(load_records(record) == cases[i].result)) printf("  field: %s\n", cases[i].field);
    }
#define TOPIC "{\"verb\": \"patch\", \"kind\": \"topic\", \"id\": \"x\", "
    EXPECT(load_records(TOPIC "\"gate\": {}}"), INK_DONE);
    EXPECT(load_records(TOPIC "\"gate\": []}"), INK_MISMATCH);
    EXPECT(load_records(TOPIC "\"gate\": {\"ghost\": 1}}"), INK_MISMATCH);
    EXPECT(load_records(TOPIC "\"gate\": {\"id\": 1}}"), INK_MISMATCH);
    EXPECT(load_records(TOPIC "\"conditions\": [{\"value\": \"x\"}]}"), INK_MISMATCH);
    EXPECT(load_records(TOPIC "\"conditions\": {\"value\": 1}}"), INK_MISMATCH);
#undef TOPIC
}

static void test_load_problem_names_the_place(void)
{
    world w = open_world();
    EXPECT(add(w.state, "good", "", ""), INK_DONE);
    EXPECT(add_raw(w.state, "bad",
                   "{\"masters\": [],\n\"records\": [\n{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"a\"},\n"
                   "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"dave\",\n\"level\": 0}]}"),
           INK_MISMATCH);
    const ink_problem *problem = NULL;
    EXPECT(ink_problem_at(w.state, 0, &problem), INK_DONE);
    CHECK(problem->line == 5 && same(problem->kind, "npc") && same(problem->id, "dave"));
    CHECK(same(ink_mod_name(problem->mod), "bad") && strstr(problem->message.data, "level"));

    /* A failed load leaves nothing behind but the problem. */
    EXPECT(add(w.state, "bad", "", "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"dave\", \"name\": \"\\u20ac\\uD83D\\uDE00\"}"), INK_DONE);
    CHECK(same(problem->id, "dave") && same(ink_mod_name(problem->mod), "bad"));
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(problem_count(w.state) == 1 && !find(w.state, "npc", "a"));
    CHECK(field_is(find(w.state, "npc", "dave"), "name", "\xE2\x82\xAC\xF0\x9F\x98\x80"));

    /* A problem from a load after the merge outlives the next merge; merge problems are found again. */
    EXPECT(add(w.state, "late", "", DELETE("npc", "nobody")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    EXPECT(add_raw(w.state, "worse", "{"), INK_MALFORMED);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(problem_count(w.state) == 3 && has_problem(w.state, "worse", NULL, "ends too early") && has_problem(w.state, "late", "nobody", NULL));

    /* A long id is cut in the message, but never inside a character. */
    char id[202] = "a";
    for (int i = 0; i < 100; i++) memcpy(id + 1 + 2 * i, "\xC3\xA9", 3);
    char record[300];
    snprintf(record, sizeof record, "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"%s\"}", id);
    EXPECT(add(w.state, "long", "", record), INK_MALFORMED);
    EXPECT(ink_problem_at(w.state, 3, &problem), INK_DONE);
    CHECK(same(ink_mod_name(problem->mod), "long"));
    EXPECT(ink_new_mod(w.state, problem->message, NULL), INK_DONE); /* it takes only valid UTF-8 */

    EXPECT(add(w.state, "good", "", ""), INK_REFUSED);
    EXPECT(add(w.state, "", "", ""), INK_MALFORMED);
    EXPECT(add(w.state, "\xFF", "", ""), INK_MALFORMED);
    close_world(&w);
}

/* ---- schema ---- */

static ink_result load_schema(const char *structs, const char *kinds, const char *rest)
{
    char  text[4096];
    world w = open_sized(&SMALL, TEXT_AREA, NULL);
    snprintf(text, sizeof text, "{\"structs\": [%s], \"kinds\": [%s]%s}", structs, kinds, rest);
    ink_result result = ink_load_schema(w.state, S(text));
    CHECK(problem_count(w.state) == (result != INK_DONE));
    close_world(&w);
    return result;
}

static ink_result load_field(const char *field)
{
    char kinds[1024];
    snprintf(kinds, sizeof kinds, "{\"name\": \"thing\", \"fields\": [{%s}]}", field);
    return load_schema("{\"name\": \"pair\", \"fields\": []}", kinds, "");
}

static void test_schema(void)
{
    static const struct {
        const char *field;
        ink_result  result;
    } fields[] = {
        { "\"name\": \"x\", \"type\": \"text\"", INK_DONE },
        { "\"name\": \"x\", \"type\": \"pair\", \"many\": true, \"required\": false", INK_DONE },
        { "\"name\": \"x\", \"type\": \"ghost\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"thing\"", INK_MISMATCH },
        { "\"name\": \"verb\", \"type\": \"text\"", INK_MISMATCH },
        { "\"name\": \"kind\", \"type\": \"text\"", INK_MISMATCH },
        { "\"name\": \"id\", \"type\": \"text\"", INK_MISMATCH },
        { "\"name\": \"clear\", \"type\": \"text\"", INK_MISMATCH },
        { "\"name\": \"after\", \"type\": \"text\"", INK_DONE },
        { "\"name\": \"\", \"type\": \"text\"", INK_MALFORMED },
        { "\"name\": \"Big\", \"type\": \"text\"", INK_MALFORMED },
        { "\"name\": \"a-b\", \"type\": \"text\"", INK_MALFORMED },
        { "\"name\": \"x\"", INK_MALFORMED },
        { "\"type\": \"text\"", INK_MALFORMED },
        { "\"name\": \"x\", \"type\": \"text\", \"extra\": 1", INK_MALFORMED },
        { "\"name\": \"x\", \"type\": \"text\", \"many\": 1", INK_MALFORMED },
        { "\"name\": \"x\", \"type\": \"text\", \"low\": 1", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"text\", \"choices\": [\"a\"]", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"text\", \"kind\": \"thing\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"integer\", \"low\": 1, \"high\": 1", INK_DONE },
        { "\"name\": \"x\", \"type\": \"integer\", \"low\": 2, \"high\": 1", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"integer\", \"low\": 1.5", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"decimal\", \"low\": \"a\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"decimal\", \"high\": 1", INK_DONE },
        { "\"name\": \"x\", \"type\": \"choice\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"choice\", \"choices\": []", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"choice\", \"choices\": [\"a\", \"a\"]", INK_MALFORMED },
        { "\"name\": \"x\", \"type\": \"choice\", \"choices\": [1]", INK_MALFORMED },
        { "\"name\": \"x\", \"type\": \"reference\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"reference\", \"kind\": \"ghost\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"reference\", \"kind\": \"pair\"", INK_MISMATCH },
        { "\"name\": \"x\", \"type\": \"reference\", \"kind\": \"thing\"", INK_DONE },
    };
    for (size_t i = 0; i < sizeof fields / sizeof *fields; i++)
        if (!CHECK(load_field(fields[i].field) == fields[i].result)) printf("  field: %s\n", fields[i].field);

#define TEXT(name) "{\"name\": \"" name "\", \"type\": \"text\"}"
#define KIND(name, rest) "{\"name\": \"" name "\"" rest "}"
    EXPECT(load_schema("", KIND("a", ", \"fields\": [" TEXT("x") ", " TEXT("x") "]"), ""), INK_MALFORMED);
    EXPECT(load_schema("", KIND("a", ", \"fields\": []") ", " KIND("a", ", \"fields\": []"), ""), INK_MALFORMED);
    EXPECT(load_schema("", KIND("a", ""), ""), INK_MALFORMED);
    EXPECT(load_schema("", KIND("A", ", \"fields\": []"), ""), INK_MALFORMED);
    EXPECT(load_schema(KIND("text", ", \"fields\": []"), "", ""), INK_MISMATCH);
    EXPECT(load_schema(KIND("s", ", \"parent\": \"a\", \"fields\": []"), "", ""), INK_MALFORMED);

    /* parents and order */
#define PARENT KIND("p", ", \"fields\": []") ", "
    EXPECT(load_schema("", PARENT KIND("a", ", \"parent\": \"p\", \"ordered\": true, \"fields\": [" TEXT("x") "]"), ""), INK_DONE);
    EXPECT(load_schema("", KIND("a", ", \"parent\": \"ghost\", \"fields\": []"), ""), INK_MISMATCH);
    EXPECT(load_schema("", KIND("a", ", \"ordered\": true, \"fields\": []"), ""), INK_MISMATCH);
    EXPECT(load_schema("", PARENT KIND("a", ", \"parent\": \"p\", \"fields\": [" TEXT("p") "]"), ""), INK_MALFORMED);
    EXPECT(load_schema("", PARENT KIND("a", ", \"parent\": \"p\", \"ordered\": true, \"fields\": [" TEXT("after") "]"), ""),
           INK_MISMATCH);

    /* struct cycles; a later struct is fine */
#define HOLDS(name, type) "{\"name\": \"" name "\", \"fields\": [{\"name\": \"x\", \"type\": \"" type "\", \"many\": true}]}"
    EXPECT(load_schema(HOLDS("a", "b") ", " HOLDS("b", "text"), "", ""), INK_DONE);
    EXPECT(load_schema(HOLDS("a", "a"), "", ""), INK_MISMATCH);
    EXPECT(load_schema(HOLDS("a", "b") ", " HOLDS("b", "c") ", " HOLDS("c", "a"), "", ""), INK_MISMATCH);

    /* renamed and retired */
#define THING KIND("a", ", \"fields\": [" TEXT("x") ", " TEXT("y") "]")
#define RENAME(kind, from, to) "{\"kind\": \"" kind "\", \"from\": \"" from "\", \"to\": \"" to "\"}"
#define RETIRE(kind, field) "{\"kind\": \"" kind "\", \"field\": \"" field "\"}"
    EXPECT(load_schema("", THING, ", \"renamed\": [" RENAME("a", "old", "x") ", " RENAME("a", "older", "x") "]"), INK_DONE);
    EXPECT(load_schema("", THING, ", \"renamed\": [" RENAME("a", "x", "y") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"renamed\": [" RENAME("a", "old", "ghost") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"renamed\": [" RENAME("ghost", "old", "x") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"renamed\": [" RENAME("a", "old", "x") ", " RENAME("a", "old", "y") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"renamed\": [{\"kind\": \"a\"}]"), INK_MALFORMED);
    EXPECT(load_schema("", THING, ", \"retired\": [" RETIRE("a", "old") "]"), INK_DONE);
    EXPECT(load_schema("", THING, ", \"retired\": [" RETIRE("a", "x") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"retired\": [" RETIRE("ghost", "x") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"retired\": [" RETIRE("a", "verb") "]"), INK_MISMATCH);
    EXPECT(load_schema("", THING, ", \"extra\": []"), INK_MALFORMED);

    world w = open_world();
    EXPECT(add(w.state, "m", "", ""), INK_DONE);
    EXPECT(ink_load_schema(w.state, S(SCHEMA)), INK_REFUSED);
    ink_reset(w.state);
    EXPECT(add(w.state, "m", "", "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"a\"}"), INK_DONE);
    close_world(&w);
}

static void test_schema_changes(void)
{
    world w = open_world();
    EXPECT(add(w.state, "old", "",
               DAVE ", " DEFINE("topic", "t", ", \"npc\": \"dave\", \"text\": \"Hi\", \"hidden\": {\"any\": [1]}") ", "
               PATCH("topic", "u", ", \"hidden\": true") ", " PATCH("topic", "v", ", \"clear\": [\"text\", \"hidden\"]")),
           INK_DONE);
    CHECK(problem_count(w.state) == 3 && has_problem(w.state, "old", "t", "hidden"));
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(has_problem(w.state, "old", "t", "hidden"));
    CHECK(field_is(find(w.state, "topic", "t"), "say", "Hi"));
    EXPECT(ink_field(find(w.state, "topic", "t"), S("text"), NULL, NULL, NULL), INK_MISSING);

    ink_mod *mod = mod_named(w.state, "old");
    CHECK(writes(w.state, mod, "\"say\": \"Hi\"") && !writes(w.state, mod, "hidden") && !writes(w.state, mod, "\"text\""));
    CHECK(writes(w.state, mod, "\"clear\": [\"say\"]") && !writes(w.state, mod, "\"u\""));

    EXPECT(add(w.state, "both", "", PATCH("topic", "t", ", \"text\": \"a\", \"say\": \"b\"")), INK_MALFORMED);
    close_world(&w);
}

/* ---- merge ---- */

static void test_merge_table(void)
{
    world w = open_world();
    EXPECT(add(w.state, "a", "",
               DEFINE("npc", "replaced", ", \"name\": \"A\", \"level\": 1") ", " DEFINE("npc", "patched", ", \"name\": \"A\", \"level\": 1, \"tags\": [\"x\", \"y\"]") ", "
               DEFINE("npc", "gone", ", \"name\": \"A\", \"level\": 1") ", " DEFINE("npc", "back", ", \"name\": \"A\", \"level\": 1") ", "
               PATCH("npc", "nobody", ", \"level\": 1") ", " DELETE("npc", "nothing")), INK_DONE);
    EXPECT(add(w.state, "b", "",
               DEFINE("npc", "replaced", ", \"name\": \"B\"") ", " PATCH("npc", "patched", ", \"tags\": [\"z\"], \"clear\": [\"level\"]") ", "
               DELETE("npc", "gone") ", " DELETE("npc", "back")), INK_DONE);
    EXPECT(add(w.state, "c", "",
               PATCH("npc", "gone", ", \"level\": 3") ", " DEFINE("npc", "back", ", \"name\": \"C\"")), INK_DONE);
    EXPECT(add(w.state, "d", "", DELETE("npc", "gone")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);

    const ink_record *replaced = find(w.state, "npc", "replaced"), *patched = find(w.state, "npc", "patched");
    const ink_record *gone = find(w.state, "npc", "gone"), *back = find(w.state, "npc", "back");
    CHECK(field_is(replaced, "name", "B") && field_state(replaced, "level") == INK_UNSET && field_from(replaced, "level", NULL));
    CHECK(same(ink_mod_name(ink_record_source(replaced)), "b"));

    uint32_t length = 0;
    CHECK(field_is(patched, "name", "A") && field_from(patched, "name", "a"));
    CHECK(field_state(patched, "level") == INK_CLEARED && field_from(patched, "level", "b") && !field_value(patched, "level"));
    EXPECT(ink_list_length(field_value(patched, "tags"), &length), INK_DONE);
    CHECK(length == 1 && field_from(patched, "tags", "b"));
    CHECK(same(ink_mod_name(ink_record_source(patched)), "a"));

    CHECK(ink_record_status(gone) == INK_DELETED && same(ink_mod_name(ink_record_source(gone)), "b"));
    CHECK(field_state(gone, "level") == INK_UNSET);
    CHECK(ink_record_status(back) == INK_PRESENT && field_is(back, "name", "C") && field_state(back, "level") == INK_UNSET);

    CHECK(!find(w.state, "npc", "nobody") && !find(w.state, "npc", "nothing"));
    CHECK(has_problem(w.state, "a", "nobody", "patch of a missing") && has_problem(w.state, "a", "nothing", "delete of a missing"));
    CHECK(has_problem(w.state, "c", "gone", "patch of a deleted") && has_problem(w.state, "d", "gone", "delete of a deleted"));
    CHECK(problem_count(w.state) == 4);

    /* Records come in first-defined order. A new merge starts from nothing. */
    for (int round = 0; round < 3; round++) {
        static const char *const ids[] = { "replaced", "patched", "gone", "back" };
        uint32_t count = 0;
        EXPECT(ink_record_count(w.state, S("npc"), &count), INK_DONE);
        CHECK(count == 4 && problem_count(w.state) == 4);
        for (uint32_t i = 0; i < 4; i++) {
            const ink_record *record = NULL;
            EXPECT(ink_record_at(w.state, S("npc"), i, &record), INK_DONE);
            CHECK(same(ink_record_id(record), ids[i]) && same(ink_record_kind(record), "npc"));
        }
        EXPECT(ink_merge(w.state), INK_DONE);
    }
    close_world(&w);
}

static void test_history(void)
{
    world w = open_world();
    EXPECT(add(w.state, "a", "", DEFINE("npc", "x", ", \"name\": \"A\", \"level\": 1")), INK_DONE);
    EXPECT(add(w.state, "b", "", PATCH("npc", "x", ", \"level\": 2")), INK_DONE);
    EXPECT(add(w.state, "c", "", PATCH("npc", "x", ", \"clear\": [\"level\"]")), INK_DONE);
    EXPECT(add(w.state, "d", "", PATCH("npc", "x", ", \"level\": 4")), INK_DONE);
    EXPECT(add(w.state, "e", "", DEFINE("npc", "x", ", \"name\": \"E\"")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    static const struct {
        const char     *mod;
        ink_verb        verb;
        ink_field_state state;
        int64_t         level;
    } steps[] = { { "a", INK_DEFINE, INK_SET, 1 }, { "b", INK_PATCH, INK_SET, 2 }, { "c", INK_PATCH, INK_CLEARED, 0 },
                  { "d", INK_PATCH, INK_SET, 4 }, { "e", INK_DEFINE, INK_UNSET, 0 } };
    const ink_record *record = find(w.state, "npc", "x");
    uint32_t          count = 0;
    ink_step          step;
    EXPECT(ink_history_count(record, S("level"), &count), INK_DONE);
    CHECK(count == 5);
    for (uint32_t i = 0; i < 5; i++) {
        int64_t level = 0;
        EXPECT(ink_history_at(record, S("level"), i, &step), INK_DONE);
        CHECK(same(ink_mod_name(step.mod), steps[i].mod) && step.verb == steps[i].verb && step.state == steps[i].state);
        CHECK((step.value != NULL) == (step.state == INK_SET));
        if (step.value) ink_integer(step.value, &level);
        CHECK(level == steps[i].level);
    }
    EXPECT(ink_history_at(record, S("level"), 5, &step), INK_MISSING);
    EXPECT(ink_history_count(record, S("name"), &count), INK_DONE);
    CHECK(count == 2);
    EXPECT(ink_history_count(record, S("mood"), &count), INK_DONE);
    CHECK(count == 0);
    EXPECT(ink_history_count(record, S("ghost"), &count), INK_MISSING);
    close_world(&w);
}

static uint32_t conflicts(ink_state *state)
{
    uint32_t count = 99;
    EXPECT(ink_merge(state), INK_DONE);
    EXPECT(ink_conflict_count(state, &count), INK_DONE);
    return count;
}

static void test_conflicts(void)
{
    world w = open_world();
    EXPECT(add(w.state, "a", "", DEFINE("npc", "x", ", \"name\": \"A\", \"level\": 1") ", " DAVE), INK_DONE);
    EXPECT(add(w.state, "b", "", PATCH("npc", "x", ", \"level\": 2, \"speed\": 1, \"tags\": [\"t\"]")), INK_DONE);
    CHECK(conflicts(w.state) == 0); /* the define does not count */
    EXPECT(add(w.state, "c", "", PATCH("npc", "x", ", \"name\": \"C\", \"speed\": 1.0, \"tags\": [\"t\"]")), INK_DONE);
    CHECK(conflicts(w.state) == 0); /* the same values */
    EXPECT(add(w.state, "d", "", PATCH("npc", "x", ", \"level\": 3, \"tags\": [\"t\", \"u\"]")), INK_DONE);
    CHECK(conflicts(w.state) == 2);
    ink_conflict conflict;
    EXPECT(ink_conflict_at(w.state, 0, &conflict), INK_DONE);
    CHECK(same(conflict.field, "level") && same(ink_record_id(conflict.record), "x"));
    EXPECT(ink_conflict_at(w.state, 1, &conflict), INK_DONE);
    CHECK(same(conflict.field, "tags"));
    EXPECT(ink_conflict_at(w.state, 2, &conflict), INK_MISSING);
    EXPECT(add(w.state, "e", "", DELETE("npc", "x")), INK_DONE);
    CHECK(conflicts(w.state) == 0);
    close_world(&w);

    /* Structs compare by value, in any key order; a clear is not a value. */
    w = open_world();
#define GATE(test) "\"gate\": {\"tests\": [{" test "}]}"
    EXPECT(add(w.state, "a", "", DAVE ", " DEFINE("variable", "v", "") ", " DEFINE("topic", "t", ", \"npc\": \"dave\"")), INK_DONE);
    EXPECT(add(w.state, "b", "", PATCH("topic", "t", ", " GATE("\"variable\": \"v\", \"value\": 1")) ", " PATCH("npc", "dave", ", \"alive\": true, \"level\": 2")), INK_DONE);
    EXPECT(add(w.state, "c", "", PATCH("topic", "t", ", " GATE("\"value\": 1, \"variable\": \"v\"")) ", " PATCH("npc", "dave", ", \"alive\": true, \"clear\": [\"level\"]")), INK_DONE);
    CHECK(conflicts(w.state) == 0);
    EXPECT(add(w.state, "d", "", PATCH("topic", "t", ", " GATE("\"variable\": \"v\"")) ", " PATCH("npc", "dave", ", \"alive\": false")), INK_DONE);
    CHECK(conflicts(w.state) == 2);
    close_world(&w);
}

static void test_validation(void)
{
    world w = open_world();
    EXPECT(add(w.state, "m", "",
               DAVE ", " DEFINE("npc", "dead", ", \"name\": \"X\"") ", " DEFINE("npc", "eve", ", \"name\": \"E\"") ", "
               DEFINE("npc", "nameless", "") ", "
               DEFINE("npc", "f1", ", \"name\": \"F\", \"friend\": \"ghost\"") ", "
               DEFINE("npc", "f2", ", \"name\": \"F\", \"friend\": \"dead\"") ", "
               DEFINE("npc", "f3", ", \"name\": \"F\", \"friend\": \"t1\"") ", "
               DEFINE("topic", "t1", ", \"npc\": \"dave\"") ", "
               DEFINE("topic", "orphan", "") ", " DEFINE("topic", "lost", ", \"npc\": \"ghost\"") ", "
               DEFINE("topic", "late", ", \"npc\": \"dead\"") ", "
               DEFINE("topic", "far", ", \"npc\": \"eve\", \"after\": \"t1\"") ", "
               DEFINE("topic", "bare", ", \"npc\": \"dave\", \"conditions\": [{\"value\": 1}]") ", "
               DEFINE("topic", "deep", ", \"npc\": \"dave\", \"gate\": {\"tests\": [{\"variable\": \"ghost\"}]}")), INK_DONE);
    EXPECT(add(w.state, "n", "\"m\"", "\n" DELETE("npc", "dead") ",\n" PATCH("npc", "eve", ",\n\"clear\": [\"name\"]")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(has_problem(w.state, "m", "nameless", "required field 'name'"));
    CHECK(has_problem(w.state, "n", "eve", "required field 'name'"));
    CHECK(has_problem(w.state, "m", "f1", "missing record 'ghost'"));
    CHECK(has_problem(w.state, "m", "f2", "deleted record 'dead'"));
    CHECK(has_problem(w.state, "m", "f3", "is a topic and not a npc"));
    CHECK(has_problem(w.state, "m", "orphan", "required field 'npc'"));
    CHECK(has_problem(w.state, "m", "lost", "missing parent 'ghost'"));
    CHECK(has_problem(w.state, "m", "late", "deleted parent 'dead'"));
    CHECK(has_problem(w.state, "m", "far", "different parent"));
    CHECK(has_problem(w.state, "m", "bare", "required field 'conditions.variable'"));
    CHECK(has_problem(w.state, "m", "deep", "missing record 'ghost'"));
    CHECK(problem_count(w.state) == 11);

    const ink_problem *problem;
    for (uint32_t i = 0; i < problem_count(w.state); i++) {
        EXPECT(ink_problem_at(w.state, i, &problem), INK_DONE);
        if (same(problem->id, "eve")) CHECK(problem->line == 3);
        CHECK(problem->line > 0 && problem->kind.len > 0);
    }
    close_world(&w);
}

static bool children_are(ink_state *state, const char *parent, const char *wanted)
{
    char              got[512] = "";
    uint32_t          count = 0;
    const ink_record *record = find(state, "npc", parent), *child = NULL;
    EXPECT(ink_child_count(record, S("topic"), &count), INK_DONE);
    for (uint32_t i = 0; i < count; i++) {
        EXPECT(ink_child_at(record, S("topic"), i, &child), INK_DONE);
        ink_str id = ink_record_id(child);
        snprintf(got + strlen(got), sizeof got - strlen(got), "%s%.*s", i ? " " : "", (int)id.len, id.data);
    }
    EXPECT(ink_child_at(record, S("topic"), count, &child), INK_MISSING);
    if (strcmp(got, wanted) == 0) return true;
    printf("  children: %s\n", got);
    return false;
}

static void test_child_order(void)
{
#define CHILD(id, after) DEFINE("topic", id, ", \"npc\": \"dave\", \"after\": \"" after "\"")
#define FIRST(id) DEFINE("topic", id, ", \"npc\": \"dave\"")
    world w = open_world();
    EXPECT(add(w.state, "a", "", DAVE ", " DEFINE("npc", "eve", ", \"name\": \"E\"") ", " CHILD("c", "b") ", " CHILD("b", "a") ", " FIRST("a")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(children_are(w.state, "dave", "a b c") && children_are(w.state, "eve", ""));

    /* No `after` goes first; the same `after` keeps load order, then file order. */
    EXPECT(add(w.state, "b", "", CHILD("b2", "a") ", " CHILD("b3", "a") ", " FIRST("a2")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(children_are(w.state, "dave", "a a2 b b2 b3 c") && problem_count(w.state) == 0);
    EXPECT(ink_move(w.state, mod_named(w.state, "b"), 0), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(children_are(w.state, "dave", "a2 a b2 b3 b c"));

    /* A deleted child is not listed, and an `after` that points at it is ignored. */
    EXPECT(add(w.state, "c", "", DELETE("topic", "b")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(children_are(w.state, "dave", "a2 c a b2 b3") && has_problem(w.state, "a", "c", "deleted record 'b'"));
    close_world(&w);

    w = open_world();
    EXPECT(add(w.state, "m", "", DAVE ", " CHILD("x", "z") ", " CHILD("y", "x") ", " CHILD("z", "y") ", " CHILD("tail", "y") ", " CHILD("self", "self") ", " FIRST("root")),
           INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(children_are(w.state, "dave", "x y z self root tail"));
    CHECK(problem_count(w.state) == 2 && has_problem(w.state, "m", "x", "cycle") && has_problem(w.state, "m", "self", "cycle"));

    uint32_t count;
    EXPECT(ink_child_count(find(w.state, "npc", "dave"), S("variable"), &count), INK_MISSING);
    EXPECT(ink_child_count(find(w.state, "topic", "x"), S("topic"), &count), INK_MISSING);
    close_world(&w);
}

static void test_referrers(void)
{
    world w = open_world();
    EXPECT(add(w.state, "m", "",
               DEFINE("variable", "v", "") ", " DAVE ", " DEFINE("npc", "eve", ", \"name\": \"E\", \"friend\": \"dave\"") ", "
               DEFINE("topic", "t", ", \"npc\": \"dave\", \"conditions\": [{\"variable\": \"v\"}, {\"variable\": \"w\"}, {\"variable\": \"v\"}],"
                                    " \"gate\": {\"tests\": [{\"variable\": \"v\"}]}") ", "
               DEFINE("topic", "dropped", ", \"npc\": \"dave\", \"conditions\": [{\"variable\": \"v\"}]") ", " DEFINE("variable", "w", "")), INK_DONE);
    EXPECT(add(w.state, "n", "", DELETE("topic", "dropped") ", " DELETE("variable", "w")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);

    uint32_t     count = 0;
    ink_referrer referrer;
    const ink_record *v = find(w.state, "variable", "v"), *t = find(w.state, "topic", "t"), *dave = find(w.state, "npc", "dave");
    EXPECT(ink_referrer_count(w.state, v, &count), INK_DONE);
    CHECK(count == 2);
    EXPECT(ink_referrer_at(w.state, v, 0, &referrer), INK_DONE);
    CHECK(referrer.record == t && same(referrer.field, "conditions"));
    EXPECT(ink_referrer_at(w.state, v, 1, &referrer), INK_DONE);
    CHECK(referrer.record == t && same(referrer.field, "gate"));
    EXPECT(ink_referrer_at(w.state, v, 2, &referrer), INK_MISSING);
    EXPECT(ink_referrer_count(w.state, dave, &count), INK_DONE);
    CHECK(count == 2);
    EXPECT(ink_referrer_count(w.state, find(w.state, "variable", "w"), &count), INK_DONE);
    CHECK(count == 1); /* a deleted record still shows who needs it */
    EXPECT(ink_referrer_count(w.state, t, &count), INK_DONE);
    CHECK(count == 0);
    close_world(&w);
}

static void test_values(void)
{
    world w = open_world();
    EXPECT(add_raw(w.state, "m", FULL_MOD), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    const ink_record *dave = find(w.state, "npc", "dave"), *hi = find(w.state, "topic", "dave/hi");
    const ink_value  *item = NULL, *inner = NULL;
    int64_t integer = 0;
    double  decimal = 0;
    bool    truth = true;
    ink_str text;
    CHECK(field_is(dave, "name", "D\xC3\xA1ve \"x\""));
    EXPECT(ink_integer(field_value(dave, "level"), &integer), INK_DONE);
    EXPECT(ink_decimal(field_value(dave, "speed"), &decimal), INK_DONE);
    EXPECT(ink_boolean(field_value(dave, "alive"), &truth), INK_DONE);
    CHECK(integer == 5 && decimal == 1.25 && !truth);
    EXPECT(ink_list_item(field_value(dave, "tags"), 1, &item), INK_DONE);
    EXPECT(ink_text(item, &text), INK_DONE);
    CHECK(same(text, "b"));
    EXPECT(ink_list_item(field_value(dave, "tags"), 2, &item), INK_MISSING);

    EXPECT(ink_list_item(field_value(hi, "conditions"), 0, &item), INK_DONE);
    CHECK(ink_value_type(item) == INK_STRUCT && ink_value_type(field_value(hi, "conditions")) == INK_LIST);
    EXPECT(ink_struct_field(item, S("value"), &inner), INK_DONE);
    EXPECT(ink_integer(inner, &integer), INK_DONE);
    CHECK(integer == 1);
    EXPECT(ink_struct_field(item, S("ghost"), &inner), INK_MISSING);

    EXPECT(ink_integer(field_value(dave, "name"), &integer), INK_MISMATCH);
    EXPECT(ink_text(field_value(dave, "level"), &text), INK_MISMATCH);
    EXPECT(ink_decimal(field_value(dave, "level"), &decimal), INK_MISMATCH);
    EXPECT(ink_boolean(field_value(dave, "level"), &truth), INK_MISMATCH);
    EXPECT(ink_list_item(field_value(dave, "level"), 0, &item), INK_MISMATCH);
    EXPECT(ink_struct_field(field_value(dave, "level"), S("x"), &item), INK_MISMATCH);
    close_world(&w);
}

/* ---- load order ---- */

static bool order_is(ink_state *state, const char *wanted)
{
    char     got[64] = "";
    uint32_t count = 0;
    ink_mod_count(state, &count);
    for (uint32_t i = 0; i < count; i++) {
        ink_mod *mod = NULL;
        ink_mod_at(state, i, &mod);
        snprintf(got + strlen(got), sizeof got - strlen(got), "%.*s", (int)ink_mod_name(mod).len, ink_mod_name(mod).data);
    }
    if (strcmp(got, wanted) == 0) return true;
    printf("  order: %s\n", got);
    return false;
}

static void test_load_order(void)
{
    world w = open_world();
    EXPECT(ink_sort(w.state), INK_DONE);
    EXPECT(add(w.state, "z", "", ""), INK_DONE);
    EXPECT(add(w.state, "d", "\"b\", \"c\"", ""), INK_DONE);
    EXPECT(add(w.state, "y", "", ""), INK_DONE);
    EXPECT(add(w.state, "c", "\"a\"", ""), INK_DONE);
    EXPECT(add(w.state, "b", "\"a\"", ""), INK_DONE);
    EXPECT(add(w.state, "a", "", ""), INK_DONE);
    EXPECT(ink_merge(w.state), INK_ORDER);
    CHECK(has_problem(w.state, "d", NULL, "'b' must load earlier"));
    EXPECT(ink_sort(w.state), INK_DONE);
    CHECK(order_is(w.state, "zyacbd") && problem_count(w.state) == 0);
    EXPECT(ink_merge(w.state), INK_DONE);
    EXPECT(ink_sort(w.state), INK_DONE);
    CHECK(order_is(w.state, "zyacbd"));

    EXPECT(ink_move(w.state, mod_named(w.state, "z"), 5), INK_DONE);
    CHECK(order_is(w.state, "yacbdz"));
    EXPECT(ink_move(w.state, mod_named(w.state, "a"), 6), INK_MISSING);
    EXPECT(ink_move(w.state, mod_named(w.state, "a"), 5), INK_DONE);
    EXPECT(ink_merge(w.state), INK_ORDER);

    EXPECT(add(w.state, "e", "\"ghost\"", ""), INK_DONE);
    EXPECT(ink_sort(w.state), INK_ORDER);
    CHECK(order_is(w.state, "ycbdzae") && has_problem(w.state, "e", NULL, "'ghost' is missing"));
    EXPECT(ink_merge(w.state), INK_ORDER);

    ink_str names[] = { INK_STR("y"), INK_STR("d") };
    EXPECT(ink_set_masters(w.state, mod_named(w.state, "e"), names, 2), INK_DONE);
    EXPECT(ink_set_masters(w.state, mod_named(w.state, "a"), names + 1, 1), INK_DONE);
    EXPECT(ink_sort(w.state), INK_ORDER);
    CHECK(order_is(w.state, "ycbdzae") && problem_count(w.state) == 1 && has_problem(w.state, NULL, NULL, "cycle"));
    CHECK(!has_problem(w.state, "e", NULL, NULL)); /* e needs the cycle but is not in it */

    EXPECT(ink_set_masters(w.state, mod_named(w.state, "a"), NULL, 0), INK_DONE);
    EXPECT(ink_sort(w.state), INK_DONE);
    uint32_t count = 0;
    ink_str  name;
    EXPECT(ink_master_count(mod_named(w.state, "e"), &count), INK_DONE);
    EXPECT(ink_master_at(mod_named(w.state, "e"), 1, &name), INK_DONE);
    CHECK(count == 2 && same(name, "d"));
    EXPECT(ink_master_at(mod_named(w.state, "e"), 2, &name), INK_MISSING);

    ink_str self = INK_STR("a");
    EXPECT(ink_set_masters(w.state, mod_named(w.state, "a"), &self, 1), INK_DONE);
    EXPECT(ink_sort(w.state), INK_ORDER);
    close_world(&w);
}

/* ---- editing ---- */

/* The mod written out must load again without a problem and say the same. */
static void check_reload(ink_state *state, const ink_mod *mod, int line)
{
    world w = open_world();
    char *text = written(state, mod);
    check(add_raw(w.state, "again", text) == INK_DONE && problem_count(w.state) == 0, "an edited mod loads again", line);
    char *again = written(w.state, mod_named(w.state, "again"));
    check(strcmp(text, again) == 0, "a written mod is stable", line);
    free(text);
    free(again);
    close_world(&w);
}
#define RELOAD(state, mod) check_reload(state, mod, __LINE__)

static int verb_of(const ink_mod *mod, const char *id)
{
    ink_verb verb;
    return ink_entry(mod, S("npc"), S(id), &verb) == INK_DONE ? (int)verb : -1;
}

static bool lists(const ink_mod *mod, const char *id, const char *field)
{
    bool present = false;
    EXPECT(ink_entry_has_field(mod, S("npc"), S(id), S(field), &present), INK_DONE);
    return present;
}

/* A base with four records, and a mod with a define, a patch, a delete and no entry for them. */
static world open_edit(ink_mod **mod)
{
    world w = open_world();
#define BASE(id) DEFINE("npc", id, ", \"name\": \"Base\", \"level\": 1, \"tags\": [\"a\"]")
    EXPECT(add(w.state, "base", "", BASE("none") ", " BASE("def") ", " BASE("pat") ", " BASE("del")), INK_DONE);
    EXPECT(add(w.state, "mine", "\"base\"",
               DEFINE("npc", "def", ", \"name\": \"Mine\", \"level\": 2") ", " PATCH("npc", "pat", ", \"level\": 2, \"clear\": [\"tags\"]") ", " DELETE("npc", "del")),
           INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    *mod = mod_named(w.state, "mine");
    return w;
}

static void test_edit_set_and_clear(void)
{
    ink_mod *mod;
    world    w = open_edit(&mod);
    ink_str  npc = INK_STR("npc"), level = INK_STR("level"), tags = INK_STR("tags");

    EXPECT(ink_set(w.state, mod, npc, S("none"), level, S("7")), INK_DONE);
    CHECK(verb_of(mod, "none") == INK_PATCH && lists(mod, "none", "level") && !lists(mod, "none", "name"));
    EXPECT(ink_set(w.state, mod, npc, S("def"), level, S(" 7 ")), INK_DONE);
    EXPECT(ink_set(w.state, mod, npc, S("def"), tags, S("[\"q\\n\"]")), INK_DONE);
    CHECK(verb_of(mod, "def") == INK_DEFINE);
    EXPECT(ink_set(w.state, mod, npc, S("pat"), tags, S("[]")), INK_DONE);
    CHECK(verb_of(mod, "pat") == INK_PATCH && !writes(w.state, mod, "clear"));
    EXPECT(ink_set(w.state, mod, npc, S("del"), level, S("7")), INK_REFUSED);
    RELOAD(w.state, mod);
    EXPECT(ink_merge(w.state), INK_DONE);
    int64_t number = 0;
    ink_integer(field_value(find(w.state, "npc", "none"), "level"), &number);
    CHECK(number == 7 && field_is(find(w.state, "npc", "none"), "name", "Base"));
    CHECK(field_state(find(w.state, "npc", "pat"), "tags") == INK_SET);

    char *before = written(w.state, mod);
    EXPECT(ink_set(w.state, mod, npc, S("def"), level, S("0")), INK_MISMATCH);
    EXPECT(ink_set(w.state, mod, npc, S("def"), level, S("\"7\"")), INK_MISMATCH);
    EXPECT(ink_set(w.state, mod, npc, S("def"), level, S("null")), INK_MALFORMED);
    EXPECT(ink_set(w.state, mod, npc, S("def"), level, S("")), INK_MALFORMED);
    EXPECT(ink_set(w.state, mod, npc, S("def"), level, S("7 7")), INK_MALFORMED);
    EXPECT(ink_set(w.state, mod, npc, S("def"), S("ghost"), S("7")), INK_MISSING);
    EXPECT(ink_set(w.state, mod, S("ghost"), S("def"), level, S("7")), INK_MISSING);
    EXPECT(ink_set(w.state, mod, npc, S("Bad"), level, S("7")), INK_MALFORMED);
    EXPECT(ink_set(w.state, mod, npc, S("def"), INK_STR("friend"), S("\"..\"")), INK_MISMATCH);
    char *after = written(w.state, mod);
    CHECK(strcmp(before, after) == 0 && problem_count(w.state) == 0);
    free(before);
    free(after);
    close_world(&w);

    w = open_edit(&mod);
    EXPECT(ink_clear(w.state, mod, npc, S("none"), level), INK_DONE);
    CHECK(verb_of(mod, "none") == INK_PATCH && lists(mod, "none", "level"));
    EXPECT(ink_clear(w.state, mod, npc, S("def"), level), INK_DONE);
    CHECK(verb_of(mod, "def") == INK_DEFINE && !lists(mod, "def", "level"));
    EXPECT(ink_clear(w.state, mod, npc, S("pat"), level), INK_DONE);
    CHECK(writes(w.state, mod, "\"clear\": [\"level\", \"tags\"]"));
    EXPECT(ink_clear(w.state, mod, npc, S("del"), level), INK_REFUSED);
    EXPECT(ink_clear(w.state, mod, npc, S("def"), S("ghost")), INK_MISSING);
    RELOAD(w.state, mod);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(field_state(find(w.state, "npc", "none"), "level") == INK_CLEARED);
    CHECK(field_state(find(w.state, "npc", "def"), "level") == INK_UNSET);
    close_world(&w);
}

static void test_edit_release_and_remove(void)
{
    ink_mod *mod;
    world    w = open_edit(&mod);
    ink_str  npc = INK_STR("npc"), level = INK_STR("level"), tags = INK_STR("tags");
    EXPECT(ink_release(w.state, mod, npc, S("none"), level), INK_MISSING);
    EXPECT(ink_release(w.state, mod, npc, S("def"), level), INK_REFUSED);
    EXPECT(ink_release(w.state, mod, npc, S("del"), level), INK_REFUSED);
    EXPECT(ink_release(w.state, mod, npc, S("pat"), S("name")), INK_MISSING);
    EXPECT(ink_release(w.state, mod, npc, S("pat"), level), INK_DONE);
    CHECK(verb_of(mod, "pat") == INK_PATCH);
    RELOAD(w.state, mod);
    EXPECT(ink_release(w.state, mod, npc, S("pat"), tags), INK_DONE);
    CHECK(verb_of(mod, "pat") == -1);
    RELOAD(w.state, mod);

    EXPECT(ink_remove(w.state, mod, npc, S("none")), INK_MISSING);
    EXPECT(ink_remove(w.state, mod, npc, S("del")), INK_DONE);
    EXPECT(ink_set(w.state, mod, npc, S("none"), level, S("9")), INK_DONE);
    EXPECT(ink_remove(w.state, mod, npc, S("def")), INK_DONE);
    EXPECT(ink_remove(w.state, mod, npc, S("none")), INK_DONE);
    CHECK(writes(w.state, mod, "\"records\": []"));
    EXPECT(ink_set(w.state, mod, npc, S("pat"), level, S("9")), INK_DONE);
    EXPECT(ink_remove(w.state, mod, npc, S("pat")), INK_DONE);
    RELOAD(w.state, mod);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(field_is(find(w.state, "npc", "def"), "name", "Base") && ink_record_status(find(w.state, "npc", "del")) == INK_PRESENT);
    close_world(&w);
}

static void test_edit_define_and_delete(void)
{
    ink_mod *mod;
    world    w = open_edit(&mod);
    ink_str  npc = INK_STR("npc");
    EXPECT(ink_define(w.state, mod, npc, S("none")), INK_DONE);
    CHECK(verb_of(mod, "none") == INK_DEFINE && lists(mod, "none", "name") && lists(mod, "none", "tags") && !lists(mod, "none", "mood"));
    EXPECT(ink_define(w.state, mod, npc, S("def")), INK_REFUSED);
    EXPECT(ink_define(w.state, mod, npc, S("pat")), INK_DONE);
    CHECK(verb_of(mod, "pat") == INK_DEFINE && lists(mod, "pat", "name") && lists(mod, "pat", "level") && !lists(mod, "pat", "tags"));
    EXPECT(ink_define(w.state, mod, npc, S("del")), INK_DONE);
    CHECK(verb_of(mod, "del") == INK_DEFINE && !lists(mod, "del", "name"));
    EXPECT(ink_define(w.state, mod, npc, S("new")), INK_DONE);
    CHECK(verb_of(mod, "new") == INK_DEFINE);
    EXPECT(ink_define(w.state, mod, npc, S("a//b")), INK_MALFORMED);
    /* A patch of a record that nobody defines keeps what it sets. */
    EXPECT(ink_set(w.state, mod, npc, S("alone"), S("level"), S("3")), INK_DONE);
    EXPECT(ink_clear(w.state, mod, npc, S("alone"), S("tags")), INK_DONE);
    EXPECT(ink_define(w.state, mod, npc, S("alone")), INK_DONE);
    CHECK(verb_of(mod, "alone") == INK_DEFINE && lists(mod, "alone", "level") && !lists(mod, "alone", "tags"));
    RELOAD(w.state, mod);
    EXPECT(ink_merge(w.state), INK_DONE);
    int64_t level = 0;
    ink_integer(field_value(find(w.state, "npc", "pat"), "level"), &level);
    CHECK(level == 2 && field_is(find(w.state, "npc", "pat"), "name", "Base") && field_from(find(w.state, "npc", "pat"), "name", "mine"));
    close_world(&w);

    w = open_edit(&mod);
    EXPECT(ink_delete(w.state, mod, npc, S("none")), INK_DONE);
    EXPECT(ink_delete(w.state, mod, npc, S("def")), INK_DONE);
    EXPECT(ink_delete(w.state, mod, npc, S("pat")), INK_DONE);
    EXPECT(ink_delete(w.state, mod, npc, S("del")), INK_REFUSED);
    CHECK(verb_of(mod, "none") == INK_DELETE && verb_of(mod, "def") == INK_DELETE && verb_of(mod, "pat") == INK_DELETE);
    RELOAD(w.state, mod);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(ink_record_status(find(w.state, "npc", "pat")) == INK_DELETED);
    close_world(&w);
}

static void test_edit_rename(void)
{
    world    w = open_world();
    ink_mod *mod;
    EXPECT(add(w.state, "base", "", DAVE ", " DEFINE("npc", "old", ", \"name\": \"O\"")), INK_DONE);
    EXPECT(add(w.state, "mine", "\"base\"",
               DEFINE("variable", "v", "") ", " DEFINE("npc", "eve", ", \"name\": \"E\", \"friend\": \"eve\", \"voice\": \"eve\"") ", " DEFINE("npc", "bob", ", \"name\": \"B\"") ", "
               DEFINE("topic", "t", ", \"npc\": \"eve\", \"conditions\": [{\"variable\": \"v\"}], \"gate\": {\"tests\": [{\"variable\": \"v\"}]}") ", "
               DEFINE("topic", "u", ", \"npc\": \"eve\", \"after\": \"t\"") ", " PATCH("npc", "dave", ", \"friend\": \"eve\"")),
           INK_DONE);
    EXPECT(add(w.state, "later", "\"mine\"", PATCH("npc", "bob", ", \"friend\": \"eve\"") ", " DEFINE("npc", "taken", ", \"name\": \"T\"")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(problem_count(w.state) == 0);
    mod = mod_named(w.state, "mine");
    ink_str npc = INK_STR("npc");
    EXPECT(ink_rename(w.state, mod, npc, S("dave"), S("david")), INK_REFUSED);
    EXPECT(ink_rename(w.state, mod, npc, S("taken"), S("x")), INK_REFUSED);
    EXPECT(ink_rename(w.state, mod, npc, S("ghost"), S("x")), INK_MISSING);
    EXPECT(ink_rename(w.state, mod, npc, S("eve"), S("bob")), INK_REFUSED);
    EXPECT(ink_rename(w.state, mod, npc, S("eve"), S("dave")), INK_REFUSED);
    EXPECT(ink_rename(w.state, mod, npc, S("eve"), S("old")), INK_REFUSED);
    EXPECT(ink_rename(w.state, mod, npc, S("eve"), S("Eva")), INK_MALFORMED);
    EXPECT(ink_rename(w.state, mod, npc, S("eve"), S("eve")), INK_DONE);

    EXPECT(ink_rename(w.state, mod, npc, S("eve"), S("eva")), INK_DONE);
    EXPECT(ink_rename(w.state, mod, S("variable"), S("v"), S("stage")), INK_DONE);
    EXPECT(ink_rename(w.state, mod, S("topic"), S("t"), S("eva/t")), INK_DONE);
    RELOAD(w.state, mod);
    CHECK(verb_of(mod, "eva") == INK_DEFINE && verb_of(mod, "eve") == -1);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(problem_count(w.state) == 1 && has_problem(w.state, "later", "bob", "missing record 'eve'"));
    CHECK(!find(w.state, "npc", "eve") && field_is(find(w.state, "npc", "eva"), "friend", "eva"));
    CHECK(field_is(find(w.state, "npc", "eva"), "voice", "eve")); /* a symbol is not a reference */
    CHECK(field_is(find(w.state, "npc", "dave"), "friend", "eva") && children_are(w.state, "eva", "eva/t u"));
    uint32_t count = 0;
    EXPECT(ink_referrer_count(w.state, find(w.state, "variable", "stage"), &count), INK_DONE);
    CHECK(count == 2);

    /* A define copied from another mod's record is this mod's own: a rename leaves the source alone. */
    EXPECT(ink_define(w.state, mod_named(w.state, "later"), S("topic"), S("u")), INK_DONE);
    EXPECT(ink_define(w.state, mod_named(w.state, "later"), S("topic"), S("eva/t")), INK_DONE);
    EXPECT(ink_rename(w.state, mod, npc, S("eva"), S("evelyn")), INK_DONE);
    EXPECT(ink_rename(w.state, mod, S("variable"), S("stage"), S("act")), INK_DONE);
    CHECK(writes(w.state, mod_named(w.state, "later"), "\"npc\": \"eva\"") && !writes(w.state, mod, "\"eva\""));
    CHECK(writes(w.state, mod_named(w.state, "later"), "\"stage\"") && !writes(w.state, mod, "\"stage\""));
    close_world(&w);
}

static void test_edit_leaves_no_trace(void)
{
    /* Failed edits give their memory back. */
    ink_mod *mod;
    world    w = open_edit(&mod);
    for (int i = 0; i < 40000; i++) ink_set(w.state, mod, S("npc"), S("def"), S("level"), S("\"no\""));
    EXPECT(ink_set(w.state, mod, S("npc"), S("def"), S("level"), S("3")), INK_DONE);

    close_world(&w);

    /* A copied value is not on any line of this mod's file. */
    w = open_world();
    EXPECT(add(w.state, "base", "", DEFINE("npc", "x", ", \"name\": \"X\", \"friend\": \"ghost\"")), INK_DONE);
    EXPECT(ink_new_mod(w.state, S("mine"), &mod), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    EXPECT(ink_define(w.state, mod, S("npc"), S("x")), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    const ink_problem *problem = NULL;
    EXPECT(ink_problem_at(w.state, 0, &problem), INK_DONE);
    CHECK(problem->line == 0 && same(ink_mod_name(problem->mod), "mine"));
    close_world(&w);
}

static void test_new_mod(void)
{
    world    w = open_world();
    ink_mod *mod = NULL;
    ink_str  json;
    EXPECT(ink_new_mod(w.state, S("new"), &mod), INK_DONE);
    EXPECT(ink_new_mod(w.state, S("new"), NULL), INK_REFUSED);
    EXPECT(ink_new_mod(w.state, S(""), NULL), INK_MALFORMED);
    EXPECT(ink_define(w.state, mod, S("npc"), S("a")), INK_DONE);
    EXPECT(ink_set(w.state, mod, S("npc"), S("a"), S("name"), S("\"A\"")), INK_DONE);
    EXPECT(ink_about(mod, &json), INK_MISSING);
    EXPECT(ink_set_about(w.state, mod, S("  {\"b\" :\n [\"\\u0041\",  1.50]} ")), INK_DONE);
    EXPECT(ink_about(mod, &json), INK_DONE);
    CHECK(same(json, "{\"b\" :\n [\"\\u0041\",  1.50]}"));
    EXPECT(ink_set_about(w.state, mod, S("[1]")), INK_MISMATCH);
    EXPECT(ink_set_about(w.state, mod, S("{\"a\": null}")), INK_MALFORMED);
    RELOAD(w.state, mod);
    CHECK(writes(w.state, mod, "\"about\": {\"b\" :\n [\"\\u0041\",  1.50]}"));
    EXPECT(ink_set_about(w.state, mod, S("")), INK_DONE);
    EXPECT(ink_about(mod, &json), INK_MISSING);
    EXPECT(ink_merge(w.state), INK_DONE);
    CHECK(problem_count(w.state) == 0 && field_is(find(w.state, "npc", "a"), "name", "A"));

    /* Pointers from another state do not work here. */
    world other = open_world();
    EXPECT(ink_set(other.state, mod, S("npc"), S("a"), S("name"), S("\"A\"")), INK_MISSING);
    close_world(&other);
    close_world(&w);
}

/* ---- output ---- */

static void test_output(void)
{
    world w = open_world();
    EXPECT(add(w.state, "a", "",
               DEFINE("topic", "t", ", \"say\": \"q\\\"\\\\\\n\\u0001\\u00e9\", \"npc\": \"dave\", \"conditions\": [{\"value\": 1, \"variable\": \"v\"}]") ", "
               DAVE ", " DEFINE("npc", "gone", ", \"name\": \"G\"") ", " DEFINE("variable", "v", "")), INK_DONE);
    EXPECT(add(w.state, "b", "\"a\"", DELETE("npc", "gone") ", " PATCH("npc", "dave", ", \"speed\": 0.1, \"tags\": [], \"clear\": [\"level\"]")), INK_DONE);
    size_t length = 0;
    EXPECT(ink_write_merged(w.state, NULL, 0, &length), INK_MISSING); /* not merged yet */
    EXPECT(ink_merge(w.state), INK_DONE);
    static const char wanted[] =
        "{\n"
        "  \"masters\": [],\n"
        "  \"records\": [\n"
        "    {\n"
        "      \"verb\": \"define\",\n"
        "      \"kind\": \"variable\",\n"
        "      \"id\": \"v\"\n"
        "    },\n"
        "    {\n"
        "      \"verb\": \"define\",\n"
        "      \"kind\": \"npc\",\n"
        "      \"id\": \"dave\",\n"
        "      \"name\": \"Dave\",\n"
        "      \"speed\": 0.1,\n"
        "      \"tags\": []\n"
        "    },\n"
        "    {\n"
        "      \"verb\": \"define\",\n"
        "      \"kind\": \"topic\",\n"
        "      \"id\": \"t\",\n"
        "      \"npc\": \"dave\",\n"
        "      \"say\": \"q\\\"\\\\\\n\\u0001\xC3\xA9\",\n"
        "      \"conditions\": [{\"variable\": \"v\", \"value\": 1}]\n"
        "    }\n"
        "  ]\n"
        "}\n";
    char *text = written(w.state, NULL);
    if (!CHECK(strcmp(text, wanted) == 0)) printf("%s", text);

    world again = open_world();
    EXPECT(add_raw(again.state, "merged", text), INK_DONE);
    EXPECT(ink_merge(again.state), INK_DONE);
    char *second = written(again.state, NULL), *mod = written(again.state, mod_named(again.state, "merged"));
    CHECK(strcmp(text, second) == 0 && strcmp(text, mod) == 0 && problem_count(again.state) == 0);
    free(second);
    free(mod);

    /* A short buffer is never written past its end. */
    for (size_t capacity = 0; capacity < strlen(text); capacity += 7) {
        char *exact = malloc(capacity ? capacity : 1);
        EXPECT(ink_write_merged(w.state, exact, capacity, &length), INK_FULL);
        CHECK(length == strlen(text));
        free(exact);
    }
    free(text);
    CHECK(writes(w.state, mod_named(w.state, "b"), "      \"tags\": [],\n      \"clear\": [\"level\"]\n    }"));
    close_world(&again);
    close_world(&w);

    w = open_world();
    EXPECT(ink_merge(w.state), INK_DONE);
    text = written(w.state, NULL);
    CHECK(strcmp(text, "{\n  \"masters\": [],\n  \"records\": []\n}\n") == 0);
    free(text);
    close_world(&w);
}

static void test_decimals(void)
{
    static const char schema[] = "{\"structs\": [], \"kinds\": [{\"name\": \"n\", \"fields\": [{\"name\": \"x\", \"type\": \"decimal\"}]}]}";
    static const char *const numbers[] = {
        "0", "-0", "-0.0", "0.1", "1.5", "100", "123456789012345680", "9007199254740993", "9007199254740993.0", "1e22", "1e23", "8.5e-22", "1e-23",
        "0.30000000000000004", "2.2250738585072011e-308", "2.2250738585072014e-308", "4.9e-324", "2.4703282292062327e-324",
        "2.4703282292062328e-324", "1.7976931348623157e308", "1.7976931348623158e308", "0.000001", "123e-2", "0.00012300", "1.00000000000000011102230246251565",
        "179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123347747.0E0",
        "9007199254740992.99999999999999999999999999999999999999999999999999", "9007199254740993.00000000000000000000000000000000000000000000000001",
    };
    /* A locale with a decimal comma must not change anything. */
    static const char comma[] = "de_DE.UTF-8";
    if (!setlocale(LC_NUMERIC, comma)) printf("note: no %s locale, so the decimal comma is not tested\n", comma);
    for (size_t i = 0; i < sizeof numbers / sizeof *numbers; i++) {
        char    text[512];
        double  got = 1, again = 1;
        world   w = open_sized(&SMALL, TEXT_AREA, schema);
        snprintf(text, sizeof text, "{\"masters\": [], \"records\": [" DEFINE("n", "a", ", \"x\": %s") "]}", numbers[i]);
        EXPECT(add_raw(w.state, "m", text), INK_DONE);
        EXPECT(ink_merge(w.state), INK_DONE);
        EXPECT(ink_decimal(field_value(find(w.state, "n", "a"), "x"), &got), INK_DONE);
        char *out = written(w.state, NULL);
        ink_reset(w.state);
        EXPECT(add_raw(w.state, "m", out), INK_DONE);
        EXPECT(ink_merge(w.state), INK_DONE);
        EXPECT(ink_decimal(field_value(find(w.state, "n", "a"), "x"), &again), INK_DONE);
        char *second = written(w.state, NULL);
        CHECK(strcmp(out, second) == 0 && memcmp(&got, &again, sizeof got) == 0);
        free(out);
        free(second);

        setlocale(LC_NUMERIC, "C");
        double wanted = strtod(numbers[i], NULL);
        setlocale(LC_NUMERIC, comma);
        if (!CHECK(memcmp(&got, &wanted, sizeof got) == 0)) printf("  %s gave %.17g\n", numbers[i], got);
        close_world(&w);
    }
    setlocale(LC_NUMERIC, "C");

    /* Just over halfway between two doubles, decided by digit 900. */
    char digits[1000], record[1200];
    memset(digits, '0', sizeof digits);
    memcpy(digits, "1.00000000000000011102230246251565404236316680908203125", 55);
    memcpy(digits + 900, "1", 2);
    world  w = open_sized(&SMALL, TEXT_AREA, schema);
    double got = 0;
    snprintf(record, sizeof record, DEFINE("n", "a", ", \"x\": %s"), digits);
    EXPECT(add(w.state, "m", "", record), INK_DONE);
    EXPECT(ink_merge(w.state), INK_DONE);
    EXPECT(ink_decimal(field_value(find(w.state, "n", "a"), "x"), &got), INK_DONE);
    CHECK(got > 1);
    close_world(&w);
}

/* ---- caps ---- */

static void test_caps(void)
{
    ink_config defaults = ink_default_config(), zero = { 0 }, cfg;
    CHECK(ink_state_size(NULL) == ink_state_size(&defaults) && ink_state_size(NULL) == ink_state_size(&zero));
    CHECK(defaults.mod_cap == 256 && defaults.master_cap == 32 && defaults.mod_bytes == 16 << 20 && defaults.kind_cap == 64);
    CHECK(defaults.field_cap == 64 && defaults.record_cap == 65536 && defaults.entry_cap == 262144 && defaults.depth_cap == 32);
    CHECK(defaults.id_length == 128 && defaults.problem_cap == 1024 && defaults.token_cap == 0);
    CHECK(ink_state_size(NULL) < (size_t)64 << 20); /* the design's example block has room left */

    static char  block[1 << 20];
    ink_state   *state = NULL;
    ink_config   huge = { .mod_cap = UINT32_MAX, .kind_cap = UINT32_MAX, .field_cap = UINT32_MAX, .record_cap = UINT32_MAX, .entry_cap = UINT32_MAX,
                          .problem_cap = UINT32_MAX };
    EXPECT(ink_open(block, sizeof block, &huge, &state), INK_FULL);
    EXPECT(ink_open(block, 0, NULL, &state), INK_FULL);
    EXPECT(ink_open(NULL, 100, NULL, &state), INK_MISSING);
    cfg = SMALL;
    EXPECT(ink_open(block + 1, ink_state_size(&cfg) - 8, &cfg, &state), INK_FULL);
    EXPECT(ink_open(block + 1, ink_state_size(&cfg), &cfg, &state), INK_DONE);
    EXPECT(ink_load_schema(state, S(SCHEMA)), INK_FULL);

    world w;
    cfg = SMALL, cfg.mod_cap = 2;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    EXPECT(add(w.state, "a", "", ""), INK_DONE);
    EXPECT(add(w.state, "b", "", ""), INK_DONE);
    EXPECT(add(w.state, "c", "", ""), INK_FULL);
    EXPECT(ink_new_mod(w.state, S("c"), NULL), INK_FULL);
    close_world(&w);

    cfg = SMALL, cfg.master_cap = 2;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    EXPECT(add(w.state, "a", "\"x\", \"y\"", ""), INK_DONE);
    EXPECT(add(w.state, "b", "\"x\", \"y\", \"z\"", ""), INK_FULL);
    ink_str names[] = { INK_STR("x"), INK_STR("y"), INK_STR("z") };
    EXPECT(ink_set_masters(w.state, mod_named(w.state, "a"), names, 3), INK_FULL);
    close_world(&w);

    static const char tiny[] = "{\"structs\": [], \"kinds\": []}";
    cfg = SMALL, cfg.mod_bytes = strlen(tiny);
    w = open_sized(&cfg, TEXT_AREA, tiny);
    EXPECT(add_raw(w.state, "a", "{\"masters\":[],\"records\":[]}"), INK_DONE);
    EXPECT(add_raw(w.state, "b", "{\"masters\":[], \"records\":[]}  "), INK_FULL);
    ink_reset(w.state);
    EXPECT(ink_load_schema(w.state, S(SCHEMA)), INK_FULL);
    close_world(&w);

    cfg = SMALL, cfg.kind_cap = 5;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    close_world(&w);
    cfg.kind_cap = 4;
    w = open_sized(&cfg, TEXT_AREA, NULL);
    EXPECT(ink_load_schema(w.state, S(SCHEMA)), INK_FULL);
    close_world(&w);

    cfg = SMALL, cfg.field_cap = 8;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    close_world(&w);
    cfg.field_cap = 7;
    w = open_sized(&cfg, TEXT_AREA, NULL);
    EXPECT(ink_load_schema(w.state, S(SCHEMA)), INK_FULL);
    close_world(&w);

    /* The parent and `after` fields do not count against the cap. */
    cfg = SMALL, cfg.field_cap = 2;
    w = open_sized(&cfg, TEXT_AREA,
                   "{\"structs\": [], \"kinds\": [{\"name\": \"p\", \"fields\": []},"
                   " {\"name\": \"a\", \"parent\": \"p\", \"ordered\": true, \"fields\": [" TEXT("x") ", " TEXT("y") "]},"
                   " {\"name\": \"b\", \"fields\": [" TEXT("z") ", " TEXT("w") "]}]}");
    EXPECT(add(w.state, "m", "", DEFINE("a", "1", ", \"p\": \"1\", \"after\": \"1\", \"x\": \"\", \"y\": \"\"") ", " DEFINE("b", "1", ", \"z\": \"\", \"w\": \"\"")),
           INK_DONE);
    close_world(&w);

    cfg = SMALL, cfg.record_cap = 2;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    EXPECT(add(w.state, "a", "", DEFINE("npc", "a", "") ", " DEFINE("npc", "b", "") ", " DEFINE("npc", "c", "")), INK_FULL);
    EXPECT(add(w.state, "a", "", DEFINE("npc", "b", "") ", " DEFINE("npc", "c", "")), INK_DONE);
    EXPECT(ink_define(w.state, mod_named(w.state, "a"), S("npc"), S("d")), INK_FULL);
    EXPECT(ink_rename(w.state, mod_named(w.state, "a"), S("npc"), S("b"), S("d")), INK_FULL);
    close_world(&w);

    cfg = SMALL, cfg.entry_cap = 2;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    EXPECT(add(w.state, "a", "", DEFINE("npc", "a", "") ", " DEFINE("npc", "b", "") ", " DEFINE("npc", "c", "")), INK_FULL);
    EXPECT(add(w.state, "a", "", DEFINE("npc", "a", "") ", " DEFINE("npc", "b", "")), INK_DONE);
    EXPECT(ink_set(w.state, mod_named(w.state, "a"), S("npc"), S("c"), S("level"), S("1")), INK_FULL);
    EXPECT(ink_delete(w.state, mod_named(w.state, "a"), S("npc"), S("c")), INK_FULL);
    close_world(&w);

    /* Top level, `about`, then lists: the cap is on the containers open at one time. */
    cfg = SMALL, cfg.depth_cap = 7;
    EXPECT(load_one("{\"masters\":[],\"records\":[],\"about\":{\"a\":[[[[[1]]]]]}}", 53, &cfg), INK_DONE);
    EXPECT(load_one("{\"masters\":[],\"records\":[],\"about\":{\"a\":[[[[[[]]]]]]}}", 54, &cfg), INK_FULL);
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    ink_mod *mod = NULL;
    EXPECT(ink_new_mod(w.state, S("a"), &mod), INK_DONE);
    EXPECT(ink_set_about(w.state, mod, S("{\"a\":[[[[[]]]]]}")), INK_DONE);
    EXPECT(ink_set_about(w.state, mod, S("{\"a\":[[[[[[]]]]]]}")), INK_FULL);
    close_world(&w);

    /* A value that ink_set takes must also fit when the mod is written and loaded. */
    for (cfg.depth_cap = 6; cfg.depth_cap <= 7; cfg.depth_cap++) {
        static const char deep[] = "{\"structs\": [{\"name\": \"in\", \"fields\": [{\"name\": \"b\", \"type\": \"text\", \"many\": true}]},"
                                   " {\"name\": \"out\", \"fields\": [{\"name\": \"a\", \"type\": \"in\", \"many\": true}]}],"
                                   " \"kinds\": [{\"name\": \"k\", \"fields\": [{\"name\": \"x\", \"type\": \"out\"}]}]}";
        ink_result wanted = cfg.depth_cap == 7 ? INK_DONE : INK_FULL;
        w = open_sized(&cfg, TEXT_AREA, deep);
        EXPECT(ink_new_mod(w.state, S("a"), &mod), INK_DONE);
        EXPECT(ink_set(w.state, mod, S("k"), S("r"), S("x"), S("{\"a\": [{\"b\": [\"t\"]}]}")), wanted);
        EXPECT(add(w.state, "b", "", PATCH("k", "r", ", \"x\": {\"a\": [{\"b\": [\"t\"]}]}")), wanted);
        close_world(&w);
    }

    cfg = SMALL, cfg.id_length = 4;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    EXPECT(add(w.state, "a", "", DEFINE("npc", "abcd", "")), INK_DONE);
    EXPECT(add(w.state, "b", "", DEFINE("npc", "abcde", "")), INK_MALFORMED);
    close_world(&w);

    /* Problems past the cap are counted, load problems and merge problems alike. */
    cfg = SMALL, cfg.problem_cap = 2;
    w = open_sized(&cfg, TEXT_AREA, SCHEMA);
    EXPECT(add(w.state, "a", "", DELETE("npc", "a") ", " DELETE("npc", "b") ", " DELETE("npc", "c")), INK_DONE);
    for (int round = 0; round < 2; round++) {
        const ink_problem *problem;
        EXPECT(ink_merge(w.state), INK_DONE);
        CHECK(problem_count(w.state) == 3);
        EXPECT(ink_problem_at(w.state, 1, &problem), INK_DONE);
        EXPECT(ink_problem_at(w.state, 2, &problem), INK_FULL);
        EXPECT(ink_problem_at(w.state, 3, &problem), INK_MISSING);
    }
    EXPECT(add_raw(w.state, "bad", "x"), INK_MALFORMED);
    CHECK(problem_count(w.state) == 4);
    close_world(&w);

    cfg = SMALL, cfg.token_cap = 10;
    w = open_sized(&cfg, TEXT_AREA, tiny);
    EXPECT(add_raw(w.state, "a", "{\"masters\": [\"a\", \"b\", \"c\", \"d\", \"e\"], \"records\": []}"), INK_DONE);
    EXPECT(add_raw(w.state, "b", "{\"masters\": [\"a\", \"b\", \"c\", \"d\", \"e\", \"f\"], \"records\": []}"), INK_FULL);
    EXPECT(add_raw(w.state, "bad_close", "{\"records\": [}"), INK_MALFORMED);
    close_world(&w);

    w = open_sized(&cfg, TEXT_AREA, "{\"structs\": [], \"kinds\": [{\"name\": \"k\", \"fields\": []}]}");
    EXPECT(add_raw(w.state, "c", "{\"records\": [{\"verb\": \"define\", \"kind\": \"k\", \"id\": \"x\"}, {\"verb\": \"define\", \"kind\": \"k\", \"id\": \"y\"}], \"masters\": []}"), INK_DONE);
    close_world(&w);
}

enum { MEMORY_SHARDS = 4 };

/* Every size of the text area must end in INK_DONE or a clean INK_FULL, and a failed call must change nothing. */
static void test_small_text_areas(size_t shard)
{
    int merged = 0;
    for (size_t area = shard * 40; area < 24000; area += MEMORY_SHARDS * 40) {
        world      w = open_sized(&SMALL, area, NULL);
        ink_result result = ink_load_schema(w.state, S(SCHEMA));
        CHECK(result == INK_DONE || result == INK_FULL);
        if (result == INK_DONE) result = add_raw(w.state, "m", FULL_MOD);
        CHECK(result == INK_DONE || result == INK_FULL);
        if (result == INK_DONE) result = ink_merge(w.state);
        CHECK(result == INK_DONE || result == INK_FULL);
        if (result == INK_DONE) {
            ink_mod *mod = mod_named(w.state, "m");
            char    *before = written(w.state, mod);
            merged++;
            for (int i = 0; result == INK_DONE && i < 1000; i++) {
                char id[16];
                snprintf(id, sizeof id, "n%d", i);
                switch (i % 4) {
                case 0: result = ink_set(w.state, mod, S("npc"), S(id), S("tags"), S("[\"a\", \"b\"]")); break;
                case 1: result = ink_clear(w.state, mod, S("npc"), S(id), S("tags")); break;
                case 2: result = ink_define(w.state, mod, S("npc"), S(id)); break;
                case 3: result = ink_rename(w.state, mod, S("npc"), S("dave"), S("dave")); break;
                }
                CHECK(result == INK_DONE || result == INK_FULL);
                char *after = written(w.state, mod);
                CHECK((i % 4 != 3 && result == INK_DONE) == (strcmp(before, after) != 0));
                free(before);
                before = after;
            }
            free(before);
            if (merged % 16 == 0) RELOAD(w.state, mod);
            result = ink_merge(w.state);
            CHECK(result == INK_DONE || result == INK_FULL);
            size_t length = 0;
            EXPECT(ink_write_merged(w.state, NULL, 0, &length), result == INK_DONE ? INK_FULL : INK_MISSING);
        }
        close_world(&w);
    }
    CHECK(merged > 50 / MEMORY_SHARDS);
}

static void test_missing_arguments(void)
{
    world             w = open_world();
    uint32_t          count;
    size_t            length;
    const ink_record *record;
    ink_str           none = { 0 }, broken = { NULL, 5 };
    EXPECT(ink_open(NULL, 0, NULL, NULL), INK_MISSING);
    EXPECT(ink_load_schema(NULL, none), INK_MISSING);
    EXPECT(ink_add_mod(NULL, none, none, NULL), INK_MISSING);
    EXPECT(ink_add_mod(w.state, broken, none, NULL), INK_MALFORMED);
    EXPECT(ink_add_mod(w.state, S("a"), broken, NULL), INK_MISSING);
    EXPECT(ink_merge(NULL), INK_MISSING);
    EXPECT(ink_sort(NULL), INK_MISSING);
    EXPECT(ink_mod_count(NULL, &count), INK_MISSING);
    EXPECT(ink_record_count(w.state, broken, &count), INK_MISSING);
    EXPECT(ink_find(w.state, S("npc"), broken, &record), INK_MISSING);
    EXPECT(ink_find(w.state, S("npc"), none, &record), INK_MISSING);
    EXPECT(ink_field(NULL, S("x"), NULL, NULL, NULL), INK_MISSING);
    EXPECT(ink_child_count(NULL, S("x"), &count), INK_MISSING);
    EXPECT(ink_history_count(NULL, S("x"), &count), INK_MISSING);
    EXPECT(ink_referrer_count(w.state, NULL, &count), INK_MISSING);
    EXPECT(ink_write_merged(NULL, NULL, 0, &length), INK_MISSING);
    EXPECT(ink_write_mod(w.state, NULL, NULL, 0, &length), INK_MISSING);
    EXPECT(ink_text(NULL, NULL), INK_MISSING);
    EXPECT(ink_set(w.state, NULL, S("npc"), S("a"), S("level"), S("1")), INK_MISSING);
    EXPECT(ink_define(NULL, NULL, none, none), INK_MISSING);
    EXPECT(ink_entry(NULL, none, none, NULL), INK_MISSING);
    ink_reset(NULL);
    CHECK(ink_mod_name(NULL).len == 0 && ink_record_id(NULL).len == 0 && !ink_record_source(NULL));
    CHECK(sizeof(ink_str) == sizeof(char *) + sizeof(size_t));
    close_world(&w);
}

/* ---- scale ---- */

static double seconds(void)
{
    return (double)clock() / CLOCKS_PER_SEC;
}

static void test_scale(uint32_t topics)
{
    enum { NPCS = 1000, VARIABLES = 1000, RECORD_BYTES = 330 };
    uint32_t   total = topics + NPCS + VARIABLES;
    ink_config cfg = { .record_cap = total, .entry_cap = total + topics, .mod_bytes = (size_t)total * RECORD_BYTES };
    size_t     size = ink_state_size(&cfg) + (size_t)total * 3200, length = 0;
    char      *text = malloc(cfg.mod_bytes), *memory = malloc(size);
    ink_state *state;

    length += (size_t)sprintf(text, "{\"masters\": [], \"records\": [\n");
    for (int i = 0; i < VARIABLES; i++)
        length += (size_t)sprintf(text + length, "{\"verb\": \"define\", \"kind\": \"variable\", \"id\": \"quest/%d\"},\n", i);
    for (int i = 0; i < NPCS; i++)
        length += (size_t)sprintf(text + length, "{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"npc/%d\", \"name\": \"Npc %d\", \"speed\": %d.25},\n", i, i, i);
    for (uint32_t i = 0; i < topics; i++) {
        length += (size_t)sprintf(text + length, "{\"verb\": \"define\", \"kind\": \"topic\", \"id\": \"topic/%u\", \"npc\": \"npc/%u\", ", (unsigned)i, (unsigned)(i % NPCS));
        if (i >= NPCS) length += (size_t)sprintf(text + length, "\"after\": \"topic/%u\", ", (unsigned)(i - NPCS));
        length += (size_t)sprintf(text + length, "\"menu\": \"Ask about %u\", \"say\": \"Line \\\"%u\\\"\", \"conditions\": [{\"variable\": \"quest/%u\", \"compare\": \">=\", \"value\": %u}]}%s\n",
                                  (unsigned)i, (unsigned)i, (unsigned)(i % VARIABLES), (unsigned)i, i + 1 < topics ? "," : "");
    }
    length += (size_t)sprintf(text + length, "]}");

    EXPECT(ink_open(memory, size, &cfg, &state), INK_DONE);
    EXPECT(ink_load_schema(state, S(SCHEMA)), INK_DONE);
    double start = seconds();
    EXPECT(ink_add_mod(state, S("big"), (ink_str){ text, length }, NULL), INK_DONE);
    double loaded = seconds();
    EXPECT(ink_merge(state), INK_DONE);
    double   merged = seconds();
    size_t   need = 0;
    EXPECT(ink_write_merged(state, NULL, 0, &need), INK_FULL);
    char    *out = malloc(need);
    double   before_write = seconds();
    EXPECT(ink_write_merged(state, out, need, &need), INK_DONE);
    double done = seconds();

    uint32_t count = 0;
    CHECK(problem_count(state) == 0);
    EXPECT(ink_record_count(state, S("topic"), &count), INK_DONE);
    CHECK(count == topics);
    const ink_record *npc = find(state, "npc", "npc/7"), *child = NULL;
    EXPECT(ink_child_count(npc, S("topic"), &count), INK_DONE);
    CHECK(count == topics / NPCS);
    EXPECT(ink_child_at(npc, S("topic"), count - 1, &child), INK_DONE);
    char last[32];
    snprintf(last, sizeof last, "topic/%u", (unsigned)(topics - NPCS + 7));
    CHECK(same(ink_record_id(child), last));

    /* The merged text loads again as the same data. */
    ink_reset(state);
    cfg.mod_bytes = need;
    free(memory);
    size = ink_state_size(&cfg) + (size_t)total * 3200;
    memory = malloc(size);
    EXPECT(ink_open(memory, size, &cfg, &state), INK_DONE);
    EXPECT(ink_load_schema(state, S(SCHEMA)), INK_DONE);
    EXPECT(ink_add_mod(state, S("merged"), (ink_str){ out, need }, NULL), INK_DONE);
    EXPECT(ink_merge(state), INK_DONE);
    char  *again = malloc(need);
    size_t second = 0;
    EXPECT(ink_write_merged(state, again, need, &second), INK_DONE);
    CHECK(second == need && memcmp(out, again, need) == 0);

    printf("scale: %u records, %.1f MB: load %.1f ms (%.0f MB/s), merge %.1f ms, write %.1f ms\n", (unsigned)total, (double)length / 1e6,
           (loaded - start) * 1e3, (double)length / 1e6 / (loaded - start), (merged - loaded) * 1e3, (done - before_write) * 1e3);
    free(again);
    free(out);
    free(text);
    free(memory);
}

static void test_small_text_areas_0(void) { test_small_text_areas(0); }
static void test_small_text_areas_1(void) { test_small_text_areas(1); }
static void test_small_text_areas_2(void) { test_small_text_areas(2); }
static void test_small_text_areas_3(void) { test_small_text_areas(3); }

static void test_scale_100k(void)
{
    test_scale(100000);
}

static const struct {
    const char *group;
    void (*run)(void);
} tests[] = {
    { "files", test_damaged_files },
    { "schemas", test_damaged_schemas },
    { "memory0", test_small_text_areas_0 },
    { "memory1", test_small_text_areas_1 },
    { "memory2", test_small_text_areas_2 },
    { "memory3", test_small_text_areas_3 },
    { "scale", test_scale_100k },
    { "rules", test_hostile_json },
    { "rules", test_many_keys },
    { "rules", test_file_rules },
    { "rules", test_ids },
    { "rules", test_field_types },
    { "rules", test_load_problem_names_the_place },
    { "rules", test_schema },
    { "rules", test_schema_changes },
    { "rules", test_merge_table },
    { "rules", test_history },
    { "rules", test_conflicts },
    { "rules", test_validation },
    { "rules", test_child_order },
    { "rules", test_referrers },
    { "rules", test_values },
    { "rules", test_load_order },
    { "rules", test_edit_set_and_clear },
    { "rules", test_edit_release_and_remove },
    { "rules", test_edit_define_and_delete },
    { "rules", test_edit_rename },
    { "rules", test_edit_leaves_no_trace },
    { "rules", test_new_mod },
    { "rules", test_output },
    { "rules", test_decimals },
    { "rules", test_caps },
    { "rules", test_missing_arguments },
};

/* Without an argument all groups run. "bench" runs only the large-file test, without the checks' cost. */
int main(int argc, char **argv)
{
    const char *group = argc > 1 ? argv[1] : NULL;
    int         ran = 0;
    if (group && strcmp(group, "bench") == 0) {
        for (; ran < 3; ran++) test_scale(100000);
        test_scale(1000000);
    } else {
        for (size_t i = 0; i < sizeof tests / sizeof *tests; i++) {
            if (group && strcmp(group, tests[i].group) != 0) continue;
            tests[i].run();
            ran++;
        }
    }
    printf("%s: %d tests, %d checks, %d failures\n", group ? group : "all", ran, checks, failures);
    return failures > 0 || ran == 0;
}
