defmodule Ehos.Promotions.WaitingMail do
  @moduledoc """
  The mail a promotion sends, once it is requested, to the people it waits for (D-151), so a
  process owner learns of it without opening the console.

  It goes to whoever `Ehos.Promotions.waiting/1` would list it for and has signed in, but its
  requester, and only to the nearest of them: those who hold `ehos.release.approve` on the
  application or its environment; the holders at the whole platform instead, only when nobody
  nearer, the requester included, may approve it. Who they are is worked out, and each message
  sent, off the caller's process, after the request committed: a query or a message that fails is
  logged by the promotion's id and changes nothing. An installation that sends no mail (D-36)
  sends none of these.
  """

  require Logger

  alias Ehos.Accounts.{Person, PersonNotifier, Scope}
  alias Ehos.Authority
  alias Ehos.Deployments.Promotion
  alias Ehos.Mailer
  alias Ehos.Promotions
  alias Ehos.Repo

  @approve "ehos.release.approve"

  @doc """
  Mails the people `promotion` waits for, `recipients/1`, off the caller's process, and returns at
  once: whether a message reached anyone decides nothing.
  """
  @spec mail(Promotion.t()) :: :ok
  def mail(%Promotion{} = promotion) do
    if Mailer.enabled?() do
      # Four eyes is read here, on the caller's process: the installation's setting, fixed at boot,
      # which a test's stub reaches only from the processes the test started.
      four_eyes? = Promotions.four_eyes?()
      console = console()

      started(
        Task.Supervisor.start_child(__MODULE__, fn -> mailed(promotion, four_eyes?, console) end),
        promotion
      )
    end

    :ok
  end

  defp started({:ok, _task}, _promotion), do: :ok

  # At its bound: the promotion still waits in each one's list, and the log says so.
  defp started({:error, reason}, promotion),
    do: Logger.warning("did not mail promotion #{promotion.id}: #{inspect(reason)}")

  defp mailed(promotion, four_eyes?, console) do
    # Swoosh's test adapter hands each message to every process in `$callers`, and the database's
    # sandbox finds its owner there: the outermost alone, not a page that asked, which follows
    # messages of its own. Nothing else reads it.
    Process.put(:"$callers", Enum.take(Process.get(:"$callers", []), -1))

    case recipients(promotion, four_eyes?) do
      [] -> :ok
      people -> deliver(people, promotion, console)
    end
  end

  defp deliver(people, promotion, console) do
    %Promotion{application: application, environment: environment} =
      promotion = Repo.preload(promotion, [:application, :environment])

    it = {application, environment, Repo.get(Person, promotion.requested_by_id)}
    url = review_url(application.name, promotion.id, console)

    # Each on its own: one that fails leaves the others to be sent. PersonNotifier logs a refusal;
    # what raised is logged by its kind alone, since its message can hold an address.
    for person <- people do
      try do
        PersonNotifier.deliver_promotion_waiting(person, it, url)
      catch
        kind, reason ->
          Logger.error("could not mail promotion #{promotion.id}: #{failed(kind, reason)}")
      end
    end
  end

  defp failed(:error, %{__struct__: module}), do: inspect(module)
  defp failed(kind, _reason), do: inspect(kind)

  @doc """
  The people `promotion` waits for, by `Ehos.Promotions.waiting/1`'s rule, who have signed in, but
  its requester. Of them, those who hold `ehos.release.approve` on the application or its
  environment; the holders at the whole platform only when none of them, nor the requester, holds
  it nearer and may approve it. Ordered by address.
  """
  @spec recipients(Promotion.t(), boolean()) :: [Person.t()]
  def recipients(%Promotion{} = promotion, four_eyes? \\ Promotions.four_eyes?()) do
    at = {:application, promotion.application_id, promotion.environment_id}

    # Who may approve it and can be told, the requester among them unless four eyes leaves them
    # out. An address is confirmed when its person first signs in; an invitation's alone is not.
    approvers =
      for {person, [nearest | _]} <- Authority.people_holding(@approve, at),
          person.confirmed_at,
          waits_for?(person, promotion, four_eyes?),
          do: {person, nearest != :platform}

    near? = Enum.any?(approvers, fn {_person, near} -> near end)

    for {person, ^near?} <- Enum.sort_by(approvers, fn {person, _near} -> person.email end),
        person.id != promotion.requested_by_id,
        do: person
  end

  defp waits_for?(person, promotion, four_eyes?),
    do:
      person
      |> Scope.for_person()
      |> Promotions.waiting(four_eyes?)
      |> Enum.any?(&(&1.id == promotion.id))

  @doc """
  The review of the promotion `id` of the application `name`, in the console at `console`; a test
  holds it to the router.
  """
  @spec review_url(String.t(), Ecto.UUID.t(), String.t()) :: String.t()
  def review_url(name, id, console \\ console()),
    do: "#{console}/applications/#{name}/promotions/#{id}"

  defp console, do: Ehos.Installation.description().console
end
