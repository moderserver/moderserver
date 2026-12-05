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


# Run Renovate locally in dry-run mode against the working tree and print the
# dependencies it tracks with their available updates. Nothing is changed and
# no pull request is opened.
#
# A GitHub token (GITHUB_TOKEN, or the one of the gh CLI) is passed to Renovate
# to look up releases on github.com.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
require_tool docker
require_tool jq
require_tool column

# Exported, then passed to the container by name, so the token never appears in
# the arguments of the docker command
GITHUB_COM_TOKEN="${GITHUB_TOKEN:-$(gh auth token 2>/dev/null || echo '')}"
export GITHUB_COM_TOKEN

# The Renovate container runs as its own user and writes the cache and report here
CACHE_DIR="${OUTPUT_DIR}/renovate-cache"
REPORT="${CACHE_DIR}/report.json"
mkdir -p "${CACHE_DIR}"
chmod 777 "${CACHE_DIR}"
rm -f "${REPORT}"

log_info "Running Renovate (${RENOVATE_VERSION}) locally in dry-run mode to check for available updates..."

# Renovate writes what it found as a JSON report (REPORT), printed below.
docker run --rm \
  -v "${CORE_ROOT}:/usr/src/app" \
  -v "${CACHE_DIR}:/tmp/renovate/cache" \
  -w /usr/src/app \
  -e RENOVATE_PLATFORM=local \
  -e RENOVATE_DRY_RUN=lookup \
  -e RENOVATE_REPORT_TYPE=file \
  -e RENOVATE_REPORT_PATH=/tmp/renovate/cache/report.json \
  -e GITHUB_COM_TOKEN \
  -e LOG_LEVEL=warn \
  "${RENOVATE_IMAGE}"

if [[ ! -s "${REPORT}" ]]; then
  log_error "Renovate did not write a report to ${REPORT}"
  exit 1
fi

# One row per dependency Renovate tracks: file, name, current version, status.
echo
jq -r '
  [ .repositories[].packageFiles[][]
    | .packageFile as $file
    | .deps[]
    | select(.skipReason == null and .depName != null and .currentValue != null)
    | [ $file, .depName, .currentValue,
        ( if (.updates | length) > 0
          then "-> \(.updates[0].newValue) (\(.updates[0].updateType))"
          else "up to date" end ) ] ]
  | unique
  | (["FILE", "DEPENDENCY", "CURRENT", "STATUS"], .[])
  | @tsv
' "${REPORT}" | column -t -s "$(printf '\t')"

# Entries Renovate found but does not update, by reason. A package installed
# without a version (apk add, pip install) or a floating tag has nothing to
# update, so those are left out.
echo
jq -r '
  [ .repositories[].packageFiles[][] | .packageFile as $file | .deps[] | . + {file: $file} ]
  | unique_by([.file, .depName, .currentValue, .skipReason]) as $deps
  | "Summary: \([$deps[] | select(.skipReason == null and (.updates | length) == 0)] | length) up to date, \([$deps[] | select((.updates | length) > 0)] | length) updates available.",
    ( [ $deps[] | select(.skipReason != null and .skipReason != "unspecified-version" and .skipReason != "invalid-version") ]
      | group_by(.skipReason)[]
      | "Not updated (\(.[0].skipReason)): \([.[].depName] | unique | join(", "))" )
' "${REPORT}"

# Problems Renovate reported (e.g. a failed lookup) make the run fail.
PROBLEMS="$(jq -r '[(.problems // [])[], (.repositories[].problems // [])[]] | .[] | "  \(.message // .)"' "${REPORT}")"
if [[ -n "${PROBLEMS}" ]]; then
  log_error "Renovate reported problems:"
  echo "${PROBLEMS}" >&2
  exit 1
fi
