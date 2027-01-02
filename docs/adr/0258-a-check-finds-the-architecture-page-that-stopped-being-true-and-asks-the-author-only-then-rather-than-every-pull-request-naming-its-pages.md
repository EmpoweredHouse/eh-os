---
status: accepted
date: 2026-12-22
decision-makers: [Emil]
consulted: []
---

# D-258 · A check finds the architecture page that stopped being true and asks the author only then, rather than every pull request naming its pages

## In short

The architecture pages describe EHOS, and they fall behind when EHOS changes. For example, a page said that no test follows a company's own domain from start to end, after that test was merged. The rules ask each author to update the pages. Most authors do, but they miss some pages. With this decision, a machine looks for three kinds of sentences that stopped being true, and names the page. An author gets a question only when the machine found such a page. The machine does not find every wrong sentence, so a reviewer still reads the summary pages.

## Context and problem statement

[D-106](0106-the-architecture-is-described-in-three-levels-as-its-parts-and-their-maturity-and-everything-else-is-linked.md)
asks that a change to what the pages describe changes them in the same pull request.
`mix ehos.gen.diagrams --check` holds the badges, the lists of records and the diagrams. It does
not read the prose. On 22 December 2026 an audit
([#2792](https://github.com/EmpoweredHouse/eh-os/pull/2792)) corrected 69 files.

The last 999 merged pull requests, and the corrections of the audit, show where the process fails:

- **Authors do update pages.** 435 of the 999 changed an architecture page.
- **They miss the other pages.** Eleven pull requests that left a gap which the audit fixed were
  traced. Nine had changed architecture pages, up to eleven of them. The pull request of the data
  gateway ([#1626](https://github.com/EmpoweredHouse/eh-os/pull/1626)) changed four pages, and
  missed the top page and the list of enforcement points.
- **A shortfall outlives its end.** A page says "not yet" and links the issue that ends it.
  [#1448](https://github.com/EmpoweredHouse/eh-os/pull/1448) closed such an issue and left the
  sentence on two pages. Seven pages waited for closed issues of ehos-tools and ehos_contract,
  which no pull request here closes.

## Decision drivers

1. Few false alarms: people learn to answer a check that often asks for nothing without reading it.
2. The check names the page to read, not only the duty to read.
3. It would have found gaps that happened here.

## Considered options

1. Three checks, each for one kind of sentence that stopped being true
2. A line in every description that names the pages changed, or says why none
3. A tie from each accepted record to the pages that must cite it, through `maturity.yml`

## Decision outcome

Chosen option: **"Three checks, each for one kind of sentence that stopped being true"**, because
it asks only when it has found a page, and it would have stopped more of the gaps traced.

- **An issue that ends** (`.github/workflows/architecture-issues.yml`, on each pull request): a pull
  request that closes an issue which a page links changes that page, or its description has a line
  `No architecture change: <why>`.
- **A part that is new** (`Ehos.Dev.Parts`, in `mix ehos.gen.diagrams --check`): every role of
  EHOS's image is named on the top page, the network, the threat model and the enforcement points.
- **A wait for another repository** (`.github/workflows/architecture-waits.yml`, each night): a
  page that links a closed issue of ehos-tools or ehos_contract is reported in an issue here, when
  the sentence says "yet", "so far" or "not built", or when the passage has not changed since the
  issue closed.

### Consequences

- Good, because over the 999 pull requests the first check would have asked five times. Three of
  them left a sentence that was no longer true (#1448, #1870, #899). On one the page was still
  true (#1561), and on one it is unclear (#2696).
- Good, because the second would have failed when the keeper, the data gateway, the data relay, the
  bus proxy and the MCP server were added.
- Good, because the third finds the seven waits on the pages as they were before the audit, and
  none after it.
- Bad, because they would have stopped five of the eleven traced pull requests, not all: the first
  check #1448, the second #1626, #1818, #1964 and #2102, the third none, since it reads what other
  repositories do. No check sees a new mechanism that makes a summary sentence false, nor a
  sentence that was wrong when it was written. `.claude/review.md` names the summary pages for the
  reviewer.
- Bad, because the first and the third see only a shortfall that links its issue. `CONTRIBUTING.md`
  asks for the link; no check does.
- Bad, because any change to the page passes the first, also one that leaves the sentence. To ask
  for a change of the passage that links the issue would have asked twice more in the 999 pull
  requests, both times for nothing.
- Bad, because the first reads the description alone: an issue closed by hand, by a commit message,
  by a link in GitHub's sidebar or by a pull request of another repository passes. Each night the
  third could read this repository's issues too. It would report eleven sentences today, nearly
  all "not yet upgraded" or "not yet confined", which stay true for an older installation.
- Bad, because the third also reports an issue that is closed and not released yet, or closed as
  not planned. The sentence then links what it waits for now, or nothing.
- Bad, because the third does not read ehos_license, which is private: two pages wait for
  ehos_license#55, and whoever closes it corrects them.
- Bad, because the second sees a name, not a true description.
- Bad, because a pull request can merge with the first check red until an administrator makes
  `Architecture issues` a required check on `main`. Until then it holds by `CONTRIBUTING.md`.

### Confirmation

`test/architecture_workflows_test.exs` runs the scripts of both workflows, on the cases of #1448
and of a generator that ehos_contract had already written.
`tools/ehos_dev/test/ehos/dev/parts_test.exs` holds the second, and this repository's own pages to
it.

## Pros and cons of the options

### Three checks, each for one kind of sentence that stopped being true

- Good, because each failure names a page and why.
- Bad, because it is three pieces to keep, and each finds one kind of error.

### A line in every description that names the pages changed, or says why none

- Good, because it is one rule, as `No changelog: <why>` is, and it covers any kind of change.
- Bad, because 368 of the 999 changed code or a record and no page, so more than one in three would
  write a reason.
- Bad, because an author who changed one page passes, and that is how the pages fell behind. Asked
  of every change to code or a record, it would have stopped one of the eleven (#2102); #1448
  changed only tests and CI.

### A tie from each accepted record to the pages that must cite it, through `maturity.yml`

- Good, because most of it runs today: an accepted record that no concept cites fails.
- Bad, because the citation is a generated line. It was there, and the prose beside it was stale.

## More information

Red-teamed on 22 December 2026, on the record alone, by two subagents that only read, in one round:
nine findings, none of high severity. They changed three things in the checks: the third reports a
passage that has not changed since its issue closed, where it saw only the words, and closes its
issue once no page is left; the second no longer takes CloudNativePG's operator for EHOS's. The
counts by check, what a change to the passage would cost, this repository's issues read each night,
ehos_license and the required check came from them too, and are in the consequences above.

Decided under [#2802](https://github.com/EmpoweredHouse/eh-os/issues/2802). Revisit it when the next
audit of the pages finds a kind of error that comes back and that a check could name, or when a
check asks and the answer is `No architecture change` more often than not.
