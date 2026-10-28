---
status: proposed
date: 2026-10-28
decision-makers: []
consulted: [D-27, D-77, D-79, D-117, D-136, D-142, "#923", "#249", "kubernetes/kubernetes#134423"]
---

# D-148 · EHOS runs on Kubernetes 1.37; a new server gets it from the modules, and the servers made before are moved by hand once

## Context and problem statement

EHOS runs on k3s release `v1.36.4+k3s1`. The version is pinned for:

- the local cluster, as the image `rancher/k3s:v1.36.4-k3s1` in `deploy/k3d/ehos.yaml`
  ([D-27](0027-local-toolchain-and-cluster.md));
- every server, as the default `k3s_version` of the four OpenTofu modules, each with the SHA-256
  of k3s's `install.sh` at that tag
  ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md));
- `.tool-versions`'s `kubectl`;
- the Kubernetes version the chart is validated against (`Ehos.Dev.Chart`).

[#923](https://github.com/EmpoweredHouse/eh-os/issues/923) showed a bug in Kubernetes 1.36's
admission, which [D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)
relies on. Suppose the only policy whose parameters are NetworkPolicies, `ehos-environment-isolated`,
is deleted and made again on a running API server. From then on the API server reads a stopped
cache, and every environment made afterwards has its pods refused with `no params found` until the
API server restarts. #923's comment of 23 October 2026 records the reproduction on a bare k3s
`v1.36.4+k3s1`:

- deleting and re-creating the policy refused new environments 2 times in 2;
- creating it for the first time admitted them 6 times in 6;
- on `v1.37.1+k3s1` the same delete and re-create admitted them 3 times in 3.

[kubernetes/kubernetes#134423](https://github.com/kubernetes/kubernetes/pull/134423), shipped in
1.37, falls back to a direct GET when the cache misses. The one backport to 1.36,
[kubernetes/kubernetes#142150](https://github.com/kubernetes/kubernetes/pull/142150), was closed
unmerged on 18 October 2026.

An ordinary upgrade creates the policy once and is safe. These are not:

- a downgrade below the release that brought D-136, and back;
- `helm rollback`;
- an uninstall followed by an install;
- a developer's cluster deployed from branches with and without the policy.

A newer Kubernetes removes the cause. The question is what it costs to get there. D-77 installs
k3s once, at the first boot, and each module ignores a changed first-boot document, so a new
`k3s_version` reaches only a server made again. Making a server again loses its disk, and every
database with it, and there are no backups yet ([#249](https://github.com/EmpoweredHouse/eh-os/issues/249)).

When this was decided, two servers ran outside a developer's machine, both on Oracle and both made
by `ehosctl server up`. Each holds a new installation with its people's accounts and no data that
matters yet. No installation ran in production for a client.

## Decision drivers

- Remove the cause of #923, not only the paths that lead to it.
- Keep the people's accounts on the two servers: nobody is invited again.
- Build only what the installations there are need. A move done twice by hand does not need a
  command that handles every way a move can fail.

## Considered options

1. **1.37 everywhere: new servers from the modules, the two existing ones moved by hand once.**
2. **1.37, and `ehosctl upgrade` moves a server's k3s in place** (`--move-k3s`, like
   `--switch-traefik`).
3. **1.37, and the two existing servers are made again** (`up --replace`), their people invited
   again.
4. **Stay on 1.36 and work around the bug**: keep the policy through uninstall and rollback
   (`helm.sh/resource-policy: keep`), and check after an upgrade that a pod is admitted.

## Decision outcome

Chosen option: **1, "1.37 everywhere, the existing servers moved by hand once"**. It removes the
cause and keeps every account. It also leaves out a command whose review found a dozen ways for an
automated move to go wrong, when there are only two servers to move.

- **The version.** k3s release `v1.37.1+k3s1`. Where 1.36.4 is pinned now, the new pins are:
  - k3d's image `rancher/k3s:v1.37.1-k3s1`;
  - each module's `k3s_version` and the SHA-256 of `install.sh` at that tag;
  - `kubectl` 1.37.1;
  - the chart's validation;
  - the tests and documents that name the version.

  The SHA-256 is taken from `install.sh` at the commit the tag names, so a tag moved later fails the
  check rather than changing what runs.
- **A new server** gets 1.37 at its first boot, as D-77 does now.
- **The two servers made before** are moved once, by hand, by whoever runs them, over SSH, one at a
  time:
  - stop k3s;
  - copy all of `/var/lib/rancher/k3s/server` to a directory only root may read;
  - run `install.sh` at the new tag, checked by its SHA-256, with `INSTALL_K3S_VERSION`, which starts
    k3s at the new version;
  - check that the node is Ready at 1.37, that secrets still decrypt, and that a pod in a new
    environment is admitted;
  - remove the copy once the checks pass.

  The flags stay in `/etc/rancher/k3s/config.yaml` and its drop-ins, which the installer leaves as
  they are. Each server's move is recorded on #923.
- **A server or cluster on 1.36 later.** `ehosctl install` and `upgrade` warn, rather than refuse,
  on a Kubernetes older than 1.37, naming #923, as
  [D-142](0142-an-installation-needs-6-gb-of-memory-as-well-as-two-cpus-install-warns-below-either-and-a-chart-test-holds-ehos-s-requests-to-half-of-both.md)
  does for a cluster that is too small. The local cluster moves by being made again.

### Consequences

- Good, because #923's bug is gone on every server and every new local cluster.
- Good, because the two installations keep their people's accounts and their data.
- Good, because nothing is built that two moves do not need.
- Bad, because the next minor version of Kubernetes, or a third server, finds no command to move a
  server in place. Mitigation: this record's procedure, and option 2's design worked out in this
  record's first draft (on #923), are where to start when that day comes. They must be built and
  tested before an installation runs in production for a client.
- Bad, because a move by hand can be done wrong. Mitigation: a copy of the whole server directory
  first, and checks after. The servers hold no data that matters yet.
- Bad, because the versions EHOS's dependencies are installed at are proven on 1.37 only by our own
  cluster tests, which run there from now on: cert-manager, trust-manager, CloudNativePG and
  Traefik, as `ehos_platform` pins them. No compatibility table naming 1.37 was found for them.
- Neutral: Kubernetes 1.37 removes nothing EHOS uses.
  - Static pods may no longer refer to Secrets or ConfigMaps, but k3s runs its control plane in its
    own process.
  - IPVS mode is deprecated, but k3s runs kube-proxy in iptables mode.
  - cgroup v1 is discouraged, but Ubuntu 24.04 and k3d run cgroup v2.
- Neutral: G-23's timing, measured on k3s 1.36.4, is measured again on 1.37.

### Confirmation

- A cluster test, still to be written, deletes `ehos-environment-isolated` and its binding, makes
  them again, and starts a pod in an environment made afterwards. It is admitted on 1.37 and would be
  refused on 1.36.
- CI's Cluster job runs the whole suite on k3d at `v1.37.1-k3s1`.
- `test/ehos/dev/cluster_test.exs` and `test/ehos/dev/chart_test.exs` hold the version the local
  cluster and the chart's validation pin.
- #923 records each server's move: its k3s version before and after, and the checks.

## Pros and cons of the options

### 1. 1.37 everywhere, existing servers moved by hand once

- Good, because it is a change of pins and a test, plus two moves of a few minutes each.
- Bad, because it does not scale past a few servers; see Consequences.

### 2. `ehosctl upgrade --move-k3s`

- Good, because an installation would move with one command, along with EHOS.
- Bad, because doing it safely needs a lot that two moves do not:
  - a copy of the datastore, with its mode, its lifetime and the disk space it takes;
  - a way back, with the old installer pinned;
  - checks that a later `upgrade` cannot skip;
  - strict parsing of versions read back from the server;
  - consistent refusals;
  - tests of every failure path.

### 3. Make the two servers again

- Good, because no software is changed on a running server.
- Bad, because every person is invited again, and whatever an installation holds is lost.

### 4. Stay on 1.36

- Good, because the change is small: a chart annotation and a check.
- Bad, because the bug stays, and a path the annotation does not cover brings it back, such as a
  person deleting the policy or a later chart renaming it. The check only finds the broken state.

## More information

Decided under [#923](https://github.com/EmpoweredHouse/eh-os/issues/923). Its comment of 23
October 2026 holds the reproduction, the local cluster's logs and the upstream links.

- The user chose the lean option over `--move-k3s` on 28 October 2026, since no installation runs
  in production for a client yet.
- `install.sh`'s SHA-256 at `v1.37.1+k3s1` is
  `ed01f89fd977bf20ac1516bbebf8370bf3ddbaa55dac8aba610956a4c78cc00b`. It is the same from the tag's
  URL and from the commit the tag names, `356c025475bbefaa09cf0d7e48e8e2adbbde57db`, computed on
  23 October 2026.
- Revisit this:
  - before a third server, or the first installation in production for a client, needs a newer
    Kubernetes;
  - when a 1.36 patch release carries the fix after all;
  - when backups exist (#249).
