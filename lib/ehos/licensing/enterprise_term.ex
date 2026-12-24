defmodule Ehos.Licensing.EnterpriseTerm do
  @moduledoc """
  When the installation's Enterprise licenses end, and what follows from it (D-247): the
  end of the Enterprise licenses held back to back from the one in force, so a renewal bought
  ahead moves it; from when a renewal may be asked for; and which notice the console and
  `ehosctl` give. Computed from the licenses and the clock alone.

  The two thresholds are here and nowhere else: a renewal opens, and the notice for everyone
  starts, 60 days before the end; the notice turns stronger 14 days before it.
  """

  alias Ehos.Licensing.{License, Queue}

  @day 86_400
  @renewal_days 60
  @urgent_days 14

  @typedoc """
  The term, in Unix seconds: `ends_at`, when the Enterprise licenses held end, or ended;
  `ended`, whether they did and the installation is Community again; `days_left`, whole days
  until the end, rounded up, 0 once it passed; `renewal_from`, from when a request asks for the
  next period; `renewal_open`, whether that time has come; and `notice`, `nil`, `:ending` from
  60 days before, `:urgent` from 14 days before, or `:lapsed` after the end.
  """
  @type t :: %{
          ends_at: integer(),
          ended: boolean(),
          days_left: non_neg_integer(),
          renewal_from: integer(),
          renewal_open: boolean(),
          notice: nil | :ending | :urgent | :lapsed
        }

  @doc "How many days before the end a renewal opens and the notice for everyone starts."
  @spec renewal_days() :: pos_integer()
  def renewal_days, do: @renewal_days

  @doc "How many days before the end the notice turns stronger."
  @spec urgent_days() :: pos_integer()
  def urgent_days, do: @urgent_days

  @doc """
  The term of the Enterprise licenses among `licenses` at `now`, where `ended` is when the last
  Enterprise license the installation held ended, by its `exp` or its revocation
  (`Ehos.Licensing.Queue.enterprise_ended/3`), or `nil`; `nil` when no EE license is in force and
  none ended.
  """
  @spec of([License.t()], integer(), integer() | nil) :: t() | nil
  def of(licenses, now, ended) do
    case Queue.in_force(licenses, now) do
      %License{edition: :ee} = ee -> in_force(chained(licenses, ee.exp, ee.features), now)
      %License{edition: :ce} when is_integer(ended) and ended <= now -> lapsed(ended)
      _ce_or_none -> nil
    end
  end

  # An EE license that starts by the time the ones before end, and names every feature of the
  # one in force, carries Enterprise on: one that drops a feature ends that feature's cover.
  defp chained(licenses, ends, features) do
    case Enum.filter(licenses, &carries?(&1, ends, features)) do
      [] -> ends
      next -> chained(licenses, next |> Enum.map(& &1.exp) |> Enum.max(), features)
    end
  end

  defp carries?(license, ends, features) do
    license.edition == :ee and license.nbf <= ends and license.exp > ends and
      Enum.all?(features, &(&1 in license.features))
  end

  defp in_force(ends, now) do
    days_left = div(ends - now + @day - 1, @day)
    renewal_from = ends - @renewal_days * @day

    %{
      ends_at: ends,
      ended: false,
      days_left: days_left,
      renewal_from: renewal_from,
      renewal_open: now >= renewal_from,
      notice: notice(days_left, now >= renewal_from)
    }
  end

  defp notice(days_left, _renewal_open) when days_left <= @urgent_days, do: :urgent
  defp notice(_days_left, true = _renewal_open), do: :ending
  defp notice(_days_left, false = _renewal_open), do: nil

  defp lapsed(ended) do
    %{
      ends_at: ended,
      ended: true,
      days_left: 0,
      renewal_from: ended - @renewal_days * @day,
      renewal_open: true,
      notice: :lapsed
    }
  end
end
