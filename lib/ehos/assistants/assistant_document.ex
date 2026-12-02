defmodule Ehos.Assistants.AssistantDocument do
  @moduledoc """
  An application's assistant document as a deployment or a build brought it (D-214): kept once per
  application by the digest of its canonical form, never changed, and named by each deployment
  and build that carried it.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "assistant_documents" do
    belongs_to :application, Application
    field :digest, :string
    field :document, :map
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end
