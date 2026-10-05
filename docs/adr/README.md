# Architecture decision records

Every decision from `D-24` onwards is one file here, in the [MADR](https://adr.github.io/madr/)
format. Decisions `D-01` to `D-23` predate this directory and live in [ADR.md](../ADR.md), together
with the gaps, bets and sizing assumptions they refer to.

How to read them:

- **The number continues the `D-xx` sequence**: `0024-…` is `D-24`, and code and pull requests cite
  it that way. Numbers are never reused, including for rejected or superseded decisions.
- **Status** is `proposed`, `accepted`, `rejected`, `deprecated`, or `superseded by D-xx`. Code that
  depends on a proposed decision waits for it to be accepted.
- **An accepted record is never rewritten.** When a decision changes, a new record supersedes it and
  the old one points forward, so the reasons we changed our minds stay readable.

When to write one is in [CONTRIBUTING.md](../../CONTRIBUTING.md#decisions); how is the `write-adr`
skill in `.claude/skills/`, which holds the template.

| # | Decision | Status |
| --- | --- | --- |
| [D-24](0024-identity-issued-by-ehos.md) | EHOS signs people in and issues the credentials applications verify locally | accepted; amended by [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) |
| [D-25](0025-one-repository-for-specification-and-code.md) | The specification and the code of EHOS live in one repository | accepted |
| [D-26](0026-one-image-two-roles.md) | The governance plane and the operator ship as one image with two roles | accepted |
| [D-27](0027-local-toolchain-and-cluster.md) | Tools are pinned with asdf, the local cluster is k3d, and Mix is the only entry point | accepted |
| [D-28](0028-cluster-api.md) | EHOS's cluster objects: group `ehos.empowered.house`, prefixed kinds, all in `ehos-system` | accepted |
| [D-29](0029-distribution-chart.md) | The distribution chart installs CRDs as templates, expects CloudNativePG, and migrates in an init container | superseded by D-30 |
| [D-30](0030-distribution-chart-waits-and-encrypts.md) | The distribution chart installs CRDs as templates, expects CloudNativePG, migrates once the database answers, and reaches it encrypted unless told otherwise | accepted |
| [D-31](0031-roles-and-the-union-credential.md) | Authority is granted by binding roles to principals, and a credential carries the union of what they grant | accepted |
| [D-32](0032-application-manifest.md) | An application tells EHOS what it offers in a manifest generated from its contracts, and each environment runs one version of it | accepted |
| [D-33](0033-credential-format-and-keys.md) | A credential is a ten-minute Ed25519-signed JWT carrying its capabilities, signed with keys the chart keeps in a Secret | accepted; amended by [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) |
| [D-34](0034-verifier-in-ehos-contract.md) | Applications verify credentials and authorize commands with a package of `ehos-contract`, which keeps the last keys it saw in the application's own database | accepted |
| [D-35](0035-people-join-by-invitation.md) | People join EHOS by invitation only; the generated public registration is removed | accepted |
| [D-36](0036-mail-over-verified-smtp.md) | EHOS sends mail over SMTP with verified TLS, and without SMTP it says it sends none | accepted |
| [D-37](0037-principals-share-one-key.md) | Every principal is one row in `principals`, whose key its person or agent shares, and the release command that invites the first person makes them administrator | accepted |
| [D-38](0038-manifest-schema-and-digest.md) | An application manifest is strict JSON whose digest is the SHA-256 of its RFC 8785 form, with its lists of declarations sorted | accepted |
| [D-39](0039-audit-record-of-platform-decisions.md) | Every platform decision is one row in an append-only `audit_events` table, and the governance plane runs as a database role that cannot change it | accepted |
| [D-40](0040-queries-in-the-contract-with-scope.md) | A query is declared in the contract and grants a capability, and a role binding can narrow it to the values of one scope field | proposed |
| [D-41](0041-integration-events-publish-consumes-and-inbox.md) | An event leaves an application only through a declared `publish`, EHOS checks each subscriber against the publisher's registered declaration, and the domain log is the outbox | proposed |
| [D-42](0042-console-design-system-vendored-copy.md) | The console is styled from a copy of the EmpoweredHouse design system kept in the repository, refreshed from Claude Design on request and in one direction only | superseded by D-72 |
| [D-43](0043-verifier-as-built-authorizes-in-the-engine.md) | Applications are authorized by the engine, which asks `eh_os_contract_auth` before a command runs, and an application's name in EHOS is its domain's name | accepted |
| [D-44](0044-issuer-publishes-credential-metadata.md) | EHOS publishes an issuer document naming its keys and the longest credential it issues, and applications bound a credential's lifetime by what it says | accepted |
| [D-45](0045-local-cluster-serves-ehos-over-tls.md) | The local cluster serves EHOS at `https://ehos.localhost`, with a certificate from cert-manager and a CA of the cluster's own, under the same name from inside the cluster | accepted |
| [D-46](0046-audit-records-own-account-links-and-api-refusals.md) | A person's own email and password changes, sign-in links, a disabled person's API call and a refused review of an activation are recorded, and the rows keep no address a person has not been given | accepted |
| [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md) | Nobody gains authority through an invitation link, an agent or a race: a link is handed over only to someone who could have bound what it carries, an agent holds only what its owner holds when it is used, and every change to bindings takes one lock | accepted |
| [D-48](0048-manifest-names-are-at-most-63-characters.md) | Every name in an application manifest is at most 63 characters after its namespace, as the application's own is | accepted |
| [D-49](0049-unstorable-text-is-refused-where-a-request-enters.md) | Text PostgreSQL cannot hold is refused where a request enters, by one plug and one LiveView hook, not field by field | accepted |
| [D-50](0050-a-submission-is-refused-before-its-document-is-read.md) | A manifest submission is refused before its document is read when the caller may register no application | accepted |
| [D-51](0051-ehos-yaml-is-defined-by-ehos.md) | `ehos.yaml` is defined by EHOS alone, as a versioned JSON Schema it publishes, and the console checks a file against it before anything is deployed | accepted |
| [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md) | At deploy, `eh-os-contract` extends `ehos.yaml` with what the contracts offer into one application manifest, and a deployment records it with the image's digest | accepted |
| [D-53](0053-stage-5-deploys-to-production-without-a-trial.md) | Until Stage 8, a deployment goes straight to production by digest, without the trial in an ephemeral environment that D-16 requires | accepted |
| [D-54](0054-resources-bindings-and-a-schema-with-two-roles.md) | An application's need is bound, per environment, to a resource EHOS registers, and a need for PostgreSQL gets a schema `<application>_<environment>` on it, with an owner role that migrates and a runtime role that reads and writes | accepted; amended by [D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md) |
| [D-55](0055-operator-realises-environments-and-deployments.md) | The operator realises an environment as a namespace EHOS labels as its own and a deployment as a workload pinned to its digest behind a route EHOS assigns, holding cluster-wide permissions that an admission policy confines to those namespaces | accepted |
| [D-56](0056-what-a-workload-is-given-at-start.md) | A workload is given, at start, its environment variables, a mounted CA and the database role for its purpose, and nothing that needs the governance plane afterwards | accepted; amended by [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) and [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md) |
| [D-57](0057-several-production-environments-and-resources-apart.md) | An installation may have several production environments, and a data resource serves production environments or non-production ones, never both | accepted |
| [D-58](0058-a-removed-environment-keeps-its-row-and-frees-its-name.md) | Removing an environment keeps its row for the record, is refused while anything names it, and frees its name once the cluster has removed it | accepted |
| [D-59](0059-cert-manager-issues-and-trust-manager-copies-the-data-ca.md) | cert-manager issues each data resource's server certificate from a CA kept outside ehos-data, and trust-manager copies that CA's certificate, and EHOS's own, into every environment's namespace | accepted |
| [D-60](0060-ehos-database-apart-and-confined.md) | EHOS's own database is apart from the data resources and never one of them, and network rules admit to it only the governance plane, its own instances and CloudNativePG's operator | accepted |
| [D-61](0061-no-channel-binding-until-postgrex-has-it.md) | Workloads connect to their database without channel binding, since Postgrex does not offer it, and the risk D-59 meant to close is accepted until it does | accepted |
| [D-62](0062-an-application-address-gets-its-own-certificate-from-the-local-ca.md) | On the local cluster, each application's address gets a certificate of its own from the cluster's CA, through a `ClusterIssuer` an admission policy confines to EHOS's namespaces and their names, and CoreDNS gives pods every name under `ehos.localhost` | accepted |
| [D-63](0063-schema-names-carry-ehos-and-fit-when-chosen.md) | An application's schema is `ehos_<application>_<environment>`, and a name too long for PostgreSQL is refused when the second of its two halves is chosen | accepted |
| [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) | A person signs in to an application's pages through EHOS with OpenID Connect, and the pages get the credential EHOS already issues, one for each application they call | accepted; amended by [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md), [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md) and [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) |
| [D-65](0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md) | The operator keeps the last available workload in status and puts it back when a rollout stalls, and the governance plane polls its deployments' objects and moves their rows | accepted; clarified by [D-67](0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md) |
| [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md) | PKCE stays required of every client, the conformance gate runs the Basic OP modules with private_key_jwt, and only a conformance build lets the suite's clients omit PKCE | accepted; amended by [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) and [D-71](0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md) |
| [D-67](0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md) | The governance plane fails a deployment, and leaves its object alone, by the generation the operator recorded stalled, not by `Progressing` alone or by the order of deployments | accepted |
| [D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md) | A workload that serves pages is given its client key as a JWK with a thumbprint `kid`, and the other applications' addresses as one variable, and it signs out to its root | accepted; amended by [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) |
| [D-69](0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md) | An application signs people in only when its `ehos.yaml/v2` declares `sign_in`, which needs its entry `web` public | accepted |
| [D-70](0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md) | An application's side agrees to another's pages on its environment tab, the deployment that asks is not held, and the agreement lasts until it is withdrawn | accepted |
| [D-71](0071-nonce-stays-required-and-the-conformance-gate-expects-the-request-without-nonce-to-fail.md) | `nonce` stays required, and the conformance gate expects the suite's request without `nonce` to fail | accepted |
| [D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md) | The EmpoweredHouse design system is a library, `ehos_design`, kept for now in ehos-tools, which generated applications use as their default look and which the console and the contract dashboard take from there | accepted; supersedes [D-42](0042-console-design-system-vendored-copy.md) |
| [D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md) | A capability in `ehos.manifest/v2` names a command, a query or a recording, and a role may hold any of them | accepted; extends [D-31](0031-roles-and-the-union-credential.md), [D-32](0032-application-manifest.md), takes the unscoped part of [D-40](0040-queries-in-the-contract-with-scope.md) |
| [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md) | CI runs the Cluster job once a pull request is ready and changes code, and the code jobs skip a change of prose alone | accepted; takes up [D-25](0025-one-repository-for-specification-and-code.md) |
| [D-75](0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md) | A manifest's label is at most 256 characters and holds no control or format character | accepted; bounds [D-32](0032-application-manifest.md) and [D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md) |
