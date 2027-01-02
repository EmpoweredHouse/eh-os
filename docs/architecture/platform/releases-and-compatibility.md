# Releases and compatibility

<!-- generated: concept releases-and-compatibility -->

**Maturity:** [Built](../../evidence/stage-13.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-78](../../adr/0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md), [D-91](../../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md), [D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md), [D-95](../../adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md), [D-268](../../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md)

<!-- /generated -->

Each component is released on its own, the same way in every repository
([D-91](../../adr/0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).
So a developer's `ehosctl`, the application template and libraries an application uses, and the
installation they deploy to can each be at a different version. The question that matters is never
whether one is newer, but whether they still accept each other.

## A release

A **release** is one version of one component, tagged, with its changelog section as its notes and a
`release.json` that says what it produces and accepts. EHOS's image carries the commit it was
built from.

A release of EHOS carries what installs it, so nobody needs a checkout of eh-os or copies a digest
by hand
([D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)):

- the image, one index for amd64 and arm64, each built natively, pinned by its digest everywhere
  ([D-78](../../adr/0078-the-ehos-image-is-published-for-amd64-and-arm64-under-one-digest-built-natively-on-each.md));
- the chart, by its digest;
- the modules that make a server, with their checksum;
- whether upgrading to it runs migrations;
- the oldest Kubernetes that a local cluster may run for it, because k3d cannot move a cluster to
  another Kubernetes
  ([D-268](../../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md)).

The image, the chart and the modules are each named by their digest or checksum, and refused if
what arrives differs.

## Compatibility

Compatibility is judged from the installation, never from one release against another. `ehosctl`
reads what the installation accepts from `GET /api/v1`, what exists from the components' releases,
and what an application uses from its lockfile. It then says what is newer, and whether the
installation accepts it. Each of the three sources can fail alone, and `ehosctl` says which did.

Before a deployment, `ehosctl verify` asks the installation whether it accepts the application's
`ehos.yaml` and manifest, rather than deciding it from versions.

## What proves a release

Two checks run released things, not a commit's build:

- CI's Cluster job installs the newest release of EHOS, then upgrades it to the build under test.
- The server check installs a release of EHOS on a real server with the released `ehosctl`, pinned
  by its checksum, then upgrades it and refuses a downgrade
  ([D-95](../../adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md)).

The release job proves the oldest Kubernetes that a release names. If it is the Kubernetes of the
Cluster job, the Cluster job's run on the commit proves it. If it is older, the release job brings
up a cluster on it, deploys an application there and makes the isolation policy again; the release
stops if one fails. A newer one stops the release, since nothing ran on it
([releases](../../releases.md#the-oldest-kubernetes)).

## What holds

- "Newer" is never taken for "accepted".
- A release describes itself, and what it carries is checked before it is used.
- What an installation accepts is computed from its code.

## Where the detail is

How a version is numbered, released and announced: [releases.md](../../releases.md), and the
[changelog](../../../CHANGELOG.md).

Part of [Platform and ecosystem](../platform.md).
