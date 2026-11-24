# ledger

The application that `mix ehos.cluster ledger` runs beside EHOS on the local cluster. It is the
smallest host an application built on `ehos_contract` can be, and it is configured as a
production one is: EHOS's issuer, its audience, and the CA that certifies EHOS's address. Nothing
else about EHOS.

- One domain, `ledger`, with two actors, `clerk` and `auditor` (`lib/ledger/domain.ex`). Its name
  is the application's name in EHOS
  ([D-43](../../../docs/adr/0043-verifier-as-built-authorizes-in-the-engine.md)).
- One contract, `Ledger.Contracts.Entries`: a clerk records an entry, an auditor flags one.
  So `ledger.clerk` holds `ledger.record_entry` only and `ledger.auditor` holds `ledger.flag_entry`
  only, and EHOS can issue a credential that verifies and still lacks the capability a call needs.
  Its manifests, `test/support/fixtures/manifests/ledger.json` (`ehos.manifest/v1`) and
  `ledger.v2.json`, were written by hand before `mix ehos_contract.manifest` existed, and EHOS's
  tests keep them as they are. Their capabilities and roles are ledger's; their `process`,
  `entries`, names a process that the contract no longer declares.
- `EhosContract.Auth.Plug` in front of `EhosContract.Plug` (`lib/ledger/api.ex`), and
  `GET /health/ready`, which answers once the application holds EHOS's keys.

`Ehos.Dev.Ledger.deploy/1` (`mix ehos.cluster ledger`) builds it into an image and deploys it with
`deploy/ledger.yaml`. EHOS never depends on it, and its own dependencies are pinned in its
`mix.lock`, at one commit of `ehos_contract`.
