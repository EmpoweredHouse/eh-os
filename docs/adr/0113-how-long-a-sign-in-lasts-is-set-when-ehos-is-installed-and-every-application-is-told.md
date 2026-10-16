---
status: accepted
date: 2026-10-14
decision-makers: [Emil]
consulted: [TaxVision pilot (ehos_taxvision, milestone M1)]
---

# D-113 · How long a sign-in to an application lasts is set when EHOS is installed, and every application is told

Amends [D-66](0066-pkce-stays-required-and-the-conformance-gate-runs-the-basic-modules-with-private-key-jwt.md),
whose two limits become the defaults of two values of the installation, and extends
[D-56](0056-what-a-workload-is-given-at-start.md)'s table of what a workload is given.

## Context and problem statement

D-66 set two limits for every sign-in to an application: an **absolute limit of 12 hours** from
the moment the person signed in at EHOS (`auth_time`), and an **idle limit of 1 hour** for a
refresh token. Both are constants in EHOS (`Ehos.SignIn.Client`, `@workload_limits`), applied at
the authorization endpoint, so a new code never extends a sign-in (`Ehos.SignIn`,
`past_limit?/3`), and at the token endpoint. The relying party in `eh_os_contract_auth` holds the
absolute one as a constant of its own (`EhOsContract.Auth.SignIn.Sessions`,
`@absolute_limit_seconds`) and deletes a session past it.

They fit an office worker at a desk. They do not fit the first pilot's other users: clients of an
accounting office who open the application from a phone a few times a month
([ehos_taxvision#4](https://github.com/EmpoweredHouse/ehos_taxvision/pull/4), milestone M5).
Each visit would ask for their password, and an hour away ends the session; a client asked for a
password every time answers by email instead, which is what the pilot exists to stop. The office
asked for about thirty days.

How long a sign-in lasts is a trade between the people using an installation and the risk of a
device someone else picks up. It is the installation administrator's to set, once, for the installation
([D-109](0109-the-person-who-runs-an-installation-is-its-installation-administrator-and-operator-names-only-ehos-s-role.md)); it is not
something an application needs from EHOS, so it does not belong in `ehos.yaml`
([D-51](0051-ehos-yaml-is-defined-by-ehos.md)), and nobody needs to change it while EHOS runs.

## Decision drivers

1. **The installation administrator decides**, for the installation, when it is installed.
2. **EHOS and the application agree**: a limit EHOS enforces is the limit the application's
   session keeps, or the shorter of the two silently wins.
3. **A sign-in never outlives the person's authority**: disabling a person or removing their last
   role ends it at the next renewal, however long it may last.
4. **Nothing changes for an installation that sets nothing.**

## Considered options

1. **Two values of the installation, set when EHOS is installed, given to every workload.**
2. **`ehos.yaml` declares the limits per application, within a ceiling the installation sets.**
3. **A platform administrator sets the limits per application and environment**, kept in EHOS's
   database, changed from the console and `ehosctl`, recorded.
4. **Keep D-66's limits**, and leave long sessions to the applications' own cookies.

## Decision outcome

Chosen option: **"Two values of the installation, set when EHOS is installed, given to every
workload"**, because the installation administrator answers for the risk (driver 1), one value read by both sides
keeps them in step (driver 2), and nothing about it changes while EHOS runs, so it needs no
store, no console and no record of its own.

1. **Two values of the chart**, `governance.signIn.absolute` and `governance.signIn.idle`, each a
   duration in hours or days (`30d`, `14d`). Absent, they are D-66's 12 hours and 1 hour. `idle`
   longer than `absolute` stops the installation from starting.
2. **EHOS enforces them** in place of D-66's constants, for every client of a workload: the
   authorization endpoint's absolute limit from `auth_time`, and the token endpoint's idle limit
   for refresh tokens. The console's own session (14 days) and the terminal's (D-89) are
   unchanged.
3. **Every workload is given them at start**, as `EHOS_SIGN_IN_ABSOLUTE` and `EHOS_SIGN_IN_IDLE`,
   in seconds, beside D-56's variables; EHOS's operator reads them from the installation's settings,
   as it reads the rest.
4. **`eh_os_contract_auth` keeps a session for the absolute limit it is configured with**, by
   default 12 hours, and the template (`ehos_app`) configures it from `EHOS_SIGN_IN_ABSOLUTE` in
   `config/runtime.exs`.
5. **Authority is still checked at every renewal**: a refresh is refused, and the session ends,
   when the person is disabled or holds no role in the application, as today.
6. **One limit for every application** of the installation. A limit per application, or per
   role, waits until an installation runs applications whose users need different ones.

### Consequences

- Good, because a client on a phone signs in once a month on an installation that allows it.
- Good, because the values are where every other value of the installation is, and changing
  them is an upgrade of the installation, made by its installation administrator.
- Bad, because a long sign-in on a lost phone is usable until it ends. Mitigated: disabling the
  person ends it at the next renewal, within ten minutes (D-33); the person can sign out.
- Bad, because every application of the installation gets the same limit, so an office
  application beside a client one would last as long. Accepted while an installation runs one
  company's applications; option 3 or a map per application is the way out.
- Bad, because changing the values restarts every workload to give them the new ones. Until it
  has, the shorter of EHOS's and the application's limit holds.
- Neutral: two more variables in D-56's table, read by the template; an application that does
  not read them keeps 12 hours on its side.

### Confirmation

- Tests, tagged `D-113`, in EHOS: with `absolute: 30d`, a code is given without a password 13
  hours after `auth_time` and refused past 30 days; with nothing set, refused past 12 hours; a
  refresh token past the idle limit is refused; `idle` longer than `absolute` stops the
  installation; a disabled person's refresh is refused whatever the limits; the workload's pod
  has `EHOS_SIGN_IN_ABSOLUTE` and `EHOS_SIGN_IN_IDLE`.
- A test in `eh_os_contract_auth`: a session is kept past 12 hours when configured for longer,
  and deleted past the configured limit.
- D-56's unit test of the workload's variables gains the two rows.

## Pros and cons of the options

### Two values of the installation

- Good, because it is the smallest change that keeps EHOS and the application in step.
- Bad, because it is one limit for every application.

### `ehos.yaml` declares the limits

- Good, because an application's need would be reviewed with its code.
- Bad, because how long a sign-in lasts is not something an application needs from EHOS but a
  decision of whoever runs it, and would travel with the image to every environment.

### A platform administrator sets the limits per application

- Good, because each application could differ.
- Bad, because it needs a store, a page, an `ehosctl` command, a record and a way to tell a
  running workload, for a value nobody asked to change at run time.

### Keep D-66's limits

- Bad, because the application would keep its own long cookie beside EHOS's sign-in, which is
  the second login [D-64](0064-people-sign-in-to-applications-through-ehos-with-oidc.md) rules out.

## More information

No issue yet. Accepted by Emil on 14 October 2026, after the version in `ehos.yaml` was set
aside in conversation. The installer in ehos-tools passes the two values when it installs EHOS,
which is ehos-tools' own change. Revisit when one installation runs applications whose users
need different limits.
