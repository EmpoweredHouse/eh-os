defmodule EhosWeb.InstallationController do
  @moduledoc """
  Where the installation runs and what it uses, through EHOS's API (Stage 7, step 11, #349): the
  reading the console's Installation page shows, from the same function, `Ehos.Installation.read/1`
  (D-90). A refusal answers `{"error", "message"}`, naming the capabilities, as the environments'
  and resources' do.

  CPU is in millicores and memory in bytes, whole numbers, so a client formats them as it likes.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Installation

  @doc false
  def show(conn, _params) do
    case Installation.read(conn.assigns.current_scope) do
      {:ok, reading} ->
        json(conn, reading(reading))

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "Reading the installation needs one of " <>
            Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
        )
    end
  end

  defp reading(reading) do
    %{
      installation: reading.description,
      # #749: four eyes on promotions (D-128), and since when, as the audit record says.
      four_eyes: Ehos.Promotions.setting(),
      nodes: reading.nodes,
      quotas: reading.quotas,
      usage: reading.usage,
      environments: reading.environments
    }
  end
end
