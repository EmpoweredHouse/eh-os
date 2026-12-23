defmodule Ehos.ArchitectureWorkflowsTest do
  # D-258: runs the workflows' own scripts, so what a test shows is what CI does.
  use ExUnit.Case, async: true

  alias Ehos.GitCheckout

  @moduletag :tmp_dir

  @issues ".github/workflows/architecture-issues.yml"
  @waits ".github/workflows/architecture-waits.yml"
  @page "docs/architecture/application/reachability.md"
  @url "https://github.com/EmpoweredHouse"

  # When an issue closed, in seconds: before every commit of a test, or after it.
  @before 1
  @later 99_999_999_999

  describe "a pull request that closes an issue a page links" do
    # #1448 closed #1371 and left "no test runs the two halves together yet" on the page.
    test "fails when the page does not change, naming the page and the issue", %{tmp_dir: dir} do
      repository(dir, %{@page => "No test runs it yet ([#1371](#{@url}/eh-os/issues/1371)).\n"})
      GitCheckout.commit!(dir, %{"test/flow_test.exs" => "test\n"})

      for body <- [
            "Closes #1446, closes #1371\n",
            "fixes: EmpoweredHouse/eh-os#1371",
            "Resolves #{@url}/eh-os/issues/1371\r\n",
            "Closes #1371\n\n<!-- No architecture change: a template's comment -->",
            "Closes #1371\n\nNo architecture change:\n",
            "``` mix test``` passes\n\nCloses #1371\n\n```\na\n```\n",
            "````md\n```\n````\n\nCloses #1371\n\n```\na\n```\n"
          ] do
        assert {1, log} = check_issues(dir, body)
        assert log =~ "#{@page} (#1371)", body
      end
    end

    test "passes once the page changes, or the description says why not", %{tmp_dir: dir} do
      repository(dir, %{@page => "No test runs it yet ([#1371](#{@url}/eh-os/issues/1371)).\n"})
      GitCheckout.commit!(dir, %{"test/flow_test.exs" => "test\n"})

      assert {0, _log} =
               check_issues(
                 dir,
                 "Closes #1371\n\nNo architecture change: the page cites history."
               )

      GitCheckout.commit!(dir, %{
        @page => "A test runs it ([#1371](#{@url}/eh-os/issues/1371)).\n"
      })

      assert {0, _log} = check_issues(dir, "Closes #1371")
    end

    test "passes when it closes no issue that a page links", %{tmp_dir: dir} do
      repository(dir, %{
        @page =>
          "[#1371](#{@url}/eh-os/issues/1371), [ehos-tools#13](#{@url}/ehos-tools/issues/13)\n",
        "docs/plans/a-plan.md" => "[#13](#{@url}/eh-os/issues/13)\n"
      })

      GitCheckout.commit!(dir, %{"lib/a.ex" => "a\n"})

      for body <- [
            "",
            "`Closes #1371`",
            "``Closes #1371``",
            "~~~\nCloses #1371",
            "```\nCloses #1371\n```\n",
            "Part of #1371",
            "Closes #13",
            "Closes EmpoweredHouse/ehos-tools#1371"
          ],
          do: assert({0, _log} = check_issues(dir, body), body)
    end
  end

  # With `printf | grep -q` under pipefail, a long description lost its line.
  test "a reason at the top of a long description is read", %{tmp_dir: dir} do
    repository(dir, %{@page => "None yet ([#1371](#{@url}/eh-os/issues/1371)).\n"})
    GitCheckout.commit!(dir, %{"lib/a.ex" => "a\n"})

    body =
      "No architecture change: it is true.\nCloses #1371\n" <>
        String.duplicate("a line\n", 17_000)

    assert {0, _log} = check_issues(dir, body)
  end

  describe "each night, a page that links an issue of another repository" do
    test "opens an issue when the sentence says not yet and the issue is closed", %{tmp_dir: dir} do
      repository(dir, %{
        @page => """
        - **A real application cannot send a seed yet.** The generator does not
          write it yet: [#306](#{@url}/ehos_contract/issues/306).
        - `ehosctl` cannot do it yet ([#7](#{@url}/ehos-tools/issues/7)).
        """
      })

      assert {0, _log} = check_waits(dir, %{306 => @before})
      assert [create] = calls(dir)

      assert create =~
               "issue create --title An architecture page waits for an issue that is closed"

      assert create =~ "- `#{@page}` links EmpoweredHouse/ehos_contract#306, which is closed."
      assert create =~ "--label follow-up"
      refute create =~ "ehos-tools#7"
    end

    test "reports a passage that nobody changed since its issue closed, whatever it says", %{
      tmp_dir: dir
    } do
      repository(dir, %{
        @page => """
        EHOS keeps none so far. The table can be changed ([#334](#{@url}/ehos_contract/issues/334)).

        | A row | The library reads it | [#306](#{@url}/ehos_contract/issues/306) |
        """
      })

      assert {0, _log} = check_waits(dir, %{334 => @later, 306 => @before})
      assert [create] = calls(dir)
      assert create =~ "ehos_contract#334"
      refute create =~ "ehos_contract#306"
    end

    test "rewrites the open issue, with a comment, only when its list changed", %{tmp_dir: dir} do
      repository(dir, %{@page => "Not built ([#7](#{@url}/ehos-tools/issues/7)).\n"})
      line = "- `#{@page}` links EmpoweredHouse/ehos-tools#7, which is closed."

      assert {0, _log} = check_waits(dir, %{7 => @before}, "Before.\r\n\r\n#{line}\r\n\r\nAfter.")
      assert calls(dir) == []

      assert {0, _log} = check_waits(dir, %{7 => @before}, "- `another.md` links an issue.")
      assert ["issue edit 42 --body " <> body, "issue comment 42 --body " <> comment] = calls(dir)
      assert body =~ line
      assert comment =~ line
    end

    test "rewrites the open issue when a page left the list", %{tmp_dir: dir} do
      repository(dir, %{@page => "Not built ([#7](#{@url}/ehos-tools/issues/7)).\n"})

      report = """
      Before.

      - `docs/ARCHITECTURE.md` links EmpoweredHouse/ehos-tools#7, which is closed.
      - `#{@page}` links EmpoweredHouse/ehos-tools#7, which is closed.

      After.
      """

      assert {0, _log} = check_waits(dir, %{7 => @before}, report)
      assert ["issue edit 42 " <> edit, "issue comment 42 " <> _comment] = calls(dir)
      refute edit =~ "docs/ARCHITECTURE.md"
    end

    test "a new paragraph above a passage is no change of the passage", %{tmp_dir: dir} do
      passage = "The table can be changed ([#7](#{@url}/ehos-tools/issues/7)).\n"
      repository(dir, %{})

      write_at(dir, passage, 1_700_000_000)
      write_at(dir, "New.\n\n" <> passage, 1_700_009_999)
      assert {0, _log} = check_waits(dir, %{7 => 1_700_005_000})
      assert ["issue create " <> _create] = calls(dir)

      write_at(dir, "New.\n\nIt still can. " <> passage, 1_700_009_999)
      assert {0, _log} = check_waits(dir, %{7 => 1_700_005_000})
      assert calls(dir) == []
    end

    test "names a page once for an issue it links twice", %{tmp_dir: dir} do
      link = "([#7](#{@url}/ehos-tools/issues/7))"
      repository(dir, %{@page => "Not built #{link}.\n\nIt can be changed #{link}.\n"})
      assert {0, _log} = check_waits(dir, %{7 => @later})
      assert [create] = calls(dir)
      assert [_before, _after] = String.split(create, "ehos-tools#7")
    end

    test "closes the open issue once no page is left, and opens none", %{tmp_dir: dir} do
      repository(dir, %{
        @page => """
        The library reads it ([#306](#{@url}/ehos_contract/issues/306)).

        Not yet confined ([#846](#{@url}/eh-os/issues/846)).
        """
      })

      closed = %{306 => @before, 846 => @later}
      assert {0, _log} = check_waits(dir, closed)
      assert calls(dir) == []

      assert {0, _log} = check_waits(dir, closed, "- `#{@page}` links an issue.")
      assert ["issue close 42 " <> _comment] = calls(dir)
    end

    test "reports what it could read, closes nothing, and fails when GitHub does not answer", %{
      tmp_dir: dir
    } do
      repository(dir, %{@page => "Not built ([#7](#{@url}/ehos-tools/issues/7)).\n"})
      assert {1, log} = check_waits(dir, %{7 => :no_answer}, "- `#{@page}` links an issue.")
      assert log =~ "EmpoweredHouse/ehos-tools#7"
      assert calls(dir) == []

      GitCheckout.commit!(dir, %{
        "docs/ARCHITECTURE.md" => "Not built ([#8](#{@url}/ehos-tools/issues/8)).\n"
      })

      assert {1, _log} = check_waits(dir, %{7 => :no_answer, 8 => @before})
      assert ["issue create " <> _create] = calls(dir)
    end
  end

  defp repository(dir, files) do
    GitCheckout.init!(dir)
    GitCheckout.commit!(dir, files)
  end

  # A commit of the page whose committer's time, which git blame gives, is `time`.
  defp write_at(dir, text, time) do
    File.mkdir_p!(Path.dirname(Path.join(dir, @page)))
    File.write!(Path.join(dir, @page), text)
    GitCheckout.git!(dir, ["add", "--all"])

    {_out, 0} =
      System.cmd(
        "git",
        ~w(-c user.name=EHOS -c user.email=ehos@example.com -c commit.gpgsign=false) ++
          ~w(-c core.hooksPath=/dev/null commit --quiet --message change),
        cd: dir,
        env: [{"GIT_COMMITTER_DATE", "@#{time} +0000"}],
        stderr_to_stdout: true
      )
  end

  defp check_issues(dir, body), do: run(dir, script(@issues, "pages"), [{"BODY", body}])

  # `gh` stands first on the PATH: it answers when an issue closed, 0 for one that is open, and the
  # report that is open already, and writes down each call that changes something.
  defp check_waits(dir, closed, report \\ nil) do
    bin = Path.join(dir, ".git/bin")
    File.mkdir_p!(bin)
    File.write!(Path.join(bin, "report"), report || "")

    states =
      Enum.map_join(closed, "\n", fn
        {number, :no_answer} -> "    */issues/#{number}) echo 'HTTP 502' >&2; exit 1 ;;"
        {number, time} -> "    */issues/#{number}) echo #{time} ;;"
      end)

    gh = Path.join(bin, "gh")

    File.write!(gh, """
    #!/usr/bin/env bash
    case "$1 $2" in
      "api "*) case "$2" in
    #{states}
        *) echo 0 ;;
      esac ;;
      "issue list") echo "#{report && 42}" ;;
      "issue view") cat "${0%/*}/report" ;;
      *) printf '%s\\0' "$*" >> "$CALLS" ;;
    esac
    """)

    File.chmod!(gh, 0o755)
    File.rm(calls_file(dir))

    run(dir, script(@waits, "waits"), [
      {"PATH", bin <> ":" <> System.fetch_env!("PATH")},
      {"CALLS", calls_file(dir)}
    ])
  end

  defp calls(dir) do
    case File.read(calls_file(dir)) do
      {:ok, calls} -> String.split(calls, <<0>>, trim: true)
      {:error, :enoent} -> []
    end
  end

  defp calls_file(dir), do: Path.join(dir, ".git/calls")

  defp script(workflow, id) do
    %{"jobs" => jobs} = YamlElixir.read_from_file!(workflow)
    [{_name, %{"steps" => steps}}] = Map.to_list(jobs)
    Enum.find(steps, &(&1["id"] == id))["run"]
  end

  # GitHub runs a step's script with `bash -e`.
  defp run(dir, script, env) do
    {log, status} =
      System.cmd("bash", ["-e", "-c", script], cd: dir, env: env, stderr_to_stdout: true)

    {status, log}
  end
end
