---
status: accepted
date: 2026-09-28
decision-makers: [Emil]
consulted: [Stage 4's evidence record and its review, the three known gaps from step 4]
---

# D-47 · Nobody gains authority through an invitation link, an agent or a race: a link is handed over only to someone who could have bound what it carries, an agent holds only what its owner holds when it is used, and every change to bindings takes one lock

*Extended by [D-163](0163-an-invitation-and-a-password-reset-each-mail-a-link-of-their-own-that-sets-a-password-and-a-person-who-may-not-open-the-console-is-taken-to-their-application.md) (accepted, 6 November 2026):* a link handed over is always a 15-minute sign-in link, and a role bound to someone who has not joined ends those, not a mailed invitation link, which only the person holds; a people manager's reset of a password is mailed to the person only, and refused without mail.

*Accepted by Emil on 28 September 2026, and confirmed the same day with the changes its pre-PR
review made: links end on a binding, the lock covers disabling, re-enabling and the release command,
and what stays latent is named.*

Extends [D-31](0031-roles-and-the-union-credential.md), whose rule it applies in three places the
first build left open, and [D-36](0036-mail-over-verified-smtp.md), whose installation without
mail it constrains. Neither is rewritten.

## Context and problem statement

D-31 says nobody grants what they do not hold: a platform role is refused to a binder who lacks any
capability it grants, and an agent is never bound more than its owner holds (FM-18). Stage 4 built
that rule where a binding is made. Its step 4 recorded three places where the same rule could be
walked around, and Stage 4 closed with them open:

1. **An invitation without mail.** D-36 lets an installation run without a mail server. The console
   then shows the person inviting the sign-in link, to pass on. A person who has not joined can
   already hold roles, bound to them after their invitation, or, for the first administrator, by
   the release command (D-37). Whoever re-invites them is handed a link that signs in *as them*,
   with everything they hold. Today only an administrator of the whole platform holds
   `ehos.people.manage`, and such a person could bind any role anyway, so what they can gain is to
   act *as* someone, not to hold more. As soon as a role can grant `ehos.people.manage` without
   the rest (roles defined in the console, deliberately later in D-31), a holder of it could take
   over a pending administrator.
2. **An agent after its owner loses a role.** FM-18 is checked when an agent is bound. If its owner
   later loses a binding, is disabled, or a new version drops a role from the owner, the agent keeps
   what it was bound. `Ehos.Authority.allowed?/3` counts an agent's bindings on their own: an agent
   has no row in `people`, so even a disabled owner's agent keeps them.
3. **A race.** The escalation checks read the binder's own bindings before the binding is written,
   outside any lock. A binding removed from the binder at the same moment can still be relied on,
   once.

Without mail there is no channel to the invitee except the inviter, so no scheme stops an inviter
from using what they pass on. What can be stopped is gaining by it.

## Decision drivers

- D-31's rule holds everywhere authority can move, not only where a binding is inserted.
- An installation without mail keeps working for its ordinary case: invite a new person, pass on
  the link.
- The check that decides is the one used for everything else (`holds?/3`), not a second copy.
- Simple enough to be sure of: the console's changes to bindings are rare and human-paced.

## Considered options

For the invitation:

1. Hand the link over only to an inviter who holds every capability the invitee's bindings grant,
   where they grant it.
2. Hand it over only for an invitee who holds no binding at all.
3. Never hand it over on a re-invitation; the release command in the governance pod is the only way.

For the agent:

1. Check at use: an agent holds a capability only where its owner holds it too.
2. Cascade: when an owner loses a binding, delete the agent bindings that now exceed it.

For the race:

1. One transaction-scoped advisory lock, the one changes to who administers the platform already
   take, taken by every bind and unbind before any check.
2. Row locks (`FOR SHARE`) on the binder's bindings that each check reads.

## Decision outcome

Chosen: **the invitation's option 1, the agent's option 1, and the race's option 1**, because each
is D-31's own rule applied where it was missing, with the check EHOS already trusts.

**The invitation.** Without mail, `Ehos.Accounts.invite_person/3` hands the inviter the link only
if the inviter could have bound each of the invitee's bindings themselves, under the rule a binding
is made by (D-31): holding `ehos.role_binding.manage` over its scope and, for a platform role,
every capability it grants there (`Ehos.RoleBindings.covers?/2`). The link then gives the inviter
nothing they could not give themselves. Otherwise it is refused as `:beyond_inviter`, and recorded
like every refusal to invite (D-39). A new person has no binding, so the ordinary invitation is
unchanged, and an administrator of the whole platform can re-invite anybody. A binding whose role
is gone grants nothing and asks nothing. With mail nothing of this applies: the link goes to the
invitee's mailbox and the inviter never sees it. The release command is not checked: whoever can
run it can already exec into the governance pod. Today nobody is refused: only such an
administrator can invite. The rule is there for the day a narrower role can.

A link outlives the check: it signs in for fifteen minutes. So binding a role to someone who has
not joined deletes the sign-in links they hold, whatever the mail setting is when the role is
bound, since it can differ from the one a link was given out under. With mail the person asks the
login page for a new link; without it they are invited again, and the console tells a binder who
can invite so. The binding's audit row counts the links it ended.

**The agent.** `Ehos.Authority.allowed?/3` and `scopes/2`, and `Ehos.RoleBindings.holds?/3` for an
application's capabilities, count an agent's binding only where its owner holds the capability at
that scope, at the moment of asking. A disabled owner holds nothing, so their agent holds nothing.
The binding row stays, as a binding whose role is gone stays (D-32), and the console marks it
*beyond its owner*. If the owner holds the capability again, the agent does too. FM-18's check when
an agent is bound stays: it refuses early what would hold nothing.

**The race.** `Ehos.Authority.lock_administrators/0` becomes `lock_bindings/0`: every bind, every
unbind, every invitation from the console or the release command, disabling and re-enabling a
person, and the first administrator's binding take it first, inside their transaction, before anything their decision
rests on is read. Changes to bindings then happen one at a time, and every path takes the lock
before any row lock of its own, so none can wait on another in a cycle.

### Consequences

- Good, because nobody gains authority by passing on a link, by owning an agent, or by timing: the
  three open gaps of step 4 close.
- Good, because the agent's check has no cascade to keep in step with every way an owner can lose
  a capability (unbinding, disabling, a new version, a later way not yet built).
- Good, because once a role can grant `ehos.people.manage` alone, a pending administrator cannot be
  taken over from the console by its holder.
- Bad, because it changes nothing today, while only a platform administrator can invite: the check
  is written before the roles that would need it.
- Bad, because in an installation without mail, a future people manager who could not bind what an
  invitee holds cannot re-invite them. Mitigated: an administrator can, the release command can,
  and so can anyone once mail is configured. The refusal says so.
- Bad, because binding a role to someone who has not joined ends the link they were given, even a
  link just mailed to them. With mail they ask the login page for a new one; without it they must
  be invited again, and the console says so to a binder who can invite. Anyone who manages
  bindings anywhere can end a pending person's links this way, by binding and unbinding, and a
  binder who cannot invite is not told. Mitigated: every such binding is recorded, with the number
  of links it ended.
- Bad, because what a binding grants can still grow while a link is valid: an activation that adds
  capabilities to an invitee's role, or brings back a role that was gone, does not take the lock
  and does not end links. Latent until a narrower role can invite; ended by the link's fifteen
  minutes.
- Bad, because a link used before a role is bound has already become a session, and the session
  holds what is bound later. Latent until a narrower role can invite: today the inviter is an
  administrator of the whole platform, who could bind it anyway.
- Bad, because the inviter can still use a link they pass on, for an invitee who holds nothing
  beyond them. Not closable without a second channel; mitigated as before by the audit record,
  which names who invited, and by the link being usable once, so an invitee whose link was used
  finds out at once.
- Bad, because asking about an agent costs more: `allowed?/3` asks about its owner too, and
  `scopes/2` reads the owner's scopes once; a listing of agent bindings reads each owner's
  holdings once per binding. Agents have no credentials yet, and the console lists a handful.
- Neutral: an agent binding beyond its owner is kept and shown, not deleted; removing it is a
  decision for someone who manages bindings, and it is recorded when made.
- Neutral: binding changes are serialized across the installation. They are human-paced console
  actions.

### Confirmation

- FM-18 in [TESTING.md](../TESTING.md#authority), whose row this record extends to "and holds
  nothing beyond its owner when used": a test that an agent bound within its owner holds nothing
  once the owner loses the binding, or is disabled, and holds again when the owner is bound again.
- Tests, tagged `D-47`, of `covers?/2`: an administrator covers any binding, an application
  administrator covers its application's roles and no platform role, nobody covers a role, and
  anybody covers one whose role is gone; and that without mail an administrator re-invites someone
  bound a role and is shown the link. The refusal itself cannot be reached until a role grants
  `ehos.people.manage` without the rest; its test comes with that role.
- Tests that a bind, a disabling and a re-enabling wait on the lock held by a concurrent unbind of
  the actor's own binding, as the first-administrator test does, and are then refused.
- Tests that a binding ends the sign-in links of someone who has not joined, with mail and
  without, and that the console says so.

## Pros and cons of the options

### The invitation: the inviter must hold what the link carries

- Good, because it is D-31's rule for binding: handing over a link is acting as that person, which
  gives nothing someone who could have bound their roles does not have already.
- Good, because the ordinary case, a new person, and an administrator's re-invitation both work.
- Bad, because it is more code than a flat rule: the invitee's bindings are read and each checked.

### The invitation: only for an invitee with no binding

- Good, because it is one query.
- Bad, because it refuses an administrator in the most common case: a link that expired after the
  invitee was bound.

### The invitation: never on a re-invitation

- Good, because nothing is handed over twice.
- Bad, because every expired link needs someone with access to the governance pod.
- Bad, because it adds nothing over the first option: the inviter gains nothing there either.

### The agent: check at use

- Good, because it holds whatever made the owner lose the capability.
- Good, because it matches how a gone role already grants nothing (D-32).
- Bad, because a binding can exist and grant nothing, which the console must show.

### The agent: cascade

- Good, because what exists is what holds.
- Bad, because every way an owner can lose a capability needs its own cascade, and a missed one is a
  silent gap; disabling an owner and a new version are two already.

### The race: one lock

- Good, because it reuses a lock already proven (the first administrator, the last administrator).
- Bad, because it serializes all binding changes. Acceptable at the console's pace.

### The race: row locks

- Good, because unrelated changes do not wait on each other.
- Bad, because every check that reads a binding must remember to lock it; one that forgets is the
  gap again.

## More information

The three gaps were recorded in [Stage 4's plan](https://github.com/EmpoweredHouse/eh-os/blob/139c4ea/docs/plans/stage-4-identity-and-console.md) (step 4)
and in the open list of Stage 4's evidence record. Revisit the invitation rule if EHOS gains a
second channel to a person, such as an upstream identity provider (D-24).
