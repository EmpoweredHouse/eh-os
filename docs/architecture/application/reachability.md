# Reachability and exposure

<!-- generated: concept reachability -->

**Maturity:** [Built](../../evidence/stage-9.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-62](../../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md), [D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md), [D-88](../../adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md), [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), [D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md), [D-229](../../adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md)

**Known gaps:** [G-2](../../ADR.md#g-2), [G-3](../../ADR.md#g-3), [G-19](../../ADR.md#g-19)

<!-- /generated -->

The target is that EHOS decides which workloads are reachable from outside and at what address, and
that whoever calls carries an identity the target checks ([G-19](../../ADR.md#g-19), [G-2](../../ADR.md#g-2)). What runs today gives each
entry a workload declares public one address, with its own certificate, and leaves the decision to
expose it to whoever deploys.

## How a workload is reached

- **Its entries.** `ehos.yaml` names the ports a workload serves, and whether each is public
  ([what a workload asks for](../operation/ehos-yaml.md)).
- **Inside its environment**, each entry has an internal address, held by that application alone.
- **From outside**, each public entry has one address under its environment's name, routed by the
  installation's ingress controller to that entry alone, with a certificate of its own where the
  installation serves its addresses over TLS ([D-55](../../adr/0055-operator-realises-environments-and-deployments.md),
  [D-62](../../adr/0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md)). The route and its certificate are kept apart from the
  application, beside every environment's other addresses, and name the entry's internal address,
  so the ingress controller need not read the environment where the application's secrets are
  ([D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)). Admission holds the route to that one name and that one entry, and lets
  nothing else name a destination the ingress controller would follow. The health port is never
  reachable through it. Where the installation ends TLS there, on Traefik, the address answers on HTTPS alone: plain
  HTTP is only redirected to it, and every answer carries HSTS, whatever the application sends
  ([certificates](../operation/certificates.md#what-is-not-tls)).
- **At a mapped domain.** In a production environment, a person with `ehos.domain.manage` can map
  one public entry to a DNS name of the company's own. The installation must have public
  certificates. The installation administrator allows whole DNS domains, and a name under one of them
  can then be mapped, except the console's host or a name under it, which admission refuses too.
  The governance plane also refuses a zone's apex, which admission does not know: it admits an
  allowed domain itself. Once the mapping is active, the entry answers at that name alone, and its
  address under the environment's name has no route. Only the governance plane's list of where a
  sign-in may return holds sign-in to the mapped name, and nothing holds it against a compromised
  governance plane. The governance plane checks the company's DNS again from time to time, but
  whoever runs that DNS can answer the governance plane and the world differently
  ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)). The cluster's half is built: the chart's list of allowed
  domains, admission that holds a mapped route and its certificate to them, and the operator, which
  serves a mapping the deployment carries and withdraws the address under the environment's name
  ([`operator-admission.yaml`](../../../deploy/charts/ehos/templates/operator-admission.yaml),
  `test/cluster/mapped_domains_test.exs`). The governance plane's record of a mapping is built: a
  person with that capability makes one in the console or through EHOS's API, the governance plane
  refuses what the record refuses, and it checks the mapping's DNS at the domain's own name servers
  until it agrees ([`lib/ehos/domains.ex`](../../../lib/ehos/domains.ex)). From then on it writes
  the mapping beside the deployment's recorded spec, moves it on from what the operator reports,
  and gives sign-in the mapped return address only once its own DNS check at *Switching* agreed,
  until the mapping is lost or its removal is complete
  ([`lib/ehos/domains/progress.ex`](../../../lib/ehos/domains/progress.ex),
  [`lib/ehos/deployments/serving.ex`](../../../lib/ehos/deployments/serving.ex)). A test runs the
  two halves together against Let's Encrypt's test server
  (`test/cluster/mapped_domain_flow_test.exs`).
- **Signing in** is offered only when the workload declares it, and only on a public entry for its
  pages ([D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)).

## Who can reach it

- **Anyone who can reach the installation** reaches every public entry of every application in every
  environment. Nothing stands at the edge: whether a call is allowed is the application's to decide,
  from the credential it carries ([how a command runs](how-a-command-runs.md)). A route the
  application does not guard is open.
- **Every workload in the same environment** reaches every entry of every other, public or not, and
  its health port. A utility service is the exception: only the applications whose service agreement
  holds reach it, and it opens no connection to the others
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md),
  [`Ehos.Operator.Environment`](../../../lib/ehos/operator/environment.ex)).
- **Workloads in other environments** reach it only through its public address, like anyone else;
  their credentials name their own environment, and it refuses them.

## How one application calls another

An application calls a utility service with no credential, and the network rules are the only guard
([kinds of workload](workload-kinds.md)). It calls a business application only as a person.
An application's pages get the credential EHOS issues the signed-in person for the
other application, once that application's side has agreed in that environment, and send it to the
other application's public address ([D-88](../../adr/0088-a-sign-in-s-granted-set-is-the-client-s-own-application-and-every-application-its-side-agreed-to.md);
[signing in to an application](../authority/application-sign-in.md)). The other application decides
from it as from any credential. No application calls another as itself ([G-2](../../ADR.md#g-2)), and acting for a
person beyond their own credential is not designed ([G-3](../../ADR.md#g-3)).

## What stays interim

D-55 names how what runs departs from the target: it answers G-19 only for routing inside one
installation, and leaves exposure outside it, and how a caller's identity travels through the route,
open with G-2. D-55 makes an entry public "where the environment allows
exposure", and no environment refuses it, as D-69 records for the entry people sign in on, so a
public entry is exposed as the deployer asked ([D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)).

## Where what runs falls short

- **Nothing limits the number of calls** to an application's address: no gateway, no rate limit, no
  filter. EHOS's ingress controller bounds only the open connections, of each client address and of
  all together, and every address of the installation shares that bound. `ehosctl` 0.72.0 and later
  set it, and it holds only between reloads of the ingress controller's configuration
  ([the network](../cross-cutting/network.md))
  ([D-229](../../adr/0229-the-ingress-controller-holds-at-most-64-https-connections-from-one-client-address-and-280-from-all-together-so-no-number-of-addresses-can-take-it-out-of-memory.md), [G-19](../../ADR.md#g-19)).
- **One application can set another's cookies.** Every address but a mapped domain is under the
  installation's host, so a response of one application can set a cookie that the browser sends to
  the others there. The same holds between a mapped domain and the company's other sites under one
  parent domain ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)). A browser
  refuses this only for a cookie whose name starts with `__Host-`. The application template,
  in `ehos_app` 0.52.0 and later, names the session cookie so in production, where the project's
  code allows it. EHOS does not check it, and an application's other cookies are its own to name
  ([the threat model](../cross-cutting/threat-model.md),
  [#632](https://github.com/EmpoweredHouse/eh-os/issues/632)).
- **Plain HTTP where EHOS does not end TLS itself.** With an ingress controller other than Traefik,
  with the chart's switch for it turned off, or with TLS ended at a proxy in front, a public entry
  answers unencrypted unless that controller or proxy, or the application, redirects and sends HSTS
  ([`environments.ingress`](../../../deploy/charts/ehos/values.yaml),
  [#578](https://github.com/EmpoweredHouse/eh-os/issues/578)).
- **Plain HTTP from the ingress controller to the workload**
  ([#562](https://github.com/EmpoweredHouse/eh-os/issues/562)).
- **No network rule per call**: who may call whom is not reflected in the network, as D-55 leaves for
  later.

## Where the detail is

The routes and network rules the operator makes:
[the operator](../operation/operator-and-cluster-objects.md). The certificates:
[certificates](../operation/certificates.md).

Part of [The application](../application.md).
