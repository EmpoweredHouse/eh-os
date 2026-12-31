# The licensing protocol

This page lists each message that an installation and the license server
`get-license.empowered.house` send each other, and the fields of each message. It is for the
developers of the installation's client and of the license server. The words "installation",
"environment" and "utility service" are the words of the
[glossary](architecture/glossary.md). An example file shows each exchange in full, with each signed
token decoded. The tests of eh-os and of the license server use the same files.

## What the protocol does

An installation uses the protocol for four things:

- It registers one time, and receives a CE license.
- It sends a report at an interval that its license sets, and receives its licenses and revocations
  in the answer.
- It opens the page where a person asks for Enterprise, and learns the state of the request in
  the answers to its reports.
- It learns that a signing key of the license server is revoked. It receives the licenses of that
  key signed again by the recovery key of the same edition.

The installation checks each license without a call to the license server. If the license server
does not answer, the licenses that the installation holds stay in force.

## The parts of the protocol

| Part | Value |
| --- | --- |
| Address of the license server | `https://get-license.empowered.house`, a setting of the chart |
| Transport | HTTPS through the egress proxy of the governance plane. The installation verifies the certificate against the public CAs and follows no redirect. |
| Bounds of a call | The installation waits at most 10 seconds for an answer, and reads at most 1 MiB of it. |
| Bounds of an answer | The installation refuses an answer as malformed past these bounds: `expires_in` at most 3600 seconds, `interval` from 1 to 60 seconds, a `device_code` of at most 2048 bytes, a `user_code` of at most 32 bytes, an `https` address to open of at most 2048 bytes with no user name in it, at most 32 licenses, 256 revoked licenses with a `jti` of at most 128 bytes each, 8 statements that revoke a key, and an `error` code of 1 to 64 lowercase letters, digits or `_`, which is not `ok`, `timeout`, `too_large`, `unreachable` or `malformed` and does not start with `status_`: the installation keeps these words for how a call ended. No string holds a NUL. A license or a statement that is longer than 16000 bytes is refused alone. The bounds of an Enterprise request's state are in [its own section](#the-state-of-an-enterprise-request). |
| Signatures | JWTs (RFC 7519) signed with Ed25519 (`alg` `Ed25519`, RFC 9864) |
| Identifier of the installation | The RFC 7638 thumbprint of the public key of the installation: SHA-256, base64url |
| Signing keys | Five keys, each with one role. The [file of keys](#the-file-of-keys) lists them. |
| Identifier of a signing key (`kid`) | The RFC 7638 thumbprint of the public key |
| Registration | The OAuth 2.0 device authorization grant (RFC 8628) |
| Time | Seconds since 1 January 1970 UTC |
| Clock skew | An `iat` may be ahead of the clock of the receiver by at most 60 seconds. |

The address of the license server is the same string in three places:

- the `iss` of each license;
- the `aud` of each request, and the start of the `aud` of the token that opens the Enterprise
  page;
- the `iss` of each statement that revokes a key.

### The file of keys

A release of EHOS carries a public key in each of five roles, each key one time, under its
`kid`. Each key has one role, and the role sets the edition of the licenses that the key may sign.
The `online` mark says whether the license server may hold the key.

| `role` | Name | Edition | `online` | What the key signs |
| --- | --- | --- | --- | --- |
| `community` | Community key | `ce` | `true` | CE licenses whose `report` is from 1 to 30 |
| `enterprise` | Enterprise key | `ee` | `true` | EE licenses whose `report` is from 1 to 30, for 15 months at most |
| `closed_network` | Closed-network key | `ee` | `false` | EE licenses, and CE licenses whose `report` is `none` |
| `community_recovery` | Community recovery key | `ce` | `true` | The statement that revokes the Community key, and then the licenses of the Community key |
| `enterprise_recovery` | Enterprise recovery key | `ee` | `true` | The statement that revokes the Enterprise key or the closed-network key, and then the licenses of the Enterprise key |

The license server holds the Community key and the Enterprise key. The founders keep the
closed-network key and the two recovery keys outside the license server. A recovery key goes into
the license server only after the key that it replaces leaks. If a recovery key replaces a key,
the next release carries it in the role of that key, with a new recovery key.

Each key in the file of keys has the fields `kty` (`OKP`), `crv` (`Ed25519`), `x`, `kid`, `role`
and `online` (`true` or `false`), and no `edition`. A release never removes a `kid`: the `kid`
stays in `keys`, or moves to `revoked_kids`. To revoke a key, a release lists its `kid` in
`revoked_kids`. The governance plane does not start, and so trusts no key of the file, if one of
these is true:

- The file lists a `kid` two times.
- A key has an unknown `role`, such as `signing` or `standby`.
- A key has no `online` mark, or a mark that is not `true` or `false`.
- The file does not have exactly one recovery key of each edition that is not revoked.

### Replace a key that did not leak

EmpoweredHouse can replace the Community key or the Enterprise key when the key did not leak. An
installation that reports keeps its licenses, and no statement revokes the old key.

1. A release carries the new key beside the old key, with the same role. The installation trusts a
   license that either key signed.
2. When no supported release lacks the new key, EmpoweredHouse changes the secret of the license
   server to the new key. At the next answer to a report, the license server signs each license
   again with the new key. EmpoweredHouse then deletes the old private key.
3. A later release lists the `kid` of the old key in `revoked_kids`, at least 30 days after
   step 2. That is the longest time between two reports that a license sets. An installation on
   that release refuses a license that the old key signed.

If an installation took no license of the new key after step 2, the release of step 3 drops its
licenses of the old key. If it then holds no license, it registers again from its License page.
Its EE license comes back in the answer to its first report after that.

The closed-network key signs licenses that make no report, so the license server cannot sign
them again. A founder signs the licenses of each closed network again with the new key, and the
closed network installs them as files. The CE license with `report` `none` of a closed network
never ends. So the old closed-network key stays in `keys` until each closed network has the
licenses of the new key. Then a later release lists the old `kid` in `revoked_kids`, and a founder
deletes the old private key.

A recovery key has no second key beside it. The file has exactly one recovery key of each edition
that is not revoked.

### Keys in signed tokens

No header of a signed token carries a key (`jwk`, `jku`, `x5u` or `x5c`). The receiver refuses a
token whose header has one.

## Register an installation

The administrator of the installation starts the registration. The installation asks for a code,
and shows the code and the address to the administrator. The installation polls until it receives
the license. The administrator does these steps on the page of the license server:

1. Open the address. The page needs no account.
2. Enter the code, if the address does not hold it.
3. Type the name of the company and an email, and accept the terms.
4. Compare the identifier of the installation that the page shows with the identifier in the
   console.
5. Open the link that the license server sends to the email.

The link holds for 15 minutes and for one use, and never after the code expires. After the
approval, the next poll receives the CE license. If the code expired first, the page says so, and
the administrator starts the registration again.

In the browser that filled the page, the link approves the registration in one click. In another
browser, the first press of **Confirm the registration** approves nothing. The page then shows the
identifier of the installation and the name of the company. It asks the person to compare the
identifier with the one that the installation shows. **Confirm the registration** then approves
the registration. **This was not me** refuses the code.

The mail shows the identifier of the installation and the name of the company, as data that the
person typed. A person who receives a link for a code that a stranger sent sees an identifier, but
cannot compare it without the console of that installation. So the registration does not prove
that the person runs the installation. Before an issuer accepts an Enterprise request, they ask the email of the
registration to read the identifier from the console.

A stranger can type the email of another person on the page, with the code of the stranger. The
license server then sends that person a link. If the person confirms it in another browser with
no comparison, the license server registers the installation of the stranger. That installation then has the
email of the person on record.

The name of the company is the `org` of the CE license, as the administrator typed it: from 1 to
200 bytes, with no control or format characters. No account confirms it. A CE license turns on no
feature, so the name is not checked. The license server limits the tries for each code, each email
and each client, refusals of the registration included. A person who sees or guesses a code can
still refuse that registration once, and the administrator then starts again. These steps are not part of the protocol:
the installation sees only the answers to its polls.

### The assertion of the installation

Each request of the registration carries an assertion: a JWT that the installation signs with its
private key. The assertion follows RFC 7523, and carries the public key of the installation in
`cnf.jwk` (RFC 7800). The license server learns the key of the installation from the assertion.

| Header | Value |
| --- | --- |
| `alg` | `Ed25519` |
| `typ` | `ehos-registration+jwt` |
| `kid` | The identifier of the installation |

| Claim | Value |
| --- | --- |
| `iss` | The identifier of the installation |
| `sub` | The identifier of the installation |
| `aud` | The address of the license server |
| `iat` | The time when the installation signed the assertion |
| `exp` | At most 300 seconds after `iat`. The examples use 60 seconds. |
| `jti` | A new unique value for each request |
| `cnf.jwk` | The public key of the installation, with no private part |

The license server refuses the request unless each of these is true:

- The header has `typ` `ehos-registration+jwt` and `alg` `Ed25519`, and carries no key.
- The signature holds with `cnf.jwk`, under `Ed25519` only.
- The RFC 7638 thumbprint of `cnf.jwk` is `iss`, `sub`, `client_id` and the `kid` of the header.
- `aud` is the address of the license server.
- `iat` is at most 60 seconds ahead of its clock, `exp` is not passed, and `exp` is at most
  300 seconds after `iat`.
- It did not receive the `jti` before. It keeps each `jti` until the `exp` of its assertion.

The signature proves that the installation holds the private key. Without it, a person who knows
the public key of an installation could register its identifier.

### Ask for a code

`POST /oauth/device_authorization`, as `application/x-www-form-urlencoded`:

| Field | Value |
| --- | --- |
| `client_id` | The identifier of the installation |
| `scope` | `license` |
| `client_assertion_type` | `urn:ietf:params:oauth:client-assertion-type:jwt-bearer` |
| `client_assertion` | The assertion |

The answer is `200` with the fields of RFC 8628:

| Field | Value |
| --- | --- |
| `device_code` | The code that the installation sends when it polls |
| `user_code` | The code that the administrator enters, such as `KQTR-WMZB` |
| `verification_uri` | `https://get-license.empowered.house/register` |
| `verification_uri_complete` | The same address, with the code in it |
| `expires_in` | The time in seconds until the code expires, such as 900 |
| `interval` | The time in seconds between two polls, such as 5 |

Example: [01-device-authorization.json](../test/support/fixtures/licensing/protocol/01-device-authorization.json).

### Poll for the license

`POST /oauth/token`, as `application/x-www-form-urlencoded`, one time in each `interval`:

| Field | Value |
| --- | --- |
| `grant_type` | `urn:ietf:params:oauth:grant-type:device_code` |
| `device_code` | The `device_code` of the answer |
| `client_id` | The identifier of the installation |
| `client_assertion_type` | `urn:ietf:params:oauth:client-assertion-type:jwt-bearer` |
| `client_assertion` | A new assertion |

Each answer has the header `cache-control: no-store`.

| Answer | What it means | What the installation does | Example |
| --- | --- | --- | --- |
| `400`, `authorization_pending` | The administrator did not finish the page, or did not open the link in the mail yet. | It polls again after `interval`. | [02](../test/support/fixtures/licensing/protocol/02-token-pending.json) |
| `400`, `slow_down` | The installation polled too often. | It adds 5 seconds to `interval` for this poll and each poll after it. | [03](../test/support/fixtures/licensing/protocol/03-token-slow-down.json) |
| `400`, `access_denied` | A person refused the registration on the page of the license server. | It stops and stays unregistered. | [04](../test/support/fixtures/licensing/protocol/04-token-denied.json) |
| `400`, `expired_token` | The code expired. | It stops. The administrator starts the registration again. | [05](../test/support/fixtures/licensing/protocol/05-token-expired.json) |
| `200` | The administrator opened the link, and the license server approved the registration. | It checks the license and keeps it. | [06](../test/support/fixtures/licensing/protocol/06-token-success.json) |

An answer `400` has the error code in the field `error`. An answer `200` has two fields:

| Field | Value |
| --- | --- |
| `access_token` | The CE license |
| `token_type` | `N_A`, because the token is a license and not an access token |

The answer to the registration holds only the CE license. Other licenses come in the answers to the
reports.

## Send a report

The installation sends a report at the interval that the `report` claim of its license in force
sets. If `report` is `none`, the installation sends no report. If an administrator turns the full
report off, the installation sends the minimal report.

The installation sends a report more often in two cases, so that an administrator sees a change
soon:

- While an Enterprise request waits for a decision or for its license, the installation sends a
  report every 15 minutes for 2 days after the request, and then every hour.
- For one hour after an administrator opens the page to ask for Enterprise, the installation sends
  a report every 15 minutes.

An administrator can also send a report at any time with **Check now** or
`ehosctl license refresh`.

`POST /api/v1/reports`, with the header `content-type: application/jwt`. The body is the report: a
JWT in compact form, which the installation signs with its private key. The License page shows
these bytes, and the license server keeps their SHA-256.

| Header | Value |
| --- | --- |
| `alg` | `Ed25519` |
| `typ` | `ehos-report+jwt` |
| `kid` | The identifier of the installation |

| Claim | Report | Value |
| --- | --- | --- |
| `iss` | minimal and full | The identifier of the installation |
| `aud` | minimal and full | The address of the license server |
| `iat` | minimal and full | The time when the installation signed the report |
| `jti` | minimal and full | A new unique value for each report |
| `license` | minimal and full | The `jti` of the license in force |
| `version` | minimal and full | The version of EHOS, such as `1.0.0` |
| `image` | minimal and full | The digest of the image that the governance plane runs, such as `sha256:4e7a…`, or `null` |
| `commit` | minimal and full | The commit that the image was built from, or `null` |
| `applications` | full | The number of applications |
| `utility_services` | full | The number of utility services |
| `environments` | full | The number of environments |
| `features_in_use` | full | The features in use that the license in force names, as names from the list of the release |

A report has no other claims.

The `image` claim has `sha256:` and 64 lowercase hex digits, and names no registry. The chart
gives the governance plane this digest. The `commit` claim is the commit that the build of the
image gives, usually 40 lowercase hex digits. A process that does not know a value sends `null`,
such as a process that runs without the chart. The license server accepts a report with any
value in these claims, and does not refuse the report for them.

The license server does not read `image` and `commit` yet. When it does, it keeps `image` only in
the form above, and `commit` only as 40 or 64 lowercase hex digits. It reads another form as
`null`. After it answers, it compares them with the release of `version`. If they do not agree,
it shows a flag to the staff of EmpoweredHouse. The flag does not change the answer, and the
installation does not see it.

The license server refuses the report unless each of these is true:

- The header has `typ` `ehos-report+jwt` and `alg` `Ed25519`, and carries no key.
- `iss` is an installation that registered, and the `kid` of the header is `iss`.
- The signature holds with the key that the license server learned at registration, under
  `Ed25519` only.
- `aud` is the address of the license server.
- `iat` is at most 300 seconds before its clock, and at most 60 seconds ahead of it.
- It did not receive the `jti` before. It keeps each `jti` for 300 seconds after its `iat`.

Examples: [07, the full report](../test/support/fixtures/licensing/protocol/07-report-nothing-new.json)
and [08, the minimal report](../test/support/fixtures/licensing/protocol/08-report-minimal.json).

### The answer to a report

The answer is `200`, `application/json`, with three lists and the state of an Enterprise request.
Each field is in each answer, also when it is empty.

| Field | Value |
| --- | --- |
| `licenses` | Each license of the installation that did not end, as a JWT |
| `revoked_licenses` | Each revoked license of the installation, as `{"jti", "exp"}`. A revoked CE license has no `exp`. |
| `revoked_keys` | Each statement that a key is revoked, as a JWT |
| `enterprise_request` | The [state](#the-state-of-an-enterprise-request) of the last Enterprise request of the installation, or `null` if the installation did not ask |

The license server does not sign the answer. The installation trusts it because it comes over the
verified connection of the report, and because a revocation can only turn a feature off.

When the installation receives an answer, it does these steps in this order:

1. It checks each statement. It keeps the `kid` of each statement that passes the checks as
   revoked, and deletes each license that the revoked key signed.
2. It deletes each revoked license, and keeps its `jti`. It keeps an EE `jti` until 1 day after
   `exp`, and a CE `jti` with no end.
3. It checks each license against the revoked keys and `jti`s, and keeps each license that passes
   the checks. It keeps with each license that it came in the answer to a report. If the address
   of the license server in the chart is not the `iss` of the license, it does not keep this.

| Case | The answer | Example |
| --- | --- | --- |
| Nothing is new | The licenses that the installation holds | [07](../test/support/fixtures/licensing/protocol/07-report-nothing-new.json) |
| A new license | The CE license and a new EE license | [09](../test/support/fixtures/licensing/protocol/09-report-new-license.json) |
| An EE license for all Enterprise features, after the list of features gained one | The CE license, and the EE license held, signed again with the same `jti`, `iat`, `nbf` and `exp` and with the new name. The installation keeps it in place of the one it held, and refuses a later token of it that names fewer features. | [29](../test/support/fixtures/licensing/protocol/29-report-license-gains-feature.json) |
| A revoked license | The CE license, and the EE license in `revoked_licenses` | [10](../test/support/fixtures/licensing/protocol/10-report-revoked-license.json) |
| A revoked key | A statement signed by the Community recovery key, and the CE license signed again by it | [11](../test/support/fixtures/licensing/protocol/11-report-revoked-key.json) |
| A license signed by a key of the other edition | The CE license, and an EE license that the Community key signed. The installation refuses the EE license. | [16](../test/support/fixtures/licensing/protocol/16-report-wrong-edition-key.json) |
| A statement from the recovery key of the other edition | The CE and EE licenses, and a statement in which the Community recovery key revokes the Enterprise key. The installation refuses the statement. | [17](../test/support/fixtures/licensing/protocol/17-report-wrong-edition-revocation.json) |
| A license with no reports from a key marked online | The CE license, and an EE license whose `report` is `none`, signed by the Enterprise key. The installation refuses the EE license. | [18](../test/support/fixtures/licensing/protocol/18-report-online-key-no-report.json) |
| An Enterprise request waits for a decision | The CE license, and the request as `waiting` | [20](../test/support/fixtures/licensing/protocol/20-report-enterprise-waiting.json) |
| An issuer accepted the request | The CE license, and the request as `accepted` | [21](../test/support/fixtures/licensing/protocol/21-report-enterprise-accepted.json) |
| The terms are agreed | The CE license, and the request as `accepted` with `terms_agreed` `true` | [24](../test/support/fixtures/licensing/protocol/24-report-enterprise-terms-agreed.json) |
| The request has a license | The CE license, the new EE license, and the request as `licensed` with the `jti` of the EE license | [22](../test/support/fixtures/licensing/protocol/22-report-enterprise-licensed.json) |
| The issuer closed the request | The CE license, and the request as `closed` with a reason | [23](../test/support/fixtures/licensing/protocol/23-report-enterprise-closed.json) |

### Refusals

A refusal is `400`, `application/json`, with the fields `error` and `error_description`. The
license server keeps nothing from a refused report.

| `error` | What occurred | What the installation does | Example |
| --- | --- | --- | --- |
| `invalid_audience` | The `aud` of the report is not the address of this license server. | It records the refusal. An administrator checks the address in the setting of the chart. | [12](../test/support/fixtures/licensing/protocol/12-report-refused-audience.json) |
| `replayed_report` | The license server received a report with this `jti` before. | It sends a new report with a new `jti`. | [13](../test/support/fixtures/licensing/protocol/13-report-refused-replay.json) |
| `stale_report` | The `iat` of the report is more than 300 seconds old, or more than 60 seconds ahead. | It records the refusal. An administrator checks the clock of the installation. | [14](../test/support/fixtures/licensing/protocol/14-report-refused-stale.json) |
| `invalid_signature` | The signature does not hold with the key of the installation, or the header is not correct. | It records the refusal, and the License page shows it. | [15](../test/support/fixtures/licensing/protocol/15-report-refused-signature.json) |
| `unknown_installation` | No installation registered with this identifier. | It records the refusal. An administrator registers the installation again. | none |

### When the license server cannot sign

If the license server cannot sign a license that the answer must hold, it answers `503`, with the
error code `temporarily_unavailable`. The license server keeps the report, but the answer holds
no license, no revocation and no state of a request, for either edition.

The installation records the report as `status_503` and keeps the licenses that it holds. It sends
the report again after 5 minutes. After each failure in a row it waits two times longer, to at
most 1 day.

## Ask for Enterprise

An administrator of the installation asks for an EE license on a page of the license server. The
administrator opens the page from the License page of the console, or with
`ehosctl license request-enterprise`. The page shows the company name of the registration, and
asks for the data of the invoice. An issuer of EmpoweredHouse checks the legal name of the
company. The EE license comes in the answer to a report, as each license does.

The installation does not send the request. It signs a token that opens the page for it, and
the administrator's browser opens this address:

```text
https://get-license.empowered.house/enterprise#<token>
```

The token is in the fragment of the address. A browser does not send the fragment, so no log
and no `Referer` header carries the token.

1. The page reads the token from the fragment, and posts it to the license server.
2. The license server checks the token, and opens the page for the installation for 30 minutes
   in the session of the browser.
3. The administrator checks the legal name, and types the country, the address and an optional
   tax number. The page asks for no contact: it says that EmpoweredHouse writes to the email of
   the registration.
4. The administrator sends the request. The page says what comes next, with no date.

The page does not show the identifier of the installation. The token proves the installation, so
the administrator has nothing to compare.

These steps are not part of the protocol. The installation sees only the state of the request in
the answers to its reports. The page refuses a request while the installation has an open
request, or while it holds no CE license in force at the license server, and says why.

An installation has at most one open request. A request is open while it is `waiting` or
`accepted`. The administrator can ask again when the last request is `licensed` or `closed`.

An installation asks only while it holds a CE license in force at the license server. A license
is in force there while the clock of the license server is in its period, and no issuer revoked it.
An installation that also holds an EE license in force asks for the next period. An issuer then
issues an EE license whose `nbf` is the `exp` of the last EE license that the installation holds.
So the periods follow each other with no gap.

### The token that opens the page

| Header | Value |
| --- | --- |
| `alg` | `Ed25519` |
| `typ` | `ehos-enterprise-page+jwt` |
| `kid` | The identifier of the installation |

| Claim | Value |
| --- | --- |
| `iss` | The identifier of the installation |
| `aud` | The address of the license server, followed by `/enterprise` |
| `iat` | The time when the installation signed the token |
| `exp` | At most 600 seconds after `iat`. EHOS uses 600 seconds. |
| `jti` | A new unique value for each token, from 1 to 128 bytes |

A token has no other claims. EHOS signs a token only for a person who may manage the license of
the installation.

`POST /enterprise/open`, as `application/x-www-form-urlencoded`, from the page in the browser:

| Field | Value |
| --- | --- |
| `token` | The token from the fragment of the address |

The form also carries the CSRF token of the session of the page. The license server opens the
page only if each of these is true. If one is false, it answers `403` and shows no installation:

- The header has `typ` `ehos-enterprise-page+jwt` and `alg` `Ed25519`, and carries no key.
- `iss` is an installation that registered, and the `kid` of the header is `iss`.
- The signature holds with the key that the license server learned at registration, under
  `Ed25519` only.
- `aud` is the address of the license server followed by `/enterprise`.
- `iat` is at most 60 seconds ahead of its clock, `exp` is not passed, and `exp` is after `iat`
  and at most 600 seconds after it.
- It did not receive the `jti` before. It keeps each `jti` until its `exp`, so a token opens the
  page once.

The page says the same for each refusal, so a person cannot learn which tokens are real. If the
token passes, the license server answers `302` to `/enterprise`.

| Case | Answer | Example |
| --- | --- | --- |
| The token passes the checks | `302` to `/enterprise` | [26](../test/support/fixtures/licensing/protocol/26-enterprise-page-opened.json) |
| `exp` has passed | `403` | [27](../test/support/fixtures/licensing/protocol/27-enterprise-page-refused-expired.json) |
| The license server received the `jti` before | `403` | [28](../test/support/fixtures/licensing/protocol/28-enterprise-page-refused-used.json) |

### The state of an Enterprise request

Each answer to a report carries the state of the last request of the installation as an object:

| Field | Value |
| --- | --- |
| `id` | The identifier of the request: from 1 to 128 letters, digits, `.`, `_` or `-` |
| `state` | `waiting`, `accepted`, `licensed` or `closed` |
| `asked_at` | The time when the license server received the request |
| `terms_agreed` | `true` after the company and EmpoweredHouse agree the terms, else `false` |
| `decide_by` | A target of EmpoweredHouse for a decision, for earlier releases. It can be missing. |
| `license_by` | Only in `accepted` and `licensed`, after the terms are agreed. A target of EmpoweredHouse for the EE license, for earlier releases. It can be missing. |
| `license` | Only in `licensed`. The `jti` of the EE license: from 1 to 128 letters, digits, `.`, `_` or `-`. |
| `reason` | Only in `closed`. A sentence for the administrator that the issuer wrote, from 1 to 1000 bytes of UTF-8. |

Each time is an integer from 0 to 253402300799, the last second of the year 9999.

| `state` | What it means |
| --- | --- |
| `waiting` | The license server received the request. An issuer did not decide yet. |
| `accepted` | An issuer accepted the request. If the terms are not agreed within 30 days of the decision, the issuer closes the request. |
| `licensed` | An issuer issued an EE license for the request, with the legal name that the issuer checked as its `org`. The license comes in `licenses` while it has not ended. |
| `closed` | The issuer closed the request with no license. |

`decide_by` and `license_by` are targets of EmpoweredHouse, not promises to the company. The
installation, `ehosctl` and the page of the license server do not show them. An earlier release
shows them as promises on its License page until it upgrades. An earlier release of EHOS also does
not show a request whose `decide_by`, or whose `license_by` in `licensed`, is missing or empty. So the license server sends both, with real times, while a supported release needs them.
The installation accepts a state without them.

If a state has no `terms_agreed`, the installation reads `terms_agreed` as `true` when the state
has `license_by`, and as `false` when it does not.

The state only informs the administrator. It does not turn a feature on or off: only a license does.
So if the object is not in these bounds, the installation ignores it, and keeps the rest of the
answer. An unknown value of `state` is outside the bounds. If the answer has no
`enterprise_request`, the installation reads it as `null`: the answer is not malformed.

The installation shows `reason` as text. It shows each control or format character as a code, and
never sends it to a terminal as it is.

## The license

A license is a JWT that the license server signs. The installation checks it with no network
call.

| Header | Value |
| --- | --- |
| `alg` | `Ed25519` |
| `typ` | `ehos-license+jwt` |
| `kid` | The identifier of a key that the release of EHOS carries, whose role may sign this license |

| Claim | Value |
| --- | --- |
| `iss` | The address of the license server |
| `sub` | The identifier of the installation |
| `org` | The name of the company. In a CE license, the name that the administrator typed at registration. In an EE license, the legal name that an issuer checked. |
| `edition` | `ce` or `ee` |
| `features` | The names of the Enterprise features. A CE license has an empty list. |
| `report` | The days between two reports, from 1 to 30, or `none` |
| `jti` | The identifier of the license |
| `iat` | The time when the license server signed the license |
| `nbf` | The time from which the license holds |
| `exp` | The time until which an EE license holds. A CE license has no `exp`. |

The names in `features` come from the list of Enterprise features, in
[priv/licensing/features.json](../priv/licensing/features.json). The list is part of the protocol.
The license server reads it from eh-os at the commit of the example files, so an issuer chooses
from the same names and labels that the installation knows. Each entry of the list has these
fields:

| Field | Value |
| --- | --- |
| `name` | The name in `features`, in lower snake case. A name is never used again or changed. |
| `label` | The name of the feature that a person reads |
| `record` | The decision record that draws the line of the feature, as `D-n` |
| `retired` | `true` when no release carries the code of the feature any more |

An entry is never removed, and only `retired` changes, from `false` to `true`. A name in a license
that the release does not know turns nothing on.

An EE license is for all Enterprise features, or for features that an issuer chose. A license for
all features names every entry of the list, retired entries included. The license server signs
it again at each answer to a report, with every entry of the list at that time. When the list
gains an entry, the next answer brings the same license with one name more. The installation turns
the feature on when its release has it. A license that allows no report is signed one time,
so it names the entries of the day when it was signed.

The installation refuses a license if one of these is true:

- `typ` is not `ehos-license+jwt`, or `alg` is not `Ed25519`.
- The release does not carry the `kid`.
- The `kid` is revoked, by a statement or by a mark of the release.
- `edition` is not `ce` and not `ee`.
- The role of the key does not sign the edition of the license. An EE license needs a key of
  edition `ee`. A CE license whose `report` is from 1 to 30 needs a key of edition `ce`. A CE
  license whose `report` is `none` needs a key of edition `ee`.
- The header carries a key.
- The signature does not hold.
- `iss` is not the address of the license server, or `sub` is not the identifier of the
  installation.
- `iat` is ahead of the clock of the installation by more than 60 seconds.
- `edition` is `ce`, and `features` is not empty.
- `edition` is `ce`, and the license has an `exp`.
- `edition` is `ee`, and `exp` is missing, not after `nbf`, or not ahead of the clock.
- `report` is not from 1 to 30 and not `none`.
- The `jti` is revoked.

### The rules for a key marked online

The installation also refuses a license that a key marked `online` signed, if one of these is
true:

- `report` is `none`.
- The license has an `exp` more than 39571200 seconds after its `iat`.
- The license is an EE license, and it did not come in the answer to a report from the address
  that its `iss` names. So the License page and EHOS's API refuse it as a file.

39571200 seconds is 458 days: 12 months of 366 days, and up to 92 days to issue the next license.
A CE license has no `exp`, so the second rule does not apply to it. The license server refuses to
issue a license that these rules refuse. An EE license from the closed-network key is still
installed as a file. The installation checks the rules again each time it loads a license, so it
keeps where each license came from.

### Which license is in force

A license that passes the checks is not in force before its `nbf`. Of the EE licenses whose `nbf`
has passed and whose `exp` has not, the one with the latest `iat` is in force. If two have the same
`iat`, the one whose `jti` sorts last is in force. If no EE license is in force, the CE license with
the latest `iat` whose `nbf` has passed is in force.

## The statement that a key is revoked

If a key leaks, the recovery key of the same edition signs a statement that the key is revoked.
The Community recovery key revokes the Community key. The Enterprise recovery key revokes the
Enterprise key or the closed-network key. No statement revokes a recovery key.

| Header | Value |
| --- | --- |
| `alg` | `Ed25519` |
| `typ` | `ehos-key-revocation+jwt` |
| `kid` | The identifier of the recovery key of the edition of the revoked key |

| Claim | Value |
| --- | --- |
| `iss` | The address of the license server |
| `iat` | The time when the license server signed the statement |
| `jti` | The identifier of the statement |
| `revoked_kid` | The identifier of the revoked key |

The installation accepts a statement only if each of these is true:

- The header has `typ` `ehos-key-revocation+jwt` and `alg` `Ed25519`, and carries no key.
- `revoked_kid` names a key that the release carries, not a recovery key.
- The `kid` of the header is the recovery key of the edition of `revoked_kid`.
- The recovery key is not revoked.
- `iat` is a time. The installation does not compare it with its clock. A clock that is late must
  not keep a revoked key in use, and a statement can only revoke.
- The signature holds with the recovery key.
- `iss` is the address of the license server.
- The statement came in the answer to a report.

The installation keeps the revoked `kid` with no end. Only a recovery key can sign a statement,
and no statement revokes a recovery key. So a person who holds a leaked key cannot revoke a
recovery key. Only a new release revokes a recovery key. A recovery key of one edition cannot
revoke a key of the other edition. So a statement signed with a leaked Community recovery key
cannot revoke the Enterprise key.

Example of a refusal: [17-report-wrong-edition-revocation.json](../test/support/fixtures/licensing/protocol/17-report-wrong-edition-revocation.json).

The same answer carries each license of the revoked key that did not end, signed again by the
recovery key. The licenses of other keys keep their signatures. Each license that is signed again
keeps its claims, `jti` and `iat` included. Only the `kid` and the signature change, so the
license in force stays the same.

The Enterprise recovery key is marked `online`, so it cannot sign a license whose `report` is
`none`. It can revoke the closed-network key, but it cannot replace it. Only a release replaces
the closed-network key. So the answer that revokes the closed-network key carries no licenses of
that key signed again.

The license server can change its secret to a recovery key. While it does, it sends the statement
only in an answer with no license of the key that the statement revokes.

Example: [11-report-revoked-key.json](../test/support/fixtures/licensing/protocol/11-report-revoked-key.json).

## The example files

The examples are in
[test/support/fixtures/licensing/protocol/](../test/support/fixtures/licensing/protocol/). Each
file holds one exchange:

| Field | Value |
| --- | --- |
| `name` | The name of the file, without `.json` |
| `description` | What the exchange shows |
| `time` | The clock of the installation and of the license server at the exchange |
| `request` | `method`, `path`, `headers`, and `form` for a form or `body` for a report |
| `response` | `status`, `headers` and `body`. The Enterprise page answers a browser, so its `body` is `null`. |
| `decoded` | Each signed token in the file: `at`, its JSON Pointer (RFC 6901), with its `header` and `claims` |

The file `test_keys.json` holds six test keys, each with its `kid`:

- `community`, `enterprise` and `closed_network`, which sign the licenses of their role;
- `community_recovery` and `enterprise_recovery`, the recovery keys;
- `installation`, which signs what the installation sends, and the token that opens the
  Enterprise page.

The keys are for tests only, and no release of EHOS trusts them. The clock of the examples starts on 16 December 2026 at 10:00 UTC. A test that replays an
example sets its clock to the `time` of the example.

To change an example, change the module `Ehos.LicensingProtocolExamples` in
`test/support/licensing_protocol_examples.ex`. Then write the files again:

```sh
MIX_ENV=test mix run --no-start -e "Ehos.LicensingProtocolExamples.write!()"
```

The test `test/ehos/licensing/protocol_examples_test.exs` fails while a file and the module are
different. It also checks each signed token with the test keys. The license server keeps a copy of
the files. A change to the files goes to the license server in a pull request.

## Background

- [The decision on licenses, registration and the report](adr/0212-an-installation-runs-without-a-license-and-turns-on-enterprise-features-from-a-signed-license-checked-offline-valid-for-the-period-bought.md)
- [The decision on five signing keys and Enterprise licenses signed online](adr/0254-enterprise-licenses-are-signed-online-by-a-key-that-signs-no-license-without-reports-and-none-past-15-months-and-a-closed-network-key-stays-offline.md)
- [The decision that an Enterprise license is for all Enterprise features by default](adr/0269-an-enterprise-license-turns-on-all-enterprise-features-by-default-and-the-license-server-signs-each-new-one-into-it-at-the-next-answer.md)
- [The decision on registration with no account, and on the Enterprise request](adr/0251-an-installation-registers-on-a-page-with-no-account-under-a-company-name-it-declares-and-asks-for-enterprise-with-a-request-it-signs.md)
- [The licensing plan](plans/licensing.md), decision 5: why the two sides share examples
- [The decisions on the wire format](https://github.com/EmpoweredHouse/eh-os/issues/2588#issuecomment-7753666257)

## Next steps

- [The installation API](installation-api.md): the routes of the License page
- [`ehosctl`](ehosctl.md): the `license` commands
