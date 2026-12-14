defmodule Ehos.GitHubAccountsFixtures do
  @moduledoc """
  GitHub accounts linked to a person (D-110, D-222), written straight to the table, for a test
  that needs a link without going through GitHub's sign-in or a refused run.
  """

  alias Ehos.Accounts.Person
  alias Ehos.DeploymentIdentities.GitHubAccount
  alias Ehos.Repo

  @doc """
  A link of `person` to a GitHub account, made now through GitHub's sign-in, with a GitHub id and
  a login no other link has. `fields` sets any of the link's fields, such as `login:`,
  `github_id:`, `linked_at:` or `proof:`.
  """
  @spec github_account_fixture(Person.t(), keyword()) :: GitHubAccount.t()
  def github_account_fixture(%Person{} = person, fields \\ []) do
    n = System.unique_integer([:positive])

    GitHubAccount
    |> struct!(
      Keyword.merge(
        [
          person_id: person.id,
          github_id: n,
          login: "gh-#{n}",
          linked_at: DateTime.utc_now(:second),
          proof: :github_sign_in
        ],
        fields
      )
    )
    |> Repo.insert!()
  end
end
