---
status: accepted
date: 2026-11-04
decision-makers: [Emil]
consulted: [D-98, D-100, D-105, D-110, D-114, D-121, D-146, "#672", "#1048"]
---

# D-156 · A person chooses which build runs in an ephemeral environment, and the template previews a pull request only when its repository turns previews on

## Context and problem statement

The application template's pipeline registers a build on every pull request of the repository and
on every push to `main`, but only after its gates pass: `check`, then `image`, then `publish`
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
lists the registered builds by ref and leads to the deploy page for one (`EhosWeb.DeployLive`). The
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
   Its code stays in one place, tested, and reaches projects with the template, not by copying.
5. **The count says what holds it.** A person stopped by the limit sees which environments count
   and can free one in the same place.

## Considered options

1. **As today**: every pull request is previewed; the count fails CI.
2. **Keep automatic previews, make them cheaper**: the `preview` job warns instead of failing at the
   count, and installations raise `perApplication`.
3. **EHOS frees a slot by itself**: at the count, the oldest pull request's preview is removed to
   make room for the new one.
4. **A person deploys; previews leave the template**: CI registers builds only, and a guide holds the
   two jobs for a team that wants them back.
5. **A person deploys; previews stay in the template, off unless the repository turns them on**: CI
   registers builds; the `preview` and `preview-remove` jobs run only when the repository variable
   `EHOS_PREVIEWS` is `true`.

## Decision outcome

Chosen option: **5, a person deploys, and previews stay in the template, off unless the repository
turns them on**. It is the only option that meets drivers 1 and 4 together: slots hold what someone
chose, and the per-pull-request flow stays tested code a team turns on with one variable.

### What the pipeline does

- **On every pull request and every push to `main`**, `check`, `image` and `publish` run as they do,
  and `publish` registers the build. A build exists in EHOS only when its gates passed.
- **`preview` and `preview-remove` run only when `vars.EHOS_PREVIEWS == 'true'`**, beside their
  conditions today. They are otherwise unchanged, and so are D-110's trust and D-121's credential.
- **A preview at the count does not fail.** With previews on, a refusal of `too_many_for_application`
  or `too_many_ephemeral` writes a warning and a comment on the pull request that says so and points
  to the console; the job passes.
- **Saying how to name an installation moves to `publish`**, which today is skipped without
  `EHOSCTL_URL` while `preview` explains why. With previews off, `publish` must say it.
- **The generated `DEVELOPMENT.md`** says that a build is deployed from the console or with
  `ehosctl deploy --build`, and, in "Previews of pull requests", how to turn previews on and what
  they cost: a slot per open pull request, a merged one's held until it expires (#672), and the
  roles and agreement given again in each (#1048).

### What a person does in the console

- **Chooses a build.** The Builds tab names a pull request's build by its number and title, which
  the run stated (D-146), and shows in which of the application's ephemeral environments each build
  is running.
- **Deploys it to an ephemeral environment of the application, or to a new one.** The deploy page
  for a build offers the application's ephemeral environments the person may deploy to, as it does,
  and making a new one from an environment template there, with the template's defaults, in the
  same step. Deploying another build to an environment that runs one replaces it, as any deployment
  does: the environment, its role bindings and its agreement stay.
- **At the count, sees what holds it.** The page says the limit, and lists the application's
  ephemeral environments that count: each name, the build it runs with its pull request or ref,
  and when it expires, each with its Remove. For the installation's count it says the number, and
  names only the environments the person may read
  ([#654](https://github.com/EmpoweredHouse/eh-os/issues/654) keeps another application's apart).
- **Removes one** there and from the Environments list, by typing its name, as the environment's
  page does today. Who may remove is unchanged (D-98, D-100).

The API gives the same: the refusal's `details` carry the environments that count, as the console
lists them, and `ehosctl` prints them and offers making the environment with the deployment
(`AGENTS.md`: what the console gives a person, `ehosctl` gives too).

### Consequences

- Good, because a slot holds a build someone chose to try, so three are enough for a team that
  tries a few changes at a time.
- Good, because a pull request's checks no longer fail for want of room, with previews on or off.
- Good, because a team that reuses one environment for several builds keeps its role bindings and
  agreement, which softens #1048 without solving it.
- Good, because the preview jobs stay in the template, under its tests, and every project that runs
  the installer again gets their fixes, previews on or off.
- Bad, because trying a pull request now takes a person's step in the console. Mitigation: the
  deploy page makes the environment in the same step, and a team that wants every pull request
  previewed sets one variable.
- Bad, because a project that runs the installer again loses its previews until it sets
  `EHOS_PREVIEWS`. Mitigation: the `ehos_app` changelog says so, and the generated `DEVELOPMENT.md`
  says how to turn them on.
- Bad, because a generated `ci.yml` keeps about 150 lines most projects do not run.
- Neutral: with previews on, a merged pull request's preview still waits for its expiry (#672).

### Confirmation

- **In ehos-tools**, the template's tests fail when `preview` or `preview-remove` runs without
  `vars.EHOS_PREVIEWS == 'true'`, and when the `preview` job can fail on a refusal at the count.
- **In eh-os**, a test of `Ehos.Environments` holds that a refusal at the application's count names
  the environments that count, and at the installation's only those the caller may read; a test of
  `EhosWeb.DeployLive` holds that a build is deployed to a new environment made in the same step,
  and that at the count the page lists the environments with their Remove. P-4's tests keep the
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

### 4. A person deploys; previews leave the template

- Good, because the template is shorter, and has no code most projects do not run.
- Bad, because the jobs then live as a long YAML fragment in a guide that no test runs. It drifts
  from the pinned `ehosctl`, the actions' commits and D-121's credential, and breaks the first time a
  team pastes it.

### 5. A person deploys; previews stay in the template, off unless turned on

- Good, because slots hold what a person chose, and CI never fails at the count.
- Good, because the per-pull-request flow stays tested and ships with the template.
- Bad, because the template carries jobs most projects do not run, and a person's step is needed to
  try a pull request.

## More information

Decided in conversation with the user on 4 November 2026; the plan that builds it is
[choosing-what-runs-in-an-ephemeral-environment.md](../plans/choosing-what-runs-in-an-ephemeral-environment.md),
and its steps are [#1166](https://github.com/EmpoweredHouse/eh-os/issues/1166),
[#1167](https://github.com/EmpoweredHouse/eh-os/issues/1167) and
[#1168](https://github.com/EmpoweredHouse/eh-os/issues/1168). The template's part is ehos-tools', built there under this record; it changes no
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
