---
status: accepted
date: 2026-12-17
decision-makers: [Emil]
consulted: [D-20, D-140, D-211, D-212, D-236, "docs/refusals.md", "docs/DESIGN.md"]
---

# D-247 · An Enterprise feature that is off shows why, is refused as `enterprise_required`, and everyone is warned 30 days before it turns off

*Amended on 28 December 2026 ([#2961](https://github.com/EmpoweredHouse/eh-os/issues/2961), the
user's decision for
[D-257](0257-a-person-adds-a-second-factor-of-their-own-in-every-edition-and-an-enterprise-license-lets-an-administrator-require-one.md)):*
the end of a feature defined here, the `exp` of the last EE license that named it or the moment the
installation stored its revocation, with a gap before a license bought ahead no end, is also the
moment from which `required_second_factor` covers only the people whose accounts existed then. That
feature knows the end ahead, from the licenses stored, so it does not wait for the row the warnings
loop writes. For it, "What it set up still holds" in the `lapsed` sentence means the people it
covered at the end.

## In short

EHOS can turn on paid features from a license, but nothing yet tells a person that a feature is
paid. Nothing warns the company before its paid license ends. Under this decision, a paid feature
that is off stays on the page, with a sentence that says why. An administrator of EHOS also gets a
link to the License page. EHOS refuses an action that the license does not allow with one reason,
the same in the console, in `ehosctl` and in the API. From 30 days before a paid license ends, every
person in the console sees a banner. Administrators of EHOS also get mail. Each new feature gets
these parts with no design of its own.

## Context and problem statement

[D-212](0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
makes an Enterprise feature code that answers that it is off until a license names it, and says what
a feature keeps when its EE license lapses. The [licensing plan](../plans/licensing.md) built the
license, the License page and `ehosctl license`, and left the first EE feature out of scope. So
today `Ehos.Licensing.enabled?/1` has no caller, `Ehos.Licensing.ReleaseImpl.features/0` answers
`[]`, and there is no common way for the console, EHOS's API or `ehosctl` to say "this needs
Enterprise". D-212 also names "a banner" among the console's parts and says that "the console says
that the EE license has lapsed", but not when, to whom, or in which words. The License page's own
sentence for a lapse says that the features "are off" (`EhosWeb.LicenseLive`), which D-212's rule
for a lapse contradicts.

If each feature's record answered these questions for itself, the first feature would set the
pattern by accident, and the second would differ. A person would meet a hidden control on one page
and a disabled one on another, and a script would read a different refusal from each route. The
license server goes live with the licensing plan's phase 6, and the first EE license can be issued
after it, so the pattern has to exist before the first feature does.

This record settles, with the user on 17 December 2026: how a gated feature shows when it is off;
the refusal of the API and `ehosctl`; how a feature declares its name; the warnings before an EE
license ends and what a person sees on the day it lapses; and what `ehosctl` prints. The red team
that followed changed how several of them are built; "More information" links its report.

## Decision drivers

- A person who meets a feature that is off learns what it is, why it is off, and who can change it,
  in the words of [refusals.md](../refusals.md): what occurred, why, what to do now.
- A lapse never surprises the company: the people who can renew hear of it in time, also on an
  installation that never calls the license server, and the people who use a feature know before it
  stops widening access (D-212's rule for a lapse).
- One refusal for every surface: one code and one meaning, and a script decides from the code and
  the exit code alone.
- A new feature adds one entry and one call, and gets the off state, the refusal, the warning and
  `ehosctl`'s output with no design of its own.
- What the license key protects has an exact edge (D-211): a change that works around it is
  plainly a change to the license check, never a setting or a flag, and a reviewer sees it in the
  diff. The code does not try to make that change hard to make (D-212).
- The check stays offline, as D-212 requires of `enabled?/1`, and the API's header, which any
  answer to a person can carry, reads no database; the banner reads at most what a page reads when
  it mounts.

## Considered options

Each question had its own options. The chosen one is first in each list.

1. Where a gated feature shows when it is off:
   1. shown, its action disabled, with one sentence that says why, and a link to the License page
      for a person who holds `ehos.license.manage`;
   2. shown and disabled, with the reason and no link;
   3. hidden.
2. How the API and `ehosctl` refuse an action of a feature that is off:
   1. one code, `enterprise_required`, of the kind Conflict, which names the feature, for every
      state of the installation;
   2. one code of the kind Refused;
   3. two codes, `enterprise_required` and `enterprise_lapsed`.
3. How the off state is drawn, and how a feature declares its name:
   1. the console's own `<.notice>`, and one list of features, each a name, a label and its
      record, from which the release takes its names;
   2. a new component in the design system `ehos_design`, with the same list;
   3. a module for each feature, which the release lists;
   4. the names alone, with the labels kept by the console and `ehosctl`.
4. Warnings before an EE license ends:
   1. the License page always; a banner for every person in the console from 30 days before, which
      a person can close until the last 7 days; mail to whoever holds `ehos.license.manage` at 30, 7
      and 1 days and on the day it lapses;
   2. the same banner for administrators only, and mail;
   3. the License page and a banner, and no mail;
   4. a banner that no one can close, from 30 days before to 30 days after.
5. What `ehosctl` prints of the warning outside `ehosctl license show`:
   1. one line on standard error, at most once a day on a machine, and only to a terminal;
   2. nothing;
   3. one line on standard error with each command.

## Decision outcome

Chosen: option 1 of each question, as below.

### The list of features

One file lists every Enterprise feature ever released: `priv/licensing/features.json`, beside the
release's keys in `priv/licensing/keys.json`, so the image is built with it. Each entry is `name`,
`label`, `record` and `retired`. `name` is the string a license's `features` holds, in lower snake
case, never reused or renamed (D-212). `label` is what a person reads, such as "Sign-in through the
company's identity provider". `record` is the decision record that draws the feature's line.
`retired` is true once no release carries the feature's code. A feature's record adds its entry; an
entry is never removed, and only `retired` ever changes. The file belongs to the protocol, and the
building step names it in `docs/licensing-protocol.md`: `ehos_license` reads it from eh-os at the
same commit as the protocol's examples, which stay generated exchanges, so staff choose a feature
for an EE license from the same names and labels, and the CI of both repositories fails when they
differ.

`Ehos.Licensing.Features` reads the file when it compiles (`@external_resource`) and defines a
function for each entry that is not retired, such as `Features.idp_sign_in/0`, which answers an
`Ehos.Licensing.Feature`, an opaque struct of `name`, `label` and `record`. `Ehos.Licensing` does
not export `Feature`, so a struct literal written by hand outside it fails Boundary's check, which
`--warnings-as-errors` makes a failure. A struct built with `struct/2` passes Boundary, so the Credo
check under "One way to check a feature" refuses that too. `Ehos.Licensing.enabled?/1`, `require/1`
and `<.enterprise_off>` take that struct, never a string. A misspelt feature is a call to a function
that does not exist, which the compiler reports and `mix precommit` refuses
(`--warnings-as-errors`): it never reaches a running installation, and no check raises at run time.
A test builds an example feature with a helper in a module of `test/support` that declares
`use Boundary, check: [out: false]`; `Ehos.LicensingFixtures`, which calls `Keys` today, takes
that setting too. The test stubs `ReleaseMock` with it, so every part below is built and tested before
the first real feature exists. `Ehos.Licensing.Release.features/0` answers the structs instead of
names, `ReleaseImpl` answers the file's, and `Ehos.Licensing.Node` takes its names from them. A name
in a license that the release does not know still turns nothing on, as D-212 says.

### What each node knows of Enterprise

The banner, the API's header and `require/1` need more than whether a feature is on: when the EE
license in force ends, which of its features no license held keeps on after that, when a license
bought ahead starts, and when each feature last stopped. Each node keeps this in memory with the
licenses (`Ehos.Licensing.Node`), computed by `Ehos.Licensing.Queue` from the licenses held and one
stored row for each feature name: when an EE license in force that named it last ended. The end is
the license's `exp`, or the moment the installation learned that the license was revoked, if that
came first. The transaction that stores a revocation, or drops a license, writes the rows of the
licenses it ends. The warnings loop below writes the rows of a license that ends by time: on each
tick, under its lock, it records the features of each EE license stored whose `exp` has passed and
whose end is not recorded yet, with no license server needed. It reads the stored licenses, not only
those a node holds, and a license is deleted only in a transaction that writes its rows first, so a
loop that no node ran for days still records every end it missed. Each write raises the stored
version, so every node reloads. The rows replace `ee_exp`, which today is the latest `exp` of any EE
license ever stored, a license bought ahead or revoked included, so it cannot say that a revoked
license ended or that a gap has started. There is at most one row for each name in the list of
features. A node loads the rows with the licenses, and again when the stored version rises.

From it, a feature that is off is in one of three states, which the refusal and `<.enterprise_off>`
both use:

- `not_licensed`: no EE license the installation holds names the feature, and it has no row of an
  end and no held license that named it and ended;
- `starts_later`: an EE license held names the feature and starts later, as after a gap between
  two licenses;
- `lapsed`: no license held turns the feature on now or names it and starts later, and it has a row
  of an end, or an EE license held named it and its `exp` has passed. A held license that starts
  later wins: the gap before it is `starts_later`, as D-212 says. Until the loop writes the row, the
  end is that `exp`, so the state does not change when the row is written.

### The check

A feature asks `Ehos.Licensing.require(feature)` where it widens access or adds something: `:ok`,
or `{:error, {:enterprise_required, %{feature: name, state: state, date: date}}, entry}`, whose
`entry` details hold the feature and the state, so the audit row keeps them, and whose value
carries to the caller everything its sentence needs, read once (`Ehos.Audit.decide/5` keeps the
code of a `{code, value}` reason and the details of an entry). The call reads the node's memory,
as `enabled?/1` does: when memory says off, the node's process reads the stored version at most
once every 5 seconds, and the caller waits at most 2 seconds for it, then answers from memory.
Memory that says on counts for at most an hour after the node last read the stored version: past
that, `require/1` reads it before it answers `:ok`, and if the read fails the decision fails with
it, as the action, which writes to the same database, would.
Inside `Audit.decide`, it comes after the capability is checked, so a person who may not do the
action is refused as `missing_capability` first. The decision runs with `bounded: true` (D-169),
since a caller who holds the capability can repeat the refusal at will. What narrows or protects
never asks: D-212 keeps it allowed whatever the license says.

### One way to check a feature

D-211 makes the license check one module, `Ehos.Licensing`, and
[docs/licensing.md](../licensing.md) adds "each place where EHOS asks `Ehos.Licensing` whether an
Enterprise feature is on". Source code can always be changed, so this record does not hide or
obscure the check: whoever builds their own image can remove it, and ELv2 and the agreement,
not the code, forbid that (D-212). What the code does is make the edge exact, so that removing a
check is a visible change to the license check and nothing else turns a feature on:

1. **One door.** A feature asks only through `Ehos.Licensing.require/1` or `enabled?/1`, with a
   struct from `Ehos.Licensing.Features`, written as the direct call `require(Features.x())`; a
   Credo check refuses any other argument, such as a variable, any `feature` of
   `<.enterprise_off>` that is not such a call, and building an `Ehos.Licensing.Feature` outside
   `Ehos.Licensing`. `Ehos.Licensing` exports
   `Features`, the types of its readings and what its console and API call today, and no longer
   exports `Feature`, `Keys`, `Node`, `Caller`, `Queue`, `Store` or `Release`, so code outside it
   that names them does not compile (Boundary). Today it exports all but `Feature`, which does not
   exist yet. Outside it, only `Ehos.Application` names them: it starts `Keys`, `Node` and
   `Caller` (`lib/ehos/application.ex`), and will start them through child specifications that
   `Ehos.Licensing` gives, which pass none of their start options, such as the path of the keys
   or a set of features.
2. **One input.** Only a signed license that the release's keys verify turns a feature on. No
   setting of the application, environment variable, value of the chart or test flag does. The one
   setting that chooses which keys and features the check trusts,
   `config :ehos, Ehos.Licensing.Release, impl: …`, which tests point at `ReleaseMock` and its test
   keys, is checked when the release is built: a build with `MIX_ENV=prod` fails unless it is
   `Ehos.Licensing.ReleaseImpl`. The other settings of the licensing, such as the address of the
   license server, cannot turn a feature on, since every license still needs the release's keys.
3. **Every place listed.** A compiler tracer records each call to a `Features.<name>/0` function,
   remote or imported, by its module and function, not its line, so an edit elsewhere in the file
   does not change it. The task compiles the whole project with `--force` while it records, so the
   list is never partial.
   A Mix task writes that list, each place with its feature, into a generated region of
   [docs/licensing.md](../licensing.md), the page that names the license check, and with `--check`
   CI fails while the list differs from the code. Removing a check, or moving it to another
   function, changes that page in the same diff. Moving it within one function, for example after
   the action it guards, does not; the review of that diff sees it, as it sees any other change to
   the check. Each entry of `features.json` that is not retired has at least one place, or the
   task fails. The building step adds `features.json` and this check to the parts of the license
   check that the page lists.

### The off state in the console

`<.enterprise_off feature={Features.x()}>` (`EhosWeb.LicenseComponents`) draws the console's own
`<.notice>`, with a lock icon and an `id`, under the head of the card, where `docs/DESIGN.md` puts a
notice that holds for the whole card. A control that the license stops has `aria-disabled="true"`,
not `disabled`, so it keeps the focus of the keyboard, and it names the notice through
`aria-describedby`, so a screen reader reads the reason with it. The console's stylesheet draws a
control with `aria-disabled="true"` as disabled. A stopped control is a button, never a link: its
click, or Enter in its form, reaches the LiveView, which refuses through `require/1` and changes
nothing. A page that only a widening action leads to, such as the form of a new identity provider,
refuses in its `mount` too, so an address typed by hand changes nothing either. A control with
`disabled` alone, or a tooltip, is not enough: neither is read from the keyboard or by a screen
reader with its reason.

The notice is one for each card, and it stops only the controls that widen or add. After a lapse,
the same card keeps the controls that narrow or protect, such as removing the feature's
configuration or rotating its certificate, as D-212 requires; a feature's author never disables a
whole card. No component is added to `ehos_design`; the notice moves there
with the console's other components, when they move.

It reads the feature's label, its state and whether the reader holds `ehos.license.manage`
(`Ehos.Licensing.manages?/1`, read once when the view mounts), and writes:

| State | Sentence | Then, for a person who holds `ehos.license.manage` | Then, for anyone else |
| --- | --- | --- | --- |
| `not_licensed` | `<Label>` is an Enterprise feature, and the license in force does not turn it on. | Install an Enterprise license that names it on the License page, or with `ehosctl license install <file>`. | Ask an administrator of EHOS for an Enterprise license that names it. |
| `starts_later` | `<Label>` is an Enterprise feature, and the Enterprise license that turns it on starts on `<date>`. | — | — |
| `lapsed` | The Enterprise license ended on `<date>`, so `<label>` adds nothing new. What it set up still holds. | Install a new Enterprise license on the License page, or with `ehosctl license install <file>`. | Ask an administrator of EHOS for a new Enterprise license. |

"License page" is a link to `/installation/license`. A feature that is off stays on its page, never
hidden: after a lapse its configuration must stay visible to be secured or removed (D-212), and a
person who never sees a feature cannot ask for it. The console shows no price and no offer. The
License page's sentence for a lapse changes to the `lapsed` row's first sentence, one for each end
date, each with the features that stopped then. The lapse banner does the same. Each feature's
own date is the one its refusal and off state give.

### The refusal

`docs/refusals.md` gets `enterprise_required`, of the kind **Conflict**: the request is valid, and
the installation's license stops it. The license is the installation's state, not the caller's
authority, so it is not Refused. The API answers 409 with
`{"error": "enterprise_required", "feature": "<name>", "state": "<state>", "message": "<sentence>"}`.
`ehosctl` prints the message on standard error and exits with 1, and `--json` prints the body. One
code covers every state: a script that must tell them apart reads `state`.

The message is the console's sentence for the state and the caller, word for word, as
`refusals.md` requires of every reason: its next step names both the License page and
`ehosctl license install <file>`, so it serves a person in the console and one in a terminal.
`refusals.md` holds these sentences, and a test holds them to `EhosWeb.LicenseComponents` and the
controller's body. The body goes to any caller that holds the capability, a pipeline's credential
included; the feature it names, and the date in its message, are what the banner shows to every
person.

### The warnings before an EE license ends

Each Enterprise feature that is on now has an end of cover: the `exp` of the last license in an
unbroken chain of held EE licenses that name it, each starting no later than the `exp` of the one
before, a license bought ahead included. A warning holds from 30 days before a feature's end of
cover, and names the features whose end of cover is that date. A license that extends the chain
moves the end for the features it names: their warning ends if the new end is more than 30 days
away, and otherwise continues with the new date. The banner, the mail and the header all use that
end. An installation that never held EE sees no warning.

- **The License page** always shows the end of the EE license in force, with the number of days
  left, and the warning as a notice while it holds.
- **A banner** in the console's layout, for every person in the console, from 30 days before the
  end, with the data from an `on_mount` hook of the `live_session` that requires a person signed in
  to the console, not the account pages of a person who may not open it. The hook reads, once when
  the view mounts, whether the person holds `ehos.license.manage` and the threshold they last closed.
  It says, for
  example, "The Enterprise license of this installation ends on 31 March 2027. Then sign-in through
  the company's identity provider adds nothing new." A person who holds `ehos.license.manage` reads
  "Install a new Enterprise license on the License page, or with `ehosctl license install <file>`"
  after it, with the link; anyone else reads
  "An administrator of EHOS renews it".
  - A person can close it. It shows again at the next threshold: 7 days, 1 day, the day of the
    lapse. In the last 7 days and on the day of the lapse it cannot be closed. EHOS keeps one row
    for each person: the warning they last closed, as its end date, its threshold and the features
    it named. A warning with other features is a new warning, which shows again. The server takes
    both from its own reading, never from the event, and refuses to close a banner that cannot be
    closed.
  - After the lapse, it says the `lapsed` row's first sentence for 30 days, and a person can close
    it. After that, the License page and each feature's off state say it.
- **Mail** to each enabled person who holds `ehos.license.manage` at the platform, through
  `Ehos.Mailer`, at 30, 7 and 1 days before the end and on the day of the lapse: the date, the
  features, and the address of the License page. A warnings loop of its own on each node, which
  ticks each minute, sends it, whether or not the chart names a license server, so an installation
  with no internet access, or with an EE license that allows no report, is warned too. Under a
  database lock of its own, it claims each recipient's message for that end date, threshold and set
  of features with the time of the claim, and sends after the commit; a sent message is marked sent.
  A claim not marked sent within 10 minutes, after a failed delivery or a node that stopped, is
  claimed again on a later tick. Each recipient's message is tried at most 6 times for a threshold,
  each failure is logged, and after the sixth EHOS logs that it gave up; the next threshold starts
  again. A threshold missed while no node ran, or passed already when the license was installed, is
  sent once, as the latest threshold due. An installation that sends no mail sends none, and the
  banner still shows.
- **EHOS's API** adds `ehos-enterprise-ends: <date>` to each answer to a person's credential while
  the warning holds, in the 30 days before the end, and `ehos-enterprise-ended: <date>` for the 30
  days after a lapse, from the node's memory alone: what a person closed in the console does not
  count. A pipeline's, a workload's or an agent's credential gets neither.

Every date is a UTC date, as the License page shows its times. A day counts from the `exp`, in
whole days of 24 hours.

On the day of the lapse, the features keep what narrows and protects and refuse what widens, as
D-212 says; each action that widens shows its off state and is refused as `enterprise_required`
with the state `lapsed`. No application stops.

### What `ehosctl` prints

- `ehosctl license show` lists each feature the release knows, with its label and whether it is
  on, the end of the EE license in force with the days left, and the warning or the lapse in the
  banner's words.
- A command of a feature that is off prints the refusal above.
- Any other command prints the warning, from the API's header, as one line on standard error that
  says the date and names `ehosctl license show` for the features, since the header carries only
  the date, at
  most once a day for each installation on a machine, and only while standard error is a terminal,
  so a pipeline's log never holds it and standard output and `--json` stay as a script reads them.
  Where `ehosctl` keeps when it last printed it is ehos-tools' own decision; it does not rewrite
  the file that holds the sign-in.
- `GET /api/v1/license` keeps `known_features` as a list of names, which released versions of
  `ehosctl` read, and adds `features`, each with its name, its label and whether it is on.

### Consequences

- Good, because the first feature, and every one after it, adds an entry, a `require/1` call and
  `<.enterprise_off>`, and gets the off state, the refusal, the warning, the mail and `ehosctl`'s
  output that every other feature has.
- Good, because a lapse is announced to the people who renew, by mail even when they do not open
  the console and when the installation never calls the license server, and to the people who use a
  feature, who can ask for it in time.
- Good, because one code serves every surface, a script reads the state from the body, and the
  audit record keeps the feature and the state of each refusal.
- Good, because the edge of the license check that ELv2 protects is one module, one input and a
  generated list of places: a change that works around it shows in the diff of
  `docs/licensing.md`, and a build that trusts the test keys does not build.
- Bad, because the check is no harder to remove than any other code: whoever builds their own image
  can remove it. Accepted: D-211 and D-212 leave deliberate circumvention to the license and the
  agreement, and hiding the check would cost readers and contributors more than it stops.
- Good, because a misspelt feature name does not compile, instead of keeping a feature off with no
  sign or raising on a running installation.
- Good, because the license server and the installation read the same list of features, so a
  license cannot name a feature with a misspelt name that no release knows.
- Bad, because the banner, the off state and the API's header tell every person in the console when
  the license ends and which features turn off, which until now only an administrator could read on
  the License page. Accepted: the date and the features are not secret inside the company, and the
  people who use a feature need them. The header goes to people only, and `ehosctl` prints the line
  only to a terminal, so neither reaches a pipeline's log; a refusal's body, which a pipeline that
  holds the capability can receive, names the feature and, in its message, the date.
- Bad, because the banner is noise for a company that chose to stop paying for EE. Mitigation: a
  person closes it until the last 7 days, it stops 30 days after the lapse, and it shows only while
  a feature that is on will turn off.
- Bad, because after a license is installed on one node, another node can show the banner and send
  the header for up to an hour, until it reads the stored version again
  (`Ehos.Licensing.Node` checks it each hour). Accepted: the License page and the refusal are right
  at once on the node that installed it, and a banner an hour late harms no one.
- Bad, because after a revocation is stored, another node whose memory says a feature is on still
  allows an action that widens access for up to an hour, until it reads the stored version again:
  `require/1` reads it when memory says off, or when memory that says on is older than an hour, so a
  node whose reload keeps failing does not stretch the hour. Accepted by the user on 17 December
  2026: a revocation is rare, the node that stores it refuses at once, and D-212 leaves deliberate
  use past a license to the license and the agreement, not the code. Reading the version at most
  once every 5 seconds also when memory says on would close it, at the cost of that read.
- Bad, because the record adds state: when each feature last stopped, the messages of mail sent,
  and the threshold each person closed. Accepted: one row for each feature name, one for each
  recipient and threshold of an end date, and one for each person.
- Bad, because a refused `require/1` inside `Audit.decide` can hold a database connection for up to
  2 seconds while the node reads the stored version. Accepted: the read happens at most once every
  5 seconds on a node, and `bounded: true` limits what a caller who repeats the refusal costs the
  audit record.
- Bad, because a mail can be sent twice when a node stops after the relay took it and before it is
  marked sent. Accepted: a second warning harms no one, and a lost one is what the claim prevents.
- Bad, because a disabled control with a notice takes space on a page for a feature the company
  does not use. Accepted: it is one notice for each card, and it is how a person learns the
  feature exists.
- Neutral: `Release.features/0` changes from names to structs; `Node`, the License page,
  `GET /api/v1/license` and `ehosctl license show` read them. The building step changes the threat
  model's row that says a license turns nothing on. What `ehosctl` prints is EHOS's, as
  every surface of a refusal is; how `ehosctl` keeps its own state is ehos-tools'. The parts are
  built in a step of their own, or with the first feature, in eh-os and `ehosctl`, and the step adds
  the routes' rows to [ehosctl.md](../ehosctl.md) as `AGENTS.md` asks.

### Confirmation

Tests and checks to write with the code (none exists yet). A test that needs a feature uses an
example feature stubbed on `Ehos.Licensing.ReleaseMock`:

- In eh-os, `test/ehos/licensing/features_test.exs`: each name in `features.json` is unique and in
  lower snake case, has a label and a record; each entry that is not retired has its function in
  `Ehos.Licensing.Features`, and a retired one has none. A
  Mix check that CI runs on every pull request compares `features.json` with the one on `main`:
  entries may only be added, and only `retired` may change, from false to true.
- In eh-os, the Boundary check that `mix compile` runs: a module outside `Ehos.Licensing` that calls
  `Ehos.Licensing.Feature`, `Keys`, `Node`, `Caller`, `Queue`, `Store` or `Release` does not
  compile.
- In eh-os, a check of the release build: `MIX_ENV=prod mix compile` fails when
  `Ehos.Licensing.Release`'s `impl` is not `Ehos.Licensing.ReleaseImpl`; and a test fails when a
  name of `features.json` appears in `config/` or in the chart's values; the image built from the
  Dockerfile holds `priv/licensing/features.json`.
- In eh-os, the Credo check: `require/1` or `enabled?/1` with an argument other than a direct
  `Features.<name>()` call fails it.
- In eh-os, the generating task with `--check`, in CI: it fails when the list of places in
  `docs/licensing.md` differs from what the tracer records, and when a feature that is not retired
  has no place.
- In `ehos_license`, at the same commit of the examples: the features that staff can choose for an
  EE license are exactly the names of `features.json`, with its labels.
- In eh-os, `test/ehos/licensing/queue_test.exs`: the warning holds for an EE license with no
  successor, with a gap before the next, and with a next license that names fewer features, and
  names the features that turn off; it does not hold when a license that takes over at once names
  the same features, nor for an installation that never held EE; the state is `starts_later` in a
  gap, and `lapsed` after a revocation and after the last `exp`, with that date.
- In eh-os, `test/ehos/licensing_test.exs`: `require/1` answers `:ok` with EE naming the feature,
  and `enterprise_required` with each state and its date otherwise; a telemetry handler on the
  repository's queries counts no query in the caller's process while `require/1` and the header's
  reading run, and the node's process reads the stored version at most once every 5 seconds.
- In eh-os, a test of an API route that requires the example feature: a caller without the
  capability gets `missing_capability`; one with it gets 409 with `error`, `feature`, `state` and the
  sentence for that caller; the audit row holds the feature and the state; a repeated refusal is
  bounded; the headers appear for a person's credential exactly in their windows, and never for a
  pipeline's, a workload's or an agent's.
- In eh-os, `test/ehos_web/components/license_components_test.exs`: `<.enterprise_off>` writes the
  sentence of each state, the link only for a person who holds `ehos.license.manage`, and a stopped
  control has `aria-disabled="true"`, no `disabled`, and names the notice through
  `aria-describedby`; its click, and Enter in its form, are refused and change nothing; the
  `mount` of a page that only a widening action leads to refuses; after a lapse, a control that
  narrows or protects stays enabled on the same card; the sentences equal those in
  `docs/refusals.md` and in the API's body.
- In eh-os, a LiveView test of the layout: no banner 31 days before the end; a banner for a person
  without `ehos.license.manage` from 30 days, with the link only for one who holds it; closed, it
  shows again at 7 days and cannot be closed then, also by a crafted event; the lapse banner for 30
  days after; none once a license turns the features on again; none on a person's account pages;
  the License page's lapse sentence.
- In eh-os, a test of the mail loop: mail goes at 30, 7 and 1 days and on the day of the lapse, with
  no license server named; once each when two nodes run the loop; again after a failed delivery;
  once, as the latest due, after a gap in the loop; only to enabled people who hold
  `ehos.license.manage`; one claim not marked sent is claimed again after 10 minutes, and given up
  after 6 tries; each feature's row of an end is written when its license ends by time and when it
  is revoked, with the moment it stopped; and no mail at all when the installation sends no mail.
- In ehos-tools, `ehosctl`'s tests: `license show` prints the features, the end and the warning;
  a refusal prints the sentence on standard error and exits with 1, and `--json` prints the body;
  the header's line goes to standard error at most once a day for each installation, only to a
  terminal, and never to standard output; a body without `features` is still read.

## Pros and cons of the options

### 1. Where a gated feature shows when it is off

- Shown with the reason and a link: good, because the person learns what, why and who, and the
  administrator reaches the License page in one step; good, because a lapsed feature's
  configuration stays reachable, as D-212 needs; bad, because it takes space on a page.
- Shown with the reason, no link: good, because it is simpler; bad, because the administrator, the
  one person who can act, has to find the License page alone.
- Hidden: good, because a page shows only what works; bad, because after a lapse the configuration
  must stay visible anyway, so a feature would be hidden before and shown after, and a company
  never learns from the console what it could buy.

### 2. The refusal

- One code, Conflict: good, because the license is a state of the installation, which the kind
  Conflict means ("what is there now stops it"), and its exit code 1 says "look"; good, because a
  script reads `state` when it must tell a lapse apart.
- One code, Refused: good, because a script stops (exit code 3); bad, because Refused means the
  caller may not do it, and it would mix "you may not" with "this installation has no license".
- Two codes: good, because a script tells a lapse apart by the code; bad, because both have the
  same meaning for a caller, the same kind and the same next step.

### 3. How the off state is drawn, and how a feature declares its name

- `<.notice>` and one list of features: good, because the console has the component already, with
  an `id` for `aria-describedby`, and `docs/DESIGN.md` already places it; good, because one file
  lists every feature, with its label and its record, and the release, the license server, the
  console, the API and `ehosctl` read the same entry; good, because a misspelt feature does not
  compile.
- A new component in `ehos_design`: good, because an application built on EHOS could use it; bad,
  because it costs a pull request and a release of ehos-tools for what `<.notice>` draws, and no
  application needs it yet.
- A module for each feature: good, because a feature's code lives beside its name; bad, because it
  adds a file for each feature with the same behaviour, and the release still needs a list of the
  modules.
- Names alone: good, because nothing changes in `Release`; bad, because the labels live in two
  places, the console and `ehosctl`, and drift.

### 4. Warnings before an EE license ends

- A banner for everyone that a person can close, and mail: good, because the people who renew hear
  of it even when they do not open the console, and the people who use a feature know before it
  stops; good, because a person who cannot act closes it until the last week; bad, because it shows
  the date and the features to everyone, and EHOS keeps what each person closed.
- Administrators only, and mail: good, because only the people who can act see it; bad, because
  the people who use a feature learn of the lapse on the day it happens.
- No mail: good, because it adds no mail and no stored threshold; bad, because an administrator who
  does not open the console learns of it after the lapse.
- A banner no one can close, for 60 days: good, because no one misses it; bad, because it is noise
  for 60 days for people who cannot act.

### 5. What `ehosctl` prints outside `license show`

- A line on standard error, once a day, to a terminal only: good, because a person who works only
  in a terminal hears of it, and scripts, `--json` and a pipeline's log are unchanged; bad, because
  `ehosctl` keeps one more value on the machine.
- Nothing: good, because it is simplest; bad, because a person who never runs `license show` is
  never warned in a terminal.
- A line with each command: good, because it cannot be missed; bad, because it repeats on every
  command of a session.

## More information

No issue: decided with the user on 17 December 2026, in a session started from the licensing work,
as the first EE feature's prerequisite. The building step gets an issue under the Licensing
milestone when it starts. The red team's report is in the description of the pull request that
proposes this record.

Not decided here: whether the report also sends the digest of the image that runs, so that the
license server could flag an installation that runs a build EmpoweredHouse did not release. It
changes what an installation sends to EmpoweredHouse (D-212), so it needs a decision of its own:
[#2662](https://github.com/EmpoweredHouse/eh-os/issues/2662).

The 30 and 7 days follow common practice for subscriptions; the 30 days after a lapse match the
first of them. Revisit when the first feature is built, if the banner turns out to be noise for a
company that stopped EE on purpose, or if an installation with no mail needs another channel.
