defmodule Ehos.Promotions.WaitingMail do
  @moduledoc """
  The mail a promotion sends, once it is requested, to the people it waits for (D-151), so a
  process owner learns of it without opening the console.

  It goes to whoever `Ehos.Promotions.waiting/1` would list it for, but its requester, and only to
  the nearest of them: those who hold `ehos.release.approve` on the application or its
  environment; the holders at the whole platform instead, only when nobody nearer may approve it,
  the requester included. Who they are is worked out, and each message sent, off the caller's
  process, after the request committed: a query or a message that fails is logged and changes
  nothing. An installation that sends no mail (D-36) sends none of these.
  """

  require Logger

  alias Ehos.Accounts.{Person, PersonNotifier, Scope}
  alias Ehos.Authority
  alias Ehos.Mailer
  alias Ehos.Promotions
  alias Ehos.Promotions.Promotion
  alias Ehos.Repo

  @approve "ehos.release.approve"

  @doc """
  Mails the people `promotion` waits for, `recipients/1`, off the caller's process, and returns at
  once: whether a message reached anyone decides nothing.
  """
  @spec mail(Promotion.t()) :: :ok
  def mail(%Promotion{} = promotion) do
    if Mailer.enabled?() do
      case Task.Supervisor.start_child(__MODULE__, fn -> mailed(promotion) end) do
        {:ok, _task} ->
          :ok

        # At its bound: the promotion still waits in each one's list, and the log says so.
        {:error, reason} ->
          Logger.warning("did not mail promotion #{promotion.id}: #{inspect(reason)}")
      end
    end

    :ok
  end

  defp mailed(promotion) do
    # Swoosh's test adapter hands each message to every process in `$callers`, and the database's
    # sandbox finds its owner there: the outermost alone, not a page that asked, which follows
    # messages of its own. Nothing else reads it.
    Process.put(:"$callers", Enum.take(Process.get(:"$callers", []), -1))

    case recipients(promotion) do
      [] -> :ok
      people -> deliver(people, promotion)
    end
  end

  defp deliver(people, promotion) do
    %Promotion{application: application, environment: environment} =
      promotion = Repo.preload(promotion, [:application, :environment])

    it = {application, environment, Repo.get(Person, promotion.requested_by_id)}
    url = review_url(application.name, promotion.id)

    # Each on its own: one that raises leaves the others to be sent. PersonNotifier logs a refusal.
    for person <- people do
      try do
        PersonNotifier.deliver_promotion_waiting(person, it, url)
      rescue
        exception ->
          Logger.error(
            "could not mail promotion #{promotion.id}: #{Exception.message(exception)}"
          )
      end
    end
  end

  @doc """
  The people `promotion` waits for, by `Ehos.Promotions.waiting/1`'s rule, but its requester,
  anyone who may not open the console and anyone who has never signed in. Of them, those who hold
  `ehos.release.approve` on the application or its environment; the holders at the whole platform
  only when nobody holds it nearer and may approve it, the requester included. Ordered by address.
  """
  @spec recipients(Promotion.t()) :: [Person.t()]
  def recipients(%Promotion{} = promotion) do
    at = {:application, promotion.application_id, promotion.environment_id}

    # Who may approve it, the requester among them unless four eyes leaves them out.
    approvers =
      for {person, [nearest | _]} <- Authority.people_holding(@approve, at),
          waits_for?(person, promotion),
          do: {person, nearest != :platform}

    near? = Enum.any?(approvers, fn {_person, near} -> near end)

    approvers
    |> Enum.filter(fn {person, near} ->
      near == near? and person.id != promotion.requested_by_id and mailable?(person)
    end)
    |> Enum.map(fn {person, _near} -> person end)
    |> Enum.sort_by(& &1.email)
  end

  # An address is confirmed when its person first signs in; an invitation's alone is not.
  defp mailable?(person), do: not is_nil(person.confirmed_at) and Authority.console?(person)

  defp waits_for?(person, promotion),
    do:
      person |> Scope.for_person() |> Promotions.waiting() |> Enum.any?(&(&1.id == promotion.id))

  @doc """
  The review of the promotion `id` of the application `name`, in the console; a test holds it to
  the router.
  """
  @spec review_url(String.t(), Ecto.UUID.t()) :: String.t()
  def review_url(name, id),
    do: "#{Ehos.Installation.description().console}/applications/#{name}/promotions/#{id}"
end
