#!/usr/bin/env bash
# usage: sysinfo.sh <output-dir>
# Records the machine and the Julia build being tested.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/common.sh"
OUT=${1:-out}
mkdir -p "$OUT"
{
    echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    uname -a
    if [ "$OS" = macos ]; then
        sw_vers
        sysctl -n machdep.cpu.brand_string
        sysctl hw.ncpu hw.memsize
        sysctl -n machdep.cpu.features machdep.cpu.leaf7_features 2>/dev/null
    else
        grep -m1 "model name" /proc/cpuinfo
        echo "cpus: $(nproc)"
        free -g
    fi
    echo "ulimit -s: $(ulimit -s)"
    echo "IMAGE_THREADS=$IMAGE_THREADS CPU_TARGET=$CPU_TARGET MALLOC_MODE=${MALLOC_MODE:-default}"
    echo "julia: $(command -v "$JULIA")"
    "$JULIA" --startup-file=no -e '
        using InteractiveUtils
        println("commit: ", Base.GIT_VERSION_INFO.commit)
        println("branch: ", Base.GIT_VERSION_INFO.branch)
        println("image: ", unsafe_string(Base.JLOptions().image_file))
        versioninfo(verbose=false)'
} > "$OUT/sysinfo.txt" 2>&1
cat "$OUT/sysinfo.txt"
