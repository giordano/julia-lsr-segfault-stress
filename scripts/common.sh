# Shared settings, sourced by the other scripts. Compatible with the bash 3.2
# that ships with macOS.

JULIA=${JULIA:-julia}
# Image compilation threads (JULIA_IMAGE_THREADS). The crashing CI job left it
# unset with JULIA_CPU_THREADS=10 on a 12-core mac, which gives 10 threads.
IMAGE_THREADS=${IMAGE_THREADS:-10}
# The crashing test runs with `-C native`; CI's mac was a Skylake i7-8700B.
CPU_TARGET=${CPU_TARGET:-native}

# The system image to re-emit. It must be passed explicitly: with --output-o and
# no -J, julia tries to bootstrap from boot.jl.
IMAGE=${IMAGE:-$("$JULIA" --startup-file=no -e 'print(unsafe_string(Base.JLOptions().image_file))')}
export IMAGE

# Flags of the `--strip-metadata` test in test/cmdlineargs.jl that crashed in
# CI: it re-emits the whole system image with these options.
JULIA_FLAGS="-C $CPU_TARGET -J$IMAGE --depwarn=error --check-bounds=yes -g1 -q --startup-file=no --strip-metadata -t1,0"

case "$(uname -s)" in
    Darwin) OS=macos ;;
    Linux) OS=linux ;;
    *) echo "unsupported OS: $(uname -s)" >&2; exit 2 ;;
esac

ncpu() {
    if [ "$OS" = macos ]; then sysctl -n hw.ncpu; else nproc; fi
}

# Environment for MALLOC_MODE, printed one assignment per line.
#   default:  nothing
#   scribble: freed memory is overwritten, so use-after-free reads see garbage
#             (macOS: MallocScribble & co.; Linux: glibc's malloc debug library)
malloc_env() {
    case "${MALLOC_MODE:-default}" in
        default) ;;
        scribble)
            if [ "$OS" = macos ]; then
                echo MallocScribble=1
                echo MallocPreScribble=1
                echo MallocGuardEdges=1
            else
                echo LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libc_malloc_debug.so.0
                echo GLIBC_TUNABLES=glibc.malloc.check=3:glibc.malloc.perturb=165
            fi ;;
        *) echo "unknown MALLOC_MODE: $MALLOC_MODE" >&2; return 1 ;;
    esac
}

# Maximum RSS line printed by /usr/bin/time (bytes on macOS, KB on Linux).
time_flag() {
    if [ "$OS" = macos ]; then echo -l; else echo -v; fi
}
