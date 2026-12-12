#!/usr/bin/env bash
# Reruns Julia's backend (`llc`), where LoopStrengthReduce crashed, on the
# optimised partitions written by dump-bitcode.sh, over and over. Unlike Julia,
# llc prints LLVM's own crash stack ("Running pass 'Loop Strength Reduction' on
# function ..."), which names the function being compiled.
#
# Environment:
#   LLC        llc executable (required); an ASan build of LLVM is best
#   BC         sys.bc.a from dump-bitcode.sh (required)
#   OUT        output directory (default: replay-out)
#   DURATION   stop starting new rounds after this many seconds (default: 1800)
#   MAX_ROUNDS stop after this many rounds (default: unlimited)
#   JOBS       llc processes at the same time (default: number of CPUs)
#   LLC_FLAGS  default: -O2 -relocation-model=pic (Julia's backend at -O2)
#
# Every partition that fails is kept in $OUT/failures/, with llc's output and the
# .bc file itself, which reproduces the crash on its own if it is deterministic.
# Exits with 1 if anything failed.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/common.sh"
OUT=${OUT:-replay-out}
LLC_FLAGS=${LLC_FLAGS:--O2 -relocation-model=pic}

if [ "${1:-}" = "--one" ]; then
    round=$2; bc=$3
    # macOS strips DYLD_* variables when it starts system binaries such as xargs
    # and bash, so the library path travels as LLC_LIBPATH.
    [ -n "${LLC_LIBPATH:-}" ] && export DYLD_FALLBACK_LIBRARY_PATH="$LLC_LIBPATH"
    log=$(mktemp "${TMPDIR:-/tmp}/lsr-llc.XXXXXX")
    # shellcheck disable=SC2086
    "$LLC" $LLC_FLAGS -filetype=obj "$bc" -o /dev/null > "$log" 2>&1
    rc=$?
    name=$(basename "$bc" .bc | tr '#' '_')
    if [ "$rc" -ne 0 ] || grep -q "ERROR: AddressSanitizer" "$log"; then
        d=$OUT/failures/round${round}_$name
        mkdir -p "$d"
        cp "$log" "$d/llc-output.txt"
        cp "$bc" "$d/"
        echo "$LLC $LLC_FLAGS -filetype=obj $(basename "$bc") -o /dev/null" > "$d/command.txt"
        echo "round $round $name FAILED (exit $rc): $(grep -m1 -E "Running pass|ERROR|signal|Assertion" "$log")"
    fi
    rm -f "$log"
    exit 0
fi

: "${LLC:?set LLC to an llc executable}" "${BC:?set BC to a sys.bc.a}"
DURATION=${DURATION:-1800}
MAX_ROUNDS=${MAX_ROUNDS:-1000000000}
JOBS=${JOBS:-$(ncpu)}
export LLC LLC_FLAGS OUT
# Let llc find libLLVM's own dependencies (zlib, zstd) in Julia's lib folder.
if [ "$OS" = macos ]; then
    jlib=$("$JULIA" --startup-file=no -e 'print(joinpath(Sys.BINDIR, Base.LIBDIR))' 2>/dev/null || true)
    [ -n "$jlib" ] && export LLC_LIBPATH="$jlib:$jlib/julia" DYLD_FALLBACK_LIBRARY_PATH="$jlib:$jlib/julia"
fi

mkdir -p "$OUT/failures"
parts=$OUT/partitions
rm -rf "$parts"; mkdir -p "$parts"
bc_abs=$(cd "$(dirname "$BC")" && pwd)/$(basename "$BC")
(cd "$parts" && ar x "$bc_abs")
ls "$parts" | grep -c '^text_opt' | sed 's/^/partitions: /'
"$LLC" --version | head -3

deadline=$(( $(date +%s) + DURATION ))
r=0
while [ "$r" -lt "$MAX_ROUNDS" ] && [ "$(date +%s)" -lt "$deadline" ]; do
    r=$((r + 1))
    start=$(date +%s)
    find "$parts" -name 'text_opt*.bc' | sed "s|^|$r |" | xargs -n 2 -P "$JOBS" "$here/replay.sh" --one
    echo "round $r: $(( $(date +%s) - start ))s, failures so far: $(ls "$OUT/failures" | wc -l | tr -d ' ')"
done
rm -rf "$parts"
failed=$(ls "$OUT/failures" | wc -l | tr -d ' ')
printf 'rounds: %s\nfailed partitions: %s\n' "$r" "$failed" | tee "$OUT/summary.txt"
[ "$failed" -eq 0 ]
