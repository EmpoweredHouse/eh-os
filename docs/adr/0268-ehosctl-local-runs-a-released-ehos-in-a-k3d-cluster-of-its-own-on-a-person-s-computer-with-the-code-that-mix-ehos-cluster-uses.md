---
status: proposed
date: 2026-12-29
decision-makers: [Emil]
consulted: []
---

# D-268 · `ehosctl local` runs a released EHOS in a k3d cluster of its own on a person's computer, with the code that `mix ehos.cluster` uses

## In short

A person who wants to see their application on a complete EHOS must first copy the source code of
EHOS. They install 10 developer tools and build EHOS, for an application they made an hour ago.
With this decision, one command, `ehosctl local up`, starts a released EHOS on their computer. The
person needs only Docker, mise and `ehosctl`. Other commands of the same group stop, upgrade and
remove it, and send it an image that the person built. Nobody else on the network can reach it. A
visitor of the website then sees their application on EHOS with fewer steps, and nothing to build
but the application. The developers of EHOS keep their own cluster, on the same code.

## Context and problem statement

The start guide of the website, `docs/website/start-guide.md`, takes a visitor from an empty
computer to a first application on a local EHOS. Its last stage is the heaviest. It follows
[`local-ehos.md`](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/local-ehos.md) of
ehos-tools: clone eh-os, install what `.tool-versions` pins, run `mix setup`, and run
`mix ehos.cluster up`, which builds the image from source. It also starts a PostgreSQL that the
cluster does not use.

No other command starts a local EHOS. `mix ehos.cluster up --from-release` installs a release, then
builds the checkout and upgrades the release to it, because CI tests upgrades that way.
`ehosctl server` makes a server in a cloud and reaches it over SSH.

Two things make the command possible now. `ehos_platform` already holds the installation code that
`ehosctl install` and `mix ehos.cluster` share
([D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
And since 29 December 2026 eh-os, its image and its chart are public, so no token is needed to pull
them. What only eh-os has is the code that makes the k3d cluster: `Ehos.Dev.Cluster` and
`deploy/k3d/ehos.yaml`.

## Decision drivers

1. A person who does not develop EHOS needs no checkout, no build of EHOS and no token.
2. What runs is a release of EHOS on k3s, installed by the code that installs a server
   ([D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md)),
   and CI keeps testing that code.
3. EHOS decides and records locally as it does on a server
   ([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
4. The command puts nothing on the network, and does not touch other clusters, tools or
   installations on the computer.
5. The person knows before the start what is added, and can remove it.

## Considered options

1. A group of commands, `ehosctl local`
2. A mode of `ehosctl server`, such as `--provider local`
3. No command: a better guide around `mix ehos.cluster`

For the cluster:

- **A.** k3d
- **B.** kind
- **C.** k3s in Docker, run by `ehosctl` itself

## Decision outcome

Chosen: **1** and **A** (Emil, 28 and 29 December 2026). Only a command of its own removes the
checkout and the build (driver 1) without an exception for almost every subcommand of `server`.
k3d runs k3s, as a server does, and the Cluster job already tests EHOS on it (driver 2).

**The commands.**

| Command | What it does | Plane (D-87) |
| --- | --- | --- |
| `local up` | Makes the cluster and installs the newest release, or the one `--version` names. It invites the first administrator, named with `--email`, and prints their one-time link. On a cluster that exists, it starts it and keeps its release | platform |
| `local invite` | Prints a new link, since one lasts 15 minutes | platform |
| `local setup` | Prepares the database of ephemeral environments, below | governed |
| `local push` | Sends an image from this computer's Docker to the cluster's registry | platform |
| `local status` | Shows the cluster, its release and EHOS's pods | platform |
| `local stop`, `local start` | Stops the cluster and starts it again. The data stays | platform |
| `local upgrade` | Moves EHOS to a later release, never to an earlier one. The data stays | platform |
| `local down` | Deletes the cluster with its data, after it says what is lost and asks. `--yes` answers for a script | platform |

- **One consent, then the tools.** Before it changes anything, `up` checks Docker, the ports and
  the memory Docker has against the minimum of
  [D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md).
  Then it lists what it adds to the computer and asks once; `--yes` answers for a script or an AI
  agent. After a yes it installs k3d, kubectl and Helm with mise, at the versions `ehos_platform`
  pins, and finds and runs each as
  [T-13](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0013-ehosctl-runs-the-platform-plane-s-tools-pinned-through-mise-and-keeps-an-installation-s-server-under-the-name-its-governed-commands-use.md)
  says. It installs neither Docker nor mise: it says how, and stops.
- **An installation `local`, never the current one.** The cluster is `ehos-local`. Its files are in
  `~/.ehos/local`: the kubeconfig and the certificate of its CA. k3d writes nothing to
  `~/.kube/config`. `up` keeps the address and the CA for `ehosctl login`, so the person gives no
  CA file. A sign-in to it does not make it the current installation: a command reaches it only
  when `--installation`, `EHOSCTL_INSTALLATION` or the link of the project
  ([T-56](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0056-ehosctl-keeps-a-link-from-each-repository-to-an-installation-in-config-json-and-a-command-in-a-linked-repository-uses-it.md))
  names it. If a server on this computer already has the name `local`, `up` refuses.
- **This computer alone.** Port 443 for EHOS and its applications, port 5111 for the registry and
  the port of the Kubernetes API are bound to `127.0.0.1`. 443 and 5111 are fixed. 443 has to be:
  the address of EHOS is one string in the browser and in the cluster
  ([D-45](0045-local-cluster-serves-ehos-over-tls.md)). If a port is taken, `up` says so before it
  asks for the consent, and names the program when it can.
- **`local push` prints the reference that `deploy` takes**, with the registry's name inside the
  cluster and the digest. `ehosctl deploy` does not change: it stays on the governed plane and never
  calls Docker.
- **`local setup` acts as the person who signed in.** It classifies `trial` to serve
  non-production environments, and makes the default environment template and binds `trial` to it.
  [D-57](0057-several-production-environments-and-resources-apart.md) and
  [D-108](0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md)
  leave the class to a person, so `up` does not set it from inside the cluster, and the audit record
  says who did.
- **The chart's defaults, with one change.** The sizes are the chart's, not those of the cluster
  tests, and a promotion needs no second person
  ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
  EHOS sends no mail. The change: `governance.license.serverUrl` is empty, as in the cluster of
  `mix ehos.cluster`, so EHOS makes no call to EmpoweredHouse's license server
  ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).
- **One copy of the code.** What makes, starts, stops and deletes a k3d cluster moves from
  `Ehos.Dev.Cluster` into `ehos_platform`, with the check of the ports, the registry, the push of an
  image, the repair after a restart and the pin of k3s. `mix ehos.cluster` stays for the developers
  of EHOS and calls that code. It keeps the build from the checkout, `--from-release`, the sizes
  for the cluster tests and the database outside the installation.
- **Two clusters, one at a time.** `ehos` stays the developer's. The two have different names,
  registries, contexts and Docker subnets, so neither command changes or deletes the other's
  cluster. Both need ports 443 and 5111. If the other cluster holds them, `up` and `start` name it
  and the command that stops it, and do not stop it themselves.
- **No copy of the data.** k3d cannot move a cluster to another k3s. The oldest Kubernetes a release
  runs on is the `kubeVersion` of its chart. If the cluster is older than that, `upgrade` changes
  nothing and says to run `down` and `up`, which starts with no data. A cluster that is only older
  than the pin of k3s is upgraded.
- **The guide changes last.** The start guide and `local-ehos.md` name the command once a released
  `ehosctl` has it and a run on a computer with no token and no checkout has passed.

On acceptance, this record amends
[D-27](0027-local-toolchain-and-cluster.md) (the code of the local cluster is no longer eh-os's
alone, and Mix is the entry point for the developer's cluster only),
[D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
(the platform plane also has commands that need only Docker) and D-92 (the package also makes the
local cluster). In ehos-tools, `local up` installs tools that
T-13 leaves to the person, as
[T-45](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0045-ehosctl-hands-an-installation-over-in-an-age-file-encrypted-to-the-receiver-s-ssh-key-and-a-copy-that-does-not-own-the-state-refuses-up-and-down.md)
already does for age, and a sign-in to `local` is an exception to how
[T-07](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0007-ehosctl-keeps-installations-as-named-contexts-in-a-json-file-in-the-users-config-directory.md)
chooses the current installation. The ehos-tools pull requests that build them record both there.

### Consequences

- Good, because a person needs Docker, mise and `ehosctl` instead of a checkout, 10 tools and a build.
- Good, because what they try is the release that a server gets, installed by the same code.
- Good, because the Cluster job tests the shared code on the pull requests it runs on.
- Good, because the Kubernetes API of the developer's cluster also leaves the network
  ([#2886](https://github.com/EmpoweredHouse/eh-os/issues/2886)). A cluster that exists keeps its
  binding until it is made again.
- Bad, because we support EHOS on computers we do not know: Docker Desktop, OrbStack, Colima, and
  Linux distributions. Mitigation: `up` checks what it can before it changes anything, and the
  first version promises only the systems that `ehosctl` supports.
- Bad, because EHOS needs about 5 GB of memory, which some laptops cannot spare. `stop` gives it back.
- Bad, because a person whose port 443 is always taken must free it to use EHOS.
- Bad, because a change to the local cluster is two pull requests, ehos-tools first, as D-92 accepted
  for the installation code.
- Bad, because a fourth tool has its version pinned in both repositories. The test that holds
  Helm and kubectl equal takes k3d too.
- Bad, because an ephemeral environment expires by the clock, also while the cluster is stopped. EHOS
  removes an expired one after `start`, with its data. By default it lives 24 hours, and
  `ehosctl env extend` gives it up to 7 days at once. `up` and `stop` say so.
- Bad, because a Kubernetes too old for a release costs the data. The code and the contract of the
  application are in the project's folder, and a local EHOS is for trying an application: `up`
  says that real data belongs on a server.
- Bad, because both clusters answer at `https://ehos.localhost` under different CAs. A developer who
  changes from one to the other signs in again and gets the browser's warning again.
- Neutral: the browser warns about the certificate, as today.

### Confirmation

To be written with the code:

- An end-to-end test in ehos-tools runs `local up`, `setup`, `push`, a deployment, `stop`, `start`,
  `upgrade` from the previous release and `down`, with no checkout of eh-os and no token.
- The same test, after `up`, finds each published port on `127.0.0.1` alone, `~/.kube/config`
  unchanged, and the current installation unchanged after `login`.
- eh-os's Cluster job passes on the moved code.
- A test of the package shows `up` and `down` leave a cluster `ehos` as it was, and `up` refused
  while it holds the ports.
- A test shows `upgrade` refused, with nothing changed, on a Kubernetes older than the chart's
  `kubeVersion`.
- `Ehosctl.CommandTest` holds each `local` command to its plane, so `setup` calls neither
  `kubectl` nor Docker.
- Before the guide changes, a person follows it on a computer that never had EHOS, on macOS and on
  Linux.

## Pros and cons of the options

### 1. A group `ehosctl local`

- Good, because each command means one thing: a cluster on this computer, which can be deleted.
- Good, because `local down` is hard to mistake for the removal of a company's server.
- Bad, because `ehosctl` gets another group of commands, with docs and tests of its own.

### 2. A mode of `ehosctl server`

- Good, because it adds no group, and `up`, `status` and `down` exist.
- Bad, because `server` is OpenTofu, SSH, a tunnel, a state passphrase and the keys of the
  administrators. None has a meaning here, so almost every subcommand needs an exception.

### 3. No command

- Good, because it costs the least.
- Bad, because the checkout, the tools and the build stay (driver 1).

### A. k3d

- Good, because it runs k3s, makes the registry and publishes the ports, and EHOS already knows its
  faults, such as a node that comes back at another address.
- Bad, because it is one more tool to install and pin.

### B. kind

- Good, because it is maintained by the Kubernetes project.
- Bad, because it does not run k3s, so the local EHOS differs from a server, and the registry and
  the restart have to be built and tested again.

### C. k3s in Docker, run by `ehosctl`

- Good, because it needs no tool but kubectl and Helm.
- Bad, because `ehosctl` would own what k3d does: the load balancer, the registry and the restart.

## More information

Decided under [#2893](https://github.com/EmpoweredHouse/eh-os/issues/2893).

Revisit this record if the end-to-end test shows that k3d is not reliable on the computers of
visitors, if people keep data in a local EHOS that they cannot lose, or if port 443 is taken often
enough that visitors stop there.
