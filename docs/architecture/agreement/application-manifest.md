# The application manifest

<!-- generated: concept application-manifest -->

**Maturity:** [Built](../../evidence/stage-11.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-32](../../adr/0032-application-manifest.md), [D-38](../../adr/0038-manifest-schema-and-digest.md), [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md), [D-48](../../adr/0048-manifest-names-are-at-most-63-characters.md), [D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md), [D-75](../../adr/0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md), [D-76](../../adr/0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md), [D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md), [D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-154](../../adr/0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md), [D-220](../../adr/0220-a-label-also-refuses-a-character-a-font-may-draw-as-nothing-but-the-emoji-selector.md)

**Known gaps:** [G-17](../../ADR.md#g-17)

<!-- /generated -->

The **application manifest** is how an application tells EHOS what it is: what it **offers**, its
capabilities, its roles and the events it publishes, generated from its contracts ([D-32](../../adr/0032-application-manifest.md), [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md)); and, from its second version, what it
**needs**, carried unchanged from its `ehos.yaml` ([D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)), with the events its contracts subscribe
to. EHOS never reads the contract's code. It reads what is made from it: the application manifest,
the graph documents and the assistant document
([what EHOS reads](generated-outputs.md#what-ehos-reads)). Only the manifest says what may be granted.

## How it is made and submitted

The application's pipeline generates it from the contracts and the `ehos.yaml` of one commit, and
publishes it beside the image that commit built. It is submitted with that image when the
application is deployed, or alone, to register a version ahead of a deployment.

## What EHOS does with it

- **Reads it strictly.** A key it does not know, a name too long, a label with a character a person does not see,
  or a document too large is refused, with its reasons, before anything is stored ([D-38](../../adr/0038-manifest-schema-and-digest.md),
  [D-75](../../adr/0075-a-label-is-at-most-256-characters-and-holds-no-control-or-format-character.md),
  [D-220](../../adr/0220-a-label-also-refuses-a-character-a-font-may-draw-as-nothing-but-the-emoji-selector.md)).
  Every name it declares is held to the same bound as the application's own, so whatever a manifest
  may declare, EHOS can store and bind
  ([D-48](../../adr/0048-manifest-names-are-at-most-63-characters.md)).
- **Gives it two identities.** EHOS computes them itself, from a canonical form, and never takes them
  from the sender ([D-38](../../adr/0038-manifest-schema-and-digest.md), [D-76](../../adr/0076-the-authority-form-leaves-out-a-capability-s-process-and-the-manifest-s-contracts.md)):
  - the **manifest digest**, of the whole document, which names the version;
  - the **authority digest**, of its authority as a review shows it: the application's name, its
    capabilities and its roles, each with the roles its holders may grant when it names any, as a
    review lists them. It also covers the hosts outside that the application names, and the events
    it publishes and subscribes to ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-41](../../adr/0041-integration-events-publish-consumes-and-inbox.md),
    [`authority_form/1`](../../../lib/ehos/applications/manifest.ex)). Two versions that differ only in what the
    workload runs with, its ports, its health or its database, share it.
- **Reads which roles a role may grant.** A role may name the other roles of its application its
  holders may grant. The generator writes this from an actor's `may_grant:`, and EHOS grants under
  it through the application ([D-112](../../adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md),
  [who may bind](../authority/roles-and-capabilities.md#who-may-bind)).
- **Keeps every version.** A version is never deleted, so the record keeps naming what was in force.
- **Puts one version in force in each environment.** A deployment puts its manifest's version in
  force with it, and nothing else does, so the authority in force is the one built with the code
  that runs. What a credential grants in that
  environment is read from the version in force, so a role binding to a role the version in force
  does not offer grants nothing.

## Who may change what it grants

Submitting a version needs `ehos.application.register` on the application, or on the whole
platform for a new application. A deployment whose authority digest differs from the one in force,
a first one included, needs it in that environment as well. The
application's administrators, the administrator role and the registrar role hold it; the platform
operator role does not, and a pipeline holds it in its application's ephemeral environments while
its person does. A deployment that keeps the authority digest stores its version and puts it in
force with `ehos.application.deploy` alone.

In production, a deployment comes only by promotion, approved by the process owner
([promotion](../operation/promotion.md)), so a promotion is the only change of what is granted
there.

## What stays interim

D-52 and D-105 name how what runs departs from the target, in which the image is booted and checked
against the manifest before a promotion: until then, nothing checks that a manifest describes the
image beside it, and the pipeline publishing both from one commit is the only guard.

An environment where a person put a version in force by hand, before
[D-154](../../adr/0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md) removed that, keeps it until its next deployment, and its code
and its authority can differ until then; the application page's Roles tab marks it.

## What EHOS cannot check

- **Who wrote it.** A manifest written by hand is accepted as one generated, if it is valid.
- **That it matches the image.** EHOS records the image's digest and both of the manifest's, and
  checks nothing between them ([D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)); promotion approves that pair as it is.
- **What it informs.** The engine's version, and the contracts it was made from when a manifest
  names them, are carried for people to read, and decide nothing.

## Where what runs falls short

- **An approval is of a deployment's digest and authority**, not of the contract version behind it
  ([G-17](../../ADR.md#g-17)).

## Where the detail is

Its schema, versions, submitting one and its refusals: [manifest.md](../../manifest.md),
[refusals.md](../../refusals.md). Listing and reviewing versions:
[versions-api.md](../../versions-api.md).

Part of [The agreement](../agreement.md).
