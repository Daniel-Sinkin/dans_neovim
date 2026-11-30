#!/usr/bin/env bash
# Builds treesitter parsers into ./parser and fetches matching queries into ./queries.
# Revisions are the pair that nvim-treesitter pins together, bump them together.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
queries_rev="52773f0d13a0c11d0c3ef33c14ab6ecc1c17148b"
queries_url="https://raw.githubusercontent.com/nvim-treesitter/nvim-treesitter/$queries_rev/runtime/queries"

# lang repo revision
parsers=(
    "cpp tree-sitter/tree-sitter-cpp c009222808634c1014f82438d4883753516a2c24"
)

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$root/parser"

for entry in "${parsers[@]}"; do
    read -r lang repo rev <<< "$entry"
    echo "building $lang"
    curl -fsSL "https://github.com/$repo/archive/$rev.tar.gz" | tar -xz -C "$tmp"
    src="$tmp/$(basename "$repo")-$rev/src"
    sources=("$src/parser.c")
    if [ -f "$src/scanner.c" ]; then sources+=("$src/scanner.c"); fi
    cc -shared -fPIC -O2 -I "$src" "${sources[@]}" -o "$root/parser/$lang.so"

    mkdir -p "$root/queries/$lang"
    for query in highlights injections; do
        curl -fsSL "$queries_url/$lang/$query.scm" -o "$root/queries/$lang/$query.scm"
    done
done
