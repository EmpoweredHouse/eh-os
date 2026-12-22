defmodule Ehos.ArchitectureWorkflowsTest do
  # D-258: runs the workflows' own scripts, so what a test shows is what CI does.
  use ExUnit.Case, async: true

  @moduletag :tmp_dir

  @issues ".github/workflows/architecture-issues.yml"
  @waits ".github/workflows/architecture-waits.yml"
  @page "docs/architecture/application/reachability.md"
  @url "https://github.com/EmpoweredHouse"

  describe "a pull request that closes an issue a page links" do
    # #1448 closed #1371 and left "no test runs the two halves together yet" on the page.
    test "fails when the page does not change, naming the page and the issue", %{tmp_dir: dir} do
      repository(dir, %{@page => "No test runs it yet ([#1371](#{@url}/eh-os/issues/1371)).\n"})
      commit(dir, %{"test/flow_test.exs" => "test\n"})

      for body <- [
            "Closes #1446, closes #1371\n",
            "fixes: EmpoweredHouse/eh-os#1371",
            "Resolves #{@url}/eh-os/issues/1371\r\n",
            "Closes #1371\n\n<!-- No architecture change: a template's comment -->",
            "Closes #1371\n\nNo architecture change:\n"
          ] do
        assert {1, log} = check_issues(dir, body)
        assert log =~ "#{@page} (#1371)", body
      end
    end

    test "passes once the page changes, or the description says why not", %{tmp_dir: dir} do
      repository(dir, %{@page => "No test runs it yet ([#1371](#{@url}/eh-os/issues/1371)).\n"})
      commit(dir, %{"test/flow_test.exs" => "test\n"})

      assert {0, _log} =
               check_issues(
                 dir,
                 "Closes #1371\n\nNo architecture change: the page cites history."
               )

      commit(dir, %{@page => "A test runs it ([#1371](#{@url}/eh-os/issues/1371)).\n"})
      assert {0, _log} = check_issues(dir, "Closes #1371")
    end

    test "passes when it closes no issue that a page links", %{tmp_dir: dir} do
      repository(dir, %{
        @page =>
          "[#1371](#{@url}/eh-os/issues/1371), [ehos-tools#13](#{@url}/ehos-tools/issues/13)\n",
        "docs/plans/a-plan.md" => "[#13](#{@url}/eh-os/issues/13)\n"
      })

      commit(dir, %{"lib/a.ex" => "a\n"})

      for body <- ["", "Part of #1371", "Closes #13", "Closes EmpoweredHouse/ehos-tools#1371"],
          do: assert({0, _log} = check_issues(dir, body), body)
    end
  end

  describe "each night, a sentence that waits for an issue of another repository" do
    test "opens an issue that names the page once the issue is closed", %{tmp_dir: dir} do
      repository(dir, %{
        @page => """
        - **A real application cannot send a seed yet.** The generator does not
          write it ([#306](#{@url}/ehos_contract/issues/306)).
        - `ehosctl` cannot do it yet ([#7](#{@url}/ehos-tools/issues/7)).
        """
      })

      assert {0, _log} = check_waits(dir, closed: [306], open_issue: nil)

      assert [create] = calls(dir)

      assert create =~
               "issue create --title An architecture page waits for an issue that is closed"

      assert create =~ "- `#{@page}` waits for EmpoweredHouse/ehos_contract#306, which is closed."
      assert create =~ "--label follow-up"
      refute create =~ "ehos-tools#7"
    end

    test "rewrites the issue that is open already", %{tmp_dir: dir} do
      repository(dir, %{@page => "Not built ([#7](#{@url}/ehos-tools/issues/7)).\n"})

      assert {0, _log} = check_waits(dir, closed: [7], open_issue: 42)
      assert ["issue edit 42 --body " <> _body] = calls(dir)
    end

    test "opens nothing for a sentence that waits for nothing", %{tmp_dir: dir} do
      repository(dir, %{
        @page => """
        EHOS keeps none so far. The library reads it ([#306](#{@url}/ehos_contract/issues/306)).

        Not yet confined ([#846](#{@url}/eh-os/issues/846)).
        """
      })

      assert {0, _log} = check_waits(dir, closed: [306, 846], open_issue: nil)
      assert calls(dir) == []
    end

    test "fails when GitHub does not answer", %{tmp_dir: dir} do
      repository(dir, %{@page => "Not built ([#7](#{@url}/ehos-tools/issues/7)).\n"})

      assert {1, _log} = check_waits(dir, closed: :no_answer, open_issue: nil)
      assert calls(dir) == []
    end
  end

  defp repository(dir, files) do
    git(dir, ~w(init --quiet))
    commit(dir, files)
  end

  defp commit(dir, files) do
    for {path, text} <- files do
      path = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end

    git(dir, ["add", "--" | Map.keys(files)])

    git(
      dir,
      ~w(-c user.name=test -c user.email=test@example.test -c commit.gpgsign=false) ++
        ~w(commit --quiet --no-verify -m change)
    )
  end

  defp git(dir, args), do: {_out, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true)

  defp check_issues(dir, body), do: run(dir, script(@issues, "pages"), [{"BODY", body}])

  # `gh` stands first on the PATH: it answers an issue's state and the open issue's number, and
  # writes down each call that changes something.
  defp check_waits(dir, closed: closed, open_issue: open_issue) do
    bin = Path.join(dir, ".bin")
    File.mkdir_p!(bin)

    state =
      case closed do
        :no_answer ->
          "echo 'HTTP 502' >&2; exit 1"

        numbers ->
          "case \"${2##*/}\" in #{Enum.join(numbers, "|")}) echo closed ;; *) echo open ;; esac"
      end

    gh = Path.join(bin, "gh")

    File.write!(gh, """
    #!/usr/bin/env bash
    case "$1 $2" in
      "api "*) #{state} ;;
      "issue list") echo "#{open_issue}" ;;
      *) printf '%s\\0' "$*" >> "$CALLS" ;;
    esac
    """)

    File.chmod!(gh, 0o755)

    run(dir, script(@waits, "waits"), [
      {"PATH", bin <> ":" <> System.fetch_env!("PATH")},
      {"CALLS", Path.join(dir, ".calls")}
    ])
  end

  defp calls(dir) do
    case File.read(Path.join(dir, ".calls")) do
      {:ok, calls} -> String.split(calls, <<0>>, trim: true)
      {:error, :enoent} -> []
    end
  end

  defp script(workflow, id) do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(workflow)
    [{_name, %{"steps" => steps}}] = Map.to_list(jobs)
    Enum.find(steps, &(&1["id"] == id))["run"]
  end

  defp run(dir, script, env) do
    {log, status} =
      System.cmd("bash", ["-c", script], cd: dir, env: env, stderr_to_stdout: true)

    {status, log}
  end
end
