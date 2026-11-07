defmodule Ehos.Conventions do
  @moduledoc """
  What `Ehos.ConventionsTest` reads to hold the rules of D-160 that a test can hold (#1362): the
  calls of eh-os's code that reach outside it, and the calls of its tests that change a setting
  for every test.

  A module compiled from `lib/` is read as the compiler expanded it, from its `debug_info`: an
  alias, an import or a capture already names the module it calls there, so `alias System, as:
  S` or `import System` hides nothing, and a comment or a string that names a function is not
  code. A module attribute's expression, evaluated while the module compiles, is not kept there,
  so it is read from the source, by the names it writes: an alias is not resolved there. A test's
  file is read from its source the same way, since most of them compile to no file at all.

  It is ehos-tools' `EhosTools.ConventionsCase` (T-20) for eh-os, with eh-os's ways out: a
  program, HTTP, DNS, the process environment and mail, and the web layer's calls into
  `Ehos.Repo`. The clock and randomness stay a reviewer's question, since only a reader can tell
  where a test must say what they return.
  """

  # Test support may read any module it checks.
  use Boundary, top_level?: true, check: [out: false]

  @typedoc "A rule of D-160 that a finding breaks."
  @type rule :: :program | :http | :dns | :environment | :mail | :repo_in_web | :test_setting

  @typedoc "A call that breaks a rule: the module called and its function."
  @type call :: {module(), atom()}

  @root Path.expand("../..", __DIR__)

  @doc "The repository's root, which every path this module answers is relative to."
  @spec root() :: Path.t()
  def root, do: @root

  @doc """
  Every module of the `:ehos` application compiled from `lib/`, with its source relative to the
  repository's root. The test build also compiles `test/support/` and `conformance/lib/`, which
  the rules for `lib/` do not cover.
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
  The calls of the compiled module in `beam` that break a rule of `lib/`, each once and sorted,
  as `{rule, {module, function}}`. `module` is the caller, which decides whether a call to the
  mailer's Swoosh functions is one: the mailer, `Ehos.Mailer`, is the way out itself.
  """
  @spec lib_calls(module(), binary()) :: [{rule(), call()}]
  def lib_calls(module, beam) do
    {:ok, {^module, [debug_info: {:debug_info_v1, backend, data}]}} =
      :beam_lib.chunks(beam, [:debug_info])

    {:ok, %{definitions: definitions}} = backend.debug_info(:elixir_v1, module, data, [])

    # A definition and its clauses are tuples of four, which `Macro.prewalk/3` would not enter.
    clauses =
      for {_name_arity, _kind, _meta, clauses} <- definitions,
          {_clause_meta, args, guards, body} <- clauses,
          do: [args, guards, body]

    clauses |> calls() |> classify(module)
  end

  @doc """
  The calls in the module attributes of the source file at `path` that break a rule of `lib/`,
  each once and sorted. An attribute is evaluated while its module compiles, so a call there
  reads the machine that builds EHOS, not the one that runs it.
  """
  @spec attribute_calls(Path.t()) :: [{rule(), call()}]
  def attribute_calls(path) do
    path
    |> source()
    |> attributes()
    |> calls()
    |> classify(nil)
  end

  @doc """
  The calls in the test source at `path` that change the application's or the process's
  environment for every test running at the time, each once and sorted.
  """
  @spec test_setting_calls(Path.t()) :: [{rule(), call()}]
  def test_setting_calls(path) do
    for call <- path |> source() |> calls(), test_setting?(call), do: {:test_setting, call}
  end

  @doc "The beam of a compiled module, read from the code path."
  @spec object_code(module()) :: binary()
  # Under `mix test --cover` the loaded module is cover's, with no file to read; the code path
  # still holds the beam as compiled.
  def object_code(module) do
    {^module, beam, _path} = :code.get_object_code(module)
    beam
  end

  @doc """
  Whether `module` is a behaviour's implementation: `XImpl` that declares `@behaviour X`, the
  shape D-160 gives one.
  """
  @spec implementation?(module()) :: boolean()
  def implementation?(module) do
    name = inspect(module)
    behaviour = name |> String.replace_suffix("Impl", "") |> then(&Module.concat([&1]))
    behaviours = List.flatten(Keyword.get_values(module.module_info(:attributes), :behaviour))
    String.ends_with?(name, "Impl") and behaviour in behaviours
  end

  defp relative(path), do: Path.relative_to(path, @root)

  defp source(path) do
    path |> Path.expand(@root) |> File.read!() |> Code.string_to_quoted!(file: path)
  end

  # Every `{module, function}` called in `ast`; a module written as an alias in a source is taken
  # as it is written.
  defp calls(ast) do
    {_ast, found} =
      Macro.prewalk(ast, MapSet.new(), fn
        {{:., _, [callee, function]}, _, _} = node, found when is_atom(function) ->
          {node, put_callee(found, callee, function)}

        node, found ->
          {node, found}
      end)

    found
  end

  defp put_callee(found, callee, function) when is_atom(callee),
    do: MapSet.put(found, {callee, function})

  defp put_callee(found, {:__aliases__, _, parts}, function) do
    if Enum.all?(parts, &is_atom/1),
      do: MapSet.put(found, {Module.concat(parts), function}),
      else: found
  end

  defp put_callee(found, _callee, _function), do: found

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

  # The expression of every `@name expression` in the source; a read of one, `@name`, has none,
  # and a typespec's is a type, never evaluated. A `quote` is code for later, never evaluated
  # where it is written.
  defp attributes(ast) do
    {_ast, expressions} =
      ast
      |> Macro.prewalk(fn
        {:quote, _, _} -> nil
        node -> node
      end)
      |> Macro.prewalk([], fn
        {:@, _, [{name, _, [_type]}]} = node, expressions
        when name in [:type, :typep, :opaque, :spec, :callback, :macrocallback] ->
          {node, expressions}

        {:@, _, [{name, _, [expression]}]} = node, expressions when is_atom(name) ->
          {node, [expression | expressions]}

        node, expressions ->
          {node, expressions}
      end)

    expressions
  end

  @programs [{System, :cmd}, {System, :shell}, {Port, :open}, {:os, :cmd}, {:erlang, :open_port}]
  @environment [
    {System, :get_env},
    {System, :fetch_env},
    {System, :fetch_env!},
    {:os, :getenv},
    {:os, :env}
  ]
  @dns [:gethostbyname, :gethostbyaddr, :getaddr, :getaddrs]
  # The Kubernetes client's functions that send a request; the others build an operation.
  @kubernetes [:run, :async, :parallel, :wait_until, :stream, :stream_to, :watch_and_stream]
  @deliveries [:deliver, :deliver!, :deliver_many]
  @mailer Ehos.Mailer

  defp rule(call, _caller) when call in @programs, do: :program
  defp rule(call, _caller) when call in @environment, do: :environment
  defp rule({:inet_res, _function}, _caller), do: :dns
  defp rule({:inet, function}, _caller) when function in @dns, do: :dns
  # `:httpc.ssl_verify_host_options/1` builds options, and sends nothing.
  defp rule({:httpc, :ssl_verify_host_options}, _caller), do: nil
  defp rule({:httpc, _function}, _caller), do: :http
  defp rule({K8s.Client, function}, _caller) when function in @kubernetes, do: :http
  defp rule({@mailer, function}, _caller) when function in @deliveries, do: :mail
  # `use Swoosh.Mailer` makes the mailer's own `deliver/1` call Swoosh; that is the way out
  # every other module reaches through the mailer.
  defp rule({Swoosh.Mailer, _function}, @mailer), do: nil
  defp rule({Swoosh.Mailer, function}, _caller) when function in @deliveries, do: :mail
  defp rule({Ehos.Repo, _function}, _caller), do: :repo_in_web
  defp rule({callee, _function}, _caller), do: library_rule(Atom.to_string(callee))

  # Req and the HTTP clients under it, by every call into them, as ehos-tools counts Req: a call
  # that only builds a request today may send one in a later version. Swoosh's adapters send
  # mail past the mailer.
  defp library_rule("Elixir.Req"), do: :http
  defp library_rule("Elixir.Req." <> _rest), do: :http
  defp library_rule("Elixir.Finch" <> _rest), do: :http
  defp library_rule("Elixir.Mint." <> _rest), do: :http
  defp library_rule("Elixir.K8s.Client.Runner." <> _rest), do: :http
  defp library_rule("Elixir.Swoosh.Adapters." <> _rest), do: :mail
  defp library_rule(_callee), do: nil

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

  defp test_setting?(call), do: call in @test_settings
end
