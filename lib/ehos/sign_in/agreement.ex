defmodule Ehos.SignIn.Agreement do
  @moduledoc """
  An agreement of application B's side that the pages of the client, application A's workload in
  an environment, may get credentials for B there (D-64, D-70). It is given only while A's
  deployment in force there names B in its `signIn`, and holds until it is withdrawn; it grants
  only while A names B.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "sign_in_agreements" do
    belongs_to :client_application, Application
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :agreed_by, Principal

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
