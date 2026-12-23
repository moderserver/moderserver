# How ModerServer works

ModerServer runs your applications at home. These are the ideas it follows.

## The server manages itself

It installs without questions and needs no configuration. It updates itself
with versions that were tested together, and goes back to the previous one
when an update fails. It restarts what stops working, and puts back what it
needs when someone changes or deletes it by mistake. Nobody ever needs a
terminal.

## One identity for everything

Each person has one account for the whole server. Every application sits
behind the same login page: nobody reaches an application without logging in,
and nobody logs in twice. Logging out logs out of everything.

## One home page

Each person starts from one page that shows the applications they can use.

## Groups give access

Each application has a group of its name. Being in the group is what gives
access to the application; outside it, the application cannot be reached at
all. Administrators manage the people and the groups in one place, and can use
everything.

## Applications just work

Applications come from a catalogue and are installed in one action. An
application is installed as a whole: its address, its group, its login and its
storage come with it. It is ready to use immediately, with the server's
accounts, and no setup of its own. Updating or removing it is as simple as
installing it.

## Every application follows the same rules

An application is offered only when it passes the same checks as every other:
it uses the server's login and group, stays isolated, runs without privileges,
and declares the memory and storage it may use, so that no application can
starve the others.

## One address per application

Each application is reached by its name, `https://<app>.<domain>`, on every
device. The address is the same at home and away from home.

## Data is safe

The data of each application is kept apart from the application and from the
system, and it is backed up. Large collections such as films and photos live
on their own disks. Losing the system loses nothing: a new server gets the
same applications and their data back.

## The server shows how it is doing

Administrators see on one page whether everything runs, and how much
processor, memory and disk is used.

## Private

Everything stays at home: no cloud, no external account, no telemetry. Access
from outside goes straight to the server through an encrypted connection,
never through someone else's service.

## Secure by default

All traffic is encrypted. Applications are isolated from each other and from
the system, run without privileges, and get only the access they declare.
Nothing is open unless it has to be.

## Light

The server runs on small, low-power hardware. Every component has to justify
the memory it uses, and the whole platform stays within a fixed budget.

## Grows with you

One server is enough. Adding a second one is the same installation, and the
applications spread over both.

## Nothing hidden

Underneath it is standard, open software used the standard way: no proprietary
part and no invention of our own where a standard exists. The whole server is
described in a Git repository that it follows by itself, so what runs is
always what is written there. Someone who knows the tools can look inside and
use them directly.
