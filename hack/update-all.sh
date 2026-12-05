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

# Bring the working tree up to date with upstream. Arguments are passed to
# hack/update-versions.sh (--major).
#
# Only version strings and CRDs are changed. What a new version needs beyond
# that (RBAC, arguments, findings of a newer linter) is for the checks to show:
# run the verifiers, the conformance suite and the E2E suite afterwards.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

log_info "==> Step 1: Updating pinned versions with Renovate..."
"${HACK_DIR}/update-versions.sh" "$@"

log_info "==> Step 2: Updating component CRDs from upstream..."
"${HACK_DIR}/update-crds.sh"

log_pass "All updates applied. Review the changes (git diff), then run the checks."
