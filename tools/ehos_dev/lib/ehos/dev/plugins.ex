defmodule Ehos.Dev.Plugins do
  @moduledoc """
  Checks that this machine holds the Claude Code plugins a repository pins, or later ones
  (ehos-tools T-22).

  A repository pins a marketplace by the `ref` of its entry in `extraKnownMarketplaces`, in
  `.claude/settings.json`: eh-os pins `ehos-tools` at a tag `ehos-dev-vX.Y.Z`. Claude Code applies
  that `ref` only when it adds the marketplace: a machine that already has it keeps the tag it
  added it at, and its sessions load the plugins of that tag, older than the pin, without a word.

  `check/2` compares the pins with what `claude` reports, and says what is behind and the
  commands that move the machine. A machine ahead of a pin passes, with a note: the marketplace
  is one per machine, and repositories move their pins one at a time. It also notes each plugin
  the repository enables that has no enabled install for the checkout it runs in, or for the
  user, with the command that installs or enables it there: a session in a worktree did not load
  a plugin installed only for the main checkout. The review gate runs the check before it records
  a review and before a pull request (`Ehos.Dev.Review`), and eh-os's `SessionStart` hook runs it
  (`mix ehos.review plugins`) at the start of each session.

  Every name, `ref` and repository the check prints is first held to a plain form, since its
  message reaches an assistant as the commands to run.
  """

  alias EhosPlatform.CommandRunnerImpl

  @marketplaces ["plugin", "marketplace", "list", "--json"]
  @plugins ["plugin", "list", "--json"]

  # `claude` answers these in about a second; one that waits on a prompt would hold the session's
  # start, or the gate, which runs within a hook's timeout and is let through when it passes it.
  # Two calls at most take 20 seconds together; `run_bounded/3` kills a `claude` that does not
  # answer.
  @timeout 10_000

  @name ~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/
  @plugin_id ~r/\A[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9._-]*\z/
  @ref ~r/\A[A-Za-z0-9][A-Za-z0-9._\/-]*\z/
  @location ~r/\A[A-Za-z0-9][A-Za-z0-9._\/:@-]*\z/
  @versioned_ref ~r/\A(?<plugin>.+)-v(?<version>\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\z/

  @typedoc """
  `:runner`: the `EhosPlatform.CommandRunner` that runs `claude`,
  `EhosPlatform.CommandRunnerImpl` unless given.
  """
  @type option :: {:runner, module()}

  @doc """
  Returns `{:ok, notes}` when this machine holds each marketplace that `dir`'s
  `.claude/settings.json` pins by `ref`, from the same repository, at that `ref` or at a later
  version of the same tag, and each plugin it enables whose name the `ref` carries (`ehos-dev`
  in `ehos-dev-v0.12.0`) installed at that version or later. `notes` say which marketplaces the
  machine holds at a later tag than the pin, and which plugins it enables have no install for
  `dir` or for the user.

  `dir` is the top of a working tree. Returns `{:ok, []}` too when it has no
  `.claude/settings.json`, when it pins no marketplace, and when `claude` is not installed, as in
  CI, where there is nothing to compare.

  Otherwise returns `{:error, message}`: what the machine holds against what the repository pins,
  and the commands that move the machine; or that the settings cannot be read or name a
  marketplace or plugin in a form the check does not print, that `claude` failed or did not
  answer, or that its answer has a shape this check cannot read.
  """
  @spec check(Path.t(), [option()]) :: {:ok, [String.t()]} | {:error, String.t()}
  def check(dir, opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)

    with {:ok, [_ | _] = pins} <- pins(dir),
         {:ok, held} <- ask(runner, @marketplaces),
         {:ok, notes} <- marketplaces_held(pins, held),
         {:ok, installed} <- ask(runner, @plugins),
         :ok <- plugins_installed(pins, installed, dir) do
      {:ok, notes ++ not_here(pins, installed, dir)}
    else
      {:ok, []} -> {:ok, []}
      :not_installed -> {:ok, []}
      {:error, message} -> {:error, message}
    end
  end

  defp pins(dir) do
    with {:ok, text} <- read(Path.join([dir, ".claude", "settings.json"])),
         {:ok, settings} <- decode(text) do
      settings |> pins_in(install_scope(dir)) |> plain()
    end
  end

  # A worktree, whose `.git` is a file, gets an install of its own with `--scope local`: an install
  # with `--scope project` in it answers that the plugin is installed already, for the main
  # checkout, and its sessions still do not load it.
  # sobelow_skip ["Traversal.FileModule"]
  defp install_scope(dir) do
    if File.regular?(Path.join(dir, ".git")), do: "local", else: "project"
  end

  # The path is the working tree's own settings file; this runs only in Mix tasks.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(path) do
    case File.read(path) do
      {:ok, text} -> {:ok, text}
      {:error, :enoent} -> {:ok, "{}"}
      {:error, _reason} -> {:error, "cannot read .claude/settings.json"}
    end
  end

  defp decode(text) do
    case Jason.decode(text) do
      {:ok, %{} = settings} -> {:ok, settings}
      _other -> {:error, "cannot read .claude/settings.json: it is not a JSON object"}
    end
  end

  # A marketplace from GitHub (`repo`) or a git URL (`url`) with a `ref`. One from a directory
  # names no `ref` a machine could hold, and is not compared.
  defp pins_in(settings, scope) do
    enabled = enabled(settings["enabledPlugins"])

    for {name, %{"source" => %{"ref" => ref} = source}} <- marketplaces(settings),
        is_binary(ref),
        location = source["repo"] || source["url"],
        is_binary(location) do
      %{
        marketplace: name,
        location: location,
        ref: ref,
        enabled: Enum.filter(enabled, &String.ends_with?(&1, "@" <> name)),
        scope: scope
      }
    end
  end

  defp marketplaces(%{"extraKnownMarketplaces" => %{} = marketplaces}), do: marketplaces
  defp marketplaces(_settings), do: %{}

  defp enabled(%{} = plugins), do: Enum.sort(for({id, true} <- plugins, do: id))
  defp enabled(_plugins), do: []

  # What the check prints reaches an assistant as commands, so a value from the settings that is
  # not a plain name is refused, and not printed.
  defp plain(pins) do
    if Enum.all?(pins, &plain?/1),
      do: {:ok, pins},
      else:
        {:error,
         "cannot read .claude/settings.json: a marketplace or plugin in it has a name, ref or " <>
           "repository with characters this check does not print"}
  end

  defp plain?(pin) do
    Regex.match?(@name, pin.marketplace) and Regex.match?(@ref, pin.ref) and
      Regex.match?(@location, pin.location) and
      Enum.all?(pin.enabled, &Regex.match?(@plugin_id, &1))
  end

  defp ask(runner, args) do
    case runner.run_bounded("claude", args, @timeout) do
      {output, 0} ->
        output |> listing() |> Jason.decode() |> list(args)

      {:error, :not_found} ->
        :not_installed

      {:error, :timeout} ->
        {:error, "`claude #{Enum.join(args, " ")}` did not answer in time"}

      # Its output is not printed: the message reaches an assistant as commands, and only plain
      # values go in it (`plain/1`). `claude plugin list` run by hand shows the error.
      {_output, status} ->
        {:error, "`claude #{Enum.join(args, " ")}` failed with status #{status}"}
    end
  end

  # `run_bounded/3` gives standard error with standard output, so a warning that `claude` prints
  # before its answer is left out: the answer is the JSON list from the first line that opens one.
  defp listing(output) do
    case Regex.run(~r/^\[.*\z/ms, output) do
      [json] -> json
      nil -> output
    end
  end

  defp list({:ok, entries}, args) when is_list(entries) do
    if Enum.all?(entries, &is_map/1), do: {:ok, entries}, else: unreadable(args)
  end

  defp list(_decoded, args), do: unreadable(args)

  defp unreadable(args) do
    {:error,
     "`claude #{Enum.join(args, " ")}` answered in a shape this check cannot read. Check the " <>
       "marketplaces and plugins by hand with `claude plugin marketplace list` and " <>
       "`claude plugin list`."}
  end

  defp marketplaces_held(pins, held) do
    compared =
      Enum.map(
        pins,
        &{&1, compare(&1, Enum.find(held, fn entry -> entry["name"] == &1.marketplace end))}
      )

    case for({pin, :behind} <- compared, do: marketplace_message(pin, held)) do
      [] -> {:ok, for({pin, {:ahead, ref}} <- compared, do: ahead_note(pin, ref))}
      messages -> {:error, Enum.join(messages, "\n\n")}
    end
  end

  defp compare(_pin, nil), do: :behind

  defp compare(pin, entry) do
    cond do
      (entry["repo"] || entry["url"]) != pin.location -> :behind
      entry["ref"] == pin.ref -> :same
      later?(entry["ref"], pin.ref) -> {:ahead, entry["ref"]}
      true -> :behind
    end
  end

  # A later version of the same plugin's tag: `ehos-dev-v0.13.0` against `ehos-dev-v0.12.0`.
  defp later?(held, pinned) when is_binary(held) do
    with %{"plugin" => plugin, "version" => held_version} <-
           Regex.named_captures(@versioned_ref, held),
         %{"plugin" => ^plugin, "version" => pinned_version} <-
           Regex.named_captures(@versioned_ref, pinned) do
      compare_versions(held_version, pinned_version) == :gt
    else
      _other -> false
    end
  end

  defp later?(_held, _pinned), do: false

  # A version `Version` cannot read, such as `01.2.0`, is compared as no later than any other.
  defp compare_versions(held, pinned) do
    with {:ok, held} <- Version.parse(held),
         {:ok, pinned} <- Version.parse(pinned) do
      Version.compare(held, pinned)
    else
      :error -> :lt
    end
  end

  # `ref` is a later tag of the pinned one, so it has the plain form `@versioned_ref` reads.
  defp ahead_note(pin, ref) do
    "This machine has the marketplace #{pin.marketplace} at #{ref}, a later tag than " <>
      "#{pin.ref}, which this repository pins. Its sessions load the plugins of #{ref}."
  end

  defp marketplace_message(pin, held) do
    case Enum.find(held, &(&1["name"] == pin.marketplace)) do
      nil ->
        "This machine does not have the marketplace #{pin.marketplace}, which this repository " <>
          "pins at #{pin.ref}. To add it:\n\n" <> steps(pin, 1)

      entry ->
        "This machine has the marketplace #{pin.marketplace} #{held_at(entry)}, and this " <>
          "repository pins it at #{pin.ref} from #{pin.location}. Claude Code loads the plugins " <>
          "of the tag the machine has. To move the machine to the pinned tag:\n\n" <>
          "1. In a directory outside every checkout, run " <>
          "`claude plugin marketplace remove #{pin.marketplace}`. In a checkout, this command " <>
          "also deletes the marketplace from the checkout's `.claude/settings.json`.\n" <>
          steps(pin, 2)
    end
  end

  # What `claude` reports goes in the message only in a plain form.
  defp held_at(%{"ref" => ref}) when is_binary(ref) do
    if Regex.match?(@ref, ref), do: "at #{ref}", else: "at another tag"
  end

  defp held_at(_entry), do: "at its default branch"

  defp steps(pin, first) do
    [
      "Run `claude plugin marketplace add #{pin.location}##{pin.ref}`.",
      install_step(pin.enabled, pin.scope),
      "Restart Claude Code."
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.with_index(first)
    |> Enum.map_join("\n", fn {step, number} -> "#{number}. #{step}" end)
  end

  defp install_step([], _scope), do: nil

  defp install_step(enabled, scope) do
    installs = Enum.map_join(enabled, " and ", &install_command(&1, scope))
    "At the top of this checkout, run #{installs}."
  end

  defp install_command(id, scope), do: "`claude plugin install #{id} --scope #{scope}`"

  defp plugins_installed(pins, installed, dir) do
    missing =
      for pin <- pins,
          {id, version} <- versioned(pin),
          {where, versions, scope} = installed_versions(installed, id, dir, pin.scope),
          not only_turned_off?(installed, id),
          Enum.all?(versions, &older?(&1, version)),
          do: {where, id, version, versions, scope}

    case missing do
      [] -> :ok
      _missing -> {:error, Enum.map_join(missing, "\n\n", &plugin_message/1)}
    end
  end

  # A note, not a refusal: which install a session loads, `claude` does not say. On 30 November
  # 2026, a session in a worktree did not load `ehos-core`, installed for the main checkout,
  # until an install with `--scope local` in the worktree; a session in another worktree loaded
  # `diagram-design`, installed for the main checkout alone.
  defp not_here(pins, installed, dir) do
    for pin <- pins,
        id <- pin.enabled,
        not Enum.any?(installed, &(&1["id"] == id and here?(&1, dir))),
        do:
          not_here_note(
            id,
            pin.scope,
            Enum.find(installed, &(&1["id"] == id and off_here?(&1, dir)))
          )
  end

  defp off_here?(%{"enabled" => false} = entry, dir), do: here?(Map.delete(entry, "enabled"), dir)
  defp off_here?(_entry, _dir), do: false

  # An enabled install for the user, or for this checkout.
  defp here?(%{"enabled" => false}, _dir), do: false
  defp here?(%{"scope" => "user"}, _dir), do: true

  defp here?(%{"projectPath" => path}, dir) when is_binary(path),
    do: Path.expand(path) == Path.expand(dir)

  defp here?(_entry, _dir), do: false

  defp not_here_note(id, scope, nil = _turned_off) do
    "This repository enables #{id}. This checkout has no install of it. If a session here " <>
      "does not know the skills of #{id}, run #{install_command(id, scope)} at the top of this " <>
      "checkout. Then run `/reload-plugins`, or restart Claude Code."
  end

  # It is enabled in the scope it was installed in, which `claude` names.
  defp not_here_note(id, checkout_scope, %{} = turned_off) do
    scope =
      if turned_off["scope"] in ["user", "project", "local"],
        do: turned_off["scope"],
        else: checkout_scope

    "This repository enables #{id}. An install of it that sessions here load is turned off. If a " <>
      "session here does not know the skills of #{id}, run " <>
      "`claude plugin enable #{id} --scope #{scope}` at the top of this checkout. Then run " <>
      "`/reload-plugins`, or restart Claude Code."
  end

  # The plugin whose version the tag names: `ehos-dev@ehos-tools` at 0.12.0 for
  # `ehos-dev-v0.12.0`. A plugin the tag does not name, such as `diagram-design`, has no version
  # to compare.
  defp versioned(pin) do
    for id <- pin.enabled,
        [plugin, _marketplace] = String.split(id, "@", parts: 2),
        %{"plugin" => ^plugin, "version" => version} <- [
          Regex.named_captures(@versioned_ref, pin.ref)
        ],
        do: {id, version}
  end

  # The versions of the enabled installs for this checkout or the user, which a session here
  # loads, when there are any, with the scope of those installs, which `claude plugin update`
  # takes; else of every enabled install on the machine, since which one a session loads then
  # `claude` does not say (`not_here/3`), with the scope of a new install for this checkout.
  defp installed_versions(installed, id, dir, checkout_scope) do
    enabled = for %{"id" => ^id} = entry <- installed, entry["enabled"] != false, do: entry

    case Enum.filter(enabled, &here?(&1, dir)) do
      [] -> {:machine, versions(enabled), checkout_scope}
      here -> {:here, here_versions(here), install_scope_of(here, checkout_scope)}
    end
  end

  defp versions(entries) do
    for %{"version" => version} <- entries, is_binary(version), uniq: true, do: version
  end

  # An install here that reports no version leaves none to compare: the check refuses rather
  # than take another checkout's.
  defp here_versions(here) do
    if Enum.all?(here, &is_binary(&1["version"])), do: versions(here), else: []
  end

  # The scope of the oldest install here, as `claude` names it; one it does not name plainly is
  # not printed, and the checkout's scope is.
  defp install_scope_of(here, checkout_scope) do
    # One that reports no version comes first: it is the one the refusal is about.
    oldest =
      Enum.find(here, &(not is_binary(&1["version"]))) ||
        Enum.min_by(here, & &1["version"], fn a, b -> compare_versions(a, b) != :gt end)

    case oldest["scope"] do
      scope when scope in ["user", "project", "local"] -> scope
      _other -> checkout_scope
    end
  end

  # A plugin whose every install is turned off gets the note of `not_here/3`, not a refusal.
  defp only_turned_off?(installed, id) do
    entries = Enum.filter(installed, &(&1["id"] == id))
    entries != [] and Enum.all?(entries, &(&1["enabled"] == false))
  end

  defp older?(held, pinned) do
    compare_versions(held, pinned) == :lt
  end

  defp plugin_message({:machine, id, version, held, scope}) do
    "This machine has #{held_text(held)} of #{id}, and this repository pins " <>
      "#{version}. At the top of this checkout, run #{install_command(id, scope)}, then " <>
      "restart Claude Code."
  end

  # `claude plugin install` answers that a plugin installed in the scope is installed already.
  defp plugin_message({:here, id, version, held, scope}) do
    "This checkout has #{held_text(held)} of #{id}, and this repository pins " <>
      "#{version}. At the top of this checkout, run " <>
      "`claude plugin update #{id} --scope #{scope}`, then restart Claude Code."
  end

  defp held_text([]), do: "no version"

  defp held_text(versions) do
    if Enum.all?(versions, &Regex.match?(@name, &1)),
      do: "version " <> Enum.join(versions, ", "),
      else: "another version"
  end
end
