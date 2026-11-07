Code.require_file("../../credo/pass_through_else.ex", __DIR__)

defmodule Ehos.Dev.Credo.PassThroughElseTest do
  use Credo.Test.Case

  alias Ehos.Dev.Credo.PassThroughElse

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "fails an else whose every clause returns what it matched" do
    """
    defmodule Sample do
      def run(id) do
        with {:ok, item} <- fetch(id),
             :ok <- check(item) do
          {:ok, item}
        else
          {:error, reason} -> {:error, reason}
          {:error, _code, _detail} = refusal -> refusal
          other -> other
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(PassThroughElse)
    |> assert_issue(fn issue -> assert {issue.line_no, issue.trigger} == {3, "with"} end)
  end

  test "fails an else whose clauses pass on behind a guard or a match on either side" do
    """
    defmodule Sample do
      def run(id) do
        with {:ok, item} <- fetch(id) do
          item
        else
          {:error, reason} when is_atom(reason) -> {:error, reason}
          refusal = {:refused, _detail} -> refusal
          {:error, _code, _detail} = failure = other -> other
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(PassThroughElse)
    |> assert_issue(fn issue -> assert issue.line_no == 3 end)
  end

  test "passes an else that translates an error, even beside a clause that passes one on" do
    """
    defmodule Sample do
      def run(id) do
        with {:ok, item} <- fetch(id) do
          {:ok, item}
        else
          {:ok, _not_found} -> {:error, :not_found}
          {:error, reason} -> {:error, reason}
        end
      end

      def bare(id) do
        with {:ok, item} <- fetch(id), do: item
      end
    end
    """
    |> to_source_file()
    |> run_check(PassThroughElse)
    |> refute_issues()
  end
end
