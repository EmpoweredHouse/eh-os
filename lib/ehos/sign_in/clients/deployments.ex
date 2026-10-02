defmodule Ehos.SignIn.Clients.Deployments do
  @moduledoc """
  The clients of sign-in, derived from the deployments EHOS has made (D-64): `<application>/
  <environment>` is a client while that application's active deployment there, in an environment
  not removed, has a spec that signs people in (`signIn`, D-69) and a client key the operator
  reported for it (D-68).

  - `redirect_uri` is `https://<application>.<environment>.<installation domain>/auth/ehos/callback`
    and `post_logout_redirect_uri` the same host's root, each exactly (D-64, D-68);
  - `jwks` holds the one public key the operator reported;
  - `own` is the application's audience, `<application>/<environment>`;
  - `resources` maps its own address, `https://<host>`, to that audience, and the address of each
    other application its `signIn` names and whose side has agreed (D-70) to that application's
    audience, `<other>/<environment>`. One named and not agreed is not there, so a request naming
    it is `invalid_target`; one agreed and no longer named is not there either.

  Every address is `Ehos.Deployments.web_address/2`'s, as for every application's address (D-55,
  D-68). The key is the poller's copy of what the operator reported, so a rotated key is trusted
  from the pass after it is reported, within an interval. One indexed query per request, and one
  more for its agreements when it names other applications; nothing asks the cluster.
  """

  @behaviour Ehos.SignIn.Clients

  import Ecto.Query

  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Repo
  alias Ehos.SignIn.{Agreements, Client}

  @impl true
  def fetch(client_id) when is_binary(client_id) do
    with [application, environment] <- String.split(client_id, "/"),
         %Deployment{client_key: %{} = key} = deployment <- active(application, environment) do
      {:ok, client(application, environment, key, agreed(deployment))}
    else
      _none -> :error
    end
  end

  # The application's active deployment there, when it signs people in and its key is known.
  defp active(application, environment) do
    Repo.one(
      from d in Deployment,
        join: a in assoc(d, :application),
        join: e in assoc(d, :environment),
        where:
          a.name == ^application and e.name == ^environment and is_nil(e.removed_at) and
            d.state == :active and not is_nil(d.client_key) and
            fragment("jsonb_typeof(?->'signIn') = 'object'", d.spec),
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

  defp client(application, environment, key, others) do
    address = Deployments.web_address(application, environment)
    own = "#{application}/#{environment}"

    resources =
      Map.new(others, &{Deployments.web_address(&1, environment), "#{&1}/#{environment}"})

    %Client{
      client_id: own,
      redirect_uri: address <> "/auth/ehos/callback",
      post_logout_redirect_uri: address <> "/",
      jwks: %{"keys" => [key]},
      own: own,
      resources: Map.put(resources, address, own)
    }
  end
end
