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

# Regenerate the CRD files of the platform components from the upstream release
# that matches each component's appVersion (Chart.yaml).
#
#   hack/update-crds.sh           rewrite the CRD files
#   hack/update-crds.sh --check   change nothing, fail if a file is out of date
#
# Prerequisites: curl, python3 with PyYAML.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
require_tool curl
require_tool python3

CHECK=false
if [[ "${1:-}" == "--check" ]]; then
  CHECK=true
elif [[ $# -gt 0 ]]; then
  log_error "Usage: $0 [--check]"
  exit 1
fi

if ! python3 -c 'import yaml' 2>/dev/null; then
  log_error "python3 needs the PyYAML module (pip install pyyaml)"
  exit 1
fi

# <component>|<CRD file in the component>|<upstream URLs, {v} is the appVersion>
SOURCES=(
  "argocd|crds/argocd.crds.yaml|https://raw.githubusercontent.com/argoproj/argo-cd/{v}/manifests/crds/application-crd.yaml https://raw.githubusercontent.com/argoproj/argo-cd/{v}/manifests/crds/applicationset-crd.yaml https://raw.githubusercontent.com/argoproj/argo-cd/{v}/manifests/crds/appproject-crd.yaml"
  "cert-manager|crds/cert-manager.crds.yaml|https://github.com/cert-manager/cert-manager/releases/download/{v}/cert-manager.crds.yaml"
  "gateway-api|crds/gateway-api-crds.yaml|https://github.com/kubernetes-sigs/gateway-api/releases/download/{v}/standard-install.yaml"
  "nginx-gateway-fabric|crds/crds.yaml|https://raw.githubusercontent.com/nginx/nginx-gateway-fabric/v{v}/deploy/crds.yaml"
  "system-upgrade-controller|templates/crd.yaml|https://github.com/rancher/system-upgrade-controller/releases/download/{v}/crd.yaml"
)

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

# render_crds <output> <input>...: keep the CustomResourceDefinitions of the
# upstream files and write them in one stable form (sorted keys), so the result
# only changes when upstream does. 'conversion: None' is what the API server
# sets by default; writing it keeps Argo CD from reporting a difference.
render_crds() {
  python3 - "$@" <<'PYTHON'
import sys
import textwrap

import yaml

output, inputs = sys.argv[1], sys.argv[2:]
rendered = []
for path in inputs:
    with open(path) as stream:
        for doc in yaml.safe_load_all(stream):
            if not doc or doc.get("kind") != "CustomResourceDefinition":
                continue
            doc.pop("status", None)
            conversion = doc["spec"].pop("conversion", {"strategy": "None"})
            rendered.append(yaml.safe_dump(doc) + "  conversion:\n" + textwrap.indent(yaml.safe_dump(conversion), "    "))
if not rendered:
    sys.exit("no CustomResourceDefinition found in: " + " ".join(inputs))
with open(output, "w") as stream:
    stream.write("---\n".join(rendered))
PYTHON
}

OUTDATED=0
for source in "${SOURCES[@]}"; do
  IFS='|' read -r component file urls <<< "${source}"
  chart_dir="${CORE_ROOT}/platform/components/${component}"
  version="$(sed -n 's/^appVersion: "\(.*\)"$/\1/p' "${chart_dir}/Chart.yaml")"
  if [[ -z "${version}" ]]; then
    log_error "No appVersion in ${chart_dir}/Chart.yaml"
    exit 1
  fi

  inputs=()
  for url in ${urls}; do
    input="${WORK_DIR}/${component}-${#inputs[@]}.yaml"
    curl -fsSL --retry 3 -o "${input}" "${url//\{v\}/${version}}"
    inputs+=("${input}")
  done
  render_crds "${WORK_DIR}/${component}.yaml" "${inputs[@]}"

  if cmp -s "${WORK_DIR}/${component}.yaml" "${chart_dir}/${file}"; then
    log_info "${component} ${version}: CRDs are up to date."
  elif [[ "${CHECK}" == "true" ]]; then
    log_error "${component} ${version}: ${file} differs from upstream. Run hack/update-crds.sh."
    OUTDATED=$((OUTDATED + 1))
  else
    cp "${WORK_DIR}/${component}.yaml" "${chart_dir}/${file}"
    log_pass "${component} ${version}: CRDs updated (${file})."
  fi
done

if [[ "${OUTDATED}" -gt 0 ]]; then
  exit 1
fi
log_pass "CRDs match the upstream release of every component."
