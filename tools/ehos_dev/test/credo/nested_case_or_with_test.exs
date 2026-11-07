Code.require_file("../../credo/nested_case_or_with.ex", __DIR__)

defmodule Ehos.Dev.Credo.NestedCaseOrWithTest do
  use Credo.Test.Case

  alias Ehos.Dev.Credo.NestedCaseOrWith

  setup_all do
    {:ok, _apps} = Application.ensure_all_started(:credo)
    :ok
  end

  test "fails a case inside a case, on the inner one's line" do
    """
    defmodule Sample do
      def run(id, actor) do
        case fetch(id) do
          {:ok, item} ->
            case authorize(item, actor) do
              :ok -> {:ok, item}
              error -> error
            end

          error ->
            error
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(NestedCaseOrWith)
    |> assert_issue(fn issue ->
      assert {issue.line_no, issue.trigger} == {5, "case"}
    end)
  end

  test "fails a with inside a case, and a case inside a with's else" do
    """
    defmodule Sample do
      def run(input) do
        case input do
          {:ok, id} ->
            with {:ok, item} <- fetch(id), do: item

          other ->
            other
        end
      end

      def other(id) do
        with {:ok, item} <- fetch(id) do
          item
        else
          reason -> case reason, do: (_ -> :error)
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(NestedCaseOrWith)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() ==
               [{5, "with"}, {16, "case"}]
    end)
  end

  test "fails a case inside an if inside a case" do
    """
    defmodule Sample do
      def run(input, flag) do
        case input do
          {:ok, value} ->
            if flag do
              case value, do: (_ -> :ok)
            end
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(NestedCaseOrWith)
    |> assert_issue(fn issue -> assert issue.line_no == 6 end)
  end

  test "passes a case inside an anonymous function inside a case, and cases one after another" do
    """
    defmodule Sample do
      def run(input) do
        case input do
          {:ok, items} -> Enum.map(items, fn item -> case item, do: (_ -> :ok) end)
          error -> error
        end
      end

      def flat(id, actor) do
        item =
          case fetch(id) do
            {:ok, item} -> item
          end

        with :ok <- authorize(item, actor), do: if(item, do: :ok)
      end
    end
    """
    |> to_source_file()
    |> run_check(NestedCaseOrWith)
    |> refute_issues()
  end

  test "passes a function or a quote defined inside a case, each a body of its own" do
    """
    defmodule Sample do
      case Mix.env() do
        :test -> def run(x), do: case(x, do: (_ -> 1))
        _env -> def run(_x), do: 0
      end

      case Code.ensure_loaded(Jason) do
        {:module, _jason} ->
          defmodule Encoder do
            case Mix.env(), do: (_ -> :ok)
          end
      end

      defmacro sample(value) do
        case value do
          nil -> quote do: case(unquote(value), do: (_ -> :none))
          _value -> value
        end
      end
    end
    """
    |> to_source_file()
    |> run_check(NestedCaseOrWith)
    |> refute_issues()
  end

  test "fails a case in an unquote, or in a function defined inside a case, nested there" do
    """
    defmodule Sample do
      defmacro sample(value) do
        case value do
          nil -> quote do: f(unquote(case value, do: (_ -> 1)))
          _value -> value
        end
      end

      case Mix.env() do
        :test ->
          def run(x) do
            case x do
              {:ok, y} -> with {:ok, z} <- y, do: z
            end
          end
      end
    end
    """
    |> to_source_file()
    |> run_check(NestedCaseOrWith)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() ==
               [{4, "case"}, {13, "with"}]
    end)
  end
end
