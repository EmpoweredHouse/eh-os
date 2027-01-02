---
title: How does a change reach production?
description: The path of a new version, from a commit to production, with what EHOS checks at each step.
visibility: public
---

# How does a change reach production?

This page is for a technical partner of a company. It follows a new version of an application from a
commit to production, and says what EHOS checks.

![How a change reaches production: a developer changes the contract and the code; CI builds an image pinned by its digest; EHOS deploys it to an ephemeral environment as a candidate; the process owner approves its promotion, and EHOS deploys the same digest to production](../../architecture/img/change.svg)

## The build

The pipeline of the application tests the commit and builds an image. It names the image by its
**digest**, a number that changes if one byte of the image changes. The pipeline of the application
template also registers the build with EHOS, with its commit. The pipeline proves who it is with a
token of GitHub Actions, so nobody keeps a password of EHOS in the repository.

## The candidate

A person deploys the build to an ephemeral environment of the application. This environment has its
own data, which the application can fill with samples. EHOS removes the environment when it expires.
A repository can also ask for such an environment for each pull request.

EHOS decides each deployment before it starts, and records the decision. It checks these things:

- the person may deploy there;
- if the version changes the **authority** (permissions, roles, events or hosts outside), the person
  may also accept that;
- each secret and each database that the application needs is there;
- the names and the addresses do not belong to another application.

## The promotion

A promotion is a request to put a candidate into production. EHOS refuses a direct deployment to
production, also for the first version.

1. A person who may deploy the application asks for the promotion.
2. The process owner, or an administrator, approves it or refuses it with a reason. If the version
   changes the authority, as a first version does, the person who approves also needs the right to
   accept that.
3. EHOS does the checks again and deploys the same digest and the same manifest.

An installation can turn on **four eyes**. Then neither the person who deployed the candidate nor
the person who asked can approve it.

EHOS refuses a promotion that stops an event which another application in production uses. A person
who may approve for both applications can allow it, with a reason.

## When a new version does not start

The operator keeps the last version that was available, and puts it back. This does not occur if the
new version is the first to use a database, or stops the use of one. Then the application does not run until a
version starts. To go back to an earlier version later, a person promotes a candidate that
was built from it.

## Next steps

- [How does EHOS control access?](access.md)
- [How do applications exchange events?](events.md)
