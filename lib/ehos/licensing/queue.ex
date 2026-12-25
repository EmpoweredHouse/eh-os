defmodule Ehos.Licensing.Queue do
  @moduledoc """
  Which of an installation's licenses is in force at a time, and which it keeps (D-212): computed
  from the licenses and the clock alone, so the order in which they arrived never counts, and a
  license bought ahead takes over at its `nbf` with nothing written.

  - In force: of the EE licenses whose `nbf` has passed and whose `exp` has not, the one with the
    latest `iat`, and of two with the same `iat` the one whose `jti` sorts last; with none, the CE
    license with the latest `iat`; with none, nothing, and the installation is unregistered.
  - Kept: the latest CE license, and each EE license until a day after its `exp`, unless an EE
    license with a later `iat` covers its whole period.
  """

  alias Ehos.Licensing.License

  @margin 86_400
  @day 86_400
  @warning_days 30

  @typedoc """
  What the licenses make of the installation: unregistered with none in force, CE, EE, or CE
  again after the last EE license ended.
  """
  @type state :: :unregistered | :ce | :ee | :ee_lapsed

  @doc "How long, in seconds, an EE license is kept after its `exp`: a day."
  @spec margin() :: pos_integer()
  def margin, do: @margin

  @doc "The license in force at `now`, in seconds since the Unix epoch, or `nil`."
  @spec in_force([License.t()], integer()) :: License.t() | nil
  def in_force(licenses, now) do
    current_ee =
      Enum.filter(licenses, &(&1.edition == :ee and &1.nbf <= now and now < &1.exp))

    case current_ee do
      [] -> latest(Enum.filter(licenses, &(&1.edition == :ce)))
      ee -> latest(ee)
    end
  end

  @typedoc """
  What the installation stored of Enterprise's ends (D-247): `enterprise`, when an EE license in
  force last ended, or `nil`; and `features`, for each feature name, when an EE license in force
  that named it last ended. An end is the license's `exp`, or the moment the installation learned
  that it was revoked, if that came first. A license still held adds its own `exp` once it passes.
  """
  @type ends :: %{enterprise: integer() | nil, features: %{String.t() => integer()}}

  @typedoc """
  Whether a feature is on, or why it is off, with the date that says it (D-247): `not_licensed`,
  no license ever turned it on; `starts_later`, an EE license held names it and starts then, as
  in a gap between two licenses; `lapsed`, the last license that turned it on ended then.
  """
  @type feature_state ::
          :on | {:not_licensed, nil} | {:starts_later, integer()} | {:lapsed, integer()}

  @doc "The ends of an installation that never held an EE license."
  @spec no_ends() :: ends()
  def no_ends, do: %{enterprise: nil, features: %{}}

  @doc """
  What `licenses` make of the installation at `now`, with the `ends` it stored: with a CE license
  in force, EE lapsed when an EE license ended and none held starts later (`enterprise_ended/3`).
  """
  @spec state([License.t()], integer(), ends()) :: state()
  def state(licenses, now, ends) do
    case in_force(licenses, now) do
      %License{edition: :ee} ->
        :ee

      %License{edition: :ce} ->
        if enterprise_ended(licenses, now, ends), do: :ee_lapsed, else: :ce

      nil ->
        :unregistered
    end
  end

  @doc """
  When Enterprise last ended at `now`: the latest of the end stored and the `exp` of each EE
  license held that started and has passed; `nil` while an EE license is in force, while one held
  starts later, as in a gap, or when none ever ended.
  """
  @spec enterprise_ended([License.t()], integer(), ends()) :: integer() | nil
  def enterprise_ended(licenses, now, ends) do
    ee = Enum.filter(licenses, &(&1.edition == :ee))

    if Enum.any?(ee, &(&1.nbf > now or &1.exp > now)),
      do: nil,
      else: latest_end([ends.enterprise | ended_exps(ee, now)])
  end

  @doc """
  Whether the feature `name` is on at `now`, or why it is off (`t:feature_state/0`), from the
  licenses held and the `ends` stored. An EE license held that names it and starts later wins
  over its end: the gap before it is `starts_later`, as D-212 says.
  """
  @spec feature([License.t()], String.t(), integer(), ends()) :: feature_state()
  def feature(licenses, name, now, ends) do
    naming = Enum.filter(licenses, &(&1.edition == :ee and name in &1.features))
    ahead = for license <- naming, license.nbf > now, do: license.nbf

    cond do
      enabled?(licenses, name, now) -> :on
      ahead != [] -> {:starts_later, Enum.min(ahead)}
      ended = latest_end([ends.features[name] | ended_exps(naming, now)]) -> {:lapsed, ended}
      true -> {:not_licensed, nil}
    end
  end

  @doc """
  The end of cover of each feature on at `now` (D-247): the `exp` of the last license in an
  unbroken chain of EE licenses held that name it, from the one in force, each starting no later
  than the `exp` of the one before.
  """
  @spec cover_ends([License.t()], integer()) :: %{String.t() => integer()}
  def cover_ends(licenses, now) do
    case in_force(licenses, now) do
      %License{edition: :ee} = ee -> Map.new(ee.features, &{&1, chained(licenses, &1, ee.exp)})
      _ce_or_none -> %{}
    end
  end

  @typedoc """
  How near or how long past its end a warning is (D-247): `days_30`, `days_7` and `days_1` from
  that many days before the end; `lapse_day`, the first 24 hours after it; `lapsed`, the 29 days
  after those.
  """
  @type threshold :: :days_30 | :days_7 | :days_1 | :lapse_day | :lapsed

  @typedoc """
  A warning (D-247): the end it is about, in Unix seconds, how near or past it is, and the names of
  the features that end then, sorted.
  """
  @type warning :: %{ends_at: integer(), threshold: threshold(), features: [String.t()]}

  @typedoc "A lapse: when the features named last stopped, in Unix seconds, and their names, sorted."
  @type lapse :: %{ended_at: integer(), features: [String.t()]}

  @doc """
  The warning at `now`, of the features among `known`, or `nil` (D-247). Before an end: from 30
  days before the earliest end of cover of a feature on now (`cover_ends/2`), naming each feature
  whose cover ends then. Else, after a lapse: for 30 days after the latest end of a feature now
  `lapsed` (`lapses/4`), naming each feature that ended then. A coming end goes first, since it
  is what a person can still act on. A day counts in whole days of 24 hours from the end.
  """
  @spec warning([License.t()], integer(), ends(), [String.t()]) :: warning() | nil
  def warning(licenses, now, ends, known),
    do: ending(licenses, now, known) || lapse(licenses, now, ends, known)

  defp ending(licenses, now, known) do
    due =
      for {name, ends_at} <- cover_ends(licenses, now),
          name in known,
          ends_at - now <= @warning_days * @day,
          do: {name, ends_at}

    case due do
      [] ->
        nil

      due ->
        ends_at = due |> Enum.map(&elem(&1, 1)) |> Enum.min()
        features = for {name, ^ends_at} <- due, do: name
        %{ends_at: ends_at, threshold: before(ends_at - now), features: Enum.sort(features)}
    end
  end

  defp before(left) when left <= @day, do: :days_1
  defp before(left) when left <= 7 * @day, do: :days_7
  defp before(_left), do: :days_30

  defp lapse(licenses, now, ends, known) do
    case lapses(licenses, now, ends, known) do
      [%{ended_at: at, features: features} | _older] when now - at < @warning_days * @day ->
        %{ends_at: at, threshold: since(now - at), features: features}

      _none ->
        nil
    end
  end

  defp since(passed) when passed < @day, do: :lapse_day
  defp since(_passed), do: :lapsed

  @doc """
  The features among `known` that are `lapsed` at `now` (`feature/4`), grouped by the UTC day on
  which they last stopped, the latest first: a person reads a lapse by its day, so two ends on one
  day are one lapse, at the later of the two.
  """
  @spec lapses([License.t()], integer(), ends(), [String.t()]) :: [lapse()]
  def lapses(licenses, now, ends, known) do
    for name <- Enum.uniq(known), {:lapsed, at} <- [feature(licenses, name, now, ends)] do
      {at, name}
    end
    |> Enum.group_by(fn {at, _name} -> div(at, @day) end)
    |> Enum.map(fn {_day, ended} ->
      %{
        ended_at: ended |> Enum.map(&elem(&1, 0)) |> Enum.max(),
        features: ended |> Enum.map(&elem(&1, 1)) |> Enum.sort()
      }
    end)
    |> Enum.sort_by(& &1.ended_at, :desc)
  end

  @doc "Whether `ends_at` is still ahead at `now` (`:ending`) or has passed (`:lapsed`)."
  @spec side(integer(), integer()) :: :ending | :lapsed
  def side(ends_at, now) when ends_at > now, do: :ending
  def side(_ends_at, _now), do: :lapsed

  @doc "The whole days from `now` until `ends_at`, rounded up, and 0 once it has passed."
  @spec days_left(integer(), integer()) :: non_neg_integer()
  def days_left(ends_at, now), do: max(div(ends_at - now + @day - 1, @day), 0)

  defp chained(licenses, name, ends) do
    case for(l <- licenses, carries?(l, name, ends), do: l.exp) do
      [] -> ends
      exps -> chained(licenses, name, Enum.max(exps))
    end
  end

  defp carries?(license, name, ends),
    do:
      license.edition == :ee and name in license.features and license.nbf <= ends and
        license.exp > ends

  defp ended_exps(licenses, now), do: for(l <- licenses, l.nbf <= l.exp, l.exp <= now, do: l.exp)

  defp latest_end(ends) do
    case Enum.reject(ends, &is_nil/1) do
      [] -> nil
      known -> Enum.max(known)
    end
  end

  @doc "The licenses of `licenses` the installation keeps at `now`, in no particular order."
  @spec held([License.t()], integer()) :: [License.t()]
  def held(licenses, now) do
    {ce, ee} = Enum.split_with(licenses, &(&1.edition == :ce))
    ee = Enum.filter(ee, &(&1.exp + @margin > now))
    covered = Enum.filter(ee, fn license -> Enum.any?(ee, &covers?(&1, license)) end)

    List.wrap(latest(ce)) ++ (ee -- covered)
  end

  @doc "Whether `feature` is on at `now`: the license in force is EE and names it."
  @spec enabled?([License.t()], String.t(), integer()) :: boolean()
  def enabled?(licenses, feature, now) do
    case in_force(licenses, now) do
      %License{edition: :ee, features: features} -> feature in features
      _ce_or_none -> false
    end
  end

  defp covers?(later, license),
    do: later.iat > license.iat and later.nbf <= license.nbf and later.exp >= license.exp

  defp latest([]), do: nil
  defp latest(licenses), do: Enum.max_by(licenses, &{&1.iat, &1.jti})
end
