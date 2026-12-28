defmodule Ehos.Alerts.Server do
  @moduledoc """
  One server of the governance plane, from its start to its end (D-263): its pod, when it started,
  when it last wrote that it was alive and since when it wrote so without a gap, and when it was
  asked to stop. An end outside an upgrade has `back_at`, when the server that found it started, and
  `told_at` once it needs no mail any more.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: false}
  schema "governance_servers" do
    field :pod, :string
    field :started_at, :utc_datetime_usec
    field :alive_at, :utc_datetime_usec
    field :alive_since, :utc_datetime_usec
    field :stopped_at, :utc_datetime_usec
    field :back_at, :utc_datetime_usec
    field :told_at, :utc_datetime_usec
  end
end
