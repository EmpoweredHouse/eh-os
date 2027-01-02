# `ehosctl` and its two planes

<!-- generated: concept ehosctl-planes -->

**Maturity:** [Built](../../evidence/stage-13.md), interim ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-87](../../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md), [D-89](../../adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md), [D-268](../../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md)

<!-- /generated -->

`ehosctl` is one tool for two kinds of work
([D-87](../../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
Most of what it does goes through EHOS, as the person signed in. Making a server and installing EHOS
cannot, because EHOS is not there yet. The two never mix: each command belongs to one plane, and the
boundary is checked in ehos-tools' tests.

## The governed plane

A **governed plane** command calls EHOS's API, or an application's own routes, as the person signed
in. EHOS decides and records each call to its API as it does the same action in the console, so the
terminal is no back door. An application's routes are reached with a credential EHOS issued, and the
application's own `ehos_contract` decides the call. A route of EHOS's API names the command that
calls it in [ehosctl.md](../../ehosctl.md), and a test holds that page to the router.

A person signs in from the terminal through EHOS, with a fresh password each time
([D-89](../../adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)).
What `ehosctl` keeps is a refresh token, never a long access credential: it lasts seven days at most
and three idle, kept in the system's keychain where there is one, or else in a file only the person
can read, and each ten-minute credential it renews is decided again from the person's role bindings.
The console lists each terminal signed in, and it can be signed out from there.

Machines never sign in this way. A pipeline deploys as its application's deployment identity
instead, through `ehosctl` in its job
([a deployment's own identity](../operation/deployment-identity.md)).

## The platform plane

A **platform plane** command acts with the cloud's, the server's or the cluster's own access: making
or resizing the server, opening the tunnel to it, installing and upgrading EHOS. Most of it works
while EHOS is down; inviting a person, or signing one back in, runs inside EHOS and is recorded
there. It holds no credential of EHOS's,
and no command of it reads or writes an application's data
([installation and upgrade](installation-and-upgrade.md)).

The platform plane also makes and removes an EHOS on the person's own computer. For that it needs
the computer's Docker and no account of a provider
([D-268](../../adr/0268-ehosctl-local-runs-a-released-ehos-in-a-k3d-cluster-of-its-own-on-a-person-s-computer-with-the-code-that-mix-ehos-cluster-uses.md)).
`ehosctl local` makes it, from `ehosctl` 0.79.0 ([its page](https://github.com/EmpoweredHouse/ehos-tools/blob/v0.79.0/packages/ehosctl/docs/commands/local.md)).

The two planes keep their state apart: the governed plane its sign-ins, the platform plane each
server's state. Installing EHOS hands the governed plane the installation's name, its address and
its certificate authority, so a person can sign in to it.

A few commands touch neither: making a new application from the application template, and listing
and choosing among the installations `ehosctl` knows.

## What holds

- Whatever a person may do through EHOS, they do the same way in the console and in the terminal,
  decided and recorded once.
- No command on the platform plane bypasses EHOS to reach an application.

What runs today departs from this: reaching a port an application serves waits for a decision of
its own ([D-87](../../adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md);
[#1070](https://github.com/EmpoweredHouse/eh-os/issues/1070)); some routes of EHOS's API have no
command yet, and a few actions are recorded otherwise than the console records them, which
[ehosctl.md](../../ehosctl.md) names. The console lists and ends a
[data session](../operation/data-sessions.md) but does not open one.

## Where the detail is

The commands: [ehosctl.md](../../ehosctl.md) and ehos-tools'
[`ehosctl` documentation](https://github.com/EmpoweredHouse/ehos-tools/tree/main/packages/ehosctl).

Part of [Platform and ecosystem](../platform.md).
