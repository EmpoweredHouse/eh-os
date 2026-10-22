---
status: accepted
date: 2026-10-22
decision-makers: [Emil]
consulted: ["#883", "#692", D-51, D-52, D-55, D-76, D-81, D-99, D-111, D-117, D-119, D-124, D-125, G-23]
---

# D-135 · An application reaches a host outside the installation only by naming it in `ehos.yaml`, through a proxy of its own that checks the name in the TLS handshake

Amends [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md), whose authority keys
under `needs` were only those a contract adds;
[D-56](0056-what-a-workload-is-given-at-start.md), whose workload is given the proxy's variables;
[D-55](0055-operator-realises-environments-and-deployments.md) and
[D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md),
whose operator now also writes in a namespace of proxies the chart makes; and
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md),
whose proxy becomes the one this record chooses.

*Amended on 22 October 2026 ([#902](https://github.com/EmpoweredHouse/eh-os/issues/902)), as Emil
decided:* the hosts an application reaches in an environment are those of the deployment running
there, and nothing but a deployment changes them. An activation of a version whose `egress` differs
from the active deployment's in that environment is refused, saying to deploy that version instead:
otherwise the version in force would name hosts the running workload does not, and a secret
rotation, which decides a new deployment from the last one's spec, would put the dropped hosts back.
The rotation's record names the hosts it puts in force, as a deployment's does. And when a rollout
stalls and the operator puts back the last available spec (D-65), the proxy admits only the hosts
both specs name: a host the new deployment dropped is refused at once, and one it added only once
its rollout is available. Removing a host therefore takes effect with its deployment, whether or not
the deployment's pods come up.

*Amended on 22 October 2026 ([#692](https://github.com/EmpoweredHouse/eh-os/issues/692)), as Emil decided:* the proxy runs EHOS's own image, not one
of its own. Debian's `squid-openssl` is installed in it, and the proxy is the image's third role
([D-26](0026-one-image-two-roles.md)): pinned and released with EHOS, the governance plane's proxy
started from the chart's EHOS image and each application's from the operator's own, as a binding's
grants Job is. No image is built or published apart, and no base image is followed apart. In
exchange the governance plane's and the operator's image carries a Squid binary they never run, and
Squid's security fixes reach an installation with EHOS's releases: the image takes the binary, its
data and its licence from Debian's package, with the package's record, so CI's scan sees its version,
and not the systemd, cron and Perl the package depends on. The experiment on #692 found what the
record did not say. Squid peeks only with a certificate, so one is made when the pod starts. It
matches the client hello's name only with `ssl::server_name --client-requested`, and even then falls
back to the `CONNECT` line's when the hello names none, so a small helper refuses a hello that names
no server first. Squid splices any tunnel whose lookup the helper leaves unanswered, so the helper
is given the name URL-quoted and a queue that cannot fill. Once its port peeks, Squid delivers the refusal of a host it does not admit inside
TLS, with that certificate, so a client sees a certificate it does not trust where D-125's proxy
answered 403; the proxy's log still says `TCP_DENIED`. What a check of the name cannot close: a
client hello encrypted inside another (ECH), whose outer name is the one checked, and a request
whose `Host` names another site on the same front end; neither reaches anything through GitHub's
token host today, and each is for the applications' proxies to weigh.

## Context and problem statement

An application cannot reach a service outside the installation, and `ehos.yaml` gives it no way to
ask ([#883](https://github.com/EmpoweredHouse/eh-os/issues/883)). Every environment denies all
egress and then admits only DNS, the ingress controller, the telemetry collector, its own namespace
and the application's database (`Ehos.Operator.Environment.contents/4`,
`Ehos.Operator.Binding.network_policy/1`, D-55). That is right as a default, and it is how
[REQ-01](../REQUIREMENTS.md#req-01) and [REQ-07](../REQUIREMENTS.md#req-07) are meant to be met; but
an application that looks companies up in a public register over SOAP and HTTPS has every lookup
refused in production, with nothing it can declare to change that. The only way round it is a
NetworkPolicy written by hand beside the operator's, which EHOS neither decides nor records.
[ALIGNMENT.md](../ALIGNMENT.md) lists the gap ("No egress control"), and
[workload-kinds.md](../architecture/application/workload-kinds.md) names egress among what EHOS
gives a utility service.

What makes this a decision rather than a field to add:

- **A NetworkPolicy admits by address, never by name**, and k3s enforces it with kube-router, which
  offers nothing more (D-125). The register in #883 has one address today, and that address also
  serves the rest of its owner's sites, so an address rule would admit them all, and break the day
  the address moves.
- **A proxy that admits by the name in `CONNECT` is not enough.** D-125's Squid admits a tunnel by
  that name and does not look inside it, so a client can open a tunnel to an admitted name and
  speak TLS for another host on the same front end
  ([#692](https://github.com/EmpoweredHouse/eh-os/issues/692)). For an application whose host
  shares an address with others, that is the same gap.
- **An environment's namespace is one zone.** `ehos-allow-same-namespace` admits every pod in an
  environment to every other, and NetworkPolicies only add to each other. A proxy in that namespace
  serves every application in the environment, whatever each declared.
- **Reaching the internet is what a leak needs.** An application that may reach a host can send
  what it holds there. Whether it may is a question of authority, like the capabilities its
  contract asks for, not one of what it needs to run, like its database.
- **The service may know the caller by its address.** The register in #883 binds its key to the
  caller's address, and the installation's server keeps a reserved one
  ([D-124](0124-a-server-s-public-address-outlives-the-server-on-oracle-a-reserved-address-released-only-by-down.md)).
  Nothing says today that an application's traffic leaves from it.

## Decision drivers

1. An application reaches only the hosts it named, by name, and no host another application named;
   a name that shares an address with an admitted one is refused.
2. Whether an application may reach a host is decided by someone who may change what it is
   allowed, and recorded, before the traffic flows.
3. The environment's default stays: an application that names nothing reaches nothing outside the
   installation, as today.
4. A standard, community-proven component, configured by its documented settings; no controller
   EHOS writes, no change to the cluster's network.
5. One way of reaching the internet for every part of EHOS: the governance plane's and the
   applications' egress use the same proxy, so #692 is closed once.

## Considered options

1. **Addresses from the names**: EHOS resolves each declared name at deploy and writes an `ipBlock`
   rule.
2. **One proxy for the installation in `ehos-system`**, telling applications apart by a credential
   each one presents.
3. **One proxy per environment, in its namespace**, admitting every name its deployments declare.
4. **One proxy per application and environment, in a namespace of proxies**, admitting that
   application's names and checking each in the TLS handshake.
5. **A network that admits by name**: Cilium's `toFQDNs` in place of k3s's network.

## Decision outcome

Chosen option: **"One proxy per application and environment, in a namespace of proxies"**, because
it is the only one that admits an application to its own names and nothing
else without changing the cluster's network. Option 1 admits every host on an address and breaks
when the address moves. Option 2 needs a credential per application kept in `ehos-system`, which
the operator may not write (D-55), and admits any application that reads another's credential.
Option 3 lets every application in an environment reach every name any of them declared. Option 5
replaces the network k3s brings, on every installation, as D-125 found.

- **The need.** `ehos.yaml/v5` adds `needs.egress`, a list of `{host, port}`: `host` a DNS name, the
  same pattern as the chart's `governance.egress.proxy.allowedHosts`, never an address or a
  pattern; `port` 443 when left out. Each is reached over TLS: the proxy refuses anything else,
  plain HTTP among it. `v4` stays as it is ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)): a `v4`
  document converts to `v5` with no egress.
- **It is authority.** `egress` is marked `:authority` in `Ehos.Applications.Manifest.V2`'s `@needs`
  ([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)), the first need so marked and
  the first `ehos.yaml` key that is not `:runtime`, which D-52 kept for what a contract adds: the
  names are part of the authority form and its digest, so a deployment that adds, removes or changes
  one puts another authority in force and needs `ehos.application.register`, and a promotion that
  carries it waits for whoever holds both
  ([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)).
  The audit event of the decision names the hosts; the deployment's spec and its `EhosDeployment`
  carry them.
- **One list per application.** A deployment's names hold in whichever environment it runs: an
  application that calls one service's test host from its previews and its production host from
  production names both. A list per environment is left until one is needed.
- **The proxies' namespace.** The chart makes `ehos-egress`, as it makes `ehos-addresses`
  (D-117): with Helm's managed-by label, never the operator's, since it is not an environment and
  the operator's label means one to the rules that admit environments to the database, the
  collector and the ingress controller; pod security `restricted`; and a default-deny rule with no
  rule that admits one pod to another. As for `ehos-addresses`, the chart also makes there a Role
  and its RoleBinding giving the operator what it writes, since its ClusterRole only reads; a clause
  of the operator's admission policy (D-55) that lets it write there only Deployments, ConfigMaps,
  Services and NetworkPolicies, each labelled with an environment and an application; and a policy
  that refuses every other writer but Helm's release, as `addresses-writers` does. The
  environment-images policy, which tests the operator's managed-by label, is widened to this
  namespace by name. The operator is given the proxy's image, pinned by digest, in
  `EHOS_ENVIRONMENT_SETTINGS`; where the installation pulls from a private registry, the chart puts
  the pull credential there itself, since the operator writes no Secret in it. In it, for each
  application and environment whose deployment names
  a host: a Deployment of one proxy, its configuration, a Service, and a NetworkPolicy that admits,
  in, only the pods of that application in that environment's namespace, by the labels the operator
  gives them (`Workload.selector/1`), on 3128; and, out, the cluster's DNS and the declared ports of
  public addresses, the private, shared, link-local and reserved ranges excepted, as D-125's proxy.
  They are removed with the deployment that last named a host, and with the environment.
- **The workload uses it.** The application's pods get an egress rule to their proxy alone, on
  3128 (`ehos-egress-<application>`), and the variables `EHOS_EGRESS_PROXY` (`host:port`),
  `HTTPS_PROXY` and `NO_PROXY`, the last listing the cluster's names and EHOS's address, so a
  library that follows `HTTPS_PROXY` does not send EHOS's own calls to the proxy. An application
  whose HTTP client does not read them (Req and Mint do not) gives the proxy to it; `ehos_app`
  does that for Req.
- **The proxy checks the name.** Squid, built with OpenSSL, peeks at the TLS client hello in each
  tunnel and splices it only when its server name is one of the names admitted for that port, and
  the `CONNECT` line's too; anything else it terminates. It decrypts nothing, caches nothing, writes
  its log to standard output, runs unprivileged on a read-only root with no service account token,
  as D-125's. EHOS builds the image from Ubuntu 24.04 LTS's `squid-openssl` package (6.14 in
  `noble-updates` on
  22 October 2026), since
  Canonical's `ubuntu/squid` is built with GnuTLS, which cannot peek, and pins it by digest. The
  governance plane's proxy (D-125) is changed to the same image and the same check, which closes
  #692.
- **Where the traffic leaves from.** The proxy's connections leave through its node, as every pod's
  do on k3s, so on a server of one node an application's traffic leaves from the server's public
  address, which on Oracle Cloud is the reserved address D-124 keeps. `docs/INSTALLING.md` says so,
  and that an installation of several nodes gives no single address.

### Consequences

- Good, because an application reaches what it named and nothing else, by name, and another
  application's name is refused to it; the default of D-55 holds for every application that names
  nothing.
- Good, because who may let an application out is the same person who may change what it may do,
  and the decision is in the audit log and in the version's authority.
- Good, because the governance plane's #692 is closed by the same change, and EHOS has one proxy to
  pin and follow.
- Bad, because it is a pod per application and environment that names a host, outside the
  environment's quota: on a small server, a few tens of MiB each. Mitigated by small fixed requests
  and limits and by its being made only for an application that names a host.
- Bad, because EHOS builds and publishes an image it did not before, and follows Ubuntu's security
  updates of `squid-openssl` itself. Mitigated by Renovate on the base image's digest and a
  scheduled rebuild.
- Bad, because Squid's port that peeks is, as we understand its documentation, configured with a
  certificate even when it never bumps; one made when the pod starts, never shown to a client,
  would be enough, but it is one more thing in its configuration to explain. The plan's first step
  checks it.
- Bad, because a host is admitted for all of an application's environments: a preview can call the
  production service it names. Mitigated by the service's own keys, which an environment's secrets
  hold apart (D-99); a list per environment can follow.
- Bad, because `egress` is the first need marked `:authority`, so stored versions' authority digests
  must take the key into account: the migrations `20260929120000` and `20261006000001` (D-76) both
  say the change that marks the first one gives it to both, since a re-run runs the second last. A
  version stored before it has no egress, which is what it means.
- Bad, because a new pod is unconfined for a moment ([G-23](../ADR.md#g-23)): in its first instants,
  under about 210 ms on Stage 10's server, a workload can reach a public address directly. The
  proxy holds for a running pod, as D-55's rules and D-125's do.
- Bad, because the operator writes in one more namespace that is not an environment, by a clause of
  its admission policy, as for `ehos-addresses`; a flaw in that clause would let it write there
  more than proxies.
- Bad, because the application must use the proxy: a client that ignores `HTTPS_PROXY` and is not
  given it is refused, as today, with nothing to say why but a refused connection. Mitigated by the
  template and by the deploy preview naming the proxy.
- Bad, because DNS still answers every name, and a name under an attacker's domain carries a little
  data out with each lookup, as D-125 says for the governance plane.
- Bad, because the address the traffic leaves from is the node's: a server replaced without D-124's
  reserved address changes it, and the service that bound its key to it refuses until it is told.
- Neutral: an installation whose network enforces no NetworkPolicy gets nothing from the rules, as
  with every rule of D-55; the proxy still admits only the names, for a client that uses it.

### Confirmation

- **`test/cluster/application_egress_test.exs`**, to be written: from a workload whose deployment
  names a host, that host answers through the proxy; another public host is refused with Squid's
  403; a `CONNECT` to the named host followed by a client hello for another name is terminated; a
  direct connection to a public address on 443 is refused; a second application in the same
  environment, which names nothing, cannot reach the first one's proxy; a deployment that names
  nothing gets no proxy; the operator's write of anything but a proxy's objects in `ehos-egress` is
  refused by its admission policy.
- **`test/cluster/governance_egress_test.exs`**, extended: the client hello check of #692 for the
  governance plane's proxy.
- **Unit tests**: `ehos.yaml/v5` refuses an address, a pattern and a duplicate; a `v4` document
  converts to no egress; a deployment that changes a host needs `ehos.application.register`; the
  operator's objects for a deployment with and without hosts.
- **On a server**: from an application's pod, a service that echoes the caller's address answers
  with the server's reserved address; recorded in the plan's evidence.

## Pros and cons of the options

### Addresses from the names

- Good, because no component is added: the operator writes one more NetworkPolicy.
- Bad, because a front end's address serves many hosts, all of which the rule admits, and the
  address changes beneath the rule until the next deploy.

### One proxy for the installation in `ehos-system`

- Good, because it is one pod, like D-125's, whatever the number of applications.
- Bad, because the proxy can tell applications apart only by a credential: pods' addresses change.
  The credential's list lives in `ehos-system`, which the operator may not write (D-55), and the
  credential travels in clear to the proxy over the cluster's network.

### One proxy per environment, in its namespace

- Good, because the operator already writes there, and it is one pod per environment.
- Bad, because every pod in an environment may reach it (`ehos-allow-same-namespace`), so each
  application reaches every name any application in the environment declared.

### One proxy per application and environment, in a namespace of proxies

- Good, because each proxy admits only its application's pods, by a rule in a namespace no
  application runs in.
- Good, because the operator's admission policy can confine what it writes there to a few kinds,
  as it does in `ehos-addresses`.
- Bad, because it is a pod per application and environment that names a host, and one more
  namespace whose rules the chart and the operator's policy must keep.

### A network that admits by name

- Good, because names are checked where packets are, for every pod, with no proxy.
- Bad, because it replaces k3s's network on every installation, the existing ones included.

## More information

Decided under [#883](https://github.com/EmpoweredHouse/eh-os/issues/883), which also asks where an
application's traffic leaves from and how a host is named per environment; the plan that builds it
is [reaching-hosts-outside-the-installation.md](../plans/reaching-hosts-outside-the-installation.md).
Proposed on 22 October 2026 with the options recommended in the analysis of #883, and accepted by
Emil the same day as proposed, deciding the three questions it left open:

1. **Authority or runtime.** `:authority`; `:runtime` would have let anyone who may deploy add a
   host, recorded only as part of the deployment.
2. **Where the proxies run.** `ehos-egress`; a proxy in the environment's namespace (option 3) is
   cheaper and would have admitted each application to the others' names.
3. **Which proxy.** Squid built with OpenSSL, keeping D-125's configuration; Envoy's
   `tls_inspector` with a filter chain per name is the alternative D-125 set aside as heavier.

Revisit when k3s's network can admit by name, when an application needs a host per environment,
when an installation has more than one node and a service binds its key to the caller's address,
or when an application needs a protocol that is not TLS.
