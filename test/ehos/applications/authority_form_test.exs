defmodule Ehos.Applications.AuthorityFormTest do
  # D-76's confirmation: the authority digest covers only what a review can show.
  use ExUnit.Case, async: true

  alias Ehos.Applications
  alias Ehos.Applications.Manifest

  @moduletag evidence: "D-76"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"

  defp read(path), do: path |> File.read!() |> Jason.decode!()

  defp parse(document) do
    {:ok, parsed} = document |> Jason.encode!() |> Manifest.parse()
    parsed
  end

  @contracts [%{"name" => "ledger.entries", "version" => "3a084adae5da", "digest" => "sha256:0"}]

  test "a change to a capability's process or to the contracts alone keeps the authority digest" do
    for {path, capabilities} <- [{@v1, ["capabilities"]}, {@v2, ["offers", "capabilities"]}] do
      original = parse(read(path))

      for changed <- [
            put_in(read(path), capabilities ++ [Access.at(0), "process"], "ledger"),
            update_in(read(path), capabilities ++ [Access.at(1)], &Map.delete(&1, "process")),
            Map.put(read(path), "contracts", @contracts)
          ] do
        parsed = parse(changed)
        refute parsed.digest == original.digest, path
        assert parsed.authority_digest == original.authority_digest, path
      end
    end
  end

  # Every valid change of one field of the offers that moves the authority digest is one the review
  # shows: `diff/2` names it, or `described_diff/2` redescribes it. A field added to the authority
  # form that no review shows fails here, as `process` would have.
  test "every change that moves the authority digest is shown by the review" do
    original = parse(read(@v2))
    unchanged = Applications.diff(nil, %{"capabilities" => [], "roles" => []})

    changes =
      capability_changes() ++ role_changes() ++ [Map.put(read(@v2), "contracts", @contracts)]

    parsed =
      for change <- changes, {:ok, parsed} <- [Manifest.parse(Jason.encode!(change))], do: parsed

    # Most of them are valid, so the test is not vacuous.
    assert length(parsed) > 10

    for to <- parsed, to.authority_digest != original.authority_digest do
      diff = Applications.diff(original.authority, to.authority)
      described = Applications.described_diff(original.authority, to.authority)

      assert diff != unchanged or described.redescribed != [],
             "the authority digest moved but the review shows nothing: #{to.canonical}"
    end
  end

  # Each key of each capability changed in each way that can be valid, and each declaration turned
  # into another kind.
  defp capability_changes do
    document = read(@v2)
    capabilities = document["offers"]["capabilities"]

    for {capability, index} <- Enum.with_index(capabilities),
        key <- Map.keys(capability) ++ ~w(query record),
        value <- variants(key, capability) do
      replaced =
        if key in ~w(query record) do
          capability |> Map.delete("command") |> Map.put(key, value)
        else
          Map.put(capability, key, value)
        end

      put_in(document, ["offers", "capabilities", Access.at(index)], replaced)
    end
  end

  defp role_changes do
    document = read(@v2)

    for {role, index} <- Enum.with_index(document["offers"]["roles"]),
        {key, value} <- [
          {"label", role["label"] <> " (renamed)"},
          {"capabilities", ["ledger.flag_entry", "ledger.record_entry"]},
          {"name", role["name"] <> "_x"}
        ] do
      put_in(document, ["offers", "roles", Access.at(index), key], value)
    end
  end

  defp variants("principals", _capability), do: [["agent"], ["agent", "human"]]
  defp variants(key, capability) when key in ~w(query record), do: [capability["command"]]

  defp variants(key, capability) do
    case capability[key] do
      value when is_binary(value) -> [value <> "_x", value <> " changed"]
      _other -> []
    end
  end
end
