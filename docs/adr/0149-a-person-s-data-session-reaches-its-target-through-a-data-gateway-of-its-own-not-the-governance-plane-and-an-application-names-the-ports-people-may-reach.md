---
status: proposed
date: 2026-10-28
decision-makers: [Emil]
consulted: ["#962", "#964", D-26, D-51, D-55, D-115, D-116, D-117, D-125, D-136, "PostgreSQL 18's reserved_connections, pg_use_reserved_connections and log_connections", "HashiCorp Boundary", "Teleport's database access"]
---

# D-149 · A person's data session reaches its target through a data gateway of its own, not the governance plane, and an application names the ports people may reach

Amends [D-116](0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)
(where the tunnel runs, which ports it reaches, and what keeps sessions from taking an instance or
holding back a deployment), [D-26](0026-one-image-two-roles.md) (a third role of EHOS's image),
[D-55](0055-operator-realises-environments-and-deployments.md) (one more membership the admission
policy admits) and [D-136](0136-admission-holds-the-network-rules-the-operator-writes-in-an-environment-to-the-peers-ehos-names-and-runs-no-pod-there-without-its-deny-by-default.md)
(one rule for connections in that admission holds). Leaves
[D-125](0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)
as it is.

## Context and problem statement

D-116, accepted on 17 October 2026, lets a person open a session on an application's database or on
a port it serves. EHOS decides it from their roles, OpenBao makes and drops a PostgreSQL role of
their own, and the client reaches its target through a WebSocket tunnel that the governance plane's
server pipes to the instance or to the application's Service.

D-125, accepted two days later, lets the governance plane connect only to what its network rule
names, and not to another namespace's pods. Read against it on 23 October 2026, D-116's tunnel could
not be built: neither the data instances nor an application's pods are on that list. D-144, accepted
the same day under #962, widened the list. The governance plane would reach every instance's 5432 and
every application's served ports, at all times, each workload narrowing it to its `serves`. #964,
which carried D-144, was never merged.

Read again on 28 October 2026, that answer costs more than it seemed:

- **A flaw short of a takeover now reaches the data.** D-125 exists so that code made to connect
  where it should not, such as a request to an address someone supplied, reaches nothing beyond the
  governance plane's list. With D-144 such a flaw reaches every application's internal ports, public
  or not, and every instance's PostgreSQL port, where it can take connections without signing in.
  It does so silently. D-115's concession is about a governance plane taken over, not about this.
- **Long-lived connections on the console's server.** A tunnel holds a connection on the server
  that serves the console and the API for up to eight hours, every byte of a large result passes
  through it, and every deployment of EHOS ends every session.
- **Every served port.** A port an application serves to its neighbours, often with no
  authentication because the cluster's network was its boundary, becomes reachable by any person
  holding `ehos.port.reach` there.

D-116 also left three of its own consequences for later:

- a role nothing removes, after a lost lease or a principal that writes OpenBao's roles;
- a session holding back a migration;
- sessions taking an instance's connections from its applications
  ([#536](https://github.com/EmpoweredHouse/eh-os/issues/536)).

## Decision drivers

1. Nothing short of taking over the governance plane reaches an application's data or ports:
   D-125 holds unchanged.
2. The part that carries a session's bytes holds no credential that opens the data and no key that
   issues one.
3. An application decides which of its ports people may reach; the network admits nothing else.
4. Sessions never take an instance's connections from its applications, nor hold back a deployment.
5. A role a session left behind is found, whatever lost it.
6. For the person, one command as before, and a session that outlives a deployment of the console.
   For the console and the API, no long-lived connection.
7. Standard tools do what they already do (D-116's driver 6), and the new part is small enough to
   read whole.

## Considered options

Where the tunnel runs:

1. **In the governance plane, its network rule widened** (D-144).
2. **A data gateway: a third role of EHOS's image**, which carries sessions and nothing else.
3. **An access proxy from outside**: HashiCorp Boundary, or Teleport's database access.

Which ports a port session reaches:

1. **Every entry of `serves`** (D-116).
2. **Only the entries the application marks for it**, in `ehos.yaml`.

## Decision outcome

- **A data gateway**, because it keeps D-125 whole and moves every long-lived connection off the
  console's server, while holding nothing that opens the data.
- **Only the ports the application marks**, because the application knows which of its ports trust
  the cluster's network.

### The gateway

- **What it is.** EHOS's image started with `EHOS_ROLE=gateway`, a Deployment in `ehos-system`
  beside the governance plane and the operator.
- **What it holds.** No database connection, no access to OpenBao but one path (below), no signing
  key, no Kubernetes API access. Its service account is bound to no role, and its only token is a
  projected one for the governance plane's audience.
- **Who reaches it.** The ingress controller alone, on its own address, which the ingress controller
  passes through by name as it does the console's
  ([D-117](0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md)).
  The gateway terminates TLS with a certificate of its own. It serves one endpoint, which opens a
  tunnel, and its health port.
- **What it reaches**, in a network rule of the chart's:
  - the cluster's DNS;
  - the governance plane, on an internal listener of its own;
  - the data instances in `ehos-data`, on 5432;
  - the pods labelled `app.kubernetes.io/component: workload` in the namespaces the operator made, on
    any port, narrowed by each workload's own rule below.
- **The governance plane's rule** (D-125) is unchanged. It admits the gateway's pods on the internal
  listener, and the internal listener serves the gateway's two calls and nothing of the console or the
  API.

### A session's ticket

- **Opening a session** is as D-116 says, through the governance plane. Its response also carries a
  ticket: 256 random bits, kept by EHOS only as a hash, valid until the session ends. The ticket
  replaces D-116's `GET /api/v1/sessions/<id>/tunnel`.
- **The client opens a tunnel** at the gateway's address, one WebSocket per TCP connection as D-116
  says. It presents the ticket in the `Authorization` header, never in the URL.
- **The gateway asks the governance plane** which target the ticket opens: an instance's read-write
  service on 5432, or an application's Service on a marked port. It also asks when the ticket
  expires, and connects only there. The target comes from the session, never from the request.
- **Every fifteen seconds** the gateway asks again. The governance plane runs D-116's check: the
  session's row, the person's role bindings, the person not disabled. The gateway closes the
  session's tunnels when the answer is no, when the session expires, and when the governance plane
  has not answered for thirty seconds. Each close ends the session through the governance plane, with
  its reason.
- **The gateway authenticates** to the governance plane with its projected service-account token,
  which the governance plane verifies against the cluster. The step that builds it chooses between
  `TokenReview` and the service-account issuer's keys, on its issue.
- **A ticket opens nothing but a tunnel**, only at the gateway, only to its session's target and
  only while the session lasts. A database session still needs the password the person was given.
- **The gateway bounds** WebSockets per session (D-116's numbers), per server and per instance, and
  closes a tunnel idle for its session's idle limit.

### Which ports a person may reach

- **`serves[].tunnel`**, `false` by default, in the next version of `ehos.yaml`. A port session
  reaches only an entry marked `true`, and never the health port, which no entry may use.
- **The operator writes**, for each application with a marked entry, a rule in its environment
  admitting the gateway's pods to the marked ports only, beside the rule admitting the ingress
  controller to the public ones. An application with no marked entry gets no such rule, and the
  gateway reaches none of its ports.
- **Admission holds that rule** (amending D-136, which holds only rules for a pod's way out): in an
  environment, a rule the operator writes that admits connections in from outside the namespace names
  as its peer only the ingress controller's pods or the gateway's.

### The instances

- **Their rules** admit the gateway's pods on 5432, in a rule of the chart's that selects every
  instance, as `ehos-data-from-environments` does. OpenBao's own way in is D-116's.
- **Connections kept for the applications.** Each instance sets `reserved_connections`. The operator
  makes every application role, owner and runtime alike, a member of `pg_use_reserved_connections`.
  Session roles and connections that have not signed in never take those slots. The admission policy
  admits exactly that membership on an application's `DatabaseRole`, and still refuses every other
  one (amending D-55). Each instance's `authentication_timeout` is ten seconds, so a connection that
  never signs in is dropped quickly.
- **Each sign-in is in the instance's log** (`log_connections`), so a line there leads to a
  session's role, and so to its person through EHOS's record.

### A deployment comes first

- Before EHOS deploys to an application × environment that has a migration, it ends that
  application × environment's open database sessions with the reason `deployment`. While the rollout
  runs, it refuses new ones, with the same reason. A read session holds the locks that block
  `ALTER TABLE` too, so both levels end.
- `ehosctl` says why the session ended, and the person opens another once the rollout is done.

### A role nothing removed

- **Every five minutes the gateway lists the instance's `ehos_s_` roles.** It signs in with a
  credential OpenBao issues on an inventory role per instance, `<instance>_inventory`, made with
  sign-in and nothing else. The gateway's OpenBao policy is `read` on `database/creds/*_inventory`
  alone.
- **The governance plane compares** the roles with the open sessions. It records each role no open
  session names, and shows it to the installation administrator, who drops it. EHOS drops nothing
  itself: a stray role is evidence of what lost it.

### Consequences

- Good, because the governance plane connects to what it did before. A flaw that makes it connect
  where it should not reaches no application's data or port.
- Good, because the part that carries the bytes holds no session's password and no key that issues
  one. Taking it over reaches the ports it already reaches, and opens no database.
- Good, because an application chooses which ports people may reach, and it is in its `ehos.yaml`,
  in the review of every deployment.
- Good, because sessions no longer take an instance's connections from its applications or hold
  back a deployment, and a role left behind is found.
- Good, because a session survives a deployment of the console, and the console's server carries no
  tunnel.
- Bad, because there is one more component: a Deployment, an address, a certificate, two network
  rules, and an internal listener on the governance plane.
- Bad, because the gateway's address is a new public surface. Mitigation: it serves one endpoint,
  which accepts only a ticket the governance plane resolves, and it holds nothing a request could
  read.
- Bad, because a ticket is a bearer token for its session's life. Someone who takes it from the
  person's machine reaches the session's target, and for a port session that is all it takes.
  Mitigation: a session lasts an hour by default, belongs to one target, and ends when its person
  loses the right or someone ends it.
- Bad, because a gateway taken over reaches every instance's 5432 and every marked port. On 5432 it
  can sign in only as the inventory role, which sees the catalogue (role, schema and table names,
  not rows), and it cannot take the reserved connections. A marked port speaks whatever the
  application speaks, often plain HTTP inside the cluster.
- Bad, because `ehos.yaml` gets a new version, and the template and `eh_os_contract_auth` carry it.
- Bad, because a deployment ends the database sessions on its application × environment, and
  refuses new ones while it rolls out.
- Bad, because the inventory role can sign in to every instance, and the gateway holds its credential
  for minutes at a time.
- Bad, because `log_connections` logs every connection, the applications' too. Their pools keep
  connections open, so the volume is small.
- Neutral: what a governance plane taken over reaches is unchanged
  ([D-115](0115-a-compromised-governance-plane-reaches-every-application-and-nothing-ehos-keeps-can-be-relied-on-to-show-what-it-did.md)).
  It still mints any session, hands a client a false CA, and deploys any image.

### Confirmation

- **`test/cluster/governance_egress_test.exs`**, unchanged: the governance plane reaches no instance
  and no workload.
- **A cluster test of the gateway's rule.** From a gateway pod:
  - reached: an instance's 5432, a marked port, the governance plane's internal listener;
  - refused: an unmarked port, the health port, an instance's 8000, the governance plane's public
    listeners, the Kubernetes API and OpenBao.
  - From any other pod, the gateway is refused, but from the ingress controller.
- **A cluster test of a tunnel.**
  - Bytes pass both ways with a valid ticket.
  - Refused: a ticket from another session, an ended one, an expired one, and a ticket in the URL.
  - The tunnel closes within fifteen seconds of the session ending through the governance plane, and
    within thirty of the governance plane going silent.
- **Admission.** An environment's rule for connections in that names a peer other than the ingress
  controller or the gateway is refused. So is a membership on an application's `DatabaseRole` other
  than `pg_use_reserved_connections`.
- **Connections.** With the instance's sessions and unauthenticated connections at their limit, an
  application still connects.
- **A deployment comes first.** A deployment with a migration ends the open sessions on its
  application × environment, and refuses new ones until it is done.
- **A stray role.** A role made by hand with the `ehos_s_` prefix is recorded within five minutes.
- Stage 14's closing test, with `ehosctl tunnel` refused an unmarked port.

## Pros and cons of the options

### In the governance plane, its rule widened (D-144)

- Good, because no component is added.
- Bad, because a flaw short of a takeover reaches every instance and every served port.
- Bad, because long-lived connections run on the console's server, and a deployment of EHOS ends
  them all.

### A data gateway

- Good, because D-125 holds, and the part that reaches the data holds nothing that opens it.
- Good, because sessions outlive a deployment of the console, and scale apart from it.
- Bad, because it is one more component with an address of its own.

### An access proxy from outside

- Good, because Boundary and Teleport do this already, with recording.
- Bad, because each brings an identity and an audit system of its own beside EHOS's, which D-31's
  roles would have to be mapped into and D-39's record could not hold.
- Bad, because Boundary is under the Business Source License since 2023, and either is a large
  component to run, pin and follow for one tunnel.

### Every entry of `serves`

- Good, because no field is added.
- Bad, because a port that trusts the cluster's network becomes reachable by people, and the
  application cannot say no.

### Only the marked entries

- Good, because the application decides, in the file its deployment is reviewed by.
- Bad, because a new version of `ehos.yaml`.

## More information

Decided under [#962](https://github.com/EmpoweredHouse/eh-os/issues/962). It replaces D-144, accepted
on 23 October 2026 and never merged (#964, closed unmerged). D-144's number is not reused.

- Stage 14's plan: [stage-14-reaching-an-applications-data-through-ehos.md](../plans/stage-14-reaching-an-applications-data-through-ehos.md).
- PostgreSQL 18, [connection settings](https://www.postgresql.org/docs/18/runtime-config-connection.html):
  `reserved_connections` and `pg_use_reserved_connections` since PostgreSQL 16.

Not in this record:

- whether reading `production` needs a binding for that environment by name, as writing does
  ([#570](https://github.com/EmpoweredHouse/eh-os/issues/570),
  [#574](https://github.com/EmpoweredHouse/eh-os/issues/574));
- recording what a session ran.

Revisit if a session's bytes must be read to be recorded, which a protocol-aware gateway could do,
or if an access proxy from outside comes to take EHOS's roles as its own.
