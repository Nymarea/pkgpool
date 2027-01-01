#!/usr/bin/env bash
# Integration-test the standalone bootstrap against a local TOML fixture and
# fake pacman/GPG endpoints. The only trusted constants are its bootstrap
# repository locator and independent signing fingerprint.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly INSTALLER="$ROOT_DIR/scripts/install-repository.sh"
readonly REPOSITORY_DOC="$ROOT_DIR/docs/repository-usage.md"
readonly KEY_MANAGEMENT_DOC="$ROOT_DIR/docs/key-management.md"
readonly README="$ROOT_DIR/README.md"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

(( EUID == 0 )) || die "this integration test must run as root"

bash -n "$INSTALLER"
command -v python3 >/dev/null 2>&1 || die "python3 is required"
command -v mktemp >/dev/null 2>&1 || die "mktemp is required"

config_value() {
  python3 "$ROOT_DIR/scripts/pkgpool-config.py" "$1"
}

KEY_FINGERPRINT="$(config_value signing.public_key_fingerprint)"
REPOSITORY_NAME="$(config_value repository.name)"
ARCHITECTURE="$(config_value repository.architecture)"
RELEASE_TAG="$(config_value repository.release_tag)"
GITHUB_REPOSITORY="$(config_value github.repository)"
SIGNATURE_POLICY="$(config_value client.signature_policy)"
KEYRING_PACKAGE="$(config_value client.keyring_package)"
[[ "$RELEASE_TAG" == "$REPOSITORY_NAME-$ARCHITECTURE" ]] ||
  die "installer Release URL scheme differs from the configured Release tag"

grep -Fq "BOOTSTRAP_REPOSITORY=\"Nymarea/pkgpool\"" "$INSTALLER"
grep -Fq "BOOTSTRAP_KEY_FINGERPRINT=\"$KEY_FINGERPRINT\"" "$INSTALLER"
grep -Fq "CONFIG_BASE_URL=\"https://raw.githubusercontent.com/\$BOOTSTRAP_REPOSITORY/main\"" "$INSTALLER"
for duplicated_setting in \
  'readonly KEY_URL=' \
  'readonly REPOSITORY_NAME=' \
  'readonly RELEASE_SERVER=' \
  'readonly REPOSITORY_CONFIG=' \
  'readonly PACMAN_CONFIG=' \
  'readonly SIGNATURE_POLICY=' \
  'pacman -Syu --needed nymarea-keyring'; do
  if grep -Fq "$duplicated_setting" "$INSTALLER"; then
    die "installer still contains a duplicated runtime setting: $duplicated_setting"
  fi
done

test_root="$(mktemp -d /etc/pacman.d/pkgpool-installer-test.XXXXXX)"
repository_config=""
cleanup() {
  [[ -z "$repository_config" ]] || rm -f -- "$repository_config"
  rm -rf -- "$test_root"
}
trap cleanup EXIT

test_suffix="${test_root##*.}"
TEST_REPOSITORY_NAME="pkgpool-installer-test-${test_suffix,,}"
TEST_RELEASE_TAG="$TEST_REPOSITORY_NAME-$ARCHITECTURE"
repository_config="/etc/pacman.d/$TEST_REPOSITORY_NAME.conf"
pacman_config="$test_root/pacman.conf"
test_config="$test_root/pkgpool.toml"
expected_config="$test_root/expected.conf"
fake_bin="$test_root/bin"
mkdir -p "$fake_bin"
printf '# isolated pacman test configuration\n' > "$pacman_config"

python3 - "$ROOT_DIR/config/pkgpool.toml" "$test_config" "$repository_config" "$pacman_config" "$TEST_REPOSITORY_NAME" "$TEST_RELEASE_TAG" <<'PY'
from pathlib import Path
import re
import sys

source_path, target_path, repository_config, pacman_config = map(Path, sys.argv[1:5])
test_repository_name, test_release_tag = sys.argv[5:7]
source = source_path.read_text(encoding="utf-8")
source = source.replace('name = "nymarea-stable"', f'name = "{test_repository_name}"')
source = source.replace('release_tag = "nymarea-stable-x86_64"', f'release_tag = "{test_release_tag}"')
source = re.sub(
    r'(?m)^repository_config_path = .+$',
    f'repository_config_path = "{repository_config}"',
    source,
)
source = re.sub(
    r'(?m)^pacman_config_path = .+$',
    f'pacman_config_path = "{pacman_config}"',
    source,
)
target_path.write_text(source, encoding="utf-8")
PY

cat > "$fake_bin/curl" <<'CURL'
#!/usr/bin/env bash
set -Eeuo pipefail
output=""
url=""
while (($#)); do
  case "$1" in
    --output)
      output="$2"
      shift 2
      ;;
    --proto)
      shift 2
      ;;
    --*)
      shift
      ;;
    *)
      url="$1"
      shift
      ;;
  esac
done
[[ -n "$output" && -n "$url" ]] || exit 81
case "$url" in
  */config/pkgpool.toml) cp "$PKGPOOL_TEST_CONFIG" "$output" ;;
  */scripts/pkgpool-config.py) cp "$PKGPOOL_TEST_CONFIG_CLI" "$output" ;;
  */scripts/pkgpool_config.py) cp "$PKGPOOL_TEST_CONFIG_MODULE" "$output" ;;
  */nymarea-keyring/nymarea.gpg) cp "$PKGPOOL_TEST_KEY" "$output" ;;
  *)
    printf 'unexpected bootstrap URL: %s\n' "$url" >&2
    exit 82
    ;;
esac
CURL

cat > "$fake_bin/gpg" <<'GPG'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ " $* " == *" --show-keys "* ]] || exit 83
printf 'pub:-:255:22:synthetic::::::\nfpr:::::::::%s:\n' "$PKGPOOL_TEST_FINGERPRINT"
GPG

cat > "$fake_bin/pacman" <<'PACMAN'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$PKGPOOL_TEST_PACMAN_LOG"
PACMAN

cat > "$fake_bin/pacman-key" <<'PACMAN_KEY'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$PKGPOOL_TEST_PACMAN_KEY_LOG"
PACMAN_KEY

chmod 755 "$fake_bin/curl" "$fake_bin/gpg" "$fake_bin/pacman" "$fake_bin/pacman-key"

export PATH="$fake_bin:$PATH"
export PKGPOOL_TEST_CONFIG="$test_config"
export PKGPOOL_TEST_CONFIG_CLI="$ROOT_DIR/scripts/pkgpool-config.py"
export PKGPOOL_TEST_CONFIG_MODULE="$ROOT_DIR/scripts/pkgpool_config.py"
export PKGPOOL_TEST_KEY="$ROOT_DIR/packages/nymarea-keyring/nymarea.gpg"
export PKGPOOL_TEST_FINGERPRINT="$KEY_FINGERPRINT"
export PKGPOOL_TEST_PACMAN_LOG="$test_root/pacman.log"
export PKGPOOL_TEST_PACMAN_KEY_LOG="$test_root/pacman-key.log"

RELEASE_SERVER="https://github.com/$GITHUB_REPOSITORY/releases/download/\$repo-\$arch"
cat > "$test_root/manual-expected.conf" <<EOF
# Generated from config/pkgpool.toml; do not edit independently.
[$REPOSITORY_NAME]
SigLevel = $SIGNATURE_POLICY
Server = $RELEASE_SERVER
EOF
diff -u "$test_root/manual-expected.conf" "$ROOT_DIR/config/pacman/nymarea-stable.conf"
grep -Fqx "pkgname=$KEYRING_PACKAGE" "$ROOT_DIR/packages/nymarea-keyring/PKGBUILD" ||
  die "client.keyring_package does not match the keyring PKGBUILD"
cat > "$expected_config" <<EOF
# Generated from config/pkgpool.toml; do not edit independently.
[$TEST_REPOSITORY_NAME]
SigLevel = $SIGNATURE_POLICY
Server = $RELEASE_SERVER
EOF

bash "$INSTALLER"
diff -u "$expected_config" "$repository_config"
include_line="Include = $repository_config"
[[ "$(grep -Fxc "$include_line" "$pacman_config")" == "1" ]]
grep -Fq -- "--add " "$PKGPOOL_TEST_PACMAN_KEY_LOG" || die "installer did not import the verified public key"
grep -Fq -- "--lsign-key $KEY_FINGERPRINT" "$PKGPOOL_TEST_PACMAN_KEY_LOG"
grep -Fq -- "-Syu --needed $KEYRING_PACKAGE" "$PKGPOOL_TEST_PACMAN_LOG"

# Re-running must preserve the same config and must not duplicate Include lines.
bash "$INSTALLER"
[[ "$(grep -Fxc "$include_line" "$pacman_config")" == "1" ]]
diff -u "$expected_config" "$repository_config"

# A changed remote fingerprint must fail before pacman-key is invoked.
bad_fingerprint_config="$test_root/bad-fingerprint.toml"
python3 - "$test_config" "$bad_fingerprint_config" <<'PY'
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text(encoding="utf-8")
source = re.sub(
    r'(?m)^public_key_fingerprint = "[A-F0-9]{40}"$',
    'public_key_fingerprint = "' + "0" * 40 + '"',
    source,
    count=1,
)
Path(sys.argv[2]).write_text(source, encoding="utf-8")
PY
before_key_calls="$(wc -l < "$PKGPOOL_TEST_PACMAN_KEY_LOG")"
export PKGPOOL_TEST_CONFIG="$bad_fingerprint_config"
if output="$(bash "$INSTALLER" 2>&1)"; then
  die "installer accepted a config fingerprint that differs from its independent trust pin"
fi
grep -Fq "does not match the independent bootstrap trust pin" <<<"$output" ||
  die "installer rejected a mismatched fingerprint for an unexpected reason: $output"
after_key_calls="$(wc -l < "$PKGPOOL_TEST_PACMAN_KEY_LOG")"
[[ "$before_key_calls" == "$after_key_calls" ]] ||
  die "installer imported a key before validating the config fingerprint"

for file in "$README" "$REPOSITORY_DOC" "$KEY_MANAGEMENT_DOC"; do
  grep -Fq 'curl --fail --location' "$file"
  grep -Fq 'scripts/install-repository.sh' "$file"
done

if grep -Eq 'TrustAll|SigLevel[[:space:]]*=[[:space:]]*Optional|git clone|ROOT_DIR=.*dirname' "$INSTALLER"; then
  die "installer must remain standalone and must never weaken signature policy"
fi

printf 'Standalone repository installer integration checks passed.\n'
