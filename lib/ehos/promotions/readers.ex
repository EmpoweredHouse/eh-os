defmodule Ehos.Promotions.Readers do
  @moduledoc """
  Says a promotion's check against the applications that read its application in production to
  a person (D-132).

  `Ehos.Promotions.ReaderCheck.check/3` decides what the promotion breaks and what it cannot tell.
  This module says it to a person: each application they may open there
  (`Ehos.Deployments.visible_applications/3`) or whose promotions there they may
  approve, by its name; the others once for a name, as "an application you may not open there",
  with no count. The audit record keeps the same, by application id: the person who acted reads it
  in their own activity. A list holds at most `max_said/0` sentences, then says there are
  more.
  """

  alias Ehos.Accounts.Scope
  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Environments.Environment
  alias Ehos.Promotions.ReaderCheck

  @hidden "an application you may not open"
  @approve "ehos.release.approve"
  # What begins every reason it refuses with, as `refusal?/1` tells them apart.
  @broken "publishes: "

  # As many as a refused graph document's reasons.
  @max_said Ehos.Landscape.Document.max_reasons()

  @doc "A list of what is said holds at most this many sentences, the last saying there are more."
  @spec max_said() :: pos_integer()
  def max_said, do: @max_said

  @doc """
  Why the promotion is refused for the readers it breaks, one sentence for each name, for `scope`
  in `environment`; `[]` when it breaks none.
  """
  @spec refusals(term(), Environment.t(), ReaderCheck.outcome()) :: [String.t()]
  def refusals(scope, environment, outcome),
    do: refused(outcome, visible(scope, environment, ids(outcome)))

  @doc """
  `refusals/3` and `said/3` together, for `scope` in `environment`, with what it may see read once.
  """
  @spec told(term(), Environment.t(), ReaderCheck.outcome()) :: %{
          refusals: [String.t()],
          said: [String.t()]
        }
  def told(scope, environment, outcome) do
    seen = visible(scope, environment, ids(outcome))
    %{refusals: refused(outcome, seen), said: said_of(outcome, seen)}
  end

  @doc """
  Whether `scope` holds `ehos.release.approve` in `environment` for each of `application_ids`,
  read once.
  """
  @spec approves_each?(term(), Environment.t(), [Ecto.UUID.t()]) :: boolean()
  def approves_each?(_scope, _environment, []), do: true

  def approves_each?(scope, environment, application_ids) do
    held = approving(scope)
    Enum.all?(application_ids, &approves?(held, environment, &1))
  end

  defp approving(%Scope{person: person}) when person != nil,
    do: Authority.scopes(person, @approve)

  defp approving(_scope), do: []

  defp approves?(held, environment, id),
    do: Enum.any?(held, &Authority.contains?(&1, {:application, id, environment.id}))

  defp ids(outcome) do
    Enum.map(outcome.broken ++ outcome.cannot_tell ++ outcome.reader_first, & &1.reader.id) ++
      Enum.map(outcome.unpublished, &elem(&1, 1).id) ++ Enum.map(outcome.unchecked, & &1.id)
  end

  defp refused(%{broken: broken}, seen) do
    broken
    |> by_name(seen)
    |> Enum.map(fn {name, readers} ->
      "#{@broken}#{name} is read by #{readers} there, and the candidate does not publish it"
    end)
    |> capped(@broken)
  end

  @doc "Whether `refusal` is one of `refusals/3`'s: a reader the promotion breaks."
  @spec refusal?(String.t()) :: boolean()
  def refusal?(refusal), do: String.starts_with?(refusal, @broken)

  @doc """
  What the check says without refusing, for `scope` in `environment`: what it cannot tell, the
  readers that went first, what the candidate subscribes to that is not published there, and the
  applications it could not check.
  """
  @spec said(term(), Environment.t(), ReaderCheck.outcome()) :: [String.t()]
  def said(scope, environment, outcome),
    do: said_of(outcome, visible(scope, environment, ids(outcome)))

  defp said_of(outcome, seen) do
    cannot_tell =
      for {name, readers} <- by_name(outcome.cannot_tell, seen) do
        "publishes: #{name} is read by #{readers} there; what the application publishes there " <>
          "now cannot be told, and the candidate does not publish it"
      end

    reader_first =
      for {name, readers} <- by_name(outcome.reader_first, seen) do
        "publishes: #{name} is read by #{readers} there and is not published there now; " <>
          "this promotion changes nothing of it"
      end

    # D-132: said only of a publisher the person may open, so it tells nothing of another.
    unpublished =
      for {name, publisher} <- outcome.unpublished, MapSet.member?(seen, publisher.id) do
        "subscribes: the candidate subscribes to #{name}, which #{publisher.name} does not " <>
          "publish there now"
      end

    {open, hidden} = Enum.split_with(outcome.unchecked, &MapSet.member?(seen, &1.id))

    unchecked =
      for(
        a <- open,
        do: "not checked: #{a.name}, whose deployments there declare nothing EHOS read"
      ) ++
        if hidden == [], do: [], else: ["not checked: #{@hidden} there"]

    capped(cannot_tell ++ reader_first ++ unpublished ++ unchecked)
  end

  @doc """
  What the audit record keeps of the check for `scope`, who acted: each name with the ids of its
  readers `scope` may see, and `"hidden": true` once where there are others; the ids of the
  applications not checked it may see, and `"unchecked_hidden"` whether there are others. Each
  holds at most `max_said/0` names or ids, the first in order, and `"more"` says whether one was
  cut. Never a name of another application, nor a count of those it may not see.
  """
  @spec recorded(term(), Environment.t(), ReaderCheck.outcome()) :: map()
  def recorded(scope, environment, outcome) do
    seen = visible(scope, environment, ids(outcome))
    {open, hidden} = Enum.split_with(outcome.unchecked, &MapSet.member?(seen, &1.id))

    lists = [
      outcome.broken,
      outcome.cannot_tell,
      outcome.reader_first,
      outcome.unchecked
    ]

    %{
      "broken" => ids_by_name(outcome.broken, seen),
      "cannot_tell" => ids_by_name(outcome.cannot_tell, seen),
      "reader_first" => ids_by_name(outcome.reader_first, seen),
      "unchecked" => open |> Enum.map(& &1.id) |> Enum.sort() |> Enum.take(@max_said),
      "unchecked_hidden" => hidden != [],
      "more" => Enum.any?(lists, &(length(names_or_ids(&1)) > @max_said))
    }
  end

  @doc "The ids of the applications whose subscriptions the promotion breaks, each once."
  @spec broken_readers(ReaderCheck.outcome()) :: [Ecto.UUID.t()]
  def broken_readers(%{broken: broken}),
    do: broken |> Enum.map(& &1.reader.id) |> Enum.uniq() |> Enum.sort()

  @doc """
  The ids among `ids` that `scope` may see named in `environment`: those of applications it may
  open there or whose promotions there it may approve (D-132).
  """
  @spec seen(term(), Environment.t(), [Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def seen(scope, environment, ids), do: visible(scope, environment, ids)

  @doc "What a person who may not see an application is told in its place (D-132)."
  @spec hidden() :: String.t()
  def hidden, do: @hidden

  defp visible(_scope, _environment, []), do: MapSet.new()

  # D-132: an application is named to whom may open it there, or approve its promotions there.
  defp visible(scope, environment, ids) do
    ids = Enum.uniq(ids)
    held = approving(scope)
    approves = Enum.filter(ids, &approves?(held, environment, &1))
    MapSet.new(Deployments.visible_applications(scope, environment, ids) ++ approves)
  end

  # Each name with the readers named as the person may see them: those they may open by name, and
  # the rest once, without a count.
  defp by_name(found, seen) do
    found
    |> Enum.group_by(& &1.name, & &1.reader)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {name, readers} ->
      {open, hidden} = Enum.split_with(readers, &MapSet.member?(seen, &1.id))
      named = open |> Enum.map(& &1.name) |> Enum.sort()
      {name, listed(if hidden == [], do: named, else: named ++ [@hidden])}
    end)
  end

  defp listed([one]), do: one
  defp listed(many), do: Enum.join(Enum.drop(many, -1), ", ") <> " and " <> List.last(many)

  # At most `@max_said` names, the first in order, and `"more"` once when there are more.
  defp ids_by_name(found, seen) do
    by_name = Enum.group_by(found, & &1.name, & &1.reader.id)
    names = by_name |> Map.keys() |> Enum.sort()

    by_name
    |> Map.take(Enum.take(names, @max_said))
    |> Map.new(fn {name, ids} ->
      {open, hidden} = ids |> Enum.uniq() |> Enum.split_with(&MapSet.member?(seen, &1))
      {name, %{"applications" => Enum.sort(open), "hidden" => hidden != []}}
    end)
  end

  # What a list of the record counts: its names, or its applications.
  defp names_or_ids([%{name: _} | _] = found), do: found |> Enum.map(& &1.name) |> Enum.uniq()
  defp names_or_ids(applications), do: applications

  # The last line keeps the list's own beginning, so `refusal?/1` tells it as the others.
  defp capped(said, prefix \\ "")

  defp capped(said, _prefix) when length(said) <= @max_said, do: said

  defp capped(said, prefix),
    do: Enum.take(said, @max_said - 1) ++ ["#{prefix}and more, not listed"]
end
