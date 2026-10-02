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
  - `resources` maps its own address, `https://<host>`, to that audience. The other applications
    of `signIn` are added once their side has agreed (Stage 9's step 3).

  The installation's domain is the host of EHOS's issuer, as for every application's address
  (D-55). One indexed query per request; nothing asks the cluster.
  """

  @behaviour Ehos.SignIn.Clients

  import Ecto.Query

  alias Ehos.Credentials
  alias Ehos.Deployments.Deployment
  alias Ehos.Repo
  alias Ehos.SignIn.Client

  @impl true
  def fetch(client_id) when is_binary(client_id) do
    with [application, environment] <- String.split(client_id, "/"),
         %Deployment{client_key: %{} = key} <- active(application, environment) do
      {:ok, client(application, environment, key)}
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
            not is_nil(fragment("?->'signIn'", d.spec)),
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  defp client(application, environment, key) do
    domain = URI.parse(Credentials.issuer()).host
    address = "https://#{application}.#{environment}.#{domain}"
    own = "#{application}/#{environment}"

    %Client{
      client_id: own,
      redirect_uri: address <> "/auth/ehos/callback",
      post_logout_redirect_uri: address <> "/",
      jwks: %{"keys" => [key]},
      own: own,
      resources: %{address => own}
    }
  end
end
