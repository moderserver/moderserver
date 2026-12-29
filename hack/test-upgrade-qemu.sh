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

# Upgrade test: installs the previous released version from its published
# installer, upgrades it to the working tree, then checks that a failed upgrade
# returns to a working state (test/e2e/test-upgrade.sh) and that the upgraded
# server passes the E2E suite of a new one (test/e2e/run.sh).
#
# The previous version is the newest tag vX.Y.Z of the repository (origin);
# when none is released yet, the machine is installed from the working tree.
# Needs the images of the working tree in _output/images (make build-components).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"
require_tool git
require_tool kubectl

export IMAGES_DIR="${IMAGES_DIR:-${OUTPUT_DIR}/images}"
if ! compgen -G "${IMAGES_DIR}/*.tar" >/dev/null; then
  log_error "No image archive in ${IMAGES_DIR}: run 'make build-components' first."
  exit 1
fi

WORK=$(mktemp -d)
PREVIOUS=$(git -C "${CORE_ROOT}" ls-remote --tags --refs --sort=-v:refname origin 'v[0-9]*.[0-9]*.[0-9]*' | head -1 | sed 's|.*refs/tags/||')
if [[ -n "${PREVIOUS}" ]]; then
  require_tool gh
  log_info "Upgrading from the released version ${PREVIOUS}..."
  RELEASE_DIR="${OUTPUT_DIR}/releases/${PREVIOUS}"
  if ! (cd "${RELEASE_DIR}" 2>/dev/null && sha256sum --check --status SHA256SUMS); then
    rm -rf "${RELEASE_DIR}"
    mkdir -p "${RELEASE_DIR}"
    (cd "${CORE_ROOT}" && gh release download "${PREVIOUS}" --dir "${RELEASE_DIR}")
    (cd "${RELEASE_DIR}" && sha256sum --check --status SHA256SUMS)
  fi
  INSTALLER_ISO=$(ls "${RELEASE_DIR}"/*.iso)
  export INSTALLER_ISO
  # The platform of that version, which the machine follows first
  git -C "${CORE_ROOT}" fetch --quiet --depth 1 origin tag "${PREVIOUS}"
  mkdir -p "${WORK}/previous"
  git -C "${CORE_ROOT}" archive "${PREVIOUS}" | tar -xf - -C "${WORK}/previous"
  export PLATFORM_ROOT="${WORK}/previous"
else
  log_warn "No version is released yet: upgrading from the working tree."
fi

export VM_BULK_DISKS="${VM_BULK_DISKS:-1}"
# The machine is installed with a configuration, as an owner would
export INSTALL_CONF="${INSTALL_CONF:-${PLATFORM_ROOT:-${CORE_ROOT}}/test/e2e/moderserver.conf}"
export GATEWAY_ADDRESS="127.0.0.1"
export GATEWAY_HTTP_PORT="${PORT_HTTP:-18080}"
export GATEWAY_HTTPS_PORT="${PORT_HTTPS:-18443}"

if [[ -f "${KUBECONFIG:-}" ]]; then
  log_error "The upgrade test installs its own machine: unset KUBECONFIG."
  exit 1
fi
use_test_cluster
trap 'log_info "Stopping test cluster..."; "${SCRIPT_DIR}/run-qemu.sh" --stop >/dev/null 2>&1 || true; rm -rf "${WORK}"' EXIT INT TERM

log_info "=========================================================="
log_info "  Stage 1: Upgrade to the Working Tree and Return on Failure"
log_info "=========================================================="
"${CORE_ROOT}/test/e2e/test-upgrade.sh"

log_info "=========================================================="
log_info "  Stage 2: The Upgraded Server Passes the E2E Suite"
log_info "=========================================================="
"${CORE_ROOT}/test/e2e/run.sh"

log_pass "Upgrade assertions executed successfully."
