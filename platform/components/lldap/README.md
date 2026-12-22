# LLDAP

The users and groups of the server, with a page to manage them. Authelia checks logins against it.

* **Upstream Project**: [lldap/lldap](https://github.com/lldap/lldap)
* **Address**: `https://users.<domain>`
* **Data**: one volume holds the database.
* **Accounts**:
  * `admin`: the owner, and the account the platform manages the directory with. Its password is the one set at installation (`ADMIN_PASSWORD` in `moderserver.conf`) and is set again at every start, so a change made in the page does not last.
  * `authelia`: the account Authelia reads the directory with. Its password is generated.
* **Bootstrap**: after each install or upgrade, a Job runs the [bootstrap script](https://github.com/lldap/lldap/blob/main/example_configs/bootstrap/bootstrap.md) of LLDAP, which creates the `authelia` account again if it was deleted or changed.
