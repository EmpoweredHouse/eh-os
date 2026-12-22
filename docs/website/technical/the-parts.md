---
title: Which parts does EHOS have?
description: The programs, tools and libraries of EHOS, what each one does, and what passes between them.
visibility: public
---

# Which parts does EHOS have?

This page is for a technical partner of a company. It names the parts of EHOS and what passes
between them. Read [How does one process pass through EHOS?](../story/one-process.md) first for an
example.

EHOS runs on Kubernetes, on a server of the company. The applications run beside it, each as a
program of its own.

![The components across their repositories: in ehos-tools, ehosctl, the installation code, the application template and the design system; in eh-os, EHOS; in a client's repository, an application with ehos_contract inside it](../../architecture/img/platform.svg)

## EHOS

EHOS is one image that starts in several roles. Two of them decide and act:

- The **governance plane** serves the console and the API, signs people in and decides each change.
- The **operator** makes in Kubernetes what the governance plane decided.

The two have separate permissions. The governance plane writes in the cluster only the objects of
EHOS. The operator reads these objects and makes the programs, the addresses and the network rules.
Most of the other roles carry connections, such as events and the calls of AI assistants. These
roles do not decide who may do what.

## The tools and the libraries

| Part | What it does | License |
| --- | --- | --- |
| `ehosctl` | The command line. A developer uses it for applications, and the installation administrator uses it to install EHOS | Apache 2.0 |
| Application template (`ehos_app`) | Makes a new application, and brings a later version of the template to it | Apache 2.0 |
| `ehos_design` | Gives the console and the applications the same look | Apache 2.0 |
| `ehos_contract` | The library in each business application: the language of contracts and the engine that obeys them | Apache 2.0 |

EHOS itself is under the Elastic License 2.0. [What may a company do with EHOS, and who
helps?](../story/license-and-support.md) says what this license allows.

## What passes between an application and EHOS

An application gives EHOS its image and its **application manifest**. The manifest is a file that
the pipeline makes from the contract. It lists the permissions, the roles, the events that the
application exchanges, and what it needs. The pipeline can also send descriptions made from the
contract, from which the console draws its maps. EHOS does not read the code.

EHOS gives the application a database, its secrets and an address. EHOS also issues a **credential**
for each person who signs in: a signed proof of what that person may do there.

EHOS also runs programs with no contract, such as a converter of files. Such a **utility service**
is open only to the applications that a person allows.

## Next steps

- [How does a change reach production?](a-change-to-production.md)
- [How does EHOS control access?](access.md)
