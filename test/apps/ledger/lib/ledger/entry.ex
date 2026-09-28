defmodule Ledger.Entry do
  @moduledoc false

  use Ledger.Contracts.Entries, aggregate: :entry

  @impl true
  def record_entry(%RecordEntry{entry_id: id, amount: amount}, _state),
    do: emit(%EntryRecorded{entry_id: id, amount: amount})

  @impl true
  def flag_entry(%FlagEntry{entry_id: id}, _state), do: emit(%EntryFlagged{entry_id: id})
end
