---
status: accepted
date: 2026-11-16
decision-makers: [Emil]
consulted: [D-92, D-149, D-179, "#1623", "EmpoweredHouse/ehos-tools#924"]
---

# D-180 · The data tunnel's wire is one package in ehos-tools, `ehos_tunnel`, that the data gateway, eh-os's tests and `ehosctl` share

## Context and problem statement

[D-179](0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md)
sets the wire between a client and the data gateway: a session's P-256 key as a
`SubjectPublicKeyInfo` and its SHA-256 fingerprint, a self-signed client certificate, a path, a
WebSocket subprotocol, the refusals before the upgrade and the close codes after it. Three programs
speak it, in two repositories:

- the data gateway, the server side, in eh-os (step 5 of Stage 14, #1623);
- `ehosctl db connect` and `db tunnel`, the client side, in ehos-tools
  ([EmpoweredHouse/ehos-tools#924](https://github.com/EmpoweredHouse/ehos-tools/issues/924));
- eh-os's cluster tests, which must open a tunnel before a released `ehosctl` can, so they need a
  client too.

Written three times, the same constants and the same encoding drift, and nothing but the closing
test of the stage would find it. [D-92](0092-the-installation-code-is-a-package-in-ehos-tools-and-ehos-s-release-carries-the-chart-and-modules-it-installs.md)
solved the same shape for the installation code with a package in ehos-tools that both use.

## Decision drivers

1. One copy of what both sides must agree on byte for byte.
2. eh-os's tests open a tunnel with the client `ehosctl` ships, not a second one.
3. Nothing of EHOS in `ehosctl`, and nothing of Phoenix in the package (D-92's driver 5).
4. A change of the wire is released once, and each side moves to it by a pin it can see.

## Considered options

1. **A package in ehos-tools, `ehos_tunnel`**, that eh-os depends on by a tag's commit, as it does
   `ehos_platform`, and `ehosctl` by path.
2. **No package**: each side writes D-179 itself; the stage's closing test runs the released
   `ehosctl` against the gateway.
3. **A package inside eh-os** that `ehosctl` takes as a sparse git dependency.

## Decision outcome

Chosen option: **"A package in ehos-tools, `ehos_tunnel`"**, because it keeps one copy, gives eh-os's
tests `ehosctl`'s own client, and follows the way D-92 already shares code between the two
repositories.

What it holds, and nothing else:

- **The key**: making a session's P-256 key pair, its `publicKey` as D-179 encodes it, reading one
  back with a refusal of any other curve or encoding, and its fingerprint.
- **The certificate**: a self-signed X.509 certificate for a key, as a client presents it.
- **The protocol**: the path, the subprotocol, the refusals' statuses and words, the close codes
  and the end reasons D-179 lists.
- **The client**: a local listener on the loopback address that opens one tunnel per accepted
  connection at a gateway's URL, with the session's certificate, verifying the gateway against a
  given CA, and says why a tunnel was refused or closed.

The gateway's server side stays in eh-os (`EHOS_ROLE=gateway`): it decides admission with the
governance plane and holds the instance's connection, which is EHOS's alone. It takes the
protocol's constants and the key's fingerprint from the package. The governance plane takes only the
key's reading and fingerprint.

The package depends on Erlang's `:public_key` and `:ssl` and on `mint_web_socket`, nothing of
EHOS's or Phoenix's. It is released by tags `ehos_tunnel-vX.Y.Z` with a `CHANGELOG.md`, as
`ehos_platform` is ([D-91](0091-every-component-releases-the-same-way-and-says-which-interfaces-it-produces-and-accepts.md)).

### Consequences

- Good, because the constants and the key's encoding exist once, and a client and the gateway built
  from the same tag agree.
- Good, because eh-os's cluster tests drive the gateway with the client `ehosctl` ships.
- Bad, because a change of the wire is a release of the package, then a pin in eh-os and an
  `ehosctl` release: three steps where one repository would need one.
- Bad, because eh-os's build depends on one more private package of ehos-tools, fetched as
  `ehos_platform` and `ehos_design` are.
- Neutral: a client in another language still writes D-179 itself; the package is a reference, not
  the wire's definition, which stays D-179.

### Confirmation

- The package's own tests in ehos-tools: a key round-trips, another curve or encoding is refused, a
  certificate verifies with its key, and its client tunnels bytes through a test server.
- eh-os's `test/cluster/data_gateway_test.exs` opens its tunnels with `EhosTunnel`'s client, and
  `mix.exs` pins the package by a tag's commit.
- `ehosctl`'s `db connect` and `db tunnel` use the same client (EmpoweredHouse/ehos-tools#924).

## Pros and cons of the options

### A package in ehos-tools

- Good, because there is one copy, and ehos-tools already releases packages eh-os pins.
- Bad, because the wire's change needs a release before eh-os can use it.

### No package

- Good, because nothing is released between the two sides.
- Bad, because two implementations of the same constants drift, and eh-os's tests need a third
  client of their own.

### A package inside eh-os

- Good, because the gateway and the package change in one pull request.
- Bad, because `ehosctl` would build from eh-os's tree, which D-92 turned down for the installation
  code, and eh-os is no package's place.

## More information

Decided under [#1623](https://github.com/EmpoweredHouse/eh-os/issues/1623), on the user's question
of 16 November 2026 whether the tunnel's code is shared.

Revisit if a second client in another language has to be kept, or if the gateway's server side
grows a part a client needs too.
