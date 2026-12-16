---
status: accepted
date: 2026-12-15
decision-makers: [Emil]
consulted: []
---

# D-237 · EHOS refuses an image the installation would not run, narrows a pipeline's image to its own repository, and the chart allows the images of the organization that owns the GitHub App

## In short

An installation runs only images from the registry paths its operator allows. Before this
decision, EHOS accepted a deployment of any other image, and the deployment failed ten minutes
later with no reason. A company outside EmpoweredHouse also had to ask its operator to allow its
own path before any application could run. Now EHOS refuses such an image at once, and the refusal
names the paths that the installation allows. When the operator names the company's GitHub
organization as the owner of the installation's GitHub App, the installation allows that
organization's path by default. A pipeline can only register or deploy images of the repository it
runs in. The operator's list stays the outer limit of what can run.

## Context and problem statement

[D-55](0055-operator-realises-environments-and-deployments.md) bounds what an environment runs with
an admission policy, `ehos-environment-images`: every image pinned by digest under one of the
chart's `environments.allowedImagePrefixes`. Only the operator sets that list, through Helm, so
neither the governance plane nor a developer can widen it. That is the bound
[D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)
relies on when the governance plane is compromised.

On the first installation for a company outside EmpoweredHouse, three things went wrong at once
([#2557](https://github.com/EmpoweredHouse/eh-os/issues/2557),
[#2558](https://github.com/EmpoweredHouse/eh-os/issues/2558),
[#2559](https://github.com/EmpoweredHouse/eh-os/issues/2559)):

- The governance plane did not know the list. It registered a build and accepted a deployment of
  `ghcr.io/<company>/<app>@sha256:…`; the policy refused every pod, and the deployment ended after
  ten minutes in `ProgressDeadlineExceeded`, the reason only in the namespace's events.
- The list was `ghcr.io/empoweredhouse/` alone, which `ehosctl install` wrote and no option
  changed. [ehos-tools#1647](https://github.com/EmpoweredHouse/ehos-tools/pull/1647) added
  `--allowed-image-prefix`, but every such installation still needs its operator to give it.
- A prefix such as `ghcr.io/<company>/` lets every pipeline of that organization run every image of
  it.

What EHOS knows decides what it can narrow by. An application built from the template publishes its
image to `ghcr.io/${GITHUB_REPOSITORY,,}`, the repository its pipeline runs in, lowercased
(ehos-tools, `packages/ehos_app/priv/templates/ehos_app.install/ci.yml.eex`). A pipeline's
credential comes from an exchange of GitHub's token, and both a build it registers and a deployment
it asks for carry that token's repository, never the request's
([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md),
[D-146](0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
A trust's repository name, by contrast, is what a person typed; the exchange matches a trust by
GitHub's ids alone. An environment is one namespace that every application deployed there shares,
so an admission policy can tell environments apart but not the applications in one. And
`ehosctl install --github-app` learns the owner of the GitHub App it registers: an organization
when `--github-app-owner` names one, which ehosctl checks, and otherwise the account of whoever runs
it, which the chart did not keep.

## Decision drivers

- What an environment can run stays bounded by what the operator set, out of the governance
  plane's reach ([D-55](0055-operator-realises-environments-and-deployments.md),
  [D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
- A developer learns that an image cannot run when they ask, with the reason and who can change
  it, not from a timeout.
- The common installation, a company whose applications are built in its own GitHub organization,
  needs no prefix given by hand.
- Nothing that works today stops working without its reason being shown.

## Considered options

For narrowing within the operator's list, each with the governance plane's refusal of an image
outside that list (taken in every option):

1. **Widen**: an application's trusted repositories are allowed beside the operator's list, written
   by the operator into each environment's namespace and read by the policy.
2. **Narrow everyone by the trusts' names**: within the operator's list, an application with a
   trust may be registered, deployed or promoted only with images of its trusted repositories.
3. **Narrow a pipeline by its token's repository**: within the operator's list, a pipeline may
   register or deploy a `ghcr.io` image only of the repository GitHub's token names. People are
   bounded by the operator's list alone.
4. **Narrow in admission too**: as 2 or 3, and the operator writes each environment's repositories
   into a parameter object the policy reads (`paramRef`).
5. **Check in the operator at realisation**, against its own chart-given list, instead of in the
   governance plane.
6. **No narrowing**: the GitHub App owner's prefix and the refusal alone.

For the GitHub App owner's prefix:

- **A. In ehosctl only**: it adds `ghcr.io/<owner>/` to the prefixes it writes and keeps.
- **B. In the chart**: a value, `governance.github.app.owner`, that ehosctl writes and keeps, which
  the chart adds to the policy's prefixes and to those it gives the governance plane.

## Decision outcome

Chosen options: **3** and **B**, decided by Emil in conversation under #2557–#2559 and accepted on 15 December 2026, and changed
after the red team (More information).

1. **The governance plane knows the installation's prefixes.** One helper of the chart gives the
   list, `environments.allowedImagePrefixes` plus `ghcr.io/<owner>/` when
   `governance.github.app.owner` is set; the policy's pattern, the policy's message and the
   governance plane's `EHOS_IMAGES_ALLOWED` are all made from it, and the chart always sets the
   variable. A governance plane started without it checks no prefix, and logs so at start;
   admission still bounds what runs.
2. **It refuses an image the installation would not run**, as `image_not_allowed`, recorded in the
   audit record, naming the prefixes the installation allows and that an operator adds one with
   `ehosctl upgrade --allowed-image-prefix`: when a build is registered, when a deployment is asked
   for, and when a promotion is requested and approved. The check is made in the decision that
   deployments and promotions share, so a promotion, whose approval does not pass through a
   deployment's request, is checked again: a prefix removed since its candidate was deployed stops
   it before the cluster refuses its pods. The console's deployment form previews with the same
   check.
3. **A pipeline is narrowed to its own repository.** When the caller is a pipeline, an image on
   `ghcr.io` must also be `ghcr.io/<the token's repository, lowercased>`, or under that path
   followed by `/`, at build registration and at a deployment it asks for. The refusal is
   `image_not_allowed`, naming the repository. An image on another registry the operator allows is
   bounded by the operator's list alone, since no other registry's names follow GitHub's. A person,
   and a deployment of a build a person asks for, are not narrowed: the build was narrowed when its
   pipeline registered it.
4. **The chart allows `ghcr.io/<owner>/`** when `governance.github.app.owner` is set, a GitHub
   login that the chart checks and lowercases. `ehosctl` writes it only when `--github-app-owner`
   named the organization, never for an app GitHub made under a person's account, and says that the
   organization's images run in every environment; it keeps it on upgrade as it keeps the app's
   client id. When a new app replaces one of another owner, `ehosctl` moves the old
   `ghcr.io/<owner>/` into `environments.allowedImagePrefixes`, so no pod running from it is refused
   when it is made again, and prints it with the command that removes it.

This amends [D-55](0055-operator-realises-environments-and-deployments.md): the admission policy's
prefixes also hold the GitHub App owner's, and the governance plane checks an image against them
before it decides a deployment.

### Consequences

- Good, because a deployment of an image the installation would not run is refused in the request
  that asks for it, with the prefixes and the command, not ten minutes later with no reason.
- Good, because an installation made with `ehosctl install --github-app --github-app-owner <org>`
  runs the applications that organization builds from the template with no prefix given by hand.
- Good, because a pipeline can no longer register or deploy another repository's image on `ghcr.io`,
  and the rule rests on GitHub's token, so it follows a renamed repository by itself.
- Good, because the admission bound is still set by the operator alone; nothing the governance plane
  stores widens it.
- Bad, because the narrowing is a rule of the governance plane, not of the cluster: a compromised
  governance plane, or someone who creates pods in an environment's namespace directly, is bounded
  by the installation's prefixes, not by a repository. Accepted: the namespace is shared by an
  environment's applications, and the governance plane holds what the narrowing is made from.
- Bad, because a person is not narrowed: someone who may deploy an application can still run any
  image under the installation's prefixes, as before. Accepted: the narrowing rests only on what
  GitHub vouches for, and a person's deployment carries nothing GitHub signed.
- Bad, because applications whose pipelines run in one repository, such as a monorepo, share its
  images.
- Bad, because a pipeline on `ghcr.io` that publishes under another name than its repository (not
  the template's) is refused after the upgrade, and the template's register step fails its job on
  the refusal. Mitigation: the refusal names the repository the image must be under; a person can
  deploy the image meanwhile.
- Bad, because a pipeline that pushes to another registry the operator allows is not narrowed.
- Bad, because a secret's rotation and a utility service copied into a preview make new
  deployments of an image already decided, without the check: after a prefix is removed, they stall
  as before, and the operator's return to the last available spec does not help, since it runs the
  same image.
- Bad, because removing a prefix, an operator's own or an old owner's, leaves pods running from it
  unable to be made again after a drain, a crash or a scale-up, until it is given back. Moving an
  old owner's prefix into the operator's list keeps it allowed until the operator removes it, and an
  organization renamed on GitHub leaves its old prefix allowed; ehosctl cannot see either.
- Bad, because an installation without `--github-app-owner`, or made before this, records no
  owner, so it gains no default: its operator gives the prefix with `--allowed-image-prefix`.
- Neutral: the GitHub App owner's prefix admits every image of that organization in every
  environment to a person, as an operator's prefix for it does today; and every installation keeps
  `ghcr.io/empoweredhouse/`, so a person may deploy any of EmpoweredHouse's images, EHOS's own
  among them, as before.

### Confirmation

- The tests of build registration, deployment and promotion refuse an image outside the
  installation's prefixes as `image_not_allowed`, at a promotion's request and at its approval,
  and accept one inside; the tests of a pipeline's registration and deployment refuse a `ghcr.io`
  image outside the token's repository, accept `ghcr.io/<repository>` and
  `ghcr.io/<repository>/x`, and refuse `ghcr.io/<repository>-x` and `ghcr.io/<repository>x`.
- One table of images is held both to the chart's pattern and to the governance plane's match, so
  the two cannot drift; `Ehos.Installation.from_env!/1`'s doctests read the list.
- The chart's unit tests (`deploy/charts/ehos/tests/operator_admission_test.yaml` and those of the
  governance plane's environment) show `governance.github.app.owner` in the policy's pattern, in its
  message and in `EHOS_IMAGES_ALLOWED`, and a malformed owner refused.
- ehos-tools' tests of `ehosctl install --github-app` and `ehosctl upgrade` write
  `governance.github.app.owner` only with `--github-app-owner`, keep it, and move an old owner's
  prefix into the operator's list when a new app replaces it.

## Pros and cons of the options

### 1. Widen

- Good, because no operator configures anything for an application, ever.
- Bad, because anyone who may set a trust can make the cluster run images from any GitHub account,
  and a compromised governance plane can do the same by writing one: the operator no longer bounds
  what runs, which reverses D-55's bound.

### 2. Narrow everyone by the trusts' names

- Good, because a person is narrowed too.
- Bad, because a trust's name is typed by a person and never compared with GitHub's: a typo or a
  renamed repository refuses every build of the application, and turns its CI red at the upgrade.
- Bad, because a pipeline of one trusted repository may still register another's image.

### 3. Narrow a pipeline by its token's repository

- Good, because it rests only on what GitHub signs, follows renames, and narrows the case the
  incident was about, a pipeline publishing images.
- Bad, because a person is not narrowed, and other registries are not.

### 4. Narrow in admission too

- Good, because a pod made outside EHOS in an environment's namespace is narrowed too, to the
  environment's applications.
- Bad, because its parameters come from the governance plane, and the shared namespace makes them a
  union of the environment's applications.
- Bad, because it needs the operator, the chart, the policy and the cluster tests changed, for
  little against the actor it targets.

### 5. Check in the operator at realisation

- Good, because it covers every path that makes a deployment, rotations and copies included, from
  the chart's own list.
- Bad, because the operator realises a deployment after the decision is committed, so it cannot
  refuse the request that asked for it. Kept as a possible addition, not a replacement.

### 6. No narrowing

- Good, because it is the least work, and the owner's prefix and the refusal fix the incident.
- Bad, because within one organization a pipeline may run any image of it.

### A. Owner prefix in ehosctl only

- Good, because it is one change, in ehos-tools.
- Bad, because once written, the owner's prefix is indistinguishable from an operator's, and
  nothing says where it came from.

### B. Owner prefix in the chart

- Good, because the prefix is shown as the GitHub App owner's, and the policy's message and
  ehosctl's summary can say so.
- Bad, because it is two changes, in eh-os and ehos-tools.

## More information

Decided under [#2557](https://github.com/EmpoweredHouse/eh-os/issues/2557),
[#2558](https://github.com/EmpoweredHouse/eh-os/issues/2558) and
[#2559](https://github.com/EmpoweredHouse/eh-os/issues/2559); the plan is
[images-an-environment-runs.md](../plans/images-an-environment-runs.md), whose "Red team" section
holds the report that changed it: narrowing by the token's repository rather than the trusts'
names, pipelines alone, `ghcr.io` alone, the owner only when it is an organization, and an old
owner's prefix kept on a new app. Builds on
[ehos-tools#1647](https://github.com/EmpoweredHouse/ehos-tools/pull/1647), which lets the operator
give more prefixes and refuses a registry without a path.

Revisit when an application needs a pipeline's image under another name than its repository, when a
registry other than `ghcr.io` needs narrowing, or when environment namespaces stop being shared by
applications, which would let admission enforce the narrowing.
