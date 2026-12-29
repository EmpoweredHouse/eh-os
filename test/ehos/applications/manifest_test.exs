defmodule Ehos.Applications.ManifestTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.Manifest
  alias Ehos.Applications.Manifest.Strict
  alias Ehos.Reductions

  @moduletag evidence: "D-38"

  @fixture "test/support/fixtures/manifests/office.json"

  defp fixture, do: @fixture |> File.read!() |> Jason.decode!()
  defp parse(document) when is_map(document), do: document |> Jason.encode!() |> Manifest.parse()

  defp refused(document) do
    assert {:error, messages} = parse(document)
    messages
  end

  describe "test/apps/ledger's manifest, test/support/fixtures/manifests/ledger.json" do
    # Written by hand for test/apps/ledger before `mix ehos_contract.manifest` existed: one role per
    # actor of Ledger.Domain, holding the one command that actor is named in `by:` for. Kept as
    # this ehos.manifest/v1; its `process` names one the contract no longer declares (#1853).
    test "is valid, and gives each of its two roles one capability of its own" do
      {:ok, parsed} =
        "test/support/fixtures/manifests/ledger.json" |> File.read!() |> Manifest.parse()

      assert parsed.manifest.application == "ledger"

      assert Map.new(parsed.manifest.roles, &{&1.name, &1.capabilities}) == %{
               "ledger.clerk" => ["ledger.record_entry"],
               "ledger.auditor" => ["ledger.flag_entry"]
             }
    end
  end

  describe "the canonical form and the digest" do
    test "are pinned for the fixture, so a change in their rules or in jcs fails here" do
      {:ok, parsed} = @fixture |> File.read!() |> Manifest.parse()

      assert parsed.canonical ==
               ~s({"application":"office","capabilities":[{"command":"open_month",) <>
                 ~s("label":"Otwarcie miesiąca księgowego","name":"office.open_month",) <>
                 ~s("principals":["human"],"process":"accounting_month"},) <>
                 ~s({"command":"retrigger_verification","label":"Ponowienie weryfikacji rejestrowej",) <>
                 ~s("name":"office.retrigger_verification","principals":["human"],) <>
                 ~s("process":"accounting_month"}],"roles":[{"capabilities":["office.open_month",) <>
                 ~s("office.retrigger_verification"],"label":"Księgowa","name":"office.accountant"}],) <>
                 ~s("schema":"ehos.manifest/v1"})

      assert parsed.digest ==
               "sha256:a8ce33a9d0a6ff5cb6689822ab233a75de16b53c1f9ec0ec714b00481ffec7c1"
    end

    test "do not depend on the order of declarations, keys or formatting" do
      manifest = fixture()

      reordered =
        manifest
        |> Map.update!("capabilities", &Enum.reverse/1)
        |> update_in(["roles", Access.at(0), "capabilities"], &Enum.reverse/1)

      {:ok, original} = parse(manifest)
      {:ok, pretty} = manifest |> Jason.encode!(pretty: true) |> Manifest.parse()
      {:ok, shuffled} = parse(reordered)

      assert pretty.digest == original.digest
      assert shuffled.digest == original.digest
    end

    test "leave out an optional field that is missing, null or empty" do
      {:ok, bare} = parse(fixture())
      {:ok, nulls} = parse(Map.merge(fixture(), %{"engine" => nil, "contracts" => []}))

      assert nulls.digest == bare.digest
    end

    test "change with any name, label or role's capabilities" do
      {:ok, original} = parse(fixture())

      for changed <- [
            put_in(fixture(), ["roles", Access.at(0), "label"], "Accountant"),
            put_in(fixture(), ["capabilities", Access.at(0), "label"], "Open the month"),
            put_in(fixture(), ["roles", Access.at(0), "capabilities"], ["office.open_month"])
          ] do
        {:ok, parsed} = parse(changed)
        refute parsed.digest == original.digest
      end
    end

    test "cover the engine and the contracts when they are given" do
      {:ok, bare} = parse(fixture())

      {:ok, generated} =
        parse(
          Map.merge(fixture(), %{
            "engine" => %{"name" => "eh_os_contract", "version" => "0.2.1"},
            "contracts" => [
              %{"name" => "AccountingMonth", "version" => "a1b2c3", "digest" => "0123456789ab"}
            ]
          })
        )

      refute generated.digest == bare.digest
      assert generated.canonical =~ ~s("engine":{"name":"eh_os_contract","version":"0.2.1"})
    end
  end

  describe "validation" do
    @describetag evidence: "D-32"

    test "a role that names a capability the manifest does not declare is refused" do
      document =
        put_in(fixture(), ["roles", Access.at(0), "capabilities"], ["office.close_year"])

      assert "roles[0].capabilities: names office.close_year, which this manifest does not declare" in refused(
               document
             )
    end

    test "a capability outside the application's namespace is refused (C-2)" do
      document =
        put_in(fixture(), ["capabilities", Access.at(0), "name"], "sales.open_month")

      assert "capabilities[0].name: must be office.open_month: the application's namespace and the command" in refused(
               document
             )

      document = put_in(fixture(), ["roles", Access.at(0), "name"], "sales.accountant")
      assert Enum.any?(refused(document), &(&1 =~ "roles[0].name: must be office.<name>"))
    end

    @tag evidence: "FM-21"
    test "a NUL anywhere, in a key or a value, refuses the whole manifest by a reason that quotes nothing" do
      nul = "x\u0000"

      for document <- [
            put_in(fixture(), ["capabilities", Access.at(0), "principals"], [nul]),
            put_in(fixture(), ["roles", Access.at(0), "capabilities"], [nul]),
            put_in(fixture(), ["roles", Access.at(0), "label"], nul),
            put_in(fixture(), ["capabilities", Access.at(0), nul], true)
          ] do
        assert refused(document) == [
                 "the manifest holds a NUL character (\\u0000), which EHOS cannot store"
               ]
      end
    end

    test "an unknown field is refused at any level, by name" do
      assert "\"approved\" is not a field of ehos.manifest/v1" in refused(
               Map.put(fixture(), "approved", true)
             )

      assert "capabilities[1]: \"grants\" is not a field of ehos.manifest/v1" in refused(
               put_in(fixture(), ["capabilities", Access.at(1), "grants"], ["everything"])
             )

      assert "roles[0]: \"inherits\" is not a field of ehos.manifest/v1" in refused(
               put_in(fixture(), ["roles", Access.at(0), "inherits"], "ehos.administrator")
             )
    end

    test "the platform's namespace, and a name that is not a DNS label, are refused" do
      assert "application: is the platform's own namespace" in refused(
               Map.put(fixture(), "application", "ehos")
             )

      for name <- ["OfficeApp", "1tax", "the_office", "tax-", String.duplicate("a", 64)] do
        assert Enum.any?(
                 refused(Map.put(fixture(), "application", name)),
                 &(&1 =~ "application:")
               ),
               "#{inspect(name)} was accepted"
      end
    end

    @tag evidence: "D-48"
    test "a command, a role's name after its namespace or a principal kind over 63 characters is refused" do
      long = String.duplicate("a", 64)

      command =
        fixture()
        |> put_in(["capabilities", Access.at(0), "command"], long)
        |> put_in(["capabilities", Access.at(0), "name"], "office.#{long}")
        |> put_in(["roles", Access.at(0), "capabilities"], ["office.#{long}"])

      assert refused(command) == ["capabilities[0].command: should be at most 63 character(s)"]

      role = put_in(fixture(), ["roles", Access.at(0), "name"], "office.#{long}")
      assert refused(role) == ["roles[0].name: must be at most 63 characters after office."]

      principal = put_in(fixture(), ["capabilities", Access.at(0), "principals"], [long])

      assert refused(principal) == [
               "capabilities[0].principals: has a kind longer than 63 characters"
             ]
    end

    @tag evidence: "D-48"
    test "a name both too long and badly formed gets one reason, and a long command is not repeated" do
      upper = String.duplicate("A", 64)
      lower = String.duplicate("a", 64)

      assert refused(put_in(fixture(), ["capabilities", Access.at(0), "command"], upper)) == [
               "capabilities[0].command: must be lowercase letters, digits and underscores, starting with a letter"
             ]

      assert refused(put_in(fixture(), ["capabilities", Access.at(0), "command"], lower)) == [
               "capabilities[0].command: should be at most 63 character(s)"
             ]

      assert refused(put_in(fixture(), ["roles", Access.at(0), "name"], "office.#{upper}")) ==
               [
                 "roles[0].name: must be office.<name>, in lowercase letters, digits and underscores"
               ]

      assert refused(Map.put(fixture(), "application", lower)) == [
               "application: should be at most 63 character(s)"
             ]

      assert refused(Map.put(fixture(), "application", upper)) == [
               "application: must be lowercase letters, digits and dashes, starting with a letter"
             ]

      assert refused(put_in(fixture(), ["capabilities", Access.at(0), "principals"], [upper])) ==
               ["capabilities[0].principals: #{upper} is not a principal kind"]
    end

    @tag evidence: "D-48"
    test "every name at 63 characters is accepted" do
      name = String.duplicate("a", 63)
      application = String.duplicate("t", 63)

      document =
        fixture()
        |> put_in(["capabilities", Access.at(0), "command"], name)
        |> put_in(["capabilities", Access.at(0), "name"], "office.#{name}")
        |> put_in(["capabilities", Access.at(0), "principals"], [name])
        |> put_in(["roles", Access.at(0), "name"], "office.#{name}")
        |> put_in(["roles", Access.at(0), "capabilities"], ["office.#{name}"])
        |> Ehos.AuthorityFixtures.rename_manifest(application)

      assert {:ok, parsed} = parse(document)
      assert "#{application}.#{name}" in Enum.map(parsed.manifest.roles, & &1.name)
    end

    test "a manifest needs a capability and a role, and a role needs a capability" do
      assert "capabilities: must declare at least one capability" in refused(
               Map.put(fixture(), "capabilities", [])
             )

      assert "roles: must declare at least one role" in refused(Map.put(fixture(), "roles", []))

      assert "roles[0].capabilities: should have at least 1 item(s)" in refused(
               put_in(fixture(), ["roles", Access.at(0), "capabilities"], [])
             )

      assert "capabilities: must declare at least one capability" in refused(
               Map.delete(fixture(), "capabilities")
             )
    end

    test "nothing is listed twice" do
      manifest = fixture()
      twice = Map.update!(manifest, "capabilities", &(&1 ++ [hd(&1)]))
      assert "capabilities: lists office.open_month twice" in refused(twice)

      role_twice = Map.update!(manifest, "roles", &(&1 ++ &1))
      assert "roles: lists office.accountant twice" in refused(role_twice)

      capability_twice =
        update_in(manifest, ["roles", Access.at(0), "capabilities"], &(&1 ++ &1))

      assert Enum.any?(
               refused(capability_twice),
               &(&1 =~ "roles[0].capabilities: lists office.open_month twice")
             )
    end

    test "the schema version, required fields and types are checked" do
      assert ("schema: must be ehos.manifest/v1 or ehos.manifest/v2 or ehos.manifest/v3 or " <>
                "ehos.manifest/v4 or ehos.manifest/v5 or ehos.manifest/v6 or ehos.manifest/v7 or " <>
                "ehos.manifest/v8 or ehos.manifest/v9 or ehos.manifest/v10 or " <>
                "ehos.manifest/v11") in refused(Map.put(fixture(), "schema", "ehos.manifest/v12"))

      assert "capabilities[0].label: can't be blank" in refused(
               update_in(fixture(), ["capabilities", Access.at(0)], &Map.delete(&1, "label"))
             )

      assert "capabilities[0].principals: is invalid" in refused(
               put_in(fixture(), ["capabilities", Access.at(0), "principals"], "human")
             )

      assert "capabilities[0].principals: Human is not a principal kind" in refused(
               put_in(fixture(), ["capabilities", Access.at(0), "principals"], ["Human"])
             )
    end

    test "a list in place of a declaration is refused, not raised" do
      for field <- ~w(capabilities roles contracts) do
        assert "#{field}: is invalid" in refused(Map.put(fixture(), field, [[]])),
               "#{field} was not refused"
      end
    end

    test "declarations are an array and the engine an object, not the other way round" do
      for field <- ~w(capabilities roles contracts), value <- [%{}, %{"0" => []}] do
        assert "#{field}: is invalid" in refused(Map.put(fixture(), field, value)),
               "#{field} was not refused as #{inspect(value)}"
      end

      indexed = Map.update!(fixture(), "roles", fn [role] -> %{"0" => role} end)
      assert "roles: is invalid" in refused(indexed)

      assert "engine: is invalid" in refused(Map.put(fixture(), "engine", []))
    end

    test "null in a list of strings is refused once, not raised" do
      principals = put_in(fixture(), ["capabilities", Access.at(0), "principals"], [nil, nil])
      assert ["capabilities[0].principals: must not contain null"] == refused(principals)

      capabilities = put_in(fixture(), ["roles", Access.at(0), "capabilities"], [nil, nil])
      assert ["roles[0].capabilities: must not contain null"] == refused(capabilities)
    end

    test "a document that is not a JSON object, or is too large, is refused" do
      assert {:error, ["the manifest is not JSON: " <> _]} = Manifest.parse("{not json")
      assert Manifest.parse("[]") == {:error, ["the manifest must be a JSON object"]}

      too_large = String.duplicate(" ", Manifest.max_bytes() + 1)

      assert Manifest.parse(too_large) ==
               {:error, ["the manifest is 1048577 bytes; at most 1048576 are accepted"]}
    end
  end

  describe "a document crafted to be expensive" do
    # Anyone with a credential for EHOS can send one, before any capability is checked.

    defp capability(i),
      do: %{"name" => "t.c#{i}", "command" => "c#{i}", "label" => "l", "principals" => ["human"]}

    defp crafted(capabilities, named) do
      document = %{
        "schema" => "ehos.manifest/v1",
        "application" => "t",
        "capabilities" => Enum.map(1..capabilities, &capability/1),
        "roles" => [%{"name" => "t.r", "label" => "r", "capabilities" => named}]
      }

      encoded = Jason.encode!(document)
      assert byte_size(encoded) <= Manifest.max_bytes()
      encoded
    end

    defp crafted_offer(capability) do
      document =
        Jason.encode!(%{
          "schema" => "ehos.manifest/v11",
          "application" => "t",
          "offers" => %{"capabilities" => [capability]}
        })

      assert byte_size(document) <= Manifest.max_bytes()
      document
    end

    test "is validated with work that grows with its size, not with its size squared" do
      # As many capabilities as a list may have, and a role naming as many that are not among them.
      most = Strict.max_entries()
      document = crafted(most, Enum.map(1..most, &"t.u#{&1}"))

      {reductions, {:error, _messages}} = Reductions.counted(fn -> Manifest.parse(document) end)
      assert reductions < 4_000_000, "took #{reductions} reductions"
    end

    # #61: each wrong entry of a list costs a changeset and its reasons, so a 1 MiB document of `{}`
    # took gigabytes, more than the governance plane's pod has.
    test "with a list or an object longer than an application declares is refused by its length, none of it cast" do
      empty = List.duplicate(%{}, div(Manifest.max_bytes(), 3) - 100)
      keys = Map.new(1..90_000, &{"k#{&1}", 1})
      count = length(empty)

      for {fields, reason} <- [
            {%{"capabilities" => empty}, "capabilities: lists #{count} entries; at most 1000"},
            {%{"roles" => empty}, "roles: lists #{count} entries; at most 1000"},
            {%{"contracts" => empty}, "contracts: lists #{count} entries; at most 1000"},
            {%{"schema" => "ehos.manifest/v11", "offers" => %{"capabilities" => empty}},
             "offers.capabilities: lists #{count} entries; at most 1000"},
            {%{"roles" => [%{"capabilities" => Enum.map(1..1001, &"t.c#{&1}")}]},
             "roles[0].capabilities: lists 1001 entries; at most 1000"},
            {%{"capabilities" => [%{"principals" => List.duplicate("human", 33)}]},
             "capabilities[0].principals: lists 33 entries; at most 32"},
            {%{"capabilities" => [%{}, keys]}, "capabilities[1]: has 90000 fields; at most 32"},
            {keys, "the manifest has 90002 fields; at most 32"}
          ] do
        document =
          Jason.encode!(
            Map.merge(%{"schema" => "ehos.manifest/v1", "application" => "t"}, fields)
          )

        assert byte_size(document) <= Manifest.max_bytes()

        {reductions, result} = Reductions.counted(fn -> Manifest.parse(document) end)
        assert result == {:error, [reason <> " are accepted"]}
        assert reductions < 10_000_000, "#{reason}: #{reductions} reductions"
      end
    end

    # A path that held the document's own key for each value under it took 1.2 GB and 5 s.
    test "with a key as long as half the document is refused for the first value past a bound" do
      key = String.duplicate("k", 400_000)
      wide = List.duplicate(Map.new(1..33, &{"#{&1}", 0}), 500)
      zeros = List.duplicate(0, 1000)
      cut = String.duplicate("k", 63) <> "…"

      wide_lists = crafted_offer(%{key => List.duplicate(wide, 4)})
      zero_lists = crafted_offer(%{key => List.duplicate(zeros, 250)})

      {wide_us, wide_result} = :timer.tc(fn -> Manifest.parse(wide_lists) end)
      {zeros_us, zeros_result} = :timer.tc(fn -> Manifest.parse(zero_lists) end)

      assert wide_result ==
               {:error,
                [
                  ~s(offers.capabilities[0]["#{cut}"][0][0]: has 33 fields; at most 32 are accepted)
                ]}

      assert {:error, reasons} = zeros_result
      assert Enum.all?(reasons, &(String.length(&1) <= Manifest.max_message_length()))

      # Milliseconds without the copies, and more than the bound with them.
      assert wide_us + zeros_us < 2_500_000, "took #{wide_us} and #{zeros_us} µs"
    end

    test "lists the first reasons it is refused, sorted, and counts the rest" do
      max = Manifest.max_messages()
      named = Enum.map(1..Strict.max_entries(), &"u#{&1}")

      assert {:error, messages} = Manifest.parse(crafted(1, named))
      assert length(messages) == max + 1

      {listed, [rest]} = Enum.split(messages, max)
      assert listed == Enum.sort(listed)
      assert hd(listed) == "roles[0].capabilities: names u1, which this manifest does not declare"
      assert rest == "and #{Strict.max_entries() - max} more reasons, not listed"
    end

    test "lists every reason when there are no more than that, and counts one more as one" do
      named = Enum.map(1..Manifest.max_messages(), &"u#{&1}")

      assert {:error, messages} = Manifest.parse(crafted(1, named))
      assert length(messages) == Manifest.max_messages()
      refute Enum.any?(messages, &(&1 =~ "not listed"))

      assert {:error, messages} = Manifest.parse(crafted(1, ["u0" | named]))
      assert List.last(messages) == "and 1 more reason, not listed"
    end

    test "cuts a reason that quotes a long string, so the refusal is not as large as the document" do
      long = String.duplicate("é", 200_000)
      document = crafted(1, [long, long])

      assert {:error, messages} = Manifest.parse(document)
      assert length(messages) == 3

      for message <- messages do
        assert length(String.codepoints(message)) == Manifest.max_message_length()
        assert String.ends_with?(message, "…")
      end

      assert Enum.any?(messages, &String.starts_with?(&1, "roles[0].capabilities: names éé"))

      prefix = "roles[0].capabilities: names "
      suffix = ", which this manifest does not declare"
      exact = String.duplicate("é", Manifest.max_message_length() - 67)
      assert String.length(prefix <> exact <> suffix) == Manifest.max_message_length()
      assert {:error, [prefix <> exact <> suffix]} == Manifest.parse(crafted(1, [exact]))

      assert {:error, [cut]} = Manifest.parse(crafted(1, ["é" <> exact]))
      assert cut == prefix <> "é" <> exact <> String.slice(suffix, 0, 36) <> "…"
    end

    test "cuts a reason from the JSON decoder, which quotes the token it stopped at" do
      assert {:error, [reason]} = Manifest.parse(String.duplicate("1", 100_000) <> "x")
      assert "the manifest is not JSON: " <> _ = reason
      assert length(String.codepoints(reason)) == Manifest.max_message_length()
    end

    test "quoting a placeholder is refused like any other name, not taken for one" do
      for name <- ["%{zqxjkvw}", "%{count}"] do
        document = put_in(fixture(), ["roles", Access.at(0), "capabilities"], [name])

        assert "roles[0].capabilities: names #{name}, which this manifest does not declare" in refused(
                 document
               )
      end
    end
  end

  test "the examples in docs/manifest.md are the fixtures, and are valid" do
    page = File.read!("docs/manifest.md")

    [[_, service], [_, publishes], [_, subscribes], [_, v1], [_, v2]] =
      Regex.scan(~r/```json\n(.*?)\n```/s, page)

    # D-41: the two keys the v10 section shows, each in a manifest of the application it names.
    for {application, keys} <- [{"clinic", publishes}, {"billing", subscribes}] do
      document =
        "test/support/fixtures/manifests/ledger.v2.json"
        |> File.read!()
        |> String.replace("ledger", application)
        |> Jason.decode!()
        |> Map.put("schema", "ehos.manifest/v10")

      merged =
        Map.merge(document, Jason.decode!(keys), fn _key, ours, theirs ->
          Map.merge(ours, theirs)
        end)

      assert {:ok, _parsed} = merged |> Jason.encode!() |> Manifest.parse()
    end

    # D-175: the utility service's manifest that the v9 section shows, with the authority form it
    # says it has.
    assert {:ok, parsed} = Manifest.parse(service)

    assert page =~ "`#{Jcs.encode(parsed.authority)}`"

    assert Jason.decode!(v1) == fixture()
    assert {:ok, parsed} = Manifest.parse(v1)
    assert page =~ "Its digest is `#{parsed.digest}`."

    assert v2 <> "\n" == File.read!("test/support/fixtures/manifests/ledger.v2.json")
    assert {:ok, parsed} = Manifest.parse(v2)

    assert page =~
             "Its digest is `#{parsed.digest}`, and its\nauthority digest is `#{parsed.authority_digest}`"
  end

  # D-75: a label is one line of at most 256 characters, with no control or format character.
  describe "labels" do
    test "a label of 256 characters is kept, and one of 257 refused, for a capability and a role" do
      for {path, at} <- [
            {["capabilities", Access.at(0)], "capabilities[0]"},
            {["roles", Access.at(0)], "roles[0]"}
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
            {["capabilities", Access.at(0)], "capabilities[0]"},
            {["roles", Access.at(0)], "roles[0]"}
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
      path = ["capabilities", Access.at(0)] ++ ["label"]

      # "a" and a combining ogonek are one character a person sees, of two code points.
      assert {:ok, _} = parse(put_in(fixture(), path, String.duplicate("a\u0328", 256)))

      # A thumbs-up with a skin tone is one character of eight bytes: 256 of them are kept.
      assert {:ok, _} =
               parse(put_in(fixture(), path, String.duplicate("\u{1F44D}\u{1F3FD}", 256)))

      # One character a person sees, built of a thousand combining marks.
      assert refused(put_in(fixture(), path, "a" <> String.duplicate("\u0301", 1100))) == [
               "capabilities[0].label: should be at most 2048 byte(s)"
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
                 parse(put_in(fixture(), ["capabilities", Access.at(0)] ++ ["label"], label))
      end
    end
  end
end
