defmodule Ehos.Applications.EhosYamlTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.{EhosYaml, Manifest}
  alias Ehos.Applications.EhosYaml.{Database, Health, People, Serve, Service, SignIn, V7}
  alias Ehos.Reductions

  @moduletag evidence: "D-51"

  @corpus "test/support/fixtures/ehos_yaml"
  @health "health:\n  port: 4001\n  ready: /health/ready\n  live: /health/live\n"
  # Far over what a refused file takes, and far under what the work a bound prevents takes.
  @most_reductions 1_000_000

  # The first ```yaml block of the page that explains the format.
  defp documented_example do
    [_before, rest] = "docs/ehos-yaml.md" |> File.read!() |> String.split("```yaml\n", parts: 2)
    [example, _after] = String.split(rest, "```", parts: 2)
    example
  end

  # v8's schema as an editor or CI holds it: the file alone, with none of EHOS's code beside it.
  defp schema_alone do
    "priv/schemas/ehos.yaml/v8.json" |> File.read!() |> Jason.decode!() |> JSV.build!()
  end

  defp refused(text) do
    assert {:error, errors} = EhosYaml.validate(text)
    errors
  end

  describe "the example in docs/ehos-yaml.md" do
    test "is valid, and reads into the model with every key the page shows" do
      assert {:ok, model} = EhosYaml.validate(documented_example())

      assert model == %EhosYaml{
               version: "ehos.yaml/v3",
               application: nil,
               people: :read,
               database: %Database{
                 engine: "postgres",
                 version: ">= 16",
                 migrate: ["/app/bin/migrate"]
               },
               serves: [%Serve{name: "web", port: 4000, public: true}],
               health: %Health{port: 4001, ready: "/health/ready", live: "/health/live"},
               sign_in: %SignIn{applications: []}
             }
    end
  end

  describe "the corpus of refused files, one refusal each" do
    # Each file says on its first line what it must be refused for:
    # `# expect: <path, or - for the file> (line <n>, or -): <the reason's start>`.
    for file <- Path.wildcard("test/support/fixtures/ehos_yaml/refused/*.yaml") do
      @file_path file
      test "refuses #{Path.basename(file, ".yaml")}" do
        text = File.read!(@file_path)

        [_all, path, line, message] =
          Regex.run(~r/\A# expect: (\S+) \((?:line )?(\d+|-)\): (.+)\n/, text)

        assert [error] = refused(text)
        assert error.path == if(path == "-", do: "", else: path)
        assert error.line == if(line == "-", do: nil, else: String.to_integer(line))
        assert String.starts_with?(error.message, message), error.message
      end
    end

    test "holds the refusals D-51 and A.3 name" do
      names =
        "#{@corpus}/refused/*.yaml" |> Path.wildcard() |> Enum.map(&Path.basename(&1, ".yaml"))

      for name <-
            ~w(missing-schema database-without-engine health-port-served duplicate-key anchor
               hostname connection-string secret-value grant-claim),
          do: assert(name in names, "the corpus has no #{name}.yaml")
    end
  end

  describe "valid files" do
    for file <- Path.wildcard("test/support/fixtures/ehos_yaml/valid/*.yaml") do
      @file_path file
      test "reads #{Path.basename(file, ".yaml")}" do
        assert {:ok, %EhosYaml{version: "ehos.yaml/v1"}} =
                 @file_path |> File.read!() |> EhosYaml.validate()
      end
    end

    test "a named application, a version without migration, and endpoints kept in their order" do
      assert {:ok, model} =
               "#{@corpus}/valid/several-domains.yaml" |> File.read!() |> EhosYaml.validate()

      assert model.application == "payroll"
      assert model.database == %Database{engine: "postgres", version: "17", migrate: []}

      assert Enum.map(model.serves, &{&1.name, &1.public}) == [
               {"web", true},
               {"api", true},
               {"metrics", false}
             ]
    end
  end

  describe "defaults" do
    test "are applied when a file is read, and are the schema's own" do
      {:ok, schema} = EhosYaml.schema("ehos.yaml/v1")
      assert get_in(schema, ["$defs", "serve", "properties", "public", "default"]) == false

      assert {:ok, model} =
               EhosYaml.validate(
                 "schema: ehos.yaml/v1\nserves:\n  - name: web\n    port: 4000\n" <> @health
               )

      assert model.serves == [%Serve{name: "web", port: 4000, public: false}]
      assert model.database == nil
    end

    test "a file that needs nothing and serves nothing is read as such" do
      assert {:ok, %EhosYaml{application: nil, database: nil, serves: []}} =
               EhosYaml.validate("schema: ehos.yaml/v1\n" <> @health)
    end

    test "an integer written as 4001.0 is read as the integer" do
      assert {:ok, model} =
               EhosYaml.validate(
                 ~s({"schema": "ehos.yaml/v1", "health": {"port": 4001.0, "ready": "/r", "live": "/l"}})
               )

      assert model.health.port === 4001
    end
  end

  describe "YAML is read as YAML 1.2 into JSON's data model" do
    test "yes, on and no are strings, not booleans" do
      assert [%{path: "health.ready", message: "must be an HTTP path" <> _}] =
               refused("schema: ehos.yaml/v1\nhealth:\n  port: 4001\n  ready: yes\n  live: /l\n")
    end

    test "a tag on a mapping is refused as a tag on a value is" do
      assert [%{line: 2, message: "a tag (tag:yaml.org,2002:map) is refused" <> _}] =
               refused("schema: ehos.yaml/v1\nhealth: !!map {port: 4001, ready: /r, live: /l}\n")
    end

    test "a file nested deeper than the schema could be is refused where the parser passes the limit" do
      deep = "schema: ehos.yaml/v1\nx:\n" <> String.duplicate("- ", 20) <> "a\n"

      assert [%{message: "nests deeper than 16 levels", line: 3}] = refused(deep)
    end

    # yamerl's work grows with the square of how deep a file nests: 64 KiB of `[` took it over a
    # minute, and 64 KiB of `- ` three seconds, before either was refused.
    # The reason bounds the parser: a file it works on for long is refused for its budget, as "a
    # file the parser would work on for long" shows; the reductions bound what runs outside it. A
    # clock here would time how busy the machine is (#2788).
    test "files crafted to make the parser work are refused for their shape, before its budget runs out" do
      half = div(EhosYaml.max_bytes(), 2) - 16

      for {text, reason} <- [
            {String.duplicate("[", half) <> String.duplicate("]", half),
             "the file holds more than 256"},
            {String.duplicate("{a: ", div(half, 2)) <> "1", "the file holds more than 256"},
            {String.duplicate("- ", half) <> "x", "nests deeper than 16 levels"},
            {String.duplicate("---\n", div(half, 2)),
             "the file holds more than one YAML document"}
          ] do
        {reductions, errors} = Reductions.counted(fn -> refused(text) end)

        assert [%{message: message}] = errors
        assert String.starts_with?(message, reason)
        assert reductions < @most_reductions, "#{reason}: #{reductions} reductions"
      end
    end

    # A reason for each entry finds it by its index: 5 000 entries took 16 million reductions, and
    # 30 000 over a second. Refused whole, 5 000 take about 11 000. The list is no longer than
    # shows that, since the parser reads all of it within a budget of real time.
    test "a list of more than 256 entries is refused whole, with no reason for each entry" do
      long = fn count ->
        "schema: ehos.yaml/v1\n" <>
          @health <> "serves: [#{Enum.join(List.duplicate("1", count), ",")}]\n"
      end

      assert length(refused(long.(256))) == 51

      text = long.(5_000)
      {reductions, errors} = Reductions.counted(fn -> refused(text) end)
      assert [%{path: "serves", line: 6, message: "lists more than 256 entries"}] = errors
      assert reductions < @most_reductions, "took #{reductions} reductions"
    end

    # yamerl holds back a flow collection's tokens and copies them for each one it adds, so one
    # wide collection took it up to 84 s. Whatever it spends, it spends a second at most.
    test "a file the parser would work on for long is refused when its budget runs out" do
      wide = "[" <> String.duplicate("a: ,", div(EhosYaml.max_bytes(), 4) - 1) <> "]"

      {microseconds, errors} = :timer.tc(fn -> refused(wide) end)

      assert [%{path: "", line: nil, message: "the file takes more to parse" <> _}] = errors
      assert microseconds < 3_000_000, "#{div(microseconds, 1000)} ms"
    end

    test "a file yamerl fails on is refused, not raised" do
      assert [%{path: "", message: "the file is not YAML that EHOS can read"}] = refused(": 1\n")
    end

    test "256 of [ and { are read, wherever they are, and one more is refused" do
      quoted = fn count ->
        "schema: ehos.yaml/v1\n" <> @health <> "x: \"#{String.duplicate("[", count)}\"\n"
      end

      assert [%{path: "x", message: "is not a field of ehos.yaml/v1"}] = refused(quoted.(256))
      assert [%{path: "", message: "the file holds more than 256" <> _}] = refused(quoted.(257))
    end

    test "bytes that are not UTF-8, or a NUL, are refused before the file is parsed" do
      assert [%{path: "", message: "the file is not UTF-8 text"}] = refused("schema: \xff\n")
      assert [%{path: "", message: "holds a NUL character" <> _}] = refused("schema: a\0b\n")
    end

    test "a file larger than 64 KiB is refused unread" do
      text = "schema: ehos.yaml/v1\n" <> String.duplicate("#", EhosYaml.max_bytes())

      assert [%{path: "", message: "the file is " <> _}] = refused(text)
    end
  end

  describe "reasons" do
    test "list every reason, sorted by line, and a missing key at the line of what holds it" do
      text = """
      schema: ehos.yaml/v1
      host: db.example.com
      serves:
        - name: web
          port: 80
      health:
        port: 4001
        ready: /health/ready
      """

      assert refused(text) == [
               %{path: "host", line: 2, message: "is not a field of ehos.yaml/v1"},
               %{
                 path: "serves[0].port",
                 line: 5,
                 message: "must be an integer from 1024 to 65535"
               },
               %{path: "health.live", line: 6, message: "is required"}
             ]
    end

    test "are at most 50, then one line counting the rest" do
      keys = for n <- 1..60, into: "", do: "unknown_#{n}: x\n"

      errors = refused("schema: ehos.yaml/v1\n" <> keys <> @health)

      assert length(errors) == 51

      assert List.last(errors) == %{
               path: "",
               line: nil,
               message: "and 10 more reasons, not listed"
             }
    end

    test "a path or a reason that quotes the file is cut" do
      long = String.duplicate("k", 1000)

      assert [%{path: path}] = refused("schema: ehos.yaml/v1\n#{long}: x\n" <> @health)
      assert path == ~s([") <> String.duplicate("k", 63) <> ~s(…"])

      assert [%{message: message}] = refused("schema: ehos.yaml/v1\nhealth: &#{long} x\n")
      assert String.length(message) == 256
      assert String.ends_with?(message, "…")
    end

    test "a list longer than the schema allows says how long it may be" do
      serves = for n <- 1..17, into: "", do: "  - name: s#{n}\n    port: #{5000 + n}\n"

      assert [%{path: "serves", message: "must list at most 16"}] =
               refused("schema: ehos.yaml/v1\nserves:\n" <> serves <> @health)
    end

    test "an argument of the migrate command longer than the schema allows says so" do
      long = String.duplicate("a", 1025)

      assert [
               %{
                 path: "needs.database.migrate[0]",
                 message: "must be at most 1024 characters long"
               }
             ] =
               refused(
                 "schema: ehos.yaml/v1\nneeds:\n  database:\n    engine: postgres\n    migrate: [#{long}]\n" <>
                   @health
               )
    end
  end

  describe "reading a document already decoded" do
    test "reads it by the version it names" do
      assert {:ok, %EhosYaml{health: %Health{port: 4001}}} =
               EhosYaml.read(%{
                 "schema" => "ehos.yaml/v1",
                 "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
               })
    end

    test "refuses one that names no version, without lines" do
      assert {:error, [%{path: "schema", line: nil, message: "is required" <> _}]} =
               EhosYaml.read(%{"health" => %{}})
    end
  end

  describe "a pattern's $ ends the text, as JSON Schema means it (#893)" do
    for version <- ["ehos.yaml/v1", "ehos.yaml/v5"] do
      test "#{version} takes no word or path that ends in a line break" do
        base = %{
          "schema" => unquote(version),
          "application" => "office",
          "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"},
          "serves" => [%{"name" => "api", "port" => 4000}]
        }

        assert {:ok, _model} = EhosYaml.read(base)

        for {path, document} <- [
              {"application", Map.put(base, "application", "office\n")},
              {"health.ready", put_in(base, ["health", "ready"], "/r\n")},
              {"serves[0].name", put_in(base, ["serves"], [%{"name" => "api\n", "port" => 4000}])}
            ] do
          assert {:error, [%{path: ^path}]} = EhosYaml.read(document)
        end
      end
    end

    test "ehos.yaml/v4 and v5 take no secret's name that ends in a line break" do
      for version <- ["ehos.yaml/v4", "ehos.yaml/v5"] do
        document = %{
          "schema" => version,
          "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"},
          "needs" => %{"secrets" => [%{"name" => "api_key\n"}]}
        }

        assert {:error, [%{path: "needs.secrets[0].name"}]} = EhosYaml.read(document)
      end
    end
  end

  describe "ehos.yaml/v2 (D-69)" do
    @v2 """
    schema: ehos.yaml/v2
    serves:
      - name: web
        port: 4000
        public: true
    health:
      port: 4001
      ready: /health/ready
      live: /health/live
    """

    test "signs nobody in without sign_in, its own application with sign_in: {}, and others by name" do
      assert {:ok, %EhosYaml{sign_in: nil}} = EhosYaml.validate(@v2)

      assert {:ok, %EhosYaml{sign_in: %SignIn{applications: []}}} =
               EhosYaml.validate(@v2 <> "sign_in: {}\n")

      assert {:ok, %EhosYaml{sign_in: %SignIn{applications: ["ledger", "billing"]}}} =
               EhosYaml.validate(@v2 <> "sign_in:\n  applications: [ledger, billing]\n")
    end

    test "refuses sign_in without a public entry web, where sign-in returns" do
      private = String.replace(@v2, "    public: true\n", "")
      api = String.replace(@v2, "name: web", "name: api")

      for text <- [private, api] do
        assert [%{path: "sign_in", message: "needs an entry of serves named web" <> _}] =
                 refused(text <> "sign_in: {}\n")
      end
    end

    test "refuses an application named twice, one that is no name, ehos, and any other key" do
      for {sign_in, path, message} <- [
            {"applications: [ledger, ledger]", "sign_in.applications",
             "must name each application once, at most 16 of them"},
            {"applications: [Ledger]", "sign_in.applications[0]",
             "must be lowercase letters" <> ""},
            {"applications: [ehos]", "sign_in.applications[0]",
             "is the platform's own namespace"},
            {"enabled: true", "sign_in.enabled", "is not a field of ehos.yaml/v2"}
          ] do
        assert [%{path: ^path, message: got}] = refused(@v2 <> "sign_in:\n  #{sign_in}\n")
        assert String.starts_with?(got, message), got
      end
    end

    test "refuses its own application among the others, when the file names it" do
      named = "application: ledger\n" <> @v2 <> "sign_in:\n  applications: [pages, ledger]\n"

      assert [%{path: "sign_in.applications[1]", message: "is the application this file names"}] =
               refused(named)
    end

    test "v1 has no sign_in" do
      v1 = String.replace(@v2, "ehos.yaml/v2", "ehos.yaml/v1")

      assert [%{path: "sign_in", message: "is not a field of ehos.yaml/v1"}] =
               refused(v1 <> "sign_in: {}\n")
    end

    test "shows sign_in in what EHOS reads, nil when the file does not ask" do
      {:ok, model} = EhosYaml.validate(@v2)
      assert %{"schema" => "ehos.yaml/v2", "sign_in" => nil} = EhosYaml.to_map(model)

      {:ok, model} = EhosYaml.validate(@v2 <> "sign_in:\n  applications: [ledger]\n")
      assert %{"sign_in" => %{"applications" => ["ledger"]}} = EhosYaml.to_map(model)

      {:ok, v1} = EhosYaml.validate(String.replace(@v2, "ehos.yaml/v2", "ehos.yaml/v1"))
      refute Map.has_key?(EhosYaml.to_map(v1), "sign_in")
    end
  end

  describe "ehos.yaml/v8 (D-175)" do
    @describetag evidence: "D-175"

    @v8 %{
      "schema" => "ehos.yaml/v8",
      "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
    }
    # Everything a utility service may give.
    @service Map.merge(@v8, %{
               "kind" => "service",
               "application" => "invoice-pdf",
               "needs" => %{
                 "compute" => %{"memory" => "512Mi"},
                 "secrets" => [%{"name" => "office_token"}],
                 "egress" => [%{"host" => "convert.office.example.org"}]
               },
               "serves" => [%{"name" => "http", "port" => 8080}]
             })
    # Each thing a utility service may not give, with where EHOS refuses it and why.
    @refused_for_a_service [
      {"needs.database", ["needs", "database"], %{"engine" => "postgres"},
       "is not for a utility service, which keeps no data of its own: remove it"},
      {"needs.people", ["needs", "people"], "read",
       "is not for a utility service, which does not read the people directory: remove it"},
      {"needs.mail", ["needs", "mail"], %{"level" => "internal"},
       "is not for a utility service, which sends no mail through EHOS: remove it"},
      {"needs.services", ["needs", "services"], [%{"name" => "stamps"}],
       "is not for a utility service, which calls no other utility service: remove it"},
      {"sign_in", ["sign_in"], %{},
       "is not for a utility service, which signs nobody in: remove it"},
      {"serves[1].public", ["serves"],
       [
         %{"name" => "http", "port" => 8080},
         %{"name" => "web", "port" => 8081, "public" => true}
       ],
       "must not be true for a utility service: only the applications of its environment " <>
         "reach it, each with a service agreement"}
    ]

    test "a file without kind is an application's, which may ask for utility services by name" do
      health = %Health{port: 4001, ready: "/r", live: "/l"}
      assert {:ok, plain} = EhosYaml.read(@v8)
      assert plain == %EhosYaml{version: "ehos.yaml/v8", kind: :application, health: health}
      assert EhosYaml.to_map(plain)["kind"] == "application"
      assert EhosYaml.to_map(plain)["needs"]["services"] == []

      asks =
        Map.merge(@v8, %{
          "kind" => "application",
          "needs" => %{"services" => [%{"name" => "invoice-pdf"}, %{"name" => "stamps"}]}
        })

      assert {:ok, model} = EhosYaml.read(asks)

      assert model == %{
               plain
               | services: [%Service{name: "invoice-pdf"}, %Service{name: "stamps"}]
             }

      assert EhosYaml.to_map(model)["needs"]["services"] == [
               %{"name" => "invoice-pdf"},
               %{"name" => "stamps"}
             ]

      assert Service.asked(Enum.reverse(model.services)) == "invoice-pdf, stamps"
    end

    test "a utility service names itself and gives health, serves, compute, secrets and hosts" do
      assert {:ok, model} = EhosYaml.read(@service)

      assert model == %EhosYaml{
               version: "ehos.yaml/v8",
               kind: :service,
               application: "invoice-pdf",
               health: %Health{port: 4001, ready: "/r", live: "/l"},
               egress: [%EhosYaml.Egress{host: "convert.office.example.org", port: 443}],
               secrets: [%EhosYaml.Secret{name: "office_token", version: nil}],
               compute: %EhosYaml.Compute{cpu: nil, memory: "512Mi"},
               serves: [%Serve{name: "http", port: 8080, public: false}]
             }

      assert EhosYaml.to_map(model)["kind"] == "service"

      assert {:ok, _valid} = JSV.validate(@service, schema_alone())
    end

    for {name, path, value, reason} <- @refused_for_a_service do
      test "EHOS refuses a utility service's #{name}, and says why" do
        file = put_in(@service, unquote(path), unquote(Macro.escape(value)))

        assert EhosYaml.read(file) ==
                 {:error, [%{path: unquote(name), line: nil, message: unquote(reason)}]}
      end

      test "the schema alone refuses a utility service's #{name}" do
        file = put_in(@service, unquote(path), unquote(Macro.escape(value)))

        assert {:error, _refused} = JSV.validate(file, schema_alone())
        # The same key is an application's to give.
        assert {:ok, _valid} = JSV.validate(Map.delete(file, "kind"), schema_alone())
      end
    end

    test "a utility service that names no application is refused, by EHOS with its reason and by the schema alone" do
      unnamed = Map.delete(@service, "application")

      assert EhosYaml.read(unnamed) ==
               {:error,
                [
                  %{
                    path: "application",
                    line: nil,
                    message:
                      "is required for a utility service, which has no contract to take its " <>
                        "name from: name the service here"
                  }
                ]}

      assert {:error, _refused} = JSV.validate(unnamed, schema_alone())
    end

    test "every reason a utility service's file is refused for is listed, each at its line" do
      file = """
      schema: ehos.yaml/v8
      kind: service
      needs:
        database:
          engine: postgres
        people: read
      sign_in: {}
      health:
        port: 4001
        ready: /r
        live: /l
      """

      assert EhosYaml.validate(file) ==
               {:error,
                [
                  %{
                    line: 1,
                    path: "application",
                    message:
                      "is required for a utility service, which has no contract to take its " <>
                        "name from: name the service here"
                  },
                  %{
                    line: 4,
                    path: "needs.database",
                    message:
                      "is not for a utility service, which keeps no data of its own: remove it"
                  },
                  %{
                    line: 6,
                    path: "needs.people",
                    message:
                      "is not for a utility service, which does not read the people directory: " <>
                        "remove it"
                  },
                  %{
                    line: 7,
                    path: "sign_in",
                    message: "is not for a utility service, which signs nobody in: remove it"
                  }
                ]}
    end

    test "a utility service's entry whose public is no boolean is told its type, and nothing of true" do
      for public <- ["yes", nil, 1] do
        file =
          Map.put(@service, "serves", [%{"name" => "http", "port" => 8080, "public" => public}])

        assert EhosYaml.read(file) ==
                 {:error,
                  [%{path: "serves[0].public", line: nil, message: "must be true or false"}]}
      end
    end

    # A validator that is strict about types, as Ajv is with strictTypes, refuses a schema that
    # names properties or items of a value whose type it does not say, so an editor or CI that is
    # strict so would not load the schema at all. This reads the schema for that one rule.
    test "the schema's rules for a utility service say the type of each value they look into" do
      {:ok, schema} = EhosYaml.schema("ehos.yaml/v8")

      untyped = fn untyped, node, path ->
        here =
          if (Map.has_key?(node, "properties") or Map.has_key?(node, "items")) and
               not Map.has_key?(node, "type"),
             do: [path],
             else: []

        children =
          for {key, child} <- Map.get(node, "properties", %{}), is_map(child) do
            untyped.(untyped, child, path <> "/properties/" <> key)
          end

        items =
          case node do
            %{"items" => %{} = items} -> untyped.(untyped, items, path <> "/items")
            _none -> []
          end

        here ++ List.flatten(children) ++ items
      end

      # The `then` is of the file itself, whose type the schema's root says.
      assert schema["type"] == "object"
      assert untyped.(untyped, Map.put(schema["then"], "type", "object"), "#/then") == []
    end

    test "kind is application or service, and no older version has it" do
      assert EhosYaml.read(Map.put(@v8, "kind", "frontend")) ==
               {:error,
                [
                  %{
                    path: "kind",
                    line: nil,
                    message:
                      "must be application, a workload with a contract, or service, a " <>
                        "utility service"
                  }
                ]}

      v7 = Map.merge(@v8, %{"schema" => "ehos.yaml/v7", "kind" => "service"})

      assert EhosYaml.read(v7) ==
               {:error, [%{path: "kind", line: nil, message: "is not a field of ehos.yaml/v7"}]}

      {:ok, v7_model} = EhosYaml.read(Map.put(@v8, "schema", "ehos.yaml/v7"))
      refute Map.has_key?(EhosYaml.to_map(v7_model), "kind")
      refute Map.has_key?(EhosYaml.to_map(v7_model)["needs"], "services")
      refute EhosYaml.kind?("ehos.yaml/v7")
      refute EhosYaml.needs_services?("ehos.yaml/v7")
      assert EhosYaml.kind?("ehos.yaml/v8")
      assert EhosYaml.needs_services?("ehos.yaml/v8")
    end

    test "a service asked for is named as an application is, each once, never the file's own, at most 16" do
      services = fn services -> Map.put(@v8, "needs", %{"services" => services}) end

      reasons = fn file ->
        file |> EhosYaml.read() |> elem(1) |> Enum.map(&{&1.path, &1.message})
      end

      assert reasons.(services.([%{"name" => "Invoice_PDF"}])) == [
               {"needs.services[0].name",
                "must be lowercase letters, digits and dashes, starting with a letter and not " <>
                  "ending with a dash, 63 characters at most"}
             ]

      assert reasons.(services.([%{"name" => "ehos"}])) == [
               {"needs.services[0].name", "is the platform's own namespace"}
             ]

      assert reasons.(services.(["invoice-pdf"])) == [
               {"needs.services[0]", "must be a mapping of keys to values"}
             ]

      assert reasons.(services.([%{}])) == [{"needs.services[0].name", "is required"}]

      assert reasons.(services.([%{"name" => "stamps", "url" => "http://stamps"}])) == [
               {"needs.services[0].url", "is not a field of ehos.yaml/v8"}
             ]

      assert reasons.(
               services.([%{"name" => "stamps"}, %{"name" => "pdf"}, %{"name" => "stamps"}])
             ) ==
               [{"needs.services[2].name", "is also the name of needs.services[0]"}]

      own =
        Map.put(services.([%{"name" => "pdf"}, %{"name" => "office"}]), "application", "office")

      assert reasons.(own) == [
               {"needs.services[1].name",
                "is the application this file names, and an application is not a utility service"}
             ]

      assert reasons.(services.(for i <- 1..17, do: %{"name" => "s#{i}"})) == [
               {"needs.services", "must list at most 16 utility services"}
             ]

      assert {:ok, _model} = EhosYaml.read(services.(for i <- 1..16, do: %{"name" => "s#{i}"}))
    end

    # A version no manifest takes registers nothing, and its manifest would name no schema: one
    # that comes before its manifest brings back a notice on the check page that says so.
    test "every version of ehos.yaml is taken by a version of the manifest" do
      taken = Enum.flat_map(Manifest.V2.schemas(), &Manifest.V2.ehos_yamls/1)
      assert EhosYaml.versions() -- taken == []
    end

    test "ehos.manifest/v9 takes a v8 file, and a utility service's manifest adds no offers" do
      {:ok, model} = EhosYaml.read(@v8)

      assert [
               {"schema", "ehos.manifest/v9, in place of ehos.yaml/v8"},
               {"ehos_yaml", "ehos.yaml/v8"} | _
             ] =
               EhosYaml.manifest_additions(model)

      {:ok, service} =
        EhosYaml.read(Map.merge(@v8, %{"kind" => "service", "application" => "invoice-pdf"}))

      assert EhosYaml.manifest_additions(service) == [
               {"schema", "ehos.manifest/v9, in place of ehos.yaml/v8"},
               {"ehos_yaml", "ehos.yaml/v8"}
             ]
    end

    test "a utility service's manifest is its file, with schema and ehos_yaml, and EHOS accepts it" do
      file = """
      # The converter.
      schema: ehos.yaml/v8
      kind: service
      application: invoice-pdf
      needs:
        egress:
          - host: convert.office.example.org
      serves:
        - name: http
          port: 8080
      health:
        port: 8081
        ready: /ready
        live: /live
      """

      assert {:ok, manifest} = EhosYaml.service_manifest(file)

      assert Jason.decode!(manifest) == %{
               "schema" => "ehos.manifest/v9",
               "ehos_yaml" => "ehos.yaml/v8",
               "kind" => "service",
               "application" => "invoice-pdf",
               "needs" => %{"egress" => [%{"host" => "convert.office.example.org"}]},
               "serves" => [%{"name" => "http", "port" => 8080}],
               "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
             }

      assert {:ok, %{authority: %{"needs" => %{"egress" => [_host]}}}} =
               Manifest.parse(manifest)
    end

    test "no manifest is written from an application's file, or from a file EHOS refuses" do
      application = "schema: ehos.yaml/v8\nhealth:\n  port: 4001\n  ready: /r\n  live: /l\n"

      assert {:error, ["the file is an application's" <> _]} =
               EhosYaml.service_manifest(application)

      assert EhosYaml.service_manifest(application <> "kind: service\nsign_in: {}\n") ==
               {:error,
                [
                  "line 1, application: is required for a utility service, which has no " <>
                    "contract to take its name from: name the service here",
                  "line 7, sign_in: is not for a utility service, which signs nobody in: remove it"
                ]}
    end
  end

  describe "ehos.yaml/v9 (D-259)" do
    @describetag evidence: "D-259"

    @v9 %{
      "schema" => "ehos.yaml/v9",
      "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
    }

    defp asking(people), do: Map.put(@v9, "needs", %{"people" => people})

    defp reasons(file),
      do: file |> EhosYaml.read() |> elem(1) |> Enum.map(&{&1.path, &1.message})

    test "a file says whose people it lists, and may ask to check what they may do" do
      for {people, read, shown} <- [
            {%{"list" => "company"}, %People{list: :company},
             %{"list" => "company", "capabilities" => nil}},
            {%{"list" => "application"}, %People{list: :application},
             %{"list" => "application", "capabilities" => nil}},
            {%{"list" => "application", "capabilities" => "check"},
             %People{list: :application, capabilities: :check},
             %{"list" => "application", "capabilities" => "check"}},
            {%{"list" => "company", "capabilities" => "check"},
             %People{list: :company, capabilities: :check},
             %{"list" => "company", "capabilities" => "check"}}
          ] do
        assert {:ok, model} = EhosYaml.read(asking(people))
        assert model.people == read
        assert EhosYaml.to_map(model)["needs"]["people"] == shown
      end
    end

    test "a file that asks nothing of the people reads nobody" do
      assert {:ok, %EhosYaml{version: "ehos.yaml/v9", people: nil} = model} = EhosYaml.read(@v9)
      assert EhosYaml.to_map(model)["needs"]["people"] == nil
    end

    test "a list is required, each part has its values, and read is no longer one" do
      assert reasons(asking("read")) == [{"needs.people", "must be a mapping of keys to values"}]

      assert reasons(asking(%{"capabilities" => "check"})) == [
               {"needs.people.list",
                "is required: whose people the workload lists, company or application"}
             ]

      assert reasons(asking(%{"list" => "team"})) == [
               {"needs.people.list",
                "must be company, for everyone in the company, or application, for only the " <>
                  "people with a role in this application"}
             ]

      assert reasons(asking(%{"list" => "company", "capabilities" => "list"})) == [
               {"needs.people.capabilities",
                "must be check, the one way to ask what people may do"}
             ]

      assert reasons(asking(%{"list" => "company", "roles" => "read"})) == [
               {"needs.people.roles", "is not a field of ehos.yaml/v9"}
             ]
    end

    test "no older version takes the mapping" do
      v8 = Map.put(asking(%{"list" => "application"}), "schema", "ehos.yaml/v8")
      assert reasons(v8) == [{"needs.people", "must be read, the one way to need the people"}]
    end

    test "a utility service still may not ask, and what v8 checks beside its schema holds" do
      service =
        Map.merge(asking(%{"list" => "application"}), %{
          "kind" => "service",
          "application" => "invoice-pdf"
        })

      assert reasons(service) == [
               {"needs.people",
                "is not for a utility service, which does not read the people directory: remove it"}
             ]

      twice = [%{"name" => "stamps"}, %{"name" => "stamps"}]

      assert reasons(Map.put(@v9, "needs", %{"services" => twice})) == [
               {"needs.services[1].name", "is also the name of needs.services[0]"}
             ]
    end
  end

  describe "conversion (D-51)" do
    # Each valid v1 file of the corpus, converted to the newest version through each one between,
    # and checked against one written by hand; reading either gives the same model, but for the
    # version it names.
    test "a v1 file is the same file in the newest version, and reads the same" do
      files = Path.wildcard(Path.join([@corpus, "valid", "*.yaml"]))
      assert files != []

      for file <- files do
        {:ok, v1, _lines} = file |> File.read!() |> EhosYaml.Yaml.decode()
        converted = Path.join([@corpus, "converted", Path.basename(file)])
        {:ok, by_hand, _lines} = converted |> File.read!() |> EhosYaml.Yaml.decode()

        assert EhosYaml.converted(v1) == {:ok, by_hand}, file

        {:ok, old} = EhosYaml.read(v1)
        {:ok, new} = EhosYaml.read(by_hand)
        assert %{old | version: nil} == %{new | version: nil}, file
        assert new.sign_in == nil
        assert new.people == nil
      end
    end

    @tag evidence: "D-81"
    test "a v2 file is the same file in v3, which reads nobody, and on to v9" do
      v2 = %{"schema" => "ehos.yaml/v2", "sign_in" => %{}}
      assert EhosYaml.converted(v2) == {:ok, %{v2 | "schema" => "ehos.yaml/v9"}}
      assert EhosYaml.V3.from_v2(v2) == %{v2 | "schema" => "ehos.yaml/v3"}
    end

    @tag evidence: "D-98"
    test "a v3 file is the same file in v4, which seeds nothing, and on to v9" do
      v3 = %{"schema" => "ehos.yaml/v3", "needs" => %{"people" => "read"}}

      assert EhosYaml.converted(v3) ==
               {:ok,
                %{
                  "schema" => "ehos.yaml/v9",
                  "needs" => %{"people" => %{"list" => "company"}}
                }}

      assert EhosYaml.V4.from_v3(v3) == %{v3 | "schema" => "ehos.yaml/v4"}
    end

    @tag evidence: "D-135"
    test "a v4 file is the same file in v5, which reaches no host, and on to v9" do
      v4 = %{
        "schema" => "ehos.yaml/v4",
        "needs" => %{"database" => %{"engine" => "postgres", "seed" => ["/app/bin/seed"]}},
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      assert EhosYaml.V5.from_v4(v4) == %{v4 | "schema" => "ehos.yaml/v5"}

      assert {:ok, %EhosYaml{version: "ehos.yaml/v5", egress: []}} =
               EhosYaml.read(%{v4 | "schema" => "ehos.yaml/v5"})

      assert {:ok, %EhosYaml{egress: []}} = EhosYaml.read(v4)
      assert EhosYaml.converted(v4) == {:ok, %{v4 | "schema" => "ehos.yaml/v9"}}
    end

    @tag evidence: "D-140"
    test "a v5 file is the same file in v6, which sends no mail, and on to v9" do
      v5 = %{
        "schema" => "ehos.yaml/v5",
        "needs" => %{"egress" => [%{"host" => "registry.example.org"}]},
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      v6 = EhosYaml.V6.from_v5(v5)
      assert v6 == %{v5 | "schema" => "ehos.yaml/v6"}

      assert {:ok, %EhosYaml{version: "ehos.yaml/v6", mail: nil, egress: [_host]}} =
               EhosYaml.read(v6)

      assert {:ok, %EhosYaml{mail: nil}} = EhosYaml.read(v5)
      assert EhosYaml.converted(v5) == {:ok, %{v5 | "schema" => "ehos.yaml/v9"}}
    end

    @tag evidence: "D-143"
    test "a v6 file is the same file in v7, which asks for the defaults, and a v7 file is kept as it is" do
      v6 = %{
        "schema" => "ehos.yaml/v6",
        "needs" => %{"mail" => %{"level" => "internal"}},
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      v7 = V7.from_v6(v6)
      assert v7 == %{v6 | "schema" => "ehos.yaml/v7"}

      assert {:ok, %EhosYaml{version: "ehos.yaml/v7", compute: nil, mail: %{level: :internal}}} =
               EhosYaml.read(v7)

      assert {:ok, %EhosYaml{compute: nil}} = EhosYaml.read(v6)

      assert EhosYaml.converted(%{"schema" => "ehos.yaml/v10"}) == :error
      assert EhosYaml.converted("not a document") == :error
    end

    @tag evidence: "D-175"
    test "a v7 file is the same file in v8, an application that asks for no service" do
      v7 = %{
        "schema" => "ehos.yaml/v7",
        "needs" => %{"compute" => %{"memory" => "1Gi"}},
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      v8 = EhosYaml.V8.from_v7(v7)
      assert v8 == %{v7 | "schema" => "ehos.yaml/v8"}

      assert {:ok, new} = EhosYaml.read(v8)
      assert {:ok, old} = EhosYaml.read(v7)
      assert new == %{old | version: "ehos.yaml/v8"}
      assert {new.kind, new.services} == {:application, []}
    end

    @tag evidence: "D-259"
    test "a v8 file that reads the people lists the company in v9, and a v9 file is kept as it is" do
      v8 = %{
        "schema" => "ehos.yaml/v8",
        "needs" => %{"people" => "read", "compute" => %{"memory" => "1Gi"}},
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      assert {:ok, v9} = EhosYaml.converted(v8)

      assert v9 == %{
               v8
               | "schema" => "ehos.yaml/v9",
                 "needs" => %{
                   "people" => %{"list" => "company"},
                   "compute" => %{"memory" => "1Gi"}
                 }
             }

      assert {:ok, old} = EhosYaml.read(v8)

      assert EhosYaml.read(v9) ==
               {:ok, %{old | version: "ehos.yaml/v9", people: %People{list: :company}}}

      assert EhosYaml.converted(v9) == {:ok, v9}

      nobody = Map.delete(v8, "needs")
      assert EhosYaml.converted(nobody) == {:ok, %{nobody | "schema" => "ehos.yaml/v9"}}
    end
  end

  describe "versions" do
    test "v1 to v9, the newest" do
      assert EhosYaml.versions() == [
               "ehos.yaml/v1",
               "ehos.yaml/v2",
               "ehos.yaml/v3",
               "ehos.yaml/v4",
               "ehos.yaml/v5",
               "ehos.yaml/v6",
               "ehos.yaml/v7",
               "ehos.yaml/v8",
               "ehos.yaml/v9"
             ]

      assert EhosYaml.latest() == "ehos.yaml/v9"
    end

    test "each version's schema is the file the release carries, byte for byte" do
      for version <- ~w(v1 v2 v3 v4 v5 v6 v7 v8 v9) do
        assert EhosYaml.schema_document("ehos.yaml/" <> version) ==
                 {:ok, File.read!("priv/schemas/ehos.yaml/#{version}.json")}
      end

      assert EhosYaml.schema_document("ehos.yaml/v10") == :error
      assert EhosYaml.schema("ehos.yaml/v10") == :error
    end

    test "every schema in priv/schemas/ehos.yaml is a version EHOS accepts, named by its title" do
      for file <- Path.wildcard("priv/schemas/ehos.yaml/*.json") do
        schema = file |> File.read!() |> Jason.decode!()
        assert schema["$schema"] == "https://json-schema.org/draft/2020-12/schema"
        assert schema["title"] == "ehos.yaml/" <> Path.basename(file, ".json")
        assert schema["title"] in EhosYaml.versions()
      end
    end
  end

  doctest EhosYaml.Compute

  describe "what the check shows" do
    setup do
      {:ok, model} = EhosYaml.validate(documented_example())
      %{model: model}
    end

    test "the model as JSON has its defaults applied", %{model: model} do
      assert EhosYaml.to_map(model) == %{
               "schema" => "ehos.yaml/v3",
               "application" => nil,
               "sign_in" => %{"applications" => []},
               "needs" => %{
                 "database" => %{
                   "engine" => "postgres",
                   "version" => ">= 16",
                   "migrate" => ["/app/bin/migrate"]
                 },
                 "people" => "read"
               },
               "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
               "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
             }
    end

    @tag evidence: "D-81"
    test "a v3 file's manifest is an ehos.manifest/v3, an older file's an ehos.manifest/v2",
         %{model: model} do
      v3 = %{model | version: "ehos.yaml/v3", people: :read}
      v2 = %{model | version: "ehos.yaml/v2", people: nil}

      assert {"schema", "ehos.manifest/v3, in place of ehos.yaml/v3"} in EhosYaml.manifest_additions(
               v3
             )

      assert {"schema", "ehos.manifest/v2, in place of ehos.yaml/v2"} in EhosYaml.manifest_additions(
               v2
             )
    end

    test "every key of every version's needs is one the model as JSON shows" do
      for version <- EhosYaml.versions() do
        {:ok, schema} = EhosYaml.schema(version)
        keys = schema |> get_in(["properties", "needs", "properties"]) |> Map.keys()
        assert keys -- ~w(database people secrets egress mail compute services) == [], version
      end
    end

    @tag evidence: "D-81"
    test "needs.people has one value, read, and v2 has no such key" do
      base = %{"health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}}

      for value <- ["write", true, ["read"]] do
        v3 = Map.merge(base, %{"schema" => "ehos.yaml/v3", "needs" => %{"people" => value}})
        assert {:error, [%{path: "needs.people"}]} = EhosYaml.read(v3)
      end

      v2 = Map.merge(base, %{"schema" => "ehos.yaml/v2", "needs" => %{"people" => "read"}})
      assert {:error, [%{path: "needs.people"}]} = EhosYaml.read(v2)

      assert {:ok, %EhosYaml{people: nil}} =
               EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v3"))
    end

    @tag evidence: "D-98"
    test "a v4 file's seed is read beside its migration, shown, and its manifest an ehos.manifest/v4" do
      v4 = %{
        "schema" => "ehos.yaml/v4",
        "needs" => %{
          "database" => %{
            "engine" => "postgres",
            "migrate" => ["/app/bin/migrate"],
            "seed" => ["/app/bin/seed", "demo"]
          }
        },
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      assert {:ok, %EhosYaml{database: database} = model} = EhosYaml.read(v4)
      assert database.migrate == ["/app/bin/migrate"]
      assert database.seed == ["/app/bin/seed", "demo"]

      assert EhosYaml.to_map(model)["needs"]["database"] == %{
               "engine" => "postgres",
               "version" => nil,
               "migrate" => ["/app/bin/migrate"],
               "seed" => ["/app/bin/seed", "demo"]
             }

      assert {"schema", "ehos.manifest/v4, in place of ehos.yaml/v4"} in EhosYaml.manifest_additions(
               model
             )
    end

    @tag evidence: "D-98"
    test "a seed is a command as migrate is, and v3 has no such key, nor shows one" do
      base = %{"health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}}
      database = %{"engine" => "postgres"}

      for value <- [
            [],
            "/app/bin/seed",
            [""],
            List.duplicate("a", 33),
            [String.duplicate("a", 1025)]
          ] do
        v4 =
          Map.merge(base, %{
            "schema" => "ehos.yaml/v4",
            "needs" => %{"database" => Map.put(database, "seed", value)}
          })

        assert {:error, [%{path: "needs.database.seed" <> _} | _]} = EhosYaml.read(v4),
               inspect(value)
      end

      v3 =
        Map.merge(base, %{
          "schema" => "ehos.yaml/v3",
          "needs" => %{"database" => Map.put(database, "seed", ["/app/bin/seed"])}
        })

      assert {:error, [%{path: "needs.database.seed"}]} = EhosYaml.read(v3)

      v3 = put_in(v3, ["needs", "database"], database)
      assert {:ok, model} = EhosYaml.read(v3)
      refute Map.has_key?(EhosYaml.to_map(model)["needs"]["database"], "seed")
    end

    @tag evidence: "D-99"
    test "a v4 file's secrets are read with their pins, shown, and v3 has no such key" do
      base = %{"health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}}

      v4 =
        Map.merge(base, %{
          "schema" => "ehos.yaml/v4",
          "needs" => %{
            "secrets" => [%{"name" => "smtp_password"}, %{"name" => "api_key", "version" => 3}]
          }
        })

      assert {:ok, %EhosYaml{secrets: secrets} = model} = EhosYaml.read(v4)

      assert secrets == [
               %EhosYaml.Secret{name: "smtp_password", version: nil},
               %EhosYaml.Secret{name: "api_key", version: 3}
             ]

      assert EhosYaml.to_map(model)["needs"]["secrets"] == [
               %{"name" => "smtp_password", "version" => nil},
               %{"name" => "api_key", "version" => 3}
             ]

      assert {:ok, %EhosYaml{secrets: []}} =
               EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v4"))

      v3 = Map.put(v4, "schema", "ehos.yaml/v3")
      assert {:error, [%{path: "needs.secrets"}]} = EhosYaml.read(v3)
    end

    @tag evidence: "D-99"
    test "a secret's name is a word no variable EHOS gives has, each once, and its pin a version" do
      base = %{
        "schema" => "ehos.yaml/v4",
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      for secret <- [
            %{"name" => "SMTP"},
            %{"name" => "1key"},
            %{"name" => String.duplicate("a", 64)},
            %{"name" => "database_url"},
            %{"name" => "ehos_issuer"},
            %{"name" => "phx_host"},
            %{"name" => "otel_endpoint"},
            %{"name" => "pgpassword"},
            %{"name" => "secret_key_base"},
            %{"name" => "release_cookie"},
            %{"name" => "erl_aflags"},
            %{"name" => "path"},
            %{"name" => "kubernetes_service_host"},
            %{"name" => "key", "version" => 2_147_483_648},
            %{"name" => "key", "version" => 0},
            %{"name" => "key", "version" => "1"},
            %{"name" => "key", "value" => "inline"},
            %{"version" => 1}
          ] do
        document = Map.put(base, "needs", %{"secrets" => [secret]})

        assert {:error, [%{path: "needs.secrets[0]" <> _} | _]} = EhosYaml.read(document),
               inspect(secret)
      end

      twice =
        Map.put(base, "needs", %{
          "secrets" => [%{"name" => "key"}, %{"name" => "key", "version" => 2}]
        })

      assert {:error,
              [%{path: "needs.secrets[1].name", message: "is also the name of needs.secrets[0]"}]} =
               EhosYaml.read(twice)

      many = Map.put(base, "needs", %{"secrets" => for(i <- 1..33, do: %{"name" => "key#{i}"})})
      assert {:error, [%{path: "needs.secrets"}]} = EhosYaml.read(many)
    end

    @tag evidence: "D-135"
    test "a v5 file's hosts are read with their ports, shown, its manifest an ehos.manifest/v6, and v4 has no such key" do
      base = %{"health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}}

      v5 =
        Map.merge(base, %{
          "schema" => "ehos.yaml/v5",
          "needs" => %{
            "egress" => [
              %{"host" => "registry.example.org"},
              %{"host" => "test.registry.example.org", "port" => 8443}
            ]
          }
        })

      assert {:ok, %EhosYaml{egress: egress} = model} = EhosYaml.read(v5)

      assert egress == [
               %EhosYaml.Egress{host: "registry.example.org", port: 443},
               %EhosYaml.Egress{host: "test.registry.example.org", port: 8443}
             ]

      assert EhosYaml.to_map(model)["needs"]["egress"] == [
               %{"host" => "registry.example.org", "port" => 443},
               %{"host" => "test.registry.example.org", "port" => 8443}
             ]

      assert {"schema", "ehos.manifest/v6, in place of ehos.yaml/v5"} in EhosYaml.manifest_additions(
               model
             )

      {:ok, schema} = EhosYaml.schema("ehos.yaml/v5")

      assert get_in(schema, ~w($defs egress properties port default)) ==
               EhosYaml.Egress.default_port()

      assert {:ok, %EhosYaml{egress: []}} = EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v5"))

      v4 = Map.put(v5, "schema", "ehos.yaml/v4")
      assert {:error, [%{path: "needs.egress"}]} = EhosYaml.read(v4)
      {:ok, v4_model} = EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v4"))
      refute Map.has_key?(EhosYaml.to_map(v4_model)["needs"], "egress")
    end

    @tag evidence: "D-135"
    test "a host is a DNS name, never an address or a pattern, each with its port once" do
      base = %{
        "schema" => "ehos.yaml/v5",
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      for entry <- [
            %{"host" => "203.0.113.7"},
            %{"host" => "2001:db8::1"},
            %{"host" => "[2001:db8::1]"},
            %{"host" => "*.example.org"},
            %{"host" => "registry.*.org"},
            %{"host" => "Registry.Example.org"},
            %{"host" => "registry.example.org."},
            %{"host" => "localhost"},
            %{"host" => "kubernetes.default.svc.cluster.local"},
            %{"host" => "postgres.ehos-system.svc"},
            %{"host" => "metadata.google.internal"},
            %{"host" => "printer.localhost"},
            %{"host" => "7.113.0.203.in-addr.arpa"},
            %{"host" => "registry.invalid"},
            %{"host" => "registry.test"},
            %{"host" => "nas.home"},
            %{"host" => "intranet.corp"},
            %{"host" => "files.intranet"},
            %{"host" => "-registry.example.org"},
            %{"host" => "registry.example.org:443"},
            %{"host" => "https://registry.example.org"},
            %{"host" => String.duplicate("a", 64) <> ".example.org"},
            %{"host" => String.duplicate("abcdefghi.", 25) <> "example.org"},
            %{"host" => "registry.example.org", "port" => 0},
            %{"host" => "registry.example.org", "port" => 65_536},
            %{"host" => "registry.example.org", "port" => "443"},
            %{"host" => "registry.example.org", "protocol" => "http"},
            %{"port" => 443}
          ] do
        document = Map.put(base, "needs", %{"egress" => [entry]})

        assert {:error, [%{path: "needs.egress[0]" <> _} | _]} = EhosYaml.read(document),
               inspect(entry)
      end

      assert {:error, [%{path: "needs.egress[0].host", message: message}]} =
               EhosYaml.read(
                 Map.put(base, "needs", %{"egress" => [%{"host" => "*.example.org"}]})
               )

      assert message =~ "never an address, and never a pattern"

      host = fn host ->
        EhosYaml.read(Map.put(base, "needs", %{"egress" => [%{"host" => host}]}))
      end

      assert {:error, [%{path: "needs.egress[0].host", message: "is a name under local" <> _}]} =
               host.("kubernetes.default.svc.cluster.local")

      # A pattern under such a name is told it is a pattern, not hidden behind the name's reason.
      assert {:error, [%{message: "must be a host's DNS name" <> _}]} =
               host.("*.svc.cluster.local")

      # The schema's `$` ends the text, so a final line break is not taken (#893).
      assert {:error,
              [%{path: "needs.egress[0].host", message: "must be a host's DNS name" <> _}]} =
               host.("registry.example.org\n")

      assert {:error, [%{path: "needs.egress[0].host"}]} = host.("registry.example.org\r\n")

      twice =
        Map.put(base, "needs", %{
          "egress" => [
            %{"host" => "registry.example.org"},
            %{"host" => "registry.example.org", "port" => 8443},
            %{"host" => "registry.example.org", "port" => 443}
          ]
        })

      assert {:error,
              [
                %{
                  path: "needs.egress[2]",
                  message: "names registry.example.org on port 443, as needs.egress[0] does"
                }
              ]} = EhosYaml.read(twice)

      many =
        Map.put(base, "needs", %{
          "egress" => for(i <- 1..33, do: %{"host" => "host#{i}.example.org"})
        })

      assert {:error, [%{path: "needs.egress", message: "must list at most 32 hosts"}]} =
               EhosYaml.read(many)
    end

    @tag evidence: "D-140"
    test "a v6 file's mail is read with its level and reply domains, shown, its manifest an ehos.manifest/v7, and v5 has no such key" do
      base = %{"health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}}

      v6 =
        Map.merge(base, %{
          "schema" => "ehos.yaml/v6",
          "needs" => %{
            "mail" => %{"level" => "internal", "reply_domains" => ["reply.office.example.org"]}
          }
        })

      assert {:ok, %EhosYaml{mail: mail} = model} = EhosYaml.read(v6)

      assert mail == %EhosYaml.Mail{
               level: :internal,
               reply_domains: ["reply.office.example.org"]
             }

      assert EhosYaml.to_map(model)["needs"]["mail"] == %{
               "level" => "internal",
               "reply_domains" => ["reply.office.example.org"]
             }

      assert {"schema", "ehos.manifest/v7, in place of ehos.yaml/v6"} in EhosYaml.manifest_additions(
               model
             )

      external = put_in(v6, ["needs", "mail"], %{"level" => "external"})

      assert {:ok, %EhosYaml{mail: %EhosYaml.Mail{level: :external, reply_domains: []}}} =
               EhosYaml.read(external)

      assert {:ok, %EhosYaml{mail: nil} = none} =
               EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v6"))

      assert EhosYaml.to_map(none)["needs"]["mail"] == nil

      v5 = Map.put(v6, "schema", "ehos.yaml/v5")
      assert {:error, [%{path: "needs.mail"}]} = EhosYaml.read(v5)
      {:ok, v5_model} = EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v5"))
      refute Map.has_key?(EhosYaml.to_map(v5_model)["needs"], "mail")
    end

    @tag evidence: "D-143"
    test "a v7 file's compute is read as written, shown, its manifest an ehos.manifest/v8, and v6 has no such key" do
      base = %{"health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}}

      v7 =
        Map.merge(base, %{
          "schema" => "ehos.yaml/v7",
          "needs" => %{"compute" => %{"cpu" => "250m", "memory" => "1Gi"}}
        })

      assert {:ok, %EhosYaml{compute: compute} = model} = EhosYaml.read(v7)
      assert compute == %EhosYaml.Compute{cpu: "250m", memory: "1Gi"}
      assert EhosYaml.to_map(model)["needs"]["compute"] == %{"cpu" => "250m", "memory" => "1Gi"}

      assert {"schema", "ehos.manifest/v8, in place of ehos.yaml/v7"} in EhosYaml.manifest_additions(
               model
             )

      memory_only = put_in(v7, ["needs", "compute"], %{"memory" => "768Mi"})

      assert {:ok, %EhosYaml{compute: %EhosYaml.Compute{cpu: nil, memory: "768Mi"}} = only} =
               EhosYaml.read(memory_only)

      assert EhosYaml.to_map(only)["needs"]["compute"] == %{"memory" => "768Mi"}

      for cpu <- ~w(1 1.5 0.25 2000m 1m 0.001) do
        assert {:ok, _model} = EhosYaml.read(put_in(v7, ["needs", "compute"], %{"cpu" => cpu})),
               cpu
      end

      assert {:ok, %EhosYaml{compute: nil} = none} =
               EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v7"))

      assert EhosYaml.to_map(none)["needs"]["compute"] == nil

      v6 = Map.put(v7, "schema", "ehos.yaml/v6")
      assert {:error, [%{path: "needs.compute"}]} = EhosYaml.read(v6)
      {:ok, v6_model} = EhosYaml.read(Map.put(base, "schema", "ehos.yaml/v6"))
      refute Map.has_key?(EhosYaml.to_map(v6_model)["needs"], "compute")
    end

    @tag evidence: "D-143"
    test "what compute asks is said one way, naming the default for a key left out, and the limit only with memory" do
      assert EhosYaml.Compute.asked(%EhosYaml.Compute{cpu: "250m", memory: "1Gi"}) ==
               "ask for 250m of CPU and 1Gi of memory, which is also the most each may use"

      assert EhosYaml.Compute.asked(%EhosYaml.Compute{memory: "1Gi"}) ==
               "ask for the environment's default CPU and 1Gi of memory, which is also the most " <>
                 "each may use"

      assert EhosYaml.Compute.asked(%EhosYaml.Compute{cpu: "1"}) ==
               "ask for 1 of CPU and the environment's default memory"
    end

    @tag evidence: "D-143"
    test "compute names cpu or memory, each a quantity of more than nothing that Kubernetes holds" do
      base = %{
        "schema" => "ehos.yaml/v7",
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      compute = fn compute -> EhosYaml.read(Map.put(base, "needs", %{"compute" => compute})) end

      assert {:error, [%{path: "needs.compute", message: "must name cpu, memory or both"}]} =
               compute.(%{})

      assert {:error, [%{path: "needs.compute.gpu"}]} = compute.(%{"gpu" => "1"})
      assert {:error, [%{path: "needs.compute"}]} = compute.("1Gi")

      for cpu <- ["250 m", "-1", "1.2345", "1e3", "250M", "0.5Gi", 1, "1234567m"] do
        assert {:error, [%{path: "needs.compute.cpu", message: message}]} =
                 compute.(%{"cpu" => cpu}),
               inspect(cpu)

        assert message =~ "must be" or message =~ "must match", inspect(cpu)
      end

      assert {:error, [%{path: "needs.compute.cpu", message: "must be CPU as a quantity" <> _}]} =
               compute.(%{"cpu" => "250 m"})

      for memory <- ["1.5Gi", "1Gb", "-1Gi", "1e9", "1gi", "1 Gi", 1024, "250m", "512"] do
        assert {:error, [%{path: "needs.compute.memory"}]} = compute.(%{"memory" => memory}),
               inspect(memory)
      end

      assert {:error, [%{path: "needs.compute.memory", message: "must be memory as" <> _}]} =
               compute.(%{"memory" => "1.5Gi"})

      assert {:error, [%{path: "needs.compute.memory", message: "must be" <> _}]} =
               compute.(%{"memory" => String.duplicate("1", 21)})

      assert {:error, [%{path: "needs.compute.cpu", message: "asks for no CPU at all" <> _}]} =
               compute.(%{"cpu" => "0m"})

      for memory <- ~w(0Gi 8Mi 16383Ki) do
        assert {:error, [%{path: "needs.compute.memory", message: "is less than 16Mi" <> _}]} =
                 compute.(%{"memory" => memory}),
               memory
      end

      for memory <- ~w(16Mi 16384Ki 17M) do
        assert {:ok, _model} = compute.(%{"memory" => memory}), memory
      end

      assert {:error,
              [
                %{
                  path: "needs.compute.memory",
                  message: "is more memory than Kubernetes can hold"
                }
              ]} =
               compute.(%{"memory" => "999999999999999Ti"})
    end

    @tag evidence: "D-140"
    test "what mail asks is said one way, its reply domains sorted as the manifest digest sorts them" do
      assert EhosYaml.Mail.asked(%EhosYaml.Mail{level: :internal}) ==
               "send mail through EHOS to people in EHOS's directory only"

      assert EhosYaml.Mail.asked(%EhosYaml.Mail{
               level: :external,
               reply_domains: ~w(b.example.org a.example.org)
             }) ==
               "send mail through EHOS to any address, with replies to a.example.org, b.example.org"
    end

    @tag evidence: "D-140"
    test "mail names a level, and each reply domain is a DNS name mail from outside reaches, once" do
      base = %{
        "schema" => "ehos.yaml/v6",
        "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
      }

      mail = fn mail -> EhosYaml.read(Map.put(base, "needs", %{"mail" => mail})) end

      for value <- [%{}, %{"level" => "everyone"}, %{"level" => true}, "internal", ["internal"]] do
        assert {:error, [%{path: "needs.mail" <> _} | _]} = mail.(value), inspect(value)
      end

      assert {:error, [%{path: "needs.mail.level", message: "must be internal, to people" <> _}]} =
               mail.(%{"level" => "everyone"})

      assert {:error, [%{path: "needs.mail.level", message: "is required"}]} = mail.(%{})

      assert {:error, [%{path: "needs.mail.sender"}]} =
               mail.(%{"level" => "internal", "sender" => "office@example.org"})

      for domain <- [
            "203.0.113.7",
            "*.office.example.org",
            "Reply.Office.example.org",
            "reply.office.example.org.",
            "-reply.example.org",
            "reply@office.example.org",
            String.duplicate("a", 64) <> ".example.org",
            "reply.office.example.org\n"
          ] do
        assert {:error,
                [
                  %{
                    path: "needs.mail.reply_domains[0]",
                    message: "must be a domain's DNS name" <> _
                  }
                ]} = mail.(%{"level" => "internal", "reply_domains" => [domain]}),
               inspect(domain)
      end

      for domain <- ["reply.office.local", "replies.corp", "reply.example", "mail.internal"] do
        assert {:error,
                [%{path: "needs.mail.reply_domains[0]", message: "is a name under " <> reason}]} =
                 mail.(%{"level" => "external", "reply_domains" => [domain]}),
               domain

        assert reason =~ "no mail from outside reaches it"
      end

      assert {:error,
              [
                %{
                  path: "needs.mail.reply_domains[2]",
                  message: "is also needs.mail.reply_domains[0]"
                }
              ]} =
               mail.(%{
                 "level" => "internal",
                 "reply_domains" => ~w(a.example.org b.example.org a.example.org)
               })

      assert {:error,
              [%{path: "needs.mail.reply_domains", message: "must list at most 8 domains"}]} =
               mail.(%{
                 "level" => "internal",
                 "reply_domains" => for(i <- 1..9, do: "r#{i}.example.org")
               })
    end

    test "the generator adds the application only when the file names none", %{model: model} do
      keys = model |> EhosYaml.manifest_additions() |> Enum.map(&elem(&1, 0))
      assert keys == ~w(schema ehos_yaml application engine contracts offers)

      named = model |> Map.put(:application, "ledger") |> EhosYaml.manifest_additions()
      refute List.keymember?(named, "application", 0)
    end
  end
end
