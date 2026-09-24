defmodule Ehos.EnvironmentsTest do
  use Ehos.DataCase, async: true

  import Ehos.AuthorityFixtures

  alias Ehos.Environments
  alias Ehos.Environments.Environment

  test "creates a production or an ephemeral environment" do
    assert {:ok, %Environment{name: "production", type: :production}} =
             Environments.create_environment(%{name: "production", type: "production"})

    assert {:ok, %Environment{type: :ephemeral}} =
             Environments.create_environment(%{name: "review-42", type: "ephemeral"})

    assert Environments.get_environment_by_name("review-42").type == :ephemeral
    assert Enum.map(Environments.list_environments(), & &1.name) == ["production", "review-42"]
  end

  test "a name is a DNS label, because the cluster and the credential's audience carry it" do
    for name <- [
          "Production",
          "-staging",
          "staging-",
          "stag_ing",
          "a/b",
          "",
          String.duplicate("a", 64)
        ] do
      assert {:error, changeset} =
               Environments.create_environment(%{name: name, type: "ephemeral"}),
             "#{inspect(name)} was accepted"

      assert errors_on(changeset)[:name] != nil
    end

    assert {:ok, _} =
             Environments.create_environment(%{
               name: String.duplicate("a", 63),
               type: "ephemeral"
             })
  end

  test "an environment is found by its id, and an id that is not a UUID finds nothing" do
    environment = environment_fixture()

    assert Environments.get_environment(environment.id).name == environment.name
    assert Environments.get_environment(Ecto.UUID.generate()) == nil
    assert Environments.get_environment("production") == nil
  end

  test "two environments cannot share a name" do
    environment = environment_fixture()

    assert {:error, changeset} =
             Environments.create_environment(%{name: environment.name, type: "production"})

    assert "has already been taken" in errors_on(changeset).name
  end

  test "the type is production or ephemeral" do
    assert {:error, changeset} = Environments.create_environment(%{name: "uat", type: "staging"})
    assert "is invalid" in errors_on(changeset).type

    assert {:error, changeset} = Environments.create_environment(%{name: "uat"})
    assert "can't be blank" in errors_on(changeset).type
  end

  test "the database refuses a name or a type the schema would" do
    assert_raise Postgrex.Error, ~r/name_is_a_dns_label/, fn ->
      Repo.query!(
        "INSERT INTO environments (id, name, type, inserted_at, updated_at) VALUES ($1, 'Prod', 'production', now(), now())",
        [Ecto.UUID.dump!(Ecto.UUID.generate())]
      )
    end

    assert_raise Postgrex.Error, ~r/type_is_known/, fn ->
      Repo.query!(
        "INSERT INTO environments (id, name, type, inserted_at, updated_at) VALUES ($1, 'uat', 'staging', now(), now())",
        [Ecto.UUID.dump!(Ecto.UUID.generate())]
      )
    end
  end
end
