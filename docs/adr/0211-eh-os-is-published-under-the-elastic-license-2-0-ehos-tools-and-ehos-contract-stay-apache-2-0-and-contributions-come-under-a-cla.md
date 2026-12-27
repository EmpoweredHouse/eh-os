---
status: accepted
date: 2026-12-05
decision-makers: [Emil]
consulted: [D-20, D-212, "https://faircode.io/"]
---

# D-211 · eh-os is published under the Elastic License 2.0, ehos-tools and ehos_contract stay Apache-2.0, and contributions come under a CLA

*Amended by [D-265](0265-who-administers-ehos-day-to-day-decides-what-is-a-service-a-community-feature-stays-as-released-and-a-contribution-is-licensed-to-empoweredhouse-alone.md) (proposed, 27 December 2026):* the test of a service is who
administers EHOS day to day, a support contract with a fixed fee needs no agreement, and the CLA's
copyright license goes to EmpoweredHouse alone.

## In short

EHOS has no license today, so nobody may legally run, change or contribute to its code. Under this
decision, the platform is published under the Elastic License 2.0. Anyone may read it, run it,
change it and build a business around it. Nobody may sell it as a hosted service without an
agreement, or remove the check that keeps paid features off. The developer tools and the contract
library stay under a fully open license. A person who contributes code signs an agreement once,
which lets EmpoweredHouse sell the paid edition. A plain-language page answers what a company may
do, and a trademark policy keeps a changed copy from using the EHOS name.

## Context and problem statement

Amends [D-20](../ADR.md#d-20) on two points: Enterprise is not a fork of Community, and Community
is source-available under ELv2, not open. Both editions are one build from one repository, and a
license tells them apart
([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).

eh-os has no license file. [README.md](../../README.md) and the
[open-source and commercial boundary](../VISION.md#open-source-and-commercial-boundary) say that no
license has been selected and that licensing remains a founder decision. Without a license, the
code is "all rights reserved": nobody may legally run it, change it or contribute to it, which
blocks every plan to let other companies use EHOS.

[D-20](../ADR.md#d-20) set two editions: Community, open and complete for one application, and
Enterprise, which adds the reasoning across applications, SSO/SAML and many repositories, as a fork
of Community. The founders now want both editions in one repository, with no limit on the number
of applications in either, and Enterprise turning on, through a license, the features Community
does not have
([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).
They want a community that reads, improves and contributes to the code, including software houses
and others that build applications on EHOS, install it and train people in it, and earn from that
work. Such work spreads EHOS, and a client of it that grows buys Enterprise. They do not want
anyone to turn the Enterprise features on without a license, to sell EHOS itself as a hosted or
managed service, or to build a competing product by taking the code and removing what makes it
paid. They do not want strong technical protection either: they rely on
large companies respecting a license, and on smaller ones spreading EHOS.

ehos-tools ([its LICENSE](https://github.com/EmpoweredHouse/ehos-tools/blob/main/LICENSE)) and
ehos_contract ([its LICENSE](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/LICENSE))
are Apache-2.0 today. ehos_app, ehos_platform and ehos_contract end up inside every application a
company builds on EHOS, in code that the company owns.

## Decision drivers

- What tells the editions apart, the features only an Enterprise license turns on, is enforced by
  code in eh-os itself; whoever holds the code can delete that check, so only the
  license can forbid it.
- Anyone may read, change and contribute to eh-os, for any purpose ELv2 allows: nobody circumvents
  the license key function or removes what it protects, nobody removes the licensor's notices, and
  nobody provides EHOS as a hosted or managed service without an agreement with EmpoweredHouse.
- Whoever earns from work around EHOS, such as building applications on it, installing it,
  training or advising, owes EmpoweredHouse nothing for that work.
- Nobody may provide EHOS itself to others as a hosted or managed service that gives access to a
  substantial set of its features or functionality without an agreement with EmpoweredHouse.
- A company's own application code carries no restriction from EmpoweredHouse.
- A large company's legal department can approve the license without negotiation: a known,
  published license, not one written for EHOS.

## Considered options

1. Elastic License 2.0 (ELv2) for eh-os
2. Functional Source License 1.1 (FSL, Apache-2.0 future license) for eh-os
3. Sustainable Use License 1.0 (SUL, as n8n) for eh-os
4. Apache-2.0 for eh-os, with the Enterprise code in a directory under a separate commercial license
   (as GitLab's MIT core and `ee/LICENSE`)

## Decision outcome

Chosen option: **"Elastic License 2.0 (ELv2) for eh-os"**, because it is the only option that
protects, with one license over the whole repository, both what tells the editions apart and the
whole of EHOS as a service. It forbids, in the license text, to "move, change, disable, or
circumvent the license key functionality", and what tells the editions apart is exactly such a
function in eh-os's own code. A separate commercial license for the Enterprise code (option 4)
would protect that code too, but with two licenses in one repository and a core under Apache-2.0
that anyone may host. ELv2 also forbids offering EHOS to third parties as a hosted or managed
service that gives them a substantial set of its features or functionality, and allows everything
else: use in production, change, redistribution and contributions, on the conditions
that a copy passed on carries the license's terms, a changed copy carries a prominent notice that
it was changed, and the licensor's notices stay in place.

With it:

- **eh-os** gets a `LICENSE` file with the text of ELv2, and the README and the vision's
  open-source and commercial boundary say so. eh-os is described as "source-available" or
  "fair-code", never as "open source", since ELv2 is not approved by the OSI.
- **The README says that EHOS is fair-code**, distributed under ELv2, with a link to
  [faircode.io](https://faircode.io/), which names ELv2 among the licenses whose projects may use
  the term. The term has no badge or set wording, so the sentence is EHOS's own. Asking to be listed
  on faircode.io is a separate step the founders take.
- **A licensing FAQ, `docs/licensing.md`, answers in EHOS's own words, about EHOS's own cases, the
  questions the license leaves to its reader**, as Elastic publishes one for its products: what a
  company may do with CE, what needs an Enterprise license, what the editions promise
  ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)),
  what anyone may do for clients and what counts as providing EHOS as a service, what a contributor
  may change, and what the CLA grants. The
  README links it, and it links the page that documents `Ehos.Licensing`. It explains the license
  and does not change it: where the two differ, the license wins, and the FAQ says so. A lawyer
  reads it before it is published.
- **The function the license key protects** is one module, `Ehos.Licensing`, and what it reads,
  writes and enforces is documented in one page ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)).
  A change elsewhere that does not bypass it is one ELv2 allows. A change that weakens it, in that
  module or around it, is one ELv2 forbids. A pull request that improves it is welcome.
- **No separate Enterprise license or `ee/` directory.** With ELv2 one mechanism, the license,
  protects everything paid. If a later feature needs code that Community installations must not
  run, a new record decides it.
- **ehos-tools and ehos_contract stay Apache-2.0**, so the code that ends up in a company's
  application stays the company's to use as it wants.
- **Anyone may earn from work around EHOS without an agreement**: a company, a software house or a
  person may build applications on EHOS, install and change it for a client, train people in it,
  advise on it, and support and maintain it when the client asks for each piece of work, for pay.
  The client runs EHOS: it holds EHOS's administration and answers for EHOS running. It is the
  licensee, and buys an Enterprise license if it needs an Enterprise feature.
- **Providing EHOS itself to others as a service needs an agreement with EmpoweredHouse**, whoever
  provides it: hosting EHOS for others, or operating it for them, on the provider's infrastructure
  or on theirs, when it gives them a substantial set of EHOS's features or functionality. A provider
  operates EHOS when it, not the client, holds EHOS's administration day to day, or when it answers
  for EHOS running, for example under a promise of EHOS's availability. A standing instruction to
  keep EHOS running is operating, not work the client asks for. A case that is not clearly work
  around EHOS is a question for EmpoweredHouse before it starts. EmpoweredHouse reads ELv2's limit
  on a hosted or managed service to cover operating, since the limit depends on what is provided,
  not on whose infrastructure it runs on; a lawyer confirms this reading before the FAQ is
  published, and the FAQ never answers more widely than ELv2's text. The agreement is a partner
  agreement, whose terms are not part of this record.
- **Selling a copy of EHOS, changed or not, needs no agreement**, since ELv2 allows
  redistribution: the copy carries ELv2, so it keeps the license key function, and whoever runs it
  needs an Enterprise license from EmpoweredHouse for the Enterprise features EHOS's code holds.
- **EmpoweredHouse may run EHOS on its own servers as a sandbox for a quick trial**, which ELv2
  does not limit, since EmpoweredHouse is its licensor. Each sandbox lives for seven to ten days
  and is then removed. The sandbox's own record decides how it is built, before the first one
  opens, and holds it to these conditions:
  - each sandbox is isolated from every other and from every EmpoweredHouse system that holds a
    key or a customer's data, apart from EmpoweredHouse's systems, with no OpenBao shared with
    `get-license.empowered.house`;
  - a sign-up is verified, one person or company has one sandbox at a time and a limited number
    in a period, and each sandbox has limits on CPU, memory, storage and outbound traffic, sends
    mail only to the addresses of its verified sign-ups, and can be removed early for abuse;
  - its terms of use forbid production data, other people's personal data and real credentials,
    and its GDPR notice covers the data of the people who try it, since EmpoweredHouse then
    processes it;
  - removal covers the sandbox's logs, traces, backups and images as well, all within ten days of
    the sandbox opening, and the GDPR notice says which sign-up data is kept to enforce the limits
    and for how long;
  - if a sandbox shows the Enterprise features, it gets its own license, valid no longer than the
    sandbox and held where a person in it cannot read it;
  - whether a sandbox shows the Enterprise features is open: the founders decide it before the
    first one opens.
- **Contributions to eh-os come under a contributor license agreement (CLA)**, which grants
  EmpoweredHouse the right to distribute the contribution under ELv2 and under commercial terms. A
  pull request from someone who has not signed it is not merged. The CLA is checked by a GitHub
  check, chosen when this record is accepted.
- **The names "Empowered House", "EHOS", "EmpoweredOS" and "Empowered Intelligence", and the
  EmpoweredHouse logo and icon, are protected as trademarks**, so that a copy of eh-os that ELv2
  allows cannot present itself as EHOS. [TRADEMARKS.md](../../TRADEMARKS.md) lists what anyone may
  do without permission: say that a product works with or is built on EHOS, name a product "… for
  EHOS" unless the name suggests it is official, offer work around EHOS under their own name, keep
  the names in the code and the notices in any copy, publish the images and the chart of a changed
  copy under their own namespace, and keep the icon in a generated application.
  It lists what needs permission: a mark as, or at the start of, the name of a product, a company,
  a service or a domain, a changed copy presented as EHOS, a package published under `ehos_` or
  `ehos-`, and the logo or icon otherwise. The policy grants no right that a license withholds,
  such as hosting EHOS for others. It applies to ehos-tools and ehos_contract too, whose Apache-2.0
  license grants no right to a trademark. Since eh-os is private, the policy is also published at
  a public address on `empowered.house`, which the READMEs of the public repositories link; none
  of them links eh-os. The file in eh-os is the canonical text, and it links nothing in eh-os, so
  the public copy is the same text. The page takes effect with this record. Registering the
  marks, and naming the company that holds them, are steps the founders take apart from this
  record.

### Consequences

- Good, because the one thing a determined user would change, what tells the editions apart, is
  forbidden by the license, not only by the code; a large company's legal department reads that
  once.
- Good, because anyone who builds on EHOS, installs it or trains people in it spreads it and
  earns from it freely, and a client that needs an Enterprise feature, such as sign-in through its
  own identity provider, pays EmpoweredHouse.
- Good, because whoever earns from EHOS itself, by hosting or operating it for others, needs a
  partner agreement with EmpoweredHouse, since ELv2, as EmpoweredHouse reads it, forbids that
  service otherwise.
- Good, because ELv2 is published, short and already used by Elastic and Airbyte, so a legal
  department meets a license it has reviewed before.
- Good, because eh-os starts under ELv2. Projects that moved from an open-source license to a
  source-available one met a fork under a foundation, as HashiCorp, Elastic and Redis did; n8n,
  which started source-available, met criticism of the words "open source" but no fork
  ([research](../research/open-core-editions.md)).
- Good, because a software house or a legal department reads the answer to "is this a managed
  service?" in the FAQ, not only in ELv2's general words.
- Good, because a company can try EHOS in a sandbox without installing anything.
- Good, because ELv2 reinstates a license retroactively when a violation stops within 30 days of
  notice: the first answer to a violation is a conversation, not a court.
- Bad, because eh-os is not open source in the OSI sense; some developers and companies do not
  contribute to such projects. Accepted: the founders chose a paid edition over that audience.
- Bad, because ELv2 does not forbid a copy, renamed and sold, that keeps the license function and
  competes with CE. Mitigation: its Enterprise features still need EmpoweredHouse's license, and
  the trademark keeps it from using EHOS's name.
- Bad, because ELv2 protects EmpoweredHouse's code behind the license key, not the idea of a
  feature: anyone may write their own sign-in through an identity provider, or another feature
  Enterprise has, add it to a copy of CE, use it and sell it, without an Enterprise license, as
  long as it is their own code, uses or unlocks none of EHOS's code that the license key
  protects, and leaves `Ehos.Licensing` as it is.
  Accepted: no published license closes this without forbidding changes, which the founders want
  to allow. A copy has to keep up with every release of EHOS on its own, a large company buys a
  platform it depends on from its maker with support, and the trademark keeps the copy from
  EHOS's name.
- Bad, because ELv2 does not oblige anyone to give a change back. Mitigation: a change that the
  main repository takes is maintained by EmpoweredHouse, and a private copy is maintained by its
  owner.
- Bad, because a reader may take an answer in the FAQ as a promise beyond the license.
  Mitigation: the FAQ says that the license wins, and a lawyer reads it before it is published.
- Bad, because a sandbox makes EmpoweredHouse run servers for people who pay nothing, and process
  their data. Mitigation: each sandbox is isolated and limited, lives at most ten days, and opens
  only under its terms of use and GDPR notice.
- Bad, because a CLA adds a step before a first contribution, and lets EmpoweredHouse change the
  license later, which contributors fear after HashiCorp and Redis did so. Mitigation: a GitHub
  check that asks once, in the pull request; a released version keeps the license it was released
  under; and the FAQ says what the CLA allows.
- Neutral: the README and the vision, which today say no license is selected, change in the pull
  request that adds `LICENSE` and `docs/licensing.md`, once this record is accepted. D-20 in
  [ADR.md](../ADR.md) then gets an *Amended by* paragraph, its index row names this record, and the
  glossary's entry for an edition drops "open".

### Confirmation

- The repository has a `LICENSE` file with the text of ELv2, and the README names it, says that
  EHOS is fair-code with a link to faircode.io, and links `docs/licensing.md`, which states the two
  promises of the editions and says that where it and the license differ, the license wins; the
  pull request that adds it records the lawyer's review, including of what counts as operating
  EHOS for others.
- A pull request from an author with no signed CLA has a failing CLA check.
- `TRADEMARKS.md` exists at the root of eh-os and the README of eh-os links it; the READMEs of
  ehos-tools and ehos_contract link the public copy on `empowered.house`, not eh-os.
- A sandbox is removed, with its logs, traces, backups and images, no later than ten days after it
  opens; it reaches no other sandbox and no EmpoweredHouse system that holds a key or a
  customer's data; and its terms
  of use and GDPR notice are published before the first one opens.
- `Ehos.Licensing` is the only module that reads a license or answers whether an Enterprise
  feature is on: a test of the architecture's boundaries, written with the code of D-212, fails if
  another module does.

## Pros and cons of the options

### Elastic License 2.0 for eh-os

- Good, because it forbids circumventing the license key function and removing what it protects.
- Good, because it forbids a hosted or managed service that gives third parties a substantial set
  of the features or functionality.
- Good, because it allows commercial use, change and redistribution otherwise.
- Bad, because a renamed copy that keeps the license function may compete with CE.
- Bad, because anyone may write their own version of an Enterprise feature, add it to a copy and
  sell it.
- Bad, because it is not OSI open source.

### Functional Source License 1.1 for eh-os

- Good, because it forbids any competing commercial product or service, not only a hosted one.
- Good, because each version becomes Apache-2.0 two years after its release, which builds trust.
- Bad, because it allows a change for any permitted purpose, internal use included, so a company
  may turn the Enterprise features on in its own copy without breaking the license.
- Bad, because the code of the Enterprise features becomes Apache-2.0 after two years.

### Sustainable Use License 1.0 for eh-os

- Good, because it forbids any commercial distribution, so no renamed copy can be sold.
- Bad, because it forbids distributing EHOS except free of charge for non-commercial purposes, so a
  software house that delivers EHOS to a client as part of a paid project is at the edge of what
  it allows.
- Bad, because it has no clause about a license key, so a company may turn the Enterprise features
  on in its own copy for its internal use without breaking it.

### Apache-2.0 for eh-os with a separate commercial license for Enterprise code

- Good, because eh-os is open source in the OSI sense and needs no legal review.
- Good, because it is GitLab's proven structure, and with editions told apart by features it fits:
  the code of the Enterprise features sits under its own license, and the open core holds no limit
  to remove.
- Bad, because one repository holds two licenses, and a contributor, a reader and a legal
  department have to know which applies to each file.
- Bad, because anyone may offer the open core as a hosted service, which ELv2 forbids, and, as
  with ELv2, build their own Enterprise features on it and sell them.

## More information

No issue. Decided in a discussion with the founders on 2026-11-27 to 2026-11-29, which compared the
licenses that [faircode.io](https://faircode.io/) lists, the structure of n8n
([LICENSE.md](https://github.com/n8n-io/n8n/blob/master/LICENSE.md),
[LICENSE_EE.md](https://github.com/n8n-io/n8n/blob/master/LICENSE_EE.md)) and of GitLab
([ee/LICENSE](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/LICENSE)). The text of ELv2 is
at <https://www.elastic.co/licensing/elastic-license>, and Elastic's FAQ about it at
<https://www.elastic.co/licensing/elastic-license/faq>.

On 2026-12-05 the team dropped the limit of one application for Community, and the editions are
told apart by features only (D-212); the choice of ELv2 did not change.
The same day they settled who pays: anyone may earn from work around EHOS, such as building,
installing, training and advising, and only providing EHOS itself to others as a service needs an
agreement.

On 2026-12-15 the founders weighed a promise, published in `docs/licensing.md`, that no later
release of eh-os comes under a license that allows less than ELv2. It would lower contributors' fear
that the CLA lets EmpoweredHouse tighten the license, as HashiCorp and Redis did with theirs. They
did not make it, to keep the freedom to change the license later; the promise can be added at any
time, and taking it back once published cannot.

Revisit if a paid feature needs code that Community installations must not run, or if the CLA keeps
contributors away; the promise above is the first answer to weigh then.
