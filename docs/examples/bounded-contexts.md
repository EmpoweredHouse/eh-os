# Reference bounded contexts: Sales and Delivery

These are implementation specifications. They deliberately model two different meanings of the same customer relationship and share only versioned contracts and IDs.

## Context map

Sales is upstream for the event that an opportunity was won. Delivery consumes that published event through a translation layer and owns whether to accept the work. Sales does not write an engagement; Delivery does not modify an opportunity. Delivery's intake workflow is a component within Delivery, not a third bounded context.

## Sales

**Purpose:** turn qualified commercial opportunities into recorded commercial commitments.

Owned model: `Opportunity` with UUID, tenant, customer reference, title, stage (`draft`, `qualified`, `won`, `lost`), amount in integer minor units, ISO currency, commercial scope summary, version and timestamps. Money never uses floating-point storage. Customer reference is an opaque identifier, not a shared customer object.

Owned tables in the `sales` schema: opportunities, command receipts, outbox. Private modules include schemas, repo and invariant logic. Export only API and contract DTOs/events.

| Operation | Input | Invariants / result | Capability |
| --- | --- | --- | --- |
| `sales.create_opportunity.v1` | Customer ref, title, amount, currency, scope | Valid money/currency; create draft in current tenant | `sales.opportunity.create` |
| `sales.qualify_opportunity.v1` | ID, expected version | Draft only; complete required commercial fields | `sales.opportunity.qualify` |
| `sales.win_opportunity.v1` | ID, expected version, idempotency key | Qualified only; optimistic version check; emit one won event | `sales.opportunity.win` |
| `sales.get_opportunity.v1` | ID | Return authorized public view; inaccessible IDs do not leak existence | `sales.opportunity.read` |

Winning returns a receipt of the Sales decision, not a promise that Delivery has accepted it. An identical idempotency key and payload returns the stored result. Reusing that key with a different canonical payload returns conflict. A concurrent second win with another key cannot emit a second won event.

Event `sales.opportunity_won.v1` contains:

```json
{
  "event_id": "uuid",
  "type": "sales.opportunity_won.v1",
  "tenant_id": "tenant-a",
  "occurred_at": "RFC3339 timestamp",
  "correlation_id": "uuid",
  "causation_id": "winning-command-id",
  "producer": "sales",
  "producer_version": "1.0.0",
  "data": {
    "opportunity_id": "uuid",
    "opportunity_version": 3,
    "customer_ref": "customer-42",
    "title": "Customer portal",
    "scope_summary": "Build and validate a customer portal",
    "amount_minor": 500000,
    "currency": "PLN"
  }
}
```

Actual fixtures use valid UUIDs and timestamps. Full private notes, raw model prompts and sales-person secrets never enter the integration event. Event permissions are an explicit part of the contract.

## Delivery

**Purpose:** accept commercial handoffs and establish accountable delivery engagements.

Owned models:

- `Intake`: source event/opportunity, tenant, immutable intake snapshot, status, rejection reason, attempt metadata and execution IDs.
- `Engagement`: UUID, tenant, source opportunity, customer reference, agreed intake scope snapshot, status (`planned`, `active`, `completed`), accountable lead, version and timestamps.

Owned tables in `delivery`: intakes, engagements, inbox, command receipts, workflow state and outbox. A unique `(tenant_id, source_opportunity_id)` constraint prevents multiple engagements from duplicate or re-identified source events. Inbox uniqueness on `(consumer, tenant_id, event_id)` handles transport duplication.

| Operation | Input | Invariants / result | Capability |
| --- | --- | --- | --- |
| `delivery.accept_handoff.v1` | Validated won-event projection, idempotency key | Authorized source/tenant; create intake and planned engagement or business rejection | `delivery.handoff.accept` |
| `delivery.assign_lead.v1` | Engagement ID, lead ref, expected version | Lead eligible within tenant; optimistic locking | `delivery.engagement.assign` |
| `delivery.activate_engagement.v1` | ID, expected version | Planned and lead assigned | `delivery.engagement.activate` |
| `delivery.get_engagement.v1` | ID | Authorized public view | `delivery.engagement.read` |

For deterministic rejection testing, Delivery accepts only a configured set of currencies and requires a nonempty scope. These are example Delivery policies, not kernel rules. Rejected handoffs are recorded with a stable reason and no engagement. A business exception does not automatically undo the Sales win.

Delivery publishes `delivery.engagement_created.v1` with engagement ID, source opportunity ID and status; or `delivery.handoff_rejected.v1` with source reference and a non-sensitive reason code. Each carries the shared envelope. Subsequent lead assignment and activation have their own domain events.

## End-to-end execution

1. Authorized user creates and qualifies an opportunity in tenant A.
2. Win command commits opportunity state, command receipt and won event in one Sales transaction.
3. Relay reads the outbox and offers the event to the declared Delivery subscriber.
4. Subscriber authenticates as the configured integration principal, verifies source provenance and tenant grant, and invokes the governed Delivery entry point. It does not impersonate the original user; original actor is audit provenance only. Revoking the service grant blocks new/deferred processing.
5. Delivery atomically records inbox receipt, intake, engagement (if accepted), command receipt and outgoing event. Processing failures roll back this entire transaction.
6. Delivery's acknowledgement lets the relay mark delivery success. A lost acknowledgement repeats delivery safely.
7. The operator follows correlation from Sales command through outbox delivery to Delivery result. Long waits use linked spans plus durable execution IDs.

Source authenticity for the trusted in-process relay is established from registered publisher/outbox ownership. External event ingestion requires authenticated transport and producer validation; trusting a JSON `producer` field is insufficient.

## Failure behavior

| Failure | Required behavior |
| --- | --- |
| Crash before Sales commit | No state change or event; retry permitted |
| Crash after Sales commit, before relay | Pending outbox event survives and is delivered after restart |
| Crash during Delivery transaction | No partially created engagement or inbox receipt |
| Crash after Delivery commit, before ack | Redelivery returns prior outcome; exactly one engagement remains |
| Unsupported currency | Durable business rejection, no infinite retry, operator can investigate |
| Permission revoked while queued | Execution denied/blocked pending authorized resolution; no domain effect |
| Same event ID with different payload | Conflict/security exception; do not silently accept altered content |
| New event ID for already accepted opportunity | Unique business key prevents second engagement; return consistent existing outcome or explicit conflict |
| Event schema unsupported | Quarantine with reason; do not discard or guess a translation |
| Telemetry exporter unavailable | Domain work completes; durable execution and outbox evidence remain |

## Fixtures and demonstration

Provide two tenants, a sales operator, delivery lead, read-only observer and narrowly scoped integration principal. Seed one qualified opportunity per tenant and one unsupported-currency case. UI and CLI demo use the same public operations.

The executable reference demo must show success, denial, rejection, redelivery and worker restart. Include a second contract-compatible Delivery test implementation selected through host configuration to prove the kernel contains no hardcoded Delivery assumptions. The replacement is a test fixture, not a third production domain.
