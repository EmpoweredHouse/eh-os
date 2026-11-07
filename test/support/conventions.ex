defmodule Ehos.Conventions do
  @moduledoc """
  What `Ehos.ConventionsTest` reads to hold the rules of D-160 that a test can hold (#1362): the
  calls of eh-os's code that reach outside it, the web layer's calls into the database, and the
  calls of its tests that change a setting for every test running at the time.

  A module compiled from `lib/` is read in two parts. Its functions are read as the compiler
  expanded them, from its `debug_info`: an alias, an import or a capture already names the module
  it calls there, so `alias System, as: S` or `import System` hides nothing, and a comment or a
  string that names a function is not code. Its code that runs while it compiles (a module
  attribute's expression, an `if` around a `def`), of which `debug_info` keeps only the result, is
  read from its source, as is a test's file, since most of them compile to no file at all. In a
  source, the file's `alias` lines are resolved, a call through an `import` of the module is seen,
  and `apply/3` with a module and a function written out counts as their call.

  It follows the shape of ehos-tools' `EhosTools.ConventionsCase` (T-20), with eh-os's ways out: a
  program, the network, DNS, the process environment and mail. It reads the calls eh-os's code
  writes: a library that reaches outside from inside one of its own functions, such as
  `K8s.Conn.from_service_account/0` reading the environment, is seen by the call into it. An
  alias in a source is taken file-wide, not per module; `apply/3` with a module in a variable, and
  a call through a module held in a variable, are not seen. The clock and randomness stay a
  reviewer's question, since only a reader can tell where a test must say what they return.
  """

  # Test support may read any module it checks.
  use Boundary, top_level?: true, check: [out: false]

  @typedoc "A rule of D-160 that a call breaks; `:repo` is one only in the web layer."
  @type rule :: :program | :network | :dns | :environment | :mail | :repo | :test_setting

  @typedoc "A call that breaks a rule: the module called and its function."
  @type call :: {module(), atom()}

  @typedoc "A call found in a file, by the file's path from the repository's root."
  @type finding :: {Path.t(), rule(), call()}

  @rules [:program, :network, :dns, :environment, :mail, :repo, :test_setting]
  @root Path.expand("../..", __DIR__)
  @test_settings [
    {Application, :put_env},
    {Application, :put_all_env},
    {Application, :delete_env},
    {System, :put_env},
    {System, :delete_env},
    {:application, :set_env},
    {:application, :unset_env},
    {:os, :putenv},
    {:os, :unsetenv}
  ]

  @doc "The repository's root, which every path this module takes and answers is relative to."
  @spec root() :: Path.t()
  def root, do: @root

  @doc "Every rule a finding or a list's entry can name."
  @spec rules() :: [rule()]
  def rules, do: @rules

  @doc """
  Every module of the `:ehos` application compiled from `lib/`, with its source. The test build
  also compiles `test/support/` and `conformance/lib/`, which the rules for `lib/` do not cover.
  """
  @spec lib_modules() :: [{module(), Path.t()}]
  def lib_modules do
    {:ok, modules} = :application.get_key(:ehos, :modules)

    for module <- modules,
        source = module.module_info(:compile)[:source] |> to_string() |> relative(),
        String.starts_with?(source, "lib/"),
        do: {module, source}
  end

  @doc """
  The calls in the functions of the compiled module in `beam` that break a rule, each once and
  sorted. `module` is the caller, which decides whether a call to Swoosh's mailer is one: the
  mailer, `Ehos.Mailer`, is the way out itself.
  """
  @spec lib_calls(module(), binary()) :: [{rule(), call()}]
  def lib_calls(module, beam) do
    clauses =
      for {_name_arity, _kind, _meta, clauses} <- definitions!(module, beam),
          {_clause_meta, args, guards, body} <- clauses,
          do: [args, guards, body]

    clauses |> calls(&expanded/1) |> classify(module)
  end

  @doc """
  The calls in the source file at `path` that run while its modules compile and break a rule,
  each once and sorted: module attributes and the rest of a module's body, outside its functions
  (which `lib_calls/2` reads), its typespecs and its `quote`s. A call there reads the machine that
  builds EHOS, not the one that runs it.
  """
  @spec compile_time_calls(Path.t()) :: [{rule(), call()}]
  def compile_time_calls(path) do
    ast = source(path)
    resolve = resolver(ast)

    ast
    |> Macro.prewalk(&compile_time/1)
    |> calls(resolve)
    |> classify(nil)
  end

  @doc """
  The calls in the test source at `path` that change the application's or the process's
  environment for every test running at the time, each once and sorted.
  """
  @spec test_setting_calls(Path.t()) :: [{rule(), call()}]
  def test_setting_calls(path) do
    ast = source(path)

    for call <- calls(ast, resolver(ast)), call in @test_settings, do: {:test_setting, call}
  end

  @doc """
  Whether the source at `path` may hold a call `test_setting_calls/1` finds: every such call,
  capture or `apply/3` spells its function's name. It spares parsing the files that cannot.
  """
  @spec may_change_a_setting?(Path.t()) :: boolean()
  def may_change_a_setting?(path) do
    names = for {_module, function} <- @test_settings, do: Atom.to_string(function)
    path |> Path.expand(@root) |> File.read!() |> String.contains?(Enum.uniq(names))
  end

  @doc "The beam of a compiled module, read from the code path."
  @spec object_code(module()) :: binary()
  # Under `mix test --cover` the loaded module is cover's, with no file to read; the code path
  # still holds the beam as compiled.
  def object_code(module) do
    case :code.get_object_code(module) do
      {^module, beam, _path} -> beam
      :error -> raise ArgumentError, "#{inspect(module)} has no beam on the code path"
    end
  end

  @doc """
  Whether `module` is a behaviour's implementation: `XImpl` that declares `@behaviour X`, the
  shape D-160 gives one. Such a module is the way out for its behaviour, and may reach any.
  """
  @spec implementation?(module()) :: boolean()
  def implementation?(module) do
    name = inspect(module)
    behaviour = name |> String.replace_suffix("Impl", "") |> then(&Module.concat([&1]))
    behaviours = List.flatten(Keyword.get_values(module.module_info(:attributes), :behaviour))
    String.ends_with?(name, "Impl") and behaviour in behaviours
  end

  @doc """
  Compares the findings of `rules` with a list of what may break them, keyed by
  `{path, rule, call}`: the findings the list does not name, and the list's entries of those
  rules that find nothing any more, each as a line to print. The second keeps the list shrinking.
  """
  @spec unlisted_and_stale([finding()], %{finding() => String.t()}, [rule()]) ::
          {[String.t()], [String.t()]}
  def unlisted_and_stale(found, listed, rules) do
    unlisted =
      for {path, rule, call} = finding <- Enum.uniq(found),
          not Map.has_key?(listed, finding),
          do: "#{path} breaks #{rule}: #{inspect(call)}"

    stale =
      for {path, rule, call} = entry <- Map.keys(listed),
          rule in rules,
          entry not in found,
          do: "#{path} (#{rule}): #{inspect(call)}"

    {Enum.sort(unlisted), Enum.sort(stale)}
  end

  defp relative(path), do: Path.relative_to(path, @root)

  defp source(path) do
    path |> Path.expand(@root) |> File.read!() |> Code.string_to_quoted!(file: path)
  end

  defp definitions!(module, beam) do
    with {:ok, {^module, [debug_info: {:debug_info_v1, backend, data}]}} <-
           :beam_lib.chunks(beam, [:debug_info]),
         {:ok, %{definitions: definitions}} <- backend.debug_info(:elixir_v1, module, data, []) do
      definitions
    else
      _no_elixir_debug_info ->
        raise ArgumentError, "#{inspect(module)} keeps no Elixir debug_info to read"
    end
  end

  # Every `{module, function}` called in `ast`, each callee named by `resolve`: a remote call or
  # capture, `apply/3` with a module and a function written out, and `Mix.shell().cmd/1`, whose
  # shell is `Mix.Shell`'s.
  defp calls(ast, resolve) do
    {_ast, found} =
      Macro.prewalk(ast, MapSet.new(), fn node, found ->
        {node, Enum.reduce(called(node, resolve), found, &MapSet.put(&2, &1))}
      end)

    found
  end

  defp called({{:., _, [:erlang, :apply]}, _, [module, function, _args]}, resolve),
    do: called_by_name(resolve.(module), function)

  defp called({:apply, _, [module, function, _args]}, resolve),
    do: called_by_name(resolve.(module), function)

  defp called({{:., _, [callee, function]}, _, _}, resolve) when is_atom(function) do
    case resolve.(callee) do
      {:shell, Mix} -> [{Mix.Shell, function}]
      module when is_atom(module) -> [{module, function}]
      _not_a_module -> []
    end
  end

  defp called({function, _, args}, resolve) when is_atom(function) and is_list(args),
    do: List.wrap(resolve.({:imported, function}))

  defp called(_node, _resolve), do: []

  defp called_by_name(module, function) when is_atom(module) and is_atom(function),
    do: [{module, function}]

  defp called_by_name(_module, _function), do: []

  # In `debug_info` a callee is already a module, or `Mix.shell()`, a call; nothing is imported.
  defp expanded({{:., _, [Mix, :shell]}, _, []}), do: {:shell, Mix}
  defp expanded({:imported, _function}), do: nil
  defp expanded(callee), do: callee

  # In a source a callee is an alias, resolved by the file's `alias` lines, or an Erlang module;
  # a local call is the call of the module the file imports that defines it, among those whose
  # functions a test must not call.
  defp resolver(ast) do
    aliases = aliases(ast)
    imported = imports(ast, aliases)

    fn
      {:__aliases__, _, [head | rest] = parts} when is_atom(head) ->
        if Enum.all?(parts, &is_atom/1), do: concat(Map.get(aliases, head), parts, rest)

      {{:., _, [{:__aliases__, _, [:Mix]}, :shell]}, _, []} ->
        {:shell, Mix}

      {:imported, function} ->
        Enum.find_value(imported, &if({&1, function} in @test_settings, do: {&1, function}))

      module when is_atom(module) ->
        module

      _callee ->
        nil
    end
  end

  defp concat(nil, parts, _rest), do: Module.concat(parts)
  defp concat(module, _parts, []), do: module
  defp concat(module, _parts, rest), do: Module.concat([module | rest])

  # Every `alias` of the file, by the name it brings in, to the module it stands for.
  defp aliases(ast) do
    {_ast, aliases} =
      Macro.prewalk(ast, %{}, fn
        {:alias, _, [target | options]} = node, aliases ->
          {node, Map.merge(aliases, alias_of(target, List.flatten(options)))}

        node, aliases ->
          {node, aliases}
      end)

    aliases
  end

  defp alias_of(target, options) do
    case {target, Keyword.get(options, :as)} do
      {{{:., _, [{:__aliases__, _, base}, :{}]}, _, children}, nil} ->
        for {:__aliases__, _, rest} <- children,
            into: %{},
            do: {List.last(rest), Module.concat(base ++ rest)}

      {{:__aliases__, _, parts}, nil} ->
        if Enum.all?(parts, &is_atom/1),
          do: %{List.last(parts) => Module.concat(parts)},
          else: %{}

      {{:__aliases__, _, parts}, {:__aliases__, _, [name]}} ->
        if Enum.all?(parts, &is_atom/1), do: %{name => Module.concat(parts)}, else: %{}

      {erlang, {:__aliases__, _, [name]}} when is_atom(erlang) ->
        %{name => erlang}

      _other ->
        %{}
    end
  end

  # Every module the file imports, resolved by its aliases.
  defp imports(ast, aliases) do
    {_ast, imported} =
      Macro.prewalk(ast, [], fn
        {:import, _, [{:__aliases__, _, [head | rest] = parts} | _options]} = node, imported ->
          {node, [concat(Map.get(aliases, head), parts, rest) | imported]}

        {:import, _, [erlang | _options]} = node, imported when is_atom(erlang) ->
          {node, [erlang | imported]}

        node, imported ->
          {node, imported}
      end)

    imported
  end

  # A module's body with what does not run while it compiles taken out: its functions, read from
  # the beam; its typespecs, which are types; and its `quote`s, code for later.
  defp compile_time({kind, _, _}) when kind in [:def, :defp, :defmacro, :defmacrop, :quote],
    do: nil

  defp compile_time({:@, _, [{name, _, [_type]}]})
       when name in [:type, :typep, :opaque, :spec, :callback, :macrocallback],
       do: nil

  defp compile_time(node), do: node

  defp classify(calls, caller) do
    calls
    |> Enum.flat_map(fn call ->
      case rule(call, caller) do
        nil -> []
        rule -> [{rule, call}]
      end
    end)
    |> Enum.sort()
  end

  @programs [{System, :cmd}, {System, :shell}, {Port, :open}, {:os, :cmd}, {:erlang, :open_port}]
  @environment [
    {System, :get_env},
    {System, :fetch_env},
    {System, :fetch_env!},
    {:os, :getenv},
    {:os, :env},
    # The Kubernetes client's in-cluster connection reads `KUBERNETES_SERVICE_HOST` and its port.
    {K8s.Conn, :from_service_account},
    {K8s.Conn, :from_env}
  ]
  @dns [
    :gethostbyname,
    :gethostbyname_tm,
    :gethostbyaddr,
    :gethostbyaddr_tm,
    :getaddr,
    :getaddr_tm,
    :getaddrs,
    :getaddrs_tm
  ]
  # Outbound connections; a listening socket's `recv` or `close` reaches nothing new.
  @connections [{:gen_tcp, :connect}, {:ssl, :connect}]
  # The Kubernetes client's functions that send a request; the others build an operation.
  @kubernetes [:run, :async, :parallel, :wait_until, :stream, :stream_to]
  @deliveries [:deliver, :deliver!, :deliver_many]
  @mailer Ehos.Mailer

  defp rule(call, _caller) when call in @programs, do: :program
  defp rule({Mix.Shell, :cmd}, _caller), do: :program
  defp rule(call, _caller) when call in @environment, do: :environment
  defp rule(call, _caller) when call in @connections, do: :network
  defp rule({:inet_res, _function}, _caller), do: :dns
  defp rule({:inet_gethost_native, _function}, _caller), do: :dns
  defp rule({:inet, function}, _caller) when function in @dns, do: :dns
  # `:httpc.ssl_verify_host_options/1` builds options, and sends nothing.
  defp rule({:httpc, :ssl_verify_host_options}, _caller), do: nil
  defp rule({:httpc, _function}, _caller), do: :network
  defp rule({K8s.Client, function}, _caller) when function in @kubernetes, do: :network
  defp rule({@mailer, function}, _caller) when function in @deliveries, do: :mail
  # `use Swoosh.Mailer` makes the mailer's own `deliver/1` call Swoosh; that is the way out
  # every other module reaches through the mailer.
  defp rule({Swoosh.Mailer, _function}, @mailer), do: nil
  defp rule({Swoosh.Mailer, function}, _caller) when function in @deliveries, do: :mail
  defp rule({:gen_smtp_client, _function}, _caller), do: :mail
  defp rule({Ehos.Repo, _function}, _caller), do: :repo
  defp rule({Ecto.Adapters.SQL, _function}, _caller), do: :repo
  defp rule({callee, _function}, _caller), do: library_rule(Atom.to_string(callee))

  # Req and the HTTP clients under it, by every call into them, as ehos-tools counts Req: a call
  # that only builds a request today may send one in a later version. Swoosh's adapters send
  # mail past the mailer.
  defp library_rule("Elixir.Req"), do: :network
  defp library_rule("Elixir.Req." <> _rest), do: :network
  defp library_rule("Elixir.Finch" <> _rest), do: :network
  defp library_rule("Elixir.Mint." <> _rest), do: :network
  defp library_rule("Elixir.K8s.Client.Runner." <> _rest), do: :network
  defp library_rule("Elixir.K8s.Discovery" <> _rest), do: :network
  defp library_rule("Elixir.Swoosh.Adapters." <> _rest), do: :mail
  defp library_rule(_callee), do: nil
end
