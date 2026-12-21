# Authelia

Single sign-on: the login page of the server and its OpenID Connect provider.

* **Upstream Project**: [authelia/authelia](https://github.com/authelia/authelia)
* **Address**: `https://auth.<domain>`
* **Data**: one volume holds the users, the database and the secrets, which are generated at the first start.
* **First login**: user `admin`, with the password the owner set at installation (`ADMIN_PASSWORD` in `moderserver.conf`). Without one, a random password is generated at the first start and kept in `/data/first-password` on the data volume, never in a log.
* **Second factor**: not required yet, login is the password only. Registering an authenticator app or a security key needs a one-time code, which Authelia writes to `/data/notification.txt` in the pod as long as the server cannot send email.
