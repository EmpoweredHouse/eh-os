defmodule Ehos.Installation.Domain.Checked do
  @moduledoc """
  The last check of the company's DNS records for one host (D-158, D-162): when it ran, who asked
  for it, `nil` for EHOS's own check each day, and what the name servers gave, as
  `Ehos.Installation.Domain` stores and reads it. EHOS writes it from values it made.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          host: String.t(),
          checked_at: DateTime.t(),
          checked_by: String.t() | nil,
          result: map()
        }

  @primary_key {:host, :string, autogenerate: false}
  schema "installation_domain_checks" do
    field :checked_at, :utc_datetime_usec
    field :checked_by, :string
    field :result, :map
  end
end
