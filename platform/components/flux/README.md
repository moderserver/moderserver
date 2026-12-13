# Flux

GitOps reconciliation of the ModerServer platform: Flux follows the Git
repository of the node and installs every platform component from it.

* **Upstream Project**: [fluxcd/flux2](https://github.com/fluxcd/flux2)
* **Scope**: `source-controller` fetches the Git repository; `helm-controller` installs and upgrades the platform charts and reverts manual changes to them.
* **Not deployed**: the kustomize, notification and image automation controllers. The platform only uses Helm charts from one Git repository.
* **Versions**: `appVersion` is the Flux release; each Dockerfile pins the controller version that release ships (listed in its install manifest).
* **Bootstrap**: the node installs this chart from the OS image at first boot (`bootstrap/moderserver-bootstrap.sh`); from then on Flux upgrades itself from Git like any other component.
