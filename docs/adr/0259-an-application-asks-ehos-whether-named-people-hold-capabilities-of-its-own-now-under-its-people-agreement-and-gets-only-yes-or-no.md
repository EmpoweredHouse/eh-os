---
status: proposed
date: 2026-12-23
decision-makers: []
consulted: []
---

# D-259 · An application asks EHOS whether named people hold capabilities of its own now, under its people agreement, and gets only yes or no

## In short

An application can list the people of the company, but it cannot see who may work in it. For example, Anna wants to give Ben a task in a sales application. The list shows Ben, but does not say that he has no access to tasks. So the application must block this function, or offer work to a person who cannot do it. With this decision, the application asks EHOS about the people it names, and EHOS answers yes or no for each. The answer covers only that application, in that environment. It changes no access. The application still decides who may see each of its records. It can then offer only suitable people, and check again on save.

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
5. **Asking gives nothing** ([P-6](../TESTING.md#a1-the-nine-properties)): no role, no credential, no
   change to a record.
6. **EHOS holds no records of an application**, so it does not decide who may see one
   ([D-15](../ADR.md#d-15)).

## Considered options

1. A check of named people against named capabilities, for the application's workload
2. Each person's capabilities in the directory's answers
3. The workload reads its application's role bindings and works the answer out
4. The application remembers the capabilities of whoever signed in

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
   there grant every capability named, by the version in force. It is false in every other case, an
   id that is no person's included, with no reason given. An agent is not a person here. The state is
   checked beside the capabilities: a role can be bound to someone invited who has not joined, and
   `application_capabilities/4` leaves out only the disabled.
3. **Who may ask.** A workload whose people agreement holds, asked at each call by the same function
   as a read of the directory (`Ehos.People.Agreements.reading?/2`). Whoever holds
   `ehos.people.manage` at the platform gives and withdraws it, per environment, and an ephemeral
   environment gets it as
   [D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md)
   says. There is no new key in `ehos.yaml`. A person's credential is refused, so `ehosctl` gets no
   command: a person who manages role bindings lists them already.
4. **"No" and "could not tell" stay apart.** Only a 200 is an answer. A capability that the version
   in force does not declare, a platform capability included, refuses the whole request as
   `unknown_capability` (422): a misspelt name, or a new version still rolling out, must not read as
   a person's lost access. No agreement is 403, too many calls 429 with `Retry-After`. On these, on a
   5xx and on no answer, the application accepts no new assignment, and removes none.
5. **How fresh.** Each call reads the database, and nothing is cached. A role taken away is seen by
   the next check. The answer is true of that moment only, so the application asks again when the
   form is submitted, and never accepts a person on an earlier answer.
6. **Limits.** From 1 to 100 people and 1 to 20 capabilities in a call. The calls count in the 600 a
   minute that one principal has for `/api/v1/people`. EHOS reads the version in force once and the
   people's roles in one query, not one for each person.
7. **What is recorded.** A refusal, at most 60 a minute, as a workload's refused read is
   ([D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)).
   An answered check is not, as an allowed read is not.
8. **Capabilities with a scope are outside this record.** Role bindings hold no scope values:
   [D-40](0040-queries-in-the-contract-with-scope.md) is proposed, and
   [#94](https://github.com/EmpoweredHouse/eh-os/issues/94) is open. The manifest does not say which
   capability has a scope, so EHOS cannot refuse one here. The application, whose contract declares
   the scope, must not take `true` as enough for such a capability. D-40, when accepted, must say
   how this call carries scope values.

The application keeps its half: whether the person who assigns may assign, and whether the
candidate may see each linked record, by its own rules.

### Consequences

- Good, because an application can offer only people who hold what a task needs, and check the chosen
  one again on submit, also when they never signed in.
- Good, because the check and the credential share one calculation, so a role, a new version or a
  disabled person changes both.
- Good, because an application that reads people today needs no new agreement.
- Bad, because a people agreement given before this record comes to cover more than its giver saw:
  who of the company holds a capability in that application. It tells nothing of other applications,
  and the application already sees the capabilities of each person who signs in. Mitigation: the
  people page says what the agreement covers, and the changelog says that it grew. **This is the
  choice to confirm before the record is accepted**; the alternative is under the first option below.
- Bad, because an application can ask about everyone in turn, and no row says so. Mitigation: the
  rate limit, and the agreement, whose withdrawal refuses the next call.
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
  environment, one invited with a role bound, one disabled, an agent and an unknown id: only the
  first is `true`, whoever is signed in to the application (P-6).
- A role taken away, and a person disabled, turn the next check to `false`; given back, to `true`.
- For a set of roles and versions, `holds_all` for a joined person agrees with the `cap` of a
  credential issued to them at that moment.
- An undeclared and a platform capability are refused as `unknown_capability`, never answered
  `false` (P-9).
- Before the agreement and after its withdrawal the call is 403 and recorded within D-145's bound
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
- It could ask for an agreement of its own, a second value of `needs.people`. Then no agreement
  grows after it was given, and a people manager sees the difference. It costs a new version of
  `ehos.yaml`, a level on the agreement and on an environment template's, and a second decision in
  each environment. This record takes the existing agreement, because what is added is only about
  the asking application.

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

## More information

Decided under [#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689). Not red-teamed yet; that
comes before it is accepted. No code depends on it until then.

When it is built, these change with it: [people-api.md](../people-api.md),
[refusals.md](../refusals.md), the route's row in [ehosctl.md](../ehosctl.md),
[the people directory](../architecture/authority/people-directory.md), P-7's exception in
[TESTING.md](../TESTING.md#a1-the-nine-properties), and the client in ehos_contract's
`ehos_contract_auth`.

Revisit when D-40 is accepted, when an application needs to know why the answer is no, or when one
needs to find eligible people among more than it can page through.
