defmodule Ehos.ApplicationTest do
  use ExUnit.Case, async: true

  alias Ehos.Application

  @moduletag evidence: "D-26"

  defp modules(children),
    do:
      Enum.map(children, fn
        {module, _} -> module
        %{id: id} -> id
        module -> module
      end)

  # A release's settings, as Ehos.Application.settings/0 reads them from no `starts`, which only
  # config/dev.exs, config/conformance.exs and config/test.exs set.
  defp release(role),
    do: %{
      role: role,
      server?: true,
      health_port: 4001,
      this_server: Ehos.Alerts.server("ehos-governance-0"),
      tls: nil,
      starts: Application.starts!([])
    }

  describe "what each role starts" do
    # D-257: the vault refuses to start without the key of second factors, so the governance plane
    # does too.
    test "the governance plane owns the database, the web endpoint and the vault of second factors, and no operator" do
      children = modules(Application.children(release(:governance)))

      assert Ehos.Repo in children
      assert EhosWeb.Endpoint in children
      assert Ehos.Accounts.SecondFactor.Vault in children
      refute Ehos.Operator in children
    end

    # D-65, D-98, D-146, D-158, #129, D-110, D-145: in a release each of them starts, and each
    # counter writes on its own timer.
    test "a release's governance node starts the poller, the expirers, the reports of changes outside EHOS, the DNS checks, the pruner, the trusted repositories and the counters" do
      children = Application.children(release(:governance))
      modules = modules(children)

      for process <- [
            Ehos.Deployments.Poller,
            Ehos.EnvironmentLifecycle.Expirer,
            Ehos.Builds.Expirer,
            # D-203: the removal of role bindings past their end.
            Ehos.RoleBindings.Expirer,
            # D-266: the reports of rights changed outside EHOS, in its own logs.
            Ehos.Audit.ChangesOutside,
            Ehos.Installation.Domain.Checker,
            Ehos.Domains.Checker,
            Ehos.SignIn.Pruner,
            Ehos.DeploymentIdentities.Trusted,
            # D-171: the watch of the data sessions, which waiting requests share.
            Ehos.DataAccess.Watch,
            # D-212, D-247: the release's keys, the licenses in memory and the calls to the
            # license server, from the child specifications Ehos.Licensing gives.
            Ehos.Licensing.Keys,
            Ehos.Licensing.Node,
            Ehos.Licensing.Caller
          ],
          do: assert(process in modules, inspect(process))

      # D-263: the watch of restarts and refusals, in the pod it runs in, and the count of refusals.
      assert Ehos.Alerts.Refusals in children

      assert {Ehos.Alerts.Alive, server: %{pod: "ehos-governance-0", id: id}} =
               List.keyfind(Enum.filter(children, &is_tuple/1), Ehos.Alerts.Alive, 0)

      assert {Ehos.Alerts.Watch, server: id} in children

      # D-EI: the domain feed's renderer, which records the deployments active before it at its start.
      assert {Ehos.DomainFeed.Renderer, backfill: &Ehos.Deployments.backfill_activations/0} in children

      assert {Ehos.DeploymentIdentities.Refusals, flush: true} in children
      assert {Ehos.Audit.Unrecorded, flush: true} in children
    end

    test "the settings of the tests start none of them, and refuse a process they do not know" do
      assert Application.settings().starts ==
               Application.starts!(Map.to_list(Application.settings().starts))

      refute Enum.any?(Application.settings().starts, fn {_process, on} -> on end)

      assert_raise ArgumentError, fn -> Application.starts!(poller: "yes") end
      assert_raise ArgumentError, fn -> Application.starts!(scheduler: false) end
    end

    # D-212: the tests start their own licensing processes, with keys and features of their own.
    test "the settings of the tests start the release's keys and no licensing process of the node" do
      children =
        modules(
          Application.children(%{release(:governance) | starts: Application.settings().starts})
        )

      assert Ehos.Licensing.Keys in children
      refute Ehos.Licensing.Node in children
      refute Ehos.Licensing.Caller in children
    end

    # #749: a server that serves records its four eyes as it starts; a node that does not, none.
    test "a server that serves records its four eyes; one that does not, none" do
      assert [{Task, recorder}] = Application.four_eyes_recorded(true)
      assert recorder == (&Ehos.Installation.record_four_eyes_at_start/0)
      assert Application.four_eyes_recorded(false) == []
    end

    # #2831: a server that serves checks its key of second factors as it starts.
    test "a server that serves checks its key of second factors; one that does not, nothing" do
      assert [%{id: :second_factor_key_logged, start: {Task, :start_link, [logger]}}] =
               Application.second_factor_key_logged(true)

      assert logger == (&Ehos.Accounts.log_second_factor_key/0)

      # Each child of a governance server has an id of its own: the supervisor refuses two of one.
      ids =
        Application.children(release(:governance))
        |> Enum.map(&Supervisor.child_spec(&1, []).id)

      assert :second_factor_key_logged in ids
      assert ids == Enum.uniq(ids)

      assert Application.second_factor_key_logged(false) == []
    end

    test "the operator starts only its own tree: no database, no endpoint" do
      assert modules(Application.children(release(:operator))) == [Ehos.Operator]
    end

    test "the keeper starts only its own tree: no database, no endpoint, no operator" do
      assert modules(Application.children(release(:keeper))) == [Ehos.Keeper]
      assert Application.preflight(:keeper, []) == :ok
    end

    test "the data relay starts only its own tree: no database, no endpoint, no operator" do
      assert modules(Application.children(release(:relay))) == [Ehos.Relay]
      assert Application.preflight(:relay, []) == :ok
    end

    test "the bus proxy starts only its own tree: no database, no endpoint, no operator" do
      assert modules(Application.children(release(:bus_proxy))) == [Ehos.BusProxy]
      assert Application.preflight(:bus_proxy, []) == :ok
    end

    test "the mcp role starts only its own tree: no database, no endpoint, no operator" do
      assert modules(Application.children(release(:mcp))) == [Ehos.Mcp]
      # The tests read no settings of the role, which it refuses (Ehos.Mcp.ChildrenTest).
      assert Application.preflight(:mcp, []) == {:error, "cannot start the mcp role: no settings"}
    end

    test "the ei role starts only its own tree: no database, no endpoint, no operator" do
      assert modules(Application.children(release(:ei))) == [Ehos.Ei]
      # The tests read no settings of the role, which it refuses (Ehos.Ei.ChildrenTest).
      assert Application.preflight(:ei, []) == {:error, "cannot start the ei role: no settings"}
    end
  end

  # D-224: the governance plane's preflight refuses a native library that does not load, so the
  # fault stops the node as it starts, not at the first password it hashes.
  @tag evidence: "D-224"
  test "the check of the native libraries loads each one, and refuses one that does not load" do
    assert Application.check_native([Bcrypt.Base, LazyHTML.NIF]) == :ok

    assert Application.check_native([Bcrypt.Base, Ehos.NoSuchNativeModule]) ==
             {:error,
              "Ehos.NoSuchNativeModule does not load (:nofile): " <>
                "its native library may not match this system"}
  end

  test "the test suite runs the governance role" do
    assert Elixir.Application.fetch_env!(:ehos, :role) == :governance
  end
end
