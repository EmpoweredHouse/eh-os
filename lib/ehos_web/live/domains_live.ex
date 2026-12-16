defmodule EhosWeb.DomainsLive do
  @moduledoc """
  A page under the installation's tab Domains (D-223), at `/installation/domains/applications`: the
  domains of the company's own mapped to applications (D-155): each mapping with what it is mapped
  to, its state, who added it and when, and a form that maps a domain to the public entry of an
  application in a production environment, in the card an application's tab Domains shows too
  (`EhosWeb.DomainsLive.Mappings`). Each mapping links to its page (`EhosWeb.DomainLive`), which
  shows the DNS record to make.

  It needs `ehos.domain.manage` at the platform. `GET` and `POST /api/v1/domains` do the same, from
  the same functions (`Ehos.Domains`), which check and record each decision.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.domain.manage"

  import EhosWeb.InstallationComponents
  import EhosWeb.DomainsLive.Mappings, only: [mappings_card: 1]

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias EhosWeb.DomainsLive.Mappings

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame
        object={@object}
        active="domains"
        title="Domains of applications"
        back={{"Domains", tab_to(@object, "domains")}}
      />

      <.mappings_card
        title="Domains of applications"
        domains={@streams.domains}
        count={@count}
        form={@form}
        choices={@choices}
        allowed={@allowed}
        blocked={@blocked}
      >
        <:description>
          A domain of your company can show a production application in place of its own address.
          Your company makes one DNS record for each domain. Then EHOS gets a certificate for the
          domain from Let's Encrypt. Open a domain to see its DNS record and its state.
          <.docs_link path={guide()}>Map a domain to an application</.docs_link>
        </:description>
      </.mappings_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    case Mappings.assign_mappings(socket) do
      {:ok, socket} ->
        {:ok,
         assign(
           socket,
           :page_title,
           "Domains of applications · #{Ehos.Installation.display_name()}"
         )}

      {:error, :forbidden} ->
        {:ok, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_event("draft", params, socket), do: {:noreply, Mappings.draft(params, socket)}
  def handle_event("map", params, socket), do: {:noreply, Mappings.map(params, socket)}

  @doc "The anchor of the installation guide that says how to map a domain to an application."
  @spec guide() :: String.t()
  def guide, do: "INSTALLING.md#map-a-domain-to-an-application"

  @doc "The state a mapping shows: `:removing` while it is removed, its own state otherwise."
  @spec shown(%{state: Ehos.Domains.Mapping.state(), removing: boolean()}) ::
          Ehos.Domains.Mapping.state() | :removing
  def shown(%{removing: true}), do: :removing
  def shown(%{state: state}), do: state

  @doc "The label of a mapping's state, as the console shows it."
  @spec state_label(Ehos.Domains.Mapping.state() | :removing) :: String.t()
  def state_label(:waiting_for_dns), do: "Waiting for DNS"
  def state_label(:issuing), do: "Issuing"
  def state_label(:switching), do: "Switching"
  def state_label(:active), do: "Active"
  def state_label(:failed), do: "Failed"
  def state_label(:lost), do: "Lost"
  def state_label(:removing), do: "Removing"

  @doc "The kind of badge a mapping's state shows as."
  @spec state_kind(Ehos.Domains.Mapping.state() | :removing) :: atom()
  def state_kind(:active), do: :accent
  def state_kind(state) when state in [:failed, :lost], do: :error
  def state_kind(_state), do: :neutral

  @doc """
  What the console says of a refused mapping, removal or reading, which EHOS's API says too
  (`EhosWeb.DomainController`).
  """
  @spec refusal(term()) :: String.t()
  def refusal(:forbidden),
    do:
      "Mapping a domain needs ehos.domain.manage. Ask an administrator of EHOS for the role " <>
        "ehos.administrator."

  def refusal(:not_public),
    do:
      "This installation has no public certificates, so it cannot map a domain. Install EHOS " <>
        "with public certificates first."

  def refusal(:values_unknown),
    do:
      "EHOS does not know the address of the server, so it cannot check a DNS record. Run " <>
        "ehosctl install again, with ehosctl 0.37 or later."

  def refusal(:none_allowed),
    do:
      "The installation allows no domains. Set the domains of your company that EHOS may map in " <>
        "the chart value environments.domains.allowed."

  def refusal(:invalid),
    do:
      "This is not a domain name. Type a name of at least two labels, such as ledger.client.example."

  def refusal(:not_allowed),
    do: "The installation does not allow this domain. Use a name under an allowed domain."

  def refusal(:public_suffix),
    do:
      "This domain is a public suffix, or is under one that the installation allows. Anyone can " <>
        "register a name under a public suffix, so EHOS does not map it."

  def refusal(:console_host),
    do: "This domain is the host of the console or under it. Use another domain."

  def refusal(:apex),
    do:
      "This domain is the apex of a DNS zone, which cannot hold a CNAME record. Use a name under " <>
        "it, such as ledger.client.example."

  def refusal(:unknown_application),
    do: "EHOS has no application of this name. Choose one that EHOS lists."

  def refusal(:unknown_environment),
    do: "EHOS has no environment of this name. Choose one that EHOS lists."

  def refusal(:not_found),
    do: "EHOS does not know this application, environment or domain. Choose one that EHOS lists."

  def refusal(:not_production),
    do: "This environment is ephemeral. Map a domain only in a production environment."

  def refusal(:not_public_entry),
    do:
      "The deployment of this application in this environment has no such public entry. Deploy " <>
        "it first, or choose another entry."

  def refusal(:taken), do: "This domain is mapped already. Remove its mapping first."

  def refusal(:entry_taken),
    do: "This entry has a mapped domain already. Remove that mapping first."

  # The crumb leads to the page of the tab Domains that this person may open.
  defp tab_to(object, id), do: Enum.find_value(object.tabs, &(&1.id == id && &1.to))
end
