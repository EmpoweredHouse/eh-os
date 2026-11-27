defmodule Ehos.AuthorityFixtures do
  @moduledoc """
  Role bindings, environments and applications for tests. Bindings are inserted directly: binding
  in the console, with its refusals, arrives in step 4.
  """

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments

  @manifest "test/support/fixtures/manifests/office.json"

  def bind_role(principal, role, scope \\ :platform) do
    {application_id, environment_id} =
      case scope do
        :platform -> {nil, nil}
        {:application, application_id} -> {application_id, nil}
        {:application, application_id, environment_id} -> {application_id, environment_id}
      end

    Ehos.Repo.insert!(
      struct!(
        %RoleBinding{
          principal_id: principal.id,
          role: role,
          application_id: application_id,
          environment_id: environment_id
        },
        ends(role, environment_id)
      )
    )
  end

  # D-203: a data role bound in a production environment ends, as binding it in the console makes
  # it; a day from now, so a test reads it as in force. A test of one with no end inserts it.
  defp ends(role, environment_id) when is_binary(environment_id) do
    if role in Ehos.Authority.production_data_roles() and
         Ehos.Repo.get!(Environments.Environment, environment_id).type == :production,
       do: [
         expires_at: DateTime.add(DateTime.utc_now(:second), 86_400),
         reason: "Bound by a test fixture"
       ],
       else: []
  end

  defp ends(_role, nil), do: []

  @doc """
  A person who may open the platform's environments and resources (D-82) and do nothing there:
  the administrator of one application of their own, which nothing else in a test names.
  """
  def platform_viewer_fixture do
    administrator = Ehos.AccountsFixtures.person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "unrelated#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    viewer = Ehos.AccountsFixtures.person_fixture()
    bind_role(viewer, "ehos.application_administrator", {:application, version.application_id})
    viewer
  end

  def environment_fixture(attrs \\ %{}) do
    {:ok, environment} =
      attrs
      |> Enum.into(%{name: "env-#{System.unique_integer([:positive])}", type: "ephemeral"})
      |> Environments.create_environment()

    environment
  end

  @doc """
  The manifest of `office`, an accounting office's application invented for the tests, decoded, to
  vary in a test. A module that submits it as it is runs in `group: :office_application` (#771).
  """
  def manifest_fixture, do: @manifest |> File.read!() |> Jason.decode!()

  @doc "Submits `document` as `person`, who must hold `ehos.application.register`."
  def submit_manifest!(person, document \\ manifest_fixture()) do
    {:ok, version, _outcome} =
      Applications.submit_manifest(Scope.for_person(person), Jason.encode!(document))

    version
  end

  @doc """
  Puts `version` in force in `environment`, as a deployment does, for a test whose subject is not
  the deployment: nobody puts a version in force by hand (D-154). `scope`'s person is recorded as
  who put it there; no event is recorded. Returns what a deployment records of it, as the record
  keeps it.
  """
  def put_in_force(%Scope{} = scope, version, environment) do
    {:ok, details} =
      Ehos.Repo.transact(fn -> Applications.put_version_in_force(scope, version, environment) end)

    {:ok, details |> Jason.encode!() |> Jason.decode!()}
  end

  @doc """
  `version` in force in `environment` as an activation by hand left it before D-154: in force, with
  the record an activation wrote, which the Roles tab still reads.
  """
  def activated_by_hand(%Scope{} = scope, version, environment) do
    {:ok, details} = put_in_force(scope, version, environment)

    Ehos.Audit.allowed!(scope, "manifest.activate",
      capability: "ehos.application.register",
      scope: {:application, version.application_id, environment.id},
      details: Map.put(details, "digest", version.digest)
    )
  end

  @doc "`document` with the same commands and roles under another application's namespace."
  def rename_manifest(document, name) do
    document
    |> Map.put("application", name)
    |> Map.update!("capabilities", fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => "#{name}.#{&1["command"]}"})
    end)
    |> Map.update!("roles", fn roles ->
      Enum.map(roles, fn role ->
        %{
          role
          | "name" => String.replace(role["name"], ~r/\Aoffice\./, "#{name}."),
            "capabilities" =>
              Enum.map(role["capabilities"], &String.replace(&1, ~r/\Aoffice\./, "#{name}."))
        }
      end)
    end)
  end

  @doc """
  An `ehos.manifest/v5` that offers what the `ehos.manifest/v1` `document` does, so that its roles
  may carry a grant rule (D-112).
  """
  def as_v5(%{"schema" => "ehos.manifest/v1"} = document) do
    %{
      "schema" => "ehos.manifest/v5",
      "ehos_yaml" => "ehos.yaml/v1",
      "application" => document["application"],
      "offers" => Map.take(document, ["capabilities", "roles"]),
      "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
    }
  end

  @doc """
  An `ehos.manifest/v2` of the ledger renamed to `name`: its capabilities and roles carry the
  application's namespace, so they are renamed with it.
  """
  def rename_manifest_v2(document, name) do
    rename = &String.replace(&1, ~r/\Aledger\./, "#{name}.")

    document
    |> Map.put("application", name)
    |> update_in(["offers", "capabilities"], fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => rename.(&1["name"])})
    end)
    |> update_in(["offers", "roles"], fn roles ->
      Enum.map(roles, fn role ->
        %{
          role
          | "name" => rename.(role["name"]),
            "capabilities" => Enum.map(role["capabilities"], rename)
        }
      end)
    end)
  end
end
