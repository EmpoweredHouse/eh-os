---
status: accepted
date: 2026-12-30
decision-makers: [Emil]
consulted: [D-212, D-247, D-254, D-257, D-266, "docs/licensing-protocol.md", "EmpoweredHouse/ehos_license#138"]
---

# D-269 · An Enterprise license turns on all Enterprise features by default, and the license server signs each new one into it at the next answer

## In short

A company buys Enterprise for a year. Two months later, EHOS adds an Enterprise feature. Today the
license names each feature that it turns on, so the new feature stays off until EmpoweredHouse
issues a new license. Under this decision, an Enterprise license is for all Enterprise features by
default. When EHOS adds a feature, the license server adds its name to the license at the next
report. The company gets the feature when it runs a release that has it. A license with chosen
features stays possible, as the exception. EmpoweredHouse cannot sell a new feature as an extra
during a period paid for all features.

## Context and problem statement

[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
makes `features` a list of names, compared one by one with the release's list in
[priv/licensing/features.json](../../priv/licensing/features.json); a name the release does not
know turns nothing on. A license turns on the features named when it was signed. The first
Enterprise feature, `required_second_factor`
([D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)),
showed the cost: licenses issued before it name no feature, so a company that paid for Enterprise
saw the feature refused as `enterprise_required`. To change the features of a license in force,
an issuer revokes it, the installation asks for Enterprise again, and the issuer issues a new one;
between those steps the company has no Enterprise license
([ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138)).

The user decided on 30 December 2026 that what a company buys as Enterprise is all of Enterprise:
a company must not lose, or have to ask again for, a feature that EHOS adds after its license was
issued. `ehos_license`'s
[deployment guide](https://github.com/EmpoweredHouse/ehos_license/blob/main/docs/deployment.md)
records that "All Enterprise features" was agreed on 18 December 2026, for example as
`features: ["*"]`, and not built.

[D-254](0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
already gives a way that needs no marker: the license server keeps an EE license that reports as
its claims and signs it again at each answer to a report, and an installation stores a license
signed again under the same `jti` with its new `features`
(`Ehos.Licensing.Store.put/4` replaces `features`). This record decides how a license says "all",
and how it reaches installations, released ones included. Decided under
[#3059](https://github.com/EmpoweredHouse/eh-os/issues/3059).

## Decision drivers

- A company that pays for Enterprise has every Enterprise feature of the release it runs, for the
  whole period, with no step of an issuer or the company when EHOS adds one.
- It works on every release that reads licenses, 0.51.0 included, with no new release first.
- A mistake never turns everything on: a license that forgot its features turns on none.
- What an installation stores and traces
  ([D-266](0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md))
  is what EmpoweredHouse signed, and names only features that exist.
- A list of chosen features stays possible, for a license that EmpoweredHouse limits on purpose.

## Considered options

1. The license server keeps "all" as the license's term and signs the current names of the list
   of features into it at each answer.
2. `"*"` in `features`, which every release reads as every feature it has, with the names of the
   features at issue written beside it for releases that do not read `"*"`.
3. A new claim, such as `all_features: true`, read as option 2 reads `"*"`.

## Decision outcome

Chosen option: **1, the license server signs the current names into an "all" license**, chosen by
the user on 30 December 2026, because it works on every release that reads licenses today, needs
no change to how an installation reads a license, and a license never names a feature that did not
exist while it held.

### The rules

1. **An EE license is for "All Enterprise features" or for chosen features.** The license server
   keeps which one with the license's claims. "All Enterprise features" is the default when an
   issuer issues, changes the terms of, or prepares a license; "Only chosen features" shows the
   entries of the list of features with their labels, and an issuer chooses it on purpose.
2. **The `features` of an "all" license are the names of every entry of the list of features**,
   retired entries included, in the license server's copy of
   [priv/licensing/features.json](../../priv/licensing/features.json), at the time it signs. A
   retired name turns nothing on, since no release has it, so writing it costs nothing. The
   protocol, the claims and an installation's checks do not change.
3. **The license server signs an "all" license that reports again at each answer with the names
   of its copy at that time.** When the copy gains an entry, the next answer to each installation
   carries its licenses with the new name, under the same `jti`, `iat`, `nbf` and `exp`. This
   amends D-254's "A license signed again keeps its claims": the `features` of an "all" license
   follow the list, and every other claim stays. Licenses bought ahead are signed the same way. A
   license that ended is not signed again (D-254), so it never gains a name.
4. **The license server's copy gains an entry no later than the release that has it.** D-212 lets
   a license name a feature before a release has it, so the copy may gain the entry when eh-os's
   `main` gains it.
5. **A company gets a feature when it runs a release that has it and holds a license that names
   it.** It needs no new license and no step of an issuer.
6. **Widening the features of a license in force is a change of its claims, not a revocation.**
   An issuer switches a license from chosen features to "All Enterprise features", or adds a
   feature, in one step: the next answer carries it under the same `jti`, with no gap. Narrowing
   stays a revocation and a new license (D-212). This settles
   [ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138) for a license
   issued online. A license signed offline, or one whose `exp` is further after its `iat` than a
   key marked online may sign (D-254), is widened by a new license instead.
7. **A closed-network license** (`report` `none`) is signed offline once, so it names the entries
   of the list when it is prepared, "all" or chosen. A feature that a later release adds reaches
   it with a new license that EmpoweredHouse prepares and a founder signs, as for any change of
   such a license (D-254).
8. **A person reads "All Enterprise features"** on the license server's pages and in its mails
   for an "all" license, not the list of names. An installation, which sees only names, shows each
   feature of its release with its label and its state, as its License page and
   `ehosctl license show` do now.
9. **An installation keeps a license signed again in step with its token, and only lets it
   grow.** The row it stores under a `jti` takes every claim of the token it keeps, so what the
   store reads and the database traces is what the node enforces. A token that the license
   server's answer brings under a stored `jti` with fewer features is refused, and the one held
   stays: it is the answer to a report sent before the one that brought the wider token, since two
   reports can overlap. A license file that an administrator installs is not checked so: the
   administrator chose it.
10. **The founders hear of a change of the list once**, when the license server's copy gains an
    entry, not once for each license that the next answers carry it in. D-254's mail "for each
    change to the claims of a license" stays for an issuer's change.

### What follows from the rules

- **A feature first released during the license** turns on when the installation runs the release
  that has it, if the last answer carried its name. Its end of cover, its warning 30 days before
  and its lapse are those of the other features of the license
  ([D-247](0247-an-enterprise-feature-that-is-off-shows-why-is-refused-as-enterprise-required-and-everyone-is-warned-30-days-before-it-turns-off.md)).
- **A feature that the license server's list gains after the license ended** is never named by
  it, so it reads `not_licensed`. A feature that the list gains before the end is named by the
  license only if the installation gets an answer after that and before the end. A release that
  brings the feature later then turns it on until the license ends.
- **A chain of an "all" license and one with chosen features** works as today, on the names
  signed: the cover of a feature that the later license leaves out ends at the "all" license's
  `exp`.
- **The second factor's cover** reads the names stored, as today, so its SQL does not change.
- **Licenses issued online before this record** move to "all" by rule 6, on an issuer's step.
- **The report** is unchanged. `features_in_use` stays the features in use that the license in
  force names.

### Consequences

- Good, because a company that bought Enterprise has every Enterprise feature of the release it
  runs, also one released after its license was issued, with no new license and no request.
- Good, because it works on every release that reads licenses, 0.51.0 included: `ehosctl`
  changes no code for it, and eh-os only keeps a license signed again in step with its token
  (rule 9).
- Good, because an installation stores, traces and audits only names that EmpoweredHouse signed,
  and only features that existed while the license held.
- Good, because widening a license in force is one step with no gap without Enterprise.
- Bad, because EmpoweredHouse cannot sell a feature that EHOS adds as an extra to a company whose
  license is for all features, until that license ends; the user accepted this on 30 December
  2026. Mitigation: a license with chosen features stays possible, for an offer that sells less.
- Bad, because a new feature reaches an installation only at its next answer: up to the
  license's `report` interval after the license server's copy gains it, 7 days for a license that
  an installation asked for, and at most 30. Mitigation: rule 4 lets the copy gain it before the release, so a company that
  upgrades finds the name in its license already.
- Bad, because a closed-network installation does not get a new feature with no step: it needs a
  new license signed offline (rule 7). No installation runs EHOS in production on a closed network
  today. A marker such as `"*"`, read by the release, would remove this step; a later record can
  add it if such installations come.
- Bad, because the license that an installation holds changes while its `jti` stays the same, so
  "the license" no longer means one fixed set of names. Mitigation: each change is an answer to a
  report that the installation records with its governance decision, and D-266 traces the stored
  `features` before and after.
- Bad, because the warning of D-247 is keyed by its list of features: if the list grows in the
  last 30 days of a license, a person who closed the banner sees it again, with the new feature,
  and the administrators get the mail of that threshold again. The user accepted this on 30 December
  2026: the list grows a few times a year, and the banner then names a feature that also ends.
- Bad, because a license for all features grows by one name with each feature, and never drops a
  retired one, while an installation refuses a license token over 16 000 bytes. About 400 names fit,
  which at a few features a year is decades away; the list of features would need a new form first.
- Bad, because a release before rule 9 keeps the old `exp` and `nbf` in the row of a license signed
  again, and takes a narrower token from a late answer. The first does no harm, since the license
  server keeps every claim but `features`. The second turns a new feature off again until the next
  answer, and only when two reports overlap while the list gains an entry.
- Bad, because the terms of the licenses on `get-license.empowered.house` say that a license
  "turns on the Enterprise features that it names", and that the offer names the features. "All
  Enterprise features" is a way to name them, but the user decides whether the text changes; this
  record changes no terms.

### Confirmation

- In eh-os, `test/ehos/licensing/report_test.exs`, "an answer that brings the EE license held
  signed again with a new name turns the feature on": the same `jti` and `iat`, the new name
  stored, the feature on; and "an answer that brings the EE license held with fewer names keeps
  the one held". In `test/ehos/licensing/store_test.exs`, "a license signed again with other
  claims replaces every claim its row keeps". The warnings and the lapse of a named feature are
  held by `test/ehos/licensing/queue_test.exs` as before.
- The protocol's example `29-report-license-gains-feature` carries an EE license signed again with
  one name more, which eh-os's and `ehos_license`'s tests both read.
- In `ehos_license`, the tests: an EE license is issued for "All Enterprise features" by default;
  the claims of an "all" license name every entry of the server's copy of the list, retired
  entries included; when the copy gains an entry, the next answer carries the license with it,
  under the same `jti`, `iat`, `nbf` and `exp`; an issuer widens a license in force in one step,
  and the answer after it carries no revocation; a license with chosen features names only those.

## Pros and cons of the options

### The license server signs the current names into an "all" license

- Good, because it uses what D-254 built: the server already signs each EE license that reports
  at each answer, and an installation already stores a license signed again.
- Good, because no release has to learn a new meaning, so no reader of `features` can forget it.
- Bad, because a closed network needs a new license for each new feature.
- Bad, because a new feature waits for the next answer.

### `"*"` in `features`, with the names beside it

- Good, because a closed network gets every feature of the release it runs with no new license.
- Bad, because every reader of a license's features in eh-os must expand `"*"`: the node, the
  readings of the License page, the term, the ends that the store writes and the second factor's
  SQL read licenses along at least five paths, as `License` structs and as stored rows.
- Bad, because an ended `"*"` license that the installation still stores would, after an upgrade,
  write and audit an end for a feature that it never turned on, and show that feature as `lapsed`.
- Bad, because the warning's list of features changes at every upgrade that adds a feature.
- Bad, because a release from before this record reads only the names beside `"*"`, so the server
  must write them anyway, as option 1 does.

### A new claim, such as `all_features: true`

- Good, because a typed flag cannot be mistaken for a name.
- Bad, because it has every cost of option 2, and adds a claim to the protocol.

## More information

Decided under [#3059](https://github.com/EmpoweredHouse/eh-os/issues/3059). The license server's
part is [ehos_license#138](https://github.com/EmpoweredHouse/ehos_license/issues/138) and phase 5 of
[enterprise-features-off.md](../plans/enterprise-features-off.md). The red team's report is
[a comment on #3059](https://github.com/EmpoweredHouse/eh-os/issues/3059#issuecomment-8234705421).

Revisit if a company runs EHOS in production on a closed network, or if EmpoweredHouse wants to
sell a feature apart from Enterprise.
