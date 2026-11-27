---
status: accepted
date: 2026-10-21
decision-makers: [Emil]
consulted: [D-16, D-20, D-41, D-67, D-98, D-105, D-119, D-123, "#725", "#685"]
---

# D-132 · A promotion is refused when it would stop publishing a name another application in that environment subscribes to, read from the graph documents its deployments carry

*Amended by [D-41](0041-integration-events-publish-consumes-and-inbox.md) (accepted, 27 November
2026, not built yet):* once EHOS grants subscriptions, the readers a promotion checks are also the
applications whose manifest in force there subscribes to a name of the candidate's application
(`needs.subscribes`), not only those whose deployments carried domain documents. A reader with a
grant and no documents is then checked like any other.

## Context and problem statement

[FM-27](../TESTING.md#environments-and-promotion) says: "A candidate that passed against Sales v2
is promoted where a reader still depends on Sales v1. The collision check runs again at promotion
and blocks it." It proves [REQ-04](../REQUIREMENTS.md#req-04), whose
[PE-04](../REQUIREMENTS.md#pe-04) asks that an incompatible change to a dependent application be
seen before it is deployed. Nothing in EHOS does it. Approving a promotion decides production's
deployment again as `Ehos.Deployments.deploy/5` does, against production's names, bindings and
secrets ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)),
and compares nothing a candidate publishes with what another application reads. Stage 8 closed with
FM-27 not met ([evidence](../evidence/stage-8.md)), and
[#725](https://github.com/EmpoweredHouse/eh-os/issues/725) holds it, marked critical.

[D-16](../ADR.md#d-16) names the collisions ([C-1](../ADR.md#c-1) to [C-5](../ADR.md#c-5)); FM-27 is
[C-4](../ADR.md#c-4), a reader left on a version its owner no longer publishes, which needs to know
who reads what. Until now EHOS knew nothing of it
([dependencies and collisions](../architecture/system/dependencies-and-collisions.md)). Since
[D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
it does: each deployment may carry its application's domain documents (`graph.v1`), which name
every name the application publishes a fact under and every name it subscribes to, and EHOS keeps
them with the deployment and carries them through a promotion and a rotation. A published name
carries its version (`sales.order_placed.v1`), and only the application whose name begins it may
publish it, which EHOS holds the documents to as they arrive. The documents hold no fields of what
is published, so they show C-4 and a publication gone, not [C-3](../ADR.md#c-3).

Two earlier records stand in the way. D-123 says its landscape only draws: "nothing is granted,
delivered or refused from it", and that checking a change against it is the reasoning across
applications [D-20](../ADR.md#d-20) puts in the edition for an organization. D-20 lists
"specification diff, conflict classes, impact analysis" in that edition. There is no such edition
in the code, so under D-20 as written FM-27 is not met by EHOS at all. This record decides where
the check takes its facts from, what it refuses and what it only says, and where the line of D-20
runs for it.

## Decision drivers

1. A promotion never breaks an application already running in that environment, on what EHOS can
   know: the reader's subscription is declared, and the candidate's publications are declared.
2. A refusal is about what this promotion changes, not about what was already missing, so an
   unrelated fix of the publisher is not blocked by a reader that went to production first.
3. One source of truth: the documents D-123 keeps, and nothing taken from them that could disagree
   with them.
4. Nobody learns through a refusal what they may not see of another application
   ([D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md),
   who sees what).
5. Honest about what is not checked: a field a reader uses, an application whose deployment sent
   no documents.
6. No application can hold another back for good by what its own pipeline declares.

## Considered options

Where the facts come from:

1. **The graph documents deployments carry (D-123).**
2. **Publications and subscriptions in the application manifest**, as
   [D-41](0041-integration-events-publish-consumes-and-inbox.md), proposed, would have them.
3. **What a running workload reports.**

Where the line of D-20 runs:

- **A.** The guard at a promotion, refusing what it breaks for a declared reader, is in the open
  edition; reasoning about a change before it is promoted (what it would break, across many
  applications, field by field) stays in the edition for an organization.
- **B.** All of it in the edition for an organization, as D-20 is written.
- **C.** All collision checks across applications in the open edition, D-20 narrowed to impact
  analysis and views.

When a promotion breaks a reader:

- **I.** Refused, and nobody overrides it.
- **II.** Refused, unless asked for as a break on purpose and approved by someone who may approve
  the reader's promotions too.
- **III.** A subscription counts only once its publisher has accepted it, as D-41 would grant one.

## Decision outcome

Chosen options: **"The graph documents deployments carry"**, **"A"** and **"II"**, because the documents
already arrive, are kept by deployment and carried by promotion, and say exactly what C-4 needs;
and because a platform that lets a release break a running application is not safe to run with two
applications, which D-20 itself says the open edition must not make hard; and because a reader
must not be able to hold its publisher back for good, while a break stays a decision of someone
answerable for both.

### What is compared

When a promotion of application **A** to an environment is requested, and again when it is
approved, EHOS takes:

- **What the candidate publishes**: the names published in the domain documents the candidate's
  deployment carries.
- **What A publishes there now**: the same, from A's latest `active` deployment in that
  environment, the one D-123's landscape draws.
- **Who reads A there**: for every other application with a deployment in that environment that is
  `active`, `pending` or `activating`, the names beginning with `A.` its documents subscribe to.
  A later deployment on its way counts as much as the one in force, since it will be in force
  without another promotion of A; one the operator gives up on becomes `failed`
  ([D-67](0067-a-deployment-fails-and-its-object-is-left-alone-by-the-operator-s-stall-marker.md))
  and stops counting.

A deployment counts as declaring nothing EHOS knows, and is treated as one that sent no documents,
when it carried no document EHOS read. Only A's domain named as the application publishes (D-123),
and EHOS does not learn which domain a skipped document describes: so A's deployment declares
nothing EHOS knows of what it publishes when it skipped a document of another version of the format
and carried no document of that domain.

Only production holds more than one application: an ephemeral environment holds its own
application alone ([D-98](0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)),
and production is reached only by promotion (D-105). So the check runs at a promotion and nowhere
else.

### What is refused

A name **N** is **broken by the promotion** when another application there subscribes to N, A
publishes N there now, and the candidate does not publish N. The promotion is refused, at the
request and at the approval. The way through is to keep publishing N beside its successor until no
reader subscribes to it, as two versions of a publication may be published side by side; or to
promote the reader onto the successor first.

When the documents do not say, the rule follows what EHOS can show:

| A now | The candidate | A reader of `A.…` there | Outcome |
| --- | --- | --- | --- |
| documents | documents | subscribes to N, A publishes N now, the candidate does not | refused |
| documents | no documents | subscribes to N, A publishes N now | refused: the candidate cannot show it still publishes N |
| no documents, or no deployment | documents | subscribes to N, the candidate does not publish N | said, not refused: EHOS cannot tell whether N is published now |
| no documents | no documents | subscribes to any name of A | said, not refused |
| any | any | subscribes to N and nothing of A publishes N now | said, not refused: the reader went first and waits, and this promotion changes nothing of it |

A reader whose deployments there carried no documents is not checked, and the promotion says so.

### Breaking a reader on purpose

A publisher's promotion can be stopped by a subscription it never agreed to: a reader's documents
may name any of A's names, and a reader whose team is gone, or whose pipeline is broken, will never
move to the successor. So a refusal is not the last word. A request may say that it breaks its
readers knowingly, with a reason; such a promotion waits only for a person who holds
`ehos.release.approve` there both for A and for every application whose subscription it breaks, as
one that puts another authority in force waits for whoever may also register it
([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)).
A process owner bound on the whole platform, or the administrator, holds both. The approval records
the reason and each broken name with its reader. Nobody approves it who could not approve the
reader's own promotions, so the break is decided by someone answerable for both sides; and since
they may approve the reader's promotions, the reasons name that reader to them, as they would to
someone who may open it. The readers a request breaks are kept on it, so the list of what waits for
a person's approval shows it only to whom may approve it; the approval checks again under the lock,
and is refused when it breaks a reader the approver does not hold the approval for.

### What is said, not refused

- the cases of the table above that are not refused;
- **the candidate as a reader**: a name the candidate subscribes to, of another application the
  person may open there, that this application does not publish there now; the reader-first order
  makes it legitimate;
- the applications the person may open there whose deployments carried no documents, or only
  documents of a version EHOS did not read (D-123), and so were not checked; and, once, without a
  count, that some application they may not open was not checked, when one was not.

They are worked out at the request and at the approval, and shown on both; the promotion's page and
the API work them out again for whoever reads them, under the same rule of who learns what.

### Who learns what

A reason names N, which begins with A's own name, and names each reader application the person may
open in that environment, under the rule D-123's landscape applies, or whose promotions there they
may approve; readers they may not are said once for N, as "an application you may not open there",
without a count. So a person who may deploy A learns that some application they may not see reads
N, which they need to understand the refusal, and nothing more of it.

The audit record of a request or an approval keeps the same: each reader the person who acted may
see by its application's id, and the others once for N, without a count. A holder of
`ehos.audit.read` on A reads it, and so does the person who acted, through their own activity
([D-39](0039-audit-record-of-platform-decisions.md),
[D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)),
so it names no more than the person was told. Who else reads A's subscription is in the readers'
own documents, which the landscape shows to whom may open them.

A list of reasons holds at most as many as a manifest's refusal does, then says that there are
more, without a number.

### Two decisions at once

Two promotions into one environment, of a publisher and of its reader, must not each pass a check
that did not see the other. Every deployment decided in an environment, an approval's included,
already takes that environment's lock first of its own locks (`Ehos.Deployments`), so the check runs
inside that decision, after the lock, and sees the deployment the other approval made. A request is
checked without it, as now, since its approval checks again.

### How the names are read

The names a document publishes and subscribes to are taken out of it once, when EHOS keeps it, and
kept beside it, one row for each name. A check is then a query of those rows for the deployments
that count, and decodes no document, whatever their number and size.

### The editions

This amends [D-20](../ADR.md#d-20): refusing a promotion that breaks a declared reader in force is in
the open edition, and so is saying, on that promotion, which names and readers it breaks. It reasons
about one change against the declarations in force, inside a decision EHOS already makes. What D-20
keeps for the organization's edition stays there: a specification diff field by field (C-3), impact
analysis of a change before it is promoted, conformance seen across applications, and a view across
applications of what changes would break. It also amends
[D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md),
which said nothing is refused from the documents and left that check to the organization's
edition: the landscape still only draws, and this check reads the same documents.

### What this record does not cover

- **A field a reader uses** (C-3): the domain documents hold none. It belongs to D-16's build stage
  and the *Safe change* stage.
- **Delivery.** Nothing carries a published fact between two applications yet
  ([G-16](../ADR.md#g-16)); the check protects the declared dependency, and will protect the
  delivered one with no change once it exists.
- **Taking an application out of production.** EHOS has no such action today; when one is built it
  is checked the same way, with the candidate publishing nothing.
- **Whether a document tells the truth.** The documents say what the pipeline says (D-123), and the
  trust is uneven: a publisher that claims a publication it does not make, or a reader that omits a
  subscription, harms only its own readers or itself; a reader that claims subscriptions it does not
  need can hold another application's promotions back, which "Breaking a reader on purpose" answers.

### Consequences

- Good, because FM-27 holds for every pair of applications that send their documents, with no new
  input from a pipeline.
- Good, because a rollback is a promotion (D-105) and is checked the same way: rolling a publisher
  back past a version a reader moved to is refused, unless someone answerable for both breaks it
  on purpose.
- Good, because a reader that goes to production before its publisher is not blocked, and neither is
  a fix of the publisher that changes nothing a reader subscribes to.
- Bad, because it rests on documents D-123 made optional: an application whose pipeline does not
  send them is neither protected nor checked. Mitigation: the promotion says which applications
  were not checked; whether the documents become required for production is left to a later record.
- Bad, because it checks names, not fields: a publisher that keeps `sales.order_placed.v1` and
  drops a field a reader uses passes. Mitigation: the promotion page says the check covers names
  and versions, not fields (PE-04's "limits of automated checking").
- Bad, because a reader can name a subscription to hold a publisher back. Mitigation: a break on
  purpose, approved by someone who may approve both.
- Bad, because a reader moved onto a name its publisher has just stopped is only said, not refused:
  the reader-first order cannot be told from it. Mitigation: the approval says it, naming the name.
- Bad, because EHOS keeps the names of each document a second time, beside it. Mitigation: they are
  taken from it when it is kept, never changed, and kept as long as it.
- Bad, because it amends two accepted records, D-20, which draws the line of the business, and
  D-123.
- Neutral: D-41, proposed, would grant publications and subscriptions from the manifest. If it is
  accepted, its declarations and the documents come from the same commit, and this check may read
  either; this record does not wait for it.

### Confirmation

None of these exists yet; each is written with the code that builds this decision, tagged
`@tag evidence: "FM-27"`:

- with application `sales` in production publishing `sales.order_placed.v1` and application `office`
  there subscribing to it, a promotion of a `sales` candidate publishing only
  `sales.order_placed.v2` is refused at the request and at the approval, its reason naming
  `sales.order_placed.v1` and `office`, and recorded as refused with `office`'s id; with `office`
  hidden from the requester, the reason says "an application you may not open there" once, and
  nothing in the answer, nor in the requester's own activity, names `office`, gives its id or
  counts its readers;
- the same candidate publishing both versions is promoted; and once `office`'s next deployment
  subscribes only to `v2`, so is the one publishing only `v2`;
- the same request made as a break on purpose, with a reason, is not approved by someone who holds
  `ehos.release.approve` for `sales` alone, and is approved by someone who holds it for both, the
  approval recording the reason, the name and `office`'s id; the list of promotions waiting for an
  approval shows it to the second and not to the first, whose reasons name `office`;
- a `sales` candidate with no documents is refused while `office` subscribes to a name `sales`
  publishes now; when `sales` in production sent no documents, or skipped the domain's document as
  another version, the promotion goes through and says it could not tell;
- an `office` subscription to `sales.invoice_sent.v1`, which `sales` has never published, refuses
  no promotion of `sales` and is said on it;
- an `office` deployment `pending` in production that subscribes to `v1` refuses the `sales`
  promotion as an `active` one would; a `failed` one does not;
- two approvals in one production environment, of `sales` dropping `v1` and of `office` taking it
  up, run concurrently and are decided one after the other: `sales` first, and `office`'s approval
  says nothing publishes `v1`; `office` first, and `sales`'s is refused;
- with two readers of a name hidden from the requester, the reason and the requester's activity
  read as with one; one application hidden and not checked is said once, as "an application you may
  not open there";
- the candidate's subscription to a name of an application the requester may not open is not said;
  to one they may open, it is;
- more reasons than `max_said` are cut there, the last saying there are more;
- a check over many applications' documents runs one query of kept names and decodes none;
- FM-27's row in [TESTING.md](../TESTING.md#environments-and-promotion) cites these tests.

## Pros and cons of the options

### The graph documents deployments carry

- Good, because they exist, are bounded and validated as they arrive, are kept by deployment and
  follow a promotion and a rotation (D-123).
- Good, because publisher and reader are both in them, each from its own commit.
- Bad, because they are optional and hold names, not fields.

### Publications and subscriptions in the manifest

- Good, because the manifest is required and strict, and D-41 would make the same declarations
  decide delivery.
- Bad, because D-41 is proposed and unbuilt, and its change of the manifest is a change of EHOS's
  interface and of eh-os-contract's generator; FM-27 would wait for both.
- Bad, because it would keep a second copy of what the documents already say.

### What a running workload reports

- Bad, because EHOS calls no application (D-123), and a workload that is down would report nothing,
  so a reader would be unprotected exactly when it is being fixed.

### A: the guard in the open edition

- Good, because the open edition can run two applications without one breaking the other, which
  D-20 says must not be made hard.
- Bad, because it moves part of what D-20 counts as reasoning across applications into the open
  edition.

### B: all of it in the edition for an organization

- Good, because D-20 stands as written.
- Bad, because that edition does not exist; FM-27 and REQ-04 stay unmet until it does, and the open
  edition lets a promotion break a running application.

### C: every collision check across applications in the open edition

- Good, because the line is simpler to state.
- Bad, because it gives away C-3 and impact analysis, the reasoning D-20 keeps for the organization,
  for a check this record does not need.

### I: no override

- Good, because no promotion ever breaks a declared reader.
- Bad, because a reader that subscribes to what it does not need, or whose team is gone, holds its
  publisher back for good, a rollback included; and the publisher's people may not even see whom to
  ask.

### II: a break on purpose, approved for both sides

- Good, because the way out exists and is a recorded decision of someone who may approve both.
- Bad, because a break is possible at all; it is named on the approval and in the audit record.

### III: a subscription accepted by its publisher

- Good, because nobody can be held back by a subscription they did not accept.
- Bad, because it needs D-41's grants, proposed and unbuilt, and a publisher would accept each
  reader before FM-27 could hold.

## More information

Decided under [#725](https://github.com/EmpoweredHouse/eh-os/issues/725), found in Stage 8's step 7
([#685](https://github.com/EmpoweredHouse/eh-os/issues/685)).
Emil accepted its first version on 21 October 2026, with the amendment of D-20, the refusal only
where EHOS can show a break, and the work run through #725 under the *Safe change* milestone. Its
review before the pull request then added the break on purpose, the check under the lock every
deployment takes, what a person who may not see a reader learns, and the names kept beside each
document; Emil accepted this version on 22 October 2026.

Revisit when D-41 is decided, when the documents become required for production, or when C-3 is
built at D-16's build stage, which may then check fields with the contract documents it has.
