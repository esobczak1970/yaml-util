#!/usr/bin/env bash
# Compatibility entry point; the root Makefile owns validation.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
exec make -C "$root" vet test "$@"
