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
| 3 · Applications' addresses in `ehos-addresses` | ☐ | — |
| 4 · Traefik reads only its two namespaces | ☐ | — |
| 5 · Upgrade an installation made the old way, and the pages | ☐ | — |

**Current:** step 2b is merged and released: EHOS 0.15.0 makes servers without k3s's Traefik,
and `ehosctl` 0.20.0 switches one made before with `--switch-traefik`; the pilot installation is
switched. Next is step 3, which is tightened here and gets its issue before it starts.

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

eh-os, with ehos-tools' local authority policy.

- The operator writes each public address in `ehos-addresses`: an Ingress classed by Traefik's
  annotation, and an `ExternalName` Service naming the address's own Service in its environment;
  named and labelled after the rows they stand for, never reused; removed when the environment is
  taken down (D-100).
- cert-manager issues the address's certificate there. The admission policies that tie a host and
  a certificate to an environment do it by the objects' labels, checked as a DNS label, and the
  operator's `ExternalName` to the address's own Service; who may write `ehos-addresses` and
  `ehos-ingress` is held by policy.
- Traefik's Ingress provider admits `ExternalName` Services.
- Done when `ingress_test.exs`, `workload_test.exs` and `teardown_test.exs` pass with the
  addresses moved, and the policies' refusals are tested.

### 4 · Traefik reads only its two namespaces

ehos-tools and eh-os.

- Traefik's chart with `rbac.namespaced`, its Ingress provider watching `ehos-ingress` and
  `ehos-addresses`, its CRD provider `ehos-ingress` alone; the console's route, the HSTS and
  redirect middlewares move to `ehos-ingress`.
- A network rule lets Traefik reach only DNS, the API server, the environments' exposed ports and
  the governance plane's TLS port.
- Done when `controller_access_test.exs`, as D-117's Confirmation describes, asks the API server as
  each service account and finds Traefik refused Secrets in `ehos-system`, an environment's
  namespace and `kube-system`.

### 5 · Upgrade an installation made the old way, and the pages

- The chart's `environments.ingressController.namespace` defaults to `ehos-ingress` (#762); the
  switch of a server and its cloud-init moved to step 2b.
- `upgrade_test.exs` upgrades an installation made before step 1 to the release that carries step
  4; the addresses are down for minutes, as D-117 says, and come back with their certificates.
- The architecture's pages (`certificates.md`, `reachability.md`, the trust boundary, the seams,
  what breaks), INSTALLING.md and DEVELOPMENT.md say what is built; the record's badge follows.
- The pilot installation's server is upgraded in a window the user picks.

## Not in this plan

- cert-manager's and CloudNativePG's reach (D-117 counts them as the platform), k3s's volume
  provisioner (#631), cookies under the console's domain (#632), a pause before a workload stops
  (#633), and the signing keys out of Secrets (D-117's option 5, a later record).
