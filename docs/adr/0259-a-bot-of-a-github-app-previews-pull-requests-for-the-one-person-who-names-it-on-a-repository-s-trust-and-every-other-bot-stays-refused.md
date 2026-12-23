---
status: proposed
date: 2026-12-22
decision-makers: []
consulted: [D-07, D-37, D-39, D-47, D-52, D-74, D-105, D-110, D-121, D-128, D-135, D-146, D-156, D-222, D-237, FM-17, FM-23]
---

# D-259 · A bot of a GitHub App previews pull requests for the one person who names it on a repository's trust, and every other bot stays refused

*Proposed, not accepted. One of the two questions under
[What the decision-maker is asked](#what-the-decision-maker-is-asked) waits for an answer.
The other got a new point after its answer, which nobody has confirmed. Nothing here was built or tried.
If accepted, it amends
[D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
where it says that a bot's run is refused, that its pull request gets no environment, that a refusal gives
no detail and that each refused exchange is a row, and
[D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md),
where it says that a bot's pull request registers no build.
[D-222](0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)
stands: a person still links only their own account, by signing in with GitHub.*

## In short

An AI agent works on GitHub as a bot and opens pull requests. EHOS gives a pull request a preview
only when it knows the person who started the run. Nobody can link a bot to a person, so nobody can
try what the bot made. After this decision, an administrator of an application can name one bot, for
one repository and the bot's own branches. The administrator chooses what the bot may do: only
make builds, or also deploy previews. The bot acts with the rights of that administrator, who answers
for it. The bot never reaches production, and a person still approves each promotion. EHOS refuses
every other bot. The administrator can remove it at any time.

## Context and problem statement

EH-Envoy's agent, Hermes, writes code and opens pull requests as the bot of a GitHub App that the
company owns, `<name>[bot]`. The company wants a person to try such a change in a preview, as they
try a colleague's. Today they cannot, for two reasons, one in each repository:

- **EHOS knows nobody to act for.** The exchange does not refuse a bot by its name. It refuses an account
  that is linked to no person (`actor_unknown`, `lib/ehos/deployment_identities/exchange.ex`). Since D-222
  an account is linked only by signing in with GitHub, and the bot of a GitHub App has no sign-in. D-110
  let a person claim an account from a refused run, though never a bot's. That way is gone.
- **The application template skips every bot.** `ci.yml` in ehos-tools
  ([`ci.yml.eex`](https://github.com/EmpoweredHouse/ehos-tools/blob/8294f83c27c618497471f6a672b99d2c4d80c3f4/packages/ehos_app/priv/templates/ehos_app.install/ci.yml.eex))
  has `!endsWith(github.actor, '[bot]')` on the push of the image, and on the jobs `publish`,
  `preview` and `preview-remove`. So a bot's pull request has no build either, and D-156 lists that
  as a cost with no mitigation.

What a run may do once EHOS admits it is already narrow. A run of `refs/pull/<n>/merge` reaches the
one environment `<application>-pr-<n>`
([D-121](0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)),
registers builds of its own repository's images
([D-237](0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)),
and never reaches production, a promotion, a secret's value or a role binding. The open question is
only on whose behalf a bot's run acts, and who decides that.

## Decision drivers

1. **A person answers for each deployment.** The record names them, and what they lose, the bot loses
   at the next call.
2. **A bot is let in one at a time**, for one repository and one application, by someone who may
   already decide which code deploys that application.
3. **No more reach than a pull request of that person has**, and less where it costs nothing.
4. **Four eyes keeps working, and what it does not see is said**
   ([D-128](0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
5. **A check that nobody taught about bots refuses**, never allows (D-110's driver 5).
6. **The bot acts under its own name on GitHub**, with no password, token or seat of a person.
7. **Little to build.** EHOS already has the exchange, the narrow credential and the record.

## Considered options

1. **A trust names one bot, which acts for the person who named it.**
2. **A bot is linked to a person for the whole installation**, claimed from a refused run, as D-110
   linked people's accounts before D-222.
3. **A bot is linked to an agent of a person** ([D-37](0037-principals-share-one-key.md),
   [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), which is bound a role on
   the application.
4. **EHOS does not change: a person puts a label on the pull request**, so the run is theirs.
5. **EHOS does not change: the agent uses an ordinary GitHub account**, linked to one person.
6. **Every bot is let in.**

## Decision outcome

Proposed option: **"1. A trust names one bot, which acts for the person who named it"**. It is the
smallest change that gives each run a person. It reaches one application where option 2 reaches all
of the person's, and it leaves four eyes as it is, which option 3 does not. The permission is given in
one place, in EHOS, by the person who answers for it.

### Naming a bot

- **Who may.** Someone who holds what setting a trust needs, `ehos.role_binding.manage` and
  `ehos.application.deploy` on the application: in practice its administrator. To name a bot is to
  decide who acts for whom, as a trust is (D-110, "Who sets it"). Everybody who can tell the bot what
  to do then gets builds of the application, and previews if the bot may make them, also a person who
  may deploy nothing in EHOS.
- **For whom.** For themselves only. Nobody names a bot on another person's behalf, as nobody links
  another person's account (D-222).
- **How much.** One bot in force on each trust. A trust is one repository for one application, so
  another application or repository needs the bot named there too.
- **What it may do.** The person chooses one of two, and EHOS holds the bot to it at each call:
  - **builds only**, which the page has selected at first. The bot's run registers a build and reaches
    no environment. A person who may deploy the application deploys that build, or does not. A person's own
    run on the bot's branch is not held to this, below;
  - **builds and previews.** The run also makes, extends and removes the preview of its pull request,
    and deploys there. The permission is given once, for every later push.
- **On which branches.** One pattern, such as `hermes/*`, written as a trust's refs are: `*` stands for
  one whole segment, and a name comes before it. So `hermes/fix-12` matches, and `hermes/fix/12` does not.
  `*` alone is refused.
- **What is given.** The bot's login, `<name>[bot]`, and its numeric id, which
  `gh api 'users/<name>[bot]' --jq .id` prints. EHOS makes no call to GitHub for it, as for a
  repository's ids. A login that does not end in `[bot]` is refused, and so are GitHub's own
  `dependabot[bot]` and `github-actions[bot]`, by their ids.
- **Where.** On the trust, in the console, by a person signed in within the last 10 minutes, whom
  EHOS then mails, as for a linked account (D-222). `ehosctl` finds the id and opens that page, and
  lists and removes the bot by itself. An entry is never edited, as a trust is not: to give the bot
  more or less, a person removes it and names it again. So each permission has a row that says who gave
  it.

### What a bot's run may do

The exchange looks for the bot only when the login that GitHub signed ends in `[bot]`, which no
person's login can, since it holds
[letters, digits and dashes only](https://docs.github.com/en/enterprise-cloud@latest/admin/managing-iam/iam-configuration-reference/username-considerations-for-external-authentication).
Then all of these must hold, or the run is refused:

- the trust names a bot that is not removed, and both its id and its login are the ones GitHub
  signed. So a wrong id lets in no person, and a renamed GitHub App is named again;
- the event is `pull_request` and the ref is `refs/pull/<n>/merge`. A bot's `push` and `workflow_dispatch`
  are refused. So its credential never names more than one preview (D-121). When a bot merges, `main`'s
  run registers no build, and its job passes with a warning, as today;
- the pull request's branch, which GitHub signs as `head_ref`, matches the bot's pattern. EHOS does not
  read that claim today. A bot's token without it is refused, and nobody else's is asked for it;
- the person who named it is not disabled and still holds `ehos.application.deploy` on the
  application, as for any run. The right to name a bot is not asked again, as a trust outlives its
  setter's right to set it.

**The bot deploys only for a pull request from its own branches.** The branch is asked because GitHub's
token says who started the run, not who opened the pull request (D-110). Without it, a bot that pushes to
a colleague's pull request, or reopens it, would deploy over their candidate, which withdraws a promotion
that waits for it ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). Now that run gets nothing from EHOS. A fork can hold a branch of that name
too, but its runs get no token while the repository sends none to forks, which D-110 already asks.

**A branch's name does not say who wrote what is on it.** Two things follow:

- A person who pushes to the bot's branch, selects "Update branch" there, or opens or reopens its pull
  request, starts a run of their own, with their own rights. Where `EHOS_PREVIEWS` is on, that run deploys
  the bot's code to the preview, **also when the bot may only make builds**. It is one click, on a page
  that says nothing of EHOS.
- A colleague who may push to the repository, and may deploy nothing, can put a commit on the bot's branch,
  or give their own branch such a name. The bot's next push there then deploys it, for the person who named
  the bot. A ruleset that lets only the bot push to its branches closes this, and the push of the
  first point with it (step 4 [below](#the-application-template)). EHOS cannot see whether there is one.

One gap stays. A preview is known by its name, `<application>-pr-<n>`, so where two repositories trust one
application, their pull requests with one number share it (D-121,
[#660](https://github.com/EmpoweredHouse/eh-os/issues/660)). There the bot's pull request 12 could deploy
over a colleague's pull request 12 of the other repository. The page warns of it when somebody names a bot
that may deploy on such an application, and when a second trust is set beside such a bot. In any application
the same holds for a preview that a person made by hand under that name.

Each credential of a bot keeps which entry it was issued under, and ends with that entry. To name the
same bot again does not bring an older credential back.

A credential of a bot that may only make builds reaches no environment. It carries an empty name, as D-121's does for a ref with no number, and never a missing one, which would reach every preview of
the application. `Ehos.Authority` refuses each environment that exists, and the check of the name
(`EnvironmentLifecycle.named_for/3`) refuses to make one. With it the bot can register a
build, and each route of an environment or a deployment gives the refusal a code of its own. For a bot
that may also deploy, the credential, its 10 minutes, its routes and its two capabilities are those of any
pull request. **Production, promotions and role bindings stay out of reach, and so does a secret's value
through EHOS's API**, by the plug and by `Ehos.Authority`, as for each pipeline. The code that runs in the
preview does get the preview's own secrets.

The first deployment in a new preview needs `ehos.application.register`
([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)), so the person must hold that too,
which an application's administrator does. With that right the bot's `ehos.yaml` can also put
another authority in force in the preview, a new outside host among it, and no person approves it
there. It is so for a person's own pull request too.

**A refusal of a bot says why**, since a bot cannot link its account, which is all that the message of
today advises. There are four messages, each with what to do: nobody named this bot, and who can; the
event is not a pull request's; the branch is outside the bot's; or the person who named it may no longer
deploy the application. None names a person: the first names the right that is needed. Only the bot that
the trust names reads which branches it may use. The log of a public repository is public, so a refusal
tells no more. The trust's own checks come first and answer as today. So when the bot merges, a trust that
accepts only pull requests refuses `main`'s run with no reason. The page refuses to name a bot on a trust
that does not accept `refs/pull/*/merge`. A person's refusal says what it says today.

### Undoing it

| Who | What they do | What follows |
| --- | --- | --- |
| The person who named the bot, or anyone who may set the trust | Remove the bot from the trust | The next exchange and the next call of a credential already issued are refused |
| Anyone who may set the trust | Remove the trust | The same, for people's runs too |
| A people manager | Disable the person | The same, on every trust where they named a bot |
| Anyone who removes the person's right to deploy the application | Remove the role binding | The same, on that application |
| An owner of the GitHub organization | Suspend or uninstall the GitHub App | The bot can push nothing more |

None of these removes a preview that runs. A person removes it, or it expires: the template's 8 hours
after its last push. A person who leaves the company takes the bot's access with them. Someone else then
removes the entry and names the bot again. If the first person is enabled again before that, the bot's
access returns with theirs, as it does for their own runs.

### What the record shows, and who answers

- **Naming and removing** are rows in the application's scope, allowed or refused: who, which bot,
  which trust, which branches, and builds only or previews too.
- **Each exchange that EHOS accepts** is already a row with the login and id that GitHub signed, the pull
  request's ref, the commit and the run. For a bot it also names the person it acted for. It holds the
  branch, read with a limit as the ref is. A bot's refused runs have the bound that an unlinked account's
  have today: in 10 minutes at most one row for each reason, repository and bot, and the rest counted.
- **Each deployment, preview and build that the bot's run made** has that person as its deployer, creator
  or registrant, as a pipeline's has today, and also keeps the bot. The console says "by `<name>[bot]`,
  for Anna", never "by Anna" alone. The review of a promotion says it too, before a person approves.
- **The person who named the bot answers for all of it.** EHOS does not know who told the bot what to
  do. That stays in EH-Envoy and on the pull request.

### Four eyes on a promotion

A bot cannot ask for a promotion or approve one. People do both, as today.

- **Where four eyes is on**, the person who named the bot cannot approve a candidate that the bot
  deployed, since EHOS counts them as its deployer. So a process owner who has to approve the bot's
  work must not be the one who names it.
- **Where the bot may only make builds**, the person who deploys one is the
  deployer and cannot approve. The person who named the bot then can, unless they asked for the
  promotion. The build still names both them and the bot.
- **What it does not see.** A process owner who told the bot what to write, and did not name it, may
  approve the result. D-110 has the same limit for a pull request that someone else merged or
  reopened. The review of a promotion names the bot when its own run registered the build.
  After a merge, or a person's push to the bot's branch, the build is that person's and names no bot: only
  the authors of the commits show it. The review of the code stays with the repository's branch protection.
- **Where four eyes is off**, which is the default, nothing changes: one person may ask and approve.

### The application template

- **One repository variable, `EHOS_BOT`**, holds one login, such as `acme-hermes[bot]`. Each condition
  that skips a bot becomes "not a bot, or this one". When the variable is empty, every bot is skipped,
  as today.
- **The variable is not the guard.** It decides whether the jobs run. EHOS decides what they reach.
- **`EHOS_PREVIEWS` is for people's runs**, as today. For the named bot, the jobs `preview` and
  `preview-remove` run whatever it says, and EHOS answers. So a repository can preview the bot's changes
  and no colleague's.
- **A bot that may only make builds does not fail its pull request.** The `preview` job knows EHOS's
  answer by its code and passes. The comment on the pull request says how a person deploys the build, as
  it does today when there is no room for a preview.
- **A bot's run that EHOS refuses does not fail it either.** `publish` registers no build and passes
  with a warning that holds EHOS's message, as a push to `main` does today. `preview` then does not run,
  since it has no build. `preview-remove` passes with the same warning, and the preview expires by itself.
  Otherwise the bot's push to a colleague's pull request, or its close, would turn it red.
- **Where `EHOS_BOT` is set, `preview-remove` runs for a person's close too**, whatever `EHOS_PREVIEWS`
  says and whoever opened the pull request, with that person's rights. Where there is no preview it does
  nothing, as today. Otherwise the code that a person rejected would run until the preview expires. If EHOS
  refuses that person, the job passes with the warning. A merge removes nothing, as today.
- **A build that a person deploys gets more than one a pipeline deploys.** It reads the company's
  people directory if its `ehos.yaml` asks and the environment template holds a standing people
  agreement, which a pipeline's deployment never does
  ([D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md),
  rule 6). So "builds only" is safer only if that person reads the change first.
- **A repository that wants a person before each deployment leaves `EHOS_PREVIEWS` off.** With it on,
  "builds only" stops the bot's runs and not a person's on the same branch.

**What an existing application does**, in this order. An application that wants no bot does nothing.

1. The installation runs the release of EHOS that has this.
2. A developer runs the installer again and takes the new `ci.yml`.
3. An administrator of the repository sets `EHOS_BOT`.
4. Whoever runs the agent has it make its branches under one name with one segment after it, such as
   `hermes/fix-12`. The repository's administrator protects that name with a ruleset that lets only the
   GitHub App create and update such branches.
5. The owner of the GitHub App checks that it has no permission for workflows, variables, secrets or
   administration, and none to write for Actions. EHOS cannot see this, and nothing warns when it is
   missed, so it comes before the bot is let in. With the permission for workflows, the bot could change
   the gates and give any job a token for EHOS. With the one to write for Actions, it could run a
   colleague's old run again, and EHOS would see only the colleague.
6. An administrator of the application names the bot on the trust, which must accept
   `refs/pull/*/merge`, with that name and with what the bot may do.

### Consequences

- Good, because a person can try a bot's change where they try a colleague's, and the bot keeps its
  own name on GitHub (driver 6).
- Good, because every row still has a person, and everything that ends a person's reach ends the bot's
  (driver 1). `deployed_by_id` stays a person's, so four eyes needs no new comparison.
- Good, because a bot reaches less than the person: one application, its own branches, one preview each,
  or no environment at all (driver 3).
- Good, because one act of one person says whether the bot deploys, and the record keeps it (driver 2).
  No variable of the repository gives the bot that permission or takes it away.
- Bad, because people whom the environment template binds sign in to the preview, and what they see
  and type there reaches that code (D-161). Mitigation: production refuses their credential for it.
- Bad, because **code that no person read runs in the installation**. A text that the agent reads, such
  as an issue, can steer what it writes. In a preview that code gets the preview's secrets, and its
  `ehos.yaml` can name a host outside
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  so it can send them there. Mitigation: a preview never gets production's secrets
  ([FM-23](../TESTING.md)), the environment template holds only what the company can lose, and "builds
  only" puts a person before each deployment, though with `EHOS_PREVIEWS` on that person may only have
  updated the branch.
- Bad, because whoever holds the private key of the GitHub App, or a token made with it, deploys
  previews as that person. A token lasts an hour, and in EH-Envoy it lies where the repository's code
  and its dependencies run. Mitigation: the reach above, a row for each exchange, and one removal ends it.
- Bad, because one person answers for what others told the bot to do, and EHOS cannot name them.
  Mitigation: EH-Envoy and the pull request keep who asked. The gap itself is
  [G-3](../ADR.md#g-3)'s.
- Bad, because a bot that helps on a colleague's pull request gets no build or preview there. The preview
  stays at the older commit until a person pushes. Mitigation: the bot opens a pull request of its own.
  The reverse is so where `EHOS_PREVIEWS` is off: a person's push to the bot's branch makes a build and
  leaves the preview at the bot's last commit, until the bot pushes or a person deploys that build.
- Bad, because where two repositories trust one application, the bot can deploy over the preview of a
  colleague's pull request with the same number (#660). Mitigation: the warning when the bot is named;
  most applications have one repository.
- Bad, because a bot's runs share the repository's limit of 60 exchanges in a minute with people's.
- Bad, because a busy bot can take all 3 of the application's previews, and 6 fill the installation.
  Mitigation: a full count does not fail the pull request's checks (D-156), and a person can remove a
  preview.
- Bad, because EHOS cannot tell the company's own GitHub App from one that a vendor runs for many
  companies, whose bot has one id everywhere. Mitigation: the bot acts only in the trusted repository,
  and the page asks who holds the app's key.
- Bad, because the application's administrator, the repository's administrator and the app's owner
  each have a step or two, and most say nothing when they are missed. A bot that nobody named, or that
  uses another branch, gets a warning in the run. With `EHOS_BOT` empty the jobs are skipped, as today,
  with no word. The app's permissions and the ruleset on the bot's branches are not EHOS's to see.
  Mitigation: the page where the bot is named lists all three, and asks whether they are done.
- Neutral: a re-run still acts for the first run's actor. A person who runs a bot's run again does not
  make it theirs. A bot that may run a person's run again acts as that person, today too: step 5 keeps that
  permission from it.

### Confirmation

Tests that the step has to write; none exists yet:

- In `test/ehos/deployment_identities/exchange_test.exs`: a named bot's `pull_request` run gets a
  credential for `<application>-pr-<n>` alone. Refused, each with its reason: a bot that no trust
  names; one named on another trust; the right id with another login, and the reverse; a named bot's
  `push` and `workflow_dispatch`; a branch outside its pattern, and a token with no `head_ref`;
  `dependabot[bot]`. A person's account with the id of a named bot is
  not taken for it.
- A bot that may only make builds registers one, and EHOS refuses it on each route of an
  environment or a deployment. A person's run on that bot's branch deploys. The review of a promotion names
  the bot for its build, also when a person deployed it. A person's run is asked for no `head_ref`.
- The credential is refused at the next call, and the next exchange too, after each row of
  [Undoing it](#undoing-it) that EHOS sees. A credential issued before the bot was removed and named
  again stays refused.
- A deployment, a preview and a build that a bot made keep the bot beside the person, in the API and in
  the console.
- Naming is refused without either capability, for another person, with a sign-in older than 10
  minutes, for a second bot on one trust, for a login with no `[bot]`, and for the pattern `*`; each
  refusal is recorded
  ([FM-21](../TESTING.md#authority)). So is naming `dependabot[bot]` or `github-actions[bot]`, by id. The
  person who names a bot gets the mail.
- The person who named the bot is refused as `self_approval` for its candidate where four eyes is on,
  and the review of the promotion names the bot.
- [FM-17](../TESTING.md#authority) holds with a bot's credential: production and every promotion route
  refuse it.
- In ehos-tools, the tests of the generated `ci.yml` hold that each of the 4 places skips a bot with
  `EHOS_BOT` empty, and lets in only the one it names; that its preview does not depend on
  `EHOS_PREVIEWS`; that each answer of EHOS above leaves the pull request's checks green, in
  `preview-remove` too; that a person's close of a pull request, with no merge, removes the bot's preview;
  and that a person whom EHOS refuses closes it with green checks. A bot's refused runs leave one row for
  each reason in 10 minutes, and a count.
- One trial from end to end, on a real installation: the company's own GitHub App opens a pull
  request, its run pushes the image to `ghcr.io` and registers the build, and the preview answers.
  Every test above makes GitHub's token itself.

**What GitHub signs for a bot.** The decision rests on `actor_id` being the bot's own id. GitHub's page
on contexts says "the person or app", and its page on the OIDC token says "personal account". What
others published shows that the first is right, read on 23 December 2026:

- The SLSA generator [copies `actor_id` from the token](https://github.com/slsa-framework/slsa-github-generator/blob/v2.1.0/slsa/buildtype.go#L197-L212)
  into the provenance that it signs. Three releases started by the bots of three GitHub Apps
  hold those bots' own ids:
  [athena](https://github.com/BaankeyBihari/athena/releases/tag/v0.4.0) (344274655),
  [open-bank-oss](https://github.com/JiRaska/open-bank-oss/releases/tag/tax-reporting-service-v2.0.1) (305862397) and
  [agent-auth](https://github.com/aidanns/agent-auth/releases/tag/v0.18.3) (278382715). GitHub's API gives the same ids.
- [Claims printed in a pull request's run](https://github.com/JimAKennedy/jk-standards/blob/fc1b77d144e8ff0228b2dc49c7d8c1eca1735768/docs/plans/secrets-hygiene/evidence/M002-S01.md)
  of Dependabot, itself a GitHub App, hold `actor` `dependabot[bot]`, `actor_id` 49699333, the event
  `pull_request` and the pull request's branch in `head_ref`.

Nobody saw one token with all of it: the company's own App, on a `pull_request`. One run shows it, in
any repository where the App is installed. A person pushes to `main` a workflow for `pull_request` with
one job, `id-token: write`, that prints `actor`, `actor_id`, `event_name`, `ref` and `head_ref` of its
token, and never the token. The App then pushes a branch with one text file and opens a draft pull
request. The job must print the login and the id of `gh api 'users/<name>[bot]'`, and the branch's
name.

### What has to be built

S is a pull request of a few files. M is one with a migration, a page or several modules.

| Repository | Change | Size |
| --- | --- | --- |
| none | The one run under [Confirmation](#confirmation) that prints a token's claims | S |
| eh-os | The table of named bots with their branches and what each may do; naming and removing with their checks, mail and records; `head_ref` in the exchange, and the check on each call; the refusals' messages | M |
| eh-os | The bot on deployments, previews and builds; the trust's page, the person's page and the review of a promotion | M |
| eh-os | The API's routes with `deployment-identity-api.md`, the rows of `ehosctl.md`, the architecture's page and threat model, a changelog fragment | S |
| ehos-tools | `ehosctl`: name (opens the page), list and remove a trust's bot | S |
| ehos-tools | `ci.yml.eex` with `EHOS_BOT` and EHOS's two answers, its tests, `DEVELOPMENT.md`'s section, the released workflow's hash that lets the installer replace it, a changelog fragment | S |

The order is that of the table. The template goes last, since a workflow that lets a bot in gets only
warnings from an EHOS that does not know one.

### What the decision-maker is asked

Each has the answer that this record proposes.

1. **May one named bot act with the rights of the person who names it, who then answers for it, also
   when someone else told the bot what to do?** Proposed: yes, for one repository, one application and
   the bot's own branches. This one waits for an answer.
2. **May code that no person read run in a preview by itself?** Proposed: whoever names the bot decides,
   for that bot, in EHOS.

   - **Builds and previews:** the bot's push deploys by itself. The administrator who named the bot gave
     the permission, once, for every later push.
   - **Builds only:** the bot deploys nothing. A person who may deploy the application gives the
     permission each time, and deploys the build. Where `EHOS_PREVIEWS` is on, a person who opens, updates
     or reopens the bot's pull request deploys it too, perhaps with no thought of it. The reviews of the
     pull request found this last point after the answer below, so nobody has confirmed it. Proposed: a
     repository that wants "builds only" leaves `EHOS_PREVIEWS` off.

   **Answer, 23 December 2026, Michał Kurkowski**, who decides on this record: to go on as
   proposed, with the bot held to its own branches. That does not accept the record.

### Left open: a promotion that CI asks for

A run on `main` could one day ask for a promotion that a person then approves. To ask puts nothing in
force, so the approval would stay the gate. But today a promotion is asked for by a person who may
deploy to production, and a pipeline has no route to it (D-105, D-110). It would have to be settled
who then counts as the requester for four eyes, since the actor of a push to `main` is whoever merged;
what a bot's merge means there; which candidate it names, when the preview belonged to the pull
request; and how often approvers may be mailed. This record decides none of it. It gives a bot no run
on `main`, so it closes no way to it either.

## Pros and cons of the options

### 1. A trust names one bot, which acts for the person who named it

- Good, because the trust already says which code deploys which application, and its administrator
  already sets it.
- Good, because the rest of EHOS sees a pipeline that acts for a person, as it does today.
- Bad, because the bot has no authority of its own to read: it has the person's, cut to builds, or to
  the previews of its own branches.

### 2. A bot is linked to a person for the whole installation

- Good, because the table and the page exist, and a refused run gives an id and a login that GitHub
  signed, so nobody types them.
- Bad, because a link holds everywhere: the bot would act for the person in every application whose
  repository it can push to, with one act that no application's administrator decided.
- Bad, because the template skips bots, so there is no refused run to pick from until the workflow is
  changed first. D-222 records that nobody understood why a run must fail first.
- Bad, because D-222 rests on one kind of proof: the account's holder signed in. A bot's link would be
  a second kind in the same list. What it adds is small: with option 1 a wrong id or login lets in
  nobody.

### 3. A bot is linked to an agent of a person

- Good, because the words fit: an agent is a principal that a person owns, with roles of its own, never
  beyond its owner. The record would say "Hermes (agent of Anna)", and its roles would say which
  applications it reaches.
- D-110 rejected an agent, but for another question: what the pipeline itself is. Its reason, that an
  agent holds what its owner holds, production included, does not stand here. Since D-47 an agent holds
  only what it is bound. And the deployment identity's own rule would still keep it out of production,
  whoever it acts for.
- Bad, because **four eyes would stop working without a sign**. EHOS compares the approver's id with
  the candidate's `deployed_by_id` in three places (`promotions.ex`, `promotions/review.ex`,
  `promotions/overview.ex`). An agent's id is not its owner's, so the owner could approve their own
  agent's candidate until each place is changed (driver 5).
- Bad, because no platform role gives deploying and registering alone. The agent would be bound
  `ehos.application_administrator`, with secrets and role bindings, or EHOS would get a new role.
- Bad, because it is the largest change: no agent acts anywhere today, and the credential, the check on
  each call and the version's record each take a person.
- It is the better shape once agents get credentials of their own. A named bot can then become an
  agent's, since the trust, the bot and the person are already recorded.

### 4. A person puts a label on the pull request

- Good, because EHOS does not change. The run of `labeled` is the person's (D-110), they saw the
  change first, and four eyes counts the right person.
- Bad, because the template does not listen to `labeled`, so ehos-tools changes all the same, and must
  tell this label from any other.
- Bad, because **it holds for one commit**. The next push of the bot starts a run whose actor is the bot
  again. It skips the preview, cancels the labelled run if that still goes, and leaves the preview at
  the older commit. A person removes the label and adds it again after each push.
- It works today with no change at all in another form: a person pushes a commit, even an empty one,
  to the bot's branch. That is enough to try one pull request.
- A run that a person starts by hand on the bot's branch (`workflow_dispatch`) is theirs too, and EHOS
  accepts it. It costs more than a label: the template has no such trigger, the trust must accept that
  branch, and a branch's run reaches every preview of the application (D-121).

### 5. An ordinary GitHub account for the agent

- Good, because it works today. One person signs in to it and links it (D-222), and its runs deploy
  with their rights.
- Bad, because the account needs a seat, a password with a second factor, and a long-lived token that
  the agent holds. The token of a GitHub App lasts an hour and covers named repositories.
- Bad, because it reaches more: every application that the person may deploy and whose repository the
  account can push to, pushes to `main` and runs started by hand included.
- Bad, because the record names an account that looks like a person's.

### 6. Every bot is let in

- Good, because nobody sets anything.
- Bad, because there is nobody to act for. EHOS would have to invent authority that no person holds,
  and four eyes would have no deployer to exclude.
- Bad, because the bots that most repositories have, Dependabot and Renovate, open pull requests with
  code of strangers: a dependency's new version. It would run beside the preview's secrets before a
  person looked at it. [D-74](0074-ci-runs-the-cluster-job-once-per-ready-pull-request-that-changes-code.md)
  keeps bots' branches from CI's tokens for that reason. GitHub gives Dependabot's runs a read-only
  token by default, so `publish` could not push their image either.
- Bad, because whoever may install a GitHub App on the repository would decide who deploys.

## More information

No issue yet. The question came from EH-Envoy's plan, on 22 December 2026.

### Red team

One round on 23 December 2026, by the steps of `ehos-core:red-team`. One session played both sides,
since it could start no subagent that only reads. It corrected facts: what a build deployed by hand may
read, and what GitHub signs. It also changed the design in two places, both agreed to by the
decision-maker. In the first draft the repository's `EHOS_PREVIEWS` decided whether the bot deploys, and
the bot reached the preview of any pull request that it pushed to. Two reviews of the pull request then
found that a person's click deploys the bot's code, that a branch's name is no proof of who wrote it, and
the preview that two repositories can share. The text says each.

GitHub's documentation it relies on:

- [contexts](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts), for `actor`,
  `actor_id` and whose privileges a re-run has;
- [the OIDC token](https://docs.github.com/en/actions/reference/security/oidc);
- [triggering a workflow](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow),
  for a GitHub App's token, whose pull requests start runs with no approval;
- [Dependabot on GitHub Actions](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-on-actions);
- [the permissions of a GitHub App](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/choosing-permissions-for-a-github-app).

Revisit when an agent gets a credential of its own, when an application can say for which person it
asked a bot to work (G-3), when one repository needs two bots, or when GitHub's token says more about
the app behind a bot.
