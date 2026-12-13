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

# Shared by hack/update-crds.sh and hack/verify-crds.sh: where the CRDs of each
# platform component come from, and how they are rendered. Source after common.sh.

# <component>|<CRD file in the component>|<upstream URLs, {v} is the appVersion>|<API groups to keep (optional, default: all)>
CRD_SOURCES=(
  "flux|crds/flux.crds.yaml|https://github.com/fluxcd/flux2/releases/download/{v}/install.yaml|source.toolkit.fluxcd.io helm.toolkit.fluxcd.io"
  "cert-manager|crds/cert-manager.crds.yaml|https://github.com/cert-manager/cert-manager/releases/download/{v}/cert-manager.crds.yaml"
  "gateway-api|crds/gateway-api-crds.yaml|https://github.com/kubernetes-sigs/gateway-api/releases/download/{v}/standard-install.yaml"
  "nginx-gateway-fabric|crds/crds.yaml|https://raw.githubusercontent.com/nginx/nginx-gateway-fabric/v{v}/deploy/crds.yaml"
  "system-upgrade-controller|templates/crd.yaml|https://github.com/rancher/system-upgrade-controller/releases/download/{v}/crd.yaml"
)

# component_app_version <component>: the appVersion of its Chart.yaml
component_app_version() {
  local version
  version="$(sed -n 's/^appVersion: "\(.*\)"$/\1/p' "${CORE_ROOT}/platform/components/$1/Chart.yaml")"
  if [[ -z "${version}" ]]; then
    log_error "No appVersion in platform/components/$1/Chart.yaml"
    return 1
  fi
  echo "${version}"
}

# render_upstream_crds <directory>: download the CRDs of every component at its
# appVersion and write them as <directory>/<component>.yaml.
#
# Only the CustomResourceDefinitions of the upstream files are kept, written in
# one stable form (sorted keys) by a pinned PyYAML, so the result only changes
# when upstream does. 'conversion: None' is what the API server sets by
# default; writing it keeps the GitOps controller from reporting a difference.
render_upstream_crds() {
  local directory="$1" python="${OUTPUT_DIR}/venv/bin/python"
  local source component file urls groups version url inputs
  require_tool curl
  require_tool python3

  if [[ "$("${python}" -c 'import yaml; print(yaml.__version__)' 2>/dev/null)" != "${PYYAML_VERSION}" ]]; then
    log_info "Installing PyYAML ${PYYAML_VERSION} into _output/venv..."
    python3 -m venv "${OUTPUT_DIR}/venv"
    "${OUTPUT_DIR}/venv/bin/pip" install --quiet --disable-pip-version-check "pyyaml==${PYYAML_VERSION}"
  fi

  for source in "${CRD_SOURCES[@]}"; do
    IFS='|' read -r component file urls groups <<< "${source}"
    version="$(component_app_version "${component}")"
    inputs=()
    for url in ${urls}; do
      curl -fsSL --retry 3 -o "${directory}/${component}-${#inputs[@]}.upstream" "${url//\{v\}/${version}}"
      inputs+=("${directory}/${component}-${#inputs[@]}.upstream")
    done
    CRD_GROUPS="${groups:-}" "${python}" - "${directory}/${component}.yaml" "${inputs[@]}" <<'PYTHON'
import os
import sys
import textwrap

import yaml

output, inputs = sys.argv[1], sys.argv[2:]
groups = os.environ.get("CRD_GROUPS", "").split()
rendered = []
for path in inputs:
    with open(path) as stream:
        for doc in yaml.safe_load_all(stream):
            if not doc or doc.get("kind") != "CustomResourceDefinition":
                continue
            if groups and doc["spec"]["group"] not in groups:
                continue
            doc.pop("status", None)
            conversion = doc["spec"].pop("conversion", {"strategy": "None"})
            rendered.append(yaml.safe_dump(doc) + "  conversion:\n" + textwrap.indent(yaml.safe_dump(conversion), "    "))
if not rendered:
    sys.exit("no CustomResourceDefinition found in: " + " ".join(inputs))
with open(output, "w") as stream:
    stream.write("---\n".join(rendered))
PYTHON
  done
}
