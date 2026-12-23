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

# Shared by hack/update-upstream.sh and hack/verify-upstream.sh: the upstream
# installation manifest each hand-written component chart was ported from.
# Source after common.sh and crds.sh (component_app_version).

# <component>|<upstream manifest URL, {v} is the appVersion>
UPSTREAM_MANIFESTS=(
  "flux|https://github.com/fluxcd/flux2/releases/download/{v}/install.yaml"
  "cert-manager|https://github.com/cert-manager/cert-manager/releases/download/{v}/cert-manager.yaml"
  "traefik|https://raw.githubusercontent.com/traefik/traefik/{v}/docs/content/reference/dynamic-configuration/kubernetes-gateway-rbac.yml"
  "system-upgrade-controller|https://github.com/rancher/system-upgrade-controller/releases/download/{v}/system-upgrade-controller.yaml"
)

# upstream_lock_file <component>: where the acknowledged upstream state is recorded
upstream_lock_file() {
  echo "${CORE_ROOT}/platform/components/$1/upstream.lock"
}

# render_upstream_manifest <url with {v}> <version> <output file>
#
# Downloads the upstream manifest at a version and writes it without what a
# plain version bump changes: the CustomResourceDefinitions (hack/verify-crds.sh
# compares those) and the version itself, replaced by {v} wherever it appears
# (image tags, version labels). What is left only changes when upstream changes
# what it deploys: permissions, arguments, ports, webhooks, other images.
render_upstream_manifest() {
  local url="$1" version="$2" output="$3"
  require_tool curl
  require_tool python3
  curl -fsSL --retry 3 "${url//\{v\}/${version}}" | python3 -c '
import re, sys

version = sys.argv[1].lstrip("v")
documents = re.split(r"(?m)^---\s*$", sys.stdin.read())
kept = [d.strip("\n") for d in documents
        if d.strip() and not re.search(r"(?m)^kind: CustomResourceDefinition\s*$", d)]
if not kept:
    sys.exit("no manifest left after removing the CustomResourceDefinitions")
text = "\n---\n".join(kept) + "\n"
sys.stdout.write(text.replace("v" + version, "{v}").replace(version, "{v}"))
' "${version}" > "${output}"
}
