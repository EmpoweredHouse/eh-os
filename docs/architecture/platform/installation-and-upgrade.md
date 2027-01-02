# Installation and upgrade

<!-- generated: concept installation-and-upgrade -->

**Maturity:** [Built](../../evidence/stage-13.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-08](../../ADR.md#d-08), [D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md), [D-79](../../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md), [D-83](../../adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md), [D-84](../../adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md), [D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md), [D-124](../../adr/0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md), [D-126](../../adr/0126-a-server-is-made-only-in-the-cloud-the-operator-names-with-no-default-provider.md), [D-127](../../adr/0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md), [D-138](../../adr/0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md), [D-139](../../adr/0139-on-aws-and-gcp-the-provider-refuses-deleting-the-server-until-ehosctl-lifts-it-and-oracle-and-ovhcloud-say-they-cannot.md), [D-148](../../adr/0148-ehos-runs-on-kubernetes-1-37-a-new-server-gets-it-from-the-modules-and-the-servers-made-before-are-moved-by-hand-once.md), [D-199](../../adr/0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md), [D-208](../../adr/0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md), [D-224](../../adr/0224-ehos-s-release-loads-a-module-the-first-time-it-is-called-so-each-role-holds-only-the-code-it-runs.md), [D-241](../../adr/0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md), [D-243](../../adr/0243-each-process-of-ehos-s-image-declares-only-the-environment-variables-one-list-in-the-chart-allows.md), [D-268](../../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md), [D-271](../../adr/0271-ehos-s-pods-wait-for-room-rather-than-evict-an-application-s-pod-and-a-part-with-two-or-more-replicas-is-rolled-one-pod-at-a-time.md)

<!-- /generated -->

An **installation** is one EHOS for one company, and serves no other
([D-08](../../ADR.md#d-08)). Its environments are parts of it, under one governance plane, not
installations of their own, and EHOS knows nothing of an application's own customers: an
application that keeps them apart does so in its own code. Its **installation administrator** makes
it from a workstation, with `ehosctl`, in three layers. Each layer is made by its own means, and
nothing runs on the server but the cluster, EHOS and the applications EHOS deploys.

## The three layers

1. **The server.** OpenTofu describes it, one module for each cloud, and cloud-init installs k3s on
   it with its secrets encrypted
   ([D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).
   That k3s is Kubernetes 1.37. A server made before is moved to it by hand once, on that same
   server
   ([D-148](../../adr/0148-ehos-runs-on-kubernetes-1-37-a-new-server-gets-it-from-the-modules-and-the-servers-made-before-are-moved-by-hand-once.md)).
   The first boot also makes the server write its lines for SSH, sudo and k3s to a file that EHOS
   collects ([logs and telemetry](../operation/logs-and-telemetry.md)); a server made before gets
   that [by hand](../../INSTALLING.md#collect-the-servers-own-logs-on-a-server-that-runs). It has the
   Kubernetes API server write the cluster's audit log too, which a server made before also gets
   [by hand](../../INSTALLING.md#record-who-changed-the-cluster-on-a-server-that-runs), until
   `ehosctl upgrade` adds both
   ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)).
   Its size is given in the provider's own terms, kept with the installation, and changed in place;
   a change that would replace the server is refused unless asked for
   ([D-84](../../adr/0084-up-takes-the-server-s-size-in-the-provider-s-own-terms-keeps-it-and-resizes-a-server-in-place.md)).
   An installation needs two CPUs to allocate, so Oracle's free tier holds one
   ([D-138](../../adr/0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md)).
   Each role of EHOS's image loads only the code it runs, not the code of every role
   ([D-224](../../adr/0224-ehos-s-release-loads-a-module-the-first-time-it-is-called-so-each-role-holds-only-the-code-it-runs.md)).
   The image, its pods, its Jobs and its start scripts declare no environment variable outside one
   list in the chart, which the checks of the image, the chart and the operator hold, so that no
   declared variable makes the release, the shell or a library load a file the image's user can
   write
   ([D-243](../../adr/0243-each-process-of-ehos-s-image-declares-only-the-environment-variables-one-list-in-the-chart-allows.md)).
   The checks do not see a variable an installation administrator adds to a workload by hand, nor
   the `KUBERNETES_*` variables Kubernetes gives every pod for its API server, and they trust a
   setting under EHOS's own prefix without a look at its value.
   How much memory and CPU an installation needs comes from a measurement of EHOS with one
   application, not from a sum of what the chart asks for. Each of EHOS's pods requests its
   measured peak, which is what the scheduler holds for it; a database is sized from its
   configuration, a short Job from its own source, and an application's pods by its `ehos.yaml`. A
   memory limit caps one pod and is not added up, and the controllers the installation brings get
   one too. EHOS sets no CPU limits. On a new server the scheduler leaves memory to k3s, though
   it does not cap what k3s uses. When the server or its pods run low on memory, the kubelet evicts
   pods, those above their request first, and the server still starts a new pod that has a request;
   when use rises fast, the kernel can stop a process before the kubelet acts. The smallest server
   holds the reference installation's measured peak with 30% to spare, and 2 CPUs so that the
   requests fit. The margin is not reserved: an application's requests can take it, and holding them
   to the node is
   [#1736](https://github.com/EmpoweredHouse/eh-os/issues/1736)'s. `ehosctl install` and `upgrade`
   warn below that size rather than refuse
   ([D-241](../../adr/0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md)).
   EHOS runs on one node. A second replica of a pod survives that pod's crash and keeps a rollout
   without a gap, but not the loss of the node, so a larger server is used by the pods it has, not
   by more replicas ([#2546](https://github.com/EmpoweredHouse/eh-os/issues/2546)).
   The server's public address is a resource of its own, which a server made again keeps and only
   the server's removal releases, since the console's host and whatever outside the installation
   admits it by address depend on it
   ([D-124](../../adr/0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md)).
   On AWS and GCP the provider refuses deleting the server from its console, API or CLI, and on GCP
   OpenTofu's destroy too, until `ehosctl server down`, or `up --replace` replacing the server,
   lifts that protection; `down` first asks for the installation's name, unless `--yes` comes with
   `--installation` on the command line. On AWS the module has OpenTofu lift it as it terminates the
   server. Oracle and OVHcloud have no such protection on an instance
   ([ehos-tools#430](https://github.com/EmpoweredHouse/ehos-tools/issues/430)).
   The modules come from the release of EHOS being installed.
2. **EHOS.** It is installed into a cluster from the workstation, by the same code that installs it
   on a developer's laptop
   ([D-79](../../adr/0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)):
   the prerequisites it needs, at pinned versions; the installation's own certificate authority; and
   EHOS's chart, with its image by digest. That code is `ehos_platform`, in ehos-tools
   ([D-92](../../adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
3. **The applications.** They arrive through EHOS, deployed by people who may, and are never part of
   what installs EHOS.

The cluster's API is never open to the internet. The workstation reaches it through an SSH tunnel.
SSH, from the addresses the installation administrator gives, is the only way to administer the
server; only HTTP and HTTPS are open to everyone, and DNS too on an installation with public
certificates ([the network and its boundaries](../cross-cutting/network.md)).

Each installation administrator reaches the server with an SSH key of their own, and the cluster
with a short-lived certificate of their own. Removing their role binding in the cluster
ends what their certificates can do at once. Removing their SSH key ends their new ways to the
cluster's API, which no provider opens to the internet; a session they have open lasts until it
closes. A certificate they copied works only from the server, or from the pods of EHOS's own
components that may reach the API. It does not end access they made or left there while
they had it: that ends only when someone finds and deletes it, or the server is made again. k3s's admin kubeconfig stays on the server, and an
installation always has at least one administrator
([D-199](../../adr/0199-each-installation-administrator-reaches-the-server-with-an-ssh-key-of-their-own-and-the-cluster-with-a-certificate-of-their-own-that-lasts-hours-and-k3s-s-admin-file-never-leaves-the-server.md)).
What runs falls short of this: an installation made before D-199 keeps the SSH key that every
administrator shares, which gives root, until its administrators each get a key of their own and
remove the shared one. Until then no one person's access can be taken back without everyone's
([#1836](https://github.com/EmpoweredHouse/eh-os/issues/1836)).

The company that owns an installation owns the cloud account its server runs in, since whoever
controls that account controls the host. The company's own people hold the role that decides who
may do what in the account. The company that built the installation and each installation
administrator hold only a role that the owning company can take away, which is root of the
installation all the same. In a password manager of its own, apart from the installation
administrators', the owning company keeps a recovery kit: one encrypted file that `ehosctl`
writes, and the account that pulls the cluster's private images. The file holds what `ehosctl`
needs to change the server, OpenBao's key and the key of second factors. It holds no kubeconfig.
`ehosctl` puts the two keys back into a cluster from that file, and warns when the cluster uses
other keys than the last file holds; it does not see that the copy of the server's state in the file is old
([ehos-tools T-64](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0064-the-recovery-kit-is-one-age-file-of-format-2-that-holds-the-keys-of-the-installation-and-the-cluster-records-their-hashes.md),
[T-66](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0066-server-restore-keys-asks-before-it-writes-each-key-of-a-recovery-kit-keeps-the-one-it-replaces-in-the-cluster-and-never-puts-it-back.md)).
The kit holds no key to the server, but together with a snapshot of OpenBao it reads every
secret, as a copy of the disk does alone. With a copy of the governance database, it reads the
secrets of the phones. So it is kept apart from both. With no installation administrator left, the owning company puts a key of its own on the
server through the provider, keeping the server, and names a new installation administrator
([D-208](../../adr/0208-the-company-that-owns-an-installation-owns-its-cloud-account-keeps-a-recovery-kit-and-with-no-administrator-left-gets-in-through-the-provider.md)).
The guide says so before the first server is made
([who owns the installation](../../INSTALLING.md#who-owns-the-installation)). What runs falls short
of this: an installation made in another company's account moves to the owning company's only as a
new server. On GCP and
Oracle Cloud the guide gives the way in
([with no installation administrator left](../../INSTALLING.md#get-in-when-no-installation-administrator-is-left)).
Runs on real servers passed it on GCP
([#1974](https://github.com/EmpoweredHouse/eh-os/issues/1974)) and on Oracle Cloud
([#2005](https://github.com/EmpoweredHouse/eh-os/issues/2005)), each with a current copy of the
state. On GCP and Oracle Cloud, when the company's copy of
the state is old or lost, `ehosctl` writes a new state from the resources of the module in the
account, and changes nothing there
([ehos-tools T-39](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0039-ehosctl-server-adopt-writes-a-new-state-for-a-server-that-exists-from-the-resources-its-module-names-in-the-cloud-account.md)).
It refuses a missing or doubled resource, and a plan that would make, remove or replace one. It
also refuses some kinds of resource on the module's network that the module does not make. It
lists only some kinds. On real GCP and Oracle Cloud servers, the next `up` used the state it wrote
and made, removed and replaced nothing
([#2005](https://github.com/EmpoweredHouse/eh-os/issues/2005)). On GCP the provider's guest agent puts the key on the
server; on Oracle Cloud, which sets an instance's SSH key only when it makes it, a timer that the
first boot installs adds a new key from the instance's metadata, so a server made before that timer
takes one only by being made again. Whoever may update the instance, a smaller right than making it
again, can so put a key on the server. AWS and OVHcloud get theirs with their first installation
([an owner recovers an installation](../../plans/an-owner-recovers-an-installation.md)).

## Upgrade

An upgrade goes through the same code as an install, to a later release of EHOS. It shows each
release's changelog on the way, refuses a downgrade unless told to, and asks first before a release
that migrates.

The governance plane rolls to the new release: a pod of the new release migrates the database while
a pod of the release before still answers. From the moment the database holds a migration its
release does not ship, the older pod makes no decision that EHOS records, since it no longer knows
what the rows mean or what the new rules are. A decision through `Ehos.Audit.decide` checks the
database first, inside the decision's transaction, and again before it commits, so one that waited
on a migration's locks is refused as well. It is refused with 503 and the refusal
[`upgrade_in_progress`](../../refusals.md), and recorded nowhere. The deployments' poller and the
expiry of builds and ephemeral environments skip their passes on that pod
(`test/ehos/audit_test.exs`, `test/ehos_web/upgrade_in_progress_test.exs`,
[#1593](https://github.com/EmpoweredHouse/eh-os/issues/1593)).

What runs departs from this in places:

- What reads still answers, and so does a sign-in to the console, which is recorded apart.
- A release with new rules but no migration does not trip the check: its older pod decides by the
  old rules until the rollout ends.
- What a decision did outside the database before its second check, such as a call to the cluster,
  stays done.
- An older release installed over a database that a newer one migrated decides nothing until it is
  upgraded again.

An upgrade replaces every pod of EHOS at once. A new pod made in a rolling update needs room beside
the old one for a moment; one made only once its old pod is gone takes the room back. What runs: EHOS's pods made beside their old pod, in a rolling update, come before an
application's pod in the scheduler's queue and evict none to start
([`priority-classes.yaml`](../../../deploy/charts/ehos/templates/priority-classes.yaml)), so on a
node without the room a new pod of EHOS's waits while its old pod serves, and the upgrade waits
with it. A part of EHOS with two or more replicas replaces its pods one at a time, with no extra
pod, while the other replicas serve; a part with one replica starts its new pod before it stops the
old one, so the governance plane, and with it the console and the applications' sign-in, keeps
answering; OpenBao and the log stores stop while their new pod starts. The chart's check holds these
rules and says the room a rollout takes, and a cluster test holds that a rollout on a full node
waits and evicts nothing. A part whose new pod starts only once the old one is gone (OpenBao, the
log stores, NATS, the log collectors, the databases) keeps the class that evicts, so that it gets
its room back (`Ehos.Dev.Chart.Usage`, `test/cluster/rollout_room_test.exs`). Nothing
keeps that room free: an application's requests can take it, and the smallest server does not have
it beside the reference installation's application
([#1736](https://github.com/EmpoweredHouse/eh-os/issues/1736)). These rules are the target that
[D-271](../../adr/0271-ehos-s-pods-wait-for-room-rather-than-evict-an-application-s-pod-and-a-part-with-two-or-more-replicas-is-rolled-one-pod-at-a-time.md) decides ([#3081](https://github.com/EmpoweredHouse/eh-os/issues/3081)).

`ehosctl` records which release, and which digests, it installed, in the installation itself. So it
can tell an upgrade from a reinstall, and refuse a reinstall of the same version with other digests.
EHOS records for itself which version, from which commit, an install or upgrade first ran, and
when; the console's Installation page and `ehosctl status` show it.

## Where it runs

On Oracle Cloud, AWS or Google Cloud
([D-83](../../adr/0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)),
OVHcloud's Public Cloud ([D-127](../../adr/0127-a-server-on-ovhcloud-is-a-public-cloud-instance-described-with-the-openstack-provider-behind-a-floating-ip.md)), and on a person's computer as a local
cluster. That cluster is made in Docker, for a person who tries an application, and nothing else on
the network reaches it. It gets the same release and the same installation as a server, and EHOS
decides and records there as it does on a server
([D-268](../../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md)).

What runs today departs from this in places:

- `ehosctl local` makes the local cluster for a person, from a released EHOS and with no checkout
  of eh-os, from `ehosctl` 0.79.0
  ([its page](https://github.com/EmpoweredHouse/ehos-tools/blob/v0.79.0/packages/ehosctl/docs/commands/local.md)).
  It keeps its ports to the computer, the Kubernetes API's too. On Linux, it refuses a Docker
  Engine older than 28. The developers of EHOS make their cluster with a command that needs a
  checkout of eh-os. That command uses the same code, so it keeps the ports to the computer too
  ([#3002](https://github.com/EmpoweredHouse/eh-os/issues/3002)).
  A developers' cluster made before keeps its Kubernetes API on every address until it is made
  again, and the command warns about it each time. On Linux with a Docker Engine older than 28,
  the developers' command does not keep the ports to the computer.
- Oracle Cloud and Google Cloud have made and removed real servers.
  The AWS and OVHcloud modules are checked, but no account has run them
  ([#273](https://github.com/EmpoweredHouse/eh-os/issues/273)).
- The chart and the operator's pods request what the measurement gives, with no CPU limits, and
  `mix ehos.chart.check` holds them to it. Where a pod's worst case is not worked out yet, its memory
  limit is the one it had before the measurement. A new server leaves memory to
  k3s and evicts pods when memory runs low; one made from an earlier release's modules lacks one
  or both until its administrator
  [adds them by hand](../../INSTALLING.md#reserve-memory-for-k3s-on-a-server-that-runs).
  `ehosctl install` and `upgrade` warn, and go on, on a server with less memory or fewer CPUs than
  the minimum ([ehos-tools#446](https://github.com/EmpoweredHouse/ehos-tools/issues/446)).
  The memory limit of each of cert-manager's, trust-manager's and CloudNativePG's controllers is
  at least 130% of its peak on an installation with 500 environments of applications, 1000
  certificates and 2000 database roles, rounded up to a multiple of 16 MiB. Only cert-manager's
  controller needed more than it had: its peak is when all of its certificates are issued again at
  once, and its limit holds about 1300 of them
  ([ehos_platform 0.30.0](https://github.com/EmpoweredHouse/ehos-tools/releases/tag/ehos_platform-v0.30.0),
  [ehos-tools#1808](https://github.com/EmpoweredHouse/ehos-tools/issues/1808)). The peaks come
  from a local cluster with one database cluster, read every 10 seconds, so a shorter rise is not
  seen: more than one database cluster, and a real server, are not measured.
  The rest of the measurement is not built yet: EHOS's own log store, the
  security store, the log collector of EHOS's own lines, which also reads the ingress controller's
  access log, and the operator's bus and egress proxies were not measured, and are sized from what
  they replace, from their own earlier measurements or, for the collector, from an estimate that
  keeps EHOS's requests within the smallest server
  ([#952](https://github.com/EmpoweredHouse/eh-os/issues/952),
  [#1972](https://github.com/EmpoweredHouse/eh-os/issues/1972)).
- The installation's state is kept on the installation administrator's workstation, encrypted, and
  is not shared or locked: one installation administrator owns it, and the others keep a copy for
  recovery ([#251](https://github.com/EmpoweredHouse/eh-os/issues/251),
  [D-77](../../adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md)).

The rest of what is not built yet, backups among it, is in
[INSTALLING.md](../../INSTALLING.md#what-it-does-not-do-yet).

## What holds

- A laptop and a server are installed by the same functions.
- EHOS's image, its chart, the images the chart names and the server's modules are pinned by digest
  or checksum. The prerequisites are pinned by their charts' digests, and k3s by its version and
  checksum.
- The installation administrator acts with the cloud's, the server's or the cluster's own access,
  never with a role in EHOS. No command of `ehosctl`'s platform plane reads or writes an
  application's data ([`ehosctl`'s platform plane](ehosctl-planes.md)), but that access reaches
  every application's database, outside EHOS and unrecorded; narrowing it is left to a record of its
  own
  ([D-87](../../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

## Where the detail is

The steps, and looking after an installation: [INSTALLING.md](../../INSTALLING.md). What a release
carries: [releases.md](../../releases.md#what-installs-a-release-of-ehos). The chart's values: its
[README](../../../deploy/charts/ehos/README.md).

Part of [Platform and ecosystem](../platform.md).
