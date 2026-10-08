---
status: accepted
date: 2026-10-08
decision-makers: [Emil]
consulted: []
---

# D-82 · Only the people who deploy and run the platform see its environments and resources; everyone else sees only their own access in the console

## Context and problem statement

Until now the console's people were the people who run EHOS: administrators, application
administrators and platform operators ([D-31](0031-roles-and-the-union-credential.md)).
[D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)
makes everyone who signs in to any application a person in EHOS: every Appunite employee, Rehmed's
staff, TaxVision's clients. They sign in to the console with the same account, and most of them hold
no EHOS capability at all, only roles in the applications they use.

An invitation already gives nothing ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), and each page that
changes something checks its capability. But some pages are open to anyone signed in. A person
with no role sees today every environment and what the operator reported about it, and every data
resource with its provider and version, because a binding, a credential and a deployment name
them. That was harmless while only operators signed in. For a TaxVision client it shows the
installation's infrastructure to someone outside the company. And what such a person needs is
missing: which applications they can open, and what was done in their name.

## Decision drivers

1. **Least privilege by default.** A person sees what is theirs, and more only through a role
   someone bound ([D-31](0031-roles-and-the-union-credential.md),
   [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)).
2. **The navigation and the page cannot disagree** (`EhosWeb.Navigation`, through
   `EhosWeb.Authorize.permits?/2`).
3. **A person can see what was done in their name**, by them or by their agents, without the power
   to read anyone else's record.
4. **No new role to bind for the ordinary case.** A company with hundreds of employees must not
   bind each one something just to see the console.

## Considered options

1. **The infrastructure pages need a platform capability**: one of those that register, deploy,
   approve releases, manage environments or manage resources, at any scope. Everyone else sees only
   their own access.
2. **The infrastructure pages need any EHOS capability**, whatever it is.
3. **A capability of its own for the infrastructure pages**, `ehos.platform.view`, bound like any
   other.
4. **Keep the pages open to anyone signed in.**

## Decision outcome

Chosen option: **"The infrastructure pages need a platform capability"**, because exactly the
people who register, deploy and run applications need the environments and resources their work
names, they are a small group someone bound deliberately, and nobody else has to be bound anything
(driver 4). Deploying and changing the platform already need these capabilities; this record makes
seeing it need them too.

1. **Every person** sees, in the console:
   - **My roles**: each binding they hold, an application's roles included, and their agents, as
     today. Each application environment they hold a role in that serves pages (its deployment in
     force declares `sign_in`) has a link to them, at its address ([D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)),
     so this is where they find their applications; one without pages is named, without a link.
   - **Credentials**, as today.
   - **Check `ehos.yaml`**, as today, under Tools ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)).
   - **My activity**: the audit rows whose actor is them or an agent they own, refusals included,
     read only. It filters on the actor alone, never on the subject, so a row where someone else
     acted on them is not shown; it reads newest first, in pages, on an index over
     `(actor_id, occurred_at)`, and labels only the principals of the rows it returns.
   - Their settings, from the menu at the sidebar's foot.
2. **Environments and Resources** need, at any scope, one of the platform capabilities:
   `ehos.application.register`, `ehos.application.deploy`, `ehos.release.approve`,
   `ehos.environment.manage` and `ehos.resource.manage`. The check is one query in
   `Ehos.Authority`; `EhosWeb.Authorize`, which today takes a list of capabilities only within an
   application, gains "any of these, at any scope", so the navigation follows. Holding one at any
   scope, one application included, opens the whole installation's environments and resources, as
   the pages are today: the group that holds these capabilities is small and runs the platform.
   Narrowing the pages to the holder's applications is left until someone holds a platform
   capability for one application who must not see the others. Any later read of environments or
   resources through `/api` needs the same. An environment's page goes with its list. Today
   the roles `ehos.administrator`, `ehos.application_administrator` and `ehos.platform_operator`
   hold them; `ehos.people_reader` (D-80), `ehos.audit.read` alone and
   `ehos.role_binding.manage` alone do not open them.
3. **A capability someone holds opens what it opens today**: `ehos.audit.read` the full record
   within its scopes, `ehos.application.register` the applications, `ehos.people.read` the people
   (D-80), and so on. My activity stays for everyone, a holder of `ehos.audit.read` included.
4. **An application's own roles are not EHOS capabilities.** A role in appunite-equipment shows the
   application in My roles and opens nothing else in the console.

### Consequences

- Good, because an employee, a contractor or a client signing in to the console sees where they
  can go and what was done in their name, and nothing of the installation's infrastructure.
- Good, because nothing has to be bound for that; an invitation stays enough.
- Bad, because the list of platform capabilities is one more thing to keep current: a capability
  added later about the platform has to join it, or its holders will not see the environments it
  names. Mitigation: the list lives in `Ehos.Authority` beside the catalogue, and a test fails when
  a catalogue entry is in neither the list nor an explicit exclusion.
- Bad, because an application administrator bound to one application, who may be a contractor,
  sees every application's environments and resources. Accepted for now, as stated above.
- Bad, because the decision moves two pages from "anyone signed in" to a check, so the tests and
  the navigation that assume them open change.
- Neutral: the audit record is unchanged; My activity is a narrower query over it.

### Confirmation

- A person with no binding, a person with only an application's role, and a person bound only
  `ehos.people_reader` see no Environments or Resources in the navigation and are refused at `/environments`, `/environments/:name` and
  `/resources`. Someone with no binding at all sees exactly My roles, Credentials, Check
  `ehos.yaml`, My activity and their settings.
- A person holding any one of the five platform capabilities at any scope sees both.
- My activity shows a person's own rows and their agents', never anyone else's, with and without
  `ehos.audit.read`.
- My activity never shows a row whose actor is someone else, the person being only its subject.
- My roles links each application environment a person holds a role in to its address, and no
  other.

## Pros and cons of the options

### The infrastructure pages need a platform capability

- Good, because it follows from what the people who run the platform already hold, with nothing to
  bind, and nobody else sees the infrastructure.
- Bad, because the list of platform capabilities has to be kept current.

### The infrastructure pages need any EHOS capability

- Good, because there is no list to keep.
- Bad, because unrelated capabilities open the infrastructure: someone who only reads the people
  directory, or only reads the audit record, would see every environment and resource.

### `ehos.platform.view`

- Good, because who sees the infrastructure is exactly what was bound.
- Bad, because every operator and administrator role has to carry it, and a deployer without it
  would deploy to environments they cannot see.

### Keep the pages open

- Good, because nothing changes.
- Bad, because every employee and every client sees the installation's infrastructure, which
  breaks driver 1 as soon as D-80 makes them people.

## More information

No step's issue: decided with D-80 and
[D-81](0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md).

Revisit when a role appears that holds a platform capability but must not see the
infrastructure, which is the condition for `ehos.platform.view`.
