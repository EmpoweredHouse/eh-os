# EHOS's API and `ehosctl`

`ehosctl` has two planes: the governed plane, how a person does from a terminal what the console
and EHOS's API let them do, and the platform plane, how the installation administrator makes a
server and installs and upgrades EHOS, which no route of the API offers
([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
To keep the governed plane in step with the API, every route of EHOS's API, `/api/v1`, names here
the `ehosctl` command that calls it, or the ehos-tools issue that will add one. A test
(`test/ehos_web/ehosctl_routes_test.exs`) reads this table and the router, and fails when a route
has no row or a row names no route. So a pull request that adds or changes a route says which
command uses it, or opens the issue for one in the same session (`AGENTS.md`, "Rules that are easy
to break").

A row names a command as `` `ehosctl …` ``, or an issue as `EmpoweredHouse/ehos-tools#N` while the
command does not exist yet. A route no person uses through a terminal says why, in
words, starting with "None:".

| Method | Route | `ehosctl` |
| --- | --- | --- |
| GET | /api/v1 | `ehosctl versions`, and any command when this installation lacks its route |
| GET | /api/v1/applications/:name/versions | `ehosctl apps show`; `ehosctl apps review` to find a version given by a short digest; `ehosctl verify` in the repository of a utility service, to refuse the name when its `kind` is `application` (D-175, EmpoweredHouse/ehos-tools#917, in no ehosctl release yet) |
| POST | /api/v1/applications/:name/builds | `ehosctl builds register` (ehosctl 0.28.0, EmpoweredHouse/ehos-tools#498), which the template's CI calls on a pull request and on `main` (EmpoweredHouse/ehos-tools#569, in no `ehos_app` release yet) |
| GET | /api/v1/applications/:name/builds | `ehosctl builds list` (ehosctl 0.28.0, EmpoweredHouse/ehos-tools#498) |
| GET | /api/v1/applications/:name/builds/:id/openapi | `ehosctl builds openapi`, which downloads a utility service's OpenAPI file (EmpoweredHouse/ehos-tools#917, in no ehosctl release yet) |
| GET | /api/v1/applications/:name/promotions | EmpoweredHouse/ehos-tools#246, `ehosctl promotions` |
| POST | /api/v1/applications/:name/promotions | EmpoweredHouse/ehos-tools#246, `ehosctl promote`, with a reason for breaking readers on purpose (D-132) |
| GET | /api/v1/promotions | EmpoweredHouse/ehos-tools#246, `ehosctl promotions --waiting` |
| GET | /api/v1/promotions/:id | EmpoweredHouse/ehos-tools#246, `ehosctl promotions show`, and `ehosctl approve` before it asks |
| POST | /api/v1/promotions/:id/approve | EmpoweredHouse/ehos-tools#246, `ehosctl approve` |
| POST | /api/v1/promotions/:id/refuse | EmpoweredHouse/ehos-tools#246, `ehosctl refuse` |
| POST | /api/v1/promotions/:id/withdraw | EmpoweredHouse/ehos-tools#246, `ehosctl promote --withdraw` |
| GET | /api/v1/applications/:name/environments/:environment/deployments | EmpoweredHouse/ehos-tools#150, for `ehosctl deploy` to follow its deployment; `ehosctl apps history` (EmpoweredHouse/ehos-tools#366) |
| GET | /api/v1/applications/:name/environments/:environment/logs | EmpoweredHouse/ehos-tools#223, `ehosctl logs` |
| GET | /api/v1/applications/:name/environments/:environment/logs/tail | EmpoweredHouse/ehos-tools#223, `ehosctl logs --follow` |
| POST | /api/v1/applications/:name/environments/:environment/sessions | EmpoweredHouse/ehos-tools#924, `ehosctl db connect` and `ehosctl db tunnel`; its answer names the schema of the application, which `ehosctl` sets as `search_path`, and says in `ends_with_role_binding` whether the end of a role binding in production sets the session's end, which `ehosctl` says from 0.52.0 on (EmpoweredHouse/ehos-tools#1164) |
| GET | /api/v1/applications/:name/environments/:environment/sessions | EmpoweredHouse/ehos-tools#924, `ehosctl db sessions` |
| GET | /api/v1/sessions | EmpoweredHouse/ehos-tools#924, `ehosctl db sessions --mine` |
| GET | /api/v1/sessions/:id | EmpoweredHouse/ehos-tools#924, for `ehosctl db connect` to show a session that is opening; its answer names the schema of the application, as the answer that opens it does |
| DELETE | /api/v1/sessions/:id | EmpoweredHouse/ehos-tools#924, `ehosctl db end`, and `ehosctl db connect` when `psql` exits |
| GET | /api/v1/data-ca | EmpoweredHouse/ehos-tools#924, `ehosctl login`, which keeps the data CA ([D-179](adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md)) |
| GET | /api/v1/me/github-accounts | `ehosctl github list`, which reads every page; EmpoweredHouse/ehos-tools#1599 follows the pages |
| DELETE | /api/v1/me/github-accounts/:id | `ehosctl github remove` |
| POST | /api/v1/me/github-accounts/attempts | EmpoweredHouse/ehos-tools#1581, `ehosctl github link`, which opens the console's page that the answer gives in the browser |
| GET | /api/v1/me/github-accounts/attempts/:id | EmpoweredHouse/ehos-tools#1581, `ehosctl github link`, which reads how its attempt ended |
| GET | /api/v1/github-accounts | `ehosctl people github list` |
| DELETE | /api/v1/github-accounts/:id | `ehosctl people github remove` |
| GET | /api/v1/applications/:name/deployment-trusts | `ehosctl trusts list` |
| POST | /api/v1/applications/:name/deployment-trusts | `ehosctl trusts add` |
| DELETE | /api/v1/applications/:name/deployment-trusts/:id | `ehosctl trusts remove` |
| GET | /api/v1/applications/:name/environments/:environment/secrets | `ehosctl secrets list` |
| PUT | /api/v1/applications/:name/environments/:environment/secrets/:secret | `ehosctl secrets set`, `secrets rotate` |
| DELETE | /api/v1/applications/:name/environments/:environment/secrets/:secret | `ehosctl secrets delete` |
| GET | /api/v1/applications/:name/templates/:template/secrets | `ehosctl secrets list --template` |
| PUT | /api/v1/applications/:name/templates/:template/secrets/:secret | `ehosctl secrets set --template`, `secrets rotate --template` |
| DELETE | /api/v1/applications/:name/templates/:template/secrets/:secret | `ehosctl secrets delete --template` |
| GET | /api/v1/applications/:name/templates/:template/role-entries | `ehosctl env template role-entry list` (D-161, EmpoweredHouse/ehos-tools#836) |
| POST | /api/v1/applications/:name/templates/:template/role-entries | `ehosctl env template role-entry set` (D-161, EmpoweredHouse/ehos-tools#836) |
| DELETE | /api/v1/applications/:name/templates/:template/role-entries/:id | `ehosctl env template role-entry remove` (D-161, EmpoweredHouse/ehos-tools#836) |
| GET | /api/v1/applications/:name/templates/:template/service-entries | `ehosctl env template service-entry list` (D-188, EmpoweredHouse/ehos-tools#1008) |
| POST | /api/v1/applications/:name/templates/:template/service-entries | `ehosctl env template service-entry set` (D-188, EmpoweredHouse/ehos-tools#1008) |
| DELETE | /api/v1/applications/:name/templates/:template/service-entries/:service | `ehosctl env template service-entry remove` (D-188, D-190, EmpoweredHouse/ehos-tools#1008) |
| PUT | /api/v1/applications/:name/templates/:template/service-entries/:service/application | `ehosctl env template service-entry agree` (D-188, EmpoweredHouse/ehos-tools#1008) |
| DELETE | /api/v1/applications/:name/templates/:template/service-entries/:service/application | `ehosctl env template service-entry withdraw` (D-188, EmpoweredHouse/ehos-tools#1008) |
| GET | /api/v1/applications/:name/templates/:template/people | `ehosctl env template people show` (D-161, EmpoweredHouse/ehos-tools#836); the two parts of an agreement (D-259) are EmpoweredHouse/ehos-tools#1800, in no ehosctl release yet |
| POST | /api/v1/applications/:name/templates/:template/people | `ehosctl env template people agree` (D-161, EmpoweredHouse/ehos-tools#836); the two parts of an agreement (D-259) are EmpoweredHouse/ehos-tools#1800, in no ehosctl release yet |
| DELETE | /api/v1/applications/:name/templates/:template/people | `ehosctl env template people withdraw` (D-161, EmpoweredHouse/ehos-tools#836) |
| GET | /api/v1/applications/:name/environments/:environment/sign-in | `ehosctl apps sign-in list` |
| POST | /api/v1/applications/:name/environments/:environment/sign-in/:client | `ehosctl apps sign-in agree` |
| DELETE | /api/v1/applications/:name/environments/:environment/sign-in/:client | `ehosctl apps sign-in withdraw` |
| POST | /api/v1/applications/:name/environments/:environment/people | `ehosctl people agree`; the two parts of an agreement (D-259) are EmpoweredHouse/ehos-tools#1800, in no ehosctl release yet |
| DELETE | /api/v1/applications/:name/environments/:environment/people | `ehosctl people withdraw` |
| POST | /api/v1/applications/:name/environments/:environment/mail | `ehosctl mail agree` |
| DELETE | /api/v1/applications/:name/environments/:environment/mail | `ehosctl mail withdraw` |
| GET | /api/v1/applications/:name/environments/:environment/services | `ehosctl services list` (EmpoweredHouse/ehos-tools#923, in no ehosctl release yet) |
| POST | /api/v1/applications/:name/environments/:environment/callers/:caller | `ehosctl services agree` (EmpoweredHouse/ehos-tools#923, in no ehosctl release yet) |
| DELETE | /api/v1/applications/:name/environments/:environment/callers/:caller | `ehosctl services withdraw` (EmpoweredHouse/ehos-tools#923, in no ehosctl release yet) |
| POST | /api/v1/applications/:name/environments/:environment/services/:service | `ehosctl services agree-hosts` (EmpoweredHouse/ehos-tools#934, in no ehosctl release yet) |
| DELETE | /api/v1/applications/:name/environments/:environment/services/:service | `ehosctl services withdraw-hosts` (EmpoweredHouse/ehos-tools#934, in no ehosctl release yet) |
| GET | /api/v1/applications/:name/versions/:digest/review | `ehosctl apps review` |
| POST | /api/v1/applications/manifests | `ehosctl apps register`; given a utility service's `ehos.yaml`, it writes the manifest itself and sends that (EmpoweredHouse/ehos-tools#917, in no ehosctl release yet) |
| GET | /api/v1/audit | `ehosctl audit`; `where` and `outcome` from `--app`, `--env` and `--outcome` (EmpoweredHouse/ehos-tools#1617, in no ehosctl release yet) |
| POST | /api/v1/deployments | `ehosctl deploy`; with the application's graph documents, its domains', contracts' and process modules' (D-134), EmpoweredHouse/ehos-tools#361; `ehosctl deploy --build` names a build and `--bundle` sends a bundle's files (D-146), EmpoweredHouse/ehos-tools#498; `ehosctl deploy --build --create-env` first makes the ephemeral environment it deploys to when there is none, as the deploy page does (D-156, ehosctl 0.36.0, EmpoweredHouse/ehos-tools#780) |
| POST | /api/v1/deployments/preview | `ehosctl deploy --preview` |
| POST | /api/v1/ehos-yaml/check | `ehosctl verify` |
| GET | /api/v1/environments | `ehosctl env list` |
| POST | /api/v1/environments | `ehosctl env create`; an ephemeral one with `--app`, `--template` and `--ttl` (D-98); `ehosctl deploy --build --create-env`; at the count, both list the environments that hold it, and `--json` gives them with the refusal's code (D-156, ehosctl 0.36.0, EmpoweredHouse/ehos-tools#780); `--no-role-bindings` on both sends `template_entries: false` (D-161, EmpoweredHouse/ehos-tools#836) |
| DELETE | /api/v1/environments/:name | `ehosctl env remove`, which sends as `confirm` the name typed when asked on a terminal, or given as `--confirm` (D-100) |
| POST | /api/v1/environments/:name/extend | `ehosctl env extend` |
| POST | /api/v1/environments/:name/parked | `ehosctl env parked deliver` and `ehosctl env parked drop`: a message that an application did not take (D-216, EmpoweredHouse/ehos-tools#1415, ehosctl 0.65.0); its `parked_id`, the message chosen, EmpoweredHouse/ehos-tools#1482 |
| GET | /api/v1/environments/:name | `ehosctl env show`, `ehosctl env quota show` (D-143); `ehosctl deploy --build --create-env`, to find whether the environment exists (ehosctl 0.36.0); its `events_taken`, how each application takes its events, `ehosctl env show` (EmpoweredHouse/ehos-tools#1412, in no ehosctl release yet); its `events_parked`, the messages parked there, `ehosctl env parked list` (EmpoweredHouse/ehos-tools#1415, ehosctl 0.65.0); why a request waits, `waiting`, EmpoweredHouse/ehos-tools#1487 |
| PATCH | /api/v1/environments/:name | `ehosctl env quota set` and `clear`: an environment's own quota and limits (D-143) |
| GET | /api/v1/environments/:name/landscape | EmpoweredHouse/ehos-tools#361, for `ehosctl landscape`; its `events`, EmpoweredHouse/ehos-tools#1220, from `ehosctl` 0.56.0 |
| GET | /api/v1/landscape/environments | EmpoweredHouse/ehos-tools#546, for `ehosctl landscape` without `--env`: the environments whose landscape the caller may read, as the console's landscape page offers them |
| GET | /api/v1/environments/:name/events | EmpoweredHouse/ehos-tools#1212, for a command that lists the integration events in force in an environment: what each application the caller may see there publishes and subscribes to |
| GET | /api/v1/applications/:name/deployments/:id/graph | `ehosctl graph` (D-134) |
| GET | /api/v1/applications/:name/deployments/:id/graph/:kind/:ref | `ehosctl graph --domain`, `--contract` or `--process` (D-134) |
| GET | /api/v1/environment-templates | `ehosctl env template list`; its `secret_defaults`, EmpoweredHouse/ehos-tools#470 |
| POST | /api/v1/environment-templates | `ehosctl env template create` |
| GET | /api/v1/environment-templates/:name | `ehosctl env template show`; its `secret_defaults`, EmpoweredHouse/ehos-tools#470 |
| PATCH | /api/v1/environment-templates/:name | `ehosctl env template update` |
| DELETE | /api/v1/environment-templates/:name | `ehosctl env template remove` |
| POST | /api/v1/environment-templates/:name/bindings | `ehosctl env template bind` |
| DELETE | /api/v1/environment-templates/:name/bindings/:kind | `ehosctl env template unbind` |
| POST | /api/v1/environments/:name/bindings | `ehosctl env bind` |
| DELETE | /api/v1/environments/:name/bindings/:id | `ehosctl env unbind` |
| DELETE | /api/v1/environments/:name/bindings/:id/data-ready | `ehosctl env start-without-data` |
| GET | /api/v1/installation | `ehosctl status`; a lowered `database_channel_binding` in EmpoweredHouse/ehos-tools#1669, in no ehosctl release yet |
| GET | /api/v1/installation/domain | EmpoweredHouse/ehos-tools#832, `ehosctl status domain`, which exits 1 while a record is not right (D-162) |
| POST | /api/v1/installation/domain/check | EmpoweredHouse/ehos-tools#832, `ehosctl status domain --check` (D-162) |
| GET | /api/v1/installation/second-factor-requirement | `ehosctl second-factor show` (D-257, in no ehosctl release yet); whom it covers after the Enterprise license ends, EmpoweredHouse/ehos-tools#1897 |
| PUT | /api/v1/installation/second-factor-requirement | `ehosctl second-factor require --from DAY` (D-257, in no ehosctl release yet); whom it covers after the Enterprise license ends, EmpoweredHouse/ehos-tools#1897 |
| DELETE | /api/v1/installation/second-factor-requirement | `ehosctl second-factor off` (D-257, in no ehosctl release yet) |
| GET | /api/v1/domains | EmpoweredHouse/ehos-tools#853, `ehosctl domains`, which exits 1 while a domain is not active (D-155); `?application=<name>` lists the domains of one application, EmpoweredHouse/ehos-tools#1656, `ehosctl domains --app <application>` |
| POST | /api/v1/domains | EmpoweredHouse/ehos-tools#853, `ehosctl domains map <domain> --app <application> --env <environment> [--entry <entry>]` (D-155) |
| GET | /api/v1/domains/:name | EmpoweredHouse/ehos-tools#853, `ehosctl domains show` (D-155) |
| DELETE | /api/v1/domains/:name | EmpoweredHouse/ehos-tools#853, `ehosctl domains remove` (D-155) |
| GET | /api/v1/assistant-clients | `ehosctl assistant-clients` (ehosctl 0.67.0, D-214), which lists the known AI assistants from ehosctl 0.69.0 (D-219) |
| POST | /api/v1/assistant-clients | `ehosctl assistant-clients add <name-or-url> [--on-computer]` (ehosctl 0.67.0; a name from 0.69.0, D-219) |
| DELETE | /api/v1/assistant-clients/:id | `ehosctl assistant-clients remove <url>`, which finds the id by its URL (ehosctl 0.67.0, D-214) |
| GET | /api/v1/ei-recipients | `ehosctl ei-recipients` (D-EI, in no ehosctl release yet) |
| POST | /api/v1/ei-recipients | `ehosctl ei-recipients add <name> --key-file <path> [--expires-in-days N]`, which writes the key file with mode 0600 and prints nothing of it (D-EI, in no ehosctl release yet) |
| DELETE | /api/v1/ei-recipients/:id | `ehosctl ei-recipients remove <name>`, which finds the id by its name (D-EI, in no ehosctl release yet) |
| POST | /api/v1/ei-recipients/:id/keys | `ehosctl ei-recipients keys add <name> --key-file <path> [--expires-in-days N]` (D-EI, in no ehosctl release yet) |
| DELETE | /api/v1/ei-recipients/:id/keys/:kid | `ehosctl ei-recipients keys remove <name> <kid>` (D-EI, in no ehosctl release yet) |
| GET | /api/v1/ei-exports | `ehosctl ei-exports` (D-EI, in no ehosctl release yet) |
| GET | /api/v1/ei-pseudonym-key | `ehosctl ei-recipients pseudonym-key` (D-EI, in no ehosctl release yet) |
| POST | /api/v1/ei-pseudonym-key | `ehosctl ei-recipients pseudonym-key accept <fingerprint>` (D-EI, in no ehosctl release yet) |
| GET | /api/v1/license | `ehosctl license show` (D-212); EmpoweredHouse/ehos-tools#1801 adds the line of the Enterprise features and whether each is on (D-247), and EHOS's #2924 the warning and the lapses, which `ehosctl` prints with the end and the days left (D-247, EmpoweredHouse/ehos-tools#1809) |
| POST | /api/v1/license | `ehosctl license install <file>` (D-212) |
| POST | /api/v1/license/register | `ehosctl license register`, which shows the code and waits for the license (D-212) |
| POST | /api/v1/license/refresh | `ehosctl license refresh` (D-212) |
| PUT | /api/v1/license/report | `ehosctl license report on`, `ehosctl license report off` (D-212) |
| POST | /api/v1/license/enterprise-page | EmpoweredHouse/ehos-tools#1718, `ehosctl license request-enterprise`, which prints the address of the license server's page; ehosctl 0.74.0 still calls the route it replaced, which EHOS no longer has (D-251) |
| GET | /api/v1/me/activity | `ehosctl activity` |
| GET | /api/v1/me/agents | `ehosctl agents list` |
| POST | /api/v1/me/agents | `ehosctl agents create` |
| GET | /api/v1/me/applications | `ehosctl apps`, `ehosctl call`, `ehosctl credential` |
| GET | /api/v1/me/roles | `ehosctl roles`, which says when a role binding to a production environment's data ends, `expires_at`, from ehosctl 0.52.0 on (D-203, EmpoweredHouse/ehos-tools#1164) |
| GET | /api/v1/me/terminals | `ehosctl terminals` |
| DELETE | /api/v1/me/terminals/:id | `ehosctl terminals sign-out` |
| GET | /api/v1/me/assistant-sign-ins | `ehosctl assistants` (ehosctl 0.66.0) |
| DELETE | /api/v1/me/assistant-sign-ins/:id | `ehosctl assistants end` (ehosctl 0.66.0) |
| GET | /api/v1/me/assistants | `ehosctl assistants`, which shows the MCP server's addresses before the sign-ins (ehosctl 0.69.0, EmpoweredHouse/ehos-tools#1495) |
| GET | /api/v1/people-agreements | `ehosctl people agreements`; the two parts of an agreement (D-259) are EmpoweredHouse/ehos-tools#1800, in no ehosctl release yet |
| GET | /api/v1/mail-agreements | `ehosctl mail agreements` |
| GET | /api/v1/people | `ehosctl people list`; `people show`, `rename`, `disable` and `enable` to find a person named by email. None for `in=application`: it is the list of an application, and whoever manages role bindings lists those people already (D-259). None for `capability`, which goes only with it |
| POST | /api/v1/people/capability-checks | None: only an application's workload may ask it, with its own credential, and `ehosctl` acts as a person (D-259) |
| POST | /api/v1/people | `ehosctl people invite` |
| GET | /api/v1/people/:id | `ehosctl people show` |
| PATCH | /api/v1/people/:id | `ehosctl people rename` |
| POST | /api/v1/people/:id/disable | `ehosctl people disable` |
| POST | /api/v1/people/:id/enable | `ehosctl people enable` |
| POST | /api/v1/people/:id/password-reset | `ehosctl people reset-password` (D-163, EmpoweredHouse/ehos-tools#844), which sends a person who has not joined a new invitation link (EmpoweredHouse/eh-os#2519) |
| POST | /api/v1/people/:id/invitation-resend | `ehosctl people resend-invitation` (D-207, eh-os#1470) |
| POST | /api/v1/people/:id/mailbox-codes | EmpoweredHouse/ehos-tools#1762, `ehosctl people mailbox-code` (D-257, eh-os#2778) |
| DELETE | /api/v1/people/:id/second-factors | `ehosctl people remove-second-factors` (D-257, EmpoweredHouse/ehos-tools#1781, in no ehosctl release yet) |
| POST | /api/v1/people/:id/second-factor-count | `ehosctl people allow-codes` (D-257, EmpoweredHouse/ehos-tools#1781, in no ehosctl release yet) |
| DELETE | /api/v1/people/:id/terminals | `ehosctl people sign-out` |
| GET | /api/v1/platform/logs | EmpoweredHouse/ehos-tools#223, `ehosctl logs --platform` |
| GET | /api/v1/platform/logs/tail | EmpoweredHouse/ehos-tools#223, `ehosctl logs --platform --follow` |
| GET | /api/v1/platform/security-logs | EmpoweredHouse/ehos-tools#1681, `ehosctl logs --security` |
| GET | /api/v1/platform/security-logs/tail | EmpoweredHouse/ehos-tools#1681, `ehosctl logs --security --follow` |
| GET | /api/v1/resources | `ehosctl resources list` |
| GET | /api/v1/resources/:name | `ehosctl resources show`, `ehosctl resources check` (EmpoweredHouse/ehos-tools#992) |
| POST | /api/v1/resources/:name/classify | `ehosctl resources classify` |
| GET | /api/v1/role-bindings | `ehosctl role-bindings list`, which shows the end and the reason of a role binding to a production environment's data, `expires_at` and `reason`, from ehosctl 0.52.0 on (D-203, EmpoweredHouse/ehos-tools#1164) |
| POST | /api/v1/role-bindings | `ehosctl role-bindings bind`; `duration` and `reason`, for a role binding to a production environment's data, are its `--for` and `--reason`, from ehosctl 0.52.0 on (D-203, EmpoweredHouse/ehos-tools#1164) |
| DELETE | /api/v1/role-bindings/:id | `ehosctl role-bindings unbind` |
| GET | /api/v1/role-bindings/principals | `ehosctl role-bindings bind`, to find whom a name means |
| GET | /api/v1/role-bindings/roles | `ehosctl role-bindings roles` |
| POST | /api/v1/mail | None: an application's workload calls it with its own credential, never a person or `ehosctl` ([mail-api.md](mail-api.md), D-140) |
| POST | /api/v1/role-bindings/grants | None: an application's workload calls it with a person's credential it exchanged, never `ehosctl` ([grants-api.md](grants-api.md), D-112) |
| DELETE | /api/v1/role-bindings/grants/:person/:role | None: as the grant ([grants-api.md](grants-api.md), D-112) |
| * | /api/v1/*path | None: the last route, which refuses a path the API does not have as `no_route` |

The routes at `/api/…` answer as these through 0.5 and are not listed: they are the same routes
([releases.md](releases.md)).

## The console's actions

Every action a person takes in the console, as the audit record names it (`Ehos.Audit.actions/0`),
is done through the API by the route named here, so that the same request is refused with the same
audit record whichever way it comes (P-4, `docs/TESTING.md`). An action the API does not offer says
why, starting with "None:", or names the issue that adds its route or makes its record the same. A
test
(`test/ehos_web/console_actions_test.exs`) reads this table and `Ehos.Audit.actions/0`, and fails
when an action has no row, a row names no action, or a route named here is not the router's.

| Action | Through the API |
| --- | --- |
| agent.create | `POST /api/v1/me/agents` |
| api.call | None: the record of a call to the API itself |
| assistant_client.add | `POST /api/v1/assistant-clients` (D-214) |
| assistant_client.read | `GET /api/v1/assistant-clients`, recorded only when refused |
| assistant_client.remove | `DELETE /api/v1/assistant-clients/:id` (D-214) |
| audit.read | `GET /api/v1/audit` |
| credential.assistant_exchange | None: the `mcp` role exchanges a person's assistant token on the governance plane's internal listener, which no person and no `ehosctl` reaches ([D-214](adr/0214-a-person-reaches-applications-from-an-ai-assistant-through-one-mcp-server-ehos-runs-signed-in-as-themselves-with-a-fixed-set-of-tools-over-what-each-application-opens-to-assistants.md), #2082) |
| credential.exchange | None: an application's workload exchanges a signed-in person's credential at `POST /oauth/token` to grant a role through the application, which `ehosctl` does not do ([D-112](adr/0112-a-role-may-grant-roles-of-its-own-application-that-its-contract-names-and-ehos-checks-it-on-the-person-s-credential.md), #736); `ehosctl role-bindings list` shows the bindings granted, as #798 decided |
| credential.issue | `POST /oauth/token`: a terminal's credential for an application is a renewal of its sign-in ([D-89](adr/0089-ehosctl-signs-a-person-in-as-a-public-client-through-a-loopback-redirect-and-gets-each-credential-by-renewal.md)); its refusal is recorded otherwise than the console's, EmpoweredHouse/eh-os#376 |
| build.expire | None: the governance plane's own decision, removing a build no deployment names after 30 days or past its ref's 50 newest ([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)) |
| build.read | `GET /api/v1/applications/:name/builds` and `GET /api/v1/applications/:name/builds/:id/openapi`, recorded only when refused; the application's Promotions tab and the deploy page of a build read the same and record a refusal the same way |
| build.register | `POST /api/v1/applications/:name/builds` ([D-146](adr/0146-a-build-is-a-record-of-its-own-registered-by-ci-with-the-commit-it-came-from-a-deployment-names-a-build-and-a-promotion-s-review-links-to-what-changed.md)) |
| data.session.end | `DELETE /api/v1/sessions/:id`; an end at its time, by the wait for its role, by the cluster not taking its object, by a deployment or by the data gateway's check finding its person no longer may (`revoked`, [D-179](adr/0179-ehosctl-reaches-the-data-gateway-at-data-host-with-one-websocket-per-connection-proving-its-session-with-a-self-signed-p-256-certificate-for-the-key-it-sent.md)) is EHOS's own, recorded with the reason ([D-116](adr/0116-a-person-reaches-an-application-s-database-through-a-session-ehos-decides-with-a-role-of-their-own-that-openbao-makes-and-drops-over-a-tunnel-through-ehos-s-api.md)) |
| data.session.open | `POST /api/v1/applications/:name/environments/:environment/sessions` |
| data.session.read | `GET /api/v1/applications/:name/environments/:environment/sessions`, `GET /api/v1/sessions/:id`, recorded only when refused |
| data.session.tunnel | None: the data gateway asks the governance plane's internal listener when `ehosctl db connect` or `db tunnel` opens a tunnel, recorded only when refused ([D-195](adr/0195-a-refused-tunnel-to-a-data-session-is-recorded-up-to-60-a-minute-for-each-session-and-an-id-that-names-no-session-as-d-193-records-a-name-that-is-not.md)) |
| deployment.deploy | `POST /api/v1/deployments`; a build deployed from the deploy page, opened from the application's Promotions tab, with `build=<id>` (D-146) |
| deployment.preview | `POST /api/v1/deployments/preview` |
| deployment.read | `GET /api/v1/applications/:name/environments/:environment/deployments`, `GET /api/v1/landscape/environments` for a caller who holds `ehos.application.deploy` and `ehos.application.register` nowhere, and `GET /api/v1/environments/:name/landscape` and the console's `/landscape?environment=:name`, to which `/environments/:name/landscape` leads, for a caller who may see no application there (#791, #799, #1079); the console's application page never refuses a read of deployments, since it offers only the environments where the person may read them (`Deployments.visible_environments/2`) |
| deployment.rotate | None: the consequence of `secret.set` for each deployment given the secret unpinned ([D-99](adr/0099-the-values-of-secrets-people-supply-are-kept-in-openbao-in-the-installation-written-by-the-governance-plane-and-read-by-the-operator.md)) |
| deployment_identity.exchange | `POST /oauth/token` with RFC 8693's token exchange: GitHub Actions' token for a deployment identity's credential, which `ehosctl` asks in a GitHub Actions job at the installation `EHOSCTL_URL` names ([T-18](https://github.com/EmpoweredHouse/ehos-tools/blob/main/docs/adr/0018-in-a-github-actions-job-ehosctl-talks-to-the-installation-ehosctl-url-names-and-exchanges-the-job-s-token-for-each-credential-keeping-nothing.md), [D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)) |
| deployment_identity.exchange_refused | None: exchanges refused before their repository is known to be trusted, counted once a minute per reason, which no person takes ([D-110](adr/0110-a-pipeline-deploys-as-its-application-s-deployment-identity-trusted-per-github-repository-exchanging-github-actions-token-for-a-credential-that-reaches-only-ephemeral-environments.md)) |
| deployment_identity.read | `GET /api/v1/applications/:name/deployment-trusts`, recorded only when refused |
| deployment_identity.trust | `POST /api/v1/applications/:name/deployment-trusts` |
| deployment_identity.untrust | `DELETE /api/v1/applications/:name/deployment-trusts/:id` |
| ei.read | None: a recipient of the ei role records it when it reads through the role, which asks the governance plane's internal listener; no person and no `ehosctl` reads so (D-EI) |
| ei_export.read | `GET /api/v1/ei-exports`, recorded only when refused |
| ei_pseudonym_key.read | `GET /api/v1/ei-pseudonym-key`, recorded only when refused |
| ei_pseudonym_key.renew | `POST /api/v1/ei-pseudonym-key` (D-EI) |
| ei_recipient.add | `POST /api/v1/ei-recipients` (D-EI) |
| ei_recipient.read | `GET /api/v1/ei-recipients`, recorded only when refused |
| ei_recipient.remove | `DELETE /api/v1/ei-recipients/:id` (D-EI) |
| ei_recipient_key.add | `POST /api/v1/ei-recipients/:id/keys` (D-EI) |
| ei_recipient_key.remove | `DELETE /api/v1/ei-recipients/:id/keys/:kid` (D-EI) |
| environment.create | `POST /api/v1/environments` |
| environment.read | `GET /api/v1/environments`, `GET /api/v1/environments/:name` |
| environment.extend | `POST /api/v1/environments/:name/extend` |
| license.install | `POST /api/v1/license` (D-212) |
| license.read | `GET /api/v1/license`, recorded only when refused |
| license.refresh | `POST /api/v1/license/refresh` (D-212) |
| license.register | `POST /api/v1/license/register` (D-212) |
| license.report | `PUT /api/v1/license/report` (D-212) |
| license.open_enterprise_page | `POST /api/v1/license/enterprise-page` (D-251) |
| license.request_enterprise | None: EHOS before D-251 was amended on 20 December 2026 sent the Enterprise request itself, which no route does now |
| parked_message.deliver | `POST /api/v1/environments/:name/parked` with `action` `deliver` (D-216) |
| parked_message.drop | `POST /api/v1/environments/:name/parked` with `action` `drop` (D-216) |
| environment.expire | None: the governance plane's own decision when an ephemeral environment's expiry passes, which no person takes (D-100) |
| environment.remove | `DELETE /api/v1/environments/:name` |
| environment_quota.set | `PATCH /api/v1/environments/:name` (D-143) |
| environment_template.agree_people | `POST /api/v1/applications/:name/templates/:template/people` (D-161) |
| environment_template.agree_service_entry | `PUT /api/v1/applications/:name/templates/:template/service-entries/:service/application` (D-188) |
| environment_template.bind | `POST /api/v1/environment-templates/:name/bindings` |
| environment_template.create | `POST /api/v1/environment-templates` |
| environment_template.read_entries | `GET /api/v1/applications/:name/templates/:template/role-entries`, `GET /api/v1/applications/:name/templates/:template/people`, `GET /api/v1/applications/:name/templates/:template/service-entries`, recorded only when refused |
| environment_template.remove | `DELETE /api/v1/environment-templates/:name` |
| environment_template.remove_role_entry | `DELETE /api/v1/applications/:name/templates/:template/role-entries/:id` (D-161) |
| environment_template.remove_service_entry | `DELETE /api/v1/applications/:name/templates/:template/service-entries/:service` (D-188, D-190) |
| environment_template.set_role_entry | `POST /api/v1/applications/:name/templates/:template/role-entries` (D-161) |
| environment_template.set_service_entry | `POST /api/v1/applications/:name/templates/:template/service-entries` (D-188) |
| environment_template.unbind | `DELETE /api/v1/environment-templates/:name/bindings/:kind` |
| environment_template.update | `PATCH /api/v1/environment-templates/:name` |
| environment_template.withdraw_people | `DELETE /api/v1/applications/:name/templates/:template/people` (D-161) |
| environment_template.withdraw_service_entry | `DELETE /api/v1/applications/:name/templates/:template/service-entries/:service/application` (D-188) |
| domain.map | `POST /api/v1/domains` (D-155) |
| domain.read | `GET /api/v1/domains`, `GET /api/v1/domains/:name`, recorded only when refused |
| domain.remove | `DELETE /api/v1/domains/:name` (D-155) |
| github_account.claim | None: no longer written; a person links their own account by signing in with GitHub, and the rows written before keep this action |
| github_account.confirm | None: no longer written; no one confirms a link, and the rows written before keep this action |
| github_account.link | `POST /api/v1/me/github-accounts/attempts` starts it, and GitHub's redirect to the console finishes it |
| github_account.remove | `DELETE /api/v1/me/github-accounts/:id`, or `DELETE /api/v1/github-accounts/:id` by a people manager; also the first answer from the GitHub App, under no principal, with the reason `not_proven_by_github` |
| github_account.withdraw | None: the migration to D-222 withdrew each claim that waited for a people manager, under no principal |
| installation.four_eyes | None: the governance plane's server records it as it starts when the chart changed four eyes ([#749](https://github.com/EmpoweredHouse/eh-os/issues/749)); `GET /api/v1/installation` reads it |
| installation.read | `GET /api/v1/installation` |
| installation.domain_read | `GET /api/v1/installation/domain` |
| installation.domain_check | `POST /api/v1/installation/domain/check` |
| installation.second_factor_renewal | None: the governance plane's own decision, as a write of licenses ends a lapse of the Enterprise license that turns on the required second factor (D-257) |
| installation.second_factor_requirement | `PUT /api/v1/installation/second-factor-requirement`, `DELETE /api/v1/installation/second-factor-requirement` (D-257) |
| manifest.activate | None: nobody puts a version in force by hand since D-154; the action names the activations recorded before it |
| manifest.read | `GET /api/v1/applications/:name/versions`, recorded only when refused |
| manifest.review | `GET /api/v1/applications/:name/versions/:digest/review` |
| manifest.submit | `POST /api/v1/applications/manifests` |
| page.open | None: opening a page of the console |
| mail.agree | `POST /api/v1/applications/:name/environments/:environment/mail` |
| mail.withdraw | `DELETE /api/v1/applications/:name/environments/:environment/mail` |
| mail.send | `POST /api/v1/mail` |
| people.agree | `POST /api/v1/applications/:name/environments/:environment/people` |
| people.agree_from_template | None of its own: the consequence of `POST /api/v1/deployments` by a person, of a version that asks to read people, in an ephemeral environment (D-161) |
| people.withdraw | `DELETE /api/v1/applications/:name/environments/:environment/people` |
| person.check_capabilities | `POST /api/v1/people/capability-checks`, recorded only when refused (D-259) |
| person.disable | `POST /api/v1/people/:id/disable` |
| person.email_change | None: an address changes in the browser, once both mailboxes confirmed it (D-257) |
| person.email_change_confirm | None: a person confirms a change of address in the browser, from a link mailed to each address or with a people manager's code (D-257) |
| person.email_change_request | None: an address changes in the browser, with a link mailed to the old address and to the new one |
| person.enable | `POST /api/v1/people/:id/enable` |
| person.invitation_resend | `POST /api/v1/people/:id/invitation-resend` |
| person.invite | `POST /api/v1/people` |
| person.mailbox_code | `POST /api/v1/people/:id/mailbox-codes` (D-257) |
| person.recovery_codes | None: a person makes recovery codes in the browser, which shows them once (D-257) |
| person.second_factor_add | None: a person adds a phone in the browser, which shows its secret (D-257) |
| person.second_factor_count | `POST /api/v1/people/:id/second-factor-count` (D-257) |
| person.second_factor_link | None: a person asks for the link that shows their mailbox in the browser where they add a phone (D-257) |
| person.second_factor_remove | None: a person changes their own second factors in the browser, after a recent sign-in (D-257) |
| person.second_factor_rename | None: a person changes their own second factors in the browser, after a recent sign-in (D-257) |
| person.second_factors_remove | `DELETE /api/v1/people/:id/second-factors` (D-257); also `Ehos.Release.reset_second_factor/1` on the server, which the installation administrator runs |
| person.password_change | None: a password stays in the browser ([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)) |
| person.password_reset | `POST /api/v1/people/:id/password-reset` |
| person.read | `GET /api/v1/people`, `GET /api/v1/people/:id` |
| person.rename | `PATCH /api/v1/people/:id` |
| promotion.approve | `POST /api/v1/promotions/:id/approve` |
| promotion.read | `GET /api/v1/applications/:name/promotions` and `GET /api/v1/promotions/:id` |
| promotion.refuse | `POST /api/v1/promotions/:id/refuse` |
| promotion.request | `POST /api/v1/applications/:name/promotions` |
| promotion.withdraw | `POST /api/v1/promotions/:id/withdraw`; a withdrawal by a newer request, or with a candidate no longer active, is the consequence of another decision ([D-105](adr/0105-production-is-reached-only-by-promoting-a-candidate-and-a-promotion-is-a-record-of-its-own-approved-by-the-application-s-process-owner.md)) |
| resource.bind | `POST /api/v1/environments/:name/bindings` |
| resource.data_dropped | `DELETE /api/v1/environments/:name/bindings/:id/data-ready` |
| resource.left | None: the governance plane's own record, when it deletes a removed environment's binding on a database outside the installation marked gone, of the schema and roles the teardown left there ([D-192](adr/0192-a-database-outside-the-installation-that-is-gone-for-good-stays-listed-marked-gone-a-teardown-there-drops-nothing-and-the-governance-plane-records-what-it-left.md)) |
| resource.classify | `POST /api/v1/resources/:name/classify` |
| resource.read | `GET /api/v1/resources`, `GET /api/v1/resources/:name` |
| resource.register | None: the release task registers what the chart lists, not a person |
| resource.unbind | `DELETE /api/v1/environments/:name/bindings/:id` |
| rights.change_outside | None: the database reports a change of rights that no decision of EHOS explains, which no person does through EHOS ([D-266](adr/0266-the-database-traces-every-change-of-rights-in-a-table-the-server-cannot-write-and-reports-at-commit-each-one-with-no-audit-row-of-its-transaction.md)); `GET /api/v1/audit` reads it |
| role_binding.bind | `POST /api/v1/role-bindings` |
| role_binding.bind_from_template | None of its own: the consequence of `POST /api/v1/deployments` that first puts a version in force in an ephemeral environment (D-161) |
| role_binding.expire | None: the governance plane's own decision, removing a role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment once its end has passed (D-203) |
| role_binding.expire_set | None: the release command's own decision at an upgrade, giving a role binding of `ehos.data_reader` or `ehos.data_writer` in a production environment that has no end the installation's default end (D-203) |
| role_binding.grant | `POST /api/v1/role-bindings/grants`, a workload's with a person's credential it exchanged; a person grants only through their application, never from `ehosctl` (#798); `ehosctl role-bindings list` shows who granted a binding, the rule and the application (D-112) |
| role_binding.revoke | `DELETE /api/v1/role-bindings/grants/:person/:role`, as the grant (D-112) |
| role_binding.read | `GET /api/v1/role-bindings`, `GET /api/v1/role-bindings/principals` |
| role_binding.unbind | `DELETE /api/v1/role-bindings/:id` |
| secret.delete | `DELETE /api/v1/applications/:name/environments/:environment/secrets/:secret`, and a template's default under `/templates/:template` |
| secret.read | `GET /api/v1/applications/:name/environments/:environment/secrets`, and a template's defaults under `/templates/:template`, recorded only when refused |
| secret.set | `PUT /api/v1/applications/:name/environments/:environment/secrets/:secret`, and a template's default under `/templates/:template` |
| service.agree_application | `POST /api/v1/applications/:name/environments/:environment/services/:service`, and the approval of a promotion of a utility service that adds a host agrees for each caller |
| service.agree | `POST /api/v1/applications/:name/environments/:environment/callers/:caller` |
| service.withdraw | `DELETE /api/v1/applications/:name/environments/:environment/callers/:caller` |
| service.withdraw_application | `DELETE /api/v1/applications/:name/environments/:environment/services/:service` |
| session.link_request | None: a sign-in link is asked for and opened in the browser |
| session.reset_request | None: "Forgot your password?" is asked and its link opened in the browser |
| session.sign_in | None: signing in to the console is the browser's; a terminal signs in through it (D-89) |
| sign_in.agree | `POST /api/v1/applications/:name/environments/:environment/sign-in/:client` |
| sign_in.authorize | `GET /oauth/authorize`, in the browser: for an application's pages ([D-64](adr/0064-people-sign-in-to-applications-through-ehos-with-oidc.md)) and for `ehosctl login` (D-89) |
| sign_in.revoke | `POST /oauth/revoke`, for the terminal that asks (`ehosctl logout`); `DELETE /api/v1/me/terminals/:id`, `DELETE /api/v1/me/assistant-sign-ins/:id`, `DELETE /api/v1/people/:id/terminals` |
| sign_in.withdraw | `DELETE /api/v1/applications/:name/environments/:environment/sign-in/:client` |
| telemetry.read | `GET /api/v1/applications/:name/environments/:environment/logs`, `GET /api/v1/platform/logs`, `GET /api/v1/platform/security-logs`, and their `/tail`, which follow them |
