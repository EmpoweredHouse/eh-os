# The console organised around its objects

Status: done · 2026-12-13 · released in EHOS 0.41.0

## Status / handoff

Updated at the end of every session. A new session starts here, then reads the step it is on.

A step's row holds its state (☐ / ◐ / ☑), its issue and its pull requests. The reasons, decisions
and evidence go on the step's issue (`CONTRIBUTING.md`, "Where the work is recorded"). Everything
this plan opens goes under the
[The console organised around its objects milestone](https://github.com/EmpoweredHouse/eh-os/milestone/34).
The plan runs beside the stages, as the user decided on 11 December 2026, after the redesign of the
console on the canvas
[EHOS console redesign](https://claude.ai/artifact/Qc2NzQWdMzZBA1BCqftaM5) (the user's
organisation only).

| Step | State | Issue and pull requests |
| --- | --- | --- |
| 1 · The record, the patterns and the map of the console | ☑ | [#2323](https://github.com/EmpoweredHouse/eh-os/issues/2323), [#2330](https://github.com/EmpoweredHouse/eh-os/pull/2330); D-223 accepted |
| 2 · The badge and the card head in `ehos_design` | ☑ | [#2324](https://github.com/EmpoweredHouse/eh-os/issues/2324), ehos-tools [#1575](https://github.com/EmpoweredHouse/ehos-tools/pull/1575), [#2331](https://github.com/EmpoweredHouse/eh-os/pull/2331); `ehos_design` 0.7.0 |
| 3 · The frame of an object, and the menu | ☑ | [#2340](https://github.com/EmpoweredHouse/eh-os/issues/2340), [#2344](https://github.com/EmpoweredHouse/eh-os/pull/2344) |
| 4 · An application | ☑ | [#2359](https://github.com/EmpoweredHouse/eh-os/issues/2359), [#2378](https://github.com/EmpoweredHouse/eh-os/pull/2378) |
| 5 · The installation | ☑ | [#2360](https://github.com/EmpoweredHouse/eh-os/issues/2360), [#2377](https://github.com/EmpoweredHouse/eh-os/pull/2377) |
| 6 · A person's account | ☑ | [#2361](https://github.com/EmpoweredHouse/eh-os/issues/2361), [#2373](https://github.com/EmpoweredHouse/eh-os/pull/2373) |
| 7 · Home, People, Applications and the rest | ☑ | [#2362](https://github.com/EmpoweredHouse/eh-os/issues/2362), [#2372](https://github.com/EmpoweredHouse/eh-os/pull/2372) |
| 8 · Every page checked against its board, and the release | ☑ | [#2386](https://github.com/EmpoweredHouse/eh-os/issues/2386), [#2391](https://github.com/EmpoweredHouse/eh-os/pull/2391), [#2394](https://github.com/EmpoweredHouse/eh-os/pull/2394), [#2395](https://github.com/EmpoweredHouse/eh-os/pull/2395), [#2402](https://github.com/EmpoweredHouse/eh-os/pull/2402), [#2403](https://github.com/EmpoweredHouse/eh-os/pull/2403), [#2404](https://github.com/EmpoweredHouse/eh-os/pull/2404), [#2407](https://github.com/EmpoweredHouse/eh-os/pull/2407), [#2421](https://github.com/EmpoweredHouse/eh-os/pull/2421); releases [#2400](https://github.com/EmpoweredHouse/eh-os/pull/2400), not tagged, and [#2418](https://github.com/EmpoweredHouse/eh-os/pull/2418), EHOS 0.41.0 |

**Current:** every step is merged, and EHOS 0.41.0 released them on 13 December 2026. The plan is
done.

**Next:** none in this plan. Its follow-ups are on the milestone, among them
[#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321) and
[#2322](https://github.com/EmpoweredHouse/eh-os/issues/2322).

Step 2 touches only ehos-tools and may run beside step 1. Step 3 needs steps 1 and 2. Steps 4 to 7
each need step 3, touch their own LiveViews, and may run beside one another in sessions of their
own. Step 6's GitHub row waits for step 4 of
[github-sign-in-links-accounts.md](github-sign-in-links-accounts.md), which changes the same
page. Step 8 needs steps 4 to 7. Two follow-ups wait for the plan to be done:
[#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321), the address of each page under its
object, with a LiveView for each tab, and
[#2322](https://github.com/EmpoweredHouse/eh-os/issues/2322), the frame of an object and the table
card moved to `ehos_design`.

## Outcome

Each page, each section and each action the console has today has the place the redesign gives
it, and a person reaches it from one of 4 links in the menu (Home, Applications, People,
Installation), from the account box, or from one row of tabs of its object: an application, the
installation, the account. Each list is a table card. A sub-object, such as one environment, is a
page of its own, with a switcher in its header. Nothing a person can see or do today is lost.

## Judge

1. `test/ehos_web/console_map_test.exs` (new in step 1), which holds `docs/console-map.md` to the
   router and to the code: it fails on a `live` route with no row, on a section of a page with no
   row, and on a row whose route or section is gone. The assistant runs it, in `mix precommit` and
   CI.
2. The LiveView tests of each object, which find the 4 links of the menu, each tab of the object,
   and each section of its pages by its id. The assistant runs them.
3. The user's check, step 8: the assistant puts a screenshot of each page of the console, run
   locally, beside its board of the canvas on step 8's issue, with the states that pattern 8 of
   `docs/DESIGN.md` keeps. The user approves each page there.

## Expected

- `mix test` passes, `console_map_test.exs` with it: each `live` route (43 in the test build; `/dev/graph` exists only in development), each section and
  each action has its row and its place, and no row says "gap".
- The menu has 4 links. A person sees the Installation link only when they may open at least one
  of its tabs, and each tab, and each part of a merged tab or card, keeps the capability of the page
  it came from (D-82).
- Each board of the canvas whose title starts with "PO" has its page, approved by the user on step
  8's issue.
- The test of `docs/ehosctl.md` still passes: the rebuild adds no action to the console, so
  `ehosctl` gets none.

No row of `docs/TESTING.md`, "What closes each stage", fits a plan of the console's layout: this
plan's judge is the three checks above.

## Decisions

| # | Decision | Choice | Rejected, and why |
| --- | --- | --- | --- |
| 1 | Where the new layout is recorded | A record, D-xx, written first with `ehos-dev:write-adr`, and its patterns in `docs/DESIGN.md` | Only `docs/DESIGN.md`: the reason for 4 links and objects with tabs would stay on the canvas and in a conversation |
| 2 | The addresses of the pages | Kept. Tabs link to the routes there are; a new route only where the canvas has a new page | New addresses under each object, with redirects: tens of redirects and a larger change in each step for the same value to a person. Follow-up [#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321) Amended by [D-230](../adr/0230-each-page-of-the-console-has-an-address-under-its-object-each-tab-is-a-liveview-of-its-own-and-every-earlier-address-redirects-there.md): an address and a LiveView for each tab |
| 3 | Where the shared parts of a page live | `EhosWeb.CoreComponents`: `<.object_header>`, `<.object_tabs>`, `<.table_card>`. Only the badge variant and the rule of the card head go to `ehos_design` | All in `ehos_design`: each change would wait for a release of ehos-tools while the rebuild changes them often. Each page on its own: what the console has today. Follow-up [#2322](https://github.com/EmpoweredHouse/eh-os/issues/2322) |
| 4 | How an object's code is divided | One LiveView for each object, and a module for each tab, as `EhosWeb.ApplicationLive.Builds` is. A page with an address of its own stays a LiveView, with the same frame and hook | A LiveView for each tab: needs the new routes of decision 2. Part of [#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321) Amended by [D-230](../adr/0230-each-page-of-the-console-has-an-address-under-its-object-each-tab-is-a-liveview-of-its-own-and-every-earlier-address-redirects-there.md): an address and a LiveView for each tab |
| 5 | Where the map of the console lives | `docs/console-map.md`: pages, actions and sections, with a test as `docs/ehosctl.md` has | A section of `docs/DESIGN.md`, which says how the console looks, not where things are. No document: nobody could read where a thing is without running the console |
| 6 | The page that checks an `ehos.yaml` | Kept, linked from "Register an application" | Removed, as `ehosctl verify` and the API do the same: a person without `ehosctl` could not check a file |

## Current state

- The menu is in `lib/ehos_web/components/layouts.ex` and `lib/ehos_web/navigation.ex`: 19 links in
  3 groups, filtered by capability.
- The router has 44 `live` routes, 1 of them only in development (`lib/ehos_web/router.ex`), most of them flat: `/environments`,
  `/templates`, `/resources`, `/audit`, `/logs`, `/me`, `/credentials`.
- `lib/ehos_web/live/application_live.ex` (1276 lines) switches its tabs with `?tab=`; some tabs are
  modules in `lib/ehos_web/live/application_live/`, and its logs and promotions are LiveViews of
  their own. Each page draws its own tabs.
- `ehos_design` gives `picker`, `combobox`, `outcome` and `badge`; `docs/DESIGN.md`, "Components",
  lists the console's own.
- The redesign is on the canvas. Outside this repository, in the session that made it: a coverage
  map of pages and actions, a brief with patterns 1 to 9, and a section audit of 11 December 2026,
  which found what the first map missed (the queue of events, the roles and their versions, a single
  resource). Step 1 brings all three into the repository.

## Out of scope

- What EHOS does: no change to a context, an API route, a refusal or a record. The rebuild moves and
  words what there is.
- The graph that `ehos_contract_graph` draws: the console places it, as it does today.
- D-222's linking of a GitHub account: its own plan builds it. This plan places its row.
- The addresses of the pages, and the move of the shared parts to `ehos_design`: the two follow-ups.

## Step 1: The record, the patterns and the map of the console

The record says why the console is organised around its objects and which layouts lost. The
patterns become rules the code can follow, and the map becomes a page the test holds.
Done when: the user accepts the record, and `console_map_test.exs` passes for today's router and
code, with each row's place being the redesign's. Stop after: yes

- `docs/adr/NNNN-…md` (new), with `ehos-dev:write-adr`: the menu of 4 links; the application, the
  installation and the account as objects with one row of tabs; a sub-object as a page with a
  switcher; each list a table card. Rejected: the flat menu of today, a menu in groups, a menu of
  its own for the platform.
- `docs/DESIGN.md` (modified), "Patterns": the frame of an object, the table card and its head, the
  switcher, 5 rows on an overview, a search past 8 rows, a sentence when a list is empty, a card
  that keeps each state it has today (pattern 8), one component for one thing on every page
  (pattern 9), a module for each tab.
- `docs/console-map.md` (new): three tables, pages (route, LiveView, place), actions (event, place)
  and sections (the section's id, its page, its place, its states), from the coverage map and the
  section audit.
- Tests first: `test/ehos_web/console_map_test.exs` (new), on the model of
  `test/ehos_web/console_actions_test.exs`: each `live` route of the router has a row; each section
  id the code renders with `<.section>` or `<.table_card>` has a row; each row names a route and an
  id that exist.
- [ ] `mix test test/ehos_web/console_map_test.exs`
- [ ] `mix precommit`

## Step 2: The badge and the card head in `ehos_design`

Two rules that are style, not components: the badge variant of the redesign, and a card head whose
actions stay on the line of its title and never wrap under it.
Done when: `ehos_design` is released with both, and the console takes the release and passes
`mix precommit`. Stop after: yes

- ehos-tools: `packages/ehos_design` (modified), its CSS layer and its `badge` component, with a
  changelog fragment; a pull request there, then its release.
- `mix.exs` (modified): the `ref:` and the version of `ehos_design`.
- [ ] the tests of `ehos_design` in ehos-tools
- [ ] `mix precommit`

## Step 3: The frame of an object, and the menu

Each page gets the same frame, and the menu gets its 4 links.
Done when: the LiveView tests of the menu and of the 3 components pass. Stop after: yes

- `lib/ehos_web/components/core_components.ex` (modified): `<.object_header>` (the path above the
  title, the title with its switcher, actions), `<.object_tabs>`, `<.table_card>` (head, empty
  sentence, search past 8 rows, foot).
- `lib/ehos_web/live/object_hooks.ex` (new): an `on_mount` that reads the object and checks access,
  for an application, the installation and the account.
- `lib/ehos_web/components/layouts.ex` and `lib/ehos_web/navigation.ex` (modified): Home,
  Applications, People, Installation; the account box with its menu and Sign out; the notices every
  page shows.
- Tests first: `test/ehos_web/components/core_components_test.exs` (new) and
  `test/ehos_web/live/navigation_test.exs` (new): the 4 links; no Installation link for a person
  who may open none of its tabs; a person with one tab's capability sees that tab only; the account
  box's menu.
- [ ] `mix test test/ehos_web/components test/ehos_web/live/navigation_test.exs`
- [ ] `mix precommit`

## Step 4: An application

The application's page gets the tabs of the canvas, each a module.
Done when: the LiveView tests of each tab and of the environment's page pass, and the map's rows of
the application are all in place. Stop after: yes

- `lib/ehos_web/live/application_live.ex` and `lib/ehos_web/live/application_live/*.ex`
  (modified, and new modules for new tabs): Overview, Builds, Releases, Environments, Previews,
  Access (with the roles and their versions), Domains, Secrets, Logs, Settings.
- `lib/ehos_web/live/application_live/environment.ex` (modified): the environment as a page with a
  switcher; the queue of events and the parked messages, from one component with the shared
  environment, counting only what the reader may see.
- `lib/ehos_web/live/promotions_live.ex`, `deploy_live.ex`, `deployment_graph_live.ex`,
  `landscape_live.ex`, `logs_live.ex`, `deployment_trusts_live.ex` (modified): in the frame, with
  each state the section audit lists.
- `lib/ehos_web/navigation.ex` (modified): remove step 3's transitional Deploy, Landscape and
  Role bindings links, now that the application's tabs and the environment's page hold them.
- Tests first: the LiveView test of each tab and page (modified or new), by the ids
  `docs/console-map.md` names.
- [ ] `mix test test/ehos_web/live/application_live_test.exs` and the tests of the pages above
- [ ] `mix precommit`

## Step 5: The installation

The installation becomes one object with the tabs Overview, Environments, Templates, Resources,
Domains, AI assistant clients, Mail, Logs and Audit.
Done when: the LiveView tests of each tab, of a shared environment and of a resource pass. Stop
after: yes

- `lib/ehos_web/live/installation_live.ex`, `installation_domain_live.ex`, `domains_live.ex`,
  `environments_live.ex`, `environment_live.ex`, `templates_live.ex`, `resources_live.ex`,
  `resource_live.ex`, `assistant_clients_live.ex`, `platform_logs_live.ex`, `audit_live.ex`
  (modified): the installation's frame; the overview with its nodes and the use of each application;
  the queue of events from step 4's component.
- Tests first: the LiveView test of each page, by the ids of `docs/console-map.md`.
- [ ] the tests of the pages above
- [ ] `mix precommit`

## Step 6: A person's account

The account becomes one object, from the account box, with the tabs Roles, Profile, Sign-ins, AI
assistants, Credentials, Data sessions and Activity.
Done when: the LiveView tests of each tab pass. Stop after: yes

- `lib/ehos_web/live/my_roles_live.ex`, `person_live/settings.ex`, `my_assistants_live.ex`,
  `credentials_live.ex`, `my_data_sessions_live.ex`, `my_activity_live.ex`,
  `system_settings_live.ex`, `github_accounts_live.ex` (modified): the account's frame; the GitHub
  row as D-222's plan leaves it.
- `lib/ehos_web/components/layouts.ex` (modified): remove step 3's transitional GitHub accounts
  and Theme entries from the account box, now that the account's tabs hold them.
- Tests first: the LiveView test of each tab.
- [ ] the tests of the pages above
- [ ] `mix precommit`

## Step 7: Home, People, Applications and the rest

Done when: the LiveView tests of these pages pass, and `console_map_test.exs` has no row left
without its place. Stop after: yes

- `lib/ehos_web/controllers/page_html/*`, `lib/ehos_web/live/applications_live.ex`,
  `people_live.ex`, `bindings_live.ex`, `waiting_promotions_live.ex`, `ehos_yaml_live.ex`
  (modified): Home with "For you" and your applications; the list of applications with
  registration and the link to the check of an `ehos.yaml`; a person with each detail of a role's
  row and Extend; an agent's page; the page of a person without the console.
- `lib/ehos_web/navigation.ex` (modified): remove step 3's transitional Approvals and Check
  ehos.yaml links, now that Home and Applications hold them.
- Tests first: the LiveView test of each page.
- [ ] the tests of the pages above
- [ ] `mix precommit`

## Step 8: Every page checked against its board, and the release

Done when: the user approves each page on this step's issue, the changelog fragments of steps 3 to
7 are in, and EHOS is released with them. Stop after: yes

- The assistant runs the console locally, takes a screenshot of each page, and of each state the
  sections table names, and puts each beside its board on the issue.
- The release, as `docs/releases.md` says.
- `ehos-core:retro` over the plan.
- [ ] `mix test`
- [ ] the user's approval of each page

## Docs

- `docs/DESIGN.md` and `docs/console-map.md`, in step 1, and changed in each later step whose page
  moves.
- `docs/architecture/`, with `ehos-dev:architecture`, where the console is named.
- `README.md` and `docs/INSTALLING.md`, where they name a page of the console by its old menu link.
