defmodule Ehos.Licensing.FeaturesTest do
  # D-247 (#2700): the list of every Enterprise feature ever released, in
  # priv/licensing/features.json. Each entry reads, each that is not retired has its function in
  # Ehos.Licensing.Features, against main's copy the list only grows, and no name of it turns a
  # feature on from a setting.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.{Feature, Features}

  @moduletag evidence: "D-247"

  @file_path "priv/licensing/features.json"

  test "the release's file reads, and each entry that is not retired has its function" do
    entries = @file_path |> File.read!() |> Feature.parse!()

    assert Features.all() ==
             for(%{retired: false} = entry <- entries, do: Feature.new(entry))

    for entry <- entries do
      assert function_exported?(Features, String.to_atom(entry.name), 0) == not entry.retired,
             entry.name
    end
  end

  test "an entry is a name in lower snake case, a label, a record and whether it is retired" do
    json = ~s([
      {"name": "idp_sign_in", "label": "Sign-in through the company's identity provider",
       "record": "D-301", "retired": false},
      {"name": "old_reports", "label": "Old reports", "record": "D-302", "retired": true}
    ])

    assert Feature.parse!(json) == [
             %{
               name: "idp_sign_in",
               label: "Sign-in through the company's identity provider",
               record: "D-301",
               retired: false
             },
             %{name: "old_reports", label: "Old reports", record: "D-302", retired: true}
           ]

    assert %Feature{name: "idp_sign_in", label: "Sign-in through the company's identity provider"} =
             Feature.new(hd(Feature.parse!(json)))

    assert json |> Feature.parse!() |> hd() |> Feature.new() |> Feature.function() ==
             :idp_sign_in
  end

  test "a list with a name used twice, a name not in lower snake case or a missing field is refused" do
    entry = %{"name" => "audit_export", "label" => "Audit export", "record" => "D-303"}
    entry = Map.put(entry, "retired", false)

    refused = [
      {[entry, %{entry | "label" => "Another"}], "audit_export is listed twice"},
      {[%{entry | "name" => "Audit-Export"}], "Audit-Export is not a name in lower snake case"},
      {[%{entry | "name" => "audit__export"}], "audit__export is not a name in lower snake case"},
      {[%{entry | "name" => "all"}], "all is a function of Ehos.Licensing.Features"},
      {[%{entry | "label" => ""}], "audit_export has no label"},
      {[%{entry | "record" => "the ADR"}], "audit_export does not name a decision record (D-n)"},
      {[%{entry | "retired" => "no"}], "audit_export says neither true nor false for retired"},
      {[Map.put(entry, "price", 3)],
       "audit_export does not hold exactly name, label, record and retired"},
      {[Map.delete(entry, "retired")],
       "audit_export does not hold exactly name, label, record and retired"},
      {%{"features" => []}, "the list of features is not a JSON list of objects"}
    ]

    for {list, message} <- refused do
      assert_raise ArgumentError, "#{@file_path}: #{message}", fn ->
        list |> JSON.encode!() |> Feature.parse!()
      end
    end
  end

  # D-247: an entry is never removed, and only `retired` ever changes, from false to true.
  test "against main's file, entries are only added, and only retired changes, to true" do
    current = @file_path |> File.read!() |> Feature.parse!()

    case main_copy() do
      nil -> :ok
      previous -> assert changed(previous, current) == []
    end
  end

  test "the comparison names an entry removed, changed or brought back" do
    sso = %{name: "sso", label: "Sign-in", record: "D-301", retired: false}
    export = %{name: "export", label: "Export", record: "D-302", retired: true}

    assert changed([sso, export], [sso, export, %{sso | name: "added"}]) == []
    assert changed([sso], [%{sso | retired: true}]) == []

    assert changed([sso, export], [%{sso | label: "Single sign-on"}, %{export | retired: false}]) ==
             [{:changed, "sso"}, {:changed, "export"}]

    assert changed([sso, export], [export]) == [{:removed, "sso"}]
  end

  # D-247: only a signed license turns a feature on, never a setting of the application or a value
  # of the chart.
  test "no name of the list is in the application's settings or the chart's values" do
    names = @file_path |> File.read!() |> Feature.parse!() |> Enum.map(& &1.name)

    settings =
      Path.wildcard("config/*.exs") ++ Path.wildcard("deploy/charts/ehos/values*.yaml")

    assert named(names, settings) == []
  end

  test "the search of the settings finds a name as a word, and not inside another" do
    path = Path.join(System.tmp_dir!(), "features-#{System.unique_integer([:positive])}.exs")
    File.write!(path, ~s(config :ehos, features: ["sso"], sso_extra: true\n))
    on_exit(fn -> File.rm(path) end)

    assert named(["sso", "extra", "ss"], [path]) == [{"sso", path}]
  end

  defp changed(previous, current) do
    now = Map.new(current, &{&1.name, &1})

    Enum.flat_map(previous, &change(&1, Map.get(now, &1.name)))
  end

  defp change(entry, nil = _later), do: [{:removed, entry.name}]

  defp change(entry, later),
    do: if(later in [entry, %{entry | retired: true}], do: [], else: [{:changed, entry.name}])

  defp named(names, paths) do
    for path <- paths,
        content = File.read!(path),
        name <- names,
        Regex.match?(~r/(?<![A-Za-z0-9_])#{Regex.escape(name)}(?![A-Za-z0-9_])/, content),
        do: {name, path}
  end

  # main's copy, as Ehos.Licensing.KeysTest reads it: origin/main in a developer's checkout; in
  # CI's, which has two commits and no origin/main, the first parent of the commit checked out.
  # None while main has no such file.
  defp main_copy do
    base =
      if git(["rev-parse", "--verify", "--quiet", "origin/main^{commit}"]) == 0,
        do: "origin/main",
        else: "HEAD^1"

    cond do
      git(["cat-file", "-e", "#{base}:#{@file_path}"]) == 0 ->
        {content, 0} = System.cmd("git", ["show", "#{base}:#{@file_path}"])
        Feature.parse!(content)

      git(["rev-parse", "--verify", "--quiet", "#{base}^{commit}"]) == 0 ->
        nil

      true ->
        flunk("neither origin/main nor HEAD^1 is in this checkout: run git fetch origin main")
    end
  end

  defp git(args) do
    {_output, status} = System.cmd("git", args, stderr_to_stdout: true)
    status
  end
end
