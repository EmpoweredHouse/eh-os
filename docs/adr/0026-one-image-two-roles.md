---
status: accepted
date: 2026-09-23
decision-makers: [Emil]
---

# D-26 · The governance plane and the operator ship as one image with two roles

*Amended by [D-214](0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md) (accepted, 30 November 2026, not built yet):* the image also runs as `mcp`, the MCP server AI assistants reach, with no database connection, no OpenBao access, no signing key and no access to the cluster's API.

*Amended by [D-206](0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md) (accepted, 27 November 2026, not built yet):* the image also
runs as `bus-proxy`, an application's proxy to NATS in `ehos-bus`, with that application's NATS
credential, no service account token, and a network rule that lets it reach only NATS.

*Amended by [D-171](0171-a-person-s-database-session-gets-a-role-that-is-made-as-its-binding-s-roles-are-a-member-of-its-schema-s-read-or-write-group-with-a-password-only-the-person-s-client-knows-and-openbao-makes-none.md) (accepted, 12 November 2026):* the image has one more role, the keeper, which ends a person's database session's connections on each instance and has no access to the cluster's API.

*Amended by [D-149](0149-a-person-s-database-session-reaches-its-instance-through-a-data-gateway-of-its-own-not-the-governance-plane.md) (accepted, 28 October 2026, not built yet):* the image also runs as `gateway`, which carries people's database sessions to the instances, with no database connection, no OpenBao access, no signing key and no Kubernetes API access.

*Amended on 22 October 2026 ([#692](https://github.com/EmpoweredHouse/eh-os/issues/692)), by [D-135](0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md):* the image has a third role, the egress
proxy: Squid, from Debian's `squid-openssl`, started by its own command, for the governance plane's
proxy ([D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md))
and each application's (D-135). Neither the governance plane nor the operator runs it, and it reads
nothing of EHOS's.

## Context and problem statement

[D-23](../ADR.md#d-23) splits EHOS on the cluster into a governance plane, which serves the console,
the API and agents and may write only EHOS's own cluster objects, and an operator, which opens no
port and holds the narrow permissions that turn those objects into namespaces, workloads and network
rules. The research settled the operator's language: Elixir, on the `bonny` and `k8s` libraries,
with the object definitions as the public contract between the two halves.

What is not settled is how the two halves are built and shipped: one project or two, one release or
two, one image or two.

## Decision drivers

1. The security boundary of [D-23](../ADR.md#d-23) holds: the component facing the world cannot
   touch infrastructure.
2. One EHOS version pins one set of digests ([ARCHITECTURE.md §5.8](../architecture/platform/releases-and-compatibility.md)),
   so fewer artifacts is simpler to version, sign and promote.
3. The two halves share the definitions of the cluster objects and must not drift apart.
4. The operator can be replaced later, so the coupling between the halves is the object definitions
   and nothing else.

## Considered options

1. Two repositories, two images.
2. One umbrella project with two applications and two releases, one image each.
3. One Mix project and one image, with the role chosen when the workload starts.

## Decision outcome

Chosen option: **"One project, one image, the role chosen at start"**, because the security
boundary is enforced by the cluster rather than by which code is present in the image, and one
artifact is the simplest thing to pin, promote and test.

- The release starts either the governance supervision tree or the operator supervision tree, never
  both, selected by one environment variable.
- The distribution runs them as two workloads with **different service accounts**: the governance
  plane's may write only EHOS objects; the operator's holds the narrow permissions in managed
  namespaces. That is where [D-23](../ADR.md#d-23)'s boundary is enforced.
- Module boundaries between the halves are checked at compile time with the `boundary` library, as
  in `ehos-contract`. The operator does not call governance modules and the reverse; both depend on
  the object definitions.
- Local development may start both roles in one node for convenience; nothing in production does.

### Consequences

- Good, because one digest per EHOS version covers both halves.
- Good, because the object definitions are one module used by both sides, so they cannot disagree.
- Bad, because the governance image contains operator code, and the reverse. It cannot use it
  without the cluster permissions its service account lacks, so this costs image size, not security.
- Bad, because an operator rewritten in another language would become a second image. That is the
  replacement path [D-23](../ADR.md#d-23) anticipates, and the object definitions are what make it cheap.

### Confirmation

- A test starts the release in each role and asserts the other role's supervision tree is absent.
- A cluster test uses the governance plane's service account to create a pod, a secret and a network
  policy, and asserts each is refused by the cluster.
- The compile gate fails on a call across the boundary.

## Pros and cons of the options

### Two repositories

- Good, because the separation is maximal.
- Bad, because the object definitions are duplicated or become a third package, and every change to
  them is a coordinated release across repositories before anything exists to coordinate.

### Umbrella with two releases

- Good, because each image carries only its own code.
- Bad, because two artifacts per version for a benefit that is size, not security.
- Neutral: this remains the fallback if image size or start-up time ever matters.

### One project, one image, two roles

- Good, because it is the simplest build, version and test story.
- Bad, because the boundary depends on correct service accounts in the distribution, which is why
  the cluster test above exists.

## More information

Revisit if the operator is rewritten outside Elixir, or if the combined image grows enough to matter
on a small on-premises server.
