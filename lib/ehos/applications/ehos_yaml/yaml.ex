defmodule Ehos.Applications.EhosYaml.Yaml do
  @moduledoc false
  # D-51: `ehos.yaml` is read into JSON's data model before its schema sees it, and whatever JSON
  # cannot say is refused: an anchor or an alias, a tag, a directive, a duplicate key, a key that is
  # not a string, a second document, a number JSON cannot hold. YAML 1.2's core schema resolves
  # plain scalars, so `yes` and `on` are strings, as they are to an editor's YAML language server.
  #
  # yamerl reads twice: its parser's tokens show anchors, aliases, tags and directives, which its
  # tree no longer does, and its detailed tree keeps every key of a mapping with its line.

  alias Ehos.Applications.EhosYaml.Path

  @type error :: %{path: Path.t(), line: pos_integer() | nil, message: String.t()}
  @typedoc "The line each value is on, by its path: for a mapping's value, the line of its key."
  @type lines :: %{Path.t() => pos_integer()}

  @construction [:detailed_constr, {:schema, :core}, {:keep_duplicate_keys, true}]
  # The schema nests four levels deep. yamerl's work grows with the square of how deep a file
  # nests, so a deeper one is refused as its parser reaches the limit, before anything is built.
  @max_depth 16
  # yamerl holds back the tokens of a flow collection (`[…]`, `{…}`) until it has read the whole of
  # it, so the depth of those is bounded before it reads anything, by how many there may be: 64 KiB
  # of `[` took it more than a minute, and 256 nested take it milliseconds.
  @max_flow 256
  # The longest list the schema allows has 32 entries. A reason about an entry of a list finds it
  # by its index, so a list of tens of thousands, each entry wrong, cost seconds before this.
  @max_items 256
  # Whatever else makes yamerl work, such as one wide flow collection whose tokens it holds back
  # and copies for each one it adds (64 KiB of `[a: ,a: ,…]` took it 84 s), it may spend this much
  # time and memory, in a process of its own, and no more. An ehos.yaml takes it milliseconds.
  @budget_ms 1_000
  @max_heap_words 4_000_000
  @directives [:yamerl_yaml_directive, :yamerl_tag_directive, :yamerl_reserved_directive]
  @only_json "ehos.yaml holds only what JSON can"

  # A document already decoded, such as the keys of ehos.yaml a manifest carries, never passed
  # through this reader, so it is held here to the same bounds before its schema sees it: nesting
  # at most 16 levels, and no list of more than 256 entries, which is refused whole. A manifest
  # of 1 MiB whose `serves` held 256k entries, each wrong, took over eight minutes before this.
  # Nor is a mapping of more than 256 keys read, where a file's 64 KiB bound its keys: 90k unknown
  # keys, each a reason, took a second and a half.
  @spec within_bounds(term()) :: :ok | {:error, [error()]}
  def within_bounds(data) do
    case bounds(data, [], 1) do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp bounds(value, path, depth) when (is_list(value) or is_map(value)) and depth > @max_depth,
    do: [error(path, nil, "nests deeper than #{@max_depth} levels")]

  defp bounds(list, path, depth) when is_list(list) do
    # Counted without walking past the limit, so a long list costs no more than a short one.
    if Enum.count_until(list, @max_items + 1) > @max_items do
      [error(path, nil, "lists more than #{@max_items} entries")]
    else
      list
      |> Enum.with_index()
      |> Enum.flat_map(fn {item, index} -> bounds(item, path ++ [index], depth + 1) end)
    end
  end

  defp bounds(%{} = map, path, _depth) when map_size(map) > @max_items,
    do: [error(path, nil, "holds more than #{@max_items} keys")]

  defp bounds(%{} = map, path, depth),
    do: Enum.flat_map(map, fn {key, value} -> bounds(value, path ++ [key], depth + 1) end)

  defp bounds(_scalar, _path, _depth), do: []

  @spec decode(binary()) :: {:ok, term(), lines()} | {:error, [error()]}
  def decode(text) when is_binary(text) do
    with :ok <- readable(text), do: within_budget(fn -> parse(text) end)
  end

  defp parse(text) do
    with :ok <- plain(text),
         {:ok, root} <- construct(text) do
      data(root)
    end
  end

  # The parse runs in a process killed when it passes the budget. Whatever yamerl raises there, as
  # it does on a file that starts with `:`, is a file it cannot read.
  defp within_budget(parse) do
    caller = self()
    tag = make_ref()

    {pid, ref} =
      :erlang.spawn_opt(
        fn ->
          result =
            try do
              parse.()
            rescue
              _exception -> refuse(nil, "the file is not YAML that EHOS can read")
            end

          send(caller, {tag, result})
        end,
        [:monitor, max_heap_size: %{size: @max_heap_words, kill: true, error_logger: false}]
      )

    receive do
      {^tag, result} ->
        Process.demonitor(ref, [:flush])
        result

      {:DOWN, ^ref, :process, ^pid, _killed} ->
        refuse(nil, over_budget())
    after
      @budget_ms ->
        Process.exit(pid, :kill)
        Process.demonitor(ref, [:flush])

        # A result sent just before the kill is not left in the caller's mailbox.
        receive do
          {^tag, _result} -> :ok
        after
          0 -> :ok
        end

        refuse(nil, over_budget())
    end
  end

  defp over_budget,
    do: "the file takes more to parse than an ehos.yaml ever does; it is not read"

  # yamerl stops at a raw NUL with a function clause error, and reads bytes that are not UTF-8 as
  # Latin-1; both are refused before it reads anything.
  defp readable(text) do
    cond do
      not String.valid?(text) ->
        refuse(nil, "the file is not UTF-8 text")

      String.contains?(text, <<0>>) ->
        refuse(nil, nul())

      length(:binary.matches(text, ["[", "{"])) > @max_flow ->
        refuse(
          nil,
          "the file holds more than #{@max_flow} of [ and {, far more than ehos.yaml needs"
        )

      true ->
        :ok
    end
  end

  defp plain(text) do
    _ = :yamerl_parser.string(text, [{:token_fun, token_fun(0, 0)}])
    :ok
  catch
    {__MODULE__, error} -> {:error, [error]}
    {:yamerl_exception, errors} -> {:error, Enum.map(errors, &parsing_error/1)}
  end

  # The token function carries how deep the parser is and how many documents it has begun, so a
  # second document, or a collection past the limit, is refused as soon as the parser reaches it.
  defp token_fun(depth, documents), do: &{:ok, next(&1, depth, documents)}

  defp next({:yamerl_doc_start, line, _column, _version, _tags}, _depth, 1),
    do: throw_refusal(line, "the file holds more than one YAML document")

  defp next({:yamerl_doc_start, _line, _column, _version, _tags}, depth, documents),
    do: token_fun(depth, documents + 1)

  defp next({:yamerl_collection_start, line, _column, tag, _style, _kind}, depth, documents) do
    untagged(tag)

    if depth == @max_depth,
      do: throw_refusal(line, "nests deeper than #{@max_depth} levels"),
      else: token_fun(depth + 1, documents)
  end

  defp next({:yamerl_collection_end, _line, _column, _style, _kind}, depth, documents),
    do: token_fun(depth - 1, documents)

  defp next(token, depth, documents) do
    plain_token(token)
    token_fun(depth, documents)
  end

  defp plain_token({:yamerl_anchor, line, _column, name}),
    do: throw_refusal(line, "an anchor (&#{name}) is refused: #{@only_json}")

  defp plain_token({:yamerl_alias, line, _column, name}),
    do: throw_refusal(line, "an alias (*#{name}) is refused: #{@only_json}")

  defp plain_token(token) when elem(token, 0) in @directives,
    do: throw_refusal(elem(token, 1), "a directive is refused: ehos.yaml is YAML 1.2 as it is")

  defp plain_token({:yamerl_scalar, _line, _column, tag, _style, _substyle, _text}),
    do: untagged(tag)

  defp plain_token(_token), do: :ok

  # A node written without a tag has a non-specific one: `?` when plain, `!` when quoted.
  defp untagged({:yamerl_tag, _line, _column, {:non_specific, _}}), do: :ok

  defp untagged({:yamerl_tag, line, _column, uri}),
    do: throw_refusal(line, "a tag (#{uri}) is refused: #{@only_json}")

  # yamerl calls the token function for each token as it parses; throwing is how it stops.
  @spec throw_refusal(term(), String.t()) :: no_return()
  defp throw_refusal(line, message), do: throw({__MODULE__, error([], position(line), message)})

  defp parsing_error({:yamerl_parsing_error, _type, text, line, _column, _name, _token, _extra}),
    do: error([], position(line), "the file is not YAML: #{text}")

  defp construct(text) do
    case :yamerl_constr.string(text, @construction) do
      [] ->
        refuse(nil, "the file holds no YAML document")

      # A second document has been refused by the token function.
      [{:yamerl_doc, root}] ->
        {:ok, root}
    end
  catch
    {:yamerl_exception, errors} -> {:error, Enum.map(errors, &parsing_error/1)}
  end

  defp data(root) do
    {data, {lines, errors}} = node(root, [], at({%{}, []}, [], line(root)))

    case errors do
      [] -> {:ok, data, lines}
      errors -> {:error, Enum.reverse(errors)}
    end
  end

  defp node({:yamerl_map, _module, _tag, _position, pairs}, path, acc) do
    {entries, _seen, acc} =
      Enum.reduce(pairs, {[], %{}, acc}, fn {key, value}, state ->
        pair(key, value, path, state)
      end)

    {Map.new(entries), acc}
  end

  defp node({:yamerl_seq, _module, _tag, _position, _items, count} = seq, path, acc)
       when count > @max_items do
    # The line of the list's key, where there is one, as for every other reason.
    {lines, _errors} = acc

    {[],
     add(
       acc,
       error(path, Map.get(lines, path, line(seq)), "lists more than #{@max_items} entries")
     )}
  end

  defp node({:yamerl_seq, _module, _tag, _position, items, _count}, path, acc) do
    items
    |> Enum.with_index()
    |> Enum.map_reduce(acc, fn {item, index}, acc ->
      node(item, path ++ [index], at(acc, path ++ [index], line(item)))
    end)
  end

  defp node({:yamerl_str, _module, _tag, _position, chars} = str, path, acc) do
    string = List.to_string(chars)

    if String.contains?(string, <<0>>),
      do: {string, add(acc, error(path, line(str), nul()))},
      else: {string, acc}
  end

  defp node({:yamerl_null, _module, _tag, _position}, _path, acc), do: {nil, acc}

  defp node({kind, _module, _tag, _position, value}, _path, acc)
       when (kind == :yamerl_int and is_integer(value)) or
              (kind == :yamerl_float and is_float(value)) or
              (kind == :yamerl_bool and is_boolean(value)),
       do: {value, acc}

  # `.inf` and `.nan` are floats to YAML and nothing to JSON.
  defp node(other, path, acc),
    do: {nil, add(acc, error(path, line(other), "is a number JSON cannot hold"))}

  defp pair(
         {:yamerl_str, _module, _tag, _position, chars} = key,
         value,
         path,
         {entries, seen, acc}
       ) do
    name = List.to_string(chars)
    child = path ++ [name]

    cond do
      # A reason's path quotes its key, and is shown and sent where a NUL cannot be kept.
      String.contains?(name, <<0>>) ->
        {entries, seen, add(acc, error(path, line(key), "has a key that #{nul()}"))}

      Map.has_key?(seen, name) ->
        message = "is given twice in one mapping; the first is on line #{seen[name]}"
        {entries, seen, add(acc, error(child, line(key), message))}

      true ->
        {data, acc} = node(value, child, at(acc, child, line(key)))
        {[{name, data} | entries], Map.put(seen, name, line(key)), acc}
    end
  end

  defp pair(key, _value, path, {entries, seen, acc}),
    do: {entries, seen, add(acc, error(path, line(key), "has a key that is not a string"))}

  defp at(acc, _path, nil), do: acc
  defp at({lines, errors}, path, line), do: {Map.put(lines, path, line), errors}

  defp add({lines, errors}, error), do: {lines, [error | errors]}

  defp line(node) do
    case elem(node, 3) do
      position when is_list(position) -> position(Keyword.get(position, :line))
      _other -> nil
    end
  end

  defp position(line) when is_integer(line) and line > 0, do: line
  defp position(_line), do: nil

  defp nul, do: "holds a NUL character, which EHOS cannot store"

  defp refuse(line, message), do: {:error, [error([], line, message)]}

  defp error(path, line, message), do: %{path: path, line: line, message: message}
end
