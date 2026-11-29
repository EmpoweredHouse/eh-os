---
status: proposed
date: 2026-11-29
decision-makers: [Emil]
consulted: [D-211, D-213, D-33, D-99, "RFC 8628", "RFC 8037"]
---

# D-212 · An installation runs without a license, checks a signed license offline, limits CE to one application, and renews its license with a weekly report

## Context and problem statement

EHOS has two editions ([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)):
Community Edition (CE), free and limited to one application, and Enterprise Edition (EE), paid,
with the number of applications its license names. An installation has to know which edition it
is, and EmpoweredHouse wants to know which companies run EHOS, so that it can offer EE to the ones
that grow.

The founders set the terms. EHOS runs without a license and asks to be registered. A person gets a
license easily, at any time after installing, and moves from no license to CE and from CE to EE
without reinstalling. Each installation reports to EmpoweredHouse once a week. A license is
checked without EmpoweredHouse's server, so that the server's load and its outages never stop an
installation. The protection is not meant to stop a determined person: EHOS's code is public, and
the license, not the code, forbids changing it ([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)).

Today EHOS has no notion of a license, of an installation's identity outside itself, or of a call
from the governance plane to EmpoweredHouse.

## Decision drivers

- An installation never stops, and nothing that runs on it stops, because EmpoweredHouse's server
  is slow, down or unreachable.
- A license that lapses never weakens a control that already holds, and never stops a deployment
  of an application that already exists.
- Getting a license and moving to another edition is a few clicks in the console, or one command
  in `ehosctl`, and needs no reinstall and no file copied by hand, except in an installation with
  no internet access.
- The code prevents exceeding a license by accident. Deliberate circumvention is a matter for the
  license and the agreement, not for the code ([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)).
- What an installation sends to EmpoweredHouse is documented, and holds no business data and no
  personal data of the company's people.

## Considered options

1. A signed license checked offline, valid for 30 days and renewed by a weekly report
2. A license checked online against EmpoweredHouse's server at start and before each counted action
3. A signed license checked offline, valid for a year, with no report
4. An opaque token that the installation sends to EmpoweredHouse's server to learn what it allows

## Decision outcome

Chosen option: **"A signed license checked offline, valid for 30 days and renewed by a weekly
report"**, because it is the only option where EmpoweredHouse's server is never on the path of
anything an installation does, and still learns, every week, which installations run and how many
applications each has.

### The states of an installation

| State | How it is reached | What it allows | Report |
| --- | --- | --- | --- |
| Unregistered | a new installation, or a CE license that lapsed | one application; the console and `ehosctl` ask to register | none |
| CE | registration at `get-license.empowered.house` | one application | weekly |
| EE | an agreement with EmpoweredHouse | the number of applications the license names | weekly |
| EE lapsed | an EE license whose `exp` passed | what exists keeps running and keeps deploying; a new application only within one | weekly, still tried |

Registration takes nothing away: CE and unregistered allow the same, and registration only removes
the request to register. EE has no trial: anyone can try EHOS within CE's limit.

### What is counted

The license counts **applications**: what EHOS registers from an application manifest of kind
application, which has a contract and is named after its contract's own domain
([D-43](0043-verifier-as-built-authorizes-in-the-engine.md)). A price list may call the same unit a
domain. A utility service is not counted, nor is an environment, a replica, a deployment or another
domain that an application holds besides its own. The limit is checked when an application is
registered, its first manifest; a manifest of an application that already exists is always
accepted, whatever the license says.

Counting every domain was weighed and rejected: a domain an application holds besides its own is a
choice about how its model is organized, and a license that charged for it would push teams to put
everything into one domain. Counting applications pushes the same way, but merging two
applications costs their isolation (one database, one set of permissions, one deployment), so the
push is weaker. The weekly report carries the number of contexts in each application's domain, so
that EmpoweredHouse sees whether CE installations merge systems to stay within one, and can change
CE's limit.

### The license

- A license is a JWT ([RFC 7519](https://www.rfc-editor.org/rfc/rfc7519)) signed with Ed25519
  (`alg: EdDSA`, [RFC 8037](https://www.rfc-editor.org/rfc/rfc8037)), as EHOS's own credentials are
  ([D-33](0033-credential-format-and-keys.md)), by the key `get-license.empowered.house` holds
  ([D-213](0213-an-application-signs-with-a-key-that-ehos-keeps-in-openbao-s-transit-engine-and-never-gives-it.md)).
- Its claims: `iss`, `sub` (the installation's identifier), `org` (the company's name), `edition`
  (`ce` or `ee`), `applications` (the limit), `features` (a list, empty until a record names a
  feature only EE has), `iat` and `exp`.
- `exp` is 30 days after `iat`. A license for an installation with no internet access may last
  longer; EmpoweredHouse decides that per agreement.
- Each release of eh-os carries the public keys that may sign a license, each under its `kid`, so
  that the signing key can be replaced without breaking licenses that are still valid.
- The governance plane checks a license with no network call: the signature against a key the
  release carries, `sub` against its own identifier, and `exp` against its clock.

### The installation's identity

At its first start the governance plane makes an Ed25519 key pair for the installation and keeps
it in its database. The identifier of the installation is the thumbprint of the public key
([RFC 7638](https://www.rfc-editor.org/rfc/rfc7638)). The private key signs only the installation's
weekly report, so that nobody else can report, or ask for a license, in its name. If it leaks, it
lets someone report for that one installation and gives nobody a license.

### Getting and changing a license

- **Online**, with the OAuth 2.0 device authorization grant
  ([RFC 8628](https://www.rfc-editor.org/rfc/rfc8628)), as `gh auth login` works: the console's
  License page, or `ehosctl license register`, shows a short code and the address
  `get-license.empowered.house`. The person signs up or signs in there, enters the code and
  chooses CE. The governance plane polls, then receives and keeps the license. Nobody copies a
  file.
- **Moving to EE, or back**, changes nothing in the installation: EmpoweredHouse changes the
  license at `get-license.empowered.house`, and the next weekly report, or "Check now" in the
  console (`ehosctl license refresh`), brings it.
- **Offline**, for an installation with no internet access: the console shows the installation's
  identifier, the person downloads the license from `get-license.empowered.house`, and uploads it
  in the console or with `ehosctl license install <file>`.
- Every action of the License page has its route in EHOS's API and its command in `ehosctl`
  (`show`, `register`, `refresh`, `install`), with its row in [ehosctl.md](../ehosctl.md), in the
  same change that adds it.

### The weekly report

- Once a week, a registered installation sends `get-license.empowered.house` a report signed with
  its private key, and receives its license again with a new `exp`. A failed report is retried; the
  license's 30 days absorb weeks of outage.
- The report holds: the installation's identifier, the license's identifier, the version of EHOS,
  the number of applications, of utility services and of environments, and the number of contexts
  in each application's domain, by number, not by name. It holds no name of an application, no
  data of an application and nothing about a person.
- An unregistered installation sends nothing, since nobody has accepted the terms that registration
  shows.
- The address of the license server is a setting of the chart, so that an installation behind a
  proxy can reach it and an installation with no internet access can turn the report off.

### What the code does not try

EHOS does not obfuscate the license check, pin the license server's certificate, or detect that its
code was changed. A person who controls the server can change the code or the report; ELv2 forbids
it ([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)),
and the report cannot raise a limit, since the license, not the report, carries the limit and only
EmpoweredHouse can sign one. `get-license.empowered.house` flags what does not fit: a CE report
with more than one application, one identifier reporting from two places, a version that was never
released. EmpoweredHouse answers a flag with a conversation, and an EE agreement may give it the
right to audit an installation.

### Where the code is

All of it is in one module, `Ehos.Licensing`, the function ELv2 protects: checking a license,
counting applications against it, the installation's identity and the report. Registering an
application asks `Ehos.Licensing` and nothing else decides it. `get-license.empowered.house` is an
application EmpoweredHouse runs on its own installation of EHOS, made with `ehosctl init`, in a
repository of its own.

### Consequences

- Good, because an outage of `get-license.empowered.house` changes nothing for 30 days, and after
  that only stops a new application beyond the limit; with the weekly report, that is three
  missed reports in a row.
- Good, because moving between editions needs no action in the installation beyond a click.
- Good, because EmpoweredHouse learns which companies run EHOS and how many applications each has,
  which is the list it offers EE to.
- Good, because the license reuses the signature EHOS already uses for its credentials, so no new
  cryptography enters the governance plane.
- Bad, because the governance plane now calls a host outside the installation once a week.
  Mitigation: the call is documented, holds no business or personal data, can be pointed at a
  proxy or turned off, and a failed call blocks nothing.
- Bad, because anyone who controls an installation can change the code or the report. Accepted
  (D-211): the license forbids it, and the server flags what does not fit.
- Bad, because CE's limit of one pushes teams to merge systems into one application. Mitigation:
  the report shows it, and the limit is a setting EmpoweredHouse can change in a release.
- Bad, because registration collects a person's email and a company's name. Mitigation:
  `get-license.empowered.house` publishes what it keeps and why, under the GDPR, before anyone
  registers.
- Neutral: the console gains a License page and a banner, the API its routes and `ehosctl` its
  `license` commands; each is built in the step that adds it.

### Confirmation

Tests to write with the code (none exists yet):

- A license with a valid signature, the installation's `sub` and a future `exp` allows its number
  of applications; a changed claim, another `sub`, a past `exp` or an unknown `kid` is treated as
  no license.
- With no license, registering a second application is refused, and a new manifest of the first is
  accepted.
- With a lapsed EE license and three applications, a new manifest of each of the three is accepted,
  and a fourth application is refused.
- Registering an application, deploying it and serving it make no call to the license server: the
  test runs with the license server unreachable.
- An unregistered installation sends no report.
- The report's body has exactly the fields this record lists.

## Pros and cons of the options

### A signed license checked offline, valid for 30 days and renewed by a weekly report

- Good, because the server is never on the path of what an installation does.
- Good, because a change of edition reaches the installation on its own within a week.
- Good, because EmpoweredHouse gets a weekly report without making it a condition of running.
- Bad, because an installation that stops reporting keeps an EE license for up to 30 days.

### A license checked online at start and before each counted action

- Good, because a change of license takes effect at once.
- Bad, because an outage of the server stops installations from registering applications, or from
  starting.
- Bad, because the server's load grows with every installation's every action.

### A signed license checked offline, valid for a year, with no report

- Good, because the installation never calls EmpoweredHouse.
- Bad, because EmpoweredHouse never learns who runs CE, which is the reason for registration.
- Bad, because a change of edition means sending and uploading a new file.

### An opaque token checked online

- Good, because the token is short and the server decides everything.
- Bad, because every check needs the server, with the costs of option 2.

## More information

No issue. Decided in a discussion with the founders on 2026-11-27 to 2026-11-29, which compared how
GitLab (cloud licensing with a daily sync, an offline license for an installation with no internet
access, a read-only instance on expiry), n8n (a license server, a renewal every 10 days, a
certificate for an installation with no internet access), Grafana (a JWT renewed every 24 hours,
most features kept on expiry) and Mattermost license a single build.

Revisit if EE gains a feature that CE does not have (the `features` claim), if installations with
no internet access become common, or if the report shows CE installations merging systems.
