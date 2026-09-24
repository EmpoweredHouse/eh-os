---
status: accepted
date: 2026-09-24
decision-makers: [Emil]
---

# D-36 · EHOS sends mail over SMTP with verified TLS, and without SMTP it says it sends none

## Context and problem statement

Sign-in mails a magic link: when a person asks for one on the login page, and when they change their
address ([D-24](0024-identity-issued-by-ehos.md), [D-35](0035-people-join-by-invitation.md)). The
production configuration `phx.gen.auth` left behind uses Swoosh's `Local` adapter with its storage
turned off. So every message was dropped silently while the page said "you will receive
instructions", and the page also pointed at a development mailbox that production does not serve.
The sender was the generated `contact@example.com`. Step 1's review found all three.

EHOS is installed on a company's own infrastructure ([D-23](../ADR.md#d-23)). That company already
runs mail, and it may be Exchange, Postfix, Google Workspace or a cloud relay.

## Decision drivers

1. Works with whatever mail server the company already has.
2. Mail carries sign-in links, and the connection may carry a password, so it is encrypted and
   the server's identity is verified. Plaintext is an explicit choice ([D-30](0030-distribution-chart-waits-and-encrypts.md) sets the same rule for the database).
3. An installation without mail still works, and never promises mail it cannot send.
4. A standard library, configured through the chart like everything else.

## Considered options

1. **SMTP through Swoosh's SMTP adapter and `gen_smtp`.**
2. **A provider's HTTP API**, such as Postmark, Mailgun or SES, through Swoosh's adapters.

For TLS:

1. **Verified TLS by default.** STARTTLS, or TLS from the first byte on port 465, checked against
   the image's trust store and the server's name. Unencrypted only when `tls: false` is set.
2. **Opportunistic TLS**: STARTTLS when the server offers it, unverified, and plaintext otherwise.

Without mail:

1. **Say so.** The login page answers that the installation sends no email, and people are
   invited with the release command.
2. **Require SMTP.** The chart refuses to install without it.

## Decision outcome

Chosen: **SMTP, verified TLS by default, and an installation without SMTP that says so.** The user
chose each of the three in conversation.

- `Ehos.Mailer.SMTP.from_env/1` turns environment variables into the adapter's settings.
  `config/runtime.exs` calls it, and it refuses incomplete or unknown settings at boot.
  - The variables are `SMTP_HOST`, `SMTP_PORT` (587), `SMTP_TLS` (`starttls`, `implicit` or
    `disable`), `SMTP_USERNAME`, `SMTP_PASSWORD` and `MAIL_FROM`.
  - Certificate verification uses Swoosh's documented `tls_options` for STARTTLS and `sockopts`
    for implicit TLS: `verify_peer`, `:public_key.cacerts_get/0`, SNI and a host-name check.
- The chart has `governance.mail.from` and `governance.mail.smtp.*`: `host`, `port`, `tls`,
  `username`, and `password.secretName` / `secretKey`.
  - `tls: false` becomes `SMTP_TLS=disable`. Port 465 becomes `implicit`, and anything else
    `starttls`.
  - A missing value keeps TLS on, and a missing `mail` means no mail.
  - `from` is required once a host is set.
- Without `SMTP_HOST`, `Ehos.Mailer.enabled?/0` is false:
  - the login page's magic-link form answers "This installation does not send email. Ask an
    administrator for a sign-in link." for every address, so it discloses nothing;
  - an address change in settings is refused, since it is confirmed by mail;
  - the development-mailbox hint shows only where mail is stored there.
- Every message comes from `MAIL_FROM` (`Ehos.Mailer.from/0`), in development `ehos@localhost`.
- A message the relay refuses, or cannot be delivered, is logged with the reason and without the
  recipient. The pages that send it discard the result, as generated, so the log is where a broken
  relay shows.
- A password without a user is refused, at boot and by the chart, instead of being ignored.

### Consequences

- Good, because any mail server a company runs works, with nothing vendor-specific in EHOS.
- Good, because a sign-in link never crosses the network in plaintext unless someone chose that,
  in a value whose documentation says what it means.
- Good, because nothing is promised that cannot happen, and an installation without mail is still
  complete: invitations do not need it.
- Bad, because a server with a certificate the image's trust store does not know (a private CA)
  cannot be reached with TLS on. There is no `caSecretName` for mail as there is for the
  database. It is added when an installation needs it, as for the database in D-30.
- Bad, because SMTP gives no delivery reports. A message a relay accepts and then loses is
  invisible to EHOS. A provider's API would report it; SMTP relays that are also providers can
  still be used.
- Neutral: sending is synchronous in the request, as generated. A slow relay slows the login page's
  answer. If that shows up, the sending moves to a queue.

### Confirmation

- `test/ehos/mailer/smtp_test.exs`:
  - verified STARTTLS by default;
  - verified implicit TLS on 465;
  - plaintext only when set;
  - authentication with a username;
  - refusal of unknown values, and of a password without a user, with the reason.
- `test/ehos/accounts/person_notifier_test.exs`: a message the relay refuses is logged with the
  reason and without the recipient.
- `test/ehos_web/live/person_live/without_mail_test.exs`: without mail, the login page says so for
  known and unknown addresses alike, and sends nothing. The settings page refuses an address
  change.
- Chart tests:
  - no SMTP variables without a host;
  - STARTTLS with the named password secret;
  - `implicit` on 465;
  - `disable` only for `tls: false`;
  - TLS on when the value is missing;
  - `from` required.

## Pros and cons of the options

### SMTP

- Good, because it is what every company's mail server speaks.
- Bad, because there are no delivery reports.

### A provider's HTTP API

- Good, because it gives delivery reports and bounce handling.
- Bad, because it ties an on-premises installation to one provider and its API key, and each
  provider is a different adapter to configure.

### Verified TLS by default

- Good, because it satisfies driver 2.
- Bad, because a private CA needs an addition before it works.

### Opportunistic TLS

- Good, because it connects to more servers without configuration.
- Bad, because an attacker who strips STARTTLS or presents any certificate reads sign-in links.

### Say so, or require SMTP

- Saying so keeps local clusters and trial installations working without a mail server.
- Requiring SMTP would be simpler code, but would make every installation depend on mail for a
  feature that invitations already cover.

## More information

- `Swoosh.Adapters.SMTP`, "TLS options and certificate verification", for the options used.
- Revisit when an installation needs a private CA for its mail server, when delivery reports are
  needed, or when sending in the request proves too slow.
