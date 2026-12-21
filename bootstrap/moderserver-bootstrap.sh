#!/bin/sh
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

# ModerServer GitOps bootstrap, run at every boot by the moderserver-bootstrap
# OpenRC service once K3s is started.
#
#   1. First boot only: installs Flux from the manifests shipped with the OS
#      image. From then on Flux upgrades itself from Git and this script never
#      touches it again, so the cluster has a single owner per resource.
#   2. Every boot: applies the root configuration (root.yaml) filled in with
#      the values of /etc/moderserver/moderserver.conf.

set -eu

CONF="/etc/moderserver/moderserver.conf"
MANIFESTS_DIR="/usr/share/moderserver/bootstrap"
STATE_DIR="/var/lib/moderserver"
INSTALLED_MARKER="${STATE_DIR}/flux-installed"
KUBECONFIG_FILE="/etc/rancher/k3s/k3s.yaml"

GITOPS_REPO_URL=""
GITOPS_REVISION=""
DOMAIN=""
ADMIN_PASSWORD=""
# shellcheck disable=SC1090
. "${CONF}"

log() {
  echo "$(date '+%Y-%m-%dT%H:%M:%S%z') $*"
}

kubectl() {
  /usr/local/bin/k3s kubectl --kubeconfig "${KUBECONFIG_FILE}" "$@"
}

# Development options passed by a hypervisor as SMBIOS OEM strings
# (QEMU: -smbios type=11,value=moderserver.dev.<name>=<value>).
# Physical machines never carry these strings, so on real hardware every
# option below is off and the node only follows moderserver.conf.
dev_option() {
  for entry in /sys/firmware/dmi/entries/11-*/raw; do
    [ -r "${entry}" ] || continue
    strings "${entry}"
  done 2>/dev/null | sed -n "s/^moderserver\.dev\.$1=//p" | head -n 1
}

# apply <field manager> <kubectl apply arguments>
apply() {
  manager="$1"
  shift
  kubectl apply --server-side --force-conflicts --field-manager="${manager}" "$@"
}

# Applied under the name helm-controller uses, so the release Flux then
# installs from Git owns every field and can also remove one.
install_flux() {
  apply helm-controller -f "${MANIFESTS_DIR}/flux-crds.yaml" &&
    kubectl wait --for=condition=Established --timeout=120s \
      crd/gitrepositories.source.toolkit.fluxcd.io crd/helmreleases.helm.toolkit.fluxcd.io &&
    apply helm-controller -f "${MANIFESTS_DIR}/flux.yaml"
}

# Escape a value for use as a sed replacement
sed_value() {
  printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

apply_root() {
  sed \
    -e "s|\${GITOPS_REPO_URL}|$(sed_value "${GITOPS_REPO_URL}")|g" \
    -e "s|\${GITOPS_REVISION}|$(sed_value "${GITOPS_REVISION}")|g" \
    -e "s|\${DOMAIN}|$(sed_value "${DOMAIN}")|g" \
    "${MANIFESTS_DIR}/root.yaml" | apply moderserver-bootstrap -f -
}

# What the owner chose at installation and Git cannot hold: a Secret that the
# components concerned read as values (valuesFrom in platform/system).
apply_owner_values() {
  kubectl create secret generic moderserver-owner --namespace flux-system \
    --from-literal=values.yaml="adminPassword: \"${ADMIN_PASSWORD}\"" \
    --dry-run=client -o yaml | apply moderserver-bootstrap -f -
}

DEV_REPO_URL="$(dev_option gitops-repo-url)"
if [ -n "${DEV_REPO_URL}" ]; then
  log "Development override: following GitOps repository ${DEV_REPO_URL}"
  GITOPS_REPO_URL="${DEV_REPO_URL}"
fi

log "Waiting for the Kubernetes API..."
until kubectl get --raw /readyz >/dev/null 2>&1; do
  sleep 2
done

# Development only: hand the admin kubeconfig to the hypervisor over the serial
# console so test tooling can reach the cluster without any login on the node.
if [ "$(dev_option serial-kubeconfig)" = "true" ]; then
  # The host firewall closes the API to the network; test tooling needs it.
  nft add element inet moderserver open_ports '{ 6443 }'
  {
    echo "===BEGIN_MODERSERVER_KUBECONFIG==="
    cat "${KUBECONFIG_FILE}"
    echo "===END_MODERSERVER_KUBECONFIG==="
  } > /dev/ttyS0
fi

mkdir -p "${STATE_DIR}"
if [ ! -f "${INSTALLED_MARKER}" ]; then
  log "First boot: installing Flux from the OS image..."
  until install_flux; do
    log "Flux installation not complete yet, retrying..."
    sleep 5
  done
  touch "${INSTALLED_MARKER}"
  log "Flux installed; it is now reconciled from Git."
fi

log "Applying root configuration (${GITOPS_REPO_URL} @ ${GITOPS_REVISION})..."
until apply_owner_values && apply_root; do
  sleep 5
done
log "GitOps bootstrap complete."
