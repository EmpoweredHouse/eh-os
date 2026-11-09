defmodule EhosWeb.InstallationDomainController do
  @moduledoc """
  Answers and checks the company's DNS records for the installation, through EHOS's API (D-158,
  D-162): what
  the console's page for the installation's domain shows, from the same function,
  `Ehos.Installation.Domain.read/1`, and a check at the company's name servers now
  (`Ehos.Installation.Domain.check_now/1`). A refusal answers `{"error", "message"}`.

  Each record has its `state` from the last check (`there`, `missing`, `other`, `cname` or
  `unchecked`), what the name servers gave in its place (`found`), and `advice`, what to change,
  `null` when it is there. `checked_at` is ISO 8601, `null` before the first check; `checked_by`
  is the email of the person who asked, `null` for EHOS's own check each day. `addresses` lists the
  application addresses whose certificate is not ready, or is `"unavailable"`.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  alias Ehos.Installation.Domain
  alias EhosWeb.InstallationDomainLive

  @doc "`GET /api/v1/installation/domain`: the installation's DNS records and their state."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    case Domain.read(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, reading(reading))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/installation/domain/check`: checks the DNS records at the company's name servers
  now.
  """
  @spec check(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def check(conn, _params) do
    case Domain.check_now(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, reading(reading))
      {:error, reason} -> refused(conn, reason)
    end
  end

  # The console's sentences (EhosWeb.InstallationDomainLive.refusal/1), with the API's codes.
  defp refused(conn, {:too_soon, seconds} = reason),
    do:
      conn
      |> put_resp_header("retry-after", Integer.to_string(seconds))
      |> refuse(:too_many_requests, :too_soon, InstallationDomainLive.refusal(reason), %{
        retry_after: seconds
      })

  defp refused(conn, reason) do
    {status, code} =
      case reason do
        :forbidden -> {:forbidden, :forbidden}
        :not_public -> {:conflict, :not_public}
        :unknown -> {:conflict, :values_unknown}
      end

    refuse(conn, status, code, InstallationDomainLive.refusal(reason))
  end

  defp reading(reading) do
    %{
      host: reading.host,
      public_certificates: reading.public_certificates,
      known: reading.known,
      zone: reading.zone,
      servers: reading.servers,
      checked_at: reading.checked_at,
      checked_by: reading.checked_by,
      error: reading.error,
      records: reading.records,
      problems: reading.problems,
      addresses: reading.addresses
    }
  end
end
