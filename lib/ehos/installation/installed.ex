defmodule Ehos.Installation.Installed do
  @moduledoc """
  A version of EHOS this installation was given: the version, the commit it was built from, and
  when `bin/migrate` first ran it here. `Ehos.Installation.record_installed/0` adds one on every
  install and upgrade that brings another version or commit; none is changed or removed after.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          version: String.t(),
          commit: String.t() | nil,
          installed_at: DateTime.t()
        }

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "installed_versions" do
    field :version, :string
    field :commit, :string
    field :installed_at, :utc_datetime_usec
  end
end
