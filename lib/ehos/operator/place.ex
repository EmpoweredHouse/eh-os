defmodule Ehos.Operator.Place do
  @moduledoc """
  Holds a binding to the place the governance plane resolved it at (D-196): the operator writes a
  password, a connection or a network rule, starts a Job, or makes a data session's role for a
  binding only where its settings name the same place as the binding's `location`.

  The check before an upgrade (D-187) does not run for a chart rendered without the cluster, an
  upgrade with `--no-hooks`, or while EHOS's database does not answer; the register then refuses
  the list, but the operator already has it. The register refuses a list that moves a resource a
  binding names, so the `location` the governance plane wrote is where the data is.

  The settings name an instance for a resource they do not list as outside. A host and the same
  host with one trailing dot are one place, as the register counts them. A `location` that is
  nil, written before it was recorded, is read as an instance's: a deployment on an instance goes
  on, and one on a database outside the installation waits until it is deployed again; its
  removal waits until the administrator of the cluster writes the place into its object, which
  the definition admits on an object that has none.

  The comparison holds against a mistake. An operator someone has taken over skips it; a
  governance plane someone has taken over can make it refuse, or agree with the settings, and
  never takes the operator beyond them.
  """

  alias Ehos.Operator.{Binding, Environment}

  @doc """
  `:ok` when `binding`'s `location` is the place `settings` give its resource, or why not, with
  the reason `ResourceMoved`.
  """
  @spec agrees(Binding.t(), Environment.t(), :deployment | :removal) ::
          :ok | {:error, String.t(), String.t()}
  def agrees(%Binding{} = binding, settings, for \\ :deployment) do
    resolved = binding.location || %{provider: :cloudnativepg}
    given = given(settings, binding.resource)

    cond do
      same?(resolved, given) -> :ok
      binding.location == nil -> undecided(binding, for)
      true -> moved(binding, resolved, given)
    end
  end

  @doc """
  `:ok` when `binding` was made outside the installation, as `settings` also say, whatever the
  host, port and database: what a teardown on a database marked gone (D-192), which drops nothing
  there, asks before it deletes the passwords in `ehos-data`.
  """
  @spec outside(Binding.t(), Environment.t()) :: :ok | {:error, String.t(), String.t()}
  def outside(%Binding{location: %{provider: :external}}, _settings), do: :ok

  def outside(%Binding{location: nil} = binding, _settings), do: undecided(binding, :removal)

  def outside(%Binding{} = binding, settings),
    do: moved(binding, binding.location, given(settings, binding.resource))

  defp given(%Environment{external_resources: external}, resource) do
    case Map.fetch(external, resource) do
      {:ok, entry} ->
        %{provider: :external, host: entry.host, port: entry.port, database: entry.database}

      :error ->
        %{provider: :cloudnativepg}
    end
  end

  defp same?(%{provider: :cloudnativepg}, %{provider: :cloudnativepg}), do: true

  defp same?(%{provider: :external} = resolved, %{provider: :external} = given),
    do:
      host(resolved.host) == host(given.host) and resolved.port == given.port and
        resolved.database == given.database

  defp same?(_resolved, _given), do: false

  defp host(host), do: String.replace_suffix(host, ".", "")

  defp moved(binding, resolved, given),
    do:
      {:error, "ResourceMoved",
       "EHOS made the data of #{binding.schema} on #{said(binding.resource, resolved)}, and " <>
         "the installation's values now give #{said(binding.resource, given)}. The operator " <>
         "makes and drops nothing there until the administrator of the installation puts the " <>
         "entry #{binding.resource} back as it was."}

  defp undecided(binding, for),
    do:
      {:error, "ResourceMoved",
       "The deployment does not say where EHOS made the data of #{binding.schema}: it was " <>
         "decided before EHOS recorded it, and the installation's values list " <>
         "#{binding.resource} as a database outside the installation. " <> way_out(for)}

  defp way_out(:deployment), do: "Deploy the application again."

  defp way_out(:removal),
    do:
      "EHOS drops nothing there until the administrator of the cluster writes the entry's " <>
        "place into the deployment's spec.data.location."

  defp said(resource, %{provider: :cloudnativepg}), do: "the instance #{resource}"

  defp said(resource, %{provider: :external} = place),
    do: "#{resource} at #{place.host}:#{place.port}, database #{place.database}"
end
