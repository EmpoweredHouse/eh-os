---
title: How is EHOS installed, and what occurs when it stops?
description: What a company needs for an installation, how EHOS is updated, and what continues to work when a part stops.
visibility: public
---

# How is EHOS installed, and what occurs when it stops?

This page is for a technical partner of a company. It says what an installation is, how a person makes
one, and what continues when a part of EHOS stops.

## One installation for one company

An **installation** is one EHOS for one company, with its server, its environments and its people. A
person from the company, the installation administrator, makes it with `ehosctl` from a workstation:

1. `ehosctl` makes a server at a cloud provider and installs Kubernetes on it. Oracle Cloud and Google
   Cloud were tried.
2. `ehosctl` installs EHOS on the server.
3. The administrator invites the first people and connects a database.

The same tool brings a later release of EHOS to the server. The image and the other files of a release
are named by their digest or checksum, and a file that differs is refused.

EHOS runs on one server. An installation needs at least 2 CPUs.

## What continues when a part stops

EHOS prepares the path between people and applications, but the calls do not pass through the governance
plane. So the applications continue when it stops.

| What stops | What continues | What waits |
| --- | --- | --- |
| The governance plane | The applications serve the people who are signed in, until their credentials expire, in about 10 minutes | Sign-in, deployments, changes of access, mail, AI assistants |
| The operator | The applications that run | New deployments |
| The service that carries events | The applications and their records | Events between applications |
| One application | The other applications | The events for that application |
| The collector of logs | The applications | New log lines |

When the governance plane starts again, it reads what occurred in the cluster and corrects its records of
the deployments.

## Next steps

- [ehos-tools](https://github.com/EmpoweredHouse/ehos-tools) has `ehosctl` and the guide for a first
  application.
- [What does EHOS do today?](../story/what-ehos-does-today.md)
