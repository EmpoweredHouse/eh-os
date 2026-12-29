---
status: accepted
date: 2026-12-29
decision-makers: [Emil]
consulted: []
---

# D-267 · A person changes at most 100 roles a day through one application, and the platform's administrators are mailed when many change

## In short

A person can give another person a role from inside an application, without a visit to the console. For example, an accountant invites a client. An attacker who controls the application can do the same in the name of each person who is signed in. This is possible for up to 12 hours, and nobody is told. With this decision, one person changes at most 100 roles in 24 hours through one application. When many roles change in a short time, EHOS sends a mail to the administrators of the platform. Ordinary work stays as it is. An attack is smaller, and a person learns of it soon.

## Context and problem statement

[D-112](0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md) lets a person grant, through their application, the roles that a rule of their own role names. The application's server presents the person's credential, and EHOS checks the rule. EHOS cannot see whether the person asked for the change or the application made it alone ([#1387](https://github.com/EmpoweredHouse/eh-os/issues/1387)). The number of changes had no limit but 120 calls a minute. The limits of D-112 bound what is mailed: 100 new people a day for each workload, and 3 links an hour for each person.

## Decision drivers

- What a compromised application does in a person's name is bounded, and a person learns of it.
- A person who invites clients all day is not stopped, and signs in no more often.
- An attacker cannot make EHOS fill a mailbox.

## Considered options

1. A limit for each person, application and environment in 24 hours, and a mail to the administrators when many roles change.
2. A credential that grants only within minutes of a sign-in.
3. No change: the limit of D-112 is described.

## Decision outcome

Chosen option: **1**, because it bounds the harm and shows it, and leaves the work of an honest person as it is.

- **The limit.** One person binds and takes away at most 100 roles in 24 hours through one application in one environment. Past it, EHOS refuses each change with `too_many_role_changes` (429), and records the refusal. This limit answers before the limit of new people, and a refused change does not use up one of those. A grant of a role that is bound already changes nothing, so it is not counted and still answers.
- **The count** is of the rows of the audit record, read under the lock of the role bindings ([D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)). So it is one count for all servers, it stays after a restart, and two changes at the same time are both counted. An index of its own keeps the count short under that lock, whatever else the person did.
- **The alert.** Each minute, EHOS looks at about the last 2 hours. It tells when at least 30 roles changed through one application in one environment, for all people together, or when a person was refused for the limit. It tells of the same application again after 30 more changes, or one more such refusal. EHOS keeps when it last told of each application and environment, so an alert about one does not reset the count of another. It tells as [D-263](0263-the-governance-plane-mails-the-platform-s-administrators-when-it-restarted-outside-an-upgrade-and-when-it-refuses-callers-in-number.md) does: a line at `warning` in EHOS's log, and a mail to each administrator of the whole platform, at most one in an hour. The mail names the application, the environment and the numbers, and no person.
- **The numbers** are guards, and no measurement is behind them. 100 is also the number of new people that one workload registers in a day. An installation cannot set them.

### Consequences

- Good, because an attacker who controls an application changes at most 100 roles in a person's name in 24 hours, and the administrators get a mail.
- Good, because the console has no such limit: a person who manages role bindings can still take a role away there.
- Bad, because the limit is for each person: an application with many people signed in can still change 100 roles for each of them. Where a rule lets a role grant a role that itself grants, an attacker can also bring in people of their own, each with 100 changes.
- Bad, because a slow attack, under 30 changes in 2 hours and 100 in a day for each person, tells nobody.
- Bad, because a mail about one application holds back the mail about another for up to an hour. The line in the log is not held back.
- Bad, because an attacker can use up a person's 100 changes, and the person then waits or asks in the console.
- Bad, because an honest import of 30 clients in 2 hours sends the mail too.
- Bad, because an installation without mail has only the line in its log. Without mail, an application can take roles away but cannot grant them.
- Neutral: EHOS still cannot tell the person's own change from the application's. Option 2 can be added later.

### Confirmation

Tests tagged `D-267`: the change after the 100th is refused and registers nobody; another person's is not; a grant of a role bound before still answers; a change of 25 hours ago is not counted. The limit answers before that of new people, and its count uses its index. The watch tells of 30 changes and not of 29, tells of a refusal for the limit, tells of an application again after 30 more changes and not before, whenever another was told, names no person, and sends one mail in an hour.

## Pros and cons of the options

### A credential that grants only within minutes of a sign-in

- Good, because a compromised application grants only soon after the person signs in.
- Bad, because a person who invites clients all day signs in again for each one, or every few minutes.
- Bad, because the application can still make changes in those minutes, without a limit.

### No change

- Good, because it costs nothing.
- Bad, because the harm stays without a limit, and nobody is told.

## More information

Decided under [#1387](https://github.com/EmpoweredHouse/eh-os/issues/1387). Emil chose the limit and the alert on 29 December 2026; the two numbers are the implementation's.
