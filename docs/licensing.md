# Licensing EHOS

This page explains, in plain words, what you may do with EHOS under its licenses. It is for a
company that runs EHOS, a partner that does work for clients with EHOS, and a person who contributes
to EHOS. It does not change the licenses. If this page and a license differ, the license wins. On
this page, EmpoweredHouse is Empowered House prosta spółka akcyjna, the licensor of EHOS. The words
"installation", "edition" and "license" are the words of the [glossary](architecture/glossary.md).

## Which license applies?

The EHOS platform, the eh-os repository, is under the [Elastic License 2.0](../LICENSE) (ELv2).
`ehosctl`, the application template, the design system and the `ehos_contract` library are under
the Apache License 2.0. The code that these tools put into your application is yours to use as you
want.

EHOS is source-available and [fair-code](https://faircode.io/). It is not open source as the Open
Source Initiative defines it.

## May my company run EHOS in production for free?

Yes. Your company may install EHOS on its own servers or cloud account, run any number of
applications on it, and change its code. You need an Enterprise license only for an Enterprise
feature.

An installation runs without a license of any kind. If an administrator registers the
installation, it gets a Community license that never ends. Registration is free.

## What does Community include, and what does Enterprise add?

Community and Enterprise are one build of EHOS. A license tells an installation which Enterprise
features are on.

- **Community** includes everything that one team needs to build, deploy and control its
  applications.
- **Enterprise** adds the features that an organization needs around them, such as sign-in through
  the identity provider of the company. The price list names each Enterprise feature.

An Enterprise license turns on the features that it names, for the period that your company
bought. When the period ends, the installation goes back to Community. An Enterprise feature then
keeps what narrows access or protects the installation. It stops what widens access or adds something new.

## What does EmpoweredHouse promise about Community?

For an installation of Community that a company runs itself, EmpoweredHouse promises two things:

- Community has no license limit on the number of applications, domains, environments, repositories,
  people or utility services.
- A feature that is in a release of Community stays in Community in later releases, as it was in
  that release. A new capability of that feature can be an Enterprise feature. A feature can move
  from Enterprise to Community.

EmpoweredHouse can remove a feature from all editions for a technical or security reason. These
promises do not apply to a service that EmpoweredHouse hosts.

## May I do paid work for clients with EHOS?

Yes, without an agreement. You may do these things for a client, for pay:

- build applications on EHOS;
- install EHOS, and change it;
- train people in EHOS, and give advice about it;
- support and maintain EHOS.

The client runs EHOS: the client holds the administration of EHOS and is responsible for its
operation. The client is the licensee. If the client needs an Enterprise feature, the client buys
the Enterprise license.

A support contract with a fixed fee or agreed response times is allowed, when the client holds the
administration of EHOS. You may have administrator access for the time of a piece of work.

## When do I need an agreement with EmpoweredHouse?

You need a partner agreement if you provide EHOS to others as a hosted or managed service. This
applies when the service gives them a substantial set of the features of EHOS. It applies on your infrastructure and on
the infrastructure of your client.

You provide EHOS as a service when you, not your client, operate EHOS: you hold the administration
of EHOS day to day. These are signs that you operate EHOS:

- You promise the availability of EHOS as a whole.
- The client gives you a standing instruction to keep EHOS running, not single pieces of work.

This is how EmpoweredHouse reads ELv2. If you are not sure, ask EmpoweredHouse before you start.

## May I sell a copy of EHOS?

Yes. ELv2 lets you distribute EHOS, changed or not, on these conditions:

- The copy keeps the terms of ELv2 and the notices of the licensor.
- A changed copy carries a prominent notice that you changed it.
- The license check stays in the copy.

A person who uses an Enterprise feature in the copy needs an Enterprise license from
EmpoweredHouse. The [trademark policy](../TRADEMARKS.md) says how you may name your copy.

## What must I not change?

Do not move, remove, change, disable or work around the license check. Do not remove or hide a feature
that the license check protects. The license check is these parts of EHOS:

- the module `Ehos.Licensing` and the modules under it, in `lib/ehos/licensing.ex` and
  `lib/ehos/licensing/`;
- the public keys and the revocations that each release carries, in `priv/licensing/keys.json`;
- the list of Enterprise features that each release carries, in `priv/licensing/features.json`;
- each place where EHOS asks `Ehos.Licensing` whether an Enterprise feature is on, as the list
  below names it;
- the checks that keep this edge exact: the check of Credo in
  `tools/ehos_dev/credo/licensed_feature.ex`, the task `mix ehos.gen.licensing_places` that writes
  the list below, and the check that a production build trusts only the keys of the release.

The task `mix ehos.gen.licensing_places` writes this list from the code. Each row is a module and
a function that asks for a feature. CI fails when the list differs from the code, so a change that
removes a check changes this page too.

<!-- BEGIN places of the license check: generated by `mix ehos.gen.licensing_places` -->

| Feature | Module | Function |
| --- | --- | --- |
| `empowered_intelligence_export` | `Ehos.EiRecipients` | `add/2` |
| `empowered_intelligence_export` | `Ehos.EiRecipients` | `licensed_until/2` |
| `empowered_intelligence_export` | `EhosWeb.EiRecipientsLive` | `handle_event/3` |
| `empowered_intelligence_export` | `EhosWeb.EiRecipientsLive` | `offered_days/1` |
| `empowered_intelligence_export` | `EhosWeb.EiRecipientsLive` | `render/1` |
| `required_second_factor` | `Ehos.Licensing.Store` | `second_factor_covered_until/1` |
| `required_second_factor` | `Ehos.RequiredSecondFactor` | `licensed/2` |
| `required_second_factor` | `EhosWeb.SecondFactorRequirementLive` | `render/1` |

<!-- END places of the license check -->

If your change keeps the notices of the licensor and does not work around the license check, you
may change any other part of EHOS. A change that improves the license check is welcome as a
contribution. The page on [editions and licenses](architecture/platform/editions-and-licenses.md)
says how the license check works.

## How does EHOS check a license?

EmpoweredHouse signs each license. The installation checks the signature against public keys that
each release of EHOS carries. The installation makes no network call for this check. If the
license server of EmpoweredHouse stops, the licenses that your installation holds stay in force.

EmpoweredHouse signs licenses with different keys:

- The license server signs a Community license when an administrator registers an installation.
- The license server signs an Enterprise license when an issuer of EmpoweredHouse issues it. Such
  a license has a limited period, and requires reports. EHOS takes it only from the
  answer to a report, and refuses it as a file.
- The founders of EmpoweredHouse sign a license that allows no report, for a closed network. They
  read its key from a password vault on a laptop, and the key never goes to the license server.

A release of EHOS can stop trusting a key. Then the installation refuses each license that the key
signed, and an administrator registers the installation again from the **License** page.

An administrator sees the license in force on the **License** page of the console, and with
`ehosctl license show`.

## Does EHOS send data to EmpoweredHouse?

An installation that is not registered and holds no license sends nothing.

A registered installation sends a report to EmpoweredHouse. The report goes at the interval that the
license of the installation sets, 7 days by default. It goes more often while a request for an
Enterprise license is open. The report contains these items:

- the identifier of the installation and of its license;
- the version of EHOS;
- the digest of the image that runs, and the commit that the image was built from;
- the number of applications, utility services and environments;
- the names of the Enterprise features in use.

The report contains no names of applications, no data of applications and no information about the
people of your company. When a person registers the installation, the license server keeps the email
address of that person and the name of their company. The license server links each report to that
person and that company. Of the reports, it keeps only the last one, until the next report replaces
it. It keeps the time when the report came, a SHA-256 hash of it, and the license, the version, the
numbers and the Enterprise features that it names. If the report does not agree with the licenses
that EmpoweredHouse issued, the license server keeps a mark that only the staff of EmpoweredHouse
see. The license server keeps the identifier of each report for up to 20 minutes, to refuse a copy
of the report. It also sees the IP address that the report comes from.

The digest and the commit are for EmpoweredHouse to tell which build of EHOS runs, such as a
release, a changed copy or a rebuilt image. The license server does not keep or compare them yet.
When it does, it shows a flag to the staff of EmpoweredHouse only, if a build differs from the
release of its version. The flag does not change the licenses that the installation gets, and the
installation does not see it.

An administrator can reduce the report to its minimum with `ehosctl license report off`. The
console shows how much the report sends, under **Advanced** on the License page, but does not
change it. The minimum report contains only the identifier of the installation, the identifier of
its license, the version of EHOS, and the digest and the commit of the image that runs. It also
carries the time when the installation sent it. The administrator can see the content of the
last report, and copy the report exactly as EHOS sent it. If the installation cannot reach EmpoweredHouse, it continues to work.

When an administrator asks for an Enterprise license, the installation sends no data of the
company. The administrator types the data on the page of the license server.

A license can also allow no report. EmpoweredHouse gives such a license to a company that allows
no connection to EmpoweredHouse. The founders sign such a license offline, and an administrator
installs it from a file. An installation with that license sends nothing.

## How does my installation get a new license?

An administrator uses the console or `ehosctl`:

| Task | Command |
| --- | --- |
| Register the installation and get a Community license | `ehosctl license register` |
| Ask EmpoweredHouse for an Enterprise license | **Ask for Enterprise** on the License page, which opens a page of the license server, or `POST /api/v1/license/enterprise-page` of EHOS's API, which gives its address |
| Ask EmpoweredHouse for new licenses now, for example after your company bought Enterprise | `ehosctl license refresh` |
| Install a license from a file | `ehosctl license install <file>` |
| Show the license in force and the last report | `ehosctl license show` |

A registered installation also receives a new license in the answer to its next report.

If the chart sets the address of the license server and no license is in force, Home starts with
"No license is in force" for each person who opens the console. An administrator also gets a
button that opens the License page, where the administrator registers the installation.

**Ask for Enterprise** opens a page of the license server in a new tab. The page shows the
company name of the registration. Check the legal name, and type the country, the address and
the tax number for the invoice. The address of the page works once, within 10 minutes. If it has
ended, select **Ask for Enterprise** again.

After the administrator sends the request on that page, the next report brings its state. To see
it at once, select **Check now** under **Advanced**. The License page and `GET /api/v1/license`
then show the state of the request, and if the company and EmpoweredHouse agreed the terms. The
license comes in the answer to a report.

To renew an Enterprise license, ask for Enterprise again while the license is in force. The request
asks for the next period. EmpoweredHouse issues the new license to start when the Enterprise
licenses that the installation holds end, so the installation has no gap. The new license comes in
the answer to a report, and EHOS uses it from its start. If the license allows no report, write
to EmpoweredHouse for a new license file.

By default, the chart of EHOS gives the installation the address of the license server of
EmpoweredHouse, `https://get-license.empowered.house`. If your company allows no connection to
EmpoweredHouse, set the chart value `governance.license.serverUrl` to an empty value. Then the
installation makes no call to the license server, and an administrator installs each license from
a file.

If an installation holds a license from a file, and the chart gives it the address, the
installation sends its report as that license says. To keep the address out of an installation that
you upgrade with `ehosctl upgrade`, read
[Keep an installation off the license server](INSTALLING.md#keep-an-installation-off-the-license-server).

## What does the contributor license agreement (CLA) grant?

Before EmpoweredHouse merges your first contribution to eh-os, you sign the
[CLA](../CLA.md). A check on your pull request asks you to sign it. A new version of the CLA asks
you to sign again.

The CLA gives EmpoweredHouse the right to distribute your contribution under ELv2, under any other
license and under commercial terms. You keep the copyright in your contribution. A version of EHOS
that EmpoweredHouse already released keeps the license that it was released under.

The CLA applies to eh-os. Contributions to `ehosctl`, the application template, the design system
and `ehos_contract` come under the Apache License 2.0.

## May I use the names EHOS and EmpoweredHouse?

The [trademark policy](../TRADEMARKS.md) says how. You may say that your product works with EHOS
or is built on EHOS. A name that suggests that your product or service is EmpoweredHouse's needs
permission.

## Next steps

- Read [the Elastic License 2.0](../LICENSE). It gives your rights to the code of eh-os.
- Read [the trademark policy](../TRADEMARKS.md) before you name a product or a copy.
- Read [the CLA](../CLA.md) before your first contribution.
- To ask about a case that this page does not answer, write to EmpoweredHouse through the contact
  on [empowered.house](https://empowered.house).

## Background

- [Why eh-os is under ELv2, and what counts as work around EHOS](adr/0211-eh-os-is-published-under-the-elastic-license-2-0-ehos-tools-and-ehos-contract-stay-apache-2-0-and-contributions-come-under-a-cla.md)
- [How an installation gets and checks its licenses](adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
- [Which key signs each license](adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
- [The messages between an installation and the license server](licensing-protocol.md)
