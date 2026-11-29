---
status: proposed
date: 2026-11-29
decision-makers: [Emil]
consulted: [D-212, "https://faircode.io/"]
---

# D-211 · eh-os is published under the Elastic License 2.0, ehos-tools and ehos_contract stay Apache-2.0, and contributions come under a CLA

## Context and problem statement

eh-os has no license file. [README.md](../../README.md) and the
[open-source and commercial boundary](../VISION.md#open-source-and-commercial-boundary) say that no
license has been selected and that licensing remains a founder decision. Without a license, the
code is "all rights reserved": nobody may legally run it, change it or contribute to it, which
blocks every plan to let other companies use EHOS.

The founders want two editions from one repository. Community Edition (CE) is free and limited to
one application. Enterprise Edition (EE) is paid and allows the number of applications its license
names ([D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md)).
They want a community that reads, improves and contributes to the code, including other software
houses that build applications for their own clients on EHOS. They do not want those companies, or
anyone else, to remove the limit, to sell EHOS as a hosted service, or to build a competing product
by taking the code and removing what makes it paid. They do not want strong technical protection
either: they rely on large companies respecting a license, and on smaller ones spreading EHOS.

ehos-tools ([its LICENSE](https://github.com/EmpoweredHouse/ehos-tools/blob/main/LICENSE)) and
ehos_contract ([its LICENSE](https://github.com/EmpoweredHouse/eh-os-contract/blob/main/LICENSE))
are Apache-2.0 today. ehos_app, ehos_platform and ehos_contract end up inside every application a
company builds on EHOS, in code that the company owns.

## Decision drivers

- The limit of CE is enforced by code in eh-os itself, since eh-os is what registers an
  application; whoever holds the code can delete that check, so only the license can forbid it.
- Anyone may read, change and contribute to eh-os, for any purpose that does not defeat the
  editions.
- Nobody may offer EHOS to others as a hosted service without an agreement with EmpoweredHouse.
- A company's own application code carries no restriction from EmpoweredHouse.
- A large company's legal department can approve the license without negotiation: a known,
  published license, not one written for EHOS.

## Considered options

1. Elastic License 2.0 (ELv2) for eh-os
2. Functional Source License 1.1 (FSL, Apache-2.0 future license) for eh-os
3. Sustainable Use License 1.0 (SUL, as n8n) for eh-os
4. Apache-2.0 for eh-os, with the EE code in a directory under a separate commercial license (as
   GitLab's MIT core and `ee/LICENSE`)

## Decision outcome

Chosen option: **"Elastic License 2.0 (ELv2) for eh-os"**, because it is the only option that
forbids, in the license text, to "move, change, disable, or circumvent the license key
functionality", and the limit of CE is exactly such a function in eh-os's own code. It also forbids
offering EHOS to third parties as a hosted or managed service, and allows everything else: use in
production, change, redistribution and contributions.

With it:

- **eh-os** gets a `LICENSE` file with the text of ELv2, and the README and the vision's
  open-source and commercial boundary say so. eh-os is described as "source-available" or
  "fair-code", never as "open source", since ELv2 is not approved by the OSI.
- **The function the license key protects** is one module, `Ehos.Licensing`, and what it reads,
  writes and enforces is documented in one page ([D-212](0212-an-installation-runs-without-a-license-checks-a-signed-license-offline-limits-ce-to-one-application-and-renews-its-license-with-a-weekly-report.md)).
  A change anywhere else is a change ELv2 allows. A change that weakens the limit or the weekly
  report in a copy of eh-os is one it forbids. A pull request that improves that module is welcome.
- **No separate EE license or `ee/` directory.** With ELv2 one mechanism, the license, protects
  everything paid. If a later feature needs a module that only EE customers may run, a new record
  decides it.
- **ehos-tools and ehos_contract stay Apache-2.0**, so the code that ends up in a company's
  application stays the company's to use as it wants.
- **Contributions to eh-os come under a contributor license agreement (CLA)**, which grants
  EmpoweredHouse the right to distribute the contribution under ELv2 and under commercial terms. A
  pull request from someone who has not signed it is not merged. The CLA is checked by a GitHub
  check, chosen when this record is accepted.
- **The names "EHOS" and "EmpoweredHouse" are protected as trademarks**, so that a copy of eh-os
  that ELv2 allows cannot present itself as EHOS.

### Consequences

- Good, because the one thing a determined user would change, the limit of CE, is forbidden by the
  license, not only by the code; a large company's legal department reads that once.
- Good, because a software house may build, change, run and deploy EHOS for its clients, and only
  a client that needs more than one application pays EmpoweredHouse.
- Good, because ELv2 is published, short and already used by Elastic and Airbyte, so a legal
  department meets a license it has reviewed before.
- Good, because ELv2 reinstates a license retroactively when a violation stops within 30 days of
  notice: the first answer to a violation is a conversation, not a court.
- Bad, because eh-os is not open source in the OSI sense; some developers and companies do not
  contribute to such projects. Accepted: the founders chose a paid edition over that audience.
- Bad, because ELv2 does not forbid a renamed copy that keeps the license function and its limit.
  Mitigation: such a copy carries the same limit, and the trademark keeps it from using EHOS's
  name.
- Bad, because ELv2 does not oblige anyone to give a change back. Mitigation: a change that the
  main repository takes is maintained by EmpoweredHouse, and a private copy is maintained by its
  owner.
- Bad, because a CLA adds a step before a first contribution. Mitigation: a GitHub check that asks
  once, in the pull request.
- Neutral: the decision changes the README and the vision, which today say no license is selected;
  they change in the pull request that adds `LICENSE`, once this record is accepted.

### Confirmation

- The repository has a `LICENSE` file with the text of ELv2, and the README names it.
- A pull request from an author with no signed CLA has a failing CLA check.
- `Ehos.Licensing` is the only module that reads a license or counts applications against it: a
  test of the architecture's boundaries, written with the code of D-212, fails if another module
  does.

## Pros and cons of the options

### Elastic License 2.0 for eh-os

- Good, because it forbids circumventing the license key function and removing what it protects.
- Good, because it forbids a hosted or managed service to third parties.
- Good, because it allows commercial use, change and redistribution otherwise.
- Bad, because a renamed copy that keeps the limit may compete.
- Bad, because it is not OSI open source.

### Functional Source License 1.1 for eh-os

- Good, because it forbids any competing commercial product or service, not only a hosted one.
- Good, because each version becomes Apache-2.0 two years after its release, which builds trust.
- Bad, because it allows a change for any permitted purpose, internal use included, so a company
  may delete the limit of CE from its own copy without breaking the license.
- Bad, because the code that holds the limit becomes Apache-2.0 after two years.

### Sustainable Use License 1.0 for eh-os

- Good, because it forbids any commercial distribution and any use beyond a company's own
  internal business.
- Bad, because a software house that runs EHOS for its clients is outside "internal business
  purposes", which works against the smaller companies the founders want to spread EHOS.
- Bad, because it has no clause about a license key, so it does not protect the limit of CE any
  better than FSL.

### Apache-2.0 for eh-os with a separate commercial license for EE code

- Good, because eh-os is open source in the OSI sense and needs no legal review.
- Good, because it is GitLab's proven structure.
- Bad, because the limit of CE is in the open core, under Apache-2.0, and anyone may remove it.
- Bad, because anyone may offer EHOS as a hosted service.

## More information

No issue. Decided in a discussion with the founders on 2026-11-27 to 2026-11-29, which compared the
licenses that [faircode.io](https://faircode.io/) lists, the structure of n8n
([LICENSE.md](https://github.com/n8n-io/n8n/blob/master/LICENSE.md),
[LICENSE_EE.md](https://github.com/n8n-io/n8n/blob/master/LICENSE_EE.md)) and of GitLab
([ee/LICENSE](https://gitlab.com/gitlab-org/gitlab/-/blob/master/ee/LICENSE)). The text of ELv2 is
at <https://www.elastic.co/licensing/elastic-license>.

Revisit if a paid feature needs code that CE installations must not run, or if the CLA keeps
contributors away.
