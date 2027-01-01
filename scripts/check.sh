#!/usr/bin/env bash
# Run the repository's local validation suite without package-release workflows.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
cd "$ROOT_DIR"

# Keep the suite unprivileged; elevate only isolated tests that require it.
if (( EUID != 0 )); then
  command -v sudo >/dev/null 2>&1 || {
    printf 'error: sudo is required for privileged regression tests; install it or run as root\n' >&2
    exit 1
  }
  sudo -v
fi

run() {
  printf '\n==> %s\n' "$*"
  "$@"
}

run_privileged() {
  if (( EUID == 0 )); then
    run "$@"
  else
    run sudo -- "$@"
  fi
}

scripts=()
mapfile -d '' -t scripts < <(find scripts -type f -name '*.sh' -print0 | sort -z)
for script in "${scripts[@]}"; do
  run bash -n "$script"
  run shellcheck --severity=warning "$script"
done

run actionlint -color -ignore 'unexpected key "queue" for "concurrency" section'
run python scripts/test-pkgpool-config.py
run python scripts/test-state-config-identity.py
run bash scripts/test-pkgpool-runtime-config.sh
run_privileged bash scripts/test-repository-installer.sh
run bash scripts/test-keyring-validation.sh
run bash scripts/test-ahriman-profiles.sh
run bash scripts/test-workflow-security.sh
run python scripts/state/test-candidate-metadata.py
run python scripts/state/test-candidate-state.py
run_privileged bash scripts/state/test-candidate-artifact.sh
run bash scripts/state/test-pull-safety.sh
run_privileged bash scripts/state/test-pull-atomicity.sh
run_privileged bash scripts/state/test-state-snapshot-safety.sh
run bash scripts/state/test-cache-promotion.sh
run python scripts/state/test-cache-export-safety.py
run bash scripts/state/test-cache-restore-fallback.sh
run bash scripts/validate-packages.sh
run_privileged bash scripts/state/test-build-state-access.sh
run_privileged bash scripts/state/test-state-permissions.sh
run bash scripts/test-package-selection.sh
run_privileged bash scripts/test-package-lifecycle.sh
run_privileged bash scripts/state/test-package-signing.sh
run_privileged bash scripts/state/test-publish-key-isolation.sh
run bash scripts/state/test-signature-verification.sh
run bash scripts/state/test-release-verification.sh
run bash scripts/state/test-release-asset-reconciliation.sh
run_privileged bash scripts/state/test-state-publish-recovery.sh
run_privileged bash scripts/state/test-state-context.sh
run_privileged bash scripts/test-keyring-package.sh

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  run_privileged bash scripts/state/test-cache-roundtrip.sh
else
  printf '\nDocker daemon unavailable: Build Cache OCI round-trip test was skipped.\n'
fi

printf '\nAll available local validation checks passed. No bootc build or repository publication was started.\n'
