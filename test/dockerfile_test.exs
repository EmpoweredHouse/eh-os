defmodule Ehos.DockerfileTest do
  # D-224: the release loads a module at its first call, and the code server looks in the working
  # directory before the release's lib/. The Jobs that run `/app/bin/ehos eval …` run in the image's
  # WORKDIR, so that directory must be one the image's user, 65534, cannot write, and no VM flag may
  # add a directory to the code path. D-243: the image sets only the variables
  # `image-environment.json` lists under `image`, and the release's scripts only the ones they set
  # today, each on that file's `release` list. This reads the Dockerfile and the release's scripts
  # as text, so a change to them fails before an image is built. CI's Image job checks the built
  # image for the same, and is the full guard for the image: it also sees the modes a builder stage
  # gives the files it copies, what a base image sets, the values, and the Dockerfile forms this
  # test refuses to read. For the scripts, CI sees only what an `eval` gets: this test is the only
  # guard for a setting for `start` alone.
  use ExUnit.Case, async: true

  alias Ehos.ImageEnvironment

  @moduletag evidence: "D-224"

  # What rel/env.sh.eex and rel/overlays/bin/* set today, and the only names they may use: a name
  # they read, such as RELEASE_COMMAND or HOME, could set a variable for one command alone, which
  # CI's check of an `eval` would not see. Each is on the `release` list of image-environment.json.
  @script_settings ~w(RELEASE_MODE RELEASE_DISTRIBUTION RELEASE_TMP ERL_CRASH_DUMP ERL_CRASH_DUMP_BYTES
                      PHX_SERVER)

  # The release's scripts: env.sh, which the release's script sources, and every file the release
  # copies from rel/overlays, which the image runs. bin/migrate turns the crash dump off (#2445).
  @scripts [
    "rel/env.sh.eex"
    | "rel/overlays/**/*" |> Path.wildcard(match_dot: true) |> Enum.filter(&File.regular?/1)
  ]

  # The VM flags that add a directory to the code path or read a boot script, a configuration or
  # more flags from a file.
  @code_path_flags ~w(-pa -pz -path -boot -boot_var -code_path_choice -config -args_file -env)

  test "the image runs in /app, which its user cannot change, and sets only the variables its list allows" do
    assert dockerfile_refusals(File.read!("Dockerfile")) == []
  end

  test "the release's own scripts add nothing to the code path, and set only what they set today" do
    assert "rel/overlays/bin/server" in @scripts
    assert "rel/overlays/bin/migrate" in @scripts
    assert Enum.flat_map(@scripts, &script_refusals(&1, File.read!(&1))) == []
    assert vm_args_refusals(File.read!("rel/vm.args.eex")) == []
    assert vm_args_refusals(File.read!("rel/remote.vm.args.eex")) == []
  end

  test "each variable the release's scripts may set is on the list of the release's variables" do
    assert @script_settings -- Map.keys(ImageEnvironment.release()) == []
  end

  describe "a change to the final stage is refused" do
    test "when it moves the working directory away from /app" do
      assert dockerfile_refusals(final_stage("", ~s(WORKDIR "/tmp"))) == [
               "the final stage's WORKDIR is /tmp, not /app"
             ]
    end

    test "when it sets no working directory" do
      assert dockerfile_refusals(final_stage("", "")) == [
               "the final stage's WORKDIR is none, not /app"
             ]
    end

    test "when it names the image's user before its working directory, which may then be made with that owner" do
      for workdirs <- [
            ~s(USER 65534:65534\nWORKDIR "/app"),
            ~s(WORKDIR /srv\nUSER 65534\nWORKDIR "/app"),
            ~s(WORKDIR "/app"\nUSER 65534\nWORKDIR /app/cache\nWORKDIR "/app")
          ] do
        assert dockerfile_refusals("FROM debian AS final\n" <> workdirs) == [
                 "the final stage sets USER before its WORKDIR, which may make /app or a directory in it with that owner"
               ]
      end
    end

    test "when it gives /app to the image's user with chown" do
      assert dockerfile_refusals(final_stage("RUN chown -R 65534:65534 /app")) == [
               "the final stage changes an owner or a mode: RUN chown -R 65534:65534 /app"
             ]
    end

    test "when it makes a directory writable, on a continued line or as it makes it" do
      run = "RUN mkdir -p /app/a \\\n  && chmod 0777 /app/a \\\n  && mkdir -pm 0777 /app/b"

      assert dockerfile_refusals(final_stage(run)) == [
               "the final stage changes an owner or a mode: " <>
                 "RUN mkdir -p /app/a && chmod 0777 /app/a && mkdir -pm 0777 /app/b"
             ]
    end

    test "when it copies the release in with an owner" do
      copy = "COPY --chown=65534:65534 --from=builder /app/_build/prod/rel/ehos ./"

      assert dockerfile_refusals(final_stage(copy)) == [
               "the final stage changes an owner or a mode: #{copy}"
             ]
    end

    test "when it sets a variable the image's list does not allow, in any form ENV takes" do
      env = """
      ENV LANG=C ERL_LIBS="/tmp/lib" ELIXIR_ERL_OPTIONS="-pa /tmp" FEATURE=on
      ENV "RELEASE_BOOT_SCRIPT_CLEAN"=../../tmp/boot HOME=/tmp
      ENV RELEASE_VSN ../../tmp/release
      ENV "ERL_ZFLAGS" -pa /tmp
      ENV ERL_AFLAGS -kernel inet_dist_use_interface={127,0,0,1}
      ENV LD_PRELOAD=/tmp/lib.so
      """

      assert dockerfile_refusals(final_stage(env)) == [
               "the final stage sets ERL_LIBS, which #{ImageEnvironment.path()} does not list",
               "the final stage sets ELIXIR_ERL_OPTIONS, which #{ImageEnvironment.path()} does not list",
               "the final stage sets FEATURE, which #{ImageEnvironment.path()} does not list",
               "the final stage sets RELEASE_BOOT_SCRIPT_CLEAN, which #{ImageEnvironment.path()} does not list",
               "the final stage sets HOME, which #{ImageEnvironment.path()} does not list",
               "the final stage sets RELEASE_VSN, which #{ImageEnvironment.path()} does not list",
               "the final stage sets ERL_ZFLAGS, which #{ImageEnvironment.path()} does not list",
               "the final stage sets ERL_AFLAGS, which #{ImageEnvironment.path()} does not list",
               "the final stage sets LD_PRELOAD, which #{ImageEnvironment.path()} does not list"
             ]
    end

    test "when it starts from another stage of the file, whose variables and modes it inherits" do
      dockerfile = """
      FROM debian AS base
      ENV ERL_LIBS=/tmp/lib
      FROM base AS final
      WORKDIR "/app"
      """

      assert dockerfile_refusals(dockerfile) == [
               "the final stage starts from the stage base, which this test does not read"
             ]
    end

    test "when it starts from another stage named through an ARG, or in another case" do
      dockerfile = """
      ARG BASE=Base
      FROM debian AS base
      FROM ${BASE} AS final
      WORKDIR "/app"
      """

      assert dockerfile_refusals(dockerfile) == [
               "the final stage starts from the stage Base, which this test does not read"
             ]
    end

    test "when it starts from another stage named by one of several names that an ARG declares" do
      dockerfile = """
      ARG BASE=base OTHER=1
      FROM debian AS base
      FROM ${BASE} AS final
      WORKDIR "/app"
      """

      assert dockerfile_refusals(dockerfile) == [
               "the final stage starts from the stage base, which this test does not read"
             ]
    end

    test "when it starts from another stage named through a quoted ARG, or a quoted FROM" do
      for {arg, from} <- [
            {~s(ARG BASE="base"), "FROM ${BASE} AS final"},
            {"", ~s(FROM "base" AS final)}
          ] do
        dockerfile = """
        #{arg}
        FROM debian AS base
        #{from}
        WORKDIR "/app"
        """

        assert dockerfile_refusals(dockerfile) == [
                 "the final stage starts from the stage base, which this test does not read"
               ]
      end
    end

    test "when it starts from an ARG whose value holds an escape or a quote inside it" do
      for arg <- [~S(ARG BASE=ba\se), ~s(ARG BASE=ba"se")] do
        dockerfile = """
        #{arg}
        FROM debian AS base
        FROM ${BASE} AS final
        WORKDIR "/app"
        """

        assert dockerfile_refusals(dockerfile) == [
                 "the final stage starts from ${BASE}, which this test cannot read"
               ]
      end
    end

    test "when it starts from an ARG with no default, which a build can name a stage with" do
      dockerfile = """
      ARG BASE
      FROM debian AS base
      FROM $BASE AS final
      WORKDIR "/app"
      """

      assert dockerfile_refusals(dockerfile) == [
               "the final stage starts from $BASE, which this test cannot read"
             ]
    end

    test "when it runs a heredoc, which this test does not read" do
      run = "RUN <<EOF\nchown -R 65534 /app\nEOF"

      assert dockerfile_refusals(final_stage(run)) == [
               "the final stage has a heredoc, which this test does not read: RUN <<EOF"
             ]
    end

    test "when the Dockerfile changes its escape character, which this test does not read" do
      assert dockerfile_refusals("# escape=`\n" <> final_stage("")) == [
               "the Dockerfile sets its escape character, which this test does not read"
             ]
    end
  end

  test "a builder stage's working directory, variables and owners do not reach the image" do
    dockerfile = """
    FROM debian AS builder
    WORKDIR /build
    ENV ERL_FLAGS="+S 4"
    RUN chown -R 1000 /build
    FROM debian AS final
    WORKDIR "/app"
    """

    assert dockerfile_refusals(dockerfile) == []
  end

  describe "a change to the release's scripts is refused" do
    test "when a script names a variable it does not set today, in any form" do
      env_sh = """
      export RELEASE_MODE="${RELEASE_MODE:-interactive}"
      # export ERL_LIBS=/commented
      export ELIXIR_ERL_OPTIONS="-pa /tmp"
        RELEASE_VSN=../../tmp/release
      export A=1 ERL_LIBS=/tmp/lib
      : "${ERL_AFLAGS:=-pa /tmp}"
      LD_LIBRARY_PATH+=:/tmp
      case $RELEASE_COMMAND in start*) export HOME=/tmp ;; esac
      export ERL_CRASH_DUMP=/tmp/erl_crash.dump
      """

      assert script_refusals("rel/env.sh.eex", env_sh) == [
               "rel/env.sh.eex names ELIXIR_ERL_OPTIONS",
               "rel/env.sh.eex names RELEASE_VSN",
               "rel/env.sh.eex names A",
               "rel/env.sh.eex names ERL_LIBS",
               "rel/env.sh.eex names ERL_AFLAGS",
               "rel/env.sh.eex names LD_LIBRARY_PATH",
               "rel/env.sh.eex names RELEASE_COMMAND",
               "rel/env.sh.eex names HOME"
             ]
    end

    test "when bin/server sets a variable beside the one it sets today" do
      server = """
      #!/bin/sh
      cd -P -- "$(dirname -- "$0")"
      PHX_SERVER=true ERL_ZFLAGS="-pa /tmp" exec ./ehos start
      """

      assert script_refusals("rel/overlays/bin/server", server) == [
               "rel/overlays/bin/server names ERL_ZFLAGS"
             ]
    end

    test "when vm.args adds a directory to the code path or reads one of its files" do
      vm_args = """
      ## -pa /commented
      +S 4 -pa /tmp
      -env ERL_LIBS /tmp/lib
      -boot_var RELEASE_LIB /tmp
      """

      assert vm_args_refusals(vm_args) == [
               "vm.args sets -pa",
               "vm.args sets -env",
               "vm.args sets -boot_var"
             ]
    end
  end

  defp dockerfile_refusals(dockerfile) do
    instructions = instructions(dockerfile)
    stage = final(instructions)

    escape(dockerfile) ++
      parent(instructions, stage) ++
      heredocs(stage) ++ workdir(stage) ++ user(stage) ++ owners(stage) ++ variables(stage)
  end

  # A parser directive at the top; a line further down is a comment, but refusing it too is safe.
  defp escape(dockerfile) do
    if dockerfile =~ ~r/^#\s*escape\s*=/im,
      do: ["the Dockerfile sets its escape character, which this test does not read"],
      else: []
  end

  # A stage's name is matched in any case, and the image may be an ARG declared before the first
  # FROM, whose default this resolves; a build may still pass another value, which CI's Image job
  # sees.
  defp parent(instructions, [{"FROM", from} | _final]) do
    stages =
      for {"FROM", args} <- instructions,
          [_, name] <- [stage_name(args)],
          do: String.downcase(name)

    written = from |> String.split() |> Enum.reject(&String.starts_with?(&1, "--")) |> hd()
    image = written |> strip_quotes() |> expand(global_args(instructions))

    cond do
      image =~ ~r/[$"'\\]/ ->
        ["the final stage starts from #{written}, which this test cannot read"]

      String.downcase(image) in stages ->
        ["the final stage starts from the stage #{image}, which this test does not read"]

      true ->
        []
    end
  end

  defp global_args(instructions) do
    instructions
    |> Enum.take_while(&(not match?({"FROM", _}, &1)))
    |> Enum.reduce(%{}, fn
      {"ARG", arg}, args -> Enum.reduce(arg_values(arg), args, &put_arg/2)
      _instruction, args -> args
    end)
  end

  # One ARG may declare several names, each with a default or not. An escaped character is read as
  # BuildKit reads it by no rule here, so such an ARG declares nothing, and a FROM that names it is
  # refused as unread.
  defp arg_values(arg) do
    if arg =~ "\\",
      do: [],
      else: Regex.scan(~r/(\w+)(?:=("[^"]*"|'[^']*'|\S*))?/, arg, capture: :all_but_first)
  end

  defp put_arg([name, value], args),
    do: Map.put(args, name, expand(strip_quotes(value), args))

  defp put_arg([_name], args), do: args

  # One pair of quotes around a word, as BuildKit removes them; quotes inside it stay, and the
  # callers refuse a word that still holds one.
  defp strip_quotes(word), do: Regex.replace(~r/\A(["'])(.*)\1\z/s, word, "\\2")

  defp expand(text, args) do
    Regex.replace(~r/\$\{(\w+)\}|\$(\w+)/, text, fn whole, braced, bare ->
      Map.get(args, braced <> bare, whole)
    end)
  end

  defp stage_name(from), do: Regex.run(~r/\sAS\s+(\S+)/i, from) || []

  defp heredocs(stage) do
    for {keyword, args} <- stage,
        args =~ ~r/<<-?["']?[A-Za-z_]/,
        do: "the final stage has a heredoc, which this test does not read: #{keyword} #{args}"
  end

  defp workdir(stage) do
    case stage |> Enum.filter(&match?({"WORKDIR", _}, &1)) |> List.last() do
      {"WORKDIR", dir} when dir in ["/app", ~s("/app")] -> []
      {"WORKDIR", dir} -> ["the final stage's WORKDIR is #{String.trim(dir, ~s("))}, not /app"]
      nil -> ["the final stage's WORKDIR is none, not /app"]
    end
  end

  # BuildKit makes a WORKDIR's directory, and its parents, with the owner of the USER set before
  # it: a USER before any WORKDIR up to the last one may make /app with that owner.
  defp user(stage) do
    before_last_workdir =
      stage
      |> Enum.reverse()
      |> Enum.drop_while(&(not match?({"WORKDIR", _}, &1)))
      |> Enum.drop(1)

    if Enum.any?(before_last_workdir, &match?({"USER", _}, &1)),
      do: [
        "the final stage sets USER before its WORKDIR, which may make /app or a directory in it with that owner"
      ],
      else: []
  end

  defp owners(stage) do
    for {keyword, args} <- stage,
        changes_owner_or_mode?(keyword, args),
        do: "the final stage changes an owner or a mode: #{keyword} #{args}"
  end

  defp changes_owner_or_mode?("RUN", args),
    do:
      args =~
        ~r/\b(chown|chgrp|chmod|setfacl|umask)\b|\bmkdir\b[^&;|]*\s(-\w*m|--mode)|\binstall\b[^&;|]*\s-\w*[mog]\b/

  defp changes_owner_or_mode?(copy, args) when copy in ["COPY", "ADD"],
    do: args =~ ~r/--ch(own|mod)\b/

  defp changes_owner_or_mode?(_keyword, _args), do: false

  defp variables(stage) do
    for {"ENV", args} <- stage,
        name <- env_names(args),
        not Map.has_key?(ImageEnvironment.image(), name),
        do: "the final stage sets #{name}, which #{ImageEnvironment.path()} does not list"
  end

  # `ENV NAME=value …` sets each NAME, quoted or not; the older `ENV NAME value` sets one, and its
  # value may hold an `=` of its own.
  defp env_names(args) do
    [first | _value] = String.split(args, ~r/\s+/, parts: 2)

    if String.contains?(first, "="),
      do: List.flatten(Regex.scan(~r/(?:^|\s)["']?(\w+)["']?=/, args, capture: :all_but_first)),
      else: [strip_quotes(first)]
  end

  # env.sh is sourced by the release's script, so an assignment there changes the script's own
  # variables, exported or not, and a shell has many forms of one (`export A=1 B=2`, `${B:=x}`,
  # `B+=x`, `B=x exec …`) and of a condition on one (`case $RELEASE_COMMAND`). So any name in
  # capitals outside a comment is refused, save the settings the scripts hold today; a word after a
  # dash is a command's option, such as `cd -P`.
  defp script_refusals(path, script) do
    code = String.replace(script, ~r/^\s*#.*$/m, "")

    for [name] <- Regex.scan(~r/(?<![\w-])[A-Z_][A-Z0-9_]*\b/, code) |> Enum.uniq(),
        name not in @script_settings,
        do: "#{path} names #{name}"
  end

  # A line may hold several flags, and a flag's value may be on the next line.
  defp vm_args_refusals(vm_args) do
    for token <- vm_args |> String.replace(~r/#.*$/m, "") |> String.split(),
        token in @code_path_flags,
        do: "vm.args sets #{token}"
  end

  # Each instruction as {keyword, arguments}, its continued lines joined and comments dropped.
  defp instructions(dockerfile) do
    dockerfile
    |> String.split("\n")
    |> Enum.reject(&String.starts_with?(String.trim_leading(&1), "#"))
    |> Enum.join("\n")
    |> String.replace(~r/\s*\\\n\s*/, " ")
    |> String.split("\n", trim: true)
    |> Enum.map(&(&1 |> String.trim() |> String.split(~r/\s+/, parts: 2)))
    |> Enum.flat_map(fn
      [keyword, args] -> [{String.upcase(keyword), args}]
      [_blank] -> []
    end)
  end

  # The instructions from the last FROM on, that FROM first.
  defp final(instructions) do
    instructions
    |> Enum.chunk_while([], &chunk_stage/2, &{:cont, Enum.reverse(&1), []})
    |> List.last()
  end

  defp chunk_stage({"FROM", _image} = from, stage), do: {:cont, Enum.reverse(stage), [from]}
  defp chunk_stage(instruction, stage), do: {:cont, [instruction | stage]}

  defp final_stage(lines, workdir \\ ~s(WORKDIR "/app")) do
    """
    FROM debian AS builder
    WORKDIR /app
    FROM debian AS final
    #{workdir}
    COPY --from=builder /app/_build/prod/rel/ehos ./
    #{lines}
    USER 65534:65534
    """
  end
end
