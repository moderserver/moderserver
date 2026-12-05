#!/usr/bin/env bash
# Copyright 2026 ModerServer Contributors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Apply the updates Renovate finds to the working tree: run hack/run-renovate.sh
# and write every new version where the current one is pinned. The CRDs of the
# components are a separate step (hack/update-crds.sh); hack/update-all.sh runs both.
#
#   hack/update-versions.sh           patch and minor updates
#   hack/update-versions.sh --major   major updates as well

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
require_tool jq
require_tool base64

MAJOR=false
if [[ "${1:-}" == "--major" ]]; then
  MAJOR=true
elif [[ $# -gt 0 ]]; then
  log_error "Usage: $0 [--major]"
  exit 1
fi

"${HACK_DIR}/run-renovate.sh"
REPORT="${OUTPUT_DIR}/renovate-cache/report.json"

# One line per replacement: file, dependency, update type, then (base64, as they
# can hold any character) the current value, the new value and the piece of
# line Renovate found the current value in. A version and a digest pinned
# together (GitHub Actions) are two replacements.
replacements() {
  jq -r --argjson major "${MAJOR}" '
    [ .repositories[].packageFiles[][]
      | .packageFile as $file
      | .deps[]
      | select(.skipReason == null and (.updates | length) > 0)
      | . as $dep
      | ( [ .updates[] | select($major or .updateType != "major") ] | last ) as $update
      | select($update != null)
      | ( [$dep.currentValue, $update.newValue], [$dep.currentDigest, $update.newDigest] )
      | select(.[0] != null and .[1] != null and .[0] != .[1])
      | . as [$old, $new]
      | ( [ ($dep.replaceString // $old) | split("\n")[] | select(contains($old)) ][0] // $old ) as $found
      | [ $file, $dep.depName, $update.updateType, ($old | @base64), ($new | @base64), ($found | @base64) ] ]
    | unique | .[] | @tsv
  ' "${REPORT}"
}

UPDATED=0
MISSING=0
echo
while IFS=$'\t' read -r file dep type old new found; do
  old="$(base64 -d <<< "${old}")"
  new="$(base64 -d <<< "${new}")"
  found="$(base64 -d <<< "${found}")"
  replaced="${found/"${old}"/"${new}"}"

  # The trailing x keeps the newlines at the end of the file
  content="$(cat "${CORE_ROOT}/${file}"; printf x)"
  content="${content%x}"

  if [[ "${content}" == *"${found}"* ]]; then
    printf '%s' "${content//"${found}"/"${replaced}"}" > "${CORE_ROOT}/${file}"
    log_pass "${file}: ${dep} ${old} -> ${new} (${type})"
    UPDATED=$((UPDATED + 1))
  elif [[ "${content}" != *"${replaced}"* ]]; then
    log_error "${file}: ${dep} ${old} not found, update it by hand to ${new}"
    MISSING=$((MISSING + 1))
  fi
done < <(replacements)

if [[ "${MAJOR}" == "false" ]]; then
  SKIPPED="$(jq -r '[ .repositories[].packageFiles[][] | .deps[] | select(.skipReason == null) | select(any(.updates[]?; .updateType == "major")) | .depName ] | unique | join(", ")' "${REPORT}")"
  if [[ -n "${SKIPPED}" ]]; then
    log_warn "Major updates left out (use --major): ${SKIPPED}"
  fi
fi

echo
if [[ "${MISSING}" -gt 0 ]]; then
  log_error "${UPDATED} version(s) updated, ${MISSING} could not be."
  exit 1
fi
log_pass "${UPDATED} version(s) updated."
