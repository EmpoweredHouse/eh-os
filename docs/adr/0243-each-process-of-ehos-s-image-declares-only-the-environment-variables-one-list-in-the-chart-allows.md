---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: []
---

# D-243 · Each process of EHOS's image declares only the environment variables one list in the chart allows, and every check of the image, the chart, the operator and the release's scripts fails on any other

## In short

EHOS must not run code from a file that its own user can write. Some variables make a program do
that. For example, a search path that starts in a writable folder makes the start script run a
program from there. Today the checks refuse such variables by name, one at a time. Each new
dangerous name stays open until someone adds it in seven places. After this decision, one list
names the variables that EHOS's image, its pods, its Jobs and its start scripts may set. Every
check fails on a variable that is not on the list. A new name is refused until a person adds it
to the list in a reviewed change.

## Context and problem statement

[D-224](0224-ehos-s-release-loads-a-module-the-first-time-it-is-called-so-each-role-holds-only-the-code-it-runs.md)
makes the release load a module the first time it is called. Its guard is that nothing EHOS's
user (65534) can write is ever read as code: the working directory is `/app`, which root owns, `/`
and `/app` are not writable, each pod's root filesystem is read-only, and no variable may add to
the code path. For variables, seven places hold that guard today, six of them with their own copy
of a list of refused names (`ERL_*`, `ELIXIR_ERL_OPTIONS`, `RELEASE_*`, `LD_*`, `HOME`,
`XDG_CONFIG_HOME`): CI's Image job, `test/dockerfile_test.exs`, the chart's
`image_code_path_test.yaml` and `upgrade_check_test.yaml`, and the operator's `binding_test.exs`
and `provision_job_test.exs`. The seventh, `resource_check_job_test.exs`, compares the
resource-check Job's whole `env`. The operator's admission policy also holds exact sets of
variables for the data Jobs and the bus proxy (`dataJobVariables` and the bus proxy's rule in
`operator-admission.yaml`).

The reviews of [#2542](https://github.com/EmpoweredHouse/eh-os/issues/2542) found more names of the
same kind that none of the deny lists refuses
([#2555](https://github.com/EmpoweredHouse/eh-os/issues/2555)):

- `PATH`: the release's script runs `dirname`, `cut`, `sed` and `cat` through it before the VM
  starts, and the egress proxy runs `openssl` and `squid` through `sh`.
- `OPENSSL_CONF`, `OPENSSL_MODULES`, `OPENSSL_ENGINES`: a configuration of OpenSSL can name a
  library that the crypto NIF, or the egress proxy's `openssl`, loads.
- `GCONV_PATH`: glibc loads a conversion module from it.

Others of the kind exist in what the image links (`LTDL_LIBRARY_PATH` for Squid's libltdl,
`KRB5_*`, `LOCPATH`). A deny list is right only as long as someone has thought of every such name
in every program the image runs, and the six copies drift. Beside them, `rel/env.sh.eex` is checked
as text against the same deny list, so `[ "$1" = start ] && export GCONV_PATH=/tmp/x` passes;
`rel/overlays/bin/server`, the image's `CMD`, is read by no test; and nothing reads the
environment a started release has.

## Decision drivers

- A name nobody thought of fails a check, rather than passing until someone does.
- One list, so a change to it is one change, and the places that read it cannot drift.
- The checks keep failing before an image is built where they do today (the text test, the chart's
  tests, the operator's tests), and CI keeps checking the built image.
- Adding a variable EHOS really needs costs one reviewed line, not a change in seven files.
- No change to how the release starts in production.

## Considered options

1. **An allow list of declared names, in one file in the chart, read or held by every check**,
   each check keeping its own scope: the image, a pod or Job of the image, the release's scripts,
   the started release.
2. **The deny list, extended**: add `PATH`, `OPENSSL_*` and `GCONV_PATH` to the six copies.
3. **An admission rule for every pod of EHOS's image**: a ValidatingAdmissionPolicy, as the data
   Jobs and the bus proxy have, refuses a pod or a workload of the image whose `env` holds a name
   not on the list.
4. **The release starts with an empty environment**: the image's entry point runs the release
   under `env -i`, passing on only the allowed names.
5. **An allow list of exact names only**, with no prefix.

## Decision outcome

Chosen option: **"An allow list of declared names, in one file in the chart"**, because it closes
the class in every check that exists, without a change to how EHOS starts, and keeps the checks
where they fail today. The file sits in the chart so that option 3 can later render its rule from
the same file.

### The list

The file is `deploy/charts/ehos/image-environment.json`. It holds:

- **`image`**: each variable the image sets, with its exact value: `LANG`, `LANGUAGE`, `LC_ALL`,
  `MIX_ENV`, `PATH` (Debian's default, which names no directory a user can write) and `EHOS_COMMIT`
  (any value).
- **`pod`**: the names a container of EHOS's image may declare in its `env`, in a pod of the chart
  or a Job or pod of the operator: one prefix, `EHOS_`, and exact names. The exact names are the
  ones the chart and the operator set today, taken from their code: the database's
  (`DATABASE_URL`, `DATABASE_PASSWORD`, `DATABASE_CA_CERT_FILE`, `DATABASE_TLS`, `POOL_SIZE`), the
  endpoint's (`PHX_HOST`, `PHX_URL_PORT`, `PHX_URL_SCHEME`, `PORT`, `HEALTH_PORT`,
  `SECRET_KEY_BASE`, `SIGNING_KEYS_DIR`), mail's (`SMTP_HOST`, `SMTP_PORT`, `SMTP_TLS`,
  `SMTP_USERNAME`, `SMTP_PASSWORD`, `MAIL_FROM`), the GitHub App's (`GITHUB_APP_CLIENT_ID`,
  `GITHUB_APP_CLIENT_SECRET`), the operator's (`BONNY_POD_NAME`, `BONNY_POD_NAMESPACE`, `POD_NAME`)
  and the data Jobs' (`PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`, `PGSSLROOTCERT`).
  The implementation takes the final set from the code, as the static test below holds it. A
  prefix is written as a name ending in `*`, and each reader turns it into a match on the start of
  a name.
- **`release`**: the exact names the release's scripts set, each with the value it must have or a
  directory it must be under: `RELEASE_*` from Elixir's script (`RELEASE_ROOT`, `RELEASE_VM_ARGS`,
  `RELEASE_REMOTE_VM_ARGS` and `RELEASE_SYS_CONFIG` under `/app` or `/tmp`, `RELEASE_BOOT_SCRIPT`
  equal to `start`, …), `ROOTDIR`, `BINDIR`, `EMU` and `PROGNAME` from the VM's, the four
  `rel/env.sh.eex` sets, `PHX_SERVER` from `bin/server`, `ERL_CRASH_DUMP_BYTES` (`0`) from
  `bin/migrate`, and `HOSTNAME` and `HOME` (`/nonexistent`, the home of user 65534, which does not
  exist), which Docker gives a container.

The egress proxies, which run the image as Squid, declare no `env` and no `envFrom`; the rule for
them is that, not the `pod` list.

One `pod` list serves every pod and Job, not a list for each role. The names on it name data, not
code: EHOS evaluates no variable's value as code (no `Code.eval*`, `:code.add_path` or `load_nif`
on one), so the extra reach of a union is a name that one role does not read.

### The checks

A name not on its list fails its check, which names the name and the list.

1. **CI's Image job** compares the built image's `Config.Env` with `image`, names and values. It
   runs `bin/ehos eval` in the image and fails on a name that is in neither `image`, `release` nor
   the variables CI itself passes, or on a `release` name with another value.
2. **`test/dockerfile_test.exs`** fails on an `ENV` of the final stage that is not in `image`, and
   on any variable that `rel/env.sh.eex` or `rel/overlays/bin/*` names and `release` does not. The
   deny list leaves it.
3. **A static test in `test/`** reads every literal `env` name in the chart's templates of EHOS's
   image and in the operator's builders of its pods and Jobs, and the names of the admission
   policy's lists. Each must be on `pod`, and each exact name on `pod` must be set somewhere. It
   reads the templates, not a render, so a name behind a value no test suite sets is seen.
4. **The chart's tests** (`image_code_path_test.yaml`, `upgrade_check_test.yaml`) fail on a rendered
   `env` name outside a pattern built from `pod`, for each role, the upgrade check and the chart's
   egress proxy, and on a pod of the image without `enableServiceLinks: false`. helm-unittest
   reads no file, so a test in `test/` fails when their pattern differs from the one built from
   the file.
5. **The operator's tests** of the binding's Jobs, the provision Job, the bus proxy and the egress
   proxy fail on an `env` name outside `pod` and on a pod without `enableServiceLinks: false`. The
   resource-check Job keeps its exact `env`.

### Service links

Each pod of EHOS's image sets `enableServiceLinks: false`. Today the governance plane, the
operator, the upgrade check, the chart's egress proxy and the binding's Jobs leave it on: their
pods get a variable for each Service in their namespace, such as `EHOS_GOVERNANCE_SERVICE_HOST`,
inside the `EHOS_` prefix, or `HEALTH_PORT=tcp://…` from a Service named `health` in an
application's namespace, which `config/runtime.exs` would read as a port. No such name can load
code, since each ends in a fixed suffix, but it can break a role and it enters a prefix the list
trusts. Kubernetes still gives every pod `KUBERNETES_SERVICE_HOST` and `KUBERNETES_SERVICE_PORT`,
which the operator reads to reach the API server.

`RELEASE_TMP=/tmp` stays: only code that already runs in the pod can win that race, and each pod's
`/tmp` is its own `emptyDir`.

### Consequences

- Good, because a name that loads code in a program nobody has studied yet fails, as every name
  EHOS does not already use does.
- Good, because the six deny lists become one file, the chart's pattern is held to it, and the
  start path (`rel/env.sh.eex`, `bin/server`) is held to an allow list too.
- Good, because the static test sees names that only some values render, which the rendered tests
  cannot.
- Bad, because the checks read the declared environment. A variable an installation administrator
  adds to a workload by hand, outside the chart, and the two `KUBERNETES_SERVICE_*` names are not
  checked. Option 3 would see the first; this decision leaves it for later, with the file already
  in the chart.
- Bad, because the static test reads literal names. A name the code builds from parts passes it,
  and is seen only by a rendered or operator test that sets it. The review of such code is the
  guard.
- Bad, because a new setting under a name without the `EHOS_` prefix needs a line in the file
  before its chart or operator change passes. The failure names the file.
- Bad, because an `EHOS_` variable is allowed without a look at what EHOS does with it: a setting
  of EHOS's own that names a directory to load code from would pass. No setting does that today.
  `.claude/review.md` gets an item that asks it of each new path-valued setting.
- Bad, because `bin/ehos eval` in CI sees the image and the scripts, not a pod. What a pod declares
  is held by the chart's and the operator's tests, not by the run-time check.
- Neutral: the admission policy's exact lists for the data Jobs and the bus proxy stay, stricter
  than `pod`; the static test holds their names to it.

### Confirmation

- CI's Image job fails when the image's environment differs from `image`, and when `bin/ehos eval`
  sees a name outside `image`, `release` and CI's own, or a `release` name with another value.
- `test/dockerfile_test.exs` fails on an `ENV` outside `image`, and on a name in `rel/env.sh.eex`
  or `rel/overlays/bin/*` outside `release`.
- The static test fails on a literal `env` name, in the chart's templates of the image or the
  operator's builders, outside `pod`, and on an exact name of `pod` that nothing sets.
- The chart's tests and the operator's tests fail on a rendered `env` name outside `pod`, on an
  egress proxy with any `env`, and on a pod of the image without `enableServiceLinks: false`.
- A test in `test/` fails when a chart test's pattern differs from the one built from the file.

## Pros and cons of the options

### An allow list of declared names, in one file in the chart

- Good, because it closes the class in every check: an unknown name fails.
- Good, because each check stays where it is, before a build or a deploy.
- Bad, because the chart's tests hold a copy of the `pod` pattern, held to the file by a test.
- Bad, because it sees declared names only.

### The deny list, extended

- Good, because it is the smallest change.
- Bad, because the next name of the same kind passes, as `PATH` did after `LD_*` was added.
- Bad, because the six copies stay six.

### An admission rule for every pod of EHOS's image

- Good, because it holds at run time, for whatever writes the workload, and changes nothing about
  how the release starts.
- Bad, because it is seen only by a cluster test, about an hour per run, where the other checks
  fail in seconds; it would come on top of them, not replace them.
- Bad, because the chart's own roles are written by Helm, with the installer's rights, and a
  policy that holds them must name each of them and the operator's workloads, in CEL the chart's
  tests cannot compile.
- Neutral: with the file in the chart, a later change can render this rule from it.

### The release starts with an empty environment

- Good, because it holds at run time, whatever a pod declares or a person adds.
- Bad, because it changes how every role and Job starts, and a name missed stops a role in
  production, not a check in CI: the operator needs `KUBERNETES_SERVICE_HOST` and its port, which
  no list in the repository names today.

### An allow list of exact names only

- Good, because nothing is allowed without being named.
- Bad, because each new `EHOS_` setting, which the operator adds often, needs a line in the file,
  and with service links off no program but EHOS writes or reads that prefix.

## More information

Decided under [#2555](https://github.com/EmpoweredHouse/eh-os/issues/2555), which follows
[#2542](https://github.com/EmpoweredHouse/eh-os/issues/2542) and its pull request
[#2556](https://github.com/EmpoweredHouse/eh-os/pull/2556). Red-teamed before acceptance; the report
is on #2555.

Revisit when a role gets a second container that shares the pod's `/tmp`, which makes
`RELEASE_TMP` a real path; when the image runs a program that reads a prefix of its own; or when an
installation lets people other than its administrator write workloads in `ehos-system`, which
makes option 3 worth its cost.
