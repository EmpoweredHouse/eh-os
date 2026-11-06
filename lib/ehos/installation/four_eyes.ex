defmodule Ehos.Installation.FourEyes do
  @moduledoc """
  Four eyes on promotions, the installation's setting (D-105, D-128): read from the environment
  at boot, enforced through `Ehos.Installation.Settings`, and recorded in the audit record when a
  server starts with a value other than the last one recorded (#749). `Ehos.Installation` holds
  the API; each function here is documented there.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  # #749: how long recording four eyes waits for its lock and its queries, at a server's start.
  @record_timeout :timer.seconds(10)

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Installation.Settings
  alias Ehos.Repo

  @doc "The four eyes `Ehos.Installation.from_env!/1` reads, `EHOS_PROMOTION_FOUR_EYES`."
  @spec from_env!(%{String.t() => String.t()}) :: boolean()
  def from_env!(env) do
    case env["EHOS_PROMOTION_FOUR_EYES"] do
      nil ->
        false

      "true" ->
        true

      "false" ->
        false

      _other ->
        raise ArgumentError, "EHOS_PROMOTION_FOUR_EYES must be true or false"
    end
  end

  @doc "`Ehos.Installation.four_eyes?/0`: whether four eyes holds."
  @spec four_eyes?() :: boolean()
  def four_eyes?, do: Settings.current().four_eyes?()

  @doc "`Ehos.Installation.record_four_eyes/0`: records the four eyes when they changed."
  @spec record_four_eyes() :: {:unchanged, boolean()} | {:changed, boolean(), boolean() | nil}
  def record_four_eyes do
    {:ok, recorded} =
      Repo.transact(
        fn ->
          _ =
            Repo.query!(
              "SELECT pg_advisory_xact_lock(hashtext('ehos.installation'), hashtext('four_eyes'))",
              [],
              timeout: @record_timeout
            )

          current = four_eyes?()

          case last_setting() do
            %Audit.Event{details: %{"four_eyes" => ^current}} ->
              {:ok, {:unchanged, current}}

            last ->
              was = last && last.details["four_eyes"]

              _recorded =
                Audit.allowed!(Scope.governance(), "installation.four_eyes",
                  details: %{"four_eyes" => current, "was" => was}
                )

              {:ok, {:changed, current, was}}
          end
        end,
        timeout: @record_timeout
      )

    recorded
  end

  @doc "`Ehos.Installation.record_four_eyes_at_start/2`: `record_four_eyes/0` as a server starts."
  @spec record_four_eyes_at_start(pos_integer(), non_neg_integer()) :: :ok | :gave_up
  def record_four_eyes_at_start(attempts, interval) do
    case record_four_eyes() do
      {:unchanged, current} ->
        Logger.info("Four eyes on promotions: #{on_off(current)}")

      {:changed, current, nil} ->
        Logger.info("Four eyes on promotions: #{on_off(current)}, recorded for the first time")

      {:changed, current, was} ->
        Logger.info(
          "Four eyes on promotions: #{on_off(current)}, recorded as changed from #{on_off(was)}"
        )
    end
  rescue
    exception in [DBConnection.ConnectionError, Postgrex.Error] ->
      if attempts > 1 do
        Process.sleep(interval)
        record_four_eyes_at_start(attempts - 1, interval)
      else
        Logger.error(
          "Four eyes on promotions were not recorded: #{Exception.message(exception)}. " <>
            "The next start records them."
        )

        :gave_up
      end
  end

  defp on_off(true), do: "on"
  defp on_off(false), do: "off"

  @doc "`Ehos.Installation.four_eyes/0`: the installation's four eyes, and since when."
  @spec four_eyes() :: %{on: boolean(), since: DateTime.t() | nil}
  def four_eyes do
    current = four_eyes?()

    since =
      case last_setting() do
        %Audit.Event{details: %{"four_eyes" => ^current, "was" => was}, occurred_at: at}
        when is_boolean(was) ->
          at

        _other ->
          nil
      end

    %{on: current, since: since}
  end

  # Recorded by the governance plane only: no person's or workload's decision is one of these.
  # priv/repo/migrations/20261020120000 indexes it.
  defp last_setting do
    Repo.one(
      from e in Audit.Event,
        where:
          e.action == "installation.four_eyes" and e.outcome == :allowed and
            e.via == :governance and is_nil(e.actor_id),
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: 1
    )
  end
end
