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

  test "lists the environments with the application that owns each ephemeral one" do
    application =
      Ehos.Repo.insert!(%Ehos.Applications.Application{
        name: "list-#{System.unique_integer([:positive])}"
      })

    {:ok, _production} =
      Environments.create_environment(%{name: "production", type: "production"})

    {:ok, review} =
      Environments.create_environment(%{name: "review-42", type: "ephemeral"})

    Ehos.Repo.update_all(Ecto.Query.where(Environment, id: ^review.id),
      set: [
        application_id: application.id,
        template_id: Ehos.Repo.insert!(%Ehos.Environments.Template{name: "sandbox"}).id,
        expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
      ]
    )

    assert [%Environment{name: "production", application: nil}, %Environment{} = listed] =
             Environments.list_environments_with_applications()

    assert listed.application.id == application.id
  end

  test "loads an environment's application and template, one or a list" do
    {:ok, production} = Environments.create_environment(%{name: "production", type: "production"})

    assert %Environment{application: nil, template: nil} =
             Environments.with_application_and_template(production)

    assert [%Environment{application: nil, template: nil}] =
             Environments.with_application_and_template([production])

    assert Environments.with_application_and_template([]) == []
  end

  test "a name is a DNS label of at most 54 characters, because the cluster and the credential's audience carry it" do
    for name <- [
          "Production",
          "-staging",
          "staging-",
          "stag_ing",
          "a/b",
          "",
          String.duplicate("a", 55)
        ] do
      assert {:error, changeset} =
               Environments.create_environment(%{name: name, type: "ephemeral"}),
             "#{inspect(name)} was accepted"

      assert errors_on(changeset)[:name] != nil
    end

    # D-55: `ehos-env-<name>` is a namespace, a DNS label of at most 63 characters.
    assert {:ok, _} =
             Environments.create_environment(%{
               name: String.duplicate("a", 54),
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

    assert "is already an environment's name" in errors_on(changeset).name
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

    assert_raise Postgrex.Error, ~r/name_fits_a_namespace/, fn ->
      Repo.query!(
        "INSERT INTO environments (id, name, type, inserted_at, updated_at) VALUES ($1, $2, 'ephemeral', now(), now())",
        [Ecto.UUID.dump!(Ecto.UUID.generate()), String.duplicate("a", 55)]
      )
    end
  end

  # D-58: only environments that are not removed must have different names.
  test "the database lets a removed environment's name be used again, and no current one's" do
    removed = environment_fixture(%{name: "review-1"})
    Repo.update!(Ecto.Changeset.change(removed, removed_at: DateTime.utc_now(:second)))

    assert {:ok, again} = Environments.create_environment(%{name: "review-1", type: "ephemeral"})

    assert {:error, _taken} =
             Environments.create_environment(%{name: "review-1", type: "ephemeral"})

    assert again.id != removed.id
  end
end
