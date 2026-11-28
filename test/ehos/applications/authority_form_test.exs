defmodule Ehos.Applications.AuthorityFormTest do
  # D-76's confirmation: the authority digest covers only what a review can show.
  use ExUnit.Case, async: true

  alias Ehos.Applications
  alias Ehos.Applications.Manifest
  alias Ehos.Applications.Manifest.V2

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
      capability_changes() ++
        role_changes() ++
        [{{:manifest, "contracts"}, Map.put(read(@v2), "contracts", @contracts)}] ++
        egress_changes() ++ event_changes()

    valid =
      for {field, change} <- changes,
          {:ok, parsed} <- [Manifest.parse(Jason.encode!(change))],
          do: {field, parsed}

    # Each field is changed in at least one valid way, so none is skipped by being refused.
    assert valid |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() ==
             changes |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort()

    for {field, to} <- valid, to.authority_digest != original.authority_digest do
      diff = Applications.diff(original.authority, to.authority)
      described = Applications.described_diff(original.authority, to.authority)

      assert diff != unchanged or described.redescribed != [],
             "#{inspect(field)} moved the authority digest but the review shows nothing"
    end
  end

  # The keys of `needs` marked as authority are in the form too, and each is in the test above:
  # `egress` (D-135), which the review shows as hosts added and removed, and `subscribes` (D-41),
  # which it shows as names subscribed to added and removed.
  test "egress and subscribes are the keys of needs that are authority" do
    assert V2.authority_needs() == ["egress", "subscribes"]
  end

  # Each key of each capability changed in each way that can be valid, each declaration turned into
  # another kind, and the capability renamed, its name and its command together, as a role names it.
  defp capability_changes do
    document = read(@v2)
    capabilities = document["offers"]["capabilities"]

    for {capability, index} <- Enum.with_index(capabilities),
        key <- Map.keys(capability) ++ ~w(query record),
        change <- changes(document, index, capability, key) do
      {{:capability, key}, change}
    end
  end

  defp changes(document, index, capability, key) when key in ~w(name command) do
    renamed = %{
      capability
      | "name" => capability["name"] <> "_x",
        "command" => capability["command"] <> "_x"
    }

    roles =
      for role <- document["offers"]["roles"],
          do: Map.update!(role, "capabilities", &rename(&1, capability["name"], renamed["name"]))

    [
      document
      |> put_in(["offers", "capabilities", Access.at(index)], renamed)
      |> put_in(["offers", "roles"], roles)
    ]
  end

  defp changes(document, index, capability, key) do
    for value <- variants(key, capability) do
      replaced =
        if key in ~w(query record) do
          capability |> Map.delete("command") |> Map.put(key, value)
        else
          Map.put(capability, key, value)
        end

      put_in(document, ["offers", "capabilities", Access.at(index)], replaced)
    end
  end

  defp rename(names, from, to), do: Enum.map(names, &if(&1 == from, do: to, else: &1))

  defp role_changes do
    document = read(@v2)

    for {role, index} <- Enum.with_index(document["offers"]["roles"]),
        {key, value} <- [
          {"label", role["label"] <> " (renamed)"},
          {"capabilities", ["ledger.flag_entry", "ledger.record_entry"]},
          {"name", role["name"] <> "_x"}
        ] do
      {{:role, key}, put_in(document, ["offers", "roles", Access.at(index), key], value)}
    end
  end

  defp variants("principals", _capability), do: [["agent"], ["agent", "human"]]
  defp variants(key, capability) when key in ~w(query record), do: [capability["command"]]
  defp variants(key, capability), do: [capability[key] <> "_x", capability[key] <> " changed"]

  # D-135: the fixture with hosts outside the installation, as an ehos.manifest/v6 may name them.
  defp egress_changes do
    v6 = Map.merge(read(@v2), %{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})

    for egress <- [
          [%{"host" => "registry.example.org"}],
          [%{"host" => "registry.example.org", "port" => 8443}],
          [%{"host" => "registry.example.org"}, %{"host" => "other.example.org"}]
        ],
        do: {{:needs, "egress"}, put_in(v6, ["needs", "egress"], egress)}
  end

  # D-41: an ehos.manifest/v10 that publishes and subscribes, against the fixture, which names
  # neither, and against itself with one of its parts changed.
  defp event_changes do
    v10 = Map.put(read(@v2), "schema", "ehos.manifest/v10")

    publication = %{
      "name" => "ledger.entry_recorded.v1",
      "fields" => [%{"name" => "entry_id", "type" => "id"}],
      "idempotent_on" => ["entry_id"]
    }

    subscription = %{
      "name" => "billing.invoice_issued.v1",
      "consumers" => ["ledger.entries:inbox:invoice_issued"]
    }

    [
      {{:offers, "publishes"}, put_in(v10, ["offers", "publishes"], [publication])},
      {{:publication, "fields"},
       put_in(v10, ["offers", "publishes"], [
         %{publication | "fields" => [%{"name" => "entry_id", "type" => "string"}]}
       ])},
      {{:publication, "idempotent_on"},
       put_in(v10, ["offers", "publishes"], [Map.delete(publication, "idempotent_on")])},
      {{:needs, "subscribes"}, put_in(v10, ["needs", "subscribes"], [subscription])}
    ]
  end
end
