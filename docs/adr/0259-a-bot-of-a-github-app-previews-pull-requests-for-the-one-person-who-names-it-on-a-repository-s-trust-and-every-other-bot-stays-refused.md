---
status: proposed
date: 2026-12-22
decision-makers: []
consulted: [D-07, D-37, D-39, D-47, D-52, D-74, D-105, D-110, D-121, D-128, D-135, D-146, D-156, D-222, D-237, FM-17, FM-23]
---

# D-259 · A bot of a GitHub App previews pull requests for the one person who names it on a repository's trust, and every other bot stays refused

*Proposed, not accepted. Two questions wait under
[What the decision-maker is asked](#what-the-decision-maker-is-asked), and the
[red team](#red-team) proposes two changes that nobody agreed to yet. Nothing here was built or tried.
If accepted, it amends
[D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
where it says that a bot's run is refused and that its pull request gets no environment, and
[D-156](0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md),
where it says that a bot's pull request registers no build.
[D-222](0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)
stands: a person still links only their own account, by signing in with GitHub.*

## In short

An AI agent works on GitHub as a bot and opens pull requests. EHOS gives a pull request a preview
only when it knows the person who started the run. Nobody can link a bot to a person, so nobody can
try what the bot made. After this decision, an administrator of an application can name one bot for
one repository. A pull request that the bot pushes to can then get a preview, with the rights of that
administrator, who answers for it. The bot never reaches production, and a person still approves
each promotion. EHOS refuses every other bot, as it does today. The administrator can remove the bot
at any time, and EHOS refuses its next call.

## Context and problem statement

EH-Envoy's agent, Hermes, writes code and opens pull requests as the bot of a GitHub App that the
company owns, `<name>[bot]`. The company wants a person to try such a change in a preview, as they
try a colleague's. Today they cannot, for two reasons, one in each repository:

- **EHOS knows nobody to act for.** The exchange does not refuse a bot by its name. It refuses an
  account that is linked to no person (`actor_unknown`, `lib/ehos/deployment_identities/exchange.ex`).
  Since D-222 an account is linked only by signing in with GitHub, and the bot of a GitHub App has
  no sign-in. D-110 let a person claim an account from a refused run. That way is gone.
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
   linked accounts before D-222.
3. **A bot is linked to an agent of a person** ([D-37](0037-principals-share-one-key.md),
   [D-47](0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)), which is bound a role on
   the application.
4. **EHOS does not change: a person puts a label on the pull request**, so the run is theirs.
5. **EHOS does not change: the agent uses an ordinary GitHub account**, linked to one person.
6. **Every bot is let in.**

## Decision outcome

Proposed option: **"1. A trust names one bot, which acts for the person who named it"**. It is the
smallest change that gives each run a person. It reaches one application where option 2 reaches all
of the person's, and it leaves four eyes as it is, which option 3 does not.

### Naming a bot

- **Who may.** Someone who holds what setting a trust needs, `ehos.role_binding.manage` and
  `ehos.application.deploy` on the application: in practice its administrator. To name a bot is to
  decide who acts for whom, as a trust is (D-110, "Who sets it"). Everybody who can tell the bot what
  to do then gets previews of the application, also a person who may deploy nothing in EHOS.
- **For whom.** For themselves only. Nobody names a bot on another person's behalf, as nobody links
  another person's account (D-222).
- **How much.** One bot in force on each trust. A trust is one repository for one application, so
  another application or repository needs the bot named there too.
- **What is given.** The bot's login, `<name>[bot]`, and its numeric id, which
  `gh api 'users/<name>[bot]' --jq .id` prints. EHOS makes no call to GitHub for it, as for a
  repository's ids. A login that does not end in `[bot]` is refused, and so are GitHub's own
  `dependabot[bot]` and `github-actions[bot]`, by their ids.
- **Where.** On the trust, in the console, by a person signed in within the last 10 minutes, whom
  EHOS then mails, as for a linked account (D-222). `ehosctl` finds the id and opens that page, and
  lists and removes the bot by itself.

### What a bot's run may do

The exchange looks for the bot only when the login that GitHub signed ends in `[bot]`, which no
person's login can, since it holds
[letters, digits and dashes only](https://docs.github.com/en/enterprise-cloud@latest/admin/managing-iam/iam-configuration-reference/username-considerations-for-external-authentication).
Then all of these must hold, or the run is refused:

- the trust names a bot that is not removed, and both its id and its login are the ones GitHub
  signed. So a wrong id lets in no person, and a renamed GitHub App is named again;
- the event is `pull_request` and the ref is `refs/pull/<n>/merge`. A bot's `push` and
  `workflow_dispatch` are refused. So its credential always names the one preview it reaches (D-121).
  When a bot merges, `main`'s run registers no build, and its job passes with a warning, as today;
- the person who named it is not disabled and still holds `ehos.application.deploy` on the
  application, as for any run. The right to name a bot is not asked again, as a trust outlives its
  setter's right to set it.

**The preview is that of the pull request the bot pushed to or reopened, also a colleague's.** GitHub's
token says who started the run, not who opened the pull request (D-110). So on a colleague's pull
request the bot deploys over their candidate, which withdraws a promotion that waits for it
([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).

The credential, its 10 minutes, its routes and its two capabilities do not change. **Production,
promotions and role bindings stay out of reach, and so does a secret's value through EHOS's API**, by
the plug and by `Ehos.Authority`, as for each pipeline. The code that runs in the preview does get the
preview's own secrets. The first deployment in a new preview needs `ehos.application.register`
([D-52](0052-one-manifest-generated-at-deploy-offers-and-needs.md)), so the person must hold that too,
which an application's administrator does. With that right the bot's `ehos.yaml` can also put
another authority in force in the preview, a new outside host among it, and no person approves it
there. It is so for a person's own pull request too.

A run that EHOS refuses says in its message who can name the bot, and where.

### Undoing it

| Who | What they do | What follows |
| --- | --- | --- |
| The person who named the bot, or anyone who may set the trust | Remove the bot from the trust | The next exchange and the next call of a credential already issued are refused |
| Anyone who may set the trust | Remove the trust | The same, for people's runs too |
| A people manager | Disable the person | The same, on every trust where they named a bot |
| Anyone who removes the person's right to deploy the application | Remove the role binding | The same, on that application |
| An owner of the GitHub organization | Suspend or uninstall the GitHub App | The bot can push nothing more |

None of these removes a preview that runs. A person removes it, or it expires: the template's 8 hours
after its last push. A person who leaves the company takes the bot's access with them, and someone
else names it again.

### What the record shows, and who answers

- **Naming and removing** are rows in the application's scope, allowed or refused: who, which bot,
  which trust.
- **Each exchange** is already a row with the login and id that GitHub signed, the pull request's ref,
  the commit and the run. For a bot it also names the person it acted for.
- **Each deployment, preview and build** has that person as its deployer, creator or registrant, as a
  pipeline's has today, and also keeps the bot. The console says "by `<name>[bot]`, for Anna", never
  "by Anna" alone. The review of a promotion says it too, before a person approves.
- **The person who named the bot answers for all of it.** EHOS does not know who told the bot what to
  do. That stays in EH-Envoy and on the pull request.

### Four eyes on a promotion

A bot cannot ask for a promotion or approve one. People do both, as today.

- **Where four eyes is on**, the person who named the bot cannot approve a candidate that the bot
  deployed, since EHOS counts them as its deployer. So a process owner who has to approve the bot's
  work must not be the one who names it.
- **Where a person deploys the bot's build by hand**, with `EHOS_PREVIEWS` off, that person is the
  deployer and cannot approve. The person who named the bot then can, unless they asked for the
  promotion. The build still names both them and the bot.
- **What it does not see.** A process owner who told the bot what to write, and did not name it, may
  approve the result. D-110 has the same limit for a pull request that someone else merged or
  reopened. The review of a promotion shows that a bot made the candidate, and the review of the code
  stays with the repository's branch protection.
- **Where four eyes is off**, which is the default, nothing changes: one person may ask and approve.

### The application template

- **One repository variable, `EHOS_BOT`**, holds one login, such as `acme-hermes[bot]`. Each condition
  that skips a bot becomes "not a bot, or this one". When the variable is empty, every bot is skipped,
  as today.
- **The variable is not the guard.** It decides whether the jobs run. EHOS decides what they reach. A
  variable that names a bot EHOS does not know gives a failed `publish` job with EHOS's message.
- **`EHOS_PREVIEWS` keeps its meaning.** While it is off, a named bot's pull request gets a build only,
  and a person who read the change deploys it from the console. The variable is one for the whole
  repository. Where people's pull requests are previewed already, naming the bot gives it previews at
  once, and to hold the bot back turns everybody's off.
- **A build that a person deploys gets more than one a pipeline deploys.** It reads the company's
  people directory if its `ehos.yaml` asks and the environment template holds a standing people
  agreement, which a pipeline's deployment never does
  ([D-161](0161-an-ephemeral-environment-gets-role-bindings-and-a-people-agreement-from-what-its-environment-template-holds-for-its-application-each-set-by-whoever-could-give-it.md),
  rule 6). So `EHOS_PREVIEWS` off is safer only if that person reads the change first.

**What an existing application does**, in this order. An application that wants no bot does nothing.

1. The installation runs the release of EHOS that has this.
2. A developer runs the installer again and takes the new `ci.yml`.
3. An administrator of the repository sets `EHOS_BOT`.
4. An administrator of the application names the bot on the trust, which must accept
   `refs/pull/*/merge`.
5. The owner of the GitHub App checks that it has no permission for workflows, variables, secrets or
   administration. EHOS cannot see this. With the permission for workflows, the bot could change the
   gates and give any job a token for EHOS.

### Consequences

- Good, because a person can try a bot's change where they try a colleague's, and the bot keeps its
  own name on GitHub (driver 6).
- Good, because every row still has a person, and everything that ends a person's reach ends the bot's
  (driver 1). `deployed_by_id` stays a person's, so four eyes needs no new comparison.
- Good, because a bot reaches less than the person: one application, pull requests alone, one preview
  each (driver 3).
- Bad, because people whom the environment template binds sign in to the preview, and what they see
  and type there reaches that code (D-161). Mitigation: production refuses their credential for it.
- Bad, because **code that no person read runs in the installation**. A text that the agent reads, such
  as an issue, can steer what it writes. In a preview that code gets the preview's secrets, and its
  `ehos.yaml` can name a host outside
  ([D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)),
  so it can send them there. Mitigation: a preview never gets production's secrets
  ([FM-23](../TESTING.md)), the environment template holds only what the company can lose, and
  `EHOS_PREVIEWS` off puts a person before each deployment.
- Bad, because whoever holds the private key of the GitHub App, or a token made with it, deploys
  previews as that person. A token lasts an hour, and in EH-Envoy it lies where the repository's code
  and its dependencies run. Mitigation: the reach above, a row for each exchange, and one removal ends it.
- Bad, because one person answers for what others told the bot to do, and EHOS cannot name them.
  Mitigation: EH-Envoy and the pull request keep who asked. The gap itself is
  [G-3](../ADR.md#g-3)'s.
- Bad, because a busy bot can take all 3 of the application's previews, and 6 fill the installation.
  Mitigation: a full count does not fail the pull request's checks (D-156), and a person can remove a
  preview.
- Bad, because EHOS cannot tell the company's own GitHub App from one that a vendor runs for many
  companies, whose bot has one id everywhere. Mitigation: the bot acts only in the trusted repository,
  and the page asks who holds the app's key.
- Bad, because the application's administrator, the repository's administrator and the app's owner
  each do one step, and a missed one shows only as a refused run. Mitigation: the refusal and the
  job's summary name the step.
- Neutral: a re-run still acts for the first run's actor. A person who runs a bot's run again does not
  make it theirs.

### Confirmation

Tests that the step has to write; none exists yet:

- In `test/ehos/deployment_identities/exchange_test.exs`: a named bot's `pull_request` run gets a
  credential for `<application>-pr-<n>` alone. Refused, each with its reason: a bot that no trust
  names; one named on another trust; the right id with another login, and the reverse; a named bot's
  `push` and `workflow_dispatch`; `dependabot[bot]`. A person's account with the id of a named bot is
  not taken for it.
- The credential is refused at the next call after each row of [Undoing it](#undoing-it) that EHOS
  sees.
- Naming is refused without either capability, for another person, with a sign-in older than 10
  minutes, for a second bot on one trust, and for a login with no `[bot]`; each refusal is recorded
  ([FM-21](../TESTING.md#authority)).
- The person who named the bot is refused as `self_approval` for its candidate where four eyes is on,
  and the review of the promotion names the bot.
- [FM-17](../TESTING.md#authority) holds with a bot's credential: production and every promotion route
  refuse it.
- In ehos-tools, the tests of the generated `ci.yml` hold that each of the 4 places skips a bot with
  `EHOS_BOT` empty, and lets in only the one it names.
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
request. The job must print the login and the id of `gh api 'users/<name>[bot]'`.

### What has to be built

S is a pull request of a few files. M is one with a migration, a page or several modules.

| Repository | Change | Size |
| --- | --- | --- |
| none | The one run under [Confirmation](#confirmation) that prints a token's claims | S |
| eh-os | The table of named bots, naming and removing with their checks, mail and records; the exchange and the check on each call; the refusal's message | M |
| eh-os | The bot on deployments, previews and builds; the trust's page, the person's page and the review of a promotion | M |
| eh-os | The API's routes with `deployment-identity-api.md`, the rows of `ehosctl.md`, the architecture's page and threat model, a changelog fragment | S |
| ehos-tools | `ehosctl`: name (opens the page), list and remove a trust's bot | S |
| ehos-tools | `ci.yml.eex` with `EHOS_BOT`, its tests, `DEVELOPMENT.md`'s section, the released workflow's hash that lets the installer replace it, a changelog fragment | S |

The order is that of the table. The template goes last, since a workflow that lets a bot in fails
against an EHOS that does not know one.

### What the decision-maker is asked

Each has the answer that this record proposes.

1. **May one named bot have previews with the rights of the person who names it, who then answers for
   them, also when someone else told the bot what to do?** Proposed: yes, for one repository and one
   application at a time.
2. **May code that no person read run in a preview by itself?** Proposed: each repository decides with
   `EHOS_PREVIEWS`, and the first one starts with it off, so a person deploys each of the bot's builds.
   That needs only what this record builds, and turning it on later is one variable.

   - **On:** the bot's push deploys by itself. The administrator who named the bot gave the
     permission, once, for every later push.
   - **Off:** the bot deploys nothing and only makes a build. A person who may deploy the application
     gives the permission each time, and deploys it.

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
- Bad, because the bot has no authority of its own to read or narrow: it has the person's, cut to a
  pull request.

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
since it could start no subagent that only reads. It corrected the facts above: whose preview a bot
reaches, what a build deployed by hand may read, what `EHOS_PREVIEWS` holds, and what GitHub signs. It
proposes two changes to the design, which wait for the decision-maker:

1. **The one who names the bot says in EHOS what it may do: builds only, or builds and previews.** EHOS
   checks it, and `EHOS_PREVIEWS` keeps its meaning for people. Then the permission is given in one
   place, by a person of EHOS, for the bot alone. It is one more field, one more refusal, and a
   condition in the template.
2. **The trust names the branches the bot may preview**, such as `hermes/*`, compared with `head_ref`,
   which GitHub signs. A run on a colleague's pull request is then refused. It is one more field and
   one more claim to read.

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
