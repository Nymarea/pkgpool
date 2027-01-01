#!/usr/bin/env bash
# Test stale Release asset reconciliation with a mocked GitHub CLI.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
RELEASE_TAG="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.release_tag)"
readonly REPOSITORY ARCHITECTURE RELEASE_TAG
tmp="$(mktemp -d /tmp/pkgpool-release-reconcile.XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT

repository_dir="$tmp/state/repository/$REPOSITORY/$ARCHITECTURE"
fake_bin="$tmp/bin"
mkdir -p "$repository_dir" "$fake_bin"
for name in $REPOSITORY.db $REPOSITORY.db.sig \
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
  printf '{"id":123,"tag_name":"$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.release_tag)"}\n'
elif [[ "$1" == api && "$*" == *"/assets"* && "$*" != *"--method DELETE"* ]]; then
  cat "$PKGPOOL_TEST_REMOTE_ASSETS"
elif [[ "$1" == api && "$*" == *"--method DELETE"* ]]; then
  asset_id="${*: -1}"
  asset_id="${asset_id##*/}"
  delete_count=0
  [[ ! -s "$PKGPOOL_TEST_DELETE_COUNT" ]] || delete_count="$(cat "$PKGPOOL_TEST_DELETE_COUNT")"
  delete_count=$((delete_count + 1))
  printf '%s\n' "$delete_count" > "$PKGPOOL_TEST_DELETE_COUNT"
  if [[ "${PKGPOOL_TEST_FAIL_DELETE_AT:-0}" == "$delete_count" ]]; then
    printf 'simulated GitHub API failure deleting asset %s\n' "$asset_id" >&2
    exit 1
  fi
  tmp_assets="$PKGPOOL_TEST_REMOTE_ASSETS.tmp"
  awk -F '\t' -v id="$asset_id" '$1 != id' "$PKGPOOL_TEST_REMOTE_ASSETS" > "$tmp_assets"
  mv "$tmp_assets" "$PKGPOOL_TEST_REMOTE_ASSETS"
  printf '%s\n' "$asset_id" >> "$PKGPOOL_TEST_DELETED_ASSETS"
else
  printf 'unexpected gh invocation: %s\n' "$*" >&2
  exit 2
fi
GH
chmod 755 "$fake_bin/sudo" "$fake_bin/gh"

export PATH="$fake_bin:$PATH"
export PKGPOOL_STATE_DIR="$tmp/state"
export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
export PKGPOOL_RELEASE_TAG="$RELEASE_TAG"
export PKGPOOL_GITHUB_REPOSITORY=Nymarea/pkgpool
export PKGPOOL_GITHUB_TOKEN=test-token
export PKGPOOL_TEST_REMOTE_ASSETS="$tmp/remote-assets.tsv"
export PKGPOOL_TEST_DELETED_ASSETS="$tmp/deleted-assets.log"
export PKGPOOL_TEST_DELETE_COUNT="$tmp/delete-count"

printf '1\\t%s.db\\n2\\t%s.db.sig\\n3\\texample-1-1-any.pkg.tar.zst\\n4\\texample-1-1-any.pkg.tar.zst.sig\\n5\\tretired-0.1-1-any.pkg.tar.zst\\n6\\tretired-0.1-1-any.pkg.tar.zst.sig\\n7\\t%s.db.tar.gz.old\\n' \\
  "$REPOSITORY" "$REPOSITORY" "$REPOSITORY" > "$PKGPOOL_TEST_REMOTE_ASSETS"

# A failure after one successful deletion leaves a partially reconciled
# Release. A fresh invocation must re-list the assets and finish safely.
export PKGPOOL_TEST_FAIL_DELETE_AT=2
if output="$(bash "$ROOT_DIR/scripts/reconcile-release-assets.sh" 2>&1)"; then
  printf 'error: simulated mid-reconciliation API failure was ignored\n' >&2
  exit 1
fi
grep -Fq 'simulated GitHub API failure' <<<"$output"
[[ "$(wc -l < "$PKGPOOL_TEST_DELETED_ASSETS")" -eq 1 ]]
[[ "$(wc -l < "$PKGPOOL_TEST_REMOTE_ASSETS")" -eq 6 ]]

export PKGPOOL_TEST_FAIL_DELETE_AT=0
bash "$ROOT_DIR/scripts/reconcile-release-assets.sh"
[[ "$(wc -l < "$PKGPOOL_TEST_DELETED_ASSETS")" -eq 3 ]]
grep -Fxq '5' "$PKGPOOL_TEST_DELETED_ASSETS"
grep -Fxq '6' "$PKGPOOL_TEST_DELETED_ASSETS"
grep -Fxq '7' "$PKGPOOL_TEST_DELETED_ASSETS"
[[ "$(wc -l < "$PKGPOOL_TEST_REMOTE_ASSETS")" -eq 4 ]]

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
