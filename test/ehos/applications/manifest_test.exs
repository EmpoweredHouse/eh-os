defmodule Ehos.Applications.ManifestTest do
  use ExUnit.Case, async: true

  alias Ehos.Applications.Manifest

  @moduletag evidence: "D-38"

  @fixture "test/support/fixtures/manifests/taxvision.json"

  defp fixture, do: @fixture |> File.read!() |> Jason.decode!()
  defp parse(document) when is_map(document), do: document |> Jason.encode!() |> Manifest.parse()

  defp refused(document) do
    assert {:error, messages} = parse(document)
    messages
  end

  describe "the closing test's manifest, test/support/fixtures/manifests/ledger.json" do
    # Written by hand for test/apps/ledger until ehos-contract generates manifests (its E10): one
    # role per actor of Ledger.Domain, holding the one command that actor is named in `by:` for.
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
               ~s({"application":"taxvision","capabilities":[{"command":"open_month",) <>
                 ~s("label":"Otwarcie miesiąca księgowego","name":"taxvision.open_month",) <>
                 ~s("principals":["human"],"process":"accounting_month"},) <>
                 ~s({"command":"retrigger_verification","label":"Ponowienie weryfikacji rejestrowej",) <>
                 ~s("name":"taxvision.retrigger_verification","principals":["human"],) <>
                 ~s("process":"accounting_month"}],"roles":[{"capabilities":["taxvision.open_month",) <>
                 ~s("taxvision.retrigger_verification"],"label":"Księgowa","name":"taxvision.accountant"}],) <>
                 ~s("schema":"ehos.manifest/v1"})

      assert parsed.digest ==
               "sha256:44724a0ab510fd27cfea9a20386ab729e9fb0c0733feb53bacdd93c66460af38"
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
            put_in(fixture(), ["roles", Access.at(0), "capabilities"], ["taxvision.open_month"])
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
        put_in(fixture(), ["roles", Access.at(0), "capabilities"], ["taxvision.close_year"])

      assert "roles[0].capabilities: names taxvision.close_year, which this manifest does not declare" in refused(
               document
             )
    end

    test "a capability outside the application's namespace is refused (C-2)" do
      document =
        put_in(fixture(), ["capabilities", Access.at(0), "name"], "sales.open_month")

      assert "capabilities[0].name: must be taxvision.open_month: the application's namespace and the command" in refused(
               document
             )

      document = put_in(fixture(), ["roles", Access.at(0), "name"], "sales.accountant")
      assert Enum.any?(refused(document), &(&1 =~ "roles[0].name: must be taxvision.<name>"))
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

      for name <- ["TaxVision", "1tax", "tax_vision", "tax-", String.duplicate("a", 64)] do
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
        |> put_in(["capabilities", Access.at(0), "name"], "taxvision.#{long}")
        |> put_in(["roles", Access.at(0), "capabilities"], ["taxvision.#{long}"])

      assert refused(command) == ["capabilities[0].command: should be at most 63 character(s)"]

      role = put_in(fixture(), ["roles", Access.at(0), "name"], "taxvision.#{long}")
      assert refused(role) == ["roles[0].name: must be at most 63 characters after taxvision."]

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

      assert refused(put_in(fixture(), ["roles", Access.at(0), "name"], "taxvision.#{upper}")) ==
               [
                 "roles[0].name: must be taxvision.<name>, in lowercase letters, digits and underscores"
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
        |> put_in(["capabilities", Access.at(0), "name"], "taxvision.#{name}")
        |> put_in(["capabilities", Access.at(0), "principals"], [name])
        |> put_in(["roles", Access.at(0), "name"], "taxvision.#{name}")
        |> put_in(["roles", Access.at(0), "capabilities"], ["taxvision.#{name}"])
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
      assert "capabilities: lists taxvision.open_month twice" in refused(twice)

      role_twice = Map.update!(manifest, "roles", &(&1 ++ &1))
      assert "roles: lists taxvision.accountant twice" in refused(role_twice)

      capability_twice =
        update_in(manifest, ["roles", Access.at(0), "capabilities"], &(&1 ++ &1))

      assert Enum.any?(
               refused(capability_twice),
               &(&1 =~ "roles[0].capabilities: lists taxvision.open_month twice")
             )
    end

    test "the schema version, required fields and types are checked" do
      assert "schema: must be ehos.manifest/v1" in refused(
               Map.put(fixture(), "schema", "ehos.manifest/v2")
             )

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

    test "a document that is not a JSON object, or is too large, is refused" do
      assert {:error, ["the manifest is not JSON: " <> _]} = Manifest.parse("{not json")
      assert {:error, ["the manifest must be a JSON object"]} = Manifest.parse("[]")

      too_large = String.duplicate(" ", Manifest.max_bytes() + 1)

      assert {:error, ["the manifest is 1048577 bytes; at most 1048576 are accepted"]} =
               Manifest.parse(too_large)
    end
  end

  test "the example in docs/manifest.md is the fixture, and is valid" do
    [_, example] = Regex.run(~r/```json\n(.*?)\n```/s, File.read!("docs/manifest.md"))

    assert Jason.decode!(example) == fixture()
    assert {:ok, parsed} = Manifest.parse(example)

    assert File.read!("docs/manifest.md") =~ "Its digest is `#{parsed.digest}`."
  end
end
