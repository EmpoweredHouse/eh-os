# Ephemeral environments and environment templates

<!-- generated: concept ephemeral-environments -->

**Maturity:** [Built](../../evidence/stage-8.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-100](../../adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md), [D-103](../../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md), [D-108](../../adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md), [D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md), [D-133](../../adr/0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md), [D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md), [D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md), [D-188](../../adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md), [D-190](../../adr/0190-the-application-s-side-may-also-remove-a-service-entry-for-its-application.md)

<!-- /generated -->

An **ephemeral environment** is where a change is tried before it reaches production. It belongs to
one application, is made from an environment template, fills its own data, and is taken down whole
when it expires or is removed ([D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)). A deployment that runs there is a candidate, and a candidate
is what a [promotion](promotion.md) takes to production.

## Who makes one, and for how long

- **Whoever may deploy the application** makes one for it: a person holding
  `ehos.application.deploy` on the application, or its pipeline acting for such a person
  ([a deployment's own identity](deployment-identity.md)). The platform operator role, bound at the
  whole platform, holds that capability, so it may make one for any application.
- **Only its application** is deployed there, with a copy of each utility service its environment
  template gives it, as below.
- **It expires.** It lives the installation's default time unless a shorter or longer one is asked
  for, never more than a maximum at once. It may be extended as often as wanted, each time to an
  expiry within that maximum from then. EHOS's own pass takes down each one that expired, under no
  person; an extension made meanwhile wins.
- **One of no application** is made only by the release command, for an installer, and any
  application may be deployed there. It expires too, and whoever holds `ehos.environment.manage`
  on the whole platform extends it or removes it; removing it takes it down whole, withdrawing
  every application's deployments there ([D-133](../../adr/0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md)).
- **They are counted.** An application may have only a few at once, and the installation a few more;
  the installation sets both numbers.
- **A pipeline names the ones it makes after its application** ([D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)), so a name being taken tells
  it only of names that begin with its application's; another application's can begin the same way
  ([#563](https://github.com/EmpoweredHouse/eh-os/issues/563)).

## What runs there, and who chooses it

A person chooses which build runs in an ephemeral environment ([D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)). The
application's pipeline registers a build only when its gates pass, and deploys none by itself
unless its repository turns previews on:

- **A person deploys a build there**, from the console or with `ehosctl`, to one of the
  application's ephemeral environments or to a new one made first. Making the environment and
  deploying are two decisions, each checked and recorded.
- **Another build deployed later replaces it.** The environment keeps its role bindings and its
  people, sign-in and mail agreements, and a waiting promotion of the replaced candidate is
  withdrawn, also when a pull request's run deploys over a person's build in its own
  environment ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
- **At the count, EHOS names what holds it, as far as the caller may read it.** A person sees each
  environment they may read, as the Environments list shows it, its build only where they may read
  the builds of that deployment's application, and Remove only where they may remove it. A pull
  request's credential learns at most of its own environment, any other pipeline's credential only
  the limit. The audit record of the refusal keeps what the caller gave and the ids of the listed
  environments, never a name, ref or title that EHOS read for the list.
- **A repository may turn pull request previews on.** The application template's pipeline then
  deploys each pull request's build to a [pull request preview](../glossary.md) of its own, as [a deployment's own
  identity](deployment-identity.md) says, and a full count does not fail the pull request's checks.
  Turning previews off changes only the pipeline's jobs, not what a pull request's run may reach.
  The pipeline does not remove the preview of a merged pull request: the preview stays, and counts,
  until it expires ([#672](https://github.com/EmpoweredHouse/eh-os/issues/672)). With previews off,
  the pipeline removes no preview at all, so a preview made before stays until it expires.

## Its environment template

An **environment template** is what an installation keeps for making ephemeral environments. A
person holding `ehos.environment.manage` for the whole platform keeps them, and one may be the
default. An environment template says:

- **which resources** the environment's resource bindings name. Only resources that serve
  non-production can be named; an installation names the chart's `trial` instance there, as
  [INSTALLING.md](../../INSTALLING.md) does ([D-108](../../adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md));
- **the seed profile** the seed is run with;
- **the quota and limits**, within a ceiling the installation sets, to which the operator holds the
  environment again;
- **each application's defaults for its secrets** there, which a person who manages that
  application's secrets sets ([D-103](../../adr/0103-an-application-s-secrets-are-managed-through-a-capability-of-their-own-held-by-its-administrators-and-a-secret-in-use-is-not-deleted.md)).

An environment template also holds, for each application, role entries and a people agreement
given in advance ([D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)). An ephemeral environment of that application made from it gets:

- role bindings from the role entries that still pass their checks, when a version is first in
  force there;
- the people agreement, when a person deploys there a version that asks to read people.

It gets neither if the person who made the environment opted out, with `--no-role-bindings`, the
console or the API. It does not get the people agreement if the person who gave it in advance no
longer manages people for the whole platform, or if a people agreement for that application was
withdrawn there before. The opt-out and a withdrawal both hold for every later deployment there.
A people agreement from the environment template permits no read while a pipeline's deployment is
in force there. It also permits none while a pipeline's deployment failed after the active one
([people directory](../authority/people-directory.md)).

The console, the API and `ehosctl` name the environment template that each such role binding and
people agreement came from. On the page of an application, a person who manages its role bindings
sets its role entries for each environment template. A person who manages people for the whole
platform sets its people agreement there
([#1332](https://github.com/EmpoweredHouse/eh-os/issues/1332), [#1361](https://github.com/EmpoweredHouse/eh-os/issues/1361), [#1402](https://github.com/EmpoweredHouse/eh-os/issues/1402)).

An environment template also holds, for each application, service entries: a utility service and
the production environment to copy it from ([D-188](../../adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)). An ephemeral environment of that application
made from that environment template gets a copy of the service. EHOS makes it when a version that
asks for the service is put in force there. An environment made without the environment
template's entries gets no copy. The copy runs the build active in that production
environment. It runs with the environment's own secrets or the environment template's defaults,
never production's. The application gets a service agreement for the copy, which names the
environment template, and the copy's address.

The deployment is refused, naming the service, when the copy cannot be made. A name both use, no
room in the quota and a secret with no value there are among what refuses it. Each later
deployment there that still asks for the service is refused the same way until the entry is
removed or skipped, or the cause is gone. A deployment whose version no longer asks for the
service is not refused by it. EHOS skips an entry, and
records why, in these cases:

- whoever set it no longer may deploy the service;
- whoever agreed to its hosts no longer may approve the application's releases;
- the service names a host that the application's side did not agree to;
- the source runs no build of the service, or that build's manifest no longer reads;
- the service needs a database, which a copy never gets.

A person who may deploy the service sets an entry, on the service's page. A person who may approve
the application's releases agrees to its hosts, or withdraws that agreement, under For you on Home. Either of them removes it ([D-190](../../adr/0190-the-application-s-side-may-also-remove-a-service-entry-for-its-application.md)).
Each of these, and a lost right, reaches the environment only at the application's next deployment
there. Until then, or until the environment is taken down, the copy runs and the application
calls it.
That deployment withdraws a copy the environment template no longer gives. How the copy is reached
and kept apart: [kinds of workload](../application/workload-kinds.md).

An environment template whose applications have
secret defaults, role entries, service entries or a people agreement cannot be removed. A removed
one keeps its row.

## Its data

An application that declares a seed has it run in an ephemeral environment, after its migrations,
with the environment template's seed profile. EHOS puts the seed into a deployment only in an
ephemeral environment, and the operator refuses one anywhere else. The seed runs at every start of
the workload, so one that is not idempotent duplicates rows ([D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)).

When the environment is taken down, its data is dropped with it
([environments](environments.md#taking-one-down)).

## How apart it is

- Its credentials name it, never production, so production refuses them.
- Its data lives on a resource that serves non-production, never on production's.
- Its secrets are its own and its environment template's defaults, never production's.
- A utility service copied into it from production runs with those secrets too
  ([`test/ehos/service_copies_test.exs`](../../../test/ehos/service_copies_test.exs)).
- No pod of another environment reaches such a copy, and the copy reaches none of production's
  pods directly
  ([`test/cluster/utility_service_test.exs`](../../../test/cluster/utility_service_test.exs)). Each
  environment's namespace denies by default what its rules do not admit
  ([`test/cluster/environment_network_test.exs`](../../../test/cluster/environment_network_test.exs)).
  The network rules are the only guard, with the limits the threat model lists
  ([a workload to a utility service](../cross-cutting/threat-model.md#the-trust-boundaries)).

Three paths stay open, as the records accept: it reaches every address the installation serves
publicly, production's included, through the ingress controller, as anyone on the network does
([D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)); and anyone who may deploy there is given its secrets by deploying an image that reads them,
the environment template's defaults among them ([secrets](secrets.md)). A third: a build nobody
reviewed receives the sign-in of each person its environment template binds, and what they type
there can leave the installation through a host the build names. Such a build that a person
deploys also reads the people through the environment template's people agreement, and can send
them out the same way ([D-161](../../adr/0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)). Such a build
also sends what it gives a copy of a utility service to the hosts the service names. A person who
may approve the application's releases agreed to those hosts ([D-188](../../adr/0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)).

## Where what runs falls short

- **A pipeline's build can read the people for a short time after it is replaced.** After a
  person's deployment replaces it, its pods run until their grace period ends, and the people
  agreement does not refuse their reads
  ([#1478](https://github.com/EmpoweredHouse/eh-os/issues/1478)).

- **A real application cannot send a seed yet.** ehos_contract's generator does not write the
  version of the application manifest that carries one
  ([EmpoweredHouse/ehos_contract#306](https://github.com/EmpoweredHouse/ehos_contract/issues/306)).

## Where the detail is

The calls, the limits and their refusals: [environments-api.md](../../environments-api.md). The
installation's settings: the chart's [README](../../../deploy/charts/ehos/README.md).

Part of [Operation](../operation.md).
