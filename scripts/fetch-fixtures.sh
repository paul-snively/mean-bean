#!/usr/bin/env bash
# Materialize the pinned upstream test fixtures listed in fixtures.lock.
# Idempotent: skips work when the target is already fetched at the pinned hash.
# Two source modes (PLAN part 441):
#   mode=tarball (default): fetch the release asset and verify its sha256.
#   mode=ledger: the target was materialized from a board git checkout build (see
#   fixtures.lock); verify every file against tests/corpora/arena.sha256.tsv.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
lock="$root/fixtures.lock"
[ -f "$lock" ] || { echo "fetch-fixtures: fixtures.lock not found" >&2; exit 1; }

get() { sed -n "s/^$1=//p" "$lock" | head -n 1; }

mode="$(get mode)"; mode="${mode:-tarball}"
target="$(get target)"
dest="$root/$target"

if [ "$mode" = ledger ]; then
  commit="$(get commit)"
  ledger="$root/$(get ledger)"
  stamp="$dest/.pinned-$commit"
  if [ -e "$stamp" ]; then
    echo "fixtures: $target already materialized at commit ${commit:0:12} — verifying ledger"
  elif [ ! -d "$dest" ]; then
    # Part 448 (owner ruling 2026-12-23): transport fallback. The ledger stays canonical;
    # the release asset is a pinned COPY (board commit 270bb12 materialization), downloaded
    # and sha256-verified as a whole, then every extracted file is re-verified against
    # arena.sha256.tsv below — a bad asset fails the same ledger check as any bad tree.
    asset_url="$(get asset_url)"; asset_sha="$(get asset_sha256)"
    if [ -n "$asset_url" ] && [ -n "$asset_sha" ]; then
      echo "fixtures: $target missing; downloading pinned transport asset ${asset_url##*/}"
      tmpa="$(mktemp -d)"; trap 'rm -rf "$tmpa"' EXIT
      curl -fsSL -o "$tmpa/asset.tar.zstd" "$asset_url"
      echo "$asset_sha  $tmpa/asset.tar.zstd" | sha256sum -c --quiet
      mkdir -p "$dest"
      tar --zstd -xf "$tmpa/asset.tar.zstd" -C "$dest/.."
    else
      echo "fetch-fixtures: $target missing; this source materializes from a board checkout build" >&2
      echo "  (git clone leanprover/lean-kernel-arena at $commit, run the board build, copy the" >&2
      echo "  fixture tree per fixtures.lock; no release tarball covers this fixture set)" >&2
      exit 1
    fi
  fi
  [ -f "$ledger" ] || { echo "fetch-fixtures: ledger $ledger missing" >&2; exit 1; }
  (cd "$dest" && awk -F'\t' '!/^#/ && $1!="rel" {print $2 "  " $1}' "$ledger" | sha256sum -c --quiet)
  touch "$stamp"
  echo "fixtures: $target verified against ledger ($(find "$dest" -name '*.ndjson' | wc -l) ndjson files)"
  exit 0
fi

url="$(get url)"
sha256="$(get sha256)"
tag="$(get tag)"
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
