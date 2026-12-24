defmodule Ehos.Applications.ManifestV2Test do
  use ExUnit.Case, async: true

  alias Ehos.Applications.{EhosYaml, Manifest}
  alias Ehos.Applications.Manifest.V2
  alias Ehos.Reductions

  @moduletag evidence: "D-52"

  @fixture "test/support/fixtures/manifests/ledger.v2.json"
  @v1 "test/support/fixtures/manifests/ledger.json"

  defp fixture, do: @fixture |> File.read!() |> Jason.decode!()
  defp parse(document) when is_map(document), do: document |> Jason.encode!() |> Manifest.parse()

  defp parsed(document) do
    assert {:ok, parsed} = parse(document)
    parsed
  end

  defp refused(document) do
    assert {:error, messages} = parse(document)
    messages
  end

  describe "the first client application's manifest, test/support/fixtures/manifests/ledger.v2.json" do
    # Written by hand until ehos_contract's generator writes ehos.manifest/v2: ledger.json's offers,
    # and the ehos.yaml of D-51's example.
    test "is valid, and EHOS reads its needs, serves and health as ehos.yaml/v1 does" do
      parsed = parsed(fixture())

      assert parsed.manifest.application == "ledger"
      assert parsed.manifest.runtime.version == "ehos.yaml/v1"
      assert parsed.manifest.runtime.database.version == ">= 16"
      assert parsed.manifest.runtime.database.migrate == ["/app/bin/migrate"]
      assert [%{name: "web", port: 4000, public: true}] = parsed.manifest.runtime.serves
      assert parsed.manifest.runtime.health.port == 4001
    end

    test "has the authority digest of the v1 manifest that offers the same" do
      {:ok, v1} = @v1 |> File.read!() |> Manifest.parse()

      assert parsed(fixture()).authority_digest == v1.authority_digest
      refute parsed(fixture()).digest == v1.digest
    end
  end

  describe "the canonical form and the two digests" do
    test "are pinned for the fixture, so a change in their rules or in jcs fails here" do
      parsed = parsed(fixture())

      assert parsed.canonical ==
               ~s({"application":"ledger","ehos_yaml":"ehos.yaml/v1",) <>
                 ~s("health":{"live":"/health/live","port":4001,"ready":"/health/ready"},) <>
                 ~s("needs":{"database":{"engine":"postgres","migrate":["/app/bin/migrate"],) <>
                 ~s("version":">= 16"}},"offers":{"capabilities":[{"command":"flag_entry",) <>
                 ~s("label":"Flag an entry","name":"ledger.flag_entry","principals":["human"],) <>
                 ~s("process":"entries"},{"command":"record_entry","label":"Record an entry",) <>
                 ~s("name":"ledger.record_entry","principals":["human"],"process":"entries"}],) <>
                 ~s("roles":[{"capabilities":["ledger.flag_entry"],"label":"Auditor",) <>
                 ~s("name":"ledger.auditor"},{"capabilities":["ledger.record_entry"],) <>
                 ~s("label":"Clerk","name":"ledger.clerk"}]},"schema":"ehos.manifest/v2",) <>
                 ~s("serves":[{"name":"web","port":4000,"public":true}]})

      assert parsed.digest ==
               "sha256:491afd0d1fdae7faa8e8c1bd8f88e58f12a3cb2fbf0c2bb9334d75d2d0cb9629"

      # D-76: without the capabilities' `process`.
      assert Jcs.encode(parsed.authority) ==
               ~s({"application":"ledger","capabilities":[{"command":"flag_entry",) <>
                 ~s("label":"Flag an entry","name":"ledger.flag_entry","principals":["human"]},) <>
                 ~s({"command":"record_entry","label":"Record an entry",) <>
                 ~s("name":"ledger.record_entry","principals":["human"]}],) <>
                 ~s("roles":[{"capabilities":["ledger.flag_entry"],"label":"Auditor",) <>
                 ~s("name":"ledger.auditor"},{"capabilities":["ledger.record_entry"],) <>
                 ~s("label":"Clerk","name":"ledger.clerk"}]})

      assert parsed.authority_digest ==
               "sha256:a9458b8cb83a4b2e2a89bba8027290639fa8a9965771b51829d32e57375054dc"
    end

    test "sort serves by name, and the declarations and principals under offers" do
      document =
        fixture()
        |> Map.put("serves", [
          %{"name" => "web", "port" => 4000, "public" => true},
          %{"name" => "admin", "port" => 4002}
        ])
        |> put_in(["offers", "capabilities", Access.at(0), "principals"], ["human", "agent"])

      reordered =
        document
        |> Map.update!("serves", &Enum.reverse/1)
        |> update_in(["offers", "capabilities"], &Enum.reverse/1)
        |> update_in(["offers", "roles"], &Enum.reverse/1)
        |> put_in(["offers", "capabilities", Access.at(1), "principals"], ["agent", "human"])

      original = parsed(document)
      shuffled = parsed(reordered)

      assert shuffled.digest == original.digest
      assert shuffled.authority_digest == original.authority_digest

      assert original.canonical =~
               ~s("serves":[{"name":"admin","port":4002},{"name":"web","port":4000,"public":true}])

      assert original.canonical =~ ~s("principals":["agent","human"])
    end

    test "keep migrate in its order: it is a command and its arguments" do
      document =
        put_in(fixture(), ["needs", "database", "migrate"], ["/app/bin/ledger", "migrate"])

      swapped =
        put_in(fixture(), ["needs", "database", "migrate"], ["migrate", "/app/bin/ledger"])

      refute parsed(document).digest == parsed(swapped).digest
      assert parsed(document).canonical =~ ~s("migrate":["/app/bin/ledger","migrate"])
      assert parsed(document).authority_digest == parsed(swapped).authority_digest
    end

    test "write integers and booleans as every RFC 8785 implementation does" do
      document =
        Map.put(fixture(), "serves", [
          %{"name" => "web", "port" => 4000, "public" => true},
          %{"name" => "api", "port" => 65_535, "public" => false}
        ])

      assert parsed(document).canonical =~
               ~s("serves":[{"name":"api","port":65535,"public":false},) <>
                 ~s({"name":"web","port":4000,"public":true}])

      # JSON Schema's integer 4000.0 is 4000, and is written so.
      as_float = put_in(document, ["health", "port"], 4001.0)
      assert parsed(as_float).digest == parsed(document).digest
      assert parsed(as_float).canonical =~ ~s("port":4001,)
    end

    test "leave out an empty needs or serves, and an optional field that is missing, null or empty" do
      bare = fixture() |> Map.delete("needs") |> Map.delete("serves")

      empty =
        Map.merge(bare, %{"needs" => %{}, "serves" => [], "engine" => nil, "contracts" => []})

      assert parsed(empty).digest == parsed(bare).digest
      refute parsed(empty).canonical =~ "serves"
    end

    # D-69: sign_in: {} signs people in, so it is not the empty object left out; its applications,
    # a set, are sorted, and an empty list means its own application, as {} does.
    test "keep sign_in, even empty, and sort its applications" do
      v2 = Map.put(fixture(), "ehos_yaml", "ehos.yaml/v2")

      absent = parsed(v2)
      own = parsed(Map.put(v2, "sign_in", %{}))
      own_listed = parsed(Map.put(v2, "sign_in", %{"applications" => []}))
      others = parsed(Map.put(v2, "sign_in", %{"applications" => ["pages", "billing"]}))
      reordered = parsed(Map.put(v2, "sign_in", %{"applications" => ["billing", "pages"]}))

      refute own.digest == absent.digest
      assert own.canonical =~ ~s("sign_in":{})
      assert own_listed.digest == own.digest
      assert others.digest == reordered.digest
      assert others.canonical =~ ~s("sign_in":{"applications":["billing","pages"]})

      # Not authority: an application's side agrees to it on its own (D-64).
      assert others.authority_digest == absent.authority_digest
    end

    test "change only the manifest digest when only serves or health changes" do
      original = parsed(fixture())

      for changed <- [
            put_in(fixture(), ["serves", Access.at(0), "port"], 8080),
            put_in(fixture(), ["serves", Access.at(0), "public"], false),
            put_in(fixture(), ["health", "ready"], "/ready"),
            put_in(fixture(), ["health", "port"], 9000),
            Map.delete(fixture(), "needs")
          ] do
        parsed = parsed(changed)
        refute parsed.digest == original.digest
        assert parsed.authority_digest == original.authority_digest
      end
    end

    test "leave the engine out of the authority form" do
      engine = Map.put(fixture(), "engine", %{"name" => "eh_os_contract", "version" => "0.3.0"})

      refute parsed(engine).digest == parsed(fixture()).digest
      assert parsed(engine).authority_digest == parsed(fixture()).authority_digest
    end

    test "change the authority digest when a role gains a capability, a label or principals change" do
      original = parsed(fixture())

      for changed <- [
            put_in(fixture(), ["offers", "roles", Access.at(1), "capabilities"], [
              "ledger.flag_entry",
              "ledger.record_entry"
            ]),
            put_in(fixture(), ["offers", "roles", Access.at(0), "label"], "Reviewer"),
            put_in(fixture(), ["offers", "capabilities", Access.at(0), "principals"], ["agent"])
          ] do
        refute parsed(changed).authority_digest == original.authority_digest
      end
    end
  end

  describe "the authority form" do
    test "is built alike from a v1 and a v2, and from a stored version's document" do
      {:ok, v1} = @v1 |> File.read!() |> Manifest.parse()
      v2 = parsed(fixture())

      assert v1.authority == v2.authority
      assert Manifest.authority_form(Jason.decode!(v2.canonical)) == v2.authority
      assert Manifest.authority_form(Jason.decode!(v1.canonical)) == v1.authority
    end

    test "marks each key a manifest accepts under needs, of every version of ehos.yaml" do
      # D-52: a key under needs that widens what the application may do is authority. The mark is
      # V2.needs/0; a key a later ehos.yaml adds, or the contract adds, fails here until it is marked.
      for version <- EhosYaml.versions() do
        {:ok, schema} = EhosYaml.schema(version)
        keys = schema |> get_in(["properties", "needs", "properties"]) |> Map.keys()

        for key <- keys do
          assert Map.has_key?(V2.needs(), key), "needs.#{key} of #{version} is not marked"
        end
      end

      assert V2.authority_needs() == ["egress", "subscribes"]
    end
  end

  describe "validation" do
    test "needs, serves and health are refused as ehos.yaml refuses them, at their paths" do
      document =
        fixture()
        |> put_in(["serves", Access.at(0), "port"], 80)
        |> put_in(["needs", "database", "engine"], "mysql")
        |> put_in(["needs", "cache"], %{})
        |> update_in(["health"], &Map.delete(&1, "live"))

      assert refused(document) == [
               "health.live: is required",
               "needs.cache: is not a field of ehos.yaml/v1",
               "needs.database.engine: must be postgres",
               "serves[0].port: must be an integer from 1024 to 65535"
             ]
    end

    test "ehos.yaml's rules beside its schema hold in a manifest too" do
      document =
        Map.put(fixture(), "serves", [
          %{"name" => "web", "port" => 4001},
          %{"name" => "web", "port" => 4002}
        ])

      assert refused(document) == [
               "health.port: is also the port of serves[0]; it is never served",
               "serves[1].name: is also the name of serves[0]"
             ]
    end

    test "sign_in is read as ehos.yaml/v2 reads it, and names other applications only (D-69)" do
      v2 = Map.put(fixture(), "ehos_yaml", "ehos.yaml/v2")

      assert parsed(Map.put(v2, "sign_in", %{"applications" => ["pages"]})).manifest.runtime.sign_in ==
               %EhosYaml.SignIn{applications: ["pages"]}

      assert parsed(Map.put(v2, "sign_in", %{})).manifest.sign_in == %{}
      assert parsed(v2).manifest.runtime.sign_in == nil

      assert refused(Map.put(v2, "sign_in", %{"applications" => ["pages", "ledger"]})) == [
               "sign_in.applications[1]: is the manifest's own application"
             ]

      assert refused(Map.put(fixture(), "sign_in", %{})) == [
               "sign_in: is not a field of ehos.yaml/v1"
             ]

      private = put_in(v2, ["serves", Access.at(0), "public"], false)

      assert [
               "sign_in: needs an entry of serves named web with public: true, where sign-in " <>
                 "returns"
             ] == refused(Map.put(private, "sign_in", %{}))
    end

    test "health is required, as ehos.yaml requires it" do
      assert refused(Map.delete(fixture(), "health")) == ["health: is required"]
    end

    test "ehos_yaml must name a version EHOS accepts, and then its keys are not read" do
      assert refused(Map.delete(fixture(), "ehos_yaml")) == [
               "ehos_yaml: is required: it names the version of ehos.yaml that needs, serves, " <>
                 "health and sign_in are in"
             ]

      assert refused(fixture() |> Map.put("ehos_yaml", "ehos.yaml/v9") |> Map.delete("health")) ==
               [
                 "ehos_yaml: must be a version of ehos.yaml ehos.manifest/v2 takes: ehos.yaml/v1, " <>
                   "ehos.yaml/v2"
               ]
    end

    test "offers is refused as v1's capabilities and roles are" do
      undeclared =
        put_in(fixture(), ["offers", "roles", Access.at(0), "capabilities"], ["ledger.close"])

      assert refused(undeclared) == [
               "offers.roles[0].capabilities: names ledger.close, which this manifest does not declare"
             ]

      outside =
        put_in(fixture(), ["offers", "capabilities", Access.at(0), "name"], "tax.flag_entry")

      assert ("offers.capabilities[0].name: must be ledger.flag_entry: the application's namespace " <>
                "and the command") in refused(outside)

      assert refused(put_in(fixture(), ["offers", "roles"], [])) == [
               "offers.roles: must declare at least one role"
             ]

      assert refused(Map.delete(fixture(), "offers")) == [
               "offers: is required: the capabilities and roles the application offers"
             ]

      assert refused(Map.put(fixture(), "offers", [])) == ["offers: is invalid"]
    end

    # D-73: a role holds what a person reads and records as well as what they command.
    test "a capability may be a query or a recording, named like a command, and a role may hold it" do
      queries =
        fixture()
        |> update_in(["offers", "capabilities"], fn capabilities ->
          capabilities ++
            [
              %{
                "name" => "ledger.entries",
                "query" => "entries",
                "label" => "List the entries",
                "principals" => ["human"]
              },
              %{
                "name" => "ledger.audited",
                "record" => "audited",
                "label" => "An entry audited",
                "principals" => ["human"]
              }
            ]
        end)
        |> update_in(
          ["offers", "roles", Access.at(0), "capabilities"],
          &(&1 ++ ["ledger.entries", "ledger.audited"])
        )

      parsed = parsed(queries)
      capabilities = parsed.manifest.offers.capabilities

      assert %{query: "entries", command: nil} =
               Enum.find(capabilities, &(&1.name == "ledger.entries"))

      assert %{record: "audited", command: nil} =
               Enum.find(capabilities, &(&1.name == "ledger.audited"))

      assert parsed.canonical =~
               ~s({"label":"List the entries","name":"ledger.entries",) <>
                 ~s("principals":["human"],"query":"entries"})

      assert parsed.canonical =~
               ~s({"label":"An entry audited","name":"ledger.audited",) <>
                 ~s("principals":["human"],"record":"audited"})

      assert "ledger.entries" in Enum.find(
               parsed.authority["roles"],
               &(&1["name"] == "ledger.auditor")
             )["capabilities"]
    end

    test "a capability declares exactly one of command, query and record, and its name repeats it" do
      first = ["offers", "capabilities", Access.at(0)]

      assert refused(update_in(fixture(), first, &Map.delete(&1, "command"))) == [
               "offers.capabilities[0].command: one of command, query or record is required"
             ]

      assert refused(update_in(fixture(), first, &Map.put(&1, "query", "flag_entry"))) == [
               "offers.capabilities[0].command: only one of command, query or record, not command and query"
             ]

      as_query =
        update_in(fixture(), first, &(&1 |> Map.delete("command") |> Map.put("query", "entries")))

      assert refused(as_query) == [
               "offers.capabilities[0].name: must be ledger.entries: the application's namespace and the query"
             ]

      bad =
        update_in(
          fixture(),
          first,
          &(&1 |> Map.delete("command") |> Map.put("record", "Audited"))
        )

      assert ("offers.capabilities[0].record: must be lowercase letters, digits and underscores, " <>
                "starting with a letter") in refused(bad)
    end

    test "an empty declaration beside another counts as given, and is refused; null is left out" do
      first = ["offers", "capabilities", Access.at(0)]

      assert {:ok, _} = parse(update_in(fixture(), first, &Map.put(&1, "query", nil)))

      assert refused(update_in(fixture(), first, &Map.put(&1, "query", ["x"]))) == [
               "offers.capabilities[0].command: only one of command, query or record, not command and query",
               "offers.capabilities[0].query: is invalid"
             ]

      for value <- ["", "  "] do
        beside = update_in(fixture(), first, &Map.put(&1, "query", value))

        assert "offers.capabilities[0].command: only one of command, query or record, not command and query" in refused(
                 beside
               )
      end

      empty = update_in(fixture(), first, &Map.put(&1, "command", ""))
      assert "offers.capabilities[0].command: can't be blank" in refused(empty)
    end

    # #175: a refused declaration beside another gets one reason, not two, and no reason about a
    # name checked against a declaration that is itself refused.
    test "a mistyped first declaration beside another carries its own reason only" do
      first = ["offers", "capabilities", Access.at(0)]

      for {mistyped, other} <- [{5, "query"}, {["x"], "record"}, {%{"a" => 1}, "query"}] do
        conflicting =
          update_in(
            fixture(),
            first,
            &(&1 |> Map.put("command", mistyped) |> Map.put(other, "flag_entry"))
          )

        assert refused(conflicting) == [
                 "offers.capabilities[0].command: is invalid",
                 "offers.capabilities[0].#{other}: only one of command, query or record, " <>
                   "not command and #{other}"
               ]
      end
    end

    test "a malformed first declaration beside another carries its own reason only" do
      first = ["offers", "capabilities", Access.at(0)]

      conflicting =
        update_in(fixture(), first, &(&1 |> Map.put("command", "Bad") |> Map.put("query", "ok")))

      assert refused(conflicting) == [
               "offers.capabilities[0].command: must be lowercase letters, digits and " <>
                 "underscores, starting with a letter",
               "offers.capabilities[0].query: only one of command, query or record, " <>
                 "not command and query"
             ]
    end

    test "a declaration too long beside another carries its own reason only" do
      first = ["offers", "capabilities", Access.at(0)]
      long = String.duplicate("a", 64)

      conflicting =
        update_in(fixture(), first, &(&1 |> Map.put("command", long) |> Map.put("query", "ok")))

      assert [
               "offers.capabilities[0].command: should be at most" <> _rest,
               "offers.capabilities[0].query: only one of command, query or record, " <>
                 "not command and query"
             ] = refused(conflicting)
    end

    test "when every declaration given is refused on its own, the conflict is said on the first" do
      first = ["offers", "capabilities", Access.at(0)]

      conflicting =
        update_in(fixture(), first, &(&1 |> Map.put("command", 5) |> Map.put("query", 5)))

      assert refused(conflicting) == [
               "offers.capabilities[0].command: is invalid",
               "offers.capabilities[0].command: only one of command, query or record, " <>
                 "not command and query",
               "offers.capabilities[0].query: is invalid"
             ]
    end

    test "conflicting declarations say nothing of the name" do
      first = ["offers", "capabilities", Access.at(0)]

      for {command, other} <- [{"flag_entry", "query"}, {"", "query"}, {"flag_entry", "record"}] do
        conflicting =
          update_in(
            fixture(),
            first,
            &(&1 |> Map.put("command", command) |> Map.put(other, "something_else"))
          )

        assert refused(conflicting) == [
                 "offers.capabilities[0].command: only one of command, query or record, " <>
                   "not command and #{other}"
               ]
      end
    end

    test "a v1 manifest still offers commands only" do
      v1 =
        @v1
        |> File.read!()
        |> Jason.decode!()
        |> update_in(["capabilities", Access.at(0)], &Map.put(&1, "query", "entries"))

      assert {:error, messages} = v1 |> Jason.encode!() |> Manifest.parse()
      assert "capabilities[0]: \"query\" is not a field of ehos.manifest/v1" in messages
    end

    test "an unknown field is refused at any level, as a field of ehos.manifest/v2" do
      assert refused(Map.put(fixture(), "capabilities", [])) == [
               "\"capabilities\" is not a field of ehos.manifest/v2"
             ]

      assert refused(put_in(fixture(), ["offers", "queries"], [])) == [
               "offers: \"queries\" is not a field of ehos.manifest/v2"
             ]

      assert refused(put_in(fixture(), ["offers", "roles", Access.at(0), "inherits"], "x")) == [
               "offers.roles[0]: \"inherits\" is not a field of ehos.manifest/v2"
             ]
    end

    test "the application is refused as v1's is" do
      assert "application: is the platform's own namespace" in refused(
               Map.put(fixture(), "application", "ehos")
             )
    end

    # needs, serves and health reach ehos.yaml's schema already decoded, past the bounds its file
    # reader keeps. A reason about an entry of a list finds it by its index, so 256k entries, each
    # wrong, took over eight minutes; 90k unknown keys took a second and a half.
    test "a list of more than 256 entries, a mapping of more than 256 keys, or nesting past 16 levels, is refused whole, with no reason for each" do
      entries = List.duplicate(1, div(Manifest.max_bytes(), 2) - 1_000)
      keys = Map.new(1..90_000, &{"k#{&1}", 1})

      for {document, reason} <- [
            {Map.put(fixture(), "serves", entries), "serves: lists more than 256 entries"},
            {put_in(fixture(), ["needs", "database", "migrate"], entries),
             "needs.database.migrate: lists more than 256 entries"},
            {Map.update!(fixture(), "health", &Map.merge(&1, keys)),
             "health: holds more than 256 keys"},
            {put_in(fixture(), ["health", "ready"], Enum.reduce(1..20, 1, &[&1, &2])),
             "health.ready[1][1][1][1][1][1][1][1][1][1][1][1][1][1]: nests deeper than 16 levels"}
          ] do
        encoded = Jason.encode!(document)
        assert byte_size(encoded) <= Manifest.max_bytes()

        # About 4 million, most of them to decode the document.
        {reductions, result} = Reductions.counted(fn -> Manifest.parse(encoded) end)
        assert result == {:error, [reason]}
        assert reductions < 20_000_000, "#{reason}: #{reductions} reductions"
      end

      assert length(refused(Map.put(fixture(), "serves", List.duplicate(1, 256)))) == 50 + 1
    end

    test "a document whose schema names no version is read as v1, and told every version" do
      assert ("schema: must be ehos.manifest/v1 or ehos.manifest/v2 or ehos.manifest/v3 or " <>
                "ehos.manifest/v4 or ehos.manifest/v5 or ehos.manifest/v6 or ehos.manifest/v7 or " <>
                "ehos.manifest/v8 or ehos.manifest/v9 or ehos.manifest/v10 or " <>
                "ehos.manifest/v11") in refused(Map.put(fixture(), "schema", "ehos.manifest/v12"))
    end
  end

  # D-75: a label is one line of at most 256 characters, with no control or format character.
  describe "labels" do
    test "a label of 256 characters is kept, and one of 257 refused, for a capability and a role" do
      for {path, at} <- [
            {["offers", "capabilities", Access.at(0)], "offers.capabilities[0]"},
            {["offers", "roles", Access.at(0)], "offers.roles[0]"}
          ] do
        # Counted as a person sees them: "ą" is two bytes, one character.
        assert {:ok, _} = parse(put_in(fixture(), path ++ ["label"], String.duplicate("ą", 256)))

        assert refused(put_in(fixture(), path ++ ["label"], String.duplicate("ą", 257))) == [
                 "#{at}.label: should be at most 256 character(s)"
               ]
      end
    end

    test "a label holding a control or format character is refused" do
      for {path, at} <- [
            {["offers", "capabilities", Access.at(0)], "offers.capabilities[0]"},
            {["offers", "roles", Access.at(0)], "offers.roles[0]"}
          ],
          hidden <- [
            "\u202E",
            "\u2066",
            "\u200B",
            "\u200D",
            "\n",
            "\t",
            "\u0007",
            "\u2028",
            "\u2029",
            "\uE000",
            # Characters a font may draw as nothing: variation selectors, which can carry any
            # bytes after one character, a grapheme joiner and a Hangul filler (D-220).
            "\uFE00",
            "\u{E0100}",
            "\u034F",
            "\u3164",
            # The emoji's selector where it draws nothing: repeated, or after a space.
            "\u2764\uFE0F\uFE0F",
            " \uFE0F"
          ] do
        assert refused(put_in(fixture(), path ++ ["label"], "Lista" <> hidden <> "komputerów")) ==
                 [
                   "#{at}.label: must hold no control, format, separator or private-use character, " <>
                     "and none a font may draw as nothing, such as a line break, a direction mark " <>
                     "or a variation selector"
                 ]
      end
    end

    test "a label is counted as a person sees it, and bounded in bytes too" do
      path = ["offers", "capabilities", Access.at(0)] ++ ["label"]

      # "a" and a combining ogonek are one character a person sees, of two code points.
      assert {:ok, _} = parse(put_in(fixture(), path, String.duplicate("a\u0328", 256)))

      # A thumbs-up with a skin tone is one character of eight bytes: 256 of them are kept.
      assert {:ok, _} =
               parse(put_in(fixture(), path, String.duplicate("\u{1F44D}\u{1F3FD}", 256)))

      # One character a person sees, built of a thousand combining marks.
      assert refused(put_in(fixture(), path, "a" <> String.duplicate("\u0301", 1100))) == [
               "offers.capabilities[0].label: should be at most 2048 byte(s)"
             ]
    end

    test "a label in any script, with an emoji, its selector or a code point not yet assigned, is kept" do
      for label <- [
            "Komputer zgubiony albo skradziony",
            "Список компьютеров",
            "在庫一覧",
            "Wydaj 💻",
            "Wydaj ❤\uFE0F",
            "Wydaj \u0378"
          ] do
        assert {:ok, _} =
                 parse(
                   put_in(fixture(), ["offers", "capabilities", Access.at(0)] ++ ["label"], label)
                 )
      end
    end
  end

  describe "ehos.manifest/v3 (D-81)" do
    @describetag evidence: "D-81"

    defp v3(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})

    test "takes an ehos.yaml/v3 with needs.people, which v2 refuses" do
      people = put_in(fixture(), ["needs"], Map.put(fixture()["needs"] || %{}, "people", "read"))

      assert {:ok, parsed} = parse(v3(people))
      assert parsed.manifest.runtime.people == :read
      assert parsed.manifest.runtime.version == "ehos.yaml/v3"

      assert refused(Map.put(people, "ehos_yaml", "ehos.yaml/v3")) == [
               "ehos_yaml: must be a version of ehos.yaml ehos.manifest/v2 takes: ehos.yaml/v1, " <>
                 "ehos.yaml/v2"
             ]
    end

    test "takes every older ehos.yaml as v2 does" do
      for version <- ~w(ehos.yaml/v1 ehos.yaml/v2) do
        fixture =
          fixture() |> Map.put("schema", "ehos.manifest/v3") |> Map.put("ehos_yaml", version)

        fixture = if version == "ehos.yaml/v1", do: Map.delete(fixture, "sign_in"), else: fixture
        assert {:ok, _parsed} = parse(fixture), version
      end
    end

    test "every version from v2 on takes queries and recordings, as D-73 says of v2" do
      for schema <- V2.schemas() do
        query = %{
          "name" => "ledger.entries",
          "query" => "entries",
          "label" => "Entries",
          "principals" => ["human"]
        }

        document =
          fixture()
          |> Map.put("schema", schema)
          |> update_in(["offers", "capabilities"], &[query | &1])

        assert {:ok, _parsed} = parse(document), schema
      end
    end

    test "needs.people is in the manifest's digest and not in its authority form" do
      {:ok, without} = parse(v3(fixture()))
      people = put_in(fixture(), ["needs"], Map.put(fixture()["needs"] || %{}, "people", "read"))
      {:ok, with} = parse(v3(people))

      refute with.digest == without.digest
      assert with.authority_digest == without.authority_digest
      refute Map.has_key?(with.authority["needs"] || %{}, "people")
    end
  end

  describe "ehos.manifest/v11 (D-259)" do
    @describetag evidence: "D-259"

    defp v11(people) do
      fixture()
      |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
      |> then(&if(people, do: put_in(&1, ["needs", "people"], people), else: &1))
    end

    test "takes an ehos.yaml/v9 with the parts of needs.people, which v10 refuses" do
      asked = v11(%{"list" => "application", "capabilities" => "check"})

      assert parsed(asked).manifest.runtime.people ==
               %EhosYaml.People{list: :application, capabilities: :check}

      assert ["ehos_yaml: must be a version of ehos.yaml ehos.manifest/v10 takes: " <> _] =
               refused(Map.put(asked, "schema", "ehos.manifest/v10"))
    end

    test "takes what v10 takes: every older ehos.yaml, grant rules and events" do
      assert V2.ehos_yamls("ehos.manifest/v11") ==
               V2.ehos_yamls("ehos.manifest/v10") ++ ["ehos.yaml/v9"]

      [first | rest] = fixture()["offers"]["roles"]

      document =
        nil
        |> v11()
        |> put_in(["offers", "roles"], [Map.put(first, "may_grant", [hd(rest)["name"]]) | rest])
        |> put_in(["offers", "publishes"], [])

      assert [%{may_grant: [_role]} | _] = parsed(document).manifest.offers.roles
    end

    test "what it asks of people is in the manifest's digest and not in its authority form" do
      manifests =
        for people <- [
              nil,
              %{"list" => "company"},
              %{"list" => "application"},
              %{"list" => "application", "capabilities" => "check"}
            ],
            do: parsed(v11(people))

      assert manifests |> Enum.map(& &1.digest) |> Enum.uniq() |> length() == 4
      assert [_one] = manifests |> Enum.map(& &1.authority_digest) |> Enum.uniq()
    end
  end

  describe "ehos.manifest/v4 (D-98)" do
    @describetag evidence: "D-98"

    defp v4(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v4", "ehos_yaml" => "ehos.yaml/v4"})

    defp seeded(fixture),
      do: put_in(fixture, ["needs", "database", "seed"], ["/app/bin/seed", "--profile"])

    test "takes an ehos.yaml/v4 with needs.database.seed, which v2 and v3 refuse" do
      assert {:ok, parsed} = parse(v4(seeded(fixture())))
      assert parsed.manifest.runtime.database.seed == ["/app/bin/seed", "--profile"]
      assert parsed.manifest.runtime.database.migrate == ["/app/bin/migrate"]
      assert parsed.manifest.runtime.version == "ehos.yaml/v4"

      for schema <- ~w(ehos.manifest/v2 ehos.manifest/v3) do
        document =
          seeded(fixture()) |> Map.put("schema", schema) |> Map.put("ehos_yaml", "ehos.yaml/v4")

        assert [message] = refused(document), schema
        assert message =~ "ehos_yaml: must be a version of ehos.yaml #{schema} takes"
      end
    end

    test "a seed in an older ehos.yaml is refused as a key it does not have" do
      document =
        seeded(fixture())
        |> Map.put("schema", "ehos.manifest/v4")
        |> Map.put("ehos_yaml", "ehos.yaml/v3")

      assert Enum.any?(refused(document), &(&1 =~ "seed"))
    end

    test "takes every older ehos.yaml as v3 does" do
      for version <- ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3) do
        fixture =
          fixture() |> Map.put("schema", "ehos.manifest/v4") |> Map.put("ehos_yaml", version)

        fixture = if version == "ehos.yaml/v1", do: Map.delete(fixture, "sign_in"), else: fixture
        assert {:ok, parsed} = parse(fixture), version
        assert parsed.manifest.runtime.database.seed == [], version
      end
    end

    test "needs.database.seed is in the manifest's digest and not in its authority form" do
      {:ok, without} = parse(v4(fixture()))
      {:ok, with} = parse(v4(seeded(fixture())))

      refute with.digest == without.digest
      assert with.authority_digest == without.authority_digest
    end
  end

  describe "ehos.manifest/v5 (D-112)" do
    @describetag evidence: "D-112"

    defp v5(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v5", "ehos_yaml" => "ehos.yaml/v4"})

    defp ruled(fixture, rule),
      do: put_in(fixture, ["offers", "roles", Access.at(1), "may_grant"], rule)

    test "a role may name the other roles of its manifest it may grant" do
      assert {:ok, parsed} = parse(v5(ruled(fixture(), ["ledger.auditor"])))

      clerk = Enum.find(parsed.manifest.offers.roles, &(&1.name == "ledger.clerk"))
      assert clerk.may_grant == ["ledger.auditor"]

      assert %{"name" => "ledger.clerk", "may_grant" => ["ledger.auditor"]} =
               Enum.find(parsed.authority["roles"], &(&1["name"] == "ledger.clerk"))
    end

    test "is refused in an earlier version, as a key it does not have" do
      for schema <- ~w(ehos.manifest/v2 ehos.manifest/v3 ehos.manifest/v4) do
        document = fixture() |> ruled(["ledger.auditor"]) |> Map.put("schema", schema)

        assert ~s(offers.roles[1]: "may_grant" is not a field of #{schema}) in refused(document),
               schema
      end
    end

    test "names only other roles the manifest declares, each once" do
      for {rule, reason} <- [
            {["ledger.clerk"], "names the role itself"},
            {["ledger.owner"],
             "names ledger.owner, which this manifest does not declare as a role"},
            {["ehos.administrator"],
             "names ehos.administrator, which this manifest does not declare as a role"},
            {["payroll.clerk"],
             "names payroll.clerk, which this manifest does not declare as a role"},
            {["ledger.auditor", "ledger.auditor"], "lists ledger.auditor twice"},
            {["ledger.auditor", nil], "must not contain null"}
          ] do
        assert "offers.roles[1].may_grant: #{reason}" in refused(v5(ruled(fixture(), rule))),
               inspect(rule)
      end
    end

    test "refuses rules that lead back to a role, and takes a chain that does not" do
      owner = %{
        "name" => "ledger.owner",
        "label" => "Owner",
        "capabilities" => ["ledger.record_entry"]
      }

      with_owner = fn rules ->
        fixture()
        |> update_in(["offers", "roles"], &(&1 ++ [owner]))
        |> then(fn document ->
          Enum.reduce(rules, document, fn {index, rule}, document ->
            put_in(document, ["offers", "roles", Access.at(index), "may_grant"], rule)
          end)
        end)
        |> v5()
      end

      # auditor (0), clerk (1), owner (2): owner → clerk → auditor is a chain.
      assert {:ok, _parsed} =
               parse(with_owner.(%{2 => ["ledger.clerk"], 1 => ["ledger.auditor"]}))

      # owner leads into the cycle and is not on it, so only auditor and clerk are refused.
      assert refused(
               with_owner.(%{
                 0 => ["ledger.clerk"],
                 1 => ["ledger.auditor"],
                 2 => ["ledger.clerk"]
               })
             ) == [
               "offers.roles[0].may_grant: is on a cycle of grant rules with ledger.clerk",
               "offers.roles[1].may_grant: is on a cycle of grant rules with ledger.auditor"
             ]

      three =
        refused(
          with_owner.(%{2 => ["ledger.clerk"], 1 => ["ledger.auditor"], 0 => ["ledger.owner"]})
        )

      assert ("offers.roles[2].may_grant: is on a cycle of grant rules with ledger.auditor, " <>
                "ledger.clerk") in three

      assert length(three) == 3
    end

    # A ring of thousands of roles is refused with about the work it takes to read, 8 million
    # reductions, each refusal naming a few of the others and how many more there are.
    test "names at most three others on a cycle, and how many more" do
      count = 5000
      name = &"ledger.r#{&1}"

      roles =
        for index <- 1..count do
          %{
            "name" => name.(index),
            "label" => "R",
            "capabilities" => ["ledger.record_entry"],
            "may_grant" => [name.(rem(index, count) + 1)]
          }
        end

      document = fixture() |> put_in(["offers", "roles"], roles) |> v5()
      {reductions, reasons} = Reductions.counted(fn -> refused(document) end)

      assert ("offers.roles[0].may_grant: is on a cycle of grant rules with ledger.r10, " <>
                "ledger.r100, ledger.r1000 and 4996 more") in reasons

      assert reductions < 40_000_000, "took #{reductions} reductions"
    end

    test "a manifest without a rule keeps its digests, and an empty rule is none" do
      {:ok, v4} = parse(Map.put(fixture(), "schema", "ehos.manifest/v4"))
      {:ok, without} = parse(v5(fixture()))
      {:ok, empty} = parse(v5(ruled(fixture(), [])))

      assert without.authority_digest == v4.authority_digest
      assert empty.digest == without.digest
    end

    test "a rule is part of the authority form, so adding one changes the authority digest" do
      {:ok, without} = parse(v5(fixture()))
      {:ok, with} = parse(v5(ruled(fixture(), ["ledger.auditor"])))

      refute with.authority_digest == without.authority_digest
    end
  end

  describe "ehos.manifest/v6 (D-135)" do
    @describetag evidence: "D-135"

    defp v6(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})

    defp reaching(fixture, egress), do: put_in(fixture, ["needs", "egress"], egress)

    @registry %{"host" => "registry.example.org"}
    @test_registry %{"host" => "test.registry.example.org", "port" => 8443}

    test "takes an ehos.yaml/v5 with needs.egress, which v2 to v5 refuse" do
      assert {:ok, parsed} = parse(v6(reaching(fixture(), [@registry, @test_registry])))
      assert parsed.manifest.runtime.version == "ehos.yaml/v5"

      assert parsed.manifest.runtime.egress == [
               %EhosYaml.Egress{host: "registry.example.org", port: 443},
               %EhosYaml.Egress{host: "test.registry.example.org", port: 8443}
             ]

      for schema <- ~w(ehos.manifest/v2 ehos.manifest/v3 ehos.manifest/v4 ehos.manifest/v5) do
        document =
          fixture()
          |> reaching([@registry])
          |> Map.put("schema", schema)
          |> Map.put("ehos_yaml", "ehos.yaml/v5")

        assert [message] = refused(document), schema
        assert message =~ "ehos_yaml: must be a version of ehos.yaml #{schema} takes"
      end
    end

    test "egress in an older ehos.yaml is refused as a key it does not have, and v6 takes it" do
      document =
        fixture()
        |> reaching([@registry])
        |> Map.put("schema", "ehos.manifest/v6")
        |> Map.put("ehos_yaml", "ehos.yaml/v4")

      assert Enum.any?(refused(document), &(&1 =~ "egress"))

      for version <- ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4) do
        fixture =
          fixture() |> Map.put("schema", "ehos.manifest/v6") |> Map.put("ehos_yaml", version)

        fixture = if version == "ehos.yaml/v1", do: Map.delete(fixture, "sign_in"), else: fixture
        assert {:ok, parsed} = parse(fixture), version
        assert parsed.manifest.runtime.egress == [], version
      end
    end

    test "an address, a pattern or a host named twice is refused at its path" do
      for {egress, reason} <- [
            {[%{"host" => "203.0.113.7"}], "needs.egress[0].host: must be a host's DNS name"},
            {[%{"host" => "*.example.org"}], "needs.egress[0].host: must be a host's DNS name"},
            {[@registry, Map.put(@registry, "port", 443)],
             "needs.egress[1]: names registry.example.org on port 443, as needs.egress[0] does"}
          ] do
        assert [message] = refused(v6(reaching(fixture(), egress)))
        assert String.starts_with?(message, reason), message
      end
    end

    test "the hosts are authority: two manifests differing only in a host have different authority digests" do
      {:ok, none} = parse(v6(fixture()))
      {:ok, one} = parse(v6(reaching(fixture(), [@registry])))
      {:ok, other} = parse(v6(reaching(fixture(), [%{"host" => "other.example.org"}])))
      {:ok, other_port} = parse(v6(reaching(fixture(), [Map.put(@registry, "port", 8443)])))

      digests = Enum.map([none, one, other, other_port], & &1.authority_digest)
      assert digests == Enum.uniq(digests)

      assert one.authority["needs"] == %{
               "egress" => [%{"host" => "registry.example.org", "port" => 443}]
             }

      refute Map.has_key?(none.authority, "needs")
    end

    test "the review names a host added and removed, and a port written 443.0 as 443" do
      {:ok, old} = parse(v6(reaching(fixture(), [%{"host" => "old.example.org"}, @registry])))

      {:ok, new} =
        ~s({"host": "registry.example.org", "port": 443.0})
        |> Jason.decode!()
        |> then(&v6(reaching(fixture(), [&1, @test_registry])))
        |> Jason.encode!()
        |> Manifest.parse()

      assert new.manifest.needs["egress"] |> hd() |> Map.fetch!("port") |> is_float()
      assert new.authority["needs"]["egress"] |> hd() |> Map.fetch!("port") |> is_integer()

      assert %{
               egress_added: ["test.registry.example.org:8443"],
               egress_removed: ["old.example.org:443"]
             } = Ehos.Applications.diff(old.authority, new.authority)
    end

    test "the review lists the hosts by host and then port, as every record does" do
      {:ok, none} = parse(v6(fixture()))

      {:ok, two} =
        parse(
          v6(
            reaching(fixture(), [
              %{"host" => "a.example.org", "port" => 10_443},
              %{"host" => "a.example.org"}
            ])
          )
        )

      assert Ehos.Applications.diff(none.authority, two.authority).egress_added ==
               ["a.example.org:443", "a.example.org:10443"]

      assert Ehos.Applications.diff(two.authority, none.authority).egress_removed ==
               ["a.example.org:443", "a.example.org:10443"]
    end

    test "a manifest without hosts keeps v5's digest of authority, and an empty list is none" do
      {:ok, v5} = parse(Map.put(fixture(), "schema", "ehos.manifest/v5"))
      {:ok, without} = parse(v6(fixture()))
      {:ok, empty} = parse(v6(reaching(fixture(), [])))

      assert without.authority_digest == v5.authority_digest
      assert empty.authority_digest == without.authority_digest
    end

    test "the order of the hosts and a port of 443 written out change neither digest's authority" do
      {:ok, written} = parse(v6(reaching(fixture(), [@test_registry, @registry])))
      {:ok, sorted} = parse(v6(reaching(fixture(), [@registry, @test_registry])))
      {:ok, explicit} = parse(v6(reaching(fixture(), [Map.put(@registry, "port", 443)])))
      {:ok, implicit} = parse(v6(reaching(fixture(), [@registry])))

      assert written.digest == sorted.digest
      assert written.authority_digest == sorted.authority_digest

      assert Jason.decode!(written.canonical)["needs"]["egress"] == [@registry, @test_registry]
      refute explicit.digest == implicit.digest
      assert explicit.authority_digest == implicit.authority_digest
      assert Manifest.authority_form(Jason.decode!(written.canonical)) == written.authority
    end
  end

  describe "ehos.manifest/v7 (D-140)" do
    @describetag evidence: "D-140"

    defp v7(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})

    defp mailing(fixture, mail), do: put_in(fixture, ["needs", "mail"], mail)

    @internal %{"level" => "internal", "reply_domains" => ["reply.office.example.org"]}

    test "takes an ehos.yaml/v6 with needs.mail, which v2 to v6 refuse" do
      assert {:ok, parsed} = parse(v7(mailing(fixture(), @internal)))
      assert parsed.manifest.runtime.version == "ehos.yaml/v6"

      assert parsed.manifest.runtime.mail == %EhosYaml.Mail{
               level: :internal,
               reply_domains: ["reply.office.example.org"]
             }

      for schema <- ~w(ehos.manifest/v2 ehos.manifest/v3 ehos.manifest/v4 ehos.manifest/v5
                       ehos.manifest/v6) do
        document =
          fixture()
          |> mailing(@internal)
          |> Map.put("schema", schema)
          |> Map.put("ehos_yaml", "ehos.yaml/v6")

        assert [message] = refused(document), schema
        assert message =~ "ehos_yaml: must be a version of ehos.yaml #{schema} takes"
      end

      older =
        fixture()
        |> mailing(@internal)
        |> Map.put("schema", "ehos.manifest/v7")
        |> Map.put("ehos_yaml", "ehos.yaml/v5")

      assert Enum.any?(refused(older), &(&1 =~ "mail"))
    end

    test "mail is not authority: a level or a domain changes the manifest digest and not the authority digest" do
      {:ok, none} = parse(v7(fixture()))
      {:ok, internal} = parse(v7(mailing(fixture(), @internal)))
      {:ok, external} = parse(v7(mailing(fixture(), %{@internal | "level" => "external"})))

      {:ok, other_domain} =
        parse(v7(mailing(fixture(), %{@internal | "reply_domains" => ["r.example.org"]})))

      digests = Enum.map([none, internal, external, other_domain], & &1.digest)
      assert digests == Enum.uniq(digests)

      assert [none.authority_digest] ==
               Enum.uniq(Enum.map([internal, external, other_domain], & &1.authority_digest))

      refute Map.has_key?(internal.authority, "needs")
    end

    test "the reply domains are a set: their order makes no new version" do
      {:ok, ab} =
        parse(
          v7(
            mailing(fixture(), %{@internal | "reply_domains" => ~w(a.example.org b.example.org)})
          )
        )

      {:ok, ba} =
        parse(
          v7(
            mailing(fixture(), %{@internal | "reply_domains" => ~w(b.example.org a.example.org)})
          )
        )

      assert ab.digest == ba.digest
    end
  end

  describe "ehos.manifest/v8 (D-143)" do
    @describetag evidence: "D-143"

    defp v8(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})

    defp computing(fixture, compute), do: put_in(fixture, ["needs", "compute"], compute)

    @compute %{"cpu" => "250m", "memory" => "1Gi"}

    test "takes an ehos.yaml/v7 with needs.compute, which v2 to v7 refuse" do
      assert {:ok, parsed} = parse(v8(computing(fixture(), @compute)))
      assert parsed.manifest.runtime.version == "ehos.yaml/v7"
      assert parsed.manifest.runtime.compute == %EhosYaml.Compute{cpu: "250m", memory: "1Gi"}

      for schema <- ~w(ehos.manifest/v2 ehos.manifest/v3 ehos.manifest/v4 ehos.manifest/v5
                       ehos.manifest/v6 ehos.manifest/v7) do
        document =
          fixture()
          |> computing(@compute)
          |> Map.put("schema", schema)
          |> Map.put("ehos_yaml", "ehos.yaml/v7")

        assert [message] = refused(document), schema
        assert message =~ "ehos_yaml: must be a version of ehos.yaml #{schema} takes"
      end

      older =
        fixture()
        |> computing(@compute)
        |> Map.put("schema", "ehos.manifest/v8")
        |> Map.put("ehos_yaml", "ehos.yaml/v6")

      assert Enum.any?(refused(older), &(&1 =~ "compute"))
    end

    test "compute is not authority: a value changes the manifest digest and not the authority digest" do
      {:ok, none} = parse(v8(fixture()))
      {:ok, quarter} = parse(v8(computing(fixture(), @compute)))
      {:ok, more} = parse(v8(computing(fixture(), %{@compute | "memory" => "2Gi"})))
      {:ok, written} = parse(v8(computing(fixture(), %{@compute | "memory" => "1024Mi"})))

      digests = Enum.map([none, quarter, more, written], & &1.digest)
      assert digests == Enum.uniq(digests)

      assert [none.authority_digest] ==
               Enum.uniq(Enum.map([quarter, more, written], & &1.authority_digest))

      refute Map.has_key?(quarter.authority, "needs")
    end
  end

  describe "ehos.manifest/v9 (D-175)" do
    @describetag evidence: "D-175"

    defp v9(fixture),
      do: Map.merge(fixture, %{"schema" => "ehos.manifest/v9", "ehos_yaml" => "ehos.yaml/v8"})

    defp service do
      %{
        "schema" => "ehos.manifest/v9",
        "ehos_yaml" => "ehos.yaml/v8",
        "kind" => "service",
        "application" => "invoice-pdf",
        "serves" => [%{"name" => "http", "port" => 8080}],
        "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
      }
    end

    test "a utility service offers no capability and no role, and its authority form is empty" do
      parsed = parsed(service())

      assert Manifest.kind(parsed.manifest) == :service
      assert parsed.manifest.runtime.kind == :service

      assert parsed.authority == %{
               "application" => "invoice-pdf",
               "capabilities" => [],
               "roles" => []
             }

      assert parsed.authority_digest ==
               Manifest.digest(~s({"application":"invoice-pdf","capabilities":[],"roles":[]}))

      assert parsed.canonical ==
               ~s({"application":"invoice-pdf","ehos_yaml":"ehos.yaml/v8",) <>
                 ~s("health":{"live":"/live","port":8081,"ready":"/ready"},"kind":"service",) <>
                 ~s("schema":"ehos.manifest/v9","serves":[{"name":"http","port":8080}]})
    end

    test "only a utility service's canonical form may have no offers" do
      canonical = fixture() |> v9() |> parsed() |> Map.fetch!(:canonical) |> Jason.decode!()

      assert_raise FunctionClauseError, fn ->
        Manifest.authority_form(Map.delete(canonical, "offers"))
      end
    end

    test "an empty offers, or offers of empty lists, is the version that leaves it out" do
      digests =
        for offers <- [%{}, %{"capabilities" => []}, %{"capabilities" => [], "roles" => []}],
            do: parsed(Map.put(service(), "offers", offers)).digest

      assert Enum.uniq(digests) == [parsed(service()).digest]
    end

    test "a utility service that offers a capability or a role, or names a contract, is refused" do
      capability = %{
        "name" => "invoice-pdf.convert",
        "command" => "convert",
        "label" => "Convert",
        "principals" => ["human"]
      }

      role = %{"name" => "invoice-pdf.user", "label" => "User", "capabilities" => []}
      contract = %{"name" => "invoices.pdf", "version" => "1.0.0", "digest" => "sha256:00"}

      assert refused(Map.put(service(), "offers", %{"capabilities" => [capability]})) == [
               "offers.capabilities: is not for a utility service, which offers no capability: " <>
                 "remove it"
             ]

      assert refused(Map.put(service(), "offers", %{"roles" => [role]})) == [
               "offers.roles: is not for a utility service, which offers no role: remove it"
             ]

      assert refused(Map.put(service(), "contracts", [contract])) == [
               "contracts: is not for a utility service, which has no contract: remove it"
             ]
    end

    test "a manifest that offers nothing is refused unless it says kind: service" do
      for kind <- [nil, "application"] do
        document =
          if kind, do: Map.put(service(), "kind", kind), else: Map.delete(service(), "kind")

        assert refused(document) == [
                 "offers: is required: the capabilities and roles the application offers. " <>
                   "A utility service, which offers none, says kind: service"
               ]
      end
    end

    test "an application's v9 keeps every rule of v8, and may say kind: application" do
      application = v9(fixture())
      assert Manifest.kind(parsed(application).manifest) == :application

      written = parsed(Map.put(application, "kind", "application"))
      assert written.digest != parsed(application).digest
      assert written.authority_digest == parsed(application).authority_digest
      assert written.authority_digest == parsed(fixture()).authority_digest

      assert refused(put_in(application, ["offers", "roles"], [])) == [
               "offers.roles: must declare at least one role"
             ]
    end

    test "kind is a field of v9 alone, and only an ehos.yaml/v8 has it" do
      for schema <- ~w(ehos.manifest/v2 ehos.manifest/v5 ehos.manifest/v8) do
        document = fixture() |> Map.put("schema", schema) |> Map.put("kind", "application")
        assert ~s("kind" is not a field of #{schema}) in refused(document), schema
      end

      older =
        fixture() |> v9() |> Map.merge(%{"ehos_yaml" => "ehos.yaml/v7", "kind" => "service"})

      assert Enum.any?(refused(older), &(&1 =~ "kind"))
    end

    test "needs.services lists utility services by name, and never the manifest's own application" do
      asking =
        fixture()
        |> v9()
        |> put_in(["needs", "services"], [%{"name" => "invoice-pdf"}])

      assert [%EhosYaml.Service{name: "invoice-pdf"}] = parsed(asking).manifest.runtime.services
      refute Map.has_key?(parsed(asking).authority, "needs")
      assert parsed(asking).authority_digest == parsed(v9(fixture())).authority_digest

      own = put_in(asking, ["needs", "services"], [%{"name" => "ledger"}])

      assert refused(own) == [
               "needs.services[0].name: is the application this file names, and an " <>
                 "application is not a utility service"
             ]
    end

    test "a utility service's file rules hold in its manifest, with no second reason for application" do
      assert refused(put_in(service(), ["needs"], %{"mail" => %{"level" => "internal"}})) == [
               "needs.mail: is not for a utility service, which sends no mail through EHOS: " <>
                 "remove it"
             ]

      assert refused(Map.put(service(), "application", "Invoice")) == [
               "application: must be lowercase letters, digits and dashes, starting with a letter"
             ]
    end
  end
end
