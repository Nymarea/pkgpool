#!/usr/bin/env bash
# Test stale Release asset reconciliation with a mocked GitHub CLI.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
tmp="$(mktemp -d /tmp/pkgpool-release-reconcile.XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT

repository_dir="$tmp/state/repository/nymarea-stable/x86_64"
fake_bin="$tmp/bin"
mkdir -p "$repository_dir" "$fake_bin"
for name in nymarea-stable.db nymarea-stable.db.sig \
  example-1-1-any.pkg.tar.zst example-1-1-any.pkg.tar.zst.sig; do
  printf 'candidate %s\n' "$name" > "$repository_dir/$name"
done

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$@"
SUDO

cat > "$fake_bin/gh" <<'GH'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "$1" == api && "$*" == *"releases/tags/"* ]]; then
  printf '{"id":123,"tag_name":"nymarea-stable-x86_64"}\n'
elif [[ "$1" == api && "$*" == *"/assets"* && "$*" != *"--method DELETE"* ]]; then
  cat "$PKGPOOL_TEST_REMOTE_ASSETS"
elif [[ "$1" == api && "$*" == *"--method DELETE"* ]]; then
  printf '%s\n' "${*: -1}" >> "$PKGPOOL_TEST_DELETED_ASSETS"
else
  printf 'unexpected gh invocation: %s\n' "$*" >&2
  exit 2
fi
GH
chmod 755 "$fake_bin/sudo" "$fake_bin/gh"

export PATH="$fake_bin:$PATH"
export PKGPOOL_STATE_DIR="$tmp/state"
export PKGPOOL_REPOSITORY=nymarea-stable
export PKGPOOL_ARCHITECTURE=x86_64
export PKGPOOL_RELEASE_TAG=nymarea-stable-x86_64
export PKGPOOL_GITHUB_REPOSITORY=Nymarea/pkgpool
export PKGPOOL_GITHUB_TOKEN=test-token
export PKGPOOL_TEST_REMOTE_ASSETS="$tmp/remote-assets.tsv"
export PKGPOOL_TEST_DELETED_ASSETS="$tmp/deleted-assets.log"

cat > "$PKGPOOL_TEST_REMOTE_ASSETS" <<'ASSETS'
1	nymarea-stable.db
2	nymarea-stable.db.sig
3	example-1-1-any.pkg.tar.zst
4	example-1-1-any.pkg.tar.zst.sig
5	retired-0.1-1-any.pkg.tar.zst
6	retired-0.1-1-any.pkg.tar.zst.sig
7	nymarea-stable.db.tar.gz.old
ASSETS

bash "$ROOT_DIR/scripts/reconcile-release-assets.sh"
[[ "$(wc -l < "$PKGPOOL_TEST_DELETED_ASSETS")" -eq 3 ]]
grep -Fq '/releases/assets/5' "$PKGPOOL_TEST_DELETED_ASSETS"
grep -Fq '/releases/assets/6' "$PKGPOOL_TEST_DELETED_ASSETS"
grep -Fq '/releases/assets/7' "$PKGPOOL_TEST_DELETED_ASSETS"

# Unknown extras must be rejected before the first deletion.
: > "$PKGPOOL_TEST_DELETED_ASSETS"
printf '8\tunexpected.txt\n' >> "$PKGPOOL_TEST_REMOTE_ASSETS"
if output="$(bash "$ROOT_DIR/scripts/reconcile-release-assets.sh" 2>&1)"; then
  printf 'error: unknown Release asset was accepted\n' >&2
  exit 1
fi
grep -Fq 'refusing to delete unrecognized Release asset' <<<"$output"
[[ ! -s "$PKGPOOL_TEST_DELETED_ASSETS" ]] || {
  printf 'error: reconciliation deleted assets before validating the full inventory\n' >&2
  exit 1
}

printf 'Release asset reconciliation tests passed.\n'
