# Stress test for an LLVM LoopStrengthReduce segfault in Julia's image compilation

In the CI of [JuliaLang/julia#65654](https://github.com/JuliaLang/julia/pull/65654)
(build 7483, commit `c88b79cb29`), the job `:macos: test x86_64-apple-darwin`
segfaulted in the `--strip-metadata` test of `test/cmdlineargs.jl`, which
re-emits the whole system image:

```
julia -C native -J sys.dylib --depwarn=error --check-bounds=yes -g1 -q --startup-file=no \
      --strip-metadata -t1,0 --output-o sys.o.a -e 0
```

The crash was on an image compilation thread, in
`LSRInstance::GenerateAllReuseFormulae` (LLVM 23.1.4), while a
`std::set<std::pair<size_t, Immediate>>` was being freed. A retry of the same
job passed, and the crash hasn't been reproduced on Linux, including under
AddressSanitizer with an instrumented LLVM. This repository tries to catch it
on Intel macs, comparing the PR build with a control build.

## What runs

`.github/workflows/stress-intel-mac.yml` (manual trigger only) runs on an Intel
macOS runner (`macos-15-intel` by default):

- **`stress`** (4 jobs: PR build and control build × two malloc modes): runs the
  command above in a loop for `stress_minutes`, with `parallel` runs at a time.
  The `scribble` mode sets `MallocScribble`, `MallocPreScribble` and
  `MallocGuardEdges`, so use-after-free reads see garbage instead of stale but
  valid data.
- **`replay`** (1 job, the PR build then the control build): writes the
  optimised bitcode that Julia hands to the LLVM backend (`--output-bc`, the
  input to the pass that crashed), then reruns the backend on each partition
  with the matching `llc` from `LLVM_full_jll`, for `replay_minutes` per build. If LSR crashes in `llc`, LLVM's own
  crash handler names the function being compiled, and the partition's `.bc` is
  kept as a reproducer.

By default the builds are the one whose CI crashed (`c88b79cb29`, CI's own
macOS x86_64 artifact) and its base on master (`000fa07228`, from the nightly
server), so they differ only by the PR's change. Downloaded builds without a
valid signature get an ad-hoc one. Leave `pr_build_url` or `control_build_url`
empty to use juliaup instead: channel `pr<pr>` (the PR's latest successful CI
build, which moves when the PR is updated) or `control_channel`. Each job
records the commit it tested in `sysinfo.txt`.

The code is compiled for `-C skylake`. CI used `-C native` on a Skylake
i7-8700B; the runners have the same CPU and expose its features, but Julia
names their CPU ivybridge, which would change LLVM's cost model.

A job fails (red) if any run failed. All of its data is uploaded either way.

## Running it

Push this repository to GitHub, then:

```sh
gh workflow run stress-intel-mac.yml
```

The defaults are the intended setup. Inputs: `pr_build_url`, `control_build_url`,
`pr`, `control_channel`, `stress_minutes` (300), `replay_minutes` (140 per build),
`parallel` (2), `image_threads` (10, like the crashing job), `cpu_target`
(`skylake`), `runner` (`macos-15-intel`).

### How long the jobs take

GitHub-hosted jobs can run for at most 6 hours; these time out after 350
minutes. The minutes are deadlines for *starting* runs or rounds: the ones in
progress then finish.

- `stress`: about 5 minutes of setup, then `stress_minutes`, then at most one
  more run, then the upload. With the defaults that's roughly 5 h 10 min to
  5 h 30 min.
- `replay`: for each build, setup, one image build with `--output-bc`, the
  `llc` download, `replay_minutes` and one more round; then the uploads of the
  two `sys.bc.a` (about 180 MB each). Roughly 5 h 10 min in all.

On the runners (4 cores of an i7-8700B), a replay round takes about a minute.
The length of a stress run will be in `results.tsv`; expect a few minutes, more
with 2 runs at a time and in the `scribble` mode.

Notes:

- That's 5 jobs, the free plan's limit of concurrent macOS jobs, so they all
  start at once. Don't start a second run before the first one ends: its jobs
  would queue.
- macOS minutes are free on public repositories; on private ones they are
  billed at a higher rate than Linux minutes.
- An image build takes about 4.3 GB of memory with 10 threads; the runners have
  about 14 GB, so keep `parallel` at 2 or less.

## Artifacts

- `stress-<build>-malloc-<mode>/`
  - `sysinfo.txt`: machine, macOS version, Julia commit and `versioninfo()`.
  - `results.tsv`: one line per run (seconds, exit code, max RSS in bytes, first error line).
  - `summary.txt`: totals.
  - `failures/<run>/`: full output of each failed run, the command, and any macOS
    crash report (`.ips`, with every thread's stack) found after the run.
- `replay-<build>/`
  - `sys.bc.a` and `sys.bc.a.commit`: the optimised bitcode and the commit that wrote it.
  - `dump-bitcode.log`, `sysinfo.txt`, `summary.txt`.
  - `failures/round<R>_<partition>/`: `llc`'s output, the command, and the partition's `.bc`.

## Running the scripts elsewhere

The scripts work on macOS and Linux, with bash 3.2 or later. Set `JULIA` to the
julia binary (not juliaup's launcher):

```sh
export JULIA=/path/to/julia
scripts/sysinfo.sh out
OUT=out DURATION=3600 PARALLEL=2 scripts/stress.sh
OUT=out MALLOC_MODE=scribble MAX_ITERS=5 scripts/stress.sh
scripts/dump-bitcode.sh out
LLC=$(scripts/fetch-llvm.sh llvm) BC=out/sys.bc.a OUT=replay-out DURATION=600 scripts/replay.sh
```

On an Apple Silicon mac, the x86_64 build can run under Rosetta 2. Use `arch
-x86_64` and `CPU_TARGET=skylake` (AVX2 under Rosetta needs macOS 15 or later).

### Replaying the macOS bitcode with AddressSanitizer on Linux

`sys.bc.a` from a `replay-pr` artifact can be replayed on Linux with an
ASan-instrumented `llc`, which catches memory errors even when they don't crash.
To build one, use Julia's `contrib/asan/build.sh` recipe with these changes to
`Make.user.asan`, so that LLVM itself is built from source with ASan:

```make
USE_BINARYBUILDER_LLVM=0
LLVM_SANITIZE=1
```

Then:

```sh
ASAN_OPTIONS=detect_leaks=0:quarantine_size_mb=1024 \
  LLC=<asan-build>/usr/tools/llc BC=sys.bc.a OUT=replay-asan DURATION=3600 scripts/replay.sh
```

A replay of all partitions takes about 20 s under ASan on a large machine.
