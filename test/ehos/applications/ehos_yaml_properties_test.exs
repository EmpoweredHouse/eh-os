defmodule Ehos.Applications.EhosYamlPropertiesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Health, Serve}

  @moduletag evidence: "D-51"

  describe "a file" do
    property "is read, or refused with reasons, whatever its bytes" do
      check all(text <- one_of([binary(), string(:printable), yaml_like()])) do
        assert_answer(EhosYaml.validate(text), 51)
      end
    end

    property "written as JSON is read as the same document already decoded" do
      check all(document <- one_of([document(), json()])) do
        assert without_lines(EhosYaml.validate(Jason.encode!(document))) ==
                 without_lines(EhosYaml.read(document))
      end
    end

    property "of the newest version reads into the model its keys say" do
      check all(serves <- serves(), health <- health(serves), application <- application()) do
        document =
          %{"schema" => EhosYaml.latest(), "serves" => serves, "health" => health}
          |> maybe_put("application", application)

        assert EhosYaml.validate(Jason.encode!(document)) ==
                 {:ok,
                  %EhosYaml{
                    version: EhosYaml.latest(),
                    application: application,
                    serves:
                      for(
                        serve <- serves,
                        do: %Serve{
                          name: serve["name"],
                          port: serve["port"],
                          public: Map.get(serve, "public", false)
                        }
                      ),
                    health: %Health{
                      port: health["port"],
                      ready: health["ready"],
                      live: health["live"]
                    }
                  }}
      end
    end
  end

  describe "a document already decoded" do
    property "is read, or refused with every reason, whatever JSON it is" do
      check all(document <- one_of([document(), json()])) do
        assert_answer(EhosYaml.read(document), :all)
      end
    end

    property "of an older version is converted to the newest, which reads into the same model" do
      check all(
              serves <- serves(),
              health <- health(serves),
              version <- member_of(EhosYaml.versions())
            ) do
        document = %{"schema" => version, "serves" => serves, "health" => health}
        {:ok, converted} = EhosYaml.converted(document)

        assert converted["schema"] == EhosYaml.latest()
        assert {:ok, model} = EhosYaml.read(document)
        assert EhosYaml.read(converted) == {:ok, %{model | version: EhosYaml.latest()}}
      end
    end
  end

  # An answer `validate/1` or `read/1` may give: a model, or reasons, each a path, a line or none,
  # and a message of at most 256 code points, at most `most` of them.
  defp assert_answer({:ok, %EhosYaml{}}, _most), do: :ok

  defp assert_answer({:error, [_ | _] = errors}, most) do
    assert most == :all or length(errors) <= most

    for error <- errors do
      assert %{path: path, line: line, message: message} = error
      assert is_binary(path)
      assert line == nil or (is_integer(line) and line > 0)
      assert String.valid?(message) and String.length(message) <= 256
    end
  end

  # A file's reasons carry the lines of its values, which a document decoded already has none of,
  # and are sorted by them.
  defp without_lines({:ok, model}), do: {:ok, model}

  defp without_lines({:error, errors}),
    do: {:error, errors |> Enum.map(&{&1.path, &1.message}) |> Enum.sort()}

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  # A document close to a valid one: the keys of the format, each with a value valid or not.
  defp document do
    fixed_map(%{
      "schema" => one_of([member_of(EhosYaml.versions()), string(:printable)]),
      "serves" => one_of([serves(), json()]),
      "health" => one_of([health([]), json()])
    })
  end

  defp application do
    one_of([constant(nil), map(string(?a..?z, min_length: 1, max_length: 20), &("a" <> &1))])
  end

  # Entries with unique names and ports, none the health port.
  defp serves do
    gen all(
          names <- uniq_list_of(serve_name(), max_length: 4),
          ports <- uniq_list_of(integer(1024..4000), length: length(names)),
          public <- list_of(member_of([true, false, nil]), length: length(names))
        ) do
      for {name, port, public} <- Enum.zip([names, ports, public]) do
        maybe_put(%{"name" => name, "port" => port}, "public", public)
      end
    end
  end

  defp serve_name, do: map(string(?a..?z, min_length: 1, max_length: 15), & &1)

  defp health(serves) do
    gen all(
          port <-
            filter(integer(4001..65_535), &(&1 not in Enum.map(serves, fn s -> s["port"] end))),
          ready <- path(),
          live <- path()
        ) do
      %{"port" => port, "ready" => ready, "live" => live}
    end
  end

  defp path, do: map(string(?!..?~, max_length: 40), &("/" <> &1))

  defp json do
    leaf = one_of([string(:printable), integer(), float(), boolean(), constant(nil)])

    tree(leaf, fn json ->
      one_of([
        list_of(json, max_length: 4),
        map_of(string(:printable, max_length: 10), json, max_length: 4)
      ])
    end)
  end

  # Text that YAML reads, with the constructs the reader refuses mixed in: anchors, tags,
  # directives, flow collections, odd numbers.
  defp yaml_like do
    gen all(
          lines <-
            list_of(
              member_of([
                "schema: ehos.yaml/v7",
                "schema: ehos.yaml/v1",
                "health:",
                "  port: 4001",
                "  ready: /ready",
                "  live: /live",
                "serves:",
                "  - name: web",
                "    port: 4000",
                "    public: true",
                "a: &x [1, 2]",
                "b: *x",
                "c: !!str 1",
                "%YAML 1.2",
                "---",
                "d: .inf",
                "e: {f: [g, {h: i}]}",
                "schema: ehos.yaml/v7",
                "? complex",
                ": key",
                "  - [",
                "\t- tab"
              ]),
              max_length: 12
            )
        ) do
      Enum.join(lines, "\n")
    end
  end
end
