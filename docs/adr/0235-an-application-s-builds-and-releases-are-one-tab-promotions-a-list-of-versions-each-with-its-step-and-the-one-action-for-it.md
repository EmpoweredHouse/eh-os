---
status: accepted
date: 2026-12-15
decision-makers: [Emil]
consulted: []
---

# D-235 · An application's builds and releases are one tab, Promotions: a list of versions, each with its step and the one action for it

## In short

A person who takes a version of an application to production uses two tabs of the console today.
One tab shows the images that the pipeline registered, and deploys an image to an ephemeral
environment. The other tab shows the candidates and their promotions. To follow one version, the
person moves between the two tabs. The second tab also shows a diagram of 5 steps, and its first 2
steps are almost one state. After this decision, one tab, Promotions, shows each
version once, with its step and the one action for that step. One sentence for each production
environment replaces the diagram. The person sees where each version is, and what to do next, in
one place.

## Context and problem statement

[D-230](0230-each-page-of-the-console-has-an-address-under-its-object-each-tab-is-a-liveview-of-its-own-and-every-earlier-address-redirects-there.md)
gave each tab of an application an address and a LiveView of its own. Two of them are steps of one
path:

- **Builds** (`/applications/:name/builds`,
  [D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md),
  [D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md))
  lists the newest `Ehos.Builds.list_limit()` builds, where each runs, and offers "Deploy to an
  ephemeral environment" or the removal of the ephemeral environment a build runs in. Its page
  `/builds/deploy` deploys a build, or an image by hand.
- **Releases** (`/applications/:name/releases`,
  [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md))
  lists the candidates, the deployments active in an ephemeral environment, with "Promote to
  <environment>", and the latest promotions; a promotion is reviewed at `/releases/:id`. Above the
  lists, the section "How a version reaches production" (#802) draws 5 steps for each production
  environment: deployed, candidate, promotion asked for, approved, in production.

A version that a person follows is a build on the first tab and a candidate on the second, with no
link between the two rows. The diagram explains the path again on each visit, and its first two
steps, a deployment that is starting and one that is active, are one state for the person. The user
found the two tabs confusing and decided, on 15 December 2026 under #2563, to put them into one tab
named Promotions.

What does not change: what a promotion checks, four eyes
([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)),
the review of a promotion, the API and `ehosctl`, which use the API and not the pages.

## Decision drivers

- A person sees each build once, with where it is on the path to production and what to do next.
- Nobody sees less than today: each person who opened either tab opens the new one, and each row
  shows what its old tab showed.
- Production's side stays told only to a person who acts there, as #802 decided.
- A link that a person or a mail holds keeps working.
- The address names the tab, as D-230 requires: "A person who reads an address knows the object
  and the tab it opens".
- The review of a promotion stays one page with one address.

## Considered options

1. **One tab, Promotions: one list of builds, each with its step and its action, the latest
   promotions under it, and one sentence for each production environment.**
2. **The two tabs, each with a link to the other row**: a build that runs as a candidate links its
   candidate, and a candidate links its build.
3. **One tab that keeps the two lists one above the other**, builds and then candidates, under one
   label.
4. **Option 1 under the label Promotions, with the id and the address `releases` kept**, so no
   address of Releases moves.

## Decision outcome

Chosen option: **"One tab, Promotions"**, because it is the only option in which one build is one
row, so the person does not match rows between two lists, and its address names its tab.

The rules:

- **Who opens it.** A person who holds `ehos.application.register`, `ehos.application.deploy` or
  `ehos.release.approve` within the application, as Releases let in. `Ehos.Builds.list/3` and
  `Ehos.Promotions.overview/3` already admit the three. A person who only approves sees every row,
  and the link to a review, but no button to deploy, promote or remove: each button stays where the
  person holds its capability, as today.
- **The rows.** A row is a build, by its id. A candidate whose deployment names no build, because a
  person deployed an image by hand, is a row of its own, by its deployment's id; EHOS does not link
  it to a build of the same image. The list holds the newest `Ehos.Builds.list_limit()` builds, and
  also every build that runs as a candidate, however old. A build that runs in a production
  environment, however old, is added only for a reader who acts in that environment. The newest
  first. A row keeps the DOM id `build-<id>` that a link from an environment's page targets.
- **The step of a row.** A build that runs in several ephemeral environments shows one line for each,
  with that environment's step and action:
  - registered, in no ephemeral environment: "Deploy to an ephemeral environment";
  - deploying to an ephemeral environment, the deployment pending or activating: "Remove
    <environment>" for whoever may remove it, and no "Promote";
  - a candidate, active there: its address, "Promote to <environment>" for each production
    environment where the person may deploy, and "Remove <environment>";
  - a promotion asked for: a link to its review, for each production environment where one waits;
  - approved, the deployment in production pending or activating: "Approved, deploying to
    <environment>", with a link to its review;
  - in production: a mark that the environment runs this build.
  Only a reader who acts in a production environment is told the last two steps for it, and a
  production deployment that failed after the approval leaves the row at its step before; its review
  says what occurred.
- **The ref filter** applies to the rows alone. With a ref chosen, only the builds of that ref show,
  so a candidate by hand shows only under "All refs". The sentences about production and the latest
  promotions do not change with the filter, so a waiting promotion stays reachable.
- **The latest promotions** stay under the list, as on Releases, so the review of a past promotion
  is reached from the console.
- **The diagram goes.** In its place, one sentence for each production environment says which
  build or image it runs and which promotion waits for approval, with a link to the page about
  promotion in the documentation. To a reader who does not act there, the sentence says only that
  EHOS shows the state of that environment to a person who can deploy, register or approve there.
- **The addresses.** The list is `/applications/:name/promotions`, the deployment by hand
  `/applications/:name/promotions/deploy`, a review `/applications/:name/promotions/:id`. The router
  declares `deploy` before `:id`. `/builds`, `/builds/deploy`, `/releases` and `/releases/:id` of
  an application redirect there through `EhosWeb.Plugs.EarlierAddresses`, as D-230's earlier
  addresses do, and `?tab=builds` and `/deploy?application=` redirect there in one step, not
  through `/builds`. `/applications/:name/promotions` and `/applications/:name/promotions/:id` were
  earlier addresses of D-230 that redirected to `/releases`; they are pages again, and the same
  page, so D-230's rule that "an earlier address is never used again for another page" holds.
- **The four new earlier addresses answer `302`** for one release of their own, as D-230 requires of
  an earlier address, whatever release the change to `301` of
  [#2527](https://github.com/EmpoweredHouse/eh-os/issues/2527) is in. Neither
  `/applications/:name/promotions` nor `/applications/:name/promotions/:id` ever answers a redirect.
- **Every link inside EHOS** to `/builds` or `/releases` of an application, the mail of a waiting
  promotion included, moves to the new address in the same change, since a navigation inside the
  console does not pass the plug.
- The file of a build's API, `/applications/:name/builds/:id/openapi`, is a download and not a
  page; its address stays, as the API's does.
- `Ehos.Promotions.overview/3` also returns, for each production environment the reader acts in,
  the deployment that runs there, which names its build; for another, nothing. It reads it in the
  pass that reads the 5 steps today, under the same check.

### Consequences

- Good, because one row is one build: the person reads its step and acts without a second tab.
- Good, because an old build that runs as a candidate shows, where Builds left it out once 50 newer
  builds came.
- Good, because the tabs of an application are one fewer.
- Bad, because `/applications/:name/promotions` and `/applications/:name/promotions/:id` answered
  `302` to `/releases` until now. If a browser kept a `301` for one of them, the new `302` back to
  it would loop. Mitigation: every earlier address has answered only `302`, which no browser keeps,
  and the rule above keeps the two out of any `301`.
- Bad, because a rollback to a release before this one, after the four new earlier addresses
  answered `301`, would loop in a browser that kept that `301`: the earlier release sends
  `/promotions` to `/releases`. Mitigation: the four answer `302` for one release of their own, as
  D-230 requires; a rollback across two releases is not covered, and no test can hold it.
- Bad, because a row may show one line for each ephemeral environment its build runs in, and one
  action for each production environment, so a row is not always one button. Mitigation: most
  builds run in one ephemeral environment, and most installations have one production
  environment.
- Bad, because a registered image deployed by hand is two rows: its build, and its candidate.
  Mitigation: the deploy page deploys a build by its id; a deployment by hand of a registered
  image is rare.
- Bad, because the page reads the builds and the promotions again on each move of a deployment of
  the application, where Builds read only where its builds run. Mitigation: both reads are bounded,
  50 builds and 50 promotions, and a move is rare next to a page view.
- Bad, because the API keeps the 5 steps (`way` in `GET /api/v1/applications/:name/promotions`)
  that the console no longer draws. Mitigation: it is a field a client reads, and it stays
  correct; it is not removed without a decision about the API.
- Neutral: the overview page's "Latest builds", the home page, the waiting promotions, an
  environment's page, the deploy page and the link to a build all lead to the new tab.

### Confirmation

- `test/ehos_web/live/promotions_live_test.exs` holds the list:
  - a build and its candidate are one row, and a build in two ephemeral environments has two lines;
  - a candidate by hand has a row, and shows only under "All refs";
  - a build older than the limit that runs as a candidate shows;
  - a deployment that is starting offers "Remove", not "Deploy" or "Promote";
  - an approved promotion whose deployment in production starts shows "Approved, deploying to";
  - a reader who does not act in production sees no mark, no old build added for production, and
    the sentence that EHOS shows its state only to a person who acts there;
  - a person who only approves sees no deploy, promote or remove button;
  - the `?promotion=<id>` address of a review leads to its page under the new address.
- The tests of the tab Builds (`test/ehos_web/live/application_builds_live_test.exs`), the races of
  a removal included, move to the Promotions tab unchanged in what they assert.
- `test/ehos_web/plugs/earlier_addresses_test.exs` holds each new earlier address, with `302` and in
  one step, and that `/applications/:name/promotions` and its `/:id` do not redirect.
- `test/ehos_web/page_addresses_test.exs` holds that each tab's address is a page of its own (D-230),
  and a test that `/applications/:name/promotions/deploy` opens the deploy page.

## Pros and cons of the options

### One tab, Promotions

- Good, because one build is one row, with its step and its next action.
- Good, because the tab answers one question: where is each build, and what is next.
- Bad, because it joins the data of two contexts on one page, and the page reads both.

### The two tabs, each with a link to the other row

- Good, because it changes the least code and no address.
- Bad, because the person still moves between two tabs to follow one build, which is the problem.
- Bad, because the diagram stays, or needs a decision of its own.

### One tab that keeps the two lists one above the other

- Good, because each list stays as it is.
- Bad, because a build that runs as a candidate is still two rows, in two lists.

### Option 1 under the label Promotions, with `releases` kept

- Good, because no address of Releases moves, and no redirect can loop.
- Bad, because the address does not name the tab, which D-230's first driver requires, and the
  application's tabs would hold the only id that is not its label.
- Bad, because the two addresses of Builds move anyway.

## More information

Decided under [#2563](https://github.com/EmpoweredHouse/eh-os/issues/2563), where the user made the
choices of the rules above on 15 December 2026. The red team's report is a comment on that issue.

Amends [D-230](0230-each-page-of-the-console-has-an-address-under-its-object-each-tab-is-a-liveview-of-its-own-and-every-earlier-address-redirects-there.md)
(the tabs of an application and their addresses), and the pages of
[D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md),
[D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)
and [D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md).

Revisit if an installation has many production environments, so that a row's actions do not fit
one row.
