---
status: proposed
date: 2026-10-08
decision-makers: []
consulted: []
---

# D-82 · A person without an EHOS capability sees only their own access in the console: their applications, roles, credentials, the `ehos.yaml` check and their own audit rows

## Context and problem statement

Until now the console's people were the people who run EHOS: administrators, application
administrators and platform operators ([D-31](0031-roles-and-the-union-credential.md)).
[D-80](0080-ehos-s-api-lists-people-to-ehos-people-read-and-manages-them-for-ehos-people-manage.md)
makes everyone who signs in to any application a person in EHOS: every Appunite employee, Rehmed's
staff, TaxVision's clients. They sign in to the console with the same account, and most of them hold
no EHOS capability at all, only roles in the applications they use.

An invitation already gives nothing ([D-35](0035-people-join-by-invitation.md)), and each page that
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

1. **The infrastructure pages need an EHOS capability.** Environments and Resources open to whoever
   holds any `ehos.*` capability at any scope; everyone else sees only their own access.
2. **A capability of its own for the infrastructure pages**, `ehos.platform.view`, bound like any
   other.
3. **Keep the pages open to anyone signed in.**

## Decision outcome

Chosen option: **"The infrastructure pages need an EHOS capability"**, because whoever holds one
already works on EHOS and needs the environments and resources their bindings, credentials and
deployments name, and whoever holds none never does, so no one has to bind anything (driver 4).

1. **A person who holds no `ehos.*` capability** at any scope sees, under "Your access":
   - **My roles**: each binding they hold, an application's roles included, and their agents, as
     today. Each application environment they hold a role in has a link to its pages, at its
     address ([D-68](0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)),
     so this is where they find their applications.
   - **Credentials**, as today.
   - **Check `ehos.yaml`**, as today ([D-51](0051-ehos-yaml-is-defined-by-ehos.md)).
   - **My activity**: the audit rows whose principal is them or an agent they own, refusals
     included, read only.
   - Their settings.
2. **Environments and Resources** need some `ehos.*` capability at any scope, through
   `EhosWeb.Authorize`, so the navigation follows. An environment's page goes with its list.
3. **A capability someone holds opens what it opens today**: `ehos.audit.read` the full record
   within its scopes, `ehos.application.register` the applications, `ehos.people.read` the people
   (D-80), and so on. My activity stays for everyone, a holder of `ehos.audit.read` included.
4. **An application's own roles are not EHOS capabilities.** A role in appunite-equipment shows the
   application in My roles and opens nothing else in the console.

### Consequences

- Good, because an employee, a contractor or a client signing in to the console sees where they
  can go and what was done in their name, and nothing of the installation's infrastructure.
- Good, because nothing has to be bound for that; an invitation stays enough.
- Bad, because "holds any `ehos.*` capability" is coarse: someone who only reads people
  (`ehos.people_reader`) also sees the environments. Mitigation: environments and resources hold
  no secret ([FM-24](../TESTING.md#authority)), and option 2 can still be taken if a role appears
  that must not see them.
- Bad, because the decision moves two pages from "anyone signed in" to a check, so the tests and
  the navigation that assume them open change.
- Neutral: the audit record is unchanged; My activity is a narrower query over it.

### Confirmation

- A person with no binding, and a person with only an application's role, see exactly My roles,
  Credentials, Check `ehos.yaml`, My activity and their settings in the navigation, and are
  refused at `/environments`, `/environments/:name` and `/resources`.
- A person holding any `ehos.*` capability at any scope sees Environments and Resources.
- My activity shows a person's own rows and their agents', never anyone else's, with and without
  `ehos.audit.read`.
- My roles links each application environment a person holds a role in to its address, and no
  other.

## Pros and cons of the options

### The infrastructure pages need an EHOS capability

- Good, because it follows from what people already hold, with nothing to bind.
- Bad, because any EHOS capability opens both pages, however unrelated.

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

Revisit when a role appears that holds an EHOS capability but must not see the infrastructure,
which is option 2's condition.
