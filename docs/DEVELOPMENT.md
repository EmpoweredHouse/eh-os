# Developing EHOS

How to run EHOS while working on it. What the code, tests and commits must look like is in
[CONTRIBUTING.md](../CONTRIBUTING.md); why the toolchain is what it is, in
[D-27](adr/0027-local-toolchain-and-cluster.md).

Every workflow is a Mix alias or a `mix ehos.*` task. There is no Makefile and no script to run.

## Once per machine

Install [Docker](https://docs.docker.com/get-started/get-docker/) (Docker Desktop, OrbStack or
Colima) and [asdf](https://asdf-vm.com/guide/getting-started.html), add the asdf plugins listed in
the [README](../README.md#getting-started), then:

```bash
asdf install
mix setup
```

`mix setup` checks the machine (`mix ehos.doctor`), installs the Helm plugin the chart tests need
(`mix ehos.chart.setup`), starts PostgreSQL from `docker-compose.yml` on port 5434, and prepares
the database and assets.

## The fast loop: Phoenix on this machine

For almost all work: the governance plane runs from source with live reload, against the compose
PostgreSQL.

```bash
docker compose up --detach --wait    # if it is not running
mix phx.server                       # http://localhost:4000
mix ehos.invite you@example.com      # an account, and a link that signs you in once (D-35);
                                     # the first person invited is administrator (D-37)
mix ehos.environment.create production --type production   # an environment to bind in
mix test                             # the suite, against the same PostgreSQL
mix precommit                        # format, then everything CI checks
```

In the Claude desktop app, the preview starts the same server from `.claude/launch.json`: it runs
`mix deps.get` first, so a new worktree needs no manual step, and gives each checkout its own
ports: a free one in `PORT` when 4000 is taken, and `HEALTH_PORT=0` so the probes' listener does
not collide on 4001. Every checkout shares the compose database, so a branch's migrations apply
to it for all of them; the page Phoenix shows for pending migrations runs them.

The operator can run the same way, against the local cluster below:

```bash
EHOS_ROLE=operator mix run --no-halt
```

## The cluster loop: EHOS as it runs in production

To see EHOS installed from its distribution chart, on the Kubernetes version it is built for:

```bash
mix ehos.cluster up        # create the cluster, install CloudNativePG, build and install EHOS
mix ehos.cluster deploy    # after a change: rebuild the image and upgrade the release
mix ehos.cluster status    # EHOS's pods
mix test --only cluster    # the cluster tests, against the running cluster
mix ehos.cluster down      # delete the cluster and everything in it
```

`up` takes a minute or two from nothing. When it finishes, EHOS answers on
[ehos.localhost:8080](http://ehos.localhost:8080).

What it does, in order:

1. Creates the k3d cluster described by `deploy/k3d/ehos.yaml`: one k3s server pinned to
   `rancher/k3s:v1.36.4-k3s1`, Traefik published on port 8080, and a registry on port 5111. It
   checks both ports are free first. An existing cluster is kept.
2. Installs the CloudNativePG operator, a prerequisite release
   ([D-30](adr/0030-distribution-chart-waits-and-encrypts.md)).
3. Builds the image from the working tree, pushes it to the cluster's registry, and reads its
   digest.
4. Packages the chart in `deploy/charts/ehos` and installs it into `ehos-system` with that digest,
   waiting until every pod is ready.

Every `helm` and `kubectl` command it runs names the context `k3d-ehos`, so it never acts on
another cluster, whatever the current context is.

The cluster tests (`test/cluster`, tagged `:cluster`, excluded from `mix test`) check what only a
real API server can: that the governance plane's service account is refused pods, secrets,
network policies, namespaces and EHOS objects outside `ehos-system` (real requests made as that
account with `--dry-run=server`), that the operator opens no port and owns status, and that the
console answers through the ingress while health endpoints do not.

CI's `Cluster` job runs the same `mix ehos.cluster up`, then `mix test --only cluster`, then
`mix ehos.cluster down`.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `mix setup` stops at the doctor | It says which tool or version is wrong; `asdf install` fixes versions |
| `Port 8080 is in use` or `Port 5111 is in use` | Something else listens there. Stop it, or change the port in `deploy/k3d/ehos.yaml` |
| `helm` says "No version is set for command helm" | asdf's shim resolves versions from `.tool-versions`; run commands from the repository root |
| `helm unittest` is unknown | Run `mix ehos.chart.setup` |
| `helm install` times out waiting | `mix ehos.cluster status`, then `kubectl --context k3d-ehos -n ehos-system describe pod <pod>` |
| The governance pod stays in `Init` | Its `migrate` init container waits up to three minutes for the database, logging why, then fails and is restarted by the kubelet; `kubectl --context k3d-ehos -n ehos-system logs <pod> -c migrate` shows the reason |
| `ehos.localhost` does not resolve | Browsers and curl resolve `*.localhost` to this machine; other tools may not. Use `http://127.0.0.1:8080` with a `Host: ehos.localhost` header |
| Anything else | `mix ehos.cluster down`, then `mix ehos.cluster up` |
