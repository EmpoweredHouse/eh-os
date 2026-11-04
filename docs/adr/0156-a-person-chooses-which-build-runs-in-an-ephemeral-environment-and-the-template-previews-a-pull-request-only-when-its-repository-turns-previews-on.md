---
status: accepted
date: 2026-11-04
decision-makers: [Emil]
consulted: [D-98, D-100, D-105, D-110, D-114, D-121, D-146, "#672", "#1048"]
---

# D-156 · A person chooses which build runs in an ephemeral environment, and the application template previews a pull request only when its repository turns previews on

Amends [D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md) where it says "Step 6's template deploys a candidate on `pull_request`":
that now holds only where the repository turns previews on. D-110 is accepted and is not rewritten.

## Context and problem statement

The application template's pipeline registers a build on every pull request a person opens in the
repository itself, not a fork's or a bot's, and on every push to `main`, but only after its gates pass: `check`, then `image`, then `publish`
([D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
It then deploys each pull request's build to an ephemeral environment of its own,
`<application>-pr-<n>`, made on the first push and extended by eight hours on each later one
(the `preview` job, under
[D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)
and [D-121](0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)).
`preview-remove` removes it when a person closes the pull request without a merge. A merged pull
request's preview is not removed and expires by itself, as decided under
[#672](https://github.com/EmpoweredHouse/eh-os/issues/672): the closing run is on the base branch's
ref, for which EHOS gives no credential that reaches the preview.

[D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)
counts ephemeral environments: by default 3 per application and 6 per installation
(`Ehos.Environments.Ephemeral`, the chart's `EHOS_EPHEMERAL`). On 4 November 2026 the user reported
what the two together do in use:

- **The slots fill up with previews nobody asked for.** Every pull request takes one, whether or not
  anyone means to try it. Three pull requests merged in a day hold all three for up to eight hours.
- **A full count fails the pull request's CI.** `ehosctl env create` is refused
  `too_many_for_application`, the `preview` job fails, and the pull request shows a failed check for
  a reason that has nothing to do with its code.
- **A slot is expensive to fill.** Each new environment needs its application's roles bound and the
  people agreement given again by hand
  ([#1048](https://github.com/EmpoweredHouse/eh-os/issues/1048)). An environment per pull request
  pays that again for every pull request.

The console already has most of what a person needs to do it by hand. The application's Builds tab
lists the registered builds by ref, names each pull request's build by the number and title its
run stated, and leads to the deploy page for one (`EhosWeb.DeployLive`). The
environment's own page removes and extends an ephemeral environment. A promotion takes a candidate
to production ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).
What it lacks is the step between them: the deploy page offers only an ephemeral environment that
already exists, the refusal at the count names the number and nothing else, and removing an
environment is found only on its own page.

## Decision drivers

1. **An environment runs what a person chose to try.** A slot is scarce and costs work to set up;
   it should hold a build someone decided to test, not every pull request.
2. **A pull request's checks say whether its code is good**, never whether the installation has
   room.
3. **The path stays build → ephemeral environment → promotion to production** (D-105, D-146), and
   every surface offers it: the console, the API and `ehosctl`.
4. **What D-110 and D-121 built keeps working**, for a team that wants a preview per pull request.
   Its code stays in one place, tested, and reaches projects with the application template, not by copying.
5. **The count says what holds it, to whoever may know.** A person stopped by the application's
   limit sees which of its environments count and can free one in the same place. Nobody learns
   through a refusal what they could not read otherwise, a count included.

## Considered options

1. **As today**: every pull request is previewed; the count fails CI.
2. **Keep automatic previews, make them cheaper**: the `preview` job warns instead of failing at the
   count, and installations raise `perApplication`.
3. **EHOS frees a slot by itself**: at the count, the oldest pull request's preview is removed to
   make room for the new one.
4. **A person deploys; previews leave the application template**: CI registers builds only, and a guide holds the
   two jobs for a team that wants them back.
5. **A person deploys; previews stay in the application template, off unless the repository turns them on**: CI
   registers builds; the `preview` and `preview-remove` jobs run only when the repository variable
   `EHOS_PREVIEWS` is `true`.

## Decision outcome

Chosen option: **5, a person deploys, and previews stay in the application template, off unless the repository
turns them on**. It is the only option that meets drivers 1 and 4 together: slots hold what someone
chose, and the per-pull-request flow stays tested code a team turns on with one variable.

### What the pipeline does

- **On every pull request a person opens in the repository itself, and every push to `main`**, `check`, `image` and `publish` run as they do,
  and `publish` registers the build. A build exists in EHOS only when its gates passed.
- **`preview` and `preview-remove` run only when `vars.EHOS_PREVIEWS == 'true'`**, beside their
  conditions today. They are otherwise unchanged, and so are D-110's trust and D-121's credential.
  The variable turns off the application template's jobs, not what EHOS's trust lets a pull
  request's run reach: a run that changes its workflow still gets D-121's credential, and the count
  holds either way.
- **A preview at the count does not fail.** With previews on, a refusal of `too_many_for_application`
  or `too_many_ephemeral` writes a warning and a comment on the pull request that says so and points
  to the console; the job passes. Neither repeats what the refusal carries: they are a fixed
  sentence.
- **Saying how to name an installation moves to `publish`**, which today is skipped without
  `EHOSCTL_URL` while `preview` explains why. With previews off, `publish` must say it.
- **The generated `DEVELOPMENT.md`** says that a build is deployed from the console or with
  `ehosctl deploy --build`, and, in "Previews of pull requests", how to turn previews on and what
  they cost: a slot per open pull request, a merged one's held until it expires (#672), and the
  role bindings and people agreement given again in each (#1048).

### What a person does in the console

- **Chooses a build.** The Builds tab, which names a pull request's build by the number and title
  its run stated (D-146), also shows in which of the application's ephemeral environments each
  build is running. The title shows as the run stated it, apart from what GitHub's token named, as
  everywhere a build is listed.
- **Deploys it to an ephemeral environment of the application, or to a new one.** The deploy page
  for a build offers the application's ephemeral environments the person may deploy to, as it does,
  and making a new one first from an environment template there, with that environment template's
  defaults. Making the environment and deploying stay two decisions, each with its own checks and
  audit record, through the API's two existing calls; when the deployment is refused, the new
  environment stays and the page says so. Deploying another build to an environment that runs one
  replaces it, as any deployment does: the environment, its role bindings and its people, sign-in
  and mail agreements stay, and a waiting promotion of the replaced candidate is withdrawn
  ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)); the page says so before the person confirms.
- **An environment named `<application>-pr-<n>` may be a pull request's.** EHOS does not know
  whether a repository turned previews on, and D-121's credential reaches that name either way. So
  for every environment of that name, and before a person makes one, the deploy page says that the
  pull request's run may deploy over it, withdrawing a waiting promotion there, and that its close
  may remove it.
- **At the count, sees what holds it, as far as they may read it.** The page says the limit, and
  lists the environments that count that the person may read, at most 20 and how many more of
  those; an environment the person may not read is in neither:
  - each environment's name and expiry. A person may read an environment as the Environments list
    lets them today, by holding one of the platform's capabilities anywhere
    ([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)), so another application's names and expiries show as they show there;
  - the build it runs, with its pull request or ref, only where the person may read the builds of
    that deployment's application, which for an environment of no application is the build's own;
  - Remove only where the person may remove it.

  At the installation's count most environments are another application's, or of no application
  ([D-133](0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md)), so the page also says who can free one: a person
  who may remove them, such as one holding the platform operator role.
- **Removes one** there and from the Environments list, by typing its name, as the environment's
  page does today. Who may remove is unchanged (D-98, D-100).

A pipeline's credential learns nothing new. A credential exchanged for a pull request (D-121) gets
the limit and, if it counts, the one environment it reaches. Any other pipeline's credential, from a
push or a dispatched run (D-110), gets the limit alone. The audit record of a refusal keeps the
limit, the ids of the at most 20 environments listed and how many more, never a name, a ref or a
title ([D-39](0039-audit-record-of-platform-decisions.md)). EHOS lists the
environments after it decides the refusal, outside the lock that orders every ephemeral
environment's creation, so the list may differ a little from what was counted. It decides once for
each application whether the person may read its builds, and reads the listed environments' builds
in one query.

The API gives the same: the refusal's `details` carry the environments that count, filtered as the
console lists them, and `ehosctl` prints them and offers making the environment with the deployment
(`AGENTS.md`: what the console gives a person, `ehosctl` gives too).

### Consequences

- Good, because a slot holds a build someone chose to try, so three are enough for a team that
  tries a few changes at a time.
- Good, because a pull request's checks no longer fail for want of room, with previews on or off.
- Good, because a team that reuses one environment for several builds keeps its role bindings and
  people agreement, which softens #1048 without solving it.
- Good, because the preview jobs stay in the application template, under its tests, and every project that runs
  the installer again gets their fixes, previews on or off.
- Bad, because trying a pull request now takes a person's step in the console. Mitigation: the
  deploy page makes the environment first, on the same page, and a team that wants every pull request
  previewed sets one variable.
- Bad, because a project that runs the installer again loses its previews until it sets
  `EHOS_PREVIEWS`. Mitigation: the `ehos_app` changelog says so, and the generated `DEVELOPMENT.md`
  says how to turn them on.
- Bad, because a generated `ci.yml` keeps about 240 lines, 210 without comments, that most
  projects do not run.
- Bad, because a build deployed over a candidate withdraws that candidate's waiting promotion, and
  a pull request's run may do so in `<application>-pr-<n>`. Mitigation: the deploy page says so
  before the person confirms, and for every environment of that name.
- Bad, because a pull request from a fork or a bot registers no build, so nobody can choose it.
  The pipeline pushes no image for it either. Mitigation: none here; a person who builds and pushes
  its image and bundle may register the build by hand (`ehosctl builds register`), as today.
- Bad, because at the installation's count a person may see a number and nothing they can free.
  Mitigation: the page says who can.
- Neutral: with previews on, a merged pull request's preview still waits for its expiry (#672).

### Confirmation

- **In ehos-tools**, the application template's tests fail when `preview` or `preview-remove` runs without
  `vars.EHOS_PREVIEWS == 'true'`, and when the `preview` job can fail on a refusal at the count.
- **In eh-os**, tests of `Ehos.Environments` hold that a refusal at the count names, to a person,
  the environments they may read, with builds only where they may read the application's builds;
  that a person who deploys only application B sees no build or title of application A's at the
  installation's count; that a pull request's credential refused at the count gets the limit and at
  most its own environment, and a push's credential the limit alone; that the list holds at most 20
  and how many more; and that the refusal's audit record holds no name, ref or title. Tests of
  `EhosWeb.DeployLive` hold that a build is deployed to a new environment made first on the page,
  that the page warns before it replaces a candidate with a waiting promotion and for an
  environment named `<application>-pr-<n>`, and that at the count it lists the environments with
  Remove only where it applies and, at the installation's count, says who can free one. P-4's tests keep the
  console's refusal and the API's the same.
- **`docs/ehosctl.md`** names the `ehosctl` command for each route, which its test holds to the
  router.

## Pros and cons of the options

### 1. As today

- Good, because every pull request is ready to try without a step.
- Bad, because slots fill with previews nobody asked for, and a full count fails CI.
- Bad, because each pull request pays #1048's setup again.

### 2. Keep automatic previews, make them cheaper

- Good, because CI stops failing, and a team keeps its previews.
- Bad, because the slots still fill: most pull requests that want a preview get none, and which do is
  the order they were pushed in.
- Bad, because raising the count costs memory an installation may not have: an ephemeral
  environment's quota is 1 Gi requested and 2 Gi limit by default, and an installation needs 6 GB in
  all ([D-142](0142-an-installation-needs-6-gb-of-memory-as-well-as-two-cpus-install-warns-below-either-and-a-chart-test-holds-ehos-s-requests-to-half-of-both.md)).

### 3. EHOS frees a slot by itself

- Good, because a new pull request always gets a preview.
- Bad, because it removes an environment someone may be trying, with its data, role bindings and
  agreement (D-100), without asking them.
- Bad, because "oldest" is a guess at what nobody needs, and a wrong guess costs #1048's setup again.

### 4. A person deploys; previews leave the application template

- Good, because the application template is shorter, and has no code most projects do not run.
- Bad, because the jobs then live as a long YAML fragment in a guide that no test runs. It drifts
  from the pinned `ehosctl`, the actions' commits and D-121's credential, and breaks the first time a
  team pastes it.

### 5. A person deploys; previews stay in the application template, off unless turned on

- Good, because slots hold what a person chose, and CI never fails at the count.
- Good, because the per-pull-request flow stays tested and ships with the application template.
- Bad, because the application template carries jobs most projects do not run, and a person's step is needed to
  try a pull request.

## More information

Decided in conversation with the user on 4 November 2026; the plan that builds it is
[choosing-what-runs-in-an-ephemeral-environment.md](../plans/choosing-what-runs-in-an-ephemeral-environment.md),
and its steps are [#1166](https://github.com/EmpoweredHouse/eh-os/issues/1166),
[#1167](https://github.com/EmpoweredHouse/eh-os/issues/1167) and
[#1168](https://github.com/EmpoweredHouse/eh-os/issues/1168). The application template's part is ehos-tools', built there under this record; it changes no
decision of ehos-tools' own ([T-18](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0018-in-a-github-actions-job-ehosctl-talks-to-the-installation-ehosctl-url-names-and-exchanges-the-job-s-token-for-each-credential-keeping-nothing.md)
still says how `ehosctl` acts in a job).

D-110's "Step 6's template deploys a candidate on `pull_request`" now holds only where the
repository turns previews on. Nothing it decided about the trust, the exchange, the credential or
four eyes changes.

Revisit when:

- an installation's count is large enough that every open pull request fits, which would make
  previews on by default cheap again;
- #1048 is solved, so a new environment costs no setup;
- EHOS learns a pull request's state from GitHub, so a merged one's preview could be removed at once.
