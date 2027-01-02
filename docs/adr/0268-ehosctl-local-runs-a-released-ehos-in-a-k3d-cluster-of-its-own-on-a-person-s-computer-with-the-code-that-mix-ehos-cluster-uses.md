---
status: accepted
date: 2026-12-29
decision-makers: [Emil]
consulted: []
---

# D-268 · `ehosctl local` runs a released EHOS in a k3d cluster of its own on a person's computer, with the code that `mix ehos.cluster` uses

*Amended on 30 December 2026 (the user's decision on
[#3040](https://github.com/EmpoweredHouse/eh-os/issues/3040)):* the node of `ehos-local` keeps its
address. k3d 5.9.0 fixes the address of a server node in a network whose subnet the configuration
names. The configurations of `ehos-local` and `ehos` name one, so Docker does not move the node.
After a restart, another container can take that address, and the node then does not start. So
`start` checks which container holds the address before it starts anything. A load balancer or a
registry of the cluster is stopped, and the node starts first. Another container is named with the
command that takes it off the network, and nothing changes. The end-to-end test proves those two
cases, not a node at another address. A node moved by hand does not come back today: whether its
repair is mended or removed is [ehos-tools#1955](https://github.com/EmpoweredHouse/ehos-tools/issues/1955).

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
4. No command: a guide around k3d and `ehosctl install`, with the k3d file in the release
5. `ehosctl local` with only `up` and `down`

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
| `local up` | Makes the cluster and installs the newest release, or the one `--version` names. It invites the first administrator, named with `--email`. On a cluster that exists, it does what `start` does, and keeps its release. It can run again after it stopped halfway | platform |
| `local invite` | Prints a one-time link that signs the administrator in, for 15 minutes | platform |
| `local setup` | Prepares the database of ephemeral environments, below | governed |
| `local push` | Sends an image from this computer's Docker to the cluster's registry | platform |
| `local status` | Shows the cluster, its release and EHOS's pods | platform |
| `local stop`, `local start` | Stops the cluster and starts it again. The data stays | platform |
| `local upgrade` | Moves EHOS to a later release, never to an earlier one. The data stays | platform |
| `local down` | Deletes the cluster with its data, after it says what is lost and asks. `--yes` answers for a script | platform |

- **One consent, then the tools.** Before it changes anything, `up` checks Docker, the ports, the
  free disk, and the memory and the CPUs that Docker has against the minimum of
  [D-241](0241-each-pod-requests-what-ehos-measurably-uses-a-limit-caps-one-pod-k3s-keeps-memory-of-its-own-and-an-installation-needs-130-of-the-measured-peak.md).
  Below that minimum it warns, as `install` does. D-241 gives no number for the disk: the end-to-end
  test measures it, and the code warns below it. Then it lists what it adds to the computer and asks
  once; `--yes` answers for a script or an AI agent. After a yes it installs k3d, kubectl and Helm
  with mise, at the versions `ehos_platform` pins, as `ehosctl` installs age
  ([T-45](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0045-ehosctl-hands-an-installation-over-in-an-age-file-encrypted-to-the-receiver-s-ssh-key-and-a-copy-that-does-not-own-the-state-refuses-up-and-down.md)),
  and finds and runs each as
  [T-13](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0013-ehosctl-runs-the-platform-plane-s-tools-pinned-through-mise-and-keeps-an-installation-s-server-under-the-name-its-governed-commands-use.md)
  says. It installs neither Docker nor mise: it says how, and stops.
- **`up` can run again.** A first run can lose the network or the memory halfway. The next `up`
  waits until the Lease of the stopped run has expired. Where no release of EHOS was ever deployed,
  it ends the install that Helm left pending, which `ehosctl install` leaves to the person, and
  installs the one asked for. It ends it with a rollback to the same revision, and uninstalls only
  where it is sure that no Deployment runs an image of EHOS, because an uninstall removes the
  database. Where one is deployed, it keeps it. Where there is no administrator, it invites the one
  that `--email` names.
- **No older EHOS on a newer database.** A run that stopped may have migrated the database. So where
  the last revision of Helm is not the deployed one, `up` and `start` install no release older than
  that revision's. They end the upgrade that Helm left pending, and so does `local upgrade`, with a
  rollback to that same revision, never to the deployed one, and then finish it.
- **The link is a password.** Whoever opens it first is the administrator. `up` prints it, with that
  warning, only at a terminal. Elsewhere, and with `--yes`, it tells the person to run
  `local invite` in a terminal of their own. `invite` follows the same rule: where its output is not
  a terminal, it prints no link and says why. This guards against an accident, not against a program
  that opens a terminal of its own.
- **An installation `local`, never the current one.** The cluster is `ehos-local`. Its files are in
  `~/.ehos/local`: the kubeconfig, which only the person's account can read, and the certificate of
  its CA. Every k3d command runs with `KUBECONFIG` set to that file, since `k3d cluster delete`
  otherwise writes `~/.kube/config` again, so `ehosctl` never touches that one. `up` keeps the
  address and the CA for `ehosctl login`, so the person gives no CA file. A sign-in to it does not
  make it the current installation, and where an earlier sign-in did, `ehosctl` does not follow it:
  a command reaches `local` only when `--installation`, `EHOSCTL_INSTALLATION` or the link of the
  project
  ([T-56](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0056-ehosctl-keeps-a-link-from-each-repository-to-an-installation-in-config-json-and-a-command-in-a-linked-repository-uses-it.md))
  names it. The name is reserved: `up` refuses if a server or another address already has it, and
  the `server` commands make, adopt or import no server under it. If the developer's cluster has it,
  at the same address, `up` on a new cluster replaces the CAs kept for it. `down` deletes only the
  cluster and the files that `up` made. If the CA that `ehosctl` keeps for `local` is this
  cluster's, `down` also removes the kept CAs, so a new cluster does not meet the old ones. It keeps
  the address and the links of projects: without its link, a project's next command would go to the
  current installation, which can be a company's.
- **`down` says what stays.** The tools stay, and so do the images of k3s, k3d and the registry in
  Docker, and the tags that `push` made. The sign-in stays too, as after `server down`: only the
  governed plane reaches the sign-ins, and this one is of no use once its cluster is gone. `down`
  lists each with the command that removes it, such as `ehosctl logout --installation local`.
- **The cluster waits for `local start`.** k3d makes containers that start again with Docker. The
  node can then have another address, which EHOS's network policies do not name, so EHOS and its
  databases do not answer. So `up` sets the restart policy of the containers of `ehos-local` to
  `no`, and says that after a restart of the computer or of Docker the person runs `local start`.
  `start` checks the address each time, also on a cluster that runs, and repairs it. *Amended on
  30 December 2026 (#3040):* the node keeps a fixed address, and `start` frees it from another
  container instead; see the amendment under the title.
- **This computer alone.** Port 443 for EHOS and its applications, port 5111 for the registry and
  the port of the Kubernetes API are bound to `127.0.0.1`. 443 and 5111 are fixed. 443 has to be:
  the address of EHOS is one string in the browser and in the cluster
  ([D-45](0045-local-cluster-serves-ehos-over-tls.md)). If a port is taken, `up` says so before it
  asks for the consent, and names the program when it can. A binding holds only on this computer's
  own Docker, so `up` refuses a Docker on another machine. On Linux it also refuses a Docker Engine
  older than 28, which lets hosts on the same network reach
  [ports published to localhost](https://docs.docker.com/engine/network/port-publishing/).
- **`local push` prints the reference that `deploy` takes**, with the registry's name inside the
  cluster and the digest. `ehosctl deploy` does not change: it stays on the governed plane and never
  calls Docker.
- **`local setup` acts as the person who signed in.** It classifies `trial` to serve non-production
  environments, and makes the default environment template and binds `trial` to it.
  [D-57](0057-several-production-environments-and-resources-apart.md) and
  [D-108](0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md)
  leave the class to a person, so `up` does not set it from inside the cluster, and the audit record
  says who did. Production is not part of `setup`: a person who wants to try a promotion prepares a
  production environment first, as `docs/INSTALLING.md` says for a server.
- **The chart's defaults, with two changes.** The sizes are the chart's, not those of the cluster
  tests, and a promotion needs no second person
  ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
  EHOS sends no mail. Both changes are in the cluster of `mix ehos.cluster` today.
  `environments.allowedImagePrefixes` also has the cluster's own registry, with its port, and
  nothing wider: without it EHOS refuses each pushed image. And `governance.license.serverUrl` is
  empty, so EHOS makes no call to EmpoweredHouse's license server
  ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).
- **The path of a server.** `up`, `upgrade` and the repair in `start` call `Install.server/1`, as
  `ehosctl install` does, and not `Install.chart/2`, which `mix ehos.cluster` calls. So a local EHOS
  gets each step of a server, such as the restart of the databases after an upgrade. `server/1`
  refuses two things that `local` needs, the host `ehos.localhost` and the registry as a prefix
  without a path, and cannot set a third, the empty address of the license server. It takes each as
  an option, and refuses the three for any installation but `local`. It expects the context
  `ehos-local`, so `ehosctl` gives that name to the one that k3d writes. Each of these commands
  holds the installation's Lease, as
  [T-58](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0058-every-ehosctl-command-that-installs-ehos-s-chart-holds-one-lease-of-the-installation-renewed-while-it-runs.md)
  asks of every `ehosctl` command that installs the chart.
- **No token goes into the cluster.** `server/1` takes `GHCR_TOKEN` from the environment and keeps
  it in the cluster for the pull of images. The images of EHOS are public and the person's own come
  from the local registry, so the `local` commands do not read that variable.
- **One copy of the code.** What makes, starts, stops and deletes a k3d cluster moves from
  `Ehos.Dev.Cluster` into `ehos_platform`, with the check of the ports, the registry, the push of an
  image, the repair after a restart, the pin of k3s, and its flags and audit policy
  ([D-264](0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)).
  The repair installs the chart again: for `local start`, the chart and the image of the release
  that runs, not those of a checkout. `mix ehos.cluster` stays for the developers of EHOS and calls
  that code. Its containers start with Docker, as today. It keeps the build from the checkout,
  `--from-release`, the sizes for the cluster tests and the database outside the installation.
  *Amended on 30 December 2026 (#3040):* the node keeps its address, so the repair runs only for a
  node moved by hand, which does not come back today ([ehos-tools#1955](https://github.com/EmpoweredHouse/ehos-tools/issues/1955)).
- **Two clusters, one at a time.** `ehos` stays the developer's. The two have different names,
  registries, contexts and Docker subnets, so neither command changes or deletes the other's
  cluster. Both need ports 443 and 5111. If the other cluster holds them, `up` and `start` name it
  and the command that stops it, and do not stop it themselves.
- **No copy of the data, and one rule for Kubernetes.** k3d cannot move a cluster to another k3s.
  Each release names, in a new field of its `release.json`, the oldest Kubernetes that a local
  cluster may have for it: 1.37 today, for the fault that
  [D-148](0148-ehos-runs-on-kubernetes-1-37-a-new-server-gets-it-from-the-modules-and-the-servers-made-before-are-moved-by-hand-once.md)
  found on 1.36. The `kubeVersion` of the chart cannot give it: it is 1.33 and stays so, since D-148
  has `install` warn, and not refuse, on a cluster that `ehosctl` did not make. `up`, `start` and
  `upgrade` follow the new field, and not the pin of k3s:
  - If the cluster is older than the release needs, `upgrade` changes nothing and says to run `down`
    and `up`, which starts with no data.
  - If the k3s that this `ehosctl` pins is itself too old for the release, `up` and `upgrade` say to
    update `ehosctl`, before they make anything or advise `down`.
  - A cluster that is only older than the pin is upgraded.
  - The value is proved. While it is older than the k3s that the Cluster job uses, the release
    workflow installs the release on it, and stops if EHOS does not become ready, a deployment
    fails, or the test of an isolation policy made again fails. The fault of D-148 shows only in
    that last one.
  - A release without the field came before `local`. `up` and `upgrade` refuse it, before they
    change anything, and name the oldest release that has it. Published releases do not get the
    field: `local` was not tested on them, and a published `release.json` does not change. An
    `ehosctl` with `local` is released only after the first release of EHOS that has the field.
- **A cluster keeps the settings it was made with.** The flags of k3s and the files in the node,
  such as the audit policy, are set when k3d makes the cluster. `up` writes the number of that
  definition on the cluster. Where it is older than the one of this `ehosctl`, `upgrade`, `start`
  and `up` warn: they say what the cluster lacks, and that `down` and `up` add it and lose the data.
  They do not refuse. A release that cannot run without a new setting brings its own refusal.
- **The guide changes last.** The start guide and `local-ehos.md` name the command once a released
  `ehosctl` has it and a run on a computer with no token and no checkout has passed.

This record amends [D-27](0027-local-toolchain-and-cluster.md) (the code of the local
cluster is no longer eh-os's alone, and Mix is the entry point for the developer's cluster only),
[D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)
(the platform plane also has commands that need no account of a
provider or a server, only this computer's Docker, and a group can hold commands of two
planes, so its test looks at each command and not at the file that lists them) and D-92 (the package
also makes the local cluster, and `release.json` has one more field). `mix ehos.cluster deploy`
keeps D-148's stricter rule, which refuses a cluster older than the pin. In ehos-tools, `local up`
installs tools that T-13 leaves to the person, and a sign-in to `local` is an exception to how
[T-07](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0007-ehosctl-keeps-installations-as-named-contexts-in-a-json-file-in-the-users-config-directory.md)
chooses the current installation. The ehos-tools pull requests that build them record both there.

### Consequences

- Good, because a person needs Docker, mise and `ehosctl` instead of a checkout, 10 tools and a
  build.
- Good, because what they try is the release that a server gets, installed by the same code.
- Good, because the Cluster job tests how the shared code makes, fills and deletes a cluster. It
  runs no `stop` or `start`, so the test in ehos-tools holds those and the repair.
  *Amended on 30 December 2026 (#3040):* the test holds `stop`, `start` and the node's address
  taken; not the repair, which [ehos-tools#1955](https://github.com/EmpoweredHouse/ehos-tools/issues/1955) decides.
- Good, because the Kubernetes API of the developer's cluster also leaves the network
  ([#2886](https://github.com/EmpoweredHouse/eh-os/issues/2886)). A cluster that exists keeps its
  binding until it is made again.
- Bad, because we support EHOS on computers we do not know: Docker Desktop, OrbStack, Colima, and
  Linux distributions. No test runs on OrbStack or Colima. Mitigation: `up` checks what it can
  before it changes anything, and the first version promises only the systems that `ehosctl`
  supports.
- Bad, because EHOS needs about 5 GB of memory, which some laptops cannot spare. `stop` gives it
  back.
- Bad, because a person whose port 443 is always taken must free it to use EHOS.
- Bad, because a change to the local cluster is two pull requests, ehos-tools first, as D-92
  accepted for the installation code.
- Bad, because the versions of k3d and of k3s are then pinned in both repositories. The test that
  holds Helm and kubectl equal takes k3d too, and one like it holds k3s equal to the OpenTofu
  modules'.
- Bad, because the registry asks for no password. Another program or user of this computer can read
  the images in it and add to them. A deployment names an image by its digest, so an added image
  does not run. The docs say that an image there holds no secret.
- Bad, because the registry keeps each pushed image until `down`. A full disk stops the databases
  of EHOS and other containers. `status` shows the space that the cluster uses.
- Bad, because a person whose only EHOS is this one still has to name it in each command.
  Mitigation: `ehosctl link` names it one time for a project.
- Bad, because `start` can need the network, when the node came back at another address.
  *Amended on 30 December 2026 (#3040):* only for a node moved by hand, since the node keeps its
  address.
- Bad, because after each restart of the computer, and after a crash of k3s, EHOS is off until the
  person runs `local start`. It then also takes no memory unasked.
- Bad, because the code that installs servers gets three options that no server may use. A test
  holds that only `local` gives them.
- Bad, because an older release that `--version` names can run on a newer Kubernetes than it was
  tested on. The release names only its oldest one.
- Bad, because `ehosctl` reads the releases from GitHub, which allows 60 requests an hour from one
  address without a token. In a shared office `up` can be refused for a time, and says so.
- Bad, because a fault in the shared code shows in eh-os's Cluster job only when eh-os takes the new
  version of the package.
- Bad, because an ephemeral environment expires by the clock, also while the cluster is stopped.
  EHOS removes an expired one after `start`, with its data. By default it lives 24 hours, and
  `ehosctl env extend` gives it up to 7 days at once. `up` and `stop` say so.
- Bad, because a Kubernetes too old for a release costs the data. The code and the contract of the
  application are in the project's folder, and a local EHOS is for trying an application: `up`
  says that real data belongs on a server.
- Bad, because both clusters answer at `https://ehos.localhost` under different CAs. A developer who
  changes from one to the other signs in again with the other CA, which replaces the CAs kept for
  `local`, and gets the browser's warning again.
- Neutral: the browser warns about the certificate, as today.

### Confirmation

To be written with the code:

- An end-to-end test in ehos-tools runs `local up`, `setup`, `push`, a deployment, `stop`, `start`,
  `upgrade` from the previous release and `down`, with no checkout of eh-os and no token. The part
  with `upgrade` starts when a second release names its oldest Kubernetes. It runs on Linux.
- The same test finds each published port on `127.0.0.1` alone, and `~/.kube/config` byte for byte
  the same after `up` and after `down`. No command without a name reaches `local` after `login`,
  also where `config.json` says that `local` is current.
- The same test then runs `up`, `login` and `ehosctl db connect` on a second cluster. Between the
  two, a command in a project linked to `local` is refused, and does not reach the current
  installation.
- A test shows that `up` and `invite` print no link without a terminal, nor `up` with `--yes`, and
  one that `up` refuses a remote Docker, an old Docker Engine on Linux and a name `local` that is
  taken.
- The same test makes the node come back at another address, and `start` repairs it with the release
  that ran, as `up` does. It also restarts Docker, and finds the cluster stopped until `start`.
  *Amended on 30 December 2026 (#3040):* the test does not move the node. It lets the cluster's
  load balancer take the node's address, and `start` alone brings the cluster back. It lets another
  container take the address, and `start` names it, refuses and changes nothing.
- A test kills `up` after the cluster is made, during Helm, and before the invitation. Each time, a
  second `up` finishes the work. Where EHOS already ran and had an administrator, that person is
  still there. Another kills `upgrade` during Helm and moves the address of the node: `start` ends
  with EHOS ready on the newer release.
  *Amended on 30 December 2026 (#3040):* the test does not move the node's address between the
  kill and `start`; [ehos-tools#1955](https://github.com/EmpoweredHouse/ehos-tools/issues/1955) decides the repair of a moved node.
- The end-to-end test runs with a `GHCR_TOKEN` set, and finds no pull credential in the cluster.
- A test shows that `up` changes nothing before the yes, and that its list names all it adds.
- A test holds the values that `up` gives the chart: the two prefixes of images and no other, and
  the empty address of the license server. Another holds that `server/1` refuses the three options
  of `local` for each other name, and that `ehosctl install` has no way to give them, and one that
  `up`, `upgrade` and `start` install nothing without the Lease.
- A test shows `upgrade` refused for an earlier release, and a warning from `upgrade` and `start` on
  a cluster with an older definition.
- eh-os's Cluster job passes on the moved code.
- A test of the package shows `up` and `down` leave a cluster `ehos` as it was, and `up` refused
  while it holds the ports.
- A test shows `upgrade` refused, with nothing changed, on a Kubernetes older than the release
  names, and `up` and `upgrade` refused when the pin of `ehosctl` is older than it. Both are also
  refused for a release that does not name one. The release job of eh-os stops when its
  `release.json` has no such field, or another value than the one it tested.
- `Ehosctl.CommandTest` holds each `local` command to its plane. `docker` and `k3d` join the
  programs it looks for, and a governed command may not reach the module of the cluster, so
  `setup` and `deploy` call neither.
- The existing test that keeps the other planes from the sign-ins covers `up` and `down`, with no
  exception.
- Before each release of `ehosctl` that changes `local`, a person runs the end-to-end test on macOS
  with Docker Desktop, and tries the three ports from another computer.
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

### 4. A guide around k3d and `ehosctl install`

- Good, because it needs no checkout and no build, and little new code: `ehosctl install` already
  finds a release and installs it.
- Bad, because nothing repairs EHOS after a restart, and `k3d cluster delete` writes the person's
  `~/.kube/config` again (driver 4).
- Bad, because the person installs k3d, kubectl and Helm by hand, and `install` needs the same three
  options as `local up`.

### 5. Only `up` and `down`

- Good, because it is the smallest command that starts EHOS.
- Bad, because a new release costs the data each time, nothing repairs EHOS after a restart, and the
  push of an image and the class of `trial` stay steps by hand.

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

Decided under [#2893](https://github.com/EmpoweredHouse/eh-os/issues/2893). The red team of
29 December 2026 changed it. Its report is [a comment there](https://github.com/EmpoweredHouse/eh-os/issues/2893#issuecomment-8185253059).

Revisit this record if the end-to-end test shows that k3d is not reliable on the computers of
visitors, if people keep data in a local EHOS that they cannot lose, or if port 443 is taken often
enough that visitors stop there.
