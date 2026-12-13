# The environments and resources API

EHOS runs applications in environments, each with database servers, its resources, bound to it
([D-54](adr/0054-resources-bindings-and-a-schema-with-two-roles.md),
[D-57](adr/0057-several-production-environments-and-resources-apart.md)).
These calls do what the console's Environments, environment and Resources pages do, through the
same functions, with the same capabilities and the same audit record. `ehosctl env` and
`ehosctl resources` are built on them. Set by Stage 7's step 8
([#337](https://github.com/EmpoweredHouse/eh-os/issues/337)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)), and
a body, where there is one, as `application/json`. At most 600 calls a minute reach these routes
from one principal. A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md) and the page's own sentence.

An environment and a resource are named by their name; a binding by its `id`.

## Who may do what

| Call | Needs |
| --- | --- |
| Reading environments, an environment's bindings, and resources | One of the platform capabilities ([D-82](adr/0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)): `ehos.application.register`, `ehos.application.deploy`, `ehos.release.approve`, `ehos.environment.manage`, `ehos.environment.remove_production`, `ehos.resource.manage`, held anywhere |
| Creating a production environment | `ehos.environment.manage`, at the whole platform |
| Removing a production environment | `ehos.environment.remove_production`, at the whole platform, which only `ehos.administrator` holds ([D-100](adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)) |
| Creating, extending and removing an ephemeral environment | `ehos.application.deploy` on the application it belongs to ([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)); one of no application, which only the release command makes, is extended and removed with `ehos.environment.manage` at the whole platform, and its removal withdraws every application's deployments there ([D-133](adr/0133-an-ephemeral-environment-of-no-application-is-taken-down-whole-by-whoever-holds-ehos-environment-manage-and-expires-like-any-other.md)) |
| Creating, changing and removing a template, and naming its resources | `ehos.environment.manage`, at the whole platform |
| Setting, changing and clearing the quota and limits of an environment that is not ephemeral | `ehos.environment.manage`, at the whole platform ([D-143](adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)) |
| Binding, unbinding, classifying | `ehos.resource.manage`, at the whole platform |
| Delivering again or dropping a parked message | `ehos.application.deploy` on the application that did not take it, in the environment, or wider. A caller who holds it for no application of the environment is refused before EHOS reads the cluster |
| Reading the events in force in an environment | `ehos.application.deploy` or `ehos.application.register` on an application there, or at the whole platform. The answer names only the applications the caller holds one of them on there, as the environment's landscape does. A refused read is recorded as `deployment.read` |

A refused read is recorded as `environment.read` or `resource.read`, an allowed one is not. Every
change EHOS decides is recorded, allowed or refused, as on its page, except a request about a
parked message past its limit ([below](#messages-an-application-did-not-take)); a 404 for a name or id that
names nothing is not a decision, and is not recorded. A change asks for its capability before it
looks up any name it was given, so a caller who may not make it is answered 403 whether or not the
names exist, and the record keeps what they gave.

## The calls

| Call | Answer |
| --- | --- |
| `GET /api/v1/environments` | 200 `{"environments": [...]}`, those not removed, by name |
| `GET /api/v1/environments/:name` | 200 `{"environment": {..., "bindings": [...], "events_taken": [...], "events_parked": {...}}}`; 404 `not_found`. `events_taken` and `events_parked` are described [below](#how-an-application-takes-its-events) |
| `GET /api/v1/environments/:name/events` | 200 `{"environment", "applications": [{"name", "publishes": [{"name", "fields", "idempotent_on"}], "subscribes": [names]}]}`: the integration events that the version in force of each application publishes and subscribes to there, for the applications the caller may see there, by name. Each field is `name: type`. An application whose version names neither is left out. 403 and 404 as for the environment's landscape ([D-41](adr/0041-integration-events-publish-consumes-and-inbox.md)) |
| `POST /api/v1/environments` `{"name", "type": "production"}` | 201 `{"environment": ...}` |
| `POST /api/v1/environments` `{"name", "type": "ephemeral", "application", "template"?, "expires_in"?}` | 201 `{"environment": ...}`: one that belongs to `application`, made from `template` (the installation's default without one), its default bindings the template's, expiring `expires_in` seconds from now (the installation's default without one, at most its maximum) |
| `POST /api/v1/environments/:name/extend` `{"expires_in"?}` | 200 `{"environment": ...}`: an ephemeral environment now expires `expires_in` seconds from now, or the default from now; as often as needed |
| `POST /api/v1/environments/:name/parked` `{"action", "consumer", "sequence"?, "parked_id"?}` | 202 `{"request": {"id", "action", "consumer", "sequence", "parked_id", "parked_at"}}`: the operator delivers again (`deliver`) or drops (`drop`) the parked message `sequence` of the durable consumer `consumer` on a later pass, or each one of that consumer without `sequence` ([below](#messages-an-application-did-not-take)) |
| `DELETE /api/v1/environments/:name` `{"confirm"}` | 200 `{"environment": ...}`, removed; `confirm` must be its name |
| `PATCH /api/v1/environments/:name` `{"quota"?, "limits"?}` | 200 `{"environment": ..., "no_longer_fit": [...]}`: an environment that is not ephemeral given its own quota and limits, either left out kept, null giving it back to the installation's; `no_longer_fit` names the applications deployed there whose next deployment no longer fits (below) |
| `POST /api/v1/environments/:name/bindings` `{"resource", "application"?}` | 201 `{"binding": ...}`: the default for the resource's kind, or with `application` that application's own |
| `DELETE /api/v1/environments/:name/bindings/:id` | 200 `{"binding": {"id"}}`; 404 for a binding that is not this environment's |
| `DELETE /api/v1/environments/:name/bindings/:id/data-ready` | 200 `{"binding": ...}` with `data_ready_at` null: an application's binding to a database outside the installation, whose data was dropped on purpose, starts again without data (below); 404 for a binding that is not this environment's; 409 `not_outside` for any other binding, and `deploying` while a deployment of the application there is pending or activating |
| `GET /api/v1/resources` | 200 `{"resources": [...]}`, each a resource as [A resource](#a-resource) says, by name |
| `GET /api/v1/resources/:name` | 200 `{"resource": {..., "check", "bindings"}}`, as [A resource](#a-resource) says; 404 `not_found` |
| `POST /api/v1/resources/:name/classify` `{"serves"}` | 200 `{"resource": ...}`; set once |

An environment is `{"name", "type", "application", "template", "expires_at", "quota", "limits",
"seed_profile"}`:
all but the first two and its own `quota` and `limits` are null for a production environment, and `expires_at` is when an ephemeral
one is removed unless it is extended, null for one of no application made before EHOS 0.18 that nobody has extended since (D-133). `seed_profile` is the seed profile its template named when it
was made, which its application's seed is run with (D-98), null when it named none; one made
before EHOS 0.9 took its template's profile when EHOS was upgraded. `quota` and `limits` are the `ResourceQuota` and `LimitRange`
its namespace got when it was made: its template's over the installation's (D-98); null for an
ephemeral environment made before D-98, which gets the installation's ephemeral ones. A key the
chart adds to the ceiling later reaches every ephemeral namespace at the ceiling's value, and one it
drops stays in the namespaces that have it. If the chart lowers a ceiling's value below what an
environment was given, the operator applies the ceiling's value instead, holds the limits within
that quota, and says so in its status (`QuotaClamped`); a deployment there is counted against what
is applied (D-143). The installation sets how long one lives by default (24 hours), the longest it may be
given at once (7 days), and how many ephemeral environments there may be for one application (3)
and in all (6). An application that is not there is `no_application` only to whoever holds
`ehos.application.deploy` at the whole platform, and `forbidden` to anyone else, so asking tells
nobody which names exist.

Removing an ephemeral environment that belongs to an application, or its expiry, takes it down whole
([D-100](adr/0100-an-ephemeral-environment-is-taken-down-whole-its-deployments-withdrawn-and-its-data-dropped.md)):
every deployment there that may be in force is `withdrawn`, its versions in force, role and
resource bindings and agreements are deleted, and the operator drops its schema, roles and
passwords. The decision names what went. Its name comes back once every deployment that named it is
gone from the cluster; until then creating one of that name is `being_removed`. EHOS takes an
environment down within a minute of its expiry, recorded as `environment.expire` and made by EHOS
itself.

A binding is `{"id", "kind", "resource", "provider", "application", "schema", "used",
"data_ready_at"}`, with its resource's `provider` (below): `application` and
`schema` are null for an environment's default, and `used` says a deployment has used it, after
which it does not move (D-54). `data_ready_at` is when a deployment of it first had its data
ready, or null. On a database outside the installation, each later deployment then makes no schema
that is not there, and waits at `DataGone`. Starting again without data sets it to null, recorded
as `resource.data_dropped`, so the next deployment makes the schema again, empty (D-170).

Registering a resource is not a call: it stays a platform operation, `mix ehos.resources.register`
or the release command.

### A resource

A resource is `{"name", "kind", "provider", "version", "host", "port", "database", "listed",
"serves", "state", "checked_at"}`:

| Field | What it holds |
| --- | --- |
| `provider` | `cloudnativepg` for an instance in the installation, `external` for a database outside it |
| `host`, `port`, `database` | Where a database outside the installation is. They are null for an instance. |
| `listed` | False when the chart no longer lists the resource. EHOS keeps it for the bindings that name it, and refuses a new binding to it (`not_listed`). |
| `serves` | `production`, `non_production`, or null until a person sets it |
| `state` | What the last check of a database outside the installation found: `fit`, `not_fit`, `not_checked` or `unread`. It is null for an instance. |
| `checked_at` | When that check ran, or null |

The operator checks a database outside the installation every hour, every 5 minutes during the
first hour that its check does not pass, and when its entry in the chart changes. A deployment bound to it is refused unless `state` is `fit`.

- `fit`: each line of the check of the entry as it is now passed.
- `not_fit`: a line failed, or the chart no longer lists the database.
- `not_checked`: the check has not run yet, not since the entry changed, or not for 3 hours.
- `unread`: EHOS cannot read the check from the cluster now.

`GET /api/v1/resources/:name` adds two fields:

- `check` is null for an instance. For a database outside it is `{"message", "server_version",
  "lines", "groups", "groups_omitted"}`. `message` says why the state is what it is. Each line is
  `{"name", "passed", "message"}`, in the order the check ran them. Each group is a group role of a
  schema, `{"name", "members", "listed"}`: `members` is how many roles are its direct members, and
  `listed` names up to 20 of them as `{"role", "admin", "inherit", "set"}`. `listed` is null for a
  caller who does not hold `ehos.resource.manage`.
- `bindings` lists the bindings that name the resource, each `{"environment", "application",
  "schema", "used"}`.

### How an application takes its events

An application that subscribes to an event of another application takes each message of it
through a durable consumer on the publisher's stream
([D-206](adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)).
The operator reads each durable consumer on its pass, every 30 seconds, and the environment's
status keeps what it read. If the operator cannot read a consumer on a pass, the status keeps
what it read before. `events_taken` lists one item for each engine consumer of an
application that the caller can see in the environment:

| Key | Value |
| --- | --- |
| `application` | The application that subscribes. |
| `event` | The versioned name of the event, such as `billing.invoice_issued.v1`. |
| `engine_consumer` | The engine consumer that takes the event. |
| `waiting` | The messages that the server has not delivered yet. |
| `unacknowledged` | The messages that the server delivered and that wait for an acknowledgement. |
| `redelivered` | The unacknowledged messages that the server delivered more than one time. |
| `since` | The first pass that saw the oldest unacknowledged message wait, or null when no message waits. The message is at least this old. |
| `missed_at` | The time when EHOS first found that the stream dropped a message that the application did not acknowledge, or null. |
| `problems` | The problems of the consumer, the gravest first, as the list below gives them. |

The problems are:

- `missed`: the stream dropped a message that the application did not acknowledge. The
  application does not get it. Reset the relay of the publisher, so that it publishes its log
  again. EHOS keeps this problem for the maximum age of the stream.
- `blocked`: the application did not acknowledge as many messages as the server hands out, 1,000.
  The server delivers no more until the application acknowledges one.
- `atRisk`: the stream will soon drop a message that the application did not acknowledge. The
  oldest message waited for 80 % of the maximum age of the stream, or each message of the event
  waits and the stream holds 80 % of its maximum size.
- `stuck`: the oldest message waits for an acknowledgement for 5 minutes or more. The
  application can acknowledge later messages in that time.

`events_taken` is null when EHOS cannot read the environment's status. The same problems show in
the environment's condition `EventsDelivery`, and a warning event announces each new one.

EHOS finds a missed message in three ways:

- A message waited longer than the maximum age of its stream.
- The server delivered it, the application did not acknowledge it, and the stream no longer holds
  it at the next pass.
- Messages waited at a pass, and at the next pass none waits and the application acknowledged
  none.

EHOS does not find a message that the server never delivered and that the stream dropped while
other messages still wait. It also does not find it if the application takes the other messages
before the next pass. `atRisk` can show that before it occurs. If the stream fills between
two passes, `atRisk` cannot warn before. If the
application acknowledged a message in the last seconds before the stream dropped it, EHOS can show
`missed` for it. EHOS can also show `missed` when the stream dropped a message of another event of
the same publisher, before a message that the application did not acknowledge.

### Messages an application did not take

The server delivers a message to a durable consumer 10 times at most, with more time between each
delivery. If the application does not acknowledge it, the operator parks the message in the
environment: it keeps a copy, so that the application takes the next messages. A person can then
deliver it again to that durable consumer alone, or drop it
([D-216](adr/0216-a-message-a-subscriber-does-not-take-after-ten-deliveries-is-parked-in-its-environment-where-a-person-sees-it-and-delivers-it-again-or-drops-it.md)). `events_parked` is null when EHOS cannot read the status of the environment.
Otherwise it has these keys:

| Key | Value |
| --- | --- |
| `count` | The number of messages parked in the environment for the applications that the caller can see. |
| `full` | True when the store of parked messages is full. The operator parks no more messages until a person delivers again or drops some. |
| `unseen` | The number of messages that the server did not deliver again, and that the operator did not see in time to park. |
| `messages` | The oldest parked messages of each durable consumer, 100 in all, of the applications that the caller can see there. A request without `sequence` acts on the other messages of its durable consumer too. |
| `lost` | The newest messages, at most 100, that the operator could not park: the stream dropped them first, or the message was too large for the server. |
| `requested` | The requests that the operator has not done yet, of the applications that the caller can see there. Each one has the keys of the 202 answer below, `waiting` and `waiting_sequence`. |

A parked message has these keys:

| Key | Value |
| --- | --- |
| `sequence` | The number of the parked message, which a request names. It is null for a lost message. |
| `consumer` | The durable consumer that did not take the message. |
| `application`, `event`, `engine_consumer` | The application that subscribes, the versioned name of the event, and the engine consumer, as in `events_taken`. |
| `id` | The id of the message, which the publisher gave. |
| `published_at`, `parked_at` | The time when the publisher published the message, and the time when the operator parked it or found it lost. |
| `deliveries` | The number of deliveries before the operator parked the message. |
| `reason` | The reason that the bus proxy gave when it could not read the message, or why the operator could not park a lost message, or null. |

EHOS does not show the content of a message. A message that the bus proxy cannot read is parked
at once, with its reason. If you deliver again a message that the application still cannot take,
the operator parks it again after 10 more deliveries. A message delivered again keeps its id, so
the application drops it if it took it already. A dropped message is gone, and EHOS cannot bring it
back. Each request is recorded as `parked_message.deliver` or `parked_message.drop`.

The operator delivers a message again into the stream of its publisher. That stream drops its
oldest messages when it is full. So the operator delivers a message again only if the copy does not
make the stream drop a message that a subscriber has not taken yet. The room is an estimate from
the average size of the messages in the stream, and the operator uses half of it. Until the copy
fits, the request waits, and its `waiting` says why. `waiting` is null when the operator did not say why. Two reasons are
possible:

- A subscriber of the publisher has not taken enough messages yet. The request waits until it
  does.
- The message is larger than the server takes now. Drop the message. `waiting_sequence` gives the
  sequence of that message in `messages`.

`waiting_sequence` is null when the reason is not about one message.

A request with `sequence` names one message of `messages`. EHOS copies its `id` and `parked_at` into
the request as `parked_id` and `parked_at`, and the operator acts on no other message. If the
consumer has no message with that sequence in `messages`, EHOS refuses the request (404
`not_found`). Read `events_parked` again, and ask again with a sequence from it.

Send the `id` of the message that you chose as `parked_id`, with its `sequence`. If the store of
parked messages was made again after you read `events_parked`, another message can have that
sequence. Then EHOS refuses the request (404 `not_found`), and nothing is dropped or delivered. If
the `id` of the message is empty, send no `parked_id`.

EHOS refuses a request (422 `invalid`) if one of these fields is not valid:

- `action` is not `deliver` or `drop`.
- `consumer` is not a name.
- `sequence` is not a whole number from 1.
- `parked_id` is empty, is longer than 512 bytes, or comes without `sequence`.

EHOS records a request before it writes the request to the cluster. If the cluster does not take
the request, EHOS writes it again a few seconds later. Until the cluster takes it, the request is
not in `requested`. EHOS drops the request and writes a line in its log in these cases:

- The cluster did not take the request within 1 hour of the decision.
- The environment was removed.
- The object of the environment in the cluster is gone, or is the object of another environment
  with that name.

If the message is still in `events_parked.messages` after that, and no request in
`events_parked.requested` covers it, ask again. If 100
requests wait for the operator in an environment, EHOS refuses the next request (409
`too_many_waiting`). If a request to deliver again for the same durable consumer waits, and says
why in `waiting`, EHOS refuses a new request to deliver again for it (409 `delivery_waiting`). A
request to drop is not refused.

Each request makes EHOS read the status of the environment from the cluster. A caller can send at
most 30 requests a minute in one environment, on each node of the governance plane. Past that,
the answer is 429 `too_many_calls`, with `retry-after`. EHOS counts that refusal in its logs and
does not record it.

### An environment's own quota

An environment that is not ephemeral gets the installation's `environments.quota` and
`environments.limits` until it is given its own
([D-143](adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).
Its `quota` is merged key by key over the installation's, and its `limits` replace the
installation's for each resource they name, in the shape a template's take (below). The result
must be within `environments.ceiling`, which whoever runs the server sets and which is by default
the installation's quota, so out of the box an environment's own quota may only narrow it. Its
limits give no container a CPU limit: no `cpu` under `default` or `max`. Anything else is refused as
422 `invalid`, with the field's reason; an ephemeral environment, whose quota is its template's,
as 422 `ephemeral`.

Each change is recorded as `environment_quota.set`, with what the quota and limits were and what
they became. A quota below what is deployed there is taken: the pods running there keep running,
and the answer's `no_longer_fit`, which the record keeps too, names the applications whose next
deployment there would be refused for room (`no_room`, [deployments-api.md](deployments-api.md))
until the quota or what they ask for changes. The change is decided one at a time with the
deployments there, under the lock they take. If the chart later lowers the ceiling below what an
environment was given, the operator applies the ceiling's value, and the environment's status says
so (`QuotaClamped`).

### Templates

An ephemeral environment is made from a template ([D-98](adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)):
for each kind of need, the resource its default binding is on, which serves non-production; the
seed profile its applications' seeds are given; and whether it is the installation's default. A
template is named by its name, and the resource it names for a kind of need by that kind.

| Call | Answer |
| --- | --- |
| `GET /api/v1/environment-templates` | 200 `{"templates": [...]}`, those not removed, by name |
| `GET /api/v1/environment-templates/:name` | 200 `{"template": ...}`; 404 `not_found` |
| `POST /api/v1/environment-templates` `{"name", "seed_profile"?, "default"?, "quota"?, "limits"?}` | 201 `{"template": ...}`; one made the default takes that place from the one that had it |
| `PATCH /api/v1/environment-templates/:name` `{"seed_profile"?, "default"?, "quota"?, "limits"?}` | 200 `{"template": ...}` |
| `DELETE /api/v1/environment-templates/:name` | 200 `{"template": {"name"}}`; its name is free again, and environments made from it keep what they were made with. 409 `in_use` while it holds an application's secret as a default ([secrets-api.md](secrets-api.md)), which the template's `secret_defaults` show: those are deleted first |
| `POST /api/v1/environment-templates/:name/bindings` `{"resource"}` | 201 `{"binding": {"kind", "resource", "provider"}}`, in place of the one it named for that kind |
| `DELETE /api/v1/environment-templates/:name/bindings/:kind` | 200 `{"binding": {"kind"}}`; 404 when it names no resource of that kind |

A template is `{"name", "seed_profile", "default", "quota", "limits", "bindings": [{"kind",
"resource", "provider"}], "secret_defaults": {"applications": [{"name", "secrets"}], "others"}}`.
`secret_defaults` are the applications keeping secret defaults on it, by name with how many, for
each whose secrets the caller may list (`ehos.secret.manage` or `ehos.application.deploy` on it);
`others` counts the rest, which are not named. Never a secret's name or value (#988). A removal
refused as `in_use` names none of them: they are in the template's `GET`.

`quota` is a `ResourceQuota`'s `hard`, such as `{"pods": "10", "limits.memory": "4Gi"}`, merged key
by key over the installation's ephemeral quota; `limits` is a `LimitRange`'s
`limits`, which replaces the installation's for each resource it names: items of type `Container`
with `defaultRequest`, `default`, `max` or `min`, each naming `cpu`, `memory` or `ephemeral-storage`;
a resource it names in no item takes the installation's values for it, so limits written before the
installation bounded `ephemeral-storage` get its defaults for it. Each is null for the installation's, and
`null` in a `PATCH` gives it back. The result must be at most the installation's ceiling, key by key,
naming only keys the ceiling names; a key the ceiling names that the quota leaves out takes the
ceiling's value. The limits must be what the API server takes, `min` ≤ `defaultRequest` ≤ `default`
≤ `max` of each resource; give a default for each `requests.*` and `limits.*` key the quota bounds,
since a container naming none would be refused; and give no container more than the quota allows.
Anything else is refused as 422 `invalid`, with the field's reason. `{}` and `[]` are the
installation's, as null. A change to anything else in a template is taken even when its quota is
above a ceiling the chart lowered since. Naming a
resource serving production is refused as `across_the_line`, and one whose class is not set as
`not_classified`. A template made the default while another decision made a different one the
default is refused as 409 `default_taken`; trying again takes the place from it.

## Refusals

| Status | `error` | When |
| --- | --- | --- |
| 403 | `forbidden` | The capability the table above names is not held |
| 404 | `not_found`, `no_application`, `no_template` | No environment, resource, application, template or binding of that name or id; `no_template` also when none is named and the installation has no default |
| 409 | `in_use` | Removing a production environment something still names: deployments, role bindings, versions, resource bindings, secrets, mapped domains; an ephemeral one is taken down whole instead |
| 409 | `too_many_for_application`, `too_many_ephemeral` | The application, or the installation, has as many ephemeral environments as the installation allows. The body names them: [At the count](#at-the-count) |
| 409 | `template_above_ceiling` | The template's quota or limits are more than the installation's ceiling now allows (the chart lowered it after the template was set); the decision's record names the template and why. Change the template first |
| 409 | `being_removed` | The cluster still removes an environment of that name. Try again later |
| 409 | `not_its_environment` | Binding an application's resource in an ephemeral environment of another application, which holds nothing of this one (D-98, #654) |
| 409 | `already_set`, `not_classified`, `used`, `schema_taken`, `conflict` | A resource's class is set already, or not yet; a binding a deployment used; a schema's name another binding's; a binding that changed meanwhile |
| 409 | `not_listed` | Binding a resource that the chart no longer lists |
| 409 | `default_taken` | Another decision made a different template the default meanwhile; trying again takes the place from it |
| 422 | `invalid` | A field: an environment's name or type, with `fields`; a missing `resource`; a class that is neither |
| 422 | `application_required` | An ephemeral environment asked for without the application it belongs to |
| 422 | `ephemeral` | Setting the quota of an ephemeral environment, whose quota is its template's |
| 422 | `invalid` | A request about a parked message with a field that is not valid. [Messages an application did not take](#messages-an-application-did-not-take) gives the fields |
| 409 | `delivery_waiting` | A request to deliver a parked message again for a durable consumer whose earlier request to deliver again waits, with a reason in `waiting`. Ask again after the operator does that request, or drop the message |
| 409 | `too_many_waiting` | A request about a parked message in an environment where 100 requests wait for the operator. Ask again in about 30 seconds |
| 429 | `too_many_calls` | More than 30 requests about parked messages in a minute from the caller in one environment, on this node. `retry-after` gives the wait in seconds |
| 409 | `not_in_force` | A request to deliver a parked message again to a durable consumer that does not take messages in the environment now, as the operator last reported. Drop it, or ask again once it does |
| 422 | `confirmation_required` | A removal whose `confirm` is not the environment's name |
| 422 | `expiry_too_long`, `invalid_expiry`, `not_ephemeral` | `expires_in` past the installation's maximum, or not a whole number of seconds from 60; extending a production environment |
| 422 | `across_the_line`, `schema_too_long`, `schema_too_long_elsewhere`, `schema_reserved` | D-57's line, or a schema's name PostgreSQL would cut or reserves ([D-63](adr/0063-schema-names-carry-ehos-and-fit-when-chosen.md)) |
| 502 | `cluster_refused` | The cluster refused the environment's object or could not be reached; nothing changed |

### At the count

A refusal at a count of ephemeral environments names the environments that count, so that the
caller can choose one to remove. Beside `error` and `message`, the body has `cap`, the maximum;
`environments`, at most 20, in the order of their names; and `more`, how many others the caller
may read:

```json
{
  "error": "too_many_for_application",
  "message": "This application has the maximum number of ephemeral environments: 3. Remove one, then try again.",
  "cap": 3,
  "environments": [
    {
      "name": "office-pr-12",
      "application": "office",
      "expires_at": "2026-11-05T09:00:00Z",
      "build": {
        "id": "7c1e…",
        "image": "registry.example.com/office@sha256:…",
        "image_digest": "sha256:…",
        "manifest_digest": "sha256:…",
        "bundle_digest": "…",
        "openapi": null,
        "ref": "refs/pull/12/merge",
        "source": {"kind": "github_run", "repository": "acme/office", "commit": "4f2a…", "run_id": 41, "…": "…"},
        "stated": {"pull_request": {"number": 12, "head": "9b3d…", "title": "Rooms by floor"}},
        "registered_at": "2026-11-04T09:00:00Z",
        "registered_by": null
      }
    }
  ],
  "more": 0
}
```

- A person or an agent with one of the platform capabilities gets every ephemeral environment
  that counts.
- A pipeline gets none. The run of a pull request gets only its own environment, if it counts
  ([D-121](adr/0121-a-pipeline-credential-exchanged-for-a-pull-request-reaches-only-that-pull-request-s-ephemeral-environment.md)).
- `application` is null for an environment of no application.
- `build` is the build of the newest deployment there that is in force or about to be. It is null
  if that deployment names no build or there is no deployment. It is also null if the caller cannot
  read the builds of the application of that deployment: `ehos.application.deploy`,
  `ehos.application.register` or `ehos.release.approve` in it. A pipeline gets no build.
- `build` has the shape that `GET /api/v1/applications/:name/builds` gives
  ([builds-api.md](builds-api.md)), without the commits stated before the build. `source` is what the
  token of GitHub named, and is null for a build that a person registered. `stated` is what the run
  or the person stated, which EHOS does not check.

The record of the refusal keeps the maximum, the ids of the environments in the list, how many more
there are, and what the caller sent. It keeps no name, ref or title.

The decision is
[D-156](adr/0156-a-person-chooses-which-build-runs-in-an-ephemeral-environment-and-the-template-previews-a-pull-request-only-when-its-repository-turns-previews-on.md).
