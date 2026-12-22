# Authelia

Single sign-on: the login page of the server and its OpenID Connect provider.

* **Upstream Project**: [authelia/authelia](https://github.com/authelia/authelia)
* **Address**: `https://auth.<domain>`
* **Users**: Authelia checks logins against [LLDAP](../lldap/README.md), in the same namespace, where users and groups are managed.
* **Data**: one volume holds its database. Its secrets are generated at the first installation and kept in a Secret.
* **Second factor**: not required yet, login is the password only. Registering an authenticator app or a security key needs a one-time code, which Authelia writes to `/data/notification.txt` in the pod as long as the server cannot send email.
