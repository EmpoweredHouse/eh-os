---
status: accepted
date: 2026-11-14
decision-makers: [Emil]
consulted: [D-171, "#1538", "#1573", "#1590", "Cluster run 43514214654", CloudNativePG 1.30.1's DatabaseRole]
---

# D-177 · A session opened alone signs in within 2 seconds, and 50 opened together within 30 seconds, while CloudNativePG makes their roles

Amends
[D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md)
("Confirmation": the time from the request that opens a session to its first sign-in; "More
information": the first "Revisit if").

*Amended by [D-183](0183-the-cluster-tests-run-in-two-tiers-a-core-a-pull-request-waits-for-in-shards-and-a-full-run-nightly-and-before-a-release-which-is-tagged-only-on-a-commit-it-passed.md) (accepted, 17 November 2026):* the 50 sessions opened together are measured in the full run, `:cluster_load` (`test/cluster/data_session_test.exs`, `test/cluster/session_role_load_test.exs`), each night and before a release, not on a pull request.

## Context and problem statement

D-171 makes a session's role through CloudNativePG: the operator writes a `DatabaseRole` from the
session's `EhosSession`, and CloudNativePG creates the role on the instance. Its Confirmation asks
that 50 sessions opened at once each sign in within 2 seconds of the request, and it is to be
revisited if the wait cannot be brought under 2 seconds.

Step 3c ([#1590](https://github.com/EmpoweredHouse/eh-os/issues/1590)) built the role and the
"touch" D-171 asks for: where CloudNativePG reports that the instance could not yet read the role's
Secret, the operator changes the object so CloudNativePG reconciles it at once, not after 30
seconds. Its cluster test measured, from the `EhosSession`'s create to the role's first sign-in from
a pod outside the instance
([Cluster run 43514214654](https://github.com/EmpoweredHouse/eh-os/actions/runs/43514214654),
whose three failed tests were faults in the tests, fixed after it;
measurement on [#1590](https://github.com/EmpoweredHouse/eh-os/issues/1590#issuecomment-6867440999)):

| Case | Time to the first sign-in |
| --- | --- |
| One session alone | 1566 ms |
| 50 sessions written at once | min 5368 ms, median 21603 ms, p90 26367 ms, max 26747 ms |

All 50 signed in, none was refused a connection slot, and 45 of the 50 roles needed the touch, none
more than 3 times. The spike [#1573](https://github.com/EmpoweredHouse/eh-os/pull/1573) measured
2.1 to 3.8 seconds for 20 at once ([#1538](https://github.com/EmpoweredHouse/eh-os/issues/1538)).
The CI cluster was loaded during the run: an instance's readiness probe timed out in the same
minutes. So one session meets D-171's bound, and 50 at once miss it by about ten times.

The bound has to change, or the mechanism does, before step 4 lets a person open a session through
EHOS's API.

## Decision drivers

- A person who opens one session waits about as long as they wait for a page.
- The way a role is made stays D-171's: through CloudNativePG, with no role in EHOS that may create
  roles, so nothing that D-171 removed comes back.
- The bound is one a test can hold on CI's cluster without failing on load alone.
- A person whose session is not ready yet is told so, and is not left with a refused sign-in.

## Considered options

1. Two bounds: 2 seconds for a session opened alone, 30 seconds for 50 opened together, with the
   session shown as opening until its role is applied.
2. Keep 2 seconds for 50 at once, by making sessions' roles without CloudNativePG's `DatabaseRole`.
3. No bound, only the measurement on each step's issue.

## Decision outcome

Chosen option: **"Two bounds"**, because it keeps D-171's mechanism, which the cluster test shows
works for every session, and states what a person waits for in each case, which a test can hold.

- A session opened alone signs in within 2 seconds of the request that opens it.
- Of 50 sessions opened together, each signs in within 30 seconds of its request.
- Until a session's role is applied, EHOS shows the session as opening, and its client waits for
  the role before it signs in. Step 4 builds both.

### Consequences

- Good, because nothing in D-171's design changes: no role that creates roles, the verifier only,
  the end and the drop through the same object.
- Good, because each case has a bound that a cluster test can fail on.
- Bad, because a person who opens a session while many others open theirs can wait up to 30
  seconds. The mitigation is the opening state. How many sessions people open at once is not
  measured.
- Bad, because 30 seconds is near the maximum CI measured, 26.7 seconds, on a loaded cluster. If
  the test fails on load, the next step is to find why the time grows with the count (below), not
  to raise the bound without a record.
- Neutral: why 50 at once take so much longer than one is not known. It fits CloudNativePG
  reconciling the roles of one instance in turn, and most roles waiting once for their Secret, but
  neither was measured on its own.

### Confirmation

- `test/cluster/session_role_test.exs`, on CI's Cluster job: a session alone signs in within 2
  seconds of its create, and each of 50 created at once within 30 seconds. The test prints the
  times today, and fails only if a session never signs in; the assertions on the bounds are to be
  added with step 4.
- Step 4's cluster test: the same two bounds measured from the request to EHOS's API that opens the
  session, and the session shown as opening until its role is applied.

## Pros and cons of the options

### Two bounds

- Good, because it is what the built mechanism does, measured.
- Good, because a session opened alone keeps D-171's 2 seconds.
- Bad, because the bound for a burst is not tight, and a person can see the opening state for
  tens of seconds.

### Keep 2 seconds for 50 at once, without CloudNativePG

- Good, because every session opens fast, whatever the load.
- Bad, because something in EHOS would have to run `CREATE ROLE` on each instance: a role that
  creates roles, which D-171 removed with D-150 and D-167, and the membership and end handling that
  CloudNativePG now does.
- Bad, because it is a larger change than step 3c or 3d, and 3d's keeper was designed to end and
  drop roles, not to make them.

### No bound

- Good, because nothing fails on CI's load.
- Bad, because a change that makes sessions slow passes unseen until a person waits.

## More information

Decided under [#1590](https://github.com/EmpoweredHouse/eh-os/issues/1590); the measurement is on
it.

Not checked:

- whether CloudNativePG reconciles the `DatabaseRole`s of one instance one at a time, and whether
  it can be set to reconcile more at once;
- how much of the wait is the instance reading the role's Secret after CloudNativePG lets it;
- how many sessions people open at once on one instance.

Revisit if:

- the cluster test passes 30 seconds for 50 at once on CI;
- CloudNativePG can reconcile an instance's roles in parallel, which could bring the burst bound
  down;
- people open sessions in larger bursts than 50 on one instance.
