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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"
require_tool qemu-system-x86_64
require_tool qemu-img
require_tool kubectl
require_tool python3

# Several machines: each has a name (VM_NAME) and its own files, and they share
# a network (VM_NETWORK=bridge). The machine without a name is the first
# server of the cluster; the kubeconfig is always the one of that server.
VM_NAME="${VM_NAME:-}"
VM_NETWORK="${VM_NETWORK:-user}"
VM_BRIDGE="${VM_BRIDGE:-virbr0}"
# A network card address of its own for a named machine
VM_MAC="52:54:00:12:34:56"
if [[ -n "${VM_NAME}" ]]; then
  VM_MAC="52:54:00:$(printf '%s' "${VM_NAME}" | md5sum | sed -E 's/^(..)(..)(..).*/\1:\2:\3/')"
fi

KUBECONFIG_OUT="${OUTPUT_DIR}/kubeconfig.yaml"
PID_FILE="${OUTPUT_DIR}/run-qemu${VM_NAME:+-${VM_NAME}}.pid"
RUN_DIR="${OUTPUT_DIR}/qemu-run${VM_NAME:+-${VM_NAME}}"
STATE_FILE="${RUN_DIR}/state.env"
VM_DISK="${RUN_DIR}/disk.qcow2"
SERIAL_LOG="${RUN_DIR}/serial.log"
INSTALL_LOG="${RUN_DIR}/install.log"
MONITOR_SOCK="${RUN_DIR}/monitor.sock"
mkdir -p "${OUTPUT_DIR}"

PORT_API="${PORT_API:-16443}"
PORT_HTTP="${PORT_HTTP:-18080}"
PORT_HTTPS="${PORT_HTTPS:-18443}"

# bios (default) or uefi: firmware the virtual machine installs and boots with
FIRMWARE="${FIRMWARE:-bios}"
# Directory holding the UEFI firmware; searched in the usual locations when unset
OVMF_DIR="${OVMF_DIR:-}"

# Extra blank disks, which the installer prepares as bulk storage
VM_BULK_DISKS="${VM_BULK_DISKS:-0}"
# An installation configuration (moderserver.conf) to put on a volume labelled
# MODERSERVER, as an owner would on a USB stick
INSTALL_CONF="${INSTALL_CONF:-}"
# The platform the machine first follows (default: this working tree) and the
# installer it is installed from (INSTALLER_ISO, default: the one built from
# this working tree): the upgrade test sets both to a released version
PLATFORM_ROOT="${PLATFORM_ROOT:-${CORE_ROOT}}"
# Seconds to wait for the unattended installation and for a boot to reach K3s
INSTALL_TIMEOUT=900
BOOT_TIMEOUT=420

MODE="interactive"
# The machine follows a local mirror of the working tree, not the Git
# repository of bootstrap/moderserver.conf. The mirror is served over HTTP,
# which Flux accepts, on a port its source-controller may reach outside the
# cluster (SSH or HTTPS), so the platform opens nothing for the tests
GITOPS_MIRROR_PORT=443
# Where the machines reach this host, and where the mirror listens
HOST_ADDRESS="10.0.2.2"
MIRROR_LISTEN="127.0.0.1"
if [[ "${VM_NETWORK}" == "bridge" ]]; then
  HOST_ADDRESS="$(ip -4 -o addr show dev "${VM_BRIDGE}" | awk '{sub("/.*", "", $4); print $4; exit}')"
  MIRROR_LISTEN="${HOST_ADDRESS}"
fi
GITOPS_MIRROR_URL="http://${HOST_ADDRESS}:${GITOPS_MIRROR_PORT}/cgi-bin/git/moderserver.git"
# The working tree of the application catalog (the apps repository), mirrored
# the same way when given
APPS_ROOT="${APPS_ROOT:-}"
APPS_MIRROR_URL="http://${HOST_ADDRESS}:${GITOPS_MIRROR_PORT}/cgi-bin/git/apps.git"

# A machine that joins a cluster (CLUSTER_SERVER in its installation
# configuration) is a worker: it has no kubeconfig and no GitOps mirror of its own
VM_ROLE="server"
if [[ -n "${INSTALL_CONF:-}" ]] && grep -q '^CLUSTER_SERVER="\{0,1\}[^"]' "${INSTALL_CONF}"; then
  VM_ROLE="worker"
fi

# The address of this machine on the bridge, once it has talked to the host
vm_address() {
  ip -4 neigh show dev "${VM_BRIDGE}" | awk -v mac="${VM_MAC}" '$3 == mac {print $1; exit}'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --daemon)
      MODE="daemon"
      shift
      ;;
    --stop)
      MODE="stop"
      shift
      ;;
    --status)
      MODE="status"
      shift
      ;;
    --wait)
      MODE="wait"
      shift
      ;;
    --reboot)
      MODE="reboot"
      shift
      ;;
    --release)
      MODE="release"
      RELEASE_TREE="${2:?--release needs the directory of the version to release}"
      shift 2
      RELEASE_IMAGES=""
      if [[ $# -gt 0 && "$1" != -* ]]; then
        RELEASE_IMAGES="$1"
        shift
      fi
      ;;
    --sync)
      MODE="sync"
      shift
      SYNC_IMAGES=()
      while [[ $# -gt 0 && "$1" != -* ]]; do
        SYNC_IMAGES+=("$1")
        shift
      done
      ;;
    --kubeconfig)
      echo "${KUBECONFIG_OUT}"
      exit 0
      ;;
    --apps-url)
      echo "${APPS_MIRROR_URL}"
      exit 0
      ;;
    -h|--help)
      echo "ModerServer QEMU Machine Runner"
      echo ""
      echo "Boots the installer ISO on a blank virtual disk (unattended, offline"
      echo "installation), then boots the installed system from that disk alone."
      echo ""
      echo "Usage:"
      echo "  $0                  Install and start an interactive ModerServer QEMU machine (Ctrl+C to stop)"
      echo "  $0 --daemon         Install and start the machine in background and export kubeconfig"
      echo "  $0 --wait           Wait until the platform of the running machine is fully reconciled"
      echo "  $0 --reboot         Gracefully power the running machine off and boot it again from its disk"
      echo "  $0 --sync [image...]  Publish the current working trees (platform and applications) to the running machine,"
      echo "                      with the images of the local Docker that are not published"
      echo "  $0 --release <directory> [images]  Release a copy of the platform to the running machine, as the version its"
      echo "                      platform chart states (platform/system/Chart.yaml): the machine upgrades to it."
      echo "                      [images] is a directory of image archives (*.tar) the version needs and that are not published"
      echo "  $0 --stop           Stop and clean up the running ModerServer QEMU machine"
      echo "  $0 --status         Check status of the ModerServer QEMU machine"
      echo "  $0 --kubeconfig     Print path to the generated kubeconfig file"
      echo "  $0 --apps-url       Print the address the machine follows the application catalog at (APPS_ROOT)"
      echo ""
      echo "Environment:"
      echo "  FIRMWARE=bios|uefi  Firmware to install and boot with (default: bios)"
      echo "  APPS_ROOT=<path>    Working tree of the application catalog (the apps repository): mirrored for the"
      echo "                      machine like this one, and published by --sync"
      exit 0
      ;;
    *)
      log_error "Unknown argument: $1"
      exit 1
      ;;
  esac
done

# The node follows version tags: the local mirror serves a working tree as
# the version its platform chart states
platform_version() {
  echo "v$(sed -n 's/^version: //p' "$1/platform/system/Chart.yaml")"
}
# Branch the mirror of the application catalog serves
APPS_REVISION="main"
DOMAIN=$(sed -n 's/^DOMAIN="\(.*\)"$/\1/p' "${CORE_ROOT}/bootstrap/moderserver.conf")

vm_pid() {
  local pid=""
  if [[ -f "${PID_FILE}" ]]; then
    pid=$(cat "${PID_FILE}" 2>/dev/null || true)
  fi
  if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
    echo "${pid}"
  fi
}

save_logs() {
  if [[ -f "${INSTALL_LOG}" ]]; then
    cp -f "${INSTALL_LOG}" "${OUTPUT_DIR}/install.log"
  fi
  if [[ -f "${SERIAL_LOG}" ]]; then
    cp -f "${SERIAL_LOG}" "${OUTPUT_DIR}/serial.log"
  fi
}

kill_vm() {
  local pid
  pid=$(vm_pid)
  if [[ -n "${pid}" ]]; then
    kill "${pid}" 2>/dev/null || true
    for _ in $(seq 1 10); do
      if ! kill -0 "${pid}" 2>/dev/null; then
        break
      fi
      sleep 1
    done
    kill -9 "${pid}" 2>/dev/null || true
  fi
  rm -f "${PID_FILE}"
}

stop_vm() {
  if [[ "${VM_ROLE}" == "server" ]]; then
    docker rm -f moderserver-git-mirror >/dev/null 2>&1 || true
  fi
  if [[ -n "$(vm_pid)" ]]; then
    log_info "Stopping ModerServer QEMU virtual machine (PID: $(vm_pid))..."
  fi
  kill_vm
  pkill -f "${RUN_DIR}/" 2>/dev/null || true
  save_logs
  rm -rf "${RUN_DIR}"
  log_pass "ModerServer QEMU machine stopped cleanly."
}

IMAGE_ISO="${INSTALLER_ISO:-${OUTPUT_DIR}/moderserver-alpine-${ALPINE_VERSION}.iso}"

prepare_vm_storage() {
  log_info "Preparing virtual machine storage..."
  if [[ ! -f "${IMAGE_ISO}" ]]; then
    log_error "ModerServer installer image not found: ${IMAGE_ISO}"
    log_error "Please run 'make build-image' first before starting the QEMU machine."
    exit 1
  fi

  rm -rf "${RUN_DIR}"
  mkdir -p "${RUN_DIR}"
  qemu-img create -f qcow2 "${VM_DISK}" 20G >/dev/null
  local i
  for i in $(seq 1 "${VM_BULK_DISKS}"); do
    # Smaller than the system disk: the installer must prefer the SSD
    qemu-img create -f qcow2 "${RUN_DIR}/bulk${i}.qcow2" 8G >/dev/null
  done
  if [[ -n "${INSTALL_CONF}" ]]; then
    require_tool mkfs.vfat
    require_tool mcopy
    truncate -s 8M "${RUN_DIR}/conf.img"
    mkfs.vfat -n MODERSERVER "${RUN_DIR}/conf.img" >/dev/null
    mcopy -i "${RUN_DIR}/conf.img" "${INSTALL_CONF}" ::moderserver.conf
  fi

  if [[ "${FIRMWARE}" == "uefi" ]]; then
    find_uefi_firmware
    cp "${OVMF_VARS}" "${RUN_DIR}/uefi-vars.${OVMF_FORMAT}"
  fi
}

# Locates the UEFI firmware and sets OVMF_CODE, OVMF_VARS and OVMF_FORMAT.
# Fedora ships it as qcow2 images in /usr/share/edk2/ovmf, Debian and Ubuntu as
# raw .fd images in /usr/share/OVMF.
find_uefi_firmware() {
  local dir extension
  local -a dirs=(/usr/share/edk2/ovmf /usr/share/OVMF)
  if [[ -n "${OVMF_DIR}" ]]; then
    dirs=("${OVMF_DIR}")
  fi
  for dir in "${dirs[@]}"; do
    for extension in qcow2 fd; do
      if [[ -f "${dir}/OVMF_CODE_4M.${extension}" && -f "${dir}/OVMF_VARS_4M.${extension}" ]]; then
        OVMF_CODE="${dir}/OVMF_CODE_4M.${extension}"
        OVMF_VARS="${dir}/OVMF_VARS_4M.${extension}"
        OVMF_FORMAT="qcow2"
        if [[ "${extension}" == "fd" ]]; then
          OVMF_FORMAT="raw"
        fi
        return 0
      fi
    done
  done
  log_error "UEFI firmware (OVMF_CODE_4M and OVMF_VARS_4M, as .qcow2 or .fd) not found in: ${dirs[*]}; set OVMF_DIR."
  exit 1
}

# snapshot_working_tree <mirror> <working tree> <branch>
# Snapshot a working tree (committed or not) into its bare mirror, on a
# branch, without touching the host index or working tree
snapshot_working_tree() {
  local mirror="${RUN_DIR}/git/$1.git" tree="$2" branch="$3"
  if [[ ! -d "${mirror}" ]]; then
    log_error "No local GitOps mirror found (is a machine running?)."
    exit 1
  fi
  local tmp_git_idx="${RUN_DIR}/temp-git-index"
  local parent local_tree local_commit
  parent=$(GIT_DIR="${mirror}" git rev-parse --verify --quiet "refs/heads/${branch}" || GIT_DIR="${mirror}" git rev-parse HEAD)
  local_tree=$(GIT_DIR="${mirror}" GIT_INDEX_FILE="${tmp_git_idx}" git --work-tree="${tree}" add -A && GIT_DIR="${mirror}" GIT_INDEX_FILE="${tmp_git_idx}" git write-tree)
  # The snapshot commit only lives in the throwaway mirror: give it a fixed
  # identity so it works on machines with no Git identity configured (CI runners)
  local_commit=$(GIT_DIR="${mirror}" git \
    -c user.name="ModerServer Dev Snapshot" -c user.email="dev-snapshot@moderserver.invalid" \
    commit-tree "${local_tree}" -p "${parent}" -m "ModerServer Local Dev Snapshot")
  rm -f "${tmp_git_idx}"
  GIT_DIR="${mirror}" git update-ref "refs/heads/${branch}" "${local_commit}"
}

# release_platform <working tree>: snapshot a working tree of the platform and
# tag it in the mirror as the version it states
release_platform() {
  snapshot_working_tree moderserver "$1" main
  # A repository checked out at a tag or a commit has no current branch, and
  # Flux does not clone a repository without one
  GIT_DIR="${RUN_DIR}/git/moderserver.git" git symbolic-ref HEAD refs/heads/main
  GIT_DIR="${RUN_DIR}/git/moderserver.git" git update-ref "refs/tags/$(platform_version "$1")" refs/heads/main
}

prepare_git_mirror() {
  if [[ "${VM_ROLE}" != "server" ]]; then
    return 0
  fi
  require_tool docker

  log_info "Preparing local GitOps mirror..."
  local local_git_dir="${RUN_DIR}/git"
  mkdir -p "${local_git_dir}"
  git clone --bare "${CORE_ROOT}" "${local_git_dir}/moderserver.git" >/dev/null 2>&1
  # The versions of the mirror are the ones released to it, not the ones of the repository
  local tag
  for tag in $(GIT_DIR="${local_git_dir}/moderserver.git" git for-each-ref --format='%(refname)' refs/tags); do
    GIT_DIR="${local_git_dir}/moderserver.git" git update-ref -d "${tag}"
  done
  release_platform "${PLATFORM_ROOT}"
  if [[ -n "${APPS_ROOT}" ]]; then
    git clone --bare "${APPS_ROOT}" "${local_git_dir}/apps.git" --quiet
    snapshot_working_tree apps "${APPS_ROOT}" "${APPS_REVISION}"
  fi

  docker rm -f moderserver-git-mirror >/dev/null 2>&1 || true
  if (echo > "/dev/tcp/${MIRROR_LISTEN}/${GITOPS_MIRROR_PORT}") 2>/dev/null; then
    log_error "Port ${GITOPS_MIRROR_PORT} of ${MIRROR_LISTEN} is in use on this machine: the local GitOps mirror needs it."
    exit 1
  fi
  docker run -d --name moderserver-git-mirror \
    --net=host \
    -v "${local_git_dir}":/git \
    "alpine:${ALPINE_VERSION}" sh -c "
      apk add --no-cache git git-daemon busybox-extras >/dev/null 2>&1
      mkdir -p /www/cgi-bin
      printf '#!/bin/sh\nexport GIT_PROJECT_ROOT=/git GIT_HTTP_EXPORT_ALL=1\nexec git -c safe.directory=* http-backend\n' > /www/cgi-bin/git
      chmod +x /www/cgi-bin/git
      exec httpd -f -p ${MIRROR_LISTEN}:${GITOPS_MIRROR_PORT} -h /www" >/dev/null

  log_info "Waiting for local GitOps mirror to become responsive on port ${GITOPS_MIRROR_PORT}..."
  local mirror_ready=false
  for _ in $(seq 1 60); do
    if (echo > "/dev/tcp/${MIRROR_LISTEN}/${GITOPS_MIRROR_PORT}") 2>/dev/null; then
      mirror_ready=true
      break
    fi
    sleep 1
  done
  if [[ "${mirror_ready}" != "true" ]]; then
    log_error "Local GitOps mirror did not start."
    docker logs moderserver-git-mirror >&2 || true
    exit 1
  fi
  log_pass "Local GitOps mirror initialized (${GITOPS_MIRROR_URL}, version $(platform_version "${PLATFORM_ROOT}"))."
}

# Common QEMU arguments (machine, CPU, firmware, system disk) in QEMU_ARGS
qemu_base_args() {
  local smp_cpus
  smp_cpus=$(nproc 2>/dev/null || echo 2)
  if [[ "${smp_cpus}" -gt 4 ]]; then
    smp_cpus=4
  fi

  QEMU_ARGS=("-accel" "tcg,thread=multi" "-cpu" "max")
  if [[ -e /dev/kvm ]] && [[ -w /dev/kvm ]]; then
    QEMU_ARGS=("-enable-kvm" "-cpu" "host")
  fi
  QEMU_ARGS+=("-m" "4096" "-smp" "${smp_cpus}" "-display" "none")
  # The system disk is an SSD (rotation_rate=1); the bulk disks below are hard
  # disks, as virtio disks report themselves
  QEMU_ARGS+=("-device" "virtio-scsi-pci" "-device" "scsi-hd,drive=system,rotation_rate=1")
  QEMU_ARGS+=("-drive" "file=${VM_DISK},if=none,id=system,format=qcow2,cache=unsafe")
  local extra
  for extra in "${RUN_DIR}"/bulk*.qcow2; do
    if [[ -f "${extra}" ]]; then
      QEMU_ARGS+=("-drive" "file=${extra},if=virtio,format=qcow2,cache=unsafe")
    fi
  done
  if [[ -f "${RUN_DIR}/conf.img" ]]; then
    QEMU_ARGS+=("-drive" "file=${RUN_DIR}/conf.img,if=virtio,format=raw,readonly=on")
  fi

  if [[ "${FIRMWARE}" == "uefi" ]]; then
    QEMU_ARGS+=("-machine" "q35")
    find_uefi_firmware
    QEMU_ARGS+=("-drive" "if=pflash,format=${OVMF_FORMAT},unit=0,readonly=on,file=${OVMF_CODE}")
    QEMU_ARGS+=("-drive" "if=pflash,format=${OVMF_FORMAT},unit=1,file=${RUN_DIR}/uefi-vars.${OVMF_FORMAT}")
  fi
}

# Stage 1: boot the installer ISO on the blank disk. The installer runs
# unattended and powers the machine off when done. The network card is present
# but isolated (restrict=on), which proves the installation is fully offline.
install_vm() {
  qemu_base_args
  if [[ -e /dev/kvm ]] && [[ -w /dev/kvm ]]; then
    log_info "Hardware virtualization (/dev/kvm) detected. KVM acceleration enabled."
  else
    log_info "Hardware acceleration not available. Using multi-threaded TCG emulation."
  fi

  log_info "Installing ModerServer from ${IMAGE_ISO} (${FIRMWARE}, offline, unattended)..."
  : > "${INSTALL_LOG}"
  qemu-system-x86_64 \
    "${QEMU_ARGS[@]}" \
    -boot d \
    -cdrom "${IMAGE_ISO}" \
    -nic "user,model=virtio-net-pci,restrict=on,mac=${VM_MAC}" \
    -no-reboot \
    -serial file:"${INSTALL_LOG}" >/dev/null 2>&1 &
  local pid=$!
  echo "${pid}" > "${PID_FILE}"

  local elapsed=0
  while kill -0 "${pid}" 2>/dev/null; do
    if grep -q "===MODERSERVER_INSTALL_FAILED===" "${INSTALL_LOG}" 2>/dev/null; then
      break
    fi
    if [[ "${elapsed}" -ge "${INSTALL_TIMEOUT}" ]]; then
      log_error "Timed out after ${INSTALL_TIMEOUT}s waiting for the installation to finish."
      break
    fi
    if (( elapsed > 0 && elapsed % 30 == 0 )); then
      log_info "Installation in progress (${elapsed}s)..."
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  if kill -0 "${pid}" 2>/dev/null || ! grep -q "===MODERSERVER_INSTALL_COMPLETE===" "${INSTALL_LOG}"; then
    log_error "ModerServer installation did not complete. Installer console:"
    cat "${INSTALL_LOG}" >&2
    kill_vm
    save_logs
    exit 1
  fi
  rm -f "${PID_FILE}"
  log_pass "ModerServer installed on the virtual disk in ${elapsed}s."
}

# Stage 2: boot the installed system from its disk alone (no installation media)
start_vm() {
  qemu_base_args

  # Development options read by bootstrap/moderserver-bootstrap.sh on the node
  local dev_options="value=moderserver.dev.serial-kubeconfig=true,value=moderserver.dev.gitops-repo-url=${GITOPS_MIRROR_URL}"

  local netdev="user,id=net0,hostfwd=tcp:127.0.0.1:${PORT_API}-:6443,hostfwd=tcp:127.0.0.1:${PORT_HTTP}-:80,hostfwd=tcp:127.0.0.1:${PORT_HTTPS}-:443"
  if [[ "${VM_NETWORK}" == "bridge" ]]; then
    netdev="bridge,id=net0,br=${VM_BRIDGE}"
  fi

  log_info "Booting ModerServer from its disk (4GB RAM)..."
  : > "${SERIAL_LOG}"
  rm -f "${MONITOR_SOCK}"
  qemu-system-x86_64 \
    "${QEMU_ARGS[@]}" \
    -smbios "type=11,${dev_options}" \
    -netdev "${netdev}" \
    -device "virtio-net-pci,netdev=net0,mac=${VM_MAC}" \
    -monitor "unix:${MONITOR_SOCK},server,nowait" \
    -serial file:"${SERIAL_LOG}" >/dev/null 2>&1 &
  QEMU_PID=$!
  echo "${QEMU_PID}" > "${PID_FILE}"

  if [[ "${VM_ROLE}" == "worker" ]]; then
    # Named after its network card by the installer
    local node_name
    node_name="moderserver-$(printf '%s' "${VM_MAC}" | tr -d ':' | tail -c 6)"
    log_info "Waiting for the worker '${node_name}' to join the cluster..."
    if ! kubectl --kubeconfig "${KUBECONFIG_OUT}" wait --for=create "node/${node_name}" --timeout="${BOOT_TIMEOUT}s" >/dev/null ||
      ! kubectl --kubeconfig "${KUBECONFIG_OUT}" wait --for=condition=Ready "node/${node_name}" --timeout=180s; then
      log_error "The worker '${node_name}' did not join the cluster. Serial console:"
      tail -n 60 "${SERIAL_LOG}" >&2
      exit 1
    fi
    log_pass "Worker '${node_name}' joined the cluster."
    return 0
  fi

  log_info "Waiting for ModerServer OS to boot and initialize K3s..."
  local elapsed=0
  while [[ "${elapsed}" -lt "${BOOT_TIMEOUT}" ]]; do
    if grep -q "===END_MODERSERVER_KUBECONFIG===" "${SERIAL_LOG}" 2>/dev/null; then
      break
    fi
    if ! kill -0 "${QEMU_PID}" 2>/dev/null; then
      log_error "QEMU process exited unexpectedly."
      cat "${SERIAL_LOG}" >&2
      exit 1
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  if [[ "${elapsed}" -ge "${BOOT_TIMEOUT}" ]]; then
    log_error "Timed out after ${BOOT_TIMEOUT}s waiting for ModerServer to boot. Serial console:"
    tail -n 60 "${SERIAL_LOG}" >&2
    stop_vm
    exit 1
  fi

  # Extract kubeconfig emitted by the node (development option serial-kubeconfig)
  awk '
    /===BEGIN_MODERSERVER_KUBECONFIG===/ { flag=1; block=""; next }
    /===END_MODERSERVER_KUBECONFIG===/   { flag=0; if (length(block) > 100) { printf "%s", block; exit } }
    flag { block = block $0 "\n" }
  ' "${SERIAL_LOG}" | tr -d '\r' > "${KUBECONFIG_OUT}"
  local api="127.0.0.1:${PORT_API}"
  if [[ "${VM_NETWORK}" == "bridge" ]]; then
    api="$(vm_address):6443"
  fi
  sed -i -E "s#server: https://.*:6443#server: https://${api}#" "${KUBECONFIG_OUT}"
  chmod 600 "${KUBECONFIG_OUT}"
  export KUBECONFIG="${KUBECONFIG_OUT}"

  log_info "Waiting for Kubernetes API server to become responsive on port ${PORT_API}..."
  local api_ready=false
  for _ in $(seq 1 60); do
    if kubectl --kubeconfig "${KUBECONFIG_OUT}" --request-timeout=2s get nodes >/dev/null 2>&1; then
      api_ready=true
      break
    fi
    sleep 1
  done

  if [[ "${api_ready}" != "true" ]]; then
    log_error "Kubernetes API server in ModerServer VM did not respond in time."
    stop_vm
    exit 1
  fi

  log_pass "ModerServer QEMU Virtual Machine is online (booted in ${elapsed}s)!"
}

# Graceful power-off (ACPI power button, handled by acpid on the node)
power_off_vm() {
  local pid
  pid=$(vm_pid)
  if [[ -z "${pid}" ]]; then
    log_error "ModerServer QEMU machine is not running."
    exit 1
  fi
  log_info "Powering off ModerServer gracefully..."
  python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
time.sleep(0.5)
s.sendall(b"system_powerdown\n")
time.sleep(1)
' "${MONITOR_SOCK}"
  for _ in $(seq 1 120); do
    if ! kill -0 "${pid}" 2>/dev/null; then
      rm -f "${PID_FILE}"
      log_pass "ModerServer powered off cleanly."
      return 0
    fi
    sleep 1
  done
  log_error "ModerServer did not power off within 120s."
  exit 1
}

wait_for_k8s_node() {
  log_info "Waiting for Kubernetes node registration (importing staged container images)..."
  local node_registered=false
  for i in $(seq 1 180); do
    if [ -n "$(kubectl --kubeconfig "${KUBECONFIG_OUT}" get nodes -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)" ]; then
      node_registered=true
      break
    fi
    if (( i % 15 == 0 )); then
      log_info "Staging in progress, waiting for Kubelet node registration (${i}/180)..."
    fi
    sleep 2
  done

  if [[ "${node_registered}" != "true" ]]; then
    log_error "Kubernetes node failed to register within timeout."
    stop_vm
    exit 1
  fi

  log_info "Waiting for Kubernetes node to reach Ready state..."
  if ! kubectl --kubeconfig "${KUBECONFIG_OUT}" wait --for=condition=Ready nodes --all --timeout=180s; then
    log_error "Kubernetes node failed to become Ready within timeout."
    stop_vm
    exit 1
  fi
  log_pass "Kubernetes node is Ready!"
}

wait_for_platform() {
  local kubectl=(kubectl --kubeconfig "${KUBECONFIG_OUT}")

  # 1. The node installs Flux from the OS image at first boot
  log_info "Waiting for Flux to be installed and started by the node..."
  local dep
  for dep in source-controller helm-controller; do
    for _ in $(seq 1 90); do
      if "${kubectl[@]}" get deployment -n flux-system "${dep}" >/dev/null 2>&1; then
        break
      fi
      sleep 2
    done
    if ! "${kubectl[@]}" rollout status deployment -n flux-system "${dep}" --timeout=180s; then
      log_error "Flux deployment '${dep}' failed to reach ready state. This indicates an OS/bootstrap packaging defect."
      "${kubectl[@]}" describe deployment -n flux-system "${dep}" >&2 || true
      "${kubectl[@]}" get pods -n flux-system -o wide >&2 || true
      exit 1
    fi
  done
  log_pass "Flux controllers are ready."

  # 2. Flux reconciles the root release and every component it declares.
  #    The list of components comes from the cluster (platform/system), not from here.
  log_info "Waiting for Flux to reconcile the platform releases..."
  local heads states pending line name ready revision head
  for i in $(seq 1 240); do
    # A release is done when it is Ready for the revision its Git repository
    # (the platform's, or the application catalog's) is at now
    heads=$("${kubectl[@]}" get gitrepositories -n flux-system \
      -o jsonpath='{range .items[*]}{.metadata.name}={.status.artifact.revision}{"\n"}{end}' 2>/dev/null || true)
    states=$("${kubectl[@]}" get helmreleases -n flux-system \
      -o jsonpath='{range .items[*]}{.metadata.name}={.status.conditions[?(@.type=="Ready")].status}/{.status.lastAttemptedRevision}/{.spec.chart.spec.sourceRef.name}{"\n"}{end}' 2>/dev/null || true)
    pending=""
    while IFS= read -r line; do
      if [[ -z "${line}" ]]; then
        continue
      fi
      name="${line%%=*}"
      line="${line#*=}"
      ready="${line%%/*}"
      revision="${line#*/}"
      head=$(grep "^${revision##*/}=" <<< "${heads}" | cut -d= -f2- || true)
      revision="${revision%/*}"
      # (a chart from Git is versioned <version>+<first 12 characters of the commit>)
      head="${head##*:}"
      if [[ "${ready}" != "True" || -z "${head}" || "${revision}" != *"+${head:0:12}" ]]; then
        pending+="${name} "
      fi
    done <<< "${states}"
    # The root release creates the others once it is installed
    if [[ "$(echo "${states}" | grep -c .)" -gt 1 && -z "${pending}" ]]; then
      log_pass "All platform releases are ready in Flux: $(echo "${states}" | cut -d= -f1 | tr '\n' ' ')"
      break
    fi
    if (( i % 10 == 0 )); then
      log_info "Reconciliation in progress, waiting on: ${pending:-root release}..."
    fi
    pending="${pending:-root release}"
    sleep 2
  done

  if [[ -n "${pending}" ]]; then
    log_error "Platform releases failed to become ready within timeout: ${pending}"
    "${kubectl[@]}" get gitrepositories,helmcharts,helmreleases -n flux-system -o wide >&2 || true
    "${kubectl[@]}" logs -n flux-system -l app.kubernetes.io/component=helm-controller --tail=50 >&2 || true
    "${kubectl[@]}" logs -n flux-system -l app.kubernetes.io/component=source-controller --tail=50 >&2 || true
    "${kubectl[@]}" get pods -A >&2 || true
    exit 1
  fi

  # 3. The Gateway must be programmed by its data plane, not merely declared
  log_info "Waiting for the platform Gateway to be programmed..."
  if ! "${kubectl[@]}" wait --for=condition=Programmed gateway/moderserver-gateway -n gateway --timeout=180s; then
    log_error "Gateway 'moderserver-gateway' was not programmed within timeout."
    "${kubectl[@]}" describe gateway -n gateway moderserver-gateway >&2 || true
    "${kubectl[@]}" get pods -n gateway -o wide >&2 || true
    exit 1
  fi

  # 4. Ensure every workload has finished rolling out. Waiting on the workloads
  # and not on a list of pods matters: a pod replaced by a rollout in the
  # meantime (on some runs the gateway data plane is rolled a second time) is
  # deleted, and a wait on it could only time out.
  log_info "Ensuring all platform workloads have finished rolling out..."
  local workloads namespace workload
  workloads=$("${kubectl[@]}" get deployments,statefulsets,daemonsets --all-namespaces \
    -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.kind}{"/"}{.metadata.name}{"\n"}{end}')
  while read -r namespace workload; do
    if ! "${kubectl[@]}" rollout status -n "${namespace}" "${workload}" --timeout=180s; then
      log_error "${workload} in ${namespace} did not finish rolling out within timeout. Pod status:"
      "${kubectl[@]}" get pods -A -o wide >&2 || true
      exit 1
    fi
  done <<< "${workloads}"
  log_pass "All platform components and pods are verified ready!"
}

print_banner() {
  echo ""
  echo -e "${COLOR_SUCCESS}=====================================================================${COLOR_RESET}"
  echo -e "${COLOR_SUCCESS}  ModerServer QEMU Virtual Machine is LIVE                          ${COLOR_RESET}"
  echo -e "${COLOR_SUCCESS}=====================================================================${COLOR_RESET}"
  echo ""
  echo -e "  ${COLOR_INFO}Kubernetes API:${COLOR_RESET}    https://localhost:${PORT_API}"
  echo -e "  ${COLOR_INFO}Gateway HTTPS:${COLOR_RESET}     port ${PORT_HTTPS} (HTTP on ${PORT_HTTP} only redirects to HTTPS)"
  echo -e "  ${COLOR_INFO}Kubeconfig:${COLOR_RESET}        ${KUBECONFIG_OUT}"
  echo ""
  echo -e "  The gateway routes by hostname and no application is installed yet."
  echo ""
  if [[ "${PORT_HTTPS}" != "443" ]]; then
    echo -e "  ${COLOR_INFO}How to browse:${COLOR_RESET} the pages send the browser to each other on port 443."
    echo -e "  Chrome can take port ${PORT_HTTPS} for it, with a profile of its own:"
    echo -e "    google-chrome --user-data-dir=/tmp/moderserver-chrome \\"
    echo -e "      --host-resolver-rules=\"MAP *.${DOMAIN}:443 127.0.0.1:${PORT_HTTPS}\""
    echo -e "    then open https://auth.${DOMAIN}/"
    echo ""
  fi
  echo -e "  ${COLOR_INFO}How to connect:${COLOR_RESET}"
  echo -e "    export KUBECONFIG=${KUBECONFIG_OUT}"
  echo -e "    kubectl get nodes -o wide"
  echo -e "    kubectl get pods -A"
  echo -e "    kubectl get helmreleases -n flux-system"
  echo ""
  if [[ -n "${APPS_ROOT}" ]]; then
    echo -e "  ${COLOR_INFO}How to install an application${COLOR_RESET} (from ${APPS_ROOT}):"
    echo -e "    ./hack/run-qemu.sh --sync ghcr.io/moderserver/mealie:<version>   # an image that is not published"
    echo -e "    helm upgrade --install moderserver-apps ${APPS_ROOT}/system --namespace flux-system \\"
    echo -e "      --set global.domain=${DOMAIN} --set url=${APPS_MIRROR_URL} --set 'install={mealie}'"
    echo ""
  fi
  echo -e "  ${COLOR_WARN}To shut down the cluster:${COLOR_RESET}"
  echo -e "    Press [Ctrl+C] in this terminal, or run: ./hack/run-qemu.sh --stop"
  echo -e "${COLOR_SUCCESS}=====================================================================${COLOR_RESET}"
  echo ""
}

# --- CLI Command Dispatches ---

if [[ "${MODE}" == "stop" ]]; then
  stop_vm
  exit 0
fi

if [[ "${MODE}" == "status" ]]; then
  if [[ -n "$(vm_pid)" ]]; then
    log_info "ModerServer QEMU machine is RUNNING (PID: $(vm_pid))."
    log_info "Kubeconfig: ${KUBECONFIG_OUT}"
    exit 0
  fi
  log_info "ModerServer QEMU machine is NOT running."
  exit 0
fi

if [[ "${MODE}" == "wait" ]]; then
  wait_for_platform
  exit 0
fi

# load_image <image>
# What "kind load docker-image" does for kind: a pod on the node hands the
# image to its container runtime
load_image() {
  local kubectl=(kubectl --kubeconfig "${KUBECONFIG_OUT}" -n kube-system) loader
  # The pod that imports the image runs an image the machine already has
  loader=$("${kubectl[@]}" get nodes -o jsonpath='{.items[0].status.images[*].names[*]}' | tr ' ' '\n' | awk '/^docker.io\/library\/alpine:/ && !found {print; found = 1}')
  "${kubectl[@]}" delete pod load-image --ignore-not-found >/dev/null
  "${kubectl[@]}" run load-image --image="${loader}" --restart=Never --overrides='{
    "spec": {
      "containers": [{
        "name": "load-image", "image": "'"${loader}"'", "command": ["sleep", "3600"],
        "securityContext": {"privileged": true},
        "volumeMounts": [{"name": "host", "mountPath": "/host"}]
      }],
      "volumes": [{"name": "host", "hostPath": {"path": "/"}}]
    }
  }' >/dev/null
  "${kubectl[@]}" wait --for=condition=Ready pod/load-image --timeout=120s >/dev/null
  log_info "Copying $1 to the machine..."
  if [[ -f "$1" ]]; then
    cat "$1"
  else
    require_tool docker
    docker save "$1"
  fi | "${kubectl[@]}" exec -i load-image -- chroot /host /usr/local/bin/k3s ctr images import - >/dev/null
  "${kubectl[@]}" delete pod load-image >/dev/null
}

if [[ "${MODE}" == "release" ]]; then
  if [[ -n "${RELEASE_IMAGES}" ]]; then
    for image in "${RELEASE_IMAGES}"/*.tar; do
      load_image "${image}"
    done
  fi
  release_platform "${RELEASE_TREE}"
  kubectl --kubeconfig "${KUBECONFIG_OUT}" annotate gitrepository -n flux-system moderserver \
    "reconcile.fluxcd.io/requestedAt=$(date +%s)" --overwrite >/dev/null
  log_pass "Version $(platform_version "${RELEASE_TREE}") released to the GitOps mirror; Flux is reconciling it."
  exit 0
fi

if [[ "${MODE}" == "sync" ]]; then
  for image in "${SYNC_IMAGES[@]}"; do
    load_image "${image}"
  done
  release_platform "${CORE_ROOT}"
  if [[ -n "${APPS_ROOT}" ]]; then
    snapshot_working_tree apps "${APPS_ROOT}" "${APPS_REVISION}"
  fi
  kubectl --kubeconfig "${KUBECONFIG_OUT}" annotate gitrepository -n flux-system --all \
    "reconcile.fluxcd.io/requestedAt=$(date +%s)" --overwrite >/dev/null
  log_pass "Working tree published to the GitOps mirror; Flux is reconciling it."
  exit 0
fi

if [[ "${MODE}" == "reboot" ]]; then
  if [[ ! -f "${STATE_FILE}" ]]; then
    log_error "No ModerServer QEMU machine to reboot (start one with '$0 --daemon')."
    exit 1
  fi
  # shellcheck disable=SC1090
  source "${STATE_FILE}"
  power_off_vm
  start_vm
  wait_for_k8s_node
  exit 0
fi

# Ensure previous instance is stopped
if [[ -f "${PID_FILE}" || -d "${RUN_DIR}" ]]; then
  stop_vm
fi

# --- Main Bootstrapping Pipeline ---

prepare_vm_storage
prepare_git_mirror
install_vm
cat > "${STATE_FILE}" <<STATE
FIRMWARE="${FIRMWARE}"
STATE
start_vm
if [[ "${VM_ROLE}" == "server" ]]; then
  wait_for_k8s_node
fi

if [[ "${MODE}" == "daemon" ]]; then
  log_pass "ModerServer QEMU virtual machine running in background (PID: ${QEMU_PID})."
  echo "KUBECONFIG=${KUBECONFIG_OUT}"
  exit 0
fi

# Interactive mode
wait_for_platform
print_banner

cleanup_interactive() {
  echo ""
  stop_vm
  exit 0
}
trap cleanup_interactive INT TERM

while kill -0 "${QEMU_PID}" 2>/dev/null; do
  sleep 2
done
