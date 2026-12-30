---
status: proposed
date: 2026-12-23
decision-makers: [Emil]
consulted: [D-07, D-26, D-31, D-33, D-39, D-40, D-43, D-57, D-64, D-105, D-119, D-123, D-134, D-145, D-149, D-154, D-175, D-212, D-214, D-247, D-265, D-266, G-19, "RFC 7523", "RFC 7638", "RFC 5869", "the design of EI's integration with EHOS, 8 December 2026"]
---

# D-260 · A recipient outside the installation reads the views production applications export and their domain feed through a role of EHOS of its own, each read decided and recorded by EHOS

Amends [D-07](../ADR.md#d-07), [D-26](0026-one-image-two-roles.md),
[D-31](0031-roles-and-the-union-credential.md), [D-33](0033-credential-format-and-keys.md),
[D-39](0039-audit-record-of-platform-decisions.md),
[D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md),
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)
and
[D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md);
extends
[D-145](0145-a-credential-refused-before-a-route-decides-and-a-workload-s-refused-reads-of-the-people-are-recorded-up-to-60-a-minute-and-past-that-refused-unrecorded.md);
narrows [G-19](../ADR.md#g-19). None of them is rewritten.

## In short

The company's intelligence product, Empowered Intelligence (EI), needs the data of the company's
applications and a description of their business. Today, no system outside the installation can
read an application, and EHOS gives no key to a system. With this decision, EHOS runs a new part of
its own, the role `ei`. A system that EHOS gives a key, a recipient, reads through it. It reads the
views that an application's own code marks, and a description of that application's business.
Nothing leaves of an application that marks no view. EHOS decides and records each read. A person's
identifier leaves only as a pseudonym. Whoever approves a promotion sees what leaves. To give a key
needs an Enterprise license.

## Context and problem statement

EI needs two things from the applications EHOS runs: the data in their views, to count and answer
questions, and a description of the business of their domains, to understand the rules. The
design of the integration (8 December 2026) decided on EI's side that EI reads, every night, from
every production application of an installation, with one address and one key. It decided that a
personal field is blocked unless the application's team says otherwise, and that a person's
identifier leaves as a pseudonym made with a key EHOS keeps. It left one decision to EHOS: how such
a reader reaches the applications at all.

It also decided that a view leaves unless the team blocks it. That was reversed on 29 December 2026,
before any release: a view leaves only when its contract marks it. "What leaves of an application"
says what follows from that here.

Four things in EHOS stand in the way:

- **EHOS calls no route of an application, and holds no credential with which it could call one
  as itself** (D-123, its driver 3). D-214 lets the `mcp` role call applications, but always with a
  person's own credential.
- **No principal is a system outside the installation.** D-07 names five kinds; none fits a reader
  that is no person, no agent (no owner whose grants bound it), no workload and no deployment
  identity. An application's verifier knows only a person's credential.
- **EHOS issues no key to anyone outside**, and D-214 rejected a pasted token.
- **EHOS keeps nothing joined from the graph documents** (D-123's title and driver 5), but the
  description of a domain must be published once per activation and never change after EI read
  it.

G-19 leaves "any gateway" and "exposure outside the installation" open.

## Decision drivers

1. Each application's engine decides each call, as for any other caller
   ([D-43](0043-verifier-as-built-authorizes-in-the-engine.md)).
2. What leaves is what the application's code and its promotion said leaves: no setting outside a
   deployment widens it
   ([D-105](0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md),
   [D-154](0154-the-authority-in-force-in-an-environment-changes-only-with-a-deployment-and-nobody-puts-a-registered-version-in-force-by-hand.md)).
3. Nothing that faces the internet holds the database, OpenBao, the signing key or the cluster's
   API (D-149, D-214).
4. EHOS alone can rotate and revoke a key, and a revocation takes hold at the next read.
5. Each read is a row of EHOS's audit record, naming the reader.
6. A person's identifier never leaves in the clear, and a pseudonym stays the same for a recipient
   until someone renews it on purpose.
7. Standard protocols, and the libraries EHOS already uses.

## Considered options

Where the reader reads:

1. Routes of the governance plane.
2. A role of EHOS's image of its own.
3. Each application's own export route, opened to the internet.

How the reader proves itself:

- A. OAuth `client_credentials` with `private_key_jwt`, the key made by EHOS.
- A′. The same, the key made by the reader.
- B. An opaque API token, hashed at EHOS.
- C. `client_credentials` with a client secret.
- D. Mutual TLS at the ingress controller.
- E. The reader's own OIDC tokens, exchanged.
- F. The client assertion sent straight to the role.

What the reader is:

- (i) A new kind of principal.
- (ii) An agent.
- (iii) A workload of no application.

What leaves of an application that marks no view:

- a. Nothing.
- b. Each view that its team did not block, and the business description always.
- c. The business description alone.

Which edition it is in ([D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)):

- I. All of it in the Community edition (CE).
- II. A recipient is given access in the Enterprise edition (EE); everything else is in CE.
- III. As II, and every read is refused from the day the license lapses.

## Decision outcome

Chosen: **a role of its own (2), `private_key_jwt` with a key EHOS makes (A), a new kind of
principal (i), nothing of an application that marks no view (a), and access given in EE (II)**,
because they keep every driver above and D-212's rule of a lapse. The governance plane still calls
no application. The engine decides each read. The reader holds no long-lived secret that EHOS
stores, and the part that faces the internet holds nothing that opens the database.

### The `ei` role

- A role of EHOS's image (D-26), started by `EHOS_ROLE=ei`, which the chart runs as a Deployment
  of its own, with at least 2 replicas, at `https://ei.<host>/`, and only when the installer turns
  it on. It has no connection to EHOS's database, no access to OpenBao, no signing key and no
  access to the cluster's API.
- Its network rule admits, of the cluster's pods, only the ingress controller's. It lets the role
  reach DNS, the governance plane's internal listener and the ingress controller. A network rule
  cannot tell one host from another, so through the ingress controller the role reaches every
  address it serves, the console, EHOS's API, the `mcp` role and the data gateway included, as the
  `mcp` role does (D-214). It holds no credential that the console, EHOS's API, the `mcp` role or
  the data gateway accepts.
- **The internal listener has a third caller** (D-149, D-214). Each caller reaches its own routes
  alone, on a database pool of its own, so one caller's traffic does not take another's
  connections. The role's routes: the catalog, a read of a view's rows or of a document view's
  documents, the domain feed and the current description.
- The role holds two keys from Secrets: the pseudonym key, and the key that seals its cursors. The
  chart makes each one where the installer names no Secret (`existingSecret`), so one setting turns
  the role on. It keeps the pseudonym key across upgrades and an uninstall, and the recovery kit
  holds a copy. The chart may make that key because the governance plane pins its fingerprint, as
  "Reading an application" says: a key made again is refused, and gives nobody a new pseudonym in
  silence.
- The role limits the requests of each recipient, and how many it holds open at once. The
  governance plane bounds each recipient's reads apart from it, at 600 a minute on each of its
  nodes. A caller whom EHOS has not named yet is limited by its address at the ingress controller,
  since the role would ask EHOS about each made-up token. The chart sets that limit, `ei.rateLimit`,
  to 20 requests a second in bursts of 40.
- The role's API is versioned in its paths (`/v1/`), and described by an OpenAPI 3.1 document the
  role serves.

### The recipient

- **A sixth kind of principal, a recipient**: a system outside the installation that reads. No
  role binding names it. Which views and fields it may read is fixed by the export documents in
  force in production environments, so its reach changes only with a deployment (D-154). The
  domain feed and the current description of an application are open to every recipient while its
  deployment in force there exports a view, and to none otherwise. EHOS renders them from the
  deployment's graph documents, which the application's team writes, and does not check what they
  say. This amends D-07 and D-31.
- A person with the platform capability `ehos.ei_recipient.manage` adds, lists and removes
  recipients and their keys. Only the installation administrator's role holds it; no role a company
  can give holds it. A recipient keeps its id across its keys. EHOS's API and the console do
  this; `ehosctl` will.

### The key and the credential

- A recipient's key is an Ed25519 key pair. EHOS makes it and gives the private half once, in a
  key file (`ehos.ei_key/v1`), and does not keep it. EHOS keeps the public half, with its RFC 7638
  thumbprint as its `kid`, and an end at most 365 days away. A recipient has at most 2 live keys,
  for rotation.
- The recipient proves itself at EHOS's token endpoint with the client credentials grant and an
  assertion signed by a live key (RFC 7523), as a workload does
  ([D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md)). The assertion names its
  key (`kid`), and EHOS checks it against that key alone, and takes each assertion once. The
  recipient gets a D-33 credential of ten minutes whose audience is the role's address, with an
  empty `cap`, its `client_id` and the key it signed with (`ehos_key`). No application and no
  route of EHOS's API accepts that audience. This amends D-33 with a fourth audience.
- The role sends each request to the governance plane, which checks that credential, checks that
  the recipient and the key are live and the key not past its end, decides and records. A removed
  key or recipient stops its reads at the next request.

### What leaves of an application

- **A view leaves only when its contract marks it**, with `ei:` on the read model. The export
  document lists the marked read models and no other. An application that marks none has no export
  document, and nothing of it leaves: no view, no description of its business, and not its name in
  the role's catalog. Its team has nothing to decide, and nothing to change.
- **The business description leaves with the first view, and stops with the last.** EHOS refuses an
  export document of which no view leaves. So one check, whether the deployment in force has an
  accepted export document, decides the views and the description.
- **The description is of the whole application, not of its views.** It lists each query, with its
  description, who may ask it, its rules and the titles of its examples, also when no contract marks
  the read model that the query reads. No row of that read model leaves, and the role's catalog does
  not name it.
- **While EHOS refuses a deployment's export document, no view leaves, and no description.** The
  catalog still names the application, with its version, as `paused`, so a recipient can tell it
  from one that stopped its export. It does not give the reasons, because they quote the document.
- **The deployment in force decides, from its approval on**, also while it rolls out. If the rollout
  fails, the deployment before it is in force again, and what that one exports leaves again.
- **The feed gives every item that it holds**, also those of deployments from before the first
  export and from a pause. EHOS writes the feed inside, whether it leaves or not. The current
  description tells the same business, and a reader that starts with it, as EI does, never asks for
  the older items. A feed cut at the first export would need a rule for each pause too, and one for
  a first export that changes nothing for the business, since that deployment makes no item.

### Reading an application

- For a read of a view, the governance plane issues **a credential that names no person**: `sub`
  the recipient, `aud` the application in that environment, `cap` one capability reserved for the
  export query, `ehos_export`, which no role grants and EHOS issues to nobody else, and a scope
  (`scp`, [D-40](0040-queries-in-the-contract-with-scope.md)) that binds it to the one view read,
  and for a page of documents also to the document views whose titles the page can show, `act`
  the role, and `ehos_subject_kind` `recipient`. Its name has no dot, so no declared
  capability can equal it. It lives 60 seconds, and never past the recipient's own credential. This
  amends D-33 and D-123: EHOS issues a credential with which a role of its own, never the
  governance plane, calls an application. The application's engine decides the call and records it.
- Only production environments
  ([D-57](0057-several-production-environments-and-resources-apart.md): there may be several),
  which a deployment reaches only by a promotion; only a deployment in force that carried an
  accepted export document; only the views that document lists. A utility service carries none
  ([D-175](0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md):
  it has no contract).
- The role checks each value against the schema that the export document gives its field, and
  withholds a page that fails. It puts a pseudonym in place of each value the document marks as an
  identifier of a person or of an entity. A field's schema follows a restricted meta-schema that
  EHOS owns, so no place where a person's identifier can sit stays unmarked.
- The role reads and checks each answer of an application in a process of its own, bounded in work,
  in time (5 seconds) and in memory (96 MiB). Past a bound it refuses that read alone, so what one
  application answers never stops a replica, and the reads of the others with it.
- What the role decides after the governance plane recorded the read, a page withheld or an
  application's refusal, is in the role's log, with the read's record and the credential's `jti`.
  The audit record says what EHOS allowed, which is never less than what left.
- **Pseudonyms** are `p<generation>_` and the first 128 bits of HMAC-SHA256(k, `[domain, id]` as
  compact JSON) in base64url. k is HKDF-SHA256 (RFC 5869) of the pseudonym key, with the salt
  `ehos-ei-pseudonym` and the info the recipient's id followed by the generation. `domain` is
  `ehos/person` for the id of one of EHOS's people, which the export document marks with a reserved
  subject, one domain across the installation; and `<environment>/<application>/<subject>`
  otherwise. Each id that nobody typed in one application shares the reserved subject `untyped:id`,
  so its tables join. This form is part of the decision: a recipient keeps pseudonyms for years, so
  a change of it is a new generation for every recipient.
- The governance plane keeps one fingerprint of the pseudonym key per installation, which the first
  read pins, and refuses every read when the role's differs. So a lost or regenerated key fails
  loudly, and does not give every person a new pseudonym. A new key is taken only by an
  administrator's recorded act, which renews every recipient's generation at the same moment. The
  act names the key that the role offered at the last read, and no other. It asks for no license,
  because it lets out nothing more. A fingerprint stays pinned from the first read on, so a pod that
  still runs with the replaced key is refused and cannot pin it again. The act does not take a
  replaced key either: an administrator who sees such a pod's key would give every recipient new
  pseudonyms for nothing. So a lost key that is found after the act stays unused. A read takes the pinned key and its
  recipient's generation from one statement, so no pseudonym of one generation is made under the
  key of another.
- After a renewal, a recipient must read every view whole. Its rows of before hold pseudonyms of the
  older generation, and a read by changes would leave them. The role cannot tell, because `since` is
  a date the application gave. So the catalog names the generation, and the reader compares it.
- The role seals the application's cursor, bound to the recipient, its pseudonym generation, the
  environment, the application, the view and its format; in a read by changes, also to the date
  of the first page.
- **A read by changes.** A reader can send back the date that the application gave its last
  finished read of a view. The application answers the rows changed since, and the keys of the rows
  that left the view. The role checks each removed key against the schemas of the view's key fields
  and gives it the pseudonym of the row's key, so the reader finds its row. An answer whose first
  page gives no date is no answer to the date: the reader reads the view whole.
- **A read of documents.** A document view is also read as documents: each row as a person reads
  it, with a title, a date, the view's label and each field that leaves with its label and unit. It
  is always read whole, so a `since` is refused. An enum shows its member's label.
- **The date and the units come from the export document, not from the application's page.** A
  document view can name one of its fields as its date: when what a document tells of happened, such
  as the day of a visit. The field is one date or one timestamp that leaves as it is. It may be
  personal, because only its own document shows it. A field's schema says what its numbers count, in
  `x-ehos-contract-unit`, such as `cents`. The role adds both to the page. Nobody converts a value,
  so a recipient that sums or orders values reads the unit and the date beside them.
- **The export document says when a view's documents are speech**, such as the transcript of a call:
  the view's `medium` is then `transcript`, and the catalog gives it to the recipient. People who
  talk revise what they said, agree in passing and drop ideas, so a recipient that reads speech as a
  written text takes as settled what nobody settled. Only the author of the contract knows which one
  a document is. Documents with no medium are written texts, and a recipient that does not know a
  medium reads the documents as written texts. The medium changes no row and no page.
- **A reference in a document** shows the title of the document it refers to only where one
  exportable document view is keyed by that entity, and its title is a field that leaves as it is
  and is not personal. The governance plane names those titles to the role with the grant.
  Elsewhere the reference shows its id. A reference to a person is always its pseudonym, whatever
  the application sent there.
- The role checks each attribute against its field's schema as a person reads it, and refuses an
  attribute of a field that does not leave. It refuses a title where the view's title field gives
  none, and a key or a title that is not what the document's own attributes show. Where a view has
  no title field, or its value is null, the title is the document's key, its parts joined by `/`.
  Where an id is itself free text, the role cannot tell a title from an id: there only the
  application holds the rule of titles. For the same reason, a title that is a reference is not
  compared with its attribute, which can show another title.
- **No recipient gets identifiers in the clear.** If one ever needs them, a field leaves plain
  only because its application's export document says so and a promotion's review showed it
  (driver 2), never because of a setting of the recipient.

### The export document

- `ehos.ei_export/v1`, which ehos_contract writes from the same commit as the image. The pipeline
  sends it as a part of `ehos.bundle/v4`, with a build or a deployment. EHOS keeps it once per
  application, by digest, with the build or the deployment that brought it, and a deployment of a
  build carries the build's, as it does the assistant document (D-214).
- EHOS reads it strictly. **A refused document refuses neither the build nor the deployment**: EHOS
  keeps the reasons and shows them inside, and while that deployment is in force, no view and no
  description of the application leaves. A field whose way out EHOS does not know leaves nothing,
  and while a deployment is in force, EHOS does not use an older one's document. A deployment
  without one exports nothing. A client that sends a bundle to an EHOS that does not know v4 sends
  v3, without the part.
- A promotion's review shows, value by value, what the candidate would let out that production does
  not, what stops leaving, and what leaves another way: a value is a leaf of a field's value, so
  one field can leave partly as pseudonyms and partly as it is. The same name here is the same
  field and the same path inside it. A value can become another one under the same name: its
  contract type changes, or the entity it refers to, or, where it leaves the same way as before,
  whose pseudonym it leaves as, whether a person writes it, or whether its contract says what it
  names. The review then shows the old value as one that stops and the new one as one that starts.
  While its view keeps its read model, a value that left as a pseudonym and now leaves as it is
  always shows as that one change. A value that moves to another path, such as an identifier that
  was the field `f` and is now `f.id`, stops at the one and starts at the other. A view follows the
  same rule: when another contract or another read model stands behind its name, the old view
  stops, and the new one starts right after it. A view that starts or stops shows each of its
  values, so whoever approves can compare the two, also where the view's table got another name. A
  contract that gets another id, or a read model that gets another name, over the same table is such
  a view, though the team changed nothing else, and its personal values then widen authority as
  below; a new name of the contract's module alone changes nothing here. The review says on each
  side whose pseudonym a value is, and that the one of a person of EHOS is the same in every
  application. It marks the personal
  values whose block the team overrode, the values a person writes, which the contract marks, and
  the identifiers whose contract does not say what they name, and it says when a view starts or
  stops being read as documents. It also says when the business description starts to leave, with
  the first view, and when it stops, with the last: whoever approves the promotion decides that
  too. Whoever may approve the promotion decides it (D-105), and the approval is bound to
  production's export document as it was when the review was asked for, as it is to the assistant
  document.
- A promotion that starts to export a personal value, or that lets any value out as it is that was
  a pseudonym for recipients, widens authority
  ([D-119](0119-approving-a-promotion-that-puts-another-authority-in-force-needs-the-right-to-register-it-and-it-waits-only-for-whoever-holds-both.md)):
  whoever approves it also holds `ehos.application.register` there. When another read model took a
  view's place, each personal value of the new one starts, so it widens.
- **What was a pseudonym for recipients** is read from the export document of the last deployment
  that was active there and brought one, and from those of the deployments decided after it, also of
  one that failed, because recipients could read by it while it rolled out. So a deployment without
  an export between the two is no way around the rule, and one that failed counts until another with
  an export is active. The activations of deployments say which were active. An identifier was a
  pseudonym when one of these documents let out as one any identifier of its entity, or of an entity
  with the same subject, in whatever view, field or path; or when it let out as one the value at its
  own place, which is the view's name or its read model, the field and the path. So a new name for
  the view, its read model or the field, or a second view beside the first, is no way around it
  either. A document that let the value out as it is, at the same place of the same read model, does
  not count for that value. The review shows such a value as one that was a pseudonym, and says when
  it starts to leave from this view, field and path. When recipients have more than one pseudonym of
  the identifier, it names the one of a person of EHOS, which is the same in every application. The
  approval reads these documents again. So where another deployment brought one after the review and
  failed, the approval can need the right although the review did not say so.
- That leaves two ways open, and the review shows each as a value that starts. An identifier whose
  contract does not say what it names is known by its place alone: one that was a pseudonym at `f` and
  leaves as it is as `f.id`, or from a view whose table got another name and whose contract or read
  model did too, widens only when its field is personal. A new name for the table alone is no way
  around the rule. And an identifier is not known again when none of these documents let it out at
  all, such as when its view did not leave then, or when its entity got another name since.
- While a view keeps its read model, two changes of a value show in the review and do not widen.
  The value that production lets out as it is now leaves as a pseudonym, also when it is now marked
  personal: less of it leaves. Or it already leaves as it is, and the contract now marks it
  personal: the same data leaves, and the mark only tells the truth about it. EHOS knows the same
  value by its type and its entity. So two values of one type that refer to the same entity, or to
  none, and have the same marks, such as two texts or two numbers, are one value to it under the
  same name, also when they leave as they are, and the review cannot show that one took the other's
  place. Where the new one is personal and the old one was not, the review shows only the new mark,
  and that does not widen.
- The export document describes only the fields that leave. So a field that starts to
  leave because its contract no longer marks it personal shows in the review as one that starts,
  not as personal.
- A field whose exit EHOS does not know leaves nothing, but the kept document still holds it, and
  no review showed it leave. So whoever teaches EHOS a new exit lets such a field out only from a
  document kept after that change, which a promotion brings to production. Its review compares
  the field as one that starts, also where production's older document holds it. A document
  already in production never lets it out.
- **Released together.** The pull request that adds the role serves
  `/schemas/ehos.bundle/v4.json`, and a client takes that schema as the promise that a build takes
  the export document. Every export document in production was shown by a promotion's review only
  once the review shows it. So the pull requests that let a build keep the document, and that
  show it in the review with the stricter approval, are in the same release of EHOS as the role.

### The domain feed

- EHOS records each activation of a deployment in production in the transaction that makes it
  active, after it supersedes the older ones, so the activations are numbered in the order they
  commit. After the commit, a bounded renderer outside the deployment's path writes, from the graph
  documents EHOS already keeps
  ([D-134](0134-a-deployment-also-carries-its-contracts-and-process-modules-graph-documents-and-the-console-opens-an-application-s-domain-from-the-landscape-drawn-from-that-deployment.md)),
  the whole business description the first time, and then what changed since the last activation
  the feed described. An activation that changes nothing for the business makes no item.
- The renderer is ehos_contract_graph, in parts of at most 30 rules and 12,000 bytes; each part
  says how many words of the application it defines. Of five sizes EI tried, this one was the
  best. One language model graded all of them, and it was lenient: so the comparison of the sizes
  holds, and the single grades do not. In the live run of 23 December 2026, two language models,
  each alone, found 4 of 85 statements still wrong, and none missing or joined. Three of the four
  came from clipped sentences and undefined trade words in the application's contract; the fourth
  was a plain mistake of the model. Each item names the digest of the renderer that wrote it. When
  the graph documents that differ between the two activations were kept under different schemas, the
  item is whole, so a moved pin is never read as a change of the business. After such a move, the
  first change of each document kept under the old schema is therefore written whole, and its later
  changes are not. A document kept before EHOS recorded the schema counts as kept under another.
- An activation that three attempts fail, on any node, or whose whole description would be larger
  than the role may answer, is marked failed. An attempt fails whatever stopped it, the render or
  the write of its item, so no application's documents hold back the feed of the others. The next
  item names in `since` the version it counts from. When two attempts at what changed failed, or
  gave more than the role may answer, the third attempt writes the whole description. Every later
  change is counted from the last activation described, whose documents a newer renderer can
  refuse, so without it one refusal would stop the feed.
- One render has 30 seconds and 64 MiB of memory, its binaries counted. At most five run at once on
  one node.
- EHOS keeps each item and never changes it. It serves the items as a feed per application and
  environment, up to the first activation that has no outcome yet, so a later item is never read
  before an earlier one. An item's name and its parts' ids never change.
- Beside the feed, the current description is written on read from the deployment that the newest
  item names, and kept by that item and the renderer's digest. A reader whose place the feed no
  longer holds, as after a restore, takes it whole and reads on after its item.
- This amends D-123's "keeping nothing joined": a written description is kept, because it must not
  change after it was read.

### What is recorded

Each recipient and key added or removed; each renewal of the pseudonym key, with both fingerprints;
each credential issued
to a recipient and each refused, within D-145's bound, which this extends with the recipient; and
**each request the governance plane decided**, allowed or refused, as `ei.read`, with what it
allowed to be read. D-39 gains a recipient as an actor.

A recipient or a key also gives a right that lasts, and an export document says what of an
application they read. So the database traces each change of the three, as [D-266](0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)
says. A change that no decision of EHOS explains is reported in the audit record. Someone who adds a
false decision in the same transaction gets no report, and the trace keeps the change. The trace
names a key by its `kid`, its recipient and its end, and never holds the public key. It names an
export document by its application and digest. When a deployment is made to name another export
document by hand, D-266 traces and reports the change, but not which document it named before.

### What a compromised `ei` role reaches

The credentials of the recipients that call it while it is compromised, for their ten minutes, and
with them, through the governance plane, the exported views and descriptions of production
applications, recorded under those recipients, **with each identifier in the clear**, since the role
puts in pseudonyms after it reads. The pseudonym key, with which it can tell who is behind each
pseudonym a recipient already holds. The cursor key. Through the ingress controller, every address
it serves.

It cannot read a field that an export document does not list, have the engine run any query or
command but the export decided for it, sign a credential, reach the database, OpenBao or the
cluster's API, or read anything without a recipient's credential. An application's own route,
outside its engine, that checks only that a credential is valid, and no capability, would admit a
system credential for its 60 seconds; ehos_contract's documentation says to check a capability.

### Community and Enterprise

- The feature in a license is `empowered_intelligence_export`, with the label "Export to Empowered
  Intelligence". EHOS asks for it with `Ehos.Licensing.require/1` inside the recorded decision,
  after the capability, and it shows as
  [D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)
  says while it is off.

| Action | Edition |
| --- | --- |
| Add a recipient, which makes its first key | EE |
| Add a key that ends later than every key the recipient ever had | EE |
| Add a key that ends no later, such as one that replaces a leaked key | CE |
| List the recipients, remove a recipient or remove a key | CE |
| Read, with a live key of a live recipient | CE: a read asks for no license |
| Bring an export document with a deployment, and the promotion's review and approval of it | CE, because they protect |

- **Why it starts in EE.** The export protects no team. It takes what all production applications
  hold to another product of the company, which is what an organization adds around its teams
  (D-212). A feature in a release of CE stays in CE as it was released, and only a new capability of
  it may be in EE ([D-265](0265-who-administers-ehos-day-to-day-decides-what-is-a-service-a-community-feature-stays-as-released-and-a-contribution-is-licensed-to-empoweredhouse-alone.md)).
  A feature in EE can move to CE. So the first release that has the role also has this check: in a
  release without it, access could be given in CE from then on.
- **When the EE license lapses, access already given holds until it ends or is removed.** A
  recipient reads until its last key ends, at most 365 days after that key was added. An
  administrator can still replace a key with one that ends no later, and remove keys and
  recipients. A key lives for at least a day, so the last day of the last key is the exception: a
  key leaked then can be removed, not replaced. A new recipient and a later end wait for a license.
- **An accepted cost: the access given covers the installation, not a list of applications.** An
  application that first exports after the lapse is read too, until the recipient's last key ends.
  Its export document came with its own promotion, which a person approved.

### What this does not decide

How EI keeps and uses what it reads, and who inside EI sees it: that is EI's design. Aggregates.
Reading environments other than production.

### Consequences

- Good, because the engine decides each read, and the application's record names the recipient.
- Good, because the governance plane still calls no application and holds no credential to one.
- Good, because a removed key stops at the next request, and each decided request is in the audit
  record.
- Good, because EHOS stores nothing secret of a recipient.
- Good, because a team that exports nothing pays nothing, and a view that nobody thought about stays
  inside.
- Bad, because a view that a team forgets to mark does not reach EI, and nothing tells EI that it
  exists.
- Bad, because the first view that leaves opens the description of the whole application, and the
  older items of its feed. An older item can name something that the team removed before it exported
  anything.
- Bad, because EHOS makes the recipient's private key, and holds it for the one answer that gives
  it. A governance plane compromised at that moment could keep it. A′, where the reader makes its
  key, avoids this, and was not chosen (16 December 2026): two steps for the administrator.
- Bad, because EHOS cannot tell health data from other data: what leaves is what an application's
  export document says. The company's processing agreement covers a recipient but not health data,
  and pseudonymised health data are still special-category personal data (GDPR, articles 4(5) and
  9). A view leaves only when its contract marks it. In such a view, the export drops a field
  marked personal, or puts in a pseudonym. The promotion's review shows what would leave, and a
  promotion that starts to export a personal value, or lets any value out as it is that was a
  pseudonym for recipients, asks for an approver who also holds `ehos.application.register` (D-119).
  A view about people's health whose fields are not marked personal leaves with the process owner's
  approval alone. This risk is accepted; its safeguard is human, the application's team and the
  approver, since a check in EHOS would need to know what health data is. The processing agreement
  must cover the recipient before the role is turned on.
- Bad, because whoever holds the pseudonym key and a list of identifiers can tell who a pseudonym
  is: the role, the installer, and a backup of the Secret.
- Bad, because the pinned fingerprint is in EHOS's database. If the Secret is lost and the database
  is restored from a backup older than the role's first read, nothing is pinned. The first read
  then pins the chart's new key, and a recipient that read after that backup gets new pseudonyms
  under the same generation, with no refusal. The copy of the key in the recovery kit avoids this.
- Bad, because a recipient can read for up to 365 days after the license lapsed, new applications
  included, as "Community and Enterprise" says.
- Bad, because one of EHOS's people has one pseudonym in every application for a recipient, so the
  recipient can join what each application says about them. That is what EI's design wants, and it
  is personal data all the same.
- Bad, because an erasure in an application does not reach what a recipient already read: EHOS
  stops letting out what the application erased, and what the recipient already took stays with
  it, out of EHOS's reach. This risk is accepted.
- Bad, because someone who holds the password of EHOS's database can add a recipient with a key of
  their own, and read from outside the installation what every production application exports.
  D-266 reports it, unless they add a false decision beside it, and does not stop it.
- Bad, because each read waits for the governance plane.
- Bad, because the recipient's private key lives in EI's settings. A leak is bounded by the key's
  end, its removal, and the reads recorded under it.
- Bad, because the 64 MiB of a render hold less than a deployment may bring, 32 MiB of graph
  documents. Measured on 29 December 2026 with copies of two example contracts of ehos_contract, a
  render held the whole description of 192 documents, 4.3 MiB in all, and not of 240, 5.4 MiB. It
  held the change between two sets of 104 documents, 2.3 MiB each, and not of 120, 2.7 MiB. Past
  the first bound, the feed of an application gets no new item, and the console says why. Past the
  second alone, each deployment that carries other documents gives an item with the whole
  description, also when nothing changed for the business.
- Bad, because the feed is a second copy of what the graph documents say, frozen by the renderer
  of its day.
- Bad, because the renderer is pinned to a commit of ehos_contract that is not released yet; its
  pin moves to the release before this is accepted.
- Neutral: G-19's "any gateway" is narrowed to this one reader; the exposure of an application's
  own routes outside the installation stays open.

### Confirmation

These tests would fail if the decision stopped holding:

- the recipient, its keys and its credential: `test/ehos/ei_recipients_test.exs`,
  `test/ehos_web/sign_in/ei_recipient_token_test.exs`,
  `test/ehos_web/controllers/ei_recipient_controller_test.exs`;
- a recipient or a key added by hand reported, and what EHOS decides about them not:
  `test/ehos/ei_recipients_trace_test.exs`, `test/ehos/repo/rights_trace_test.exs`;
- the license that a new recipient and a later end need, and that a removal, a replacement and a
  read do not, with the license on, missing, not started and lapsed: "the Enterprise license" in
  `test/ehos/ei_recipients_test.exs` and `test/ehos_web/controllers/ei_recipient_controller_test.exs`;
- each request decided and recorded, no view and no description given out of an application that
  exports nothing or whose export is paused, the credential of 60 seconds, the recipient's bound
  and the pinned fingerprint: `test/ehos/ei_reads_test.exs`;
- the role's routes, its refusals and its limits: `test/ehos/ei/endpoint_test.exs`,
  `test/ehos/ei/open_api_test.exs`;
- the cursor: `test/ehos/ei/cursor_test.exs`; the pseudonyms: `test/ehos/ei/pseudonyms_test.exs`;
  each value against its schema, and a read by changes: `test/ehos/ei/view_page_test.exs`,
  `test/ehos/ei/views_test.exs`;
- the documents, their titles, dates and units, and their references:
  `test/ehos/ei/document_page_test.exs`, `test/ehos/ei/documents_test.exs`, and "the titles a
  document can show" in `test/ehos/ei_export/document_test.exs`; the grant and the credential of a read of documents:
  `test/ehos/ei_reads_test.exs`, "a read of a document view's documents";
- the export document, refused without the deployment or the build, and its field schemas:
  `test/ehos/ei_export/document_test.exs`, `test/ehos/ei_export/field_schema_test.exs`,
  `test/ehos/ei_export/keeping_test.exs`, `test/ehos_web/controllers/deployment_documents_test.exs`,
  `test/ehos_web/controllers/build_export_test.exs`, `test/ehos/builds/expirer_test.exs`;
- the approval bound to production's export document, the review of what starts and stops
  leaving, and the stricter approval of a field marked personal: `test/ehos/promotions_test.exs`,
  "an export document"; `test/ehos/ei_export/changes_test.exs`, whose property is that a document
  compared with itself changes nothing; `test/ehos_web/live/promotions_live_test.exs` and
  `test/ehos_web/controllers/promotion_controller_test.exs`;
- the domain feed: `test/ehos/domain_feed_test.exs`, `test/ehos/domain_activations_test.exs`;
- the internal listener's callers: `test/ehos_web/internal/router_test.exs`;
- the chart, and the pseudonym key that it makes and keeps: `deploy/charts/ehos/tests/ei_test.yaml`,
  `deploy/charts/ehos/tests/ei_wiring_test.yaml`;
- the whole read on a cluster: `test/cluster/recipient_reads_test.exs`; the local cluster's
  certificate for the role's name: `test/cluster/local_ca_test.exs`, which fails until
  ehos_platform's policy `ehos-local-ca` admits that name;
- the renewal of the pseudonym key: `test/ehos/ei_reads_test.exs`, "the pseudonym key", which also
  holds that a replaced key is refused and pinned by no pod;
  `test/ehos_web/controllers/ei_pseudonym_key_controller_test.exs` and
  `test/ehos_web/live/ei_recipients_live_test.exs`.

## Pros and cons of the options

### Where the reader reads

- **(1) Routes of the governance plane.** Good, because nothing new runs. Bad, because it puts an
  internet-facing data path in the process that holds the database and the signing key, and makes
  the governance plane call applications, against D-123.
- **(2) A role of its own.** Good, because the part that faces the internet holds nothing that opens
  the database, as the `mcp` role (D-214). Bad, because each read waits for the governance plane,
  and the role holds the pseudonym key.
- **(3) Each application's export route opened to the internet.** Good, because there is no hop.
  Bad, because each application would verify a new kind of credential, put in pseudonyms and
  record reads; EHOS would see none of it, and G-19's exposure would be decided per application.

### How the reader proves itself

- **A. `private_key_jwt`, EHOS makes the key.** Good, because EHOS's token endpoint, its replay
  store and D-33 credentials exist and are tested; EHOS stores nothing secret; a stolen credential
  lives ten minutes; the record names the client. Bad, because EI signs an assertion and exchanges
  it before it reads, and EHOS holds the private half for one answer.
- **A′. The same, the reader makes the key.** Good, because EHOS never sees a private key. Bad,
  because EI's administrator makes a key and gives EHOS its public half: two steps.
- **B. An opaque API token.** Good, because it is one header. Bad, because it is a long-lived bearer
  secret in logs, proxies and EI's settings, a credential format beside D-33, and the pasted token
  D-214 rejected; a rotation needs both sides at once.
- **C. A client secret.** Good, because it is simple for EI. Bad, because EHOS's token endpoint
  takes no client secret today, EHOS would store a shared secret, and it leaks as B does.
- **D. Mutual TLS.** Good, because there is no token. Bad, because it needs a CA to run, client
  certificates on a shared ingress controller, and certificates to rotate.
- **E. EI's own OIDC tokens.** Good, because EHOS stores no secret. Bad, because EI has no issuer,
  and EHOS would trust another product's signing key.
- **F. The assertion straight to the role.** Good, because it is one hop fewer. Bad, because the
  role would check signatures and keep a replay store without a database.

### What the reader is

- **(i) A new kind of principal.** Good, because its reach is the export documents in force alone,
  and no role binding can widen it. Bad, because each place that knows the kinds of principal
  learns one more.
- **(ii) An agent.** Bad, because an agent's grants never exceed its owner's, and a reader of every
  application has no owner who holds all of them; no agent holds a credential.
- **(iii) A workload of no application.** Bad, because a workload is an application's, and its
  credential would be taken by applications as one of their own.

### What leaves of an application that marks no view

- **a. Nothing.** Good, because a team says in its contract what leaves, and forgetting it lets out
  nothing. Good, because an application that nobody connects needs no decision and no migration.
  Bad, because EI learns nothing of such an application, not that it exists.
- **b. Each view not blocked, and the description always.** Good, because EI gets everything with
  no work of the team. Bad, because a view that someone forgets to block leaves by mistake, and
  what a recipient read cannot be taken back. Bad, because each application pays, also one that
  nobody connects: a decision for each free text, and a migration for each table. This was the
  first design.
- **c. The description alone.** Good, because EI can say which applications it could read. Bad,
  because a team that chose to let nothing out lets out the rules of its business.

### Which edition it is in

- **I. All of it in CE.** Good, because the role serves the company's own data to a recipient the
  company chooses. Bad, because access given to a recipient would then stay in CE, as it was
  released (D-212, as D-265 amends it).
- **II. Access given in EE.** Good, because it follows D-212's rule: a lapse stops what widens and
  breaks no nightly read. Good, because everything that protects stays in CE. Bad, because a
  recipient reads on after the lapse, until its last key ends.
- **III. As II, and every read refused from the day of the lapse.** Good, because access ends with
  the license. Bad, because D-212 says that access given before a lapse holds until it ends or is
  removed, and the refusal of D-247 tells the administrator that what the feature set up still
  holds.

## More information

Decided under [#2870](https://github.com/EmpoweredHouse/eh-os/issues/2870). Emil decides whether
to accept this record.

What is built: the recipients and their keys through EHOS's API and the console, which also show
what each application in production lets out, the role and its chart, the export
document taken with a build or a deployment, the promotion's review of it and the stricter
approval of a field marked personal (D-119), the views read whole and by changes, the documents of
a document view, the domain feed, and the renewal of the pseudonym key. What is not built: a new
generation for one recipient alone, and `ehosctl`'s commands for recipients.

The export document and the renderer are ehos_contract's:
[ehos_contract#819](https://github.com/EmpoweredHouse/ehos_contract/pull/819) and
[ehos_contract#809](https://github.com/EmpoweredHouse/ehos_contract/pull/809).

Revisit when a second external reader wants another shape, or when reads must not wait for the
governance plane.
