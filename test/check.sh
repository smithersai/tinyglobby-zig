#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
zig fmt --check build.zig build.zig.zon src examples test
zig build test --summary all
(cd test/consumer && zig build test --summary all)
work="$(mktemp -d)"
mkdir -p .zig-cache
mkdir .zig-cache/tiny-fixtures || { rmdir "$work"; exit 1; }
trap 'rm -rf "$work" .zig-cache/tiny-fixtures; rm -f test/vectors.json' EXIT
fetch() {
    local name="$1" version="$2" digest="$3" target="$work/node_modules/$1"
    mkdir -p "$target"
    curl -fsSL "https://registry.npmjs.org/$name/-/$name-$version.tgz" -o "$work/pkg.tgz"
    if [[ "$(openssl dgst -sha512 -binary "$work/pkg.tgz" | openssl base64 -A)" != "$digest" ]]; then
        echo "Integrity check failed for $name $version" >&2
        exit 1
    fi
    tar -xzf "$work/pkg.tgz" -C "$target" --strip-components=1
}
fetch fdir 6.5.0 'tIbYtZbucOs0BRGqPJkshJUYdL+SDH7dVM8gjy+ERp3WAUjLEFJE+02kanyHtwjWOnwrKYBiwAmM0p4kLJAnXg=='
fetch picomatch 4.0.7 'qcJu88Q2IWqJsDD529JKMdwGm/dvInW4HvQnRwiH9JtihJvzGOscDtHE3x1pBKeUOTysQ8kVmLnJ2kJu7yhcGA=='
fetch tinyglobby 0.2.17 'wXR/dYpcqKmfWpEdZjiKJOwCNFndD0DMnrW/cYjVGttEkBfVgcLFHoNrlj47mjOVic9yyNu65alsgF4NQyTa2g=='
node test/oracle.cjs "$work/node_modules/tinyglobby"
zig build differential --summary all
