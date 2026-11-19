---
status: proposed
date: 2026-11-19
decision-makers: [Emil]
consulted: []
---

# D-190 · The application's side may also remove a service entry for its application

*Would amend, once accepted: [D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md),
rules 2 and 3 (who removes a service entry, and what happens to its copy).*

## Context and problem statement

[D-188](0188-a-pull-request-preview-gets-each-utility-service-its-environment-template-names-for-its-application-as-a-copy-of-the-build-in-force-in-a-production-environment.md)
lets an environment template name, for an application, a utility service that EHOS copies into
each ephemeral environment of the application from a production environment. Its rule 2 gives the
entry two sides, each with its own part, and the first step that builds it reads the rule so: the
service's side, a person who holds `ehos.application.deploy` over the service, sets and removes the
entry; the application's side, a person who holds `ehos.release.approve` over the application,
agrees to the hosts outside the installation that the service names, and may withdraw that
agreement. Its
rule 3 refuses the application's deployment in a preview when the copy cannot be made: the
preview's quota has no room for both workloads, or a secret of the service has no value there.

The security review of the first step that builds it
([#1744](https://github.com/EmpoweredHouse/eh-os/issues/1744)) found what the two rules give
together. A person who may deploy a utility service sets an entry for an application that asks for
it; the copy cannot be made, for want of room or of a secret; every preview of the application is
now refused, and only the service's side can remove the entry. D-188's mitigation, "removing the
entry restores today's behaviour", is open to the service's people alone, who may not be reachable
when a reviewer of the application waits for a preview. The application's side can withdraw its
agreement to the hosts: where the service names hosts, the copy is then skipped (D-188, rule 3,
step 2). Where the service names no host, the entry needs no agreement, so there is nothing for it
to withdraw.

A removal alone would not end it either. D-188's rule 3 withdraws a copy only when the new version
of the application stops asking for the service; a copy whose entry is removed stays in force, and
the quota of the preview still counts it.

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
the service's side's alone. Only a person removes an entry, so that each change to a template
names the person who made it; an agent is refused.

One route serves both sides, and it finds the caller's side so that no answer depends on a name
before the caller is found to hold a capability over its own party:

1. The application's side is asked first, and nothing is recorded for the asking: the application
   is looked up, and the caller's `ehos.release.approve` over it at its scope or the whole platform
   is checked. A caller who holds it is decided as the application's side; a service or a template
   that is none then answers as an entry not held.
2. Any other caller, and any caller for an application that is none, is decided as the service's
   side, exactly as a removal is decided today: the service first, then the caller's
   `ehos.application.deploy` over it. The one exception: a caller who holds
   `ehos.release.approve` at the whole platform is told an application that is none as
   `not_found`, as the application's side's agreement tells it today.
3. A caller who holds both is decided, and recorded, as the application's side.

The removal is recorded with the person who made it, under the capability and the scope that
allowed it, and the record names the side. A caller who holds neither side's capability gets the
service's side's refusal, one recorded refusal, as today.

A removal takes effect at the application's next deployment in each ephemeral environment made from
the template, from either side. D-188's rule 3 gains a first step there: before it counts the
quota, EHOS withdraws each copy from the template, and its service agreement, whose service the
template no longer names for the application. The withdrawal is recorded with the template as its
origin. Until that deployment, a copy already there stays, as D-188's rule 6 says of any change to
the template.

The rest of D-188 holds as written.

### Consequences

- Good, because a service entry whose copy cannot be made stops an application's previews only
  until one of the application's own people removes it.
- Good, because the application's side gains no authority over the service: it can take the copy
  out of its previews, never put one in or choose its build.
- Bad, because the application's side can remove an entry the service's side wanted kept, and its
  previews then run without the service, as before D-188. Mitigation: the removal is recorded with
  the side that made it, and the service's side can set the entry again; a disagreement between
  the two is the people's to settle.
- Bad, because the removal route now takes two capabilities, so who may call it is wider than who
  may set an entry. Mitigation: the route asks each side's capability over that side's own party
  before it reads any other name, records one decision under the capability that allowed it, and
  answers a caller who holds neither as it does today.
- Bad, because a deployment of the application now also withdraws a copy whose entry is gone,
  beside the one D-188's rule 3 withdraws when the application stops asking. Mitigation: it
  withdraws only a copy whose origin is the template, in the environment being deployed; a copy is
  withdrawn, never changed, and once the entry is set again, the application's next deployment that
  asks for the service puts it back, unless D-188's rule 3 skips it.

### Confirmation

- A service entry is removed by a person who holds `ehos.release.approve` over the application at
  its scope or the whole platform, with one decision recorded under that capability and the
  application's side named, and no refusal recorded for the service's side; one who holds it in
  one environment only, or over another application, is refused as today. The step 1 test "is
  refused to the application's side" in `test/ehos/template_service_entries_test.exs` becomes this
  test.
- The service's side's removal is recorded with the service's side named; a person who holds both
  is recorded as the application's side.
- An agent that holds `ehos.release.approve` over the application is refused `not_a_person`.
- The application's side cannot set an entry or change its source.
- For the application's side, a service or a template that is none answers as an entry not held,
  and an application that is none answers `not_found` to a holder of `ehos.release.approve` at the
  whole platform.
  For the service's side, the answers stay those of today: an application or a template that is
  none answers as an entry not held, and a service that is none as one the person may not deploy,
  unless they hold the capability at the whole platform (#1689). A caller who holds neither gets
  the same answer whatever names it sends.
- After either side removes an entry, and unless the service's side sets it again first, the
  application's next deployment in a preview made from the template withdraws the copy and its service agreement, recorded with the template as origin, and
  is not refused `no_room` for that copy.
- In ehos-tools: `ehosctl env template service-entry remove` works for either side.

## Pros and cons of the options

### 1. The application's side may also remove an entry

- Good, because the application's people need no one else to restore their previews.
- Good, because the change is one more capability on one route, and one more step in the
  deployment that withdraws what the template no longer names.
- Bad, because either side can undo the other's wish.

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
