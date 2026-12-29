# ModerServer

<img src="docs/assets/logo.svg" alt="ModerServer logo" width="180">

A self-installing, GitOps-managed home server distribution based on Alpine
Linux and K3s, designed for low-power hardware.

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
[![Manifesto](https://img.shields.io/badge/Manifesto-Read-green.svg)](https://github.com/ModerServer/.github/blob/main/MANIFESTO.md)

## Overview

- **Lightweight**: Alpine Linux and K3s, sized for low-power hardware.
- **Secure by design**: nothing runs as root, applications are isolated, all
  traffic is encrypted, one hardware-key sign-on for everything.
- **GitOps**: the server's entire configuration lives in a Git repository,
  and the server applies it by itself.
- **Self-healing**: failed applications are restarted automatically.
- **Hands-off upgrades**: only tested versions are installed.
- **Private**: no telemetry, no account, no cloud dependency.
- **Open**: standard Kubernetes, free and open source.

## Quick start

Requirements: Docker, Helm, QEMU, Python 3 and `kubectl`. ModerServer runs in a virtual
machine; nothing is installed on the host.

```bash
make build-image   # build the installer ISO
make run-qemu      # install it on a virtual disk and boot it
```

Once the platform is ready, `kubectl get helmreleases -n flux-system` lists its
components (the kubeconfig is `_output/kubeconfig.yaml`). Stop the machine with
`Ctrl+C`.

The virtual machine follows a local mirror of the working tree, so platform
changes can be tested without pushing: `./hack/run-qemu.sh --sync` publishes
them to the running machine.

## Development

```bash
make help              # list all targets
make verify-all        # static checks
make test-conformance  # conformance suite on the platform components
make test-e2e          # install on a virtual machine and run the end-to-end tests
make test-upgrade      # install the previous released version, upgrade it to this tree and test the return on failure
```

See [docs/installing.md](docs/installing.md) to install a server and
[docs/maintaining.md](docs/maintaining.md) for maintenance tasks.

## License

This repository is licensed under the [Apache 2.0 License](LICENSE).
