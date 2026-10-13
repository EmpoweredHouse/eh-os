defmodule Ehos.Telemetry.Query do
  @moduledoc """
  What a person asks of the logs, checked and written as LogsQL (#464).

  A filter given is refused when it is not one EHOS writes into a query, rather than passed on: a
  duration or a time for `since`, a cursor this module gave for `after`, a limit within bounds.
  Text is quoted, so it is matched as text. None of this is the boundary between applications:
  the store applies the tenant and the stream filter to whatever the query says (D-94).

  A reading without `since` reads the last hour (the user's choice, #464): the whole retention,
  seven days, is read only when asked for. A duration is turned into the time it names when the
  first page is read, so every later page reads the same range.
  """

  # A time as the store writes a line's: UTC, to at most the nanosecond.
  @store_time ~r/\A(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,9}))?Z\z/

  @default_limit 100
  @max_limit 1_000
  @max_text_length 256
  @max_text_bytes 1_024
  @default_since {1, "h"}

  @seconds %{"s" => 1, "m" => 60, "h" => 3_600, "d" => 86_400}

  @enforce_keys [:since, :limit]
  defstruct [:image, :since, :after, :text, :limit]

  @typedoc """
  A page's place: the time of the last line before it, and whether lines at that time are on this
  page (`:at_or_before`, when the page before left them out) or were all on the one before.
  """
  @type cursor :: {String.t(), :at_or_before | :before}

  @typedoc """
  A reading's filters: the image of a deployment (`ehos.image`, D-93's clarification), the
  earliest time, the place of the page before, a text, and how many lines.
  """
  @type t :: %__MODULE__{
          image: String.t() | nil,
          since: DateTime.t(),
          after: cursor() | nil,
          text: String.t() | nil,
          limit: pos_integer()
        }

  @doc "The most lines one reading returns."
  @spec max_limit() :: pos_integer()
  def max_limit, do: @max_limit

  @doc """
  The filters in `params`, as the console and the API send them: `"since"` (`15m`, `2h`, `7d`, or
  an ISO 8601 time; an hour before `now` when missing), `"grep"`, `"limit"` and `"after"`, each
  optional, an empty one as missing. The image is the caller's to add, from a deployment it has
  checked. Anything else in `params` is ignored.
  """
  @spec parse(map(), DateTime.t()) :: {:ok, t()} | {:error, {:invalid, [String.t()]}}
  def parse(params, now \\ DateTime.utc_now()) when is_map(params) do
    {fields, refusals} =
      Enum.reduce(
        [
          since: &since(&1, now),
          text: &text/1,
          limit: &limit/1,
          after: &decode_cursor/1
        ],
        {%{}, []},
        fn {field, parse}, {fields, refusals} ->
          case params |> Map.get(param(field)) |> given() |> parse.() do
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

  defp given(""), do: nil
  defp given(value), do: value

  defp since(nil, now), do: ago(@default_since, now)

  defp since(given, now) when is_binary(given) do
    case Regex.run(~r/\A([1-9][0-9]{0,3})([smhd])\z/, given, capture: :all_but_first) do
      [count, unit] -> ago({String.to_integer(count), unit}, now)
      nil -> at(given)
    end
  end

  defp since(_given, _now), do: since_refused()

  defp ago({count, unit}, now),
    do: {:ok, now |> DateTime.add(-count * @seconds[unit], :second) |> DateTime.truncate(:second)}

  # A time from year 1000 on, as LogsQL reads one: ISO 8601 takes negative years too.
  defp at(given) do
    with true <- Regex.match?(~r/\A[1-9]\d{3}-\d{2}-\d{2}T/, given),
         {:ok, at, _offset} <- DateTime.from_iso8601(given) do
      {:ok, DateTime.truncate(at, :second)}
    else
      _not_a_time -> since_refused()
    end
  end

  defp since_refused, do: {:error, "since is a duration such as 15m, 2h or 7d, or a time"}

  defp text(nil), do: {:ok, nil}

  # Bounded in bytes as well: a character can be a letter and any number of marks.
  defp text(given) when is_binary(given) and byte_size(given) <= @max_text_bytes do
    if String.valid?(given) and String.length(given) <= @max_text_length,
      do: {:ok, given},
      else: text(:invalid)
  end

  defp text(_given), do: {:error, "grep is at most #{@max_text_length} characters of text"}

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(given) when is_binary(given) do
    case Integer.parse(given) do
      {limit, ""} -> limit(limit)
      _other -> limit(:invalid)
    end
  end

  defp limit(given) when is_integer(given) and given in 1..@max_limit, do: {:ok, given}
  defp limit(_given), do: {:error, "limit is a number from 1 to #{@max_limit}"}

  @doc "A page's cursor as the API hands it over: opaque, and only what `parse/2` reads back."
  @spec encode_cursor(cursor()) :: String.t()
  def encode_cursor({time, kind}) when kind in [:at_or_before, :before],
    do: Base.url_encode64(Jason.encode!([time, Atom.to_string(kind)]), padding: false)

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(given) when is_binary(given) do
    with {:ok, json} <- Base.url_decode64(given, padding: false),
         {:ok, [time, kind]} when kind in ["at_or_before", "before"] <- Jason.decode(json),
         true <-
           is_binary(time) and
             Regex.match?(~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?Z\z/, time),
         {:ok, _at, 0} <- DateTime.from_iso8601(time) do
      {:ok, {time, String.to_existing_atom(kind)}}
    else
      _other -> decode_cursor(:invalid)
    end
  end

  defp decode_cursor(_given), do: {:error, "after is not a cursor this API gave"}

  @doc """
  The LogsQL for `query`: its filters, newest line first, one line more than its limit, so the
  reader knows whether there is a page after.
  """
  @spec logsql(t()) :: String.t()
  def logsql(%__MODULE__{} = query) do
    filters =
      Enum.reject(
        [
          image_filter(query.image),
          "_time:>=#{DateTime.to_iso8601(query.since)}",
          after_filter(query.after),
          text_filter(query.text)
        ],
        &is_nil/1
      )

    "#{Enum.join(filters, " ")} | sort by (_time desc) | limit #{query.limit + 1}"
  end

  @doc """
  The LogsQL for a tail of `query`: its deployment and its text alone. A tail reads from now, in no
  order but the store's, with no end (D-97).
  """
  @spec tail_logsql(t()) :: String.t()
  def tail_logsql(%__MODULE__{} = query) do
    case Enum.reject([image_filter(query.image), text_filter(query.text)], &is_nil/1) do
      [] -> "*"
      filters -> Enum.join(filters, " ")
    end
  end

  defp image_filter(nil), do: nil
  defp image_filter(image), do: "ehos.image:=#{quote_text(image)}"

  # A substring anywhere in the line, as grep finds it; `~` would read it as a regexp.
  defp text_filter(nil), do: nil
  defp text_filter(text), do: "*#{quote_text(text)}*"

  defp after_filter(nil), do: nil
  defp after_filter({time, :at_or_before}), do: "_time:<=#{nanoseconds(time)}"
  defp after_filter({time, :before}), do: "_time:<#{nanoseconds(time)}"

  # The store reads a time to the precision written: `_time:<=…:02Z` is up to the end of that
  # second, not the instant. A line's time is written to the nanosecond, so lines after it in that
  # second are not read again.
  @doc """
  A line's time, as the store writes it, to the nanosecond: `…:02Z` and `…:02.5Z` become
  `…:02.000000000Z` and `…:02.500000000Z`, so two such times compare as strings.
  """
  @spec nanoseconds(String.t()) :: String.t()
  def nanoseconds(time) do
    case Regex.run(@store_time, time, capture: :all_but_first) do
      [seconds] -> "#{seconds}.000000000Z"
      [seconds, fraction] -> "#{seconds}.#{String.pad_trailing(fraction, 9, "0")}Z"
      # Not one the store writes: left as it is.
      nil -> time
    end
  end

  @doc "Whether `time` is one as the store writes it: UTC, `Z`, to at most the nanosecond."
  @spec store_time?(term()) :: boolean()
  def store_time?(time), do: is_binary(time) and Regex.match?(@store_time, time)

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
