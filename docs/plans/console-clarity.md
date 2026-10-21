# A console that says what it shows

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests; the reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the [Console clarity milestone](https://github.com/EmpoweredHouse/eh-os/milestone/16).
It runs beside the stages, as the user decided on 20 October 2026, after reading an application's
page and its promotions and finding most of what they show unexplained.

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · Every section says what it shows and what its actions do | ☑ | [#758](https://github.com/EmpoweredHouse/eh-os/issues/758); [#761](https://github.com/EmpoweredHouse/eh-os/pull/761); follow-ups [#760](https://github.com/EmpoweredHouse/eh-os/issues/760) and [#817](https://github.com/EmpoweredHouse/eh-os/issues/817) in [#819](https://github.com/EmpoweredHouse/eh-os/pull/819) |
| 2 · A promotion is reviewed on a page of its own | ☑ | [#764](https://github.com/EmpoweredHouse/eh-os/issues/764); [#766](https://github.com/EmpoweredHouse/eh-os/pull/766); follow-up [#765](https://github.com/EmpoweredHouse/eh-os/issues/765) in [#790](https://github.com/EmpoweredHouse/eh-os/pull/790) and [#815](https://github.com/EmpoweredHouse/eh-os/pull/815) |
| 3 · An application's roles are told apart from its deployments | ☑ | [#767](https://github.com/EmpoweredHouse/eh-os/issues/767); [#770](https://github.com/EmpoweredHouse/eh-os/pull/770); follow-ups [#768](https://github.com/EmpoweredHouse/eh-os/issues/768) in [#814](https://github.com/EmpoweredHouse/eh-os/pull/814), [#769](https://github.com/EmpoweredHouse/eh-os/issues/769) in [#816](https://github.com/EmpoweredHouse/eh-os/pull/816) |
| 4 · A version is named by where it came from | ☑ | [#772](https://github.com/EmpoweredHouse/eh-os/issues/772); D-129 in [#775](https://github.com/EmpoweredHouse/eh-os/pull/775); [#790](https://github.com/EmpoweredHouse/eh-os/pull/790), EmpoweredHouse/ehos-tools#365 (EmpoweredHouse/ehos-tools#362); follow-ups [#789](https://github.com/EmpoweredHouse/eh-os/issues/789) in [#816](https://github.com/EmpoweredHouse/eh-os/pull/816), EmpoweredHouse/ehos-tools#364 in EmpoweredHouse/ehos-tools#370 |
| 5 · The way to production is shown, and an environment's history leads somewhere | ☑ | [#802](https://github.com/EmpoweredHouse/eh-os/issues/802); [#809](https://github.com/EmpoweredHouse/eh-os/pull/809); its `ehosctl` part EmpoweredHouse/ehos-tools#366; follow-up [#805](https://github.com/EmpoweredHouse/eh-os/issues/805) in [#815](https://github.com/EmpoweredHouse/eh-os/pull/815) |

**Current:** the plan is done. All five steps and every follow-up under the milestone are closed,
and the milestone with them (21 October 2026). The user's answer to step 5's question, whether
"Before" offers to deploy an earlier image again, is yes but not now: it is kept as
[#818](https://github.com/EmpoweredHouse/eh-os/issues/818), outside this plan.

## Context

The installation administrator, reading taxvision's page on 20 October 2026, could not tell:

- what the first table of the Versions tab does: its picker of digests and its "Review" button
  activate a manifest version, the roles and capabilities in force in an environment, which looks
  like a deployment and is not one;
- what the second table is (the manifest versions submitted, not deployments), what "Template
  defaults" are, and what their "Delete" removes;
- why "production's logs", "Candidates and promotions" and "Deployments from CI" sit inside an
  environment's tab when they are the application's, and why "Promote a candidate" is a second way
  to the same page;
- what "In force in production" and "Before" are, and what "Before" is for;
- what setting or deleting a secret does to what runs: setting one rolls every deployment that
  uses it unpinned, at once, in production too, and deleting one is refused while any deployment
  uses it; the page says neither;
- on the promotions page, how "Refuse" differs from "Withdraw", why a review opens below the list
  and replaces it there, and why the button in a candidate's row is not level with the row; and a
  long reason has no room in its column.

Four causes underlie them, and each step answers one or more:

1. **The console speaks EHOS's model, not the person's task.** "Manifest version", "in force",
   "activate" and "candidate" are the records' words, explained only in the ADRs. Two different
   things, the version of the roles and the version of the code, look alike: both are digests in a
   table.
2. **A version is a digest.** `sha256:489fe61d400f` names nothing a person knows: not a commit, a
   tag or a date.
3. **A section does not say what it shows, or what its buttons change.** The words that are there
   explain the decision behind it (`D-105`), not the consequence of the action.
4. **A decision is made below a list rather than on its own page**, and what belongs to the
   application sits inside an environment's tab.

What is there to build on: `docs/DESIGN.md` sets how the console looks, and its patterns already
say that a page about one thing keeps a form apart; a promotion and an activation are each checked
and recorded in one place (`Ehos.Promotions`, `Ehos.Applications.activate/4`), so moving their
review changes no rule. `ehosctl` shows the same records (`ehosctl apps`, `ehosctl promotions`);
a step that changes what the API says changes it too, in ehos-tools.

## Steps

### 1 · Every section says what it shows and what its actions do

eh-os, the console only: no route, record or rule changes.

- The application's own links (its candidates and promotions, its deployments from CI) move out
  of the tabs, under the page's subtitle, where they are the same on every tab; an environment's
  logs stay in its tab, since they are that environment's. The production
  tab's "Promote a candidate", a second way to the same page, goes; the tab says in a sentence that
  production is reached by promotion, and links it.
- Each section of the application's page has one sentence under its heading that says what it
  shows and what its action does: the activation table (a version of the roles and capabilities in
  force in an environment, not a deployment), the manifest versions (submitted, not deployed),
  "In force" (what runs there now), "Before" (the deployments it replaced, and why each ended),
  Secrets (setting a value restarts every deployment that uses it unpinned; deleting one is refused
  while a deployment uses it), and Template defaults.
- The confirmations of "Delete" on a secret and a default say what follows, not only what goes.
- On the promotions page: the candidate's button is level with its row; a long reason is cut to two
  lines in the list, whole in the review; "Refuse…" and "Withdraw" each say who may and what
  follows (refusing is the approver's no, with a reason; withdrawing is the requester taking the
  request back).
- `docs/DESIGN.md` gains the rule, and `.claude/review.md` the thing to look for: every section
  says in a sentence what it shows; every button that changes something says, on it or beside it,
  what changes.
- Done when each of the above is on the page, its tests find each sentence by its id, and a reader
  of the two pages can answer the questions in Context without the ADRs.

### 2 · A promotion is reviewed on a page of its own

eh-os, and ehosctl if a route changes (none is planned).

- A promotion's review moves from `?promotion=<id>` below the list to
  `/applications/:name/promotions/:id`, with "Approve", "Refuse…" and "Withdraw" there and nowhere
  else. Asking for a promotion lands on its page. The old address redirects, so links in mail and
  the audit record still lead to it.
- The list keeps one row per promotion, its state and who decided, and links each to its page.
- Done when a promotion is asked for, reviewed, approved, refused and withdrawn from its page, each
  tested as now, and the old address leads there.

### 3 · An application's roles are told apart from its deployments

eh-os, `EhosWeb.ApplicationLive` only.

- The Versions tab becomes "Roles", and its sentence says a version of the roles comes with a
  deployment's manifest or is submitted on its own, and is not a deployment.
- An activation's review opens in place of the tab, at an address of its own
  (`?activate=<version id>&activate_in=<environment id>`), with Activate and Cancel, as a
  section's form does.
- Template defaults get a tab of their own, for whoever manages the application's secrets: they
  are secrets, not roles (decided on the step's issue).
- Done when the tab names no deployment, an activation is reviewed and confirmed at its address,
  and a default is set and deleted on its own tab.

### 4 · A version is named by where it came from

eh-os and ehos-tools, and a decision record first: what EHOS takes as a version's name, from whom,
and what it trusts it for.

- A deployment made with a pipeline's credential is named by the GitHub run that credential was
  exchanged for: its repository, its pull request or branch, its commit and its run, as GitHub's
  token named them ([D-129](../adr/0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md)). A person's deployment shows the `commit` and `ref` they
  give `POST /api/v1/deployments`, as stated by them; one with neither shows its digest alone.
- The name is shown beside the digest wherever a version of the code is listed (the candidates, a
  promotion's review, "In force", "Before"), and given by the API as `source`, whose `kind` tells
  the two apart. A promotion's production deployment keeps its candidate's.
- The digest stays the identity: what is approved and pinned is the digest, and the name decides
  nothing.
- `ehosctl deploy` sends `--commit` and `--ref` only when the person gives them, never a
  checkout's, and prints `source` by its `kind` (EmpoweredHouse/ehos-tools#362).
- Done when a candidate deployed by the template's pipeline shows its pull request, commit and run
  on the promotions page and in the API, a person's shows what they stated, as theirs, and one
  without either shows its digest alone; and the ehosctl part passes `mix check`.

### 5 · The way to production is shown, and an environment's history leads somewhere

eh-os.

- The promotions page shows the way, in one line of steps, with where this application is on it:
  deployed to an ephemeral environment, a candidate, asked for, approved, in production.
- Each row of "Before" says what replaced it and links its deployment: what changed from the one
  before it (image, manifest, secret versions), and for production the promotion that brought it.
  Whether a row also offers to deploy that image again, where the environment allows it, is the
  user's question on the step's issue; this step builds neither answer.
- Done when a reader of an environment's tab can tell why each earlier deployment ended and what
  came with the next one.

## Not in this plan

- Any change to what a promotion, an activation or a secret does: the rules of D-32, D-99 and
  D-105 stay as they are; only how the console shows them changes.
- A rewrite of the other pages (People, Environments, Resources, Bindings). The rule step 1 adds to
  `docs/DESIGN.md` holds them too, and each is brought to it when it is next changed.
