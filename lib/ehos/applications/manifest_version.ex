defmodule Ehos.Applications.ManifestVersion do
  @moduledoc """
  One version of an application's manifest: its canonical form and the digest that identifies it
  (D-38), and the digest of its authority form, which two versions that grant the same share
  (D-52). A version is kept forever; which one is in force is per environment
  (`Ehos.Applications.VersionInForce`).
  """

  use Ecto.Schema

  alias Ehos.Applications.{Application, Manifest}
  alias Ehos.Authority.Principal

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "manifest_versions" do
    belongs_to :application, Application
    field :digest, :string
    field :authority_digest, :string
    field :canonical, :string
    belongs_to :submitted_by, Principal

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @doc "The version's manifest, in its canonical form with string keys."
  @spec document(t()) :: map()
  def document(%__MODULE__{canonical: canonical}), do: Jason.decode!(canonical)

  @doc "The version's authority form (D-52): what it says about authority, of any version."
  @spec authority(t()) :: map()
  def authority(%__MODULE__{} = version), do: version |> document() |> Manifest.authority_form()
end
