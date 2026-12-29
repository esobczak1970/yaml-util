#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
MODE=${1:---check}
if [[ $# -gt 1 || ( "$MODE" != --check && "$MODE" != --install ) ]]; then
    echo 'Usage: scripts/EnsureGoToolchain.sh [--check|--install]' >&2
    exit 2
fi
GO_VERSION=$(tr -d '[:space:]' < "$ROOT/.go-version")
[[ "$GO_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid pinned Go version.' >&2; exit 1; }

# Never trigger Go's automatic toolchain download while selecting a local
# installation. Verify the returned GOROOT's own executable as well as PATH.
verified_root() {
    local root="$1" actual
    [[ "$root" = /* && -x "$root/bin/go" ]] || return 1
    actual=$(env GOTOOLCHAIN=local GOROOT="$root" "$root/bin/go" env GOVERSION 2>/dev/null) || return 1
    [[ "$actual" == "go$GO_VERSION" ]]
}
installed=$(command -v go || true)
if [[ -n "$installed" ]]; then
    actual=$(env -u GOROOT GOTOOLCHAIN=local "$installed" env GOVERSION 2>/dev/null || true)
    if [[ "$actual" == "go$GO_VERSION" ]]; then
        candidate=$(env -u GOROOT GOTOOLCHAIN=local "$installed" env GOROOT 2>/dev/null || true)
        if verified_root "$candidate"; then
            printf '%s\n' "$candidate"
            exit 0
        fi
    fi
fi
# Match CIP's shared managed layout. Neither ordinary selection nor a
# mismatched cache may create, download, replace or delete a compiler.
INSTALL_ROOT="${GO_TOOLCHAIN_INSTALL_ROOT:-$HOME/.local/go-toolchains}"
[[ "$INSTALL_ROOT" = /* ]] || { echo 'GO_TOOLCHAIN_INSTALL_ROOT must be absolute.' >&2; exit 1; }
TOOLCHAIN_DIR="$INSTALL_ROOT/go-$GO_VERSION"
if verified_root "$TOOLCHAIN_DIR"; then
    printf '%s\n' "$TOOLCHAIN_DIR"
    exit 0
fi
if [[ -e "$TOOLCHAIN_DIR" || -L "$TOOLCHAIN_DIR" ]]; then
    echo 'Cached Go toolchain does not match the pinned version; refusing to use it.' >&2
    exit 1
fi
# An exact older-layout cache should not trigger a duplicate download. Leave
# it intact so older checkouts can still use it; prefer the canonical cache.
LEGACY_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/cip/go$GO_VERSION/go"
if verified_root "$LEGACY_ROOT"; then
    printf '%s\n' "$LEGACY_ROOT"
    exit 0
fi
if [[ "$MODE" != --install ]]; then
    echo "Go $GO_VERSION unavailable locally; run make toolchain-setup explicitly." >&2
    exit 1
fi
OS=$(uname -s | tr '[:upper:]' '[:lower:]')
case "$OS" in darwin|linux) ;; *) echo 'Unsupported Go platform.' >&2; exit 1;; esac
case "$(uname -m)" in
    x86_64|amd64) ARCH=amd64 ;;
    aarch64|arm64) ARCH=arm64 ;;
    *) echo 'Unsupported Go architecture.' >&2; exit 1 ;;
esac
mkdir -p "$INSTALL_ROOT"
LOCK="$INSTALL_ROOT/.go-$GO_VERSION.install.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    echo 'Go toolchain installation is already locked; retry after it finishes.' >&2
    exit 1
fi
STAGE=''
cleanup() {
    if [[ -n "$STAGE" ]]; then rm -rf -- "$STAGE"; fi
    rmdir "$LOCK"
}
trap cleanup EXIT
# Recheck after acquiring the lock, and never replace another installation.
if verified_root "$TOOLCHAIN_DIR"; then
    printf '%s\n' "$TOOLCHAIN_DIR"
    exit 0
fi
[[ ! -e "$TOOLCHAIN_DIR" && ! -L "$TOOLCHAIN_DIR" ]] || { echo 'Go cache destination changed during installation.' >&2; exit 1; }
STAGE=$(mktemp -d "$INSTALL_ROOT/.go-$GO_VERSION.stage.XXXXXXXX")
TARBALL="go$GO_VERSION.$OS-$ARCH.tar.gz"
URL="https://go.dev/dl/$TARBALL"
CHECKSUM_URL="https://go.dev/dl/?mode=json&include=all"

echo "Fetching Go checksums..." >&2
EXPECTED_SHA=$(curl -fsSL "$CHECKSUM_URL" | grep -F -A 10 "\"filename\": \"$TARBALL\"" | grep -m1 '"sha256":' | cut -d'"' -f4)
if [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
    echo "Could not find checksum for $TARBALL" >&2
    exit 1
fi

TMP_FILE="$STAGE/$TARBALL"
echo "Downloading Go $GO_VERSION for $OS-$ARCH..." >&2
curl -fsSL "$URL" -o "$TMP_FILE"

if command -v shasum >/dev/null 2>&1; then
    ACTUAL_SHA=$(shasum -a 256 "$TMP_FILE" | awk '{print $1}')
else
    ACTUAL_SHA=$(sha256sum "$TMP_FILE" | awk '{print $1}')
fi
if [[ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]]; then
    echo "Checksum mismatch for $TARBALL; refusing to install." >&2
    exit 1
fi

tar -C "$STAGE" -xzf "$TMP_FILE"
if ! verified_root "$STAGE/go"; then
    echo 'Extracted Go toolchain does not match the pinned version.' >&2
    exit 1
fi
[[ ! -e "$TOOLCHAIN_DIR" && ! -L "$TOOLCHAIN_DIR" ]] || { echo 'Go cache destination changed during installation.' >&2; exit 1; }
mv "$STAGE/go" "$TOOLCHAIN_DIR"

if ! verified_root "$TOOLCHAIN_DIR"; then
    echo 'Cached Go toolchain does not match the pinned version; refusing to use it.' >&2
    exit 1
fi
printf '%s\n' "$TOOLCHAIN_DIR"
