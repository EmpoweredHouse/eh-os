---
status: accepted
date: 2026-12-11
decision-makers: [Emil]
consulted: []
---

# D-223 · The console is organised around its objects: a menu of 4 links, and one row of tabs for each object

*Amended by [D-230](0230-each-page-of-the-console-has-an-address-under-its-object-each-tab-is-a-liveview-of-its-own-and-every-earlier-address-redirects-there.md) (accepted, 14 December 2026):* each page has an address under its
object, each tab is a LiveView of its own, and every earlier address redirects there. The rule
"The addresses of today stay" no longer holds.

*Amended by [D-239](0239-a-level-under-a-tab-shows-inside-its-tab-under-the-object-s-header-and-tabs-with-its-name-switcher-and-actions-under-the-tabs.md) (accepted, 16 December 2026):* a level under a tab keeps the
header and tabs of its object, and its name, its switcher and its actions sit in one line under
the tabs. The rule "Its name in the header is a switcher to its siblings" no longer holds.

## Context and problem statement

The console grew one page for each feature, and each feature added a link to the menu. The menu in
`lib/ehos_web/navigation.ex` now has 19 links: 12 in a group without a label, 6 under "Your
access" and 1 under "Tools". The links name EHOS's records (Role bindings, Environments,
Landscape, Approvals), not what a person comes to do. The things of one application are spread
over pages that each ask for the application and the environment again: its domains are under the
installation, its logs and its promotions are links above its tabs, and Deploy is a page of its
own that asks for an image digest. People and Role bindings show the same thing from two sides,
and so do Applications and Landscape. On a phone the menu takes half of the screen.

The redesign on the canvas
[EHOS console redesign](https://claude.ai/artifact/Qc2NzQWdMzZBA1BCqftaM5) (the user's
organisation only) tried other layouts against the pages of today, each at 0, 1 and 12 items.
Its brief, its map of pages and actions, and its audit of sections are on the issue it was decided
under. The plan
[console-around-objects.md](../plans/console-around-objects.md) rebuilds the console in steps.
Each step moves a part, so the layout must be decided before the first of them.

What does not change: each person sees only what their roles allow
([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)),
each action of the console has its route in the API
([D-87](0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)),
and the look is `ehos_design`'s
([D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)).

## Decision drivers

- A person who is not technical finds and does their top tasks without help, from the overview
  down to an application, an environment and a deployment.
- Each thing has one place, with its owner: the domains, the secrets, the access and the logs of an
  application are on the application.
- Nothing a person can see or do today is lost in the move.
- The menu works on a phone, and a person sees only the links to pages that let them in.
- Each step of the rebuild is small enough to review, and the addresses of today keep working.

## Considered options

1. **Objects with tabs.** The menu has 4 links: Home, Applications, People and Installation. The
   application, the installation and the account of a person are objects, each with one row of
   tabs. A sub-object, such as one environment, is a page of its own with a switcher in its
   header. Every list is a table card.
2. **The flat menu of today**, with its pages kept and their words and layout improved.
3. **A menu in groups by task**: Home, Applications and People, then a group "Platform" with
   Installation, Environments and templates, Resources, Domains, Logs and Audit, and the account in
   a menu of its own.
4. **A menu of its own for the platform**: a second area of the console for operators, with its own
   menu, and the console of today for everyone else.

## Decision outcome

Chosen option: **"Objects with tabs"**, because it is the only one that gives each thing one
place with its owner, and it keeps the menu at 4 links or fewer for every person.

The layout has these rules. `docs/DESIGN.md`, "The console's layout", says how each one looks, and
[docs/console-map.md](../console-map.md) gives each page, action and section of today its place.

- The menu has at most 4 links: Home, Applications, People and Installation. As today, a link
  shows when its page lets the person in: People needs `ehos.people.read`, and Installation
  shows when the person may open one of its tabs at least. Each tab of the installation shows by
  the capability of its page. A tab or a card that takes parts from several pages of today shows
  each part only to a person whom that part's page lets in. So an application administrator does
  not see the domains of every application on Installation › Domains. A person who reads only the
  audit record sees Installation with the tab Audit
  ([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)).
  The account box at the bottom of the menu opens the
  account and holds "Sign out".
- Home shows what waits for the person and their applications. It takes the place of Approvals.
- An application has the tabs Overview, Builds, Releases, Environments, Previews, Access, Domains,
  Secrets, Logs and Settings.
- The installation has the tabs Overview, Environments, Templates, Resources, Domains, AI assistant
  clients, Mail, Logs and Audit.
- The account has the tabs Roles, Profile, Sign-ins, AI assistants, Credentials, Data sessions and
  Activity.
- An object has one row of tabs. A level under a tab, such as one environment, is a page of its
  own, reached from a row of a list. Its name in the header is a switcher to its siblings, with
  production first. There is never a second row of tabs.
- A list is a table card: the title, one sentence and the actions in its head, the table in its
  body, a link in its foot. A thing whose count cannot grow may be a card of its own.
- The addresses of today stay. A tab links to the route that shows its content now.

### Consequences

- Good, because the menu is 4 links or fewer for every person, and a phone shows it under one button.
- Good, because the things of one application are on its tabs, and a person picks the application
  and the environment once.
- Good, because the same pattern serves three objects, so the console has one frame, one row of tabs
  and one table card, in `EhosWeb.CoreComponents`.
- Good, because a person reaches each page from the menu, the account box or the tabs of its
  object, and `docs/console-map.md` names that place for each page, action and section, under a
  test.
- Bad, because a person who knows the console of today must learn new places. Mitigation: the
  addresses stay, so a bookmark and a link in a mail still open the same content.
- Bad, because the addresses no longer show where a page is: `/domains` is a tab of an application
  and of the installation. Mitigation: the follow-up
  [#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321) gives each page an address under its
  object.
- Bad, because the rebuild touches most LiveViews of the console, in 6 steps. Mitigation: the steps
  each touch their own LiveViews, and the map's test fails on a page, an action or a section that
  loses its row.
- Neutral: what EHOS does does not change. No context, API route, refusal or record changes, and
  `ehosctl` gets no new command.
- Neutral: this record amends where
  [D-70](0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md)
  puts the agreement. An application's side agrees to another's pages on the page of the
  environment, its card "Agreements", not on the tab of an environment. What the agreement does
  and how long it lasts do not change. D-70 points to this record.

### Confirmation

- `test/ehos_web/console_map_test.exs` holds [docs/console-map.md](../console-map.md) to the
  router and to the code: each `live` route, each event the console sends and each section it
  draws has a row with its place, and no row says "gap".
- The LiveView tests of the menu find its 4 links, no Installation link for a person who may
  open none of its tabs, and only the tab Audit for a person who reads only the audit record
  (step 3 of the plan).
- The LiveView tests of each object find each of its tabs, and each section by the id that the map
  names (steps 4 to 7 of the plan).
- The user approves each page beside its board of the canvas (step 8 of the plan).

## Pros and cons of the options

### Objects with tabs

- Good, because each thing has one place, with its owner.
- Good, because the menu stays at 4 links as the console grows: a new page is a tab or a sub-page of
  an object.
- Bad, because an object with many tabs, such as an application with 10, needs a row that scrolls
  on a phone.
- Bad, because a page that shows one thing in two scopes, such as the logs of an application and of
  EHOS, must come from one component, or the two drift apart.

### The flat menu of today

- Good, because it needs no rebuild, and nobody must learn new places.
- Bad, because the menu grows with each feature: it has 19 links now.
- Bad, because the things of one application stay spread over pages that ask for the application
  and the environment again.

### A menu in groups by task

- Good, because it is a smaller change: the pages stay, and the menu groups them.
- Bad, because the menu of the brief still had 9 links, 6 of them in the platform's group, and
  each new page of the platform adds one.
- Bad, because the things of one application stay on separate pages: a group orders links but does
  not bring a domain or a log to its application.

### A menu of its own for the platform

- Good, because an operator and a developer each see a short menu.
- Bad, because a person who holds the roles of both moves between two consoles.
- Bad, because the shared environment and the environment of an application show the same queue of
  events, the same deployments and the same logs. Two areas make two places for one thing.

## More information

Decided under [#2323](https://github.com/EmpoweredHouse/eh-os/issues/2323), the first step of the
plan [console-around-objects.md](../plans/console-around-objects.md).

Two follow-ups wait for the plan to be done:
[#2321](https://github.com/EmpoweredHouse/eh-os/issues/2321), an address for each page under its
object, and [#2322](https://github.com/EmpoweredHouse/eh-os/issues/2322), the frame of an object
and the table card moved to `ehos_design`.

Revisit this decision if an object needs more than one row of tabs, or if the menu needs a fifth
link.
