defmodule Ehos.ResourcesFixtures do
  @moduledoc """
  Data resources and their bindings for tests, inserted directly: registering, classifying and
  binding them as decisions are what `Ehos.ResourcesTest` tests.
  """

  alias Ehos.Repo
  alias Ehos.Resources.{Binding, Resource}

  @doc """
  A registered PostgreSQL resource, serving `serves` (nil: not classified), that the chart lists
  unless `listed: false`.
  """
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
          serves_set_at: serves && DateTime.utc_now(:second),
          listed: Map.get(attrs, :listed, true),
          gone: Map.get(attrs, :gone, false)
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

  @doc """
  The `EhosResource` object the operator would leave for `resource`, a database outside the
  installation, after a check of `state`: `:fit`, `:not_fit`, `:stale` (a pass of an earlier
  generation), `:not_checked`, or `:gone`, where the chart marks it gone for good. `groups` is the status's list as the check writes it.
  """
  def ehos_resource_object(resource, state, groups \\ []) do
    %{
      "metadata" => %{"name" => resource.name, "generation" => 2},
      "spec" => %{
        "provider" => "external",
        "host" => resource.host,
        "port" => resource.port,
        "database" => resource.database
      },
      "status" => ehos_resource_status(state, groups)
    }
  end

  @doc "When the check that `ehos_resource_object/3` reports ran: a minute ago, to the second."
  def ehos_resource_checked_at,
    do: DateTime.utc_now() |> DateTime.add(-60) |> DateTime.truncate(:second)

  defp ehos_resource_status(:not_checked, _groups), do: %{}

  # D-192: the operator checks nothing on a database the chart marks gone.
  defp ehos_resource_status(:gone, _groups),
    do: %{
      "observedGeneration" => 2,
      "conditions" => [
        %{
          "type" => "Fit",
          "status" => "False",
          "reason" => "Gone",
          "observedGeneration" => 2,
          "message" => "The installation's values mark it gone for good."
        }
      ]
    }

  defp ehos_resource_status(state, groups) do
    {fit, generation, line} =
      case state do
        :fit ->
          {"True", 2, %{"name" => "version", "passed" => true, "message" => "PostgreSQL 17."}}

        :stale ->
          {"True", 1, %{"name" => "version", "passed" => true, "message" => "PostgreSQL 17."}}

        :not_fit ->
          {"False", 2,
           %{
             "name" => "certificate",
             "passed" => false,
             "message" => "The certificate does not verify."
           }}
      end

    %{
      "checkedAt" => DateTime.to_iso8601(ehos_resource_checked_at()),
      "serverVersion" => "17.2",
      "observedGeneration" => generation,
      "conditions" => [
        %{
          "type" => "Fit",
          "status" => fit,
          "observedGeneration" => generation,
          "message" => line["message"]
        }
      ],
      "checks" => [
        %{"name" => "reachable", "passed" => true, "message" => "The server answers."},
        line
      ],
      "groups" => groups,
      "groupsOmitted" => 0
    }
  end
end
