---
status: proposed
date: 2026-12-23
decision-makers: []
consulted: []
---

# D-259 · An application asks EHOS whether named people hold its capabilities, when a people manager agrees to that apart from reading the directory

## In short

An application can list the people of the company, but it cannot see who may work in it. For example, Anna wants to give Ben a task in a sales application. The list shows Ben, but not that he has no access to tasks. So the application must block this function, or offer work to a person who cannot do it. With this decision, the application asks EHOS about the people it names, and EHOS answers yes or no for each. The answer covers only that application and environment. A people manager must first agree to these questions. The application still decides who may see each of its records. It can offer only suitable people, and check again on save.

## Context and problem statement

[#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689) asks for named assignment of tasks. An
application's workload reads the people directory as itself, under a people agreement
([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
A person there is an id, an email, a name and a state
([D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)).
`joined` says that they are in the company, not that they hold anything in the application.

Nothing else EHOS offers an application answers the question. A credential carries the capabilities
of its own subject, the person who assigns
([D-31](0031-roles-and-the-union-credential.md)). The grants API changes access
([D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).
Listing role bindings needs `ehos.role_binding.manage`, and a workload can be bound no role (D-81).

EHOS already works the answer out when it issues a credential
(`Ehos.RoleBindings.application_capabilities/4`). So the question is who may ask, what the answer
tells, and what it does not promise.

## Decision drivers

1. **The answer is about the person named**, never about the caller or the person signed in.
2. **An application learns no more than it needs**: nothing of other applications, other
   environments, or the roles behind an answer.
3. **An unanswered question is never a negative answer** ([P-9](../TESTING.md#a1-the-nine-properties)).
4. **One rule decides**: a check and a credential issued at the same moment do not disagree on what
   a person's roles grant.
5. **Whoever answers for the company's people agrees to exactly this**, not to something it was later
   taken to include.
6. **Asking gives nothing** ([P-6](../TESTING.md#a1-the-nine-properties)): no role, no credential, no
   change to a record.
7. **EHOS holds no records of an application**, so it does not decide who may see one
   ([D-15](../ADR.md#d-15)).

## Considered options

1. A check of named people against named capabilities, for the application's workload
2. Each person's capabilities in the directory's answers
3. The workload reads its application's role bindings and works the answer out
4. The application remembers the capabilities of whoever signed in
5. The directory filtered by capability, and a check of one person on submit

## Decision outcome

Chosen option: **"A check of named people against named capabilities, for the application's
workload"**, because it alone answers for a person who has never signed in, at the moment of the
question, and tells only what was asked.

1. **The call.** `POST /api/v1/people/capability-checks`. It is a `POST` so that the ids stay out of
   addresses and their logs; it changes nothing, and may be sent again.

   ```json
   {"people": ["6f1c…", "91ab…"], "capabilities": ["office.open_month"]}
   ```

   ```json
   {"checks": [{"person": "6f1c…", "holds_all": true},
               {"person": "91ab…", "holds_all": false}]}
   ```

   The application and the environment are the workload's, from its credential. The request cannot
   name others.
2. **What `holds_all` means.** True when the person has joined, is not disabled, and their roles
   there grant every capability named, by the version in force. False when any of these fails, with
   no reason given. The state is checked beside the capabilities: a role can be bound to someone
   invited who has not joined, and `application_capabilities/4` leaves out only the disabled. Like
   the credential, the answer says what roles grant and does not read a capability's `principals`
   ([manifest.md](../manifest.md)).
3. **Who may ask: the application, under an agreement of its own level.** `ehos.yaml/v9` lets
   `needs.people` be `read`, as today, or `read_capabilities`, which includes `read`. The people
   agreement gains the same level, as the mail agreement has one
   ([D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)).
   Whoever holds `ehos.people.manage` at the platform gives it, per application and environment, and
   may give less than is asked. What holds is the lower of the level the active deployment asks for
   and the level agreed, decided at each call. Every agreement given before stays at `read`, and so
   does each one an environment template holds
   ([D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md));
   its other rules hold for both levels.
   - **Agreeing again sets the level**, up or down, as the mail agreement's does, and is recorded.
     Today it changes nothing on an agreement given by hand. A request that names no level means
     `read`, so an older `ehosctl` can lower an agreement and never raise it. A level wider than the
     one asked for is refused.
   - The people page, the preview of a deployment and the template's page name the level, and say
     what it lets the application learn (Consequences).
4. **EHOS does not know who is behind the question.** The workload asks as itself, and a person's
   credential is refused, though the directory's reads admit one. The agreement is the application's;
   no person is given anything. Before it asks, the application checks that the person signed in may
   assign, and it shows them whom they may choose, not what those people hold. EHOS cannot see
   whether it does. `ehosctl` gets no command for the check, since a person who manages role bindings
   lists them already; its commands that agree gain the level.
5. **"No" and "could not tell" stay apart.** Only a 200 is an answer. On anything else, and on no
   answer, the application accepts no new assignment and removes none.

   | Status | Code | When |
   | --- | --- | --- |
   | 422 | `unknown_person` | An id names no person, an agent's included. EHOS deletes nobody, so it is the caller's mistake and not lost access |
   | 422 | `unknown_capability` | The version in force does not declare the capability; a platform capability included |
   | 422 | `invalid` | An id that is malformed, or a list outside the limits |
   | 403 | `not_agreed` | No agreement at this level, or the active deployment does not ask for it |
   | 429 | | Too many calls, with `Retry-After` |

   A 422 refuses the whole request and names what was wrong. An id given twice is answered once.
   `unknown_capability` can last: a version is in force from the decision to deploy it, also when
   that deployment fails and the pods of the one before go on. Until the next deployment, a
   capability the new version dropped is refused to the old code, and one it took from a role is
   `false`, as a credential issued then would have it. Asking again does not help, so the
   application logs it for whoever runs it. The console shows that the two versions differ.
6. **How fresh.** Each call reads the database, and nothing is cached. A role taken away is seen by
   the next check. The answer is true of that moment only, so the application asks again when the
   form is submitted, and never accepts a person on an earlier answer.
7. **Limits.** From 1 to 100 people and 1 to 20 capabilities in a call. The calls count in the 600 a
   minute that one principal has for `/api/v1/people`. The first two
   numbers are assumed, not measured. EHOS reads the version in force once and the people's roles in one query;
   that query and the credential's share the condition on role bindings and the union of what roles
   grant.
8. **What is recorded.** A 403, at most 60 a minute, counted apart from the directory's refused reads
   ([D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)).
   A 422 is not, as no decision was made about anyone, and an answered check is not, as an
   allowed read is not.
9. **Capabilities with a scope are outside this record.** Role bindings hold no scope values:
   [D-40](0040-queries-in-the-contract-with-scope.md) is proposed, and
   [#94](https://github.com/EmpoweredHouse/eh-os/issues/94) is open. The manifest does not say which
   capability has a scope, so EHOS cannot refuse one here. The application, whose contract declares
   the scope, must not take `true` as enough for such a capability. D-40, when accepted, must say
   how this call carries scope values.

The application also keeps the other half of the question: whether the candidate may see each
linked record, by its own rules.

### Consequences

- Good, because an application can offer only people who hold what a task needs, and check the chosen
  one again on submit, also when they never signed in.
- Good, because the check and the credential share one rule, so a role, a new version or a
  disabled person changes both.
- Good, because no agreement grows after it was given, and a people manager sees which applications
  only list people and which ask what they hold.
- Bad, because it costs a new version of `ehos.yaml` and one of `ehos.manifest` that takes it, a level
  on the agreement and on a template's, and a decision in each environment. `read` is matched
  exactly in the sign-in's clients, the agreements, the deployments and their preview, the template's
  entries, the operator and the `EhosDeployment` resource, and a place missed would take the
  directory from an application that asks for more. Mitigation: a test for each, below. EHOS is
  released first, its custom resource and operator with it, then ehos_contract and `ehosctl`, then
  the applications.
- Bad, because an application that forgets to check the person who assigns shows them who holds a
  capability. EHOS cannot refuse that, as it cannot for the directory. Mitigation: the example
  application checks first, and the API's page says that it must.
- Bad, because an application with this agreement can learn which of its capabilities every person
  holds, one capability at a time, and no row says so. One combined answer limits what a call tells,
  not what an application can learn, and the limits on calls do not prevent it. Accepted, because it
  is about the application's own capabilities and a people manager agreed to exactly that.
  Mitigation: the page where they agree says so, and a withdrawal refuses the next call.
- Bad, because a form over a large directory is many calls: 2,000 people take 4 lists of 500 and 20
  checks, so about 25 openings a minute use up the 600, and a page of a search can hold nobody
  eligible. Mitigation: search first and check what is shown; option 5, when it hurts.
- Bad, because `true` for a capability with a scope is not enough, and nothing in the answer marks it
  (point 9). Mitigation: the API's page says so before its first example.
- Bad, because assigning now needs EHOS to be up: D-81's exception to
  [P-7](../TESTING.md#a1-the-nine-properties) grows by one call. Mitigation: the rest of the
  application, and work already assigned, do not depend on it.
- Bad, because access can go between the last check and the write. Mitigation: the check chooses a
  person and authorizes nothing. When the assignee acts, their own credential decides, and it can
  still carry a role taken away for up to ten minutes
  ([D-33](0033-credential-format-and-keys.md)).
- Bad, because `false` does not say why, so the page cannot tell Anna whether Ben lacks a role or has
  not joined. The directory gives his state, and whoever manages role bindings sees the rest.
- Neutral: assignment binds no role. Where the contract has a rule for it, D-112 grants one as a
  separate act of the person.

### Confirmation

To be written with the code:

- A person who holds every capability, one who lacks one of them, one who holds them only in another
  environment, one invited with a role bound and one disabled: only the first is `true`,
  whoever is signed in to the application (P-6).
- A role taken away, and a person disabled, turn the next check to `false`; given back, to `true`.
- For a set of roles and versions, `holds_all` for a joined person agrees with the `cap` of a
  credential issued to them at that moment.
- An undeclared and a platform capability, an unknown person, an agent and a malformed id are each
  refused with their code, never answered `false` (P-9), also after a failed deployment that dropped
  the capability.
- An application that asks for `read_capabilities` still signs in as a client and reads the directory,
  under an agreement at either level, in a preview by its template's agreement too, and through the
  operator on a cluster.
- Agreeing again raises and lowers an agreement given by hand; with no level it is `read`; a level
  wider than asked is refused.
- With no agreement, with one at `read` (each one given before this record is), and after a
  withdrawal, the call is 403 and recorded within D-145's bound
  ([FM-20](../TESTING.md#authority), [FM-21](../TESTING.md#authority)); a person's credential is
  refused.
- A check leaves the role bindings and the audit record's allowed rows as they were.
- With the governance plane stopped, the call fails and the application's other pages serve (beside
  P-7's test).
- In ehos_contract, an example application covers permitted, denied, unavailable and restored, and
  refuses to take a `true` for a capability its contract gives a scope.

## Pros and cons of the options

### A check of named people against named capabilities, for the application's workload

- Good, because the question holds what is needed and the answer one bit for each person.
- Good, because the rule stays in EHOS, where a change to it reaches every application at once.
- Bad, because it is one more call on a form that already reads the directory.
- It could rest on the agreement to read the directory as it is, with no new version of `ehos.yaml`.
  Rejected: whoever agreed to names and emails did not agree to this (driver 5). Google keeps the two
  apart as well: any caller may
  [test their own permissions](https://cloud.google.com/iam/docs/testing-permissions), and
  [another principal's access](https://cloud.google.com/policy-intelligence/docs/troubleshoot-access)
  takes roles of its own.
- It could also require the credential of the person who assigns, as D-112's grants do. Rejected: a
  grant changes access and this does not, and the application checks again after the assignment, when
  that person may not be there.

### Each person's capabilities in the directory's answers

- Good, because one call gives the list and who is eligible.
- Bad, because every reader of the directory gets everyone's capabilities, needed or not (driver 2),
  and D-80 keeps roles out of it.
- Bad, because a list already read is what an application would be tempted to trust on submit.

### The workload reads its application's role bindings and works the answer out

- Good, because it needs no new question, only a new reader of a list that exists.
- Bad, because it shows roles, who granted them and why, which no assignment needs.
- Bad, because each application then repeats the rule: the version in force, roles that are gone, the
  person's state (driver 4).

### The application remembers the capabilities of whoever signed in

- Good, because it needs nothing from EHOS, and works while EHOS is down.
- Bad, because someone who has not signed in is unknown, and a role taken away stays until they sign
  in again. That is the confident wrong answer #2689 is about.

### The directory filtered by capability, and a check of one person on submit

- Good, because one call fills the form, and the application sees fewer people. D-80 expects a filter
  by role or application as the directory's next step.
- Bad, because it does not replace the check: whether one chosen person is still eligible is known
  only after every page is read. So it is an addition, under this same agreement, that can come
  later without changing the check.

## More information

Decided under [#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689). No code depends on
it until it is accepted. It extends D-81, whose `needs.people` has one value, and D-161, whose
template agreement has none, and amends neither until then.

Red-teamed on 23 December 2026, on the record alone, by two subagents that only read, in one round:
nine findings from the red team, one of them high, and more from the blue. Eight changed the record:
the directory filter as an option, how an agreement is raised, the parts that match `read`, what a
failed deployment leaves, what an application can learn, the unknown person, the wording on one
query, and the manifest's version. One was dropped: a role that grants a person a capability people
may not issue, which ehos_contract's generator cannot write, since it makes a role only of a human
actor that the capability names. The blue team preferred a key and an agreement apart from
`people`, which is narrower. The level stays, because an application that offers people needs both,
and it keeps one agreement, one set of calls and the mail agreement's shape. No test was run.

When it is built, these change with it: [people-api.md](../people-api.md),
[ehos-yaml.md](../ehos-yaml.md), [manifest.md](../manifest.md), [agreements-api.md](../agreements-api.md),
[refusals.md](../refusals.md), the route's row in [ehosctl.md](../ehosctl.md),
[the people directory](../architecture/authority/people-directory.md), P-7's exception in
[TESTING.md](../TESTING.md#a1-the-nine-properties), and the client in ehos_contract's
`ehos_contract_auth`.

Revisit when D-40 is accepted, when an application needs to know why the answer is no, or when a
directory is too large for option 5 to wait.
