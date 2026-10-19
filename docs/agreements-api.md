# The agreements API

Two things EHOS lets an application ask for are given only when someone agrees:

- **its pages getting credentials for another application** in an environment, which that other
  application's side agrees to
  ([D-70](adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md));
- **its workload reading the company's people** in an environment, which a people manager agrees
  to (D-81).

These calls do what the application's environment tab and the people page do, through the same
functions, with the same checks and the same audit record (P-4). `ehosctl` is to be built on them
([EmpoweredHouse/ehos-tools#110](https://github.com/EmpoweredHouse/ehos-tools/issues/110)). Added
by Stage 7's step 14 ([#374](https://github.com/EmpoweredHouse/eh-os/issues/374)).

## Calling it

Every call carries a credential for the audience `ehos` ([terminal-api.md](terminal-api.md)). At
most 600 calls a minute reach these routes from one principal, counted with the environments' and
the versions'. A refusal is `{"error": "<code>", "message": "<sentence>"}`, with the code of
[refusals.md](refusals.md) and the console's own sentence. An application and an environment are
named by their names. Nothing is looked up before the caller is checked, so a name is not learnt by
trying it.

## Sign-in (D-70)

Agreeing and withdrawing need `ehos.application.deploy` for the application in that environment;
listing needs that or `ehos.application.register` there, and a refused listing is not recorded, as
the tab's is not.

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/environments/:environment/sign-in` | 200 `{"application", "environment", "requests": [{"client", "asks", "agreed", "agreed_at", "by"}]}`: each application whose deployment in force there names this one (`asks`), and each agreement given, named or not |
| `POST /api/v1/applications/:name/environments/:environment/sign-in/:client` | 200 `{"application", "environment", "client", "agreed": true}`; given again, the same agreement, recorded again |
| `DELETE /api/v1/applications/:name/environments/:environment/sign-in/:client` | 200 `{…, "agreed": false}`. It takes effect at the next authorization request, code exchange or renewal; a credential already issued lives out its ten minutes |

Refusals: 403 `forbidden`; 409 `not_requested` when no deployment of the client in force there
names the application; 404 `not_found` for a withdrawal when no agreement is given. Each of these,
and each agreement and withdrawal given, is recorded as `sign_in.agree` or `sign_in.withdraw`. A
name that is no application's, or no environment's not removed, is refused 403 with the same
sentence as one that exists, unrecorded, as the tab never offers one; someone who may deploy across
the platform hears 404 `not_found` instead.

## The people (D-81)

Each call needs `ehos.people.manage` at the platform.

| Call | Answer |
| --- | --- |
| `GET /api/v1/people-agreements` | 200 `{"requests": [{"application", "environment", "asks", "agreed", "agreed_at", "by"}]}`: each application asking to read the people in an environment not removed, and each agreement given |
| `POST /api/v1/applications/:name/environments/:environment/people` | 200 `{"application", "environment", "agreed": true}` |
| `DELETE /api/v1/applications/:name/environments/:environment/people` | 200 `{…, "agreed": false}`; the workload's next reading is refused |

Refusals: 403 `forbidden`, decided before any name is looked up; 404 `not_found` for a name that is
no application's or no environment's not removed, an ephemeral environment of another application
(D-98, #654), or, for a withdrawal, when no agreement is given;
409 `not_requested` when no deployment of the application in force there asks. Each is recorded as
`people.agree` or `people.withdraw`, allowed or refused, as on the people page; a refused listing is
not recorded, as the page's is not.
