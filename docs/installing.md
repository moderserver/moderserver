# Installing ModerServer

Download the installer ISO from the
[latest release](https://github.com/ModerServer/moderserver/releases/latest),
write it to a USB stick, boot the server from it, and remove the stick when the
server powers off. Nothing is asked.

## What the installer does with the disks

- The system goes on the smallest blank SSD, or the smallest blank disk when
  the server has no SSD.
- Every other blank hard disk becomes bulk storage, mounted at
  `/mnt/bulk/disk1`, `/mnt/bulk/disk2`...
- A bulk disk from a previous installation is mounted again with its data.
- A disk holding anything else is left untouched.

The installer only asks which disk to erase when no blank disk can take the
system, or when ModerServer is already installed.

## Installation configuration

Optional. Put a file named `moderserver.conf` on a volume labelled
`MODERSERVER` (a FAT partition on the same stick or on another one):

```sh
ADMIN_PASSWORD="choose-one"     # password of the user admin, at least 8 characters; users are managed on https://users.<domain>
DOMAIN="home.example.org"       # default: moderserver.home.arpa
GITOPS_REPO_URL="https://github.com/moderserver/moderserver.git"
GITOPS_VERSION="*"              # versions to follow: every new one (default), or a range such as "1.x"
BULK_DISKS="none"               # leave the hard disks alone (default: separate)
```

## Reaching the server

Applications are served at `https://<app>.<domain>`; the default domain is
`moderserver.home.arpa`. The server runs a DNS server that knows these names
and forwards every other question: in the router, set the address of the
server as the DNS server of the home network (DHCP settings).

Certificates are issued by the server's own CA, which devices do not know:
the browser shows a warning to accept.

## Several servers

Give every server the same secret, and the address of the first server to the
ones that join it. They join as workers.

```sh
CLUSTER_TOKEN="a-long-secret-of-your-choice"
CLUSTER_SERVER="https://192.168.1.10:6443"   # only on the servers that join
```
