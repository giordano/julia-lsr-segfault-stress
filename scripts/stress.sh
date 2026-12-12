#!/usr/bin/env bash
# Runs the command of the crashing `--strip-metadata` test over and over, and
# keeps everything about the runs that fail.
#
# Environment:
#   JULIA          julia executable (default: julia)
#   OUT            output directory (default: out)
#   DURATION       start no new run after this many seconds (default: 3600);
#                  runs in progress then finish, which takes up to one run longer
#   MAX_ITERS      stop after this many runs (default: unlimited)
#   PARALLEL       runs at the same time (default: 1)
#   IMAGE_THREADS  JULIA_IMAGE_THREADS for each run (default: 10, as in CI)
#   CPU_TARGET     -C argument (default: native)
#   MALLOC_MODE    default | scribble (see common.sh)
#   STOP_ON_CRASH  1 to stop after the first failure (default: 0)
#
# Output in $OUT:
#   results.tsv            one line per run: id, seconds, exit code, max RSS, first error line
#   failures/<id>/         full output of every failed run, plus crash reports
#   summary.txt            totals
# Exits with 1 if any run failed.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/common.sh"

OUT=${OUT:-out}
DURATION=${DURATION:-3600}
MAX_ITERS=${MAX_ITERS:-1000000000}
PARALLEL=${PARALLEL:-1}
STOP_ON_CRASH=${STOP_ON_CRASH:-0}

# One run; called by the worker loops below as `stress.sh --one <id>`.
if [ "${1:-}" = "--one" ]; then
    id=$2
    [ -e "$OUT/STOP" ] && exit 0
    work=$(mktemp -d "${TMPDIR:-/tmp}/lsr-stress.XXXXXX")
    log=$work/output.txt
    envv="JULIA_IMAGE_THREADS=$IMAGE_THREADS $(malloc_env | tr '\n' ' ')"
    start=$(date +%s)
    # shellcheck disable=SC2086
    env $envv /usr/bin/time $(time_flag) "$JULIA" $JULIA_FLAGS \
        --output-o "$work/sys.o.a" -e 0 > "$log" 2>&1
    rc=$?
    secs=$(( $(date +%s) - start ))
    rss=$(grep -i "maximum resident set size" "$log" | head -1 | sed 's/^[^0-9]*//; s/[^0-9]*$//')
    err=$(grep -m1 -E "signal [0-9]+|Assertion|LLVM ERROR|ERROR:|Abort|terminate" "$log" | tr '\t' ' ' | cut -c1-200)
    printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$secs" "$rc" "${rss:-?}" "$err" >> "$OUT/results.tsv"
    if [ "$rc" -ne 0 ] || [ -n "$err" ]; then
        d=$OUT/failures/$id
        mkdir -p "$d"
        cp "$log" "$d/"
        echo "$envv $JULIA $JULIA_FLAGS --output-o sys.o.a -e 0" > "$d/command.txt"
        # macOS writes a crash report, with every thread's stack, when a
        # process dies from a signal.
        if [ "$OS" = macos ]; then
            sleep 5
            for dir in "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports; do
                [ -d "$dir" ] && find "$dir" -newer "$OUT/.start" \( -name '*julia*' -o -name '*.ips' -o -name '*.crash' \) \
                    -exec cp {} "$d/" \; 2>/dev/null
            done
        fi
        echo "run $id FAILED (exit $rc): $err"
        [ "$STOP_ON_CRASH" = 1 ] && touch "$OUT/STOP"
    else
        echo "run $id ok (${secs}s)"
    fi
    rm -rf "$work"
    exit 0
fi

mkdir -p "$OUT/failures"
rm -f "$OUT/STOP"
touch "$OUT/.start"
printf 'id\tseconds\texit\tmax_rss\terror\n' > "$OUT/results.tsv"
malloc_env > /dev/null || exit 2
echo "stress: $JULIA_FLAGS, IMAGE_THREADS=$IMAGE_THREADS, MALLOC_MODE=${MALLOC_MODE:-default}, PARALLEL=$PARALLEL, DURATION=${DURATION}s"

DEADLINE=$(( $(date +%s) + DURATION ))
export JULIA OUT IMAGE_THREADS CPU_TARGET MALLOC_MODE STOP_ON_CRASH DEADLINE
# PARALLEL worker loops; worker w does runs w, w + PARALLEL, w + 2 PARALLEL...
# No run starts after the deadline, but the ones in progress finish.
worker() {
    id=$1
    while [ "$id" -le "$MAX_ITERS" ] && [ "$(date +%s)" -lt "$DEADLINE" ] && [ ! -e "$OUT/STOP" ]; do
        "$here/stress.sh" --one "$id"
        id=$((id + PARALLEL))
    done
}
w=1
while [ "$w" -le "$PARALLEL" ]; do
    worker "$w" &
    w=$((w + 1))
done
wait

runs=$(( $(wc -l < "$OUT/results.tsv") - 1 ))
failed=$(ls "$OUT/failures" | wc -l | tr -d ' ')
{
    echo "runs: $runs"
    echo "failed: $failed"
    awk -F'\t' 'NR > 1 { s += $2; n++ } END { if (n) printf "mean seconds per run: %.0f\n", s / n }' "$OUT/results.tsv"
    [ "$failed" -gt 0 ] && cut -f1,3,5 "$OUT/results.tsv" | awk -F'\t' 'NR > 1 && ($2 != 0 || $3 != "")'
} | tee "$OUT/summary.txt"
[ "$failed" -eq 0 ]
