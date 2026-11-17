defmodule Ehos.Audit.NewerDatabaseLog do
  @moduledoc """
  Keeps a console page's form out of EHOS's logs while an upgrade rolls out.

  A decision that a pod of the release before refuses raises `Ehos.Audit.NewerDatabase` inside a
  console page's process, which then stops and is mounted again (`EhosWeb.UpgradeInProgress`).
  The report of that stop holds the page's last event, with the form's fields, and its assigns,
  and `:filter_parameters` does not apply to it. This primary filter of `:logger` puts one line in
  the place of a process's report of its stop whose reason is that refusal, so an address typed
  into a form is not written to the logs for the minutes of a rollout. It runs before Elixir's
  translator, which `:logger` adds first, so it reads the report as the process made it. Any other
  event passes as it is, a refused request of EHOS's API included, whose log holds no form.
  """

  alias Ehos.Audit.NewerDatabase

  @id :ehos_newer_database

  @line "A console page stopped: an upgrade of EHOS is in progress, and this server runs the " <>
          "earlier version, so it made no change."

  @doc "Adds the filter to `:logger`'s primary configuration, once."
  @spec add() :: :ok
  def add do
    case :logger.add_primary_filter(@id, {&filter/2, []}) do
      :ok -> :ok
      {:error, {:already_exist, @id}} -> :ok
    end
  end

  @doc """
  The log event as it goes on: one line in the place of a report of a stop whose reason is the
  refusal, or `:ignore`, which leaves the event to the other filters.
  """
  @spec filter(:logger.log_event(), term()) :: :logger.filter_return()
  def filter(%{msg: msg} = event, _arg),
    do: if(reported?(msg), do: %{event | msg: {:string, @line}}, else: :ignore)

  # A GenServer's report of its stop, as LiveView's channel process makes, and proc_lib's report of
  # the same crash.
  defp reported?({:report, %{label: {:gen_server, :terminate}, reason: reason}}),
    do: refusal?(reason)

  defp reported?({:report, %{label: {:proc_lib, :crash}, report: [crashed | _linked]}})
       when is_list(crashed) do
    case Keyword.get(crashed, :error_info) do
      {_kind, reason, _stacktrace} -> refusal?(reason)
      _other -> false
    end
  end

  defp reported?(_msg), do: false

  defp refusal?(%NewerDatabase{}), do: true
  defp refusal?({%NewerDatabase{}, _stacktrace}), do: true
  defp refusal?(_reason), do: false
end
