# How open-core companies split a free edition from a paid edition

This report is for the founders, who must decide what the Community edition (CE) and the
Enterprise edition (EE) of EHOS contain. It describes how 30 companies with an open-source or a
source-available product make money, and where each one puts the line between free and paid. It
then lists the patterns, the criticism that these models get, and what the evidence means for the
current direction of EHOS.

## How to read this report

- All pages were read on 5 December 2026. Most pricing pages show no date of their own. Where a
  page shows a "last updated" date, the report gives it.
- Each claim has a link to its source. Primary sources (pricing pages, feature pages, `LICENSE`
  files, documentation, the blog of the company) are used where they exist. A claim from press or
  from a third party is marked **(secondary)**.
- **Unverified** marks a claim that no source on the day confirmed.
- The research was done by five parallel research agents. Their claims were not each checked a
  second time. Before a claim goes into a decision record, open its link.
- Quotes are kept to one. All other statements of a company's rule are paraphrased, with a link.

## Summary

1. **The line runs by buyer, not by feature size.** Features that one engineer needs are free.
   Features that a manager, a security team or an auditor needs are paid. GitLab publishes this
   rule.
   OCV, Appsmith and PostHog state the same rule in their own words.
2. **Nearly everyone charges for:** SAML, SCIM, sync of identity-provider groups to roles, custom
   roles, audit logs that can be searched or streamed, long retention, compliance features,
   multi-site replication, a fleet view, and support with an SLA.
3. **Nearly everyone keeps free:** the core product with no artificial limits, basic sign-in,
   a small set of standard roles, basic monitoring, single-instance operation, and community
   support.
4. **Basic OIDC sign-in is often free in self-hosted products** (GitLab self-managed, Grafana,
   Keycloak, Rancher, Budibase, Elastic's native realms). SAML and SCIM are rarely free.
5. **Count limits in a free edition cause the strongest reaction** when a vendor adds one or makes
   one smaller. Budibase removed its 20-user limit after it learned this. GitLab promises no
   artificial limits in its open-source code.
6. **Moving a free feature to the paid edition causes the second strongest reaction** (Mattermost,
   Lens, Planka, Cal.com, Retool).
7. **A change of licence from open source to source-available led to a fork** under a foundation
   for HashiCorp, Elastic and Redis. A product that starts as source-available, as n8n did, did
   not get such a fork. Airbyte moved its core from MIT to ELv2 a year after launch, and met no fork
   either.
8. **The common enforcement is a signed licence file that the product checks offline,** with a
   usage report to the vendor and a gentle fall-back when the licence expires.
9. **Several of the closest products stopped selling a self-hosted licence** (PostHog, Airbyte,
   Retool for new customers, Cal.com). A self-hosted business needs a clear line and low
   enforcement cost to work.

## The companies

### Licence, business and enforcement

| Company | Licence of the core | Licence of the paid part | How it makes money | Count limit in the free edition | How it enforces the licence |
| --- | --- | --- | --- | --- | --- |
| GitLab | MIT | `ee/` directory, proprietary | Subscriptions per seat, SaaS and self-managed | None on self-managed (a promise). 5 users per namespace on GitLab.com Free | Daily online sync of seat counts, or an offline licence file and a monthly export. Read-only when the licence expires |
| Mattermost | MIT binaries, AGPL source | `server/enterprise/`, source-available | Subscriptions per seat | 250 users on Team Edition. Entry edition has a message-history limit | Signed licence file that the admin uploads. No online check is documented |
| Sentry | FSL, becomes Apache-2.0 after 2 years | No separate code | SaaS, priced by usage | None | None |
| Keycloak / Red Hat | Apache-2.0 | No separate code | Red Hat support subscription, per core, in bundles | None | Contract only |
| Backstage / Spotify / Roadie | Apache-2.0 | Spotify plugins, proprietary. Roadie is SaaS | Per developer | None | Online key validation for Spotify plugins (unverified) |
| HashiCorp Vault | BSL 1.1 (MPL 2.0 until August 2023) | Enterprise binary, proprietary | Self-managed licences, HCP SaaS | None | Offline key with an expiry date. Usage report on by default. New versions do not start after expiry |
| Elastic | AGPL, SSPL or ELv2, at the user's choice | `x-pack`, ELv2 only | Elastic Cloud, self-managed subscriptions | None; paid tiers are priced by memory | Licence file. Paid features stop at expiry; reads and writes go on |
| Grafana Labs | AGPLv3 | Enterprise, commercial | Grafana Cloud by usage, Enterprise from 25,000 USD a year | None | Signed JWT bound to the URL, refreshed every 24 hours. Security features keep working after expiry |
| Temporal | MIT | No self-hosted paid edition | Temporal Cloud only | None | None |
| n8n | Sustainable Use License | `.ee` files, n8n Enterprise licence | Cloud and self-hosted, priced by executions | Executions and projects; users are not limited | Online activation and renewal. Offline certificate for air-gapped installations |
| Airbyte | ELv2 (main connectors too) | Cloud, closed | Cloud only; Self-Managed Enterprise is no longer sold | None found | Was a licence key in a JWT format (unverified) |
| Supabase | Apache-2.0 and MIT | No separate code | Cloud SaaS by usage | One project per self-hosted Studio, by design | None |
| PostHog | MIT | `ee/` directory, proprietary | Cloud only since 2023, by usage, never per seat | None | Not applicable |
| Metabase | AGPL | `enterprise/`, commercial | Per user, cloud and self-hosted | None | Online token check. Falls back to the free edition if the check fails |
| Cal.com | Closed since April 2026. Fork `cal.diy` is MIT | Closed | Cloud per seat | Not applicable | Was an online key with usage reports |
| Plausible | AGPLv3 | `extra/`, no rights to use | Cloud by page views | Unverified | None: the free build does not contain the paid code |
| Directus | Own licence (MSCL, becomes GPL after 4 years) | Same code | Paid tiers, self-hosted and cloud | Seats, collections, flows. Free under 5 million USD revenue and 50 employees | Online key bound to the URL, checked every 12 hours. "Locked" mode after a grace period |
| Strapi | MIT | `ee/`, commercial | Self-hosted subscriptions and cloud, per seat | None | Online licence check. Telemetry may not be turned off |
| Appsmith | Apache-2.0 | Separate closed image | Per user | Unverified for self-hosted | Licence key and usage reports |
| Budibase | GPLv3 and MPL-2.0 | `packages/pro`, BSL 1.1 that forbids bypassing the key | Self-hosted Enterprise and cloud | 1 workspace (a 20-user limit was removed in January 2026) | Online key. Offline licence is a paid add-on |
| Retool | Proprietary | Proprietary | Per seat. Self-hosted only for Enterprise customers since February 2026 | 5 users on the free cloud plan | Online check every day and detailed usage reports |
| ToolJet | AGPL | Closed submodules | Cloud and self-hosted Enterprise | Without a key: 2 builders, 50 end users, 2 apps | Licence key, offline only with an add-on |
| Windmill | AGPLv3 | Proprietary code inside the same image | Seats and compute | 50 users, 3 workspaces | Licence key and telemetry. 35 days to fix overuse |
| NocoBase | Apache-2.0 with extra terms | Proprietary plugins | Lifetime licences | None | Licence key (unverified detail) |
| Rancher / SUSE | Apache-2.0 | No separate code | Rancher Prime: support, signed images, long-term support, per node | None | None in the software |
| Portainer | zlib | Business Edition, proprietary | Per node | Business Edition free for 3 nodes | Key with an expiry date; node count is a contract term |
| Coolify | Apache-2.0 | No separate code | Hosted control plane | None | None |
| Red Hat OpenShift / OKD | Apache-2.0 | No separate code | Subscription per core pair | None | Contract only |
| Mirantis Lens | Proprietary since 2023 | Proprietary | Per seat | Free tiers exist | Online account (unverified detail) |
| Akuity (Argo CD) | Apache-2.0 | Proprietary build | SaaS per application | Not applicable | Not applicable |

### Where each feature sits

Legend: **Free** is in the free or community edition. **Paid** is in a paid edition only.
**Cloud** is only in the hosted service. A dash means the product does not have the feature or the
source does not say.

| Company | OIDC or OAuth sign-in | SAML | SCIM | Custom roles or groups | Audit log | Retention, alerts | HA, multi-site, fleet | Support with SLA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| GitLab self-managed | Free | Free | Paid | Paid (top tier) | Sign-in events free; the rest paid; streaming top tier | — | Reference HA free; Geo paid | Paid |
| Mattermost | Paid | Paid | Unverified | Paid | Paid | Paid | Paid | Paid |
| Sentry | Cloud | Cloud | Cloud | Cloud | Unverified | Cloud | — | Cloud |
| Keycloak | Free | Free | — | Free | Free | — | Free | Red Hat |
| Backstage | Free | Free | — | Paid (Spotify RBAC UI) | Free (core auditor) | — | — | Paid |
| Vault | Free (unverified) | — | Paid | Paid (namespaces, control groups) | Free (unverified) | — | Replication paid | Paid |
| Elastic | Native realms free | Paid | — | RBAC free; field and document security paid | Paid | Alerting free; ML alerts paid | Cross-cluster replication paid | Paid |
| Grafana | Free | Paid | Paid | Paid | Paid | Alerting free | — | Paid |
| Temporal self-hosted | Free (UI only) | Cloud | Cloud | Cloud | Cloud | Free | Free | Cloud |
| n8n | Paid | Paid | — | Paid (top tier) | Paid (top tier) | Log streaming paid | Multi-main paid | Paid |
| Airbyte | Paid | Paid | Paid | Paid | Unverified | — | — | Paid |
| Supabase | — | Cloud | — | Cloud | Cloud | Cloud | Cloud | Cloud |
| PostHog | Cloud | Cloud | Cloud | Cloud | Cloud | Cloud | Cloud | Cloud |
| Metabase | — | Paid | Paid | Paid (row-level security) | Paid | — | — | Paid |
| Directus | Paid | Paid | Paid | Paid | Unverified | — | — | Paid |
| Strapi | Paid | Paid | — | Free (RBAC) | Paid | — | — | Paid |
| Appsmith | Google and GitHub free; OIDC paid | Paid | Paid | Paid | Paid | — | — | Paid |
| Budibase | Free ("standard SSO") | Unverified | Paid | Paid (groups) | Paid | Paid | — | Paid |
| Retool | Paid | Paid | Paid | Paid | Paid | Paid | — | Paid |
| ToolJet | Paid | Paid | Paid | Unverified | Paid | Paid | Paid | Paid |
| Windmill | Paid | Paid | Paid | Free (workspace roles) | Paid | Paid (monitoring) | Paid | Paid |
| Rancher | Free | Free | — | Free | Free | Free | Free | Paid |
| Portainer | Paid | — | Unverified | Paid | Paid | — | Paid (fleet) | Paid |
| Lens | — | Paid | Paid | — | — | — | — | Paid |
| Akuity | — | Paid | — | Paid | Paid (retention by tier) | Paid | — | Paid |

### Notes for each company

#### GitLab

- **The rule.** GitLab puts a feature in the tier of its likely buyer. An individual contributor
  gets Free, a manager or director gets Premium, and an executive gets Ultimate.
  The [stewardship page](https://handbook.gitlab.com/handbook/company/stewardship/) (last modified
  27 August 2026) says: "If the likely buyer is an individual contributor the feature will be open
  source". The [tier table](https://handbook.gitlab.com/handbook/marketing/brand-and-product-marketing/product-and-solution-marketing/pricing-tiers/)
  and the [tiering guidance](https://handbook.gitlab.com/handbook/product/product-processes/tiering-guidance-for-features/)
  (last modified 1 June 2026) give the same mapping. The guidance also lists exceptions. For
  example, GitLab moved some security scanners and the Kubernetes agent to Free.
- **The promises** ([stewardship page](https://handbook.gitlab.com/handbook/company/stewardship/)):
  - GitLab does not move an open-source feature to a paid tier.
  - The open-source code has no artificial limits on repositories, users, size or performance.
  - Most new features are open source.
  - Both editions get a feature at the same time.
  - The promise does not cover GitLab.com, where GitLab can add usage limits.
- **One codebase.** Everything is MIT except `ee/`, which has its own
  [licence](https://gitlab.com/gitlab-org/gitlab/-/raw/master/ee/LICENSE): production use needs a
  subscription for the correct number of seats. Without a licence, the EE build runs only the free
  features. An upgrade is a licence key, with no new installation.
- **Feature placement.** Instance [SAML](https://docs.gitlab.com/integration/saml/) and
  [OIDC](https://docs.gitlab.com/administration/auth/oidc/) are free on self-managed.
  [SCIM](https://docs.gitlab.com/administration/settings/scim_setup/) and
  [LDAP group sync](https://docs.gitlab.com/administration/auth/ldap/ldap_synchronization/) are
  Premium. [Custom roles](https://docs.gitlab.com/user/custom_roles/) are Ultimate. In the
  [audit events](https://docs.gitlab.com/user/compliance/audit_events/), Free gets only
  successful sign-ins. [Audit streaming](https://docs.gitlab.com/user/compliance/audit_event_streaming/)
  is Ultimate. [Reference architectures](https://docs.gitlab.com/administration/reference_architectures/)
  for HA are free. [Geo](https://docs.gitlab.com/administration/geo/) is Premium.
- **Enforcement.** [Cloud licensing](https://docs.gitlab.com/administration/license/) syncs once a
  day: maximum users, billable users, version and host name. An
  [offline licence file](https://docs.gitlab.com/administration/license_file/) needs a monthly usage
  export by email. If the admin does not send it, the instance shows a banner but does not
  downgrade. GitLab bills extra seats by
  [quarterly reconciliation](https://docs.gitlab.com/subscriptions/quarterly_reconciliation).
- **Reaction.** In 2019 GitLab [withdrew a telemetry plan](https://about.gitlab.com/blog/update-free-software-and-telemetry/)
  after users protested. In 2021 it [removed the Starter tier](https://about.gitlab.com/blog/new-gitlab-product-subscription-model/).
  In 2023 it [limited GitLab.com Free to 5 users](https://docs.gitlab.com/user/free_user_limit/)
  per private namespace.

#### Mattermost

- The [licence file](https://raw.githubusercontent.com/mattermost/mattermost/master/LICENSE.txt):
  binaries are MIT, source is AGPLv3, and `server/enterprise/` is
  [source-available](https://docs.mattermost.com/product-overview/faq-mattermost-source-available-license.html).
  The EE licence forbids tampering with the licence key mechanism
  ([editions](https://docs.mattermost.com/product-overview/editions-and-offerings.html)).
- The [pricing page](https://mattermost.com/pricing/) puts SAML and OIDC in Professional (up to 250
  users). It puts group sync from AD or LDAP, audit logs, data retention, compliance export,
  legal hold, HA and Prometheus monitoring in Enterprise.
- Mattermost enforces a [signed licence file](https://docs.mattermost.com/administration-guide/manage/admin/installing-license-key.html).
  It refuses the file if active users exceed the licence.
- In version 11 (October 2025), Mattermost
  [removed GitLab SSO from Team Edition and cut the user limit from 1,000 to 250](https://docs.mattermost.com/product-overview/mattermost-v11-changelog.html).
  The reason given was that GitLab SSO overlapped with SSO in the paid editions. Users
  [protested](https://forum.mattermost.com/t/a-critical-response-to-mattermost-s-recent-changes/25407),
  and GitLab [removed bundled Mattermost](https://gitlab.com/gitlab-org/gitlab/-/work_items/590798)
  from its package.

#### Sentry

- The [server licence](https://raw.githubusercontent.com/getsentry/sentry/master/LICENSE.md) is the
  Functional Source License: any use except a competing product, and each release becomes
  Apache-2.0 after 2 years.
  Sentry [wrote the FSL in 2023](https://blog.sentry.io/introducing-the-functional-source-license-freedom-without-free-riding)
  and started the [Fair Source](https://fair.io/licenses/) label.
- Sentry sells only its SaaS. [Self-hosted Sentry](https://develop.sentry.dev/self-hosted/) (last
  updated 9 November 2026) has the features of the Business plan, without billing, AI features or
  support. There is no licence key.
- On the SaaS, [SAML and SCIM](https://sentry.io/pricing/) start at Business.

#### Keycloak and Red Hat build of Keycloak

- Keycloak is [Apache-2.0](https://raw.githubusercontent.com/keycloak/keycloak/main/LICENSE.txt)
  and a CNCF project. All features are free: OIDC, SAML, LDAP, fine-grained admin permissions,
  organizations and clustering ([keycloak.org](https://www.keycloak.org/)).
- Red Hat [sells support](https://access.redhat.com/articles/7044244) for the same code, inside
  larger bundles counted by cores. There is no licence key.

#### Backstage, Spotify Portal and Roadie

- [Backstage](https://raw.githubusercontent.com/backstage/backstage/master/LICENSE) is Apache-2.0.
  Its [permission framework](https://backstage.io/docs/permissions/concepts) and its
  [auditor service](https://backstage.io/docs/backend-system/core-services/auditor) are free.
- Spotify sells [closed plugins](https://backstage.spotify.com/spotify-plugins-for-backstage-terms/),
  among them a no-code RBAC interface, scorecards and insights, and a hosted
  [Portal](https://backstage.spotify.com/portal-vs-backstage).
- [Roadie](https://roadie.io/pricing/) is SaaS, per developer. Custom RBAC and an SLA are in its
  higher tier.

#### HashiCorp Vault and Terraform

- HashiCorp moved from MPL 2.0 to [BSL 1.1](https://www.hashicorp.com/en/blog/hashicorp-adopts-business-source-license)
  in August 2023. The [Vault licence](https://raw.githubusercontent.com/hashicorp/vault/main/LICENSE)
  allows production use, except in a competing paid product. Each version becomes MPL 2.0 after 4
  years. IBM [completed its purchase](https://newsroom.ibm.com/2025-02-27-ibm-completes-acquisition-of-hashicorp,-creates-comprehensive,-end-to-end-hybrid-cloud-platform)
  of HashiCorp in February 2025.
- [Vault Enterprise](https://developer.hashicorp.com/vault/docs/enterprise) adds replication,
  namespaces, performance standbys, HSM, FIPS, control groups, SCIM and Sentinel policies.
- The [licence key](https://developer.hashicorp.com/vault/docs/enterprise/license) has start and
  expiry dates. Versions released after the expiry date do not start. Since September 2025, a key
  ends 60 days after expiry, and then no version starts.
  [Utilization reporting](https://developer.hashicorp.com/vault/docs/enterprise/license/utilization-reporting)
  is on by default and sends client counts to HashiCorp.
- The community made two forks: [OpenTofu](https://opentofu.org/manifesto/) (Linux Foundation,
  then [CNCF](https://www.cncf.io/projects/opentofu/)) and
  [OpenBao](https://www.theregister.com/on-prem/2023/12/08/open-source-forkers-stick-an-openbao-in-the-oven/1020932) **(secondary)**.

#### Elastic

- From version 7.11, Elastic was licensed under [SSPL and ELv2](https://www.elastic.co/blog/licensing-change),
  to stop cloud providers that offered it as a service. AWS
  [forked it as OpenSearch](https://aws.amazon.com/blogs/opensource/stepping-up-for-a-truly-open-source-elasticsearch/).
  In 2024 Elastic [added AGPL](https://www.elastic.co/blog/elasticsearch-is-open-source-again) as a
  third option. The [licence file](https://raw.githubusercontent.com/elastic/elasticsearch/main/LICENSE.txt)
  keeps `x-pack` under ELv2 only.
- Elastic's rule, from [2018](https://www.elastic.co/blog/doubling-down-on-open): the businesses
  that can pay should pay.
- In 2019 Elastic made [TLS, native users and RBAC free](https://www.elastic.co/blog/security-for-elasticsearch-is-now-free).
  The [self-managed tiers](https://www.elastic.co/pricing/self-managed) put SAML, OIDC, LDAP,
  field- and document-level security, audit logging and cross-cluster replication in Platinum.
- When a [licence expires](https://www.elastic.co/guide/en/elastic-stack-overview/current/license-expiration.html),
  paid features stop, but the cluster reads and writes data.

#### Grafana Labs

- Grafana [moved to AGPLv3](https://grafana.com/blog/2021/04/20/grafana-loki-tempo-relicensing-to-agplv3/)
  in 2021 and chose AGPL over SSPL because the OSI approves it
  ([Q&A](https://grafana.com/blog/2021/04/20/qa-with-our-ceo-on-relicensing/)). No fork of note
  followed (unverified).
- [Grafana Enterprise](https://grafana.com/docs/grafana/latest/introduction/grafana-enterprise/)
  adds SAML, team sync, fine-grained RBAC, auditing, usage insights, reporting and enterprise data
  sources. [SCIM](https://grafana.com/docs/grafana/latest/setup-grafana/configure-access/configure-scim-provisioning/)
  is in Enterprise and Cloud. Alerting, OAuth and basic roles are free.
- The [licence](https://grafana.com/docs/grafana/latest/administration/enterprise-licensing/) is a
  `license.jwt` file bound to the URL of the instance. It counts active users over 30 days. At the
  limit, new users cannot sign in.
  [After expiry](https://grafana.com/docs/grafana/latest/enterprise/license/license-restrictions/),
  SAML, LDAP and auditing keep working. Reports, branding and custom roles stop.
- The Enterprise binary is the [default download](https://grafana.com/grafana/download). It runs as
  the free edition until a licence is added.

#### Temporal

- The [server](https://raw.githubusercontent.com/temporalio/temporal/main/LICENSE) is MIT. Temporal
  sells only [Temporal Cloud](https://temporal.io/pricing).
- [Self-hosted Temporal](https://docs.temporal.io/evaluate/features/cloud-vs-self-hosted-features)
  (last updated 2 December 2026) has all server features. SSO, roles, audit logs and an SLA are in
  the cloud. Self-hosted authorization is a plugin that the user writes
  ([security](https://docs.temporal.io/self-hosted-guide/security)).

#### n8n

- n8n uses the [Sustainable Use License](https://raw.githubusercontent.com/n8n-io/n8n/master/LICENSE.md):
  internal business use, non-commercial use and free redistribution. Files marked `.ee` need the
  n8n Enterprise licence. n8n [wrote the licence in 2022](https://blog.n8n.io/announcing-new-sustainable-use-license),
  based on ELv2, and calls the model "fair-code".
- The [community edition](https://docs.n8n.io/hosting/community-edition-features/) lacks SSO,
  shared projects, environments, Git source control, external secrets and log streaming. On the
  [pricing page](https://n8n.io/pricing/), Business adds SAML and LDAP. Enterprise adds custom roles,
  audit logging, log streaming and an SLA. Users are unlimited on every tier. n8n counts executions.
- The [licence key](https://docs.n8n.io/deploy/host-n8n/configure-n8n/manage-your-license) is
  activated online and renews itself. If renewal stops for 10 days, the paid features stop. An
  air-gapped installation uses a [certificate](https://docs.n8n.io/hosting/configuration/environment-variables/licenses).

#### Airbyte

- Airbyte's core is [ELv2](https://github.com/airbytehq/airbyte/blob/master/LICENSE) since 2021. In
  2023 the main connectors [moved from MIT to ELv2](https://airbyte.com/blog/update-on-airbytes-license).
  Airbyte says ELv2 restricts only a hosted ETL service.
- Airbyte [no longer sells Self-Managed Enterprise](https://docs.airbyte.com/platform/enterprise-setup).
  The paid tiers are cloud or hybrid ([pricing](https://airbyte.com/pricing)).
- [SSO](https://docs.airbyte.com/platform/1.8/access-management/sso),
  [RBAC](https://docs.airbyte.com/platform/access-management/rbac) and
  [SCIM](https://docs.airbyte.com/platform/access-management/scim) are paid. The free Core has one
  login and [no user management](https://docs.airbyte.com/platform/access-management/manage-users).

#### Supabase

- All parts are Apache-2.0, MIT or the PostgreSQL licence. Supabase sells its
  [hosted platform](https://supabase.com/pricing) by usage.
- [Self-hosted Supabase](https://supabase.com/docs/guides/self-hosting) has one project per Studio
  and no branching, managed backups or advanced metrics. Dashboard
  [SAML](https://supabase.com/docs/guides/platform/sso) and audit logs are in the Team plan and up.

#### PostHog

- The [licence](https://github.com/PostHog/posthog/blob/master/LICENSE) is MIT outside `ee/`. An
  MIT-only mirror, [posthog-foss](https://github.com/PostHog/posthog-foss), has no proprietary code.
- PostHog [stopped selling self-hosted licences](https://posthog.com/blog/sunsetting-helm-support-posthog)
  in February 2023. All paid features are in the cloud. PostHog never charges per seat
  ([pricing](https://posthog.com/pricing)).
- PostHog's [pricing principles](https://posthog.com/handbook/engineering/feature-pricing) reserve
  security, permission and compliance features for the enterprise tier. Hobbyists and companies
  before product-market fit use PostHog free.

#### Metabase

- The [licence](https://github.com/metabase/metabase/blob/master/LICENSE.txt) is AGPL outside
  `enterprise/`. Code in `enterprise/` needs a [Metabase licence](https://github.com/metabase/metabase/blob/master/enterprise/LICENSE.txt).
- Pro and Enterprise ([pricing](https://www.metabase.com/pricing/), page version 9 November 2026)
  add SAML, JWT, SCIM, row- and column-level security, usage analytics and a dev instance. The free
  edition has unlimited users.
- The [token check](https://www.metabase.com/docs/latest/installation-and-operation/activating-the-enterprise-edition)
  is online. If it fails, the instance runs as the free edition.
- [sso.tax](https://sso.tax/) lists Metabase with a 488% increase for SSO.

#### Cal.com

- Cal.com was AGPLv3 with an `ee/` directory under a commercial licence. In April 2026 it
  [became closed source](https://cal.com/blog/cal-com-goes-closed-source-why) and gave security as
  the reason. The public repository became [cal.diy](https://github.com/calcom/cal.diy) under MIT,
  without teams, SAML, workflows or audit logs
  ([technical post](https://cal.com/blog/cal-diy-open-source-to-closed-source)).
- The old [licence check](https://github.com/calcom/cal.diy/blob/a17f28e9ab44d34a24840cff70082470d775b9b1/packages/features/ee/common/server/LicenseKeyService.ts)
  was online and reported each booking and user.
- [Discourse](https://blog.discourse.org/2026/04/discourse-is-not-going-closed-source) publicly
  refused to follow. [The Register](https://www.theregister.com/security/2026/04/26/ais-not-going-to-kill-open-source-code-security/5220745) reported
  that developers doubted the reason **(secondary)**.

#### Plausible

- The core is [AGPLv3](https://github.com/plausible/analytics/blob/master/LICENSE.md). Code in
  `extra/` has [no rights to use](https://github.com/plausible/analytics/blob/master/extra/COPYING.txt).
  It contains SSO, audit, funnels and revenue features.
- The [Community Edition](https://plausible.io/blog/community-edition) leaves out the code at build
  time. There is no key. Plausible says it keeps some features in the cloud to fund the project
  ([CE versus cloud](https://plausible.io/self-hosted-web-analytics)).
- [isitreallyfoss](https://isitreallyfoss.com/projects/plausible/) criticises the marketing as open
  source while funnels are cloud-only.

#### Directus

- Directus version 12 uses its own [MSCL licence](https://github.com/directus/directus/blob/main/license),
  based on the Fair Core License. Each version becomes GPL-3.0 after 4 years. From 2023 to version
  12, Directus used [BSL 1.1](https://directus.com/resources/why-we-are-relicensing-directus), free
  under 5 million USD revenue.
- [Version 12](https://github.com/directus/directus/releases/tag/v12.0.0) gates SSO and custom
  permission rules behind a licence. It is free for organizations under 5 million USD revenue and
  50 employees. Paid tiers limit seats, collections and flows ([pricing](https://directus.com/pricing)).
- The [key](https://directus.com/docs/licensing/overview) is checked online at least every
  12 hours and bound to the URL. When a licence lapses, the instance goes to "Locked" mode: the API
  stops and non-admins cannot sign in. Directus never deletes data. An offline token is for
  Enterprise only.
- The [community thread](https://community.directus.com/t/directus-license-revision-community-feedback-requested/2125)
  was mostly negative: a custom licence, a key that phones home, a headcount test, and gated
  features.

#### Strapi

- The [licence](https://github.com/strapi/strapi/blob/develop/LICENSE) is MIT outside `ee/`. Code in
  `ee/` is under the [Enterprise terms](https://strapi.io/enterprise-terms).
- The free edition has unlimited admins and RBAC. Audit logs, review workflows and SSO are in
  Enterprise, and SSO is a paid add-on in Growth ([pricing, archived 10 December 2025](https://web.archive.org/web/20251210130349/https://strapi.io/pricing-self-hosted)).
- The licence is checked online. The terms forbid turning off licence telemetry unless the customer
  pays for an offline licence.
- A [feedback request](https://feedback.strapi.io/feature-requests/p/current-sso-implementation-too-restrictive)
  says security should not be behind a paywall.

#### Appsmith

- The public repository is [Apache-2.0](https://github.com/appsmithorg/appsmith/blob/release/LICENSE).
  The paid edition is a separate closed image.
- On the [pricing page](https://www.appsmith.com/pricing), the free edition has Google and GitHub
  OAuth and 3 standard roles. Business adds custom roles and audit logs. Enterprise adds SAML, OIDC,
  SCIM and an SLA.
- [sso.tax](https://sso.tax/) lists Appsmith with one of the largest increases for SSO.
- A co-founder describes the split as developer features against features for managers
  (The Hacking Open Source Business podcast, season 1, episode 21, whose page is gone; wording
  unverified).

#### Budibase

- The [licence](https://github.com/Budibase/budibase/blob/master/LICENSE) is GPLv3, with MPL-2.0 for
  the packages inside generated apps. The paid code in
  [`packages/pro`](https://github.com/Budibase/budibase/tree/master/packages/pro) is BSL 1.1. That
  licence forbids changes that get around licence-key verification or feature gating.
- The [free edition](https://budibase.com/pricing/) has unlimited users, one workspace, standard SSO
  and RBAC. Enterprise adds enforced SSO, SCIM, user groups, audit logs and an SLA.
- Budibase added a [20-user limit](https://budibase.com/blog/updates/pricing-v3/) in 2023 and
  [removed it in January 2026](https://github.com/Budibase/budibase/discussions/17816). The
  maintainer wrote that they saw the negative consequences and would not do it again.

#### Retool

- Retool is proprietary. The [pricing page](https://retool.com/pricing) puts audit logs in Business,
  and SAML, OIDC, SCIM, Git source control and audit streaming in Enterprise.
- Since February 2026, new self-hosted deployments are for Enterprise customers only. Users called
  this a breach of trust, and Retool [apologised](https://community.retool.com/t/self-hosted-docs-now-state-enterprise-only/64586).
- A self-hosted instance [checks its licence every day](https://docs.retool.com/self-hosted/reference/egress)
  and sends usage data that includes user emails.

#### ToolJet, Windmill and NocoBase

- [ToolJet](https://github.com/ToolJet/ToolJet/blob/develop/LICENSE) is AGPL with closed EE code.
  Its paid tiers add SSO, audit logs and SCIM. Without a key, the EE image is limited to 2 builders,
  50 end users and 2 apps ([licensing](https://docs.tooljet.com/docs/tj-setup/licensing/self-hosted/)).
  On expiry it falls back to these limits and keeps all data.
- [Windmill](https://github.com/windmill-labs/windmill/blob/main/LICENSE) is AGPLv3 with proprietary
  code in the same image. Its free edition has 50 users and 3 workspaces. EE adds SAML, SCIM, OIDC,
  audit logs and monitoring ([pricing](https://www.windmill.dev/pricing)). A user said the free
  edition felt like value taken away ([issue](https://github.com/windmill-labs/windmill/issues/5014)).
- [NocoBase](https://github.com/nocobase/nocobase/blob/v3/LICENSE.txt) sells
  [lifetime licences](https://nocode.nocobase.com/en/commercial) with no count limits. SSO,
  environments, audit logs and multiple apps are in paid editions (placement partly unverified).

#### Rancher, Portainer, Coolify, OpenShift, Lens and Akuity

- **Rancher** is Apache-2.0, and all features are free. [Rancher Prime](https://documentation.suse.com/cloudnative/rancher-manager/v2.12/en/about-rancher/prime.html)
  sells signed images, long-term support and support with an SLA, per node.
- **Portainer** Community Edition is [zlib](https://github.com/portainer/portainer/blob/develop/LICENSE).
  The [Business Edition](https://www.portainer.io/features) adds fine-grained RBAC, LDAP and OAuth,
  activity logs and fleet policies. It is [priced per node](https://www.portainer.io/pricing) and
  free for 3 nodes. A reduction of the free tier from 5 to 3 nodes in 2024 caused a
  [backlash](https://github.com/portainer/portainer/discussions/11827)
  **(secondary)**.
- **Coolify** is [Apache-2.0](https://github.com/coollabsio/coolify) with no gated feature. It sells
  a [hosted control plane](https://coolify.io/pricing/).
- **OpenShift** is sold [per core pair](https://www.redhat.com/en/resources/self-managed-openshift-subscription-guide).
  [OKD](https://okd.io/docs/project/) is the same code with community support.
- **Lens** went from MIT to proprietary. In 2022, companies above 10 million USD revenue had to pay,
  on an honour system ([press release](https://www.businesswire.com/news/home/20220728005140/en/)).
  Its [2025 pricing](https://www.mirantis.com/blog/lens-plans-pricing-update/) puts SSO and SCIM in
  Enterprise. The open version [is retired](https://github.com/lensapp/lens), and the community
  forked it.
- **Akuity** sells hosted Argo CD [per application](https://akuity.io/pricing). Enterprise adds SSO,
  custom roles and longer audit retention.

## The patterns

### The line follows the buyer

The companies that publish a rule draw the line by who buys, not by how much work a feature took.

- GitLab puts a feature in the tier of its likely buyer (see the GitLab notes).
- [Open Core Ventures](https://handbook.opencoreventures.com/startup-manual/fundamentals/buyer-based-open-core/),
  founded by GitLab's co-founder, gives the same rule. It names access controls, audit logs and
  compliance as features for the paid edition. It also says to
  [split by feature, not by codebase](https://opencoreventures.com/insights/open-core-split-should-be-based-on-features-not-on-code-base/),
  and to resist the urge to [move a feature from the open-source version into the licensed one](https://handbook.opencoreventures.com/startup-manual/fundamentals/buyer-based-open-core/).
- PostHog reserves security, permission and compliance features for its enterprise tier.
- Elastic says that the businesses that can pay should pay.

A second group sells the same code and charges for support, a certified build and a lifecycle:
Red Hat (Keycloak, OpenShift), SUSE (Rancher), Chef
([Adam Jacob](https://medium.com/@adamhjk/goodbye-open-core-good-riddance-to-bad-rubbish-ae3355316494)),
Coolify and Temporal. A third group sells only a hosted service: Sentry, Supabase, PostHog,
Temporal, Plausible and, now, Airbyte.

### What nearly everyone puts in the paid edition

| Feature | Paid in | Free in |
| --- | --- | --- |
| SAML | almost all with a paid edition | GitLab self-managed, Keycloak, Rancher |
| SCIM | all that have it | none found |
| Sync of identity-provider groups to roles | GitLab, Grafana, Mattermost, Budibase, Portainer | Keycloak, Rancher |
| Custom roles, fine-grained permissions | GitLab, Grafana, n8n, Appsmith, Retool, Metabase, Directus | Keycloak, Rancher, Windmill (workspace roles) |
| Audit log beyond sign-in events | GitLab, Grafana, Elastic, Mattermost, n8n, Strapi, Appsmith, Budibase, Retool, Windmill, Portainer | Keycloak, Rancher, Backstage (core auditor) |
| Streaming of audit events to a SIEM | GitLab (top tier), n8n, Retool | none found |
| Long retention of logs and history | PostHog, Akuity, Supabase, Grafana Cloud, n8n, Windmill | — |
| Compliance: legal hold, retention policies, export | GitLab, Mattermost | — |
| Multi-site replication, disaster recovery | GitLab (Geo), Vault, Elastic | Keycloak, Rancher, Temporal |
| Fleet view, central policies over many instances | Portainer, Vault (namespaces), Lens | Rancher |
| Support with an SLA | all | none |

### What nearly everyone keeps free

- The core product, complete for one team. GitLab promises it. Sentry, Temporal and Supabase give
  all server features to a self-hosted user.
- Sign-in with local accounts. Often also OAuth or OIDC (GitLab self-managed, Grafana, Keycloak,
  Rancher, Budibase, Appsmith with Google and GitHub).
- A small set of standard roles (GitLab, Grafana, Elastic, Strapi, Appsmith, Budibase, Supabase).
- Basic monitoring and alerts (Grafana, Elastic, Temporal).
- Running one instance, often with a documented HA design (GitLab reference architectures, Vault
  Raft, Keycloak clustering).
- Community support.

### Count limits and feature limits

- **Most self-hosted free editions do not limit by count.** GitLab, Grafana, Elastic, Metabase,
  Strapi, Keycloak, Rancher, Sentry, Temporal and NocoBase have no count limit.
- **Some do.** Mattermost (250 users), Windmill (50 users), Budibase (1 workspace), Portainer
  (3 nodes, for its paid build), ToolJet (an EE image without a key), Directus (seats, collections,
  revenue and headcount).
- **Paid editions are usually priced by a count,** even when the editions differ by features: seats
  (GitLab, Mattermost, Grafana active users, Metabase, Appsmith, Strapi), nodes or cores (Portainer,
  Rancher, OpenShift), clients (Vault), executions (n8n), applications (Akuity) or usage (PostHog,
  Supabase, Sentry).
- **A revenue or headcount threshold** appears in Directus, CockroachDB and Lens (2022). Its test
  is on an honour system.

### One build or two

- One build that a licence unlocks: GitLab, Grafana, Mattermost, Elastic, Directus, Budibase,
  Windmill, Strapi.
- Two builds: Metabase, Appsmith, ToolJet, Vault, Plausible (the free build does not contain the
  paid code).
- A permissive mirror without the paid code: PostHog (`posthog-foss`), GitLab (a FOSS-only
  repository).

## How vendors enforce a licence

| Mechanism | Who uses it | What happens at expiry or overuse |
| --- | --- | --- |
| Signed licence file, checked offline | GitLab (offline option), Mattermost, Elastic, Grafana (with a 24-hour refresh), Vault, Keygen-based products | Grafana keeps SAML, LDAP and auditing working. Elastic keeps data access. Mattermost falls back to the free edition. GitLab goes read-only. Vault does not start new versions |
| Online activation and regular check | n8n, Metabase, Directus, Strapi, Retool, Appsmith, Budibase, Cal.com (old) | Metabase falls back to the free edition. ToolJet falls back to its free limits. Directus locks the API |
| Usage report to the vendor | GitLab (daily, or a monthly export), Vault (on by default), Grafana, Windmill, Strapi, Retool, CockroachDB | GitLab bills extra seats every quarter. Windmill gives 35 days to fix overuse |
| Contract only, no key | Red Hat, SUSE, Portainer (node count), Lens (2022 revenue test) | The vendor's audit and the customer's legal department |
| No paid code in the free build | Plausible, PostHog `posthog-foss` | Not applicable |

[Keygen](https://keygen.sh/docs/api/cryptography) signs its licence files with Ed25519 by default,
for air-gapped delivery. Its own licence makes a bypass a breach even when the technical check is
weak. A well-known view is that a licence check keeps honest customers honest and should not punish
them ([Jeff Atwood](https://blog.codinghorror.com/my-software-is-being-pirated/)). The claim that
large companies pay for compliance anyway has no single authoritative source (unverified as a
sourced thesis). Keygen argues the opposite in
[a blog post](https://keygen.sh/blog/you-cant-rely-on-people-being-good/).

## The criticism

### The SSO tax

- [sso.tax](https://sso.tax/) lists vendors that put SSO only in an expensive tier. Its argument:
  SSO is a basic security control, and a large markup punishes a growing company that wants to be
  secure. It accepts a surcharge of about 10% for cost. It lists increases from 72% to more than
  10,000%.
- [1Password](https://1password.com/blog/explaining-the-backlash-to-the-sso-tax) explains both sides.
  Vendors use SSO to separate self-serve customers from sales-led enterprise deals. Critics say it
  makes small companies less secure.
- Several vendors removed the tax:
  [Tailscale](https://tailscale.com/blog/sso-tax-cut) (April 2024, any OIDC provider on every plan),
  [Cloudflare](https://developers.cloudflare.com/changelog/2025-09-25-sso-for-all/) (SSO for the
  dashboard on all plans, September 2025),
  [Vercel](https://vercel.com/changelog/saml-sso-is-now-available-to-pro-teams) (SAML in Pro),
  [Clerk](https://clerk.com/blog/clerk-launches-easio-sso-and-drops-all-sso-fees) and
  [Exoscale](https://changelog.exoscale.com/sso-available-for-all-organizations/).
- Some moved the other way: [Planka](https://github.com/plankanban/planka/issues/1754) moved OIDC
  out of its community edition. Mattermost removed GitLab SSO from its free edition.
- No list of vendors that charge for audit logs, like sso.tax, was found. Audit logs are paid in
  most products of this report.

### Changes of licence

| Company | Change | What followed |
| --- | --- | --- |
| MongoDB | AGPL to SSPL, 2018 | The OSI did not approve SSPL ([withdrawal](https://opensource.org/blog/licensereview032019)). Linux distributions dropped MongoDB **(secondary)** |
| Elastic | Apache-2.0 to SSPL and ELv2, 2021 | AWS forked OpenSearch, now under the [Linux Foundation](https://linuxfoundation.org/press/linux-foundation-announces-opensearch-software-foundation-to-foster-open-collaboration-in-search-and-analytics). Elastic added AGPL in 2024 |
| Grafana | Apache-2.0 to AGPLv3, 2021 | Mild reaction ([The Register](https://www.theregister.com/software/2021/04/21/someone-has-to-pay-to-keep-the-lights-so-data-viz-outfit-grafana-switches-licence-regime-to-agplv3/593410), secondary). No fork of note found |
| HashiCorp | MPL 2.0 to BSL 1.1, 2023 | OpenTofu and OpenBao forks under foundations. OpenTofu reports more than 10 million downloads ([CNCF](https://www.cncf.io/blog/2026/10/02/kubecon-cloudnativecon-north-america-2026-join-the-cloud-native-community-at-opentofu-day/)) |
| Sentry | BSL to FSL, 2023 | Critics call FSL source-available, not open source ([InfoQ](https://www.infoq.com/news/2023/12/functional-source-license)) |
| Redis | BSD to RSAL and SSPL, 2024 | The [Valkey](https://www.linuxfoundation.org/press/linux-foundation-launches-open-source-valkey-community) fork. Redis [added AGPL](https://redis.io/blog/agplv3/) in 2025 and said the change had hurt its community |
| CockroachDB | Free core removed, 2024 | One [Enterprise licence](https://www.cockroachlabs.com/enterprise-license-update/), free under 10 million USD revenue, with required telemetry |
| Mirantis Lens | MIT to proprietary, 2022 to 2024 | Community forks. [The New Stack](https://thenewstack.io/the-open-source-ethos-why-lens-made-a-mistake/) criticised it **(secondary)** |
| Cal.com | AGPL to closed, 2026 | Discourse refused to follow. Developers doubted the security reason **(secondary)** |
| Directus | BSL to its own licence, with keys that phone home, 2026 | Negative community thread |

The pattern: the strongest reaction comes when a popular open-source project becomes
source-available, and a large company has a reason to pay for a fork. Products that start under a
source-available licence, such as n8n, got criticism of the label "open source", not a fork.
Airbyte moved early, a year after launch, and met no fork.

### Count limits, removed features and telemetry

- Smaller free tiers caused protests: Budibase (20 users, reversed), Portainer (5 to 3 nodes),
  Mattermost (1,000 to 250 users), GitLab.com (5 users).
- Removed free features caused protests: Mattermost (GitLab SSO), Lens (OpenLens features),
  Planka (OIDC), Retool (self-hosting for new customers).
- Telemetry and phone-home checks caused protests: GitLab (2019, reversed), Directus (2026).

## What this means for EHOS

The direction on 5 December 2026 was: one build, a signed Ed25519 licence checked offline, renewed
by a weekly report, no count limit in CE, and a difference by features only. On 15 December the
founders replaced the weekly renewal: a CE licence that never ends, an EE licence for the period
bought, and a report as often as the licence says. The table below keeps the direction of
5 December.

| Direction for EHOS | What the evidence says | Assessment |
| --- | --- | --- |
| CE and EE differ by features only; no limit on the number of applications | Count limits in free editions cause the strongest protests. GitLab promises no artificial limits | Supported. Publish the promise |
| CE: EHOS accounts, sign-in to applications through EHOS | Local accounts and basic sign-in are free everywhere | Supported |
| CE: roles declared in each application's contract, with role bindings and audit | Standard roles are free nearly everywhere. Audit logs are paid in most products. GitLab keeps only sign-in events free | More generous than the market. Defensible: an audit record is what makes the platform "governed". Keep the record in CE, and sell search, export, streaming and retention |
| CE: application health, logs, basic metrics | Free nearly everywhere | Supported |
| EE: SSO through the company identity provider (SAML, OIDC) | SAML is nearly always paid. OIDC is often free in self-hosted products. The SSO tax is the most visible criticism, and vendors are removing it | The main risk. Option A: OIDC to one identity provider in CE; SAML, SCIM, group sync and enforced SSO in EE. Option B: keep all SSO in EE and price EE so that sso.tax does not list it |
| EE: SCIM, groups of the identity provider bound to roles | Paid in every product that has it | Supported |
| EE: access reviews, expiring or approved grants | Paid (Vault control groups, GitLab compliance) | Supported. The buyer is a security or audit team |
| EE: alerts | Basic alerts are free in Grafana, Elastic and Temporal | A risk. An operator, an individual contributor, needs an alert. Consider basic alerts in CE, and routing, escalation and on-call integration in EE |
| EE: longer retention | Paid nearly everywhere | Supported. Retention is the least disputed lever |
| EE: fleet view, SIEM export | Paid nearly everywhere | Supported |
| EE: consistency and impact analysis across applications | Comparable to fleet and multi-site features, which are paid | Supported. The buyer is an architect or an executive |
| EE: many repositories | A repository count works as a count limit | A risk. If a CE user with many applications needs many repositories, this brings the count limit back. Define it as a feature (for example, central policy over many repositories), not as a number |
| One build, a licence unlocks EE | GitLab, Grafana, Mattermost, Elastic do the same | Supported |
| Signed licence, checked offline | The common pattern (Grafana, Mattermost, Elastic, Vault, Keygen with Ed25519) | Supported |
| Weekly report renews the licence | GitLab syncs daily, Vault reports by default, n8n renews online. GitLab and Directus met protests about telemetry | Supported, with care. Send only counts, publish its content, give an offline path such as GitLab's monthly export, and degrade gently |
| ELv2 for eh-os | Elastic and Airbyte use it. n8n's licence comes from it. Budibase's BSL has the same anti-circumvention clause. n8n, which started source-available, got no fork | Supported. Call it source-available, not open source, as n8n does |
| CLA | Plausible requires one. A CLA allows a later change of licence, which the community fears after HashiCorp and Redis | Acceptable. A public promise about the licence lowers the fear |

Further points that the evidence raises:

1. **Publish the rule and the promises.** The companies with the least conflict publish where the
   line runs and promise not to move free features to the paid edition (GitLab, OCV). The protests
   in this report came from moving free features or making free limits smaller.
2. **Decide what happens when an EE licence expires.** Grafana keeps SAML, LDAP and auditing
   working, and Metabase and Mattermost fall back to the free edition. Vault does not start, and
   Directus locks the API. For EHOS, sign-in and the audit record should keep working, because
   other people's applications depend on them.
3. **Name support and an SLA as EE features.** Every vendor in this report sells support. The
   current direction does not mention it.
4. **Decide the price metric of EE.** Features make the difference between the editions, but EE
   still needs a price. The common metrics are seats (people with access), applications (Akuity) or
   nodes and cores (Portainer, Rancher, OpenShift). A metric in EE does not limit CE.
5. **HA and disaster recovery need a place.** GitLab keeps HA designs free and sells multi-site
   replication. Mattermost and Vault sell HA. The current direction does not place them.
6. **A self-hosted business needs low enforcement cost.** PostHog, Airbyte and Retool reduced or
   stopped their self-hosted paid editions. EHOS runs on the customer's own cluster by design. So
   the licence file, the report and the support process must cost little to run.

## What is not verified

- Whether OIDC sign-in and audit devices are free in Vault Community.
- Whether Mattermost has SCIM, and in which tier.
- How Airbyte and PostHog validated their old self-hosted keys.
- Which licence Elastic uses to sign its licence file.
- The self-hosted limits of Appsmith and ToolJet's free image.
- The exact tiers of NocoBase.
- Whether Spotify's Backstage plugins have an offline licence mode.
- A sourced thesis that large companies pay for compliance whatever the technical check.
- Lens's current enforcement.

## Next steps

- On 2026-12-15 the founders went through a draft of changes to D-211 and D-212 drawn from this
  report, and the changes they accepted are in the records of
  [EmpoweredHouse/eh-os#1970](https://github.com/EmpoweredHouse/eh-os/pull/1970).
- Still open from "What this means for EHOS": high availability, the price metric and a hosted
  EHOS.
- Before a claim goes into a decision record, open its link and check it again.

## Background

- [EmpoweredHouse/eh-os#1970](https://github.com/EmpoweredHouse/eh-os/pull/1970): the proposed
  records D-211 (eh-os under ELv2, ehos-tools and ehos_contract under Apache-2.0, a CLA) and D-212
  (the signed licence checked offline, valid for the period bought).
- D-20 in [`docs/ADR.md`](../ADR.md): the first split of the editions.
