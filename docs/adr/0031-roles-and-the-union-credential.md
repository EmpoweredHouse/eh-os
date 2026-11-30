---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-31 · Authority is granted by binding roles to principals, and a credential carries the union of what they grant

*Amended by [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md) (accepted, 30 November 2026, not built yet):* a credential exchanged for an AI assistant carries a part of the union, narrowed to what the application opens to assistants and to the scopes the person consented to.

*Amended by [D-203](0203-a-binding-that-reaches-a-production-environment-s-data-ends-on-its-own-and-is-given-for-a-reason-and-a-second-person-s-approval-waits-for-an-installation-that-asks-for-it.md) (accepted, 26 November 2026):* a role binding of `ehos.data_reader` or `ehos.data_writer` at a production environment has an end and a reason, and grants nothing after its end.

*Amended by [D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md) (accepted, 28 October 2026, not built yet):* `ehos.data.read` and `ehos.data.write` in a production environment hold only from a binding at that application × environment, whatever wider binding a person has; a binder's check still counts their wider bindings, so an installation's administrator may bind `ehos.data_reader` and `ehos.data_writer` there and an application's administrator `ehos.data_reader`, themselves included.

*Extended by [D-40](0040-queries-in-the-contract-with-scope.md) (proposed, 25 September 2026):* a
binding of a role whose actor declares scope dimensions also carries values for them, and the union
is taken per capability.

*Extended by [D-73](0073-a-capability-names-a-command-a-query-or-a-recording.md) (5 October 2026):*
a capability is derived from a declared command, query or recording, and a role may hold any of them.

Partly supersedes [D-24](0024-identity-issued-by-ehos.md): its "identities a person holds and
chooses which to act as" is replaced. [D-33](0033-credential-format-and-keys.md) and
[D-34](0034-verifier-in-ehos-contract.md) settle two details D-24 left open. The rest of D-24
stands: EHOS remains the issuer, people sign in with `phx.gen.auth`, tokens are short-lived and
verified locally, and every decision is audited.

## Context and problem statement

Stage 4 has to answer "who may do what" before a single screen of the console can be built
([ROADMAP.md, Stage 4](../ROADMAP.md#stage-4--identity-and-the-console)). Two parts are fixed:

- a capability is derived from a declared command, never typed in ([D-15](../ADR.md#d-15));
- a grant belongs to one application in one environment ([D-10](../ADR.md#d-10), P-6).

What the architecture does not say is how a capability reaches a *person*. The one mechanism it
names is identities. A person holds several, "themselves, and roles they operate under", and picks
one per call with `--identity` ([ARCHITECTURE.md, Who is calling](https://github.com/EmpoweredHouse/eh-os/blob/17e38da5/docs/ARCHITECTURE.md#who-is-calling),
[D-24](0024-identity-issued-by-ehos.md), [FM-16](../TESTING.md#authority)). That makes a role a
shared account that several people sign in as. It is closer to a shared service account than to the
access models the people administering EHOS already know. It also leaves the shape of a grant to a
person unstated: capability by capability, or in sets.

A second, smaller gap is how EHOS governs *itself*. Registering an application, binding roles,
deploying and approving production are actions too. They need the same "who may" answer, and some
of them (deploy, approve) only arrive in Stage 5 and later. If the model for them is invented in
Stage 5, it will be invented twice.

## Decision drivers

1. One authorization path for every principal and every action, platform and application alike
   ([D-07](../ADR.md#d-07)).
2. Nothing typed in by hand that could drift from the commands ([D-15](../ADR.md#d-15)).
3. A model an administrator recognises without reading this repository.
4. A credential an application can check locally, with nothing to choose or look up per call
   ([§6.4](../architecture/evidence/when-something-breaks.md)).
5. Stage 5 adds actions, not a second model.

## Considered options

1. **Identities as roles** (the current specification). A role is an identity several people hold.
   A person picks one per call, and a credential's subject is the identity picked.
2. **Roles bound to principals, one role assumed per session.** Roles are sets of capabilities and
   bindings give them to people. At sign-in or per call the person assumes one role, in the manner
   of AWS `AssumeRole`, and the credential carries that role's capabilities only.
3. **Roles bound to principals, the credential carries the union.** As option 2, but the credential
   for one application × environment carries every capability of every role bound to the principal
   there. Nothing is chosen.

A separate question was settled inside option 3: **who defines roles**. The alternatives were
roles authored by EHOS administrators in the console, roles declared by the application only, and
both.

## Decision outcome

Chosen option: **"Roles bound to principals, the credential carries the union"**, because it is
the model administrators know from Kubernetes RBAC, cloud IAM and most SaaS products. It keeps a
credential free of anything chosen per call, and it gives the platform's own actions the same shape
as an application's.

The model:

- **Capability.** Derived from a declared command, unchanged ([D-15](../ADR.md#d-15)). It is named
  `<application>.<command>`, for example `sales.win_opportunity`.
- **Role.** A named set of capabilities belonging to one application, for example `sales.accountant`
  = `sales.win_opportunity`, `sales.close_settlement`.
- **Role binding.** Principal × role × scope, created and removed by a person, and audited. For an
  application role the scope is always one application in one environment (P-6). For a platform
  role it is the whole platform, one application, or one application in one environment.
- **The union.** A credential for one application × environment carries the capabilities of every
  role bound to its principal in that scope, computed when the credential is issued. Its subject is
  the principal who signed in. There is no `--identity` and nothing to pick.
- **Application roles come only from the application's manifest** ([D-32](0032-application-manifest.md)).
  EHOS administrators bind them and do not author them. Custom roles in the console are deferred
  until someone needs one the application does not ship.
- **EHOS governs itself with the same model.** It declares a platform catalogue of capabilities
  under `ehos.` and platform roles made of them, in its own code, versioned with it. This is not
  D-15's derivation, since EHOS has no contract. The protection against drift comes instead from
  each console and API action naming its capability from the catalogue, and a test that fails on
  an action without one or a capability that no action or later stage claims. The first catalogue:

  | Capability | What it allows | Acts from |
  | --- | --- | --- |
  | `ehos.people.manage` | Invite, disable and re-enable people | Stage 4 |
  | `ehos.role_binding.manage` | Bind and unbind roles within the binder's scope | Stage 4 |
  | `ehos.application.register` | Submit an application manifest | Stage 4 |
  | `ehos.audit.read` | Read the audit record within scope | Stage 4 |
  | `ehos.application.deploy` | Deploy a release to an environment | Stage 5 |
  | `ehos.environment.manage` | Create and remove environments | Stage 5 |
  | `ehos.release.approve` | Approve a permission expansion or a promotion | Stage 8 |

  | Platform role | Capabilities |
  | --- | --- |
  | `ehos.administrator` | All of the above |
  | `ehos.application_administrator` | `role_binding.manage`, `application.register`, `application.deploy`, `audit.read`, meant to be scoped to one application |
  | `ehos.platform_operator` | `environment.manage`, `application.deploy`, `audit.read` |

  A capability whose action has not been built yet can be bound, and the console shows the stage
  that brings it. A binding made in Stage 4 therefore still means the same thing in Stage 5.
- **No escalation through binding.** A binding is refused unless the binder holds
  `ehos.role_binding.manage` over a scope that contains the binding's scope **and** holds, in that
  scope, every capability the role grants. This is Kubernetes RBAC's escalation rule. Without it,
  an application administrator could bind `ehos.administrator` to themselves at their application.
  An agent's bindings may never add up to more than its owner's ([FM-18](../TESTING.md#authority)).
  All of these refusals are recorded.

  *Clarification, 2026-09-25 (Emil, during Stage 4 step 4):* "holds every capability the role
  grants" applies to **platform** roles. Nobody holds an application's capabilities before its
  first binding, so read literally the rule would leave every application role unbindable. For an
  **application** role, holding `ehos.role_binding.manage` over a scope that contains the binding's
  application × environment is enough: whoever administers an application's bindings governs its
  roles. The agent rule compares with what the owner actually holds from their bindings, for
  platform and application roles alike. The decision above is unchanged. This note records how it
  is read, and it deliberately deviates from the `write-adr` rule that an accepted record is never
  edited, as this record's own note on D-24 does. It is implemented in `Ehos.RoleBindings`.
- **The first person** is made `ehos.administrator` of the whole platform by a release command run
  inside the governance plane's container, not through the console. The plan for Stage 4 says how.
- **Groups** of people, bound as one principal, are deferred. The binding's principal is where they
  would go.

**Platform capabilities never travel in an application's credential.** A credential for
`<application>/<environment>` carries that application's capabilities only. A call to EHOS's own
API carries a credential whose audience is `ehos` ([D-33](0033-credential-format-and-keys.md)). It
proves who is calling, and EHOS checks what they may do against the bindings in its own database at
the time of the call, because EHOS is up whenever it is being called. Platform scopes (one
application, the whole platform) therefore need no encoding in a token.

Principals other than people are not changed by this record. An agent is bound like a person. An
application's runtime identity and a deployment identity still get their capabilities the way
[D-10](../ADR.md#d-10) says, requested and approved. Their credentials are not designed yet
([G-2](../ADR.md#g-2)).

### Consequences

- Good, because a role is a named set that an administrator can read, and a binding is one line in
  an audit record: who, what role, where, granted by whom.
- Good, because the platform's own actions follow the same model as an application's commands:
  capabilities, roles, scoped bindings. Stage 5 adds `ehos.application.deploy` behind a check that
  already exists. The check is EHOS's own, against its database, not the package applications use.
- Good, because a credential is a plain list for one audience. The application checks membership
  and nothing else.
- Good, because roles live next to the commands they name, in the application. A renamed command
  breaks the role at compile time, not in production.
- Bad, because the union is least privilege per application × environment, not per call. A person
  who is both `sales.viewer` and `sales.accountant` cannot act as only the first. Mitigated by the
  scope being narrow already, and by option 2 remaining open as a later addition for a sensitive
  role, recorded when it is needed.
- Bad, because an application that ships no roles cannot be used by anyone but its manifest's
  author until it does. That is intended, but it is friction. Mitigated by the manifest's schema
  asking for at least one role.
- Bad, because the change reaches into accepted text: D-24, ARCHITECTURE §2.5 and §4.1, the
  glossary, G-3 and FM-16. It is made in the same pull request as this record, which is not merged
  until the record is accepted. If the record is rejected, those edits are reverted with it.
- Neutral: D-24 keeps its `accepted` status with a pointer here rather than becoming `superseded`.
  Most of it stands, and marking the whole record superseded would send a reader looking for
  replacements of decisions that were not replaced. This is a deliberate deviation from the
  `write-adr` rule, which has only a whole-record supersession.

### Confirmation

- [FM-16](../TESTING.md#authority), reworded by this record: a credential asked for an application
  × environment where no role bound to the caller grants a capability, or on behalf of an agent the
  caller does not own, is refused at issuance and recorded. Stage 4 tests the first clause. Agents
  have records in Stage 4 but no credentials, so the second clause is tested when agent credentials
  are designed. Stage 4's issuance takes no subject: it always issues for the signed-in person.
- [FM-18](../TESTING.md#authority): an agent bound beyond its owner is refused when bound.
- [P-6](../TESTING.md#a1-the-nine-properties) for one environment: a capability that no binding
  grants is refused at the call. That a binding in staging is refused in production is P-6 across
  environments, which is Stage 8's.
- A binding outside the binder's scope, and a binding of a role whose capabilities the binder does
  not hold, are both refused and recorded. These tests are written in Stage 4.
- A test that every capability of every platform role exists in the platform catalogue, so a role
  cannot name a capability that is not there.

## Pros and cons of the options

### Identities as roles

- Good, because it is already written down, and it gives "who did it" a precise answer: this person,
  acting as this role.
- Bad, because a role that people sign in as is a shared account. Its grants are the role's, so
  "what can Emil do" needs a join across every identity he holds.
- Bad, because an administrator has to learn a model that no tool they use has.
- Bad, because the platform's own actions would need either the same identities or a second model.

### One role assumed per session

- Good, because it is least privilege per session, and FM-16 keeps its current wording.
- Good, because it is proven, as AWS `AssumeRole`.
- Bad, because every call or session carries a choice, and the choice has to be surfaced in the
  console, the CLI and every generated client ([D-12](../ADR.md#d-12)).
- Bad, because the benefit is small while scopes are already one application × environment.

### The union

- Good, because nothing is chosen, so there is nothing to get wrong per call.
- Good, because it is what most administrators expect.
- Bad, because a person always acts with everything they hold in that scope.

### Who defines roles: console, application, or both

- Console only: rejected, because a role is a statement about which commands belong together, which
  is the application's knowledge, and a role typed into a console drifts from the commands exactly
  as D-15 warns.
- Application only (chosen): the role ships and versions with the commands.
- Both: deferred, not rejected. It becomes necessary when a company needs a split the application
  author did not foresee.

## More information

- Research: `ehos-knowledge/security/identity-model.md` (the kinds of identity, and a person's
  platform rights such as "grant permissions, deploy staging, approve production") and
  `ehos-knowledge/security/environment-scoped-permissions.md` (application × environment ×
  capability, and approvers per environment).
- The manifest that carries application roles: [D-32](0032-application-manifest.md). The credential
  that carries the union: [D-33](0033-credential-format-and-keys.md).
- Revisit when a sensitive role needs per-session selection (option 2 as an addition), or when a
  company needs roles its applications do not ship.
