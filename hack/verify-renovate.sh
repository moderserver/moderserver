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

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

RENOVATE_CONFIG="${CORE_ROOT}/.github/renovate.json"

if [[ ! -f "${RENOVATE_CONFIG}" ]]; then
  log_error "Renovate configuration not found: ${RENOVATE_CONFIG}"
  exit 1
fi

log_info "Validating Renovate configuration with renovate-config-validator (${RENOVATE_VERSION})..."

# --strict: unknown options, invalid values and pending migrations are errors,
# so a configuration Renovate would only partly apply never passes.
# --no-global: this is a repository configuration, not a self-hosted global one.
VALIDATOR_ARGS=(--strict --no-global "${RENOVATE_CONFIG}")
if command -v renovate-config-validator >/dev/null 2>&1; then
  renovate-config-validator "${VALIDATOR_ARGS[@]}"
else
  # The validator is a command of the Renovate image, not its entrypoint
  require_tool docker
  docker run --rm \
    -v "${CORE_ROOT}:${CORE_ROOT}:ro" \
    -w "${CORE_ROOT}" \
    "${RENOVATE_IMAGE}" renovate-config-validator "${VALIDATOR_ARGS[@]}"
fi

log_pass "Renovate configuration is valid."
