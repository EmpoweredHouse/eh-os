defmodule EhosWeb.InstallationDomainLive do
  @moduledoc """
  The installation's tab Domains (D-223), at `/installation/domains`, with a link to the domains of
  every application for whoever maps them. It shows the company's DNS records for the
  installation's domain (D-158, D-162): each record with
  its value and a button that copies it, what it is for, and
  a choice of each DNS provider of `docs/INSTALLING.md`'s guide saying how that provider takes the
  name and the value; each record's state from the last check and, for one that is not right, what
  to change; each application address still without a certificate; and a button that checks now.
  `GET /api/v1/installation/domain` gives the same, from the same function,
  `Ehos.Installation.Domain.read/1`; the page lists the addresses through
  `Ehos.Installation.Domain.addresses/1`, which lists them as `read/1` does.

  Whoever may open the Installation page may open it. The provider chosen is in the address,
  `?provider=route53`, `cloud-dns`, `cloudflare`, `godaddy` or `other`, the default. A check runs in a task,
  so the page answers while EHOS asks the name servers. The addresses' certificates are listed
  once a view, in a task once the page is connected: the first render shows the records alone.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  on_mount {EhosWeb.ObjectHooks, :installation}

  import EhosWeb.DNSComponents, only: [dns_value: 1]
  import EhosWeb.InstallationComponents

  alias Ehos.Installation.Domain

  @guide "INSTALLING.md#make-the-dns-records-for-public-certificates"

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
      <.installation_frame object={@object} active="domains">
        <:actions :if={@maps_domains?}>
          <%!-- D-155 (#1371): the domains of the company mapped to applications. --%>
          <.button id="domains-link" navigate={~p"/installation/domains/applications"}>
            Domains of applications
          </.button>
        </:actions>
      </.installation_frame>

      <.table_card
        id="records"
        title="DNS records of the installation"
        count={if @reading.known, do: length(@reading.records), else: 0}
      >
        <:description>
          <%= if @reading.public_certificates do %>
            The console and each application answer at <span class="font-mono">{@reading.host}</span>
            with certificates from Let's Encrypt. For this, your company makes seven DNS records at
            its DNS provider. EHOS checks them at your name servers each day.
          <% else %>
            On an installation with public certificates, this card shows the DNS records that the
            company makes, and their state.
          <% end %>
          <.docs_link path={guide()}>Make the DNS records</.docs_link>
        </:description>
        <:actions :if={@reading.known}>
          <.form for={%{}} id="provider-form" phx-change="provider" class="flex items-center gap-2">
            <label for="provider-select" class="text-[12.5px] whitespace-nowrap text-fg-tertiary">
              Names and values as
            </label>
            <select id="provider-select" name="provider" class="select select-sm">
              <option
                :for={{param, provider, label} <- providers()}
                value={param}
                selected={@provider == provider}
              >
                {label}
              </option>
            </select>
          </.form>
          <.button
            id="check-now"
            variant="primary"
            phx-click="check"
            disabled={@checking}
          >
            {if @checking, do: "EHOS checks the records", else: "Check records now"}
          </.button>
        </:actions>
        <:notice :if={@reading.known}>
          <div class="space-y-3">
            <.last_check reading={@reading} />

            <.notice :if={@reading.error} id="check-error" kind={:error}>
              {@reading.error} EHOS shows the state of the records that it could check.
            </.notice>

            <p id="records-how" class="text-sm text-fg-secondary">
              Two records send people to the server. Two let Let's Encrypt check that the
              console's host is yours. Three keep other certificate authorities and accounts from
              issuing certificates for your names. Make each record at your DNS provider with its
              name, type and value. Choose your provider to see how it takes the name and the
              value. Use a short TTL, such as 300 seconds, until each record is correct.
            </p>

            <.provider_note provider={@provider} zone={zone(@reading)} host={@reading.host} />

            <p
              :if={is_nil(@reading.checked_at) and @provider != :other}
              id="zone-unknown"
              class="text-sm text-fg-secondary"
            >
              EHOS finds the zone that holds <span class="font-mono">{@reading.host}</span>
              at the first check. Until then, the names below take
              <span class="font-mono">{zone(@reading)}</span>
              as the zone. If your zone is another one, choose Another DNS provider.
            </p>
          </div>
        </:notice>
        <:empty>
          <%= if @reading.public_certificates do %>
            <span id="values-unknown">
              EHOS does not know the values of the DNS records. Run <code>ehosctl install</code>
              again with ehosctl 0.37 or later. It gives EHOS the values that it printed.
            </span>
          <% else %>
            <span id="no-public-certificates">
              This installation has no public certificates. Its own certificate authority signs the
              certificates of the console and of each application, so it needs no DNS records of
              your company.
            </span>
          <% end %>
        </:empty>
        <.table
          id="domain-records"
          rows={Enum.with_index(@reading.records)}
          row_id={&"record-#{elem(&1, 1)}"}
        >
          <:col :let={{record, index}} label="Name">
            <div class="flex items-center gap-2">
              <.dns_value
                wrap={false}
                id={"record-#{index}-name-#{param(@provider)}"}
                value={name_for(@provider, record.name, zone(@reading))}
                label={"the name of the #{record.type} record at #{record.name}"}
              />
            </div>
            <span class="eh-record mt-1 block text-fg-tertiary">{record.type}</span>
          </:col>
          <:col :let={{record, index}} label="Value">
            <.dns_value
              :for={{field, shown, value} <- value_for(@provider, record)}
              id={"record-#{index}-#{field}-#{param(@provider)}"}
              value={value}
              field={shown}
              label={"the #{field} of the #{record.type} record at #{record.name}"}
            />
            <span
              :if={@provider == :cloudflare and record.type == "A"}
              class="mt-1 block text-fg-tertiary"
            >
              Proxy status: DNS only
            </span>
          </:col>
          <:col :let={{record, index}} label="What it is for">
            {record.purpose}
            <span id={"record-#{index}-without"} class="mt-1 block text-fg-tertiary">
              {record.without}
            </span>
          </:col>
          <:col :let={{record, index}} label="State">
            <span id={"record-#{index}-state"} data-state={record.state}>
              <.badge kind={state_kind(record.state)}>{state_label(record.state)}</.badge>
            </span>
            <span :if={record.advice} id={"record-#{index}-advice"} class="mt-1 block">
              {record.advice}
            </span>
          </:col>
        </.table>
      </.table_card>

      <.table_card
        :if={@reading.known and @reading.problems != []}
        id="problems"
        title="Records to remove"
        count={length(@reading.problems)}
      >
        <:description>
          Records that your name servers give beside the seven, and that stop a certificate or
          send a request to the wrong place. Remove each at your DNS provider.
        </:description>
        <:empty>No records to remove.</:empty>
        <.table
          id="domain-problems"
          rows={Enum.with_index(@reading.problems)}
          row_id={&"problem-#{elem(&1, 1)}"}
        >
          <:col :let={{problem, _index}} label="Name">
            <span class="font-mono">{problem.name}</span>
          </:col>
          <:col :let={{problem, index}} label="What to do">
            <span id={"problem-#{index}-advice"} data-kind={problem.kind}>{problem.advice}</span>
          </:col>
        </.table>
      </.table_card>

      <.table_card
        id="addresses"
        title="Addresses without a certificate"
        count={length(listed(@reading.addresses))}
      >
        <:description>
          The addresses of applications whose certificate cert-manager has not issued yet, and why.
          An address gets its certificate some minutes after its deployment.
        </:description>
        <:empty>
          <span id="no-addresses">{addresses_empty(@reading.addresses)}</span>
        </:empty>
        <.table
          id="address-certificates"
          rows={Enum.with_index(listed(@reading.addresses))}
          row_id={&"address-#{elem(&1, 1)}"}
        >
          <:col :let={{address, _index}} label="Address">
            <span class="font-mono">{address.name}</span>
          </:col>
          <:col :let={{address, _index}} label="Reason">{address.reason || "Not given"}</:col>
          <:col :let={{address, _index}} label="Message">{address.message}</:col>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  attr :reading, :map, required: true

  defp last_check(assigns) do
    ~H"""
    <p id="last-check" class="text-sm text-fg-secondary">
      <%= if @reading.checked_at do %>
        EHOS checked the records at
        <time datetime={DateTime.to_iso8601(@reading.checked_at)}>
          {Calendar.strftime(@reading.checked_at, "%Y-%m-%d %H:%M UTC")}
        </time>
        {if @reading.checked_by, do: "for #{@reading.checked_by}", else: "for its daily check"}.
        <span :if={@reading.zone}>
          It asked the name servers of the zone <span class="font-mono">{@reading.zone}</span>: <span class="font-mono">{Enum.join(@reading.servers, ", ")}</span>.
        </span>
        {correct(@reading.records)}
      <% else %>
        EHOS has not checked the records yet. Make the records, then check them now.
      <% end %>
    </p>
    """
  end

  attr :provider, :atom, required: true
  attr :zone, :string, required: true
  attr :host, :string, required: true

  defp provider_note(%{provider: :route53} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>Open the hosted zone of <span class="font-mono">{@zone}</span>.</li>
      <li>
        Create each record. In <b class="font-medium">Record name</b>, type its name below.
        Route 53 adds <span class="font-mono">.{@zone}</span>.
      </li>
      <li>Type the value as it is below. Route 53 takes a CAA value as one line, with the quotes.</li>
    </ol>
    """
  end

  defp provider_note(%{provider: :cloud_dns} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>Open the zone of <span class="font-mono">{@zone}</span>.</li>
      <li>
        Add each record set. In <b class="font-medium">DNS name</b>, type its name below. Cloud DNS
        adds the zone.
      </li>
      <li>
        Type the value as it is below. Keep the trailing dot of a name. Type a CAA value as one
        line, with the quotes.
      </li>
    </ol>
    """
  end

  defp provider_note(%{provider: :cloudflare} = assigns) do
    ~H"""
    <div id="provider-note" class="mb-4 space-y-2 text-sm text-fg-secondary">
      <ol class="list-decimal space-y-1 pl-5">
        <li>Open <b class="font-medium">DNS</b> of <span class="font-mono">{@zone}</span>.</li>
        <li>Add each record. In <b class="font-medium">Name</b>, type its name below.</li>
        <li>
          Set <b class="font-medium">Proxy status</b>
          of the two A records to <b class="font-medium">DNS only</b>. The proxy of Cloudflare ends
          TLS with its own certificate, and Let's Encrypt cannot reach the server.
        </li>
        <li>Give a CAA record its three fields below: flags, tag and value.</li>
      </ol>
      <p>
        While Universal SSL is on for the zone, Cloudflare gives its own CAA records in place of
        yours, and the check shows another CAA record. Then give the host a zone of its own at
        another provider, as the guide says.
      </p>
    </div>
    """
  end

  defp provider_note(%{provider: :godaddy} = assigns) do
    ~H"""
    <ol id="provider-note" class="mb-4 list-decimal space-y-1 pl-5 text-sm text-fg-secondary">
      <li>
        In your Domain Portfolio, open <span class="font-mono">{@zone}</span>, then <b class="font-medium">DNS</b>.
      </li>
      <li>
        Select <b class="font-medium">Add New Record</b>
        for each record. In <b class="font-medium">Name</b>, type its name below. GoDaddy adds <span class="font-mono">.{@zone}</span>.
      </li>
      <li>For an A, NS or CNAME record, type the value below.</li>
      <li>
        For a CAA record, paste the value below into <b class="font-medium">CAA RDATA</b>.
        GoDaddy fills in the flag, the tag, the domain and the parameters from it.
      </li>
    </ol>
    """
  end

  defp provider_note(assigns) do
    ~H"""
    <ul id="provider-note" class="mb-4 list-disc space-y-1 pl-5 text-sm text-fg-secondary">
      <li>
        If your provider adds the zone to a name, type the part before <span class="font-mono">.{@zone}</span>. If it takes the full name, type the name below.
      </li>
      <li>
        If your provider takes full names, a name in a value ends with a dot. Without it, some
        providers add the zone again, and the check shows another value.
      </li>
      <li>
        If your provider takes a CAA record as three fields, type the flags <span class="font-mono">0</span>, the tag, and the text between the quotes.
      </li>
      <li>
        If your provider takes no CAA record or no NS record under the zone, give the host
        <span class="font-mono">{@host}</span>
        a zone of its own at another provider.
      </li>
    </ul>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    case Domain.read(socket.assigns.current_scope, addresses: false) do
      {:ok, reading} ->
        {:ok,
         socket
         |> assign(
           checking: false,
           reading: reading,
           maps_domains?: Ehos.Domains.manages?(socket.assigns.current_scope)
         )
         |> list_addresses()}

      {:error, :forbidden} ->
        {:ok, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    provider =
      Enum.find_value(@providers, :other, fn {param, provider, _label} ->
        param == params["provider"] && provider
      end)

    {:noreply, assign(socket, :provider, provider)}
  end

  @impl true
  def handle_event("provider", %{"provider" => param}, socket) when is_binary(param),
    do: {:noreply, push_patch(socket, to: ~p"/installation/domains?#{[provider: param]}")}

  # D-39: a crafted event without its provider changes nothing.
  def handle_event("provider", _params, socket), do: {:noreply, socket}

  def handle_event("check", _params, %{assigns: %{checking: true}} = socket),
    do: {:noreply, socket}

  def handle_event("check", _params, socket) do
    scope = socket.assigns.current_scope

    {:noreply,
     socket
     |> assign(:checking, true)
     |> start_async(:check, fn -> Domain.check_now(scope) end)}
  end

  @impl true
  def handle_async(
        :addresses,
        {:ok, {:ok, addresses}},
        %{assigns: %{reading: %{addresses: :unlisted}}} = socket
      ),
      do: {:noreply, addresses(socket, addresses)}

  # A check that ended first listed them with its reading, later than this list.
  def handle_async(:addresses, {:ok, {:ok, _addresses}}, socket), do: {:noreply, socket}

  # A person whose right went while the page is open, or a list that stopped: the page says EHOS
  # cannot read them.
  def handle_async(:addresses, _failed, %{assigns: %{reading: %{addresses: :unlisted}}} = socket),
    do: {:noreply, addresses(socket, :unavailable)}

  def handle_async(:addresses, _failed, socket), do: {:noreply, socket}

  def handle_async(:check, {:ok, {:ok, %{error: nil} = reading}}, socket) do
    {:noreply,
     socket
     |> assign(checking: false, reading: reading)
     |> put_flash(:info, "EHOS checked the DNS records. #{correct(reading.records)}")}
  end

  def handle_async(:check, {:ok, {:ok, reading}}, socket) do
    {:noreply,
     socket
     |> assign(checking: false, reading: reading)
     |> put_flash(:error, "EHOS could not ask every name server. The page says why.")}
  end

  def handle_async(:check, {:ok, {:error, reason}}, socket) do
    {:noreply, socket |> assign(:checking, false) |> read() |> put_flash(:error, refusal(reason))}
  end

  def handle_async(:check, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:checking, false)
     |> put_flash(:error, "EHOS could not check the DNS records. Check them again.")}
  end

  # Once a view: the first render, which is not connected, shows the page without them.
  defp list_addresses(socket) do
    if connected?(socket) do
      scope = socket.assigns.current_scope
      start_async(socket, :addresses, fn -> Domain.addresses(scope) end)
    else
      socket
    end
  end

  defp addresses(socket, addresses),
    do: update(socket, :reading, &%{&1 | addresses: addresses})

  # A person whose right went while the page is open keeps what the page showed.
  defp read(socket) do
    case Domain.read(socket.assigns.current_scope) do
      {:ok, reading} -> assign(socket, :reading, reading)
      {:error, :forbidden} -> socket
    end
  end

  @doc """
  What the page says of a refused check, which EHOS's API says too
  (`EhosWeb.InstallationDomainController`).
  """
  @spec refusal(term()) :: String.t()
  def refusal(:forbidden),
    do:
      "Reading or checking the DNS records of the installation needs one of " <>
        Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."

  def refusal(:not_public),
    do: "This installation has no public certificates, so it has no DNS records to check."

  def refusal(:unknown),
    do:
      "EHOS does not know the values of the DNS records. " <>
        "Run ehosctl install again, with ehosctl 0.37 or later, to give them."

  def refusal({:too_soon, seconds}),
    do:
      "EHOS checked the DNS records less than a minute ago. " <>
        "Check again in #{EhosWeb.Duration.seconds(seconds)}."

  defp guide, do: @guide
  defp providers, do: @providers

  defp param(provider),
    do: Enum.find_value(@providers, fn {param, p, _label} -> p == provider && param end)

  defp correct(records) do
    there = Enum.count(records, &(&1.state == :there))
    "#{there} of #{length(records)} records are correct."
  end

  # The zone the records are made in: the one the check found, or the host's parent before a check.
  defp zone(%{zone: zone}) when is_binary(zone), do: zone

  defp zone(%{host: host}) do
    case String.split(host, ".", parts: 2) do
      [_label, parent] -> parent
      [host] -> host
    end
  end

  # The name as the provider takes it: the part before the zone, `@` for the zone itself at
  # Cloudflare and GoDaddy; another provider sees the full name.
  defp name_for(:other, name, _zone), do: name
  defp name_for(provider, zone, zone) when provider in [:cloudflare, :godaddy], do: "@"
  defp name_for(_provider, zone, zone), do: ""
  defp name_for(_provider, name, zone), do: String.replace_suffix(name, "." <> zone, "")

  # The value as the provider takes it: Cloudflare takes a CAA record as its three fields.
  # Each as its field, the label shown beside it, and its value.
  defp value_for(:cloudflare, %{type: "CAA", value: value}) do
    [flags, tag, quoted] = String.split(value, " ", parts: 3)

    [
      {"flags", "flags", flags},
      {"tag", "tag", tag},
      {"value", "value", String.trim(quoted, "\"")}
    ]
  end

  # GoDaddy takes a name in a value without its trailing dot.
  defp value_for(:godaddy, %{type: type, value: value}) when type in ["NS", "CNAME"],
    do: [{"value", nil, String.trim_trailing(value, ".")}]

  defp value_for(_provider, %{value: value}), do: [{"value", nil, value}]

  defp listed(addresses) when is_list(addresses), do: addresses
  defp listed(_unlisted), do: []

  defp addresses_empty(:unlisted), do: "EHOS lists the certificates of the addresses."

  defp addresses_empty(:unavailable),
    do: "EHOS cannot read the certificates of the addresses now."

  defp addresses_empty(_none), do: "Each address of an application has its certificate."

  defp state_label(:there), do: "Correct"
  defp state_label(:missing), do: "Missing"
  defp state_label(:other), do: "Another value"
  defp state_label(:cname), do: "A CNAME"
  defp state_label(:unchecked), do: "Not checked"

  defp state_kind(:there), do: :neutral
  defp state_kind(:unchecked), do: :neutral
  defp state_kind(_wrong), do: :error
end
