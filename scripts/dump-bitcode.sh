#!/usr/bin/env bash
# usage: dump-bitcode.sh <output-dir>
# Runs the crashing command once more, also writing the optimised bitcode that
# Julia hands to the LLVM backend (where LoopStrengthReduce runs):
# <output-dir>/sys.bc.a, an archive with one module per partition. replay.sh
# can then rerun the backend on it, on any machine.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/common.sh"
OUT=${1:-out}
mkdir -p "$OUT"
work=$(mktemp -d "${TMPDIR:-/tmp}/lsr-dump.XXXXXX")
# shellcheck disable=SC2086
JULIA_IMAGE_THREADS=$IMAGE_THREADS "$JULIA" $JULIA_FLAGS \
    --output-bc "$OUT/sys.bc.a" --output-o "$work/sys.o.a" -e 0 > "$OUT/dump-bitcode.log" 2>&1
rc=$?
rm -rf "$work"
cat "$OUT/dump-bitcode.log"
echo "dump-bitcode: exit $rc"
"$JULIA" --startup-file=no -e 'println(Base.GIT_VERSION_INFO.commit)' > "$OUT/sys.bc.a.commit"
ls -l "$OUT/sys.bc.a"
exit $rc
