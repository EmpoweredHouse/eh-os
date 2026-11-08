---
status: proposed
date: 2026-11-08
decision-makers: []
---

# D-164 · EHOS keeps a threat model in its architecture, reviews a change that touches a trust boundary against it, and audits the whole system against it on a schedule

## Context and problem statement

Every pull request in eh-os, ehos-tools and eh-os-contract passes a security review before it opens
(`ehos-dev:pre-pr-review`, its own method since ehos-tools
[#845](https://github.com/EmpoweredHouse/ehos-tools/issues/845)). That review reads what the change
adds or makes worse, against this repository's list in `.claude/review.md`, "Security and
performance". It reports a weakness the change does not touch only as "outside the change", and it
drops a hardening idea that has no path to harm in the change. Nothing reviews the trust boundaries
themselves, the kinds of attacker EHOS must stand against, or how two parts that are each correct
combine into a path. So a weakness that predates a change, or that comes from two changes merged
apart ([#1261 and #1265](https://github.com/EmpoweredHouse/eh-os/pull/1265) each passed and broke
`main` together), is found only by chance.

The architecture already says much of it. [The governance plane's trust
boundary](../architecture/cross-cutting/governance-plane-trust.md) lists what the governance plane
holds and what a compromised one reaches;
[where a permission stops something](../architecture/authority/enforcement-points.md) lists where
each refusal happens; [the properties](../architecture/cross-cutting/properties.md) say where each
holds. Each page answers from one part outward. None starts from the attacker: who can reach which
boundary, what crosses it, what guards it, and which guard no test tries to break. EHOS is to be read,
reviewed and eventually opened by people who were not in the room ([VISION.md](../VISION.md)); such a
reader asks that question first.

## Decision drivers

- A weakness of the architecture is found by a method, not by chance.
- One source of truth: the threat model links the pages that already describe a boundary, and
  repeats none of them.
- A claim of protection cites the code, the chart or the test that shows it, or says "not
  verified", as the architecture's rule already asks of every claim of who can reach what.
- The cost of a review grows with the change, not with the system: the whole system is read on a
  schedule, not on every pull request.
- A finding becomes an issue that someone decides, never a sentence in a report that nobody reads.
- A method that people outside EHOS know, so a reader can check it.

## Considered options

1. **Keep the per-change review alone** (what runs today).
2. **A threat model in the architecture, a review item for a change that touches a boundary, and a
   whole-system audit on a schedule**, each finding filed as an issue.
3. **A security audit by a third party**, once, before EHOS is opened.
4. **Automated tools alone**: static analysis of the code (sobelow, already in `mix precommit`), of
   the workflows (zizmor) and of the image and chart (Trivy, kubescape), in CI.

## Decision outcome

Chosen option: **"A threat model in the architecture, a review item for a change that touches a
boundary, and a whole-system audit on a schedule"**, because it is the only option that both reads
how the parts combine and keeps doing it as EHOS changes. Options 3 and 4 complement it and are not
excluded.

- **Where it lives.** One concept page, [the threat
  model](../architecture/cross-cutting/threat-model.md), in the area "Across the areas". It follows
  the four questions of Shostack's method, which OWASP's threat modeling guidance also uses: what are
  we working on, what can go wrong, what are we going to do about it, did we do a good job. It names
  the assets, the kinds of attacker, and each trust boundary with what crosses it, the guard, and the
  code or test that shows the guard holds, or "not verified". It links the page that describes each
  boundary and restates none. `ehos-dev:architecture` keeps it, as it keeps every page: a change that
  alters a boundary, or what crosses it, changes its row in the same pull request.
- **How a change is reviewed against it.** `.claude/review.md`, "Security and performance", gets an
  item: a change that touches a boundary in the threat model is read against that boundary's row.
  The review asks whether each guard still holds, whether its evidence still exists, and whether the
  change adds something that crosses the boundary. A guard the change weakens is a finding even
  without a full path to harm: the threat model is the reason the guard exists. The plugin's
  `security.md` needs the same item, so that each repository's review applies it; that is ehos-tools'
  change ([#855](https://github.com/EmpoweredHouse/ehos-tools/issues/855)).
- **The audit.** A whole-system audit reads every row against each kind of attacker, using STRIDE
  (spoofing, tampering, repudiation, information disclosure, denial of service, elevation of
  privilege) as the list of what can go wrong at a boundary. It looks for a path through two or more
  boundaries, a guard whose evidence is gone, and a "not verified" guard that a test can now try. It
  runs when a stage closes, for the boundaries the stage changed, and on the whole model at least
  every eight weeks. Each finding is an issue under the Hardening milestone, labelled `security`, a label made when this record is accepted (the issues of the first draft are labelled `follow-up`); the
  audit changes the page's marks in a pull request of its own, and opens the issue for the next
  audit. A skill in `ehos-dev` holds the procedure, so that each repository runs it the same way
  ([#855](https://github.com/EmpoweredHouse/ehos-tools/issues/855)).

### Consequences

- Good, because a weakness that comes from how parts combine has a place where someone looks for it,
  and a known weakness has an issue rather than a sentence on a page.
- Good, because a guard that only the code holds, with no test, is marked so, and the audit lists
  each such guard as a test to write.
- Good, because a reader from outside EHOS starts from one page and a method they know.
- Bad, because the page can go stale like any page. Mitigation: `ehos-dev:architecture` already runs
  for every change that alters a boundary, and the audit checks every row's evidence.
- Bad, because the audit costs a session of reading every eight weeks, more with each boundary.
  Mitigation: the audit at a stage's close reads only the boundaries the stage changed.
- Bad, because an audit by the same kind of reviewer that wrote the code shares its blind spots.
  Mitigation: the audit starts from the attacker, not from the code, and option 3 stays open before
  EHOS is opened.
- Neutral: a guard the review now protects without a full path to harm makes a few more findings on
  changes that touch a boundary.

### Confirmation

- The threat model's page exists, with an entry in `docs/architecture/maturity.yml`, and
  `mix ehos.gen.diagrams --check` holds it to this record.
- `.claude/review.md` holds the item, and a review of a change that touches a boundary marks it.
- Each audit leaves a pull request that dates the page's last audit, issues labelled `security` for
  what it found, and the issue for the next audit. More than eight weeks without one is a sign the
  decision does not hold.

## Pros and cons of the options

### Keep the per-change review alone

- Good, because it costs nothing more.
- Bad, because a weakness that predates every open change, or that two changes make together, is
  never in the change it reads.
- Bad, because nothing says which guard has no test, so a guard can go away unseen.

### A threat model, a review item, and an audit on a schedule

- Good, because it reads the system as an attacker does and keeps up with each change.
- Good, because each part is a small addition to what runs: a page kept like the others, an item in
  a list, and a procedure in a skill.
- Bad, because it needs discipline: an audit that nobody runs finds nothing.

### A security audit by a third party

- Good, because a reviewer with no part in the design sees what the authors do not.
- Bad, because it is one look at one version, and costs money each time.
- Neutral: it is cheaper and finds more when a threat model already exists for the auditor to start
  from.

### Automated tools alone

- Good, because each tool runs on every change for free.
- Bad, because a tool finds a known pattern in one file, and not a path through two parts or a
  guard that is missing.
- Neutral: the audit can propose one of them where it finds a class of weakness a tool catches.

## More information

No issue holds the discussion: the question came from the user in a session on 8 November 2026,
whether the security review finds weaknesses of the architecture, and the answer was that it reads
one change only. The pull request that proposes this record lists the weaknesses found while the
threat model was drafted.

- Shostack's four questions: [threat modeling manifesto](https://www.threatmodelingmanifesto.org/),
  [OWASP threat modeling](https://owasp.org/www-community/Threat_Modeling).
- Revisit when EHOS is opened to readers outside the company, or when a third-party audit is
  ordered: either may replace the schedule.
