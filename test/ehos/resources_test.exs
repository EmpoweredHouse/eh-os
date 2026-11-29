defmodule Ehos.ResourcesTest do
  # D-54 and D-57: the register of resources, their class, and the bindings that choose one per
  # environment and per application there, each a decision recorded allowed or refused.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Environments.{TemplateBinding, Templates}
  alias Ehos.Resources
  alias Ehos.Resources.{Binding, Resource}

  @moduletag evidence: "D-54"

  doctest Ehos.Resources

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{operator: Scope.for_person(operator), someone: Scope.for_person(person_fixture())}
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp application(name \\ "ledger"), do: Repo.insert!(%Application{name: name})

  describe "the chart's list" do
    test "is read with every entry's name, kind, provider, version and sessions' connections" do
      json =
        ~s([{"name":"shared","kind":"postgres","provider":"cloudnativepg","version":18,"sessionConnections":150},) <>
          ~s({"name":"trial","kind":"postgres","provider":"cloudnativepg","version":18}])

      assert Resources.settings(json) ==
               {:ok,
                [
                  %{
                    name: "shared",
                    kind: "postgres",
                    provider: "cloudnativepg",
                    version: 18,
                    host: nil,
                    port: nil,
                    database: nil,
                    session_connections: 150,
                    gone: false
                  },
                  %{
                    name: "trial",
                    kind: "postgres",
                    provider: "cloudnativepg",
                    version: 18,
                    host: nil,
                    port: nil,
                    database: nil,
                    session_connections: 10,
                    gone: false
                  }
                ]}
    end

    # D-170: a database outside the installation, with where it is, which holds no secret.
    test "is read with a database outside the installation and where it is" do
      json =
        ~s([{"name":"billing","kind":"postgres","provider":"external","version":17,) <>
          ~s("host":"billing-db.example.com","port":5432,"database":"apps","sessionConnections":0}])

      assert Resources.settings(json) ==
               {:ok,
                [
                  %{
                    name: "billing",
                    kind: "postgres",
                    provider: "external",
                    version: 17,
                    host: "billing-db.example.com",
                    port: 5432,
                    database: "apps",
                    session_connections: 0,
                    gone: false
                  }
                ]}
    end

    # D-192: the administrator marks a database outside the installation gone for good.
    test "is read with a database outside the installation marked gone" do
      json =
        ~s([{"name":"billing","kind":"postgres","provider":"external","version":17,) <>
          ~s("host":"billing-db.example.com","port":5432,"database":"apps","gone":true}])

      assert {:ok, [%{name: "billing", gone: true}]} = Resources.settings(json)
    end

    # #1774: Cloud SQL's certificate names the instance with a trailing dot, and TLS matches only
    # that, so the name is kept as given.
    test "keeps a host's trailing dot, and refuses two" do
      entry = fn host ->
        Jason.encode!([
          %{
            "name" => "billing",
            "kind" => "postgres",
            "provider" => "external",
            "version" => 18,
            "host" => host,
            "port" => 5432,
            "database" => "apps"
          }
        ])
      end

      assert Resources.settings(entry.("a1bb33a926af.us-east1.sql.goog.")) ==
               {:ok,
                [
                  %{
                    name: "billing",
                    kind: "postgres",
                    provider: "external",
                    version: 18,
                    host: "a1bb33a926af.us-east1.sql.goog.",
                    port: 5432,
                    database: "apps",
                    session_connections: 10,
                    gone: false
                  }
                ]}

      assert {:error, message} = Resources.settings(entry.("billing-db.example.com.."))
      assert message =~ "not a lowercase DNS name"
    end

    test "is refused, naming the entry, when where a database is is wrong or not its own" do
      external = %{
        "name" => "billing",
        "kind" => "postgres",
        "provider" => "external",
        "version" => 17,
        "host" => "billing-db.example.com",
        "port" => 5432,
        "database" => "apps"
      }

      instance = %{
        "name" => "shared",
        "kind" => "postgres",
        "provider" => "cloudnativepg",
        "version" => 18
      }

      for {entry, why} <- [
            {Map.delete(external, "host"), "lacks a host, a port from 1 to 65535 or a database"},
            {Map.delete(external, "database"), "lacks a host"},
            {Map.put(external, "port", 70_000), "lacks a host"},
            {Map.put(external, "host", "10.20.0.5"), "host that is not a lowercase DNS name"},
            {Map.put(external, "host", "Billing.example.com"), "not a lowercase DNS name"},
            {Map.put(external, "database", "Apps"), "not a lowercase PostgreSQL name"},
            {Map.put(instance, "host", "db.example.com"), "names a host, a port or a database"},
            {Map.put(instance, "port", 5432), "names a host, a port or a database"},
            {Map.put(external, "gone", "yes"), "gone that is not true or false"},
            {Map.put(instance, "gone", true), "says gone, which only a database outside has"}
          ] do
        assert {:error, message} = Resources.settings(Jason.encode!([entry]))
        assert message =~ "entry 0"
        assert message =~ why
      end
    end

    test "is refused, naming the entry, when an entry is wrong" do
      entry = %{"name" => "shared", "kind" => "postgres", "provider" => "cloudnativepg"}

      for {entries, why} <- [
            {[Map.put(entry, "version", 18), Map.put(entry, "version", 18)], "repeats the name"},
            {[entry], "lacks a name"},
            {[Map.merge(entry, %{"version" => 18, "name" => "Shared"})], "not a DNS label"},
            {[Map.merge(entry, %{"version" => 18, "kind" => "redis"})], "kinds and providers"},
            {[Map.put(entry, "version", "18")], "not a PostgreSQL major version"},
            {[Map.merge(entry, %{"version" => 18, "sessionConnections" => -1})],
             "sessionConnections"}
          ] do
        assert {:error, message} = Resources.settings(Jason.encode!(entries))
        assert message =~ "entry #{length(entries) - 1}"
        assert message =~ why
      end

      assert Resources.settings("{}") == {:error, "the data resources are not a JSON list"}
    end

    test "are configured from EHOS_DATA_RESOURCES, nothing when it is unset, and refused otherwise" do
      json = ~s([{"name":"data","kind":"postgres","provider":"cloudnativepg","version":16}])
      assert Resources.from_env!(%{}) == []
      assert [entries: [%{name: "data"}]] = Resources.from_env!(%{"EHOS_DATA_RESOURCES" => json})

      assert_raise ArgumentError,
                   "EHOS_DATA_RESOURCES: the data resources are not a JSON list",
                   fn ->
                     Resources.from_env!(%{"EHOS_DATA_RESOURCES" => "{}"})
                   end
    end
  end

  describe "registering the chart's resources" do
    @entry %{
      name: "shared",
      kind: "postgres",
      provider: "cloudnativepg",
      version: 18,
      host: nil,
      port: nil,
      database: nil,
      session_connections: 10
    }

    test "inserts a new one with no class, and records it as the installation's" do
      assert Resources.register([@entry]) == {:ok, [{"shared", :registered}]}

      assert %Resource{version: 18, serves: nil} = Resources.get_resource_by_name("shared")

      assert [%Event{via: :release, actor_id: nil, outcome: :allowed} = event] =
               events("resource.register")

      assert event.details["name"] == "shared"
    end

    # D-196: where the register says a resource is, as a deployment's spec carries it.
    test "says where each registered resource is, and nothing of one it does not hold" do
      outside = %{
        @entry
        | name: "billing",
          provider: "external",
          host: "billing-db.example.com",
          port: 5432,
          database: "apps"
      }

      assert {:ok, _registered} = Resources.register([@entry, outside])

      assert Resources.location("shared") == %{"provider" => "cloudnativepg"}

      assert Resources.location("billing") == %{
               "provider" => "external",
               "host" => "billing-db.example.com",
               "port" => 5432,
               "database" => "apps"
             }

      assert Resources.location("unknown") == nil
      assert Resources.located(%{"resource" => "unknown"}) == %{"resource" => "unknown"}
    end

    # D-192: the mark is registered, so nothing new is bound there.
    test "registers a database outside marked gone, and records the mark" do
      entry = %{
        @entry
        | name: "billing",
          provider: "external",
          host: "billing-db.example.com",
          port: 5432,
          database: "apps"
      }

      assert Resources.register([entry]) == {:ok, [{"billing", :registered}]}
      refute Resources.get_resource_by_name("billing").gone

      assert Resources.register([Map.put(entry, :gone, true)]) ==
               {:ok, [{"billing", :changed}]}

      assert Resources.get_resource_by_name("billing").gone
      assert [registered, marked] = events("resource.register")
      refute Map.has_key?(registered.details, "gone")
      assert marked.details["gone"] == true
      refute Map.has_key?(marked.details["previous"], "gone")
    end

    test "records nothing for one unchanged, and records a changed version with the previous" do
      Resources.register([@entry])

      assert Resources.register([@entry]) == {:ok, [{"shared", :unchanged}]}
      assert Resources.register([%{@entry | version: 19}]) == {:ok, [{"shared", :changed}]}

      assert [_registered, changed] = events("resource.register")
      assert changed.details["version"] == 19
      assert changed.details["previous"]["version"] == 18
    end

    test "records a changed share of connections for people's data sessions" do
      Resources.register([@entry])

      assert Resources.register([%{@entry | session_connections: 150}]) ==
               {:ok, [{"shared", :changed}]}

      assert %Resource{session_connections: 150} = Resources.get_resource_by_name("shared")

      assert [_registered, changed] = events("resource.register")
      assert changed.details["session_connections"] == 150
      assert changed.details["previous"]["session_connections"] == 10
    end

    # D-170: a database outside the installation, with where it is.
    test "inserts a database outside the installation with its host, port and database" do
      entry = external_entry()

      assert Resources.register([entry]) == {:ok, [{entry.name, :registered}]}

      assert %Resource{
               provider: "external",
               host: "billing-db.example.com",
               port: 5432,
               database: "apps"
             } = Resources.get_resource_by_name(entry.name)

      assert [%Event{outcome: :allowed} = event] = events("resource.register")

      assert Map.take(event.details, ["host", "port", "database"]) ==
               %{"host" => "billing-db.example.com", "port" => 5432, "database" => "apps"}
    end

    test "moves a database outside the installation that no resource binding names" do
      entry = external_entry()
      Resources.register([entry])

      assert Resources.register([%{entry | host: "billing-db2.example.com", port: 6432}]) ==
               {:ok, [{entry.name, :changed}]}

      assert [_registered, changed] = events("resource.register")
      assert changed.details["host"] == "billing-db2.example.com"
      assert changed.details["previous"]["host"] == "billing-db.example.com"
      assert changed.details["previous"]["port"] == 5432
    end

    # #1774: the trailing dot that Cloud SQL's certificate asks for names the same server.
    test "takes a bound database's host with its trailing dot as no move, and keeps the dot" do
      entry = external_entry()
      Resources.register([entry])
      bound(entry.name)

      assert Resources.register([%{entry | host: entry.host <> "."}]) ==
               {:ok, [{entry.name, :changed}]}

      assert %Resource{host: "billing-db.example.com."} =
               Resources.get_resource_by_name(entry.name)

      assert Resources.register([entry]) == {:ok, [{entry.name, :changed}]}

      assert %Resource{host: "billing-db.example.com"} =
               Resources.get_resource_by_name(entry.name)
    end

    # D-170: a workload bound there would reach a database where its schema is not. The release
    # task refuses it as the last check, and registers nothing of the list.
    test "refuses a list that moves a database a resource binding names, and registers none of it" do
      entry = external_entry()
      other = %{external_entry() | host: "other-db.example.com"}
      Resources.register([entry])
      bound(entry.name)

      for moved <- [
            %{entry | host: "billing-db2.example.com"},
            %{entry | port: 6432},
            %{entry | database: "billing"},
            %{entry | provider: "cloudnativepg", host: nil, port: nil, database: nil}
          ] do
        assert Resources.register([other, moved]) == {:error, {:moved, [entry.name]}}
      end

      refute Resources.get_resource_by_name(other.name)

      assert %Resource{host: "billing-db.example.com", port: 5432, database: "apps"} =
               Resources.get_resource_by_name(entry.name)

      refused = Enum.filter(events("resource.register"), &(&1.outcome == :refused))
      assert length(refused) == 4
      assert hd(refused).reason == "moved"
      assert hd(refused).details == %{"resources" => [entry.name], "count" => 1}
    end

    test "refuses an instance that becomes a database outside while a resource binding names it" do
      name = "db-#{System.unique_integer([:positive])}"
      instance = %{@entry | name: name}
      Resources.register([instance])
      bound(name)

      moved = %{
        instance
        | provider: "external",
          host: "billing-db.example.com",
          port: 5432,
          database: "apps"
      }

      assert Resources.register([moved]) == {:error, {:moved, [name]}}
    end

    # config/dev.exs lists its instances with no location.
    test "reads an entry with no location as an instance's, bound or not" do
      name = "db-#{System.unique_integer([:positive])}"

      instance = %{
        name: name,
        kind: "postgres",
        provider: "cloudnativepg",
        version: 18,
        session_connections: 10
      }

      Resources.register([instance])
      bound(name)

      assert Resources.register([instance]) == {:ok, [{name, :unchanged}]}
    end

    test "registers a new version of a database a resource binding names" do
      entry = external_entry()
      Resources.register([entry])
      bound(entry.name)

      assert Resources.register([%{entry | version: 18}]) == {:ok, [{entry.name, :changed}]}
      assert %Resource{version: 18} = Resources.get_resource_by_name(entry.name)
    end

    test "keeps a resource the chart no longer lists, marked not listed and recorded" do
      Resources.register([@entry])
      assert Resources.register([]) == {:ok, [{"shared", :unlisted}]}
      assert %Resource{listed: false} = Resources.get_resource_by_name("shared")

      assert [_registered, unlisted] = events("resource.register")
      assert unlisted.details["name"] == "shared"
      assert unlisted.details["listed"] == false

      # Marked once: the next list that leaves it out changes nothing.
      assert Resources.register([]) == {:ok, []}
    end

    test "lists a resource again when the chart names it again" do
      Resources.register([@entry])
      Resources.register([])

      assert Resources.register([@entry]) == {:ok, [{"shared", :changed}]}
      assert %Resource{listed: true} = Resources.get_resource_by_name("shared")

      assert [_registered, _unlisted, relisted] = events("resource.register")
      assert relisted.details["listed"] == true
      assert relisted.details["previous"]["listed"] == false
    end
  end

  defp external_entry do
    %{
      name: "ext-#{System.unique_integer([:positive])}",
      kind: "postgres",
      provider: "external",
      version: 17,
      host: "billing-db.example.com",
      port: 5432,
      database: "apps",
      session_connections: 0
    }
  end

  # A resource binding that names the resource `name`: an environment's default.
  defp bound(name) do
    default_binding_fixture(
      environment_fixture(%{type: "production"}),
      Resources.get_resource_by_name(name)
    )
  end

  describe "setting a resource's class" do
    @tag evidence: "D-57"
    test "is set once, and recorded; setting it again is refused and recorded", c do
      resource = resource_fixture(serves: nil)

      assert {:ok, %Resource{serves: :non_production, serves_set_at: %DateTime{}}} =
               Resources.classify(c.operator, resource, "non_production")

      assert Resources.classify(c.operator, resource, "production") == {:error, :already_set}
      assert Repo.get!(Resource, resource.id).serves == :non_production

      assert [%{outcome: :allowed}, %{outcome: :refused, reason: "already_set"}] =
               events("resource.classify")
    end

    test "is refused, and recorded, without ehos.resource.manage, or for a class that is none",
         c do
      resource = resource_fixture(serves: nil)

      assert Resources.classify(c.someone, resource, "production") == {:error, :forbidden}
      assert Resources.classify(c.operator, resource, "staging") == {:error, :invalid}
      assert Repo.get!(Resource, resource.id).serves == nil

      assert [%{reason: "forbidden"}, %{reason: "invalid"} = invalid] =
               events("resource.classify")

      assert invalid.details["serves"] == "staging"
    end
  end

  describe "an environment's default" do
    test "chosen with a production environment, is bound once it exists", c do
      production = environment_fixture(%{type: "production"})
      resource = resource_fixture()

      assert {:ok, %Binding{application_id: nil}, ^resource} =
               Resources.bind_chosen_default(c.operator, production, resource.id)
    end

    test "chosen by an id that names no resource, binds nothing", c do
      production = environment_fixture(%{type: "production"})

      assert Resources.bind_chosen_default(c.operator, production, Ecto.UUID.generate()) == :none
      assert Resources.bind_chosen_default(c.operator, production, "not-an-id") == :none
      assert events("resource.bind") == []
    end

    # D-192: a binding there would hold every upgrade until the environment goes.
    test "is refused, recorded, to a database the chart marks gone", c do
      production = environment_fixture(%{type: "production"})
      resource = resource_fixture(provider: "external", gone: true)

      assert Resources.bind_default(c.operator, production, resource) == {:error, :gone}
      assert [%{outcome: :refused, reason: "gone"}] = events("resource.bind")
      refute resource.id in Enum.map(Resources.bindable(production), & &1.id)

      assert Resources.bind_application(c.operator, production, application(), resource) ==
               {:error, :gone}
    end

    test "is refused, recorded, to a resource the chart no longer lists", c do
      production = environment_fixture(%{type: "production"})
      resource = resource_fixture(listed: false)

      assert Resources.bind_default(c.operator, production, resource) == {:error, :not_listed}
      assert [%{outcome: :refused, reason: "not_listed"}] = events("resource.bind")
      refute resource.id in Enum.map(Resources.bindable(production), & &1.id)
    end

    test "chosen with an ephemeral environment, binds nothing", c do
      ephemeral = %Ehos.Environments.Environment{type: :ephemeral}

      assert Resources.bind_chosen_default(c.operator, ephemeral, resource_fixture().id) == :none
    end

    test "chosen, is refused as binding a default refuses it", c do
      production = environment_fixture(%{type: "production"})
      resource = resource_fixture(serves: :non_production)

      assert Resources.bind_chosen_default(c.operator, production, resource.id) ==
               {:error, :across_the_line}
    end

    test "is bound, recorded, and replaced by another of the same class", c do
      production = environment_fixture(%{type: "production"})
      first = resource_fixture()
      second = resource_fixture()

      assert {:ok, %Binding{application_id: nil, schema: nil}} =
               Resources.bind_default(c.operator, production, first)

      assert {:ok, _binding} = Resources.bind_default(c.operator, production, second)

      assert [%Binding{resource: %{name: name}}] = Resources.bindings(production)
      assert name == second.name

      assert [%{outcome: :allowed}, %{outcome: :allowed} = moved] = events("resource.bind")
      assert moved.details["previous"] == first.name
      assert moved.details["environment_id"] == production.id
    end

    test "that a deployment has used does not move", c do
      production = environment_fixture(%{type: "production"})
      first = resource_fixture()
      binding = default_binding_fixture(production, first)
      Repo.update!(Ecto.Changeset.change(binding, used_at: DateTime.utc_now(:second)))

      assert Resources.bind_default(c.operator, production, resource_fixture()) == {:error, :used}
      assert Repo.get!(Binding, binding.id).resource_id == first.id
      assert [%{outcome: :refused, reason: "used"}] = events("resource.bind")
    end

    test "bound again to the same resource is not recorded as a move", c do
      production = environment_fixture(%{type: "production"})
      resource = resource_fixture()

      {:ok, _binding} = Resources.bind_default(c.operator, production, resource)
      {:ok, _binding} = Resources.bind_default(c.operator, production, resource)

      assert [first, again] = events("resource.bind")
      refute Map.has_key?(first.details, "previous")
      refute Map.has_key?(again.details, "previous")
    end

    @tag evidence: "D-57"
    test "across the line between production and the rest is refused, and recorded", c do
      production = environment_fixture(%{type: "production"})
      ephemeral = environment_fixture(%{type: "ephemeral"})

      assert Resources.bind_default(
               c.operator,
               production,
               resource_fixture(serves: :non_production)
             ) == {:error, :across_the_line}

      assert Resources.bind_default(
               c.operator,
               ephemeral,
               resource_fixture(serves: :production)
             ) == {:error, :across_the_line}

      assert Resources.bind_default(c.operator, ephemeral, resource_fixture(serves: nil)) ==
               {:error, :not_classified}

      assert Resources.bindings(production) == []
      assert Resources.bindings(ephemeral) == []

      assert [
               %{outcome: :refused, reason: "across_the_line"},
               %{outcome: :refused, reason: "across_the_line"},
               %{outcome: :refused, reason: "not_classified"}
             ] = events("resource.bind")
    end

    test "is refused, and recorded, without ehos.resource.manage, and in a removed environment",
         c do
      production = environment_fixture(%{type: "production"})
      resource = resource_fixture()

      assert Resources.bind_default(c.someone, production, resource) == {:error, :forbidden}

      Repo.update!(Ecto.Changeset.change(production, removed_at: DateTime.utc_now(:second)))
      assert Resources.bind_default(c.operator, production, resource) == {:error, :not_found}

      assert [%{reason: "forbidden"}, %{reason: "not_found"}] = events("resource.bind")
    end
  end

  describe "an application's own binding" do
    test "is made for the application named", c do
      production = environment_fixture(%{type: "production", name: "production-eu"})
      application()

      assert {:ok, %Binding{schema: "ehos_ledger_production_eu"}} =
               Resources.bind_application_named(
                 c.operator,
                 production,
                 "ledger",
                 resource_fixture()
               )
    end

    test "is refused, recorded, to a resource the chart no longer lists", c do
      production = environment_fixture(%{type: "production"})
      application = application()

      assert Resources.bind_application(
               c.operator,
               production,
               application,
               resource_fixture(listed: false)
             ) == {:error, :not_listed}

      assert [%{outcome: :refused, reason: "not_listed"}] = events("resource.bind")
    end

    test "is refused for a name no application has, with nothing recorded", c do
      production = environment_fixture(%{type: "production", name: "production-eu"})

      assert Resources.bind_application_named(
               c.operator,
               production,
               "nobody",
               resource_fixture()
             ) ==
               {:error, :no_application}

      assert events("resource.bind") == []
    end

    test "overrides the default: its schema goes on that resource", c do
      production = environment_fixture(%{type: "production", name: "production-eu"})
      ledger = application()
      shared = resource_fixture()
      own = resource_fixture()
      default_binding_fixture(production, shared)

      assert {:ok, %Binding{schema: "ehos_ledger_production_eu"}} =
               Resources.bind_application(c.operator, production, ledger, own)

      assert {:ok, resource, "ehos_ledger_production_eu"} =
               Resources.resolve(production, "ledger", "postgres")

      assert resource.id == own.id

      assert [%{outcome: :allowed} = event] = events("resource.bind")
      assert event.application_id == ledger.id
      assert event.environment_id == production.id
      assert event.details["schema"] == "ehos_ledger_production_eu"
    end

    test "whose schema's name another binding has is refused, and recorded", c do
      production = environment_fixture(%{type: "production", name: "b-c"})
      other = environment_fixture(%{type: "production", name: "c"})
      resource = resource_fixture()

      # `a-b` in `c` and `a` in `b-c` would both be `a_b_c`.
      assert {:ok, _binding} =
               Resources.bind_application(c.operator, other, application("a-b"), resource)

      assert Resources.bind_application(c.operator, production, application("a"), resource) ==
               {:error, :schema_taken}

      assert [%{outcome: :allowed}, %{outcome: :refused, reason: "schema_taken"}] =
               events("resource.bind")
    end

    test "whose schema's name is longer than 57 characters is refused, and recorded", c do
      production = environment_fixture(%{type: "production", name: String.duplicate("p", 40)})
      application = application(String.duplicate("a", 12))

      assert Resources.bind_application(c.operator, production, application, resource_fixture()) ==
               {:error, :schema_too_long}

      assert [%{reason: "schema_too_long"} = event] = events("resource.bind")
      assert String.length(event.details["schema"]) == 58
    end

    # PostgreSQL reserves `pg_` for its own schemas and roles: under D-54, `pg` in `database`
    # was `pg_database`, with the owner role `pg_database_owner`, one of PostgreSQL's own. The
    # prefix (D-63) means no application's name can make one.
    test "never gets a name PostgreSQL reserves, since every schema starts with ehos_", c do
      production = environment_fixture(%{type: "production", name: "database"})

      assert {:ok, %Binding{schema: "ehos_pg_database"}} =
               Resources.bind_application(
                 c.operator,
                 production,
                 application("pg"),
                 resource_fixture()
               )

      assert [%{outcome: :allowed}] = events("resource.bind")
    end

    test "that a deployment has used does not move, and is not removed", c do
      production = environment_fixture(%{type: "production"})
      ledger = application()

      {:ok, binding} =
        Resources.bind_application(c.operator, production, ledger, resource_fixture())

      Repo.update!(Ecto.Changeset.change(binding, used_at: DateTime.utc_now(:second)))

      assert Resources.bind_application(c.operator, production, ledger, resource_fixture()) ==
               {:error, :used}

      assert Resources.unbind(c.operator, binding) == {:error, :used}
      assert Repo.get!(Binding, binding.id).resource_id == binding.resource_id

      assert [%{reason: "used"}] = events("resource.unbind")
    end

    test "that no deployment has used is removed, and recorded", c do
      production = environment_fixture(%{type: "production"})

      {:ok, binding} =
        Resources.bind_application(c.operator, production, application(), resource_fixture())

      assert {:ok, _removed} = Resources.unbind(c.operator, binding)
      assert Resources.bindings(production) == []
      assert [%{outcome: :allowed} = event] = events("resource.unbind")
      assert event.details["schema"] == binding.schema
    end
  end

  # #1682 (D-170): the data of a database outside, dropped on purpose by its administrator.
  describe "a binding's data dropped on purpose" do
    setup c do
      production = environment_fixture(%{type: "production"})

      outside = resource_fixture(provider: "external")
      {:ok, binding} = Resources.bind_application(c.operator, production, application(), outside)

      ready_at = ~U[2026-11-01 10:00:00Z]

      binding =
        Repo.update!(
          Ecto.Changeset.change(binding,
            used_at: DateTime.utc_now(:second),
            data_ready_at: ready_at
          )
        )

      %{binding: binding, production: production, ready_at: ready_at}
    end

    test "is forgotten, so the next deployment makes the schema again, and recorded", c do
      assert {:ok, %Binding{data_ready_at: nil}} = Resources.data_dropped(c.operator, c.binding)
      assert Repo.get!(Binding, c.binding.id).data_ready_at == nil

      # What the next deployment says: its data was not ready before.
      Resources.data_ready(c.binding.application_id, c.production.id, c.binding.schema)
      assert Repo.get!(Binding, c.binding.id).data_ready_at != nil

      assert [%{outcome: :allowed} = event] = events("resource.data_dropped")

      assert event.details["schema"] == c.binding.schema
      assert event.details["data_ready_at"] == "2026-11-01T10:00:00Z"
    end

    test "changes nothing for a binding whose data no deployment had ready", c do
      Repo.update!(Ecto.Changeset.change(c.binding, data_ready_at: nil))

      assert {:ok, %Binding{data_ready_at: nil}} = Resources.data_dropped(c.operator, c.binding)
      assert [%{outcome: :allowed} = event] = events("resource.data_dropped")
      refute Map.has_key?(event.details, "data_ready_at")
    end

    # A deployment decided before the reset would record the data ready again once active.
    test "is refused, and recorded, while a deployment of the application there is in progress",
         c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      application = Ehos.DomainsFixtures.deployed!(administrator, c.production)
      outside = resource_fixture(provider: "external")
      {:ok, binding} = Resources.bind_application(c.operator, c.production, application, outside)
      now = DateTime.utc_now(:second)
      binding = Repo.update!(Ecto.Changeset.change(binding, used_at: now, data_ready_at: now))

      {1, _} =
        Repo.update_all(
          from(d in "deployments", where: d.application_id == type(^application.id, :binary_id)),
          set: [state: "activating"]
        )

      assert Resources.data_dropped(c.operator, binding) == {:error, :deploying}
      assert Repo.get!(Binding, binding.id).data_ready_at == now
      assert [%{reason: "deploying"}] = events("resource.data_dropped")
    end

    test "is refused, and recorded, for a default or a binding to an instance", c do
      default = default_binding_fixture(c.production, resource_fixture(provider: "external"))

      {:ok, instance} =
        Resources.bind_application(
          c.operator,
          c.production,
          application("other"),
          resource_fixture()
        )

      assert Resources.data_dropped(c.operator, default) == {:error, :not_outside}
      assert Resources.data_dropped(c.operator, instance) == {:error, :not_outside}

      assert [%{reason: "not_outside"}, %{reason: "not_outside"}] =
               events("resource.data_dropped")
    end

    test "is refused, and recorded, to someone who does not manage resources", c do
      assert Resources.data_dropped(c.someone, c.binding) == {:error, :forbidden}
      assert Repo.get!(Binding, c.binding.id).data_ready_at == c.ready_at
      assert [%{reason: "forbidden"}] = events("resource.data_dropped")
    end
  end

  # D-63: an application's first binding is checked against every environment there is.
  describe "an application's first binding" do
    setup do
      # `ehos_`, 22 characters and `_` leave 30 for the environment, one less than `long`'s 31.
      %{
        home: environment_fixture(%{type: "production", name: "p"}),
        long: environment_fixture(%{type: "production", name: String.duplicate("e", 31)}),
        name: String.duplicate("a", 22)
      }
    end

    test "is refused, and recorded, when its schema would be too long in another environment",
         c do
      assert Resources.bind_application(
               c.operator,
               c.home,
               application(c.name),
               resource_fixture()
             ) == {:error, :schema_too_long_elsewhere}

      assert [%{reason: "schema_too_long_elsewhere"} = event] = events("resource.bind")

      assert event.details ==
               Map.merge(event.details, %{"environments" => [c.long.name], "count" => 1})
    end

    test "named, is refused with the environments where its schema would be too long", c do
      application(c.name)

      assert Resources.bind_application_named(c.operator, c.home, c.name, resource_fixture()) ==
               {:error, {:schema_too_long_elsewhere, [c.long.name]}}
    end

    test "is refused when a deployment would resolve it", c do
      default_binding_fixture(c.home, resource_fixture())

      assert Resources.resolve(c.home, c.name, "postgres") ==
               {:error, {:schema_too_long_elsewhere, [c.long.name]}}
    end

    test "is not checked against other environments once the application has one", c do
      Repo.delete!(c.long)
      application = application(c.name)
      resource = resource_fixture()
      {:ok, _binding} = Resources.bind_application(c.operator, c.home, application, resource)

      # Made past the check that creating it through Ehos.EnvironmentLifecycle.create/2 would have run.
      environment_fixture(%{type: "production", name: String.duplicate("e", 31)})
      other = environment_fixture(%{type: "production", name: "q"})

      assert {:ok, %Binding{}} =
               Resources.bind_application(c.operator, other, application, resource)
    end
  end

  # D-63: 57 characters and `_owner` make 63, PostgreSQL's limit, which it keeps whole. Compared as
  # text, since a parameter compared with a `name` would be cut the same way.
  test "the owner role of the longest schema there may be is kept whole by PostgreSQL" do
    schema = Resources.schema_name("ledger", String.duplicate("e", 45))
    owner = schema <> "_owner"
    assert String.length(schema) == Resources.max_schema_length()
    assert byte_size(owner) == 63

    Repo.query!(~s|CREATE ROLE "#{owner}"|)

    assert %{rows: [[^owner]]} =
             Repo.query!("SELECT rolname::text FROM pg_roles WHERE rolname::text = $1", [owner])
  end

  describe "the longest name an environment may have" do
    test "is an environment's own limit while no application has a binding" do
      assert Resources.longest_environment_name() == 54
    end

    test "is what the longest name of an application with a binding leaves", c do
      application = application(String.duplicate("a", 30))

      {:ok, _} =
        Resources.bind_application(
          c.operator,
          environment_fixture(%{type: "production", name: "p"}),
          application,
          resource_fixture()
        )

      # 57 less `ehos_`, 30 and `_`.
      assert Resources.longest_environment_name() == 21
      assert Resources.too_long_in(String.duplicate("e", 21)) == []

      assert Resources.too_long_in(String.duplicate("e", 22)) == [
               "ehos_#{application.name}_#{String.duplicate("e", 22)}"
             ]
    end
  end

  describe "resolving a need" do
    test "takes the environment's default, with the schema derived as a deployment would" do
      production = environment_fixture(%{type: "production", name: "production"})
      resource = resource_fixture(version: 18)
      default_binding_fixture(production, resource)

      assert {:ok, %Resource{}, "ehos_ledger_production"} =
               Resources.resolve(production, "ledger", "postgres", ">= 16")
    end

    @tag evidence: "FM-28"
    test "is refused with no binding for the kind, or a version the resource does not run" do
      production = environment_fixture(%{type: "production"})
      assert Resources.resolve(production, "ledger", "postgres") == {:error, :unbound}

      default_binding_fixture(production, resource_fixture(version: 18))
      assert Resources.resolve(production, "ledger", "cache") == {:error, :unbound}

      assert {:error, {:version, _resource}} =
               Resources.resolve(production, "ledger", "postgres", ">= 99")

      assert {:error, {:version, _resource}} =
               Resources.resolve(production, "ledger", "postgres", "16")
    end

    test "makes no new schema on a resource the chart no longer lists, and keeps a used binding",
         c do
      production = environment_fixture(%{type: "production"})
      unlisted = resource_fixture(listed: false)
      default_binding_fixture(production, unlisted)

      assert Resources.resolve(production, "ledger", "postgres") ==
               {:error, {:not_listed, unlisted}}

      # A binding of its own, made while the resource was listed, makes no new schema either,
      # and one a deployment used keeps its data where it is (D-54).
      application = application()
      Repo.update!(Ecto.Changeset.change(unlisted, listed: true))
      {:ok, binding} = Resources.bind_application(c.operator, production, application, unlisted)
      Repo.update!(Ecto.Changeset.change(Repo.reload!(unlisted), listed: false))

      assert {:error, {:not_listed, %Resource{}}} =
               Resources.resolve(production, "ledger", "postgres")

      Repo.update!(Ecto.Changeset.change(binding, used_at: DateTime.utc_now(:second)))
      assert {:ok, %Resource{}, _schema} = Resources.resolve(production, "ledger", "postgres")
    end

    test "is refused when the derived schema is another binding's or too long", c do
      production = environment_fixture(%{type: "production", name: "b-c"})
      other = environment_fixture(%{type: "production", name: "c"})
      resource = resource_fixture()
      default_binding_fixture(production, resource)

      {:ok, _binding} =
        Resources.bind_application(c.operator, other, application("a-b"), resource)

      assert Resources.resolve(production, "a", "postgres") ==
               {:error, {:schema_taken, "ehos_a_b_c"}}

      assert Resources.resolve(production, String.duplicate("a", 60), "postgres") ==
               {:error, {:schema_too_long, "ehos_" <> String.duplicate("a", 60) <> "_b_c"}}

      reserved = environment_fixture(%{type: "production", name: "database"})
      default_binding_fixture(reserved, resource)

      assert {:ok, _resource, "ehos_pg_database"} = Resources.resolve(reserved, "pg", "postgres")

      schema = environment_fixture(%{type: "production", name: "schema"})
      default_binding_fixture(schema, resource)

      assert {:ok, _resource, "ehos_information_schema"} =
               Resources.resolve(schema, "information", "postgres")
    end
  end

  describe "claiming a binding for a deployment (D-54)" do
    setup do
      environment = environment_fixture(%{type: "production"})
      resource = resource_fixture(serves: :production)
      application = Repo.insert!(%Application{name: "claimed"})
      %{environment: environment, resource: resource, application: application}
    end

    test "gives an application with none a binding of its own, used from now on", c do
      assert {:ok, %Binding{used_at: %DateTime{}} = binding} =
               Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")

      assert binding.resource_id == c.resource.id
      assert binding.schema == "claimed_x"
    end

    test "makes no new or unused binding on a resource the chart stopped listing since", c do
      Repo.update!(Ecto.Changeset.change(c.resource, listed: false))

      assert {:error, {:not_listed, %Resource{}}} =
               Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")

      refute Repo.get_by(Binding, schema: "claimed_x")

      # One of its own that a person made while the resource was listed, not used yet, neither.
      Repo.update!(Ecto.Changeset.change(Repo.reload!(c.resource), listed: true))

      {:ok, made} =
        Resources.bind_application(c.operator, c.environment, c.application, c.resource)

      Repo.update!(Ecto.Changeset.change(Repo.reload!(c.resource), listed: false))

      assert {:error, {:not_listed, %Resource{}}} =
               Resources.claim(c.environment, c.application, "postgres", c.resource, made.schema)

      assert is_nil(Repo.reload!(made).used_at)
      Repo.delete!(made)

      # One a deployment used keeps its data where it is (D-54).
      Repo.update!(Ecto.Changeset.change(Repo.reload!(c.resource), listed: true))

      {:ok, used} =
        Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")

      Repo.update!(Ecto.Changeset.change(Repo.reload!(c.resource), listed: false))

      assert {:ok, %Binding{id: id}} =
               Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")

      assert id == used.id
    end

    test "keeps the time a binding was first used", c do
      {:ok, first} =
        Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")

      earlier = DateTime.add(first.used_at, -3600)
      Repo.update!(Ecto.Changeset.change(first, used_at: earlier))

      assert {:ok, %Binding{used_at: ^earlier}} =
               Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")
    end

    test "refuses a binding that moved since it was resolved, and a schema another holds", c do
      {:ok, _} =
        Resources.claim(c.environment, c.application, "postgres", c.resource, "claimed_x")

      other = resource_fixture(serves: :production)

      assert Resources.claim(c.environment, c.application, "postgres", other, "claimed_x") ==
               {:error, :moved}

      another = Repo.insert!(%Application{name: "another"})

      assert Resources.claim(c.environment, another, "postgres", c.resource, "claimed_x") ==
               {:error, {:schema_taken, "claimed_x"}}
    end
  end

  describe "naming a resource as a template's default, by its name" do
    setup c do
      {:ok, template} =
        Templates.create(c.operator, %{"name" => "t-#{System.unique_integer([:positive])}"})

      %{template: template, resource: resource_fixture(serves: :non_production)}
    end

    test "binds the resource of that name for its kind", c do
      assert {:ok, %TemplateBinding{kind: "postgres", resource_id: id}} =
               Resources.bind_template_named(c.operator, c.template, c.resource.name)

      assert id == c.resource.id
    end

    test "binds it when it is of the kind asked for", c do
      assert {:ok, %TemplateBinding{kind: "postgres"}} =
               Resources.bind_template_named(c.operator, c.template, c.resource.name, "postgres")
    end

    test "refuses a resource of another kind, with nothing recorded", c do
      assert Resources.bind_template_named(c.operator, c.template, c.resource.name, "redis") ==
               {:error, :other_kind}

      assert events("environment_template.bind") == []
    end

    test "refuses a name no resource has, with nothing recorded", c do
      assert Resources.bind_template_named(c.operator, c.template, "nothing") ==
               {:error, :not_registered}

      assert events("environment_template.bind") == []
    end

    test "refuses a database the chart marks gone", c do
      gone = resource_fixture(serves: :non_production, provider: "external", gone: true)

      assert Resources.bind_template_named(c.operator, c.template, gone.name) == {:error, :gone}
    end

    test "refuses a resource the chart no longer lists", c do
      unlisted = resource_fixture(serves: :non_production, listed: false)

      assert Resources.bind_template_named(c.operator, c.template, unlisted.name) ==
               {:error, :not_listed}
    end

    test "is refused as the template's own decision refuses it", c do
      production = resource_fixture(serves: :production)

      assert Resources.bind_template_named(c.operator, c.template, production.name) ==
               {:error, :across_the_line}
    end
  end

  describe "the decisions made by name, for someone who may not make them" do
    test "are refused, and recorded", c do
      production = environment_fixture(%{type: "production", name: "production-eu"})
      application()

      {:ok, template} =
        Templates.create(c.operator, %{"name" => "t-#{System.unique_integer([:positive])}"})

      resource = resource_fixture(serves: :non_production)
      own = resource_fixture()

      assert Resources.bind_application_named(c.someone, production, "ledger", own) ==
               {:error, :forbidden}

      assert Resources.bind_chosen_default(c.someone, production, own.id) == {:error, :forbidden}

      assert Resources.bind_template_named(c.someone, template, resource.name) ==
               {:error, :forbidden}

      assert [%{outcome: :refused}, %{outcome: :refused}] = events("resource.bind")
      assert [%{outcome: :refused}] = events("environment_template.bind")
    end
  end
end
