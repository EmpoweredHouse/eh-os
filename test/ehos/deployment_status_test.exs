defmodule Ehos.DeploymentStatusTest do
  # D-65: the governance plane compares the deployments that may be in force with their objects'
  # status, as the operator writes it, and moves them: activating to active or failed, the earlier
  # ones superseded, a pending one whose writer died written, and an object a late write overwrote
  # put right. Each move is a conditional update, so two nodes move a deployment once.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment, Poller}
  alias Ehos.Environments.Environment

  @moduletag evidence: "D-65"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
  @pending_after 30_000
  @generation 3

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    %{admin: Scope.for_person(administrator), target: target}
  end

  defp deploy(c, image \\ @image) do
    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, File.read!(@v2))
    assert_received {:written, _spec}
    deployment
  end

  # A deployment whose writer died after the decision: the decision committed it pending, and the
  # writer went before it wrote anything.
  defp decided_and_abandoned(c, image \\ @image) do
    mock_apply_application_killed_once()

    assert catch_exit(Deployments.deploy(c.admin, c.target, image, File.read!(@v2))) ==
             :killed

    Repo.one!(from d in Deployment, order_by: [desc: d.inserted_at], limit: 1)
  end

  # The deployment's object as the API server returns it, with `status` the operator wrote, by
  # default about `about`.
  defp object(%Deployment{} = written, status) do
    %{
      written.object => %{
        "metadata" => %{
          "name" => written.object,
          "namespace" => "ehos-system",
          "generation" => @generation
        },
        "spec" => written.spec,
        "status" => status
      }
    }
  end

  defp status(about, opts) do
    {available, available_reason} = Keyword.get(opts, :available, {"False", "RollingOut"})
    {progressing, progressing_reason} = Keyword.get(opts, :progressing, {"True", "Rolling"})

    %{
      "deployment" => about.id,
      "conditions" => [
        %{"type" => "Available", "status" => available, "reason" => available_reason},
        %{
          "type" => "Progressing",
          "status" => progressing,
          "reason" => progressing_reason,
          "message" => Keyword.get(opts, :message, "Rolling out.")
        }
      ]
    }
    |> then(&if(image = Keyword.get(opts, :image), do: Map.put(&1, "image", image), else: &1))
    |> then(&if(Keyword.get(opts, :stalled), do: Map.put(&1, "stalled", @generation), else: &1))
  end

  # As the operator writes it once it has recorded the object's generation stalled.
  defp stalled(about, opts \\ []),
    do: status(about, [progressing: {"False", "ProgressDeadlineExceeded"}, stalled: true] ++ opts)

  defp available(deployment, image \\ nil),
    do:
      status(deployment,
        available: {"True", "Available"},
        image: image || deployment.image_digest
      )

  defp deploy_returning_spec(c, image) do
    {:ok, _deployment} = Deployments.deploy(c.admin, c.target, image, File.read!(@v2))
    assert_received {:written, spec}
    spec
  end

  defp written_spec(deployment), do: Repo.reload!(deployment).spec

  defp reconcile(objects, opts \\ []),
    do: Deployments.reconcile(objects, Keyword.put_new(opts, :pending_after, @pending_after))

  defp state(deployment), do: Repo.reload!(deployment).state

  defp after_bound(deployment),
    do: DateTime.add(deployment.inserted_at, @pending_after + 1_000, :millisecond)

  describe "an activating deployment" do
    setup c do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      %{deployment: deploy(c)}
    end

    test "becomes active once its object's status says its pods run its digest", c do
      assert [%Deployment{state: :active, id: id}] =
               reconcile(object(c.deployment, available(c.deployment)))

      assert id == c.deployment.id
      assert state(c.deployment) == :active
    end

    # D-170: so each later deployment says it, and a database outside the installation gets no
    # empty schema in place of the data.
    test "records, once active, that its binding had its data ready, which the next one says",
         c do
      # The application's own binding, which its first deployment made from the default.
      binding = Repo.one!(from b in Ehos.Resources.Binding, where: not is_nil(b.application_id))
      assert binding.data_ready_at == nil
      refute Map.has_key?(written_spec(c.deployment)["data"], "ready")

      reconcile(object(c.deployment, available(c.deployment)))
      assert Repo.reload!(binding).data_ready_at

      later = deploy_returning_spec(c, @later)
      assert later["data"]["ready"] == true

      # A later activation keeps the first time.
      first = ~U[2026-11-01 08:00:00Z]

      Repo.update_all(from(b in Ehos.Resources.Binding, where: b.id == ^binding.id),
        set: [data_ready_at: first]
      )

      :ok =
        Ehos.Resources.data_ready(binding.application_id, binding.environment_id, binding.schema)

      assert Repo.reload!(binding).data_ready_at == first
    end

    test "stays activating while its rollout goes on", c do
      assert reconcile(object(c.deployment, status(c.deployment, []))) == []
      assert state(c.deployment) == :activating
    end

    test "stays activating while what is available runs another digest", c do
      other = "sha256:" <> String.duplicate("c", 64)
      assert reconcile(object(c.deployment, available(c.deployment, other))) == []
      assert state(c.deployment) == :activating
    end

    test "stays activating while its object's status is about another deployment", c do
      earlier = %Deployment{id: Ecto.UUID.generate()}
      objects = object(c.deployment, available(earlier, c.deployment.image_digest))

      assert reconcile(objects) == []
      assert state(c.deployment) == :activating
    end

    test "becomes failed when its rollout stalled, with the operator's reason and message", c do
      stalled = stalled(c.deployment, message: "The rollout did not become ready in time.")

      assert [%Deployment{state: :failed} = failed] = reconcile(object(c.deployment, stalled))

      assert failed.failure ==
               "ProgressDeadlineExceeded: The rollout did not become ready in time."
    end

    test "stays activating while Progressing is False for another reason, which Kubernetes retries",
         c do
      refused = status(c.deployment, progressing: {"False", "ReplicaSetCreateError"})

      assert reconcile(object(c.deployment, refused)) == []
      assert state(c.deployment) == :activating
    end

    # 7a: a later rollout of a spec that was available, a restart, reports Kubernetes' reason, and
    # the operator records no stall and puts nothing back.
    test "becomes active, not failed, when a restart of its available spec did not progress", c do
      restart =
        status(c.deployment,
          available: {"True", "Available"},
          progressing: {"False", "ProgressDeadlineExceeded"},
          image: c.deployment.image_digest
        )

      assert [%Deployment{state: :active}] = reconcile(object(c.deployment, restart))
    end

    # #1688: its decision was available once, then written again (a service agreement, a switched
    # mapped domain, a restart) before a pass moved it; that rollout did not progress.
    test "becomes active when its decision was available once and a later rollout of it did not " <>
           "progress",
         c do
      later =
        c.deployment
        |> status(progressing: {"False", "ProgressDeadlineExceeded"})
        |> Map.put("lastAvailable", written_spec(c.deployment))

      assert [%Deployment{state: :active}] = reconcile(object(c.deployment, later))
    end

    test "stays activating while the spec kept as available carries another image", c do
      other =
        Map.put(
          written_spec(c.deployment),
          "image",
          "ghcr.io/acme/other@sha256:" <> String.duplicate("b", 64)
        )

      kept =
        c.deployment
        |> status(progressing: {"False", "ProgressDeadlineExceeded"})
        |> Map.put("lastAvailable", other)

      assert reconcile(object(c.deployment, kept)) == []
      assert state(c.deployment) == :activating
    end

    # An operator of an earlier version may record a stall of a later rollout of a decision that was
    # available: the stall is recorded, so the deployment fails, as before.
    test "becomes failed, not active, when a stall is recorded though its decision was available once",
         c do
      stalled =
        c.deployment
        |> stalled()
        |> Map.put("lastAvailable", written_spec(c.deployment))

      assert [%Deployment{state: :failed}] = reconcile(object(c.deployment, stalled))
    end

    test "stays activating while the spec kept as available is another decision's", c do
      earlier = Map.put(written_spec(c.deployment), "deployment", Ecto.UUID.generate())

      kept =
        c.deployment
        |> status(progressing: {"False", "ProgressDeadlineExceeded"})
        |> Map.put("lastAvailable", earlier)

      assert reconcile(object(c.deployment, kept)) == []
      assert state(c.deployment) == :activating
    end

    # D-65: once a stalled spec is put back, the previous copy is Available under the stalled
    # deployment's id, with its digest, which may be the same image.
    test "becomes failed, not active, when the spec put back after a stall is available", c do
      restored =
        stalled(c.deployment, available: {"True", "Restored"}, image: c.deployment.image_digest)

      assert [%Deployment{state: :failed}] = reconcile(object(c.deployment, restored))
    end

    test "is left alone when its object is not there", c do
      assert reconcile(%{}) == []
      assert state(c.deployment) == :activating
    end

    test "is moved in its row only, and not in the audit record", c do
      events = Repo.aggregate(Event, :count)
      assert [_active] = reconcile(object(c.deployment, available(c.deployment)))
      assert Repo.aggregate(Event, :count) == events
    end
  end

  describe "a deployment that becomes active" do
    setup do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      :ok
    end

    test "supersedes every earlier deployment of the application there that may be in force", c do
      first = deploy(c)
      assert [_active] = reconcile(object(first, available(first)))
      abandoned = decided_and_abandoned(c, @later)
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      latest = deploy(c, @later)

      assert [%{state: :active} | superseded] = reconcile(object(latest, available(latest)))

      assert Enum.sort(Enum.map(superseded, & &1.id)) == Enum.sort([first.id, abandoned.id])
      assert state(first) == :superseded
      assert state(abandoned) == :superseded
      assert state(latest) == :active
    end

    test "leaves a failed deployment failed, and a later one as it is", c do
      first = deploy(c)

      mock_apply_deployment_once({:error, {:invalid, "no"}})

      {:error, {:cluster_refused, refused}} =
        Deployments.deploy(c.admin, c.target, @later, File.read!(@v2))

      assert [%{id: id, state: :active}] = reconcile(object(first, available(first)))
      assert id == first.id
      assert state(refused) == :failed
    end

    test "is broadcast, to the application's and to the environment's subscribers", c do
      deployment = deploy(c)
      :ok = Deployments.subscribe({:application, deployment.application_id})
      :ok = Deployments.subscribe({:environment, c.target.id})

      assert [_active] = reconcile(object(deployment, available(deployment)))

      for _topic <- 1..2 do
        assert_receive {Deployments, :moved, %Deployment{state: :active, id: id}}
        assert id == deployment.id
      end
    end
  end

  describe "two nodes comparing the same status" do
    setup do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      :ok
    end

    test "move a deployment once, and only the one that moved it broadcasts", c do
      deployment = deploy(c)
      :ok = Deployments.subscribe({:environment, c.target.id})
      objects = object(deployment, available(deployment))

      moved =
        [fn -> reconcile(objects) end, fn -> reconcile(objects) end]
        |> Enum.map(&Task.async/1)
        |> Task.await_many()

      assert Enum.sort_by(moved, &length/1) |> Enum.map(&length/1) == [0, 1]
      assert_receive {Deployments, :moved, %Deployment{state: :active}}
      refute_receive {Deployments, :moved, _deployment}, 50
    end

    test "fail a deployment once", c do
      deployment = deploy(c)

      stalled =
        object(deployment, stalled(deployment))

      assert [_failed] = reconcile(stalled)
      assert reconcile(stalled) == []
    end
  end

  describe "a pending deployment" do
    test "whose writer died is written from its kept spec once the bound has passed", c do
      abandoned = decided_and_abandoned(c)
      mock_apply_application_ok()
      mock_apply_deployment_reported()

      assert reconcile(%{}, now: DateTime.add(abandoned.inserted_at, 1, :second)) == []
      refute_received {:written, _spec}
      assert state(abandoned) == :pending

      assert [%Deployment{state: :activating}] = reconcile(%{}, now: after_bound(abandoned))
      assert_received {:written, spec}
      assert spec == abandoned.spec
      assert spec["deployment"] == abandoned.id
    end

    test "whose writer died waits the bound on the database's clock, the one that wrote its time",
         c do
      abandoned = decided_and_abandoned(c)
      mock_apply_application_ok()
      mock_apply_deployment_reported()

      assert reconcile(%{}) == []
      assert state(abandoned) == :pending

      {1, nil} =
        Repo.update_all(from(d in Deployment, where: d.id == ^abandoned.id),
          set: [
            inserted_at:
              dynamic(
                fragment(
                  "timezone('UTC', clock_timestamp()) - make_interval(secs => ?::float8 / 1000)",
                  ^(@pending_after + 1_000)
                )
              )
          ]
        )

      assert [%Deployment{state: :activating}] = reconcile(%{})
    end

    test "whose writer died is failed when the cluster refuses its objects", c do
      abandoned = decided_and_abandoned(c)

      mock_apply_application(:ok)
      mock_apply_deployment({:error, {:invalid, "spec.image: no"}})

      assert [%Deployment{state: :failed, failure: failure}] =
               reconcile(%{}, now: after_bound(abandoned))

      assert failure =~ "spec.image"
    end

    test "is superseded, and not written, when a later deployment there was decided", c do
      abandoned = decided_and_abandoned(c)
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      later = deploy(c, @later)

      assert [%Deployment{state: :superseded, id: id}] =
               reconcile(object(later, status(later, [])), now: after_bound(abandoned))

      assert id == abandoned.id
      refute_received {:written, _spec}
      assert state(later) == :activating
    end

    test "that its writer moved meanwhile is left as the writer left it", c do
      abandoned = decided_and_abandoned(c)

      {1, _} =
        Repo.update_all(from(d in Deployment, where: d.id == ^abandoned.id),
          set: [state: :activating]
        )

      stale = %{abandoned | state: :pending}
      mock_apply_application_ok()
      mock_apply_deployment_reported()

      assert reconcile(%{}, now: after_bound(stale)) == []
      refute_received {:written, _spec}
    end
  end

  # D-155 (#1371): the domains mapped there go into the spec written, never into the recorded one.
  describe "the mapped domains served there" do
    setup do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      :ok
    end

    @tag evidence: "D-155"
    test "are written beside the public entries, and again once they change", c do
      in_force = deploy(c)
      web = %{"entry" => "web", "name" => "ledger.client.example", "switched" => false}
      hidden = %{"entry" => "admin", "name" => "admin.client.example", "switched" => false}

      :ok =
        Deployments.serve_domains(in_force.application_id, in_force.environment_id, [
          Map.put(web, "lost", false),
          hidden
        ])

      # "lost" is for the addresses EHOS shows, and no field of the spec (#2029).
      assert reconcile(object(in_force, status(in_force, []))) == []
      assert_received {:written, spec}
      assert spec == Map.put(in_force.spec, "domains", [web])
      assert Repo.reload!(in_force).spec == in_force.spec

      carried = %{in_force | spec: spec}
      assert reconcile(object(carried, status(in_force, []))) == []
      refute_received {:written, _spec}
    end

    @tag evidence: "D-155"
    test "keep what the operator reports of the domains served there, with the fields read", c do
      in_force = deploy(c)
      web = %{"entry" => "web", "name" => "ledger.client.example", "switched" => true}
      :ok = Deployments.serve_domains(in_force.application_id, in_force.environment_id, [web])
      carried = %{in_force | spec: Map.put(in_force.spec, "domains", [web])}
      report = %{"entry" => "web", "name" => "ledger.client.example", "canonical" => "Served"}
      other = %{"entry" => "web", "name" => "other.client.example", "canonical" => "Served"}

      status =
        in_force
        |> status([])
        |> Map.merge(%{
          "domains" => [Map.put(report, "extra", String.duplicate("x", 1000)), other],
          "lastAvailable" => carried.spec
        })

      # #1688: a spec kept as available carries its decision, so the deployment moves to active.
      assert [%Deployment{state: :active}] = reconcile(object(carried, status))

      assert Deployments.served_domains(in_force.application_id, in_force.environment_id) ==
               %{domains: [web], reported: [report], available: [web]}
    end

    @tag evidence: "D-155"
    test "are not kept from a status about another application's deployment", c do
      in_force = deploy(c)
      web = %{"entry" => "web", "name" => "ledger.client.example", "switched" => true}
      :ok = Deployments.serve_domains(in_force.application_id, in_force.environment_id, [web])
      carried = %{in_force | spec: Map.put(in_force.spec, "domains", [web])}
      report = %{"entry" => "web", "name" => "ledger.client.example", "canonical" => "Served"}

      for about <- [%{id: Ecto.UUID.generate()}, %{id: nil}] do
        status = about |> status([]) |> Map.put("domains", [report])
        assert reconcile(object(carried, status)) == []
      end

      assert Deployments.served_domains(in_force.application_id, in_force.environment_id) ==
               %{domains: [web], reported: [], available: []}
    end

    # Where nothing is mapped, as in every environment but production, a pass reads no more.
    test "are read once a pass where nothing is mapped", c do
      in_force = deploy(c)

      sources = sources_of(fn -> reconcile(object(in_force, status(in_force, []))) end)

      assert Enum.count(sources, &(&1 == "served_domains")) == 1
    end
  end

  describe "an object a late write overwrote" do
    setup do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      :ok
    end

    test "is written again with the spec of the deployment in force, which does not move", c do
      earlier = deploy(c)
      in_force = deploy(c, @later)

      # The earlier deployment's write timed out, and landed after the later one's.
      overwritten = object(earlier, status(earlier, []))

      assert reconcile(overwritten) == []
      assert_received {:written, spec}
      assert spec == in_force.spec
      assert state(in_force) == :activating
    end

    # D-196: a decision recorded before the place was is written with the register's place, so a
    # write never takes `location` away from an object that has one.
    test "is written again with the register's place, for a decision recorded without one", c do
      earlier = deploy(c)
      in_force = deploy(c, @later)
      place = in_force.spec["data"]["location"]
      assert place == %{"provider" => "cloudnativepg"}

      spec = update_in(in_force.spec, ["data"], &Map.delete(&1, "location"))
      in_force |> Ecto.Changeset.change(spec: spec) |> Ehos.Repo.update!()

      assert reconcile(object(earlier, status(earlier, []))) == []
      assert_received {:written, spec}
      assert spec["deployment"] == in_force.id
      assert spec["data"]["location"] == place
    end

    test "is logged when the cluster does not take the spec written again", c do
      earlier = deploy(c)
      in_force = deploy(c, @later)

      mock_apply_deployment_once({:error, :timeout})
      mock_deployment_spec_once({:ok, earlier.spec})

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert reconcile(object(earlier, status(earlier, []))) == []
        end)

      assert log =~ "does not carry #{in_force.id}'s spec with its mapped domains"
    end

    test "is not written again when it carries the deployment in force", c do
      in_force = deploy(c)

      assert reconcile(object(in_force, status(in_force, []))) == []
      refute_received {:written, _spec}
    end

    # D-65: the operator put the last available spec back, or scaled the workload to zero when it
    # could not, as for a spec that adds a database.
    test "is not written again when it carries a later deployment's that failed", c do
      active = deploy(c)
      assert [_active] = reconcile(object(active, available(active)))
      stalled = deploy(c, @later)

      stall = stalled(stalled)
      assert [%Deployment{state: :failed}] = reconcile(object(stalled, stall))
      assert reconcile(object(stalled, stall)) == []
      refute_received {:written, _spec}
      assert state(active) == :active
    end

    test "is written again when it carries what no deployment of it is", c do
      in_force = deploy(c)
      objects = object(in_force, status(in_force, []))

      for carried <- ["not-an-id", Ecto.UUID.generate()] do
        assert reconcile(put_in(objects, [in_force.object, "spec", "deployment"], carried)) == []
        assert_received {:written, spec}
        assert spec == in_force.spec
      end
    end

    # A write that timed out and was not confirmed failed its deployment; it landed after all, and
    # the operator rolls it out, with nothing stalled.
    test "is written again when it carries a later deployment's that failed at its write", c do
      active = deploy(c)
      assert [_active] = reconcile(object(active, available(active)))

      mock_apply_deployment_timing_out(@later)
      mock_deployment_spec({:error, :not_found})

      {:error, {:cluster_refused, late}} =
        Deployments.deploy(c.admin, c.target, @later, File.read!(@v2))

      assert reconcile(object(late, status(late, []))) == []
      assert_received {:written, spec}
      assert spec == active.spec
      assert state(active) == :active
    end
  end

  describe "a comparison that raises" do
    test "is logged, and the other deployments are compared all the same", c do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      earlier = deploy(c)
      _in_force = deploy(c, @later)

      elsewhere = environment_fixture()
      default_binding_fixture(elsewhere, resource_fixture(serves: :non_production))
      {:ok, there} = Deployments.deploy(c.admin, elsewhere, @image, File.read!(@v2))

      # Putting the first object right raises in the cluster's client.
      mock_apply_application_raising()
      objects = Map.merge(object(earlier, status(earlier, [])), object(there, available(there)))

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert [%Deployment{state: :active, id: id}] = reconcile(objects)
          assert id == there.id
        end)

      assert log =~
               "the deployments of #{earlier.object} could not be compared with it: client broke"
    end
  end

  describe "deployments left alone" do
    setup do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      :ok
    end

    test "in an environment removed", c do
      deployment = deploy(c)

      {1, _} =
        Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
          set: [removed_at: DateTime.utc_now(:second)]
        )

      assert reconcile(object(deployment, available(deployment))) == []
      assert state(deployment) == :activating
    end

    test "decided before their spec was kept", c do
      deployment = deploy(c)

      {1, _} =
        Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [spec: nil])

      assert reconcile(object(deployment, available(deployment))) == []
      assert state(deployment) == :activating
    end
  end

  describe "a pass of the poller" do
    test "lists the objects once, and compares them", c do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      deployment = deploy(c)
      objects = object(deployment, available(deployment))
      mock_deployment_objects_once({:ok, objects})

      assert {:ok, [%Deployment{state: :active}]} = Poller.pass()
    end

    test "moves nothing when the objects cannot be listed", c do
      mock_apply_application_ok()
      mock_apply_deployment_reported()
      deployment = deploy(c)
      mock_deployment_objects_once({:error, :timeout})

      assert Poller.pass() == {:error, :timeout}
      assert state(deployment) == :activating
    end
  end

  # Each write is taken, and its spec told to the test.
  defp mock_apply_deployment_reported do
    test = self()

    stub(ClusterMock, :apply_deployment, fn spec ->
      send(test, {:written, spec})
      :ok
    end)
  end

  defp mock_apply_application(answer),
    do: stub(ClusterMock, :apply_application, fn _name -> answer end)

  defp mock_apply_application_killed_once,
    do: expect(ClusterMock, :apply_application, fn _name -> exit(:killed) end)

  defp mock_apply_application_raising,
    do: stub(ClusterMock, :apply_application, fn _name -> raise ArgumentError, "client broke" end)

  defp mock_apply_deployment(answer),
    do: stub(ClusterMock, :apply_deployment, fn _spec -> answer end)

  defp mock_apply_deployment_once(answer),
    do: expect(ClusterMock, :apply_deployment, fn _spec -> answer end)

  # The write of `image` times out; every other is taken, and its spec told to the test.
  defp mock_apply_deployment_timing_out(image) do
    test = self()

    stub(ClusterMock, :apply_deployment, fn
      %{"image" => ^image} ->
        {:error, :timeout}

      spec ->
        send(test, {:written, spec})
        :ok
    end)
  end

  defp mock_deployment_spec(answer),
    do: stub(ClusterMock, :deployment_spec, fn _name -> answer end)

  defp mock_deployment_spec_once(answer),
    do: expect(ClusterMock, :deployment_spec, fn _name -> answer end)

  defp mock_deployment_objects_once(answer),
    do: expect(ClusterMock, :deployment_objects, fn -> answer end)

  # The tables the queries this process makes while `fun` runs read, in order.
  defp sources_of(fun) do
    test = self()
    id = {__MODULE__, make_ref()}
    # Only this process's: the tests running beside it query the same tables.
    handle = fn _event, _measurements, meta, _config ->
      if self() == test, do: send(test, {id, meta.source})
    end

    :ok = :telemetry.attach(id, [:ehos, :repo, :query], handle, nil)

    try do
      fun.()
      collected(id, [])
    after
      :telemetry.detach(id)
    end
  end

  defp collected(id, sources) do
    receive do
      {^id, source} -> collected(id, [source | sources])
    after
      0 -> Enum.reverse(sources)
    end
  end
end
