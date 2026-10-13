defmodule Ehos.Telemetry.Query do
  @moduledoc """
  What a person asks of the logs, checked and written as LogsQL (#464).

  A filter given is refused when it is not one EHOS writes into a query, rather than passed on: a
  duration or a time for `since`, a cursor this module gave for `after`, a limit within bounds.
  Text is quoted, so it is matched as text. None of this is the boundary between applications:
  the store applies the tenant and the stream filter to whatever the query says (D-94).
  """

  @default_limit 100
  @max_limit 1_000
  @max_text_length 256

  @enforce_keys [:limit]
  defstruct [:image, :since, :after, :text, :limit]

  @typedoc """
  A reading's filters: the image of a deployment (`ehos.image`, D-93's clarification), the
  earliest time, the cursor of the page before, a text, and how many lines.
  """
  @type t :: %__MODULE__{
          image: String.t() | nil,
          since: {:ago, pos_integer(), String.t()} | {:at, DateTime.t()} | nil,
          after: String.t() | nil,
          text: String.t() | nil,
          limit: pos_integer()
        }

  @doc "The most lines one reading returns."
  @spec max_limit() :: pos_integer()
  def max_limit, do: @max_limit

  @doc """
  The filters in `params`, as the console and the API send them: `"since"` (`15m`, `2h`, `7d`, or
  an ISO 8601 time), `"grep"`, `"limit"` and `"after"`, each optional. The image is the caller's
  to add, from a deployment it has checked. Anything else in `params` is ignored.
  """
  @spec parse(map()) :: {:ok, t()} | {:error, {:invalid, [String.t()]}}
  def parse(params) when is_map(params) do
    {fields, refusals} =
      Enum.reduce(
        [since: &since/1, text: &text/1, limit: &limit/1, after: &cursor/1],
        {%{}, []},
        fn {field, parse}, {fields, refusals} ->
          case parse.(Map.get(params, param(field))) do
            {:ok, value} -> {Map.put(fields, field, value), refusals}
            {:error, refusal} -> {fields, [refusal | refusals]}
          end
        end
      )

    case refusals do
      [] -> {:ok, struct!(__MODULE__, fields)}
      refusals -> {:error, {:invalid, Enum.reverse(refusals)}}
    end
  end

  defp param(:text), do: "grep"
  defp param(field), do: Atom.to_string(field)

  defp since(nil), do: {:ok, nil}
  defp since(""), do: {:ok, nil}

  defp since(given) when is_binary(given) do
    case Regex.run(~r/\A([1-9][0-9]{0,3})([smhd])\z/, given) do
      [_all, count, unit] ->
        {:ok, {:ago, String.to_integer(count), unit}}

      nil ->
        case DateTime.from_iso8601(given) do
          {:ok, at, _offset} -> {:ok, {:at, DateTime.truncate(at, :second)}}
          {:error, _reason} -> {:error, "since is a duration such as 15m, 2h or 7d, or a time"}
        end
    end
  end

  defp since(_given), do: {:error, "since is a duration such as 15m, 2h or 7d, or a time"}

  defp text(nil), do: {:ok, nil}
  defp text(""), do: {:ok, nil}

  defp text(given) when is_binary(given) do
    if String.valid?(given) and String.length(given) <= @max_text_length,
      do: {:ok, given},
      else: {:error, "grep is at most #{@max_text_length} characters of text"}
  end

  defp text(_given), do: {:error, "grep is at most #{@max_text_length} characters of text"}

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(given) when is_binary(given) do
    case Integer.parse(given) do
      {limit, ""} -> limit(limit)
      _other -> {:error, "limit is a number from 1 to #{@max_limit}"}
    end
  end

  defp limit(given) when is_integer(given) and given in 1..@max_limit, do: {:ok, given}
  defp limit(_given), do: {:error, "limit is a number from 1 to #{@max_limit}"}

  defp cursor(nil), do: {:ok, nil}

  # A line's own `_time`, as the store wrote it: RFC 3339 in UTC, to the nanosecond.
  defp cursor(given) when is_binary(given) do
    if Regex.match?(~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?Z\z/, given),
      do: {:ok, given},
      else: {:error, "after is not a cursor this API gave"}
  end

  defp cursor(_given), do: {:error, "after is not a cursor this API gave"}

  @doc """
  The LogsQL for `query`: its filters, newest line first, one line more than its limit, so the
  reader knows whether there is a page after.
  """
  @spec logsql(t()) :: String.t()
  def logsql(%__MODULE__{} = query) do
    filters =
      Enum.reject(
        [
          query.image && "ehos.image:=#{quote_text(query.image)}",
          since_filter(query.since),
          query.after && "_time:<#{query.after}",
          # A substring anywhere in the line, as grep finds it; `~` would read it as a regexp.
          query.text && "*#{quote_text(query.text)}*"
        ],
        &is_nil/1
      )

    where = if filters == [], do: "*", else: Enum.join(filters, " ")
    "#{where} | sort by (_time desc) | limit #{query.limit + 1}"
  end

  defp since_filter(nil), do: nil
  defp since_filter({:ago, count, unit}), do: "_time:#{count}#{unit}"
  defp since_filter({:at, at}), do: "_time:>=#{DateTime.to_iso8601(at)}"

  @doc """
  `text` as a LogsQL quoted string: a backslash and a double quote escaped, so nothing in it ends
  the string. Also used for the stream filter's values.
  """
  @spec quote_text(String.t()) :: String.t()
  def quote_text(text) when is_binary(text) do
    escaped =
      text
      |> String.replace("\\", "\\\\")
      |> String.replace("\"", "\\\"")
      |> String.replace("\n", "\\n")
      |> String.replace("\r", "\\r")

    ~s("#{escaped}")
  end
end
