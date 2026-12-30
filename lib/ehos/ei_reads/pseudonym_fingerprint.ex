defmodule Ehos.EiReads.PseudonymFingerprint do
  @moduledoc """
  The fingerprint of the `ei` role's pseudonym key, as the role offered it at its first read
  (D-EI): the newest row is the one pinned. The table is append-only, so a key changed in place
  shows. Nothing pins another key yet; when it is built, it is a recorded action.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{
          id: integer() | nil,
          fingerprint: String.t() | nil,
          inserted_at: DateTime.t() | nil
        }

  schema "ei_pseudonym_fingerprints" do
    field :fingerprint, :string
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
