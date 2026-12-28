defmodule Ehos.Accounts.SecondFactorMail do
  @moduledoc """
  Mails the people whom the requirement of a second factor covers and who have none, each with
  their own day (D-257): after a day is set or moved, and after a renewal of the Enterprise license
  covers people again. It sends off the caller's process and returns at once, since whether a
  message reached anyone decides nothing, and sends nothing where the installation sends no mail
  (D-36).
  """

  require Logger

  alias Ehos.Accounts
  alias Ehos.Accounts.{PersonNotifier, SecondFactorCover}
  alias Ehos.Mailer

  @doc "Mails each person the requirement covers who has no second factor."
  @spec required() :: :ok
  def required, do: start(fn -> Accounts.people_without_second_factor() end)

  @doc """
  Mails each person whom a renewal that nobody mailed yet newly covers, and who has no second
  factor. The task claims the renewals itself, so one whose task did not start waits for the next
  call; where the installation sends no mail, they are claimed here and mailed to nobody.
  """
  @spec renewed() :: :ok
  def renewed do
    if SecondFactorCover.unmailed?(), do: claimed(Mailer.enabled?())
    :ok
  end

  defp claimed(true = _mail),
    do: start(fn -> Accounts.people_newly_covered(SecondFactorCover.claim_unmailed()) end)

  defp claimed(false = _mail) do
    _claimed = SecondFactorCover.claim_unmailed()
    :ok
  end

  @doc "The process that sends the mail, which `Ehos.Application` starts."
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg),
    do:
      Supervisor.child_spec({Task.Supervisor, name: __MODULE__, max_children: 2}, id: __MODULE__)

  defp start(people) do
    if Mailer.enabled?() do
      started(Task.Supervisor.start_child(__MODULE__, fn -> mailed(people) end))
    end

    :ok
  end

  defp started({:ok, _task}), do: :ok

  defp started({:error, reason}),
    do: Logger.warning("did not mail the requirement of a second factor: #{inspect(reason)}")

  defp mailed(people) do
    # Swoosh's test adapter hands each message to every process in `$callers`, and the database's
    # sandbox finds its owner there: the outermost alone. Nothing else reads it.
    Process.put(:"$callers", Enum.take(Process.get(:"$callers", []), -1))

    # Each on its own: one that fails leaves the others to be sent. PersonNotifier logs a refusal;
    # what raised is logged by its kind alone, since its message can hold an address.
    Enum.each(people.(), &mail_one/1)
  end

  defp mail_one({person, day}) do
    _delivered = PersonNotifier.deliver_second_factor_required(person, day)
    :ok
  catch
    kind, _reason ->
      Logger.error("could not mail the requirement of a second factor: #{inspect(kind)}")
  end
end
