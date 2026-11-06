defmodule Ehos.Installation.Domain.Checked do
  @moduledoc """
  The last check of the company's DNS records for one host (D-158, D-162): when it started, when it
  ended, who asked for it, `nil` for EHOS's own check each day, and what the name servers gave, as
  `Ehos.Installation.Domain` stores and reads it. `checked_at` and `result` are `nil` until the
  first check ends. EHOS writes it from values it made.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          host: String.t(),
          claimed_at: DateTime.t(),
          checked_at: DateTime.t() | nil,
          checked_by: String.t() | nil,
          result: map() | nil
        }

  @primary_key {:host, :string, autogenerate: false}
  schema "installation_domain_checks" do
    field :claimed_at, :utc_datetime_usec
    field :checked_at, :utc_datetime_usec
    field :checked_by, :string
    field :result, :map
  end
end
