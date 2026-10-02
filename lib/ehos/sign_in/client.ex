defmodule Ehos.SignIn.Client do
  @moduledoc """
  A client of sign-in: one workload that signs people in, in one environment (D-64): one whose
  manifest declares `sign_in` (D-69).

  - `client_id` is `<workload>/<environment>`;
  - `redirect_uri` is the one address a sign-in returns to, `https://<address EHOS assigned the
    workload>/auth/ehos/callback`, compared as an exact string;
  - `post_logout_redirect_uri` is where a sign-out returns, derived from the same address;
  - `jwks` holds the public key the client signs its assertions with (`private_key_jwt`);
  - `own` is the audience of the workload's own application, `<application>/<environment>`, or
    `nil` for a workload that is no application's;
  - `resources` maps each address a request may name as `resource` (RFC 8707) to the audience EHOS
    issues a credential for there: the client's own application, and the applications it may get
    credentials for (D-64, *Which applications a client may get credentials for*).
  """

  @enforce_keys [:client_id, :redirect_uri, :post_logout_redirect_uri, :jwks, :own, :resources]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          client_id: String.t(),
          redirect_uri: String.t(),
          post_logout_redirect_uri: String.t(),
          jwks: map(),
          own: String.t() | nil,
          resources: %{String.t() => String.t()}
        }
end
