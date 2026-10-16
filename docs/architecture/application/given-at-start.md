# What a workload is given at start

**Maturity:** [Built](../../evidence/stage-9.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-56](../../adr/0056-what-a-workload-is-given-at-start.md), [D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md), [D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md), [D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md), [D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)

A workload is given everything it needs when it starts, so it can run with no call to EHOS: who it
is, where to reach its data and EHOS, the keys it signs and checks with, and the values people set
for it ([D-56](../../adr/0056-what-a-workload-is-given-at-start.md)). The operator writes them into the workload's environment variables and files; the
image holds none of them.

## What it is given

| What | Who gets it |
| --- | --- |
| **Who it is**: its application, its environment, and the audience its credentials name | Every container |
| **Where EHOS is**: EHOS's address, from which it fetches the keys that sign credentials, and the installation's certificate authority when it is the installation's own | Every container |
| **Its public address**, when it serves one | Every container |
| **The key its sessions are sealed with**, made once for the application in the environment | Every container, its migrations' included |
| **Its database**: the address, the schema, and the authority to verify the database's certificate; the runtime role's password to the serving container, the owner role's to its migrations and seed | By role, as said |
| **Its client key**, a private key it signs with when it signs people in, or reads the people directory as itself; EHOS keeps only the public half ([D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md), [D-81](../../adr/0081-an-application-reads-the-people-directory-as-itself-when-a-people-manager-agrees.md)) | The serving container only |
| **The addresses of the other applications** its pages call ([D-64](../../adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md), [D-68](../../adr/0068-a-workload-that-serves-pages-is-given-a-jwk-and-the-other-applications-addresses-and-signs-out-to-its-root.md)) | The serving container only |
| **Each secret it declares**, as an environment variable ([D-99](../../adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) | Every container, its migrations' included |
| **Where to send its traces**, when the installation collects them ([D-93](../../adr/0093-every-workload-s-logs-and-traces-go-to-a-collector-ehos-runs-are-kept-per-application-and-environment-and-are-read-through-ehos.md)) | Every container |
| **The seed profile**, in an ephemeral environment ([D-98](../../adr/0098-an-ephemeral-environment-belongs-to-one-application-is-made-from-a-template-by-whoever-may-deploy-it-seeds-itself-and-is-removed-when-it-expires.md)) | The seed only |

It is not given a port, a credential for the cluster, or anything about other environments.

## Who else can read it

Every value that is secret is a Kubernetes secret in the environment's namespace. Besides the
workload, these can read it:

- **any image deployed for the application in that environment**, its migrations and seed included;
  in production only an approved one;
- **the operator**, which wrote it;
- **the installation administrator**, with the cluster's own access, and whoever holds a backup of the
  cluster's store with its key.

The governance plane cannot read them; the log collector reads what pods are, not what they hold.
Values that are not secret, the addresses and names, are visible to anyone who can read the pod's
description.

## Where what runs falls short

- **Applications from the application template cannot ask for secrets or a seed yet.** EHOS gives
  them, but eh-os-contract's generator does not yet write the version of the manifest that asks
  ([EmpoweredHouse/eh-os-contract#306](https://github.com/EmpoweredHouse/eh-os-contract/issues/306)).
- **No key for sealing personal fields.** eh-os-contract seals a person's fields with a key the
  application must be given, and EHOS gives none
  ([#574](https://github.com/EmpoweredHouse/eh-os/issues/574)).
- **Its migrations get more than they need.** The session key and every secret reach the migrations
  and the seed as well as the serving container.
- **An identity to call another application with.** A workload's own key reaches only EHOS's API
  ([G-2](../../ADR.md#g-2)).

## Where the detail is

The values' names: [D-56](../../adr/0056-what-a-workload-is-given-at-start.md) and its amendments. What the application template's configuration reads:
[the application template](../platform/application-template.md).

Part of [The application](../application.md).
