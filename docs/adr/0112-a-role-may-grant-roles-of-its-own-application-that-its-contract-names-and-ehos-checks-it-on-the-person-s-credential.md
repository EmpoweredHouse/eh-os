---
status: accepted
date: 2026-10-16
decision-makers: [Emil]
consulted: [TaxVision pilot (ehos_taxvision, milestone M1)]
---

# D-112 · A role may grant the roles of its own application its contract names, and EHOS checks each grant on the credential of the person who makes it

*Amended by [D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md) (accepted, 5 November 2026):* a role binding made from an environment template is no rule to grant by; a grant that rests on it is refused `beyond_rule`.

*Amended by [D-267](0267-a-person-changes-at-most-100-roles-a-day-through-one-application-and-the-platform-s-administrators-are-mailed-when-many-change.md) (accepted, 29 December 2026):* one person changes at most 100 roles in 24 hours through one application in one environment, and the administrators of the platform are mailed when many change.

Extends [D-31](0031-roles-and-the-union-credential.md) (who may bind a role) and
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md),
whose rule that an application never manages people it keeps: the application acts for a person
here, never as itself.

## Context and problem statement

People reach an application in two ways. Most come by a decision of the company: an employee is
hired, and an administrator invites them and binds them a role in the console, once. EHOS is
built for that, and it fits most applications, TaxVision's and Rehmed's own staff among them.

Others come by the application's own work. An accountant adds a client company and its
representative, who then signs in to see that company
([ehos_taxvision#4](https://github.com/EmpoweredHouse/ehos_taxvision/pull/4), Linear TAX-24); a
clinic's reception registers a patient who will fill in a form; a buyer invites a supplier to a
portal. The person who decides works in the application, often, and is not an administrator; the
role given is narrow. Today each of those waits for an administrator, who invites the person and
binds the role, after which the accountant links them to the company in the application: two
people and two places for one step of the process.

What may not change is who holds authority. Only a person who could bind a role may cause it to
be bound ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), an application
holds nothing of EHOS beyond reading people (D-81), and every grant is recorded and can be
withdrawn ([D-39](0039-audit-record-of-platform-decisions.md)). Who may let whom into a process is
a rule of that process, which is what a contract holds.

## Decision drivers

1. **A person decides, and EHOS checks.** No grant rests on the application's word alone; a
   compromised application without a person's credential grants nothing.
2. **The rule is in the agreement**: which role may grant which, approved by the process owner
   with the contract and by EHOS's approver at deploy, as any expansion of what an application
   asks for ([D-10](../ADR.md#d-10)).
3. **The work happens where it is done**: the accountant invites from the application's page.
4. **Nothing changes for an application that declares no such rule.**

## Considered options

1. **Grant rules in the contract, made by a person through the application, checked by EHOS.**
2. **A narrower human role in EHOS**, "may invite to application X and bind its roles", used in the
   console or `ehosctl`.
3. **The application invites and binds as itself**, within roles a people manager agreed to.
4. **Keep it to an administrator.**

## Decision outcome

Chosen option: **"Grant rules in the contract, made by a person through the application, checked
by EHOS"**, because a person still decides and EHOS still checks (driver 1), the rule is part of
the reviewed agreement (driver 2), and the accountant never leaves the application (driver 3).

1. **A grant rule in the domain**: an actor names the actors of the same domain whose roles it
   may grant, `actor :office_employee, :human, "Office employee", may_grant: [:client]`. Only
   `:human` actors, never itself, never a platform role. `eh-os-contract` carries the key and the
   manifest carries the rule beside the role; a rule a deployment adds is an expansion the
   environment's approver agrees to, as D-10 says.
2. **The person's credential, presented by the application.** The application's server exchanges
   the signed-in person's credential for one addressed to EHOS, narrowed to granting
   ([RFC 8693](https://www.rfc-editor.org/rfc/rfc8693)), with its own client authentication: the
   new credential names the person as subject and the application's workload as actor, both of
   which EHOS verifies. A page never holds it.
3. **One call invites and binds**: `POST /api/v1/role-bindings/grants` with the email, the name
   and the role. EHOS checks, under D-47's lock, that the person holds, in that application and
   environment, a role whose rule names the role asked for; creates the person if they are new
   and mails them the sign-in link (it is refused as `mail_required` without mail, so a link never
   reaches an application); and binds the role there. A grant beyond the rule is refused and
   recorded.
4. **Revoking what was granted**: the same rule lets a person unbind the role it names in that
   application and environment, whoever bound it. Disabling a person stays an administrator's.
5. **Recorded with both names**: every grant and revocation is a row naming the person, the
   workload that carried it and the rule it was made under. Like a pipeline's deployment for a
   person ([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)), it is a case of acting for a named person
   ([G-3](../ADR.md#g-3)) that the credential, not the caller, proves.
6. **Scope values follow [D-40](0040-queries-in-the-contract-with-scope.md)** once it is built: a
   grant may then carry values of the role's dimensions (a company), within what the granting
   person holds. Until then the application narrows the role.

### Consequences

- Good, because the accountant invites a client from the page where the client is added, and the
  client signs in through EHOS as everyone does.
- Good, because who may let whom in is visible in the contract, approved with it, and enforced by
  EHOS on a person's credential, with the record naming both.
- Good, because the same rule serves any application with users its process brings in (clients,
  patients, suppliers), and an application without one is unchanged.
- Bad, because it is work in three repositories: the rule in `eh-os-contract` and the manifest,
  the token exchange and the grant endpoint in EHOS, and the exchange in `eh_os_contract_auth`.
- Bad, because it needs mail: an installation without SMTP (#250) cannot use it.
- Bad, because people brought in by a process (clients of a client) become ordinary people of the
  installation: the console lists them beside the company's staff, and who controls their personal
  data ([#100](https://github.com/EmpoweredHouse/eh-os/issues/100)) is still open. The console
  needs a way to tell them apart, which this record does not decide.
- Neutral: a person who may grant a role may revoke it, including one an administrator bound.

### Confirmation

- Tests, tagged `D-112`: a person whose role may grant `client` invites a new person, who is
  mailed a link and bound `client` in that application and environment; the same person is
  refused `office_employee`, a platform role, another application's role and another
  environment; a workload's own credential is refused; without mail the grant is refused as
  `mail_required`; revocation under the rule unbinds; the audit row names the person, the
  workload and the rule.
- FM-18 in [TESTING.md](../TESTING.md#authority) gains a row: a grant through an application never
  exceeds the granting person's rule.

## Pros and cons of the options

### Grant rules in the contract, checked on the person's credential

- Good, because authority stays a person's and the rule stays in the agreement.
- Bad, because it adds token exchange to EHOS's provider, which D-64 weighed and set aside for
  signing in, not for this.

### A narrower human role in EHOS

- Good, because it needs no token exchange.
- Bad, because the accountant invites in EHOS's console and then links the person in the
  application: the two steps this record exists to remove.

### The application invites and binds as itself

- Good, because it is the most convenient.
- Bad, because the application's code would decide who enters the platform, and a defect or a
  compromise of it would let anyone in within the agreed roles, against D-81's driver 1.

### Keep it to an administrator

- Bad, because every person a process brings in waits for one.

## More information

Built by [#719](https://github.com/EmpoweredHouse/eh-os/issues/719). Accepted by Emil on 16
October 2026. Shaped in conversation, from an earlier version in which the application granted as
itself, set aside because it reverses D-81. Revisit with D-40, and with #100, which decides how
people from outside the company are kept.
