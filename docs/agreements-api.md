# The agreements API

Four things EHOS lets an application ask for are given only when someone agrees:

- **its pages getting credentials for another application** in an environment, which that other
  application's side agrees to
  ([D-70](adr/0070-an-application-s-side-agrees-to-another-s-pages-on-its-environment-tab-and-the-agreement-lasts-until-withdrawn.md));
- **its workload reading the company's people** in an environment, which a people manager agrees
  to, for each of two parts (D-81, D-259);
- **its workload sending mail through EHOS** in an environment, to the company's people only or to
  any address, which someone who holds `ehos.mail.manage` agrees to
  ([D-140](adr/0140-an-application-sends-mail-through-ehos-as-itself-to-the-company-s-people-or-to-any-address-as-far-as-an-agreement-for-its-environment-allows.md));
- **its workload calling a utility service** in an environment, which a person who may deploy the
  utility service there agrees to
  ([D-175](adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)).

These calls do what the application's environment tab, the people page and the Installation page do, through the same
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

## The people (D-81, D-259)

Each call needs `ehos.people.manage` at the platform.

| Call | Answer |
| --- | --- |
| `GET /api/v1/people-agreements` | 200 `{"requests": [{"application", "environment", "asks", "asked", "agreed", "agreement", "agreed_at", "by", "from_template"}]}`: each application asking to read the people in an environment not removed, and each agreement given. [The fields](#the-fields-of-a-people-agreement) are below |
| `POST /api/v1/applications/:name/environments/:environment/people` | Body `{"list": "company" \| "application", "capabilities": "check"}`, `capabilities` left out or null for no check. 200 `{"application", "environment", "agreed": true, "list", "capabilities"}`, with the agreement that now stands; given again, the agreement is changed to these, and recorded again |
| `DELETE /api/v1/applications/:name/environments/:environment/people` | 200 `{…, "agreed": false, "list": null, "capabilities": null}`; the workload's next reading is refused |

Refusals: 403 `forbidden`, decided before any name is looked up; 404 `not_found` for a name that is
no application's or no environment's not removed, an ephemeral environment of another application
(D-98, #654), or, for a withdrawal, when no agreement is given; 409 `not_requested` when no pending,
activating or active deployment of the application there asks; 409 `wider_than_asked` for a part
wider than each of them asks; 422 `invalid` for a body that is not the two parts, a key of another
name included. Each is recorded as `people.agree` or `people.withdraw`, allowed or refused, with
the parts, as on the people page; a refused listing is not recorded, as the page's is not.

### The fields of a people agreement

An agreement has two parts ([D-259](adr/0259-an-application-lists-the-whole-company-or-only-the-people-with-a-role-in-it-there-and-asks-what-they-may-do-each-as-far-as-a-people-manager-agrees.md)).
Each is asked, agreed and compared apart from the other.

| Field | Value | Meaning |
| --- | --- | --- |
| `list` | `company` | The application may list everyone in the company |
| `list` | `application` | The application may list only the people with a role in it, in that environment |
| `capabilities` | `check` | The application may check which of its capabilities people hold there |
| `capabilities` | null | It may not |

In the list of requests:

- `asks` and `agreed` are true or false: whether a deployment there asks, and whether an agreement
  stands.
- `asked` and `agreement` are each `{"list", "capabilities"}` or null: what the deployments there
  ask, each part the widest of them, and what is agreed.
- `from_template` is the name of the environment template the agreement came from, or null. It is
  marked `(removed)` when that template is removed. While a deployment by a pipeline is pending,
  activating or active there, or one failed after the active deployment, the application cannot
  read the people through such an agreement.

For each part, the lower of what is agreed and what the active deployment asks holds. If a person
lowers an agreement to `application`, EHOS refuses the next request for everyone in the company.
The application gets the shorter list only when its request
[names that list](people-api.md#whose-people-an-application-lists). With `check` agreed, it can ask
[what people may do in it](people-api.md#what-people-may-do-in-the-application).

### A request that names no part

An `ehosctl` older than the two parts sends an empty JSON object, which names no part. A request
with no body names none either. Such a request changes neither part of an
agreement that stands. If that agreement came from an environment template, it becomes the
sender's, unless a part of it is wider than asked: then the request is refused as
`wider_than_asked`. Where no agreement stands, the request agrees to `company` with no check, only if a
deployment there asks with `people: read`. Otherwise it is refused as `invalid`. A body
that EHOS does not parse, because its content type is missing or is not JSON or a form, is refused
as `invalid` too. So is a multipart form that names nothing.

## Mail (D-140)

Each call needs `ehos.mail.manage` at the platform. `ehosctl mail agreements`, `mail agree` and
`mail withdraw` make them.

| Call | Answer |
| --- | --- |
| `GET /api/v1/mail-agreements` | 200 `{"requests": [{"application", "environment", "asks", "agreed", "agreed_at", "by"}]}`: each application asking to send mail in an environment not removed, and each agreement given. `asks` is `{"level", "reply_domains"}`, what an agreement there may cover: what the active deployment asks, or, while it asks for no mail or none is active, the newest deployment in force that asks; null when none asks; `agreed` is the agreement's `{"level", "reply_domains"}`, or null; `agreed_at` is when it was last given or changed |
| `POST /api/v1/applications/:name/environments/:environment/mail` | Body `{"level": "internal" \| "external", "reply_domains": [...]}`, `reply_domains` empty when left out. 200 `{"application", "environment", "agreed": true, "level", "reply_domains"}`; given again, the agreement is changed to these, and recorded again |
| `DELETE /api/v1/applications/:name/environments/:environment/mail` | 200 `{…, "agreed": false, "level": null, "reply_domains": []}`; the workload's next message is refused |

What the workload sends is at the lower of the level agreed and the level its active deployment
asks, with replies only to the domains both name, decided at each call: a later deployment that asks
more is held to the agreement, and one that asks less sends less.

Refusals: 403 `forbidden`, decided before any name is looked up; 404 `not_found` as for the people;
409 `not_requested` when no deployment of the application in force there asks, `wider_than_asked`
for `external` when what `asks` says is only `internal`, `domain_not_asked` for a reply domain
`asks` does not name;
422 `invalid` for a level that is none, or reply domains that are not a list of at most 8 names.
Each is recorded as `mail.agree` or `mail.withdraw`, allowed or refused, with the level and domains
asked for; a refused listing is not recorded, as the page's is not.

## Service agreements

A service agreement says that one application may call one utility service in one environment.
`ehosctl services list`, `services agree` and `services withdraw` make these calls
([EmpoweredHouse/ehos-tools#923](https://github.com/EmpoweredHouse/ehos-tools/issues/923)), and
`services agree-hosts` and `services withdraw-hosts` the calls of the application's side
([EmpoweredHouse/ehos-tools#934](https://github.com/EmpoweredHouse/ehos-tools/issues/934)).

A utility service can send data to hosts outside the installation. What an application sends the
service can then reach those hosts. Where the version in force of the service in an environment
names a host, a service agreement there holds only after both sides agree: a person who may deploy
the service, and a person who may approve the releases of the application there. The two sides
can be one person.

In an ephemeral environment of the application, such as a pull request preview, no person gives a
service agreement. A service entry of its environment template gives it, with a copy of the
service, when the application is deployed there, unless EHOS skips the entry. `from_template` below names that environment
template.

While an application has a service agreement for a utility service in an environment that is not
withdrawn, EHOS refuses a deployment of the service there that serves nothing. The refusal names the applications. Withdraw
their service agreements first.

| Call | Answer |
| --- | --- |
| `GET /api/v1/applications/:name/environments/:environment/services` | 200 `{"application", "kind", "environment", "requests": [...]}`. For a utility service, each application that asks to call it there or is agreed to. For an application, each utility service that it asks to call there or is agreed for. |
| `POST /api/v1/applications/:name/environments/:environment/callers/:caller` | 200 `{"service", "application", "environment", "agreed": true}`. `:name` is the utility service and `:caller` the application. A service agreement given again stays as it is, and is recorded again. |
| `DELETE /api/v1/applications/:name/environments/:environment/callers/:caller` | 200 `{…, "agreed": false}`. |
| `POST /api/v1/applications/:name/environments/:environment/services/:service` | 200 `{"service", "application", "environment", "application_agreed": true}`. `:name` is the application and `:service` the utility service. The body is `{"hosts": [...]}`: the hosts that the person was shown, each `host:port`, as `GET` lists them. The application's side agrees to them, and only if they are the hosts that the service names there now. Given again for the same hosts, it stays as it is, and is recorded again. Given again after the hosts changed, it agrees to the hosts in force now. |
| `DELETE /api/v1/applications/:name/environments/:environment/services/:service` | 200 `{…, "application_agreed": false}`. The service's side stays. |

Each item of `requests` has these keys:

| Key | Value |
| --- | --- |
| `service`, `application` | The names of the utility service and of the calling application. |
| `asks` | Whether a deployment of the application in force there asks to call the service. |
| `deployed` | Whether the service has a deployment in force there. |
| `agreed`, `agreed_at`, `by` | Whether a service agreement is given, when, and by whom. |
| `hosts` | The hosts outside the installation, each `host:port`, that the version in force of the service there names. |
| `application_side`, `application_by` | `not_needed` when the service names no host there. `agreed` when the side of the application agreed to these hosts, with who agreed. Otherwise `waiting`. |
| `holds` | Whether the service agreement is given, the application still asks, and the side of the application agreed where it must. |
| `variable` | The variable in which the application gets the address of the service. |
| `from_template` | In a pull request preview, the name of the environment template whose service entry gave the agreement with a copy of the service. It is marked `(removed)` when that template is removed. Null for an agreement that a person gave. |

To list, a person needs `ehos.application.deploy` or `ehos.application.register` for `:name`
there. If `:name` is not a utility service, `ehos.release.approve` for it there is enough too.
To agree or withdraw the service agreement, a person needs `ehos.application.deploy` for the
utility service there. To agree or withdraw the side of the application, a person needs
`ehos.release.approve` for the application there.

If a promotion of the utility service adds a host there, its approver also agrees for the side of
each application with a service agreement there. The approver needs `ehos.release.approve` there
for each of these applications. The promotion lists the hosts that it adds and these applications
when a person asks for it, so the service agreements hold after the approval.

While a service agreement holds, EHOS gives the pods of the application the address of the
service, and the network lets them open connections to the service. A change takes effect without
a new deployment of either side, within a few seconds. EHOS starts the pods of the application
again, because the address is a variable of the pod. A connection that is open when the service
agreement is withdrawn can stay open; a new connection is refused.

Refusals:

- 403 `forbidden`: the person may not deploy the utility service there. EHOS decides this before it
  looks up a name.
- 404 `not_found`: a name is no utility service, or no environment that is not removed. An
  ephemeral environment also gives 404, because it belongs to one application. A withdrawal gives
  404 when no service agreement is given, also when `:caller` is no application.
- 409 `not_requested`: no deployment of the application in force there asks to call the service.
  EHOS gives the same answer when `:caller` is no application or is a utility service, so the
  answer does not tell if an application of that name exists.
- 409 `too_many_callers`: the utility service has 128 service agreements there, the most that EHOS
  gives.
- 409 `no_hosts`: the side of the application is given, and the utility service names no host
  there. The service agreement needs no side of the application. A side given before can still be
  withdrawn.
- 409 `hosts_changed`: the hosts in the body are not the hosts that the utility service names there
  now. Read them again with `GET`, then agree to them.

For the side of the application, 403 `forbidden` means that the person may not approve the releases
of the application there. 404 `not_found` means that `:name` is no application, `:service` is no
utility service, or the environment is none or removed. It also means that no service agreement is
given, or, for a withdrawal, that the side of the application is not given.

EHOS records each one as `service.agree`, `service.withdraw`, `service.agree_application` or
`service.withdraw_application`, allowed or refused. A refused
listing is not recorded.
