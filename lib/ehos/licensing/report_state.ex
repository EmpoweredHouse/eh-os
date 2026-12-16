defmodule Ehos.Licensing.ReportState do
  @moduledoc """
  The installation's report (D-212): whether it sends the full report or only its minimum, when the
  next one is due, how many failed in a row, and the last one exactly as it was sent, with when
  and how it ended. One row.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :boolean, autogenerate: false}
  schema "licensing_report" do
    field :full, :boolean
    field :next_at, :integer
    field :failures, :integer
    field :body, :string
    field :sent_at, :integer
    field :result, :string
  end
end
