# Developing EHOS

How to run EHOS while working on it. What the code, tests and commits must look like is in
[CONTRIBUTING.md](../CONTRIBUTING.md); why the toolchain is what it is, in
[D-27](adr/0027-local-toolchain-and-cluster.md).

Every workflow is a Mix alias or a `mix ehos.*` task. There is no Makefile and no script to run.

## Once per machine

Install [Docker](https://docs.docker.com/get-started/get-docker/) (Docker Desktop, OrbStack or
Colima) and [asdf](https://asdf-vm.com/guide/getting-started.html), add the asdf plugins listed in
the [README](../README.md#develop-empowered-house-os), then:

```bash
asdf install
mix setup
```

`mix setup` checks the machine (`mix ehos.doctor`), installs the Helm plugin the chart tests need
(`mix ehos.chart.setup`), starts PostgreSQL from `docker-compose.yml` on port 5434, and prepares
the database and assets. Other computers on your network cannot reach the port, unless you use Linux
with a Docker Engine older than 28.

The console's design system, `ehos_design`, comes from
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools)
([D-72](adr/0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)).
The code that installs EHOS, into the local cluster or onto a server, comes from there too, as
`ehos_platform`
([D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)),
which `ehosctl` shares. To try a change to it before it is released, point eh-os at a checkout of
ehos-tools: `EHOS_PLATFORM_PATH=~/src/ehos-tools mix deps.get`, and the same variable for every
`mix` command after it. A relative path is read from the root of the eh-os checkout. Never commit `mix.lock` written so.

The canvas that draws contracts' graphs, `ehos_contract_graph`, comes from
[ehos_contract](https://github.com/EmpoweredHouse/ehos_contract)
([D-123](adr/0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)). In development, `/dev/graph` draws its example documents
under the console's content security policy.

## The fast loop: Phoenix on this machine

For almost all work: the governance plane runs from source with live reload, against the compose
PostgreSQL.

```bash
docker compose up --detach --wait    # also once if `docker compose ps` does not show 127.0.0.1:5434
mix phx.server                       # http://localhost:4000
mix run -e 'Ehos.Release.invite("you@example.com")'   # the first administrator (D-37), and
                                     # a link that signs you in once (D-35); pass the server's
                                     # PORT if it is not 4000, as the link names it
mix test                             # the suite, against the same PostgreSQL
mix precommit                        # format, then everything CI checks
```

Everyone else is invited from the console's People page, whose mail lands in `/dev/mailbox`, and
an environment is created on its Environments page, which writes its `EhosEnvironment` to the local
cluster (D-55): run `mix ehos.cluster up` first. Only the first administrator is made on the server,
since nobody can authorize anyone before them (D-87). `ehosctl` reaches EHOS over HTTPS only, so it
works against the local cluster at `https://ehos.localhost`, not against this server; the cluster
has a database of its own, and its first administrator is made in its governance pod:
`kubectl --context k3d-ehos -n ehos-system exec deployment/ehos-governance -c governance -- bin/ehos eval 'Ehos.Release.invite("you@example.com")'`.
The cluster sends no mail, and `ehosctl people invite` never prints a link (D-80), so someone
invited there gets theirs from the same release command in the governance pod.

In the Claude desktop app, the preview starts the same server from `.claude/launch.json`: it runs
`mix deps.get` first, so a new worktree needs no manual step, and gives each checkout its own
ports: a free one in `PORT` when 4000 is taken, and `HEALTH_PORT=0` so the probes' listener does
not collide on 4001. Every checkout shares the compose database, so a branch's migrations apply
to it for all of them; the page Phoenix shows for pending migrations runs them.

The `mix ehos.*` tasks that only a developer or CI runs, such as `mix ehos.cluster` and
`mix ehos.gen.diagrams`, are a Mix project of their own in `tools/ehos_dev`
([D-159](adr/0159-eh-os-s-developer-tools-are-a-mix-application-of-their-own-that-a-production-build-does-not-contain.md)).
eh-os takes that project in `:dev` and `:test` only. You run each task from the root of the
checkout, and a release does not contain the tasks. `mix check` also runs the gate of the tools:
their compile, tests, credo, sobelow and dialyzer. To run their tests alone, run `mix test` in
`tools/ehos_dev`.

To read what the modules in `lib/` do, build the code's reference and open it in a browser:

```bash
mix docs --open
```

ExDoc makes the pages from the `@moduledoc`, `@doc` and `@spec` of the code, and writes them to
`doc/`, which git ignores. The sidebar groups the modules by their directory. EHOS does not publish
the reference. `mix check` builds it too, and finds some names in the docs that are out of date:
[CONTRIBUTING.md](../CONTRIBUTING.md#code) says which.

The operator can run the same way, against the local cluster below:

```bash
EHOS_ROLE=operator mix run --no-halt
```

## The cluster loop: EHOS as it runs in production

To see EHOS installed from its distribution chart, on the Kubernetes version it is built for:

```bash
mix ehos.cluster up        # create the cluster, install CloudNativePG and cert-manager, build and install EHOS
mix ehos.cluster up --from-release newest   # the same, a release first, which the build upgrades
mix ehos.cluster deploy    # after a change: rebuild the image and upgrade the release
mix ehos.cluster status    # EHOS's pods
mix ehos.cluster start     # start a stopped cluster again
mix test --only cluster --timeout 600000    # the cluster tests, against the running cluster
mix ehos.cluster ledger    # build and deploy the closing test's application on its own
mix ehos.cluster outside-database   # a PostgreSQL beside the cluster, listed as a database outside the installation
mix ehos.cluster down      # delete the cluster and everything in it, once you answer y (--yes: without asking)
```

Start a stopped cluster with `mix ehos.cluster start`, not with `k3d cluster start`. When k3d
starts a cluster again, it can give the node another address. The chart's network policies name
the address of the API server that the chart read at install, so EHOS's pods cannot reach the API
server, and its databases do not start. `mix ehos.cluster start` finds this and installs the chart
again with the image that runs. It does not build an image.

The local cluster gives the PostgreSQL instance `shared` more connections and memory than an
installation gets: `max_connections` is 230 and the memory limit is 1.5 GiB. The cluster tests leave
several applications running on `shared`, and each one keeps its connections. CI's cluster has one
node and no CPU to spare, so the local cluster asks for less CPU too:

- The keeper asks for 1 millicore instead of 50.
- Each of the 2 data gateway pods asks for 10 millicores instead of 100.
- A container that asks for no CPU, in any environment, gets 10 millicores instead of 100. A
  container that already runs keeps the old request until it starts again.

An installation keeps the numbers of the chart.

`up` takes a few minutes from nothing. When it finishes, EHOS answers on
[https://ehos.localhost](https://ehos.localhost), on this machine and, under the same name, inside
the cluster ([D-45](adr/0045-local-cluster-serves-ehos-over-tls.md)).

What it does, in order:

1. Creates the k3d cluster `ehos` with `ehos_platform`, the code that also makes the cluster of
   `ehosctl local`. It has one k3s server on the k3s that `ehos_platform` pins, without k3s's
   bundled Traefik. Port 443 is for the Traefik the installer installs, and the registry is on
   port 5111. The Kubernetes API is on a port that k3d chooses. All of them are published on
   `127.0.0.1`, so only this machine reaches them. On Linux with a Docker Engine older than 28,
   other computers on the same network can still reach them. `up` writes the k3d configuration to
   `_build/k3d/ehos.yaml`; a change to that file has no effect.
   `up` checks that both ports are free at `127.0.0.1` first: a program that listens on 443 or
   5111 at another address does not stop the cluster. If k3d finds a port taken while it starts
   the cluster, it removes what it made. `up` then makes the cluster again, at most 2 more times.
   If k3d cannot remove what it made, `up` stops. An existing cluster is kept; one that runs
   k3s's Traefik is refused (below).
   `mix ehos.cluster up --k3s v1.36.4-k3s1` makes the cluster on another k3s, as the cluster
   tests of the oldest Kubernetes do. `deploy` and a plain `up` refuse a cluster on an older
   k3s than `ehos_platform` pins. To deploy to it, run `up --k3s` again with the same k3s.
2. Installs the CloudNativePG operator, a prerequisite release
   ([D-30](adr/0030-distribution-chart-waits-and-encrypts.md)), pulled by the digest of its chart.
   A prerequisite already installed at its pinned version, with the same values, is left as it is.
3. Installs cert-manager, pulled by the digest of its chart, and the cluster's own CA from
   `ehos_platform`'s `priv/manifests/local-ca.yaml`, in cert-manager's namespace behind the
   `ClusterIssuer` `ehos-local-ca` and the admission policy that confines it
   ([D-62](adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)); then
   trust-manager, pulled the same way, with cert-manager's
   namespace as its trust namespace. Both are prerequisites of every installation
   ([D-59](adr/0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md)). A cluster made
   before 0.3.0 needs `mix ehos.cluster up` once to get trust-manager, since `deploy` does not
   install it.
   Then Traefik, in `ehos-ingress`, pulled by the digest of its chart, its CRDs applied from that
   chart first
   ([D-117](adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)).
4. Writes `ehos_platform`'s `priv/manifests/coredns-custom.yaml`, so that a pod asking for
   `ehos.localhost`, or any name under it without an underscore, reaches Traefik in
   `ehos-ingress`, and restarts CoreDNS to read it.
5. Builds the image from the working tree, pushes it to the cluster's registry, and reads its
   digest.
6. Writes the CA's certificate, never its key, to `_build/k3d/ca.crt`.
7. Packages the chart in `deploy/charts/ehos` and installs it into `ehos-system` with that digest,
   a TLS secret cert-manager fills from the CA, and the CA's certificate, which trust-manager
   copies into every environment, waiting until every pod is ready and the certificate is issued.
   Every application's `Ingress` asks the same CA for a certificate of its own, and the pull
   credential below, when there is one, is given to every environment.
   The governance plane ends the console's TLS itself, with that secret, and Traefik passes the
   console's address through to it (D-117); it redirects plain HTTP and sends HSTS, and its
   session cookie is `Secure`.

### The certificate

The console's certificate is signed by a CA the cluster made for itself, which nothing on this
machine trusts. A browser warns about it; a tool is given the CA:

```bash
curl --cacert _build/k3d/ca.crt https://ehos.localhost/.well-known/jwks.json
```

The CA vouches for as little as it can: its name constraints permit `ehos.localhost` and the names
under it, and nothing else, and an admission policy lets only `ehos-system` obtain a certificate
from it for the console's name, and an environment's namespace for that environment's names
([D-62](adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)). An
application deployed to `production` answers at `https://<application>.production.ehos.localhost`
with its own certificate, which verifies against the same file. To stop the browser's
warning, the least trust is an exception in the browser for this one site. If you add
`_build/k3d/ca.crt` to a trust store instead, do it yourself, and prefer a browser profile to the
system's: the name constraints are what keeps the CA from vouching for other sites, and they hold
only in verifiers that apply them to a trusted root, which RFC 5280 leaves optional. Nothing here
does it for you. The CA is new every time the cluster is created, so remove the old one when you
recreate it. An application
in the cluster gets the same file as a ConfigMap and names it to `ehos_contract_auth` as
`cacertfile`, as one behind an internal CA does in production.

A cluster created before D-45 keeps its port 8080: run `mix ehos.cluster down` once, then `up`.
One created before EHOS installed its own Traefik runs k3s's, which `up` and `deploy` refuse: run
`mix ehos.cluster down` once, then `up` ([#762](https://github.com/EmpoweredHouse/eh-os/issues/762)).
One created on an older k3s than `ehos_platform` pins keeps it, since k3d cannot move a
cluster to another image, and `deploy` refuses it: run `mix ehos.cluster down` once, then `up`. On
Kubernetes 1.36 a policy made again refused every new environment's pods until the API server
restarted ([D-148](adr/0148-ehos-runs-on-kubernetes-1-37-a-new-server-gets-it-from-the-modules-and-the-servers-made-before-are-moved-by-hand-once.md)).
One created before its Kubernetes API was kept to `127.0.0.1` offers that API on every address
of this machine. `up`, `deploy` and `start` warn about it and go on: `The cluster ehos was made
with an earlier definition`. Run `mix ehos.cluster down` once, then `up`, to make it again. This
deletes what the cluster holds
([#2886](https://github.com/EmpoweredHouse/eh-os/issues/2886)).
One created before D-62 keeps its CA in `ehos-system` until `mix ehos.cluster up` runs once, which
makes a new CA in cert-manager's namespace, removes the old one, and has the console's certificate
issued again: trust the new `_build/k3d/ca.crt` in place of the old.

### A private registry

The first client application's image is in a private package on `ghcr.io`. The cluster pulls it
with a credential you create once, in `ehos-system`, under the name `mix ehos.cluster deploy`
looks for; the next deploy mounts it into the operator as a file, which copies it into every
environment's namespace as `ehos-pull`
([D-55](adr/0055-operator-realises-environments-and-deployments.md)). Use a token that may read
packages and nothing else, such as a classic personal access token with `read:packages` only.

1. Replace `<your GitHub user>` in this command.
2. Paste the command. If `GitHub token:` does not show, press Enter.
3. When `GitHub token:` shows, paste the token, then press Enter. The terminal does not show the
   token.

```bash
(unset v; set +ax; printf 'GitHub token: ' && IFS= read -rs v && echo && [ -n "$v" ] &&
  printf '%s:%s' '<your GitHub user>' "$v" | base64 | tr -d '\n' |
  sed 's/.*/{"auths":{"ghcr.io":{"auth":"&"}}}/' |
  kubectl --context k3d-ehos -n ehos-system create secret docker-registry ehos-pull-credential --from-file=.dockerconfigjson=/dev/stdin)
```

`kubectl` then prints `secret/ehos-pull-credential created`. If `kubectl` prints nothing, the token was
empty: run the command again. The shell does not keep the token in its history. `kubectl` reads it
from standard input, so other users of the computer do not see it in the list of processes.

Then run `mix ehos.cluster deploy`. Deleting the Secret and deploying again takes the credential
out of every environment. A cluster made with `up --from-release` has it already.

Every `helm` and `kubectl` command it runs names the context `k3d-ehos`, so it never acts on
another cluster, whatever the current context is.

The cluster tests (`test/cluster`, tagged `:cluster`, excluded from `mix test`) check what only a
real API server can: that the governance plane's service account is refused pods, secrets,
network policies, namespaces and EHOS objects outside `ehos-system` (real requests made as that
account with `--dry-run=server`), that the operator opens no port and owns status, that the
console answers through the ingress while health endpoints do not, and that its certificate
verifies against the cluster's CA from this machine and from a pod in another namespace, and not
without it. They call `https://127.0.0.1` with the server name `ehos.localhost`, so they do not
depend on how this machine resolves `*.localhost`.

Each cluster test module carries one tier tag. `:cluster` is the core that a pull request waits
for. `:cluster_load`, `:cluster_failover` and `:cluster_full` run in CI's full run, each night and
before a release, as does `:public_certificates`. Run a tier with `mix test --only <tag>`. A module
that stops a part of EHOS, such as `test/cluster/governance_stopped_test.exs`, is
`:cluster_failover`, unless the threat model cites it as a guard's proof: such a module stays in the
core, as `test/cluster/keeper_test.exs` does.

`mix ehos.cluster ledger` builds and deploys `ledger`, a minimal application on `ehos_contract` in
`test/apps/ledger`.

### A database outside the installation

`mix ehos.cluster outside-database` lets you try a database outside the installation on this
machine, without an account on a cloud. Run it once the cluster runs EHOS. It:

1. starts PostgreSQL 16 in the Docker container `ehos-outside-database`, on the network of the
   cluster, at an address in the last /28 of that network, which holds no node;
2. makes a CA of its own, a certificate for `db.outside.test`, and a rule that gives pods that
   name;
3. prepares the server with the statements of `ehosctl resources prepare-sql`: the managing role
   `ehos_manager`, the database `apps`, and the role `dba`, which is the `administratorRole`;
4. writes the Secret `ehos-data/outside-manager`, upgrades the release with the entry `outside`,
   waits until the check passes, and sets the class of `outside` to non-production.

You can then bind an environment to `outside` and deploy to it. `mix ehos.cluster deploy` keeps the
entry, and `mix ehos.cluster down` deletes the container with the cluster. The passwords and the CA
are in `_build/k3d/outside-database/`, on this machine alone. To run psql on the server as its
superuser: `docker exec -it ehos-outside-database psql -U postgres -d apps`.

The server can hold more than one database of EHOS: `PUBLIC` connects to none, and the roles of each
database connect to that database alone. A server that this command started before it gave the
managing role the right to grant `CONNECT` fails the check's `grantConnect` and `publicConnect`
lines. The command does not start a second server while one runs, so delete the old one first:
`docker rm -f ehos-outside-database`, then run the command again.

`test/cluster/external_resource_test.exs` starts servers of its own, which stand for four cases of
the check, and does not use this one.

Stage 5's first deployment (`test/cluster/first_deployment_test.exs`) deploys the first client
application, [`ehos-ledger`](https://github.com/EmpoweredHouse/ehos-ledger), from the image its own
CI pushed to `ghcr.io`, pinned by digest, so it needs the pull credential above. Through the
functions the console calls, in the governance pod, it classifies the chart's instance `shared` to
serve production, unless it already does, creates the environment `production` with `shared` as
its default database, deploys the image there with its `ehos.manifest/v2`, and issues a clerk and an
auditor a credential each. Then it calls the application at `https://ledger.production.ehos.localhost`
and reads its schema, `ehos_ledger_production`, in `shared`. The application stays deployed, and
the next run deploys it again, with two new people and their credentials, as Stage 4's test
invites its own: a cluster you keep gathers them, and `mix ehos.cluster down` takes them all. A
class is set once: on a cluster where `shared` serves non-production environments, the test stops
and says so.

Stage 7's closing test (`test/cluster/ehosctl_test.exs`) runs the released `ehosctl`, the binary a
developer installs, as two new people in terminals of their own: each signs in with `ehosctl login`
and their password, the test playing the browser over HTTP from the address an `xdg-open` of its
own is handed; one deploys `ehos-ledger` and records an entry in it; the other, an auditor of
ledger, is refused the same call by ledger, its record compared with the one the same call through
the API leaves, and refused the installation's reading, compared with the console's. It needs,
besides the pull credential:

- the `ehosctl` release, which the tests download from ehos-tools for this machine and check
  against `SHA256SUMS` and the SHA-256 `Ehos.Dev.Ehosctl` pins for it. It is kept in
  `_build/ehosctl/<version>`, which the server check shares, and run from there while its SHA-256
  is the pinned one. `mix ehos.ehosctl.fetch` puts it there ahead of the tests, as CI's Cluster job
  does; or
  `EHOSCTL_TEST_BINARY`, a binary of your own to run instead, such as one built in ehos-tools'
  `packages/ehosctl` with `MIX_ENV=prod BURRITO_TARGET=macos_arm64 mix release`;
- `ehos.localhost` and `ledger.production.ehos.localhost` resolving to `127.0.0.1` on this machine,
  since the binary connects to them by name.

Its sign-ins are kept in `_build/cluster-tests` while it runs, in files rather than your keychain,
and removed when it ends.

Stage 16's closing test (`test/cluster/landscape_test.exs`) deploys two copies of `ehos-ledger`
under names of their own, `orders` and `dispatch`, into the environment `landscape`, each with a
domain's graph document, by the same released `ehosctl` and with the same needs, and compares the
landscape EHOS's API and `ehosctl landscape` show a reader who sees both and one who sees one. The
environment and the two applications are kept and deployed again by the next run. One of its
deployments waits out its progress deadline, so it takes several minutes. The console's page of
the landscape, and that it raises no violation of the content security policy, are checked by hand
in a browser.

D-161's tests of `ehosctl`'s `--no-role-bindings` run the same released `ehosctl`, with the same
needs. A new developer registers a build of `ehos-ledger` that asks
to read the people, and makes previews of `ledger` from the environment template `role-entries`,
which holds a role entry for a new colleague and the standing people agreement.
`test/cluster/template_entries_test.exs`, in the core, makes one with
`deploy --create-env --no-role-bindings` and deploys to it again.
`test/cluster/template_entries_full_test.exs`, in the full run, makes one without the flag and one
with `env create --no-role-bindings`. The tests read in EHOS what each preview got, and remove each
one before they make the next. The template is kept, and the next run sets its
entries again.

CI's `Cluster` job runs on a pull request that is not a draft and that touches what Cluster installs
or runs, or has the label `cluster-full`. It never runs on a push to `main`
([D-74](adr/0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md),
[D-200](adr/0200-ci-runs-a-job-only-where-its-result-is-read-and-a-cluster-shard-repeats-less-of-its-setup.md)).
It runs `mix ehos.cluster up --from-release newest`, then
`mix test --only cluster --timeout 600000`, then `mix ehos.cluster down --yes`. Before them it
fetches EHOS's own dependencies and the ehosctl release. It checks out no other repository, and no
job of it gets a token of a GitHub App.

`--from-release` installs the newest EHOS release first, from GHCR by digest, and invites the
cluster tests' administrator into it; the build is then deployed over it, so every pull request runs
its migrations over the last release's data, and `test/cluster/upgrade_test.exs` checks that the
person is still there
([D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
The job's own token, with `contents: read` and `packages: read`, reads the release
(`EHOS_RELEASE_TOKEN`) and pulls it (`GHCR_USERNAME` and `GHCR_TOKEN`), and is written into the
cluster as `ehos-pull-credential` before the release is installed: in `ehos-system`, and in
`ehos-data`, where the keeper pulls the image of EHOS. That token may pull
`ehos-ledger`'s image and acme-dns's, ehos-tools' build of it, too, because each package grants
this repository's workflows read access
("Manage Actions access" in the package's settings on GitHub). GitHub Packages takes that token or
a classic personal one, not an installation token of a GitHub App.

To run it on your own machine, start from no cluster (`mix ehos.cluster down`). The release is read
with `EHOS_RELEASE_TOKEN`, else `GITHUB_TOKEN`, else `gh auth token`; `GHCR_TOKEN` is a classic token with `read:packages` alone, since it becomes the
pull credential every environment is given, and `up` writes it, so the Secret in "A private
registry" is not created by hand.

1. Replace `<your GitHub user>` in this command.
2. Paste the command. If `GitHub token:` does not show, press Enter.
3. When `GitHub token:` shows, paste the token, then press Enter. The terminal does not show the
   token, and the shell does not keep it in its history.

```bash
(unset v; set +ax; printf 'GitHub token: ' && IFS= read -rs v && echo && [ -n "$v" ] &&
  GHCR_USERNAME='<your GitHub user>' GHCR_TOKEN="$v" mix ehos.cluster up --from-release newest)
```

If the token is empty, the command stops and makes no cluster: run it again. When the cluster is
up, run the tests. The upgrade test runs with `EHOS_CLUSTER_FROM_RELEASE=1`,
and is skipped without it:

```bash
EHOS_CLUSTER_FROM_RELEASE=1 mix test --only cluster --timeout 600000
```

## A server outside the local cluster

The whole path, from an empty account to an application serving and how to look after it, is
[INSTALLING.md](INSTALLING.md); this section is what a developer of EHOS needs on top of it.

An installation on a server is made by its installation administrator with `ehosctl`, from
ehos-tools, not from this checkout: `ehosctl server up`, `tunnel`, `status` and `down` for the
server, `ehosctl install` and `upgrade` for EHOS, by version, from a release
([D-92](adr/0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)).
The server is described in OpenTofu under `deploy/tofu/`
([D-77](adr/0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md))
and the chart under `deploy/charts/ehos`, and both reach a server only through a release, which
publishes the chart by digest and the modules as an archive with its SHA-256. The code that runs
them is the package `ehos_platform` in ehos-tools, which `mix ehos.cluster` runs too, so the
Cluster job tests it on every pull request.

What this means for a change:

- **A change to the chart, the modules or the image** reaches a server with the next release of
  EHOS. Before that, the Cluster job installs it on k3d, over the newest release.
- **A change to `ehos_platform`** is made in ehos-tools. `EHOS_PLATFORM_PATH=<an ehos-tools
  checkout>` points this repository at it for `mix ehos.cluster` and the tests, and the pin in
  `tools/ehos_dev/mix.exs` moves once the package is released. To try it on a server, build `ehosctl` from that
  checkout ([its README](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehosctl#building-the-binary), "Building the binary").
- **The server check** (`mix ehos.server.check`, [INSTALLING.md](INSTALLING.md#the-server-check-in-ci))
  runs the `ehosctl` release this repository pins (`Ehos.Dev.Ehosctl`) against a released EHOS
  ([D-95](adr/0095-the-server-check-installs-a-release-of-ehos-with-the-released-ehosctl-not-a-commit-s-build.md)).
  Moving it to a new `ehosctl` is moving that pin, with the SHA-256s from the release's
  `SHA256SUMS`; Stage 7's closing test then runs the same release.

Two things about such an installation a developer should know, which INSTALLING.md says for its
installation administrator:

- **sslip.io is for a trial only.** The console answers at `https://ehos.<a-b-c-d>.sslip.io`, and
  sslip.io is a third party whose answers are not signed: whoever answers for it, or forges its
  answers on your network, can send these names elsewhere and get a public certificate for them,
  which a browser trusts as it trusts the installation's. Pods are not affected (CoreDNS answers
  them) nor is `kubectl` (it goes through the tunnel). An entry in your own `/etc/hosts` for the
  console's name takes sslip.io out of your path; a client's installation uses the client's
  domain.
- **The pull credential reads more than EHOS.** `GHCR_TOKEN`, a classic token with
  `read:packages` alone (#218), is written to the Secret `ehos-pull-credential`, and the operator
  copies it into every environment's namespace (D-55). A classic token reads every package its
  user can see, not only EHOS's: whoever may read Secrets in an environment may pull them all. A
  machine user that sees only EHOS's packages narrows it.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `mix setup` stops at the doctor | It says which tool or version is wrong; `asdf install` fixes versions |
| `mix ehos.cluster up --from-release` says it needs a token for EHOS's release | The task reads the release with a token. Set `EHOS_RELEASE_TOKEN` to a fine-grained token with read-only access to public repositories, or sign in with `gh auth login`, then run it again |
| `Port 443 is in use` or `Port 5111 is in use`, or k3d says `address already in use` | Something else listens there: stop it. If the message says that k3d could not remove what it made, run `mix ehos.cluster down` first. Neither port can be changed: pods reach EHOS on 443, and the URL must be the same in both places (D-45). Right after `down`, 5111 can stay taken for a few seconds |
| The browser warns about the certificate | Expected: see [The certificate](#the-certificate) |
| `helm` says "No version is set for command helm" | asdf's shim resolves versions from `.tool-versions`; run commands from the repository root |
| `helm unittest` is unknown | Run `mix ehos.chart.setup` |
| `helm install` times out waiting | `mix ehos.cluster status`, then `kubectl --context k3d-ehos -n ehos-system describe pod <pod>` |
| The governance pod stays in `Init` | Its `migrate` init container waits up to three minutes for the database, logging why, then fails and is restarted by the kubelet; `kubectl --context k3d-ehos -n ehos-system logs <pod> -c migrate` shows the reason |
| `ehos.localhost` does not resolve | Browsers and curl resolve `*.localhost` to this machine; other tools may not. Use `https://127.0.0.1` with `ehos.localhost` as the server name, for example `curl --cacert _build/k3d/ca.crt --connect-to ehos.localhost:443:127.0.0.1:443 https://ehos.localhost` |
| The cluster's login page asks you to sign in again, and its link answers "This installation does not send email" | The local cluster has no SMTP, and an application's sign-in asks again past twelve hours (D-66). The People page does not invite someone who has joined; the release command does, and prints a link that signs you in once: `kubectl --context k3d-ehos -n ehos-system exec deployment/ehos-governance -c governance -- bin/ehos eval 'Ehos.Release.invite("you@example.com")'` |
| Anything else | `mix ehos.cluster down`, then `mix ehos.cluster up` |

## Known traps

Found while building Stages 3 and 4, each once at least.

- **Helm values added after a release.** A value added after 0.1.0 is missing under
  `helm upgrade --reuse-values`. A missing value means the safe default, never `false`
  ([D-30](adr/0030-distribution-chart-waits-and-encrypts.md)).
- **Right after a deploy.** Traefik lags a rollout or an Ingress change by a few seconds, so a
  cluster test run at once can see a 502 or Traefik's own 404. `kubectl exec
  deployment/ehos-governance` right after `mix ehos.cluster deploy` can reach the old pod as it is
  killed (exit 137). Run the cluster suite once the old ReplicaSet's pod is gone.
- **Release commands.** The release does not start distribution, so `bin/ehos rpc` fails;
  `bin/ehos eval` reads `config/runtime.exs` as the server does. One that needs the database wraps
  itself in `Ecto.Migrator.with_repo(Ehos.Repo, fn _ -> … end)`, as `Ehos.Release` does.
  That starts the repository alone. A command that reads a secret of a second factor also needs the
  vault that holds the key, or the query raises: `Ehos.Release.check_second_factor_key/0` starts it.
- **A migration edited on a branch.** A cluster that already ran it keeps the old one: roll it back
  there first with `Ehos.Release.rollback/2`, then deploy. The governance container runs as
  `ehos_app`, which cannot roll back, so give that one command the owner's URL from the Secret
  `ehos-governance-db-app` (key `uri`) as `DATABASE_URL`
  ([D-39](adr/0039-audit-record-of-platform-decisions.md)).
- **Audit rows in tests.** A test that commits outside the sandbox cannot delete its audit rows,
  because the trigger refuses. Clean up as the tests' superuser inside a transaction with
  `SET LOCAL session_replication_role = replica`, as `disable_administrators_test.exs` does.
- **Git over SSH.** When the SSH agent has no key, `git fetch` and `git push` fail. HTTPS with `gh`'s
  credentials works: `git -c credential.helper='!gh auth git-credential' push
  https://github.com/EmpoweredHouse/eh-os.git BRANCH`.
- **Signing keys.** A key file the chart mounts is `-r--r-----` for the image's group. Outside the
  repository asdf has no kubectl version: run the chart README's rotation with
  `ASDF_KUBECTL_VERSION=1.37.1`.
- **Privileged ports in CI.** An unprivileged user cannot listen on a port below 1024 on Linux (CI's
  runner), while Docker's daemon binds it. `EhosPlatform.K3d.Ports.free?/2` asks by connecting. A
  cluster test that passes on macOS can still fail there.
- **Docker's credential helper.** With `credsStore: desktop` (the macOS Keychain) not answering,
  `docker build` waits forever with no output. When the base image is already local, run
  `mix ehos.cluster deploy` with `DOCKER_CONFIG` pointing at a scratch directory holding `{}` and a
  symlink `cli-plugins` to `~/.docker/cli-plugins`, without touching `~/.docker`.
- **`ledger`'s dependencies.** `test/apps/ledger` has its own `mix.lock`, pinned to one commit of
  `ehos_contract`. To move it, change `@ehos_contract` in its `mix.exs`, then run
  `mix deps.update ehos_contract ehos_contract_auth` there. A
  version of the engine that no migration reaches from the database's own, such as the move from
  before its 0.3.0, stops ledger's migration: delete the CloudNativePG cluster `ledger-db` in
  `ledger-staging`, and run `mix ehos.cluster ledger` again.
- **The people client's dependencies.** `test/apps/people_client`, which
  `test/cluster/people_client_test.exs` runs, has its own `mix.lock` too, pinned to a release of
  `ehos_contract_auth`. To move it, do the same there.
- **The closing test scales EHOS to zero.** It is `async: false` and runs after the async cluster
  tests. If it is interrupted, scale it back:
  `kubectl --context k3d-ehos -n ehos-system scale deployment/ehos-governance --replicas=1`.
- **Paths with commas.** `kubectl -f` splits a path on commas, and ExUnit's `tmp_dir` puts the
  test's name, commas included, into the path. Write manifests a cluster test applies elsewhere.
- **`*.localhost` in pods.** curl resolves `*.localhost` to loopback itself (RFC 6761) and never
  asks DNS. A pod that must prove what `ehos.localhost` resolves to uses `getent hosts`, then curl
  with `--connect-to`.
- **A chart object changed with `kubectl`.** Helm applies the chart server-side, so a field
  changed with `kubectl patch` or `kubectl edit` belongs to kubectl afterwards, and the next
  `mix ehos.cluster deploy` fails with "conflict with \"kubectl-patch\"". Put the chart's value
  back with the same command, then deploy. After `kubectl replace` kubectl owns the fields the API
  server defaulted as well, which the chart never sets: delete the object, and the deploy makes it
  again. Never delete a CRD, which deletes every object of its kind: render it with `helm template
  --show-only templates/crds.yaml` and apply it with `kubectl apply --server-side
  --force-conflicts --field-manager=helm`, which gives its fields back to Helm.
- **Roles in the shared PostgreSQL.** Every checkout's development and test databases are on the
  one compose PostgreSQL, as the role `ehos`. A role's settings (`ALTER ROLE … SET`) hold in every
  database: a test that changes `ehos`'s `search_path` breaks every other session's queries. A
  test that needs a role makes its own, logs in as it, and drops it.
