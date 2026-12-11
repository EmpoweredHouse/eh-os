defmodule Ehos.DeploymentIdentities.GitHubAccount do
  @moduledoc """
  A GitHub account linked to a person (D-110): the runs it starts are attributed to that person,
  and four eyes keeps them from approving what those runs put on trial.

  A link says when it was made and how it was proved (D-222): `github_sign_in`, when the person
  signed in with GitHub through the installation's GitHub App, or `run_claim`, for a link made
  under D-110 from a refused run and confirmed by a people manager. It holds while it is not
  removed, and only one link not removed holds a GitHub id.
  """

  use Ecto.Schema

  alias Ehos.Accounts.Person

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "github_accounts" do
    belongs_to :person, Person
    field :github_id, :integer
    field :login, :string
    field :linked_at, :utc_datetime
    field :proof, Ecto.Enum, values: [:github_sign_in, :run_claim]
    field :removed_at, :utc_datetime
  end
end
