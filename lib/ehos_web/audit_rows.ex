defmodule EhosWeb.AuditRows do
  @moduledoc """
  Rows of the audit record as EHOS's API gives them (Stage 7, step 10, #343), on the record and on
  a person's own activity: what the console's `EhosWeb.AuditComponents` shows, and the page each
  read starts at.

  A page's start is an opaque cursor, the last row's time and id as JSON in unpadded base64url, as
  `/api/v1/people` gives its own, read back only when both are what they must be.
  """

  alias Ehos.Audit

  @default_limit 100
  @max_limit 500

  @doc """
  The page `params` ask for, `limit` and `after`, as `Ehos.Principals.list_audit_events/2` and
  `list_own_events/2` take them, or the reason a parameter is refused, as the fragment of a
  sentence.
  """
  @spec page(map()) ::
          {:ok, pos_integer(), {DateTime.t(), Ecto.UUID.t()} | nil} | {:error, String.t()}
  def page(params) do
    with {:ok, limit} <- limit(params["limit"]),
         {:ok, before} <- before(params["after"]),
         do: {:ok, limit, before}
  end

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(given) when is_binary(given) do
    case Integer.parse(given) do
      {limit, ""} when limit in 1..@max_limit -> {:ok, limit}
      _other -> limit(:invalid)
    end
  end

  defp limit(_other), do: {:error, "limit is a whole number from 1 to #{@max_limit}"}

  defp before(nil), do: {:ok, nil}

  defp before(cursor) when is_binary(cursor) do
    with {:ok, json} <- Base.url_decode64(cursor, padding: false),
         {:ok, [occurred_at, id]} when is_binary(occurred_at) <- Jason.decode(json),
         {:ok, occurred_at, 0} <- DateTime.from_iso8601(occurred_at),
         true <- recorded_time?(occurred_at),
         {:ok, id} <- Ecto.UUID.cast(id) do
      {:ok, {occurred_at, id}}
    else
      _invalid -> before(:invalid)
    end
  end

  defp before(_other), do: {:error, "after is not a cursor this API gave"}

  # A time before any row is no cursor this API gave: ISO 8601 reads years down to -9999, which
  # Postgrex and PostgreSQL's timestamps cannot take, and the read would fail rather than refuse
  # it. No later bound is needed: ISO 8601 reads no year past 9999, which PostgreSQL holds.
  defp recorded_time?(time), do: DateTime.compare(time, ~U[2000-01-01 00:00:00Z]) != :lt

  @doc """
  The cursor of the page after `rows`, when they fill one of `limit`; otherwise nil, as there is
  none.
  """
  @spec next([Audit.listed()], pos_integer()) :: String.t() | nil
  def next(rows, limit) when length(rows) == limit do
    %{event: event} = List.last(rows)
    occurred_at = DateTime.to_iso8601(event.occurred_at)
    Base.url_encode64(Jason.encode!([occurred_at, event.id]), padding: false)
  end

  def next(_rows, _limit), do: nil

  @doc """
  A row as the pages show it: when, who acted and through which surface, the action, its outcome
  and reason, where, about whom, and the details. `actor` is null for a release command and for
  nobody signed in, which `via` tells apart.
  """
  @spec row(Audit.listed()) :: map()
  def row(%{event: event} = listed) do
    %{
      id: event.id,
      occurred_at: event.occurred_at,
      actor: listed.actor,
      via: event.via,
      action: event.action,
      capability: event.capability,
      outcome: event.outcome,
      reason: event.reason,
      application: event.application && event.application.name,
      environment: event.environment && event.environment.name,
      subject: listed.subject,
      details: event.details
    }
  end
end
