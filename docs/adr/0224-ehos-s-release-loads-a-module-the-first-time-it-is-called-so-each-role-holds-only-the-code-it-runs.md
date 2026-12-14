---
status: accepted
date: 2026-12-13
decision-makers: [Emil]
consulted: []
---

# D-224 · EHOS's release loads a module the first time it is called, so each role holds only the code it runs

## Context and problem statement

One image runs every part of EHOS that is written in Elixir, each as a role chosen by `EHOS_ROLE`
([D-26](0026-one-image-two-roles.md)): the governance plane, the operator, the keeper, the gateway,
the relay, the MCP server and an application's bus proxy. A Mix release starts in `embedded` mode
unless told otherwise, and `rel/env.sh.eex` leaves `RELEASE_MODE` at that default. In `embedded`
mode the runtime loads every module of every application in the release before the first process
starts. So each role holds the code of all the others: the MCP server holds the console's LiveViews,
and the keeper holds the operator's controllers.

That code costs memory in every pod. In the Cluster job of #2281, `kubectl top` showed each of the
9 pods of EHOS's image at 230Mi to 245Mi at rest, whatever the role. At a limit of 256Mi, the
operator (#2280) and then the gateway (#2284) stopped with `OOMKilled` as they started, on real
installations. Each fix raised a limit to 512Mi. That passed the limits budget of
[D-142](0142-an-installation-needs-6-gb-of-memory-as-well-as-two-cpus-install-warns-below-either-and-a-chart-test-holds-ehos-s-requests-to-half-of-both.md)
further, and the requests stayed below what the pods use, so the kubelet evicts these pods first
under memory pressure (#952). The operator's memory at start also grows with the number of objects
it reconciles (#2282).

A measurement of the 0.39.0 image (below, "More information") shows that loading the modules no
role runs costs about 130MiB of each pod's anonymous memory: their code, and the literals, atoms and
tables that come with each loaded module. The question is whether the release should stop loading
them.

## Decision drivers

- Each role starts within its memory limit on the 6 GB server D-142 sizes for, with room for the
  memory its work adds.
- EHOS's requests and limits stay within D-142's budgets, or come back within them, without
  raising the floor.
- One image and one release stay, as D-26 decided: one build, one digest, one set of tests.
- A fault in the release shows before it reaches an installation, as it does now.

## Considered options

1. Keep `embedded` mode, and raise each role's request and limit to what it uses
2. Run the release in `interactive` mode for every role
3. Run it in `interactive` mode for every role but the governance plane
4. Build one release for each role, with only the code that role needs

## Decision outcome

Chosen option: **"Run the release in `interactive` mode for every role"**, because it takes about
130MiB of anonymous memory off every pod with one line, keeps one image and one release, and runs
the code the way the test suite and development already run it. No setting of `embedded` mode comes
near it (below, "More information").

`rel/env.sh.eex` exports `RELEASE_MODE=interactive`, unless the pod's environment sets
`RELEASE_MODE`, so that the two modes can be measured again on one image. The code server then loads
a module from the release's `lib/` the first time a process calls it, and keeps it loaded. Every
role's code is still in the image, compiled and checked by the same build. The governance plane,
the one role that calls native libraries (the password hash and the check of a mail's HTML), loads
them before it starts (`Ehos.Application.preflight/2`), so a library that does not load still stops
it at start.

### Consequences

- Good, because the MCP server's anonymous memory falls from 184MiB to 48MiB once started, and from
  375MiB to 248MiB under load. The operator's falls from 196MiB to 56MiB at start. The saving holds
  under load, because a role loads only about one module in six of the release.
- Good, because the requests can then match what each pod uses and still fit D-142's budget. That
  is a change of the chart, made after a measurement on a cluster (#952).
- Good, because `mix test`, `iex -S mix` and `mix phx.server` already run in `interactive` mode, so
  the test suite runs the code as the release will.
- Bad, because the first call to a module that is not loaded yet waits while the code server reads
  it from disk. A console page or an operator pass that is the first to need a module is slower
  once, after each start. Loading a module took 1.7ms on average at 0.5 CPU, so a page that is the
  first to need 100 modules is about 0.2 seconds slower. The first console page and the first
  gateway tunnel were not timed themselves. No probe stops a pod for a slow first call: a liveness
  probe calls a router its startup probe has already loaded, a readiness probe only takes the pod
  out of its Service, and the operator and the keeper have no probe. Apart from the readiness
  check's own bound of 800ms on its database query, no timeout on a role's own paths is shorter
  than 1 second.
- Bad, because `function_exported?/3` returns `false` for a module that is not loaded yet, where it
  returned `true` before. EHOS's own code does not call it, and the libraries checked that call it
  on EHOS's modules (attesto, phantom_mcp, Ecto) load the module first. The test suite does not show
  such a fault, because earlier tests load most modules in its one VM. The Cluster job, which starts
  each role fresh, can.
- Bad, because a native library that does not load would fail at its first call rather than at
  start. The governance plane loads its two before it starts, so it still fails at start; a role
  that comes to call a native library must load it in its own preflight. A module the release
  leaves out fails at its first call in either mode, since `embedded` mode loads only the modules
  each application lists.
- Bad, because the code server then looks for a module that is not loaded yet in the working
  directory and in `$ERL_LIBS` before the release's `lib/`. A file that someone writes there with a
  module's name would load in its place. That is safe while the working directory is one the role
  cannot write and no pod sets `workingDir` or `ERL_LIBS`. Each holds today. The roles and the
  migration run in `/app/bin` (`rel/overlays/bin/server`, `rel/overlays/bin/migrate`) and the other
  `eval` Jobs in `/app`. Root owns both, the image runs as user 65534 (`Dockerfile`), and each
  container of EHOS's image has a read-only root filesystem, in the chart and in each pod the
  operator writes. Tests hold the read-only filesystem of the governance plane, its migration, the
  operator, the keeper, the gateway, the relay and the bus proxy. No test holds yet the read-only
  filesystem of the MCP server, the upgrade check and the operator's binding, provision and check
  Jobs, nor that root owns `/app`, that no pod sets `ERL_LIBS`, or that no pod sets `workingDir`.
  The data Jobs' admission policy refuses a `workingDir`, but no test holds that either.
- Neutral: the image does not get smaller, and a role that comes to call more of the code holds
  more of it. The memory of a role is then what it runs, not what the release holds. A role that
  calls every module ends near what `embedded` mode holds, and never above it.
- Neutral: the bus proxy was not measured, nor the governance plane after more than a few console
  requests. The bus proxy keeps its request of 256Mi until the chart's requests are measured again
  (#952).

### Confirmation

- `test/ehos/release_test.exs` sources `rel/env.sh.eex` in a shell, and fails unless
  `RELEASE_MODE` is `interactive` when the environment does not set it, and `embedded` when it
  does.
- `test/cluster/release_mode_test.exs`, in the Cluster job's core, reads the command line of the
  BEAM in the governance plane's, the operator's and the keeper's pods, and fails unless it runs in
  `interactive` mode.
- `test/ehos/application_test.exs` fails unless the check of the native libraries loads each one
  and refuses a module that does not load. That the governance plane's preflight calls it, with
  both libraries, is held by review, not by a test.
- What must be written: a Cluster test that reads each role's memory with `kubectl top` once
  started, and fails if a pod of EHOS's image uses more than 160Mi at rest. Until it is written,
  `mix ehos.mcp.memory` measures the MCP server's image, and a person reads `kubectl top` on the
  local cluster before the chart's requests and limits change.

## Pros and cons of the options

### Keep `embedded` mode, and raise each role's request and limit to what it uses

- Good, because nothing changes in how the release starts.
- Bad, because no setting brings a role below about 180MiB of anonymous memory: a collection after
  start, no cache of memory segments, and fewer `malloc` arenas each took 11MiB at most.
- Bad, because the 9 pods of the chart's defaults at 256Mi each, with the requests of the rest of
  the installation, ask for about 3.7GiB, over D-142's budget of 3 GiB. With one gateway, one relay
  and one MCP server they ask for about 2.95GiB, with no room left for one bus proxy (256Mi each).
- Bad, because each new role adds about 250Mi, most of it for modules the role never calls.

### Run the release in `interactive` mode for every role

- Good, because one setting takes about 130MiB of anonymous memory off every pod.
- Good, because the code runs as the test suite runs it.
- Bad, because the first call to each module is slower, and a native library that a role does not
  load at start fails at its first call.

### Run it in `interactive` mode for every role but the governance plane

- Good, because the console's first page after a start is not slower.
- Bad, because the governance plane keeps about 130MiB for modules it does not run, and it is the
  pod with the largest request.
- Bad, because the mode then depends on the role, so `rel/env.sh.eex` reads `EHOS_ROLE` and the two
  modes must both be tested. The console's first page after a start was not measured as slow enough
  to pay for that.

### Build one release for each role, with only the code that role needs

- Good, because each image holds only its role's code, and starts in `embedded` mode.
- Bad, because all of EHOS is one OTP application, `:ehos`. A release for each role saves nothing
  until that application is split into one for each role, with the boundaries between them that
  D-26 chose not to draw.
- Bad, because it gives 7 images to build, sign, scan and pin, against D-26's one.

## More information

No issue holds this decision; it follows from #2280, #2284, #2282 and #952.

The measurement, on the 0.39.0 image (arm64) in Docker, with 2 schedulers, 0.5 CPU and no network,
the same image started once in each mode. "Anonymous" is the `anon` line of the container's
cgroup `memory.stat`, which is most of what a pod's limit counts. The MCP server's states are those
of `mix ehos.mcp.memory` (#2212):

| Role and state | `embedded` | `interactive` |
| --- | --- | --- |
| MCP server, peak at start | 196MiB | 53MiB |
| MCP server, once started | 184MiB | 48MiB |
| MCP server, 1000 views and 5000 credentials cached | 247MiB | 117MiB |
| MCP server, 8 large requests at once | 375MiB | 248MiB |
| MCP server, modules loaded once started / under load | 3274 / 3274 | 467 / 528 |
| MCP server, the BEAM's code memory | 68MiB | 13MiB |
| Operator, peak at start, before it stops for want of a cluster | 196MiB | 56MiB |

The roles were then measured on the local k3d cluster (`mix ehos.cluster`), with an application
deployed: first on the image it already ran, then on this branch's image. Each pod was restarted,
and read 1 to 5 minutes later. The numbers are the container's cgroup `memory.current` and
`memory.peak`, in MiB:

| Pod | `embedded`, now / peak | `interactive`, now / peak |
| --- | --- | --- |
| Governance plane (`interactive`: after 4 requests to the console) | 244 / 247 | 114 / 114 |
| Operator | 232 / 241 | 82 / 84 |
| Operator, 150 seconds after one more restart | — | 86 / 94 |
| Gateway (2 pods) | 228–233 / 242–250 | 76–77 / 76–77 |
| Keeper | 231 / 240 | 76 / 76 |
| Relay (2 pods) | 232 / 242–251 | 74 / 76–77 |

No role's pod failed or restarted in `interactive` mode, and the operator's log showed no error.
A role's memory under work was measured for the MCP server only, above. After about 11 hours on the
same cluster, the `anon` line of each pod's `memory.stat` was 90MiB for the governance plane, 72MiB
for the operator, 70MiB to 71MiB for the gateway and 67MiB to 68MiB for the MCP server.

The MCP server was then started again on the 0.39.0 image in Docker, as above, with `embedded` mode
under settings that could give memory back, each read 30 seconds after start and after a garbage
collection of every process. "The BEAM's own" is `erlang:memory(total)`. In MiB:

| Mode and settings | Anonymous | Anonymous after the collection | The BEAM's own | Its code |
| --- | --- | --- | --- | --- |
| `embedded` | 188 | 183 | 137 | 68 |
| `embedded`, no cache of memory segments (`+MMmcs 0`) | 184 | 179 | 137 | 68 |
| `embedded`, `MALLOC_ARENA_MAX=2` and `MALLOC_TRIM_THRESHOLD_=65536` | 184 | 177 | 137 | 68 |
| `embedded`, both, with smaller carriers (`+MBsmbcs 64 +MHsmbcs 64`) | 182 | 178 | 137 | 68 |
| `interactive` | 49 | 47 | 50 | 14 |

About 50MiB of `embedded` mode's anonymous memory is outside what the BEAM counts as its own, and
no setting above reduced it. It may be the JIT's native code, which this image cannot run without.
In `interactive` mode, loading the 2774 modules the MCP server had not loaded took 4.7 seconds at
0.5 CPU, 1.7ms each.

Revisit this record if a role must answer its first request within a bound that a module's first
load breaks, or if `embedded` mode comes to cost less memory than it does now.
