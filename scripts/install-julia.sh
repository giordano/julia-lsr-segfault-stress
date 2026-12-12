#!/usr/bin/env bash
# usage: install-julia.sh <tarball-url> <dir>
# Downloads and extracts a Julia build tarball into <dir>, and prints the path
# of its julia binary. On macOS, binaries without a valid signature (PR builds
# are unsigned) get an ad-hoc one, as juliaup does for PR builds: it changes the
# signature only, not the code.
set -eu
url=$1
dir=$2
mkdir -p "$dir"
echo "downloading $url" >&2
curl -fsSL --retry 3 "$url" | tar -xzf - -C "$dir" --strip-components=1
if [ "$(uname -s)" = Darwin ]; then
    signed=0
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        if ! codesign -v "$f" 2>/dev/null; then
            codesign --force --sign - "$f" >&2
            signed=$((signed + 1))
        fi
    done <<EOF
$(find "$dir" -type f \( -perm +111 -o -name '*.dylib' \) -not -path '*.dSYM/*')
EOF
    echo "ad-hoc signed $signed files" >&2
fi
echo "$dir/bin/julia"
