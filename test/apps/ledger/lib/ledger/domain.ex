defmodule Ledger.Domain do
  @moduledoc """
  The domain of the closing test's application. Its name is the application's name in EHOS
  (D-43), so its capabilities are `ledger.<command>` and its roles `ledger.<actor>`, as in
  `test/support/fixtures/manifests/ledger.json` and `ledger.v2.json`, which EHOS's tests keep as
  they were written: their `process`, `entries`, names a process the contract no longer declares.

  Two actors, each the only one allowed one command, so that EHOS can issue a credential for this
  application that verifies and still lacks the capability a call needs.
  """

  use EhosContract.Domain, name: :ledger, language: :en

  subdomain :core, "Core", type: :core

  context :entries, "Entries", subdomain: :core

  actor :clerk, :human, "Clerk"
  actor :auditor, :human, "Auditor"
end
