#!/usr/bin/env bash
# Isolated toolchain selection tests; all commands and caches are synthetic.
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
version=$(tr -d '[:space:]' < "$repo/.go-version")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/installed/bin" "$tmp/cache"
cat > "$tmp/installed/bin/go" <<'GO'
#!/usr/bin/env bash
case "$*" in
  'env GOVERSION') printf 'go%s\n' "${FIXTURE_INSTALLED_VERSION:?}" ;;
  'env GOROOT') printf '%s\n' "${FIXTURE_INSTALLED_ROOT:?}" ;;
  *) exit 9 ;;
esac
GO
chmod +x "$tmp/installed/bin/go"
cat > "$tmp/bin/curl" <<'CURL'
#!/usr/bin/env bash
printf 'synthetic network request\n' >> "${FIXTURE_NETWORK_LOG:?}"
if [[ -z "${FIXTURE_DOWNLOAD_TAR:-}" || -z "${FIXTURE_CHECKSUM_JSON:-}" ]]; then exit 92; fi
while [[ $# -gt 0 ]]; do
    case "$1" in
        *mode=json*) cat "$FIXTURE_CHECKSUM_JSON"; exit 0 ;;
        -o) cp "$FIXTURE_DOWNLOAD_TAR" "$2"; exit 0 ;;
    esac
    shift
done
exit 92
CURL
chmod +x "$tmp/bin/curl"
export HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache" FIXTURE_NETWORK_LOG="$tmp/network" FIXTURE_INSTALLED_VERSION="$version" FIXTURE_INSTALLED_ROOT="$tmp/installed"
export PATH="$tmp/installed/bin:$tmp/bin:/usr/bin:/bin"
unset GOROOT GOTOOLCHAIN GO_TOOLCHAIN_INSTALL_ROOT GO_ROOT GO_BIN GO GO_LOCAL_ENV GOFMT_BIN MAKEFLAGS MFLAGS
cd "$repo"
[[ $(bash scripts/EnsureGoToolchain.sh) == "$tmp/installed" ]]
[[ ! -e "$tmp/network" && ! -e "$tmp/home/.local/go-toolchains" && ! -e "$tmp/cache/cip" ]]
printf 'Matching installed toolchain is reused without downloads.\n'

# A mismatched PATH installation must not replace the exact cached toolchain.
install_root="$tmp/home/.local/go-toolchains"
cache="$install_root/go-$version"
lock="$install_root/.go-$version.install.lock"
mkdir -p "$cache/bin"
sed 's/FIXTURE_INSTALLED_VERSION/FIXTURE_CACHE_VERSION/g; s/FIXTURE_INSTALLED_ROOT/FIXTURE_CACHE_ROOT/g' "$tmp/installed/bin/go" > "$cache/bin/go"
chmod +x "$cache/bin/go"
export FIXTURE_INSTALLED_VERSION=0.0.1 FIXTURE_CACHE_VERSION="$version" FIXTURE_CACHE_ROOT="$cache"
[[ $(bash scripts/EnsureGoToolchain.sh) == "$cache" ]]
[[ ! -e "$tmp/network" ]]
printf 'Mismatched installed Go falls back to verified cached version.\n'

# A stale/corrupt cache must never be selected or silently deleted.
export FIXTURE_CACHE_VERSION=0.0.1
if bash scripts/EnsureGoToolchain.sh > "$tmp/out" 2> "$tmp/err"; then
    echo 'Wrong cached version accepted' >&2; exit 1
fi
[[ -x "$cache/bin/go" && ! -e "$tmp/network" ]]
grep -q 'does not match the pinned version' "$tmp/err"
printf 'Wrong cached version rejected without mutation or network.\n'

# The selected GOROOT itself must report the exact version. A forged PATH
# wrapper returning a mismatched root cannot bypass this verification.
export FIXTURE_INSTALLED_VERSION="$version" FIXTURE_INSTALLED_ROOT="$cache" FIXTURE_CACHE_VERSION="$version"
[[ $(bash scripts/EnsureGoToolchain.sh) == "$cache" ]]
export FIXTURE_CACHE_VERSION=0.0.1
if bash scripts/EnsureGoToolchain.sh > "$tmp/out" 2> "$tmp/err"; then
    echo 'Wrong GOROOT accepted' >&2; exit 1
fi
[[ ! -e "$tmp/network" ]]
printf 'PATH wrapper cannot bypass actual root version verification.\n'

# Explicitly reuse CIP's shared override and existing legacy cache without
# creating an additional compiler tree.
export FIXTURE_INSTALLED_VERSION=0.0.1 FIXTURE_CACHE_VERSION="$version"
export GO_TOOLCHAIN_INSTALL_ROOT="$tmp/override"
mkdir -p "$GO_TOOLCHAIN_INSTALL_ROOT/go-$version/bin"
cp "$cache/bin/go" "$GO_TOOLCHAIN_INSTALL_ROOT/go-$version/bin/go"
[[ $(bash scripts/EnsureGoToolchain.sh) == "$GO_TOOLCHAIN_INSTALL_ROOT/go-$version" ]]
unset GO_TOOLCHAIN_INSTALL_ROOT
rm -rf -- "$cache"
legacy="$tmp/cache/cip/go$version/go"
mkdir -p "$legacy/bin"
cp "$tmp/override/go-$version/bin/go" "$legacy/bin/go"
[[ $(bash scripts/EnsureGoToolchain.sh --install) == "$legacy" ]]
[[ ! -e "$cache" && ! -e "$tmp/network" ]]
rm -rf -- "$legacy"
printf 'Canonical override and legacy exact cache reuse avoid duplicate installs.\n'

# Ordinary checks must never attempt a download when no exact local tool exists.
rm -rf -- "$cache"
export FIXTURE_INSTALLED_VERSION=0.0.1 FIXTURE_INSTALLED_ROOT="$tmp/installed"
if bash scripts/EnsureGoToolchain.sh > "$tmp/out" 2> "$tmp/err"; then
    echo 'Missing exact toolchain reported success' >&2; exit 1
fi
[[ ! -e "$tmp/network" && ! -s "$tmp/out" && ! -e "$cache" ]]
if make --no-print-directory doctor > "$tmp/out" 2> "$tmp/err"; then
    echo 'make doctor accepted a missing exact toolchain' >&2; exit 1
fi
[[ ! -e "$tmp/network" && ! -e "$cache" ]]
grep -q 'make toolchain-setup' "$tmp/err"
printf 'Missing exact toolchain does not download during ordinary selection or make doctor.\n' 

# No matching local/cached Go: the existing checksum-qualified download may
# be attempted, but a failed lookup must not produce a usable path.
rm -rf -- "$cache"
export FIXTURE_INSTALLED_VERSION=0.0.1 FIXTURE_INSTALLED_ROOT="$tmp/installed"
if bash scripts/EnsureGoToolchain.sh --install > "$tmp/out" 2> "$tmp/err"; then
    echo 'Failed download reported success' >&2; exit 1
fi
[[ -s "$tmp/network" && ! -s "$tmp/out" && ! -e "$cache/bin/go" ]]
printf 'Unverified download is refused.\n'

# Full fallback: a tiny fake Go tarball is accepted only after exact checksum
# and extracted executable validation. Nothing is downloaded from the network.
[[ ! -e "$lock" ]]
[[ -z $(find "$install_root" -maxdepth 1 -name ".go-$version.stage.*" -print) ]]
mkdir -p "$tmp/archive/go/bin"
cat > "$tmp/archive/go/bin/go" <<'FAKEGO'
#!/usr/bin/env bash
[[ "$*" == 'env GOVERSION' ]] || exit 9
printf 'go%s\n' "${FIXTURE_ARCHIVE_VERSION:?}"
FAKEGO
chmod +x "$tmp/archive/go/bin/go"
export FIXTURE_DOWNLOAD_TAR="$tmp/fixture.tar.gz" FIXTURE_CHECKSUM_JSON="$tmp/checksums.json" FIXTURE_ARCHIVE_VERSION="$version"
tar -C "$tmp/archive" -czf "$FIXTURE_DOWNLOAD_TAR" go
if command -v shasum >/dev/null 2>&1; then sha=$(shasum -a 256 "$FIXTURE_DOWNLOAD_TAR" | awk '{print $1}'); else sha=$(sha256sum "$FIXTURE_DOWNLOAD_TAR" | awk '{print $1}'); fi
os=$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$(uname -m)
case "$arch" in x86_64) arch=amd64;; aarch64|arm64) arch=arm64;; esac
write_checksum() { printf '[{\n  "filename": "go%s.%s-%s.tar.gz",\n  "sha256": "%s"\n}]\n' "$version" "$os" "$arch" "$1" > "$FIXTURE_CHECKSUM_JSON"; }
write_checksum "$sha"
[[ $(make --no-print-directory toolchain-setup) == "$cache" ]]
[[ -x "$cache/bin/go" && ! -e "$lock" ]]
[[ -z $(find "$install_root" -maxdepth 1 -name ".go-$version.stage.*" -print) ]]
printf 'Checksum-qualified fallback publishes only verified complete installation.\n'
rm -rf -- "$cache"
write_checksum "$(printf '%064d' 0)"
if bash scripts/EnsureGoToolchain.sh --install > "$tmp/out" 2> "$tmp/err"; then echo 'Bad checksum accepted' >&2; exit 1; fi
[[ ! -e "$cache" && ! -e "$lock" ]]
[[ -z $(find "$install_root" -maxdepth 1 -name ".go-$version.stage.*" -print) ]]
grep -q 'Checksum mismatch' "$tmp/err"
printf 'Checksum failure cleans only its own staged files.\n'
write_checksum "$sha"
export FIXTURE_ARCHIVE_VERSION=0.0.1
if bash scripts/EnsureGoToolchain.sh --install > "$tmp/out" 2> "$tmp/err"; then echo 'Wrong extracted toolchain accepted' >&2; exit 1; fi
[[ ! -e "$cache" && ! -e "$lock" ]]
[[ -z $(find "$install_root" -maxdepth 1 -name ".go-$version.stage.*" -print) ]]
grep -q 'Extracted Go toolchain does not match' "$tmp/err"
printf 'Wrong extracted version cleans only its own staged files.\n'
mkdir "$lock"
if bash scripts/EnsureGoToolchain.sh --install > "$tmp/out" 2> "$tmp/err"; then echo 'Concurrent install lock bypassed' >&2; exit 1; fi
[[ -d "$lock" && ! -e "$cache" ]]
grep -q 'already locked' "$tmp/err"
printf 'Existing installation lock is respected and preserved.\n'
