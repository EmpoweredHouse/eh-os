# Builds, registered before they are deployed

<!-- generated: concept builds -->

**Maturity:** [Built](https://github.com/EmpoweredHouse/eh-os/pull/1221) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md), [D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md), [D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md)

<!-- /generated -->

The target is that every version an application's pipeline builds is known to EHOS by the commit it
came from before anyone deploys it, and that a deployment is one commit's files rather than an image
and a manifest someone paired
([D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)):

- **A build is a record of its own**, of one application. It holds the image by its digest; the
  bundle `mix ehos_contract.bundle` wrote beside it ([bundle.md](../../bundle.md)): the manifest's
  bytes, the graph documents, kept once per application as a deployment's are, and `bundle.json`'s
  digest; who registered it and when.
- **Who vouches for each name stays apart.** A pipeline's build takes the repository, ref, commit,
  workflow, run and attempt from the exchange that issued its credential, as GitHub signed them
  ([a deployment's own identity](deployment-identity.md)), never from the request. A commit's
  title, author and time, a pull request's number and title, and the commits before it are what the
  run read from its checkout: kept as stated, their form checked, never their truth, so none of
  them can read as another value or as a label. A person may register a build too, every name of it
  stated by them.
- **Only an image the installation runs.** A build whose image the installation's registries would
  not admit is refused when it is registered, naming them, by the same pattern the chart writes
  into the image policy ([D-237](../../adr/0237-ehos-refuses-an-image-the-installation-would-not-run-narrows-a-pipeline-s-image-to-its-own-repository-and-the-chart-allows-the-images-of-the-organization-that-owns-the-github-app.md), `Ehos.Images`, `test/ehos/images_test.exs`). Within those registries, a pipeline's image on
  GitHub's registry is held to the path of the repository GitHub's token names, lowercased, as the
  template publishes it: `ghcr.io/<owner>/<name>` or under it after a slash, refused otherwise,
  naming that path (`Ehos.Images.within_repository?/2`,
  `test/ehos_web/controllers/build_controller_test.exs`). A person's build is not narrowed, since
  nothing GitHub signed names its repository, nor is an image on another registry, whose names do
  not follow GitHub's. The narrowing is the governance plane's rule alone: admission holds a pod
  to the installation's registries, not to a repository.
- **Registered by the pipeline, one per run attempt.** `POST /api/v1/applications/:name/builds`
  is the one route a pipeline's credential reaches beyond its application's ephemeral environments;
  registering reaches no environment. The same run attempt registering again gets the build it
  registered, and a different bundle from it is refused. At most 60 registrations a minute are
  taken on each node per application and ref, and 240 of the application, so a pull request's
  run spends its own ref's 60, not `main`'s; and a caller reads one registration's or deployment's parts at a time,
  a deployment identity four, so no one holds many bodies in memory at once
  ([builds-api.md](../../builds-api.md)).
- **Read by whoever reads the application's promotions**, newest first, by ref, on the
  application's Promotions tab, one row for each build with its step on the way to production
  ([D-235](../../adr/0235-an-application-s-builds-and-releases-are-one-tab-promotions-a-list-of-versions-each-with-its-step-and-the-one-action-for-it.md)),
  which leads to the deploy page for a build: its preview there, then its deployment. A person chooses there which build runs in an ephemeral environment: the tab
  shows where each build runs, and the deploy page can make the environment first
  ([D-156](../../adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md)).
- **Shown wherever a version is listed.** A candidate, a promotion's review, "Current
  deployment" and "Before" show a build-made deployment's build: what GitHub's token named, linked, and what the
  run stated, as text. A promotion's review lists, under GitHub's comparison and to whoever sees
  production's side, the commits the candidate's run stated between production's commit and its
  own ([promotion](promotion.md)).
- **Deployed by name.** A deployment names a build by its id, a commit or `latest` of a ref, which
  EHOS resolves among the builds GitHub's token named, never one a person stated. It is decided
  as one from the build's files is, keeps the build and its name, and a promotion carries both to
  production ([a deployment and its lifecycle](deployment-lifecycle.md)). The runtime role may lock
  no build's row, so a deployment and an expiry take the same lock of the build's own: the
  deployment waits for it, before it keeps the application's documents, and an expiry leaves a
  build another holds.
- **Kept while named, removed once unused.** A build a deployment names is kept for good. One no
  deployment names goes 30 days after it was registered, or as
  its ref's 51st unused one, so one ref's pushes never remove another's; its graph documents go with
  it unless a deployment or another build keeps them. The governance plane decides it on each node,
  as an ephemeral environment's expiry is ([ephemeral environments](ephemeral-environments.md)):
  a node takes a build no other node is removing and asks again whether it is due, and a document
  is removed only under a lock that whatever keeps the application's documents shares.

## Where what runs falls short

- **Deploying from files stays**, for an application built outside CI and for every client
  made before builds; such a deployment keeps D-129's name or none. A project the template made
  before its pipeline registered builds registers none until it is upgraded and its repository
  names the installation.
- **The binding between the image and the commit is the run's word**, as D-146 says: a workflow on
  an accepted ref can register any digest. A build provenance attestation would close it.
- **`main`'s builds lean on branch protection EHOS does not check**: a trust that accepts pull
  requests cannot also require the branch beside them to be protected, so only GitHub's branch
  protection keeps anything but a merged pull request, or an administrator's direct push, off
  `main` ([#1393](https://github.com/EmpoweredHouse/eh-os/issues/1393),
  [#1088](https://github.com/EmpoweredHouse/eh-os/issues/1088)).
