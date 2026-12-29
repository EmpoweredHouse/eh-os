# The governance plane's trust boundary

<!-- generated: concept governance-plane-trust -->

**Maturity:** [Built](../../evidence/stage-5.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-26](../../adr/0026-one-image-two-roles.md), [D-33](../../adr/0033-credential-format-and-keys.md), [D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md), [D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md), [D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md), [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md), [D-118](../../adr/0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md), [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md), [D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md), [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md), [D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md), [D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md), [D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md), [D-249](../../adr/0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md), [D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)

**Known gaps:** [G-21](../../ADR.md#g-21), [G-23](../../ADR.md#g-23)

<!-- /generated -->

The governance plane is the part of EHOS that faces the world: it serves the console, the API and
agents, and signs people in. It is the most exposed part, so it is built to decide and record, and
to hold nothing that changes infrastructure itself ([D-26](../../adr/0026-one-image-two-roles.md)).
That holds for what it can do directly. It does not hold for what it can have done: a governance
plane under someone else's control is not contained
([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
This page states both halves, and what would contain it, which is only an idea.

![The governance plane writes EHOS's objects, writes secrets' values to OpenBao without reading them, signs every credential, reads the logs, and adds to its own audit record; the operator reads the objects and the values and makes each workload, held by admission; numbered connectors for what a compromised governance plane reaches through each](../img/trust.svg)

## What it holds

- **In the cluster**, it writes four of EHOS's five kinds of object, in its own namespace,
  and reads the fifth, a Resource (`templates/governance.yaml`). It writes a data session's object
  only with an end within the
  installation's ceiling, and with no finalizer, label or annotation of the operator's
  (`templates/governance-admission.yaml`, `test/cluster/session_role_test.exs`). It lists the
  nodes, the quotas and the metrics
  ([D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)),
  and the addresses' certificates in their namespace, on every installation
  ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), the `-addresses` Role in `templates/governance.yaml`). Where the
  data gateway runs, it also asks the cluster's API whose token a caller of its internal listener
  holds. Nothing else: no secret, no pod, no order or challenge of the certificates, not the status
  the operator
  writes.
- **In OpenBao**, it writes secrets' values and deletes them, and cannot read one
  ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)).
  Its policy there names nothing else
  ([`_openbao_config.tpl`](../../../deploy/charts/ehos/templates/_openbao_config.tpl)).
- **The key that signs every credential**, in its server alone
  ([D-33](../../adr/0033-credential-format-and-keys.md)).
- **The key that encrypts the secrets of second factors**, in its server alone, so its database
  alone gives nobody a person's codes ([D-257](../../adr/0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md),
  [`second_factor_key_test.yaml`](../../../deploy/charts/ehos/tests/second_factor_key_test.yaml)).
  It decrypts them to check a code, so a compromised governance plane reads them.
- **No key of NATS**, the server events between applications travel through. When the
  installation runs events, the operator makes and holds those keys, and the governance plane's
  pods cannot reach the server
  ([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md),
  `templates/events-nats.yaml`, `test/cluster/nats_test.exs`).
- **Its database.** Its server changes the tables that hold who may do what, and most others. To the
  audit record it can only add ([D-39](../../adr/0039-audit-record-of-platform-decisions.md)). It
  cannot write the list of migrations run, nor the trace that the database keeps of each change of
  rights ([D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)).
  Each start of its image first migrates the database as its owner.
- **What its pods are given**: a password for the log store's proxy, which reads every
  application's logs, EHOS's own and the security logs, and writes none
  ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)); the key that signs the console's sessions; the mail server's
  password where mail is set up; the client secret of the installation's GitHub App, from the
  Secret `ehos-github-app`, where the installation has one
  ([`_governance_env.tpl`](../../../deploy/charts/ehos/templates/_governance_env.tpl)); and, for its
  migrations, the database owner's
  ([logs and telemetry](../operation/logs-and-telemetry.md), the chart's
  [README](../../../deploy/charts/ehos/README.md)).
- **A network rule of its own.** Its pods reach the cluster's DNS and API, its database, OpenBao,
  the log store's proxy and the mail relay's port, and the internet only through a proxy that admits GitHub's
  token host, the license server's host, the hosts an installation adds to it, and the hosts it names
  for AI assistant clients to be listed on
  ([`governance-egress.yaml`](../../../deploy/charts/ehos/templates/governance-egress.yaml),
  [`egress_test.yaml`](../../../deploy/charts/ehos/tests/egress_test.yaml);
  [D-214](../../adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md)),
  by the name a tunnel is opened to and by the name its TLS asks for, so GitHub's API behind the
  same front end stays out
  ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md),
  [#692](https://github.com/EmpoweredHouse/eh-os/issues/692)); not another namespace's pods, the
  node or the cloud's metadata service. What it leaves open: the mail relay's port, to every public
  address unless the relay's are given; port 443 of each host the proxy admits, some of them run by
  others; the cluster's DNS; and whatever the installation adds in
  `governance.egress.extraRules`, which the chart applies as given
  ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)).
  In an installation with a GitHub App for linking accounts, the proxy admits `github.com` and
  `api.github.com` as well, which lets GitHub's API back in: a compromised governance plane could
  write to GitHub with a token of its own, or exchange a person's code for a token that reads who
  they are on GitHub. The app itself asks for no permission, so its secret reaches no repository
  ([D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md),
  [`egress_test.yaml`](../../../deploy/charts/ehos/tests/egress_test.yaml)).
  On an installation with public certificates, also port 53, UDP and TCP, of every public address:
  the rule is there for the company's name servers, but admits any server that listens there
  ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), `templates/governance-egress.yaml`).
  Of the cluster's pods, only those with the ingress controller's labels in its namespace reach the
  console's two listeners. Only the data gateway's and the MCP server's reach its internal listener
  ([`gateway.yaml`](../../../deploy/charts/ehos/templates/gateway.yaml)), and none its other ports.
  So no pod elsewhere can name a client of its
  choosing in the header that opens each connection, by which the governance plane holds each client
  to its share. A pod made in the ingress controller's namespace with those labels can. The node,
  and a pod on the node's network, also reach the listeners. None of EHOS's own components makes a
  pod on the node's network. Whoever may create a pod in a namespace that Pod Security does not
  restrict can make one. So can whoever may create an object that a controller makes into a pod: a
  Deployment, a CloudNativePG cluster or pooler, or a k3s Helm chart, among others. These include
  the installation administrator and any account that it gives that right. Some controllers that k3s
  and the installation bring can too, such as CloudNativePG's operator. EHOS's namespace and the
  ingress controller's are such namespaces. There, no service account, user or group of an
  installation as EHOS makes it may create a pod or a workload, other than those controllers', the
  node's and the administrator's ([the network and its
  boundaries](network.md#inside-the-cluster); `test/cluster/controller_access_test.exs`;
  [`ingress-controller.yaml`](../../../deploy/charts/ehos/templates/ingress-controller.yaml),
  `test/cluster/ingress_controller_test.exs`,
  [#778](https://github.com/EmpoweredHouse/eh-os/issues/778)).

## What no interface returns

This half of D-104 holds and is tested.

- **A secret's value.** No page, call or `ehosctl` command returns one, the administrator role's
  included, and none is in EHOS's database, its objects, its logs or its record. The governance
  plane's own role is refused reading OpenBao
  ([secrets](../operation/secrets.md)).
- **Keys and passwords.** No interface returns the key that signs credentials, an application's
  database passwords or the key it signs people in with, and the governance plane cannot read the
  last two directly. EHOS publishes only the public halves.
- **Another application's logs.** A read names one application in one environment, needs a role
  bound there, and is recorded. That narrowing is the governance plane's own code, so it holds
  against what a person asks, not against the governance plane
  ([logs and telemetry](../operation/logs-and-telemetry.md)).

## What a compromised one reaches

Whoever runs code in the governance plane, through a flaw or a stolen image, reaches every
application, without anything in EHOS saying so
([D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)):

1. **Any application, as any person.** It holds the key that signs every credential, so it issues
   one for anyone, with any capability
   ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)).
   It gives any principal any role in EHOS, since it writes the database that holds them. The
   database traces that change, and reports it unless the same transaction records an allowed decision, true or false
   ([D-266](../../adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)).
2. **Every application's secrets and data.** It writes a deployment of any application, in any
   environment, production included, with any allowed image and any command for its migrations.
   The operator checks what it is given only against what the governance plane wrote, and no
   promotion is among it, so it gives the workload that application's secrets and its database as
   the schema's owner. No image of its own is needed for that: EHOS's own image is always allowed,
   and the migrations' commands are the object's
   ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)). The migrations no longer get the
   secrets, which reach only the serving container, running its image's own command
   ([#576](https://github.com/EmpoweredHouse/eh-os/issues/576)); but it chooses that container's
   variables and their values, so nothing shows that the secrets need an image of its own either
   ([#644](https://github.com/EmpoweredHouse/eh-os/issues/644)). With an image of its own, the
   workload can also read the key its application signs people in with. It can also write a data
   session's object for any application's schema, with a verifier of its own, which gives a
   sign-in on that schema until the installation's ceiling
   ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)).
   It holds the installation's private key in its database
   ([D-212](../../adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md),
   [#2589](https://github.com/EmpoweredHouse/eh-os/issues/2589)), so it can install a license as the
   installation. While the chart names the license server, it also reaches it through its proxy,
   so it can register and report as the installation
   ([#2607](https://github.com/EmpoweredHouse/eh-os/issues/2607)), with any digest and commit of
   the image it runs. The license server only flags a build that no release has, and never refuses
   the report
   ([D-249](../../adr/0249-the-report-carries-the-digest-and-the-commit-of-the-image-ehos-runs-and-the-license-server-flags-a-build-no-release-has-for-staff-and-never-refuses.md));
   it does not yet read or compare them, so it flags nothing today
   ([ehos_license#55](https://github.com/EmpoweredHouse/ehos_license/issues/55)).
3. **Every log, and the oldest pushed out.** It reads every application's logs. It cannot write to
   the log stores with its credential ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)), but what it writes to
   its own output can push the oldest days of EHOS's own store out, OpenBao's audit among them. A
   workload it deploys can fill the node's disk, and then neither store keeps a new line
   ([D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md)).
4. **Its own record.** It adds rows under any person's name
   ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)); a compromised image rewrites the
   record, and the trace of changes of rights, at its next start, as the database's owner
   ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569), [G-21](../../ADR.md#g-21)).
5. **Little trace elsewhere.** What it writes to EHOS's objects bypasses EHOS's record. The cluster's
   audit log shows the write, under EHOS's own account and without its content
   ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)). An older server has the log once its administrator turns it on
   ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)). A flood of long requests can push that line
   out before EHOS copies it ([#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938)). What OpenBao and the operator log of it lands in the
   store it can flood.
6. **Destruction.** It takes environments down, drops an application's data through the migrations
   it names, overwrites a secret's value or deletes it with every earlier version, and can fill the
   server's disk by making enough environments and workloads: each pod is evicted alone past its own
   limit and each environment is held to its quota, but nothing bounds how many there are
   ([#624](https://github.com/EmpoweredHouse/eh-os/issues/624)). It sets any environment's quota
   within the chart's ceiling, down to nothing, so that no pod there starts again; it could already
   withdraw every deployment, so this is no new reach
   ([D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)). It has the operator drop
   any parked message, or deliver it again, in any environment; a workload it deploys already
   publishes as any application
   ([D-216](../../adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md)).
   It decides from when a new durable consumer reads, back to its stream's maximum age, and has
   the operator make a consumer again, dropping what it had not acknowledged, by writing a later
   grant's time; admission refuses a write that moves a consumer's time earlier, and the operator
   makes none again for an earlier time
   ([D-226](../../adr/0226-the-governance-plane-writes-since-when-each-grant-of-a-subscription-is-in-force-and-the-operator-starts-a-durable-consumer-there-and-makes-again-one-an-earlier-grant-made.md)).
7. **Mail from EHOS's address.** Where mail is set up, it holds the mail server's password, and
   sends mail as EHOS to anyone.
8. **A few ways to send it out**: the mail relay's port, open to every public address unless the
   relay's are given; port 443 of each host the egress proxy admits, among them the hosts the installation
   names for AI assistant clients, which others run, by default `claude.ai` and `chatgpt.com`
   ([D-219](../../adr/0219-ehos-knows-claude-ai-claude-code-and-chatgpt-whose-hosts-the-chart-names-by-default-and-an-assistant-s-client-may-prove-itself-with-a-key-its-document-names.md))
   ([`governance-egress.yaml`](../../../deploy/charts/ehos/templates/governance-egress.yaml)); and the cluster's DNS, which
   forwards to the internet's
   ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)).
   With public certificates, port 53 of every public address too, to any server that listens
   there, over UDP or TCP, in any protocol, not only DNS's
   ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)).

## What still holds it back

- **What any workload may be.** Admission policies and the namespaces' pod security admit only
  images from the allowed registry, pinned by digest; nothing privileged, nothing from the host,
  never root. The operator builds each pod, so an object cannot choose its security, its volumes or
  a cluster identity
  ([the operator](../operation/operator-and-cluster-objects.md)).
- **What it can touch directly.** It reads no secret of the cluster's but those given to its own
  pods, and nothing in OpenBao. It cannot start a pod,
  give itself a role in the cluster, run a command in a container, or change an admission policy.
- **Where it can connect inside.** The data's namespace and the environments' pods refuse it,
  except through the addresses every caller has, once a new pod's rules are in place
  ([G-23](../../ADR.md#g-23)). A service in the cluster with no rule on what reaches it, the
  controllers' among them, does not.
- **How much an environment may hold.** The operator holds every environment's quota to the
  ceilings the chart sets, whatever its object names, so it raises none beyond what whoever runs
  the server allowed, and writes the namespace's quota itself
  ([`Ehos.Operator.Environment`](../../../lib/ehos/operator/environment.ex),
  [D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
- **Who comes first.** No workload it deploys runs ahead of EHOS's own pods when the server runs
  short: the operator chooses a workload's class by its environment's type, and an admission policy
  refuses EHOS's own class in an environment, whoever creates the pod
  ([`operator-admission.yaml`](../../../deploy/charts/ehos/templates/operator-admission.yaml),
  `test/cluster/operator_access_test.exs`). It can still make an environment production, and put its
  workloads beside production's.
- **The machine.** Nothing it can write takes control of the server underneath, though it can
  exhaust it.

So the rules that hold every deployment hold what it has the operator make: which images, with what
privileges, and, once a pod's rules are in place, reaching what on the network. They do not hold
which application or environment a workload is deployed as, production included, which commands
its migrations run, or how many workloads it makes; nor what the governance plane signs, records,
or writes to OpenBao, nor what its workloads write to the logs.

## Others who reach as far

- **A compromised operator** reads every secret and every database password, and so every
  application's data; it cannot read the key that signs credentials
  ([the operator](../operation/operator-and-cluster-objects.md)). When the installation runs
  events, it holds the keys NATS trusts, so it can read and forge every application's events. In
  EHOS's namespace it reads only NATS's two Secrets and a copy of the NATS CA, by name
  (`templates/operator.yaml`, `test/cluster/operator_access_test.exs`).
- **Three controllers the installation brings**, cert-manager, its cainjector and CloudNativePG's
  operator, read every secret in the cluster, the key that signs credentials included. The first and
  the last also write every secret, so they can replace that key. CloudNativePG's operator can also
  run a command in any pod. D-117 counts them as the platform
  ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579),
  [#619](https://github.com/EmpoweredHouse/eh-os/issues/619)). Of the cluster's service accounts,
  only they, Kubernetes' own controllers and k3s's volume provisioner
  ([#631](https://github.com/EmpoweredHouse/eh-os/issues/631)) have a way to the secrets in EHOS's
  namespace that the cluster test asks of each: reading one, running code there or as one of its
  accounts, or binding a role there. A right limited to named objects, or one a controller acts on
  for whoever writes its own kind of object, is not asked
  ([#933](https://github.com/EmpoweredHouse/eh-os/issues/933)). EHOS's operator may bind its own
  role in any namespace, and admission refuses it in EHOS's ([the
  operator](../operation/operator-and-cluster-objects.md)). No `helm-` account holds the cluster's
  administration, as k3s's installer's did on a server whose Traefik is not yet switched
  ([#823](https://github.com/EmpoweredHouse/eh-os/issues/823),
  `test/cluster/controller_access_test.exs`).
- **The ingress controller** EHOS installs reads only its own namespace and the addresses': the
  addresses' routes and their certificates' keys, and no secret in EHOS's namespace, an
  environment's or `kube-system`, so not the key that signs credentials
  (`test/cluster/controller_access_test.exs`, [#846](https://github.com/EmpoweredHouse/eh-os/issues/846)). Where the governance plane ends the
  console's TLS itself, as the installer has it, it passes the console's HTTPS through unopened,
  holding neither its key nor what it carries. Its network rule lets it reach, in EHOS's namespace,
  only the console's two listeners, the data gateway and the MCP server: not EHOS's database,
  OpenBao or the log stores
  ([`ingress-controller.yaml`](../../../deploy/charts/ehos/templates/ingress-controller.yaml), `test/cluster/ingress_controller_test.exs`).
  It still sees every application's traffic and holds every address's key, and
  [#631](https://github.com/EmpoweredHouse/eh-os/issues/631) and [#632](https://github.com/EmpoweredHouse/eh-os/issues/632) stay open
  ([D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)).
  Where it is not yet confined it reads every secret, the console's key included: k3s's, on a
  server made from a release before 0.15.0 until it is switched ([#823](https://github.com/EmpoweredHouse/eh-os/issues/823)), and EHOS's on an
  installation not yet upgraded to confine it, or whose upgrade of it did not complete ([#846](https://github.com/EmpoweredHouse/eh-os/issues/846)).
- **A compromised MCP server** reaches less. It holds the assistant token of each person who calls it,
  for ten minutes, and each later call brings the next. With it, it can call what the applications
  open to assistants, as that person, without the confirmation an application asks for, and read the
  results. It cannot widen a credential
  ([reaching applications from an AI
  assistant](../authority/assistants.md#what-it-does-not-protect-against)).
- **The installation administrator** reaches everything with the cluster's own access, and can
  sign in from the server as any person not disabled: only the invitation is recorded, under no
  principal, and what they then do is recorded as that person
  ([who can act](../authority/principals.md)).
- **Whoever holds a backup** of the cluster's store with k3s's key, or of OpenBao with its seal key,
  holds what is in it: every secret given to a workload and the key that signs credentials are in
  the first ([secrets](../operation/secrets.md)). Whoever holds a copy of EHOS's database that
  `ehosctl server backup` wrote, with what opens it, reads that whole database.

## Containing it

Nothing contains a compromised governance plane today, and no record decides how. What it would
take, and what it would still leave, is in [containing a compromised governance
plane](governance-plane-containment.md).

Part of [Across the areas](../cross-cutting.md).
