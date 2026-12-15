---
status: accepted
date: 2026-12-16
decision-makers: [Emil]
consulted: []
---

# D-239 · A level under a tab shows inside its tab: the object's header and tabs stay, and the level's name, switcher and actions sit under the tabs

## In short

In the console, a person opens one environment of an application from its tab Environments. Then
the title, the path and the links at the top change, but the tabs of the application stay. A
person does not know if they are still on the application, and a tab leaves the environment
without a warning. After this decision, the header and the tabs of the application stay. Under
the tabs, a link goes back to the list. The name of the environment follows, with its switcher
and its links. A person then always sees which application they are on, and a tab no longer
leaves the environment without a sign. The same holds for the six other pages below.

## Context and problem statement

[D-223](0223-the-console-is-organised-around-its-objects-a-menu-of-4-links-and-one-row-of-tabs-for-each-object.md)
gave the console objects with one row of tabs, and decided: "A level under a tab, such as one
environment, is a page of its own, reached from a row of a list. Its name in the header is a
switcher to its siblings." [D-230](0230-each-page-of-the-console-has-an-address-under-its-object-each-tab-is-a-liveview-of-its-own-and-every-earlier-address-redirects-there.md)
put each such page under its tab's address. Seven pages today put their own name as the title
above the object's tabs:

- with a switcher to their siblings: an environment of an application
  (`EhosWeb.ApplicationEnvironmentLive`, through `EhosWeb.ApplicationLive.Frame`), an environment
  of the installation (`EhosWeb.EnvironmentLive`), a template (`EhosWeb.TemplatesLive`, `:show`)
  and a resource (`EhosWeb.ResourceLive`);
- with no siblings: one promotion ("A promotion of books", `EhosWeb.PromotionsLive`, `:show`), the
  domain of a deployment (`EhosWeb.DeploymentGraphLive`, which is under an environment, so a level
  under a level), and Installation › Domains › Domains of applications (`EhosWeb.DomainsLive`).

The user tried the console on 16 December 2026 and did not understand the flow. A click on a row
of Environments changes the header. `docs/DESIGN.md` says that "above the tabs are only the path,
the title and the actions of the object", so that the row of tabs stays in one place. A level
breaks that rule: its title names the environment while the tabs under it are the application's,
so a tab such as Secrets leaves the environment, and nothing says so. The user likes the
switcher, but not the flow around it.

## Decision drivers

- A person always knows which object they are on: the title above the tabs is the object's.
- The header and the row of tabs look the same on every page of an object (`docs/DESIGN.md`).
- A person moves between siblings without going back to the list: the switcher stays.
- The addresses of D-230 stay, so links and bookmarks keep working.
- One pattern for the application and the installation, from `ehos_design`
  ([D-72](0072-the-design-system-is-a-library-ehos-design-kept-in-ehos-tools.md)).

## Considered options

1. **Inside its tab.** The object's header and tabs stay. Under the tabs: a link back to the page
   above, then the level's name with its switcher, and its own actions at the right of that line.
   The level's content follows.
2. **The tab opens on its first level.** No list page: Environments opens on production, and the
   switcher under the tabs is the only list.
3. **The level as the last part of the path.** The header keeps the object's path and adds the
   level to it; the title becomes the level, as today.
4. **Keep D-223, and explain the move.** The level keeps the header, with a link back and a line
   that says it is one environment of the application.

## Decision outcome

Chosen option: **"Inside its tab"**, because it is the only one that keeps the object's title and
the row of tabs the same on every page, keeps the full list a person reads at a glance, and keeps
the switcher.

The rules, which replace the bullet of D-223 quoted above and the rule "A level under a tab is a
page of its own" of `docs/DESIGN.md`:

- **The header is the object's on every page under it.** A level keeps its own address, as D-230
  decides, and the header and tabs of its object: the object's path, title and actions, the same
  as on the object's tabs. The tab the level is under is the active one. This holds for each of
  the seven pages above.
- **Under the tabs, the level has one line**: a link back to the page above it, the level's name
  as a heading, and the level's own actions at the right of that line. The page above is the
  tab's list ("All environments"), or the level above, such as the environment of a deployment's
  domain.
- **A switcher only where there are siblings.** The level's name is a switcher when the level has
  siblings: an environment, a template, a resource. It keeps what D-223 gave it: the siblings the
  reader may see, which the page reads with the reader's scope and passes to the component
  ([D-82](0082-only-the-people-who-deploy-and-run-the-platform-see-its-environments-and-resources.md)),
  in sections, production first, the state of each where the page has one, and a last row to the
  full list. A promotion, a deployment's domain and Domains of applications have no switcher.
- **The level's sentence follows the line**, such as "Production environment of books", as a
  tab's sentence follows the tabs. The object's sentence does not show on a level.
- **A link that leaves the level says where it goes.** An action of the level that opens another
  tab or a page with no frame, such as the logs or the landscape of an environment, names that
  place in its words.
- **A form inside a level**, such as an environment's settings under `?set=`, keeps its own link
  back to the level, under the level's line.
- **The browser's title names the level and its object**, such as "production · books".
- **The line is a heading, never a second row of tabs.**
- **One `ehos_design` release gives the line and the switcher as public components**, which the
  pages of both objects use. eh-os pins that release before it changes a page.

### Consequences

- Good, because the title and the tabs never change inside an object, so a person keeps their
  place, and a click on a tab reads as leaving the level.
- Good, because the switcher stays, and the list stays one click away.
- Good, because the seven pages follow one component, and the header no longer takes a title, a
  path or actions from a level.
- Bad, because `ehos_design`'s switcher is private to `object_header/1`. The change waits for an
  `ehos_design` release from ehos-tools, which is public, with its review of what leaves eh-os.
  Mitigation: the line and the switcher are one small pull request there, and the release is the
  usual one.
- Bad, because the level's line takes about 40 px above its content, on every level. On the
  installation the header also gets shorter, because a tab page of the installation shows no path:
  its height changes from a level to the list. There is no mitigation; a test holds that the
  header is the same.
- Bad, because the heading level changes: the `h1` is the object, and the level's name is an `h2`.
  Mitigation: the browser's title names the level. That title is new work of this decision: today
  an environment's page sets none.
- Bad, because two links of an environment still leave it: its logs open the tab Logs, and its
  landscape opens `EhosWeb.LandscapeLive`, which draws no object's frame (D-230) and keeps its own
  header and switcher. Mitigation: their words say where they go.
- Neutral: an environment's switcher shows no state today, and this decision adds none. The tab
  Logs keeps its own row of environments.

### Confirmation

- A test for each of the seven pages: `#object-header` is the same on the page as on its tab's list
  (the path, and the object's name in its `h1`), the tab it is under is active, and the level's
  line holds the link back and the level's name, with `#object-switcher` where it has siblings.
  For the application: `test/ehos_web/live/application_frame_live_test.exs`; for the installation:
  `test/ehos_web/live/installation_frame_test.exs`; for a promotion and a deployment's domain:
  their own LiveView tests.
- A test that the browser's title of an environment's page is "production · books".
- `docs/DESIGN.md`, "The console's layout", states the rule, and `docs/console-map.md` no longer
  says "with a switcher in its header" for a level under a tab.
- Before the pull request merges, the user tries the flow from Environments to an environment and
  between environments in the local console.

## Pros and cons of the options

### Inside its tab

- Good, because the object's header and tabs are the same on every page of the object.
- Good, because the full list and the switcher both stay.
- Bad, because it needs public components in `ehos_design`, and a release, before the change.

### The tab opens on its first level

- Good, because a person reaches production in one click less.
- Bad, because the list of ephemeral environments, with what runs and when each expires, moves into
  a menu that a person must open.
- Bad, because it gives no rule for a promotion or a deployment's domain, which have no list to
  open on.

### The level as the last part of the path

- Good, because the path shows where the level is.
- Bad, because the title still changes from the object to the level on a click, which is the
  problem the user found.

### Keep D-223, and explain the move

- Good, because it changes the fewest pages.
- Bad, because the header still changes on a click, and a tab still leaves the level without a
  sign.

## More information

Decided in the user's review of the console on 16 December 2026, after
[#2563](https://github.com/EmpoweredHouse/eh-os/issues/2563) merged an application's builds and
releases into the tab Promotions. [#2591](https://github.com/EmpoweredHouse/eh-os/issues/2591) builds
it.

The record was red-teamed before it was given to the user: one round, a red and a blue reader,
each finding checked in the code. Every finding changed the record, except one: the claim that
`docs/DESIGN.md` has no rule about what sits above the tabs, which its "A sentence about a tab
sits under the row of tabs" disproves.

Revisit when a level gets levels of its own beyond a deployment's domain: this record gives one
line under the tabs, with a link to the page above, not one line per level.
