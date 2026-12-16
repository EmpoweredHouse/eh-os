defmodule Ehos.Operator.ResourceControllerTest do
  # D-170: the operator checks a database outside the installation that the chart lists, with a
  # Job in ehos-data, one at a time, when its object changes and once an hour, and writes what
  # the Job found, with the overlap of its ranges with the cluster's own, to the object's status.
  use ExUnit.Case, async: true
  use Bonny.Axn.Test

  import Hammox

  alias Ehos.Operator.{KubeMock, ResourceCheck, ResourceCheckJob, ResourceController}

  @moduletag evidence: "D-170"
  @moduletag :capture_log

  @uid "5a1d0c2e-0000-4000-8000-000000000000"

  @entry %{
    version: 17,
    host: "billing-db.example.com",
    port: 5432,
    database: "ehos",
    address_ranges: ["10.20.0.0/24"],
    managing_role_secret: "billing-db-managing-role",
    administrator_role: "dba",
    gone: false,
    channel_binding: :require
  }

  setup :verify_on_exit!

  setup do
    settings = %{
      Ehos.OperatorSettings.environment()
      | external_resources: %{"billing-db" => @entry}
    }

    stub(Ehos.Operator.SettingsMock, :environment, fn -> settings end)
    stub(KubeMock, :list_every, fn _conn, _api, kind -> {:ok, cluster(kind)} end)
    %{settings: settings}
  end

  defp object(status \\ nil, spec_changes \\ %{}) do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosResource",
      "metadata" => %{
        "name" => "billing-db",
        "namespace" => "ehos-system",
        "uid" => @uid,
        "generation" => 1
      },
      "spec" =>
        Map.merge(
          %{
            "provider" => "external",
            "version" => 17,
            "host" => "billing-db.example.com",
            "port" => 5432,
            "database" => "ehos",
            "ca" => "-----BEGIN CERTIFICATE-----\n...",
            "addressRanges" => ["10.20.0.0/24"],
            "managingRoleSecret" => "billing-db-managing-role",
            "administratorRole" => "dba"
          },
          spec_changes
        )
    }
    |> then(&if(status, do: Map.put(&1, "status", status), else: &1))
  end

  # The cluster's own: one node, a pod, and the services' range.
  defp cluster("Node") do
    [
      %{
        "metadata" => %{"name" => "node-1"},
        "spec" => %{"podCIDRs" => ["10.42.0.0/24"]},
        "status" => %{"addresses" => [%{"type" => "InternalIP", "address" => "192.168.1.2"}]}
      }
    ]
  end

  defp cluster("Pod"),
    do: [
      %{
        "metadata" => %{"namespace" => "ehos-system"},
        "status" => %{"podIPs" => [%{"ip" => "10.42.0.9"}]}
      }
    ]

  defp cluster("ServiceCIDR"), do: [%{"spec" => %{"cidrs" => ["10.43.0.0/16"]}}]

  defp run(object) do
    :reconcile
    |> axn(resource: object, conn: %K8s.Conn{})
    |> ResourceController.call(ResourceController.init([]))
  end

  defp condition(axn), do: Enum.find(axn.status["conditions"], &(&1["type"] == "Fit"))

  defp ago(seconds),
    do:
      DateTime.utc_now()
      |> DateTime.add(-seconds)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

  defp job(opts) do
    conditions =
      case opts[:state] do
        :running -> []
        state -> [%{"type" => state, "status" => "True"}]
      end

    %{
      "metadata" => %{
        "name" => opts[:name] || "ehos-check-billing-db-0123456789",
        "creationTimestamp" => opts[:created] || ago(60),
        "annotations" => %{
          ResourceCheckJob.generation_annotation() => "1",
          "ehos.empowered.house/object-uid" => opts[:uid] || @uid
        }
      },
      "status" => %{"startTime" => opts[:started] || ago(60), "conditions" => conditions}
    }
  end

  @fit [
    %{"name" => "reachable", "passed" => true, "message" => "The server answers."},
    %{"name" => "version", "passed" => true, "message" => "PostgreSQL 17."}
  ]

  @checked_with %{"caDigest" => String.duplicate("c", 64), "role" => "ehos_managing"}

  @result %{
    "checks" => @fit,
    "serverVersion" => "17.2",
    "checkedWith" => @checked_with,
    "groups" => [%{"name" => "ehos_ledger_production_read", "members" => 0, "listed" => []}],
    "groupsOmitted" => 0
  }

  describe "a listed database" do
    test "is checked by a Job the first time, which the status says is running", %{
      settings: settings
    } do
      mock_jobs([])
      test = self()

      expect(KubeMock, :create, fn _conn, job ->
        send(test, {:created, job})
        :ok
      end)

      axn = run(object())

      assert_received {:created, job}

      %{"metadata" => %{"name" => name}} = job
      assert "ehos-check-billing-db-" <> _digest = name
      started = DateTime.utc_now() |> DateTime.truncate(:second)

      assert Map.delete(job, "metadata") ==
               Map.delete(
                 ResourceCheckJob.job("billing-db", @uid, @entry, 1, started, settings),
                 "metadata"
               )

      assert %{"status" => "Unknown", "reason" => "Checking"} = condition(axn)
    end

    test "waits while a check runs, and makes no second one" do
      mock_jobs([job(state: :running)])

      axn = run(object())

      assert axn.status == nil
    end

    test "is fit when every line passed and no range overlaps the cluster's own" do
      started = ago(30)
      mock_jobs([job(state: "Complete", started: started)])
      mock_log(ResourceCheck.printed(@result))
      mock_deleted(self())

      axn = run(object())

      assert axn.status["checks"] ==
               @fit ++
                 [
                   %{
                     "name" => "overlap",
                     "passed" => true,
                     "message" =>
                       "No listed range overlaps the cluster's own nodes, pods or services."
                   }
                 ]

      assert axn.status["groups"] == @result["groups"]
      assert axn.status["serverVersion"] == "17.2"
      assert axn.status["checkedWith"] == @checked_with
      assert axn.status["checkedAt"] == started
      assert axn.status["observedGeneration"] == 1
      assert %{"status" => "True", "reason" => "Fit"} = condition(axn)
      assert_received {:deleted, "ehos-check-billing-db-0123456789"}
    end

    test "is not fit with the first line that failed" do
      failed = %{"name" => "superuser", "passed" => false, "message" => "It is a superuser."}
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(%{"checks" => @fit ++ [failed]}))
      mock_deleted(self())

      axn = run(object())

      assert %{
               "status" => "False",
               "reason" => "Unfit",
               "message" => "superuser: It is a superuser."
             } =
               condition(axn)
    end

    test "is not fit when a listed range covers a node, a pod or the services", %{
      settings: settings
    } do
      entry = %{@entry | address_ranges: ["10.20.0.0/24", "10.42.0.0/20", "192.168.1.0/28"]}
      settings = %{settings | external_resources: %{"billing-db" => entry}}
      stub(Ehos.Operator.SettingsMock, :environment, fn -> settings end)
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))
      mock_deleted(self())

      axn = run(object(nil, %{"addressRanges" => entry.address_ranges}))

      assert List.last(axn.status["checks"]) == %{
               "name" => "overlap",
               "passed" => false,
               "message" =>
                 "10.42.0.0/20 covers the pods of the node node-1. 192.168.1.0/28 covers the " <>
                   "node node-1. List the database's own subnets alone."
             }

      assert %{"status" => "False", "reason" => "Unfit"} = condition(axn)
    end

    test "is not fit when the check ended without a result" do
      mock_jobs([job(state: "Failed")])
      mock_log("** (RuntimeError) the check stopped\n")
      mock_deleted(self())

      axn = run(object())

      assert %{"status" => "False", "reason" => "CheckFailed"} = condition(axn)
      assert_received {:deleted, _name}
    end

    test "is checked again an hour after the last check, and not before" do
      status = %{
        "observedGeneration" => 1,
        "checkedAt" => ago(600),
        "checkedWith" => @checked_with,
        "conditions" => [%{"type" => "Fit", "status" => "True"}]
      }

      mock_jobs([])

      assert run(object(status)).status == nil

      mock_jobs([])
      expect(KubeMock, :create, fn _conn, _job -> :ok end)

      assert run(object(%{status | "checkedAt" => ago(ResourceController.every_seconds())})).status ==
               nil
    end

    # #1720: a pass an operator before it wrote does not say what it signed in with, and
    # provisions nothing until a check does; a status that never keeps it is not checked each pass.
    test "is checked again 5 minutes after a pass that does not say what it signed in with" do
      status = %{
        "observedGeneration" => 1,
        "checkedAt" => ago(ResourceController.unfit_every_seconds() - 30),
        "conditions" => [%{"type" => "Fit", "status" => "True"}]
      }

      mock_jobs([])

      assert run(object(status)).status == nil

      mock_jobs([])
      expect(KubeMock, :create, fn _conn, _job -> :ok end)

      assert run(object(%{status | "checkedAt" => ago(ResourceController.unfit_every_seconds())})).status ==
               nil
    end

    # #1737: the administrator who fixed it waits minutes, not the hour.
    test "is checked again 5 minutes after a check that did not pass, and not before" do
      status = %{
        "observedGeneration" => 1,
        "checkedAt" => ago(ResourceController.unfit_every_seconds() - 30),
        "conditions" => [
          %{"type" => "Fit", "status" => "False", "lastTransitionTime" => ago(600)}
        ]
      }

      mock_jobs([])
      assert run(object(status)).status == nil

      mock_jobs([])
      expect(KubeMock, :create, fn _conn, _job -> :ok end)
      run(object(%{status | "checkedAt" => ago(ResourceController.unfit_every_seconds())}))
    end

    # A password the server refuses is not tried every 5 minutes for days.
    test "is checked hourly again once it has not passed for an hour" do
      since = ago(ResourceController.every_seconds() + 60)

      status = %{
        "observedGeneration" => 1,
        "checkedAt" => ago(ResourceController.unfit_every_seconds() + 60),
        "conditions" => [%{"type" => "Fit", "status" => "False", "lastTransitionTime" => since}]
      }

      mock_jobs([])
      assert run(object(status)).status == nil
    end

    test "is checked again when its object changes" do
      mock_jobs([])
      expect(KubeMock, :create, fn _conn, _job -> :ok end)

      run(
        object(%{"observedGeneration" => 1, "checkedAt" => ago(60)})
        |> put_in(["metadata", "generation"], 2)
      )
    end

    test "reports nothing from a Job made for an earlier object of its name" do
      mock_jobs([job(state: "Complete", uid: "an-earlier-uid")])
      mock_deleted(self())
      expect(KubeMock, :create, fn _conn, _job -> :ok end)

      axn = run(object())

      assert_received {:deleted, "ehos-check-billing-db-0123456789"}
      assert %{"status" => "Unknown", "reason" => "Checking"} = condition(axn)
      refute Map.has_key?(axn.status, "checks")
    end
  end

  # D-196: a deployment bound here was made at another place than the entry gives: no Job runs as
  # the managing role there, which would grant and take back groups. KubeMock expects no create.
  test "a database a bound deployment was made elsewhere than is not checked" do
    mock_bound([bound(%{"host" => "elsewhere.example.com"}), bound(nil)])

    assert %{"status" => "False", "reason" => "ResourceMoved", "message" => message} =
             condition(run(object()))

    assert message =~ "puts the entry billing-db back as it was."
  end

  # D-196: a deployment decided before the place was recorded says nothing, and one at the entry's
  # place agrees: the check runs, so the first can be deployed again once it passes.
  test "a database its bound deployments were made at, or say nothing of, is checked" do
    mock_jobs([], [bound(%{"host" => "billing-db.example.com."}), bound(nil)])
    test = self()

    expect(KubeMock, :create, fn _conn, job ->
      send(test, {:created, job})
      :ok
    end)

    assert %{"reason" => "Checking"} = condition(run(object()))
    assert_received {:created, _job}
  end

  # D-192: the administrator marked it gone for good; KubeMock expects no create, so no Job starts.
  test "a database marked gone is not checked, and is not fit because it is gone", %{
    settings: settings
  } do
    gone = %{settings | external_resources: %{"billing-db" => Map.put(@entry, :gone, true)}}
    stub(Ehos.Operator.SettingsMock, :environment, fn -> gone end)

    axn =
      run(
        object(%{
          "checks" => @fit,
          "groups" => @result["groups"],
          "checkedAt" => ago(60),
          "observedGeneration" => 0,
          "notListedSince" => ago(60)
        })
      )

    assert %{"status" => "False", "reason" => "Gone", "observedGeneration" => 1} = condition(axn)
    assert axn.status["observedGeneration"] == 1

    for key <- ["checks", "groups", "checkedAt", "notListedSince"],
        do: refute(Map.has_key?(axn.status, key))
  end

  # D-192, D-196: a database marked gone is checked nowhere, so the places of its bound deployments
  # hold nothing there, and its teardown, which waits for Gone, goes on.
  test "a database marked gone reports it, whatever the places of its bound deployments", %{
    settings: settings
  } do
    gone = %{settings | external_resources: %{"billing-db" => Map.put(@entry, :gone, true)}}
    stub(Ehos.Operator.SettingsMock, :environment, fn -> gone end)

    stub(KubeMock, :list, fn _conn, _api, "EhosDeployment", _ns, _labels ->
      {:ok, [bound(%{"host" => "other"})]}
    end)

    assert %{"status" => "False", "reason" => "Gone"} = condition(run(object()))
  end

  test "a database the chart does not list is not checked, and says since when" do
    axn = run(put_in(object(), ["metadata", "name"], "elsewhere"))

    assert %{"status" => "False", "reason" => "NotListed"} = condition(axn)
    assert {:ok, since, 0} = DateTime.from_iso8601(axn.status["notListedSince"])
    assert DateTime.diff(DateTime.utc_now(), since) < 60
  end

  # D-187: the chart writes it as a hook, which Helm does not delete.
  describe "an object the chart no longer lists" do
    test "keeps the time it was first seen not listed" do
      since = ago(600)
      unlisted = put_in(object(%{"notListedSince" => since}), ["metadata", "name"], "elsewhere")

      axn = run(unlisted)

      assert axn.status["notListedSince"] == since
      assert %{"reason" => "NotListed"} = condition(axn)
    end

    test "is deleted an hour after it was first seen not listed" do
      test = self()

      stub(KubeMock, :delete_exact, fn _conn, api, kind, namespace, name, uid ->
        send(test, {:deleted, {api, kind, namespace, name, uid}})
        :ok
      end)

      since = ago(ResourceController.every_seconds() + 1)
      unlisted = put_in(object(%{"notListedSince" => since}), ["metadata", "name"], "elsewhere")

      run(unlisted)

      # The object it read, by its uid: Helm may have written another of the same name meanwhile.
      assert_received {:deleted,
                       {"ehos.empowered.house/v1alpha1", "EhosResource", "ehos-system",
                        "elsewhere", @uid}}
    end

    test "is not deleted once listed again, and forgets since when" do
      mock_jobs([job(state: :running)])
      axn = run(object(%{"notListedSince" => ago(ResourceController.every_seconds() + 1)}))

      refute Map.has_key?(axn.status, "notListedSince")
    end
  end

  test "an object that differs from the operator's settings waits for the upgrade to finish" do
    mock_bound([])
    axn = run(object(nil, %{"host" => "other-db.example.com"}))

    assert %{"status" => "Unknown", "reason" => "SettingsDiffer"} = condition(axn)
  end

  # D-196: an upgrade with --no-hooks leaves the object as it was, which differs from the settings;
  # the move a bound deployment's place holds is said first.
  test "an object that differs from the settings says a move a bound deployment holds" do
    mock_bound([bound(%{"host" => "other-db.example.com"})])
    axn = run(object(nil, %{"host" => "other-db.example.com"}))

    assert %{"status" => "False", "reason" => "ResourceMoved"} = condition(axn)
  end

  describe "a pass that cannot do its part" do
    test "says the operator has no settings" do
      stub(Ehos.Operator.SettingsMock, :environment, fn -> nil end)

      assert %{"status" => "Unknown", "reason" => "NotConfigured"} = condition(run(object()))
    end

    test "says the check Jobs cannot be read" do
      mock_bound([])

      expect(KubeMock, :list, fn _conn, "batch/v1", "Job", "ehos-data", _labels ->
        {:error, :timeout}
      end)

      assert %{"status" => "Unknown", "reason" => "NotRead"} = condition(run(object()))
    end

    test "says the check Job cannot be made" do
      mock_jobs([])
      expect(KubeMock, :create, fn _conn, _job -> {:error, {:forbidden, "refused"}} end)

      assert %{"status" => "Unknown", "reason" => "NotStarted", "message" => message} =
               condition(run(object()))

      assert message == "The check Job cannot be made: refused."
    end

    test "keeps the Job, and writes no verdict, when the cluster's own ranges cannot be read" do
      stub(KubeMock, :list_every, fn _conn, _api, _kind -> {:error, :timeout} end)
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))
      mock_deleted(self())

      axn = run(object())

      assert %{"status" => "Unknown", "reason" => "NotRead"} = condition(axn)
      refute Map.has_key?(axn.status, "checkedAt")
      refute_received {:deleted, _name}
    end

    # #1649: each read lists the cluster's every node and pod, so one that failed is not tried
    # again at every pass of 30 seconds.
    test "reads a result it could not read at each pass for 5 minutes, then 5 minutes after" do
      stub(KubeMock, :list_every, fn _conn, _api, _kind -> {:error, :timeout} end)
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))
      mock_deleted(self())

      status = run(object()).status
      assert {:ok, _at, 0} = DateTime.from_iso8601(status["notReadAt"])
      assert status["notReadSince"] == status["notReadAt"]

      test = self()

      stub(KubeMock, :list_every, fn _conn, _api, _kind ->
        send(test, :listed)
        {:error, :timeout}
      end)

      # The first 5 minutes: at each pass, and the time it first failed is kept.
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))
      since = ago(120)
      early = run(object(%{"notReadSince" => since, "notReadAt" => ago(30)}))
      assert_received :listed
      assert early.status["notReadSince"] == since

      # Then 5 minutes after the last read.
      mock_jobs([job(state: "Complete")])
      run(object(%{"notReadSince" => ago(600), "notReadAt" => ago(240)}))
      refute_received :listed

      # A time ahead of this replica's clock holds no read.
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))
      run(object(%{"notReadSince" => ago(600), "notReadAt" => ago(-3_600)}))
      assert_received :listed

      stub(KubeMock, :list_every, fn _conn, _api, kind -> {:ok, cluster(kind)} end)
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))

      read = run(object(%{"notReadSince" => ago(600), "notReadAt" => ago(300)}))
      assert %{"status" => "True"} = condition(read)
      refute Map.has_key?(read.status, "notReadAt")
      refute Map.has_key?(read.status, "notReadSince")
    end

    # #1649: where a cloud's network gives pods their addresses, a pod that has ended may be the
    # only one that shows a range is the pods'.
    test "fails a range that only a pod that has ended holds an address in" do
      ended = %{
        "metadata" => %{"namespace" => "ehos-data"},
        "status" => %{"phase" => "Succeeded", "podIPs" => [%{"ip" => "10.20.0.7"}]}
      }

      stub(KubeMock, :list_every, fn
        _conn, "v1", "Pod" -> {:ok, [ended]}
        _conn, _api, kind -> {:ok, cluster(kind)}
      end)

      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(@result))
      mock_deleted(self())

      assert %{"status" => "False", "message" => "overlap: 10.20.0.0/24 covers a pod in " <> _} =
               condition(run(object()))
    end

    test "starts a new check with no failed read of an earlier one" do
      mock_jobs([])
      expect(KubeMock, :create, fn _conn, _job -> :ok end)

      status =
        run(
          object(%{
            "checkedAt" => ago(7_200),
            "notReadSince" => ago(7_200),
            "notReadAt" => ago(3_600)
          })
        ).status

      refute Map.has_key?(status, "notReadSince")
      refute Map.has_key?(status, "notReadAt")
    end

    test "keeps the Job, and writes no verdict, when the pod's log cannot be read now" do
      mock_jobs([job(state: "Complete")])

      expect(KubeMock, :list, fn _conn, "v1", "Pod", "ehos-data", _labels ->
        {:ok, [%{"metadata" => %{"name" => "ehos-check-billing-db-0123456789-abcde"}}]}
      end)

      expect(KubeMock, :log, fn _conn, "ehos-data", _pod, _limit -> {:error, :timeout} end)
      mock_deleted(self())

      axn = run(object())

      assert %{"status" => "Unknown", "reason" => "NotRead"} = condition(axn)
      refute_received {:deleted, _name}
    end

    test "is not fit when the check's result holds no line" do
      mock_jobs([job(state: "Complete")])
      mock_log(ResourceCheck.printed(%{"checks" => []}))
      mock_deleted(self())

      assert %{"status" => "False", "reason" => "CheckFailed"} = condition(run(object()))
    end

    test "fails when the check's pod or its log cannot be read" do
      mock_jobs([job(state: "Complete")])

      expect(KubeMock, :list, fn _conn, "v1", "Pod", "ehos-data", _labels -> {:ok, []} end)
      mock_deleted(self())

      assert %{"status" => "False", "reason" => "CheckFailed"} = condition(run(object()))
    end
  end

  defp mock_jobs(jobs, bound \\ []) do
    mock_bound(bound)

    expect(KubeMock, :list, fn _conn, "batch/v1", "Job", "ehos-data", labels ->
      assert labels == %{"ehos.empowered.house/resource-check" => "billing-db"}
      {:ok, jobs}
    end)
  end

  # D-196: a deployment bound to the resource, made at the entry's place with `changes`, or one
  # that says no place when `changes` is nil.
  defp bound(changes) do
    data = %{"resource" => "billing-db", "schema" => "ehos_ledger_production"}

    data =
      if changes,
        do:
          Map.put(
            data,
            "location",
            Map.merge(
              %{
                "provider" => "external",
                "host" => "billing-db.example.com",
                "port" => 5432,
                "database" => "ehos"
              },
              changes
            )
          ),
        else: data

    %{
      "metadata" => %{"name" => "ledger-production", "namespace" => "ehos-system"},
      "spec" => %{"application" => "ledger", "environment" => "production", "data" => data}
    }
  end

  # D-196: the deployments bound to the resource, whose places hold its check.
  defp mock_bound(deployments) do
    expect(KubeMock, :list, fn _conn,
                               "ehos.empowered.house/v1alpha1",
                               "EhosDeployment",
                               "ehos-system",
                               %{"ehos.empowered.house/resource" => "billing-db"} ->
      {:ok, deployments}
    end)
  end

  defp mock_log(log) do
    expect(KubeMock, :list, fn _conn,
                               "v1",
                               "Pod",
                               "ehos-data",
                               %{"batch.kubernetes.io/job-name" => _job} ->
      {:ok, [%{"metadata" => %{"name" => "ehos-check-billing-db-0123456789-abcde"}}]}
    end)

    expect(KubeMock, :log, fn _conn,
                              "ehos-data",
                              "ehos-check-billing-db-0123456789-abcde",
                              _limit ->
      {:ok, "starting\n" <> log}
    end)
  end

  defp mock_deleted(test) do
    stub(KubeMock, :delete, fn _conn, "batch/v1", "Job", "ehos-data", name ->
      send(test, {:deleted, name})
      :ok
    end)
  end
end
