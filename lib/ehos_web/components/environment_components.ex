defmodule EhosWeb.EnvironmentComponents do
  @moduledoc """
  How the console shows what the operator reported about an environment (D-55): `Ready` as the
  one state that matters, anything else with its reason.
  """

  use Phoenix.Component

  import EhosWeb.CoreComponents, only: [badge: 1]

  @typedoc """
  What is known of an environment's object: its status, `:absent` when the cluster has none,
  `:unknown` when the cluster could not be asked, or `:pending` while it is being asked.
  """
  @type state :: Ehos.Environments.Cluster.status() | :absent | :unknown | :pending

  @doc """
  The state of the environment `name`'s object, from what `Ehos.Environments.statuses/0` answered,
  or `:pending` while it has not answered yet.
  """
  @spec state({:ok, map()} | {:error, term()} | :pending, String.t()) :: state()
  def state(:pending, _name), do: :pending
  def state({:ok, statuses}, name), do: Map.get(statuses, name, :absent)
  def state({:error, _reason}, _name), do: :unknown

  @doc "The state of one object, from what `Ehos.Environments.status/1` answered."
  @spec state({:ok, map()} | {:error, term()}) :: state()
  def state({:ok, status}), do: status
  def state({:error, :not_found}), do: :absent
  def state({:error, _reason}), do: :unknown

  @doc "The state as a badge, with the operator's reason when it is not ready."
  attr :state, :any, required: true
  attr :id, :string, default: nil

  def status_badge(assigns) do
    ~H"""
    <%= case @state do %>
      <% %{deleting: true} -> %>
        <.badge id={@id}>removing</.badge>
      <% %{ready: true} -> %>
        <.badge id={@id} kind={:accent}>ready</.badge>
      <% %{ready: false, reason: reason} -> %>
        <.badge id={@id} kind={:error} title={reason}>not ready</.badge>
      <% %{ready: :unknown} -> %>
        <.badge id={@id}>waiting for the operator</.badge>
      <% :absent -> %>
        <.badge id={@id} kind={:error}>not in the cluster</.badge>
      <% :unknown -> %>
        <.badge id={@id}>unknown</.badge>
      <% :pending -> %>
        <.badge id={@id}>checking</.badge>
    <% end %>
    """
  end
end
