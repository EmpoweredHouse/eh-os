defmodule EhosWeb.InstallationDomainController do
  @moduledoc """
  The company's DNS records for the installation, through EHOS's API (D-158, D-162; #1282): what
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

  @doc false
  def show(conn, _params) do
    case Domain.read(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, reading(reading))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc false
  def check(conn, _params) do
    case Domain.check_now(conn.assigns.current_scope) do
      {:ok, reading} -> json(conn, reading(reading))
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp refused(conn, :forbidden),
    do:
      refuse(
        conn,
        :forbidden,
        :forbidden,
        "Reading the installation's domain needs one of " <>
          Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
      )

  defp refused(conn, :not_public),
    do:
      refuse(
        conn,
        :conflict,
        :not_public,
        "This installation has no public certificates, so it has no DNS records to check."
      )

  defp refused(conn, :unknown),
    do:
      refuse(
        conn,
        :conflict,
        :values_unknown,
        "EHOS does not know the values of the DNS records. " <>
          "Run `ehosctl install` again, with ehosctl 0.37 or later, to give them."
      )

  defp refused(conn, {:too_soon, seconds}),
    do:
      conn
      |> put_resp_header("retry-after", Integer.to_string(seconds))
      |> refuse(
        :too_many_requests,
        :too_soon,
        "EHOS checked the DNS records less than a minute ago. Check again in #{seconds} seconds.",
        %{retry_after: seconds}
      )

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
