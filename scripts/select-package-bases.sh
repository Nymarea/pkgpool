#!/usr/bin/env bash
# Select package bases and preserve the source watermark for partial manual builds.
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

candidate_tag="candidate-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}"
source_commit="$GITHUB_SHA"

if [[ "$EVENT_NAME" == workflow_dispatch ]]; then
  requested="${REQUESTED_BASES:-}"
  [[ -n "$requested" ]] || die "No package bases were specified."
  [[ "$requested" != *    package_bases=all
  else
    read -r -a requested_bases <<< "$requested"
    (("${#requested_bases[@]}" > 0)) || die "At least one package base must be specified."
    for package_base in "${requested_bases[@]}"; do
      [[ "$package_base" != all ]] || die "'all' cannot be combined with package names."
      [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || die "invalid package-base name: $package_base"
    done
    package_bases="$(printf '%s\n' "${requested_bases[@]}" | sort -u | paste -sd ' ' -)"
    # A partial manual build must not advance the global source watermark:
    # other changes since last_commit still need to be picked up by a later push.
    source_commit="$last_commit"
  fi
else
  if ! git cat-file -e "${last_commit}^{commit}" 2>/dev/null; then
    package_bases=all
  else
    declare -A selected=()
    while IFS=$'\t' read -r status path; do
      [[ -n "$status" && -n "$path" ]] || continue
      [[ "$path" == packages/* ]] || continue
      relative="${path#packages/}"
      package_base="${relative%%/*}"
      if [[ "$status" == D* && ! -f "packages/$package_base/PKGBUILD" ]]; then
        die "Package PKGBUILD deletion requires the explicit retirement procedure: $path"
      fi
      if [[ -f "packages/$package_base/PKGBUILD" ]]; then
        selected["$package_base"]=1
      fi
    done < <(git diff --name-status --no-renames "$last_commit" "$GITHUB_SHA" -- packages/)

    if (("${#selected[@]}" == 0)); then
      package_bases=""
    else
      package_bases="$(printf '%s\n' "${!selected[@]}" | sort | paste -sd ' ' -)"
    fi
  fi
fi

printf 'candidate_tag=%s\n' "$candidate_tag" >> "$GITHUB_OUTPUT"
printf 'package_bases=%s\n' "$package_bases" >> "$GITHUB_OUTPUT"
printf 'source_commit=%s\n' "$source_commit" >> "$GITHUB_OUTPUT"
printf 'Selected package bases: %s\n' "${package_bases:-<none>}"
printf 'Repository source watermark: %s\n' "$source_commit"
\n'* && "$requested" != *    package_bases=all
  else
    read -r -a requested_bases <<< "$requested"
    (("${#requested_bases[@]}" > 0)) || die "At least one package base must be specified."
    for package_base in "${requested_bases[@]}"; do
      [[ "$package_base" != all ]] || die "'all' cannot be combined with package names."
      [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || die "invalid package-base name: $package_base"
    done
    package_bases="$(printf '%s\n' "${requested_bases[@]}" | sort -u | paste -sd ' ' -)"
    # A partial manual build must not advance the global source watermark:
    # other changes since last_commit still need to be picked up by a later push.
    source_commit="$last_commit"
  fi
else
  if ! git cat-file -e "${last_commit}^{commit}" 2>/dev/null; then
    package_bases=all
  else
    declare -A selected=()
    while IFS=$'\t' read -r status path; do
      [[ -n "$status" && -n "$path" ]] || continue
      [[ "$path" == packages/* ]] || continue
      relative="${path#packages/}"
      package_base="${relative%%/*}"
      if [[ "$status" == D* && ! -f "packages/$package_base/PKGBUILD" ]]; then
        die "Package PKGBUILD deletion requires the explicit retirement procedure: $path"
      fi
      if [[ -f "packages/$package_base/PKGBUILD" ]]; then
        selected["$package_base"]=1
      fi
    done < <(git diff --name-status --no-renames "$last_commit" "$GITHUB_SHA" -- packages/)

    if (("${#selected[@]}" == 0)); then
      package_bases=""
    else
      package_bases="$(printf '%s\n' "${!selected[@]}" | sort | paste -sd ' ' -)"
    fi
  fi
fi

printf 'candidate_tag=%s\n' "$candidate_tag" >> "$GITHUB_OUTPUT"
printf 'package_bases=%s\n' "$package_bases" >> "$GITHUB_OUTPUT"
printf 'source_commit=%s\n' "$source_commit" >> "$GITHUB_OUTPUT"
printf 'Selected package bases: %s\n' "${package_bases:-<none>}"
printf 'Repository source watermark: %s\n' "$source_commit"
\r'* ]] || die "Package-base input must be a single line."
  if [[ "$requested" == all ]]; then
    package_bases=all
  else
    read -r -a requested_bases <<< "$requested"
    (("${#requested_bases[@]}" > 0)) || die "At least one package base must be specified."
    for package_base in "${requested_bases[@]}"; do
      [[ "$package_base" != all ]] || die "'all' cannot be combined with package names."
      [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || die "invalid package-base name: $package_base"
    done
    package_bases="$(printf '%s\n' "${requested_bases[@]}" | sort -u | paste -sd ' ' -)"
    # A partial manual build must not advance the global source watermark:
    # other changes since last_commit still need to be picked up by a later push.
    source_commit="$last_commit"
  fi
else
  if ! git cat-file -e "${last_commit}^{commit}" 2>/dev/null; then
    package_bases=all
  else
    declare -A selected=()
    while IFS=$'\t' read -r status path; do
      [[ -n "$status" && -n "$path" ]] || continue
      [[ "$path" == packages/* ]] || continue
      relative="${path#packages/}"
      package_base="${relative%%/*}"
      if [[ "$status" == D* && ! -f "packages/$package_base/PKGBUILD" ]]; then
        die "Package PKGBUILD deletion requires the explicit retirement procedure: $path"
      fi
      if [[ -f "packages/$package_base/PKGBUILD" ]]; then
        selected["$package_base"]=1
      fi
    done < <(git diff --name-status --no-renames "$last_commit" "$GITHUB_SHA" -- packages/)

    if (("${#selected[@]}" == 0)); then
      package_bases=""
    else
      package_bases="$(printf '%s\n' "${!selected[@]}" | sort | paste -sd ' ' -)"
    fi
  fi
fi

printf 'candidate_tag=%s\n' "$candidate_tag" >> "$GITHUB_OUTPUT"
printf 'package_bases=%s\n' "$package_bases" >> "$GITHUB_OUTPUT"
printf 'source_commit=%s\n' "$source_commit" >> "$GITHUB_OUTPUT"
printf 'Selected package bases: %s\n' "${package_bases:-<none>}"
printf 'Repository source watermark: %s\n' "$source_commit"
