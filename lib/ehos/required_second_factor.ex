defmodule Ehos.RequiredSecondFactor do
  @moduledoc """
  An administrator of the platform requires a second factor of every person from a day, moves
  the day, or turns the requirement off (D-257, #2952). `Ehos.Accounts` keeps the day and holds
  each session to it; this module decides each change.

  - Each change needs `ehos.second_factor_requirement.manage` at the platform, which only
    `ehos.administrator` holds, and a person who sets a day has a second factor of their own.
  - Turning the requirement on, and a day before the one set, widen what it asks for, so each
    asks the Enterprise license for `required_second_factor` (D-247). Turning it off, a later day
    and the same day ask nothing of it: what narrows access or protects never waits for a license
    (D-212).
  - A day is today or later, in UTC.
  - After the last license that names `required_second_factor` ends, the requirement covers only
    the people whose accounts existed then, and does not start if its day had not come
    (`Ehos.Accounts.SecondFactorCover`). A later day set then moves the day of the people it
    covers, and releases none. The reading says how many people it does not cover.
  - Each change is a decision in the audit record, `installation.second_factor_requirement`, with
    the day set and the day before. After a day is set or moved, each enabled person the
    requirement covers who has no second factor gets mail, off the caller's process.

  It stands apart from `Ehos.Accounts`, whose sessions read the day, since the license check
  depends on `Ehos.Accounts`.
  """

  use Boundary,
    deps: [Ehos.Accounts, Ehos.Audit, Ehos.Authority, Ehos.Clock, Ehos.Licensing]

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Licensing
  alias Ehos.Licensing.Features

  @manage "ehos.second_factor_requirement.manage"
  @topic "second_factor_requirement"
  @action "installation.second_factor_requirement"

  @typedoc """
  The requirement as the console and EHOS's API show it: the day it starts, or nil while it is
  off; whether it is in force now for the people it covers; how many enabled people it covers who
  have no second factor; the UTC day the last Enterprise license that named
  `required_second_factor` ended, while the requirement covers only the people whose accounts
  existed then, or nil while it covers everyone; whether the day had come by then, as the
  requirement otherwise does not start; and how many enabled people it does not cover.
  """
  @type reading :: %{
          starts_on: Date.t() | nil,
          in_force: boolean(),
          without_second_factor: non_neg_integer(),
          lapsed_on: Date.t() | nil,
          started: boolean(),
          not_covered: non_neg_integer()
        }

  @typedoc "Why a change was refused."
  @type refusal ::
          :missing_capability
          | :no_second_factor
          | :date_passed
          | {:enterprise_required, Licensing.enterprise_required()}

  @doc "The capability that each change needs."
  @spec capability() :: String.t()
  def capability, do: @manage

  @doc "Whether `scope` may change the requirement, for a page's controls."
  @spec manages?(Scope.t() | nil) :: boolean()
  def manages?(%Scope{person: %Accounts.Person{} = person}),
    do: Authority.allowed?(person, @manage, :platform)

  def manages?(_scope), do: false

  @doc """
  The requirement now. Anyone may read it: each person gets its mail and its reminder. The counts
  of people are read for whoever may change it, and 0 for anyone else.
  """
  @spec show(Scope.t() | nil) :: reading()
  def show(scope) do
    day = Accounts.second_factor_requirement_day()
    lapse = Accounts.second_factor_lapse()

    counts =
      if manages?(scope),
        do: {Accounts.count_people_without_second_factor(), Accounts.count_people_not_covered()},
        else: {0, 0}

    reading(day, lapse, counts)
  end

  @doc """
  Requires a second factor of every person from `day`, a `Date` or an ISO 8601 date, for the
  administrator `scope` names. It refuses `:missing_capability` without
  `ehos.second_factor_requirement.manage`, `:no_second_factor` when that administrator has none,
  `:date_passed` for a day before today or one that is not a date, and `enterprise_required`
  when it turns the requirement on or brings its day forward without an Enterprise license that
  names `required_second_factor`.
  """
  @spec require_from(Scope.t(), Date.t() | String.t()) :: {:ok, reading()} | {:error, refusal()}
  def require_from(%Scope{person: person} = scope, day) do
    decided =
      Audit.decide(
        scope,
        @action,
        [capability: @manage, scope: :platform],
        fn -> required_from(person, day) end,
        bounded: true
      )

    with {:ok, {starts_on, was}} <- decided do
      _ = changed()
      if starts_on != was, do: :ok = Accounts.mail_second_factor_required()
      {:ok, show(scope)}
    end
  end

  @doc """
  Turns the requirement off, for the administrator `scope` names. It needs no license, and
  refuses `:missing_capability` without `ehos.second_factor_requirement.manage`.
  """
  @spec turn_off(Scope.t()) :: {:ok, reading()} | {:error, :missing_capability}
  def turn_off(%Scope{person: person} = scope) do
    decided =
      Audit.decide(
        scope,
        @action,
        [capability: @manage, scope: :platform],
        fn ->
          with :ok <- may(person) do
            was = Accounts.lock_second_factor_requirement()
            :ok = Accounts.put_second_factor_requirement!(nil, person)
            {:ok, nil, details: details(nil, was)}
          end
        end,
        bounded: true
      )

    with {:ok, nil} <- decided do
      _ = changed()
      {:ok, show(scope)}
    end
  end

  @doc """
  Subscribes the caller to each change of the requirement made on this node, once it is
  committed: it receives `{Ehos.RequiredSecondFactor, :changed}`. An open page of the console
  reads its session's end again then, so a day set while it is open closes it at that day. EHOS's
  nodes form no cluster (D-26), so a page on another replica learns of the change when it next
  reads its end, within 5 minutes for a session with one factor (`EhosWeb.PersonAuth`).
  """
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(Ehos.PubSub, @topic)

  defp changed, do: Phoenix.PubSub.broadcast(Ehos.PubSub, @topic, {__MODULE__, :changed})

  # The administrator's own factor is read under the requirement's lock, which a removal of a last
  # factor takes too: a removal that commits first is seen, one that comes after finds the day.
  defp required_from(person, day) do
    with :ok <- may(person),
         {:ok, day} <- day(day) do
      put(person, day, Accounts.lock_second_factor_requirement())
    end
  end

  # Under the lock, `was` is the day in force; the license is checked against it.
  defp put(person, day, was) do
    with :ok <- own_factor(person),
         :ok <- licensed(day, was) do
      :ok = Accounts.put_second_factor_requirement!(day, person)
      {:ok, {day, was}, details: details(day, was)}
    end
  end

  defp may(person) do
    if Authority.allowed?(person, @manage, :platform),
      do: :ok,
      else: {:error, :missing_capability}
  end

  # D-257: an administrator who requires a factor of everyone has one first, so the requirement
  # never shuts out the person who set it.
  defp own_factor(person) do
    if Accounts.second_factor?(person), do: :ok, else: {:error, :no_second_factor}
  end

  defp day(%Date{} = day) do
    if Date.compare(day, today()) == :lt, do: {:error, :date_passed}, else: {:ok, day}
  end

  defp day(day) when is_binary(day) do
    case Date.from_iso8601(day) do
      {:ok, day} -> day(day)
      {:error, _invalid} -> {:error, :date_passed}
    end
  end

  defp day(_other), do: {:error, :date_passed}

  # D-257: turning it on, or an earlier day, widens what it asks for; a later or the same day does
  # not, and asks nothing of the license.
  defp licensed(day, was) do
    if is_nil(was) or Date.compare(day, was) == :lt,
      do: Licensing.require(Features.required_second_factor()),
      else: :ok
  end

  defp details(day, was),
    do: %{"starts_on" => day && Date.to_iso8601(day), "was" => was && Date.to_iso8601(was)}

  defp reading(day, lapse, {without, not_covered}),
    do: %{
      starts_on: day,
      in_force: in_force?(day, lapse),
      without_second_factor: without,
      lapsed_on: lapse && DateTime.to_date(lapse.lapsed_at),
      started: is_nil(lapse) or lapse.started,
      not_covered: not_covered
    }

  defp in_force?(nil, _lapse), do: false
  defp in_force?(_day, %{started: false}), do: false
  defp in_force?(day, _lapse), do: Date.compare(today(), day) != :lt

  defp today, do: DateTime.to_date(Ehos.Clock.current().utc_now())
end
