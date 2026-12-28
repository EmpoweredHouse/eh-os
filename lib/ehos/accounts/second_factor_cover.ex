defmodule Ehos.Accounts.SecondFactorCover do
  @moduledoc """
  Whom the requirement of a second factor covers (D-257). While an Enterprise license names
  `required_second_factor`, it covers everyone. After the last such license ends, it covers only
  the people whose accounts existed at that end, and only if its day had come by then. A renewal
  covers everyone again, and gives each person it newly covers a day 7 days after it.

  The end is one row, which `Ehos.Licensing` writes in each write of licenses (`put!/2`). It is
  known ahead, so the answer depends on the clock alone, never on when a job ran. With no row, or
  no end, the requirement covers everyone: only a known end narrows it.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Ehos.Accounts.{SecondFactorRenewal, SecondFactorRequirement}
  alias Ehos.Repo

  @renewal_days 7

  @typedoc """
  What the cover is made of: when the cover of the feature ends, or nil when no end is known, and
  every renewal after an end, the earliest first.
  """
  @type cover :: %{covered_until: DateTime.t() | nil, renewals: [SecondFactorRenewal.t()]}

  @primary_key {:id, :boolean, autogenerate: false, default: true}
  schema "second_factor_cover" do
    field :covered_until, :utc_datetime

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
          select: {c.covered_until, r}
      )

    case rows do
      [] ->
        %{covered_until: nil, renewals: []}

      [{until, _first} | _rest] ->
        %{covered_until: until, renewals: for({_until, %{} = r} <- rows, do: r)}
    end
  end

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
      nil -> due_on(day, cover, joined)
      lapsed -> if covered_at?(day, joined, lapsed), do: due_on(day, cover, joined)
    end
  end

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
      lapsed -> %{lapsed_at: lapsed, started: started_by?(day, lapsed)}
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
    |> Enum.filter(&newly_covered?(&1, day, joined))
    |> Enum.map(&renewal_day/1)
    |> Enum.reduce(day, &Enum.max([&1, &2], Date))
  end

  @doc """
  Whether `renewal` newly covered a person whose account was made at `joined`, under the
  requirement that starts on `day`: their account existed at the renewal, and the requirement did
  not cover them at the end it closed.
  """
  @spec newly_covered?(SecondFactorRenewal.t(), Date.t(), DateTime.t()) :: boolean()
  def newly_covered?(%SecondFactorRenewal{} = renewal, %Date{} = day, joined),
    do:
      DateTime.compare(joined, renewal.renewed_at) != :gt and
        not covered_at?(day, joined, renewal.lapsed_at)

  @doc "The day from which a renewal asks a second factor of the people it newly covers."
  @spec renewal_day(SecondFactorRenewal.t()) :: Date.t()
  def renewal_day(%SecondFactorRenewal{renewed_at: at}),
    do: Date.add(DateTime.to_date(at), @renewal_days)

  defp covered_at?(day, joined, lapsed),
    do: started_by?(day, lapsed) and DateTime.compare(joined, lapsed) == :lt

  defp started_by?(day, lapsed),
    do: DateTime.compare(SecondFactorRequirement.starts_at(day), lapsed) != :gt

  @doc """
  Stores that the cover ends at `covered_until`, nil when no end is known, written at `now` in the
  transaction of a write of licenses. A cover that had ended and now holds again is a renewal: it is
  recorded, for its mail.
  """
  @spec put!(DateTime.t() | nil, DateTime.t()) :: :ok
  def put!(covered_until, %DateTime{} = now) do
    # Under a lock of its own: two writes at once read the end one after the other, so a renewal
    # is recorded once, and a row that does not exist yet has no lock to take.
    _locked = Repo.query!("SELECT pg_advisory_xact_lock(hashtext('second_factor_cover'))")
    was = Repo.one(from c in __MODULE__, select: c.covered_until)
    now = DateTime.truncate(now, :second)
    until = covered_until && DateTime.truncate(covered_until, :second)

    Repo.insert!(
      %__MODULE__{id: true, covered_until: until, inserted_at: now, updated_at: now},
      on_conflict: [set: [covered_until: until, updated_at: now]],
      conflict_target: :id
    )

    renewed(was, until, now)
  end

  defp renewed(%DateTime{} = was, until, now) do
    if ended?(was, now) and not ended?(until, now) do
      _renewal = Repo.insert!(%SecondFactorRenewal{lapsed_at: was, renewed_at: now})
      :ok
    else
      :ok
    end
  end

  defp renewed(nil = _was, _until, _now), do: :ok

  defp ended?(nil = _until, _now), do: false
  defp ended?(%DateTime{} = until, now), do: DateTime.compare(now, until) != :lt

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
