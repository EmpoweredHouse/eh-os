defmodule Ehos.SignIn.Client do
  @moduledoc """
  A client of EHOS's provider: one workload in one environment that signs people in (D-64), as
  its manifest declares `sign_in` (D-69), or reads the people as itself, as it asks
  `needs.people: read` (D-81), or both.

  - `client_id` is `<workload>/<environment>`;
  - `redirect_uri` is the one address a sign-in returns to, `https://<address EHOS assigned the
    workload>/auth/ehos/callback`, compared as an exact string;
  - `post_logout_redirect_uri` is where a sign-out returns, derived from the same address;
  - `jwks` holds the public key the client signs its assertions with (`private_key_jwt`);
  - `own` is the audience of the workload's own application, `<application>/<environment>`, or
    `nil` for a workload that is no application's;
  - `resources` maps each address a request may name as `resource` (RFC 8707) to the audience EHOS
    issues a credential for there: the client's own application, and the applications it may get
    credentials for (D-64, *Which applications a client may get credentials for*);
  - `grant_types` are those its deployment allows (D-81): `authorization_code` and
    `refresh_token` when it signs people in, `client_credentials` when it reads the people;
  - `workload` is its application's and environment's ids, `{application_id, environment_id}`,
    for a client that reads the people, whose workload takes its credential.

  A client that signs nobody in has no addresses: `redirect_uri` and `post_logout_redirect_uri`
  are nil, and `resources` is empty.
  """

  @sign_in ["authorization_code", "refresh_token"]

  @enforce_keys [:client_id, :redirect_uri, :post_logout_redirect_uri, :jwks, :own, :resources]
  defstruct @enforce_keys ++ [grant_types: @sign_in, workload: nil]

  @type t :: %__MODULE__{
          client_id: String.t(),
          redirect_uri: String.t() | nil,
          post_logout_redirect_uri: String.t() | nil,
          jwks: map(),
          own: String.t() | nil,
          resources: %{String.t() => String.t()},
          grant_types: [String.t()],
          workload: {Ecto.UUID.t(), Ecto.UUID.t()} | nil
        }

  @doc "The grant types of a client that signs people in."
  @spec sign_in_grants() :: [String.t()]
  def sign_in_grants, do: @sign_in

  @doc "Whether the client signs people in: its deployment declares `sign_in` (D-69)."
  @spec signs_in?(t()) :: boolean()
  def signs_in?(%__MODULE__{grant_types: grant_types}), do: "authorization_code" in grant_types

  @doc "Whether the client's workload reads the people as itself: it asks for them (D-81)."
  @spec reads_people?(t()) :: boolean()
  def reads_people?(%__MODULE__{grant_types: grant_types, workload: {_, _}}),
    do: "client_credentials" in grant_types

  def reads_people?(%__MODULE__{}), do: false
end
