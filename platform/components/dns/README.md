# DNS

CoreDNS, serving the home network on the node's port 53.

* **Upstream Project**: [coredns/coredns](https://github.com/coredns/coredns)
* **Scope**: answers every name under the domain of the server (`<app>.<domain>`) with the address of the node, and forwards every other question to the resolvers in `values.yaml`.
* **Use**: set the server as the DNS server of the home network in the router (DHCP settings), or on a single device to try it.
* **Pods**: inside the cluster the same names resolve to the gateway, through the `coredns-custom` ConfigMap that K3s reads into its own CoreDNS.
