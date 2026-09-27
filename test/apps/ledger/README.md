# ledger

The application Stage 4's closing test runs beside EHOS on the local cluster
(`test/cluster/closing_test.exs`). It is the smallest host an application built on `ehos-contract`
can be, and it is configured as a production one is: EHOS's issuer, its audience, and the CA that
certifies EHOS's address. Nothing else about EHOS.

- One domain, `ledger`, with two actors, `clerk` and `auditor` (`lib/ledger/domain.ex`). Its name
  is the application's name in EHOS
  ([D-43](../../../docs/adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- One v2 contract, `Ledger.Contracts.Entries`: a clerk records an entry, an auditor flags one.
  So `ledger.clerk` holds `ledger.record_entry` only and `ledger.auditor` holds `ledger.flag_entry`
  only, and EHOS can issue a credential that verifies and still lacks the capability a call needs.
  Its manifest is written by hand in `test/support/fixtures/manifests/ledger.json` until
  `ehos-contract` generates manifests.
- `EhOsContract.Auth.Plug` in front of `EhOsContract.Plug` (`lib/ledger/api.ex`), and
  `GET /health/ready`, which answers once the application holds EHOS's keys.

`Ehos.Dev.Ledger.deploy/1` (`mix ehos.cluster ledger`) builds it into an image and deploys it with
`deploy/ledger.yaml`. EHOS never depends on it, and its own dependencies are pinned in its
`mix.lock`, at one commit of `ehos-contract`.
