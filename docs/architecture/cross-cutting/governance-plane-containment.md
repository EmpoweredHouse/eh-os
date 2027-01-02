# Containing a compromised governance plane

<!-- generated: concept governance-plane-containment -->

**Maturity:** [Idea](../../plans/stage-8-environments-and-promotion.md) ([what it means](../glossary.md#how-real-a-part-is))

**Records:** [D-94](../../adr/0094-victorialogs-keeps-the-logs-and-every-query-is-narrowed-to-one-application-and-environment-by-a-filter-the-store-enforces.md), [D-104](../../adr/0104-a-compromised-governance-plane-reaches-a-secret-s-value-by-deploying-a-workload-that-is-given-it-and-no-interface-of-ehos-returns-one.md), [D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md), [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md), [D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md), [D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)

**Known gaps:** [G-21](../../ADR.md#g-21)

<!-- /generated -->

A compromised governance plane reaches every application today ([its trust
boundary](governance-plane-trust.md)). Containing it means that what it writes can no longer become
a workload that is given an application's secrets and data, and that what it writes to the cluster
and to its record leaves a trace it cannot rewrite. D-104 left this to a record of its own; none is
written. The plan its badge links names it as a follow-up, with no step of its own, and of it only
the narrowed way out runs today.

## What it would take

Each piece closes one path, and only together do they contain it:

- **Secrets and data only for images signed elsewhere.** The operator, or an admission policy, gives
  a workload its secrets and its database only when its image is signed with a key the governance
  plane does not hold, by that application's own pipeline. The signature has to name the
  application, checked against a list of signers the governance plane cannot change, or it could
  deploy one application's signed image as another
  ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)).
- **The commands bound to the signature.** A deployment's migrations and seed run commands its
  object names, which the governance plane writes; they would come from the signed image instead,
  and EHOS's own image would be allowed in an environment only for the jobs the operator runs with a
  command of its own ([#513](https://github.com/EmpoweredHouse/eh-os/issues/513)).
- **Logs it can read but not write**, built: the collector writes with a credential that can only
  insert, and the governance plane reads with one that can only select, through the log stores'
  proxy; no pod but the stores hold the key that takes a day out of every query
  ([D-232](../../adr/0232-vmauth-in-front-of-the-log-store-lets-the-collector-only-write-and-the-governance-plane-only-read-and-no-pod-holds-the-key-that-detaches-a-day.md)).
- **A record it cannot rewrite.** Migrations run from something other than the image that serves,
  and rows chained or signed by something the governance plane cannot reach
  ([#569](https://github.com/EmpoweredHouse/eh-os/issues/569), [G-21](../../ADR.md#g-21)).
- **The cluster's own audit log**, built: the API server writes it on the server, where the
  governance plane cannot change a line, so its writes to EHOS's objects are seen, by EHOS's own account and
  not by the person it acted for ([D-264](../../adr/0264-the-api-server-writes-who-changed-the-cluster-to-a-file-of-its-own-without-any-content-and-ehos-s-collector-keeps-a-fixed-set-of-its-fields-in-the-security-tenant.md)).
  An older server has the log once its administrator turns it on ([ehos-tools#1810](https://github.com/EmpoweredHouse/ehos-tools/issues/1810)).
  A flood of its requests can still push lines out before they are copied ([#2938](https://github.com/EmpoweredHouse/eh-os/issues/2938)).
- **A way out narrowed**, built: its pods reach only what they use, and the internet only through
  a proxy that admits only named hosts, by name and by the name in its TLS
  ([which hosts](governance-plane-trust.md#what-it-holds),
  [D-135](../../adr/0135-an-application-reaches-a-host-outside-the-installation-only-by-naming-it-in-ehos-yaml-through-a-proxy-of-its-own-that-checks-the-name-in-the-tls-handshake.md)), leaving the mail relay's port and DNS ([D-125](../../adr/0125-the-governance-plane-connects-only-to-what-it-names-and-reaches-the-internet-through-a-proxy-that-admits-only-the-hosts-it-needs.md)),
  and with public certificates port 53 of every public address ([D-162](../../adr/0162-the-governance-plane-checks-the-company-s-dns-records-at-its-name-servers-over-port-53-of-public-addresses-learns-their-values-from-the-installer-and-lists-the-addresses-certificates.md)).

## What it would still leave

- **Every credential.** The governance plane signs credentials, so a compromised one can still act
  in any application as any person, within what that application lets a person do. Containing that
  would take signing outside it, which nothing describes.
- **Rows under any person's name.** While it signs people in, a row it adds naming a person looks
  like any other, chained or signed ([#571](https://github.com/EmpoweredHouse/eh-os/issues/571)).
- **Secrets' values.** It still overwrites them, so a signed workload is given the value it chose,
  and deletes them with every earlier version.
- **Which signed image runs, and where.** It can deploy an older signed image with a known flaw,
  and deploy to production without a promotion, since the operator checks none.
- **Destruction.** Taking environments down, dropping data through the job that drops an
  environment's schema or a signed image's migrations, and exhausting the server.
- **Logs pushed out.** What it writes to its own output reaches EHOS's own store through the
  collector, and that store drops its oldest days when it reaches its limit, OpenBao's audit among
  them. A workload it deploys can fill the node's disk, and then neither store keeps a new line
  ([D-233](../../adr/0233-ehos-s-own-lines-are-kept-in-a-victorialogs-of-their-own-behind-the-same-vmauth-which-sends-each-request-to-the-store-of-its-tenant.md),
  [#624](https://github.com/EmpoweredHouse/eh-os/issues/624)).
- **Every log**, which it reads by design.
- **Mail from EHOS's address**, since the mail server is something it uses: to any recipient,
  seen in the relay's own log.
- **What the others reach.** The operator, cert-manager, its cainjector and CloudNativePG's
  operator, which read every secret in the cluster, an ingress controller not yet confined, and the
  installation administrator are untouched by all of the above ([its trust
  boundary](governance-plane-trust.md#others-who-reach-as-far)).

## What it costs

A signing key kept outside the governance plane, a signing step in every application's pipeline,
which the application template would carry, and a verifier in the cluster, with its list of
signers. D-104 left it to a decision of its own, because an installation may not need it.

Part of [Across the areas](../cross-cutting.md).
