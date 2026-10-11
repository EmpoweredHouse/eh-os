# EHOS's API and `ehosctl`

`ehosctl` is how a person or an operator does from a terminal what the console and EHOS's API
let them do ([D-87](adr/0087-ehosctl-is-one-tool-for-the-developer-and-the-operator-with-a-governed-plane-through-the-api-and-a-platform-plane-outside-it.md)).
To keep the two in step, every route of EHOS's API, `/api/v1`, names here the `ehosctl` command
that calls it, or the ehos-tools issue that will add one. A test
(`test/ehos_web/ehosctl_routes_test.exs`) reads this table and the router, and fails when a route
has no row or a row names no route. So a pull request that adds or changes a route says which
command uses it, or opens the issue for one in the same session (`AGENTS.md`, "Rules that are easy
to break").

A row names a command as `` `ehosctl …` ``, or an issue as `EmpoweredHouse/ehos-tools#N` while the
command does not exist yet. A route no person or operator uses through a terminal says why, in
words, starting with "None:".

| Method | Route | `ehosctl` |
| --- | --- | --- |
| GET | /api/v1 | `ehosctl versions`, and any command when this installation lacks its route |
| GET | /api/v1/applications/:name/versions | `ehosctl apps show`; `ehosctl apps review` and `apps activate` to find a version given by a short digest |
| GET | /api/v1/applications/:name/environments/:environment/sign-in | EmpoweredHouse/ehos-tools#110: `ehosctl apps sign-in` |
| POST | /api/v1/applications/:name/environments/:environment/sign-in/:client | EmpoweredHouse/ehos-tools#110: `ehosctl apps sign-in agree` |
| DELETE | /api/v1/applications/:name/environments/:environment/sign-in/:client | EmpoweredHouse/ehos-tools#110: `ehosctl apps sign-in withdraw` |
| POST | /api/v1/applications/:name/environments/:environment/people | EmpoweredHouse/ehos-tools#110: `ehosctl people agree` |
| DELETE | /api/v1/applications/:name/environments/:environment/people | EmpoweredHouse/ehos-tools#110: `ehosctl people withdraw` |
| POST | /api/v1/applications/:name/versions/:digest/activate | `ehosctl apps activate` |
| GET | /api/v1/applications/:name/versions/:digest/review | `ehosctl apps review`; `ehosctl apps activate`, for the version it replaces |
| POST | /api/v1/applications/manifests | `ehosctl apps register` |
| GET | /api/v1/audit | `ehosctl audit` |
| POST | /api/v1/deployments | `ehosctl deploy` |
| POST | /api/v1/ehos-yaml/check | `ehosctl verify` |
| GET | /api/v1/environments | `ehosctl env list` |
| POST | /api/v1/environments | `ehosctl env create` |
| DELETE | /api/v1/environments/:name | `ehosctl env remove` |
| GET | /api/v1/environments/:name | `ehosctl env show` |
| POST | /api/v1/environments/:name/bindings | `ehosctl env bind` |
| DELETE | /api/v1/environments/:name/bindings/:id | `ehosctl env unbind` |
| GET | /api/v1/installation | `ehosctl installation` |
| GET | /api/v1/me/activity | `ehosctl activity` |
| GET | /api/v1/me/agents | `ehosctl agents list` |
| POST | /api/v1/me/agents | `ehosctl agents create` |
| GET | /api/v1/me/applications | `ehosctl apps`, `ehosctl call`, `ehosctl credential` |
| GET | /api/v1/me/roles | `ehosctl roles` |
| GET | /api/v1/people-agreements | EmpoweredHouse/ehos-tools#110: `ehosctl people agreements` |
| GET | /api/v1/people | `ehosctl people list`; `people show`, `rename`, `disable` and `enable` to find a person named by email |
| POST | /api/v1/people | `ehosctl people invite` |
| GET | /api/v1/people/:id | `ehosctl people show` |
| PATCH | /api/v1/people/:id | `ehosctl people rename` |
| POST | /api/v1/people/:id/disable | `ehosctl people disable` |
| POST | /api/v1/people/:id/enable | `ehosctl people enable` |
| GET | /api/v1/resources | `ehosctl resources list` |
| POST | /api/v1/resources/:name/classify | `ehosctl resources classify` |
| GET | /api/v1/role-bindings | `ehosctl role-bindings list` |
| POST | /api/v1/role-bindings | `ehosctl role-bindings bind` |
| DELETE | /api/v1/role-bindings/:id | `ehosctl role-bindings unbind` |
| GET | /api/v1/role-bindings/principals | `ehosctl role-bindings bind`, to find whom a name means |

The routes at `/api/…` answer as these through 0.5 and are not listed: they are the same routes
([releases.md](releases.md)).
