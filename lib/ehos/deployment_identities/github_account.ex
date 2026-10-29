defmodule Ehos.DeploymentIdentities.GitHubAccount do
  @moduledoc """
  A GitHub account linked to a person (D-110): the runs it starts are attributed to that person,
  and four eyes keeps them from approving what those runs put on trial.

  A link takes two people. The person claims the account from one of their own refused runs, which
  GitHub signed with the account's id and login, and a people manager who is not them confirms it,
  unless the person is the only people manager (D-152): then `confirmed_by_id` is `person_id`.
  It holds while it is confirmed and not removed; only such a link holds the account's id.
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
    field :claimed_at, :utc_datetime
    field :confirmed_at, :utc_datetime
    field :confirmed_by_id, :binary_id
    field :removed_at, :utc_datetime
    # The refused run it was claimed from, which a people manager is shown before confirming it.
    field :exchange_id, :binary_id
  end
end
