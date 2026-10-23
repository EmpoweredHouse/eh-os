# Confining the ingress controller (D-117)

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on [#579](https://github.com/EmpoweredHouse/eh-os/issues/579), the issue D-117 was
decided under (`CONTRIBUTING.md`, "Where the work is recorded"). Everything this plan opens goes
under the [Architecture documentation milestone](https://github.com/EmpoweredHouse/eh-os/milestone/10),
with the security follow-ups it belongs to.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · The governance plane ends the console's TLS itself | ☑ merged 2026-10-20 | [#579](https://github.com/EmpoweredHouse/eh-os/issues/579); [#724](https://github.com/EmpoweredHouse/eh-os/pull/724); EmpoweredHouse/ehos-tools#324, EmpoweredHouse/ehos-tools#325, EmpoweredHouse/ehos-tools#333, EmpoweredHouse/ehos-tools#336, EmpoweredHouse/ehos-tools#340 (`ehos_platform` 0.5.3) |
| 2 · EHOS installs its own Traefik, in `ehos-ingress` | ☑ merged 2026-10-21 | [#762](https://github.com/EmpoweredHouse/eh-os/issues/762); [#783](https://github.com/EmpoweredHouse/eh-os/pull/783); EmpoweredHouse/ehos-tools#358, EmpoweredHouse/ehos-tools#359 (`ehos_platform` 0.6.0) |
| 2b · Servers made and switched without k3s's Traefik | ☑ merged 2026-10-21 | [#823](https://github.com/EmpoweredHouse/eh-os/issues/823); [#825](https://github.com/EmpoweredHouse/eh-os/pull/825) (EHOS 0.15.0); EmpoweredHouse/ehos-tools#378, EmpoweredHouse/ehos-tools#379, EmpoweredHouse/ehos-tools#380 (`ehosctl` 0.20.0, `ehos_platform` 0.7.0) |
| 3 · Applications' addresses in `ehos-addresses` | ☑ merged 2026-10-21 | [#828](https://github.com/EmpoweredHouse/eh-os/issues/828); [#829](https://github.com/EmpoweredHouse/eh-os/pull/829), [#833](https://github.com/EmpoweredHouse/eh-os/pull/833) (EHOS 0.16.0); EmpoweredHouse/ehos-tools#382, EmpoweredHouse/ehos-tools#383, EmpoweredHouse/ehos-tools#385 (`ehos_platform` 0.8.0, `ehosctl` 0.21.0) |
| 4 · Traefik reads only its two namespaces | ◐ | [#846](https://github.com/EmpoweredHouse/eh-os/issues/846); [#850](https://github.com/EmpoweredHouse/eh-os/pull/850); EmpoweredHouse/ehos-tools#388, EmpoweredHouse/ehos-tools#389 (`ehos_platform` 0.9.0, `ehosctl` 0.22.0), EmpoweredHouse/ehos-tools#392 (`ehos_platform` 0.10.0, `ehosctl` 0.23.0); [#934](https://github.com/EmpoweredHouse/eh-os/pull/934) |
| 5 · Upgrade an installation made the old way, and the pages | ☐ | — |

**Current:** step 4 is closing ([#846](https://github.com/EmpoweredHouse/eh-os/issues/846)).
4a, 4b and 4c are released: `ehos_platform` 0.10.0 and `ehosctl` 0.23.0 install a Traefik that
reads only its two namespaces, and eh-os pins them (#890). The pilot installation runs EHOS 0.17.0
or later. 4d, the controller access test and the pages, is
[#934](https://github.com/EmpoweredHouse/eh-os/pull/934). The second installation's address is
still in its environment's namespace, since its one-CPU node cannot schedule a grants Job (#892):
it must not be upgraded with `ehosctl` 0.23.0 or later until that is fixed. Next: #934 merged,
then step 5.

## Context

[D-117](../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md),
accepted on 19 October 2026, keeps the process that faces the internet away from EHOS's keys and
out of the path of what applications trust as EHOS: Traefik, installed by EHOS into
`ehos-ingress`, reads only that namespace and `ehos-addresses`, and passes the console's address
through by SNI to the governance plane, which ends its own TLS. cert-manager and CloudNativePG's
operator stay cluster-wide, counted as the platform.

It changes eh-os (the governance plane's listeners, the chart, the operator, the admission
policies, the local cluster) and ehos-tools (the installer's prerequisites, the local authority's
policy, the name rewrite, an upgrade that edits k3s's configuration over SSH). The steps are
ordered so that `main` of each repository stays installable and every installation can be
upgraded between any two of them: no step removes what an earlier release relies on before the
step that replaces it has shipped.

## Steps

### 1 · The governance plane ends the console's TLS itself

eh-os, with a small ehos-tools part.

- The governance plane listens for HTTPS on a port of its own, with its certificate from a Secret
  in `ehos-system` mounted into the pod and taken up when cert-manager renews it, without a
  restart; and for plain HTTP only to redirect. The redirect and HSTS follow the listener's own
  scheme; `X-Forwarded-Proto` is no longer read (`EhosWeb.Plugs.ForceSSL`).
- The chart makes the console's Certificate itself, from an issuer the installer names, in place
  of the Ingress annotation; the Secret keeps its name, `ehos-governance-tls`, which the installer
  waits for.
- The console's Ingresses give way to a Traefik `IngressRouteTCP` that passes its host through by
  SNI to the governance plane's TLS port, with a PROXY protocol v2 header naming each client, by
  which the governance plane holds each client to its share of connections and bounds its
  handshake (D-117's correction); the installer has k3s's Traefik keep clients' addresses
  (`externalTrafficPolicy: Local`, ehos-tools#324). On the bundled
  Traefik, which still reads every namespace, the route lives in `ehos-system`.
- The page for when EHOS is unavailable goes, since nothing can answer for the console's address
  over TLS but the governance plane: `unavailable.yaml`, its values and tests. P-7's wording, the
  server check's 503 step and `governance_stopped_test.exs` say what a client sees instead.
- Done when `tls_test.exs` finds the console's certificate served only by the governance pod,
  plain HTTP redirected and HSTS sent whatever `X-Forwarded-Proto` says, a renewed certificate
  served without a restart; and the closing test, the browser sign-in and `ehosctl` tests pass.

### 2 · EHOS installs its own Traefik, in `ehos-ingress`

ehos-tools mostly; eh-os for the local cluster. For clusters made from now on; a server is switched
in step 5, and until then no `ehosctl` carrying this step is released (#762).

- `EhosPlatform.Install.prerequisites/1` installs Traefik from its OCI chart, pinned by digest as
  cert-manager and CloudNativePG are, into `ehos-ingress`, with its CRDs. It still reads every
  namespace, so the console's route in `ehos-system` and the applications' Ingresses keep working
  until steps 3 and 4. It keeps the `traefik` IngressClass the chart's Ingresses name, takes over
  the entrypoints k3s's has (`web`, `websecure` on 8443), keeps clients' addresses itself
  (`externalTrafficPolicy: Local`, which replaces the `HelmChartConfig` of ehos-tools#324), and
  turns its dashboard and API off.
- On a cluster where k3s's Traefik still runs, the installer stops and says so, rather than
  installing a second one beside it.
- The name rewrite (`coredns-custom.yaml`) points at `traefik.ehos-ingress`, and the installer sets
  the chart's `environments.ingressController.namespace` to `ehos-ingress`, so an older chart
  installed by it (CI's Cluster job starts from the newest release) lets the applications' traffic
  in.
- The local cluster is made without k3s's Traefik: `--disable=traefik` among k3d's server arguments
  in `deploy/k3d/ehos.yaml`, and with it go the `helm-traefik` and `helm-traefik-crd` bindings to
  `cluster-admin`.
- Done when CI's Cluster job serves the console and an application through the new Traefik and
  every test passes, and `kubectl get clusterrolebindings` on that cluster has no `helm-traefik`.

### 2b · Servers made and switched without k3s's Traefik

`ehosctl` 0.19.0 carried step 2 before step 5 had landed (#762), and refuses every server: one made
before, and a new one, whose cloud-init still installs k3s's Traefik. So this step brings forward
from step 5 what a server needs.

- eh-os: `disable: [traefik]` in `deploy/tofu/cloud-init/k3s.yaml.tftpl`, released, so
  `ehosctl server up` makes a server the installer accepts. Its notes say it needs `ehosctl`
  0.19.0 or later, since an older one installs no Traefik.
- ehos-tools: on a server where k3s's Traefik runs, `ehosctl install` and `upgrade` switch it,
  in this order: `disable: [traefik]` added to `/etc/rancher/k3s/config.yaml` over SSH, k3s
  restarted, the bundled Traefik, its CRDs and its `helm-traefik` bindings waited for until gone,
  then EHOS's Traefik installed and the chart upgraded, which makes the console's route again. The
  addresses are down for minutes, as D-117 says. A k3d cluster is still refused.
- Done when a server made on Oracle with `ehosctl` 0.18.0, k3s's Traefik on it, is switched by the
  new `ehosctl` and serves the console and an application through EHOS's Traefik, with no
  `helm-traefik` binding left; and `ehosctl server up` with the released modules makes a server
  `ehosctl install` accepts. The pilot installation's server is switched after, in a window the user
  picks.

### 3 · Applications' addresses in `ehos-addresses`

eh-os mostly; ehos-tools first, for Traefik's values and the authority's policy. Today the operator
writes each public entry's Ingress, and cert-manager its certificate, in the environment's
namespace `ehos-env-<environment>`; the console is the `IngressRouteTCP` in `ehos-system`, which
this step leaves where it is (step 4 moves it). Traefik still reads every namespace, so both places
are served while an address moves.

- **ehos-tools, released first** as `ehos_platform` 0.8.0 and `ehosctl` 0.21.0:
  `allowExternalNameServices` on Traefik's Ingress provider, with an admission policy applied
  before it that admits an `ExternalName` Service only in `ehos-addresses` and `ehos-ingress`, and
  a refusal while one made before is elsewhere; and the authority's policy
  (`priv/manifests/local-ca.yaml`) admits a certificate in `ehos-addresses` whose names are each
  `<label>.<environment>.<domain>`, the environment read from the Certificate's
  `ehos.empowered.house/environment` label (cert-manager copies an Ingress's labels to the
  Certificate it makes for it) and checked as a DNS label. It still admits an environment's own
  namespace, so a release from before this step keeps its certificates; step 4 drops that.
- **The chart** makes `ehos-addresses`, labelled restricted and with no environment label, and gives
  the operator a Role there: Ingresses and Services written, Certificates read.
- **The operator** writes, for each public entry, an `ExternalName` Service naming
  `<entry's Service>.ehos-env-<environment>.svc.cluster.local` and an Ingress to it, of one name,
  in `ehos-addresses`. The name comes from the `EhosEnvironment`'s uid and the entry, so it never
  comes back for an environment made again under an old name. Both carry the managed-by,
  environment, application and environment-uid labels and the host's first label, set when made
  and never changed. The Ingress is classed by Traefik's `kubernetes.io/ingress.class` annotation,
  not `spec.ingressClassName`, which step 4's namespaced Traefik would ignore; it keeps the
  installation's other annotations (issuer, `websecure`, HSTS).
- **Moving an address**: the operator removes the entry's old Ingress and its certificate's Secret
  from the environment's namespace only once the new Certificate is Ready. So an upgrade serves
  every address throughout, and on a server whose `ehosctl` predates the policy, the new
  certificate is refused, the old address stays, and the deployment's status says why.
- **Removal**: a deployment's removal and an entry dropped from its spec remove the address from
  `ehos-addresses`; taking an environment down (D-100) removes every address carrying its uid
  before its namespace goes. The certificate's Secret goes with it: by cert-manager's
  `enableCertificateOwnerRef`, or a delete-only right of the operator's; which one is decided on
  the issue.
- **The policies** (`operator-admission.yaml`): an Ingress in `ehos-addresses` names one host,
  `<host label>.<environment label>.<domain>`, both labels DNS labels, and a backend Service of its
  own name; an `ExternalName` Service there names `<host label>.ehos-env-<environment label>.svc.cluster.local`
  (ehos-tools' policy admits none outside the two namespaces); neither changes its labels. A service account writes in
  `ehos-addresses` and `ehos-ingress` only as listed: the operator its Ingresses and Services in
  `ehos-addresses`; cert-manager its Certificates, CertificateRequests and their Secrets there;
  Traefik its Ingresses' status; Kubernetes' own controllers. People, through the installer and
  `helm`, are not limited.
- The architecture's pages that say where an address is (`reachability.md`, `certificates.md`,
  `operator-and-cluster-objects.md`) and a changelog line naming the `ehosctl` it needs follow in the
  same pull request; step 5 keeps the rest of the pages.
- Done when CI's Cluster job passes `ingress_test.exs`, `workload_test.exs` and `teardown_test.exs`
  with every address in `ehos-addresses` and none left in an environment's namespace; a cluster
  test has the policies refuse each case above, cert-manager's and CloudNativePG's service
  accounts among the writers; and `upgrade_test.exs` moves an address from the newest release with
  its certificate. On a real server: a throwaway one made with EHOS 0.15.0 and an application
  deployed, upgraded by the new `ehosctl` to the release that carries this step, its address
  served from `ehos-addresses` with no failed probe; the pilot installation after, in a window the
  user picks.

### 4 · Traefik reads only its two namespaces

ehos-tools and eh-os, in four pull requests. Today the console's routes (`IngressRouteTCP`, its
`ServersTransportTCP`, the plain-HTTP `IngressRoute`, and the `Ingress` made when TLS ends in front)
and the applications' HSTS middleware and redirect route (`application-https.yaml`) are in
`ehos-system`, and every address's Ingress names the middleware as
`ehos-system-ehos-application-hsts@kubernetescrd`. A namespaced Traefik would serve none of them.
So they move first, while Traefik still reads every namespace, and Traefik is narrowed after; a
release of either repository never relies on what the other has not yet shipped.

- **4a · ehos-tools, released** as `ehos_platform` 0.9.0 and `ehosctl` 0.22.0:
  `allowExternalNameServices` on Traefik's CRD provider too
  (`EhosPlatform.Install.prerequisite_releases/0`), so a TCP route in `ehos-ingress` can name the
  governance plane's Service through an `ExternalName` Service. The installer's `ExternalName`
  policy (`priv/manifests/external-names.yaml`) already admits `ehos-ingress`.
- **4b · eh-os**, pinning `ehos_platform` 0.9.0, released as EHOS 0.17.0, whose changelog names
  `ehosctl` 0.22.0:
  - The console's routes, the HSTS and redirect middlewares and the redirect route move to
    `ehos-ingress`. The console's routes name `ExternalName` Services there, naming the governance
    plane's Service in `ehos-system`; its `Ingress` is classed by `kubernetes.io/ingress.class`, as
    the addresses are, since a namespaced Traefik reads no IngressClass (#829).
  - The middleware's new name, `ehos-ingress-…@kubernetescrd`, in the chart's
    `ehos.applicationIngress` helper and the operator policy's exact-annotations rule; the operator
    rewrites each address's annotation on its next pass, as it applies the address whole.
  - A network rule for Traefik's pods in `ehos-ingress`: egress to DNS, the API server
    (`ehos.apiServerEgress`), environments' pods, and the governance plane's TLS and plain ports
    alone, so not its database, OpenBao or the log store. Environments' own rules already admit
    Traefik only to their exposed ports.
  - The other side, #778: an ingress rule on the governance pods admitting their TLS and plain
    ports from Traefik's pods alone (the `environments.ingressController` selector), so no other
    pod can forge the PROXY header that names a client. This closes #778.
- **4c · ehos-tools, released** as `ehos_platform` 0.10.0 and `ehosctl` 0.23.0:
  - Traefik's chart with `rbac.namespaced`, its Ingress provider watching `ehos-ingress` and
    `ehos-addresses`, its CRD provider `ehos-ingress` alone, and no IngressClass, since the chart
    then sets `disableClusterScopeResources`.
  - The authority's policy (`priv/manifests/local-ca.yaml`) stops admitting a certificate in an
    environment's namespace, where step 3 left none.
  - `ehosctl install` and `upgrade` refuse an EHOS older than 0.17.0, whose console a namespaced
    Traefik would not serve.
  - Released only once every installation runs EHOS 0.17.0.
- **4d · eh-os**, pinning `ehos_platform` 0.10.0: `test/cluster/controller_access_test.exs`, which
  asks the API server as each service account, as `operator_access_test.exs` does, the rest of
  D-117's Confirmation with it.
- Each policy and network rule is tried on a throwaway k3d cluster before its review is recorded
  (`.claude/review.md`).
- Done when CI's Cluster job passes on 4d with `controller_access_test.exs` finding Traefik refused
  Secrets in `ehos-system`, an environment's namespace and `kube-system`, and every other service
  account but those D-117 lists refused listing Secrets, creating pods and running commands in
  `ehos-system`, with no binding to `cluster-admin` naming a `helm-` account; a cluster test finds
  Traefik refused the governance database, OpenBao and the log store, and a pod in another
  namespace refused the governance plane's TLS port; `tls_test.exs`, `ingress_test.exs` and
  `upgrade_test.exs` pass. On the pilot installation, after each release: the console and every
  address answer with their certificates.

### 5 · Upgrade an installation made the old way, and the pages

- The chart's `environments.ingressController.namespace` defaults to `ehos-ingress` (#762); the
  switch of a server and its cloud-init moved to step 2b.
- The copy of the applications' HSTS middleware that step 4 keeps in `ehos-system`, for addresses
  the operator has not yet renamed during an upgrade, goes (#846).
- `upgrade_test.exs` upgrades an installation made before step 1 to the release that carries step
  4; the addresses are down for minutes, as D-117 says, and come back with their certificates.
- The architecture's pages (`certificates.md`, `reachability.md`, the trust boundary, the seams,
  what breaks), INSTALLING.md and DEVELOPMENT.md say what is built; the record's badge follows.
- The pilot installation's server is upgraded in a window the user picks.

## Not in this plan

- cert-manager's and CloudNativePG's reach (D-117 counts them as the platform), k3s's volume
  provisioner (#631), cookies under the console's domain (#632), a pause before a workload stops
  (#633), and the signing keys out of Secrets (D-117's option 5, a later record).
