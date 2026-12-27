defmodule EhosWeb.LicenseController do
  @moduledoc """
  The installation's licenses through EHOS's API (D-212): the reading and an installation, from
  the functions the console's License page calls (`Ehos.Licensing`). A refusal answers
  `{"error", "message"}`, with the console's sentence (`EhosWeb.LicenseLive.refusal/1`).

  The reading is `identifier`, the installation's identifier; `state`, one of `unregistered`,
  `ce`, `ee` and `ee_lapsed`; `in_force`, the license in force or `null`; `licenses`, every
  license held; `known_features`, the names of the Enterprise features this version of EHOS
  knows; and `features`, the same features as `{"name", "label", "on"}`, `on` saying whether the
  license in force turns the feature on (D-247). A
  license is `jti`; `edition`, `ce` or `ee`; `org`; `features`; `report`, a number of days or
  `none`; `issued_at`, `not_before` and `expires_at`, ISO 8601, the last `null` for a license with
  no end; and `in_force`. The reading also says `server`, the license server's address or
  `null`; `registration`, the last one started, or `null`, also once the license it brought is
  gone; `report`, how the installation reports and the last report it sent, its body exactly as
  sent; `enterprise_request`, the state of the last Enterprise request as the license server last
  said it, or `null`, also while no license is in force or once its EE license has ended or
  is gone (D-251); `enterprise`, when Enterprise ends and from when it may be renewed, or
  `null`; `warning`, the warning before the Enterprise license ends or after it lapsed, or
  `null` (D-247): `state` (`ending` or `lapsed`), `threshold`, `ends_at`, `date`, `days_left`,
  `closable`, `features` with each one's name and label, and `message`, the console's sentence;
  and `lapses`, each date Enterprise features stopped, the latest first, with its `features` and
  its `message`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Licensing
  alias EhosWeb.EnterpriseWarning
  alias EhosWeb.LicenseLive

  @doc "`GET /api/v1/license`: the installation's licenses."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    case Licensing.show(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, with_sentences(reading))
      {:error, reason} -> refused(conn, reason)
    end
  end

  # D-247: the warning and each lapse in the console's words, for a reader who may install a
  # license, as only such a reader gets the reading.
  defp with_sentences(reading) do
    %{
      reading
      | warning:
          reading.warning &&
            Map.put(reading.warning, :message, EnterpriseWarning.sentence(reading.warning, true)),
        lapses: Enum.map(reading.lapses, &Map.put(&1, :message, EnterpriseWarning.why(&1)))
    }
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

  @doc """
  `POST /api/v1/license/register`: asks the license server for a code; `201` with the code to
  enter at the address, while EHOS polls for the license.
  """
  @spec register(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def register(conn, _params) do
    case Licensing.register(conn.assigns.current_scope) do
      {:ok, registration} -> conn |> put_status(:created) |> json(registration)
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/license/refresh`: while a registration waits, asks for its license; then sends
  the report now, while a license in force allows one, and keeps what the answers bring; `200`
  with the reading after it, and `refreshed`, what this call did (`t:Ehos.Licensing.refreshed/0`).
  """
  @spec refresh(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def refresh(conn, _params) do
    case Licensing.refresh(conn.assigns.current_scope) do
      {:ok, reading, refreshed} -> json(conn, Map.put(reading, :refreshed, refreshed))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/license/enterprise-page`: the address of the license server's page to ask for
  Enterprise, with the token that opens it once in its fragment, and when the token ends
  (D-251); `200` with `{"url", "expires_at"}`. Nothing is sent to the license server.
  """
  @spec enterprise_page(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def enterprise_page(conn, _params) do
    case Licensing.enterprise_page(conn.assigns.current_scope) do
      {:ok, page} -> json(conn, page)
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `PUT /api/v1/license/report`: `{"report": "on"}` sends the full report, `"off"` only its
  minimum; `200` with how the installation reports.
  """
  @spec report(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def report(conn, %{"report" => report}) when report in ["on", "off"] do
    case Licensing.set_report(conn.assigns.current_scope, report == "on") do
      {:ok, reading} -> json(conn, reading)
      {:error, reason} -> refused(conn, reason)
    end
  end

  def report(conn, _params),
    do: refuse(conn, :unprocessable_entity, :invalid_report, LicenseLive.refusal(:invalid_report))

  defp token(%{"license" => token}) when is_binary(token), do: String.trim(token)
  defp token(_params), do: nil

  defp refused(conn, {:license_server, _error} = reason),
    do: refuse(conn, :bad_gateway, :license_server, LicenseLive.refusal(reason))

  defp refused(conn, reason),
    do: refuse(conn, status(reason), reason, LicenseLive.refusal(reason))

  defp status(:forbidden), do: :forbidden

  defp status(reason) when reason in [:off, :unregistered, :no_report],
    do: :conflict

  defp status(:upgrade), do: :service_unavailable
  defp status(_reason), do: :unprocessable_entity
end
