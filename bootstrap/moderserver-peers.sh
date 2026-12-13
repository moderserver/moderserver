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

# Keeps the host firewall's list of cluster nodes (set cluster_nodes of
# /etc/nftables.nft) equal to the addresses of the nodes of the cluster, so
# only they reach the node's Kubernetes ports and the pod network.

set -eu

# The credential of the K3s network controller, present on servers and workers
KUBECONFIG_FILE="/var/lib/rancher/k3s/agent/k3scontroller.kubeconfig"

current=""
while true; do
  nodes="$(/usr/local/bin/k3s kubectl --kubeconfig "${KUBECONFIG_FILE}" get nodes \
    -o jsonpath='{range .items[*]}{.status.addresses[?(@.type=="InternalIP")].address}{"\n"}{end}' 2>/dev/null |
    grep -E '^[0-9.]+$' | sort | paste -sd, - || true)"
  if [ -n "${nodes}" ] && [ "${nodes}" != "${current}" ]; then
    # One transaction: the list is never empty in between
    if printf 'flush set inet moderserver cluster_nodes\nadd element inet moderserver cluster_nodes { %s }\n' "${nodes}" | nft -f -; then
      current="${nodes}"
      echo "Cluster nodes: ${nodes}"
    fi
  fi
  sleep 15
done
