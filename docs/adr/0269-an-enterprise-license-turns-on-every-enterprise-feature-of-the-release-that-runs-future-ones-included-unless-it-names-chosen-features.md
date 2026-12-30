---
status: proposed
date: 2026-12-30
decision-makers: []
consulted: [D-212, D-247, D-254, D-257, D-265, D-266, "docs/licensing-protocol.md", "EmpoweredHouse/ehos_license#138"]
---

# D-269 · An Enterprise license turns on every Enterprise feature of the release that runs, future ones included, unless it names chosen features

## In short

A company buys Enterprise for a year. Two months later, a new release of EHOS adds an Enterprise
feature. Today the license names each feature that it turns on, so the new feature stays off until
EmpoweredHouse issues a new license. Under this decision, an Enterprise license turns on all
Enterprise features by default. This includes the features that EHOS adds while the license holds.
The company gets a new feature when it upgrades EHOS, with no new license. A license that names
chosen features stays possible, as the exception. Older releases still turn on the features that
existed at issue. EmpoweredHouse cannot sell a new feature as an extra during a period paid for all
features.

## Context and problem statement

[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
makes `features` a list of names, compared one by one with the release's list in
[priv/licensing/features.json](../../priv/licensing/features.json); a name the release does not
know turns nothing on. So a license turns on exactly the features that existed, or were announced,
when it was signed. The first Enterprise feature, `required_second_factor`
([D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)),
showed the cost: licenses issued before it name no feature, so a company that paid for Enterprise
saw the feature refused as `enterprise_required` until it got a new license. Each new feature would
repeat this for every company that holds a license, and on a closed network the new license is
signed offline by a founder.

Changing the features of a license in force is also not one step today. On the license server, an
issuer revokes the license, the installation asks for Enterprise again, and the issuer issues a new
one; between those steps the company has no Enterprise license
([ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138)).

The user decided on 30 December 2026 that what a company buys as Enterprise is all of Enterprise:
a company must not lose, or have to ask again for, a feature that EHOS adds after its license was
issued. `ehos_license`'s
[deployment guide](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/deployment.md)
records that "All Enterprise features" was agreed on 18 December 2026, for example as
`features: ["*"]`, and not built; no record of eh-os holds it. This record decides how a license
says "all", what an installation does with it, and how a release that predates this record reads
such a license. Decided under [#3059](https://github.com/EmpoweredHouse/eh-os/issues/3059).

## Decision drivers

- A company that pays for Enterprise has every Enterprise feature of the release it runs, for the
  whole period, with no step of EmpoweredHouse when a release adds one.
- A mistake never turns everything on: a license that forgot its features turns on none.
- A license issued under this record works on every release that reads licenses: a release from
  before it turns on at least the features that existed at issue.
- One place in eh-os decides which features a license turns on; every reader (the state of a
  feature, the end of its cover, the warnings, the lapse, the term, the second factor's cover) asks
  it, so none reads the marker as a name.
- What is stored and traced
  ([D-266](0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md))
  is what EmpoweredHouse signed.
- A list of chosen features stays possible, for a license that EmpoweredHouse limits on purpose.

## Considered options

1. `"*"` in `features`, with the names of the features that exist at issue written beside it.
2. A new claim, such as `all_features: true`, with the names written in `features`.
3. `"*"` alone in `features`.
4. No marker: the license server issues a new license to every holder when a release adds a
   feature.

## Decision outcome

Chosen option: **1, `"*"` in `features` with the names beside it**, because it keeps one claim
that says what a license turns on, every reader of a release from before this record takes `"*"`
as a name it does not know and so turns nothing extra on, and the names beside it keep the
features that existed at issue on in such a release.

### The rules

1. **`"*"` in the `features` of an EE license means every Enterprise feature of the release that
   runs.** "Every feature" is the entries of the release's list of features that are not retired.
   The license turns them on for its whole period, from its `nbf` to its `exp`, exactly as if it
   named each one. A name beside `"*"` adds nothing in a release that reads `"*"`.
2. **An empty list means no feature**, in an EE license as before. A CE license whose `features` is
   not empty is still refused, `"*"` included. `"*"` is never a name in the list of features (a
   name is lower snake case).
3. **A license that names chosen features, with no `"*"`, turns on only those**, as D-212 says.
   It is the exception: the license server offers "All Enterprise features" first, and an issuer
   chooses "Only chosen features" on purpose.
4. **The license server writes beside `"*"` the names of the features of its own list that are not
   retired**, at the commit of the protocol's examples, for every license it issues with `"*"`. It
   keeps doing so for as long as a release that does not read `"*"` is supported. It never issues
   `"*"` alone while such a release is supported.
5. **A company gets a feature that a later release adds when it runs that release.** A feature
   that the installation's release does not have is not on, whatever the license says; the license
   does not change.
6. **eh-os reads `"*"` in one place.** When a node loads the licenses, and wherever the store
   reads stored licenses (the ends of features it writes, the end of the second factor's cover),
   the features of a license with `"*"` are the names of the release's list that are not retired.
   Every other reader takes the license's features from there. The stored `licenses.features`,
   its traces and the audit keep the claims as signed, `"*"` included; no stored row is rewritten.
   The SQL of the second factor's cover counts a stored EE license that names
   `required_second_factor` or `"*"`.
7. **A person reads "All Enterprise features", never `*`**: the License page, EHOS's API's reading
   of a license (a field of its own beside the raw `features`), `ehosctl license show`, the
   warnings and the mails of the license server. Where a page lists features one by one, it lists
   the features of the release with their labels, as the License page does.

### What follows from the rules

- **A feature first released during the license** is on from the moment the installation runs the
  release that has it, until the license's end of cover. Its end of cover, its warning 30 days
  before and its lapse are those of the other features of the same license
  ([D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)).
- **A chain of a `"*"` license and one with a list** carries on the features both turn on. A
  `"*"` license followed by one with a list ends the cover of each feature the list leaves out at
  the `"*"` license's `exp`, and the warning names those features. A license with a list followed
  by a `"*"` license carries every feature of the list on. The Enterprise term
  (`Ehos.Licensing.EnterpriseTerm`) carries on only when the next license turns on every feature
  of the one in force, as now.
- **A feature first released after the last `"*"` license ended** is a feature no license turned
  on while the installation had it. Its state should be `not_licensed`, not `lapsed`. With rule 6
  alone, a release that knows the feature and still holds the ended `"*"` license (it is kept until
  a later write drops it) would expand it and show `lapsed` with that license's end date, and its
  warnings loop would write that end for the feature. See "Open question" below.
- **Licenses issued before this record** keep their list. A holder moves to "all" when the
  license server issues a license with `"*"` that takes over, which
  [ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138) makes one step with
  no gap: the old license is revoked and its successor issued in the same answer to a report.
- **A release from before this record** reads `"*"` as an unknown name: it turns on the names
  beside it, and its License page shows `*` among them. Its warnings and lapses count those names,
  so a feature added later is not on there, as it is not in that release.

### Consequences

- Good, because a company that bought Enterprise has every Enterprise feature of the release it
  runs, also one released after its license was issued, with no new license and no call to
  EmpoweredHouse; on a closed network no founder has to sign again.
- Good, because a mistake fails closed: an empty list turns on nothing, and only a deliberate
  `"*"` turns on everything.
- Good, because the stored licenses, their traces and the audit do not change: the change is in
  how a release reads what was signed, not in what is stored.
- Good, because a license with `"*"` works on every release that reads licenses, with the
  features that existed at issue.
- Bad, because EmpoweredHouse cannot sell a feature that a release adds as an extra to a company
  whose license has `"*"`, until that license ends; the user accepted this on 30 December 2026.
  Mitigation: a license that names chosen features stays possible, for an offer that sells less.
- Bad, because the meaning of a license now depends on the release that runs: the same license
  turns on more after an upgrade. Mitigation: the License page and `ehosctl license show` list the
  features of the release with their state, so an administrator sees what is on.
- Bad, because the names beside `"*"` are redundant in a release that reads `"*"`, and an issuer
  might read them as the license's whole content. Mitigation: every page of the license server
  says "All Enterprise features" for such a license and does not list the names.
- Bad, because the terms of the licenses on `get-license.empowered.house` say that a license
  "turns on the Enterprise features that it names", and that the offer names the features. "All
  Enterprise features" is a way to name them, but the user decides whether the text changes; this
  record changes no terms.
- Neutral: the report's `features_in_use` stays the features in use that the license in force
  turns on, as names of the release; with `"*"`, every feature in use. The license server's flag
  `feature_not_licensed` treats `"*"` as covering every name.

### Confirmation

- In eh-os, `test/ehos/licensing/queue_test.exs`: a license with `["*"]` turns on each feature of
  the release and gives it the license's end of cover, its warning and its lapse; a chain of a
  `"*"` license and a license with a list ends the cover of a feature the list leaves out; a
  license with `[]` turns nothing on.
- In eh-os, the store's tests: the ends of features written for an ended `"*"` license name the
  features of the release, and the second factor's cover counts a stored license with `["*"]`.
- In eh-os, `test/ehos/licensing/license_test.exs`: a CE license with `["*"]` is refused.
- In eh-os, the License page's and the API's tests: a license with `"*"` reads "All Enterprise
  features".
- The protocol's examples gain a signed EE license with `["*", "required_second_factor"]`, which
  eh-os's and `ehos_license`'s tests both read.
- In ehos-tools, `ehosctl license show`'s test prints "All Enterprise features" for it.
- In `ehos_license`, the tests: an EE license is issued with `"*"` and the names of
  `features.json` beside it by default, never `"*"` alone, and the features an issuer can choose
  are exactly those entries.

## Pros and cons of the options

### `"*"` in `features`, with the names beside it

- Good, because one claim says what a license turns on, and the agreement of 18 December 2026
  already named this form.
- Good, because a release from before this record treats `"*"` as an unknown name (D-212), so it
  turns on nothing extra and refuses nothing.
- Bad, because a string in a list has a meaning no other entry has, and every reader must ask the
  one place that expands it; a reader that forgets reads it as an unknown name and turns the
  feature off, which fails closed.

### A new claim, such as `all_features: true`

- Good, because a typed flag cannot be mistaken for a name.
- Bad, because it adds a claim to the protocol, and `features` alone would no longer say what a
  license turns on: a license with the flag and an empty list means "all" in a new release and
  "none" in an old one, so the server must write the names anyway, as in option 1.
- Bad, because the agreement of 18 December 2026 and `ehos_license`'s guide name `"*"`.

### `"*"` alone in `features`

- Good, because there is nothing redundant to read wrongly.
- Bad, because every release from before this record would turn on no feature with such a
  license, and released versions (0.51.0 has `required_second_factor`) cannot read it.

### A new license to every holder when a release adds a feature

- Good, because the protocol does not change.
- Bad, because the license server would have to issue a license to every installation at each
  release that adds a feature; a closed network gets it only when a founder signs it offline, so
  the feature stays off there for weeks.
- Bad, because an installation that has not upgraded gets a license naming a feature it does not
  have, and one that upgraded before the new license arrives sees the feature refused.

## Open question

How a feature first released after the last `"*"` license ended reads. Either accept that it shows
`lapsed` with that license's end date when the installation still holds the ended license; or the
installation records when its release first knew each feature, and a `"*"` license turns a feature
on only from that moment. To be settled with the user before the record is accepted.

## More information

Decided under [#3059](https://github.com/EmpoweredHouse/eh-os/issues/3059). The license server's
part is [ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138) and phase 5 of
[enterprise-features-off.md](../plans/enterprise-features-off.md).

Revisit if EmpoweredHouse wants to sell a feature apart from Enterprise: that is a new edition or a
named exception, not a change of what `"*"` means.
