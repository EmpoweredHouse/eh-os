# Reaching hosts outside the installation

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the [Reaching hosts outside the installation milestone](https://github.com/EmpoweredHouse/eh-os/milestone/18).
It runs beside the stages, as the user decided on 22 October 2026, and builds
[D-135](../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md),
accepted the same day under [#883](https://github.com/EmpoweredHouse/eh-os/issues/883), which
holds the whole of what the plan is for and closes with its last step.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 0 · The decision | ☑ | [#883](https://github.com/EmpoweredHouse/eh-os/issues/883); D-135 in [#887](https://github.com/EmpoweredHouse/eh-os/pull/887), accepted in [#888](https://github.com/EmpoweredHouse/eh-os/pull/888) |
| 1 · A proxy that checks the name, for the governance plane | ☑ | [#692](https://github.com/EmpoweredHouse/eh-os/issues/692); [#899](https://github.com/EmpoweredHouse/eh-os/pull/899) |
| 2 · `ehos.yaml/v5` names the hosts, as authority | ☑ | [#889](https://github.com/EmpoweredHouse/eh-os/issues/889); [#896](https://github.com/EmpoweredHouse/eh-os/pull/896) |
| 3 · A deployment decides and records its hosts | ☑ | [#898](https://github.com/EmpoweredHouse/eh-os/issues/898); [#904](https://github.com/EmpoweredHouse/eh-os/pull/904) |
| 4 · The operator gives an application its proxy | ☑ | [#918](https://github.com/EmpoweredHouse/eh-os/issues/918); 4a in [#922](https://github.com/EmpoweredHouse/eh-os/pull/922), 4b in [#928](https://github.com/EmpoweredHouse/eh-os/pull/928), 4c in [#932](https://github.com/EmpoweredHouse/eh-os/pull/932) |
| 5 · The template's client uses the proxy | ☑ | [EmpoweredHouse/eh-os-contract#415](https://github.com/EmpoweredHouse/eh-os-contract/issues/415), plugin in [EmpoweredHouse/eh-os-contract#417](https://github.com/EmpoweredHouse/eh-os-contract/pull/417), released in v0.9.1; [EmpoweredHouse/ehos-tools#427](https://github.com/EmpoweredHouse/ehos-tools/issues/427), pin and guide in [EmpoweredHouse/ehos-tools#433](https://github.com/EmpoweredHouse/ehos-tools/pull/433), `ehos_app` 0.20.0 in [EmpoweredHouse/ehos-tools#436](https://github.com/EmpoweredHouse/ehos-tools/pull/436), `ehosctl` 0.26.0 in [EmpoweredHouse/ehos-tools#439](https://github.com/EmpoweredHouse/ehos-tools/pull/439) and [EmpoweredHouse/ehos-tools#442](https://github.com/EmpoweredHouse/ehos-tools/pull/442), released |
| 6 · On a server: the address it leaves from, and the first application | ☑ | [#883](https://github.com/EmpoweredHouse/eh-os/issues/883); the address in `docs/INSTALLING.md` in [#950](https://github.com/EmpoweredHouse/eh-os/pull/950); released in [EHOS 0.19.0](https://github.com/EmpoweredHouse/eh-os/releases/tag/v0.19.0); shown on a server with EHOS 0.23.0, and the concept Built, in [#1125](https://github.com/EmpoweredHouse/eh-os/pull/1125) |

**Current:** the plan is done (31 October 2026). An application that names hosts outside the
installation in `ehos.yaml/v5` gets a proxy of its own in `ehos-egress`, which reaches those hosts
alone; only a deployment changes them, as authority. Released in EHOS 0.19.0, eh-os-contract 0.9.1
(`eh_os_contract_auth` 0.6.0), `ehos_app` 0.20.0 and `ehosctl` 0.26.0. Step 6 showed it on a server
of one node on Oracle Cloud with EHOS 0.23.0
([#883](https://github.com/EmpoweredHouse/eh-os/issues/883)): a lookup in production reached a
public register through the application's proxy, the proxy refused two other hosts, and a request
from the proxy's pod left from the server's reserved address. The concept is Built, with where it
falls short on its page (#1125).

**Next:** none in this plan. Open under the
[milestone](https://github.com/EmpoweredHouse/eh-os/milestone/18), the reviews' follow-ups: #891,
the cluster port check; #897, #915, #916, #920, #921 and #926 on the proxies and the operator's
rules; #903, #906, #907, #908 and #931 in the governance plane; #956, #998, #1067 and #1126 in the
tests and documentation.

## Context

An application cannot reach a service outside the installation, and `ehos.yaml` gives it no way to
ask. Every environment denies all egress and then admits DNS, the ingress controller, the telemetry
collector, its own namespace and the application's database (D-55). An application that looks
companies up in a public register over SOAP and HTTPS has every lookup refused in production, its
pod's connection to the register's address refused while the same address answers from outside
the cluster (#883). `docs/ALIGNMENT.md` already lists the gap.

What is there to build on:

- D-125's proxy: Squid in `ehos-system`, admitting `CONNECT` to the hosts the chart names, used by
  the governance plane through `EHOS_EGRESS_PROXY`, with its cluster test
  (`test/cluster/governance_egress_test.exs`). It admits a tunnel by the `CONNECT` name alone,
  which is #692.
- How `ehos.yaml` grows (D-51): a frozen schema per version, a parser and a conversion from the
  previous one (`Ehos.Applications.EhosYaml`), and every need marked `:authority` or `:runtime` in
  `Ehos.Applications.Manifest.V2` (D-52). D-99's `needs.secrets` is the most recent need added
  end to end, from the schema to the operator.
- The operator's per-application NetworkPolicies: `Binding.network_policy/1` (egress to the
  database) and `Workload.network_policy/2` (ingress from the controller).

What D-135 decides: `needs.egress` names hosts and ports in `ehos.yaml/v5`; it is authority, so a
change needs `ehos.application.register`; each application and environment that names a host gets
a proxy of its own in a namespace `ehos-egress` the chart makes and the operator writes in by a
clause of its admission policy, admitting only that
application's pods; the proxy checks the TLS server name as well as the `CONNECT` name, and the
governance plane's proxy becomes the same one; the traffic leaves from the server's address.

## Steps

### 1 · A proxy that checks the name, for the governance plane

eh-os. Depends on nothing; closes #692.

- Squid built with OpenSSL, from Debian's `squid-openssl`, in EHOS's own image as its third role
  (D-135 and D-26 as amended on 22 October 2026): the binary, its data and the libraries it links
  against, not the package's systemd, cron and Perl.
- The chart's proxy (`governance-egress.yaml`, `ehos.egressProxyConfig`) runs that image: a
  certificate made at start, peek at the client hello, splice when its name is one of
  `allowedHosts` (`--client-requested`), terminate otherwise; the rest of D-125's settings
  unchanged, and `governance.egress.proxy.imageName` gone.
- A line in `CHANGELOG.md`.
- Done when `governance_egress_test.exs` shows a `CONNECT` to the token host followed by a client
  hello for another name terminated, the token host still answering, and the chart's tests pass.

### 2 · `ehos.yaml/v5` names the hosts, as authority

eh-os, and eh-os-contract for the schema `eh_os_contract_auth` carries (D-111). Depends on
nothing.

- `priv/schemas/ehos.yaml/v5.json`: `needs.egress`, a list of `{host, port}`, `host` the chart's
  host-name pattern, `port` 443 by default; `EhosYaml.V5` with `from_v4`, refusing a duplicate;
  `@versions` and `@latest`; `ehos.manifest/v6`, the first manifest version that takes it, as
  D-81 and D-98 added one for v3 and v4.
- `egress` marked `:authority` in `Manifest.V2`'s `@needs`, the first such need: the authority
  form and its digest include it, and both migrations that compute stored versions' digests,
  `20260929120000` and `20261006000001`, take the new key, as their comments ask, and read every
  manifest version after v1; `Manifest.V2`'s comment names both. An empty list is no egress.
- A line in `CHANGELOG.md`: `ehos.yaml/v5` and its `needs.egress`.
- `docs/ehos-yaml.md` regenerated (`mix ehos.gen.ehos_yaml_doc`), with what `egress` asks and how
  the application uses it; the schema served at `/schemas/ehos.yaml/v5.json`; an issue in
  eh-os-contract for `eh_os_contract_auth` to carry it.
- Done when a `v5` document with hosts is read and a `v4` one converts to no egress; an address, a
  pattern or a duplicate is refused with its reason; two manifests differing only in a host have
  different authority digests.

### 3 · A deployment decides and records its hosts

eh-os, and ehos-tools for `ehosctl`. Depends on step 2, which gave the review the hosts added and
removed (`Applications.diff/2`).

- `Ehos.Deployments`' preview, and its API, list the hosts the deployment names; a change needs
  `ehos.application.register` (it changes the authority digest), and a promotion that carries one
  waits for whoever holds both (D-119). The audit event of the decision names the hosts.
- `Deployments.Cluster.spec/2` and the `EhosDeployment` CRD carry `egress`, each host with its port,
  validated as `ehos.yaml/v5` validates it, the reserved names included, each host and port once.
- The console's deploy page and the application's versions list the hosts, in the console and in
  the versions API; the deploy page's needs table (`deploy-needs`), which assumes a database, takes
  needs of other shapes.
- `ehosctl`'s deploy preview and versions print the hosts: an issue in ehos-tools; a row in
  `docs/ehosctl.md` only if a route is added.
- Done when a deployment that adds a host is refused without `ehos.application.register` and
  recorded with it, a promotion that adds one waits for an approver who holds it, and its
  `EhosDeployment` carries the hosts.

### 4 · The operator gives an application its proxy

eh-os. Depends on steps 1 and 3; waits for Cluster. Three pull requests, in this order, each
`Part of` the step's issue but the last.

**4a · The proxies' namespace, in the chart.** Nothing runs in it yet.

- The chart makes `ehos-egress`, as it makes `ehos-addresses` (D-117): Helm's managed-by label,
  never the operator's, pod security `restricted`, a default-deny rule and none that admits one pod
  to another; a Role and RoleBinding there for the operator; a clause of the operator's admission
  policy letting it write there only Deployments, ConfigMaps, Services and NetworkPolicies labelled
  with an environment and an application, a proxy's rule reaching only DNS and public addresses and
  admitting only its application's workload, and the pull credential's copy, `ehos-pull`, which it
  writes in 4b as it does in every environment, since the chart cannot copy a Secret; a writers
  policy like `addresses-writers` that refuses every other service account; and the
  environment-images policy naming the namespace.
- D-136's list of the peers the operator may name in an environment gains the proxies' pods in
  `ehos-egress`, as D-136 says it will.
- Done when the chart's tests hold each of these, and a cluster test shows the operator's write of
  anything else in `ehos-egress` refused.

**4b · The operator runs each application's proxy.**

- For each application and environment whose active `EhosDeployment` names a host: a proxy
  Deployment from the operator's own image (`EHOS_IMAGE`, as a grants Job), small fixed requests and
  limits, `dnsConfig` with no search list and `ndots: 1`, so a declared name resolves as absolute
  (#894); its configuration from the hosts and ports, written by an Elixir module whose output a
  test holds equal to the chart's `ehos.egressProxyConfig` for the governance plane's hosts; a
  Service; and a NetworkPolicy admitting in only that application's pods in that environment
  (`Workload.selector/1`), on 3128, and out only DNS and the declared ports of public addresses,
  D-125's ranges excepted, so a name that resolves inside is refused whatever it is (#894).
- The hosts it admits are the spec's, and, while the operator puts back `status.lastAvailable`
  (D-65), only those both specs name (D-135 as amended for #902).
- The application's pods get `ehos-egress-<application>`, egress to their proxy alone, and
  `EHOS_EGRESS_PROXY`, `HTTPS_PROXY` and `NO_PROXY` (the cluster's names and EHOS's address).
- The proxy and its rules go when no active deployment of the application in that environment names
  a host, and with the environment's teardown (D-100).
- The proxy's image is `EHOS_IMAGE`, the one 4a's admission holds a proxy's Deployment to; during an
  upgrade the policy and the operator change apart, so a refused write is retried, never fatal. The
  operator reads `ehos-pull` by name: its Role there lists no Secrets.
- #897 is weighed here: the applications' hosts are not EHOS's choice, so a front end lenient about
  a malformed client hello is likelier; it is fixed or left open with that reason.
- Done when `test/cluster/application_egress_test.exs` passes on the local cluster and in CI's
  Cluster job: the named host answers through the proxy; another host meets the proxy's own
  certificate, `TCP_DENIED` in its log; a client hello for another name, or for none, is terminated;
  a direct connection on 443 is refused; `kubernetes.default` and a `nip.io` name for a private
  address are refused (#894); a second application in the same environment cannot reach the first
  one's proxy; a deployment that names nothing gets no proxy, and one that stops naming hosts loses
  it.

**4c · Only a deployment changes the hosts in force (#902).**

- An activation whose version's `egress` differs from the active deployment's in that environment
  is refused, saying to deploy it instead, in the console, the API and `ehosctl` alike.
- A secret rotation's `deployment.rotate` record names the hosts it puts in force
  (`Deployments.egress_details/1`).
- `docs/architecture/` updated with the `ehos-dev:architecture` skill: the proxy and its namespace
  as a part, the property in `cross-cutting/properties.md`, `workload-kinds.md`'s egress, the
  failure in `evidence/when-something-breaks.md`; `docs/ALIGNMENT.md`'s gap narrowed; a line in
  `CHANGELOG.md`.
- Done when an activation that changes the hosts is refused with that reason, one that keeps them is
  not, and a rotation's record names the hosts; the step's issue, #894 and #902 close.

### 5 · The template's client uses the proxy

eh-os-contract, then ehos-tools, an issue in each linked from this row. The plugin is in
`eh_os_contract_auth`, the runtime package every application has, since a project depends on
`ehos_app` for development alone (the user's decision of 23 October 2026, on ehos-tools#427).

- `eh_os_contract_auth` gives a Req client the proxy from `EHOS_EGRESS_PROXY` when it is set,
  through a plugin the application attaches to the client that calls outside, which leaves a host
  in `NO_PROXY` and a plain `http` URL direct, decides again on each redirect, and verifies TLS
  against the far end's name; nothing when the variable is not set. Not a default for every Req
  call: the package calls EHOS with Req, which the proxy would refuse.
- `ehos_app` pins the eh-os-contract release that carries it, with `ehos.manifest/v6`
  (EmpoweredHouse/eh-os-contract#408), and the template's guide says what EHOS gives, how a host is
  named and called, how another client is given the proxy, and that a client ignoring
  `HTTPS_PROXY` gets a refused connection.
- Done when the plugin's tests show a request through a `CONNECT` proxy reaching a TLS server
  verified by the name asked for, and going direct when unset, `http` or in `NO_PROXY`, and both
  packages are released. The proof from a real pod is step 6's: no cluster test runs a generated
  project.

### 6 · On a server: the address it leaves from, and the first application

eh-os, with the application of #883. Depends on steps 4 and 5; ends with a release.

- `docs/INSTALLING.md` says an application's traffic leaves from the server's public address, the
  reserved one on Oracle Cloud (D-124), and that an installation of several nodes gives no single
  address.
- EHOS released with steps 1 to 4; the application of #883 names its register's test and
  production hosts in `ehos.yaml/v5`, deployed and promoted with `ehos.application.register`.
- Done when, on that installation, a lookup in production reaches the register, a service that
  echoes the caller's address answers from the application's pod with the reserved address, the
  evidence is recorded on #883, and #883 closes.

## Not in this plan

- A list of hosts per environment: D-135 leaves it until an application needs one.
- Protocols other than TLS, and plain HTTP: refused by the proxy.
- DNS as a way out, for applications as for the governance plane (D-125).
- An address per application, or one fixed address for an installation of several nodes.
