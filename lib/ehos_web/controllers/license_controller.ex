defmodule EhosWeb.LicenseController do
  @moduledoc """
  The installation's licenses through EHOS's API (D-212): the reading and an installation, from
  the functions the console's License page calls (`Ehos.Licensing`). A refusal answers
  `{"error", "message"}`, with the console's sentence (`EhosWeb.LicenseLive.refusal/1`).

  The reading is `identifier`, the installation's identifier; `state`, one of `unregistered`,
  `ce`, `ee` and `ee_lapsed`; `in_force`, the license in force or `null`; `licenses`, every
  license held; and `known_features`, the Enterprise features this version of EHOS knows. A
  license is `jti`; `edition`, `ce` or `ee`; `org`; `features`; `report`, a number of days or
  `none`; `issued_at`, `not_before` and `expires_at`, ISO 8601, the last `null` for a license with
  no end; and `in_force`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Licensing
  alias EhosWeb.LicenseLive

  @doc "`GET /api/v1/license`: the installation's licenses."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    case Licensing.show(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, reading)
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/license`: installs the license `{"license"}`, the token as its file holds it;
  `201` with the license.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    case Licensing.install(conn.assigns.current_scope, token(params)) do
      {:ok, license} -> conn |> put_status(:created) |> json(license)
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp token(%{"license" => token}) when is_binary(token), do: String.trim(token)
  defp token(_params), do: nil

  defp refused(conn, reason),
    do: refuse(conn, status(reason), reason, LicenseLive.refusal(reason))

  defp status(:forbidden), do: :forbidden
  defp status(_reason), do: :unprocessable_entity
end
