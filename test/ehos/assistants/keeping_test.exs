defmodule Ehos.Assistants.KeepingTest do
  # D-214 (#2041): a deployment keeps the assistant document it brings, once per application and
  # digest; the document in force is the one the deployment in force carried; and a deployment
  # that opens a capability the deployment in force hides needs ehos.application.register, as one
  # that changes the authority does. A promotion's is in `Ehos.PromotionsTest`; how one document is
  # read is `Ehos.Assistants.DocumentTest`'s.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AssistantFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Assistants.AssistantDocument
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}

  @moduletag evidence: "D-214"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @flag {"ledger.flag_entry", "command"}
  @record {"ledger.record_entry", "command"}

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    # Deploys there, and registers nothing.
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    mock_apply_ok()

    %{admin: admin, operator: Scope.for_person(operator), target: target}
  end

  defp deploy(c, scope, opts),
    do: Deployments.deploy(scope, c.target, @image, File.read!(@v2), opts)

  defp preview(c, scope, assistant),
    do: Deployments.preview(scope, c.target, File.read!(@v2), assistant: assistant)

  defp in_force(deployment),
    do:
      Deployments.assistant_document_in_force(
        deployment.application_id,
        deployment.environment_id
      )

  # What a confirmation gives back of the preview it confirms.
  defp shown(preview),
    do: [
      in_force: preview.in_force,
      assistant_in_force: preview.assistant_in_force,
      in_force_deployment: preview.in_force_deployment
    ]

  defp refused,
    do:
      Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)

  describe "a deployment that brings an assistant document" do
    test "keeps it once for its application, by its digest, however often deployed", c do
      assert {:ok, first} = deploy(c, c.admin, assistant: bytes([@flag]))
      assert {:ok, second} = deploy(c, c.admin, assistant: bytes([@flag]))

      assert [%AssistantDocument{} = kept] = Repo.all(AssistantDocument)
      assert kept.document == document([@flag])
      assert kept.application_id == first.application_id
      assert Repo.reload!(first).assistant_document_id == kept.id
      assert Repo.reload!(second).assistant_document_id == kept.id
      assert in_force(second) == document([@flag])
    end

    test "opens nothing without one, and the one in force is the latest deployment's", c do
      assert {:ok, opened} = deploy(c, c.admin, assistant: bytes([@flag]))
      assert in_force(opened) == document([@flag])

      assert {:ok, closed} = deploy(c, c.admin, [])
      assert Repo.reload!(closed).assistant_document_id == nil
      assert in_force(closed) == nil
    end

    test "is refused with its reasons, recorded, and nothing deployed or kept", c do
      assert {:error, [reason]} =
               deploy(c, c.admin, assistant: bytes([{"ledger.burn", "command"}]))

      assert reason ==
               "assistant document: /capabilities/0: ledger.burn is not a capability the " <>
                 "manifest offers"

      assert [%Event{reason: "invalid", details: %{"refusals" => [^reason]}}] = refused()
      refute Repo.exists?(Deployment)
      refute Repo.exists?(AssistantDocument)
    end
  end

  describe "a deployment that opens a capability the deployment in force hides" do
    setup c do
      {:ok, _first} = deploy(c, c.admin, assistant: bytes([@flag]))
      :ok
    end

    test "needs ehos.application.register, and records what it opens", c do
      assert deploy(c, c.operator, assistant: bytes([@flag, @record])) == {:error, :forbidden}

      assert [
               %Event{
                 reason: "forbidden",
                 details: %{
                   "needs" => "ehos.application.register",
                   "opens_to_assistants" => ["ledger.record_entry"]
                 }
               }
             ] = refused()

      assert {:ok, deployment} = deploy(c, c.admin, assistant: bytes([@flag, @record]))

      assert [%Event{details: %{"activation" => %{"diff" => diff}}}] =
               Repo.all(
                 from e in Event,
                   where:
                     e.action == "deployment.deploy" and e.outcome == :allowed and
                       e.details["deployment_id"] == ^deployment.id
               )

      assert diff["capabilities_opened"] == ["ledger.record_entry"]
    end

    test "that also changes the authority names what it opens when refused", c do
      grown =
        @v2
        |> File.read!()
        |> Jason.decode!()
        |> put_in(["offers", "roles", Access.at(1), "capabilities"], [
          "ledger.flag_entry",
          "ledger.record_entry"
        ])
        |> Jason.encode!()

      assert Deployments.deploy(c.operator, c.target, @image, grown,
               assistant: bytes([@flag, @record])
             ) == {:error, :forbidden}

      assert [%Event{details: %{"opens_to_assistants" => ["ledger.record_entry"]}}] = refused()
    end

    test "needs no more than deploying when it opens what is open, or less", c do
      assert {:ok, _same} = deploy(c, c.operator, assistant: bytes([@flag]))
      assert {:ok, _none} = deploy(c, c.operator, assistant: bytes([]))
      assert {:ok, _without} = deploy(c, c.operator, [])
      assert refused() == []
    end

    test "is not a widening when a listed capability becomes featured", c do
      featured = {"ledger.flag_entry", "command", "featured"}
      assert {:ok, _featured} = deploy(c, c.operator, assistant: bytes([featured]))
    end

    # #2048: the preview said no register was needed, and the deployment was then refused for it.
    test "is told by its preview, which names what it opens", c do
      assert {:ok, preview} = preview(c, c.operator, bytes([@flag, @record]))
      assert preview.register == %{needed: true, held: false}
      assert preview.diff.capabilities_opened == ["ledger.record_entry"]

      assert preview.refusals == [
               "it opens to an assistant what a deployment in #{c.target.name} that is pending, activating or active " <>
                 "hides (ledger.record_entry), which also needs ehos.application.register there"
             ]
    end

    test "is told by its preview that it changes the authority and opens a capability", c do
      grown =
        @v2
        |> File.read!()
        |> Jason.decode!()
        |> put_in(["offers", "roles", Access.at(1), "capabilities"], [
          "ledger.flag_entry",
          "ledger.record_entry"
        ])
        |> Jason.encode!()

      assert {:ok, preview} =
               Deployments.preview(c.operator, c.target, grown,
                 assistant: bytes([@flag, @record])
               )

      assert preview.register == %{needed: true, held: false}

      assert preview.refusals == [
               "it changes the authority of the application in #{c.target.name}, and opens to an " <>
                 "assistant what a deployment there that is pending, activating or active hides (ledger.record_entry), " <>
                 "which also needs ehos.application.register there"
             ]
    end

    test "is not told by a preview that opens what is open, or less", c do
      for assistant <- [bytes([@flag]), bytes([]), nil] do
        assert {:ok, preview} = preview(c, c.operator, assistant)
        assert preview.register == %{needed: false, held: false}
        assert preview.diff.capabilities_opened == []
        assert preview.refusals == []
      end
    end

    test "has a preview that gives the reasons its assistant document is refused for", c do
      assert {:ok, preview} = preview(c, c.operator, bytes([{"ledger.burn", "command"}]))

      assert preview.refusals == [
               "assistant document: /capabilities/0: ledger.burn is not a capability the " <>
                 "manifest offers"
             ]
    end

    test "is each one the deployment in force hides, though an earlier one opened it", c do
      assert {:ok, _closed} = deploy(c, c.admin, [])
      assert deploy(c, c.operator, assistant: bytes([@flag])) == {:error, :forbidden}
    end

    # #2052: a wider deployment still activating may fail, and the one before it, which hides what
    # it opens, is then in force again.
    test "is each one an earlier deployment that may still be in force hides", c do
      assert {:ok, wider} = deploy(c, c.admin, assistant: bytes([@flag, @record]))
      assert wider.state in [:pending, :activating]

      assert deploy(c, c.operator, assistant: bytes([@flag, @record])) == {:error, :forbidden}

      assert [%Event{details: %{"opens_to_assistants" => ["ledger.record_entry"]}}] = refused()
    end

    # #2247's review: the preview compared with the newest deployment alone, and said no register was
    # needed for a deployment then refused for it.
    test "is told by its preview when an earlier deployment that may still be in force hides it",
         c do
      assert {:ok, _wider} = deploy(c, c.admin, assistant: bytes([@flag, @record]))

      assert {:ok, preview} = preview(c, c.operator, bytes([@flag, @record]))
      assert preview.register == %{needed: true, held: false}
      assert preview.diff.capabilities_opened == ["ledger.record_entry"]
    end

    test "is none once the wider deployment is active and the earlier one superseded", c do
      assert {:ok, wider} = deploy(c, c.admin, assistant: bytes([@flag, @record]))

      Repo.update_all(from(d in Deployment, where: d.id != ^wider.id), set: [state: :superseded])
      Repo.update_all(from(d in Deployment, where: d.id == ^wider.id), set: [state: :active])

      assert {:ok, _same} = deploy(c, c.operator, assistant: bytes([@flag, @record]))
    end
  end

  # #2259: a confirmation is bound to the document its preview compared with, as it is to the
  # version in force.
  describe "a deployment confirmed from a preview" do
    test "is refused, and recorded, when the assistant document in force changed after it", c do
      assert {:ok, opened} = deploy(c, c.admin, assistant: bytes([@flag]))
      assert {:ok, preview} = preview(c, c.admin, bytes([@flag]))
      assert preview.diff.capabilities_opened == []
      assert preview.assistant_in_force == Repo.reload!(opened).assistant_document_id

      # Another deployment of the same manifest closes the capability.
      assert {:ok, _closed} = deploy(c, c.admin, [])
      shown = shown(preview)

      assert deploy(c, c.admin, [assistant: bytes([@flag])] ++ shown) == {:error, :changed}

      assert [%Event{reason: "changed", details: %{"assistant_document_changed" => true}}] =
               refused()

      assert {:ok, %{before: [%{kind: :refused, why: why} | _]}} =
               Deployments.history(
                 c.admin,
                 Ehos.Applications.get_application_by_name("ledger"),
                 c.target
               )

      assert why ==
               "the current assistant document in #{c.target.name} changed after it was shown"

      # Previewed again, it shows what it opens, and is deployed as shown.
      assert {:ok, again} = preview(c, c.admin, bytes([@flag]))
      assert again.assistant_in_force == nil
      assert again.diff.capabilities_opened == ["ledger.flag_entry"]

      shown = shown(again)
      assert {:ok, %Deployment{}} = deploy(c, c.admin, [assistant: bytes([@flag])] ++ shown)
    end

    # A deployment that closes the capability is decided while the preview reads, right after it
    # compared the document with the ones that may be in force.
    test "is refused when another document came into force while its preview read", c do
      assert {:ok, opened} = deploy(c, c.admin, assistant: bytes([@flag]))
      test = self()
      id = {__MODULE__, make_ref()}

      :ok =
        :telemetry.attach(
          id,
          [:ehos, :repo, :query],
          fn _event, _measurements, %{query: sql}, _config ->
            if self() == test and sql =~ "SELECT DISTINCT" and sql =~ "assistant_document_id" and
                 Process.get(id) == nil do
              Process.put(id, :decided)

              opened
              |> Ecto.put_meta(state: :built)
              |> Map.merge(%{id: nil, assistant_document_id: nil, inserted_at: nil})
              |> Repo.insert!()
            end
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(id) end)

      assert {:ok, preview} = preview(c, c.admin, bytes([@flag]))
      :telemetry.detach(id)
      assert Process.get(id) == :decided
      assert preview.diff.capabilities_opened == []

      shown = shown(preview)
      assert deploy(c, c.admin, [assistant: bytes([@flag])] ++ shown) == {:error, :changed}
      assert [%Event{details: %{"assistant_document_changed" => true}}] = refused()
    end

    # #2466: the document in force is the one the preview read again, but a deployment decided
    # between them, in force again if the newer one fails, hides what the preview said is not opened.
    test "is refused when a deployment decided since carries another document", c do
      assert {:ok, opened} = deploy(c, c.admin, assistant: bytes([@flag]))
      assert {:ok, preview} = preview(c, c.admin, bytes([@flag]))
      assert preview.diff.capabilities_opened == []
      assert preview.in_force_deployment == opened.id

      assert {:ok, _closed} = deploy(c, c.admin, [])
      assert {:ok, _again} = deploy(c, c.admin, assistant: bytes([@flag]))

      assert Deployments.assistant_document_id_in_force(opened.application_id, c.target.id) ==
               preview.assistant_in_force

      assert deploy(c, c.admin, [assistant: bytes([@flag])] ++ shown(preview)) ==
               {:error, :changed}

      assert [%Event{details: %{"assistant_document_changed" => true}}] = refused()
    end

    # #2466: a deployment decided since with the same document hides nothing the preview did not
    # compare with.
    test "is deployed when each deployment decided since carries the same document", c do
      assert {:ok, _opened} = deploy(c, c.admin, assistant: bytes([@flag]))
      assert {:ok, preview} = preview(c, c.admin, bytes([@flag]))
      assert {:ok, _same} = deploy(c, c.admin, assistant: bytes([@flag]))

      assert {:ok, %Deployment{}} =
               deploy(c, c.operator, [assistant: bytes([@flag])] ++ shown(preview))
    end

    test "is deployed when neither the version nor the assistant document changed", c do
      assert {:ok, _opened} = deploy(c, c.admin, assistant: bytes([@flag]))
      assert {:ok, preview} = preview(c, c.admin, bytes([@flag]))
      shown = shown(preview)

      assert {:ok, %Deployment{}} = deploy(c, c.operator, [assistant: bytes([@flag])] ++ shown)
    end
  end

  defp mock_apply_ok do
    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)
  end
end
