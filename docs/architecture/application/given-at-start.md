# What a workload is given at start

<!-- generated: concept given-at-start -->

**Maturity:** [Built](../../evidence/stage-15.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-56](../../adr/0056-what-a-workload-is-given-at-start.md), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md), [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md), [D-113](../../adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md), [D-118](../../adr/0118-a-workload-s-migration-and-seed-get-no-secret-of-its-own-a-stand-in-for-the-session-key-and-a-tmp-apart.md), [D-120](../../adr/0120-ehos-gives-a-workload-pool-size-so-that-two-copies-of-it-fit-the-connections-its-runtime-role-may-hold.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), [D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md), [D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md), [D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md), [D-240](../../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md)

**Known gaps:** [G-2](../../ADR.md#g-2)

<!-- /generated -->

A workload is given what it needs when it starts: who it is, where to reach its data and EHOS, the
key it signs with, and the values people set for it. The public keys it checks credentials with it
fetches from EHOS at start and every five minutes, keeping the last set, so it decides calls while EHOS is down; signing in and renewing a
credential still need EHOS ([D-56](../../adr/0056-what-a-workload-is-given-at-start.md)). The operator writes them into the workload's environment variables and files; the
image holds none of them.

## What it is given

| What | Who gets it |
| --- | --- |
| **Who it is**: its application, its environment, and the audience its credentials name | Every container |
| **Where EHOS is**: EHOS's address, from which it fetches the public keys that check credentials, and the authority it verifies EHOS by when the chart is given one: the installation's own, or Let's Encrypt's root certificates on an installation with public certificates, which accept any certificate Let's Encrypt signed for EHOS's host ([D-158](../../adr/0158-an-installation-at-a-domain-of-the-company-s-own-serves-the-console-and-every-address-under-certificates-from-a-public-acme-issuer-and-one-on-sslip-io-moves-there-once.md), [what that leaves](../operation/certificates.md#the-public-authority-and-what-a-workload-trusts)); with none, every authority its image trusts | Every container |
| **Its public address**, when it serves one: the mapped domain once a mapping of the entry that address belongs to is switched; a mapping of another entry changes nothing here ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md)) | Every container |
| **The key its sessions are sealed with**, made once for the application in the environment | The serving container only; its migrations and seed get a stand-in, the same everywhere, which their configuration may need at boot and which must protect nothing: what they sign or encrypt with it anyone can forge or read, and the serving container cannot ([#576](https://github.com/EmpoweredHouse/eh-os/issues/576)) |
| **Its database**: the address, the schema, and the authority to verify the database's certificate; the runtime role's password to the serving container, the owner role's to its migrations and seed; whether the login must be bound to the TLS connection ([D-240](../../adr/0240-ehos-and-its-applications-require-channel-binding-on-a-database-login-and-a-database-outside-the-installation-can-lower-it.md)); a pool size that fits each role's connection limit, two copies of the serving container included ([D-120](../../adr/0120-ehos-gives-a-workload-pool-size-so-that-two-copies-of-it-fit-the-connections-its-runtime-role-may-hold.md)) | By role, as said |
| **Its client key**, a private key it signs with when it signs people in, or when it reads the people directory or sends mail through EHOS as itself; EHOS keeps only the public half ([D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)) | The serving container only |
| **The addresses of the other applications** its pages call, under their environment's name, which find no route once that application's entry is mapped ([D-155](../../adr/0155-an-application-s-entry-in-a-production-environment-answers-at-a-domain-of-the-company-s-own-mapped-in-the-console-under-a-certificate-from-a-public-acme-issuer.md), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)) | The serving container only |
| **How long a sign-in lasts**, so that its own sessions end when EHOS's do ([D-113](../../adr/0113-how-long-a-sign-in-lasts-is-set-when-ehos-is-installed-and-every-application-is-told.md)) | Every container |
| **The address of its proxy to the hosts outside** that it names, when it names one ([D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [reaching a host outside](../operation/hosts-outside.md)) | Every container |
| **The address of its bus proxy**, when it publishes or subscribes to events and the installation runs them ([D-206](../../adr/0206-events-between-applications-travel-over-nats-jetstream-which-the-chart-installs-through-a-bus-proxy-of-each-application-s-own-that-holds-its-credential-and-checks-what-it-publishes.md)) | Every container |
| **The address of each utility service** that a service agreement lets it call ([D-175](../../adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)) | The serving container only |
| **Each secret it declares**, as an environment variable ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | The serving container only ([#576](https://github.com/EmpoweredHouse/eh-os/issues/576)), so a secret `pool_size` sets the serving container's pool alone ([D-120](../../adr/0120-ehos-gives-a-workload-pool-size-so-that-two-copies-of-it-fit-the-connections-its-runtime-role-may-hold.md)) |
| **Where to send its logs and traces**, when the installation collects them, traces only when it sends them on ([D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)) | Every container |
| **The seed profile**, in an ephemeral environment ([D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)) | The seed only |
| **The mark of the seed run**, `EHOS_SEED_RUN` set to `true`, whether or not a profile is named. Every other container gets it set to `false`. The engine requires it before the seed actor acts, from ehos_contract 0.23.0 ([D-221](../../adr/0221-the-seed-actor-acts-only-in-the-seed-run-ehos-starts-and-may-also-record-the-inbound-facts-its-declaration-lists.md)) | The seed only |

It is not given a port, a credential for the cluster, or anything about other environments.

## Who else can read it

Every value that is secret is a Kubernetes secret in the environment's namespace. Besides the
workload, these can read it:

- **any image deployed for the application in that environment**, its migrations and seed included:
  whoever may deploy it there and, in an ephemeral environment, every repository trusted as its
  deployment identity; in production only an image whose promotion was approved;
- **the operator**, which wrote it;
- **the installation administrator**, with the cluster's own access, and whoever holds a backup of the
  cluster's store with its key.

- **controllers that read every secret in the cluster**: cert-manager, its cainjector and CloudNativePG's
  operator, which [D-117](../../adr/0117-the-ingress-controller-reads-only-namespaces-of-its-own-and-passes-the-console-s-address-through-cert-manager-and-cloudnativepg-s-operator-are-counted-as-the-platform.md) counts as the platform
  ([#579](https://github.com/EmpoweredHouse/eh-os/issues/579)). cert-manager and
  CloudNativePG's operator can also write them ([#619](https://github.com/EmpoweredHouse/eh-os/issues/619)). An ingress controller
  also reads them while it is not yet confined to its own namespace and the addresses':
  k3s's, on a server made from a release before 0.15.0 until it is switched ([#823](https://github.com/EmpoweredHouse/eh-os/issues/823)), or EHOS's
  on an installation not yet upgraded to confine it, or whose upgrade of it did not complete ([#846](https://github.com/EmpoweredHouse/eh-os/issues/846)). EHOS's, confined, reads no secret
  in an environment's namespace (`test/cluster/controller_access_test.exs`).

EHOS's own jobs that grant the runtime role its rights and drop an ephemeral environment's data are
given the owner role's password.

The governance plane cannot read them itself, but it decides which image a deployment runs, so a
compromised one reaches them by deploying a workload that is given them ([D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md)); declared secrets are also kept in OpenBao
([secrets](../operation/secrets.md)). The log collector reads what pods are, not what they hold.
Values that are not secret, the addresses and names, are visible to anyone who can read the pod's
description.

## Where what runs falls short

- **An application on an older engine does not require the mark of the seed run.** Before
  ehos_contract 0.23.0 the engine does not read it, so any of the application's code can act as the seed
  ([how a command runs](how-a-command-runs.md#where-what-runs-falls-short)).
- **No key for sealing personal fields.** ehos_contract seals a person's fields with a key the
  application must be given, and EHOS gives none
  ([#574](https://github.com/EmpoweredHouse/eh-os/issues/574)).
- **An identity to call another application with.** A workload's own key reaches only EHOS's API
  ([G-2](../../ADR.md#g-2)).

## Where the detail is

The values' names: [D-56](../../adr/0056-what-a-workload-is-given-at-start.md) and its amendments. What the application template's configuration reads:
[the application template](../platform/application-template.md).

Part of [The application](../application.md).
