#!/usr/bin/env bash
# usage: fetch-llvm.sh <dir>
# Downloads the LLVM_full build (with llc) that matches the libLLVM of the Julia
# under test, and prints the path of its llc.
# Override the version with LLVM_VERSION=23.1.4+3.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/common.sh"
dir=${1:-llvm}
ver=${LLVM_VERSION:-$("$JULIA" --startup-file=no -e 'using libLLVM_jll; print(pkgversion(libLLVM_jll))')}
case "$OS-$(uname -m)" in
    macos-x86_64) plat=x86_64-apple-darwin ;;
    macos-arm64) plat=aarch64-apple-darwin ;;
    linux-x86_64) plat=x86_64-linux-gnu-cxx11 ;;
    *) echo "unsupported platform" >&2; exit 2 ;;
esac
url="https://github.com/JuliaBinaryWrappers/LLVM_full_jll.jl/releases/download/LLVM_full-v$ver/LLVM_full.v${ver%+*}.$plat.tar.gz"
mkdir -p "$dir"
echo "fetching $url" >&2
curl -fsSL "$url" | tar -xzf - -C "$dir"
echo "$ver" > "$dir/VERSION"
echo "$dir/tools/llc"
