# Cluster Issuers

The root certificate authority (CA) of the server and the issuer that signs certificates with it.

* **Components**: `Secret/moderserver-ca-key-pair` (the CA, generated at the first installation and kept, valid 10 years), `ClusterIssuer/moderserver-ca`, `ClusterTrustBundle/moderserver-ca`.
* **Trusting the server from a pod**: mount the CA certificate with a projected volume:

  ```yaml
  volumes:
    - name: ca
      projected:
        sources:
          - clusterTrustBundle:
              name: moderserver-ca
              path: ca.crt
  ```
