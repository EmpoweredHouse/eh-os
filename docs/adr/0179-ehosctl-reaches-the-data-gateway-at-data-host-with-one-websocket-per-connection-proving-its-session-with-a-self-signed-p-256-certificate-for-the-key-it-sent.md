---
status: accepted
date: 2026-11-16
decision-makers: [Emil]
consulted: [D-116, D-149, D-158, D-171, "#1606", "RFC 6455", "RFC 8446", "RFC 5280"]
---

# D-179 · `ehosctl` reaches the data gateway at `data.<host>` with one WebSocket per connection, proving its session with a self-signed P-256 certificate for the key it sent

*Amended by [D-181](0181-the-data-gateway-s-certificate-comes-from-a-ca-the-chart-makes-which-ehosctl-keeps-from-its-first-login-as-it-keeps-the-data-ca.md) (accepted, 16 November 2026):* the gateway's certificate comes from a CA the chart makes, not the console's issuer, and `ehosctl` keeps that CA from its first login as it keeps the data CA; no DNS record is added.

## Context and problem statement

[D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md)
puts a person's database session through a data gateway: an address of its own, passed through by
name on the HTTPS entry point, `wss` only, one WebSocket per TCP connection, a TLS client
certificate for the session's key, the session's identifier, and the target taken from the session.
[D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
adds binary frames carrying one connection's bytes, up to the role's three connections.

They leave open what a client and the gateway must agree on byte for byte. Step 4 of Stage 14
(#1606) takes a session's `publicKey` as any base64 of up to 1024 characters, because no client
existed to say what it holds. Step 6, `ehosctl db connect` and `db tunnel`
([EmpoweredHouse/ehos-tools#924](https://github.com/EmpoweredHouse/ehos-tools/issues/924)), is
written from this record in another repository and released apart from EHOS, so a change made later
needs both sides to move together. The same holds for the gateway's name, which an installation's
DNS and certificate have to carry.

## Decision drivers

1. One description that a second client, not `ehosctl`, could be written from.
2. Nothing the client sends the gateway is a secret, and nothing the gateway must parse before it
   knows the session's key is more than a path and a TLS handshake.
3. A key type and a certificate that Erlang's `:ssl` and `:public_key`, OpenSSL and Go's
   `crypto/tls` all make and check with no library beyond them.
4. A version on the wire, so that a later change can run beside this one.
5. No new public surface but the gateway's own name, and no DNS record an installation already has
   to change.

## Considered options

The session's key:

1. **ECDSA on P-256**, the public half sent as its DER `SubjectPublicKeyInfo`.
2. **Ed25519**, the same way.
3. **Any key the client likes**, its type read from the `SubjectPublicKeyInfo`.

The gateway's address:

1. **`data.<host>`**, with a certificate of its own from the console's issuer.
2. **The same name, its certificate by HTTP-01** through the ingress controller.
3. **A second name on the console's own certificate.**

How the tunnel says what it is:

1. **A WebSocket subprotocol**, `ehos-tunnel.v1`, and the version in the path.
2. **Nothing**: the path alone.

## Decision outcome

- **ECDSA on P-256**, because every TLS 1.3 stack offers `ecdsa_secp256r1_sha256` for a client's
  signature, while Ed25519 in a TLS client certificate is optional in RFC 8446 and missing from
  some stacks a later client may use; and one type means one check.
- **`data.<host>`, its certificate from the console's issuer**, because the wildcard address an
  installation already has reaches it, and its key is not the console's; the cost is one DNS
  record where certificates are public (below).
- **A subprotocol and a versioned path**, so a client and a gateway that do not speak the same
  version find out at the upgrade, not in the middle of PostgreSQL's bytes.

### The session's key

- `ehosctl` makes an ECDSA key pair on the curve P-256 for each session, from the system's random
  source, and keeps the private half in memory only (D-149).
- Opening the session sends the public half as `publicKey`: base64 with padding (RFC 4648, section
  4) of the DER encoding of its `SubjectPublicKeyInfo` (RFC 5280), with the algorithm
  `id-ecPublicKey` and the curve `prime256v1`, a point uncompressed. EHOS refuses any other value
  when the session opens, so a session no tunnel can use is never made.
- The key's fingerprint is the SHA-256 of those DER bytes. The gateway sends the governance plane the
  fingerprint of the key in the client's certificate; the governance plane compares it with the
  session's.

### What opening a session answers

The session that `POST /api/v1/applications/:name/environments/:environment/sessions` and
`GET /api/v1/sessions/:id` return gains what the client needs to connect, none of it a secret:

- `tunnel.url`: `wss://data.<host>/v1/sessions/<id>/tunnel`, and `tunnel.protocol`:
  `ehos-tunnel.v1`;
- `database`: the instance's host name, which the instance's certificate carries
  (`<instance>-rw.<data namespace>.svc`), its port, the database (`apps`) and the role's name as
  the user;
- `dataCa`: the data CA's certificate in PEM and the SHA-256 of its `SubjectPublicKeyInfo` in
  base64, which `ehosctl` compares with the one it keeps (D-149).

`GET /api/v1/data-ca` answers the same `dataCa` to any signed-in principal, so `ehosctl login` keeps
it before the first session.

### The gateway's address

- The gateway answers at `data.<host>`, `<host>` being the console's, on the HTTPS entry point,
  passed through by name to the gateway, which ends TLS itself (D-149). It serves nothing else on
  that name.
- Its certificate is for that name alone, from the issuer the console's certificate comes from. Where
  certificates are public
  ([D-158](0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md)),
  that is the console's DNS-01 account, and the company's DNS gets one more record:
  `_acme-challenge.data.<host>`, a `CNAME` to acme-dns, as the console's is. `ehosctl install`
  prints it, and the console's page of DNS records shows it. Until it exists, the gateway has no
  certificate and serves no session; the console is not affected.
- A client verifies the gateway's certificate against the CA it trusts for the console (D-149).

### The tunnel

- **One request per TCP connection**: `GET /v1/sessions/<id>/tunnel` over HTTP/1.1, upgraded to a
  WebSocket (RFC 6455), `<id>` the session's identifier as EHOS gave it. The request carries
  `Sec-WebSocket-Protocol: ehos-tunnel.v1` and nothing that authenticates: no `Authorization`, no
  cookie, no query.
- **TLS 1.3 only.** The client presents an X.509 certificate signed by the session's key with
  `ecdsa_secp256r1_sha256`, for that key, self-signed. The gateway reads only its key, which the
  handshake proved the client holds; it reads no name, date or extension of it. A handshake
  without a certificate fails before any HTTP.
- **Before the upgrade**, a refusal is an HTTP status with a JSON body
  `{"error": {"reason": <word>, "message": <sentence>}}`:

  | Status | `reason` | When |
  | --- | --- | --- |
  | 400 | `malformed` | not a WebSocket upgrade, not this path, an identifier that is not one, no `ehos-tunnel.v1` |
  | 403 | `refused` | the key is not the session's, or there is no such session: the two are not told apart |
  | 409 | `ended` | the session ended, or expired; `endReason` says why, as the API does |
  | 429 | `too_many` | the session has all its tunnels open (3), or the source address or the gateway is at its bound |
  | 502 | `instance_unreachable` | the gateway could not connect to the session's instance |
  | 503 | `unavailable` | the governance plane does not answer; open tunnels are kept |

- **After the upgrade**, binary frames carry the bytes of the one TCP connection, in order, with
  nothing added; frames are not messages of PostgreSQL's. A frame is at most 1 MiB. A text frame
  closes the tunnel with 1003, a larger frame with 1009. The gateway sends a ping every 30 seconds
  and closes a tunnel that has sent nothing, a pong included, for 90 seconds.
- **The gateway closes a tunnel** with:

  | Code | Reason text | When |
  | --- | --- | --- |
  | 1000 | — | the instance or the client ended the connection |
  | 1001 | — | the gateway is stopping, as in its own deployment |
  | 1011 | — | something failed in the gateway |
  | 4001 | the session's end reason, one word (`ended`, `expired`, `deployment`, `revoked`, …) | the session ended, or the gateway closed it at its expiry |

  `revoked` is new: the session ended because its person no longer holds the right, or is
  disabled, which the gateway's check every fifteen seconds finds (D-116).
- **The version.** A change a client must follow is a new subprotocol, `ehos-tunnel.v2` with
  `/v2/…`, which the gateway serves beside the old one while a released `ehosctl` uses it.

### Consequences

- Good, because a second client can be written from this record and the API's reference alone.
- Good, because the gateway decides from a path and a handshake, and a request without a
  certificate costs it a refused handshake.
- Good, because the key type is the same in every stack, and the governance plane compares two
  hashes, never parses a certificate.
- Good, because a client and a gateway on different versions fail at the upgrade with a status
  that says so.
- Bad, because an installation with public certificates adds a DNS record before its gateway
  serves; one upgraded without it runs a gateway with no certificate. Mitigation: `ehosctl install`
  prints the record, the console's DNS page shows it and checks it, and the release's notes say so.
- Bad, because a session opened before an `ehosctl` that knows this record exists has a key that
  may not be P-256: step 4 took any base64. No client opened one, so none exists outside tests.
- Bad, because a refusal for another key and for a session that does not exist look the same, which
  is what keeps the identifier useless without the key, and leaves the person to read EHOS's API for
  why.
- Neutral: the gateway's own name is one more host an installation's DNS answers for; the wildcard
  record it already has covers it.

### Confirmation

- The governance plane's tests: opening a session with a `publicKey` that is not a P-256
  `SubjectPublicKeyInfo` is refused; the session's response carries `tunnel`, `database` and
  `dataCa`, and `GET /api/v1/data-ca` answers the same CA.
- The gateway's tests: each refusal in the table above, the close codes, a text frame and a frame
  past 1 MiB, the missing subprotocol, a handshake without a certificate.
- `test/cluster/data_gateway_test.exs`: bytes pass both ways for the session's key at `data.<host>`
  through the ingress controller, and the cases of D-149's Confirmation that are the gateway's.
- ehos-tools' tests of `ehosctl db connect` and `db tunnel` against this record (EmpoweredHouse/ehos-tools#924).

## Pros and cons of the options

### ECDSA on P-256

- Good, because every TLS 1.3 stack signs a client certificate with it.
- Bad, because its signatures need a random nonce, so a weak random source leaks the key; Erlang
  and Go draw it from the system's.

### Ed25519

- Good, because it is deterministic and small.
- Bad, because a TLS client certificate with it is optional in RFC 8446, and some stacks, older
  OpenSSL in tools a person might use among them, do not offer it.

### Any key

- Good, because a client picks what it has.
- Bad, because the governance plane or the gateway parses and checks key types it has no need for,
  and each type is one more case to test.

### `data.<host>` with a certificate from the console's issuer

- Good, because the address already resolves through the installation's wildcard record.
- Good, because the gateway holds a key of its own, which opens nothing of the console's.
- Bad, because public certificates need one more DNS record.

### The same name, by HTTP-01

- Good, because no DNS record is added.
- Bad, because the ACME solver would run in the governance plane's namespace, which D-158 keeps
  free of one.

### A second name on the console's certificate

- Good, because nothing is issued or added.
- Bad, because the gateway would hold the console's key, and a gateway taken over could pose as
  the console.

### A subprotocol and a versioned path

- Good, because a mismatch is a refused upgrade.
- Bad, because a client must send a header a plain WebSocket tool does not send unless told.

### The path alone

- Good, because it is one thing less.
- Bad, because a change of the bytes inside a frame could not be told from the request.

## More information

Decided under [#1623](https://github.com/EmpoweredHouse/eh-os/issues/1623).

- Stage 14's plan: [stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md), step 5.
- [RFC 6455](https://www.rfc-editor.org/rfc/rfc6455) (WebSocket), [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446)
  (TLS 1.3), [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280) (`SubjectPublicKeyInfo`).

Revisit if a client cannot make P-256 keys, if a session's bytes must be read by the gateway, or if
the gateway comes to serve port sessions (#1070).
