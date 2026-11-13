---
status: accepted
date: 2026-11-13
decision-makers: [Emil]
consulted: []
---

# D-175 · A utility service is an application with no contract, deployed to environments as any other, and another application reaches it only once the service's side agrees

*Extends [D-19](../ADR.md#d-19), and narrows it and [D-22](../ADR.md#d-22).*

## Context and problem statement

[D-19](../ADR.md#d-19) decided that EHOS deploys two kinds of workload: a business application,
which has a contract, and a utility service, which has none and may be written in any language. Only
the first is built. A deployment needs an application manifest that offers at least one capability
and one role, the contract library writes that manifest and refuses a project with no contracts
([bundle.md](../bundle.md)), and nothing in EHOS says what kind a workload is
([kinds of workload](../architecture/application/workload-kinds.md)).

A pilot application needs a converter that turns an invoice's XML into a PDF. The converter is an
existing program in Python, and it records no business fact. Today its image runs beside that one
application, outside what EHOS deploys. A second application that needs the same conversion would
run a second copy, configured again, and take the memory and CPU twice. This is what
[REQ-09](../REQUIREMENTS.md#req-09) asks for: an application connects to a shared service without
building that capability again.

Three things that D-19 left open stop a utility service from being built:

- With no contract there is no manifest, and builds, deployments, role bindings, secrets, logs and
  promotions all hang on an application and its manifest.
- Applications talk to each other only as a person, with that person's credential
  ([the system of applications](../architecture/system.md)). A converter has no person to decide
  for, and an image in any language cannot be required to check EHOS's credential.
- Inside one environment every workload reaches every other
  ([the network](../architecture/cross-cutting/network.md)), so nothing says which application may
  use a service.

## Decision drivers

- What is built for an application is used for a utility service, not built a second time, and
  keeps working as it does: the build, the deployment, the environment, the promotion, the role
  bindings, the secrets, the logs.
- An application gets a shared capability without a second copy of it in its environment.
- The company decides which application uses which service, and the decision is recorded.
- The image is any image that answers HTTP and a health check. Its repository needs no Elixir and
  links no library of EHOS.

## Considered options

1. A utility service is an application of another kind, deployed to environments as any other
2. A utility service that EHOS runs once for production environments and once for the others,
   apart from the environments
3. Each application carries the image as a second container of its own workload
4. The capability runs outside the installation, and applications name it in `needs.egress`

## Decision outcome

Chosen option: **"1. A utility service is an application of another kind, deployed to environments
as any other"**, because it adds a kind, a service agreement and a network rule, and changes nothing else
that an application passes through. The user chose it on 13 November 2026, after option 2 was read
against the code: an environment's type is one of two, held by the database's own constraints, and
about thirty modules decide by it.

**`ehos.yaml` says what the workload is.**

- A new version of the format adds `kind`, either `application` or `service`. A file without it is
  an application's, so no file that exists changes.
- A utility service gives `health`, as every `ehos.yaml` does, so EHOS never starts one that it
  cannot probe. It may give `serves`, `needs.compute` and `needs.secrets`.
- It may not give `needs.database`, `needs.people`, `needs.mail`, `needs.egress`,
  `needs.services` or `sign_in`, and no entry of `serves` may be public. The schema refuses these
  in an editor and in CI, without EHOS, and a deployment that gives one is refused. A service that
  keeps data, signs people in, calls another service or reaches a host outside the installation is
  a later record.
- It reaches no host outside the installation because every application that calls it would reach
  that host through it, with nothing of it in that application's own authority, and because what
  the callers send could leave that way. The cluster's DNS still answers it, as it answers every
  pod, so a service that is broken can send data out in the names it asks for
  ([G-1](../ADR.md#g-1)).
- It takes a request and gives an answer, and holds nothing between two requests.

**It has a manifest, which `ehosctl` writes from `ehos.yaml` alone.**

- A utility service's application manifest names it, carries its `ehos.yaml`, and offers no
  capability and no role. EHOS accepts a manifest that offers none only when its `ehos.yaml` says
  `kind: service`, and refuses one that says `kind: service` and offers a capability or a role, or
  names a contract.
- `ehosctl` writes it, with the bundle, from the file alone. The service's name is in the file's
  `application` key, which a project of several contract domains already uses to say which
  application its image is. A utility service has no contract to take a name from, so the key is
  required for it. The name is a DNS label, in the same space of names as applications.
  `ehosctl` is one binary, so the service's repository needs no Elixir. The console registers a
  utility service too, from the same file.
- The first manifest registers the service, as an application's does, and needs
  `ehos.application.register` at the whole platform. What EHOS recorded then decides: a later
  manifest of another kind under that name is refused, and a registered workload never changes its
  kind.
- A bundle may also carry a description of the service's API, as one OpenAPI file of at most
  1 MiB, named in the bundle's index as its other files are. EHOS keeps the file with the build as
  it came, and gives it as a download to a person who may see the service, so that a caller's
  developer writes or generates a client from it. The console does not render it. The file is
  never required, and EHOS does not check the service against it. An application's own description is computed from its contract
  ([what is generated](../architecture/agreement/generated-outputs.md)); a utility service has no
  contract, so this file is the only description it has.

**It is deployed, and promoted, as an application is.**

- A build of it is registered and pinned by digest. It is deployed to an ephemeral environment of
  its own, and reaches a production environment only by the promotion of a candidate
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
- One copy runs in each production environment that it is promoted to, and every application in
  that environment that is let use it shares that copy. Its compute counts against that
  environment's quota
  ([D-143](0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
- Its promotion is approved as an application's is, and D-105 does not change. A person who holds
  `ehos.release.approve` over the service approves it: an administrator, or the person whom an
  administrator binds `ehos.process_owner` on the service, who answers for it though it has no
  process. An approval that puts another authority in force, as a service's first does, also
  needs `ehos.application.register`. Where the installation asks for four eyes, neither the
  candidate's deployer nor the requester approves. `ehos.platform_operator` holds
  `ehos.application.deploy` over a utility service and never approves it.
- Its logs and traces are collected as any workload's are
  ([D-93](0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)).
  What it writes to its standard output is collected with nothing done in the image. It is given
  `OTEL_EXPORTER_OTLP_ENDPOINT`, so a service that is instrumented with OpenTelemetry sends its
  traces to the collector, which names the service from its pod, not from what the service sends.
  Instrumenting is the service's choice: EHOS requires none.

**An application asks, and the service's side agrees.**

- The same version of `ehos.yaml` adds `needs.services`, a list of utility services by name. It is
  runtime, as `needs.people` is
  ([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)):
  a deployment that asks is decided as any other, and only the calling waits.
- A person who may deploy the utility service in an environment gives a **service agreement**:
  that one application there may call it. A service agreement is keyed by ids, lasts across
  deployments until it is withdrawn, and holds only while the deployment in force still asks. Each
  one given and each one withdrawn is recorded.
- The network holds applications to it. The rule that lets an environment's pods reach each other
  no longer admits anyone to a utility service's pods: the operator writes a rule that admits, on
  the ports the service serves, the pods of each application with a service agreement, and no
  other pod of the cluster. The rule names no namespace, so it admits pods of the service's own
  environment only. It tells those pods by the application label, which admission lets only the
  operator, and the controllers that copy it to a workload's pods, set in an environment. A label
  that tells a utility service's pods from an application's joins the labels that admission
  holds. The node, a pod on the node's network and a new pod's first moment
  ([G-23](../ADR.md#g-23)) are not held by any network rule
  ([the network](../architecture/cross-cutting/network.md)), and admission does not hold this
  rule itself: [D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md) holds only the peers a pod may reach.
- A utility service's pods open no connection to the other pods of their environment directly:
  it calls no application, so the operator's rules give it no way to. It still reaches DNS, the
  log collector and the ingress controller, as every pod of an environment does, and so every
  public address.
- The application is given the service's address at start, as an environment variable of the form
  `EHOS_SERVICE_<NAME>_URL`, which no variable that EHOS gives a workload today has ([D-56](0056-what-a-workload-is-given-at-start.md)). Neither file names a hostname,
  and the service's file never says who may call it.
- The call carries no credential, and the service checks none.

**The caller's contract still names it.** An application that calls a utility service declares it
as an `external` dependency in its contract, as D-19 says. This record changes nothing there.

**Not designed.**

- **A utility service in another application's ephemeral environment.** Only the application that
  owns an ephemeral environment is deployed there
  ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
  so an application that asks for a service is given no address there, and runs without it. Where
  a pull request preview takes a service from needs a place that lasts and is not production,
  which no type of environment is. That is a record of its own.
- A workload that runs to an end and stops, on request or on a schedule.
- More than one pod, and scaling with load.
- A utility service with data of its own.
- A frontend over several applications ([D-22](../ADR.md#d-22)), and an external system.

### Consequences

- Good, because a second application in an environment that needs the conversion adds one line to
  its `ehos.yaml` and one service agreement, and no pod.
- Good, because builds, deployments, promotions, role bindings, secrets and logs treat a utility
  service as they treat an application, so little of what is built changes.
- Good, because production gains no path between namespaces.
- Good, because any image that answers HTTP and a health check can be a utility service, from a
  repository with a Dockerfile, an `ehos.yaml` and a pipeline.
- Good, because which application uses which service is a person's recorded decision, and the
  network holds applications to it.
- Bad, because a pull request preview of an application runs without the services it asks for,
  until the record named above.
- Bad, because an installation with several production environments runs a copy in each.
- Bad, because the service and its callers share an environment's quota, so a service that asks
  for much leaves less room for the applications there.
- Bad, because the service cannot tell which application calls it, or for which person. It must
  hold nothing that one caller may not see of another. A service that needs to know is a later
  record.
- Bad, because the guard is the cluster's network rules alone, and the call crosses the cluster's
  network without TLS. A cluster whose network plugin does not enforce the rules leaves a service
  open to every pod of the cluster, and nothing but the operator's own code keeps the rule
  that admits callers as narrow as the service agreements.
- Bad, because a utility service's log lines can hold what any caller sent, and a person who may
  read the service's logs then reads it.
- Bad, because a caller that breaks the service sees what every other caller sends while it runs,
  and the service's secrets.
- Bad, because one caller that sends many requests, or one costly document, stops the service for
  every other caller. EHOS bounds neither the rate nor the size of a call.
- Bad, because a utility service that needs a host outside the installation cannot be one yet.
- Bad, because the network rules now tell one application's pods from another's inside an
  environment, which no rule did before.
- Bad, because EHOS sets no CPU limit: a busy service slows down its neighbours on a busy node. Its
  memory limit stops only itself.
- Bad, because one pod is a single point of failure for every application that uses the service.
  The caller's run is marked suspended, not in breach, while it is down (D-19).
- Bad, because nothing holds a service to the OpenAPI file its build carries, so a caller can be
  given a description that is wrong.
- Bad, because a service that is not instrumented shows no span, and a caller's trace then ends at
  the call.
- Bad, because "application" now covers a workload with no contract wherever the code and the
  console say it, and each page that assumes capabilities and roles must take a manifest that has
  none.
- Neutral: an application keeps the choice of carrying an image of its own or of calling a host
  outside the installation through `needs.egress`.

### Confirmation

None of these tests exists; each must be written, and [TESTING.md](../TESTING.md) gives them their
identifiers.

- A manifest that offers no capability and no role is accepted when its `ehos.yaml` says
  `kind: service`, and refused otherwise, as today. One that says `kind: service` and offers a
  capability or a role, or names a contract, is refused.
- A manifest of another kind under a registered name is refused.
- A utility service's `ehos.yaml` that asks for a database, people, mail, a host outside the
  installation, another service, sign-in or a public entry is refused, by the schema and by EHOS.
- A cluster test: in one environment, an application with no service agreement cannot open a
  connection to a utility service, one with a service agreement can, and it cannot open a new one
  once the service agreement is withdrawn. A utility service's pod cannot open a connection to
  another pod of its environment.
- A promotion of a utility service is approved by a person bound `ehos.process_owner` on it who
  also holds `ehos.application.register` there, and a platform operator's approval of it is
  refused.
- A cluster test: a utility service that sends a span to the endpoint it was given has that span
  kept under the service's name, whatever name the service sent.
- In ehos-tools: `ehosctl` writes a bundle for a repository that holds an `ehos.yaml` with
  `kind: service` and no Elixir project, and EHOS registers a build from it.

## Pros and cons of the options

### 1. An application of another kind, deployed to environments as any other

- Good, because the change is additive: a key, a relaxed check, a service agreement and a network rule.
- Good, because a person who knows how an application is built, deployed and promoted knows it for
  a utility service.
- Bad, because the service is shared within an environment only, so the number of copies follows
  the number of production environments.
- Bad, because it leaves pull request previews without the service.

### 2. Once for production environments and once for the others, apart from the environments

- Good, because the cost of the service does not grow with the number of environments, and a pull
  request preview can use the non-production copy.
- Good, because it follows the resource and its class
  ([D-54](0054-resources-bindings-and-a-schema-with-two-roles.md)).
- Bad, because it needs a place that is neither a production environment nor an ephemeral one, and
  every deployment, quota, promotion and operator object is made for one of those two.
- Bad, because it makes a new boundary in production: pods in an environment reach a namespace
  that is not theirs and not the platform's.
- Bad, because every preview shares the copy on which a new version is tried.

### 3. A second container in each application's workload

- Good, because nothing crosses between workloads, and the application's own owner answers for it.
- Bad, because every application configures and updates its own copy.
- Bad, because `ehos.yaml` describes one image, so the format and the operator would change for a
  result that shares nothing.

### 4. Outside the installation, named in `needs.egress`

- Good, because it works today, with a secret for the call, and can scale to nothing between calls.
- Bad, because the documents leave the installation, and for an invoice that is the company's
  financial data.
- Bad, because EHOS neither deploys it, probes it nor keeps its logs, and a second place has to be
  paid for, secured and updated.

## More information

No issue. The discussion was with the user on 13 November 2026.

The manifest's and the bundle's writer for a utility service is `ehosctl`, in
[ehos-tools](https://github.com/EmpoweredHouse/ehos-tools). `ehosctl` also makes what a utility
service's repository needs from EHOS, its `ehos.yaml` and its pipeline, and checks that repository
before a push, as it does for an application. That check reads the files and does not run the
image: a health check that does not answer shows when the service is deployed to its own ephemeral
environment, where EHOS never finds it ready. How it does both is ehos-tools' own decision
([ehos-tools#917](https://github.com/EmpoweredHouse/ehos-tools/issues/917)).

Revisit this decision when a pull request preview must use a utility service, when a service must
reach a host outside the installation or know its caller, when one needs data of its own, or when one pod no longer carries the load.
