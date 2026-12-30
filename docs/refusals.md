# Refusals, in a person's words

What EHOS and an application built on `ehos_contract` say to a person when they do not do what was
asked: in the console, in `ehosctl`, and in the body of an API's answer. The words are the
[glossary's](architecture/glossary.md). Set by Stage 7's step 1
([#314](https://github.com/EmpoweredHouse/eh-os/issues/314)).

## The rules

- **A reason is a code, and a person reads a sentence.** The code (`missing_capability`) is for
  programs and for the audit record. A person is shown the sentence, never the code alone.
- **The sentence says what to do next** when there is something to do: whom to ask, what to run,
  what to change. A refusal of authority names the capability that was missing, never what the
  person would have seen.
- **One sentence per reason, whichever surface shows it.** The console, `ehosctl` and the API's body
  say the same thing. An API answer carries both, `{"error": "<code>", "message": "<sentence>"}`;
  the routes Stage 7 adds answer so, and the existing ones move to it as their step touches them.
- **Refusals that are decisions are recorded** (`Audit.decide`, `EhosContract.Authorizer`), and the
  sentence never carries more than the record: no value the caller did not send (v2 §17 of
  `ehos_contract`).
- **Deliberately vague where precision would leak.** A wrong password and a disabled person get the
  same sentence; a sign-in link asked for an unknown address is answered as if it were known.

## The kinds

Every reason belongs to one kind, and the kind gives `ehosctl`'s exit code (Stage 7, step 2,
[#315](https://github.com/EmpoweredHouse/eh-os/issues/315)), so a script can decide without reading
the sentence: sign in again (4), stop (3), fix the request (2), try again later (5), or look (1).

| Kind | What it means | Exit code | Examples |
| --- | --- | --- | --- |
| **Not signed in** | No credential, or one that has expired or whose session ended. Signing in again fixes it | 4 | `missing`, `no_credential`, `expired`, `signed_out` |
| **Not accepted** | A credential was presented and is not one this installation issued for this purpose. Signing in again fixes it, unless something is misconfigured | 4 | `unknown_key`, `bad_signature`, `wrong_issuer`, `wrong_audience`, `malformed`, `no_keys`, a pipeline's `revoked` (D-110) |
| **Refused** | The caller is known and may not do this. Recorded | 3 | `forbidden`, a GitHub account's link's `not_yours`, `not_permitted` and `denied` (D-222), mail's `not_agreed` and `beyond_agreement` (D-140), the `not_agreed` of a named list of the people and of a check of capabilities (D-259), `deployment_identity` (D-110), `presented` (D-112), a grant's `beyond_rule` (D-112), an agent's `not_a_person` when it sets a role entry or a people agreement, or sets or removes a service entry, on an environment template (D-161, D-188, D-190) or opens a data session (D-116), `missing_capability`, `outside_scope`, `no_capability`, `no_role`, `escalation`, `beyond_owner`, `beyond_inviter`, a code in place of a mailbox's, and a change to another person's second factors', `platform_administrator` (D-257) |
| **Not found** | What the request names does not exist, or no longer does | 1 | `not_found`, `no_route` (a path EHOS's API does not have), a deployment's `build_not_found` (no build of the application has that id or matches, D-146), `unknown_audience`, `unknown_scope`, `not_created`, an ephemeral environment's `no_application` (only to whoever may deploy at the whole platform; anyone else is `forbidden`) and `no_template` |
| **Conflict** | The request is valid, but what is there now stops it | 1 | `already_bound`, `in_use`, `joined`, `enterprise_required` (an action needs an Enterprise feature that is off, with the feature and its state as `feature` and `state`, D-247), a resent invitation's `no_application_invitation` (D-207), `promotion_required` (a deployment straight to production, D-105), `person_disabled` (inviting someone disabled, or sending them an invitation again), a mailbox code's `no_change` (no change of address waits for it, D-257), a mailbox code's `mail_enabled` (EHOS mails the link before a first second factor) and `has_second_factor` (the person has one already), a change to another person's second factors' `no_second_factor` (D-257), the requirement of a second factor's `no_second_factor` (the administrator who sets the day has none) and a removal's `second_factor_required` (the last second factor, while EHOS requires one, D-257), `last_administrator`, `self`, `superseded`, `changed`, `conflict`, `idempotency_key_reused`, and a deployment's `unbound`, `database_kept`, `name_taken`, `name_too_long`, `host_too_long`, `object_taken`, `schema_taken`, `binding_moved`, `not_its_environment`, `secret_unresolved`, `no_room` (its environment's quota has no room for it, and the sentence says how to make room, D-143); an environment's or a resource's `already_set`, `not_classified`, `used`, a resource binding's `not_outside` (only an application's resource binding to a database outside the installation starts again without data) and `deploying` (a deployment of the application there is in progress), a resource's `not_listed` (the chart no longer lists it) and `gone` (the chart marks it gone for good), a resource binding's `not_its_environment`, and a review of a version's, in another application's ephemeral environment; a template's `default_taken`, and its `in_use` while it holds secret defaults, role entries, a standing people agreement (D-161) or service entries (D-188); a role entry's `already_set` and `too_many_entries` (at most 200 for an application on a template, D-161); a secret's `in_use`; an ephemeral environment's `too_many_for_application`, `too_many_ephemeral` (each with the environments that count, as `environments`, D-156), `template_above_ceiling`; a role binding's `not_in_force`; a request about parked messages' `too_many_waiting` (100 wait for the operator in the environment, D-216) and `delivery_waiting` (a request to deliver again for the same durable consumer waits with a reason, D-218); an agent's `too_many_agents`; an AI assistant client's `taken`, `listed_as_web_client` and `listed_on_computer` (its URL is listed already, as the same or the other kind); a GitHub account's `already_linked` and `no_github_app` (D-222); a trust of a GitHub repository's `too_many_trusts` (D-110); an agreement's `not_requested`, when no deployment in force asks for it; a people agreement's `wider_than_asked`, for a part wider than a deployment in force asks (D-259); a mail agreement's `wider_than_asked` and `domain_not_asked`, beyond what a deployment in force asks (D-140); a service agreement's `too_many_callers`, past the 128 that one utility service has in one environment (D-175); an application's side of a service agreement's `no_hosts`, for a utility service that names no host outside there, and `hosts_changed`, for hosts that are not those the service names there now (D-175); the same two of a service entry's application's side, against the hosts the service names in the entry's source, and a service entry's `not_production`, for a source that is no production environment (D-188); a grant's, a password reset's, a resent invitation's and a code in place of a mailbox's `mail_required` (D-112, D-163, D-257); a build's `already_registered` (its run attempt registered another image or bundle, D-146); a promotion's `not_a_candidate`, `not_production`, `would_be_refused`, `not_requested` (already decided), `candidate_gone`, `self_approval`, `requester_cannot_deploy` and `already_requested` (someone else's request waits there, named as `waiting`; ask again with `replace` naming it, #649) (D-105), `readers_not_held` (a break on purpose of readers the approver may not approve for, D-132), `callers_changed` (a utility service's promotion found a host or a caller its request did not keep; ask again) and `callers_not_held` (it adds a host, and the approver may not approve for each caller there) (D-175); a data session's `already_open` (one is open there), `already_ended`, `too_many_sessions` (10 opened in the last hour), `no_database`, `outside_installation`, `not_listed` (the chart no longer lists its instance) and `session_refused` (the operator ended it before its role was applied) (D-116), and `binding_ends` (in production, the role binding it would be held through ends in less than a minute, D-203) |
| **Invalid** | The request itself is wrong: a field, a document, a rule of the domain | 2 | `invalid`, a deployment's `repository_required` (builds of more than one repository match, D-146), `rejected`, `invalid_image`, `image_not_allowed` (a build's, a deployment's or a promotion's image is outside the prefixes the installation runs images from, or a pipeline's image on `ghcr.io` is outside the path of its own repository; the sentence names them, D-237), `too_large`, `across_the_line`, `schema_too_long`, `schema_too_long_elsewhere`, `schema_reserved`, a role binding's `unknown_role`, a check of capabilities' `unknown_person` and `unknown_capability` (D-259), the requirement of a second factor's `date_passed` (a day before today, D-257), and for a role binding to a production environment's data its `reason_required`, `invalid_reason`, `invalid_duration` and `not_expiring` (D-203), a service entry's `not_a_service` (D-188), an AI assistant client's `invalid_url`, `port`, `host_not_named` and `unknown_assistant` (D-214, D-219), a role entry's `platform_role`, `wrong_application` and `unknown_role` (D-161), a grant's `invalid_email` and `invalid_name`, `platform_only`, `production_only` (D-105), `environment_only` (D-116), `needs_environment`, `wrong_application`, an environment's `application_required`, `confirmation_required`, an invitation's `confirmation_required` (a person an application invited, D-207), `expiry_too_long`, `invalid_expiry`, `not_ephemeral`, `ephemeral` (setting the quota of an ephemeral environment, D-143), a secret's `value_in_query`, the manifest's and `ehos.yaml`'s reasons, a pipeline's `name_not_its_own`, an environment it names but after its application (D-110) |
| **Unavailable** | Something EHOS depends on did not answer or did not take the change; trying again may work | 5 | a GitHub account's link's `github_unavailable` and `too_many_attempts` (D-222), `upgrade_in_progress` (a server of the earlier version decides nothing while an upgrade of EHOS rolls out), `cluster_refused`, `being_removed`, `not_mailed`, `mail_disabled` (D-140), `ehos_unavailable`, `not_supplied`, `too_many_calls`, a grant's `too_many_invitations` (D-112) and `too_many_role_changes` (D-267), a password reset's, a resent invitation's and a request to change an email address's `too_many_links` (D-163, D-207, D-257), mail's `too_many_messages` (D-140), `temporarily_unavailable`, `logs_unavailable`, `too_many_tails`, `secrets_unavailable`, a data session's `instance_full` (its database instance has no room for another) and `not_applied` (its role was not made in time, and EHOS ended it) (D-116) |
| **Gone** | The data existed and was erased on purpose | 1 | `subject_erased` |

## Sentences for what has none today

The console's pages already say each of their refusals in a sentence: people, role bindings,
environments, resources, applications and deployments, sign-in. Those sentences stand, and the
API's answers for the same reasons take them over. What follows has only a code today, and is what
`ehosctl` shows.

### A credential, at EHOS's API or at an application

| Code | Kind | Sentence |
| --- | --- | --- |
| `missing`, `no_credential` | Not signed in | You are not signed in. Run `ehosctl login`. |
| `expired` | Not signed in | Your sign-in has expired. Run `ehosctl login`. |
| `unknown_key`, `no_keys` | Not accepted | This installation does not recognise the key that signed your credential. Sign in again. If the refusal comes again, the application does not have the keys of EHOS yet: try again later. |
| `bad_signature`, `malformed` | Not accepted | Your credential is damaged or was not issued by EHOS. Sign in again. |
| `wrong_issuer` | Not accepted | Your credential was issued by another installation. Choose this one and sign in to it. |
| `wrong_audience` | Not accepted | Your credential is for another application or environment. |
| `disabled` | Not accepted | Your account is disabled. Ask someone who manages people to enable it. |
| `unknown_principal` | Not accepted | This installation does not know who your credential names. Sign in again. |
| `workload` | Refused | An application's credential may only read the people, check what they may do in the application, and send mail. |
| `deployment_identity` | Refused | A pipeline's credential may only make, deploy to and remove its application's ephemeral environments. |
| `no_console` | Refused | Your account opens its applications, not EHOS itself. Ask a person who manages role bindings to bind ehos.member to you. |
| `presented` | Refused | A credential an application exchanged for you may only grant a role its rule lets yours give, through that application. |
| `revoked` | Not accepted | This pipeline's credential no longer holds: its trust was removed, or the person it acts for was disabled, unlinked from the GitHub account, or lost `ehos.application.deploy`. |
| `no_capability` | Refused | None of your roles grants anything in that application and environment, so no credential was issued. Ask for a role binding there. |
| `no_route` | Not found | EHOS's API has no route `<method> <path>`. GET /api/v1 lists the routes that it has. |

### A call to an application (`ehos_contract`)

| Code | Kind | Sentence |
| --- | --- | --- |
| `missing_capability` | Refused | You may not do this: it needs `<capability>`, which none of your roles grants here. Ask for a role binding that does. |
| `unscoped_grant` | Refused | Your role grants this only for some values of `<field>`, and the role binding gives none. |
| `outside_scope` | Refused | Your role does not grant this for that `<field>`. |
| `not_found` | Not found | The application has no `<capability>`. Run `ehosctl apps` to see what it offers. |
| `not_created` | Not found | That has not been created, so nothing can be recorded about it yet. |
| `rejected` | Invalid | The application refused it: `<invariant>`. |
| `invalid` | Invalid | Some fields do not fit: `<field>` is `<required, of the wrong type, given by the application, or breaks <invariant>>`. |
| `idempotency_key_required` | Invalid | Creating this needs an idempotency key; `ehosctl` makes one unless you give your own. |
| `idempotency_key_invalid` | Invalid | An idempotency key is printable ASCII of at most 255 bytes. |
| `key_too_long` | Invalid | A value that names it is too long. |
| `body_is_not_a_json_object`, `unreadable_body`, `invalid_query_string`, `correlation_id_is_not_a_uuid` | Invalid | The request could not be read: `<what>`. |
| `idempotency_key_reused` | Conflict | That idempotency key was used for something else. Use a new one. |
| `conflict` | Conflict | Something changed it at the same moment. Try again. |
| `subject_erased` | Gone | The personal data asked for was erased. |
| `not_supplied` | Unavailable | The application could not fill in a value it supplies itself, and nothing was written. Try again. |
| `no_actor` | Not signed in | The application did not receive your credential. Run `ehosctl login`. |

### EHOS's API itself

| Code | Kind | Sentence |
| --- | --- | --- |
| `too_many_calls` | Unavailable | Too many calls. Try again in `<seconds>` seconds. A wait of 1 second says "1 second". |
| `too_large` | Invalid | The document is larger than `<n>` bytes. |
| text EHOS cannot store | Invalid | The request holds a NUL character, or bytes that are not UTF-8, which EHOS cannot store. |
| `upgrade_in_progress` | Unavailable | An upgrade of EHOS is in progress, and the server that answered still runs the earlier version, so it makes no change. Try again when the upgrade has finished. |

EHOS says `too_many_calls` in two cases. A caller whom EHOS knows made too many calls. Or one
network address sent more than 600 refused credentials in a minute, or more than 600 requests for
the keys or for the schemas. EHOS then answers 429 in place of its own refusal. The header
`Retry-After` gives the wait in seconds. A credential that EHOS accepts is not counted against the
address.

The sign-in endpoints (`/oauth/token`, `/oauth/revoke` and `/oauth/userinfo`) answer in the form of
OAuth: 429 with `slow_down`, and the same header. A browser that brings no session gets a page. The
page says "Too many requests from your network", and how long to wait.

### Linking a GitHub account

A person links their own GitHub account by signing in with GitHub. The console, its return from
GitHub and `ehosctl github link` say the same sentence for each reason.

| Code | Kind | Sentence |
| --- | --- | --- |
| `not_yours` | Refused | EHOS did not link a GitHub account. This link does not belong to your sign-in in this browser, or it ended. Start a new link. |
| `already_linked` | Conflict | EHOS did not link the GitHub account. It is linked to another person. Ask that person or a people manager to remove it. |
| `not_permitted` | Refused | EHOS did not link a GitHub account. Your account is disabled, or it no longer opens the console. Ask a person who manages people. |
| `denied` | Refused | EHOS did not link a GitHub account. You did not authorize the GitHub App on GitHub. Start a new link, and select Authorize on GitHub. |
| `github_unavailable` | Unavailable | EHOS did not link a GitHub account. GitHub did not answer in time, or did not name a GitHub user. Try again later. |
| `no_github_app` | Conflict | This installation has no GitHub App, so no one can link a GitHub account. Ask the installation administrator to run ehosctl upgrade --github-app. |
| `too_many_attempts` | Unavailable | You started 10 links in the last minute. Try again in 1 minute. |

When GitHub may still hold the person's authorization of the GitHub App, the console and
`ehosctl` add: "GitHub may still hold your authorization of the GitHub App of this installation.
Revoke it on GitHub, under Settings, Applications, Authorized GitHub Apps."

### An image that the installation does not run

An installation runs only images under the registry prefixes that its operator allows. EHOS refuses
another image at each of these steps:

- a pipeline or a person registers a build;
- a pipeline or a person deploys;
- a person asks for or approves a promotion.

The console says the same sentence before you confirm a deployment.

A pipeline has one more limit. If a pipeline registers or deploys an image on `ghcr.io`, the image
must be under the path of the repository that the pipeline runs in. EHOS takes that repository
from the token that GitHub gave the pipeline, in lowercase. An application from the template
publishes its image there. A person is not limited in this way, and an image on another registry
is limited only by the prefixes.

| Code | Kind | Sentence |
| --- | --- | --- |
| `image_not_allowed` | Invalid | This installation runs only images under `<prefixes>`. Push the image under one of them, or ask an operator to add its prefix with `ehosctl upgrade --allowed-image-prefix <prefix>`. |
| `image_not_allowed`, to a pipeline | Invalid | This pipeline can register or deploy only images under `ghcr.io/<owner>/<repository>`, the path of the repository it runs in. Push the image under that path, or ask a person who can deploy the application to deploy it. |

### A data session

| Code | Kind | Sentence |
| --- | --- | --- |
| `outside_installation` | Conflict | The database of `<application>` in `<environment>` is outside the installation, and EHOS opens no data session there. Ask the administrator of that database to make a role of your own a member of `<schema>_read` to read, or of `<schema>_write` to write, through its provider. |
| `not_listed` | Conflict | The chart no longer lists the database instance of `<application>` in `<environment>`, so EHOS opens no data session there. Ask the installation administrator to list it again under dataResources in the chart's values and upgrade EHOS. |

### A deployment bound to a database outside the installation

EHOS refuses a deployment bound to a database outside the installation until the last check of
that database passes. The refusal is `unbound`, and its `needs` give one sentence of this form:

| When | Sentence in `needs` |
| --- | --- |
| The check failed, has not run yet, or cannot be read | needs.database: `<resource>`, bound in `<environment>`, is a database outside the installation that EHOS has not found fit: `<what the check says>` |
| The resource that would get a new schema is one the chart no longer lists | needs.database: `<resource>`, bound in `<environment>`, is no longer listed by the chart, and EHOS makes no new schema on it |

What the check says is one of these sentences:

- The line of the check that failed, as the operator wrote it, or, when it wrote none: The check of `<resource>` does not pass.
- The chart no longer lists `<resource>`, so EHOS deploys nothing to it. The administrator of the installation lists it again under dataResources.
- The last check that passed is more than 3 hours away from now, or has no time. The operator checks every hour: the administrator of the installation looks at why it has not.
- The database `<resource>` has no EhosResource yet, so EHOS has not checked it. The chart writes one for each database it lists.
- EHOS has not checked `<resource>` yet. The operator checks it when its entry changes, and every hour.
- The entry of `<resource>` changed, and its check has not run since. The operator checks it again soon.
- The EhosResource of `<resource>` names another database than EHOS registered. The check runs once the chart writes it again.
- EHOS cannot read the check of the database `<resource>` now: `<what the cluster answered>`.

The administrator of the installation corrects what the check says. Deploy again once the check
passes.

| Code | Kind | Sentence |
| --- | --- | --- |
| `not_listed` | Conflict | The chart no longer lists that resource, so you cannot bind it. The installation administrator lists it again under dataResources in the chart's values and upgrades EHOS. Then bind it again. |
| `gone` | Conflict | The chart marks that database gone for good, so you cannot bind it. Choose another resource. |

### What the check of a database outside the installation finds

These are not answers of EHOS's API. The operator checks each database outside the installation
with a Job, and writes one line for each check in its `EhosResource`. The console, `ehosctl resources
show` and `ehosctl resources check` show them. When a line fails, the database is not fit, and its
sentence says what to do. The administrator's troubleshooting table in `INSTALLING.md` gives the
cause of each.

| Line | Sentence when it fails |
| --- | --- |
| `reachable` | The server does not answer: `<what the connection found>`. Check the host, the port and the address ranges of its entry. |
| `certificate` | The server's certificate does not verify against the entry's ca, for its host's name: `<what the TLS check found>`. Correct the ca or the host of its entry. Without TLS: The server does not offer TLS. Turn on TLS on the server. With a ca that holds no certificate, before any connection: The entry's ca holds no certificate in PEM. Correct the ca of its entry. |
| `channelBinding` | When the server asks for the password in clear or as md5: The server asks for the password in clear or as md5, or signs the role in unproved. Store the managing role's password as SCRAM-SHA-256, or set the entry's channelBinding to prefer. When the certificate has no hash: The server's certificate has no hash to bind the sign-in to, as with an Ed25519 key. Give the server an RSA or ECDSA certificate, or set the entry's channelBinding to prefer. When the server offers no binding: The server does not offer a bound sign-in, SCRAM-SHA-256-PLUS. Set the entry's channelBinding to prefer, or to disable behind a proxy that ends TLS. When the server refuses the binding: The server refuses the binding of the sign-in, as behind a proxy that ends TLS. Set the entry's channelBinding to disable. Each continues: Lower it only for a server you know cannot bind, such as one whose provider says so, or one you know is behind a proxy that ends TLS. |
| `signIn` | The server refuses the managing role: `<what the server said>`. Correct the password in its managingRoleSecret, or the role's rights. When the server ends the connection: The server closed the connection during the sign-in: `<what Postgrex said>`. Read the server's log for why it ended the sign-in. |
| `tlsRequired` | The server asks for a password without TLS. Make its pg_hba refuse a connection without TLS. |
| `version` | The server runs PostgreSQL `<major>`; EHOS needs 16 or later. Upgrade the server. With another major version than the entry: The server runs PostgreSQL `<major>`, and the chart lists `<version>`. Correct the entry's version. |
| `superuser` | The managing role is a superuser. Give EHOS a role of its own that is not one. |
| `createDatabase` | The managing role may create databases. Run ALTER ROLE with NOCREATEDB for it. |
| `createRole` | The managing role may not create roles. Run ALTER ROLE with CREATEROLE for it. |
| `replication` | The managing role may replicate. Run ALTER ROLE with NOREPLICATION for it. |
| `bypassRls` | The managing role may bypass row security. Run ALTER ROLE with NOBYPASSRLS for it. |
| `grantConnect` | The managing role may not grant CONNECT on the database. As the owner of the database, run GRANT CONNECT ON DATABASE ... TO it WITH GRANT OPTION. |
| `memberships` | The managing role is a member of `<roles of PostgreSQL, of the provider or of EHOS>` and `<count>` roles of your own. Revoke each from it. \du in psql lists them. The line names no role of your own unless its name starts with `ehos_`: every person who may read the resource reads it. For a role that the managing role made: The managing role made `<roles>`, and holds each by another grant than CREATE ROLE's, or with INHERIT or SET, or a role has more rights than EHOS gives. Revoke each other grant, and the INHERIT and SET options, as their grantor, or as the managing role for a grant it made itself; keep the ADMIN OPTION. Undo with ALTER ROLE what was given to the role. \drg in psql lists each grant with its grantor. |
| `publicDatabase` | PUBLIC holds `<CREATE and TEMPORARY>` on the database. Run REVOKE `<privileges>` ON DATABASE ... FROM PUBLIC. |
| `publicConnect` | PUBLIC may connect to `<databases>`. Run REVOKE CONNECT ON DATABASE ... FROM PUBLIC for each. |
| `administratorRole` | The administrator's role does not exist. Make it, or correct the entry. Or: is the managing role, is one of PostgreSQL's own roles, or is a role the provider gives every user it makes. Name your own role instead. |
| `overlap` | `<range>` covers `<the nodes, pods or services of the cluster>`. List the database's own subnets alone. |

If the entry's channelBinding is prefer or disable, the `channelBinding` line passes. It warns:
The server does not bind the sign-in to the TLS channel, and the entry sets channelBinding to
`<value>`. If the server binds: The server binds the sign-in to the TLS channel, but the entry sets
channelBinding to `<value>`. Set it to require. Each continues: Whoever holds a certificate from
the entry's ca on the path can take the managing role's password, or pass its sign-in on. If the
path may have been held, rotate the password.

The operator checks a database every hour, every 5 minutes during the first hour that its check
does not pass, and when its entry changes.

### Why a deployment's data waits, on a database outside the installation

These codes are not answers of EHOS's API. The operator gives one as the reason of a deployment's
`DataReady` condition, and the deployment waits until the cause is gone. The sentence names the
person who can remove the cause: the administrator of the installation, who lists the database in
its values, or the administrator of the database, who owns the server.

| Code | Sentence |
| --- | --- |
| `ResourceNotChecked` | EHOS has not checked the database `<resource>` yet. The deployment waits for the check, which runs when its entry changes. |
| `ResourceNotFit` | The check of the database `<resource>` does not pass: `<the line that failed>` The administrator of the installation fixes what the check says. |
| `ResourceMoved` | EHOS made the data of `<schema>` on `<where the deployment says>`, and the installation's values now give `<where the values say>`. The operator makes and drops nothing there until the administrator of the installation puts the entry `<resource>` back as it was. For a deployment decided before EHOS recorded where: The deployment does not say where EHOS made the data of `<schema>`: it was decided before EHOS recorded it, and the installation's values list `<resource>` as a database outside the installation. Deploy the application again. |
| `RoleTaken`, before anything is written | The roles of `<schema>` are another binding's, kept on an instance. |
| `Provisioning` | The provisioning Job `<job>` is starting, or is running. Once it ended: The provisioning Job `<job>`'s result cannot be read now: `<what the cluster answered>` |
| `ProvisioningUnschedulable` | The provisioning Job `<job>` cannot be scheduled: `<what the scheduler said>` |
| `ProvisioningNotStarted` | The operator could not make or read the provisioning Job: `<what the cluster answered>` |
| `DatabaseUnreachable` | The server does not answer: `<what the connection found>`. Check the host, the port and the address ranges of its entry. EHOS tries again within 5 minutes. |
| `CertificateNotVerified` | The server's certificate does not verify against the entry's ca, for its host's name: `<what the TLS check found>`. Correct the ca or the host of its entry. EHOS tries again within 5 minutes. With a ca that holds no certificate: The entry's ca holds no certificate in PEM. Correct the ca of its entry. |
| `ManagingRoleRefused` | The server refuses the managing role: `<what the server said>`. Correct the password in its managingRoleSecret, or the role's rights. EHOS tries again within 5 minutes. When the server ends the connection during the sign-in: The server closed the connection during the sign-in: `<what Postgrex said>`. Read the server's log for why it ended the sign-in. EHOS tries again within 5 minutes. When a statement is refused: The server refuses the managing role: `<what the server said>`. Give the role the rights its check lists. EHOS tries again within 5 minutes. When the role may not grant CONNECT: The managing role may not grant CONNECT on the database. As the owner of the database, run GRANT CONNECT ON DATABASE ... TO it WITH GRANT OPTION. EHOS tries again within 5 minutes. When a grant did not take: The server did not grant CONNECT on the database to `<roles>`. As the owner of the database, run GRANT CONNECT ON DATABASE ... TO the managing role WITH GRANT OPTION. EHOS tries again within 5 minutes. When the sign-in cannot be bound to TLS: the sentence of the check's `channelBinding` line. EHOS tries again within 5 minutes. |
| `ResourceNotChecked`, after an upgrade | The check of the database `<resource>` does not say what it signed in with. The deployment waits for the next check, within 5 minutes. |
| `ResourceNotChecked`, from the provisioning Job | The entry's ca is not the one the database's check verified the server against. The deployment waits for the check of the ca as it is now. EHOS tries again within 5 minutes. Or: The managingRoleSecret names another role than the one the database's check signed in as. The deployment waits for the next check, within the hour. EHOS tries again within 5 minutes. |
| `RoleTaken`, from the provisioning Job | The role `<role>` is there and is not one EHOS made for `<application>` in `<environment>`. The administrator of the database renames or drops it. EHOS tries again within 5 minutes. |
| `SchemaTaken` | The schema `<schema>` is owned by another role. The administrator of the database moves it, or gives it to `<schema>_owner`. EHOS tries again within 5 minutes. |
| `SchemaLeft` | The schema `<schema>` is there without its roles: its data was kept from an earlier deployment whose roles are gone. The administrator of the database moves or drops it. EHOS tries again within 5 minutes. |
| `ProvisioningFailed` | The provisioning Job `<job>` ended without a result; its pod's log says why. EHOS tries again within 5 minutes. When a statement is refused: The server refused a statement: `<what the server said>`. The provisioning Job's log says which. EHOS tries again within 5 minutes. When the connection breaks: The connection failed during the provisioning. EHOS tries again within 5 minutes. |
| `DataKept` | The role `<role>` was made for data that is kept, and this deployment's data is dropped with it: EHOS does not take that data. The administrator of the database drops the kept roles and schema, or keeps them. EHOS tries again within 5 minutes. For a deployment whose data is kept: The role `<role>` was made for data that is dropped with its deployment, and this deployment's data is kept: EHOS does not keep its data under it. The administrator of the database drops the roles and the schema left there. EHOS tries again within 5 minutes. |
| `DataGone` | The schema `<schema>` is not on the database, though an earlier deployment had its data ready there: the entry's host, port or database may now name another database, or the schema was dropped. EHOS makes no empty schema in its place. If the schema was dropped on purpose, a person who manages resources starts the application again without data on the page of the environment, then deploys a new version. If not, the administrator of the installation puts the entry or the data back. EHOS tries again within 5 minutes. |

### Why a removal waits, on a database outside the installation

These codes are not answers of EHOS's API either. The operator gives one as the reason of a deleted
deployment's `Removed` condition when its ephemeral environment is taken down. The deployment, and
the name of its schema, stay until the cause is gone. A deployment removed from a production
environment keeps its data, and none of these applies.

| Code | Sentence |
| --- | --- |
| `Reclaiming` | The removal Job `<job>` is starting, or is running. The reclaim Job `<job>` is starting, or is running. Before a removal Job starts: The Job `<job>`, which provisions or removes the same application's data, is still running; the removal Job waits for it. Once it ended: The removal Job `<job>`'s result cannot be read now: `<what the cluster answered>` |
| `ReclaimUnschedulable` | The removal Job `<job>` cannot be scheduled: `<what the scheduler said>` |
| `NotReclaimed` | The operator could not make or read the removal Job, or delete a password: `<what the cluster answered>` |
| `DatabaseUnreachable` | The reclaim Job cannot reach the database outside the installation: `<what the check found>` The teardown waits, and the reclaim Job runs again. From the removal Job: the sentence of the same code above. |
| `CertificateNotVerified`, `ManagingRoleRefused` | The sentences of the same codes above, from the removal Job. |
| `ReclaimFailed` | The reclaim Job `<job>` failed; it runs again. The database's last check found that it answers, so the reclaim Job's log says why. |
| `SchemaNotDropped`, after the reclaim Job | The schema `<schema>` is still there: its roles are dropped only once the reclaim Job has dropped it. EHOS tries again within 5 minutes. Before the reclaim Job, this code is not a reason: the operator then starts the reclaim Job. |
| `RoleKept` | The role `<role>` is not made by EHOS to be dropped with `<application>` in `<environment>`: EHOS keeps it, the binding's other roles and its schema. The administrator of the database drops it. EHOS tries again within 5 minutes. With several roles, the sentence names them all and says "them". |
| `ResourceMoved` | The sentence of the same code above: the removal drops nothing, and deletes no password, until the entry is back. On a database marked gone, the passwords of a binding made on an instance stay. For a deployment decided before EHOS recorded where: The deployment does not say where EHOS made the data of `<schema>`: it was decided before EHOS recorded it, and the installation's values list `<resource>` as a database outside the installation. EHOS drops nothing there until the administrator of the cluster writes the entry's place into the deployment's spec.data.location. |
| `RemovalFailed` | The removal Job `<job>` ended without a result; its pod's log says why. EHOS tries again within 5 minutes. When a statement is refused, such as the drop of a role that still owns something: The server refused a statement: `<what the server said>`. The removal Job's log says which. EHOS tries again within 5 minutes. When the connection breaks: The connection failed during the removal. EHOS tries again within 5 minutes. |

### Why an upgrade is refused, for a database outside the installation

These are not answers of EHOS's API. Before an upgrade changes anything, a Job of the chart prints
the first sentence in its log, which `kubectl -n ehos-system logs job/<release>-upgrade-check` shows,
and the upgrade fails; Helm changes nothing of the release, and says only that its hook failed. When an
upgrade runs without Helm's hooks, `bin/migrate` refuses with the second sentence, the new
governance plane does not start, and the one before it keeps serving.

| Where | Sentence |
| --- | --- |
| The Job before the upgrade | The chart takes away, or changes the host, the port, the database or the provider of, `<resources>`, which resource bindings name, so their workloads would reach a database without their schema, or none. Put each entry back as it was, and upgrade again. Helm changes nothing of the release. |
| `bin/migrate` | The chart takes away, or changes the host, the port, the database or the provider of, `<resources>`, which resource bindings name, so their workloads would reach a database without their schema, or none. Put each entry back as it was, and upgrade again. EHOS registered nothing. |

### An Enterprise feature that is off

An Enterprise feature works only while an Enterprise license in force names it. When a person or a
pipeline asks for an action that needs a feature that is off, EHOS refuses the action. EHOS checks
the capability first, so a caller that does not hold it gets `missing_capability`. An action that
removes or protects what the feature set up does not ask for the license.

The API answers 409 with `{"error": "enterprise_required", "feature": "<name>", "state":
"<state>", "message": "<sentence>"}`. A script that must tell the states apart reads `state`. The
sentence is the first sentence of the row, then the next step for the caller. A caller who holds
`ehos.license.manage` gets the first next step, and anyone else the second. `<Label>` is the name of
the feature that the console shows, and `<date>` is a day in UTC, as "18 January 2030".

| Code and state | Kind | Sentence | Next step, with `ehos.license.manage` | Next step, without it |
| --- | --- | --- | --- | --- |
| `enterprise_required`, `not_licensed` | Conflict | `<Label>` is an Enterprise feature, and the license in force does not turn it on. | Install an Enterprise license that names it on the License page, or with `ehosctl license install <file>`. | Ask an administrator of EHOS for an Enterprise license that names it. |
| `enterprise_required`, `starts_later` | Conflict | `<Label>` is an Enterprise feature, and the Enterprise license that turns it on starts on `<date>`. | — | — |
| `enterprise_required`, `lapsed` | Conflict | The Enterprise license ended on `<date>`, so `<label>` adds nothing new. What it set up still holds. | Install a new Enterprise license on the License page, or with `ehosctl license install <file>`. | Ask an administrator of EHOS for a new Enterprise license. |

### The recipients of the role `ei`

A recipient is a system outside the installation that reads production applications through the
role `ei` ([the installation API](installation-api.md#the-recipients-of-the-role-ei)). A new
recipient, and a key that ends later than every key the recipient ever had, also need the
Enterprise feature "Export to Empowered Intelligence". While it is off, EHOS refuses them as
`enterprise_required`, as the section above says.

| Code | Kind | Sentence |
| --- | --- | --- |
| `forbidden` | Refused | Managing the recipients of the ei role needs ehos.ei_recipient.manage. Ask an administrator of EHOS to do it. |
| `not_found` | Not found | EHOS has no such recipient or key. List the recipients to see them. |
| `not_enabled` | Conflict | This installation does not run the ei role, so a key file has no address to name. Turn the role on with ehosctl install --version `<the version that runs>` --ei, or with the chart value ei.enabled, then try again. |
| `taken` | Conflict | A recipient has this name already. Give another name, or remove that recipient first. |
| `key_not_offered` | Conflict | EHOS kept the key it has. The ei role did not offer a key of this fingerprint at the last read, or EHOS replaced that key before. Read the key again to see what the role offers. |
| `two_keys` | Conflict | This recipient has two live keys already. Remove the key it no longer uses, then add the new key. |
| `invalid` | Invalid | The request has a field EHOS does not take, or a body EHOS did not read. Send a JSON object with the content type application/json. A new recipient takes name and expiresInDays, and a new key takes expiresInDays. |
| `invalid_name` | Invalid | Give the recipient a name of 1 to 256 characters with no line break or control character. |
| `invalid_expiry` | Invalid | A key lives 1 to 365 days. Give expiresInDays as a whole number in that range. |

### A second factor that EHOS requires of everyone

From the day an administrator sets, a person with no second factor can open only the page that
adds one. EHOS refuses the sign-in of such a person's terminal or application, and does not renew its
credential. The terminal or the application gets the error `invalid_grant` of OAuth, with this
sentence as its description.

| Code | Kind | Sentence |
| --- | --- | --- |
| `invalid_grant` | Not signed in | a second factor is required; add one in the console, then sign in again |
| `second_factor_required` | Conflict | EHOS did not remove your last second factor. EHOS requires a second factor of everyone, so add another one first. |
| `no_second_factor` | Conflict | EHOS did not set the day. You have no second factor, and the requirement would stop you. Add one on the tab Second factor of your account first. |
| `date_passed` | Invalid | EHOS did not set the day. The day has passed. Choose today or a later day. |

## Where the codes come from

EHOS decides its refusals in its contexts, each through `Ehos.Audit.decide/4` (`lib/ehos/`), and
the console turns them into sentences in each page's `refusal/1` or `message/1`, and a controller of
its API in its own where no page says them (`EhosWeb.VersionController.refusal/1`). The sentences
of `enterprise_required` are `EhosWeb.EnterpriseRequired`'s, for the console and the API alike. Its API's
transport refusals are in `lib/ehos_web/plugs/`. An application's are `EhosContract.Plug`'s,
`EhosContract.Authorizer`'s and `EhosContract.Auth`'s, in `ehos_contract` and
`ehos_contract_auth`. The operator's reasons for a deployment are in `lib/ehos/operator/`. A new reason gets its sentence and its kind here, in the change that adds
it.
