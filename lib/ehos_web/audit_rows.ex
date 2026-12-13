defmodule EhosWeb.AuditRows do
  @moduledoc """
  Turns rows of the audit record into what EHOS's API gives, on the record and on a person's own
  activity: what the console's `EhosWeb.AuditComponents` shows, and the page each read starts at.

  A page's start is an opaque cursor, the last row's time and id (`EhosWeb.TimeCursor`).
  """

  alias Ehos.Audit
  alias EhosWeb.TimeCursor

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

  defp before(cursor) do
    case TimeCursor.read(cursor) do
      {:ok, before} -> {:ok, before}
      :error -> {:error, "after is not a cursor this API gave"}
    end
  end

  @doc """
  The cursor of the page after `rows`, when they fill one of `limit`; otherwise nil, as there is
  none.
  """
  @spec next([Audit.listed()], pos_integer()) :: String.t() | nil
  def next(rows, limit) when length(rows) == limit do
    %{event: event} = List.last(rows)
    TimeCursor.write(event.occurred_at, event.id)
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
