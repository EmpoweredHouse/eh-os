defmodule Ehos.Services.ApplicationSideTest do
  # D-175 (#1619): where a utility service's version in force names a host outside, a service
  # agreement holds only once a person who holds `ehos.release.approve` there for the application
  # has agreed too, with the hosts shown. That person may withdraw it; a service agreement withdrawn
  # and given again needs the application's side again; a service that names no host needs the
  # service's side alone. Each decision is recorded, allowed or refused.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Services.{Agreement, Agreements}

  @moduletag evidence: "D-175"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64)
  @hosts [%{"host" => "api.office.example.org", "port" => 443}]

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    service_name = "invoice-pdf-#{System.unique_integer([:positive])}"
    caller_name = "office-#{System.unique_integer([:positive])}"

    deploy(admin, target, service_manifest(service_name, @hosts))
    deploy(admin, target, caller_manifest(caller_name, [service_name]))
    service = Applications.get_application_by_name(service_name)
    caller = Applications.get_application_by_name(caller_name)

    # Who may deploy the service there, and nothing for the application.
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, service.id})

    # Who may approve the application's releases, and nothing for the service.
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, caller.id})

    %{
      admin: admin,
      deployer: Scope.for_person(deployer),
      owner: Scope.for_person(owner),
      target: target,
      service: service,
      caller: caller
    }
  end

  defp service_manifest(name, egress) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
      "needs" => if(egress == [], do: %{}, else: %{"egress" => egress})
    })
  end

  defp caller_manifest(name, services) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.merge(%{"schema" => "ehos.manifest/v9", "ehos_yaml" => "ehos.yaml/v8"})
    |> Map.put("needs", %{"services" => Enum.map(services, &%{"name" => &1})})
    |> Jason.encode!()
  end

  defp deploy(scope, environment, manifest) do
    {:ok, deployment} = Deployments.deploy(scope, environment, @image, manifest)
    deployment
  end

  defp agree(c, scope),
    do: Agreements.agree(scope, c.service.id, c.caller.id, c.target.id)

  # As a page does: with the hosts in force there, which it showed.
  defp agree_side(c, scope),
    do: agree_side(c, scope, hosts_now(c))

  defp agree_side(c, scope, shown),
    do: Agreements.agree_for_application(scope, c.service.id, c.caller.id, c.target.id, shown)

  defp hosts_now(c) do
    case Agreements.hosts_through(c.target, [c.service.name]) do
      [%{hosts: hosts}] -> hosts
      [] -> []
    end
  end

  defp withdraw_side(c, scope),
    do: Agreements.withdraw_for_application(scope, c.service.id, c.caller.id, c.target.id)

  defp holds?(c),
    do:
      Enum.any?(
        Agreements.holding(),
        &(&1.environment_id == c.target.id and &1.application_id == c.caller.id)
      )

  defp events(action),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action,
          order_by: e.occurred_at,
          select: {e.outcome, e.reason}
      )

  defp request(c, scope, application) do
    {:ok, requests} = Agreements.requests(scope, application, c.target)
    Enum.find(requests, &(&1.application == c.caller.name and &1.service == c.service.name))
  end

  describe "a service agreement for a utility service that names a host" do
    test "does not hold, and reaches no object, until the application's side agrees", c do
      assert {:ok, %Agreement{application_agreed_at: nil}} = agree(c, c.deployer)
      refute holds?(c)

      assert %{application_side: :waiting, holds: false, hosts: ["api.office.example.org:443"]} =
               request(c, c.deployer, c.service)

      assert {:ok, %Agreement{} = agreement} = agree_side(c, c.owner)
      assert agreement.application_agreed_by_id == c.owner.person.id
      assert holds?(c)

      # Both sides are shown the hosts, and who agreed for the application.
      for {scope, application} <- [{c.deployer, c.service}, {c.owner, c.caller}] do
        assert %{application_side: :agreed, holds: true, hosts: ["api.office.example.org:443"]} =
                 request(c, scope, application)
      end

      assert [{:allowed, nil}] = events("service.agree_application")
    end

    test "is agreed by one person who holds both rights, as an administrator does", c do
      assert {:ok, _agreement} = agree(c, c.admin)
      assert {:ok, _agreement} = agree_side(c, c.admin)
      assert holds?(c)
    end

    test "keeps the application's side given when it is given again, recorded each time", c do
      {:ok, _agreement} = agree(c, c.deployer)
      {:ok, first} = agree_side(c, c.owner)
      {:ok, again} = agree_side(c, c.admin)
      assert again.application_agreed_by_id == c.owner.person.id
      assert again.application_agreed_at == first.application_agreed_at
      assert events("service.agree_application") == [{:allowed, nil}, {:allowed, nil}]
    end

    test "is refused for the application's side without ehos.release.approve for it there", c do
      {:ok, _agreement} = agree(c, c.deployer)
      assert agree_side(c, c.deployer) == {:error, :forbidden}
      assert withdraw_side(c, c.deployer) == {:error, :forbidden}
      refute holds?(c)

      assert events("service.agree_application") == [{:refused, "forbidden"}]
      assert events("service.withdraw_application") == [{:refused, "forbidden"}]
    end

    test "is refused for the application's side for hosts that are not those in force", c do
      {:ok, _agreement} = agree(c, c.deployer)

      # A page showed the hosts before a deployment added one.
      shown = hosts_now(c)
      more = @hosts ++ [%{"host" => "files.office.example.org", "port" => 443}]
      deploy(c.admin, c.target, service_manifest(c.service.name, more))

      assert agree_side(c, c.owner, shown) == {:error, :hosts_changed}
      refute holds?(c)
      assert events("service.agree_application") == [{:refused, "hosts_changed"}]
    end

    test "is refused for the application's side while no service agreement is given", c do
      assert agree_side(c, c.owner) == {:error, :not_found}
      assert events("service.agree_application") == [{:refused, "not_found"}]
    end

    test "stops holding when the application's side withdraws, which is recorded", c do
      {:ok, _agreement} = agree(c, c.deployer)
      {:ok, _agreement} = agree_side(c, c.owner)

      assert {:ok, %Agreement{application_agreed_at: nil, withdrawn_at: nil}} =
               withdraw_side(c, c.owner)

      refute holds?(c)
      assert %{application_side: :waiting} = request(c, c.deployer, c.service)
      assert events("service.withdraw_application") == [{:allowed, nil}]

      # A second withdrawal finds no side given.
      assert withdraw_side(c, c.owner) == {:error, :not_found}

      # The service's side stays: the application's side agrees again, and it holds.
      assert {:ok, _agreement} = agree_side(c, c.owner)
      assert holds?(c)
    end

    test "withdrawn and given again needs the application's side again", c do
      {:ok, _agreement} = agree(c, c.deployer)
      {:ok, _agreement} = agree_side(c, c.owner)
      {:ok, _agreement} = Agreements.withdraw(c.deployer, c.service.id, c.caller.id, c.target.id)
      refute holds?(c)

      assert {:ok, %Agreement{application_agreed_at: nil, application_agreed_by_id: nil}} =
               agree(c, c.deployer)

      refute holds?(c)
      assert {:ok, _agreement} = agree_side(c, c.owner)
      assert holds?(c)
    end

    test "is listed on the approver's list, waiting first, and not to someone else", c do
      {:ok, _agreement} = agree(c, c.deployer)

      assert [
               %{
                 service: service,
                 application: caller,
                 hosts: ["api.office.example.org:443"],
                 application_side: :waiting
               }
             ] = Agreements.for_approver(c.owner)

      assert {service, caller} == {c.service.name, c.caller.name}
      assert Agreements.for_approver(c.deployer) == []

      # An administrator approves for every application, at the whole platform.
      assert [%{application: ^caller}] = Agreements.for_approver(c.admin)

      {:ok, _agreement} = agree_side(c, c.owner)
      assert [%{application_side: :agreed}] = Agreements.for_approver(c.owner)
    end

    test "shows its hosts to a person who approves the application's releases there", c do
      assert {:ok, _requests} = Agreements.requests(c.owner, c.caller, c.target)
      assert Agreements.requests(c.owner, c.service, c.target) == {:error, :forbidden}
    end
  end

  describe "hosts that come into force by a deployment, not a promotion" do
    # An ephemeral environment of no application takes deployments of both: no promotion, and so
    # no caller's decision, comes between a service's hosts and its callers there.
    test "a host the application's side did not agree to makes it wait again", c do
      {:ok, _agreement} = agree(c, c.deployer)
      {:ok, _agreement} = agree_side(c, c.owner)
      assert holds?(c)

      more = @hosts ++ [%{"host" => "files.office.example.org", "port" => 443}]
      deploy(c.admin, c.target, service_manifest(c.service.name, more))

      refute holds?(c)
      assert %{application_side: :waiting} = request(c, c.owner, c.caller)

      # Agreed again, it covers the hosts in force now.
      assert {:ok, agreement} = agree_side(c, c.owner)

      assert agreement.application_hosts ==
               ["api.office.example.org:443", "files.office.example.org:443"]

      assert holds?(c)
    end

    test "the first host makes a service agreement that held wait for the application's side",
         c do
      deploy(c.admin, c.target, service_manifest(c.service.name, []))
      {:ok, _agreement} = agree(c, c.deployer)
      assert holds?(c)

      deploy(c.admin, c.target, service_manifest(c.service.name, @hosts))
      refute holds?(c)
    end

    test "a host dropped and named again waits for the application's side", c do
      more = @hosts ++ [%{"host" => "files.office.example.org", "port" => 443}]
      deploy(c.admin, c.target, service_manifest(c.service.name, more))
      {:ok, _agreement} = agree(c, c.deployer)
      {:ok, _agreement} = agree_side(c, c.owner)
      assert holds?(c)

      deploy(c.admin, c.target, service_manifest(c.service.name, @hosts))
      refute holds?(c)
      {:ok, _agreement} = agree_side(c, c.owner)
      assert holds?(c)

      deploy(c.admin, c.target, service_manifest(c.service.name, more))
      refute holds?(c)
    end

    test "the hosts shown are compared as a set, and a list longer than a version names is refused",
         c do
      {:ok, _agreement} = agree(c, c.deployer)
      [host] = hosts_now(c)

      assert agree_side(c, c.owner, List.duplicate("other.example.org:443", 33) ++ [host]) ==
               {:error, :hosts_changed}

      assert {:ok, _agreement} = agree_side(c, c.owner, [host, host])
      assert holds?(c)
    end

    test "the application's side is withdrawn when the service names no host any more", c do
      {:ok, _agreement} = agree(c, c.deployer)
      {:ok, _agreement} = agree_side(c, c.owner)
      deploy(c.admin, c.target, service_manifest(c.service.name, []))

      assert {:ok, %Agreement{application_agreed_at: nil, application_hosts: []}} =
               withdraw_side(c, c.owner)
    end
  end

  test "a person who approves only the service's releases reads none of its callers", c do
    approver = person_fixture()
    bind_role(approver, "ehos.process_owner", {:application, c.service.id})
    scope = Scope.for_person(approver)

    assert Agreements.requests(scope, c.service, c.target) == {:error, :forbidden}
  end

  describe "a utility service that names no host" do
    setup c do
      deploy(c.admin, c.target, service_manifest(c.service.name, []))
      :ok
    end

    test "needs the service's side alone, and refuses an application's side", c do
      {:ok, _agreement} = agree(c, c.deployer)
      assert holds?(c)
      assert %{application_side: :not_needed, hosts: []} = request(c, c.deployer, c.service)

      assert agree_side(c, c.owner) == {:error, :no_hosts}
      assert events("service.agree_application") == [{:refused, "no_hosts"}]
      assert Agreements.for_approver(c.owner) == []
    end
  end

  describe "the hosts an application reaches through a utility service" do
    test "are those of the service's version in force in that environment", c do
      assert Agreements.hosts_through(c.target, [c.service.name, "no-such-service"]) == [
               %{service: c.service.name, hosts: ["api.office.example.org:443"]}
             ]

      assert Agreements.hosts_through(environment_fixture(), [c.service.name]) == []
    end

    test "are said in a review only for a service the application starts to ask for", c do
      # The application's deployment in force there already asks for the service.
      assert Agreements.hosts_started(c.target, c.caller, [c.service.name]) == []

      assert Agreements.hosts_started(c.target, nil, [c.service.name]) == [
               %{service: c.service.name, hosts: ["api.office.example.org:443"]}
             ]
    end

    test "are in the preview of a deployment that starts to ask for the service", c do
      other = "ledger-#{System.unique_integer([:positive])}"

      assert {:ok, %{services_hosts: [%{service: service, hosts: hosts}]}} =
               Deployments.preview(c.admin, c.target, caller_manifest(other, [c.service.name]))

      assert {service, hosts} == {c.service.name, ["api.office.example.org:443"]}
    end
  end
end
