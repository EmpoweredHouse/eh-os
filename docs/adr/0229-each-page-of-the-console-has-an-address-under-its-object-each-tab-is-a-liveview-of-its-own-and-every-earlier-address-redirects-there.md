---
status: accepted
date: 2026-12-14
decision-makers: [Emil]
consulted: []
---

# D-229 · Each page of the console has an address under its object, each tab is a LiveView of its own, and every earlier address redirects there

## In short

The console shows each page as a tab of an object, such as the audit record as a tab of the
installation. But the address of a page often does not say where it is. The audit record is at
`/audit`, and a tab of an application is a word after a question mark. A person who shares a
link, or a developer who reads the code, cannot tell where the page is. After this decision, the
address of each page starts with its object and its tab, such as `/installation/audit`. Each tab
is a page of its own in the code. Each earlier address sends the browser to the new one, so
bookmarks and links in mail still work.

## Context and problem statement

[D-223](0223-the-console-is-organised-around-its-objects-a-menu-of-4-links-and-one-row-of-tabs-for-each-object.md)
organised the console around three objects with one row of tabs each: an application, the
installation and the account. It kept the addresses of the pages as they were ("The addresses of
today stay"), and the plan [console-around-objects.md](../plans/console-around-objects.md) made
that its decision 2. Its decision 4 followed from it: one LiveView for each object, with a module
for each tab that `?tab=` chooses, as `EhosWeb.ApplicationLive` does. D-223 named the cost as a
bad consequence and left it to [#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321).

The cost shows now that the rebuild is done:

- An address does not say where a page is. Installation › Audit is `/audit`, Installation ›
  Templates is `/templates`, Account › Credentials is `/credentials`, and Account › Roles is
  `/me`. `/domains` is opened from Installation › Domains and from Application › Domains.
- One object mixes two ways to address a tab. Application › Builds is
  `/applications/:name?tab=builds`, while Application › Logs is `/applications/:name/logs` and
  Application › Releases is `/applications/:name/promotions`. Installation › Mail is
  `/installation?tab=mail`, and Account › Sign-ins is `/people/settings?tab=sign-ins`.
- The menu marks a link by the path of the page alone (`EhosWeb.Navigation`). Sign-ins and
  Profile have one path, so the account box marks Profile while Sign-ins is open
  ([#2370](https://github.com/EmpoweredHouse/eh-os/issues/2370)).
- `EhosWeb.ApplicationLive` has 1,558 lines. It mounts for every tab it holds, and each tab that
  needs another capability asks for it inside the module, beside the frame.

The user decided on 13 December 2026, on #2321, to do this as the last change of milestone 35,
with this record first. What does not change: what each person may see
([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)),
the layout of D-223 (the menu of 4 links, the objects, their tabs and their order), the API and its
paths, and `ehosctl`, which uses the API and not the pages
([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).

## Decision drivers

- A person who reads an address knows the object and the tab it opens, and a link to a tab opens
  that tab.
- No link that a person or a mail holds breaks: each earlier address leads to its page.
- A tab asks only for what it shows: its own capability, its own data, its own refusal.
- The rule is one a developer can follow for a new page without asking, and a test holds it.
- The change is one pull request a reviewer can read: it moves code and addresses, and changes
  no behaviour.

## Considered options

1. **An address under the object, a LiveView for each tab, and a redirect from each earlier
   address.**
2. **An address under the object, and one LiveView for each object** that the router mounts with a
   `live_action` for each tab.
3. **The addresses of today**, as decision 2 of the plan keeps them.
4. **The new addresses beside the earlier ones**, both serving the page, with no redirect.
5. **The new addresses first, with a `live_action` for each tab, and the split into LiveViews
   later**, area by area, in pull requests of their own.

## Decision outcome

Chosen option: **"An address under the object, a LiveView for each tab, and a redirect from each
earlier address"**, because it is the only option in which the address and the code both say
where a page is, and no link breaks.

The rules:

- **The address of a page is under the object whose frame it draws**: the object that its
  `EhosWeb.ObjectHooks` hook names, or the application whose frame it draws through
  `EhosWeb.Objects.application_object/3`. The addresses are `/applications/:name/<tab>`,
  `/installation/<tab>` and `/account/<tab>`. The segment of a tab is its id in `EhosWeb.Objects`,
  such as `builds`, `assistant-clients` or `sign-ins`. The first tab of the application and of the
  installation, Overview, is the address of the object itself.
- **A level under a tab is under its tab**: `/applications/:name/environments/:environment`,
  `/installation/templates/:name`, `/installation/resources/:name`.
- **A page that draws the frame of no object keeps its address**: Home (`/`), the list of
  applications, People, the role bindings and the page of a person, the full list of For you, the
  check of an `ehos.yaml`, the map of an environment (`EhosWeb.LandscapeLive`, which opens to the
  people of any application), the page of one mapped domain (`EhosWeb.DomainLive`), and the pages
  of sign-in. A tab of one object that links to a page of another links to that page where it is:
  Application › Domains links to the domains of every application, under Installation › Domains,
  until an application has a page of its own domains.
- **A query that chooses a page becomes part of the path; a query that chooses something on a
  page stays a query.** `?tab=` becomes the tab's segment. `?environment=` becomes a segment only
  where it opens the page of an environment. On Secrets it chooses the environment of the
  secrets, so it stays a query there, and so does `?environment=` on the map of an environment.
  Any other query goes with the address.
- **Each tab is a LiveView of its own**, which mounts with the `on_mount` hook of its object
  (`EhosWeb.ObjectHooks`), in the `live_session` its route is in today. The hook reads the object
  and the tabs the person may open, as it does today. A tab whose part asks more than the object
  (Previews, Access, Secrets) sends a person without it to the Overview, as `?tab=` does today,
  and records no refusal. A tab links to another tab with `navigate`, not `patch`.
- **The account keeps its two `live_session`s.** The pages of anyone signed in stay in
  `:account`, the pages of the console in the console's session (D-131):

  | Route | `live_session` | Asks for a recent sign-in |
  | --- | --- | --- |
  | `/account/profile`, `/account/profile/confirm-email/:token`, `/account/sign-ins` | `:account` | yes, as today |
  | `/account/profile/theme` | `:account` | no, as today |
  | `/account/roles`, `/account/profile/github`, `/account/assistants`, `/account/credentials`, `/account/data-sessions`, `/account/activity` | the console's | as today |

- **Each earlier address answers `302 Found`** with its new address in the first release that has
  them, and `301 Moved Permanently` from the next release, once the new addresses held. One plug
  before the router holds the table of earlier addresses. It matches an exact path, and answers
  `GET` and `HEAD` alone, so a form that posts and a callback pass. An earlier address that is
  now a kept path with a query, such as `/applications/:name?tab=builds`, also has its page send
  the browser on with `push_navigate`, since a navigation inside the console does not pass the
  plug. An earlier address is never used again for another page.
- **No console address is built from a string.** Each one is a `~p` or a `url(~p…)`, so the
  compiler sees it, the addresses in a mail included.
- **The API does not change**, and nor do the addresses that an application, GitHub or a mail
  opens outside the console's pages: `/oauth/…`, `/.well-known/…`, the sign-in links,
  `/github-accounts/callback` and `POST /github-accounts/link`. The console's addresses that the
  API gives, such as the page that links a GitHub account, change to the new ones.

The new addresses, from the rows of [docs/console-map.md](../console-map.md) today:

| Earlier address | New address |
| --- | --- |
| `/applications/:name?tab=builds` | `/applications/:name/builds` |
| `/deploy?application=:name`, also with `build=` | `/applications/:name/builds/deploy`, with `build=` |
| `/applications/:name/promotions` | `/applications/:name/releases` |
| `/applications/:name/promotions/:id` | `/applications/:name/releases/:id` |
| `/applications/:name?tab=environments` | `/applications/:name/environments` |
| `/applications/:name?environment=:environment`, also with `tab=environments` | `/applications/:name/environments/:environment` |
| `/applications/:name?tab=template-defaults` | `/applications/:name/previews` |
| `/applications/:name?tab=roles` | `/applications/:name/access` |
| `/applications/:name?tab=secrets` | `/applications/:name/secrets` |
| `/applications/:name?tab=secrets&environment=:environment` | `/applications/:name/secrets?environment=:environment` |
| `/applications/:name?set=secret&environment=:environment` | `/applications/:name/secrets?environment=:environment&set=secret` |
| `/applications/:name/deployment-trusts` | `/applications/:name/settings` |
| `/installation?tab=mail` | `/installation/mail` |
| `/environments`, `/environments/:name` | `/installation/environments`, `/installation/environments/:name` |
| `/templates`, `/templates/new`, `/templates/:name`, `/templates/:name/edit` | the same under `/installation` |
| `/resources`, `/resources/:name` | `/installation/resources`, `/installation/resources/:name` |
| `/installation/domain` | `/installation/domains` |
| `/domains` | `/installation/domains/applications` |
| `/assistant-clients` | `/installation/assistant-clients` |
| `/logs` | `/installation/logs` |
| `/audit` | `/installation/audit` |
| `/me` | `/account/roles` |
| `/people/settings` | `/account/profile` |
| `/people/settings?tab=sign-ins` | `/account/sign-ins` |
| `/people/settings/confirm-email/:token` | `/account/profile/confirm-email/:token` |
| `/system/settings` | `/account/profile/theme` |
| `/github-accounts` | `/account/profile/github` |
| `/me/assistants` | `/account/assistants` |
| `/credentials` | `/account/credentials` |
| `/me/sessions` | `/account/data-sessions` |
| `/me/activity` | `/account/activity` |

These keep their addresses: `/`, `/applications`, `/applications/:name`,
`/applications/:name/logs`, `/applications/:name/deployments/:id/graph`, `/installation`,
`/landscape`, `/environments/:name/landscape`, `/domains/:name`, `/people`, `/bindings`,
`/bindings/:principal`, `/promotions`, `/ehos-yaml`, and the pages of sign-in under
`/people/log-in`, `/people/reauthenticate` and `/people/reset-password`. `/deploy` without an
application, where a person deploys an image by hand and names no application first, keeps its
address too. `EhosWeb.DeployLive` keeps its own check at `/applications/:name/builds/deploy`: it
opens to whoever may deploy anywhere, and does not say whether an application of that name exists.

An ephemeral environment of an application has two pages, as today: its page under the
application, and the page of a shared environment under the installation, where a person extends
it. Home's links to an ephemeral environment open the page under the application.

### Consequences

- Good, because a person reads the object and the tab from the address, and a link to a tab opens
  that tab.
- Good, because the router reads as the map of the console: one `live` route for each page,
  grouped by object, in one scope for each object and `live_session`.
- Good, because the menu marks a link by the path alone, and that is now right: Account ›
  Sign-ins has a path of its own, which settles #2370. Installation marks each page under
  `/installation` that the person may open, the domains of every application included, which
  Application › Domains opens.
- Good, because a tab mounts only its own data and asks only its own capability, and
  `EhosWeb.ApplicationLive` keeps the Overview alone.
- Bad, because a move from one tab to the next mounts a LiveView again, where a patch kept the
  state of the socket: a search typed in one tab is gone in the next. Mitigation: the hook reads
  the object once on each mount, as it does today for the tabs that are LiveViews of their own
  (Logs, Releases, Settings), and no tab keeps state that another tab needs.
- Bad, because one pull request touches most LiveViews, every `~p` of the console in the code and
  the tests, and the map. Mitigation: it changes no behaviour, the compiler refuses a `~p` that
  names no route, and the map's test fails on a route without its row.
- Bad, because a browser keeps a `301`, so an earlier address can never name another page, and a
  rollback to an earlier release cannot take a cached `301` back. Mitigation: the first release
  answers `302`, which no browser keeps, and the next one `301`, with a changelog line. The table
  of earlier addresses is in one module, and a test fails on a route of the router that an earlier
  path matches.
- Bad, because a link that adds an earlier query to a kept path, such as
  `~p"/applications/#{name}?tab=builds"`, still compiles, and the page would ignore the query.
  Mitigation: a test fails on a console link with `tab=`, and the kept pages send an earlier query
  on to its new address.
- Neutral: what EHOS does does not change. No context, API route, refusal or record changes: a
  split tab sends a person without its capability to the Overview with no record, as today.
  `ehosctl` gets no new command.
- Neutral: this record amends one rule of D-223, "The addresses of today stay", and decisions 2
  and 4 of the plan. The layout of D-223 stays. D-223 points to this record.

### Confirmation

- `test/ehos_web/console_map_test.exs` holds [docs/console-map.md](../console-map.md) to the
  router, as today: each `live` route has its row.
- A new test of `EhosWeb.Objects` asserts that each tab's address, and each path of its parts,
  starts with the address of its object and the tab's segment, except the parts this record names
  as another object's.
- A new test of the router asserts that each route of a LiveView with `EhosWeb.ObjectHooks`, or
  that draws an application's frame through `EhosWeb.Objects.application_object/3`, starts with
  the address of its object.
- A new test of the plug requests each earlier address of its table, and asserts `302` and the
  new address. An earlier path alone is requested with and without a query. An earlier address
  that a query names, such as `/applications/:name?tab=builds` or `/deploy?application=:name`, is
  requested with that query. A kept path that such an address shares, such as `/deploy` without an
  application, is requested without the query and is not redirected. The test asserts that a `POST` and `/github-accounts/callback`
  pass, and fails on a `live` route of the router that an earlier path matches without a query.
- A new test fails on a console address in `lib/` that carries `tab=`, or that is built from a
  string.
- `test/ehos_web/live/navigation_test.exs` asserts that the account box marks Sign-ins, not
  Profile, on Account › Sign-ins.
- The LiveView tests of each tab, moved to the new addresses, still find each section by the id
  that the map names, and a person without a tab's capability still lands on the Overview.

## Pros and cons of the options

### An address under the object, a LiveView for each tab, and a redirect

- Good, because the address, the router and the module of a page all say the same place.
- Good, because each tab has its own check and data, as Logs, Releases and Settings already do.
- Bad, because a move between tabs mounts again (see Consequences).
- Bad, because `EhosWeb.ApplicationLive` and `EhosWeb.PersonLive.Settings` split into several
  LiveViews in one change.

### An address under the object, and one LiveView for each object

- Good, because a move between tabs is a patch: the socket and its state stay.
- Good, because it moves less code: the router names `ApplicationLive` once for each tab.
- Bad, because the LiveView still mounts with the check and the data of every tab, so a tab that
  needs another capability asks for it inside the module, as today.
- Bad, because three tabs of an application (Logs, Releases, Settings) are LiveViews of their own
  already, so an object would mix both ways again.

### The addresses of today

- Good, because nothing changes, and nothing can break.
- Bad, because an address does not say where a page is, and an object mixes `?tab=` and paths.
- Bad, because #2370 needs the menu to compare a query, a rule no other link needs.

### The new addresses beside the earlier ones

- Good, because no browser follows a redirect, and no link breaks.
- Bad, because each page has two addresses, so the router does not say where a page is, and the
  menu must own both.
- Bad, because a link copied from the console can still be the earlier address, so the earlier
  addresses never go.

### The new addresses first, and the split later

- Good, because the first pull request moves addresses and redirects alone, which is smaller to
  review and to revert.
- Good, because each split, with its checks and its `live_session`, is a review of its own.
- Bad, because every `~p` of the console changes twice: once to the new address with a
  `live_action`, and once when the tab gets its module.
- Bad, because between the two, the router names one LiveView for several tabs while Logs,
  Releases and Settings are LiveViews of their own, against the rule this record sets.

## More information

Decided under [#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321), a follow-up of the
plan [console-around-objects.md](../plans/console-around-objects.md). The same change is expected
to close [#2370](https://github.com/EmpoweredHouse/eh-os/issues/2370).

A red team read the record before the user accepted it: one round, with 10 findings. Its report is
in the pull request that proposed the record. The rules on `?environment=`, the account's
`live_session`s, the pages that keep their addresses, the exact paths of the plug, the `302` of
the first release and the option of a later split come from it.

Revisit this decision if an object needs a tab whose state must last while a person moves between
tabs, or if a page needs two places.
