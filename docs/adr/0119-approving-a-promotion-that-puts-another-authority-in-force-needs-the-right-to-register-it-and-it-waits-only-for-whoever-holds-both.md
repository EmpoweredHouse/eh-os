---
status: accepted
date: 2026-10-18
decision-makers: [Emil]
consulted: [D-31, D-52, D-105, "#650", "#594"]
---

# D-119 · Approving a promotion that puts another authority in force needs the right to register it, and such a promotion waits only for whoever holds both

Amends [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md),
which is accepted and is not rewritten. Its rule stands; this record says where it holds, and what
the console and the documentation owe the person it stops.

## Context and problem statement

D-105 says the approver holds `ehos.release.approve` in that production environment. When the
manifest's authority differs from the version in force there, they also hold
`ehos.application.register` there, as [D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)
asks of an activation. An application's first promotion always differs, since nothing is in force.

The role made for the approver, `ehos.process_owner`, holds `ehos.release.approve` alone
(`Ehos.Authority`). So a process owner who holds nothing else cannot approve an application's first
promotion, or any promotion that changes its roles or capabilities. Yet:

- `docs/INSTALLING.md` (step 6, "Who approves"), the `DEVELOPMENT.md` that `ehosctl init` generates
  and ehos-tools' golden path all say the process owner approves, and none mentions the second
  right;
- `/promotions` and `GET /api/v1/promotions` listed such a promotion as waiting for them.

Step 6's closing check (#594) did not meet this, because its approver was also
`ehos.administrator`. It was found by reading the code (#650), and the user was asked whether the
rule should stay.

## Decision drivers

1. A change of who may do what in production is decided by someone who may register it (D-10,
   D-52). The person who approves the code is not by that alone the one who extends authority.
2. Nobody is shown a task they cannot do: what waits for a person is what they can approve.
3. The documentation that sets an installation up says what to bind, so the golden path works the
   first time.

## Considered options

1. **The rule stays.** Approving such a promotion needs both rights. `/promotions` lists it only
   to someone who holds both there, and the setup says what to bind besides `ehos.process_owner`.
2. **Approving a promotion is itself the authority decision in production.** `ehos.release.approve`
   suffices, and D-52's second right is not asked of an approval.

## Decision outcome

Chosen option: **"The rule stays"**, because a promotion would otherwise be a way around D-52. An
activation that puts the same authority in force, without new code, needs
`ehos.application.register`. A promotion that carries the same change must need it too, or
whoever may only approve code could extend authority by promoting it. The user chose this on
18 October 2026.

- **What waits for whom.** `Ehos.Promotions.waiting/1` (the console's `/promotions`,
  `GET /api/v1/promotions`) lists a requested promotion that changes the authority in force there
  only to someone who also holds `ehos.application.register` there. To anyone else it is not
  waiting for them. The review page still says why, as it did.
- **A role for it, `ehos.registrar`,** holds `ehos.application.register` alone. An installation
  whose process owner approves a first promotion binds them `ehos.registrar` as well, on the
  application in production, which is all the approval needs; on the whole application it also
  lets them register and activate versions in every other environment. `docs/INSTALLING.md` says
  so. The `DEVELOPMENT.md` that `ehosctl init` generates does not yet, which is
  [EmpoweredHouse/ehos-tools#297](https://github.com/EmpoweredHouse/ehos-tools/issues/297). It is not
  `ehos.application_administrator`, which also holds `ehos.role_binding.manage`: with
  `ehos.release.approve` beside it, a process owner would pass D-31's rule for binding
  `ehos.process_owner`, and could hand the approval to whoever deploys, which D-105's narrow role
  exists to prevent.
- **Four eyes is unchanged.** The process owner who also registers still may not approve a
  candidate they deployed, or a promotion they asked for.

### Consequences

- Good, because the authority in force in production changes only by someone who may register it,
  whether by activation or by promotion.
- Good, because what waits for a person is what they can approve. The process owner of
  `tryout` would not have been led to a promotion they could only fail to approve.
- Bad, because a small installation binds two roles to its process owner for the first promotion,
  and for any later one that changes the authority. Mitigation: the setup says so in one line, and
  later promotions that change only code need `ehos.release.approve` alone.
- Bad, because the platform has one more role, and the process owner bound it may then put a
  registered version's authority in force in production alone, by activating it, with no
  promotion and no four eyes, as an application's administrator already may. Mitigation: it is
  bound per application and in production only where the guide says so, it hands nothing on, and
  every activation is recorded (D-39).
- Neutral: an `ehos.administrator` holds both, so an installation of one person sees no change.
- Neutral: other reasons a promotion cannot be approved today (production moved past it, its
  requester may no longer deploy, its candidate went) still leave it listed, since its review says
  what to do about each. Only the right the reader lacks keeps it from their list.

### Confirmation

- `test/ehos/authority_test.exs`: `ehos.registrar` holds `ehos.application.register` alone.

- `test/ehos/promotions_test.exs`, "an approval that expands authority":
  - "waits for an approver who also holds ehos.application.register (P-6)": the approval is
    refused without the second right, and taken with it;
  - "waits only for someone who may also register it there (D-119)": the promotion is listed as
    waiting only once the process owner is bound `ehos.registrar` there.
- [P-6](../TESTING.md#a1-the-nine-properties): an expansion stays waiting for approval.

## Pros and cons of the options

### The rule stays

- Good, because promotion and activation decide authority the same way (D-52).
- Good, because the role that approves code stays narrow, and a company can give it to someone
  who should not extend authority.
- Bad, because two roles are bound for the first promotion.

### Approving a promotion is the authority decision

- Good, because one role, `ehos.process_owner`, is enough for the whole golden path.
- Bad, because a promotion becomes the one way to change authority in production without the right
  to register it, so D-52's rule would hold for activations only.
- Bad, because `ehos.release.approve` would then mean more than "approve a promotion", and every
  binding of it made so far would grow without anyone deciding so.

## More information

Decided under #650, found during Stage 8's step 6 closing check (#594).

Revisit if the build stage of [D-16](../ADR.md#d-16) gives promotions a verified authority diff
that a process owner can be trusted to decide alone.
