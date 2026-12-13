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

# Runs the CIS Kubernetes benchmark for K3s on the node with kube-bench and
# fails on any failed check that cis-exceptions.txt does not list.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXCEPTIONS_FILE="${SCRIPT_DIR}/cis-exceptions.txt"

KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
export KUBECONFIG

# renovate: datasource=docker depName=docker.io/aquasec/kube-bench
KUBE_BENCH_IMAGE="docker.io/aquasec/kube-bench:v0.17.0"
BENCHMARK="k3s-cis-1.11"
NAMESPACE="e2e-cis"

echo "--> [E2E] Running the CIS benchmark (${BENCHMARK}) on the node..."

trap 'kubectl delete namespace "${NAMESPACE}" --ignore-not-found=true --wait=false >/dev/null 2>&1 || true' EXIT
kubectl delete namespace "${NAMESPACE}" --ignore-not-found=true >/dev/null 2>&1
kubectl create namespace "${NAMESPACE}" >/dev/null
kubectl label namespace "${NAMESPACE}" pod-security.kubernetes.io/enforce=privileged \
  pod-security.kubernetes.io/warn=privileged >/dev/null

# The benchmark reads the K3s arguments with "journalctl -u k3s". The node has
# no systemd: a stand-in of that name prints the K3s log file instead.
kubectl apply -f - >/dev/null << EOF_MANIFEST
apiVersion: v1
kind: ConfigMap
metadata:
  name: journalctl
  namespace: ${NAMESPACE}
data:
  journalctl: |
    #!/bin/sh
    cat /var/log/k3s.log
---
apiVersion: batch/v1
kind: Job
metadata:
  name: kube-bench
  namespace: ${NAMESPACE}
spec:
  backoffLimit: 0
  template:
    spec:
      hostPID: true
      restartPolicy: Never
      containers:
        - name: kube-bench
          image: ${KUBE_BENCH_IMAGE}
          command: ["kube-bench", "run", "--benchmark", "${BENCHMARK}", "--json"]
          volumeMounts:
            - {name: journalctl, mountPath: /usr/local/bin/journalctl, subPath: journalctl}
            - {name: var-log, mountPath: /var/log, readOnly: true}
            - {name: var-lib-rancher, mountPath: /var/lib/rancher, readOnly: true}
            - {name: etc-rancher, mountPath: /etc/rancher, readOnly: true}
            - {name: var-lib-kubelet, mountPath: /var/lib/kubelet, readOnly: true}
            - {name: etc-cni, mountPath: /etc/cni/net.d, readOnly: true}
            - {name: var-lib-cni, mountPath: /var/lib/cni, readOnly: true}
      volumes:
        - {name: journalctl, configMap: {name: journalctl, defaultMode: 0755}}
        - {name: var-log, hostPath: {path: /var/log}}
        - {name: var-lib-rancher, hostPath: {path: /var/lib/rancher}}
        - {name: etc-rancher, hostPath: {path: /etc/rancher}}
        - {name: var-lib-kubelet, hostPath: {path: /var/lib/kubelet}}
        - {name: etc-cni, hostPath: {path: /etc/cni/net.d}}
        - {name: var-lib-cni, hostPath: {path: /var/lib/cni}}
EOF_MANIFEST

if ! kubectl wait -n "${NAMESPACE}" job/kube-bench --for=condition=Complete --timeout=300s >/dev/null 2>&1; then
  echo "FAIL: kube-bench did not complete." >&2
  kubectl describe pod -n "${NAMESPACE}" -l job-name=kube-bench >&2 || true
  exit 1
fi

REPORT=$(kubectl logs -n "${NAMESPACE}" job/kube-bench)
python3 -c '
import json, sys

exceptions = {}
for line in open(sys.argv[1]):
    line = line.strip()
    if line and not line.startswith("#"):
        number, _, reason = line.partition(" ")
        exceptions[number] = reason.strip()

report = json.load(sys.stdin)
results = [r for c in report["Controls"] for t in c["tests"] for r in t["results"]]
failed = [r for r in results if r["status"] == "FAIL"]
unexpected = [r for r in failed if r["test_number"] not in exceptions]
stale = sorted(set(exceptions) - {r["test_number"] for r in failed})

for r in unexpected:
    print("FAIL: CIS %s %s" % (r["test_number"], r["test_desc"]), file=sys.stderr)
for number in stale:
    print("FAIL: CIS %s is listed in cis-exceptions.txt but no longer fails." % number, file=sys.stderr)
if unexpected or stale:
    sys.exit(1)
print("--> [PASS] CIS benchmark: %d checks passed, %d accepted exceptions."
      % (sum(r["status"] == "PASS" for r in results), len(failed)))
' "${EXCEPTIONS_FILE}" <<< "${REPORT}"
