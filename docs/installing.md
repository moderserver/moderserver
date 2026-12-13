# Installing ModerServer

Write the installer ISO to a USB stick, boot the server from it, and remove the
stick when the server powers off. Nothing is asked.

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
DOMAIN="home.example.org"       # default: home.arpa
GITOPS_REPO_URL="https://github.com/moderserver/moderserver.git"
GITOPS_REVISION="stable"        # branch to follow
BULK_DISKS="none"               # leave the hard disks alone (default: separate)
```
