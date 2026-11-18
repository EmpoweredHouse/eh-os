# The threat model

<!-- generated: concept threat-model -->

**Maturity:** [Decided](../../adr/0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-164](../../adr/0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md), [D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md)

<!-- /generated -->

The threat model says what EHOS protects, who could attack it, and, for each trust boundary, what
crosses it and what guards it. Each guard cites the code, the chart or the test that shows it holds,
or says "not verified". The other pages of this area describe each boundary from one part outward;
this page starts from the attacker and links them. The words in it are in the
[glossary](../glossary.md).

A change that alters a boundary changes its row in the same pull request. The review of a change
that touches a boundary reads it against its row, and a guard the change weakens is a finding. An
audit reads the whole model against each kind of attacker when a stage closes and at least every
8 weeks, and files each finding as an issue ([D-164](../../adr/0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md)).
The review of a change in eh-os reads the rows. The shared review method and the procedure of the
audit are not written yet ([ehos-tools#855](https://github.com/EmpoweredHouse/ehos-tools/issues/855)).
No audit has run yet.

## What EHOS protects

- **The key that signs every credential.** Whoever holds it acts in every application as anyone
  ([credentials and keys](../authority/credentials-and-keys.md)).
- **Each application's data**, in its own schema, and what happened in it, in its log
  ([where the state lives](where-state-lives.md)).
- **Secrets' values**, in OpenBao, and each application's database passwords and sign-in key
  ([secrets](../operation/secrets.md)).
- **Who may do what**: role bindings, people and their passwords, and the audit record, in EHOS's
  database ([roles and capabilities](../authority/roles-and-capabilities.md)).
- **What runs in production**: which image, under which manifest, reached only by a promotion that the
  process owner, or an administrator, approves ([promotion](../operation/promotion.md)).
- **The logs** of every application and of EHOS
  ([logs and telemetry](../operation/logs-and-telemetry.md)).
- **What installs EHOS**: its image, its chart and its server modules. The code of `ehosctl` and of
  the application template runs on a person's machine and in each application's CI
  ([releases and compatibility](../platform/releases-and-compatibility.md)).
- **The server and the cluster**, and the mail EHOS sends in the company's name.

## Who could attack it

| Attacker | What they start with |
| --- | --- |
| **An outsider on the internet** | The console's and each application's public address, and the email addresses of the company's people |
| **A signed-in person with a low role** | A session in the console, `ehos.console.use`, and credentials for the applications they hold a role in |
| **A compromised application** | Code that runs in one workload of one environment: its network, its secrets, its database, and the credentials of people who sign in to it |
| **A malicious pull request or dependency** | Code that CI runs with the repository's secrets, or that a release, an installation or an application's build takes in |
| **A compromised governance plane** | Code that runs in the part facing the internet. [Its own page](governance-plane-trust.md) says what it reaches; this page does not repeat it |
| **An insider with access outside EHOS** | The installation administrator, an account with write access to a repository, or a stolen token of either |

## The trust boundaries

Each row is one boundary. "Shown by" names the test that tries to break the guard; where there is
none, the row says "not verified". The issues named are weaknesses found while this page was drafted,
or earlier.

![People enter at the governance plane and the applications, a compromised workload reaches the cluster, and code enters through GitHub and a release.](../img/threat-model.svg)

Each number in the picture stands for a group of rows in the tables below. A label that says "not
verified", "partly verified" or "no guard" marks a group where a row says so.

1. The console, the log-in with its mailed links, and EHOS's API are the first three rows of
   "Where people come in". No test shows the CSRF protection. No limit stops a person who guesses
   passwords.
2. An application verifies a person's credential against EHOS's keys, with no call to EHOS. The
   cluster's controllers can read the key that signs it.
3. An application calls EHOS's sign-in, the people directory and mail with its own credential. It
   also grants roles for a person, by the grant rule of the version in force. Nothing ties that
   grant to an action of the person.
4. An application's pipeline, in its repository on GitHub, exchanges GitHub's token for the
   credential of a deployment identity. That credential reaches only ephemeral environments. A ref
   that the trust accepts can register any digest as its build.
5. In one environment, nothing stops a workload when it connects to another application. Only
   the applications whose service agreement holds connect to a utility service, and a utility
   service's pods connect to no other pod there. In the
   browser, one application's pages can set cookies for another's. Another environment and another
   application's schema each have a guard and a test.
6. A network rule guards EHOS's database, OpenBao and the log store. A workload has no service
   account token, and the network denies by default. No test tries either from a workload. A
   workload's logs go to the log collector, which attributes them from the pod.
7. A workload reaches a host outside through its own proxy, which checks the name in the request and
   in TLS.
8. The governance plane writes EHOS's objects to the cluster and secrets' values to OpenBao, and
   reads no value back. [Its own page](governance-plane-trust.md) says what a compromised one
   reaches.
9. Admission policies hold what the operator writes: namespaces, workloads, network rules and
   database roles.
10. A pull request runs in CI with the repository's secrets. A dependency enters the build. The
    application template enters each application. Text that an agent reads can lead it to merge.
    CI shows the guards of the first two; no test shows the last two.
11. The repository's rulesets decide who tags, and a tag never moves. The release job checks the
    commit of the tag. No test reads the rulesets or that check.
12. The installer checks the form of each digest and the checksum of each module. No test runs it
    against a changed release.

The installation administrator is not in the picture. Their access to the cloud, the server and the
cluster is outside EHOS, by design. Two rows are not in the picture either. The provider's firewall
admits SSH only from the addresses that `ehosctl server up` is given or finds. Where the console
is behind the ingress controller, its listeners admit, of the cluster's pods, the ingress
controller's. The node, and whoever may make a pod or a workload in a namespace without Pod
Security, can reach them too. The rows of a database outside the installation are not in the
picture yet; they run behind a development flag.

### Where people come in

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| Internet to the console | A session cookie, forms, LiveView sockets | CSRF protection and a CSP in the browser pipeline; each page names a capability on mount (`EhosWeb.Authorize`) | `test/ehos_web/authorize_test.exs`, "every console page names a capability"; `console_access_test.exs`; `page_controller_test.exs`, "GET / forbids scripts and frames from any other origin". Not verified for CSRF | [#632](https://github.com/EmpoweredHouse/eh-os/issues/632), [#1386](https://github.com/EmpoweredHouse/eh-os/issues/1386); the refusals of a person that the API row names, bounded or not, reach the console's pages the same way |
| Internet to the log-in and the mailed links | An email address and a password, a link's token | A link is used once and expires: a sign-in link after 15 minutes, a reset link after 60, an invitation after 7 days. Resets are limited per hour | `password_reset_test.exs`, for reset links | Not verified for passwords: nothing limits guesses ([#1385](https://github.com/EmpoweredHouse/eh-os/issues/1385)) |
| A person or `ehosctl` to EHOS's API | A credential for EHOS's audience, JSON | `EhosWeb.Plugs.APIAuth`, then the context's own check; a rate limit per group of routes | `me_controller_test.exs`, "a credential for another audience is not accepted" | [#1388](https://github.com/EmpoweredHouse/eh-os/issues/1388): two routes with no limit; [#1521](https://github.com/EmpoweredHouse/eh-os/issues/1521): a person's refused change of role bindings, environment templates or resources is a row each time. Where a person's refusals are bounded, one past the bound leaves no row, and the bound does not name the application or environment |
| An application to EHOS's sign-in | A code, a signed client assertion, a credential per application | A redirect URI that is exactly one of the client's addresses, PKCE, nonce, the granted set ([application sign-in](../authority/application-sign-in.md)) | `test/ehos_web/sign_in/authorize_test.exs`, `token_test.exs` | |
| The operator to the governance plane, about a mapped domain | `status.domains` and `status.lastAvailable` of an `EhosDeployment` | They move a mapping's state; only the governance plane's DNS check marks it switched and makes sign-in accept the domain, kept by entry and domain, with only the fields read, and only from a status about a deployment of that application and environment ([application sign-in](../authority/application-sign-in.md)) | `test/ehos/domains/progress_test.exs`, `test/ehos/domains_test.exs`, `test/ehos/deployment_status_test.exs` | A compromised operator can hold a removal at a step, which keeps the domain accepted while its DNS agrees. The DNS of a switched domain is checked once an hour: while the checker keeps to that, a record taken over keeps the domain accepted for about 2 hours, and name servers that stop answering for about 6. Name servers that give the checker the correct record and others a different one keep it accepted |
| A credential to an application | A signed token for one audience, 10 minutes | The application verifies it alone, against EHOS's keys ([where a permission stops something](../authority/enforcement-points.md)). `eh_os_contract_auth` refuses its development key ([on a developer's computer](../authority/application-sign-in.md#on-a-developers-computer)), and the test's trust of `pin_keys` outside Mix's test environment, in a Mix release, and in each container EHOS starts for an application, from the variables EHOS sets there | `test/cluster/first_deployment_test.exs`, `test/cluster/isolation_test.exs`; `test/ehos/operator/workload_test.exs`, "the variables (D-56)"; in eh-os-contract v0.14.2, [`development_refusal_test.exs`](https://github.com/EmpoweredHouse/eh-os-contract/blob/v0.14.2/packages/eh_os_contract_auth/test/development_refusal_test.exs), [`development_release_test.exs`](https://github.com/EmpoweredHouse/eh-os-contract/blob/v0.14.2/packages/eh_os_contract_auth/test/development_release_test.exs), [`pin_keys_refusal_test.exs`](https://github.com/EmpoweredHouse/eh-os-contract/blob/v0.14.2/packages/eh_os_contract_auth/test/pin_keys_refusal_test.exs) | [#579](https://github.com/EmpoweredHouse/eh-os/issues/579): the key is readable by the cluster's controllers |
| An application to the people directory and mail | Its own credential; a people agreement or a mail agreement, checked on each call | `APIAuth` admits a workload on these routes and the API's discovery document, and on no other route | `workload_people_api_test.exs`, `workload_mail_api_test.exs` | |
| An application granting for a person | The person's credential, exchanged for a one-minute one | The grant rule of the version in force | `sign_in/person_exchange_test.exs`, `grant_api_test.exs` | [#1387](https://github.com/EmpoweredHouse/eh-os/issues/1387): nothing ties the exchange to the person's action |
| A pipeline to EHOS | GitHub's token, exchanged for a credential that reaches only ephemeral environments, and registers builds | The trust names the repository by GitHub's ids, the ref, the workflow ([deployment identity](../operation/deployment-identity.md)) | `deployment_identities/exchange_test.exs`, `deployment_identity_api_test.exs` | [#563](https://github.com/EmpoweredHouse/eh-os/issues/563); [#1088](https://github.com/EmpoweredHouse/eh-os/issues/1088): a trust that accepts pull requests cannot also require a protected `main`. A ref the trust accepts can register any digest as its build ([builds](../operation/builds.md)). [#1574](https://github.com/EmpoweredHouse/eh-os/issues/1574): a trust that names a workflow refuses a workflow the repository calls from another repository, so a utility service's pipeline, a shared workflow of ehos-tools, runs under a trust that names none, which admits every workflow of its repository on an accepted ref |
| One application's pages to another's, in the browser | Cookies set for the installation's host | None | Not verified | [#1389](https://github.com/EmpoweredHouse/eh-os/issues/1389), [ehos-tools#856](https://github.com/EmpoweredHouse/ehos-tools/issues/856) |
| `ehosctl` to the data gateway | One WebSocket per database connection, at the gateway's own address, carrying the bytes of TLS between the client and PostgreSQL | TLS 1.3 that fails without a client certificate for a P-256 key; the governance plane resolves a tunnel only for the session's key and its person's role bindings, and names the one instance it goes to; a session's tunnels bounded by its role's connection limit; one request per connection, and at each gateway pod bounds on each source address's connections and requests and on its tunnels (`Ehos.Gateway.Router`, `Ehos.Gateway.Settings`). The client verifies the gateway against a CA it kept from its first login ([D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md), [D-179](../../adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md), [D-181](../../adr/0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md)) | `test/ehos/gateway_test.exs`, `test/ehos/data_access/gateway_test.exs`, `test/cluster/data_gateway_test.exs` | A first login on a machine trusts the gateway CA and the data CA it is given |
| Internet to the server's SSH | An SSH session, and the tunnel to the cluster's API inside it | The provider's firewall admits port 22 only from the addresses that `ehosctl server up` is given or finds, each `/16` or narrower ([the network](network.md#from-the-internet-to-the-server)). The server accepts the operator's key. The cloud's image, not EHOS, turns password login off | `tofu test` in each server module, which refuses a wider block; `mix ehos.server.check` shows SSH open to its own machine. Not verified that SSH refuses other addresses, nor that only the key logs in | [#1505](https://github.com/EmpoweredHouse/eh-os/issues/1505). Not every module has made and removed a real server ([the network](network.md#where-what-runs-falls-short)) |

### Inside the cluster

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| A workload to another application in its environment | Any connection | None: the namespace admits itself ([reachability](../application/reachability.md)) | Nothing to test | [G-2](../../ADR.md#g-2), [G-19](../../ADR.md#g-19) |
| A utility service to another workload in its environment | Nothing intended | The environment's rules give a utility service's pods no way to the other pods there, told by a label that admission lets only the operator and its workloads' controllers set or remove ([the operator's network rules](../operation/operator-and-cluster-objects.md#the-network)) | `test/cluster/utility_service_test.exs` | [G-23](../../ADR.md#g-23). DNS, the log collector and the ingress controller stay open ([G-1](../../ADR.md#g-1)) |
| A workload to a utility service in its environment | A connection to the ports it serves, with no credential and no TLS | A rule the operator writes per utility service admits only the workload pods of the applications whose service agreement holds, by the application's and the workload's labels, which admission lets only the operator and its workloads' controllers set ([the operator's network rules](../operation/operator-and-cluster-objects.md#the-network)). A person who may deploy the service there gives and withdraws the service agreement, recorded ([kinds of workload](../application/workload-kinds.md)); a withdrawal reaches the rule while the service's rollout is stalled too ([D-185](../../adr/0185-a-stall-belongs-to-the-decision-so-the-governance-plane-writes-the-service-agreements-and-mapped-domains-that-hold-into-a-stalled-object-and-the-operator-takes-callers-from-the-spec-when-it-puts-one-back.md)) | `test/cluster/utility_service_test.exs`, `test/ehos/services/agreements_test.exs`, `test/ehos/operator/workload_test.exs`, `test/ehos/operator/deployment_controller_test.exs` | Admission does not hold this rule, only the peers a rule admits out (D-136); the node, a pod on its network and a new pod's first moment ([G-23](../../ADR.md#g-23)); a network plugin that enforces no rule; a connection open at a withdrawal stays open; a withdrawal during a stalled rollout is shown by unit tests only, waits for the operator's next pass on an object it stalled before it named the stalled deployment, and waits while the object cannot be read ([#1611](https://github.com/EmpoweredHouse/eh-os/issues/1611)). The service cannot tell its callers apart |
| A workload to another environment | Only public addresses, through the ingress controller | Deny by default; the credential's audience names its environment | `test/cluster/environment_test.exs`, `isolation_test.exs` | [G-23](../../ADR.md#g-23), [#916](https://github.com/EmpoweredHouse/eh-os/issues/916) |
| A workload to another application's schema | SQL to a shared instance | A role per schema; egress only to its bound instance | `test/cluster/binding_test.exs`, `data_test.exs` | [#577](https://github.com/EmpoweredHouse/eh-os/issues/577) |
| A workload to EHOS's database, OpenBao and the log store | Nothing intended | A network rule on each, in EHOS's namespace | Not verified from a workload ([#1391](https://github.com/EmpoweredHouse/eh-os/issues/1391)) | [G-23](../../ADR.md#g-23) |
| A workload to the cluster's API, the node and the metadata service | Nothing intended | No service account token; deny by default | Not verified from a workload ([#1391](https://github.com/EmpoweredHouse/eh-os/issues/1391)) | |
| A workload to the internet | A tunnel through its own proxy, to a host it names; and an application's data, through a utility service it calls, to a host that the service names and the application's own authority does not | The proxy checks the name in the request and in TLS ([hosts outside](../operation/hosts-outside.md)). For a utility service's hosts, a service agreement holds only once a person who may approve for the application agrees to them, shown the hosts, and a promotion that adds one is approved only by someone who may approve for each caller ([kinds of workload](../application/workload-kinds.md)) | `test/cluster/application_egress_test.exs`, `test/cluster/utility_service_test.exs`, `test/ehos/services/application_side_test.exs`, `test/ehos/service_hosts_promotion_test.exs` | [G-1](../../ADR.md#g-1), [#897](https://github.com/EmpoweredHouse/eh-os/issues/897), [#920](https://github.com/EmpoweredHouse/eh-os/issues/920), [#1390](https://github.com/EmpoweredHouse/eh-os/issues/1390): no proxy line is kept. A utility service's proxy bounds the hosts and ports, not what the service sends there of what a caller gave it, and the host sees the service, not the caller; a promotion's approver who may approve for every caller passes the check, so the review alone makes it a decision ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)); hosts are measured against the version in force ([#931](https://github.com/EmpoweredHouse/eh-os/issues/931)) |
| A workload to the log collector | Log lines and traces it labels itself | The collector attributes them from the pod, not from what it claims | `test/cluster/telemetry_test.exs` | [#458](https://github.com/EmpoweredHouse/eh-os/issues/458) |
| The cluster's pods and the node to the console's listeners | Connections to the TLS listener, whose first header names the client, which the governance plane believes. Where the governance plane ends TLS, the plain listener only redirects | Where the console is behind the ingress controller, the governance plane's network rule admits only pods with the ingress controller's labels in its namespace ([`ingress-controller.yaml`](../../../deploy/charts/ehos/templates/ingress-controller.yaml), [the network](network.md#inside-the-cluster)) | `test/cluster/ingress_controller_test.exs`; `controller_access_test.exs`, for who may make a pod in that namespace | The node, and a pod on its network, are not filtered. A pod with those labels in that namespace is admitted, and so is code that runs in the ingress controller. That namespace has no Pod Security ([ehos-tools#897](https://github.com/EmpoweredHouse/ehos-tools/issues/897)). Some ways to make a pod are not asked ([#1503](https://github.com/EmpoweredHouse/eh-os/issues/1503)) |
| The governance plane to the cluster and OpenBao | EHOS's objects, a data session's among them; secrets' values, written and never read | Its role in the cluster and in OpenBao ([its trust boundary](governance-plane-trust.md)). Admission holds a data session it writes to an end within the installation's ceiling and to no mark of the operator's, and lets it move the end alone ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)). Its client of OpenBao follows no redirect, so its token goes to no other host | `test/cluster/governance_access_test.exs`, `session_role_test.exs`, `secret_store_test.exs`, "a redirect is not followed" | [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md); a compromised governance plane writes a session on any schema with a verifier of its own, as [D-115](../../adr/0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md) already concedes it reaches every application |
| The operator to the cluster | Namespaces, workloads, network rules, database roles | Admission policies on what it writes ([the operator](../operation/operator-and-cluster-objects.md)) | `operator_access_test.exs`, `environment_network_test.exs` | [#915](https://github.com/EmpoweredHouse/eh-os/issues/915) |
| The operator to the data instances, about a data session | A session's role, through CloudNativePG: a sign-in until the session's end, as a member of one group role of its schema | Admission admits a session's role only with exactly one group of the schema its label names, three connections, no other attribute, an end at most the installation's ceiling after its creation, no change but its end, and its deletion only once ended ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)) | `test/cluster/session_role_test.exs` | A compromised operator can make a session's role on any schema with a verifier of its own, make it again at its end, and replace a live session's verifier, which its own check of CloudNativePG's status then ends but nothing outside it does; it already reads every application's database password ([reaching an application's data](../operation/data-sessions.md)). |
| The keeper to the data instances | A connection to every pod of each instance, as `ehos_keeper`, which can end any connection but a superuser's, and drops what an ended session's role owns while the operator lends it that role | A client certificate CloudNativePG issues and no password; `pg_hba` admits the role from the keeper's pods alone; admission admits the role only with its two predefined roles, at most one session's role, 3 connections and nothing on a schema, and never its deletion; network rules let the keeper reach the instances on port 5432 and no other port of theirs, and the keeper holds no token for the cluster's API and listens on no port ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)) | `test/cluster/keeper_test.exs`, `deploy/charts/ehos/tests/keeper_test.yaml`, `data_test.yaml` | A compromised keeper, or whoever holds its certificate on its pod, can end every application's and replication's connections on every instance. A compromised operator can lend it a session's role that has not ended, so whoever also holds the certificate holds that session's group. The keeper's pod shares the rules of the namespace's pods that belong to no instance: it reaches DNS, the API server and those pods, and they reach it |
| The data gateway to the governance plane | A tunnel's session identifier and the fingerprint of its client's key; each pod's open tunnels and closes, at each of its checks, with when the pod took the report by its own clock | A listener of its own over TLS from the gateway CA, which admission holds to the gateway's certificate and the listener's; admitted only from the gateway's pods, which takes the gateway's projected token as the API server reviews it, on a database pool of its own with each query bounded below the gateway's wait ([D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)) | `test/ehos_web/internal/router_test.exs`, `test/cluster/data_gateway_network_test.exs`, `deploy/charts/ehos/tests/gateway_test.yaml` | A compromised gateway can tell which session identifiers exist, hold the slots of a session whose identifier it knows by reporting its tunnels open, and release another pod's slots by naming that pod; a time far ahead stops that pod's reports from releasing what they leave out, for an hour at most, while those slots still lapse. It reads nothing of a session's data. Admission's refusal of a third certificate from the gateway CA is not verified on a cluster. Admission reads the gateway's name from a ConfigMap in `ehos-system`, so that a move to another host passes in one upgrade: whoever may write ConfigMaps and the gateway's Certificate there may choose that name, which still starts with `data.` and so is never the internal listener's ([D-186](../../adr/0186-the-gateway-ca-s-admission-reads-the-gateway-s-host-from-a-configmap-the-chart-writes-so-that-a-move-to-another-host-is-admitted-in-one-upgrade.md)) |
| The data gateway to the data instances | A session's connection, opened only to the instance the governance plane named for it, carrying TLS the gateway cannot read | Network rules let the gateway reach the instances on port 5432 alone, DNS and the internal listener, and nothing else; it holds no token for the cluster's API, no password and no access to OpenBao ([D-149](../../adr/0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)) | `test/cluster/data_gateway_network_test.exs`, `deploy/charts/ehos/tests/gateway_test.yaml` | A compromised gateway can deny an instance with connections that never sign in ([#1071](https://github.com/EmpoweredHouse/eh-os/issues/1071)), and, with an instance's key, read the sessions to it |
| OpenBao to the data instances | Nothing intended: OpenBao keeps secrets' values and mounts no database engine | No network rule admits OpenBao to `ehos-data`, and OpenBao's own rule lets it reach only DNS and the API server | `deploy/charts/ehos/tests/openbao_test.yaml`, `data_test.yaml` | |
| Whoever holds the Secret `ehos-sessions-<instance>` to every schema on that instance | Nothing intended once CloudNativePG has applied the operator's change: the managing role `ehos_sessions`, which 0.24.0 to 0.28.0 made and gave every schema there, then has no password and cannot sign in | The operator writes the role disarmed on every instance and drops it once the grants take back what it holds; admission admits it only disarmed ([D-171](../../adr/0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)) | `test/cluster/sessions_role_test.exs`, `operator_data_access_test.exs` | Until CloudNativePG applies the change, the role signs in as before. A schema kept from a removed deployment, or a restore from a backup of those versions, keeps the role, disarmed, until the installation administrator runs the guide's statement. A connection open before the upgrade, and a role someone made with the role's password, stay until the administrator ends them; nothing records which roles it made |

### To a database outside the installation

Decided ([D-170](../../adr/0170-a-postgresql-database-outside-the-installation-is-a-resource-the-chart-lists-provisioned-by-a-job-as-a-managing-role-that-is-no-superuser-and-reached-only-at-the-address-ranges-the-chart-names.md), [D-187](../../adr/0187-a-hook-before-the-upgrade-refuses-moving-a-bound-database-outside-the-installation-the-hourly-check-takes-back-a-former-administrator-role-s-grants-and-the-database-s-administrator-drops-kept-data.md)) and built: the check
of the database, a deployment's schema and roles there, what an ephemeral environment's teardown
drops there, the refusal of an upgrade that moves a database a resource binding names, and the
admission of the rules and Jobs, behind a development flag of the chart until the check is settled
on Cloud SQL and RDS. The check before an upgrade, which signs in to EHOS's own database as its
owner, and the operator's right to delete a database's Resource object are in every installation.

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| A workload to a database outside the installation | SQL over TLS, directly to the address ranges the chart lists | A rule the operator writes with those ranges and the database's port, which admission holds to the chart's list; a role per schema; the authorities the chart names for that resource ([resources and schemas](../operation/resources-and-schemas.md#a-database-outside-the-installation)) | The rule, its admission and a bound workload's reach: `test/cluster/external_resource_test.exs` | The operator can open a listed range in any environment. A bound workload reaches whatever else answers in a listed range on that port, EHOS's own database among it where that is on the same server or subnet. Two resources on one server or subnet are kept apart by passwords alone, which stand against a workload and not against the operator, which can replace one. A leaked password works from wherever the provider's network admits. In a new pod's first moment any pod on the node reaches the database's port, and TLS and the roles' passwords are what stands ([G-23](../../ADR.md#g-23)) |
| A Job of EHOS to that database | A connection as that database's managing role, which makes and drops roles and schemas in one database | The installation administrator makes the role no superuser, with no predefined role; a check on a schedule reports whether it is so, on the operator's word. Admission holds the Job to the pod EHOS's code makes. Neither the governance plane nor the operator reads the role's password | The check, the provisioning and their admission: `test/cluster/external_resource_test.exs`, `test/ehos/operator/resource_check_test.exs`, `test/ehos/operator/provision_test.exs`; the drop of roles only so marked, and of none that owns anything: `test/ehos/operator/provision_removal_test.exs`, `provision_transaction_test.exs` | The managing role reaches every schema on that database, and so does a role the chart names to grant the group roles. The password is a lasting credential that the cluster's administrator and the controllers that read every Secret can read ([D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)). A compromised operator can run the Job for a resource binding nobody decided, make roles and schemas there, and replace a role's password; what a Job drops is held by the Job's own code, not by admission. The operator also says whether a binding's data is dropped with its deployment, which marks the roles the Job makes as ones to drop: a binding it provisions first can be marked so, though a later removal drops no role that owns anything, and no schema but by its owner role. It can also give a kept binding's roles passwords of its choice and then run the reclaim Job as its owner role, which drops that kept data ([#1683](https://github.com/EmpoweredHouse/eh-os/issues/1683)). It can delete a database's Resource object, which holds every provisioning there until the next upgrade writes it again. A role that is no longer the one the chart names to grant the group roles keeps them, and what it granted with them, until a check takes them back: within the hour while every line of the check passes, and not while one fails. It takes back only the groups of a schema in that database that their owner role owns: a group whose schema a removal dropped while its roles stay keeps the role, and what it granted, and a deployment provisioned again under the same name reuses that group with its members ([#1708](https://github.com/EmpoweredHouse/eh-os/issues/1708)). Before an upgrade, a Job of the chart signs in to EHOS's own database as its owner, as the migrations do, and reaches only DNS and that database (`deploy/charts/ehos/tests/upgrade_check_test.yaml`). When that database does not answer, or the Secrets the Job signs in with are not there yet, it checks nothing, and a move reaches the operator; only the new governance plane is held. The operator reads each Job's result from its pod's log, a right Kubernetes cannot narrow to that pod: it reaches the log of every pod in the data's namespace, each instance's among them, with the text of a statement that failed there, an application's or a person's in a data session |
| A person to that database | Whatever the provider admits | None in EHOS, by decision: the provider's identities, its way in and its log | Not applicable | No role binding gives or takes it, the audit record holds none of it, and a deployment does not end the connection |

### Where EHOS is built and installed

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| A pull request to CI | Its code and workflows, run with the repository's secrets | No forks; tokens minted read-only for an hour; actions pinned by commit | `.github/workflows/ci.yml`, zizmor and actionlint in CI | [#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394): the App's key reaches a branch; the `Cluster gate` that [D-176](../../adr/0176-a-required-cluster-gate-holds-a-pull-request-that-touches-what-cluster-installs-or-runs-until-its-cluster-passes-and-its-merge-starts-cluster-on-main.md) has `main` require holds against a mistake only: a pull request runs its own workflow, so it can change the jobs that post it, and admins bypass the ruleset. Not verified: no test reads that ruleset, and the status must come from GitHub Actions alone |
| A dependency to the build | Hex packages, actions, base images, Helm | The lock, digests, `deps.audit`, `hex.audit`, Trivy | `mix check`; the Docker and Helm pins | [#116](https://github.com/EmpoweredHouse/eh-os/issues/116) |
| A commit to a release | The image, the chart, the server modules, by digest | Only an administrator tags and a tag never moves, by the repository's rulesets; the release job checks the tag's commit (`.github/workflows/release.yml`) | Not verified: no test reads the rulesets or the commit check | [#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393): no review is required; [#360](https://github.com/EmpoweredHouse/eh-os/issues/360) |
| A release to an installation | `release.json` and what it names | The installer checks each digest's form and each module's checksum ([installation](../platform/installation-and-upgrade.md)) | Not verified against a changed release ([#1392](https://github.com/EmpoweredHouse/eh-os/issues/1392)) | [#1392](https://github.com/EmpoweredHouse/eh-os/issues/1392) |
| The application template to every application | Installer code on a person's machine, and CI workflows that hold a deployment identity | Its tags never move; the lock pins the commit ([the application template](../platform/application-template.md)) | Not verified | [#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393), [#1392](https://github.com/EmpoweredHouse/eh-os/issues/1392): the same holds for ehos-tools |
| Text a session reads to an agent that may merge | Release notes, issues, comments, logs | One hook, which checks that a review was recorded | Not verified | [#1395](https://github.com/EmpoweredHouse/eh-os/issues/1395) |
| The installation administrator | The cloud's, the server's and the cluster's own access | None inside EHOS, by design ([`ehosctl`'s planes](../platform/ehosctl-planes.md)) | Not applicable | [#579](https://github.com/EmpoweredHouse/eh-os/issues/579) |

## How parts combine

A weakness that one change does not make can come from two boundaries together. While this page was
drafted, three such paths were found:

1. **One person to every installation.** `main` takes a push with no review, and CI builds an
   image of every commit on it. A release needs no second person
   ([#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393)). A published release can be
   changed ([#1392](https://github.com/EmpoweredHouse/eh-os/issues/1392)).
2. **Outside text to a merged change.** A dependency's notes reach an agent that merges on green
   into a `main` that requires no review
   ([#1395](https://github.com/EmpoweredHouse/eh-os/issues/1395)). A branch reads a key that
   reaches the other repositories ([#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394)).
3. **One application to another's people.** An application plants a cookie for another
   application ([#1389](https://github.com/EmpoweredHouse/eh-os/issues/1389)). A compromised one
   grants, for anyone signed in to it, the roles that the person's own roles may grant
   ([#1387](https://github.com/EmpoweredHouse/eh-os/issues/1387)). No proxy line shows what it
   sent out ([#1390](https://github.com/EmpoweredHouse/eh-os/issues/1390)).

## What it does not cover yet

- **Denial of service** beyond the limits named on each row. The server's disk, one application
  that stalls a shared instance, and a flood of logs are in
  [#624](https://github.com/EmpoweredHouse/eh-os/issues/624),
  [#577](https://github.com/EmpoweredHouse/eh-os/issues/577) and
  [#458](https://github.com/EmpoweredHouse/eh-os/issues/458).
- **Events between applications**, which are not built
  ([event delivery](../system/event-delivery.md)).
- **A person's data session** from a released client: `ehosctl db connect` and `db tunnel` are not
  built ([data sessions](../operation/data-sessions.md)).
- **Repository and organization settings** that only an organization's administrator can read,
  such as the CI App's permissions.

Part of [Across the areas](../cross-cutting.md).
