# Who gets told

<!-- generated: concept who-gets-told -->

**Maturity:** [Decided](../../ADR.md#d-18) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-06](../../ADR.md#d-06), [D-18](../../ADR.md#d-18)

<!-- /generated -->

A finding is worth something only if it reaches someone who can act. Each process names the role
accountable for it, never a person's name, and that role is who a breach of the process is for
([D-18](../../ADR.md#d-18)). Who is told follows from what was broken:

| What broke | Who is told |
| --- | --- |
| A decision: the code decided otherwise than its example | The developer |
| A promise with a deadline: a process ran late, or never finished | Those who supply and run EHOS first, then the process owner |
| A command only a person may give, given otherwise | The process owner |

A breach at run time is a finding for that role to act on, never a build that fails ([D-06](../../ADR.md#d-06)).

What runs today: a process module names its accountable role, eh-os-contract warns when one does
not, and a process module's conformance report names it. Nobody is sent anything.

## What is not built

- **Delivery.** Nothing sends a finding to anyone: EHOS sends its own mail only to sign people in,
  invite them, confirm a changed address and tell an approver that a promotion waits for them
  ([promotion to production](../operation/promotion.md#who-is-told)), and an application's only as
  its mail agreement allows
  ([the mail an application sends](../authority/application-mail.md)).
- **A reader.** EHOS does not read the conformance report
  ([declared against observed](conformance.md)), so it has nothing to route.
- **The role.** The accountable role is an actor of the contract's domain, named by the process; it is not
  bound to anyone in EHOS, and it is not the process owner role that approves promotions.

## Where the detail is

The accountable role in a process module: [eh-os-contract's own documentation](https://github.com/EmpoweredHouse/eh-os-contract).

Part of [Evidence](../evidence.md).
