# Traefik

The gateway of the server: every request to an application goes through it.

* **Upstream Project**: [traefik/traefik](https://github.com/traefik/traefik)
* **Scope**: GatewayClass, the platform `Gateway` (`moderserver-gateway`) and Traefik, in the namespace `gateway`. Applications attach standard Gateway API `HTTPRoute`s to it; the resource kinds of Traefik itself are not installed.
* **Exposure**: Traefik publishes the Gateway on the node's ports 80 and 443 (host ports). HTTP is redirected to HTTPS; application routes attach to the `https` listener, which serves one certificate for `*.<domain>`.
* **Login**: every request on the `https` listener is first shown to [Authelia](../authelia/README.md) (forward authentication), which lets it through, sends the visitor to the login page, or refuses it. The rule is set on the entry point, so no route can leave it out.
* **Uploads**: a request may take as long as it needs to arrive. Traefik's default limit of 60 seconds is removed on the `https` listener: it stops a large upload on a slow link.
* **Root CA**: `http://<domain>/ca.crt` serves the certificate that devices install to trust the server.
* **Images**: Traefik (`Dockerfile`, the upstream image with the Alpine security fixes) and the page of the root CA (`Dockerfile.root-ca`).
