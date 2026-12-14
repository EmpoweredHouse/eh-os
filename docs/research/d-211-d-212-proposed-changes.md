# Proposed changes to D-211 and D-212, from the research on open-core editions

This is a draft for the founders. It proposes changes to the two proposed records of pull request
[EmpoweredHouse/eh-os#1970](https://github.com/EmpoweredHouse/eh-os/pull/1970), read at its state
of 5 December 2026 (branch `claude/ehos-licensing-ce-ee-260ea9`, 24 commits). The evidence is in
[open-core-editions.md](open-core-editions.md). Nothing here is applied to the records.

Each change gives the reason, the text to replace and the new text. A change marked **Founders'
decision** changes what the record decides. A change not marked only makes explicit what the
records already imply, or adds evidence.

## What the records already do well

The research does not ask to change these points. They match what works best across the 30
companies.

- No count limit in CE. Count limits in free editions caused the strongest protests (Budibase,
  Mattermost, Portainer).
- Alerts, log retention and the audit of grants stay in CE. Most vendors charge for these, but
  the record argues correctly that a self-hosted company pays for its own storage.
- A lapsed licence keeps what narrows access and protects. Grafana does the same, and Directus and
  Vault, which lock or stop, met protests.
- A signed licence checked offline, with a documented report. This is the common pattern
  (GitLab, Grafana, Mattermost, Elastic, Keygen).
- ELv2 from the start. Products that started source-available got no fork. Products that changed
  licence later did (HashiCorp, Elastic, Redis).

## The changes in short

| # | Record | Change | Marked |
| --- | --- | --- | --- |
| 1 | D-212 | Publish two promises: no count limit in CE, and no feature moves from CE to EE | Founders' decision |
| 2 | D-212 | A feature whose line is not clear starts in EE, because a move to CE is always possible later | Founders' decision |
| 3 | D-212 | Remove "many repositories" from EE: each application has its own repository, so it is a count limit | Founders' decision |
| 4 | D-212 | Name OIDC with one identity provider as the first candidate to move to CE | — |
| 5 | D-212 | The price of EE does not count applications or domains either | Founders' decision |
| 6 | D-212 | Name support as part of an EE agreement, not a licence feature | — |
| 7 | D-212 | Build the licence code when it has a use, not before | Founders' decision |
| 8 | D-212 | Add revisit triggers and the evidence | — |
| 9 | D-211 | The licensing FAQ publishes the promises of the editions | — |
| 10 | D-211 | Add the evidence on source-available from the start, and the risk the CLA carries | Founders' decision for the promise |

## Changes to D-212

### 1. Publish two promises — Founders' decision

**Why.** The vendors with the least conflict publish where the line runs and promise not to move
it against the free edition. GitLab promises no artificial limits and no move of an open feature
to a paid tier. Open Core Ventures gives the same rule. The protests in the research came from
moves the other way: Mattermost removed GitLab SSO, Lens removed features from OpenLens, Planka
moved OIDC, and Budibase and Portainer made free limits smaller. D-212 already decides no count
limit, but as a property of today's licence, not as a promise.

**Where.** A new subsection after "Features, not a count", before "The states of an installation".

**New text:**

```markdown
### What the editions promise

EmpoweredHouse makes two promises, which `docs/licensing.md` publishes
([D-211](0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)):

- CE has no limit on a count: of applications, domains, environments, repositories, people or
  utility services.
- A feature that CE has never moves to EE. A feature may move from EE to CE; the record of the
  feature says so.

A record that would break either promise is a new decision that supersedes this one, and says
why.
```

**Also, in "Decision drivers",** add after the driver "The editions never reward a worse design":

```markdown
- A company that runs CE never loses a feature or meets a new limit in a later release.
```

### 2. When the line is not clear, start in EE — Founders' decision

**Why.** Moving a feature from paid to free earns goodwill. Elastic made its basic security free
in 2019, and Tailscale, Cloudflare and Vercel removed their SSO tax. Moving a feature from free to
paid causes the protests in change 1. With no customers yet, the line in each area is a guess. The
asymmetry says which way to guess. The record's own rule still wins where a control protects one
team: such a control stays in CE.

**Old text** (end of "Features, not a count"):

```markdown
The line keeps a control that protects one team in CE, and puts in EE what an organization adds
around it. EHOS is self-hosted: a company keeps its data on its own servers, so nothing that
only costs the company its own storage, such as how long logs are kept, is a feature to pay
for. A control that only an Enterprise feature can turn on would leave CE unsafe and make
its users pay for safety; a record that draws the line there says why.
```

**New text:**

```markdown
The line keeps a control that protects one team in CE, and puts in EE what an organization adds
around it. EHOS is self-hosted: a company keeps its data on its own servers, so nothing that
only costs the company its own storage, such as how long logs are kept, is a feature to pay
for. A control that only an Enterprise feature can turn on would leave CE unsafe and make
its users pay for safety; a record that draws the line there says why.

Where a feature's record cannot tell on which side a feature belongs, and the feature does not
protect one team, the feature starts in EE. A later record can move it to CE, and the promise
above forbids the opposite move.
```

### 3. Remove "many repositories" from EE — Founders' decision

**Why.** An application keeps its contracts in its own repository
([glossary](../architecture/glossary.md), "Contract"), and its deployment identity trusts one or
more GitHub repositories (glossary, "Deployment identity"). A CE installation with any number of
applications therefore has any number of repositories. If EE held "many repositories", CE would
again have a count limit, the one that D-212 removes for applications. D-20 never defines the
term. The research found no feature that "many repositories" names apart from the count.

**Old text** (row "Many applications" of the table):

```markdown
| Many applications | any number, the plumbing two applications need to cooperate (D-20), and the refusal of a promotion that would break another application's subscription ([D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)) | consistency across applications, impact analysis of a change, many repositories (D-20) |
```

**New text:**

```markdown
| Many applications | any number, each from its own repositories, the plumbing two applications need to cooperate (D-20), and the refusal of a promotion that would break another application's subscription ([D-132](0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)) | consistency across applications, impact analysis of a change |
```

**Also, in the opening paragraph,** after "D-20's line through cross-application consistency
stays.", add:

```markdown
D-20's "many repositories" leaves Enterprise: an application keeps its contracts in its own
repository, so a limit on repositories would be a limit on applications.
```

**And in "Consequences", the neutral item,** the *Amended by* paragraph for D-20 names this point.

**Alternative**, if the founders meant a feature by "many repositories", for example one policy
that several repositories of an application share: the row names that feature instead, in words
that do not count repositories.

### 4. Name OIDC with one identity provider as the first candidate to move to CE

**Why.** Basic OIDC sign-in is free in many self-hosted products: GitLab self-managed, Grafana,
Keycloak, Rancher and Budibase. SAML and SCIM are free in almost none. The SSO tax is the most
visible criticism of open-core pricing ([sso.tax](https://sso.tax/)). Sign-in through the
company's identity provider is also the strongest reason for a large company to pay. Change 2
keeps it in EE until there is evidence. This change says where the evidence decides it.

**Where.** After the table, before the paragraph "The line keeps a control that protects one
team in CE".

**New text:**

```markdown
The record of sign-in through the company's identity provider decides first whether sign-in with
OIDC through one identity provider moves to CE, while SAML, SCIM, groups bound to roles and a
required sign-in through the provider stay in EE. Many self-hosted products give basic OIDC sign-in
free, and few give SAML or SCIM ([research](../research/open-core-editions.md)).
```

The link works only if the research report is committed in the same pull request. If it is not,
link this pull request's description, or leave out the link.

### 5. The price of EE does not count applications or domains — Founders' decision

**Why.** D-212 removes the limit on applications because it rewards putting everything into one
application. A price per application in EE gives the same reward to every company that pays.
Akuity prices hosted Argo CD per application. GitLab, Grafana and Mattermost price per person, and
Portainer, Rancher and OpenShift per node or core. The price list is not part of the record. This
change only binds the price list to the record's own reason.

**Old text** (second paragraph of "Features, not a count"):

```markdown
A limit on the number of applications, or of main domains, was weighed and rejected. It would make
the second application, the moment D-20 warned about, the moment a team pays, and it would push
teams to merge systems into one application to stay within it, which costs their isolation (one
database, one set of permissions, one deployment). A limit on every domain would push the same way
inside one application.
```

**New text:**

```markdown
A limit on the number of applications, or of main domains, was weighed and rejected. It would make
the second application, the moment D-20 warned about, the moment a team pays, and it would push
teams to merge systems into one application to stay within it, which costs their isolation (one
database, one set of permissions, one deployment). A limit on every domain would push the same way
inside one application. For the same reason, the price list never prices EE by the number of
applications or domains: it prices by the people bound to a role, or by the installation.
```

**Alternative:** say only "never prices EE by the number of applications or domains", and leave
the metric to the price list.

### 6. Name support as part of an EE agreement

**Why.** Every vendor in the research sells support, and many sell it as the main difference
(Red Hat, SUSE, Rancher Prime). D-212's table lists only features that a licence turns on. A
reader can conclude that EE is only the features.

**Where.** After the table, as one sentence before the paragraph that change 4 adds.

**New text:**

```markdown
An EE agreement also includes support from EmpoweredHouse. Support is not a name in a license's
`features`, and CE has the community's help.
```

### 7. Build the licence code when it has a use — Founders' decision

**Why.** Today no Enterprise feature exists, and no installation runs outside EmpoweredHouse's
control. The licence check has nothing to turn on, and the report has nobody to report from. The
record accepts this cost so that the first feature "ships with nothing else to build". The
research shows that the first paying customers of a self-hosted product often run on an agreement
alone (Red Hat, SUSE), and that a self-hosted licence business must keep its own costs low:
PostHog, Airbyte and Retool reduced or stopped theirs. The design of the record stays. Only the
moment to build it changes.

**Old text** (a "Bad" item of "Consequences"):

```markdown
- Bad, because until the first Enterprise feature is built, EE turns on nothing CE lacks.
  Accepted: the license, the report and the registration are in place before the first feature, so
  that the feature ships with nothing else to build.
```

**New text:**

```markdown
- Bad, because until the first Enterprise feature is built, EE turns on nothing CE lacks.
  Mitigation: `Ehos.Licensing` is built with whichever comes first, the first Enterprise feature or
  the first installation that EmpoweredHouse does not run or operate. Until then, an agreement with
  EmpoweredHouse is the only EE there is, and nothing in EHOS checks it.
```

**Alternative:** keep the current text. Then the registration and the report give data on CE
installations from the first outside installation, which the founders want, at the cost of
building `Ehos.Licensing` before any feature uses it.

### 8. Add revisit triggers and the evidence

**Old text** ("More information", last paragraph):

```markdown
Revisit when the first Enterprise feature is built, if installations with no internet access become
common, or if CE installations at large companies show that the line runs too high.
```

**New text:**

```markdown
The research on how 30 open-core and source-available companies split their editions, read on
2026-12-05, is in [open-core-editions.md](../research/open-core-editions.md).

Revisit when the first Enterprise feature is built, if installations with no internet access become
common, if CE installations at large companies show that the line runs too high, or if the
companies EmpoweredHouse talks to show that a feature in EE is one a small team needs to be safe.
```

The same note about the link as in change 4 applies.

**Also, in "Consequences",** the item "Bad, because a company that needs none of the Enterprise
features …" says "as GitLab and n8n found". Replace those four words with a link to the research,
which gives the sources: "as the research found for GitLab, Grafana, Mattermost and n8n".

## Changes to D-211

### 9. The licensing FAQ publishes the promises of the editions

**Why.** The promises of change 1 are worth what their publication is worth. The FAQ is the page
that a legal department and a community read.

**Old text** (in the bullet about `docs/licensing.md`):

```markdown
  questions the license leaves to its reader**, as Elastic publishes one for its products: what a
  company may do with CE, what needs an Enterprise license, what anyone may do for clients and what
  counts as providing EHOS as a service, what a contributor may change, and what the CLA grants. The
```

**New text:**

```markdown
  questions the license leaves to its reader**, as Elastic publishes one for its products: what a
  company may do with CE, what needs an Enterprise license, what the editions promise
  ([D-212](0212-an-installation-runs-without-a-license-turns-on-enterprise-features-from-a-signed-license-checked-offline-and-renews-it-with-a-weekly-report.md)),
  what anyone may do for clients and what
  counts as providing EHOS as a service, what a contributor may change, and what the CLA grants. The
```

**Also, in "Confirmation",** the first item adds: "and `docs/licensing.md` states the two promises
of the editions".

### 10. Evidence on the licence, and the risk the CLA carries — Founders' decision for the promise

**Why.** Two findings bear on D-211.

- HashiCorp, Elastic and Redis changed an open-source licence to a source-available one, and each
  got a fork under a foundation. Airbyte and n8n started source-available and got criticism of the
  words "open source", but no fork. Elastic and Redis later added AGPL. This supports ELv2 from the
  start, and supports the record's rule to never call eh-os "open source".
- A CLA lets EmpoweredHouse change the licence later. After HashiCorp and Redis, contributors read
  a CLA as that risk.

**New text**, a new "Good" item in "Consequences", after the item about ELv2 being known to legal
departments:

```markdown
- Good, because eh-os starts under ELv2. Projects that moved from an open-source license to a
  source-available one met a fork under a foundation, as HashiCorp, Elastic and Redis did; projects
  that started source-available, as Airbyte and n8n did, met criticism of the words "open source"
  but no fork ([research](../research/open-core-editions.md)).
```

**New text**, replacing the "Bad" item about the CLA:

```markdown
- Bad, because a CLA adds a step before a first contribution, and lets EmpoweredHouse change the
  license later, which contributors fear after HashiCorp and Redis did so. Mitigation: a GitHub
  check that asks once, in the pull request; a released version keeps the license it was released
  under; and the FAQ says what the CLA allows.
```

**Option for the founders:** add a promise to the FAQ that a later release of eh-os never comes
under a license that allows less than ELv2. This lowers the fear of the CLA, and costs the freedom
to tighten the license later.

## What this draft does not decide

These points came out of the research, but no record covers them yet. Each needs its own record or
a founders' decision.

- **High availability and disaster recovery.** GitLab keeps HA designs free and sells multi-site
  replication. Mattermost and Vault sell HA. EHOS does not place them.
- **The price and its metric.** Change 5 only forbids a count of applications.
- **A hosted EHOS run by EmpoweredHouse.** ELv2 forbids it to others, so it is a possible line of
  revenue. Several vendors in the research moved toward their own hosted service.
- **The data to collect before the first customers.** In each talk with a company's IT, ask:
  - Must sign-in go through your identity provider, and do you need SCIM?
  - Do you pass an audit (ISO 27001, SOC 2, NIS2), and what does the auditor ask about access?
  - How many teams will have their own applications?

## How to apply this draft

1. The founders decide changes 1, 2, 3, 5, 7 and the option in 10.
2. The session that owns pull request
   [EmpoweredHouse/eh-os#1970](https://github.com/EmpoweredHouse/eh-os/pull/1970) applies the
   accepted changes to its branch. If the research report is to be linked, that pull request also
   adds `docs/research/open-core-editions.md`.
3. Both records stay `proposed` until the founders accept them.
