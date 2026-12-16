defmodule EhosWeb.DomainLive do
  @moduledoc """
  One mapped domain (D-155), at `/domains/:name`: the DNS record the company makes, a `CNAME`
  to `edge.<the console's host>`, with a button that copies each value and a tab for each DNS
  provider of the installation's records page; the mapping's state and, while it waits for DNS,
  what the last check found and what to change; and a button that removes the mapping. It leads
  back to the tab Domains of the mapping's application.

  It needs `ehos.domain.manage` at the platform. The provider's tab is in the address,
  `?provider=route53`, `cloud-dns`, `cloudflare`, `godaddy` or `other`, the default.
  `GET /api/v1/domains/:name` gives the same, from the same function, `Ehos.Domains.get/2`.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.domain.manage"

  import EhosWeb.DNSComponents, only: [dns_value: 1]

  alias Ehos.Domains
  alias EhosWeb.DomainsLive

  @providers [
    {"route53", :route53, "Route 53"},
    {"cloud-dns", :cloud_dns, "Cloud DNS"},
    {"cloudflare", :cloudflare, "Cloudflare"},
    {"godaddy", :godaddy, "GoDaddy"},
    {"other", :other, "Another DNS provider"}
  ]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        <span class="font-mono">{@mapping.name}</span>
        <:subtitle>
          This domain is mapped to {@mapping.application} in {@mapping.environment}<span :if={
            @mapping.entry != "web"
          }>, entry {@mapping.entry}</span>. {@mapping.mapped_by || "A person"} added it on {Calendar.strftime(
            @mapping.mapped_at,
            "%Y-%m-%d"
          )}.
          <.link
            id="back-to-domains"
            navigate={~p"/applications/#{@mapping.application}/domains"}
            class="underline"
          >
            Domains of {@mapping.application}
          </.link>
        </:subtitle>
        <:actions>
          <.button
            :if={not @mapping.removing}
            id="remove-mapping"
            variant="danger"
            phx-click="remove"
            data-confirm={"Remove the mapping of #{@mapping.name}? If the domain shows #{@mapping.application}, it answers at its own address again first. You can map it again later."}
          >
            Remove mapping
          </.button>
        </:actions>
      </.header>

      <.section id="state" title="State">
        <:description>
          A mapping waits for its DNS record, then for its certificate. Then the application
          answers at the domain.
        </:description>
        <p id="mapping-state" data-state={@mapping.state} class="flex items-center gap-2">
          <.badge kind={DomainsLive.state_kind(DomainsLive.shown(@mapping))}>
            {DomainsLive.state_label(DomainsLive.shown(@mapping))}
          </.badge>
          <span>{state_sentence(@mapping)}</span>
        </p>
        <p :if={@mapping.check} id="last-check" class="mt-2 text-sm text-fg-secondary">
          EHOS checked the DNS at <time datetime={DateTime.to_iso8601(@mapping.checked_at)}>
            {Calendar.strftime(@mapping.checked_at, "%Y-%m-%d %H:%M UTC")}
          </time>.
        </p>
        <p :if={advice(@mapping)} id="check-advice" class="mt-2">{advice(@mapping)}</p>
      </.section>

      <.notice :if={@mapping.named_by != []} id="named-by">
        The deployments of {Enum.join(@mapping.named_by, ", ")} in {@mapping.environment} get
        credentials for {@mapping.application} at its own address. When this domain shows {@mapping.application}, that address stops answering, and their calls to it fail.
      </.notice>

      <.section id="record" title="DNS record">
        <:description>
          Make this record at the DNS provider of the domain. It sends the domain to the server of
          EHOS. Choose your provider to see how it takes the name and the value. Use a short TTL,
          such as 300 seconds, until EHOS finds the record.
        </:description>

        <nav id="provider-tabs" class="mb-4 flex flex-wrap items-end gap-1 border-b border-line-faint">
          <.link
            :for={{param, provider, label} <- providers()}
            id={"provider-#{param}"}
            patch={~p"/domains/#{@mapping.name}?#{[provider: param]}"}
            aria-current={@provider == provider && "page"}
            class={[
              "-mb-px border-b-2 px-3 py-2 text-[13.5px] transition-colors duration-200 ease-eh",
              if(@provider == provider,
                do: "border-accent-border text-fg",
                else: "border-transparent text-fg-tertiary hover:text-fg-secondary"
              )
            ]}
          >
            {label}
          </.link>
        </nav>

        <.provider_note provider={@provider} name={@mapping.name} />

        <.list>
          <:item title="Name">
            <.dns_value
              wrap={false}
              id={"record-name-#{param(@provider)}"}
              value={@mapping.record.name}
              label={"the name of the CNAME record of #{@mapping.name}"}
            />
          </:item>
          <:item title="Type"><span id="record-type">{@mapping.record.type}</span></:item>
          <:item title="Value">
            <.dns_value
              id={"record-value-#{param(@provider)}"}
              value={value_for(@provider, @mapping.record.value)}
              label={"the value of the CNAME record of #{@mapping.name}"}
            />
            <span :if={@provider == :cloudflare} class="mt-1 block text-fg-tertiary">
              Proxy status: DNS only
            </span>
          </:item>
        </.list>
      </.section>
    </Layouts.app>
    """
  end

  attr :provider, :atom, required: true
  attr :name, :string, required: true

  defp provider_note(%{provider: :route53} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>Open the hosted zone that holds <span class="font-mono">{@name}</span>.</li>
      <li>
        Create a record of type CNAME. In <b class="font-medium">Record name</b>, type the part of
        the name before the zone. Route 53 adds the zone.
      </li>
      <li>Type the value as it is below.</li>
    </ol>
    """
  end

  defp provider_note(%{provider: :cloud_dns} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>Open the zone that holds <span class="font-mono">{@name}</span>.</li>
      <li>
        Add a record set of type CNAME. In <b class="font-medium">DNS name</b>, type the part of the
        name before the zone. Cloud DNS adds the zone.
      </li>
      <li>Type the value as it is below. Keep the trailing dot.</li>
    </ol>
    """
  end

  defp provider_note(%{provider: :cloudflare} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>
        Open <b class="font-medium">DNS</b>
        of the zone that holds <span class="font-mono">{@name}</span>.
      </li>
      <li>
        Add a record of type CNAME. In <b class="font-medium">Name</b>, type the part of the name
        before the zone.
      </li>
      <li>
        Set <b class="font-medium">Proxy status</b>
        to <b class="font-medium">DNS only</b>. The proxy of Cloudflare ends TLS with its own
        certificate, and Let's Encrypt cannot reach the server.
      </li>
    </ol>
    """
  end

  defp provider_note(%{provider: :godaddy} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>
        In your Domain Portfolio, open the domain that holds <span class="font-mono">{@name}</span>, then <b class="font-medium">DNS</b>.
      </li>
      <li>
        Select <b class="font-medium">Add New Record</b>
        of type CNAME. In <b class="font-medium">Name</b>, type the part of the name before the
        domain. GoDaddy adds the domain.
      </li>
      <li>Type the value below.</li>
    </ol>
    """
  end

  defp provider_note(assigns) do
    ~H"""
    <ul id="provider-note" class="mb-4 list-disc space-y-1 pl-5 text-sm text-fg-secondary">
      <li>
        If your provider adds the zone to a name, type the part of the name before the zone. If it
        takes the full name, type the name below.
      </li>
      <li>
        If your provider takes full names, the value ends with a dot. Without it, some providers
        add the zone again, and the check finds another value.
      </li>
      <li>
        If your provider has a proxy, turn it off for this record. EHOS gets the certificate of the
        domain itself.
      </li>
    </ul>
    """
  end

  @impl true
  def mount(%{"name" => name}, _session, socket) do
    case Domains.get(socket.assigns.current_scope, name) do
      {:ok, mapping} ->
        {:ok, assign(socket, :mapping, mapping)}

      {:error, reason} ->
        {:ok,
         socket |> put_flash(:error, DomainsLive.refusal(reason)) |> redirect(to: back(reason))}
    end
  end

  defp back(:forbidden), do: ~p"/"
  defp back(:not_found), do: ~p"/installation/domains/applications"

  @impl true
  def handle_params(params, _uri, socket) do
    provider =
      Enum.find_value(@providers, :other, fn {param, provider, _label} ->
        param == params["provider"] && provider
      end)

    {:noreply, assign(socket, :provider, provider)}
  end

  @impl true
  def handle_event("remove", _params, socket) do
    case Domains.remove(socket.assigns.current_scope, socket.assigns.mapping.name) do
      {:ok, mapping} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "You removed the mapping of #{mapping.name}. Delete its CNAME record at your DNS provider."
         )
         |> push_navigate(to: ~p"/applications/#{mapping.application}/domains")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, DomainsLive.refusal(reason))}
    end
  end

  defp providers, do: @providers

  defp param(provider),
    do: Enum.find_value(@providers, fn {param, p, _label} -> p == provider && param end)

  # GoDaddy takes a name in a value without its trailing dot.
  defp value_for(:godaddy, value), do: String.trim_trailing(value, ".")
  defp value_for(_provider, value), do: value

  defp state_sentence(%{removing: true} = mapping),
    do:
      "EHOS moves #{mapping.application} back to its own address. Then the mapping goes, and " <>
        "you can delete the DNS record. If the last deployment of #{mapping.application} " <>
        "failed in its rollout, the move waits for the next deployment."

  defp state_sentence(%{state: :waiting_for_dns} = mapping),
    do:
      "EHOS waits for the CNAME record of #{mapping.name}. It checks the record again at " <>
        Calendar.strftime(mapping.next_check_at, "%H:%M UTC") <> "."

  defp state_sentence(%{state: :issuing}),
    do: "The DNS record is correct. EHOS waits for the certificate of the domain."

  defp state_sentence(%{state: :switching}),
    do: "The certificate is ready. EHOS moves the application to the domain."

  defp state_sentence(%{state: :active} = mapping),
    do: "#{mapping.application} answers at this domain."

  defp state_sentence(%{state: :failed, failure: failure}) when is_binary(failure),
    do:
      "Let's Encrypt gave no certificate for the domain (#{failure}). Remove the mapping, then " <>
        "map it again to try again."

  defp state_sentence(%{state: :failed}),
    do:
      "Let's Encrypt gave no certificate for the domain. Remove the mapping, then map it again " <>
        "to try again."

  defp state_sentence(%{state: :lost}),
    do:
      "The DNS record of the domain changed. EHOS does not send sign-ins to the domain until " <>
        "the record is correct again."

  @doc """
  What to change, from a mapping's last check, while it waits for DNS or is lost; nil when the
  check agreed, before the first check, and in another state.
  """
  @spec advice(Domains.reading()) :: String.t() | nil
  def advice(%{state: state, check: %{outcome: outcome} = check} = mapping)
      when state in [:waiting_for_dns, :lost] and outcome != :agrees,
      do: advice(check, mapping.name, mapping.record.value)

  def advice(_mapping), do: nil

  defp advice(%{reason: :missing}, name, _value),
    do: "The name servers give no record at #{name}. Make the CNAME record below."

  defp advice(%{reason: :other_target, found: found}, name, value),
    do:
      "#{name} is a CNAME to #{Enum.join(found, ", ")}. Change its value to " <>
        String.trim_trailing(value, ".") <> "."

  defp advice(%{reason: :not_cname, found: found}, name, _value),
    do:
      "#{name} has records of its own: #{Enum.join(found, ", ")}. Remove them, then make the " <>
        "CNAME record below."

  defp advice(%{reason: :edge_address, found: found}, _name, value),
    do:
      "#{String.trim_trailing(value, ".")} leads to #{found_or_nothing(found)}, not to the " <>
        "server of EHOS. Check the DNS records of the installation."

  defp advice(%{reason: :aaaa, found: found}, _name, value),
    do:
      "#{String.trim_trailing(value, ".")} has an AAAA record (#{Enum.join(found, ", ")}). The " <>
        "server answers on its IPv4 address only. Remove the AAAA record."

  defp advice(%{reason: :apex}, name, _value),
    do: "#{name} is the apex of a DNS zone, which cannot hold a CNAME record. Remove the mapping."

  defp advice(%{reason: :no_answer, error: error}, _name, _value),
    do: "#{error} EHOS checks again later."

  defp advice(_check, _name, _value), do: nil

  defp found_or_nothing([]), do: "no address"
  defp found_or_nothing(found), do: Enum.join(found, ", ")
end
