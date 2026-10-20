---
status: proposed
date: 2026-10-20
decision-makers: []
consulted: []
---

# D-129 · A deployment is named by the commit its pipeline ran at, as GitHub signed it, and a person's by what they state; the digest stays its identity

## Context and problem statement

The console names every version of an application's code by its image digest,
`sha256:489fe61d400f`. On 20 October 2026 the installation administrator, reading taxvision's
page, could not tell from the digests which candidate was which, which commit a promotion would put
in production, or what an earlier deployment in "Before" had been. A digest is the right identity:
what a process owner approves and what production pins is the digest
([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)),
and nothing else names exactly those bytes. It is not a name a person reads. Step 4 of the
[console clarity plan](../plans/console-clarity.md) shows a version by where it came from, and the
question is where that name comes from and what EHOS trusts it for.

Three sources exist. A pipeline deploys as its application's deployment identity, after exchanging
GitHub Actions' token
([D-110](0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md));
that token is signed by GitHub and names the repository, the ref, the commit (`sha`) and the run,
and `Ehos.DeploymentIdentities.Exchange` already records them. An image may carry the OCI
annotations `org.opencontainers.image.revision` and `org.opencontainers.image.version`, which
whoever built it wrote. And a person deploying with `ehosctl` knows the commit of their checkout.

## Decision drivers

- What is approved and pinned stays the digest: a name must never be what a decision binds to.
- A name says who vouches for it. One GitHub signed and one a person typed are not the same claim,
  and the console must not show them alike.
- No new path from the governance plane to the outside: it reaches no registry today. It only
  parses an image's reference (`Ehos.Cluster`); the workloads' pods pull images, with the pull
  credential the chart gives the operator (`Ehos.Operator.Environment`).
- The template's pipeline, which most applications use, gets a name without anyone doing anything.

## Considered options

1. The digest only, as today.
2. The deployer states the source with the deployment: `ehosctl deploy` sends the commit and the
   ref of the checkout or of the CI job, and EHOS shows them as stated.
3. EHOS reads the image's OCI annotations from the registry, by digest, when it is deployed.
4. A pipeline's deployment is named by the commit, ref and repository of the GitHub token it was
   exchanged with, which GitHub signed; a person's deployment by what they state, shown as stated;
   the digest stays the identity.
5. EHOS verifies a build provenance attestation (SLSA, as GitHub's artifact attestations sign it)
   that binds the digest to the commit it was built from.

## Decision outcome

Chosen option: **4**, because it names most deployments with a claim EHOS already verifies, adds
no path to the outside, and keeps a person's statement apart from a signed one; option 5 is the
stronger binding and stays open for later.

- A deployment made with a credential from a pipeline's exchange keeps that exchange's repository,
  ref, commit and run. The credential names its exchange, so the deployment finds it; nothing the
  pipeline sends in the request is taken instead.
- A deployment a person makes may state a commit and a ref (`ehosctl deploy` sends its checkout's,
  when it is clean). It is kept as stated by them.
- The console and the API show the name beside the digest, everywhere a version of the code is
  listed (candidates, promotions, "In force", "Before"), saying which kind it is: "commit `3f9c2a1`
  on `v1.4.0`, run 812 of `owner/taxvision`, signed by GitHub", or "commit `3f9c2a1`, as stated by
  `ada@example.com`". A tag is shown when the ref is one. Without either, the digest alone, as today.
- A promotion keeps its candidate's name, so production shows where its image came from.
- The digest stays what is approved, pinned and compared. Nothing is decided on the name.

### Consequences

- Good, because a deployment from the template's pipeline is named by a commit GitHub signed,
  without a change to the pipeline.
- Good, because the governance plane reaches nothing new: the claims are those it verifies already.
- Good, because a reader sees who vouches for a name, so a typed commit is not mistaken for a
  checked one.
- Bad, because GitHub signs the commit the job ran at, not that the image was built from it: a
  pipeline that deploys an image another run built is named by its own commit. The template's
  pipeline builds and deploys in one job, so the two are the same there; the console says "the
  commit its pipeline ran at", not "built from". Option 5 is what would close it.
- Bad, because a person's statement can be wrong or false. It is shown as theirs, and it decides
  nothing.
- Neutral: an existing deployment keeps no name; only those made after this is built have one.

### Confirmation

- A test that a deployment made with a pipeline's credential carries the exchange's commit, ref,
  repository and run, and that a commit sent in the request by that pipeline is not taken instead.
- A test that a person's stated commit is shown as stated by them, and that a promotion and its
  production deployment keep the candidate's name.
- A test that approving, pinning and the collision check compare digests only, whatever the name
  (D-105's tests, unchanged).

## Pros and cons of the options

### 1 · The digest only

- Good, because nothing changes and nothing can be misread.
- Bad, because the problem stays: no one can tell candidates, promotions or earlier deployments
  apart without looking the digest up elsewhere.

### 2 · The deployer states the source

- Good, because it is small, and works for a person and a pipeline alike.
- Bad, because a pipeline's statement would be as unchecked as a person's, though EHOS holds a
  signed one for the same run.

### 3 · OCI annotations read from the registry

- Good, because the name travels with the image, whoever deploys it.
- Bad, because the governance plane would reach the registry, with credentials for private ones
  such as `ghcr.io`, which it does not today.
- Bad, because an annotation is what whoever built the image wrote: no more checked than option 2.

### 4 · The pipeline's signed commit, a person's stated one

- Good, because the common case is named by a claim GitHub signed and EHOS already verifies.
- Good, because the two kinds are kept and shown apart.
- Bad, because the signed commit is the job's, not the image's build (above).

### 5 · A verified build provenance attestation

- Good, because it binds the digest to the commit it was built from, the strongest claim on offer.
- Bad, because EHOS would verify Sigstore bundles and their certificate chain, for which hex.pm
  lists no package (searched on 20 October 2026), and fetch attestations from the registry or
  GitHub, a new path out.
- Bad, because every application's pipeline would have to produce one.

## More information

Decided under [#772](https://github.com/EmpoweredHouse/eh-os/issues/772) (Console clarity,
step 4).

Revisit when an application's image is deployed by a run other than the one that built it, or when
a maintained library lets EHOS verify a build provenance attestation: then option 5 can name a
deployment by the commit it was built from.
