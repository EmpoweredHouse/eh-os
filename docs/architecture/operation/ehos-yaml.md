# What a workload asks for

<!-- generated: concept ehos-yaml -->

**Maturity:** [Built](../../evidence/stage-11.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-51](../../adr/0051-ehos-yaml-is-defined-by-ehos.md), [D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md), [D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md), [D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-111](../../adr/0111-the-ehos-yaml-schema-is-served-by-each-installation-and-carried-by-eh-os-contract-auth-not-attached-to-a-release-or-copied-into-a-project.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-140](../../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md), [D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)

**Known gaps:** [G-1](../../ADR.md#g-1), [G-19](../../ADR.md#g-19)

<!-- /generated -->

A workload says what it needs from the platform in one file in its repository, **`ehos.yaml`**. The
file declares intent. It never grants anything and never names an address of its own: each need is
met, or refused, by people and mechanisms EHOS governs. What an application offers, its capabilities among
it, does not belong here; that comes from its contract, through the application manifest.

## What it declares

- **What kind of workload it is**: an application, or a utility service, which has no contract
  ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md), [kinds of workload](../application/workload-kinds.md)).
- **A database**, of a kind EHOS knows.
- **Secrets**, by name only. A value is never in the file.
- **What it serves**: each entry a port, and whether it is public; and how its health is checked.
- **Whether people sign in to it**, and which other applications' pages it calls.
- **Whether it reads the people directory.**
- **Whether it sends mail**, to the company's people only or to anyone, and the domains where it
  receives the answers.
- **The utility services it calls**, by name.
- **A seed**, the command that fills an ephemeral environment's data.
- **The hosts outside the installation it reaches**, by name, each with its port. Unlike every
  other need, they are authority: whoever may change what the application may do decides them.
- **How much CPU and memory it needs**, which its containers then ask for, and which a deployment
  must find room for in its environment's quota ([D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)).

The file is public. Anyone who reads the repository may read it, because it holds no value.

## How it reaches EHOS

EHOS reads the file inside the application manifest, which keeps every key and its value but the
file's version, which it names apart
([D-52](../../adr/0052-one-manifest-generated-at-deploy-offers-and-needs.md)). For an
application, eh-os-contract's generator extends the file into the manifest at deploy, and the
deployment carries the two together. A utility service's manifest is the file with the versions
of the two formats, and offers nothing, so the console also takes the file itself and
writes the manifest from it
([the manifest](../../manifest.md#ehosmanifestv9)). EHOS decides each deployment from what the
manifest's copy says.

## What EHOS does with each need

| Need | What meets it | Refused when |
| --- | --- | --- |
| A database | The environment's resource binding for that kind, which a person who manages resources sets; EHOS gives the application its own schema there ([resources and schemas](resources-and-schemas.md)) | No resource binding is in force for it |
| Secrets | Values people who manage the application's secrets set, in this environment or as its environment template's default ([secrets](secrets.md)) | A name has no value |
| What it serves | An address under the installation's own name for each entry, reachable from outside only when the entry is public ([the operator](operator-and-cluster-objects.md)) | Its names or address would be too long, or are another application's |
| People signing in | A client EHOS registers for it; pages of another application only once that application's side agrees, in a sign-in agreement ([D-69](../../adr/0069-an-application-signs-people-in-only-when-its-ehos-yaml-declares-sign-in.md)) | No public entry `web` serves its pages, or it names itself |
| Reading the people directory | A workload principal EHOS makes for it, which reads only while a people agreement stands ([D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)) | — |
| Sending mail | A workload principal that sends only while a mail agreement stands, at a level no wider than it allows and with reply addresses only in the domains it covers ([D-140](../../adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md)) | A level or a domain the format does not take: a domain is never an address, a pattern or a name no mail from outside reaches |
| Calling a utility service | A service agreement for that application in that environment, which a person who may deploy the service gives and, where the service names a host outside the installation, a person who approves the application's releases there agrees to, and network rules that admit only the applications that have one ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)). Not built: nothing gives a service agreement yet | — |
| A seed | Run in an ephemeral environment only, after the migrations ([ephemeral environments](ephemeral-environments.md)) | Never: elsewhere EHOS leaves it out, and the operator refuses a deployment that carries one |
| Hosts outside the installation | A proxy of the application's own that admits those names and no other, checking each in the TLS handshake ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)); a change to the list is a change of authority, which needs the right to register the application | A host is an address or a pattern, or is named twice; a deployment that changes the list, without that right |
| CPU and memory | Its containers' requests, the memory also their limit, which its environment's quota counts ([D-143](../../adr/0143-a-workload-asks-in-ehos-yaml-for-the-cpu-and-memory-it-needs-a-deployment-that-does-not-fit-its-environment-s-quota-is-refused-and-an-environment-s-quota-is-set-through-ehos-within-a-ceiling-the-chart-sets.md)) | A value is not a quantity, or asks for nothing; the environment's quota has no room for it with a second pod for its rollout, or its limits do not take the container |

A utility service may ask for less than an application: no database, no people directory, no mail,
no sign-in, no other utility service and no public entry. The format itself refuses such a file,
so an editor refuses it before EHOS reads it, and EHOS refuses it with the reason ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).

EHOS's refusals here happen when the deployment is decided, before anything reaches the cluster; the
operator's refusal of a seed is a second guard behind them
([a deployment and its lifecycle](deployment-lifecycle.md)).

## Its versions

EHOS alone defines the format, as frozen, versioned schemas ([D-51](../../adr/0051-ehos-yaml-is-defined-by-ehos.md)). A newer version is added
beside the older ones; a file in an older version is still accepted and converted, with no change of
meaning, and a version is retired only by a record. Each installation serves the schemas it accepts
and says which at `GET /api/v1`, and eh-os-contract carries them, pinned by digest, for a project to
check its file against before it deploys ([D-111](../../adr/0111-the-ehos-yaml-schema-is-served-by-each-installation-and-carried-by-eh-os-contract-auth-not-attached-to-a-release-or-copied-into-a-project.md)). The console's check page and EHOS's API use one
validator.

## How it is read

Strictly: no unknown key, no repeated key, no YAML anchor, alias or tag. Its size, its depth and the
length of its lists are bounded before a validator sees it, also when its keys arrive already
decoded inside a manifest.

## Where what runs falls short

- **A public entry is never refused.** The file asks, and EHOS decides, but today every public entry
  gets its address; nothing decides who may expose what ([G-19](../../ADR.md#g-19)).
- **The utility services an application asks for reach no deployment.** EHOS deploys a utility
  service, but gives no service agreement yet, so an application that asks for one is given
  nothing. A utility service that names a host outside the installation is refused until both
  sides can agree to its hosts ([the plan](../../plans/utility-services.md)).
- **The check does not show the converted file.** It says which version a file is in and which is
  the newest, not what an older file means in the newest
  ([#146](https://github.com/EmpoweredHouse/eh-os/issues/146)).
- **A system outside the installation is reached only by a client that uses the proxy.** A
  workload's outbound traffic is denied by default ([G-1](../../ADR.md#g-1)). `ehos.yaml/v5` names
  such hosts, EHOS decides a deployment by them as authority, and the operator gives the
  application a proxy of its own that admits them. An application made from the template since
  `ehos_app` 0.20.0 has `EhOsContract.Auth.Egress`, which a Req client attaches to use the proxy;
  a client that does not use it is refused ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md),
  [reaching a host outside the installation](hosts-outside.md)).

## Where the detail is

The keys and their versions: [ehos-yaml.md](../../ehos-yaml.md). The application manifest that
carries it: [manifest.md](../../manifest.md).

Part of [Operation](../operation.md).
