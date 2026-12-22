defmodule Ehos.SignIn.Clients do
  @moduledoc """
  Where the clients of sign-in come from (D-64): exactly the workloads EHOS deploys that serve
  pages, one per workload × environment, never registered by hand or dynamically, the
  terminal's one client, `ehosctl`, built in (D-89), and the MCP Inspector's, `mcp-inspector`,
  built in and there only while the installation turns it on, the AI assistants' clients the
  installation lists (D-214), and the recipients of the `ei` role, `recipient:<id>` (D-EI).

  The implementation is chosen at compile time (`config :ehos, Ehos.SignIn.Clients, impl: module`),
  so `config/runtime.exs` cannot point a release at another: a release derives them from the
  deployments EHOS has made (`Ehos.SignIn.ClientsImpl`), and tests supply theirs.
  """

  alias Ehos.EiRecipients
  alias Ehos.SignIn.{AssistantClients, Client, Settings}

  @doc "The client with `client_id`, if there is one."
  @callback fetch(client_id :: String.t()) :: {:ok, Client.t()} | :error

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module

  @doc """
  The client with `client_id`: the terminal's (D-89) or `mcp-inspector` while it is on (D-214),
  which are built in; a listed assistant's client, whose `client_id` is the URL of its document,
  while its document is not refused (`Ehos.SignIn.AssistantClients.client/2`); or one from the
  implementation this build was compiled with. A workload's `client_id` has a slash and no
  scheme, so it is never one of the others. A URL that is not listed is unknown, and nothing is
  fetched for it.
  """
  @spec fetch(term()) :: {:ok, Client.t()} | :error
  def fetch(client_id) when is_binary(client_id) do
    cond do
      client_id == Client.terminal_id() -> {:ok, Client.terminal()}
      client_id == Client.inspector_id() -> inspector(Settings.current().mcp_inspector?())
      AssistantClients.url?(client_id) -> listed(AssistantClients.client(client_id))
      String.starts_with?(client_id, "recipient:") -> recipient(client_id)
      true -> current().fetch(client_id)
    end
  end

  def fetch(_client_id), do: :error

  # D-EI: a recipient of the `ei` role while it and one of its keys are live; never the
  # implementation's, whose workloads' ids have a slash.
  defp recipient("recipient:" <> id) do
    case EiRecipients.client(id) do
      {:ok, %{recipient: recipient, jwks: jwks}} -> {:ok, Client.recipient(recipient, jwks)}
      :error -> :error
    end
  end

  defp inspector(true), do: {:ok, Client.inspector()}
  defp inspector(false), do: :error

  defp listed({:ok, %Client{} = client}), do: {:ok, client}
  defp listed({:error, _unlisted_or_refused}), do: :error
end

defmodule Ehos.SignIn.ClientsImpl do
  @moduledoc """
  The clients of EHOS's provider, derived from the deployments EHOS has made (D-64):
  `<application>/<environment>` is a client while that application's active deployment there, in
  an environment not removed, has a client key the operator reported for it and a spec that
  signs people in (`signIn`), asks to read the people (`people`), sends mail (`mail`), or more than
  one of these. What it may
  do is read from that one row: a key alone never says the deployment still asks, since the poller
  copies a reported key to every deployment in force.

  A client that signs people in has:

  - `redirect_uri` is `/auth/ehos/callback` at the address of the entry `PHX_HOST` names (`web`,
    `https://<application>.<environment>.<installation domain>`, when it serves publicly), and
    `post_logout_redirect_uri` the same host's root, each exactly; once a domain mapped to that
    entry is *Active*, they are on the domain, and while the mapping moves the workload between
    the two, the other host's are in `other_redirect_uris` and `other_post_logout_redirect_uris`
    (D-155);
  - `jwks` holds the one public key the operator reported;
  - `own` is the application's audience, `<application>/<environment>`;
  - `resources` maps its own address, `https://<host>`, to that audience, and the address of each
    other application its `signIn` names and whose side has agreed to that application's
    audience, `<other>/<environment>`. One named and not agreed is not there, so a request naming
    it is `invalid_target`; one agreed and no longer named is not there either.

  One that only reads the people or sends mail has no addresses, and only `client_credentials`;
  one that does either has its workload's application and environment ids.

  The addresses in `resources` are `Ehos.Deployments.web_address/2`'s, as for every application's
  address; the hosts a sign-in returns to are `Ehos.Deployments.entry_address/3`'s and the mapped
  domain's, as `Ehos.Domains.return_hosts/4` gives them. The key is the poller's copy of what the
  operator reported, so a rotated key is trusted from the pass after it is reported, within an
  interval. One indexed query per request, one more for the mapped domain when it signs people
  in, and one more for its agreements when it names other applications; nothing asks the cluster.
  """

  @behaviour Ehos.SignIn.Clients

  import Ecto.Query

  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Domains
  alias Ehos.Repo
  alias Ehos.SignIn.{Agreements, Client}

  @impl true
  def fetch(client_id) when is_binary(client_id) do
    with [application, environment] <- String.split(client_id, "/"),
         %Deployment{client_key: %{} = key} = deployment <- active(application, environment) do
      {:ok, client(application, environment, key, deployment)}
    else
      _none -> :error
    end
  end

  # The application's active deployment there, when it signs people in or reads the people, and
  # its key is known.
  defp active(application, environment) do
    Repo.one(
      from d in Deployment,
        join: a in assoc(d, :application),
        join: e in assoc(d, :environment),
        where:
          a.name == ^application and e.name == ^environment and is_nil(e.removed_at) and
            d.state == :active and not is_nil(d.client_key) and
            (fragment("jsonb_typeof(?->'signIn') = 'object'", d.spec) or
               fragment("?->>'people' = 'read'", d.spec) or
               fragment("jsonb_typeof(?->'mail') = 'object'", d.spec)),
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  # D-64, D-70: what its spec names and the other side agreed to, both.
  defp agreed(%Deployment{spec: %{"signIn" => %{"applications" => [_ | _] = named}}} = deployment) do
    agreed = Agreements.agreed(deployment.application_id, deployment.environment_id)
    Enum.filter(named, &(&1 in agreed))
  end

  defp agreed(_deployment), do: []

  defp client(application, environment, key, deployment) do
    own = "#{application}/#{environment}"
    # D-81, D-140: a workload that reads the people or sends mail calls EHOS's API as itself.
    reads? = deployment.spec["people"] == "read" or is_map(deployment.spec["mail"])

    client = %Client{
      client_id: own,
      redirect_uri: nil,
      post_logout_redirect_uri: nil,
      jwks: %{"keys" => [key]},
      own: own,
      resources: %{},
      grant_types: if(reads?, do: ["client_credentials"], else: []),
      workload: if(reads?, do: {deployment.application_id, deployment.environment_id})
    }

    if is_map(deployment.spec["signIn"]),
      do: signing_in(client, deployment, application, environment, agreed(deployment)),
      else: client
  end

  # D-155: a sign-in returns to the host of the entry PHX_HOST names, and to the domain mapped to
  # it as `Ehos.Domains.return_hosts/4` says; the entry `web`'s address names the application.
  defp signing_in(%Client{} = client, deployment, application, environment, others) do
    address = Deployments.web_address(application, environment)
    entry = deployment.spec |> Deployments.public_entries() |> Deployments.host_entry() || "web"
    canonical = Deployments.entry_address(application, environment, entry)

    {host, other_hosts} =
      Domains.return_hosts(deployment.application_id, deployment.environment_id, entry, canonical)

    resources =
      Map.new(others, &{Deployments.web_address(&1, environment), "#{&1}/#{environment}"})

    %Client{
      client
      | redirect_uri: host <> "/auth/ehos/callback",
        post_logout_redirect_uri: host <> "/",
        other_redirect_uris: Enum.map(other_hosts, &(&1 <> "/auth/ehos/callback")),
        other_post_logout_redirect_uris: Enum.map(other_hosts, &(&1 <> "/")),
        resources: Map.put(resources, address, client.own),
        grant_types: Client.sign_in_grants() ++ client.grant_types
    }
  end
end
