defmodule Ehos.DeploymentIdentities.GitHubLinkAttempt do
  @moduledoc """
  An attempt to link a GitHub account by signing in with GitHub (D-222), started from the console
  or from `ehosctl`, which lasts ten minutes. A person holds at most one attempt whose code was not yet sent to
  GitHub and whose `outcome` is still `nil`; one whose code was sent waits for its exchange.

  It holds hashes only: of the `state` sent to GitHub, and of the console session that took it,
  which is `nil` for an attempt `ehosctl` started until a console session of its person takes it.
  The PKCE verifier is never here; it stays in the browser's session, and the attempt keeps its
  SHA-256 (`verifier_hash`), the challenge GitHub was sent, so that the callback checks it before
  GitHub is sent the code.

  `revoke_failed` is set when the code is sent to GitHub (`exchange_started_at`), and cleared only
  once GitHub has revoked the grant. An attempt so marked is kept, past its expiry, until its
  person has seen the advice to revoke the app on GitHub (`notice_seen_at`).
  """

  use Ecto.Schema

  alias Ehos.Accounts.Person

  @type t :: %__MODULE__{}

  @typedoc "Why an attempt was refused, as D-222 names it."
  @type refusal ::
          :not_yours
          | :already_linked
          | :not_permitted
          | :denied
          | :github_unavailable
          | :no_github_app

  @outcomes [
    :linked,
    :not_yours,
    :already_linked,
    :not_permitted,
    :denied,
    :github_unavailable,
    :no_github_app
  ]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "github_link_attempts" do
    belongs_to :person, Person
    field :state_hash, :binary, redact: true
    field :session_token_hash, :binary, redact: true
    field :verifier_hash, :binary, redact: true
    field :started_by, Ecto.Enum, values: [:console, :ehosctl]
    field :exchange_started_at, :utc_datetime
    field :revoke_failed, :boolean, default: false
    field :outcome, Ecto.Enum, values: @outcomes
    field :notice_seen_at, :utc_datetime
    field :expires_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end
end
