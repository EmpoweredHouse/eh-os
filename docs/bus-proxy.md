# The bus proxy's HTTP interface, version 1

This page is the reference for the HTTP interface of the bus proxy. It is for a developer who
writes or checks the adapter through which an application publishes and receives events. The
[glossary of eh-os](architecture/glossary.md) defines the words of this page.

Each application that publishes or subscribes in an environment has a bus proxy of its own. The
proxy holds the NATS user of the application, so that no workload of the application holds one.
The proxy checks each message against what is approved for the application in that environment,
and then passes it to NATS JetStream. A workload finds its proxy at the address in `EHOS_BUS_URL`.

The interface has three calls:

- `POST /v1/publish` gives a batch of messages to JetStream.
- `POST /v1/fetch` takes the next messages of one durable consumer.
- `POST /v1/ack` acknowledges one message.

## What all calls share

| Item | Value |
| --- | --- |
| Transport | HTTP/1.1, in plain text, inside the installation. |
| Body of a request | A JSON object, with `content-type: application/json` and a `content-length`. |
| Body of an answer | A JSON object. |
| Version | `/v1` in each path. |

### Errors

Each refusal has this body:

```json
{"error": {"reason": "not_approved", "message": "billing.invoice_voided.v1 is not approved for this application here"}}
```

The adapter decides from the HTTP status what to do. The `message` is for a person, and can change.

| Status | `reason` | What it means | What the adapter does |
| --- | --- | --- | --- |
| 400 | `invalid` | The proxy cannot read the request, a value is outside its bound, or the body nests deeper than 32 levels. | Raise. A new try gives the same answer. |
| 403 | `not_approved` | A name or a field of a message is not approved for the application in this environment. | Raise. |
| 403 | `not_granted` | The application is not granted this consumer or name, or the acknowledgement is not of its own consumers. | Raise. |
| 404 | `not_found` | The path is not a route of the proxy. | Raise. |
| 411 | `length_required` | The request has no `content-length`, or it is chunked. | Raise. Send the body with its length. |
| 413 | `too_many` | The batch has more than 100 messages. | Raise. |
| 413 | `too_large` | A message is larger than 256 KiB or than the NATS server accepts, or the body is larger than the route accepts. | Raise. |
| 503 | `unavailable` | NATS does not answer, no stream takes the name yet, the consumer is not there yet, or the body did not arrive within 30 seconds. | Return an error and try again later. |
| 503 | `busy` | The proxy serves a publish already, or a fetch for the same consumer and name. | Return an error and try again later. |

A status of 4xx is an error that a new try does not correct. A status of 503, any other 5xx and a
lost connection are errors that a new try can correct.

## Publish a batch

`POST /v1/publish` gives a batch of messages to JetStream. The proxy answers `200` when JetStream
holds each message of the batch.

```json
{
  "messages": [
    {
      "id": "0f9c2e4a-6b1d-4c8e-9a3f-2d7b5e1c8a90/billing.invoice_issued.v1",
      "key": "5d41402abc4b2a76b9719d911017c592",
      "name": "billing.invoice_issued.v1",
      "correlation_id": "c2a7f1d3-5e8b-4a6c-b9d2-7f3e1a5c8b40",
      "payload": {"invoice_id": "inv-1", "total": "10.00"}
    }
  ]
}
```

| Field | Value |
| --- | --- |
| `messages` | A list of 1 to 100 messages. |
| `id` | The id of the message. It is the same each time the relay publishes the message. |
| `key` | The key that tells one event from another. |
| `name` | The published name, with its version. |
| `correlation_id` | The correlation of the source event. |
| `payload` | A JSON object of the fields of the event. |

The `id`, the `key` and the `correlation_id` are each 1 to 512 visible ASCII characters, with no
space.

The answer is:

```json
{"published": 1}
```

### What the proxy checks

The proxy checks each message of the batch before it publishes any message. If one message fails a
check, the proxy refuses the whole batch and publishes nothing.

1. The `name` is a name that the application may publish in this environment. If not, the answer
   is `403 not_approved`.
2. Each key of the `payload` is a field that is approved for that name. If not, the answer is
   `403 not_approved`. A payload can leave out an approved field.
3. The payload in JSON, with the headers of the message, is 256 KiB or smaller. If not, the answer
   is `413 too_large`.

The body of a publish is at most 100 times 260 KiB. If the `content-length` is larger, the proxy
answers `413 too_large` and reads nothing. The proxy refuses a body that nests deeper than 32 levels before it
decodes the body.

### What JetStream receives

The proxy publishes each message on the subject that is its `name`, all messages at the same time.
JetStream receives:

| NATS part | Value |
| --- | --- |
| Subject | The `name`. |
| Body | The `payload`, in JSON. |
| Header `Nats-Msg-Id` | The `id`. JetStream drops a second message with the same id in its duplicate window. |
| Header `Ehos-Key` | The `key`. |
| Header `Ehos-Correlation-Id` | The `correlation_id`. |

If the NATS server does not accept the size of a message, the answer is `413 too_large`. Other
messages of the batch can then be in JetStream already.

If JetStream does not acknowledge each message within 5 seconds, the answer is `503 unavailable`.
JetStream can then hold some messages of the batch. The relay publishes the whole batch again,
with the same ids.

## Fetch the next messages

`POST /v1/fetch` takes the next messages of one durable consumer. A durable consumer is the position
of one engine consumer of the application in the messages of one name. The operator makes one for
each name and engine consumer that the application is granted in the environment.

```json
{"consumer": "billing.ledger:inbox:refunds", "name": "office.refund_paid.v1", "max_messages": 10, "wait_ms": 30000}
```

| Field | Value |
| --- | --- |
| `consumer` | The engine consumer, `<contract id>:inbox:<name>`. |
| `name` | One published name, with its version, that the engine consumer takes. |
| `max_messages` | Optional. The most messages to take, from 1 to 100. The default is 10. |
| `wait_ms` | Optional. The longest time to wait for a message, from 0 to 30000 milliseconds. The default is 30000. |

The proxy first takes the messages that the durable consumer holds now, up to `max_messages`. If
there are none, the proxy waits until a message comes or until `wait_ms` ends. It answers with the
first message, or with no message.

The answer is:

```json
{
  "messages": [
    {
      "id": "7a1e4c2b-9d3f-4e8a-b6c1-5f2d8e7a3b90/office.refund_paid.v1",
      "key": "9e107d9d372bb6826bd81d3542a419d6",
      "name": "office.refund_paid.v1",
      "correlation_id": "4b3f8a1c-2e6d-4f9b-a7c3-1d5e9b2f6a80",
      "payload": {"refund_id": "ref-1"},
      "ack": "$JS.ACK.office.billing_soffice_drefund__paid_dv1_sbilling_dledger_cinbox_crefunds.1.42.17.1764403200000000000.0"
    }
  ]
}
```

Each message has the five fields that its publisher sent, and `ack`. The adapter sends the `ack`
back without a change, to acknowledge the message.

If the application is not granted the consumer and the name, the answer is `403 not_granted`. The
proxy serves one fetch at a time for each consumer and name. A second fetch for the same pair gets
`503 busy`, for example when two pods of the application poll the same consumer.

Set the receive timeout of the HTTP client to more than `wait_ms` plus 6 seconds. The proxy answers
within `wait_ms` plus 1 second when NATS answers, and within 5 seconds more when it does not.

A message can come more than one time, and in any order. The inbox of the application drops a
second copy by its key.

## Acknowledge a message

`POST /v1/ack` acknowledges a message that a fetch gave.

```json
{"ack": "$JS.ACK.office.billing_soffice_drefund__paid_dv1_sbilling_dledger_cinbox_crefunds.1.42.17.1764403200000000000.0"}
```

The proxy sends the acknowledgement to NATS when it is for one of the durable consumers of the
application. If not, the answer is `403 not_granted`. The proxy answers `200` with `{}` when NATS
confirms the acknowledgement. The proxy also answers `200` when the consumer is gone, because its
grant was removed: NATS removed its messages with it.

Acknowledge a message only after the inbox commits it. If the adapter does not acknowledge a
message, NATS gives it again after 30 seconds, then after 1, 2, 5, 10 and 30 minutes, and then
after 1, 2 and 4 hours. After 10 deliveries, EHOS parks the message in the environment, and the
consumer takes the next messages. A person who may deploy the application there sees the parked
message on the page of the environment, and has it delivered again or dropped. A message
delivered again comes in a fetch for the same consumer and name, with the same id and key.

If the proxy cannot read the headers or the payload of a message, it does not give the message to
the adapter. It tells NATS to stop the delivery, and EHOS parks the message at once.

## Where the proxy runs

The operator of EHOS runs the proxy and keeps it current. An installation runs proxies unless
the chart value `events.enabled` is `false`.

| Item | Value |
| --- | --- |
| Namespace | `ehos-bus`. |
| Count | 1 proxy for each application that publishes or subscribes in an environment. |
| Address | The value of `EHOS_BUS_URL`, on port `8080`. |
| Who can connect | The pods of the workload of the application in that environment. |
| What the proxy can connect to | DNS and the NATS server. |
| Configuration | A Secret that the operator writes. A change of the configuration starts a new pod of the proxy. |
| Memory | At most 1 GiB. |

The NATS user of the proxy can publish only the approved names of the application. It can take and
acknowledge messages only from the durable consumers of the application. The operator gives the
proxy a new user after 20 days. Each user expires after 30 days.

While a new version of the application rolls out, the proxy accepts the names and fields of the
old version and of the new version. When no pod of the old version runs, the proxy accepts only
those of the new version. If the new version publishes fewer names, the operator revokes the old
user of the proxy, so that a copy of it stops working.

If the installation does not run events, the operator applies a deployment that publishes or
subscribes without a proxy and without `EHOS_BUS_URL`. The deployment then shows the reason
`EventsNotInstalled`.

### How many events a proxy can hold

The NATS user of the proxy lists each name that the proxy publishes, and two subjects for each
durable consumer. NATS takes a user of a limited size, so the operator limits what a proxy holds:

| What | The most it can hold |
| --- | --- |
| One version of the application | 22 500 bytes of these names |
| All the versions whose pods run during a rollout | 90 000 bytes of these names |

A name takes its length and 3 bytes more. For example, one version can publish about 90 names of
240 characters, or many more short names.

If a version holds more than one version can, the operator does not apply it. A version that runs now
keeps running, and its proxy keeps what it holds. The deployment shows the reason `EventsTooMany`
and the sizes. Publish or subscribe to fewer events, or give them shorter names, and deploy again.

While the operator refuses a version, it keeps the proxy of the version that runs now. It issues the
NATS user of that proxy again before the user expires. If only the pods of the last available
version run, the user holds the names of that version. If that version does not publish or
subscribe, the operator removes the proxy. Otherwise, and if no version was available,
the user keeps the names that the proxy holds. The operator revokes the users
that this proxy replaced. If the operator cannot keep the proxy, the deployment says why after the
sizes. The operator does not change the data or end the database sessions of the application for
a version that it refuses.

During a rollout, the proxy holds the names of each version whose pods can run. If these hold more
than 90 000 bytes, the operator does not apply the workload of the new version, and shows
`EventsTooMany`. When only the pods of the last available version run, the proxy stops holding the
names of the versions before it, and the operator applies the new version on its next pass. If the
pods of another version run, deploy that version again.

The operator checks these sizes only where the installation runs events.

The NATS server takes a user of up to 128 KiB, its `max_control_line`. The chart writes it into the
server's configuration, and the configuration's reloader applies a change of it without a restart.

## Probes

| Path | Answer |
| --- | --- |
| `GET /health/live` | `200` while the proxy runs. |
| `GET /health/ready` | `200` while the proxy is connected to NATS, `503` before. |

## Limits

- The interface does not use TLS. A person who can read the network inside the installation can
  read the messages.
- The proxy does not check the types or the values of the fields. It checks only their names.
- The proxy serves 1 publish at a time. It reads a body for at most 30 seconds.

## Background

- [D-206](adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md):
  events between applications travel over NATS JetStream, through a bus proxy of each application.
- [D-210](adr/0210-an-application-s-adapter-talks-to-its-bus-proxy-in-json-over-http-under-v1-with-a-batch-to-publish-a-long-poll-per-durable-consumer-and-an-opaque-acknowledgement.md):
  the shape of this interface.

## Next steps

- [The application manifest](manifest.md) says how an application declares what it publishes and
  what it subscribes to.
- [The event bus](architecture/system/event-bus.md) describes the parts of the bus.
