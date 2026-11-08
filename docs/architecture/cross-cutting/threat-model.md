# The threat model

<!-- generated: concept threat-model -->

**Maturity:** [Decided](../../adr/0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-164](../../adr/0164-eh-os-keeps-a-threat-model-in-its-architecture-reviews-a-change-that-touches-a-trust-boundary-against-it-and-audits-the-whole-system-against-it-on-a-schedule.md)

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

### Where people come in

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| Internet to the console | A session cookie, forms, LiveView sockets | CSRF protection and a CSP in the browser pipeline; each page names a capability on mount (`EhosWeb.Authorize`) | `test/ehos_web/authorize_test.exs`, "every console page names a capability"; `console_access_test.exs`; `page_controller_test.exs`, "GET / forbids scripts and frames from any other origin". Not verified for CSRF | [#632](https://github.com/EmpoweredHouse/eh-os/issues/632), [#1386](https://github.com/EmpoweredHouse/eh-os/issues/1386) |
| Internet to the log-in and the mailed links | An email address and a password, a link's token | A link is used once and expires: a sign-in link after 15 minutes, a reset link after 60, an invitation after 7 days. Resets are limited per hour | `password_reset_test.exs`, for reset links | Not verified for passwords: nothing limits guesses ([#1385](https://github.com/EmpoweredHouse/eh-os/issues/1385)) |
| A person or `ehosctl` to EHOS's API | A credential for EHOS's audience, JSON | `EhosWeb.Plugs.APIAuth`, then the context's own check; a rate limit per group of routes | `me_controller_test.exs`, "a credential for another audience is not accepted" | [#1388](https://github.com/EmpoweredHouse/eh-os/issues/1388): two routes with no limit |
| An application to EHOS's sign-in | A code, a signed client assertion, a credential per application | A redirect URI that is exactly one of the client's addresses, PKCE, nonce, the granted set ([application sign-in](../authority/application-sign-in.md)) | `test/ehos_web/sign_in/authorize_test.exs`, `token_test.exs` | |
| The operator to the governance plane, about a mapped domain | `status.domains` and `status.lastAvailable` of an `EhosDeployment` | They move a mapping's state; only the governance plane's DNS check marks it switched and makes sign-in accept the domain, kept by entry and domain, with only the fields read ([application sign-in](../authority/application-sign-in.md)) | `test/ehos/domains/progress_test.exs`, `test/ehos/domains_test.exs` | A compromised operator can hold a removal at a step, which keeps the domain accepted while its DNS agrees |
| A credential to an application | A signed token for one audience, 10 minutes | The application verifies it alone, against EHOS's keys ([where a permission stops something](../authority/enforcement-points.md)) | `test/cluster/closing_test.exs`, `test/cluster/isolation_test.exs` | [#579](https://github.com/EmpoweredHouse/eh-os/issues/579): the key is readable by the cluster's controllers |
| An application to the people directory and mail | Its own credential; a people agreement or a mail agreement, checked on each call | `APIAuth` admits a workload on these routes and the API's discovery document, and on no other route | `workload_people_api_test.exs`, `workload_mail_api_test.exs` | |
| An application granting for a person | The person's credential, exchanged for a one-minute one | The grant rule of the version in force | `sign_in/person_exchange_test.exs`, `grant_api_test.exs` | [#1387](https://github.com/EmpoweredHouse/eh-os/issues/1387): nothing ties the exchange to the person's action |
| A pipeline to EHOS | GitHub's token, exchanged for a credential that reaches only ephemeral environments, and registers builds | The trust names the repository by GitHub's ids, the ref, the workflow ([deployment identity](../operation/deployment-identity.md)) | `deployment_identities/exchange_test.exs`, `deployment_identity_api_test.exs` | [#563](https://github.com/EmpoweredHouse/eh-os/issues/563); [#1088](https://github.com/EmpoweredHouse/eh-os/issues/1088): a trust that accepts pull requests cannot also require a protected `main`. A ref the trust accepts can register any digest as its build ([builds](../operation/builds.md)) |
| One application's pages to another's, in the browser | Cookies set for the installation's host | None | Not verified | [#1389](https://github.com/EmpoweredHouse/eh-os/issues/1389), [ehos-tools#856](https://github.com/EmpoweredHouse/ehos-tools/issues/856) |

### Inside the cluster

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| A workload to another application in its environment | Any connection | None: the namespace admits itself ([reachability](../application/reachability.md)) | Nothing to test | [G-2](../../ADR.md#g-2), [G-19](../../ADR.md#g-19) |
| A workload to another environment | Only public addresses, through the ingress controller | Deny by default; the credential's audience names its environment | `test/cluster/environment_test.exs`, `isolation_test.exs` | [G-23](../../ADR.md#g-23), [#916](https://github.com/EmpoweredHouse/eh-os/issues/916) |
| A workload to another application's schema | SQL to a shared instance | A role per schema; egress only to its bound instance | `test/cluster/binding_test.exs`, `data_test.exs` | [#577](https://github.com/EmpoweredHouse/eh-os/issues/577) |
| A workload to EHOS's database, OpenBao and the log store | Nothing intended | A network rule on each, in EHOS's namespace | Not verified from a workload ([#1391](https://github.com/EmpoweredHouse/eh-os/issues/1391)) | [G-23](../../ADR.md#g-23) |
| A workload to the cluster's API, the node and the metadata service | Nothing intended | No service account token; deny by default | Not verified from a workload ([#1391](https://github.com/EmpoweredHouse/eh-os/issues/1391)) | |
| A workload to the internet | A tunnel through its own proxy, to a host it names | The proxy checks the name in the request and in TLS ([hosts outside](../operation/hosts-outside.md)) | `test/cluster/application_egress_test.exs` | [G-1](../../ADR.md#g-1), [#897](https://github.com/EmpoweredHouse/eh-os/issues/897), [#920](https://github.com/EmpoweredHouse/eh-os/issues/920), [#1390](https://github.com/EmpoweredHouse/eh-os/issues/1390): no proxy line is kept |
| A workload to the log collector | Log lines and traces it labels itself | The collector attributes them from the pod, not from what it claims | `test/cluster/telemetry_test.exs` | [#458](https://github.com/EmpoweredHouse/eh-os/issues/458) |
| The governance plane to the cluster and OpenBao | EHOS's objects; secrets' values, written and never read | Its role in the cluster and in OpenBao ([its trust boundary](governance-plane-trust.md)) | `test/cluster/governance_access_test.exs`, `secret_store_test.exs` | [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md) |
| The operator to the cluster | Namespaces, workloads, network rules, database roles | Admission policies on what it writes ([the operator](../operation/operator-and-cluster-objects.md)) | `operator_access_test.exs`, `environment_network_test.exs` | [#915](https://github.com/EmpoweredHouse/eh-os/issues/915) |

### Where EHOS is built and installed

| Boundary | What crosses | Guard | Shown by | Open |
| --- | --- | --- | --- | --- |
| A pull request to CI | Its code and workflows, run with the repository's secrets | No forks; tokens minted read-only for an hour; actions pinned by commit | `.github/workflows/ci.yml`, zizmor and actionlint in CI | [#1394](https://github.com/EmpoweredHouse/eh-os/issues/1394): the App's key reaches a branch |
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
- **A person's data session** through the data gateway, which is decided and not built
  ([data sessions](../operation/data-sessions.md)).
- **Repository and organization settings** that only an organization's administrator can read,
  such as the CI App's permissions.

Part of [Across the areas](../cross-cutting.md).
