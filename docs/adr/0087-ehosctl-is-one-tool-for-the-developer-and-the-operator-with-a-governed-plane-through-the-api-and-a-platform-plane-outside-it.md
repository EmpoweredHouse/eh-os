---
status: accepted
date: 2026-10-09
decision-makers: [Emil]
consulted: []
---

# D-87 · `ehosctl` is one tool for the developer and the operator, with a governed plane through EHOS's API and a platform plane outside it

*Amended by [D-268](0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md) (accepted, 29 December 2026, not built yet):* the
platform plane also has commands that need no account of a provider or a server, only this
computer's Docker: those of `ehosctl local`, except `local setup`, which is governed. A group can hold commands of
two planes, so the test of the planes looks at each command, not at the file that lists them.

*Amended by [D-170](0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md) (accepted, 16 November 2026, not built yet):* `ehosctl db connect` and `db tunnel` are for the instances EHOS runs. On a resource outside the installation they refuse, and name the provider's means.

*Amended by [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md) (accepted, 17 October 2026):* `ehosctl db connect` and `db tunnel` reach an application's database through a data session with a database role of the person's own that OpenBao makes and drops; `ehosctl tunnel` reaches a port the application serves through a port session, which has no database role. EHOS decides and records both.

*Amended by [D-109](0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md) (accepted, 16 October 2026):* where this record says "operator" for
a person, read "installation administrator"; "operator" names only EHOS's role.

Extends [D-79](0079-ehos-is-installed-into-any-cluster-from-a-workstation-by-the-code-that-installs-the-local-one.md):
the installation code it chose moves behind `ehosctl` in a later stage, and the Mix tasks that only
an operator runs go, rather than stay beside it.

## Context and problem statement

`ehosctl` exists in ehos-tools with one command, `init`, which creates an application and needs no
EHOS. Stage 7 ([ROADMAP.md](../ROADMAP.md#stage-7--ehosctl)) gives it `login`, `roles`, calling a
declared command and `verify`, through the same API and authorization as the console
([ARCHITECTURE.md §5.7](../architecture/platform/ehosctl-planes.md),
[D-12](../ADR.md#d-12)).

The people who would use it want more than that. Whoever runs an installation makes its server,
installs and upgrades EHOS, opens a tunnel to it and asks where it runs and what it uses. Today that
is `mix ehos.server` and `mix ehos.install` ([D-77](0077-the-server-under-an-installation-is-described-in-opentofu-and-k3s-is-installed-by-cloud-init.md),
D-79, [D-83](0083-a-server-on-aws-is-an-ec2-graviton-instance-and-on-gcp-a-compute-engine-instance-each-made-by-its-own-module.md)),
which need a checkout of eh-os and its toolchain; D-79 named `ehosctl` as where an installer for
people without the toolchain belongs. A developer also wants to reach an application's database or
port in an environment, which today only a kubeconfig can do.

These commands are not alike. Some act as a person EHOS knows and can refuse; others act with a
cloud account, an SSH key or a kubeconfig, which EHOS neither issues nor sees. Putting both in one
tool without saying which is which would let the second kind become a way around the first: a
database session opened with the operator's kubeconfig is one EHOS cannot refuse and the audit
record never shows.

## Decision drivers

1. **No surface has a private path** (D-12, [P-4](../TESTING.md#authority)): whatever reaches an
   application's data as a person reaches it through EHOS's decision, and is recorded.
2. **One way in from the terminal**, for whoever writes an application and whoever runs the
   installation, without a checkout of eh-os.
3. **EHOS can be repaired when it is down.** Making, reaching and reinstalling the server cannot
   depend on the governance plane answering.
4. **One installation path, tested** (D-79, driver 1): moving the entry point does not make a
   second copy of the installation code.

## Considered options

1. **One tool, two planes**: `ehosctl` carries both, and each command belongs to exactly one plane.
2. **`ehosctl` for developers only**: the operator keeps `mix ehos.*` in a checkout of eh-os.
3. **A second binary for operators**, beside `ehosctl`.
4. **One tool, one plane**: every command, the database and tunnels included, uses whatever cluster
   access the person has, a kubeconfig.

## Decision outcome

Chosen option: **"One tool, two planes"**, because it gives both groups one tool without a checkout
(driver 2), keeps the commands that must work without EHOS outside it (driver 3), and makes the
plane a property of each command that review can check, so data access cannot slip out of
governance (driver 1).

- **The governed plane** is every command that acts as a person. It holds only what `ehosctl login`
  obtained from EHOS, calls EHOS's API or an application's `/api` with a credential EHOS issued, and
  reaches exactly what the console would decide for that person: `login`, `logout`, `whoami`,
  `roles`, `apps`, `call`, `credential`, `people`, `deploy`, `installation`, the contacting half
  of `verify`, and in time every action of the console.
  - `installation` says where the installation runs and what it uses: its nodes with their capacity
    and current CPU and memory, and each environment's and application's usage against its quota,
    read by EHOS from the cluster's metrics API. It needs a platform capability, as the console's
    Environments and Resources do ([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)).
  - **Reaching an application's database or port (`db connect`, `tunnel`) is governed.** EHOS
    decides from the person's roles, issues a short-lived credential for that environment and
    records the session's start and end. It is a later stage with its own record; until then
    `ehosctl` offers no such command.
- **The platform plane** is every command that acts with an account EHOS does not issue: a cloud
  provider's, an SSH key, a kubeconfig. `server up|down|status|tunnel`, `install`, `doctor`. Each
  says so in its help. `server status` reports what the provider and the node say, the node's usage
  included, and works with EHOS stopped. None of these reads or writes an application's data, and
  none is offered as a way to.
- **One entry point per job, not two.** When `server` and `install` move into `ehosctl`,
  `mix ehos.server` and `mix ehos.install` are removed, and the server check CI starts by hand
  (D-85) drives the `ehosctl` binary instead, so CI tests the tool the operator runs. The local
  bootstrap tasks that write to the governance database directly (`mix ehos.invite`,
  `mix ehos.environment.create`, `mix ehos.resources.register`) are removed once the API and
  `ehosctl` cover what they do; the first administrator of an installation stays a server-side
  operation, since nobody can be authorized before them. The tasks for building EHOS itself
  (`mix ehos.cluster`, the checks, the generators, `mix ehos.review`) stay: they need the source,
  and nobody using EHOS runs them.
- **The installation code is not copied.** `mix ehos.cluster` installs into k3d with the code that
  installs a server (D-79), and keeps doing so: either the code is a library both `ehosctl` and
  `mix ehos.cluster` use, or `mix ehos.cluster` creates k3d and calls a pinned `ehosctl install`
  with the chart from the checkout. Which, and how `ehosctl` gets the chart and the OpenTofu modules
  of the EHOS version it installs, is decided with that stage.
- **Order.** Stage 7 builds the governed plane's first commands. The platform plane and governed
  data access are stages of their own in the roadmap.

### Consequences

- Good, because a person needs one tool, installed without Erlang, for everything they do from a
  terminal.
- Good, because the plane is visible in each command's help and in its code, so a command that
  reaches data with a kubeconfig is a review finding, not a design choice made quietly.
- Bad, because the operator still holds a kubeconfig, and with it raw access to every database on
  the server. Mitigation: that access is the platform's, as it is today, outside the product and
  not offered by it; narrowing it (a break-glass path with its own record) is revisited when a
  client's installation is run by someone other than us.
- Bad, because `ehosctl` grows dependencies of both kinds (an HTTP client and OAuth for one;
  `tofu`, `helm`, `kubectl`, `ssh` for the other). Mitigation: the second kind are external tools it
  calls, checked by `doctor`, as `init` calls `mise`; the governed plane needs none of them.
- Bad, because the installation code has to be extracted from eh-os before it can move. Accepted:
  D-79 already split it from creating k3d.
- Bad, because a contributor who changes how EHOS is installed may need a release of `ehosctl`
  before eh-os's CI tests it, if `mix ehos.cluster` calls the binary. Weighed with that stage's
  choice; the library avoids it at the cost of a package both repositories depend on.
- Neutral: `installation` and the console show the same numbers from the same function, so one is
  the other's test (P-4).

### Confirmation

- P-4 for the CLI and the API, as [TESTING.md](../TESTING.md) assigns to Stage 7: the same refused
  call through `ehosctl`, the API and the console leaves the same refusal and the same audit record
  (FM-21).
- A test in ehos-tools lists every command with its plane, and fails when a command is added without
  one, or when a governed command's code calls `kubectl`, `helm`, `tofu` or `ssh`.
- `installation` refused to a person without a platform capability, and recorded (D-82, FM-16's
  refusal pattern).

## Pros and cons of the options

### One tool, two planes

- Good, because it serves both groups without a checkout and keeps repair independent of EHOS.
- Bad, because the boundary between the planes is a rule the code must keep, not one a process
  boundary enforces.

### `ehosctl` for developers only

- Good, because `ehosctl` stays small and every command is governed.
- Bad, because running an installation keeps needing eh-os's source and toolchain, which D-79
  already counted as a cost, and a partner running an installation would need both.

### A second binary for operators

- Good, because the boundary is a process boundary.
- Bad, because the operator is often the developer: two tools to install, update and pin, with two
  configurations naming the same installation.
- Bad, because it does not stop the operator's tool from reaching data; only the rule in the first
  option's last bullet does that, in either shape.

### One tool, one plane

- Good, because it is the least to build: port-forwarding and a `psql` session are `kubectl`'s.
- Bad, because a person's access to data would follow whoever holds a kubeconfig rather than the
  roles bound in EHOS, with nothing recorded. It fails driver 1, which is why EHOS exists.

## More information

Decided under the Stage 7 plan, in conversation with the user, and accepted by them on 9 October
2026; the issue of Stage 7's first step cites it.

- The libraries `ehosctl` is built on (a command-line parser, terminal output, OAuth) are
  ehos-tools' decisions, recorded there as `T-xx`
  ([T-01](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0001-ehos-tools-keeps-its-own-decision-records.md)).
- How `ehosctl login` signs in, and how its token becomes an application's credential, is a record
  of its own in Stage 7.
- Revisit when a command does not fit either plane, or when someone other than us runs a client's
  installation.
