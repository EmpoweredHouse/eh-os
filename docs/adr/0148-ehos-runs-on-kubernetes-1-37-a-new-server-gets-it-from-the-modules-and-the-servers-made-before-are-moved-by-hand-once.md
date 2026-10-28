---
status: accepted
date: 2026-10-28
decision-makers: [Emil]
consulted: [D-27, D-59, D-77, D-79, D-136, D-138, "#923", "#249", "kubernetes/kubernetes#134423", "ehos-tools T-13"]
---

# D-148 · EHOS runs on Kubernetes 1.37; a new server gets it from the modules, and the servers made before are moved by hand once

## Context and problem statement

EHOS runs on k3s release `v1.36.4+k3s1`. The version is pinned in five places:

- **the local cluster**: the image `rancher/k3s:v1.36.4-k3s1` in `deploy/k3d/ehos.yaml`
  ([D-27](0027-local-toolchain-and-cluster.md));
- **every server**: the default `k3s_version` of the four OpenTofu modules, each with the SHA-256
  of k3s's `install.sh` at that tag
  ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md));
- **`kubectl`**: 1.36.4 in `.tool-versions` and in ehos-tools' `ehos_platform` (T-13);
- **the chart's validation** (`Ehos.Dev.Chart`);
- **the documents and tests** that name it.

[#923](https://github.com/EmpoweredHouse/eh-os/issues/923) showed a bug in Kubernetes 1.36's
admission, which [D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)
relies on. When the only policy whose parameters are NetworkPolicies, `ehos-environment-isolated`,
is deleted and made again on a running API server, the API server reads a stopped cache. Every
environment made afterwards has its pods refused with `no params found` until the API server
restarts. #923's comment of 23 October 2026 records the reproduction on a bare k3s
`v1.36.4+k3s1`:

- deleting and re-creating the policy refused new environments 2 times in 2;
- creating it for the first time admitted them 6 times in 6;
- on `v1.37.1+k3s1`, the same delete and re-create admitted them 3 times in 3.

[kubernetes/kubernetes#134423](https://github.com/kubernetes/kubernetes/pull/134423), shipped in
1.37, falls back to a direct GET when the cache misses. The one backport to 1.36,
[kubernetes/kubernetes#142150](https://github.com/kubernetes/kubernetes/pull/142150), was closed
unmerged on 18 October 2026.

An ordinary upgrade creates the policy once and is safe. These paths are not:

- a downgrade below the release that brought D-136, and back;
- `helm rollback`;
- an uninstall followed by an install;
- a developer's cluster deployed from branches with and without the policy.

A newer Kubernetes removes the cause, and the question is what it costs to get there. D-77 installs
k3s once, at first boot, and each module ignores a changed first-boot document. So a new
`k3s_version` reaches only a server made again, and making a server again loses its disk with every
database on it. There are no backups yet ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)).

When this was decided, two servers ran outside a developer's machine. Both are on Oracle and both
were made by `ehosctl server up`. Each holds a new installation with its people's accounts and no
data that matters yet. No installation ran in production for a client.

## Decision drivers

- Remove the cause of #923, not only the paths to it.
- Keep the people's accounts on the two servers, so nobody is invited again.
- Build only what the installations there are need. Two moves by hand do not need a command that
  handles every way a move can fail.

## Considered options

1. **1.37: new servers get it from the modules, and the two existing ones are moved by hand once.**
2. **1.37, and `ehosctl upgrade` moves a server's k3s in place** (`--move-k3s`, beside
   `--switch-traefik`).
3. **1.37, and the two existing servers are made again** (`up --replace`), with their people invited
   again.
4. **Stay on 1.36 and work around the bug**: keep the policy through uninstall and rollback
   (`helm.sh/resource-policy: keep`), and check after an upgrade that a pod is admitted.

## Decision outcome

Chosen option: **1, "1.37: new servers from the modules, the existing ones moved by hand once"**,
accepted by Emil on 28 October 2026.
It removes the cause on every server EHOS makes and keeps every account. It also leaves out a
command whose review found a dozen ways for an automated move to go wrong, when there are only two
servers to move.

- **The version.** k3s release `v1.37.1+k3s1`, in every place 1.36.4 is pinned now:
  - k3d's image `rancher/k3s:v1.37.1-k3s1`;
  - each module's `k3s_version` and `install.sh`'s SHA-256 at that tag;
  - `kubectl` 1.37.1 in `ehos_platform`, and in eh-os's `.tool-versions`, which a test holds to it
    and which follows it ([ehos-tools#528](https://github.com/EmpoweredHouse/ehos-tools/issues/528));
    until then a 1.36 client works with a 1.37 API server, one minor version apart;
  - the chart's validation;
  - the documents and tests that name the version, in eh-os (`docs/DEVELOPMENT.md` among them) and
    in ehos-tools.

  k3s 1.37 adds a packaged chart, `gateway-api-crd`, which its helm-controller installs through a
  binding to `cluster-admin`, as it did k3s's Traefik. EHOS uses no Gateway API, so it is disabled
  beside Traefik (`disable: [traefik, gateway-api-crd]`), keeping what
  [D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)
  holds: no `helm-` service account bound to `cluster-admin`. Kubernetes 1.37's storage version
  migration, on by default, runs as `storage-version-migrator-controller`, a controller of
  `kube-controller-manager`'s own with `list` and `patch` on every resource, Secrets among them, no
  broader than the garbage collector. This record adds it to the controllers D-117 counts as the
  platform; only a cluster administrator could run anything else as that account.

  What the pin verifies is what D-77 verifies at first boot:
  - `install.sh` is checked against a SHA-256 taken at the commit the tag names, so a tag moved
    later fails the check;
  - the k3s binary that `install.sh` downloads is checked against the checksum file of the same
    GitHub release, so it rests on that release;
  - the images k3s bundles are pulled by tag.
- **A new server.** It gets 1.37 at its first boot from the modules of the first EHOS release that
  pins it. An installation keeps the release whose modules it was made with, so after that release
  `up --replace` gets 1.37 only once the installation has moved to it with `up --version`.
- **The local cluster.** It moves by being made again (`mix ehos.cluster down`, then `up`).
  `mix ehos.cluster deploy` says so, rather than deploying, when the cluster's k3s is older than
  `deploy/k3d/ehos.yaml` pins, as it already says for a cluster that runs k3s's bundled Traefik.
- **The two servers made before** are moved once, by hand, by whoever runs them, over SSH as the
  user `ehosctl` uses. Each takes a few minutes, during which nothing is deployed or reconciled
  while workloads keep running. The time it took is recorded.
  1. Check the disk has room for a second copy of `/var/lib/rancher/k3s/server`. Stop k3s
     (`systemctl stop k3s`, not `k3s-killall.sh`, so containers keep running).
  2. Make a directory under `/root` with mode 0700. Copy all of `/var/lib/rancher/k3s/server` into it
     with `cp -a`. That copy holds the datastore with its write-ahead log, the secrets' encryption
     key, the token and the cluster's CA keys.
     - It does not hold the volumes under `/var/lib/rancher/k3s/storage`, the databases, or
       `/etc/rancher/k3s`. The move does not touch those.
  3. Add `gateway-api-crd` to what k3s disables, in a drop-in
     `/etc/rancher/k3s/config.yaml.d/ehos-gateway-api.yaml` (`disable+: [gateway-api-crd]`), written
     with `umask 077` as `ehosctl` writes D-117's, so 1.37 does not install it.
  4. Fetch `install.sh` at the new tag, check its SHA-256 and run it with `INSTALL_K3S_VERSION`. It
     starts k3s at the new version. The flags stay in `/etc/rancher/k3s/config.yaml` and its drop-ins,
     which the installer leaves as they are.
  5. Check that:
     - the node is Ready at `v1.37.1+k3s1`;
     - no HelmChart is left in `kube-system`, on a server already switched off k3s's Traefik
       (D-117, #823), as both servers are;
     - `k3s secrets-encrypt status` reports encryption enabled, and an existing Secret reads back;
     - a pod is admitted in an ephemeral environment made for the check, which is then removed.
  6. **If a check fails**, go back:
     - stop k3s;
     - remove the drop-in;
     - copy the copy back in place of `/var/lib/rancher/k3s/server`, with `cp -a`, keeping the copy;
     - run `install.sh` at `v1.36.4+k3s1`, checked against its own pinned SHA-256
       `46177d4c99440b4c0311b67233823a8e8a2fc09693f6c89af1a7161e152fbfad`.

     Kubernetes does not support going back a minor version over a datastore the newer one has
     written, so the copy is the way back. Whatever was written after the copy is lost.
  7. **Remove the copy** once the checks pass, or once the way back has been run and checked. The
     same person does it, the same day. Removing a file does not erase it from the disk, which matters
     only if the boot volume is ever copied.

  Each server's move is recorded on #923: its version before and after, the checks, and the time
  it took.
- **A cluster `ehosctl` did not make** stays its owner's
  ([D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)).
  `ehosctl install` and `upgrade` warn, rather than refuse, on a Kubernetes older than 1.37, naming
  #923. That follows
  [D-138](0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md)
  for a cluster that is too small. The warning goes into ehos-tools through an issue there.

### Consequences

- Good, because #923's bug is gone on every server made from the modules of the release that pins
  1.37, on the two made before, and on every local cluster made again.
- Good, because the two installations keep their people's accounts and their data.
- Good, because nothing is built that two moves do not need.
- Neutral: [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)'s condition
  for revisiting ClusterTrustBundle, a Kubernetes of 1.37 or later, is met. Whether to use it
  instead of trust-manager stays D-59's own question.
- Bad, because a cluster EHOS did not make, kept on 1.36 despite the warning, still has the bug on
  the paths above.
- Bad, because the next minor version of Kubernetes, or a third server, finds no command to move a
  server in place. Mitigation: this record's procedure, and the `--move-k3s` design worked out and
  reviewed on #923, are where to start. Either must be built and tested before an installation runs
  in production for a client.
- Bad, because a move by hand can be done wrong. Mitigation: a copy first, checks after, a way back,
  and servers that hold no data that matters yet.
- Bad, because EHOS's dependencies are proven on 1.37 only by our own cluster tests, which run there
  from now on. These are cert-manager, trust-manager, CloudNativePG and Traefik, at the versions
  `ehos_platform` pins, and no compatibility table naming 1.37 was found for them.
- Neutral: what Kubernetes 1.37 removes is checked by the chart's validation at 1.37.1 and by the
  Cluster job. The changes noticed so far touch nothing EHOS uses:
  - static pods may no longer refer to Secrets or ConfigMaps, and k3s runs its control plane in its
    own process;
  - IPVS mode is deprecated, and k3s runs kube-proxy in iptables mode;
  - cgroup v1 is discouraged, and Ubuntu 24.04 and k3d run cgroup v2.
- Neutral: G-23's timing, measured on k3s 1.36.4, is measured again on 1.37.

### Confirmation

- A cluster test deletes `ehos-environment-isolated` and its binding, makes them again, and starts a
  pod in an environment made afterwards. Before the pins change, it is shown to fail on a k3d cluster
  at 1.36.4. After, it passes at 1.37.1.
- CI's Cluster job runs the whole suite on k3d at `v1.37.1-k3s1`.
- `test/ehos/dev/cluster_test.exs` and `test/ehos/dev/chart_test.exs` hold the version the local
  cluster and the chart's validation pin.
- `mix ehos.cluster deploy` has a test that refuses a cluster whose k3s is older than the pin.
- #923 records each server's move.

## Pros and cons of the options

### 1. 1.37: new servers from the modules, existing ones moved by hand once

- Good, because it is a change of pins, a check in `mix ehos.cluster deploy`, a warning in
  `ehosctl`, their tests, and two moves of a few minutes each.
- Bad, because it does not scale past a few servers; see Consequences.

### 2. `ehosctl upgrade --move-k3s`

- Good, because an installation would move with one command, along with EHOS.
- Bad, because doing it safely needs much that two moves do not:
  - a copy of the datastore, with its mode, its lifetime and the space it takes;
  - a way back, with the old installer pinned;
  - checks that a later `upgrade` cannot skip;
  - strict parsing of versions read back from the server;
  - refusals that agree with each other;
  - tests of every failure path.

### 3. Make the two servers again

- Good, because no software is changed on a running server.
- Bad, because every person is invited again, and whatever the installations hold is lost.

### 4. Stay on 1.36

- Good, because the change is small: a chart annotation and a check.
- Bad, because the bug stays. A path the annotation does not cover brings it back, such as a person
  deleting the policy or a later chart renaming it, and the check only finds the broken state.

## More information

Decided under [#923](https://github.com/EmpoweredHouse/eh-os/issues/923). Its comment of 23
October 2026 holds the reproduction, the local cluster's logs and the upstream links.

- The user chose this over `--move-k3s` on 28 October 2026, since no installation runs in
  production for a client yet.
- `install.sh`'s SHA-256 at `v1.37.1+k3s1` is
  `ed01f89fd977bf20ac1516bbebf8370bf3ddbaa55dac8aba610956a4c78cc00b`. It is the same from the tag's
  URL and from the commit the tag names, `356c025475bbefaa09cf0d7e48e8e2adbbde57db`, computed on
  23 October 2026.
- Revisit this:
  - before a third server, or the first installation in production for a client, needs a newer
    Kubernetes;
  - when a 1.36 patch release carries the fix after all;
  - when backups exist (#249).
