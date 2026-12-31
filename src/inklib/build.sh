#!/usr/bin/env bash
# Builds build/libinkwell.a.
#   build.sh        the library
#   build.sh test   the library, then the C tests with address and undefined-behavior checks
#   build.sh bench  the library, then only the large-file test, optimized and without the checks
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CC="${CC:-cc}"
MODE="${1:-lib}"
case "$MODE" in
    lib | test | bench) ;;
    *) echo "usage: build.sh [test|bench]" >&2; exit 1 ;;
esac
for tool in "$CC" ar; do
    command -v "$tool" >/dev/null || { echo "error: '$tool' is missing" >&2; exit 1; }
done

WARN=(-std=c99 -Wall -Wextra -Werror)
UNITS=(json schema merge edit)
OUT="$HERE/build"
mkdir -p "$OUT"
echo "*" > "$OUT/.gitignore"

objects=()
sources=()
for unit in "${UNITS[@]}"; do
    "$CC" "${WARN[@]}" -O2 -fPIC -c "$HERE/src/$unit.c" -o "$OUT/$unit.o"
    objects+=("$OUT/$unit.o")
    sources+=("$HERE/src/$unit.c")
done
rm -f "$OUT/libinkwell.a"
ar rcs "$OUT/libinkwell.a" "${objects[@]}"
echo "built $OUT/libinkwell.a"
[ "$MODE" = lib ] && exit 0

# The tests are beside the library, or in the tree that embeds it.
TESTS="$HERE/tests/test_inklib.c"
[ -f "$TESTS" ] || TESTS="$HERE/../../tests/inklib/test_inklib.c"

if [ "$MODE" = test ]; then
    "$CC" "${WARN[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -I"$HERE/src" \
        "${sources[@]}" "$TESTS" -o "$OUT/test_inklib"
    # One test needs a locale with a decimal comma, which few machines have.
    if command -v localedef >/dev/null; then
        mkdir -p "$OUT/locale"
        localedef -i de_DE -f UTF-8 "$OUT/locale/de_DE.UTF-8" 2>/dev/null || true
        export LOCPATH="$OUT/locale"
    fi
    # Each group is a process of its own, so they can run at the same time.
    jobs=()
    for group in rules files schemas memory0 memory1 memory2 memory3 scale; do
        "$OUT/test_inklib" "$group" &
        jobs+=($!)
    done
    failed=0
    for job in "${jobs[@]}"; do wait "$job" || failed=1; done
    [ "$failed" = 0 ] || { echo "error: tests failed" >&2; exit 1; }
    echo "all tests passed"
else
    "$CC" "${WARN[@]}" -O2 -I"$HERE/src" "$TESTS" "$OUT/libinkwell.a" -o "$OUT/bench_inklib"
    "$OUT/bench_inklib" bench
fi
