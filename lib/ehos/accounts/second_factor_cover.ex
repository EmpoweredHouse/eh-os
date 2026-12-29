defmodule Ehos.Accounts.SecondFactorCover do
  @moduledoc """
  Whom the requirement of a second factor covers (D-257). While an Enterprise license names
  `required_second_factor`, it covers everyone. After the last such license ends, it covers only
  the people whose accounts existed at that end, and only if its day had come by then. A renewal
  covers everyone again, and gives each person it newly covers a day 7 days after it.

  Whom it covers after an end follows the day as it stood at that end. A later day set after the
  end moves the day of the people it covers, and covers nobody else, nor fewer people: the first
  such change keeps the day it replaced, with the end it belongs to (`keep_day_at_end!/2`). A kept
  day counts only while its end is the one stored. An earlier day needs a license, so none comes
  while the cover has ended.

  The end is one row, which `Ehos.Licensing` writes in each write of licenses (`put!/2`). It is
  known ahead, so the answer depends on the clock alone, never on when a job ran. With no row, or
  no end, the requirement covers everyone: only a known end narrows it.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Ehos.Accounts.{Scope, SecondFactorRenewal, SecondFactorRequirement}
  alias Ehos.{Audit, Repo}

  @renewal_days 7

  @typedoc """
  What the cover is made of: when the cover of the feature ends, or nil when no end is known, and
  the requirement's day as it stood at the end, once a later day replaced it, and every renewal
  after an end, the earliest first.
  """
  @type cover :: %{
          covered_until: DateTime.t() | nil,
          day_at_end: Date.t() | nil,
          renewals: [SecondFactorRenewal.t()]
        }

  @primary_key {:id, :boolean, autogenerate: false, default: true}
  schema "second_factor_cover" do
    field :covered_until, :utc_datetime
    field :day_at_end, :date
    field :day_kept_for, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc "The cover as it is stored now."
  @spec read() :: cover()
  def read do
    # One query, as a session's requests read it: a renewal is recorded only with the row.
    rows =
      Repo.all(
        from c in __MODULE__,
          left_join: r in SecondFactorRenewal,
          on: true,
          order_by: [r.renewed_at, r.id],
          select: {%{until: c.covered_until, day: c.day_at_end, kept_for: c.day_kept_for}, r}
      )

    case rows do
      [] ->
        %{covered_until: nil, day_at_end: nil, renewals: []}

      [{stored, _first} | _rest] ->
        %{
          covered_until: stored.until,
          day_at_end: kept_day(stored),
          renewals: for({_stored, %{} = r} <- rows, do: r)
        }
    end
  end

  # The day kept for the end stored; one kept for another end no longer counts.
  defp kept_day(%{until: until, day: day, kept_for: until}) when not is_nil(until), do: day
  defp kept_day(_stored), do: nil

  @doc "How many days after a renewal the people it newly covers need a second factor."
  @spec renewal_days() :: pos_integer()
  def renewal_days, do: @renewal_days

  @doc "When the cover ended, once it has at `now`; nil while it holds."
  @spec lapsed_at(cover(), DateTime.t()) :: DateTime.t() | nil
  def lapsed_at(%{covered_until: %DateTime{} = until}, now) do
    if DateTime.compare(now, until) == :lt, do: nil, else: until
  end

  def lapsed_at(_cover, _now), do: nil

  @doc """
  The day from which the requirement that starts on `day` asks a second factor of a person whose
  account was made at `joined`, at `now`: `day`, or the day of a renewal that newly covered them,
  if that is later. Nil while the requirement is off, and when it does not cover them.
  """
  @spec required_from(Date.t() | nil, cover(), DateTime.t(), DateTime.t()) :: Date.t() | nil
  def required_from(nil, _cover, _joined, _now), do: nil

  def required_from(%Date{} = day, cover, joined, now) do
    case lapsed_at(cover, now) do
      nil ->
        due_on(day, cover, joined)

      lapsed ->
        if covered_at?(day_at_end(day, cover), joined, lapsed), do: due_on(day, cover, joined)
    end
  end

  # The day as it stood at the end: the one a later day replaced since, or `day`.
  defp day_at_end(_day, %{day_at_end: %Date{} = kept}), do: kept
  defp day_at_end(day, _cover), do: day

  @doc """
  Whether the requirement that starts on `day` covers everyone at `now`: nil while it does, and
  else when the cover ended, with whether the day had come by then. A person is covered after an
  end only if the day had come and their account was made before it: at the second of the end, the
  license no longer turns the feature on.
  """
  @spec lapse(Date.t(), cover(), DateTime.t()) ::
          nil | %{lapsed_at: DateTime.t(), started: boolean()}
  def lapse(%Date{} = day, cover, now) do
    case lapsed_at(cover, now) do
      nil -> nil
      lapsed -> %{lapsed_at: lapsed, started: started_by?(day_at_end(day, cover), lapsed)}
    end
  end

  @doc """
  `query` of people narrowed to those the requirement that starts on `day` covers at `now`, or,
  with `false` for `covered?`, to those it does not.
  """
  @spec where_covered(Ecto.Queryable.t(), Date.t(), cover(), DateTime.t(), boolean()) ::
          Ecto.Query.t()
  def where_covered(query, %Date{} = day, cover, now, covered? \\ true) do
    lapse = lapse(day, cover, now)
    narrowed(from(p in query), lapse, covered?)
  end

  defp narrowed(query, nil, true), do: query
  defp narrowed(query, nil, false), do: where(query, [_p], false)

  defp narrowed(query, %{lapsed_at: at, started: true}, true),
    do: where(query, [p], p.inserted_at < ^at)

  defp narrowed(query, %{lapsed_at: at, started: true}, false),
    do: where(query, [p], p.inserted_at >= ^at)

  defp narrowed(query, %{started: false}, true), do: where(query, [_p], false)
  defp narrowed(query, %{started: false}, false), do: query

  defp due_on(day, cover, joined) do
    cover.renewals
    |> Enum.filter(&newly_covered?(&1, joined))
    |> Enum.map(&renewal_day/1)
    |> Enum.reduce(day, &Enum.max([&1, &2], Date))
  end

  @doc """
  Whether `renewal` newly covered a person whose account was made at `joined`: their account
  existed at the renewal, and the requirement, with its day as it stood then, did not cover them
  at the end it closed.
  """
  @spec newly_covered?(SecondFactorRenewal.t(), DateTime.t()) :: boolean()
  def newly_covered?(%SecondFactorRenewal{} = renewal, joined),
    do:
      DateTime.compare(joined, renewal.renewed_at) != :gt and
        not covered_at?(renewal.day_at_end, joined, renewal.lapsed_at)

  @doc "The day from which a renewal asks a second factor of the people it newly covers."
  @spec renewal_day(SecondFactorRenewal.t()) :: Date.t()
  def renewal_day(%SecondFactorRenewal{renewed_at: at}),
    do: Date.add(DateTime.to_date(at), @renewal_days)

  defp covered_at?(nil = _day, _joined, _lapsed), do: false

  defp covered_at?(day, joined, lapsed),
    do: started_by?(day, lapsed) and DateTime.compare(joined, lapsed) == :lt

  defp started_by?(day, lapsed),
    do: DateTime.compare(SecondFactorRequirement.starts_at(day), lapsed) != :gt

  @doc """
  Stores that the cover ends at `covered_until`, nil when no end is known, written at `now` in the
  transaction of a write of licenses. A cover that had ended and now holds again is a renewal: it is
  recorded, for its mail, with the requirement's day as it stood at the end, beside an allowed
  decision of the governance plane: the renewal changes whom the requirement covers (D-266). A day
  kept for the end before no longer counts once the end moves.
  """
  @spec put!(DateTime.t() | nil, DateTime.t()) :: :ok
  def put!(covered_until, %DateTime{} = now) do
    # Under a lock of its own: two writes at once read the end one after the other, so a renewal
    # is recorded once, and a row that does not exist yet has no lock to take.
    _locked = Repo.query!("SELECT pg_advisory_xact_lock(hashtext('second_factor_cover'))")
    # The row's lock too: a later day that keeps the day at the end holds it until it commits, so
    # a renewal meanwhile reads the kept day, and not the later day after it.
    stored =
      Repo.one(
        from c in __MODULE__,
          lock: "FOR UPDATE",
          select: %{until: c.covered_until, day: c.day_at_end, kept_for: c.day_kept_for}
      )

    now = DateTime.truncate(now, :second)
    until = covered_until && DateTime.truncate(covered_until, :second)

    Repo.insert!(
      %__MODULE__{id: true, covered_until: until, inserted_at: now, updated_at: now},
      on_conflict: [set: [covered_until: until, updated_at: now]],
      conflict_target: :id
    )

    renewed(stored, until, now)
  end

  defp renewed(%{until: %DateTime{} = was} = stored, until, now) do
    if ended?(was, now) and not ended?(until, now) do
      day = kept_day(stored) || SecondFactorRequirement.starts_on()
      :ok = record_renewal(was, day, now)
    end

    :ok
  end

  defp renewed(_stored, _until, _now), do: :ok

  defp record_renewal(was, day, now) do
    renewal = Repo.insert!(%SecondFactorRenewal{lapsed_at: was, day_at_end: day, renewed_at: now})

    _event =
      Audit.allowed!(Scope.governance(), "installation.second_factor_renewal",
        details: %{
          "renewal_id" => renewal.id,
          "lapsed_at" => DateTime.to_iso8601(was),
          "renewed_at" => DateTime.to_iso8601(now),
          "day_at_end" => day && Date.to_iso8601(day)
        }
      )

    :ok
  end

  defp ended?(nil = _until, _now), do: false
  defp ended?(%DateTime{} = until, now), do: DateTime.compare(now, until) != :lt

  @doc """
  Keeps `was`, the requirement's day before a later day replaces it at `now`, as the day at the end
  of the cover, with that end, if the cover has ended and no day is kept for that end yet. Called
  under the requirement's lock, in the transaction of the change, whose decision explains it.
  """
  @spec keep_day_at_end!(Date.t() | nil, DateTime.t()) :: :ok
  def keep_day_at_end!(nil = _was, _now), do: :ok

  def keep_day_at_end!(%Date{} = was, %DateTime{} = now) do
    # One statement: a write of licenses that moves the end meanwhile either comes first, and the
    # end no longer has passed or has no day kept yet, or comes after, and the day kept no longer
    # belongs to the end stored.
    {_count, _rows} =
      Repo.update_all(
        from(c in __MODULE__,
          where: c.covered_until <= ^truncated(now),
          where: is_nil(c.day_kept_for) or c.day_kept_for != c.covered_until,
          update: [
            set: [day_at_end: ^was, day_kept_for: c.covered_until, updated_at: ^truncated(now)]
          ]
        ),
        []
      )

    :ok
  end

  defp truncated(now), do: DateTime.truncate(now, :second)

  @doc "The end of the cover as stored, `{:ok, covered_until}`, or `:none` when no row is stored."
  @spec stored(keyword()) :: {:ok, DateTime.t() | nil} | :none
  def stored(opts \\ []) do
    case Repo.all(from(c in __MODULE__, select: c.covered_until), opts) do
      [until] -> {:ok, until}
      [] -> :none
    end
  end

  @doc """
  The renewals whose people nobody mailed yet, each now marked mailed: of two nodes that ask at
  once, one gets each renewal.
  """
  @spec claim_unmailed() :: [SecondFactorRenewal.t()]
  def claim_unmailed do
    # One statement: a renewal that two nodes claim at once goes to one of them.
    {_count, claimed} =
      Repo.update_all(
        from(r in SecondFactorRenewal, where: is_nil(r.mailed_at), select: r),
        set: [mailed_at: DateTime.truncate(Ehos.Clock.current().utc_now(), :second)]
      )

    claimed
  end

  @doc "Whether a renewal waits for its mail."
  @spec unmailed?() :: boolean()
  def unmailed?, do: Repo.exists?(from r in SecondFactorRenewal, where: is_nil(r.mailed_at))
end
