---
status: rejected
date: 2026-10-21
decision-makers: [Emil]
consulted: []
---

# D-130 · The cluster tests load a console page in a headless Chromium driven by Playwright, to show it raises no content security policy violation

Rejected by the user on 21 October 2026, after it was built and ran on the cluster (#820, #839):
the browser, Playwright and the tooling that installs them are more than the check is worth. What
the closing test must show is that EHOS takes, reads, keeps and joins the documents, which the API
and `ehosctl` show; the console's page and its policy are checked by hand in a browser. The record
stays, as rejected, with the options and what was learned building it.

## Context and problem statement

The console's landscape page (Stage 16, step 6, #799) draws the graph with a script that the page
fetches only when it draws: the console's bundle imports eh-os-contract's drawing code as a chunk
of its own, and a LiveView hook runs it (D-123). The console's content security policy is
`default-src 'self'`. A violation of it does not break a request; it breaks what the browser runs:
a refused chunk, an inline style the drawing code sets, an `eval`. Only a browser that runs the
page's JavaScript raises one.

`docs/TESTING.md` closes Stage 16 with "the console's landscape page raises no violation of its
content security policy". No test in eh-os runs JavaScript today. The page tests check the policy
header and that what the page names is same-origin; step 6 checked the canvas in a browser by
hand. The closing test (#820) needs a browser that loads the page from the local cluster, over its
own CA, signed in, and says whether anything on it violated the policy, including what the lazily
loaded chunk does after the page has loaded.

## Decision drivers

- **It must catch every violation the page raises,** the lazily loaded chunk's included, not only
  those before the page's load event.
- **The certificate check stays on,** narrowed to the cluster's CA, not turned off.
- **A standard, maintained tool** (AGENTS.md), run the same way on a developer's Mac and in the
  Cluster job, pinned as eh-os pins its other tools, with Mix as the only entry point (D-27).
- **Little added to CI's time and to the cluster tests' setup.**

## Considered options

1. **Playwright's Chromium, driven from ExUnit with `playwright_ex`.**
2. **Wallaby with ChromeDriver.**
3. **A static check** of the policy header and of what the page names, with the browser check made
   by hand at each stage that changes the page.

## Decision outcome

*As proposed and built before the record was rejected; nothing of it is in the repository.*

Chosen option: **"Playwright's Chromium, driven from ExUnit with `playwright_ex`"**, because it is
the only one that registers a `securitypolicyviolation` listener before the page's own scripts run
(`BrowserContext.add_init_script`), so a violation is caught wherever it comes from, the chunk
imported after load included. The user chose a real browser over the static check on 21 October
2026 (#820).

How it is set up:

- **Playwright** (`playwright`, from npm) is pinned in `tools/playwright/package.json` and its lock
  file, as markdownlint is in `tools/markdownlint/`, and installed into `_build` with `npm ci` by a
  Mix task, which also installs its Chromium. Node.js is the one `.tool-versions` already names.
- **`playwright_ex`** is a dependency in `:test` alone, pinned by `mix.lock`. A test uses it
  directly, not through `phoenix_test_playwright`, whose model is an endpoint in the test's own
  process; the cluster's console is a server elsewhere.
- **The certificate check is narrowed, not turned off:** the test first connects to the console
  itself and verifies the certificate it serves against the cluster's CA and its name, then starts
  Chromium with `--ignore-certificate-errors-spki-list` naming that certificate's public key
  alone. The CA's own key cannot be named there: Chromium matches the list against a chain it has
  built, and with the cluster's CA in no store it builds none past the certificate served (found
  on 21 October 2026, #820). The browser context keeps `bypass_csp` off.
- **A test signs in as a person does,** through EHOS's log-in page, and the browser gets the
  session's cookie.
- **The assertion is the listener's list:** empty once the canvases are drawn.

### Consequences

*As they were expected; with the record rejected, none of them holds.*

- Good, because the closing test proves what `docs/TESTING.md` asks, in the browser engine most
  people use, against the page as the cluster serves it.
- Good, because the same browser can later check other pages that run scripts, at no new cost.
- Bad, because a second Node.js tool comes in, and the Cluster job downloads Playwright's Chromium,
  some hundreds of megabytes. Mitigation: the download is cached by Playwright's version, and only
  the tests that use the browser need it.
- Bad, because `playwright_ex` is before 1.0 and released about monthly, with breaking changes
  between minor versions. Mitigation: `mix.lock` pins it, Playwright is pinned by its lock file,
  and its use is kept to a few calls in one test support module.
- Bad, because a violation raised inside a Web Worker fires on the worker, not on the document, and
  the listener does not see it. The console starts no worker today; the support module's
  documentation says so.
- Neutral: the pinned key is accepted by Chromium whatever the certificate around it says. It is
  the key of a certificate the test verified a moment before against the cluster's CA and name,
  and the browser lives only as long as the test.

### Confirmation

*As it was to be shown; with the record rejected, the console's page and its policy are checked by
hand in a browser (`docs/TESTING.md`, Stage 16's row), and no test confirms them.*

Stage 16's closing test (#820): the landscape page raises no violation of the console's content
security policy (`docs/TESTING.md`, Stage 16's row). The listener is shown to work in the same
run: on the same page, the test then adds an inline script, which the policy refuses, and expects
exactly one violation, so an empty list cannot come from a listener that never ran.

## Pros and cons of the options

### Playwright's Chromium, driven with `playwright_ex`

- Good, because an init script runs before the page's scripts, in every document of the context.
- Good, because Playwright installs a browser matched to its own version: nothing on the machine
  has to match a separate driver.
- Good, because `playwright_ex` is maintained (0.15.0 on 17 October 2026, monthly releases) and is
  what `phoenix_test_playwright` builds on.
- Bad, because it adds Node.js tooling and a browser download, and a library before 1.0.

### Wallaby with ChromeDriver

- Good, because it needs no Node.js, and GitHub's `ubuntu-24.04` image carries a matched Chrome and
  ChromeDriver.
- Bad, because its JavaScript error check raises only for entries whose source is `javascript`
  (`Wallaby.Chrome.Logger`); a policy violation's source is `security`, which it drops. The test
  would read and filter the browser's log itself.
- Bad, because it reads the log only after each command it sends, and has no script that runs
  before the page's, so a violation the chunk raises after the last command is missed.
- Bad, because on a Mac, Chrome updates itself and the ChromeDriver installed beside it stops
  matching.

### A static check

- Good, because it needs nothing new.
- Bad, because it does not run the page's JavaScript, which is where a violation happens: it shows
  what the page names, not what the drawing code does. The stage's row in `docs/TESTING.md` would
  hold only by hand.

## More information

Decided under [#820](https://github.com/EmpoweredHouse/eh-os/issues/820), Stage 16's closing
test.

- `playwright_ex`: <https://hex.pm/packages/playwright_ex>; Playwright: <https://playwright.dev>.
- Wallaby's log handling:
  <https://github.com/elixir-wallaby/wallaby/blob/main/lib/wallaby/chrome/logger.ex>.
- How the console loads the graph's chunk: [D-123](0123-ehos-takes-each-application-s-domain-graph-documents-with-its-deployment-and-joins-them-into-a-landscape-when-someone-reads-it.md)
  and [#799](https://github.com/EmpoweredHouse/eh-os/issues/799).

Revisit if a console page's script comes to matter enough that checking it by hand at each stage
is not enough.
