---
status: accepted
date: 2026-09-29
decision-makers: [Emil]
consulted: [the review of pull request #49, which guards the same text field by field]
---

# D-49 · Text PostgreSQL cannot hold is refused where a request enters, by one plug and one LiveView hook, not field by field

## Context and problem statement

[FM-21](../TESTING.md#authority) says any refusal leaves an audit record, and
[D-39](0039-audit-record-of-platform-decisions.md) writes it from `Ehos.Audit.decide/4`. PostgreSQL
refuses a NUL (U+0000) and bytes that are not UTF-8 in a column, in a `jsonb` document and in a
query's parameter alike: error 22021 for text and parameters, and 22P05 for `\u0000` in `jsonb`.
Raised inside `decide/4`, that error ends the decision before its row is written. The refusal then
leaves nothing, which is what FM-21 forbids, and anyone can cause it. The sign-in page takes the
text before anyone is signed in.

What can reach EHOS from the web:

- `Plug.Parsers` answers 400 to a posted form or a query string that is not UTF-8
  (`Plug.Parsers.BadEncodingError`, `Plug.Conn.InvalidQueryError`). JSON cannot carry such bytes.
  LiveView decodes a form event's values with `Plug.Conn.Query`, which refuses them too.
- A NUL passes all of them: `%00` in a form, a query or a path, and `\u0000` in an event's JSON.
- A path's segments are decoded with `URI.decode/1`, by the router and by LiveView when a page
  joins over the websocket, and nobody checks the result: `%FF` arrives as bytes that are not UTF-8.
- Over HTTP, `phoenix_ecto` answers PostgreSQL's 22021 with 400
  (`deps/phoenix_ecto/lib/phoenix_ecto/plug.ex`). So the failure looks like a refusal to the
  caller, while the decision was cut short and no row was written.

Every entry point on `main` at `9f3cbae`, probed with a NUL:

| Entry point | Where the text reaches PostgreSQL | With a NUL |
| --- | --- | --- |
| `/applications/:name`, over HTTP and when the page joins over the websocket | `Applications.get_application_by_name/1`, from `EhosWeb.Authorize`'s `on_mount` | 22021, with `%FF` too |
| `POST /people/log-in`, password | `Accounts.get_person_by_email/1`, before the refusal is recorded | 22021: answered 400, no row |
| Sign-in page, `submit_magic` | the address's lookup inside `decide/4` | 22021: the page crashes, no row |
| People, `invite` | the address's lookup inside `decide/4` | 22021: crashes, no row |
| My roles, `create_agent` | the agent's name | 22021: crashes, no row |
| Settings, `update_email` | the new address's lookup | 22021: crashes, no row |
| Bindings, `bind` and `unbind` | the refusal's own row, whose `details` keep the role or the id | 22P05: crashes, no row |
| `POST /api/applications/manifests` and the console's upload | a refused manifest's reasons, in its row's `details` | 22P05: 500, or the page crashes, no row |

The rest are safe today. A sign-in or email-change token, in a path or posted, is decoded from
Base64 and hashed to `bytea` before any query. The ids of `disable`, `enable` and `review` are cast
to UUIDs before a lookup, though a refused review keeps an environment id that is not one in its
row's `details` (found by reading the code, not probed). A credential's audience is parsed in
memory. The `Authorization` header's `kid` is matched in memory, and its `sub` comes from a signed
credential. Cookies are signed. `validate_email`, `validate_password` and `update_password` send
no text to a query; a password is hashed. A request's other headers reach no column.

One entry point is not a parameter at all. A manifest, from the API's body or the console's upload,
is read from its bytes ([D-38](0038-manifest-schema-and-digest.md)): `EhosWeb.Plugs.RawBody` keeps
the body before `Plug.Parsers`, and an upload is a file. What a valid manifest keeps is canonical
JSON text, which escapes a NUL. A refused one is different: several of its reasons quote the
manifest's own values (`lists … twice`, `names …, which this manifest does not declare`), and the
row keeps them in `jsonb`. A NUL in a role's capability or a capability's principals ends the
decision with 22P05 and no row, and since the manifest is parsed before it is authorized, anyone
with an `ehos` credential can send one (found by this record's review, and probed).

Pull request #49 guards each field that was found: the Agent and Person changesets, the two
lookups by name and by address, and escaping in `Ehos.Audit`'s `details`. Its review noted that a
guard written field by field is how the application page's path was missed at first, so each new
field is a new chance to miss one. This record decides where the check lives.

## Decision drivers

1. No request can end a decision before its refusal is recorded (FM-21). The check covers every way
   a request enters, including those not written yet, not only the fields found so far.
2. An omission fails a test. A new route, page or event is covered without anyone remembering to
   cover it, and one that is not covered is caught.
3. What a person sent is never changed into something else and then acted on. `"ledger\0"` must
   not become `"ledger"`, an application that exists.
4. The rule matches what EHOS already does with a request it cannot read: `Plug.Parsers`' 400, and
   `EhosWeb.Plugs.APIAuth`, which records no row when nothing was decided about a principal
   ([D-46](0046-audit-records-own-account-links-and-api-refusals.md)).
5. Standard mechanisms over new ones: a plug, `on_mount` and `attach_hook/4`, no new dependency.

## Considered options

1. **A custom Ecto string type that refuses NUL at cast**, used for every text field of every
   schema.
2. **One check where a request enters, which refuses the request.** A plug in the endpoint after
   `Plug.Parsers`, and an `on_mount` hook first in every `live_session`, with hooks on
   `handle_params` and `handle_event`. A document read from its bytes is checked where it is
   decoded.
3. **The same check, which normalizes the text instead**: it drops a NUL or replaces it with U+FFFD,
   and lets the request through.
4. **Guards field by field, as #49 has them, and a test that lists the entry points.**

## Decision outcome

Chosen option: **"One check where a request enters, which refuses the request"**. It is the only
option that covers every parameter, path segment, mount, patch and event by construction. What it
cannot see, a body read as bytes, is few and named, each checked where it is decoded and pinned by
a test. And it matches the rule EHOS already applies to a request that cannot be parsed.

`EhosWeb.StorableText` holds it:

- **Over HTTP.** A plug in `EhosWeb.Endpoint`, right after `Plug.Parsers`, checks every parameter
  (keys, values and `Plug.Upload` fields, at any depth) and every path segment as the router will
  decode it. Such a request raises `Plug.BadRequestError`: 400, rendered by `ErrorHTML` or
  `ErrorJSON`, before any route runs. The endpoint is chosen over the router's pipelines because it
  also covers the routes in no pipeline (`/.well-known/jwks.json`) and every route added later.
- **In the console.** A websocket's mounts, patches and events never pass the plug. The same module
  is the first `on_mount` hook of both `live_session`s. It checks a mount's parameters, and on
  refusal redirects home with a flash. It attaches a `handle_params` hook, which does the same for
  a patch, and a `handle_event` hook, which does not handle such an event and says why in a flash.
  `live_session` hooks run before a LiveView's own, so it runs before `EhosWeb.Authorize` looks up
  the application.
- **Refused, not recorded.** Nothing has been decided, as with a request `Plug.Parsers` refuses and
  as with a credential `APIAuth` refuses on its own claims. FM-21 is about refusals of decisions,
  and this is a refusal to read the request. Over HTTP the request's own log line says it was
  answered 400. Over the websocket, where LiveView logs events only at `:debug`, the check logs a
  warning naming the page and, after the mount, the person, and nothing of what was sent.
- **A document read from its bytes is checked where it is decoded.** The one there is, a manifest,
  is refused by `Ehos.Applications.Manifest` as soon as its JSON is decoded, when it holds a NUL in
  any key or value, by a reason that quotes nothing. That refusal is a decision about a submission,
  and it is recorded like any other refused manifest, by `Audit.refused/4`, since a document is
  parsed before the decision's transaction opens. A caller who may register no application is
  refused before the document is read at all
  ([D-50](0050-a-submission-is-refused-before-its-document-is-read.md)). Invalid UTF-8 cannot
  get that far: the JSON decoder refuses it, and says so as a reason.

### Consequences

- Good, because every route and every LiveView is covered by construction, and the one way to
  escape it, a live route outside a `live_session` that mounts it, fails a test. The dev-only
  dashboard's `live_session` does not mount it; it exists only in development and writes nothing.
- Good, because the text is refused before any context function runs. The contexts, their
  changesets and their queries need no guard for text that comes from a parameter, and they stay
  free of a concern that belongs to the edge.
- Good, because nothing is silently changed, so no normalized name can land on something real.
- Good, because it costs one walk over the parameters per request and per event, linear in their
  size and tail-recursive, so it adds no stack however deep they nest. Their size is bounded by
  8 MB for a body (`Plug.Parsers`' default) and 256 KiB for a websocket message (D-46), whose
  decoding costs more than the walk.
- Bad, because a signed-in person who sends such text on purpose leaves no audit row, only a line in
  the log. Accepted as for `Plug.Parsers`: the request carries nothing a decision could be recorded
  about. If probing like this ever needs to be visible, a row can be added here, in one place.
- Bad, because a refused event only shows a flash: the form is not marked invalid on its field. A
  browser does not send a NUL from a form a person types into, so only a crafted request meets it.
- Bad, because an event sent to a LiveComponent does not pass a `handle_event` hook attached to its
  LiveView. EHOS has no LiveComponent, and a test fails when one is added. Whoever adds one must
  also attach the hook to it (LiveView supports `handle_event` hooks in components).
- Bad, because a body read from its bytes passes neither the plug nor the hooks, and needs its own
  check where it is decoded, as the manifest has. A route added to `EhosWeb.Plugs.RawBody`'s paths
  must bring one. The review of this record found the manifest's gap only after the boundary was
  built: it is the kind of gap this decision does not close by construction.
- Bad, because text that does not come from a request is not covered by the boundary, and needs a
  check of its own where it enters: the release command's `bin/ehos eval`, whose argument is
  Elixir source and can hold a NUL, has one in `Ehos.Release.print_invitation/1`, which refuses
  and records such an address (its other command, `create_environment/2`, refuses anything but a
  DNS label first); later, the operator's Kubernetes objects, which write no text to the database
  yet.
- Neutral: #49's guards become redundant for text from parameters. The last defence for the
  audit's own invariant is D-46's backstop in `Ehos.Audit`, which keeps a NUL in `details` as
  U+FFFD, for every caller and every source this record does not reach; #49's own escaping gave way
  to it. Its changesets' and lookups' guards, the flash that showed such a name escaped, and its
  tests of them are gone: no such text reaches them from a request, and the release command checks
  its own argument. Its checks that an event's value is a string, a separate matter,
  stay.
- Neutral: a manifest whose label holds a NUL, accepted before, is now refused with the rest.

### Confirmation

`test/ehos_web/storable_text_test.exs`, tagged `FM-21`:

- **Every route** in `EhosWeb.Router` is answered 400 by the check itself (`Plug.BadRequestError`
  with the check's message, not merely a 400, which `phoenix_ecto` also returns for PostgreSQL's
  error) when its query holds a NUL.
- **Every live route** belongs to a `live_session` whose first `on_mount` hook is
  `EhosWeb.StorableText`, and no LiveComponent exists.
- **Named entry points**: the application's page with `%00` and `%FF`, over HTTP and when it joins
  over the websocket; a password sign-in with a NUL in the address; a NUL in a key; a patch; and
  the events `invite`, `create_agent`, `bind`, `unbind`, `update_email` and `submit_magic`. Each is
  refused, and no row is written. A refused event logs who sent it, and nothing it held.

With the plug and the hooks removed from the endpoint and the router, ten of its tests fail.
Removing the plug alone fails exactly the four over HTTP. The others, which pass either way, test
`Ehos.Text` itself and the absence of LiveComponents.

`test/ehos/release_invite_test.exs`, tagged `FM-21` too: the release command refuses, and records,
an address holding a NUL or bytes that are not UTF-8.

The manifest, tagged `FM-21` too: `test/ehos/applications/manifest_test.exs` refuses a NUL in a
principal, a role's capability, a label and a key, by the one reason; and
`test/ehos_web/controllers/manifest_controller_test.exs` refuses such a manifest over the API and
finds its refused row. Without the check in `Manifest`, both fail, the second with 22P05.

## Pros and cons of the options

### A custom Ecto string type that refuses NUL at cast

- Good, because a changeset reports the field with a message, which a form can show.
- Bad, because a query's parameter is cast with the field's type, and a refused cast raises
  `Ecto.Query.CastError`: `Repo.get_by(Person, email: "a\0b")` raises instead of returning `nil`
  (probed). The decision still ends before its row, and every lookup still needs its own guard.
- Bad, because it does not reach a `jsonb` map, which is where `bind` and `unbind` fail: in the
  refusal's own row.
- Bad, because it has to be used for every text field of every schema, which is the same field by
  field discipline, moved into the schemas.

### One check where a request enters, which refuses the request

- Good, because it covers routes, mounts, patches and events alike, before anything decides.
- Good, because it is the rule `Plug.Parsers` already applies, extended from bytes that are not
  UTF-8 to a NUL, and to the path, which the parsers do not read.
- Bad, because the refusal is not recorded, and because a body read as bytes, a LiveComponent or a
  source that is not a request needs its own check (see the consequences).

### The same check, which normalizes the text instead

- Good, because the request goes on and a form can show its ordinary validation.
- Bad, because EHOS then decides about text the person did not send. With a NUL dropped,
  `"ledger\0"` names the application `ledger`. With U+FFFD instead, a name is stored that nobody
  typed.
- Bad, because a LiveView hook cannot change an event's parameters, only halt it, so over the
  websocket this is not possible with `attach_hook/4` at all.

### Guards field by field, and a test that lists the entry points

- Good, because each field can refuse with its own message, as #49's changesets do.
- Bad, because a test can list routes and events only by name, and cannot know which of them
  reaches PostgreSQL with which parameter. A new field behind an old event passes it. This is how
  the application's path was missed.
- Bad, because the guards are spread across contexts, changesets and the audit, and each new one is
  one more to write and review.

## More information

- The probe of every entry point on `main` was a throwaway test, not kept. Its findings are the
  table above and the tests in the confirmation.
- Pull request #49 (`fix/nul-and-shape-refusals`) is the per-field version. It records the
  boundary check as a follow-up in its review.
- Revisit when EHOS takes text from somewhere that is not a request (the operator's Kubernetes
  objects, a message stream), when a route reads its body as bytes, when a LiveComponent is added,
  or if a refused request should be recorded after all.
