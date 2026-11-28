#!/usr/bin/env bash
# Firewall: bean's audited footprint must build with bare ocamlopt —
# Stdlib plus the kernel only, no dune/findlib/OPAM packages involved.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
kernel="$root/kernel/kernel.ml"
bean_backend="$root/bean/bean_backend.ml"
bean_scanner="$root/bean/bean_scanner.ml"
bean="$root/bean/bean.ml"

if [ ! -f "$kernel" ] || [ ! -f "$bean_backend" ] || [ ! -f "$bean_scanner" ] || [ ! -f "$bean" ]; then
  # A missing audited source is a CI failure, not a skip: a firewall that
  # passes when the audited artifact is absent is worse than no firewall.
  echo "ocamlopt-check: kernel/kernel.ml, bean/bean_backend.ml, bean/bean_scanner.ml and/or bean/bean.ml MISSING" >&2
  exit 1
fi

tmp="$(mktemp -d)"
cp "$kernel" "$bean_backend" "$bean_scanner" "$bean" "$tmp"/
( cd "$tmp" && ocamlopt -O2 -o bean kernel.ml bean_backend.ml bean_scanner.ml bean.ml )
echo "ocamlopt-check: bean built with bare ocamlopt (no -I flags, no findlib)"
rm -rf "$tmp"
