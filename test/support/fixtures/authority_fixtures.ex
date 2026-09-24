defmodule Ehos.AuthorityFixtures do
  @moduledoc """
  Role bindings and environments for tests. Bindings are inserted directly: binding in the
  console, with its refusals, arrives in step 4.
  """

  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments

  def bind_role(principal, role) do
    Ehos.Repo.insert!(%RoleBinding{principal_id: principal.id, role: role})
  end

  def environment_fixture(attrs \\ %{}) do
    {:ok, environment} =
      attrs
      |> Enum.into(%{name: "env-#{System.unique_integer([:positive])}", type: "ephemeral"})
      |> Environments.create_environment()

    environment
  end
end
