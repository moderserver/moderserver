# kube-system Policies

Network isolation for the workloads K3s itself runs in `kube-system`, which K3s ships without any NetworkPolicy.

* **Components**: default-deny for ingress and egress, and the flows CoreDNS, metrics-server and local-path-provisioner need.
* **Scope**: `kube-system` only. The workloads themselves stay managed by K3s.
