defmodule Ehos.ResourcesFixtures do
  @moduledoc """
  Data resources and their bindings for tests, inserted directly: registering, classifying and
  binding them as decisions are what `Ehos.ResourcesTest` tests.
  """

  alias Ehos.Repo
  alias Ehos.Resources.{Binding, Resource}

  @doc "A registered PostgreSQL resource, serving `serves` (nil: not classified)."
  def resource_fixture(attrs \\ %{}) do
    attrs = Map.new(attrs)
    serves = Map.get(attrs, :serves, :production)

    # D-170: a database outside the installation has where it is; an instance has none of it.
    location =
      if Map.get(attrs, :provider) == "external",
        do: %{host: "billing-db.example.com", port: 5432, database: "apps"},
        else: %{}

    Repo.insert!(
      struct!(
        %Resource{
          name: Map.get(attrs, :name, "db-#{System.unique_integer([:positive])}"),
          kind: "postgres",
          provider: Map.get(attrs, :provider, "cloudnativepg"),
          version: Map.get(attrs, :version, 18),
          serves: serves,
          serves_set_at: serves && DateTime.utc_now(:second)
        },
        location
      )
    )
  end

  @doc "`resource` as `environment`'s default for its kind."
  def default_binding_fixture(environment, resource) do
    Repo.insert!(%Binding{
      environment_id: environment.id,
      kind: resource.kind,
      resource_id: resource.id
    })
  end
end
