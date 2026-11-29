---
status: accepted
date: 2026-11-16
decision-makers: [Emil]
consulted: [D-149, D-158, D-179, "#1623", "RFC 4592", "RFC 8659"]
---

# D-181 · The data gateway's certificate comes from a CA the chart makes, which `ehosctl` keeps from its first login as it keeps the data CA

*Amended by [D-186](0186-the-gateway-ca-s-admission-reads-the-gateway-s-host-from-a-configmap-the-chart-writes-so-that-a-move-to-another-host-is-admitted-in-one-upgrade.md) (accepted, 17 November 2026):* admission reads
the gateway's host from a ConfigMap the chart writes, through a second policy; the first policy
names no host, and holds the gateway's one name to `data.`.

Amends [D-179](0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md)
("The gateway's address": where the gateway's certificate comes from, and what a client verifies
it against) and, for that one point,
[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)
("verifying the gateway's certificate against the CA it trusts for the console").

## Context and problem statement

D-179 gives the gateway `data.<host>` and a certificate from the console's issuer: in an
installation with public certificates
([D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)),
the console's DNS-01 account at Let's Encrypt, with one more `CNAME` in the company's DNS.

Building it on 16 November 2026 (#1623) showed that one record is not enough. The installation's
`CAA` record on `*.<host>` lets only the addresses' account, by HTTP-01, issue under the console's
host, and `data.<host>` is under it, so the console's account is refused (RFC 8659). A `CAA`
record of its own at `data.<host>` makes that name exist, and the wildcard `A` record no longer
answers for it (RFC 4592), so it needs its own `A` record too. The company's DNS would hold ten
records, not seven.

Only `ehosctl` connects to the gateway: never a browser, never an application. It already keeps a
certificate EHOS hands out, the data CA's, from its first login on a machine (D-149).

## Decision drivers

1. No record more in the company's DNS, and no ACME account or challenge for the gateway.
2. A client verifies the gateway's certificate against something that a later governance plane
   cannot swap unnoticed, as for the data CA.
3. The gateway's key opens nothing of the console's.
4. What the gateway's TLS protects stays a second layer: the session's own TLS and channel
   binding protect its password and its data whatever the gateway's certificate.

## Considered options

1. **A CA the chart makes**, kept by `ehosctl` as the data CA is.
2. **The console's account with three records**: `A`, `CNAME` and `CAA` at `data.<host>`.
3. **The addresses' account by HTTP-01**, its solver in `ehos-system`, or the gateway in a
   namespace of its own.

## Decision outcome

Chosen option: **"A CA the chart makes"**, because it adds nothing to the company's DNS and nothing
to ACME, and a client that keeps the data CA keeps one more certificate the same way.

- **The gateway CA.** The chart makes a CA in `ehos-system` with cert-manager, a self-signed root
  that keeps its key when it is renewed (`rotationPolicy: Never`, as the data CA's, D-59), and
  issues from it the gateway's certificate for `data.<host>` alone and the governance plane's
  internal listener's certificate (D-149). Nothing else is issued from it.
- **What a client is given.** `GET /api/v1/data-ca` and a session's answer carry `gatewayCa`
  beside `dataCa`: the CA's certificate in PEM and the SHA-256 of its `SubjectPublicKeyInfo` in
  base64.
- **What a client keeps.** `ehosctl` keeps the gateway CA from its first login to an installation
  on a machine, beyond logging out, refuses a session's answer that names another, and takes a new
  one only when the person types its fingerprint, exactly as D-149 says of the data CA. It verifies
  the gateway's certificate against the kept CA and `data.<host>`, never against the system's
  roots or the console's CA.
- **The address** stays `data.<host>`, which the installation's wildcard `A` record already
  answers for.

### Consequences

- Good, because the company's DNS keeps its seven records, and the gateway asks nothing of
  Let's Encrypt, so no rate limit, CAA or challenge can keep it from serving.
- Good, because the gateway's key is its own and certifies no name of the console's.
- Good, because a governance plane taken over after a person's first login on a machine cannot
  hand that person's client a false gateway CA, as it cannot a false data CA.
- Bad, because a first login on a machine after the governance plane was taken over trusts the
  gateway CA it is given. Mitigation: the session's own TLS and channel binding still keep the
  password and the data from a false gateway (D-149); what a false gateway gets is the session's
  identifier and the bytes it cannot read.
- Bad, because a person's other tools cannot reach the gateway without the gateway CA, which only
  matters for a client that is not `ehosctl`; D-180 has it use `ehosctl`'s.
- Bad, because rotating the gateway CA's key is the installation administrator's work, with the
  fingerprint given to people outside EHOS, as for the data CA.
- Neutral: the internal listener's certificate comes from the same CA. The gateway verifies the
  listener against it by its Service's name, and a client checks `data.<host>`, so neither
  certificate passes for the other.

### Confirmation

- The chart's tests: the gateway's certificate and the internal listener's come from the gateway
  CA, whose key does not rotate; no ACME issuer names `data.<host>`; the public certificates'
  policy is as before.
- The governance plane's tests: the session's answer and `GET /api/v1/data-ca` carry `gatewayCa`.
- `test/cluster/data_gateway_test.exs`: the tunnel opens with the gateway CA from the session's
  answer as the only CA the client trusts.
- ehos-tools' tests of `ehosctl login`, `db connect` and `db tunnel`
  ([EmpoweredHouse/ehos-tools#924](https://github.com/EmpoweredHouse/ehos-tools/issues/924)): the
  gateway CA is kept and pinned as the data CA is.

## Pros and cons of the options

### A CA the chart makes

- Good, because nothing is added to DNS or ACME.
- Bad, because trust in the CA starts at a person's first login, not at a public authority.

### The console's account with three records

- Good, because the gateway's certificate is public, and any client could verify it.
- Bad, because the company keeps ten records, and an installation upgraded without the three has a
  gateway with no certificate.

### The addresses' account by HTTP-01

- Good, because no record is added.
- Bad, because the ACME solver would run in `ehos-system`, which D-158 keeps free of one, or the
  gateway would move to a namespace of its own, against D-149, with network rules of its own.

## More information

Decided under [#1623](https://github.com/EmpoweredHouse/eh-os/issues/1623), on the user's question
of 16 November 2026 whether the gateway needs records of its own in the company's DNS.

Revisit if a client other than `ehosctl` must reach the gateway without EHOS's help.
