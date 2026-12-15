defmodule Ehos.DockerfileTest do
  # D-224: the release loads a module at its first call, and the code server looks in the working
  # directory before the release's lib/. The Jobs that run `/app/bin/ehos eval …` run in the image's
  # WORKDIR, so that directory must be one the image's user, 65534, cannot write, and no variable
  # may add a directory to the code path or a flag to the VM. This reads the Dockerfile as text
  # until the job that builds the image checks the image itself (#2485).
  use ExUnit.Case, async: true

  @moduletag evidence: "D-224"

  @dockerfile "Dockerfile"

  test "the image runs in /app, which only root can change, and no variable changes how the VM starts" do
    assert refusals(File.read!(@dockerfile)) == []
  end

  describe "a change to the final stage is refused" do
    test "when it moves the working directory away from /app" do
      assert refusals(final_stage("", ~s(WORKDIR "/tmp"))) == [
               "the final stage's WORKDIR is /tmp, not /app"
             ]
    end

    test "when it sets no working directory" do
      assert refusals(final_stage("", "")) == ["the final stage's WORKDIR is none, not /app"]
    end

    test "when it gives /app to the image's user with chown" do
      assert refusals(final_stage("RUN chown -R 65534:65534 /app")) == [
               "the final stage changes an owner or a mode: RUN chown -R 65534:65534 /app"
             ]
    end

    test "when it makes /app writable with chmod" do
      assert refusals(final_stage("RUN mkdir -p /app \\\n  && chmod 0777 /app")) == [
               "the final stage changes an owner or a mode: RUN mkdir -p /app && chmod 0777 /app"
             ]
    end

    test "when it copies the release in with an owner" do
      copy = "COPY --chown=65534:65534 --from=builder /app/_build/prod/rel/ehos ./"

      assert refusals(final_stage(copy)) == [
               "the final stage changes an owner or a mode: #{copy}"
             ]
    end

    test "when it sets a variable that changes the code path or the VM's flags" do
      env = ~s(ENV LANG=C ERL_LIBS="/tmp/lib" ELIXIR_ERL_OPTIONS="-pa /tmp")

      assert refusals(final_stage(env <> "\nENV RELEASE_VM_ARGS /tmp/vm.args")) == [
               "the final stage sets ERL_LIBS",
               "the final stage sets ELIXIR_ERL_OPTIONS",
               "the final stage sets RELEASE_VM_ARGS"
             ]
    end
  end

  test "a builder stage may own and set what it likes, since its files reach the image only through a copy" do
    dockerfile = """
    FROM debian AS builder
    WORKDIR /build
    ENV ERL_FLAGS="+S 4"
    RUN chown -R 1000 /build
    FROM debian AS final
    WORKDIR "/app"
    """

    assert refusals(dockerfile) == []
  end

  # What the final stage, the last FROM, does that would let the image's user replace EHOS's code.
  defp refusals(dockerfile) do
    stage = dockerfile |> instructions() |> final()

    workdir(stage) ++ owners(stage) ++ variables(stage)
  end

  defp workdir(stage) do
    case stage |> Enum.filter(&match?({"WORKDIR", _}, &1)) |> List.last() do
      {"WORKDIR", dir} when dir in ["/app", ~s("/app")] -> []
      {"WORKDIR", dir} -> ["the final stage's WORKDIR is #{String.trim(dir, ~s("))}, not /app"]
      nil -> ["the final stage's WORKDIR is none, not /app"]
    end
  end

  defp owners(stage) do
    for {keyword, args} <- stage,
        changes_owner_or_mode?(keyword, args),
        do: "the final stage changes an owner or a mode: #{keyword} #{args}"
  end

  defp changes_owner_or_mode?("RUN", args), do: args =~ ~r/\b(chown|chmod)\b/

  defp changes_owner_or_mode?(copy, args) when copy in ["COPY", "ADD"],
    do: args =~ ~r/--ch(own|mod)\b/

  defp changes_owner_or_mode?(_keyword, _args), do: false

  defp variables(stage) do
    for {"ENV", args} <- stage,
        name <- env_names(args),
        vm_setting?(name),
        do: "the final stage sets #{name}"
  end

  # `ENV NAME=value …` sets each NAME; the older `ENV NAME value` sets one.
  defp env_names(args) do
    case Regex.scan(~r/(?:^|\s)([A-Za-z_][A-Za-z0-9_]*)=/, args, capture: :all_but_first) do
      [] -> args |> String.split(" ", parts: 2) |> Enum.take(1)
      names -> List.flatten(names)
    end
  end

  defp vm_setting?(name),
    do:
      String.starts_with?(name, "ERL_") or
        name in ~w(ELIXIR_ERL_OPTIONS RELEASE_VM_ARGS RELEASE_BOOT_SCRIPT)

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
