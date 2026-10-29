# Promotion to production

<!-- generated: concept promotion -->

**Maturity:** [Built](../../evidence/stage-8.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-108](../../adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md), [D-119](../../adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md), [D-128](../../adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md), [D-129](../../adr/0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md), [D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md), [D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md), [D-151](../../adr/0151-a-requested-promotion-is-mailed-to-the-nearest-of-the-people-it-waits-for-never-to-its-requester.md)

**Known gaps:** [G-16](../../ADR.md#g-16), [G-17](../../ADR.md#g-17)

<!-- /generated -->

Production is reached only by **promotion**, an application's first version included ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)). A
change is deployed to an ephemeral environment of its application first. What runs there is a
**candidate**, and a promotion takes that same image, by its digest, and that same manifest to a
production environment once the application's process owner has approved it. A deployment straight
to production is refused.

## A candidate

A candidate is a deployment that is running in an ephemeral environment that belongs to its
application. Its data is on a resource that serves non-production, the chart's `trial` instance by
default ([D-108](../../adr/0108-the-chart-installs-a-second-postgresql-instance-trial-for-non-production-environments-so-a-candidate-has-a-database-to-run-on.md)), so trying it touches nothing of production's.

A candidate is named, beside its digest, by where it came from: the GitHub run whose token its
pipeline exchanged, as that token names it, or the commit and ref the person who deployed it
stated, shown as theirs ([D-129](../../adr/0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md)). A candidate with neither is shown by its
digest alone. The name is read by whoever approves, and decides nothing: what is approved is the
digest.

A promotion's review links to GitHub's comparison of what production ran when it was asked for and
the candidate, `/compare/<in force>...<candidate>`, when both name a commit GitHub's token gave, of
one repository; otherwise it says which side names none. The link is built from those two names
alone, never from a stated one, and is part of production's side of the review
([D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).

## A promotion

A promotion is a record of its own, with its own states: requested, then approved, refused or
withdrawn.

1. **Requested** by a person who may deploy the application in that production environment. A
   pipeline and an agent cannot request one. The request names the candidate and the production
   environment and records the digest and the manifest. It is refused, with the reasons, when
   production would refuse that deployment today, the authority it needs aside. One request
   waits per application there. The same person asking again for the same candidate gets the
   request already waiting. A request someone else made is withdrawn only when the new one names
   it as the one it replaces, and the console asks first; one of the person's own, or one
   production has moved past, is withdrawn by the newer request
   ([#649](https://github.com/EmpoweredHouse/eh-os/issues/649)).
2. **Approved** by a person holding `ehos.release.approve` in that production environment: the
   process owner role, bound on the application, on that environment or on the whole platform, or
   the administrator role. The process owner role is refused in an environment that is not
   production, where it would approve nothing
   ([`Ehos.RoleBindings`](../../../lib/ehos/role_bindings.ex),
   [#554](https://github.com/EmpoweredHouse/eh-os/issues/554)). Approving decides the deployment to production again, in full: the same digest
   and manifest, the collision checks with what production runs now, production's own secrets. If
   the candidate's authority differs from what production has in force, an application's first
   promotion included, the approver must also hold `ehos.application.register`, and such a
   promotion waits only for someone who holds both
   ([D-119](../../adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)). The requester must still be able to deploy.
   The request and the approval are refused when the candidate would stop publishing a name
   another application there subscribes to, unless the request breaks it on purpose, with a
   reason; then it waits only for someone who may approve the promotions of both applications ([D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md),
   [#725](https://github.com/EmpoweredHouse/eh-os/issues/725)).
3. **Refused**, with a reason, by the same people; or **withdrawn** by the requester, by anyone who
   may deploy there, or by EHOS when its candidate is no longer running.

Each step is recorded under the person who took it, and the approval with the deployment it made.
Two withdrawals are not: one EHOS makes because its candidate is gone is recorded under no person,
even when a person's removal of the environment caused it, and one made by a newer request is
recorded only on that request.

## What a promotion checks

Each check runs when the promotion is requested and again when it is approved, unless the table
says otherwise. The approval decides production's deployment under the lock every deployment to
that environment takes, so it sees what was decided there before it. A failed check refuses the
request or the approval, and a refused approval leaves the promotion requested.

| Check | What it protects | Decided by |
| --- | --- | --- |
| The candidate still runs in an ephemeral environment of its application | What is promoted is what was tried | [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md) |
| The same image, by its digest, and the same manifest as the candidate's | A rebuilt image of the same version never slips in ([FM-26](../../TESTING.md#environments-and-promotion)) | [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md) |
| Production would take the deployment today: its names, its bindings to resources, its secrets | Nothing is discovered broken once it runs ([FM-23](../../TESTING.md#environments-and-promotion), [FM-28](../../TESTING.md#environments-and-promotion)) | [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md) |
| At the approval: the version in force is the one at the request | The approver decides against what production runs now | [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md) |
| At the approval: the approver may approve there, may register the authority too when it changes, and is not the deployer or requester when four eyes is on | Who may put what in production | [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-119](../../adr/0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md), [D-128](../../adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md) |
| At the approval: the requester may still deploy there | The deployment made is theirs | [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md) |
| No application there reads a name the candidate stops publishing, unless the request breaks it on purpose and the approver may approve the reader's promotions too | Another application in production keeps the facts it reads ([FM-27](../../TESTING.md#environments-and-promotion)) | [D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md) |

What the checks leave out (whether the image serves what its manifest declares, the fields a reader
uses, and applications that declare nothing) is in [what stays interim](#what-stays-interim). Each
refusal, by its code, is in [promotions-api.md](../../promotions-api.md).

## Who is told

A promotion waits for the people who may approve it, and they learn of it in two ways
([D-151](../../adr/0151-a-requested-promotion-is-mailed-to-the-nearest-of-the-people-it-waits-for-never-to-its-requester.md)):

- **In the console**, under **Approvals**: the promotions waiting for the signed-in person, by the
  rules above, and nothing else. A process owner, who may hold nothing else, reaches them only
  there. The promotions themselves, asked for and decided, are on each application's page, under
  **Candidates and promotions**.
- **By mail**, when the installation sends it: a request that makes a promotion mails, once it has
  committed, the nearest of the people it waits for, never its requester nor someone who has never
  signed in. Only those who may approve it on the application or its environment are mailed; the
  holders at the whole platform, such as an administrator, are mailed instead only when nobody
  nearer, the requester included, may approve it. The message names the application, the
  environment and who asked, and links to the review. Asking again for the same candidate sends
  nothing, and a message that cannot be sent changes nothing.

## Four eyes

An installation may turn four eyes on where it is installed: then neither the person who deployed
the candidate nor the one who requested the promotion may approve it. A new installation runs
without it, so an installation of one person promotes on its own; an installation that had it
keeps it through an upgrade or a reinstall, and where the chart cannot tell what an installation
had, it is on ([D-128](../../adr/0128-four-eyes-on-promotions-is-off-unless-an-installation-turns-it-on-and-an-installation-that-had-it-keeps-it.md)).
A pipeline's deployment counts as the person it acted for
([a deployment's own identity](deployment-identity.md)). Each approval records whether four eyes
was on, and whether the approver was the deployer or the requester. A governance server that
starts with four eyes changed records it in the audit record (`installation.four_eyes`, with what
it was), and the Installation page says whether it holds and since when
([#749](https://github.com/EmpoweredHouse/eh-os/issues/749)).

Four eyes counts people, not who wrote the code: a run of a pipeline counts as the person who
started it. A secret the candidate uses, set in its environment or its environment template by
someone else, rotates the candidate, and the rotation keeps its deployer: whoever set the secret is
in the setting's record and the rotation's, never the deployer
([`Ehos.Deployments.rotate/3`](../../../lib/ehos/deployments.ex),
[the test](../../../test/ehos/promotions_test.exs), [#559](https://github.com/EmpoweredHouse/eh-os/issues/559)).

## What is not a promotion

Two changes reach production without one ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)):

- **rotating a secret**, which keeps the promoted image and changes only a value
  ([secrets](secrets.md));
- **activating a version of the application manifest without a deployment**, which changes what the
  application's roles grant, not its code, and needs `ehos.application.register`.

A rollback is a promotion, of a candidate made from the earlier version.

## What stays interim

D-105 names how what runs departs from the target, which is D-16's build stage ([D-16](../../ADR.md#d-16)):

- **A promotion trusts the trial, not a verification.** Nothing checks that the running image serves
  what its manifest declares; the approval page says so.
- **The collision check covers names, not fields.** A reader is protected by the names and versions
  it declares it subscribes to; a field it reads, removed by its publisher, is not checked, and an
  application whose deployments send no graph documents is neither checked nor protected
  ([D-132](../../adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)).
- **An approval is of a deployment's digest and authority**, not of a version of a contract, which
  has no lifecycle of its own yet ([G-17](../../ADR.md#g-17)).
- **A rollback takes the full path**, through an ephemeral environment and an approval.

A candidate made from a **build** its application's CI registered is named by its commit's title,
author and time, as the run stated them beside what GitHub's token named, and a promotion's review
lists, under the comparison and within production's side, the commits the candidate's run stated
between production's commit and its own
([D-146](../../adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)).
Until the template's pipeline registers its builds ([builds as records](../../plans/builds-as-records.md),
step 7), most candidates are deployed from files: one a person deployed without stating a commit is
shown by its digest alone, and its review lists no commits.

## Where what runs falls short

- **`ehosctl deploy` does not state a person's commit and ref yet**; EHOS's API takes them
  ([EmpoweredHouse/ehos-tools#362](https://github.com/EmpoweredHouse/ehos-tools/issues/362)).
- **`ehosctl` cannot request or approve a promotion yet**; the console and EHOS's API do
  ([EmpoweredHouse/ehos-tools#246](https://github.com/EmpoweredHouse/ehos-tools/issues/246)).
- **The process owner role can be bound in a non-production environment**, where it approves nothing
  ([#554](https://github.com/EmpoweredHouse/eh-os/issues/554)).

## Where the detail is

The calls, their states and refusals: [promotions-api.md](../../promotions-api.md). Who holds which
platform role: [roles and capabilities](../authority/roles-and-capabilities.md).

Part of [Operation](../operation.md).
