# What holds everywhere, and where it is enforced

<!-- generated: concept properties -->

**Maturity:** [Built](../../evidence/stage-5.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-03](../../ADR.md#d-03), [D-14](../../ADR.md#d-14), [D-31](../../adr/0031-roles-and-the-union-credential.md), [D-39](../../adr/0039-audit-record-of-platform-decisions.md), [D-43](../../adr/0043-verifier-as-built-authorizes-in-the-engine.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md)

**Known gaps:** [G-14](../../ADR.md#g-14), [G-20](../../ADR.md#g-20), [G-23](../../ADR.md#g-23)

<!-- /generated -->

Nine properties hold across every area: a part that breaks one is wrong however well it works. A
property means something only where a mechanism refuses what would break it, and it is shown only by
a test that tries to. For each, this page says what it means, what enforces it, what tests it, and
where it does not hold yet.

## The nine

**1. A change and the event it produces are written together, or neither is.** In an application,
ehos_contract's engine writes the events and the change in one transaction, and the log refuses
being rewritten by the running code ([D-03](../../ADR.md#d-03)). In EHOS, an allowed decision and
its row in the audit record are one transaction
([D-39](../../adr/0039-audit-record-of-platform-decisions.md)). Tests roll both back on a failure;
none yet stops the process between the first write and the commit.

**2. Nothing is declared twice.** Capabilities, roles and the application manifest are generated
from the contract, and the manifest carries `ehos.yaml` unchanged beside them
([what is generated](../agreement/generated-outputs.md)). The application template generates the
manifest in the pipeline rather than keeping it. EHOS checks its own generated files against their
sources, but cannot tell a manifest edited by hand from a generated one.

**3. No application reads another's data.** Each application has its own schema and roles that
reach nothing else, so the database refuses a read of another's; a cluster test tries it
([what a workload owns](../application/ownership-and-schema.md)). Inside one workload, the contexts
of one domain are kept apart by the engine's rules, not by anything that refuses at compile time.

**4. Every surface reaches the same decision.** In EHOS, the console and the API call the same
decision, and a test holds every action of the console to a route of the API, or to a reason it has
none. In an application,
the engine decides every call that carries a credential, whatever door it came through
([where a permission stops something](../authority/enforcement-points.md)). A helper tests that each
declared capability's door refuses; nothing shows that every path passes through one.

**5. EHOS never inspects application code.** EHOS is sent an application manifest and an image
digest, refuses a manifest with anything it does not know, and fetches nothing from an application's
repository or image ([the application manifest](../agreement/application-manifest.md)). It holds by
construction; no test sets out to break it.

**6. Asking for a permission is not having it, and an application's grant is for one environment.**
What `ehos.yaml` asks for is met only by what people and EHOS decide, and a role of an application
is bound only for one environment; tests refuse a grant from one environment in another ([roles,
capabilities and role bindings](../authority/roles-and-capabilities.md)). A platform role can also
be bound for the whole platform or one application, so a grant of EHOS's own is not always for one
environment.

**7. EHOS configures the path between applications and is not on it.** Calls go from one
application to another, and each checks credentials itself with keys it keeps, so running
applications keep serving while the governance plane is down; a cluster test stops it and calls one
([D-14](../../ADR.md#d-14), [when something breaks](../evidence/when-something-breaks.md)). Signing
in, renewing a credential, reading the people directory and asking what people may do need EHOS, so
while it is down nobody new signs in, and calls between applications stop when their credentials
expire.

**8. A correlation identifier is attached from the first command**, so one business process can be
followed. Inside an application, the engine gives every command and event one and refuses an event
without it. An event carries it to the applications that subscribe, and what their policies record
keeps it ([the bus proxy's interface](../../bus-proxy.md)). A call from one application to another
carries none unless the caller sends it. EHOS's audit record does not hold it. No part assembles a
run across applications ([G-14](../../ADR.md#g-14)).

**9. An unanswered question is never reported as a negative answer.** The engine keeps "not yet"
and "could not tell" apart from "broken" when it compares what was agreed with what happened
([declared against observed](../evidence/conformance.md)), and EHOS shows a figure it could not
read as unknown, never as zero; tests hold both. The catalogue of drift cases meant to test the
comparison as a whole is not written.

## The narrower rules

| Rule | What enforces it | What shows it |
| --- | --- | --- |
| An image runs only by digest, from an allowed registry | The cluster's schema for a deployment, and an admission policy on every pod in an environment ([D-28](../../adr/0028-cluster-api.md), [D-55](../../adr/0055-operator-realises-environments-and-deployments.md)) | Cluster tests, and the chart's tests of the policy |
| Production is reached only by promotion, with the candidate's digest | A deployment to production is refused unless a promotion was approved, and the approval copies the candidate's digest and manifest ([D-105](../../adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)) | Tests of promotion |
| No interface returns a secret's value | No route or page has one to return ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)) | Tests of the API, the console and the record |
| A principal is authenticated, never asserted | Nothing in a call names who calls; the credential's subject is set by EHOS ([D-31](../../adr/0031-roles-and-the-union-credential.md)) | Tests of credentials and sign-in |
| A pipeline's credential is not a workload's | Each kind of principal reaches its own routes ([D-110](../../adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)) | Tests of the exchange |
| An agent never holds more than its owner | Checked when it is bound and at each decision ([D-47](../../adr/0047-no-one-gains-through-an-invitation-an-agent-or-a-race.md)) | Tests of role bindings |
| The governance plane changes no infrastructure itself | Its cluster role writes only EHOS's objects, and its OpenBao role cannot read ([D-90](../../adr/0090-the-governance-plane-lists-the-cluster-s-nodes-quotas-and-metrics-and-still-writes-nothing-but-ehos-objects.md)) | Cluster tests of its access |
| The governance plane connects only to what it uses | A network rule of its own, and a proxy that admits only named hosts over HTTPS, by the name in its TLS too: GitHub's token host, by default the known AI assistants' hosts and the license server, and GitHub's own with a GitHub App ([`governance-egress.yaml`](../../../deploy/charts/ehos/templates/governance-egress.yaml), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)); the mail relay's port and DNS stay open ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)), and with public certificates port 53 of every public address ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)) | Cluster tests of its egress |
| A workload reaches outside only the hosts its deployment names | A proxy of its own per application and environment, admitting no name the deployment in force does not carry, checked in the TLS handshake too, and a network rule from its pods to that proxy alone; only a deployment changes the hosts, which come from its own spec ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)); the cluster's DNS stays open ([G-1](../../ADR.md#g-1)), and the proxy's rule admits the nodes' own public addresses too ([#920](https://github.com/EmpoweredHouse/eh-os/issues/920)) | Cluster tests of its egress (`test/cluster/application_egress_test.exs`), and a deployment's test that it puts its own version in force (`test/ehos/deployment_decisions_test.exs`) |
| Of the cluster's pods, only those with the ingress controller's labels in its namespace reach the console's listeners, and in EHOS's namespace the ingress controller reaches only the console's two listeners, the data gateway and the MCP server | A network rule on the governance plane's pods and one on the ingress controller's ([`ingress-controller.yaml`](../../../deploy/charts/ehos/templates/ingress-controller.yaml), [#778](https://github.com/EmpoweredHouse/eh-os/issues/778)); the node and pods on its network are not filtered; only the platform's controllers and the administrator may create a pod in the ingress controller's namespace | Cluster tests of both (`test/cluster/ingress_controller_test.exs`), and of who may create a pod there (`test/cluster/controller_access_test.exs`) |
| The operator opens no port, and no health port is public | Neither is served where a route reaches | Cluster tests |
| A change made by hand to what the operator made does not last | The operator's loop puts it back ([D-65](../../adr/0065-the-operator-keeps-the-last-available-workload-and-the-governance-plane-polls.md)) | Cluster tests, for a deployment's objects; an environment's come back at the operator's periodic pass, which no test shows |

Against a compromised governance plane, only the rules enforced outside it hold: an image's digest
and registry, its own access in the cluster and in OpenBao, where it may connect, and the
operator's ports. The others are
the governance plane's own code, production only by promotion among them, since the operator checks
no promotion ([its trust boundary](governance-plane-trust.md)).

## Where what runs falls short

- **The fifth has no test that tries to break it, and most others are tested more narrowly** than
  they are stated: no test stops a process between the first write and the commit, none
  regenerates an application's files, and none follows a correlation identifier between two
  deployed applications
  ([TESTING.md, A.1](../../TESTING.md#a1-the-nine-properties)).
- **The second and eighth hold only in part**: EHOS cannot tell a manifest edited by hand. A
  correlation identifier crosses with an event, not with a call, and nothing assembles the run.
- **The seventh has exceptions**: signing in, renewing a credential, the people directory and
  the question what people may do, and nothing yet brings a workload's own grants up to date after
  an outage
  ([G-20](../../ADR.md#g-20)).
- **The third holds for a running pod**, not for a new pod's first seconds, before its network rules
  are in place ([G-23](../../ADR.md#g-23)); and applications on one database instance can stall one
  another, though not read one another ([#577](https://github.com/EmpoweredHouse/eh-os/issues/577)).

## Where the detail is

How each property and failure is tested, and what no test tries yet:
[TESTING.md, A.1](../../TESTING.md#a1-the-nine-properties).

Part of [Across the areas](../cross-cutting.md).
