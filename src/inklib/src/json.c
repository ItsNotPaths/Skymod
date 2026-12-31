/* Tokenizer and writer for the JSON subset of mod files. */
#include "ink_internal.h"

#include <float.h>
#include <stdio.h>
#include <stdlib.h>

/* ---- characters ---- */

#define S INKI_SPACE
#define P INKI_PLAIN_CHAR
#define B (P | INKI_SPACE)
#define I (P | INKI_ID_CHAR)
#define N (I | INKI_NAME_CHAR)
#define D (N | INKI_DIGIT)
const uint8_t inki_class[256] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, S, S, 0, 0, S, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    B, P, 0, P, P, P, P, P, P, P, P, P, P, I, I, P, /*  !"#$%&'()*+,-./ */
    D, D, D, D, D, D, D, D, D, D, P, P, P, P, P, P, /* 0123456789:;<=>? */
    P, P, P, P, P, P, P, P, P, P, P, P, P, P, P, P, /* @ABCDEFGHIJKLMNO */
    P, P, P, P, P, P, P, P, P, P, P, P, 0, P, P, N, /* PQRSTUVWXYZ[\]^_ */
    P, N, N, N, N, N, N, N, N, N, N, N, N, N, N, N, /* `abcdefghijklmno */
    N, N, N, N, N, N, N, N, N, N, N, P, P, P, P, P, /* pqrstuvwxyz{|}~  */
};
#undef S
#undef P
#undef B
#undef I
#undef N
#undef D

/* Bytes in the UTF-8 sequence at p, or 0 if it is invalid. */
static size_t utf8_length(const char *p, size_t left)
{
    const uint8_t *s = (const uint8_t *)p;
    if (left == 0) return 0;
    if (s[0] < 0x80) return 1;
    size_t  length = s[0] >= 0xF0 ? 4 : s[0] >= 0xE0 ? 3 : 2;
    uint8_t low = 0x80, high = 0xBF;
    if (s[0] < 0xC2 || s[0] > 0xF4 || left < length) return 0;
    if (s[0] == 0xE0) low = 0xA0;   /* overlong */
    if (s[0] == 0xED) high = 0x9F;  /* surrogates */
    if (s[0] == 0xF0) low = 0x90;   /* overlong */
    if (s[0] == 0xF4) high = 0x8F;  /* past U+10FFFF */
    if (s[1] < low || s[1] > high) return 0;
    for (size_t i = 2; i < length; i++)
        if ((s[i] & 0xC0) != 0x80) return 0;
    return length;
}

ink_str ink_str_from_cstr(const char *s)
{
    return (ink_str){ s, s ? strlen(s) : 0 };
}

ink_str inki_token_text(const inki_token *token)
{
    return (ink_str){ token->data, token->len };
}

bool inki_same(ink_str a, ink_str b)
{
    return a.len == b.len && (a.len == 0 || (a.data && b.data && memcmp(a.data, b.data, a.len) == 0));
}

/* Non-empty UTF-8 without a NUL. */
bool inki_valid_text(ink_str text)
{
    if (!text.data || text.len == 0) return false;
    for (size_t i = 0; i < text.len;) {
        size_t length = utf8_length(text.data + i, text.len - i);
        if (length == 0 || text.data[i] == '\0') return false;
        i += length;
    }
    return true;
}

bool inki_valid_name(ink_str name)
{
    if (!name.data || name.len == 0) return false;
    for (size_t i = 0; i < name.len; i++)
        if (!INKI_IS(name.data[i], INKI_NAME_CHAR)) return false;
    return true;
}

bool inki_valid_id(ink_str id, uint32_t longest)
{
    if (!id.data || id.len == 0 || id.len > longest) return false;
    size_t start = 0;
    for (size_t i = 0; i <= id.len; i++) {
        if (i < id.len && id.data[i] != '/') {
            if (!INKI_IS(id.data[i], INKI_ID_CHAR)) return false;
            continue;
        }
        size_t segment = i - start;
        if (segment == 0) return false;
        if (segment <= 2 && id.data[start] == '.' && id.data[i - 1] == '.') return false;
        start = i + 1;
    }
    return true;
}

int inki_clip(ink_str s)
{
    size_t len = s.data ? s.len : 0;
    if (len > 80) {
        len = 80;
        while (len > 0 && ((uint8_t)s.data[len] & 0xC0) == 0x80) len--;
    }
    return (int)len;
}

/* ---- numbers; the text already follows the JSON grammar ---- */

bool inki_parse_integer(ink_str text, int64_t *number)
{
    bool     negative = text.data[0] == '-';
    uint64_t limit = (uint64_t)INT64_MAX + negative, total = 0;
    for (size_t i = negative; i < text.len; i++) {
        uint64_t digit = (uint64_t)(text.data[i] - '0');
        if (i >= 18 && total > (limit - digit) / 10) return false;
        total = total * 10 + digit;
    }
    *number = negative && total ? -(int64_t)(total - 1) - 1 : (int64_t)total;
    return true;
}

/* A double is decided by at most 767 significant digits; more only matter as "not zero". */
#define DIGITS_KEPT 770

bool inki_parse_decimal(ink_str text, double *number)
{
    static const double powers[] = { 1e0,  1e1,  1e2,  1e3,  1e4,  1e5,  1e6,  1e7,  1e8,  1e9,  1e10, 1e11,
                                     1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22 };
    char     digits[DIGITS_KEPT + 32];
    size_t   count = 0, i = text.data[0] == '-';
    int64_t  exponent = 0;
    uint64_t mantissa = 0;
    bool     negative = i == 1, after_point = false, more = false;

    for (; i < text.len && text.data[i] != 'e' && text.data[i] != 'E'; i++) {
        char c = text.data[i];
        if (c == '.') {
            after_point = true;
        } else if ((count == 0 && c == '0') || count == DIGITS_KEPT) {
            more |= c != '0';
            exponent += count == 0 ? -(int64_t)after_point : !after_point;
        } else {
            digits[count++] = c;
            exponent -= after_point;
            if (count <= 19) mantissa = mantissa * 10 + (uint64_t)(c - '0');
        }
    }
    if (i < text.len) {
        int64_t written = 0;
        bool    down = text.data[i + 1] == '-';
        for (i += 1 + !INKI_IS(text.data[i + 1], INKI_DIGIT); i < text.len; i++)
            if (written < 100000000000) written = written * 10 + (text.data[i] - '0');
        exponent += down ? -written : written;
    }

    double value;
    if (count == 0) {
        value = 0;
    } else if (FLT_EVAL_METHOD == 0 && count <= 19 && mantissa <= (uint64_t)1 << 53 && exponent >= -22 &&
               exponent <= 22) {
        value = exponent < 0 ? (double)mantissa / powers[-exponent] : (double)mantissa * powers[exponent];
    } else {
        /* No decimal point here, so strtod does not depend on the locale. */
        if (more) {
            digits[count++] = '1';
            exponent--;
        }
        if (exponent > 99999) exponent = 99999;
        if (exponent < -99999) exponent = -99999;
        snprintf(digits + count, sizeof digits - count, "e%d", (int)exponent);
        value = strtod(digits, NULL);
    }
    *number = negative ? -value : value;
    return value <= DBL_MAX;
}

/* ---- tokenizer ---- */

typedef struct {
    inki_source *source;
    char        *at, *end;
    inki_token  *tokens;
    uint32_t     count, room;
    uint32_t     open;  /* innermost open container, or INKI_NONE */
    uint32_t     line;
    inki_stream *stream;    /* or NULL */
    uint32_t     streamed;  /* the open list whose items go to `stream`, or INKI_NONE */
} reader;

static ink_result malformed(reader *r, const char *what)
{
    return inki_fail(r->source, r->line, INK_MALFORMED, "%s", what);
}

static void skip_space(reader *r)
{
    for (; INKI_IS(*r->at, INKI_SPACE); r->at++)
        r->line += *r->at == '\n' && r->source->from_file;
}

static int read_hex4(const char *p, const char *end)
{
    int code = 0;
    if (end - p < 4) return -1;
    for (int i = 0; i < 4; i++) {
        char c = p[i];
        int  digit = c >= '0' && c <= '9'   ? c - '0'
                     : c >= 'a' && c <= 'f' ? c - 'a' + 10
                     : c >= 'A' && c <= 'F' ? c - 'A' + 10
                                            : -1;
        if (digit < 0) return -1;
        code = code * 16 + digit;
    }
    return code;
}

static char *put_utf8(char *out, uint32_t code)
{
    if (code < 0x80) {
        *out++ = (char)code;
    } else if (code < 0x800) {
        *out++ = (char)(0xC0 | code >> 6);
        *out++ = (char)(0x80 | (code & 0x3F));
    } else if (code < 0x10000) {
        *out++ = (char)(0xE0 | code >> 12);
        *out++ = (char)(0x80 | (code >> 6 & 0x3F));
        *out++ = (char)(0x80 | (code & 0x3F));
    } else {
        *out++ = (char)(0xF0 | code >> 18);
        *out++ = (char)(0x80 | (code >> 12 & 0x3F));
        *out++ = (char)(0x80 | (code >> 6 & 0x3F));
        *out++ = (char)(0x80 | (code & 0x3F));
    }
    return out;
}

/* r->at is after the backslash. Appends the character at *out, which never passes r->at. */
static ink_result read_escape(reader *r, char **out)
{
    static const char names[] = "\"\\/bfnrt", bytes[] = "\"\\/\b\f\n\r\t";
    const char *name = *r->at ? strchr(names, *r->at) : NULL;
    if (name) {
        *(*out)++ = bytes[name - names];
        r->at++;
        return INK_DONE;
    }
    if (*r->at != 'u') return malformed(r, "bad escape in a string");
    int code = read_hex4(r->at + 1, r->end);
    if (code < 0) return malformed(r, "bad \\u escape in a string");
    if (code == 0) return malformed(r, "\\u0000 is not allowed");
    r->at += 5;
    if (code >= 0xD800 && code <= 0xDFFF) {
        int low = code < 0xDC00 && r->at[0] == '\\' && r->at[1] == 'u' ? read_hex4(r->at + 2, r->end) : -1;
        if (low < 0xDC00 || low > 0xDFFF) return malformed(r, "unpaired surrogate in a string");
        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
        r->at += 6;
    }
    *out = put_utf8(*out, (uint32_t)code);
    return INK_DONE;
}

/* r->at is after the opening quote. Decodes in place: the result is never longer than the source. */
static ink_result read_string(reader *r, ink_str *text)
{
    char *start = r->at, *out = start;
    for (;;) {
        char *run = r->at;
        for (;;) {
            while (INKI_IS(*r->at, INKI_PLAIN_CHAR)) r->at++;
            if ((uint8_t)*r->at < 0x80) break;
            size_t length = utf8_length(r->at, (size_t)(r->end - r->at));
            if (length == 0) return malformed(r, "invalid UTF-8 in a string");
            r->at += length;
        }
        if (out != run) memmove(out, run, (size_t)(r->at - run));
        out += r->at - run;
        if (*r->at == '"') break;
        if (*r->at != '\\') return malformed(r, r->at == r->end ? "a string does not end" : "control character in a string");
        r->at++;
        ink_result result = read_escape(r, &out);
        if (result != INK_DONE) return result;
    }
    r->at++;
    *out = '\0';
    *text = (ink_str){ start, (size_t)(out - start) };
    return INK_DONE;
}

static char *skip_digits(char *p)
{
    while (INKI_IS(*p, INKI_DIGIT)) p++;
    return p;
}

static ink_result read_number(reader *r, ink_str *text, inki_token_type *type)
{
    char *start = r->at, *p = start + (*start == '-');
    char *digits = p;
    p = *p == '0' ? p + 1 : skip_digits(p);
    if (p == digits) return malformed(r, "bad number");
    *type = INKI_TOKEN_INTEGER;
    if (*p == '.') {
        char *fraction = p + 1;
        p = skip_digits(fraction);
        if (p == fraction) return malformed(r, "bad number");
        *type = INKI_TOKEN_DECIMAL;
    }
    if (*p == 'e' || *p == 'E') {
        char *power = p + 1;
        if (*power == '+' || *power == '-') power++;
        p = skip_digits(power);
        if (p == power) return malformed(r, "bad number");
        *type = INKI_TOKEN_DECIMAL;
    }
    r->at = p;
    *text = (ink_str){ start, (size_t)(p - start) };

    int64_t integer;
    double  decimal;
    if (*type == INKI_TOKEN_INTEGER && !inki_parse_integer(*text, &integer))
        return malformed(r, "an integer does not fit in 64 bits");
    if (*type == INKI_TOKEN_DECIMAL && !inki_parse_decimal(*text, &decimal))
        return malformed(r, "a decimal is not finite");
    return INK_DONE;
}

static bool read_word(reader *r, const char *word, ink_str *text)
{
    size_t length = strlen(word);
    if ((size_t)(r->end - r->at) < length || memcmp(r->at, word, length) != 0) return false;
    *text = (ink_str){ r->at, length };
    r->at += length;
    return true;
}

static ink_result add_token(reader *r, inki_token_type type, ink_str text, uint32_t line)
{
    if (r->count == r->room) return inki_fail(r->source, line, INK_FULL, "too many JSON tokens for the free memory");
    r->tokens[r->count] = (inki_token){ text.data, (uint32_t)text.len, line, 0, r->count + 1, type };
    r->count++;
    return INK_DONE;
}

static ink_result read_scalar(reader *r)
{
    ink_str         text = { 0 };
    inki_token_type type = INKI_TOKEN_STRING;
    ink_result      result = INK_DONE;
    if (*r->at == '"') {
        r->at++;
        result = read_string(r, &text);
    } else if (*r->at == '-' || INKI_IS(*r->at, INKI_DIGIT)) {
        result = read_number(r, &text, &type);
    } else if (read_word(r, "true", &text) || read_word(r, "false", &text)) {
        type = INKI_TOKEN_BOOLEAN;
    } else if (read_word(r, "null", &text)) {
        return malformed(r, "null is not allowed");
    } else {
        return malformed(r, "expected a JSON value");
    }
    return result == INK_DONE ? add_token(r, type, text, r->line) : result;
}

static ink_result duplicate_key(reader *r, const inki_token *key)
{
    return inki_fail(r->source, key->line, INK_MALFORMED, "key '%.*s' appears twice in one object",
                     INKI_ARG(inki_token_text(key)));
}

/* Big objects use a hash table in the free area after the tokens. */
static ink_result check_big_object(reader *r, uint32_t object)
{
    ink_state *state = r->source->state;
    size_t     buckets = inki_bucket_count(r->tokens[object].count);
    uint32_t  *table = (uint32_t *)(void *)(r->tokens + r->count);
    size_t     room = (size_t)(state->arena + state->high - (char *)table) / sizeof *table;
    if (buckets == 0 || buckets > room) return inki_no_room(r->source, r->tokens[object].line);
    memset(table, 0, buckets * sizeof *table);
    INKI_EACH_MEMBER(r->tokens, object, key) {
        ink_str name = inki_token_text(&r->tokens[key]);
        size_t  bucket = inki_hash(0, name) & (buckets - 1);
        for (; table[bucket]; bucket = (bucket + 1) & (buckets - 1))
            if (inki_same(inki_token_text(&r->tokens[table[bucket]]), name)) return duplicate_key(r, &r->tokens[key]);
        table[bucket] = key;
    }
    return INK_DONE;
}

static ink_result check_keys(reader *r, uint32_t object)
{
    enum { SMALL = 16 };
    const inki_token *keys[SMALL];
    uint32_t          count = 0;
    if (r->tokens[object].count > SMALL) return check_big_object(r, object);
    INKI_EACH_MEMBER(r->tokens, object, key) {
        const inki_token *token = &r->tokens[key];
        for (uint32_t i = 0; i < count; i++)
            if (inki_same(inki_token_text(keys[i]), inki_token_text(token))) return duplicate_key(r, token);
        keys[count++] = token;
    }
    return INK_DONE;
}

static ink_result close_container(reader *r)
{
    uint32_t    index = r->open;
    inki_token *container = &r->tokens[index];
    bool        object = container->type == INKI_TOKEN_OBJECT;
    if ((*r->at == '}') != object) return malformed(r, "a bracket does not match");
    r->at++;
    r->open = container->end;
    container->len = (uint32_t)(r->at - container->data);
    container->end = r->count;
    return object ? check_keys(r, index) : INK_DONE;
}

/* The tokens grow in the free area. */
static reader start_reader(inki_source *source, char *at, char *end, uint32_t line, inki_stream *stream)
{
    const ink_state *state = source->state;
    size_t           room = (state->high - state->low) / sizeof(inki_token);
    if (state->config.token_cap && room > state->config.token_cap) room = state->config.token_cap;
    if (room > INKI_NONE - 1) room = INKI_NONE - 1;
    return (reader){ source, at, end, (void *)(state->arena + state->low), 0, (uint32_t)room, INKI_NONE, line, stream,
                     INKI_NONE };
}

/* Moves the tokens to the top of the free area, so that the values can grow under them. */
static void lift_tokens(reader *r)
{
    ink_state *state = r->source->state;
    size_t     size = r->count * sizeof(inki_token);
    state->high -= size;
    r->tokens = memmove(state->arena + state->high, r->tokens, size);
}

/* Undoes lift_tokens, above the values made since. */
static void lower_tokens(reader *r)
{
    ink_state *state = r->source->state;
    size_t     size = r->count * sizeof(inki_token);
    state->high += size;
    reader low = start_reader(r->source, r->at, r->end, r->line, r->stream);
    r->tokens = memmove(low.tokens, r->tokens, size);
    r->room = low.room;
}

static bool opens_stream(const reader *r)
{
    return r->stream && r->open == 0 && r->tokens[0].type == INKI_TOKEN_OBJECT && *r->at == '[' &&
           inki_same(inki_token_text(&r->tokens[r->count - 1]), r->stream->key);
}

static ink_result read_value(reader *r, uint32_t nesting);

/* After a failed item the rest is only checked: bad JSON anywhere in the file is reported first. */
static ink_result stream_item(reader *r, uint32_t nesting)
{
    ink_state   *state = r->source->state;
    inki_stream *stream = r->stream;
    size_t       high = state->high;
    reader       item = start_reader(r->source, r->at, r->end, r->line, NULL);
    ink_result   result = read_value(&item, nesting);
    r->at = item.at;
    r->line = item.line;
    if (result != INK_DONE) return result;
    if (stream->result == INK_DONE) {
        lift_tokens(&item);
        stream->result = stream->read(&stream->source, item.tokens, 0);
    }
    state->high = high;
    if (stream->result == INK_FULL) {
        *r->source = stream->source;
        return INK_FULL;
    }
    return INK_DONE;
}

/* Stops right after the value. */
static ink_result read_value(reader *r, uint32_t nesting)
{
    enum { VALUE, FIRST_ITEM, KEY, FIRST_KEY, NEXT, FINISH } want = VALUE;
    uint32_t   deepest = r->source->state->config.depth_cap;
    ink_result result = INK_DONE;
    while (result == INK_DONE && want != FINISH) {
        skip_space(r);
        if (r->at == r->end) return malformed(r, "the text ends too early");

        char c = *r->at;
        if ((c == ']' || c == '}') && (want == NEXT || want == FIRST_ITEM || want == FIRST_KEY)) {
            bool was_streamed = r->streamed != INKI_NONE && r->open == r->streamed;
            result = close_container(r);
            if (result == INK_DONE && was_streamed) {
                lower_tokens(r);
                r->streamed = INKI_NONE;
            }
            nesting--;
            want = r->open == INKI_NONE ? FINISH : NEXT;
        } else if (want == NEXT) {
            if (c != ',') return malformed(r, "expected ',' or a closing bracket");
            r->at++;
            want = r->tokens[r->open].type == INKI_TOKEN_OBJECT ? KEY : VALUE;
        } else if (want == KEY || want == FIRST_KEY) {
            if (c != '"') return malformed(r, "expected a key in quotes");
            r->tokens[r->open].count++;
            result = read_scalar(r);
            if (result != INK_DONE) return result;
            skip_space(r);
            if (*r->at != ':') return malformed(r, "expected ':' after a key");
            r->at++;
            want = VALUE;
        } else if (r->open != INKI_NONE && r->open == r->streamed) {
            result = stream_item(r, nesting);
            want = NEXT;
        } else {
            if (r->open != INKI_NONE && r->tokens[r->open].type == INKI_TOKEN_ARRAY) r->tokens[r->open].count++;
            if (c == '{' || c == '[') {
                if (nesting >= deepest)
                    return inki_fail(r->source, r->line, INK_FULL, "nested deeper than %u levels", (unsigned)deepest);
                bool streams = opens_stream(r);
                result = add_token(r, c == '{' ? INKI_TOKEN_OBJECT : INKI_TOKEN_ARRAY, (ink_str){ r->at, 1 }, r->line);
                if (result != INK_DONE) return result;
                r->at++;
                nesting++;
                r->tokens[r->count - 1].end = r->open;
                r->open = r->count - 1;
                want = c == '{' ? FIRST_KEY : FIRST_ITEM;
                if (streams) {
                    lift_tokens(r);
                    r->streamed = r->open;
                }
            } else {
                result = read_scalar(r);
                want = r->open == INKI_NONE ? FINISH : NEXT;
            }
        }
    }
    return result;
}

ink_result inki_tokenize(inki_source *source, char *text, size_t length, uint32_t outer_depth, inki_stream *stream,
                         inki_token **tokens)
{
    reader     r = start_reader(source, text, text + length, source->from_file, stream);
    ink_result result = read_value(&r, outer_depth);
    if (result != INK_DONE) return result;
    skip_space(&r);
    if (r.at != r.end) return malformed(&r, "extra text after the JSON value");
    lift_tokens(&r);
    *tokens = r.tokens;
    return INK_DONE;
}

/* ---- objects with known keys ---- */

ink_result inki_read_object(inki_source *source, const inki_token *tokens, uint32_t object, const char *what,
                            const inki_key *keys, uint32_t key_count, uint32_t *found, uint32_t *others)
{
    static const char *const type_names[] = { "an object", "a list", "a string", "an integer", "a decimal", "a boolean" };
    if (tokens[object].type != INKI_TOKEN_OBJECT)
        return inki_fail(source, tokens[object].line, INK_MALFORMED, "%s must be an object", what);
    for (uint32_t i = 0; i < key_count; i++) found[i] = 0;
    if (others) *others = 0;

    INKI_EACH_MEMBER(tokens, object, key) {
        ink_str  name = inki_token_text(&tokens[key]);
        uint32_t i = 0;
        while (i < key_count && !inki_same(keys[i].name, name)) i++;
        if (i == key_count && others) {
            ++*others;
        } else if (i == key_count) {
            return inki_fail(source, tokens[key].line, INK_MALFORMED, "%s has no key '%.*s'", what, INKI_ARG(name));
        } else if (keys[i].type != INKI_TOKEN_ANY && keys[i].type != tokens[key + 1].type) {
            return inki_fail(source, tokens[key].line, INK_MALFORMED, "'%s' must be %s", keys[i].name.data,
                             type_names[keys[i].type]);
        } else {
            found[i] = key + 1;
        }
    }
    for (uint32_t i = 0; i < key_count; i++)
        if (keys[i].required && !found[i])
            return inki_fail(source, tokens[object].line, INK_MALFORMED, "%s needs the key '%s'", what, keys[i].name.data);
    return INK_DONE;
}

/* ---- writer ---- */

void inki_put(inki_writer *writer, const char *data, size_t len)
{
    if (writer->length <= writer->capacity && len <= writer->capacity - writer->length && len > 0)
        memcpy(writer->out + writer->length, data, len);
    writer->length += len;
}

void inki_put_cstr(inki_writer *writer, const char *text)
{
    inki_put(writer, text, strlen(text));
}

void inki_put_string(inki_writer *writer, ink_str text)
{
    static const char bytes[] = "\"\\\b\f\n\r\t", names[] = "\"\\bfnrt";
    inki_put(writer, "\"", 1);
    for (size_t i = 0; i < text.len;) {
        size_t start = i;
        while (i < text.len && (INKI_IS(text.data[i], INKI_PLAIN_CHAR) || (uint8_t)text.data[i] >= 0x80)) i++;
        inki_put(writer, text.data + start, i - start);
        if (i == text.len) break;
        char        escape[8];
        char        c = text.data[i++];
        const char *found = c ? strchr(bytes, c) : NULL;
        if (found)
            snprintf(escape, sizeof escape, "\\%c", names[found - bytes]);
        else
            snprintf(escape, sizeof escape, "\\u%04x", (unsigned)(uint8_t)c);
        inki_put_cstr(writer, escape);
    }
    inki_put(writer, "\"", 1);
}

static void put_decimal(inki_writer *writer, double number)
{
    char   text[40], clean[40];
    size_t length = 0;
    for (int precision = 15; precision <= 17; precision++) {
        double again;
        snprintf(text, sizeof text, "%.*g", precision, number);
        length = 0;
        for (const char *p = text; *p; p++) {
            if (INKI_IS(*p, INKI_DIGIT) || *p == '-' || *p == '+' || *p == 'e')
                clean[length++] = *p;
            else if (length > 0 && clean[length - 1] != '.')  /* the locale's point, maybe many bytes */
                clean[length++] = '.';
        }
        if (inki_parse_decimal((ink_str){ clean, length }, &again) && again == number) break;
    }
    inki_put(writer, clean, length);
}

void inki_put_value(inki_writer *writer, const ink_value *value)
{
    char text[24];
    switch (value->type) {
    case INK_TEXT:
        inki_put_string(writer, value->as.text);
        break;
    case INK_INTEGER:
        snprintf(text, sizeof text, "%lld", (long long)value->as.integer);
        inki_put_cstr(writer, text);
        break;
    case INK_DECIMAL:
        put_decimal(writer, value->as.decimal);
        break;
    case INK_BOOLEAN:
        inki_put_cstr(writer, value->as.boolean ? "true" : "false");
        break;
    case INK_LIST:
        inki_put(writer, "[", 1);
        for (uint32_t i = 0; i < value->as.list.count; i++) {
            if (i > 0) inki_put(writer, ", ", 2);
            inki_put_value(writer, &value->as.list.items[i]);
        }
        inki_put(writer, "]", 1);
        break;
    case INK_STRUCT:
        inki_put(writer, "{", 1);
        for (uint32_t i = 0; i < value->as.cells.count; i++) {
            if (i > 0) inki_put(writer, ", ", 2);
            inki_put_string(writer, value->as.cells.items[i].field->name);
            inki_put(writer, ": ", 2);
            inki_put_value(writer, value->as.cells.items[i].value);
        }
        inki_put(writer, "}", 1);
        break;
    }
}
