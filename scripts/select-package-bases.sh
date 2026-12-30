#!/usr/bin/env bash
# Select package additions/updates and explicit retirements from the State watermark.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${EVENT_NAME:?EVENT_NAME is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
: "${GITHUB_SHA:?GITHUB_SHA is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
[[ "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ ]] || die "GITHUB_SHA must be a full Git commit SHA"
[[ -s "$PKGPOOL_STATE_MANIFEST" ]] || die "Repository State manifest is missing"

last_commit="$(jq -r '.source_commit // empty' "$PKGPOOL_STATE_MANIFEST")"
[[ "$last_commit" =~ ^[0-9a-f]{40}$ ]] || die "Repository State has an invalid source commit"
state_stage="$(jq -r '.stage // empty' "$PKGPOOL_STATE_MANIFEST")"
git cat-file -e "${last_commit}^{commit}" 2>/dev/null ||
  die "State source commit is not available in this checkout; refusing to guess package retirements"

candidate_tag="candidate-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}"
source_commit="$GITHUB_SHA"
package_bases=""
removed_package_bases=""

collect_retirements() {
  local status path package_base
  declare -A retired=()
  while IFS=$'\t' read -r status path; do
    [[ -n "$status" && -n "$path" ]] || continue
    [[ "$status" == D* && "$path" =~ ^packages/([^/]+)/PKGBUILD$ ]] || continue
    package_base="${BASH_REMATCH[1]}"
    [[ ! -f "packages/$package_base/PKGBUILD" ]] || continue
    [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] ||
      die "invalid retired package-base name: $package_base"
    retired["$package_base"]=1
  done < <(git diff --name-status --no-renames "$last_commit" "$GITHUB_SHA" -- packages/)
  if (("${#retired[@]}" > 0)); then
    removed_package_bases="$(printf '%s\n' "${!retired[@]}" | sort | paste -sd ' ' -)"
  fi
}

# The initialized State has no package inventory yet. The first Build
# must therefore enqueue the complete current source inventory even when the
# initial watermark equals this checkout's HEAD (or a manual subset was asked).
if [[ "$state_stage" == initialized ]]; then
  package_bases=all
  source_commit="$GITHUB_SHA"
  printf 'Initial State detected: selecting every current package base for bootstrap.\n'
elif [[ "$EVENT_NAME" == workflow_dispatch ]]; then
  requested="${REQUESTED_BASES:-}"
  [[ -n "$requested" ]] || die "No package bases were specified."
  [[ "$requested" != *$'\n'* && "$requested" != *$'\r'* ]] ||
    die "Package-base input must be a single line."

  if [[ "$requested" == all ]]; then
    package_bases=all
    # A full manual rebuild covers every current PKGBUILD and pending retirements.
    collect_retirements
  else
    read -r -a requested_bases <<< "$requested"
    [[ -n "${requested_bases[*]}" ]] || die "At least one package base must be specified."
    for package_base in "${requested_bases[@]}"; do
      [[ "$package_base" != all ]] || die "'all' cannot be combined with package names."
      [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] ||
        die "invalid package-base name: $package_base"
    done
    package_bases="$(printf '%s\n' "${requested_bases[@]}" | sort -u | paste -sd ' ' -)"
    # A partial manual build must not advance the global source watermark.
    source_commit="$last_commit"
  fi
else
  build_profile_changes="$(git diff --name-only "$last_commit" "$GITHUB_SHA" -- config/ahriman/pkgpool-build.ini.example)"
  if [[ -n "$build_profile_changes" ]]; then
    # Build-policy changes can alter every package output. Rebuild the complete
    # current source inventory and apply any pending PKGBUILD retirements.
    package_bases=all
    collect_retirements
    printf 'Ahriman build profile changed: selecting every current package base.\n'
  else
    declare -A selected=()
    declare -A retired=()
    while IFS=$'\t' read -r status path; do
      [[ -n "$status" && -n "$path" ]] || continue
      [[ "$path" == packages/* ]] || continue
      relative="${path#packages/}"
      package_base="${relative%%/*}"
      [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || continue

      if [[ "$status" == D* && "$relative" == "$package_base/PKGBUILD" &&
            ! -f "packages/$package_base/PKGBUILD" ]]; then
        retired["$package_base"]=1
      elif [[ -f "packages/$package_base/PKGBUILD" ]]; then
        selected["$package_base"]=1
      fi
    done < <(git diff --name-status --no-renames "$last_commit" "$GITHUB_SHA" -- packages/)

    for package_base in "${!selected[@]}"; do
      [[ -z "${retired[$package_base]+present}" ]] ||
        die "package base '$package_base' cannot be updated and retired in the same candidate"
    done
    if (("${#selected[@]}" > 0)); then
      package_bases="$(printf '%s\n' "${!selected[@]}" | sort | paste -sd ' ' -)"
    fi
    if (("${#retired[@]}" > 0)); then
      removed_package_bases="$(printf '%s\n' "${!retired[@]}" | sort | paste -sd ' ' -)"
    fi
  fi
fi

printf 'candidate_tag=%s\n' "$candidate_tag" >> "$GITHUB_OUTPUT"
printf 'package_bases=%s\n' "$package_bases" >> "$GITHUB_OUTPUT"
printf 'removed_package_bases=%s\n' "$removed_package_bases" >> "$GITHUB_OUTPUT"
printf 'source_commit=%s\n' "$source_commit" >> "$GITHUB_OUTPUT"
printf 'Selected package bases: %s\n' "${package_bases:-<none>}"
printf 'Retired package bases: %s\n' "${removed_package_bases:-<none>}"
printf 'Repository source watermark: %s\n' "$source_commit"
\t' read -r status path; do
      [[ -n "$status" && -n "$path" ]] || continue
      [[ "$path" == packages/* ]] || continue
      relative="${path#packages/}"
      package_base="${relative%%/*}"
      [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || continue

      if [[ "$status" == D* && "$relative" == "$package_base/PKGBUILD" &&
            ! -f "packages/$package_base/PKGBUILD" ]]; then
        retired["$package_base"]=1
      elif [[ -f "packages/$package_base/PKGBUILD" ]]; then
        selected["$package_base"]=1
      fi
    done < <(git diff --name-status --no-renames "$last_commit" "$GITHUB_SHA" -- packages/)

    for package_base in "${!selected[@]}"; do
      [[ -z "${retired[$package_base]+present}" ]] ||
        die "package base '$package_base' cannot be updated and retired in the same candidate"
    done
    if (("${#selected[@]}" > 0)); then
      package_bases="$(printf '%s\n' "${!selected[@]}" | sort | paste -sd ' ' -)"
    fi
    if (("${#retired[@]}" > 0)); then
      removed_package_bases="$(printf '%s\n' "${!retired[@]}" | sort | paste -sd ' ' -)"
    fi
  fi
fi

printf 'candidate_tag=%s\n' "$candidate_tag" >> "$GITHUB_OUTPUT"
printf 'package_bases=%s\n' "$package_bases" >> "$GITHUB_OUTPUT"
printf 'removed_package_bases=%s\n' "$removed_package_bases" >> "$GITHUB_OUTPUT"
printf 'source_commit=%s\n' "$source_commit" >> "$GITHUB_OUTPUT"
printf 'Selected package bases: %s\n' "${package_bases:-<none>}"
printf 'Retired package bases: %s\n' "${removed_package_bases:-<none>}"
printf 'Repository source watermark: %s\n' "$source_commit"
