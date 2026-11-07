defmodule Ehos.ApplicationsTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest, ManifestVersion}
  alias Ehos.Audit.Event
  alias Ehos.Deployments

  @moduletag evidence: "D-32"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, scope: Scope.for_person(administrator)}
  end

  defp submit(scope, document), do: Applications.submit_manifest(scope, Jason.encode!(document))

  doctest Applications, only: [name?: 1]

  # #152: a name no application can have finds nothing, and never reaches PostgreSQL, which
  # refuses a NUL.
  describe "a lookup by a name no application can have" do
    setup %{administrator: administrator} do
      submit_manifest!(administrator)
      :ok
    end

    test "finds nothing, as get_application_by_name/1 and lock_application/1" do
      assert %Application{} = Applications.get_application_by_name("office")

      for name <- ["off\0ice", "office\0", "Office", String.duplicate("a", 64)] do
        assert Applications.get_application_by_name(name) == nil

        assert {:ok, nil} =
                 Repo.transaction(fn -> Applications.lock_application({:name, name}) end)
      end

      assert {:ok, %Application{name: "office"}} =
               Repo.transaction(fn -> Applications.lock_application({:name, "office"}) end)
    end
  end

  describe "submit_manifest/2" do
    test "the first submission creates the application and its first version", %{scope: scope} do
      assert {:ok, version, :created} = submit(scope, manifest_fixture())

      application = Applications.get_application_by_name("office")
      assert version.application_id == application.id
      assert version.submitted_by_id == scope.person.id
      assert version.digest =~ ~r/^sha256:[0-9a-f]{64}$/
      assert ManifestVersion.document(version)["application"] == "office"
    end

    @tag evidence: "D-38"
    test "submitting the same document twice creates one version", %{scope: scope} do
      {:ok, first, :created} = submit(scope, manifest_fixture())
      reordered = Map.update!(manifest_fixture(), "capabilities", &Enum.reverse/1)

      assert {:ok, second, :known} = submit(scope, reordered)
      assert second.id == first.id
      assert Repo.aggregate(ManifestVersion, :count) == 1
      assert Repo.aggregate(Application, :count) == 1
    end

    test "a changed document is a new version of the same application", %{scope: scope} do
      {:ok, first, :created} = submit(scope, manifest_fixture())
      relabelled = put_in(manifest_fixture(), ["roles", Access.at(0), "label"], "Accountant")

      assert {:ok, second, :created} = submit(scope, relabelled)
      assert second.application_id == first.application_id
      refute second.digest == first.digest

      application = Applications.get_application_by_name("office")

      assert Enum.map(Applications.list_versions(application), & &1.id) |> Enum.sort() ==
               Enum.sort([first.id, second.id])
    end

    test "a refused document creates nothing, and says why", %{scope: scope} do
      document =
        put_in(manifest_fixture(), ["capabilities", Access.at(0), "name"], "x.open_month")

      assert {:error, [_ | _] = messages} = submit(scope, document)
      assert Enum.any?(messages, &(&1 =~ "capabilities[0].name"))
      assert Repo.aggregate(Application, :count) == 0
    end

    @tag evidence: "FM-21"
    test "a refused document is recorded with the capability it needed", %{scope: scope} do
      document =
        put_in(manifest_fixture(), ["roles", Access.at(0), "capabilities"], ["%{zqxjkvw}"])

      assert {:error, [message]} = submit(scope, document)
      assert message =~ "names %{zqxjkvw}"

      assert [%Event{outcome: :refused, reason: "invalid"} = event] =
               Repo.all(from e in Event, where: e.action == "manifest.submit")

      assert event.capability == "ehos.application.register"
      assert event.actor_id == scope.person.id
      assert event.details["refusals"] == [message]
    end

    @tag evidence: "D-31"
    test "creating an application needs ehos.application.register at the whole platform" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert {:error, :forbidden} = submit(Scope.for_person(operator), manifest_fixture())
      assert {:error, :forbidden} = submit(nil, manifest_fixture())
      assert Repo.aggregate(Application, :count) == 0
    end

    @tag evidence: "D-31"
    test "a new version needs it for that application, and it does not reach another", %{
      scope: scope
    } do
      {:ok, _, :created} = submit(scope, manifest_fixture())
      {:ok, _, :created} = submit(scope, other_application())
      office = Applications.get_application_by_name("office")

      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, office.id})
      owner_scope = Scope.for_person(owner)

      relabelled = put_in(manifest_fixture(), ["roles", Access.at(0), "label"], "Accountant")
      assert {:ok, _, :created} = submit(owner_scope, relabelled)

      grown = put_in(other_application(), ["roles", Access.at(0), "label"], "Payroll")
      assert {:error, :forbidden} = submit(owner_scope, grown)

      assert {:error, :forbidden} =
               submit(owner_scope, rename_manifest(manifest_fixture(), "ledger"))
    end
  end

  describe "put_version_in_force/3 and version_in_force/2" do
    test "a version is in force in the environment it is put in force in, and nowhere else (P-6)",
         %{scope: scope} do
      version = submit_manifest!(scope.person)
      application = Applications.get_application_by_name("office")
      staging = environment_fixture()
      production = environment_fixture(%{type: "production"})

      assert Applications.version_in_force(application, staging) == nil

      {:ok, _} = put_in_force(scope, version, staging)

      assert Applications.version_in_force(application, staging).id == version.id
      assert Applications.version_in_force(application, production) == nil
    end

    test "putting another version in force replaces the one in force", %{scope: scope} do
      first = submit_manifest!(scope.person)

      second =
        submit_manifest!(
          scope.person,
          put_in(manifest_fixture(), ["roles", Access.at(0), "label"], "Accountant")
        )

      application = Applications.get_application_by_name("office")
      environment = environment_fixture()

      {:ok, _} = put_in_force(scope, first, environment)
      {:ok, _} = put_in_force(scope, second, environment)

      assert Applications.version_in_force(application, environment).id == second.id
    end
  end

  describe "review_named/4 and Deployments.application_overview/2" do
    test "compare against what is in force now, and name nothing that does not exist", %{
      scope: scope
    } do
      version = submit_manifest!(scope.person)
      application = Applications.get_application_by_name("office")
      environment = environment_fixture()

      assert {:ok, %{in_force: nil, diff: %{roles_added: ["office.accountant"]}}} =
               Applications.review_named(scope, "office", version.digest, environment.name)

      {:ok, _} = put_in_force(scope, version, environment)

      assert {:ok, %{in_force: %{id: in_force_id}, diff: %{roles_added: []}}} =
               Applications.review_named(scope, "office", version.digest, environment.name)

      assert in_force_id == version.id

      unknown = "sha256:" <> String.duplicate("0", 64)

      assert {:error, :not_found} =
               Applications.review_named(scope, "office", unknown, environment.name)

      assert {:error, :not_found} =
               Applications.review_named(scope, "office", version.digest, "nowhere")

      assert {:ok,
              %{
                versions: [%{roles: [%{name: "office.accountant", capabilities: [_ | _]}]}],
                environments: [row]
              }} =
               Deployments.application_overview(scope, application)

      assert row.in_force.id == version.id
    end

    @tag evidence: "D-31"
    test "need ehos.application.register for the application", %{scope: scope} do
      version = submit_manifest!(scope.person)
      application = Applications.get_application_by_name("office")
      stranger = Scope.for_person(person_fixture())

      assert {:error, :forbidden} = Deployments.application_overview(stranger, application)
      # Asked without reading it, the same answer.
      refute Deployments.application_overview?(stranger, application)
      refute Deployments.application_overview?(nil, application)
      assert Deployments.application_overview?(scope, application)

      assert {:error, :forbidden} =
               Applications.review_named(
                 stranger,
                 "office",
                 version.digest,
                 environment_fixture().name
               )
    end
  end

  # Authorized before the version is looked up: someone not allowed there is refused, and
  # recorded with what they gave, whether or not a name names anything, so the answer does not say
  # which do.
  describe "review_named/4 for an administrator bound in one environment" do
    @describetag evidence: "FM-21"

    test "records each refusal, with what was given, whatever the names name", %{scope: scope} do
      version = submit_manifest!(scope.person)
      staging = environment_fixture()
      production = environment_fixture(%{type: "production"})
      staging_admin = person_fixture()

      bind_role(
        staging_admin,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

      staging_scope = Scope.for_person(staging_admin)
      unknown = "sha256:" <> String.duplicate("0", 64)

      attempts = [
        {unknown, production.name},
        {version.digest, production.name},
        # No environment has that name: refused for the whole application, as staging_admin
        # holds nothing there.
        {version.digest, "nowhere"},
        # Not a digest: kept as given, cut.
        {"sha256:abc", production.name}
      ]

      for {digest, environment} <- attempts do
        assert {:error, :forbidden} =
                 Applications.review_named(staging_scope, "office", digest, environment)
      end

      assert {:ok, _review} =
               Applications.review_named(staging_scope, "office", version.digest, staging.name)

      rows = Repo.all(from e in Event, where: e.action == "manifest.review")
      assert length(rows) == 4

      for row <- rows do
        assert {row.outcome, row.reason, row.capability, row.actor_id, row.application_id} ==
                 {:refused, "forbidden", "ehos.application.register", staging_admin.id,
                  version.application_id}
      end

      given = &%{"application" => "office", "digest" => &1, "environment" => &2}

      assert MapSet.new(rows, &{&1.environment_id, &1.details}) ==
               MapSet.new([
                 {production.id, given.(unknown, production.name)},
                 {production.id, given.(version.digest, production.name)},
                 {nil, given.(version.digest, "nowhere")},
                 {production.id, given.("sha256:abc", production.name)}
               ])
    end
  end

  describe "get_version/2" do
    test "finds a version of the application only", %{scope: scope} do
      version = submit_manifest!(scope.person)
      other = submit_manifest!(scope.person, other_application())
      office = Applications.get_application_by_name("office")

      assert Applications.get_version(office, version.id).id == version.id
      assert Applications.get_version(office, other.id) == nil
      assert Applications.get_version(office, "not-a-uuid") == nil
    end
  end

  describe "list_applications/1" do
    @describetag evidence: "D-31"

    test "lists every application for a holder at the whole platform, and refuses others", %{
      scope: scope
    } do
      submit_manifest!(scope.person)
      submit_manifest!(scope.person, other_application())

      assert {:ok, applications} = Applications.list_applications(scope)
      assert Enum.map(applications, & &1.name) == ["office", "payroll1"]

      assert {:error, :forbidden} =
               Applications.list_applications(Scope.for_person(person_fixture()))
    end
  end

  describe "ephemeral_applications/1" do
    @describetag evidence: "D-98"

    test "names every application for a deployer at the whole platform, else those they deploy, by name",
         %{scope: scope} do
      submit_manifest!(scope.person)
      payroll = submit_manifest!(scope.person, other_application())

      assert Enum.map(Applications.ephemeral_applications(scope), & &1.name) == [
               "office",
               "payroll1"
             ]

      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, payroll.application_id})

      assert [%Application{name: "payroll1"}] =
               Applications.ephemeral_applications(Scope.for_person(owner))
    end

    test "names none for someone who deploys nothing, and for no person", %{scope: scope} do
      submit_manifest!(scope.person)

      assert Applications.ephemeral_applications(Scope.for_person(person_fixture())) == []
      assert Applications.ephemeral_applications(nil) == []
    end
  end

  describe "diff/2" do
    test "against nothing in force, everything is added" do
      document = manifest_fixture()

      assert %{
               capabilities_added: ["office.open_month", "office.retrigger_verification"],
               roles_added: ["office.accountant"],
               capabilities_removed: [],
               roles_removed: [],
               roles_grown: [],
               roles_shrunk: []
             } = Applications.diff(nil, canonical(document))
    end

    test "names the roles that grew, with what they gained, and the ones that shrank" do
      before =
        manifest_fixture()
        |> put_in(["roles", Access.at(0), "capabilities"], ["office.open_month"])
        |> Map.update!("roles", fn roles ->
          roles ++
            [
              %{
                "name" => "office.verifier",
                "label" => "Weryfikator",
                "capabilities" => ["office.open_month", "office.retrigger_verification"]
              }
            ]
        end)

      after_ =
        manifest_fixture()
        |> Map.update!("roles", fn roles ->
          roles ++
            [
              %{
                "name" => "office.verifier",
                "label" => "Weryfikator",
                "capabilities" => ["office.retrigger_verification"]
              }
            ]
        end)

      assert %{
               roles_grown: [{"office.accountant", ["office.retrigger_verification"]}],
               roles_shrunk: [{"office.verifier", ["office.open_month"]}],
               roles_added: [],
               roles_removed: [],
               capabilities_added: [],
               capabilities_removed: []
             } = Applications.diff(canonical(before), canonical(after_))
    end

    @tag evidence: "D-112"
    test "names the grant rules that widened, a new role's included, and the ones that narrowed" do
      verifier = %{
        "name" => "office.verifier",
        "label" => "Weryfikator",
        "capabilities" => ["office.open_month"]
      }

      opener = %{
        "name" => "office.opener",
        "label" => "Otwierająca",
        "capabilities" => ["office.open_month"],
        "may_grant" => ["office.verifier"]
      }

      before =
        manifest_fixture()
        |> put_in(["roles", Access.at(0), "may_grant"], ["office.verifier"])
        |> Map.update!("roles", &(&1 ++ [verifier]))

      after_ =
        manifest_fixture()
        |> put_in(["roles", Access.at(0), "may_grant"], [])
        |> Map.update!(
          "roles",
          &(&1 ++ [Map.put(verifier, "may_grant", ["office.accountant"]), opener])
        )

      assert %{
               grants_widened: [
                 {"office.opener", ["office.verifier"]},
                 {"office.verifier", ["office.accountant"]}
               ],
               grants_narrowed: [{"office.accountant", ["office.verifier"]}],
               roles_grown: [],
               roles_shrunk: []
             } = Applications.diff(canonical(as_v5(before)), canonical(as_v5(after_)))
    end

    test "names capabilities and roles that were removed" do
      smaller =
        manifest_fixture()
        |> Map.update!("capabilities", &Enum.take(&1, 1))
        |> put_in(["roles", Access.at(0)], %{
          "name" => "office.opener",
          "label" => "Otwierająca",
          "capabilities" => ["office.open_month"]
        })

      assert %{
               capabilities_removed: ["office.retrigger_verification"],
               roles_removed: ["office.accountant"],
               roles_added: ["office.opener"]
             } = Applications.diff(canonical(manifest_fixture()), canonical(smaller))
    end
  end

  # #177: what the console shows of a capability, for the person who binds a role that holds it.
  describe "capabilities/1, described_roles/1 and described_diff/2" do
    test "a v1's capabilities are described by their labels, as commands" do
      assert %{
               "office.retrigger_verification" => %{
                 name: "office.retrigger_verification",
                 label: "Ponowienie weryfikacji rejestrowej",
                 kind: :command
               }
             } = Applications.capabilities(canonical(manifest_fixture()))
    end

    test "a v2's queries and recordings are described as such (D-73)" do
      authority = %{
        "capabilities" => [
          %{"name" => "ledger.entries", "query" => "entries", "label" => "List the entries"},
          %{"name" => "ledger.audited", "record" => "audited", "label" => "An entry audited"},
          %{"name" => "ledger.flag", "command" => "flag", "label" => "Flag an entry"}
        ],
        "roles" => []
      }

      assert %{
               "ledger.entries" => %{kind: :query, label: "List the entries"},
               "ledger.audited" => %{kind: :record, label: "An entry audited"},
               "ledger.flag" => %{kind: :command}
             } = Applications.capabilities(authority)
    end

    test "a review describes what the diff names, as the later version says it, and no more" do
      relabelled =
        put_in(manifest_fixture(), ["capabilities", Access.at(0), "label"], "Otwarcie")

      smaller =
        relabelled
        |> update_in(["capabilities"], &Enum.take(&1, 1))
        |> put_in(["roles", Access.at(0), "capabilities"], ["office.open_month"])
        |> put_in(["roles", Access.at(0), "label"], "Księgowa miesiąca")

      from = canonical(manifest_fixture())
      to = canonical(smaller)
      described = Applications.described_diff(from, to)

      # The removed capability is described as the version in force says it; the one kept,
      # whose name the diff does not name, is not described there but said to be relabelled.
      assert Map.keys(described.capabilities) == ["office.retrigger_verification"]

      assert described.capabilities["office.retrigger_verification"].label ==
               "Ponowienie weryfikacji rejestrowej"

      assert [
               %{
                 name: "office.open_month",
                 from: %{label: "Otwarcie miesiąca księgowego", kind: :command},
                 to: %{label: "Otwarcie", kind: :command}
               },
               %{
                 name: "office.accountant",
                 from: %{label: "Księgowa"},
                 to: %{label: "Księgowa miesiąca"}
               }
             ] = described.redescribed

      assert described.roles_added == []
      assert described.grants_changed == []
    end

    test "a review describes each role added, and against nothing in force no relabelling" do
      to = canonical(manifest_fixture())
      described = Applications.described_diff(nil, to)

      assert [%{name: "office.accountant", capabilities: [_, _]}] = described.roles_added
      assert described.redescribed == []
      assert map_size(described.capabilities) == 2
    end

    test "a capability whose kind changes under the same name is said to (D-73)" do
      from = %{
        "capabilities" => [
          %{"name" => "ledger.entries", "query" => "entries", "label" => "Entries"}
        ],
        "roles" => []
      }

      to = %{
        "capabilities" => [
          %{"name" => "ledger.entries", "command" => "entries", "label" => "Entries"}
        ],
        "roles" => []
      }

      described = Applications.described_diff(from, to)
      assert [%{from: %{kind: :query}, to: %{kind: :command}}] = described.redescribed
      assert described.grants_changed == described.redescribed
    end

    # #185: who may use a capability, changed under the same name, is said too.
    test "a capability whose principals change under the same name is said to" do
      capability = %{"name" => "ledger.flag", "command" => "flag", "label" => "Flag"}
      from = %{"capabilities" => [Map.put(capability, "principals", ["human"])], "roles" => []}

      to = %{
        "capabilities" => [Map.put(capability, "principals", ["human", "agent"])],
        "roles" => []
      }

      described = Applications.described_diff(from, to)

      assert [%{from: %{principals: ["human"]}, to: %{principals: ["agent", "human"]}}] =
               described.redescribed

      assert described.grants_changed == described.redescribed
    end

    # #722: a rule unchanged gives more when the role it names grows or gains a rule of its own.
    test "a role others may grant that grows, or whose rule widens, names who may grant it" do
      capabilities =
        for name <- ~w(ledger.post ledger.read ledger.close_month),
            do: %{"name" => name, "command" => name, "label" => name}

      role = fn name, held, rule ->
        %{"name" => name, "capabilities" => held, "may_grant" => rule}
      end

      from = %{
        "capabilities" => capabilities,
        "roles" => [
          role.("ledger.clerk", ["ledger.post"], ["ledger.auditor"]),
          role.("ledger.manager", ["ledger.post"], ["ledger.auditor", "ledger.reader"]),
          role.("ledger.auditor", ["ledger.read"], []),
          # Names the auditor before only.
          role.("ledger.reader", ["ledger.read"], ["ledger.auditor"]),
          role.("ledger.owner", ["ledger.read"], [])
        ]
      }

      to = %{
        "capabilities" => capabilities,
        "roles" => [
          role.("ledger.clerk", ["ledger.post"], ["ledger.auditor"]),
          role.("ledger.manager", ["ledger.post"], ["ledger.auditor", "ledger.reader"]),
          role.("ledger.auditor", ["ledger.read", "ledger.close_month"], ["ledger.reader"]),
          role.("ledger.reader", ["ledger.read"], []),
          # Grows and gains a rule, naming the auditor after only, but no rule names it:
          # grants_widened says the rule.
          role.("ledger.owner", ["ledger.read", "ledger.close_month"], [
            "ledger.reader",
            "ledger.auditor"
          ])
        ]
      }

      described = Applications.described_diff(from, to)

      assert described.grantable_grown == [
               %{
                 role: "ledger.auditor",
                 granted_by: ["ledger.clerk", "ledger.manager"],
                 gains: ["ledger.close_month"],
                 may_grant: ["ledger.reader"]
               }
             ]

      assert Applications.diff(from, to).grants_widened == [
               {"ledger.auditor", ["ledger.reader"]},
               {"ledger.owner", ["ledger.auditor", "ledger.reader"]}
             ]

      # Nothing in force: nothing was granted before.
      assert Applications.described_diff(nil, to).grantable_grown == []
    end

    test "a version's roles carry their labels and their capabilities described" do
      administrator = Ehos.AccountsFixtures.person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)

      assert [
               %{
                 name: "office.accountant",
                 label: _label,
                 capabilities: [%{name: "office.open_month", kind: :command} | _]
               }
             ] = Applications.described_roles(version)
    end
  end

  # #183: what the bindings page reads, for every scope a binder may bind in, in one query.
  describe "described_roles_in_force/1" do
    test "describes the roles in force for each pair, and leaves out a pair with none" do
      administrator = Ehos.AccountsFixtures.person_fixture()
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)
      version = submit_manifest!(administrator)
      staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
      production = environment_fixture(%{name: "prod-#{System.unique_integer([:positive])}"})
      empty = environment_fixture(%{name: "empty-#{System.unique_integer([:positive])}"})
      {:ok, _} = put_in_force(admin, version, staging)
      {:ok, _} = put_in_force(admin, version, production)

      app = version.application_id
      pairs = [{app, staging.id}, {app, production.id}, {app, empty.id}]
      in_force = Applications.described_roles_in_force(pairs)

      assert Map.keys(in_force) |> Enum.sort() ==
               Enum.sort([{app, staging.id}, {app, production.id}])

      assert [%{name: "office.accountant", capabilities: [_, _]}] = in_force[{app, staging.id}]
      assert in_force[{app, staging.id}] == in_force[{app, production.id}]
      assert Applications.described_roles_in_force([]) == %{}
    end

    test "reads every pair in two queries, whatever their number" do
      administrator = Ehos.AccountsFixtures.person_fixture()
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)
      version = submit_manifest!(administrator)

      pairs =
        for _ <- 1..4 do
          environment = environment_fixture(%{name: "e-#{System.unique_integer([:positive])}"})
          {:ok, _} = put_in_force(admin, version, environment)
          {version.application_id, environment.id}
        end

      ref = make_ref()
      handler = "count-#{inspect(ref)}"

      :ok =
        :telemetry.attach(
          handler,
          [:ehos, :repo, :query],
          &__MODULE__.count_query/4,
          {self(), ref}
        )

      try do
        assert map_size(Applications.described_roles_in_force(pairs)) == 4
      after
        :telemetry.detach(handler)
      end

      assert_received {^ref, "versions_in_force"}
      assert_received {^ref, "manifest_versions"}
      refute_received {^ref, _source}
    end
  end

  # #329: what a binding grants, for every pair the bindings listed are in.
  describe "roles_in_force/1" do
    test "gives each pair asked for its own version's roles, and no pair it was not asked for" do
      administrator = Ehos.AccountsFixtures.person_fixture()
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)
      office = submit_manifest!(administrator)
      other = submit_manifest!(administrator, rename_manifest(manifest_fixture(), "ledgerx"))
      [one, two, empty] = for _ <- 1..3, do: environment_fixture()

      for {version, environment} <- [{office, one}, {office, two}, {other, two}],
          do: {:ok, _} = put_in_force(admin, version, environment)

      a = office.application_id
      b = other.application_id

      # {a, two} is in force too, and was not asked for.
      in_force = Applications.roles_in_force([{a, one.id}, {b, two.id}, {a, empty.id}])

      assert in_force == %{
               {a, one.id} => Applications.roles_in_force(a, one.id),
               {b, two.id} => Applications.roles_in_force(b, two.id)
             }

      assert [_ | _] = names = Map.keys(in_force[{b, two.id}])
      assert Enum.all?(names, &String.starts_with?(&1, "ledgerx."))
      assert Applications.roles_in_force([]) == %{}
    end
  end

  @doc false
  # Handlers run in the process that queried: another test's queries are not counted.
  def count_query(_event, _measurements, metadata, {test, ref}) do
    if self() == test, do: send(test, {ref, metadata.source})
  end

  defp canonical(document) do
    {:ok, parsed} = document |> Jason.encode!() |> Manifest.parse()
    Jason.decode!(parsed.canonical)
  end

  defp other_application, do: rename_manifest(manifest_fixture(), "payroll1")
end
