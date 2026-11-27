#!/usr/bin/env bash
# Materialize the pinned upstream test fixtures listed in fixtures.lock.
# Idempotent: skips work when the target is already fetched at the pinned hash.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
lock="$root/fixtures.lock"
[ -f "$lock" ] || { echo "fetch-fixtures: fixtures.lock not found" >&2; exit 1; }

get() { sed -n "s/^$1=//p" "$lock" | head -n 1; }

url="$(get url)"
sha256="$(get sha256)"
target="$(get target)"
tag="$(get tag)"
dest="$root/$target"
stamp="$dest/.pinned-$sha256"

if [ -e "$stamp" ]; then
  echo "fixtures: $target already pinned at $tag (${sha256:0:12}...) — nothing to do"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "fixtures: fetching $tag -> $target"
curl -fsSL --retry 3 -o "$tmp/fixtures.tar.gz" "$url"
printf '%s  %s\n' "$sha256" "$tmp/fixtures.tar.gz" | sha256sum -c - >/dev/null

rm -rf "$dest"
mkdir -p "$dest"
tar -xzf "$tmp/fixtures.tar.gz" -C "$dest"
touch "$stamp"
echo "fixtures: ok ($(find "$dest" -name '*.ndjson' | wc -l) ndjson files under $target)"
