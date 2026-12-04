#!/usr/bin/env bash
# Regenerate the committed JTD validators in generated/ from the schemas in
# schemas/.
#
# Uses jtd-codegen from prompt-cult/json-type-definition-RFC-8927
# release/0.5.0 (https://github.com/prompt-cult/json-type-definition-RFC-8927
# — see skills/skill-mjs.md in that repository for the upstream workflow).
#
# The upstream emitter outputs a plain ES module with no header. This repo
# type-checks the whole tree with `tsc --noEmit` (strict + checkJs), which
# flags the generated validators' dynamic indexing (TS7006), so a
# `// @ts-nocheck` header is prepended to every emitted file.
#
# Usage:
#   JTD_CODEGEN=/path/to/jtd-codegen ./scripts/regenerate-validators.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
JTD="${JTD_CODEGEN:-jtd-codegen}"
SCRATCH="$ROOT/.tmp/validators-regen"

if ! command -v "$JTD" >/dev/null 2>&1; then
  echo "error: jtd-codegen not found (set JTD_CODEGEN to its path)" >&2
  exit 1
fi

mkdir -p "$ROOT/generated" "$SCRATCH"

for schema in "$ROOT"/schemas/*.jtd.json; do
  stem="$(basename "$schema" .jtd.json)"
  { printf '// @ts-nocheck\n'; "$JTD" --target js "$schema"; } > \
    "$SCRATCH/$stem.mjs"
  mv "$SCRATCH/$stem.mjs" "$ROOT/generated/$stem.mjs"
  echo "regenerated generated/$stem.mjs from $(basename "$schema")"
done
