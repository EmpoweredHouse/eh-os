# The promotions API

A version reaches production by **promotion**
([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)).

- **A candidate** is a deployment that is active in an ephemeral environment of its application,
  where people can try it.
- **A promotion** takes one candidate to one production environment. It waits until the
  application's process owner approves it.
- **The approval** decides production's deployment, from the candidate's image and manifest,
  against production's own names, bindings and secrets
  ([FM-23](TESTING.md#environments-and-promotion), [FM-26](TESTING.md#environments-and-promotion),
  [FM-27](TESTING.md#environments-and-promotion)).

These calls go through the same functions as the console, with the same capabilities and the same
audit record. `ehosctl promote` and `ehosctl approve` are built on them
([EmpoweredHouse/ehos-tools#246](https://github.com/EmpoweredHouse/ehos-tools/issues/246)). Set by
Stage 8's step 4 ([#515](https://github.com/EmpoweredHouse/eh-os/issues/515)).

**What an approval does not check.** Until D-16's build stage exists, a promotion trusts the trial:
the candidate was seen running and was approved by a person. EHOS has not verified that the image
serves the specifications its manifest names (D-105, "What stays interim").

## Calling it

- Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)).
- A body, where there is one, is `application/json`.
- At most 600 calls a minute reach these routes from one principal.
- A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
  [refusals.md](refusals.md).

## Who may do what

| Call | Needs |
| --- | --- |
| Listing candidates and promotions | `ehos.application.deploy`, `ehos.application.register` or `ehos.release.approve` anywhere in the application |
| Requesting a promotion | `ehos.application.deploy` for the application in that production environment |
| Approving or refusing it | `ehos.release.approve` there; approving also needs `ehos.application.register` there when the manifest's authority differs from the version in force ([P-6](TESTING.md#a1-the-nine-properties)), when the candidate opens to an assistant a capability that production hides, or when the candidate starts to let out a personal value, or lets out as it is an identifier that was a pseudonym for recipients ([below](#what-a-review-shows-of-the-export)) |
| Withdrawing it | Its requester, or `ehos.application.deploy` there |

- **The process owner.** `ehos.process_owner` holds `ehos.release.approve` alone, bound on an
  application or on an application in one production environment. `ehos.administrator` holds it
  too. `ehos.application_administrator` does not, and cannot bind it. A promotion that changes the
  authority in force there, opens a capability to an assistant, or widens what leaves to
  recipients also needs `ehos.application.register`. A process owner gets it from
  `ehos.registrar`, bound on the application in production (D-119).
- **Four eyes.** Where an installation turns it on, with its chart's
  `governance.promotion.fourEyes: true`, neither the candidate's deployer nor the requester may
  approve (`self_approval`). It is off unless turned on, and an upgrade keeps what the installation
  had (D-128). Every approval records whether four eyes held and whether it was a self-approval.
- **Only people.** A workload's credential is refused every call.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/promotions` | 200 `{"four_eyes", "candidates": [{"id", "environment", "image", "manifest_digest", "authority_digest", "by", "at", "addresses", "source", "build"}], "production": [names], "way": {name: {"at", "in_production", "known"}}, "promotions": [{"id", "state", "candidate_id", "environment", "candidate_environment", "image", "image_digest", "manifest_digest", "authority_digest", "in_force_digest", "reason", "break_reason", "four_eyes", "self_approved", "deployment_id", "requested_by", "decided_by", "decided_at", "inserted_at"}]}`, the 50 newest promotions first. A promotion's `break_reason` is the reason given to break its readers on purpose, or null when none was given. A candidate's `build` is the build it was made from, or null for one made from files (D-146). `way` says, for each production environment, the step the application's newest attempt is at (`deployed`, `candidate`, `requested`, `approved`, `in_production`, or `none`) and whether production runs a promoted version; that and whether an approved one is starting there are given only to a caller who acts in that environment, with `known` true (#802) |
| `GET /api/v1/promotions` | 200 `{"promotions": [{…, "application", "environment", "candidate_environment"}]}`: those waiting for the caller's approval, oldest first; with four eyes, not those the caller asked for or whose candidate they deployed; one whose approval also needs `ehos.application.register` there only when the caller holds it (D-119) |
| `GET /api/v1/promotions/:id` | 200 the review an approver reads: `{"promotion", "there", "four_eyes", "self", "may_approve", "may_withdraw", "approvable", "in_force", "changed", "compare", "changes", "build", "authority", "register", "refusals", "readers_said", "breaks", "breaks_held", "requester_can_deploy", "candidate_active", "source", "addresses", "diff", "mail_relay", "described", "callers", "services_hosts", "kind", "service_callers", "assistants", "assistants_opened_earlier", "assistants_changed", "ei_export"}`. `source` is where the candidate came from, as [deployments-api.md](deployments-api.md) gives it ([D-129](adr/0129-a-deployment-shows-beside-its-digest-the-github-run-its-credential-was-exchanged-for-or-what-its-deployer-states.md)), and `addresses` where to try it while it runs. `build` is the build the candidate was made from, or null for one made from files. Production's side (`in_force`, `compare`, `changes`, `authority`, `diff`, `described`, `refusals`, `readers_said`, `breaks`, `breaks_held`, `requester_can_deploy`, `mail_relay`, `assistants`, `assistants_opened_earlier`, `assistants_changed`, `ei_export`) is given only when `there`: the caller holds `ehos.release.approve`, `ehos.application.deploy` or `ehos.application.register` in that production environment; otherwise each is null or empty. The promotion's own record, its `in_force_digest` at the request included, is the application's readers', as the list gives it. `mail_relay` lists, as `host:port`, the hosts that the candidate adds to what it reaches and that are the installation's mail relay, `[]` when there are none. `callers` is given for a promotion of a utility service that adds a host or a port, else null: `{"adds", "named", "held", "changed"}`, the hosts it adds as `host:port`, the applications with a service agreement there that its approval agrees for (by name, or "an application you may not open" once), whether the caller holds `ehos.release.approve` there for each, and whether one of them or a host is not among those the request kept, which refuses the approval as `callers_changed`. `services_hosts` lists, while the promotion waits, `{"service", "hosts"}` for each utility service that the candidate starts to ask for and that names hosts there. `kind` is `application` or `service`, what the application is. `service_callers` is given for a promotion of a utility service while it waits, when `there`, else null: `{"named", "others"}`. `named` lists the applications that ask to call the service in that environment now, or have a service agreement for it, each `{"application", "asks", "deployed", "agreed", "holds", "application_side"}` as `GET /api/v1/applications/:name/environments/:environment/services` gives them, and only those the caller may see. `others` is "an application you may not open" when there are others, else null. `assistants` is given while the promotion waits, else null. It lists each capability whose exposure to an AI assistant, confirmation or guidance in the candidate's assistant document differs from the one in force in production, by name. Each is `{"capability", "kind", "label", "from", "to"}`, and `from` and `to` are each `{"exposure", "confirm", "guidance", "opened_by"}`. `exposure` is `hidden`, `listed` or `featured`. `opened_by` is `contract` or `domain`. A hidden side has the other three null. A change of only `opened_by` is not listed. `assistants` lists every change. The console shows the first 20, and the others when the person asks. `assistants_changed` is true while the promotion waits and the assistant document in force in production is not the one at the request, which refuses the approval as `changed`; else false. A promotion asked for while no deployment was pending, starting or active in production is bound to no document. `diff`'s `capabilities_opened` lists each capability that the candidate's document opens and that the document of a deployment in production hides. EHOS counts each deployment there that can be in force: the newest pending, starting or active, and each before it that is in force again if the newer ones fail. `assistants_opened_earlier` lists, of these, each capability that `assistants` does not show opened: only such an earlier deployment hides it. It is `[]` once the promotion is decided. `requester_can_deploy` is null once the promotion is decided, `register.needed` false, and `mail_relay` `[]`. `in_force` is the version in force now; `authority`, `diff` and `described` are against it while the promotion waits, and once it is decided against the version in force when it was asked for, its `in_force_digest`, since after an approval the one in force is the promoted version itself (#689). `compare` is `{"url", "missing"}` ([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)): `url`, GitHub's comparison `/compare/<in force>...<candidate>`, when production's deployment in force when the promotion was asked for, the newest pending, starting or active (D-65), or, while it waits, what runs now if that one failed or was withdrawn, and the candidate both name a commit GitHub's token gave, of the same repository; otherwise null, and `missing` says why: `in_force` or `candidate` for one that names no such commit (a `stated` source, or none), `same_repository` for two of different repositories, `in_force_unknown` when EHOS does not know which deployment production ran when it was asked for: a version was in force with none pending, starting or active, or the one kept never ran and the promotion is decided, or the promotion was asked for before EHOS kept it; `candidate` follows it when the candidate names no such commit either. While a promotion with none kept waits, and the version in force has not changed since, it compares with the deployment active in production now, which only a rotation, keeping its image and commit, could have replaced since. `compare` is null when no deployment was in force in production to compare with, and never built from a stated field. `changes` is given with `compare`'s `url`, when the commit production runs is the candidate's build's own or among the commits its run stated before it: the candidate's commit and those before it down to production's, each once, in the order the run stated them (newest first along first parents, so on a branch merged by pull requests each is one pull request's merge), each `{"commit", "title"}` as the run stated them and never checked, the candidate's own `title` the one its run stated at the top, null when it stated none there, though it names the commit again among the commits before it; `[]` when the candidate runs production's commit; and null otherwise: a candidate made from files or by a person, or production's commit more than the 100 a run states back |
| `POST /api/v1/applications/:name/promotions` with `{"candidate": <deployment id>, "environment": <production environment>}`, and `"replace": <promotion id>` to withdraw someone else's request waiting there, and `"break": <reason>` to break its readers on purpose | 201 `{"promotion"}`, `requested`. One request waits per application there: see *What a request checks* |
| `POST /api/v1/promotions/:id/approve` | 200 `{"promotion", "deployment": {"id", "state", "failure"}}`. The production deployment is decided, its objects written, and it moves as every deployment does (`GET …/deployments`, [deployments-api.md](deployments-api.md)) |
| `POST /api/v1/promotions/:id/refuse` with `{"reason"}` | 200 `{"promotion"}`, `refused`, with the reason, 1 to 1024 characters, which is required |
| `POST /api/v1/promotions/:id/withdraw` | 200 `{"promotion"}`, `withdrawn` |

### What a request checks

A request is refused, 409, when:

- the deployment is not a candidate (`not_a_candidate`);
- the environment is not a production one (`not_production`);
- production's deployment would be refused today, for anything but the authority it needs
  (`would_be_refused`, with `refusals` saying why, as a deployment's preview does);
- EHOS no longer reads the candidate's manifest, because a rule added after EHOS kept it refuses
  it (`would_be_refused`: the first of `refusals` says so, and the others give the reasons);
- it would stop publishing a name another application there subscribes to
  (`would_be_refused`, one of `refusals` for each name, beginning `publishes:`), unless `"break"`
  gives a reason, 1 to 1024 characters, for breaking those readers on purpose
  ([D-132](adr/0132-a-promotion-is-refused-when-it-would-stop-publishing-a-name-another-application-in-that-environment-subscribes-to-read-from-the-graph-documents-its-deployments-carry.md)). A reader the caller may not open, nor approve the promotions of, is named "an
  application you may not open", once for each name;
- someone else's request waits there, still approvable against the version in force, and the
  call's `"replace"` does not name it (`already_requested`, #649). The answer names it as
  `waiting` (null in the rare case that it was decided meanwhile and a second attempt met another
  that was decided too: ask again), so the caller can review it (`GET /api/v1/promotions/:id`) and, to withdraw it, ask
  again with `"replace": <that id>`. Its withdrawal is recorded under the caller. Naming the
  request the caller was shown means a request someone else made meanwhile is never withdrawn by
  mistake.

One request waits per application there:

- the same person asking again for the same candidate, while production is as it was, gets the
  request already waiting (201, the same `id`), and no new one is made;
- the caller's own older request, or one production has moved past since (it would be refused as
  `changed`), is withdrawn by the new one;
- `replace`, when given, is a promotion's id; anything else is refused, 422, as `invalid`, and so
  is a `break` that is not text of 1 to 1024 characters.

It keeps:

- the candidate's image by digest, its manifest version and both of its digests;
- the version in force in production, and the deployment in force there, whose assistant document
  its review compares with;
- for a break on purpose, its reason (`break_reason`), and the applications it broke when it was
  asked for, so that it waits only for someone who may approve their promotions too
  (`GET /api/v1/promotions`).

What the check of the readers says without refusing is in the review's `readers_said`: a name a
reader subscribes to when what the application publishes there now cannot be told, a reader that
subscribed before anything published the name, a name the candidate subscribes to that its
publisher there does not publish, and the applications whose deployments declare nothing EHOS
read. The check covers the names and versions applications declare in their graph documents and the
subscriptions their versions in force hold there, not the fields they read. A reader found only in
its version in force is named and refused as any other.

### What an approval checks

An approval is refused, 409:

- `not_requested`: the promotion was already decided;
- `candidate_gone`: the candidate is no longer active, and the promotion is withdrawn;
- `self_approval`: four eyes;
- `requester_cannot_deploy`: the requester no longer holds `ehos.application.deploy` there, and
  the production deployment would be theirs; ask for the promotion again;
- `changed`: the version in force in production, its assistant document or its export document is
  no longer the one at the request; ask for the promotion again, which withdraws this one;
- `would_be_refused`, with `refusals`: it would stop publishing a name another application there
  subscribes to, checked again under the lock every deployment there takes;
- `would_be_refused`, with `refusals`: EHOS no longer reads the candidate's manifest, as for a
  request. The promotion waits, and can still be refused or withdrawn;
- `readers_not_held`: it breaks its readers on purpose, and the approver does not hold
  `ehos.release.approve` there for each application it breaks;
- any refusal of production's deployment that `POST /api/v1/deployments` names (`unbound`,
  `name_taken`, `secret_unresolved` and the rest).

After any of these but `candidate_gone`, the promotion stays requested. After a refusal of
production's deployment, the approval can be tried again once production can take it.

### What a review shows of the export

A recipient is a system outside the installation that reads the views an application in
production exports. The application says what leaves in its export document. The business
description of the application leaves while at least one of its views does. The review's
`ei_export` says what the candidate lets out that production does not, and what stops leaving.
It is given while an application's promotion waits, to a caller who acts there. It is null once
the promotion is decided, and for a utility service.

```json
{
  "from": {"state": "exported", "reasons": []},
  "to": {"state": "exported", "reasons": []},
  "description": {"from": true, "to": true},
  "changed": false,
  "widens": true,
  "views": [
    {
      "view": "orders",
      "label": "Orders",
      "contract": "shop.orders",
      "read_model": "orders",
      "change": "changes",
      "document": {"from": false, "to": true},
      "fields": [
        {"field": "contact_email", "path": [], "label": "Contact email", "change": "starts",
         "from": null, "to": "plain", "pseudonym": {"from": null, "to": null},
         "elsewhere": false, "personal": true, "free_text": false,
         "untyped_id": false, "widens": true},
        {"field": "delivery", "path": ["driver_ref"], "label": "Delivery", "change": "starts",
         "from": null, "to": "plain", "pseudonym": {"from": null, "to": null},
         "elsewhere": false, "personal": false, "free_text": false,
         "untyped_id": true, "widens": false}
      ]
    }
  ]
}
```

- `from` is the export of the deployment in force in production when the promotion was asked for,
  or null when none was in force. `to` is the export of the candidate. `state` is `exported`,
  `paused` when EHOS refused the document, with its `reasons`, or `none` when there is no document.
  With a paused or missing export, no view and no business description of the application leaves.
  Recipients see that an export is paused, but not the reasons. They do not see an application with
  no export.
- `description` says whether the business description of the application leaves, on each side. It
  starts to leave with the first view that leaves, and stops with the last one. When it starts,
  recipients can also read each earlier change of it that EHOS recorded. To approve the promotion is
  to approve that too.
- `views` lists each view that starts to leave, stops leaving or changes (`change` is `starts`,
  `stops` or `changes`). A view that starts lists all its values. So does a view that stops: `from`
  of each value says how it left. `document` says whether recipients also read the view as
  documents, on each side. A view is listed when only `document` changes.
- **Another read model can take the place of a view**, under the same `view`. It does when
  `contract` or `read_model` is different, also when the team only gave one of them another name.
  The review then has two entries next to each other: the old view `stops`, and the new view
  `starts`.
- `fields` has one entry for each value that changes, not for each field. `path` leads to the
  value inside a field that holds an object, as in the export document's `untyped_ids`. It is `[]`
  for a field of one value, and a list adds nothing to it.
- A value's `change` is one of these:
  - `starts` or `stops`: the value starts or stops leaving;
  - `exit`: it leaves on both sides, as it is on one side and as a pseudonym on the other, or it
    was a pseudonym for recipients elsewhere, as below;
  - `personal`: it leaves the same way on both sides, and the contract's personal mark on its
    field came or went.
- **Another value can take the place of a value**, under the same `field` and `path` of a view that
  keeps its read model. The review then has two entries next to each other: the old value `stops`,
  and the new value `starts`, or has the change `exit` when it was a pseudonym for recipients. The
  new value's marks and `widens` are those of any value that starts. It is another value when one of
  these is different:
  - its type in the contract, such as a list of words that becomes text;
  - the entity that it refers to;
  - if it leaves the same way on both sides: whose pseudonym it is, `free_text` or `untyped_id`.

  A value there that left as a pseudonym and now leaves as it is always has one entry, `exit`.

  Two values there of one type that refer to the same entity, or to none, and have the same marks
  are one value to EHOS, such as two texts. The review does not show that one took the place of the
  other.

  In any view, a value that moves to another `path` of its field has two entries: it `stops` at the
  old path and `starts` at the new one. So does a value whose field gets another name. A view whose
  table gets another name is a view that `stops` and a view that `starts`.
- **An identifier that was a pseudonym for recipients, and leaves as it is, has the change `exit`.**
  Its `from` is `pseudonym` and its `widens` is true, also when it starts to leave from this view,
  `field` and `path`. Its `elsewhere` is then true: recipients have the pseudonym from another view,
  field, `path` or deployment. So it is true for each such value of a view that `starts`, also when
  only its table or its read model has another name. `elsewhere` is false for each other value.
  EHOS looks for the pseudonym in these export documents of production:
  - the one of the last deployment that was active and brought one;
  - the one of each deployment after it, also of one that failed. Recipients could read by it while
    it rolled out.

  The identifier was a pseudonym when one of these documents let out one of these as a pseudonym:
  - an identifier of the same entity, in any view, field or `path`. Two entities that identify the
    same person count as one;
  - the value at the same `field` and `path` of the same view. It is the same view when `view` is the
    same, or when `contract` and `read_model` are. So EHOS still knows the identifier when only the
    table has another name.

  A document does not count for a value that it let out as it is, at the same place of the same read
  model.

  In three cases EHOS does not know the identifier again. Its change is then `starts`, and `widens` is
  true only when it is personal:
  - the contract does not say what the identifier names, and its field or `path` has another name;
  - the contract does not say what the identifier names, its `view` has another name, and its
    `contract` or its `read_model` has too;
  - none of the documents let out an identifier of the entity, for example because the view did not
    leave then, or because the entity has another name now.
- `from` and `to` give how the value leaves on each side: `plain`, `pseudonym`, or null where it
  does not leave.
- `pseudonym` says whose pseudonym the value is on each side, and null where it is none. It is one of
  these:
  - a subject of the application, such as `member`;
  - `ehos.person`, a person who signs in through EHOS. The pseudonym of such a person is the same in
    every application, so a recipient can join what the applications let out about that person. When
    such a value starts to leave as it is, a recipient can see who the person is, also in the rows
    of other applications;
  - `untyped:id`, for an identifier when the contract does not say what it names.

  Where `elsewhere` is true and recipients have more than one pseudonym of the identifier, its
  `from` is `ehos.person` when that is one of them.
- The review does not list a value when only these change: its label, its unit, the words that it can
  be, its limits, whether it can be null, or whether it is one value or a list of them. It does not
  list a change of a view's title, date or medium alone either, because the same values leave.
- These marks are as the value is on the side shown, the candidate's where it leaves:
  - `personal` is true for a value of a field that the contract marks personal and that the team
    of the application lets out;
  - `free_text` is true for a value that the contract marks as text a person writes, which can
    hold any data;
  - `untyped_id` is true for an identifier when the contract does not say what it names. `to` says
    whether it leaves as a pseudonym or as it is.
- A value's `widens` is true when it is personal and starts to leave. It is also true when the
  value leaves as it is and was a pseudonym for recipients, marked personal or not. The pseudonym
  shows that the value names a person or a marked entity. The contract can
  start to mark a value personal that already leaves as it is. If the view keeps its read model,
  that does not make `widens` true, because the same data leaves. The whole `widens` is true when
  one value's is. Approving the promotion then also needs `ehos.application.register` there, and
  `register.needed` is true. A refused approval records the fields of those values as
  `exports_personal`, and so does the approval.
- `changed` is true when the export document in force in production is no longer the one at the
  request. An approval is then refused as `changed`.
- The export document describes only the fields that leave. So a field that starts to
  leave because its contract no longer marks it personal shows as one that starts, with `personal`
  false.

### When a promotion is withdrawn by itself

A candidate stops being active when a later deployment supersedes it, or when its environment is
taken down. Its promotion is then withdrawn, as the governance plane's decision. A production
environment is not removed while a promotion to it waits (`in_use`).
