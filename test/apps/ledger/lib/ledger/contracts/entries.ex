defmodule Ledger.Contracts.Entries do
  @moduledoc """
  A clerk records an entry; an auditor flags one. Capabilities `ledger.record_entry` and
  `ledger.flag_entry`, held by the roles `ledger.clerk` and `ledger.auditor`.
  """

  use EhosContract.Contract,
    domain: Ledger.Domain,
    context: :entries,
    id: "ledger.entries"

  aggregate :entry, "Entry" do
    identity :entry_id

    command :record_entry, "Record an entry", by: :clerk, emits: :entry_recorded do
      field :amount, :integer
    end

    command :flag_entry, "Flag an entry", by: :auditor, emits: :entry_flagged

    event :entry_recorded, "Entry recorded" do
      field :amount, :integer
    end

    event :entry_flagged, "Entry flagged"
  end

  scenario "a clerk records an entry" do
    command(:record_entry, %{entry_id: "e-1", amount: 10})
    expect(:entry_recorded)
  end

  scenario "an auditor flags an entry" do
    given(:entry_recorded, %{entry_id: "e-1", amount: 10})
    command(:flag_entry, %{entry_id: "e-1"})
    expect(:entry_flagged)
  end
end
