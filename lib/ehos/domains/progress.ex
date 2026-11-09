defmodule Ehos.Domains.Progress do
  @moduledoc """
  What moves a mapping on (D-155), decided from the mapping and what the operator last
  reported of its domain, with no call to DNS, the cluster or the database. `Ehos.Domains` applies
  what it decides.

  - `next/4`: what the cluster's report moves a mapping on to, once the certificate is ready or
    failed, a switched spec rolled out, or a removal's step done;
  - `checked/4`: what a DNS check changes;
  - `accepted/1`: where a sign-in of the mapping's application may return.

  A report is matched to a mapping by its entry and its domain both, so a domain mapped again to
  another entry is never taken for the old one.
  """

  alias Ehos.Domains.Mapping

  @hour 60 * 60
  @first_wait_seconds 60

  # D-155: two checks in a row that disagree, or six that do not agree, make a switched mapping
  # Lost; two that agree make it Active again.
  @disagreements_to_lose 2
  @misses_to_lose 6
  @agreements_to_recover 2

  @max_failure_length 500

  @typedoc """
  What `Ehos.Deployments.served_domains/2` gives: the domains wanted, what `status.domains` said
  of them, and the domains of the last spec whose rollout completed.
  """
  @type served :: %{domains: [map()], reported: [map()], available: [map()]}

  @typedoc "No change, the mapping's row deleted, or the fields to set on it."
  @type change :: :none | :delete | {:update, keyword()}

  @typedoc """
  Where a sign-in may return: to the canonical address alone, to the mapped domain alone, or to
  both while the workload moves between them.
  """
  @type accepted :: :canonical | :mapped | :both

  @typedoc """
  The mapping's entry in the deployment in force: the one `PHX_HOST` names, another public one, or
  one no longer served publicly, whose domain the deployments no longer write.
  """
  @type entry :: :host | :other | :gone

  @doc """
  What `served` moves `mapping` on to at `now`, `entry` saying what its entry is in the deployment
  in force:

  - *Issuing*: *Failed* once cert-manager reports a failed issuance; once the certificate is ready
    and unexpired, *Switching* for the entry `PHX_HOST` names, whose DNS is checked again at
    once, and *Active* for any other;
  - *Switching*, switched: *Active* once the last available spec carries the mark;
  - a removal's *canonical* step: *rollback*, the mark cleared, once the canonical address serves;
  - a removal's *rollback* step: the row deleted once the last available spec carries the mark
    cleared;
  - a removal of a mapping whose entry is no longer served publicly: the row deleted, since the
    domain is in no spec, and the workload no longer at it.
  """
  @spec next(Mapping.t(), served(), entry(), DateTime.t()) :: change()
  def next(%Mapping{removal: removal}, _served, :gone, _now) when not is_nil(removal),
    do: :delete

  def next(%Mapping{removal: :canonical} = mapping, served, _entry, _now) do
    if report(served, mapping)["canonical"] == "Served",
      do: {:update, removal: :rollback, switched: false},
      else: :none
  end

  def next(%Mapping{removal: :rollback} = mapping, served, _entry, _now) do
    if Enum.any?(
         available(served, mapping),
         &(&1["removing"] == true and &1["switched"] != true)
       ),
       do: :delete,
       else: :none
  end

  def next(%Mapping{state: :issuing} = mapping, served, entry, now) do
    report = report(served, mapping)

    cond do
      failed?(report) ->
        {:update, state: :failed, failure: failure(report)}

      certified?(report, now) and entry == :host ->
        {:update, state: :switching, next_check_at: now}

      certified?(report, now) and entry == :other ->
        {:update, state: :active}

      true ->
        :none
    end
  end

  def next(%Mapping{state: :switching, switched: true} = mapping, served, _entry, _now) do
    if marked?(served, mapping), do: {:update, state: :active}, else: :none
  end

  def next(%Mapping{}, _served, _entry, _now), do: :none

  @doc """
  What a DNS check whose outcome is `outcome` changes on `mapping` at `now`, with `served` for the
  certificate of a lost one:

  - *Waiting for DNS*: *Issuing* when it agrees; otherwise the next check waits twice as long as
    the last, at most an hour;
  - *Switching*, not yet switched: switched when it agrees, back to *Waiting for DNS* when it
    disagrees, and asked again later when DNS does not answer;
  - switched at *Switching*, *Active* or *Lost*, a removal's steps included: checked every hour.
    Two checks in a row that disagree, or six that do not agree, make it *Lost*, an unknown one
    not breaking a row of disagreements; two that agree, with the certificate ready and unexpired,
    make a lost one *Active* again, or *Switching* while the mark it carries has not rolled out.
    A lost one being removed stays *Lost*, so its removal never accepts the domain again.
  """
  @spec checked(Mapping.t(), :agrees | :disagrees | :unknown, served(), DateTime.t()) ::
          keyword()
  def checked(%Mapping{state: :waiting_for_dns} = mapping, outcome, _served, now) do
    case outcome do
      :agrees -> [state: :issuing, disagreed: 0, next_check_at: DateTime.add(now, @hour)]
      _other -> [disagreed: mapping.disagreed + 1, next_check_at: waited(now, mapping.disagreed)]
    end
  end

  def checked(
        %Mapping{state: :switching, switched: false, removal: nil} = mapping,
        outcome,
        _served,
        now
      ) do
    case outcome do
      :agrees ->
        [switched: true, agreed: 1, disagreed: 0, not_agreed: 0, next_check_at: in_an_hour(now)]

      :disagrees ->
        [state: :waiting_for_dns, disagreed: 1, next_check_at: waited(now, 0)]

      :unknown ->
        [not_agreed: mapping.not_agreed + 1, next_check_at: waited(now, mapping.not_agreed)]
    end
  end

  def checked(%Mapping{state: state} = mapping, outcome, served, now)
      when state in [:switching, :active, :lost] do
    counters = counted(mapping, outcome)
    state = served_state(mapping, Map.new(counters), served, now)
    counters ++ [state: state, next_check_at: in_an_hour(now)]
  end

  defp counted(mapping, :agrees),
    do: [agreed: mapping.agreed + 1, disagreed: 0, not_agreed: 0]

  defp counted(mapping, :disagrees),
    do: [agreed: 0, disagreed: mapping.disagreed + 1, not_agreed: mapping.not_agreed + 1]

  defp counted(mapping, :unknown),
    do: [agreed: 0, disagreed: mapping.disagreed, not_agreed: mapping.not_agreed + 1]

  # A lost mapping recovers to Active once the mark it carries has rolled out, and to Switching
  # while it has not, so that sign-in returns to both until the workload is at the domain.
  defp served_state(%Mapping{state: :lost} = mapping, counters, served, now) do
    cond do
      # D-155: a removal never starts to accept the domain again.
      not is_nil(mapping.removal) -> :lost
      counters.agreed < @agreements_to_recover -> :lost
      not certified?(report(served, mapping), now) -> :lost
      mapping.switched and not marked?(served, mapping) -> :switching
      true -> :active
    end
  end

  defp served_state(%Mapping{state: state}, counters, _served, _now) do
    if counters.disagreed >= @disagreements_to_lose or counters.not_agreed >= @misses_to_lose,
      do: :lost,
      else: state
  end

  @doc """
  Where a sign-in of the application `mapping` is mapped to may return, for the entry `PHX_HOST`
  names (D-155): the domain alone once the mapping is *Active*; both while it is switched at
  *Switching*, and while a removal rolls back one that was *Switching* or *Active*; the canonical
  address otherwise, a lost mapping's and one never switched included. `nil`, no mapping, is the
  canonical address.
  """
  @spec accepted(Mapping.t() | nil) :: accepted()
  def accepted(%Mapping{removal: removal, state: state})
      when not is_nil(removal) and state in [:switching, :active],
      do: :both

  def accepted(%Mapping{removal: nil, switched: true, state: :active}), do: :mapped
  def accepted(%Mapping{removal: nil, switched: true, state: :switching}), do: :both
  def accepted(_mapping), do: :canonical

  @doc """
  When the next check of one waiting for DNS is due, `disagreed` checks in a row not having agreed:
  2 minutes after the first, twice as long after each, at most an hour.
  """
  @spec waited(DateTime.t(), non_neg_integer()) :: DateTime.t()
  def waited(now, disagreed) do
    seconds = min(@first_wait_seconds * Integer.pow(2, min(disagreed + 1, 12)), @hour)
    DateTime.add(now, seconds)
  end

  defp in_an_hour(now), do: DateTime.add(now, @hour)

  defp report(served, mapping) do
    Enum.find(
      served.reported,
      %{},
      &(&1["entry"] == mapping.entry and &1["name"] == mapping.name)
    )
  end

  defp marked?(served, mapping),
    do:
      Enum.any?(available(served, mapping), &(&1["switched"] == true and &1["removing"] != true))

  defp available(served, mapping),
    do:
      Enum.filter(
        served.available,
        &(&1["entry"] == mapping.entry and &1["name"] == mapping.name)
      )

  # cert-manager's Ready, with its expiry when it gives one.
  defp certified?(report, now) do
    certificate = report["certificate"] || %{}
    certificate["ready"] == "True" and unexpired?(certificate["notAfter"], now)
  end

  defp unexpired?(nil, _now), do: true

  defp unexpired?(not_after, now) do
    case DateTime.from_iso8601(not_after) do
      {:ok, at, _offset} -> DateTime.after?(at, now)
      {:error, _reason} -> false
    end
  end

  # cert-manager counts the issuances that failed; a certificate not ready that has failed once is
  # not retried by EHOS (D-155), which withdraws it so that cert-manager's backoff spends no more
  # of Let's Encrypt's limits.
  defp failed?(report) do
    certificate = report["certificate"] || %{}

    certificate["ready"] == "False" and
      (is_integer(certificate["failedIssuanceAttempts"]) and
         certificate["failedIssuanceAttempts"] >= 1)
  end

  defp failure(report) do
    certificate = report["certificate"] || %{}

    [certificate["reason"], certificate["message"]]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(": ")
    |> String.slice(0, @max_failure_length)
    |> nil_if_empty()
  end

  # The CRD requires only `ready`: a failure with no reason or message has none to show.
  defp nil_if_empty(""), do: nil
  defp nil_if_empty(failure), do: failure
end
