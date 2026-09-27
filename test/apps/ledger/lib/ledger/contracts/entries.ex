defmodule Ledger.Contracts.Entries do
  @moduledoc """
  A clerk records an entry; an auditor flags one. Capabilities `ledger.record_entry` and
  `ledger.flag_entry`, held by the roles `ledger.clerk` and `ledger.auditor`.
  """

  use EhOsContract.Next.Contract, domain: Ledger.Domain, context: :entries

  aggregate :entry, "Entry" do
    identity :entry_id

    command :record_entry, "Record an entry", by: :clerk, emits: :entry_recorded do
      field :amount, :integer
    end

    command :flag_entry, "Flag an entry", by: :auditor, emits: :entry_flagged

    stage :bookkeeping do
      event :entry_recorded, "Entry recorded" do
        field :amount, :integer
      end

      event :entry_flagged, "Entry flagged", terminal: true
    end
  end

  process :entries, "Entry lifecycle" do
    correlate :entry_id
    stage :bookkeeping
  end
end
