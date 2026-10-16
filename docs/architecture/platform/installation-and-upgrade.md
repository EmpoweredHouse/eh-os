# Installation and upgrade

**Maturity:** [Built](../../evidence/stage-13.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md), [D-79](../../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md), [D-83](../../adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md), [D-84](../../adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md), [D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)

An **installation** is one EHOS for one company. Its **installation administrator** makes it from a
workstation, with `ehosctl`, in three layers. Each layer is made by its own means, and nothing runs on
the server but the cluster and EHOS.

## The three layers

1. **The server.** OpenTofu describes it, one module for each cloud, and cloud-init installs k3s on
   it with its secrets encrypted
   ([D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).
   Its size is given in the provider's own terms, kept with the installation, and changed in place;
   a change that would replace the server is refused unless asked for
   ([D-84](../../adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md)).
   The modules come from the release of EHOS being installed.
2. **EHOS.** It is installed into a cluster from the workstation, by the same code that installs it
   on a developer's laptop
   ([D-79](../../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)):
   the prerequisites it needs, at pinned versions; the installation's own certificate authority; and
   EHOS's chart, with its image by digest. That code is `ehos_platform`, in ehos-tools
   ([D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
3. **The applications.** They arrive through EHOS, deployed by people who may, and are never part of
   what installs EHOS.

The cluster's API is never open to the internet. The workstation reaches it through an SSH tunnel,
and SSH is the only way into the server.

## Upgrade

An upgrade goes through the same code as an install, to a later release of EHOS. It shows each
release's changelog on the way. It refuses a downgrade unless told to, because migrations do not run
backwards, and it asks first before a release that migrates.

`ehosctl` records which release, and which digests, it installed, in the installation itself. So it
can tell an upgrade from a reinstall, and refuse a reinstall of the same version with other digests.

## Where it runs

On Oracle Cloud, AWS or Google Cloud
([D-83](../../adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)),
and on a developer's laptop as a local cluster.

What runs today departs from this in places:

- Only Oracle Cloud has made a real server. The AWS and Google Cloud modules are checked, but no
  account has run them.
- The installation's state is kept on the installation administrator's workstation, encrypted, and
  is not shared.
- Backups, an installation without internet access, a public certificate for a company's own domain,
  and a cluster other than the one `ehosctl` makes are not built.

[INSTALLING.md](../../INSTALLING.md#what-it-does-not-do-yet) keeps that list current.

## What holds

- A laptop and a server are installed by the same functions.
- Nothing is installed from a moving tag: images, the chart and the modules are pinned by digest or
  checksum.
- The installation administrator acts with the cloud's, the server's or the cluster's own access,
  never with a role in EHOS, and never reaches an application's data that way
  ([`ehosctl`'s platform plane](ehosctl-planes.md)).

## Where the detail is

The steps, and looking after an installation: [INSTALLING.md](../../INSTALLING.md). What a release
carries: [releases.md](../../releases.md#what-installs-a-release-of-ehos). The chart's values: its
[README](../../../deploy/charts/ehos/README.md).

Part of [Platform and ecosystem](../platform.md).
