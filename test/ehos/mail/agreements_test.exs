defmodule Ehos.Mail.AgreementsTest do
  # D-140: an application asks in its ehos.yaml/v6 to send mail; its workload becomes a principal,
  # and sends only once someone who holds ehos.mail.manage at the platform agrees, at a level no
  # wider than the deployment in force asks and with reply domains among those it names, while its
  # active deployment still asks. Each agreement, change and withdrawal is recorded.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Environments.Environment
  alias Ehos.Mail.{Agreement, Agreements}
  alias Ehos.Workloads

  @moduletag evidence: "D-140"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    # Someone who may deploy anywhere, and someone who manages people: neither may agree.
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    people_manager = person_fixture()
    bind_role(people_manager, "ehos.people_reader")

    %{
      admin: Scope.for_person(administrator),
      operator: Scope.for_person(operator),
      reader: Scope.for_person(people_manager),
      target: target
    }
  end

  # An ehos.manifest/v7 of ledger, asking for `mail` when given.
  defp manifest(mail) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
    |> then(&if(mail, do: put_in(&1, ["needs", "mail"], mail), else: &1))
    |> Jason.encode!()
  end

  @internal %{"level" => "internal", "reply_domains" => ~w(reply.office.example.org)}
  @external %{
    "level" => "external",
    "reply_domains" => ~w(reply.office.example.org clients.example.org)
  }

  defp deploy(c, mail, image \\ @image) do
    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, manifest(mail))
    deployment
  end

  defp ledger, do: Applications.get_application_by_name("ledger")

  # The operator's status for a deployment, available and running its digest: the poller makes it
  # active, and the one before it superseded.
  defp activate(deployment) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp agree(c, level, domains \\ []),
    do:
      Agreements.agree(c.admin, ledger().id, c.target.id, %{level: level, reply_domains: domains})

  test "a deployment that asks carries mail in its spec and makes its workload a principal", c do
    deployment = deploy(c, @internal)

    assert deployment.spec["mail"] == %{
             "level" => "internal",
             "replyDomains" => ["reply.office.example.org"]
           }

    assert Workloads.get(ledger().id, c.target.id)

    bare = deploy(c, %{"level" => "external"}, @later)
    assert bare.spec["mail"] == %{"level" => "external"}
  end

  test "a deployment that asks nothing carries no mail and makes no workload", c do
    deployment = deploy(c, nil)
    refute Map.has_key?(deployment.spec, "mail")
    assert Workloads.get(ledger().id, c.target.id) == nil
  end

  test "a request is listed, agreed to by someone who holds ehos.mail.manage, and recorded", c do
    deploy(c, @external)
    application = ledger()

    assert {:ok, [%{agreement: nil, by: nil} = request]} = Agreements.requests(c.admin)

    assert request.asks == %{
             level: :external,
             reply_domains: ~w(clients.example.org reply.office.example.org)
           }

    assert {:ok, %Agreement{} = agreement} =
             agree(c, "internal", ~w(reply.office.example.org))

    assert {agreement.level, agreement.reply_domains, agreement.agreed_by_id} ==
             {:internal, ["reply.office.example.org"], c.admin.person.id}

    assert {:ok, [%{agreement: %Agreement{}, by: by}]} = Agreements.requests(c.admin)
    assert by == c.admin.person.email

    assert [event] = events("mail.agree")
    assert {event.outcome, event.capability} == {:allowed, "ehos.mail.manage"}
    assert {event.application_id, event.environment_id} == {application.id, c.target.id}
    assert event.subject_id == Workloads.get(application.id, c.target.id).id

    assert Map.take(event.details, ~w(application environment level reply_domains)) == %{
             "application" => "ledger",
             "environment" => c.target.name,
             "level" => "internal",
             "reply_domains" => ["reply.office.example.org"]
           }

    # Agreed again, wider: the same agreement, changed, and recorded again.
    assert {:ok, %Agreement{id: id, level: :external}} =
             agree(c, :external, ~w(reply.office.example.org clients.example.org))

    assert id == agreement.id
    assert Repo.aggregate(Agreement, :count) == 1
    assert length(events("mail.agree")) == 2
  end

  # #1689: the person reads their own refusals, so each names what they sent, the same whether an
  # application of that name exists or not.
  test "a refusal names the application by name, whether it is one or not", c do
    deploy(c, @internal)
    missing = "office-#{System.unique_integer([:positive])}"

    assert Agreements.agree(c.reader, ledger().id, c.target.id, %{level: :internal}) ==
             {:error, :forbidden}

    assert Agreements.agree(c.reader, missing, c.target.id, %{level: :internal}) ==
             {:error, :forbidden}

    assert [%{details: known}, %{details: unknown}] = events("mail.agree")

    assert Map.take(known, ~w(application environment)) == %{
             "application" => "ledger",
             "environment" => c.target.name
           }

    assert Map.take(unknown, ~w(application environment)) == %{
             "application" => missing,
             "environment" => c.target.name
           }
  end

  test "someone without ehos.mail.manage at the platform is refused, and recorded", c do
    deploy(c, @internal)

    for scope <- [c.operator, c.reader, nil] do
      assert Agreements.requests(scope) == {:error, :forbidden}

      assert Agreements.agree(scope, ledger().id, c.target.id, %{level: :internal}) ==
               {:error, :forbidden}

      assert Agreements.withdraw(scope, ledger().id, c.target.id) == {:error, :forbidden}
    end

    assert Repo.aggregate(Agreement, :count) == 0
    assert [_, _, _] = refused = events("mail.agree")
    assert Enum.all?(refused, &(&1.outcome == :refused and &1.reason == "forbidden"))
  end

  test "an allowed decision records its domains whole, a refused one cut", c do
    long = String.duplicate("r", 60) <> "." <> String.duplicate("s", 30) <> ".example.org"

    deploy(c, %{"level" => "internal", "reply_domains" => [long]})
    {:ok, _} = agree(c, :internal, [long])
    {:ok, _} = Agreements.withdraw(c.admin, ledger().id, c.target.id)

    assert [%{details: %{"reply_domains" => [^long]}}] = events("mail.agree")

    assert [%{details: %{"level" => "internal", "reply_domains" => [^long]}}] =
             events("mail.withdraw")

    assert Agreements.agree(c.operator, ledger().id, c.target.id, %{
             level: :internal,
             reply_domains: [long]
           }) == {:error, :forbidden}

    assert [_allowed, %{outcome: :refused, details: %{"reply_domains" => [cut]}}] =
             events("mail.agree")

    assert String.length(cut) < String.length(long)
  end

  test "only a level and domains a deployment in force asks are agreed to", c do
    deploy(c, nil)
    assert agree(c, :internal) == {:error, :not_requested}

    deploy(c, @internal, @later)
    assert agree(c, :external) == {:error, :wider_than_asked}
    assert agree(c, :internal, ~w(other.example.org)) == {:error, :domain_not_asked}

    for {level, domains} <- [
          {"everyone", []},
          {nil, []},
          {:internal, "reply.office.example.org"},
          {:internal, [1]},
          {:internal, for(i <- 1..9, do: "r#{i}.example.org")}
        ] do
      assert agree(c, level, domains) == {:error, :invalid}, inspect({level, domains})
    end

    assert Repo.aggregate(Agreement, :count) == 0

    assert Enum.map(events("mail.agree"), & &1.reason) ==
             ~w(not_requested wider_than_asked domain_not_asked invalid invalid invalid invalid invalid)
  end

  # #1231: two deployments in force can ask, between them, for more domains than an agreement holds.
  test "the active deployment's request is agreed to, not one a deployment on its way adds", c do
    active = for i <- 1..5, do: "a#{i}.example.org"
    on_its_way = for i <- 1..5, do: "b#{i}.example.org"

    c |> deploy(%{"level" => "internal", "reply_domains" => active}) |> activate()
    deploy(c, %{"level" => "external", "reply_domains" => on_its_way}, @later)

    assert {:ok, [%{asks: asks}]} = Agreements.requests(c.admin)
    assert asks == %{level: :internal, reply_domains: active}

    assert {:ok, %Agreement{reply_domains: ^active}} = agree(c, :internal, active)
    assert agree(c, :external, active) == {:error, :wider_than_asked}
    assert agree(c, :internal, ["b1.example.org"]) == {:error, :domain_not_asked}

    # A deployment's review still compares its request with the widest in force.
    assert %{level: :external, reply_domains: widest} = Agreements.asked(ledger(), c.target)
    assert widest == Enum.sort(active ++ on_its_way)
  end

  test "while the active deployment asks for no mail, the newest that asks is agreed to", c do
    c |> deploy(nil) |> activate()
    deploy(c, @external, @later)

    assert {:ok, [%{asks: %{level: :external}}]} = Agreements.requests(c.admin)
    assert {:ok, %Agreement{level: :external}} = agree(c, :external, ~w(clients.example.org))
  end

  test "of deployments that ask while none is active, the newest is agreed to", c do
    older = deploy(c, @internal)
    newer = deploy(c, @external, @later)

    # Both in force at once, which the pipeline can leave while the older one is still activating.
    Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id in ^[older.id, newer.id]),
      set: [state: :pending]
    )

    Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^older.id),
      set: [state: :activating]
    )

    assert {:ok, [%{asks: asks}]} = Agreements.requests(c.admin)
    assert asks == %{level: :external, reply_domains: Enum.sort(@external["reply_domains"])}
    assert {:ok, %Agreement{level: :external}} = agree(c, :external, ~w(clients.example.org))
  end

  test "ids that name nothing, and an environment removed, are not found", c do
    deploy(c, @internal)

    assert Agreements.agree(c.admin, "not an id", <<0, 255>>, %{level: :internal}) ==
             {:error, :not_found}

    {:ok, raw} = Ecto.UUID.dump(ledger().id)

    assert Agreements.agree(c.admin, raw, c.target.id, %{level: :internal}) ==
             {:error, :not_found}

    assert Agreements.sending(raw, c.target.id) == :none
    assert Agreements.sending("not an id", nil) == :none

    assert Agreements.withdraw(c.admin, ledger().id, c.target.id) == {:error, :not_found}

    Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
      set: [removed_at: DateTime.utc_now()]
    )

    assert agree(c, :internal) == {:error, :not_found}
    assert Agreements.requests(c.admin) == {:ok, []}
  end

  describe "sending" do
    test "holds only while agreed and the active deployment asks, at the narrower level", c do
      asking = deploy(c, @external)
      application = ledger()
      assert Agreements.sending(application.id, c.target.id) == :none

      {:ok, _} = agree(c, :external, ~w(clients.example.org))
      # Agreed while the deployment is on its way: it sends once it is active.
      assert Agreements.sending(application.id, c.target.id) == :none

      activate(asking)

      assert Agreements.sending(application.id, c.target.id) ==
               {:ok, %{level: :external, reply_domains: ["clients.example.org"]}}

      # A later deployment that asks only internal, and no longer names the domain.
      narrower = deploy(c, @internal, @later)
      activate(narrower)

      assert Agreements.sending(application.id, c.target.id) ==
               {:ok, %{level: :internal, reply_domains: []}}

      # One that asks nothing: the agreement stays, and sends nothing.
      none = deploy(c, nil)
      activate(none)
      assert Agreements.sending(application.id, c.target.id) == :none
      assert {:ok, [%{asks: nil, agreement: %Agreement{}}]} = Agreements.requests(c.admin)
    end

    test "is decided by the newest active deployment, even one that asks for no mail", c do
      older = deploy(c, @external)
      activate(older)
      {:ok, _} = agree(c, :external)

      # Two active at once, which activation never leaves: the newer, asking nothing, decides.
      newer = deploy(c, nil, @later)

      Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^newer.id),
        set: [state: :active]
      )

      Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^older.id),
        set: [state: :active]
      )

      assert Agreements.sending(ledger().id, c.target.id) == :none
    end

    test "a domain the deployment adds is not in force until someone agrees to it", c do
      c |> deploy(@internal) |> activate()
      {:ok, _} = agree(c, :internal, ~w(reply.office.example.org))

      c |> deploy(@external, @later) |> activate()

      assert Agreements.sending(ledger().id, c.target.id) ==
               {:ok, %{level: :internal, reply_domains: ["reply.office.example.org"]}}
    end

    test "stops at the withdrawal, which is recorded", c do
      c |> deploy(@internal) |> activate()
      application = ledger()
      {:ok, _} = agree(c, :internal)
      assert {:ok, _} = Agreements.sending(application.id, c.target.id)

      assert {:ok, %Agreement{}} = Agreements.withdraw(c.admin, application.id, c.target.id)
      assert Agreements.sending(application.id, c.target.id) == :none
      assert [%{outcome: :allowed}] = events("mail.withdraw")
    end

    test "stops when the environment is removed, and is not inherited by its successor", c do
      c |> deploy(@internal) |> activate()
      application = ledger()
      {:ok, _} = agree(c, :internal)

      Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
        set: [removed_at: DateTime.utc_now()]
      )

      assert Agreements.sending(application.id, c.target.id) == :none

      successor = environment_fixture(%{name: c.target.name})
      assert Agreements.sending(application.id, successor.id) == :none
    end
  end

  test "the application's environment tab sees its request, and others are refused", c do
    deploy(c, @internal)
    application = ledger()

    assert {:ok, %{asks: %{level: :internal}, agreement: nil}} =
             Agreements.status(c.admin, application, c.target)

    assert Agreements.status(c.reader, application, c.target) == {:error, :forbidden}
  end
end
