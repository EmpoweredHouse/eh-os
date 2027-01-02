defmodule EhosWeb.SecondFactorRequirementController do
  @moduledoc """
  Whether EHOS requires a second factor of everyone, and from which day, through EHOS's API
  (D-257, #2952), from the functions the console's tab Second factor calls
  (`Ehos.RequiredSecondFactor`). Each call needs `ehos.second_factor_requirement.manage` at the
  platform. A refusal answers `{"error", "message"}` with the console's sentence; an Enterprise
  license that does not turn the feature on answers `enterprise_required` (D-247).

  The reading is `starts_on`, the first day in UTC as an ISO 8601 date, or null while the
  requirement is off; `in_force`; `without_second_factor`, how many enabled people it covers have
  none; `lapsed_on`, the UTC day the last Enterprise license that named `required_second_factor`
  ended, while the requirement covers only the people whose accounts existed then, or null;
  `started`, false when the first day had not come by then, as the requirement then covers nobody;
  and `not_covered`, how many enabled people it does not cover.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, enterprise_required: 3]

  alias Ehos.RequiredSecondFactor
  alias EhosWeb.SecondFactorRequirementLive

  @doc "`GET /api/v1/installation/second-factor-requirement`: the requirement now."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    scope = conn.assigns.current_scope

    if RequiredSecondFactor.manages?(scope),
      do: json(conn, reading(RequiredSecondFactor.show(scope))),
      else: refused(conn, :missing_capability)
  end

  @doc """
  `PUT /api/v1/installation/second-factor-requirement`: requires a second factor of everyone from
  `{"starts_on": "<date>"}`, or moves the day; the reading.
  """
  @spec update(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update(conn, params) do
    scope = conn.assigns.current_scope

    case RequiredSecondFactor.require_from(scope, Map.get(params, "starts_on")) do
      {:ok, reading} -> json(conn, reading(reading))
      {:error, {:enterprise_required, refused}} -> enterprise_required(conn, refused, scope)
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`DELETE /api/v1/installation/second-factor-requirement`: turns it off; the reading."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, _params) do
    case RequiredSecondFactor.turn_off(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, reading(reading))
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp refused(conn, reason),
    do: refuse(conn, status(reason), reason, SecondFactorRequirementLive.refusal(reason))

  defp status(:missing_capability), do: :forbidden
  defp status(:no_second_factor), do: :conflict
  defp status(:date_passed), do: :unprocessable_entity

  defp reading(reading),
    do: %{
      starts_on: reading.starts_on && Date.to_iso8601(reading.starts_on),
      in_force: reading.in_force,
      without_second_factor: reading.without_second_factor,
      lapsed_on: reading.lapsed_on && Date.to_iso8601(reading.lapsed_on),
      started: reading.started,
      not_covered: reading.not_covered
    }
end
