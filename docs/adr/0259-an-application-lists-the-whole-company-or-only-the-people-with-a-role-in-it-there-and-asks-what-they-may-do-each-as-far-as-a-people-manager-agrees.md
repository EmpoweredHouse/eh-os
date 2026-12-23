---
status: accepted
date: 2026-12-23
decision-makers: [Emil]
consulted: []
---

# D-259 · An application lists the whole company, or only the people with a role in it there, and asks what they may do, each as far as a people manager agrees

## In short

An application can read all the people of the company or nobody. A tool that records laptops needs
everyone. A sales application that gives Anna's task to Ben needs only the people who work in it,
and must know that Ben may do tasks. Today it gets every name in the company, clients included, and
still cannot tell. With this decision, an application asks for the whole company or only for its own
people, and says which list it wants each time. Apart from that, it can ask whether a person may do
a certain thing in it. A people manager agrees to each part, for each environment. The application
still decides who may see each of its records.

## Context and problem statement

An application's workload reads the people directory as itself, under a people agreement
([D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)).
There is one value to ask for, `needs.people: read`, and it opens the whole directory: everyone the
installation has, in every application, people from outside the company included. A person there is
an id, an email, a name, a state and whether they have a second factor
([D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)).

Applications ask two different questions, and the directory answers only the first:

- **Whom is this record about?** A tool that records laptops names whoever got one. That person may
  never open the tool, so the list is the company. This is the case D-80 was written for.
- **Who may do this here?** [#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689) asks for
  named assignment of tasks. The list is the people who work in this application, in this
  environment, and of them those who may do tasks. `joined` says that someone is in the company, not
  that they hold anything in the application.

D-80 names the first half of the gap itself: a reader sees every person, clients and contractors
included, and a filter "by role, or by the applications a person is bound in" is "the expected next
step".

Nothing else EHOS offers an application answers the second question. A credential carries the
capabilities of its own subject, the person who assigns
([D-31](0031-roles-and-the-union-credential.md)). The grants API changes access
([D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md)).
Listing role bindings needs `ehos.role_binding.manage`, and a workload can be bound no role (D-81).

EHOS has the facts already. A role binding names a person, an application and an environment, and
`Ehos.RoleBindings.application_capabilities/4` works out what a person's roles grant when EHOS
issues a credential. So the question is who may ask, what the answer tells, and what it does not
promise.

## Decision drivers

1. **An application learns no more than it needs**: not the company when it needs its own people,
   and nothing of other applications, other environments, or the roles behind an answer.
2. **Both questions are legitimate**, and one application can have both.
3. **An application never gets another list than the one it named**: a narrower one taken for the
   company, or a wider one taken for its own people, is a wrong answer that looks right.
4. **An unanswered question is never a negative answer** ([P-9](../TESTING.md#a1-the-nine-properties)).
5. **One rule decides**: a check and a credential issued at the same moment do not disagree on what
   a person's roles grant.
6. **Whoever answers for the company's people agrees to exactly this**, not to something it was
   later taken to include. What works today keeps working.
7. **Asking gives nothing** ([P-6](../TESTING.md#a1-the-nine-properties)): no role, no credential, no
   change to a record.
8. **EHOS holds no records of an application**, so it does not decide who may see one
   ([D-15](../ADR.md#d-15)).

## Considered options

1. Two settings: which list, the company or the application's people, and whether it may ask what
   they hold
2. One level: `read`, or `read_capabilities`, which adds the check to the whole directory
3. `read` itself narrowed to the application's people
4. Each person's capabilities in the directory's answers
5. The workload reads its application's role bindings and works the answers out
6. The application remembers whoever signed in, and what they held

## Decision outcome

Chosen option: **"Two settings"**, because whom an application sees and what it may ask about them
are agreed for different reasons, and only this gives each application the one it needs without the
other.

1. **What an application asks for.** `ehos.yaml/v9` makes `needs.people` a mapping:

   ```yaml
   needs:
     people:
       list: application    # or: company
       capabilities: check  # optional
   ```

   `list` is required. `company` is what `read` is today, and includes `application`. The files of
   v3 to v8 stay valid, and their `read` means `list: company` with no check. In the deployment's
   spec, `people: "read"` stays, and says that the workload asks at all, which is what the sign-in's
   clients and the operator need. The two parts go beside it in a key of their own, and a spec
   without that key means `company` with no check.
2. **The company, or the application's people.** `GET /api/v1/people` takes `in`:

   | `in` | Lists |
   | --- | --- |
   | `company` | Everyone the directory lists today |
   | `application` | The people bound, in the workload's application and environment, at least one role that the version in force there declares |

   The application and the environment are the workload's, from its credential; the request cannot
   name others. A workload is listed the invited and the joined and never the disabled, as today,
   and both lists take `state`, `q`, `limit` and `after`. `application` is not "employees": a client
   with a role in this application is on it, and clients of the others are not. A platform role puts
   nobody on the application's list, and neither does an account of the application's own
   ([D-242](0242-a-person-the-company-lets-in-is-a-person-in-ehos-and-a-person-who-comes-to-one-application-by-themselves-is-an-account-of-that-application.md)).
   With `in=application` a person is `id`, `email`, `name` and `state`, and nothing more. A person's
   credential has no application, so `in=application` with one is 422 `invalid`.
3. **The list is always the one named.** A list the agreement does not cover is refused, not
   narrowed. Where the active deployment asks in the new form, each request for a list names `in`,
   and one without it, or with a parameter EHOS does not know, is 422 `invalid`: a misspelt filter
   must not widen the answer. Everyone else may leave `in` out, which means `company`, as every
   request does today. The `Link` to the next page carries `in` and `capability` with the rest, so
   page 2 is of the same list.
4. **Only those who may do it.** With `capabilities: check`, `in=application` also takes
   `capability`, 1 to 20 names separated by commas, as `state` is, and lists only the joined people
   who hold every one, whichever of their roles grant them. A repeated `capability` is 422
   `invalid`, since a parser that keeps the last one would answer a wider question. EHOS filters
   before it cuts the page, so a page is short only when it is the last. It is the question of point
   5 over the whole list, so one call fills a form. `state` beside it is 422 `invalid`, and so is
   `capability` with `in=company`: whoever holds one has a role here, and so is on the application's
   list.
5. **A check of named people.** `POST /api/v1/people/capability-checks`, not served at the
   deprecated `/api`, under `capabilities: check` and either list. It is a `POST` so that the ids
   stay out of addresses and their logs; it changes nothing, and may be sent again.

   ```json
   {"people": ["6f1c…", "91ab…"], "capabilities": ["office.open_month"]}
   ```

   ```json
   {"checks": [{"person": "6f1c…", "holds_all": true},
               {"person": "91ab…", "holds_all": false}]}
   ```

   `holds_all` is true when the person has joined, is not disabled, and their roles there grant
   every capability named, by the version in force. It is false when any of these fails, with no
   reason given; so a person who lost their last role here is `false`, not an error. The state is
   checked beside the capabilities: a role can be bound to someone invited who has not joined, and
   `application_capabilities/4` leaves out only the disabled. Like the credential, the answer says
   what roles grant and does not read a capability's `principals` ([manifest.md](../manifest.md)).
6. **One person by id, under either list.** `GET /api/v1/people/:id` answers for any person, as
   today, also under `list: application`, and there without the second factor. A task done last year
   still names whoever did it, after they lost their role. The application has an id only because a
   list, a sign-in or another application gave it one, and ids are random, so nobody is found by
   trying. EHOS could limit this to people who have or had a role there. A removed role binding is
   deleted, but the audit record keeps that it was made. That is not done: it would rest an answer
   to an application on the audit record, or on a history kept for this alone, to hide a name from
   an application that already holds the person's id. It would also leave a record about someone who
   never had a role with no name, once an agreement is lowered from `company`.
7. **The agreement has the same two parts.** Whoever holds `ehos.people.manage` at the platform
   gives it, per application and environment, and may give less than is asked: the narrower list, or
   no check. What holds is, for each part, the lower of what the active deployment asks and what is
   agreed, decided at each call. Every agreement given before is `company` with no check, and so is
   each one an environment template holds
   ([D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md));
   its other rules hold.
   - **Agreeing again sets both parts**, up or down, as the mail agreement's does
     ([D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)),
     and is recorded.
   - **A request that names neither part**, as an older `ehosctl` sends, leaves both parts of a
     standing agreement as they are. Over one that came from a template, it makes the agreement that
     person's own, as today (D-161). Where none stands, it agrees to `company` with no check if a
     deployment asks in the old form, and is refused 422 `invalid` otherwise.
   - **Nothing wider than asked**: 409 `wider_than_asked`. Asked means by any deployment in force
     there, one still rolling out included, so a people manager can agree before the version that
     needs it is active. Until then the active one bounds what holds. The mail agreement waits for
     the active one, which here would stop assignment from the rollout until someone agrees.
   - **On a template** the same person sets both parts, and setting them again changes both and
     makes them the one who set it. Nothing asks there, so nothing bounds them; each environment is
     held to what its deployment asks. A request that names neither part leaves a standing one as it
     is, and gives a new one for `company` with no check. An environment that has its agreement
     already keeps it, and is changed by agreeing there.
   - The people page, the preview of a deployment and the template's page name both parts, and say
     what each lets the application learn (Consequences).
8. **EHOS does not know who is behind the question.** The workload asks as itself, and a person's
   credential is refused the check, though the directory's reads admit one. The agreement is the
   application's; no person is given anything. Before it asks, the application checks that the
   person signed in may assign, and it shows them whom they may choose, not what those people hold.
   EHOS cannot see whether it does. `ehosctl` gets no command for the check or the application's
   list, since a person who manages role bindings lists them already; its commands that agree gain
   the two parts.
9. **"No" and "could not tell" stay apart.** Only a 200 is an answer. On anything else, and on no
   answer, the application accepts no new assignment and removes none.

   | Status | Code | When |
   | --- | --- | --- |
   | 422 | `unknown_person` | An id in a check names no person, an agent's included. EHOS deletes nobody, so it is the caller's mistake and not lost access |
   | 422 | `unknown_capability` | The version in force does not declare the capability; a platform capability included |
   | 422 | `invalid` | An id that is malformed, a value outside the limits, or parameters that do not go together |
   | 403 | `not_agreed` | A request with `in` or `capability`, or a check, that no agreement covers or the active deployment does not ask for |
   | 429 | | Too many calls, with `Retry-After` |

   A list without `in`, and one person by id, keep answering 403 `forbidden`, as today. A 422
   refuses the whole request and names what was wrong. An id given twice is answered once.
   `unknown_capability` can last: a version is in force from the decision to deploy it, also when
   that deployment fails and the pods of the one before go on. Until the next deployment, a
   capability the new version dropped is refused to the old code, and one it took from a role is
   `false`, as a credential issued then would have it; someone whose only role it dropped is off the
   application's list. Asking again does not help, so the application logs it for whoever runs it.
   The console shows that the two versions differ.
10. **How fresh.** Each call reads the database, and nothing is cached. A role taken away is seen by
    the next call. The answer is true of that moment only, so the application checks the chosen
    person again when the form is submitted, and never accepts them on an earlier answer.
11. **Limits.** From 1 to 100 people and 1 to 20 capabilities in a check. The calls count in the 600
    a minute that one principal has for `/api/v1/people` on each node of the governance plane. The
    first two numbers are assumed, not measured. EHOS reads the version in force once and the
    people's roles in one query; the lists, the check and the credential share the condition on role
    bindings and the union of what roles grant.
12. **What is recorded.** A 403, at most 60 a minute, with the directory's refused reads for the
    lists and counted apart from them for the check
    ([D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md)).
    A 422 is not, as no decision was made about anyone, and an answer is not, as an allowed read is
    not.
13. **Capabilities with a scope are outside this record.** Role bindings hold no scope values:
    [D-40](0040-queries-in-the-contract-with-scope.md) is proposed, and
    [#94](https://github.com/EmpoweredHouse/eh-os/issues/94) is open. The manifest does not say which
    capability has a scope, so EHOS cannot refuse one here. The application, whose contract declares
    the scope, must not take `true`, or a place on the filtered list, as enough for such a
    capability: that person's own call can still be refused for want of a value. D-40, when
    accepted, must say how these calls carry scope values.

The application also keeps the other half of the question: whether the candidate may see each
linked record, by its own rules.

What each kind of application asks for:

| Application | `list` | `capabilities` |
| --- | --- | --- |
| Records which laptop a person got | `company` | not asked |
| Mentions a colleague who works in it | `application` | not asked |
| Gives a task to someone who may do it | `application` | `check` |
| Both the first and the third | `company` | `check` |

### Consequences

- Good, because an application that needs only its own people no longer gets everyone else's names
  and emails, the clients of other applications included, and the people page shows which
  applications do.
- Good, because one call fills a form with the people who may do a task, and one more checks the
  chosen one on submit, also when they never signed in.
- Good, because the lists, the check and the credential share one rule, so a role, a new version or
  a disabled person changes them together.
- Good, because no agreement grows after it was given, and every application deployed today goes on
  as it is.
- Bad, because it costs a new version of `ehos.yaml` and one of `ehos.manifest` that takes it, a key
  in the `EhosDeployment` resource, two parts on the agreement and on a template's, and a decision
  in each environment. A place that goes on taking `people: "read"` for the whole directory would
  open it to an application that asked for less: the agreements decide by it, and the preview
  compares by it. Mitigation: a test for both, below. EHOS is released first, its custom resource
  and operator with it, then ehos_contract and `ehosctl`, then the applications.
- Bad, because an older EHOS put back over the changed database, or still serving beside a newer one
  during an upgrade, reads `people: "read"` as the whole directory. It issues no new credential
  while the database holds a migration that it does not ship (`Ehos.Audit.NewerDatabase`), so once
  it serves alone, this lasts at most the ten minutes of those already issued. While both serve, it
  accepts those that the newer one issues, so this lasts until its pods are gone. Each release that
  changes what is asked or what an agreement means therefore ships a migration. No test of the new
  version can guard an older one.
- Bad, because `read` stays, and an application that asks for the company when it needs its own
  people still gets it. Mitigation: the people manager can agree to the narrower list, the page
  names what each opens, and the documentation shows `application` first. A generated application
  asks for no people.
- Bad, because an application agreed only to its own people can still read anyone whose id it has:
  their name, email and state (point 6). One lowered from `company` keeps the ids it saved, so for
  it the lower agreement stops new names and not the known ones. Accepted by the user on 23 December
  2026, so that an old record can still show a name. Mitigation: it has to have the id,
  and the page where they agree says so.
- Bad, because an older `ehosctl` cannot agree for an application that asks in the new form.
  Mitigation: the refusal says to use the console or a newer `ehosctl`.
- Bad, because an application that forgets to check the person who assigns shows them who holds a
  capability. EHOS cannot refuse that, as it cannot for the directory. Mitigation: the example
  application checks first, and the API's page says that it must.
- Bad, because an application with the check can learn which of its capabilities every person holds,
  and no row says so. Accepted, because it is about the application's own capabilities and a people
  manager agreed to exactly that. Mitigation: the page where they agree says so, and a withdrawal
  refuses the next call.
- Bad, because `true` for a capability with a scope is not enough, and nothing in the answer marks
  it (point 13). The part of #2689 that asks whether a required scope is covered stays open, under
  D-40. Mitigation: the API's page says so before its first example.
- Bad, because assigning now needs EHOS to be up: D-81's exception to
  [P-7](../TESTING.md#a1-the-nine-properties) grows by one call. Mitigation: the rest of the
  application, and work already assigned, do not depend on it.
- Bad, because access can go between the last check and the write. Mitigation: the check chooses a
  person and authorizes nothing. When the assignee acts, their own credential decides, and it can
  still carry a role taken away for up to ten minutes
  ([D-33](0033-credential-format-and-keys.md)).
- Bad, because `false` does not say why, so the page cannot tell Anna whether Ben lacks a role or
  has not joined. The directory gives his state, and whoever manages role bindings sees the rest.
- Neutral: assignment binds no role. Where the contract has a rule for it, D-112 grants one as a
  separate act of the person.

### Confirmation

To be written with the code:

- `in=application` lists a person bound a role there, and none of: one bound only in another
  environment or another application, one with only a platform role, one whose only role the version
  in force no longer declares, an agent, one disabled (P-6). Its people carry no second factor.
- With an agreement only to `application`, `in=company` is 403, never a shorter list; with one to
  `company`, both lists answer. A new-form workload that leaves `in` out, or misspells a parameter,
  is 422.
- Following `Link` through a list longer than a page gives that list and nobody else: the company's,
  the application's and one filtered by two capabilities, among people who hold only the first, only
  the last, and both through two roles.
- Every deployment and agreement made before this reads the whole directory with no `in`, as before,
  and is refused the check and `capability`. A people manager still lists the disabled.
- A person who holds every capability, one who lacks one of them, one who holds them only in another
  environment, one invited with a role bound and one disabled: only the first is `true`, whoever is
  signed in to the application (P-6). The list filtered by the same capabilities holds the first and
  no other.
- A role taken away, and a person disabled, turn the next check to `false` and take the person off
  the next list; given back, they return. By id, the person is still answered.
- For a set of roles and versions, `holds_all` for a joined person agrees with the `cap` of a
  credential issued to them at that moment.
- An undeclared and a platform capability, an unknown person, an agent and a malformed id are each
  refused with their code, never answered `false` (P-9), also after a failed deployment that dropped
  the capability.
- An application that asks in the new form still signs in as a client and reads what it is agreed,
  in a preview by its template's agreement too, and through the operator on a cluster.
- Agreeing again raises and lowers each part, in an environment and on a template; naming neither
  part changes neither part of a standing agreement; anything wider than asked is refused, and what
  a deployment still rolling out asks can be agreed, and does not hold until it is active.
- The preview of a deployment shows a wider list, and the check, as an addition.
- With no agreement, with one that lacks the part, and after a withdrawal, the call is 403 and
  recorded within D-145's bound ([FM-20](../TESTING.md#authority), [FM-21](../TESTING.md#authority));
  a person's credential is refused the check.
- A check leaves the role bindings and the audit record's allowed rows as they were.
- With the governance plane stopped, the call fails and the application's other pages serve (beside
  P-7's test).
- In ehos_contract, an example application covers permitted, denied, unavailable and restored, and
  refuses to take a `true` for a capability its contract gives a scope.

## Pros and cons of the options

### Two settings: which list, and whether it may ask what they hold

- Good, because each part is agreed for its own reason, and the four combinations are each some
  application's need.
- Good, because the rule stays in EHOS, where a change to it reaches every application at once.
- Bad, because a people manager reads two parts where there was one yes.
- It could also require the credential of the person who assigns, as D-112's grants do. Rejected: a
  grant changes access and this does not, and the application checks again after the assignment,
  when that person may not be there.

### One level: `read`, or `read_capabilities`

- Good, because it is one value, shaped as the mail agreement's level.
- Bad, because an application that assigns tasks gets the whole company to find the few who work in
  it (driver 1), and asks about each of them: 2,000 people take 4 lists of 500 and 20 checks.
- Bad, because the narrower list, added later, takes another version of `ehos.yaml` and every
  agreement again.

This was the first draft of this record. Google keeps the two questions apart as well: any caller
may
[test their own permissions](https://cloud.google.com/iam/docs/testing-permissions), and
[another principal's access](https://cloud.google.com/policy-intelligence/docs/troubleshoot-access)
takes roles of its own.

### `read` itself narrowed to the application's people

- Good, because nothing is added and no application sees the company.
- Bad, because the laptop's owner is often someone with no role in the tool, so the case D-80 was
  written for ends (driver 2).
- Bad, because applications deployed today would lose people from their lists with no change of
  theirs (driver 3).

### Each person's capabilities in the directory's answers

- Good, because one call gives the list and who is eligible.
- Bad, because every reader of the directory gets everyone's capabilities, needed or not (driver 1),
  and D-80 keeps roles out of it.
- Bad, because a list already read is what an application would be tempted to trust on submit.

### The workload reads its application's role bindings and works the answers out

- Good, because it needs no new question, only a new reader of a list that exists.
- Bad, because it shows roles, who granted them and why, which no assignment needs.
- Bad, because each application then repeats the rule: the version in force, roles that are gone,
  the person's state (driver 5).

### The application remembers whoever signed in, and what they held

- Good, because it needs nothing from EHOS, and works while EHOS is down.
- Bad, because someone who has not signed in is unknown, and a role taken away stays until they sign
  in again. That is the confident wrong answer #2689 is about.

## More information

Decided under [#2689](https://github.com/EmpoweredHouse/eh-os/issues/2689), and accepted by the user
on 23 December 2026, before the developer of the first application that needs it had answered there.
It is not built yet: [the plan](../plans/an-application-s-own-people.md) has the steps. It extends
D-80, whose list has no filter by application, D-81, whose `needs.people` has one value, and D-161,
whose template agreement has none.

Red-teamed twice on 23 December 2026, on the record alone, by two subagents that only read, one
round each time. No test was run. The first run attacked the draft with one level, and its findings
on the check stand in the text. The second attacked this text. It had nine findings from the red
team, three of them high, and eight more from the blue. All seventeen changed the record. The ones
that mattered most: page 2 of a list lost the list's name and gave the company; a repeated
`capability` kept only the last; a misspelt parameter widened the answer; an older `ehosctl` that
agreed again widened the agreement; and the record said that EHOS cannot know who once had a role,
when the audit record holds it. Reading anyone by id was kept as a choice, with its cost in the
Consequences.

When it is built, these change with it: [people-api.md](../people-api.md),
[ehos-yaml.md](../ehos-yaml.md), [manifest.md](../manifest.md), [agreements-api.md](../agreements-api.md),
[refusals.md](../refusals.md), the routes' rows in [ehosctl.md](../ehosctl.md),
[the people directory](../architecture/authority/people-directory.md), P-7's exception in
[TESTING.md](../TESTING.md#a1-the-nine-properties), and the client in ehos_contract's
`ehos_contract_auth`.

Revisit when D-40 is accepted, or when an application needs to know why the answer is no.
