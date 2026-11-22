defmodule Ehos.ResourcesCheckTest do
  # D-170: what the governance plane reads of a database outside the installation's check, and who
  # is shown the groups' members.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Resources
  alias Ehos.Resources.{Check, ClusterMock}

  @moduletag evidence: "D-170"

  setup :verify_on_exit!

  @group %{
    "name" => "ehos_ledger_staging_read",
    "members" => 1,
    "listed" => [%{"role" => "ana", "admin" => false, "inherit" => true, "set" => false}]
  }

  describe "the state of the last check" do
    setup do
      %{resource: resource_fixture(provider: "external")}
    end

    test "is fit when every line of the check of the object's generation passed", c do
      object = ehos_resource_object(c.resource, :fit)
      {:ok, at, 0} = DateTime.from_iso8601(object["status"]["checkedAt"])
      check = Check.from_object(c.resource, {:ok, object}, at)

      assert %Check{state: :fit, server_version: "17.2", checked_at: ^at} = check

      assert [%{name: "reachable", passed: true}, %{name: "version", passed: true}] =
               check.lines
    end

    test "is not checked when the last pass is more than three hours old, or has no time", c do
      object = ehos_resource_object(c.resource, :fit)
      {:ok, at, 0} = DateTime.from_iso8601(object["status"]["checkedAt"])

      assert %Check{state: :fit} =
               Check.from_object(c.resource, {:ok, object}, DateTime.add(at, 3 * 3_600))

      assert %Check{state: :not_checked, message: "The last check that passed is more" <> _} =
               Check.from_object(c.resource, {:ok, object}, DateTime.add(at, 3 * 3_600 + 1))

      assert %Check{state: :not_checked} =
               Check.from_object(c.resource, {:ok, object}, DateTime.add(at, -3 * 3_600 - 1))

      untimed = update_in(object, ["status"], &Map.delete(&1, "checkedAt"))
      assert %Check{state: :not_checked} = Check.from_object(c.resource, {:ok, untimed})
    end

    # D-192: the governance plane refuses a deployment there, as for any database not fit.
    test "is not fit, and gone, for a database the operator reports gone for good", c do
      assert %Check{state: :not_fit, gone: true, lines: []} =
               Check.from_object(c.resource, {:ok, ehos_resource_object(c.resource, :gone)})

      assert %Check{state: :not_fit, gone: false} =
               Check.from_object(c.resource, {:ok, ehos_resource_object(c.resource, :not_fit)})
    end

    test "is not fit for a database the chart no longer lists, whatever the check found", c do
      unlisted = %{c.resource | listed: false}

      assert %Check{state: :not_fit, message: "The chart no longer lists " <> _} =
               Check.from_object(unlisted, {:ok, ehos_resource_object(unlisted, :fit)})

      assert %Check{state: :not_fit, message: "The chart no longer lists " <> _} =
               Check.from_object(unlisted, {:error, :not_found})
    end

    test "is unread for an answer that is not an object", c do
      assert %Check{state: :unread, message: message} = Check.from_object(c.resource, {:ok, []})
      assert message =~ "not an object"
    end

    test "is not fit with the line that failed", c do
      assert %Check{state: :not_fit, message: "The certificate does not verify."} =
               Check.from_object(c.resource, {:ok, ehos_resource_object(c.resource, :not_fit)})
    end

    test "is not checked while the check has not run, or not since the entry changed", c do
      for state <- [:not_checked, :stale] do
        assert %Check{state: :not_checked} =
                 Check.from_object(c.resource, {:ok, ehos_resource_object(c.resource, state)})
      end

      assert %Check{state: :not_checked, message: "The database " <> _} =
               Check.from_object(c.resource, {:error, :not_found})
    end

    test "is not checked while a failed check is of the entry before", c do
      object = put_in(ehos_resource_object(c.resource, :not_fit), ["metadata", "generation"], 3)

      assert %Check{state: :not_checked, message: "The entry of " <> _} =
               Check.from_object(c.resource, {:ok, object})
    end

    test "is not checked while the status's own generation is an older one", c do
      object = put_in(ehos_resource_object(c.resource, :fit), ["status", "observedGeneration"], 1)
      assert %Check{state: :not_checked} = Check.from_object(c.resource, {:ok, object})
    end

    test "is not checked when the object names another database than the register", c do
      object = put_in(ehos_resource_object(c.resource, :fit), ["spec", "port"], 5433)

      assert %Check{state: :not_checked, message: "The EhosResource of " <> _} =
               Check.from_object(c.resource, {:ok, object})
    end

    test "is unread when the cluster cannot be read, and says why", c do
      assert %Check{state: :unread, message: message} =
               Check.from_object(c.resource, {:error, :timeout})

      assert message =~ "did not answer in time"
    end

    test "reads past what is not of the status's shape", c do
      object =
        c.resource
        |> ehos_resource_object(:fit)
        |> put_in(["status", "checks"], [%{"name" => 1}, "line"])
        |> put_in(["status", "groups"], [%{"members" => -1}, %{"name" => "g", "members" => -1}])
        |> put_in(["status", "checkedAt"], "yesterday")

      assert %Check{lines: [], groups: [%{name: "g", members: 0, listed: []}], checked_at: nil} =
               Check.from_object(c.resource, {:ok, object})
    end
  end

  describe "the checks of a list of resources" do
    test "reads the cluster once for the databases outside, and never for an instance" do
      instance = resource_fixture()
      outside = resource_fixture(provider: "external")
      unchecked = resource_fixture(provider: "external")

      assert Resources.checks([instance]) == %{}

      mock_resource_objects({:ok, [ehos_resource_object(outside, :fit)]})
      checks = Resources.checks([instance, outside, unchecked])

      assert Map.keys(checks) |> Enum.sort() == Enum.sort([outside.name, unchecked.name])
      assert %Check{state: :fit} = checks[outside.name]
      assert %Check{state: :not_checked} = checks[unchecked.name]
    end

    test "says each is unread when the list cannot be read" do
      outside = resource_fixture(provider: "external")
      mock_resource_objects({:error, :timeout})

      assert %{} = checks = Resources.checks([outside])
      assert %Check{state: :unread} = checks[outside.name]
    end
  end

  describe "a resource's page" do
    setup do
      reader = person_fixture()
      bind_role(reader, "ehos.registrar")
      manager = person_fixture()
      bind_role(manager, "ehos.platform_operator")

      %{
        reader: Scope.for_person(reader),
        manager: Scope.for_person(manager),
        resource: resource_fixture(provider: "external")
      }
    end

    test "shows the groups' members only to a person who may manage resources", c do
      object = ehos_resource_object(c.resource, :fit, [@group])
      mock_resource_object({:ok, object})
      mock_resource_object({:ok, object})

      assert {:ok, %{check: %Check{groups: [%{members: 1, listed: [%{role: "ana"}]}]}}} =
               Resources.show(c.manager, c.resource.name)

      assert {:ok, %{check: %Check{groups: [%{members: 1, listed: nil}]}}} =
               Resources.show(c.reader, c.resource.name)
    end

    test "lists the bindings that name the resource", c do
      environment = environment_fixture(%{type: "production"})
      default_binding_fixture(environment, c.resource)
      mock_resource_object({:error, :not_found})

      assert {:ok, %{bindings: [binding]}} = Resources.show(c.reader, c.resource.name)
      assert binding.environment.name == environment.name
    end

    test "has no check for an instance, and reads no cluster for it", c do
      assert {:ok, %{check: nil}} = Resources.show(c.reader, resource_fixture().name)
    end

    test "is refused, recorded, to someone with no platform capability, and not found", c do
      assert Resources.show(Scope.for_person(person_fixture()), c.resource.name) ==
               {:error, :forbidden}

      assert Resources.show(c.reader, "nothing") == {:error, :not_found}
    end
  end

  describe "the environments where a data role opens nothing" do
    test "are those within the place a role binding names, with a database outside" do
      outside = resource_fixture(provider: "external")
      instance = resource_fixture()
      [on_outside, on_instance] = for _ <- 1..2, do: environment_fixture(%{type: "production"})
      default_binding_fixture(on_outside, outside)
      default_binding_fixture(on_instance, instance)

      application =
        Repo.insert!(%Ehos.Applications.Application{
          name: "a#{System.unique_integer([:positive])}"
        })

      assert Resources.outside_environments(:platform) == [on_outside.name]

      assert Resources.outside_environments({:application, application.id, on_outside.id}) ==
               [on_outside.name]

      assert Resources.outside_environments({:application, application.id, on_instance.id}) == []
      assert Resources.outside_environments({:application, application.id}) == []

      Repo.insert!(%Ehos.Resources.Binding{
        environment_id: on_instance.id,
        kind: "postgres",
        application_id: application.id,
        resource_id: outside.id,
        schema: "ehos_#{application.name}_x"
      })

      assert Resources.outside_environments({:application, application.id}) == [on_instance.name]

      # In one environment, the application's own binding decides, and another's never counts.
      assert Resources.outside_environments({:application, application.id, on_instance.id}) ==
               [on_instance.name]

      other =
        Repo.insert!(%Ehos.Applications.Application{
          name: "o#{System.unique_integer([:positive])}"
        })

      Repo.insert!(%Ehos.Resources.Binding{
        environment_id: on_outside.id,
        kind: "postgres",
        application_id: application.id,
        resource_id: instance.id,
        schema: "ehos_#{application.name}_y"
      })

      assert Resources.outside_environments({:application, application.id, on_outside.id}) == []

      assert Resources.outside_environments({:application, other.id, on_outside.id}) == [
               on_outside.name
             ]
    end
  end

  defp mock_resource_object(answer),
    do: expect(ClusterMock, :resource_object, fn _name -> answer end)

  defp mock_resource_objects(answer), do: expect(ClusterMock, :resource_objects, fn -> answer end)
end
