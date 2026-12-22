# A deployment's own identity

<!-- generated: concept deployment-identity -->

**Maturity:** [Built](../../evidence/stage-8.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-110](../../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md), [D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md), [D-121](../../adr/0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md), [D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md), [D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md), [D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)

<!-- /generated -->

An application's pipeline deploys its candidates with no secret stored anywhere. The application
template's pipeline makes a [pull request preview](../glossary.md) only when its repository turns
previews on, and otherwise registers the build for a person to deploy ([D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)). The switch changes only the pipeline's jobs: a
pull request's run still gets the credential the trust gives it, and the count holds either way.
A run in a GitHub
repository the application trusts exchanges the token GitHub Actions gives it for a short credential
of EHOS's, which acts for the person who started the run and reaches only the application's
ephemeral environments ([D-110](../../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)). That principal is the application's **deployment identity**
([who can act](../authority/principals.md#a-pipeline-that-deploys)).

What runs today: everything on EHOS's side, from the trust to the API admitting the credential.
`ehosctl` sets trusts and runs the exchange in a job
([EmpoweredHouse/ehos-tools#253](https://github.com/EmpoweredHouse/ehos-tools/pull/253)). The
application template's pipeline registers a build this way where the trust accepts the run's ref
([builds](builds.md)). It previews a pull request this way only when its repository turns previews
on ([EmpoweredHouse/ehos-tools#785](https://github.com/EmpoweredHouse/ehos-tools/pull/785)). A
pull request from a fork or a bot gets neither.
[D-259](../../adr/0259-a-bot-of-a-github-app-previews-its-own-pull-requests-for-the-one-person-who-names-it-on-a-repository-s-trust-and-every-other-bot-stays-refused.md),
proposed and not accepted, would let a trust name one bot whose pull requests could get both. A
generated application's CI has deployed its pull requests to a real installation so, with no key
stored in the repository
([Stage 8's evidence](../../evidence/stage-8.md)).

## A trust

A person who may both deploy the application and manage its role bindings trusts one GitHub
repository for it; an application may trust several. A trust names the repository by GitHub's own
ids, so a repository moved to another owner, or deleted and made again under the same name, is a
stranger to it; a renamed one keeps its ids, and its trust. It may narrow what it accepts: the refs, GitHub's environments, only protected refs, one
workflow. A trust is never edited, only removed and set again, and a removed one keeps its row.

Setting a trust needs deploying as well as managing role bindings, because it decides which code acts for everyone who
pushes to that repository.

## The exchange

1. A run asks GitHub for a token naming EHOS, and sends it to EHOS's token endpoint.
2. EHOS checks GitHub's signature against GitHub's published keys, and that a trust names the
   repository by both its ids and accepts the ref, the environment and the workflow.
3. It refuses an event it does not allow, a token used twice, and a run started by a bot.
4. The account that started the run must be linked to a person who is not disabled and holds
   `ehos.application.deploy` on the whole application.
5. EHOS issues a credential for its own API, ten minutes long, acting for that person.

A person links their GitHub account alone, by signing in with GitHub through a GitHub App that the
installation registers. No one confirms the link, and the person or a people manager removes it
([D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)).
The link starts on the person's console page, or from a terminal, which opens that page. Before the
browser goes to GitHub, the page names who is signed in and asks for a recent sign-in. GitHub's
answer comes back to the console. The console links the account only for the person and the
browser session that started it, and keeps no token of GitHub's. Without the app, no one can link
an account, and a run by an account that is not linked is refused. Links confirmed under D-110
stay in force until the first answer through the app removes them.

What runs today: EHOS links an account by sign-in, from the console and through the routes a
terminal calls ([#2349](https://github.com/EmpoweredHouse/eh-os/issues/2349)). `ehosctl`
starts a link, and registers the app when the installation administrator asks for one
([EmpoweredHouse/ehos-tools#1581](https://github.com/EmpoweredHouse/ehos-tools/issues/1581)).

## What the credential may do

- **Only some routes.** EHOS's API admits it only to make, read, extend and remove environments,
  preview, make and read deployments, register a build of its application, which reaches no
  environment ([builds](builds.md)), and read which EHOS this is and what it accepts. Every other
  route refuses it as a pipeline's
  ([D-114](../../adr/0114-a-disabled-person-is-not-permitted-a-pipeline-is-refused-at-the-plug-as-deployment-identity-and-names-its-environments-after-its-application.md)).
- **Only its application's ephemeral environments, and for a pull request's run only its own.** A
  run of `refs/pull/<n>/merge` reaches `<application>-pr-<n>` alone, so one pull request cannot
  remove or deploy over another's preview
  ([D-121](../../adr/0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)). It never reaches production, a promotion, a
  secret's value through the API, or a role binding. Where its person holds
  `ehos.application.register`, it may also put a changed authority in force with a deployment
  there. The environments it makes are named after the application; a name being taken can still
  tell it of any environment whose name begins with its application's, another application's or a
  production one
  ([#563](https://github.com/EmpoweredHouse/eh-os/issues/563)).
- **Only its own repository's images on GitHub's registry.** A build it registers, or an image it
  deploys, on `ghcr.io` is under the path of the repository GitHub's token names, lowercased; on
  another registry the installation allows, any image
  ([D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md),
  [builds](builds.md)). This is the governance plane's rule: admission holds a pod to the
  installation's registries alone.
- **Never beyond its person.** On each call EHOS checks again that the trust stands, that the person
  is not disabled, is still linked to the account and still may deploy the application. The first
  call after any of these stops holding is refused.

What it deploys is the person's: the deployment names the person as its deployer and the identity it
came through, and the record names both. A promotion's four eyes, where an installation turns them
on, counts that person ([promotion](promotion.md#four-eyes)).

Each exchange EHOS can tie to a trust is a row, accepted or refused, except past the repository's
limit of exchanges a minute and repeated runs of an account linked to nobody, which are counted.
One refused before EHOS knows which trust it is for is counted, one row a minute for each reason.
Counts are kept by each node, and lost if it stops first.

## What it does not protect against

- **Code that a trusted ref runs acts for whoever starts the run.** Four eyes covers who started it,
  not who wrote it. A trust that accepts pull requests is safe only while the repository does not
  give forks' pull requests tokens that can write.
- **A re-run acts for the first run's actor**, whoever re-runs it: GitHub's token names who started
  the run, not who ran it again. The record keeps which attempt it was ([D-110](../../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)).
- **GitHub, or a key it signs with,** can mint a token EHOS accepts. EHOS keeps GitHub's keys for some
  hours when it cannot fetch them.
- **Someone else in a console session within the minutes of a recent sign-in** can link their
  GitHub account to the person, and deploy for them. The person is mailed of each link where
  the installation sends mail, and the record keeps it
  ([D-222](../../adr/0222-a-person-links-their-github-account-by-signing-in-with-github-through-a-github-app-the-installation-registers-and-no-one-confirms-it.md)).
- **Whoever holds EHOS's signing key** can issue such a credential
  ([credentials and keys](../authority/credentials-and-keys.md)).
- **Deploying to an ephemeral environment gives its secrets** to the image deployed, and so to the
  pipeline's code ([secrets](secrets.md)).

## Where what runs falls short

- **A project made from an application template older than the switch still previews each pull
  request it previewed before**, and a full count fails that pull request's checks. The project
  gets the switch when its developer runs the installer again and takes the new workflow. From
  then on, it previews no pull request until its repository turns previews on
  ([D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)).

## Where the detail is

The trust's fields, the exchange and its refusals:
[deployment-identity-api.md](../../deployment-identity-api.md), [refusals.md](../../refusals.md).

Part of [Operation](../operation.md).
