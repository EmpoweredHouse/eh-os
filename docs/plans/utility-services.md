# Utility services

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[Utility services milestone](https://github.com/EmpoweredHouse/eh-os/milestone/27). The plan runs
beside the stages, as the user decided on 13 November 2026. It builds
[D-175](../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
accepted that day.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | D-175 in [#1575](https://github.com/EmpoweredHouse/eh-os/pull/1575) and [#1577](https://github.com/EmpoweredHouse/eh-os/pull/1577) |
| 1 · `ehos.yaml/v8` says the kind and asks for services | ☑ | [#1578](https://github.com/EmpoweredHouse/eh-os/issues/1578), [#1588](https://github.com/EmpoweredHouse/eh-os/pull/1588) |
| 2 · A manifest that offers nothing registers a utility service | ☑ | [#1589](https://github.com/EmpoweredHouse/eh-os/issues/1589), [#1592](https://github.com/EmpoweredHouse/eh-os/pull/1592) |
| 3 · `ehosctl` makes and checks a utility service's repository | ☑ | [EmpoweredHouse/ehos-tools#917](https://github.com/EmpoweredHouse/ehos-tools/issues/917), [EmpoweredHouse/ehos-tools#921](https://github.com/EmpoweredHouse/ehos-tools/pull/921), [#922](https://github.com/EmpoweredHouse/ehos-tools/pull/922), [#926](https://github.com/EmpoweredHouse/ehos-tools/pull/926), [#928](https://github.com/EmpoweredHouse/ehos-tools/pull/928), [#930](https://github.com/EmpoweredHouse/ehos-tools/pull/930); in eh-os [#1605](https://github.com/EmpoweredHouse/eh-os/pull/1605), [#1618](https://github.com/EmpoweredHouse/eh-os/pull/1618) |
| 4 · A utility service is deployed and promoted | ☑ | [#1599](https://github.com/EmpoweredHouse/eh-os/issues/1599), [#1603](https://github.com/EmpoweredHouse/eh-os/pull/1603) |
| 5 · A service agreement, and the network holds to it | ☑ | [#1607](https://github.com/EmpoweredHouse/eh-os/issues/1607), [#1615](https://github.com/EmpoweredHouse/eh-os/pull/1615), [EmpoweredHouse/ehos-tools#927](https://github.com/EmpoweredHouse/ehos-tools/pull/927) |
| 6 · Hosts outside, shown and agreed by both sides | ☑ | [#1619](https://github.com/EmpoweredHouse/eh-os/issues/1619), [#1621](https://github.com/EmpoweredHouse/eh-os/pull/1621), [EmpoweredHouse/ehos-tools#934](https://github.com/EmpoweredHouse/ehos-tools/issues/934), [EmpoweredHouse/ehos-tools#943](https://github.com/EmpoweredHouse/ehos-tools/pull/943), [#944](https://github.com/EmpoweredHouse/ehos-tools/pull/944) |
| 7 · On a server: one converter, two applications | ☑ | [#1639](https://github.com/EmpoweredHouse/eh-os/issues/1639), on a server removed after the run; no pull request |

**Current:** steps 1 to 7 are done. EHOS deploys and promotes a utility service, and
a person who may deploy it in an environment gives a service agreement there: only the agreed
applications reach the service, and each gets its address in `EHOS_SERVICE_<NAME>_URL`. A
utility service reaches the hosts outside the installation that it names, through a proxy of its
own, and no other host. Where it names a host, a service agreement holds only once a person who
may approve the application's releases there agrees too, and a promotion that adds a host is
also its callers' decision. `ehosctl` makes, checks and registers a utility service's
repository, gives service agreements, shows a service's hosts and gives the application's side
([EmpoweredHouse/ehos-tools#917](https://github.com/EmpoweredHouse/ehos-tools/issues/917),
[EmpoweredHouse/ehos-tools#927](https://github.com/EmpoweredHouse/ehos-tools/pull/927),
[EmpoweredHouse/ehos-tools#934](https://github.com/EmpoweredHouse/ehos-tools/issues/934)). EHOS
0.29.0 carries steps 1 to 6, and eh-os-contract v0.14.3 carries `eh_os_contract_auth` 0.14.0,
which reads `ehos.yaml/v8` and writes `ehos.manifest/v9`. `ehosctl` 0.40.0 carries the track,
and its tag `v0.40.0` is the first version of the shared workflow. `ehosctl` 0.41.0 creates a new
application from `ehos_app` 0.35.0, pinned to eh-os-contract v0.14.3, so the application can name
the utility services it calls. On a new installation on Oracle Cloud, with these releases, a
converter with no Elixir served two agreed applications, and the network refused a third
([#1639](https://github.com/EmpoweredHouse/eh-os/issues/1639)). `ehosctl` 0.43.0 creates a new
application from `ehos_app` 0.36.0, whose first CI run passes
([EmpoweredHouse/ehos-tools#958](https://github.com/EmpoweredHouse/ehos-tools/issues/958)) and
whose guide says how to call a utility service
([EmpoweredHouse/ehos-tools#959](https://github.com/EmpoweredHouse/ehos-tools/issues/959)). The
track was done on 17 November 2026, and the architecture marks the kinds of workload as built.

**Next:** none. What the track opened and did not finish is on the milestone, as follow-ups.

Each step runs in a session of its own. The session that wrote this plan coordinates them: it
starts a step when the steps it depends on are merged, and it keeps this table.

## Context

EHOS deploys only applications that have a contract. A program with none, such as a converter that
makes a PDF from an invoice's XML, runs outside what EHOS deploys, and each application that needs
it runs a copy of its own. D-175 decides how EHOS deploys such a program once in an environment and
lets the applications there share it.

What is there to build on:

- **`ehos.yaml`**, at `v7`, with a schema for each version, a conversion from each version to the
  next, and a page and an API that check a file
  ([ehos-yaml.md](../ehos-yaml.md)). `eh_os_contract_auth` carries each schema
  ([D-111](../adr/0111-the-ehos-yaml-schema-is-served-by-each-installation-and-carried-by-eh-os-contract-auth-not-attached-to-a-release-or-copied-into-a-project.md)).
- **The application manifest**, at `v8`, which carries `ehos.yaml` and what the application offers.
  EHOS refuses one with no capability or no role ([manifest.md](../manifest.md)).
- **Builds, deployments and promotions**, which take a bundle that eh-os-contract writes and
  `ehosctl verify` asks for ([bundle.md](../bundle.md)).
- **Agreements that a runtime need waits for**: for the people directory
  ([D-81](../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md))
  and for mail
  ([D-140](../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)).
  A service agreement follows them.
- **The environment's network rules**, which the operator writes and admission holds for the peers
  a pod may reach
  ([D-136](../adr/0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)),
  and the application label on each pod.
- **Hosts outside**, through a proxy of the application's own
  ([D-135](../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  and the promotion's check of the applications that a promotion affects
  ([D-132](../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)).

## What crosses repositories

- **eh-os** holds the schema, the manifest's check, the deployment, the service agreement, the
  operator's rules and the console.
- **eh-os-contract** carries `ehos.yaml/v8` in `eh_os_contract_auth` and writes it into the
  manifest of an application that asks for a service. Its files name no record or issue of eh-os.
- **ehos-tools** holds `ehosctl`: the bundle of a utility service, its check, the variant of
  `ehosctl init`, the shared workflow, and a command for each route a person uses
  ([ehosctl.md](../ehosctl.md)).

A step that changes a format ends in eh-os first. The other two repositories follow from the
released format, as they did for mail.

## Steps

A step not yet started may be rewritten. Each one's issue is opened when it starts.

### 1 · `ehos.yaml/v8` says the kind and asks for services

eh-os, and eh-os-contract for the schema that `eh_os_contract_auth` carries. Depends on nothing.

- `priv/schemas/ehos.yaml/v8.json`: `kind`, either `application` or `service`, an application's
  when absent. `needs.services`, a list of utility services by name, each a DNS label and each once.
- For `kind: service`: `application` is required. `needs.database`, `needs.people`, `needs.mail`,
  `needs.services` and `sign_in` are refused, and so is an entry of `serves` that is public. The
  schema refuses them, and EHOS's own check does too, with a reason for each.
- `EhosYaml.V8` with `from_v7`. `services` is a runtime need, as `people` is.
- The page and the API that check a file say the kind and what is asked.
  `docs/ehos-yaml.md` regenerated, and a line in `CHANGELOG.md`.
- Done when a `v8` document of each kind is read, a `v7` one converts to an application that asks
  for no service, and each refused key of a utility service is refused with its reason.

### 2 · A manifest that offers nothing registers a utility service

eh-os. Depends on step 1.

- The next `ehos.manifest` version carries `ehos.yaml/v8`. EHOS accepts a manifest with no
  capability and no role only when its `ehos.yaml` says `kind: service`, and refuses one that says
  `kind: service` and offers a capability or a role, or names a contract.
- An application records its kind when its first manifest registers it. A later manifest of another
  kind under that name is refused. The kind is in what EHOS's API and the console say of an
  application.
- The console's pages and the API's answers that assume capabilities and roles take an application
  that has none.
- Done when a utility service is registered through the API and the console's form, each refusal
  above has a test, and an application's pages open for it.

### 3 · `ehosctl` makes and checks a utility service's repository

ehos-tools, under
[EmpoweredHouse/ehos-tools#917](https://github.com/EmpoweredHouse/ehos-tools/issues/917), which
holds its decisions. Depends on steps 1 and 2 for the two formats. It may run beside steps 4 and 5.

- `ehosctl verify` checks a repository with no Elixir project and writes its bundle: the manifest
  from `ehos.yaml`, and an OpenAPI file when the repository holds one.
- A variant of `ehosctl init` writes `ehos.yaml` and a pipeline that calls a shared, versioned
  workflow of ehos-tools.
- Done when a repository that holds a `Dockerfile` and no Elixir gets a valid `ehos.yaml` and a
  pipeline from one command, and EHOS registers a build from the bundle that `ehosctl verify` wrote.
- A trust cannot name a workflow that a repository calls from another repository
  ([#1574](https://github.com/EmpoweredHouse/eh-os/issues/1574)). The shared workflow runs under a
  trust that names no workflow until that is settled.

### 4 · A utility service is deployed and promoted

eh-os. Depends on step 2.

- A build of a utility service is registered, deployed to an ephemeral environment of its own, and
  promoted to a production environment, by the paths an application takes. The approver is
  D-105's.
- A bundle may carry one OpenAPI file of at most 1 MiB. EHOS keeps it with the build and gives it
  as a download.
- The operator marks a utility service's pods with a label that admission holds, and its rules let
  those pods open no connection to the other pods of the environment.
- Logs and traces are kept under the service's name.
- Until step 6, a deployment of a utility service that names a host outside is refused, so that
  no service has hosts before both sides can agree to them.
- Done when CI's Cluster job deploys a utility service from an image with no Elixir, promotes it,
  reads its log lines through EHOS, and shows that its pod reaches no other pod of its environment.

### 5 · A service agreement, and the network holds to it

eh-os, and ehos-tools for `ehosctl`. Depends on step 4.

- `Ehos.Services.Agreements`, after the people's and the mail's: given and withdrawn by a person
  who may deploy the utility service in that environment, keyed by ids, recorded, in force only
  while the deployment in force still asks.
- A deployment that names a service that is not in force in its production environment is refused
  before anything reaches the cluster. In an ephemeral environment of another application, the
  application is given no address.
- While a service agreement holds, the application is given `EHOS_SERVICE_<NAME>_URL`, and the
  operator writes the rule that admits that application's pods to the service's. The rule that
  lets an environment's pods reach each other no longer admits anyone to a utility service's pods.
- The console, the API and `ehosctl` give, show and withdraw a service agreement
  ([ehosctl.md](../ehosctl.md)).
- Done when CI's Cluster job shows that an application with no service agreement cannot open a
  connection to a utility service, one whose service agreement holds can, and it cannot open a new
  one once the service agreement is withdrawn.

### 6 · Hosts outside, shown and agreed by both sides

eh-os, and ehos-tools for `ehosctl`. Depends on step 5, and on
[#1577](https://github.com/EmpoweredHouse/eh-os/pull/1577).

- A utility service's `needs.egress` gets a proxy of its own, as an application's does, and step
  4's refusal of one goes.
- A service's hosts are shown to each person who gives or agrees to a service agreement, on each
  application that calls the service, and in the review of an application that starts to ask.
- A service agreement for a service that names a host holds only once a person who holds
  `ehos.release.approve` there for the application agrees too. That person may withdraw it.
- A promotion that adds a host, or a port of a host, keeps the hosts and the callers on its
  request. Its approval reads the callers again and needs `ehos.release.approve` for each. A passed
  approval is each caller's agreement.
- Done when each refusal of D-175's Confirmation has a test, and CI's Cluster job shows that a
  utility service reaches a host it names and no other host outside the installation.

### 7 · On a server: one converter, two applications

Depends on steps 3 to 6, and on a release of EHOS, `ehosctl` and `eh_os_contract_auth` that carries
them.

- A converter with no Elixir, made with `ehosctl init`, is deployed and promoted on an
  installation. Two applications ask for it, and each gets a service agreement.
- Done when both applications get a converted document, a third application with no service
  agreement is refused by the network, and the issue holds the commands and what they printed.

## Not in this plan

- A utility service in another application's ephemeral environment, so a pull request preview runs
  without the services it asks for. D-175 leaves it to a record of its own.
- How the landscape draws a utility service, its callers and its hosts
  ([#1576](https://github.com/EmpoweredHouse/eh-os/issues/1576)).
- A workload that runs to an end and stops, more than one pod, and a utility service with data of
  its own (D-175, "Not designed").
- A frontend over several applications, and an external system (D-19, D-22).
