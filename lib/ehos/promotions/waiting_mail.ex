defmodule Ehos.Promotions.WaitingMail do
  @moduledoc """
  The mail a promotion sends, once it is requested, to the people it waits for (D-151), so a
  process owner learns of it without opening the console.

  It goes to whoever `Ehos.Promotions.waiting/1` would list it for, never its requester, the
  nearest first: those who hold `ehos.release.approve` on the application or its environment, and
  only when none does, those who hold it at the whole platform. Each message is sent off the
  caller's process, after the request committed, and one that fails is logged by
  `Ehos.Accounts.PersonNotifier` and changes nothing. An installation that sends no mail (D-36)
  sends none of these.
  """

  alias Ehos.Accounts.{Person, PersonNotifier, Scope}
  alias Ehos.Authority
  alias Ehos.Mailer
  alias Ehos.Promotions
  alias Ehos.Promotions.Promotion
  alias Ehos.Repo

  @approve "ehos.release.approve"

  @doc """
  Mails the people `promotion` waits for, `recipients/1`, off the caller's process. Returns at
  once: whether a message reached anyone decides nothing.
  """
  @spec mail(Promotion.t()) :: :ok
  def mail(%Promotion{} = promotion) do
    with true <- Mailer.enabled?(),
         [_ | _] = people <- recipients(promotion) do
      %Promotion{application: application, environment: environment} =
        promotion = Repo.preload(promotion, [:application, :environment])

      requester = Repo.get(Person, promotion.requested_by_id)
      url = review_url(application.name, promotion.id)

      # At its bound the messages are not sent: the promotion still waits in each one's list.
      _started =
        Task.Supervisor.start_child(__MODULE__, fn ->
          # Swoosh's test adapter hands each message to every process in `$callers`: only the
          # outermost, not a page that asked, which follows messages of its own.
          Process.put(:"$callers", Enum.take(Process.get(:"$callers", []), -1))

          for person <- people,
              do:
                PersonNotifier.deliver_promotion_waiting(
                  person,
                  {application, environment, requester},
                  url
                )
        end)
    end

    :ok
  end

  @doc """
  The people `promotion` waits for, by `Ehos.Promotions.waiting/1`'s rule, but its requester and
  anyone who may not open the console; of them, those who hold `ehos.release.approve` on the
  application or its environment, or, when none does, all of them. Ordered by address.
  """
  @spec recipients(Promotion.t()) :: [Person.t()]
  def recipients(%Promotion{} = promotion) do
    at = {:application, promotion.application_id, promotion.environment_id}

    waiting_for =
      for {person, [nearest | _]} <- Authority.people_holding(@approve, at),
          person.id != promotion.requested_by_id,
          Authority.console?(person),
          waits_for?(person, promotion),
          do: {person, nearest != :platform}

    near = for {person, true} <- waiting_for, do: person
    people = if near == [], do: Enum.map(waiting_for, &elem(&1, 0)), else: near
    Enum.sort_by(people, & &1.email)
  end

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
