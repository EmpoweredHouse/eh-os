---
status: proposed
date: 2026-11-19
decision-makers: [Emil]
consulted: []
---

# D-190 · The application's side may also remove a service entry for its application

*Amends [D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md),
rule 2 (who sets and removes a service entry).*

## Context and problem statement

[D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)
lets an environment template name, for an application, a utility service that EHOS copies into
each ephemeral environment of the application from a production environment. Its rule 2 gives the
entry to two sides: the service's side, a person who holds `ehos.application.deploy` over the
service, sets and removes it; the application's side, a person who holds `ehos.release.approve`
over the application, only agrees to the hosts outside the installation that the service names. Its
rule 3 refuses the application's deployment in a preview when the copy cannot be made: the
preview's quota has no room for both workloads, or a secret of the service has no value there.

The security review of the first step that builds it
([#1744](https://github.com/EmpoweredHouse/eh-os/issues/1744)) found what the two rules give
together. A person who may deploy a utility service sets an entry for an application that asks for
it; the copy cannot be made, for want of room or of a secret; every preview of the application is
now refused, and only the service's side can remove the entry. D-188's mitigation, "removing the
entry restores today's behaviour", is open to the service's people alone, who may not be reachable
when a reviewer of the application waits for a preview. The application's side can withdraw its
agreement to the hosts, but an entry whose service names no host needs no agreement, so there is
nothing for it to withdraw.

## Decision drivers

1. An application's people can always get their previews back without anyone else, as they could
   before D-188.
2. Nobody gains, through a template, authority over a utility service they do not hold (D-188,
   driver 2): which service runs beside which application stays the service's side's choice to
   make.
3. Each change to a template is a decision recorded with the person who made it, and checked again
   under D-47's lock, as every template entry is.

## Considered options

1. The application's side may also remove a service entry for its application
2. Only the service's side removes an entry, as D-188 decides
3. A copy that cannot be made is skipped and recorded, and the application is deployed without it

## Decision outcome

Chosen option: **"1. The application's side may also remove a service entry for its
application"**, because it gives the application's people back the control over their previews
that D-188 took (driver 1) and gives them nothing over the service (driver 2): removing an entry
copies nothing, and only the service's side can set one again.

A service entry is removed by either side: a person who holds `ehos.application.deploy` over the
service at its scope or the whole platform, or a person who holds `ehos.release.approve` over the
application at its scope or the whole platform. Setting an entry, and choosing its source, stays
the service's side's alone. The removal is recorded with the person who made it, and the record
says which side removed it. A copy already in an ephemeral environment stays until the
application's next deployment there, as D-188's rule 6 says of any removal.

The rest of D-188 holds as written.

### Consequences

- Good, because a service entry whose copy cannot be made stops an application's previews only
  until one of the application's own people removes it.
- Good, because the application's side gains no authority over the service: it can take the copy
  out of its previews, never put one in or choose its build.
- Bad, because the application's side can remove an entry the service's side wanted kept, and its
  previews then run without the service, as before D-188. Mitigation: the removal is recorded with
  the side that made it, and the service's side can set the entry again; a disagreement between
  the two is the people's to settle, as for a service agreement withdrawn by either side.
- Bad, because the removal route now takes two capabilities, so who may call it is wider than who
  may set an entry. Mitigation: each is checked at its own party's scope, before any other name is
  read, as the other template entries are.

### Confirmation

- A service entry is removed by a person who holds `ehos.release.approve` over the application at
  its scope or the whole platform, and the audit record names the application's side; one who
  holds it in one environment only, or over another application, is refused and recorded.
- The application's side cannot set an entry or change its source.
- Each answer of the removal route reads the same for a service or a template that is none as for
  one that holds no entry, for either side (#1689).
- In ehos-tools: `ehosctl env template service-entry remove` works for either side.

## Pros and cons of the options

### 1. The application's side may also remove an entry

- Good, because the application's people need no one else to restore their previews.
- Good, because the change is one more capability on one route; nothing about copying changes.
- Bad, because either side can undo the other's wish, as with a service agreement.

### 2. Only the service's side removes an entry

- Good, because the service's people alone decide where their service runs, as D-188 has it.
- Bad, because an entry whose copy cannot be made stops every preview of the application until a
  person who may deploy the service acts.

### 3. A copy that cannot be made is skipped and recorded

- Good, because no entry can stop an application's previews.
- Bad, because a preview then runs without the service, and its reviewer sees the application fail
  where the service should answer: D-188 refuses the deployment precisely because a preview missing
  its service without saying why is the problem it solves.

## More information

Decided under [#1713](https://github.com/EmpoweredHouse/eh-os/issues/1713), where the user chose,
on 19 November 2026, that both sides may remove an entry, written as a record that amends D-188. The
finding came from the security review of
[#1744](https://github.com/EmpoweredHouse/eh-os/issues/1744). Once accepted, it is built before
step 2 of [utility-services-in-previews.md](../plans/utility-services-in-previews.md), which makes
the copies a removal undoes.

Revisit this record if a third party to a service entry appears, such as a person who manages the
template, or if a copy that cannot be made stops being a refusal.
