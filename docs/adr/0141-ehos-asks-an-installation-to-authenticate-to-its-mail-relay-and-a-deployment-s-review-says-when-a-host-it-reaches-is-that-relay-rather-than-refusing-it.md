---
status: accepted
date: 2026-10-24
decision-makers: [Emil]
consulted: [D-36, D-135, D-138, D-140]
---

# D-141 · EHOS asks an installation to authenticate to its mail relay, and a deployment's review says when a host it reaches is that relay, rather than refusing it

## Context and problem statement

[D-140](0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)
lets an application send mail only through EHOS's API, as far as a mail agreement allows. EHOS
then records each message, bounds how many leave, and cleans what it sends. The installation's relay
is given to EHOS with `--smtp-host`, and a user and password are optional
([D-36](0036-mail-over-verified-smtp.md)). A relay may admit the server by its address alone, as a
Google Workspace relay's IP rule does, and the company's installations used one that way from
19 October 2026.

Such a relay admits whatever leaves from the server. Under
[D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)
an application reaches a host outside the installation by naming it under `needs.egress`:

- the application's proxy reaches public addresses on the declared ports;
- it splices a tunnel only when its TLS client hello names a declared host, and the network rule
  admits the proxy alone.

An application that names the relay's host on port 465, SMTP over TLS from the first byte, sends
through the relay as anyone in the company's domain. That goes around its mail agreement, the
limit, the cleaning and the audit record. Ports 587 and 25 start in plain text, so the proxy ends
them. Today only the person approving the new host, who holds `ehos.application.register` (D-135),
stands in the way, and nothing tells them the host is the installation's mail server. The review
of step 5 of the plan "Mail from applications" found this
([#982](https://github.com/EmpoweredHouse/eh-os/issues/982),
[#984](https://github.com/EmpoweredHouse/eh-os/issues/984)).

## Decision drivers

- What EHOS states, it holds: no check that reads as a guarantee and can be stepped around.
- The gap is closed where the sender can be proven, not guessed at from the network.
- A deployment that is legitimate is not refused for a reason that is not true of it.
- The person who already decides on a new host decides knowing what it is.

## Considered options

1. **Refuse by name**: a deployment whose `needs.egress` names the installation's SMTP host is
   refused.
2. **Refuse by address**: a deployment whose `needs.egress` name resolves at deploy to an address
   the SMTP host resolves to is refused.
3. **Say it in the review**: the deployment's review says, for such a host, that it is the
   installation's mail server and what reaching it gives; nothing is refused.
4. **Authenticate to the relay**: the installation sends with an SMTP user and password, and
   `ehosctl` says, when it is given a relay without a user, what that admits.

## Decision outcome

Chosen options: **4, "authenticate to the relay", with 3, "say it in the review", beside it**.

4 closes the gap where it can be closed, once the relay requires the user and no longer admits the
server by its address: the relay checks a password only EHOS holds, in a Secret
the governance plane alone mounts, and no rule about names or addresses matters then. 3 makes the
case that remains, an installation whose relay admits by address, visible to the person who already
decides, without promising what EHOS cannot keep. 1 and 2 are set aside: a name of the application's
own with a CNAME to the relay gets past 1, and 2 both misses and refuses wrongly against a relay that
answers from a shared pool.

- **`ehosctl install` and `upgrade`**, given an SMTP server without `--smtp-username`, say that a
  relay admitting the server by its address admits every application on it, and that a relay that
  requires a user, and no longer admits the server by its address, closes it. They warn and go on: the installation administrator chooses
  ([D-138](0138-an-installation-needs-two-cpus-to-allocate-so-oracle-s-free-tier-holds-one-and-an-install-on-less-warns-rather-than-refuses.md)
  warns rather than refuses for the same reason). The change is ehos-tools'.
- **A deployment's review**, in the console and in the preview's answer, marks each `needs.egress`
  entry whose name is the installation's SMTP host, whose aliases lead to it, or that resolves,
  when the review is made, to one of that host's addresses. A promotion's review, the way to
  production, marks a host it adds the same way. It says this is the installation's mail server, and that an application
  reaching it can send as anyone in the company's domain, around its mail agreement. What the
  deployment is refused does not change.
- **`docs/INSTALLING.md`** recommends a relay user wherever applications other than the company's
  own run, and says not to approve a deployment that names the relay's host (#985).

### Consequences

- Good, because the one check that proves a sender is the relay's, and an installation whose relay
  requires a user, and admits nothing by address, closes the gap whatever names or addresses an
  application uses. Giving EHOS a user while the relay still admits by address does not.
- Good, because no deployment is refused for a reason that may not hold, and none breaks.
- Good, because the approver sees, in the review they already read, what approving the host gives.
- Bad, because an installation whose relay admits by address keeps the gap until it moves to a
  relay that requires a user. Mitigation: `ehosctl` says so at every install and upgrade, the docs say so, and the
  review marks the host.
- Bad, because the review's mark can be avoided by a name that resolves elsewhere at the check and
  to the relay later. Mitigation: it is a mark, never a guarantee; a relay that requires a user is the closure.
- Bad, because on Google Workspace a relay user is a licensed account, which the company chose to
  avoid on 19 October 2026 for installations that run only its own applications.
- Neutral: the governance plane now resolves names an application's author chooses, through the
  cluster's DNS, when a review is made: at most the relay and the 32 hosts a manifest may name,
  each with a bounded wait. Nothing comes back to the author but whether a host is marked, and
  D-125 already lets the cluster's DNS reach the internet.
- Neutral: EHOS cannot know how a relay other than its own admits; a provider the company admits by
  address elsewhere is the company's to judge.

### Confirmation

- A test of the deployment's review: a `needs.egress` host equal to the configured SMTP host is
  marked, in the preview's JSON and on the review page; another host is not; the deployment is not
  refused for it.
- An `ehosctl` test: `install` with `--smtp-host` and no `--smtp-username` prints the warning;
  with a user it does not.

## Pros and cons of the options

### Refuse by name

- Good, because the obvious case is refused, in a few lines.
- Bad, because a name of the application's own with a CNAME to the relay passes: the proxy admits
  the declared name and reaches whatever address it resolves to.
- Bad, because the refusal would read as a guarantee EHOS cannot keep.

### Refuse by address

- Good, because it catches the alias of the option above, once EHOS resolves both names when it
  checks the deployment.
- Bad, because a relay such as Google's answers from addresses shared with its other mail front
  ends and changing between deploys: a name may resolve to another of them and pass, or to one of
  them for a legitimate reason and be refused.
- Bad, because a check of the network stands in for a check of the sender.

### Say it in the review

- Good, because it informs the control that exists, the approver of a new host, with no refusal
  that may be wrong.
- Bad, because it stops no one who does not read it, and the same alias can avoid it.

### Authenticate to the relay

- Good, because it closes the gap at the relay, where the sender is proven, and EHOS already
  supports it.
- Bad, because it is the installation administrator's choice, which EHOS cannot enforce, and may
  cost a licensed account.

## More information

Decided under [#984](https://github.com/EmpoweredHouse/eh-os/issues/984), whose comment of
24 October 2026 lays out the options; the user chose 4 with 3 that day. Found by the review of
[#982](https://github.com/EmpoweredHouse/eh-os/issues/982).

Revisit when EHOS can know how its relay admits, when an application other than the company's own
first runs on an installation whose relay admits by address, or if D-135's proxy gains a way to
refuse a tunnel by the address it reaches rather than the name it asks for.
