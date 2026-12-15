defmodule EhosWeb.Home do
  @moduledoc """
  Reads what Home shows a person (D-223): "For you", what waits for their decision, and "Your
  applications", those in which they hold a role. Each row is one the person may see: the
  contexts filter each read by the person's own roles.

  "For you" holds the promotions that wait for the person's approval (D-105), and the agreements to
  hosts outside the installation that wait for the application's side (D-175, D-188). Its page in
  full is `/promotions`, `EhosWeb.WaitingPromotionsLive`, where each agreement is given or
  withdrawn. After the decisions, it holds the deployments that failed in the person's
  applications, until a later one succeeds there (`Ehos.Deployments.failed_lately/2`), and the
  ephemeral environments of those applications in the last quarter of their life, with Extend
  (`Ehos.Environments.ending_soon/3`).
  """

  use EhosWeb, :verified_routes

  alias Ehos.Accounts.Scope
  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Environments
  alias Ehos.Promotions
  alias Ehos.RoleBindings
  alias Ehos.Services.Agreements, as: ServiceAgreements
  alias Ehos.TemplateEntries
  alias EhosWeb.ApplicationLive.Format
  alias EhosWeb.Authorize

  @typedoc """
  One row of "For you": its DOM id, its kind and the kind's words, what waits, a second line, where
  to go, and the button's words.
  """
  @type waiting :: %{
          id: String.t(),
          kind: :decision | :failure | :ending,
          label: String.t(),
          what: String.t(),
          detail: String.t(),
          to: String.t(),
          action: String.t()
        }

  @typedoc """
  One row of "Your applications": the application, the roles the person holds in it, where they
  hold them, what runs in production, its open previews and its last deployment
  (`Ehos.Deployments.facts/2`), and the address of its page when the person may open one of its
  tabs.
  """
  @type application :: %{
          name: String.t(),
          roles: [String.t()],
          where: [String.t()],
          facts: %{in_production: String.t(), previews: String.t(), last_deployed: String.t()},
          to: String.t() | nil
        }

  @typedoc """
  What Home shows: the decisions that wait for the person, the failed deployments and the ephemeral
  environments that end soon, which "For you" lists after them, and "Your applications".
  """
  @type t :: %{
          decisions: [waiting()],
          failures: [waiting()],
          ending: [waiting()],
          your_applications: [application()]
        }

  @doc """
  What Home shows `scope`'s person, from one read of their role bindings: the decisions that wait
  for them, promotions first, then agreements to hosts; the deployments that failed in the
  applications in which they hold a role; the ephemeral environments of those applications that
  end soon; and those applications. `held` is
  what the person holds (`Ehos.Authority.held/1`), to link only an application whose page they may
  open.
  """
  @spec read(Scope.t() | nil, Authority.held()) :: t()
  def read(scope, held) do
    bindings = own_bindings(scope)
    application_ids = for listed <- bindings, uniq: true, do: listed.binding.application_id

    %{
      decisions:
        Enum.map(
          promotions(scope) ++ service_sides(scope) ++ entry_sides(scope),
          &Map.merge(&1, %{kind: :decision, label: "Decision", action: "Review"})
        ),
      failures: failures(scope, application_ids),
      ending: ending(scope, application_ids),
      your_applications:
        your_applications(bindings, held, Deployments.facts(scope, application_ids))
    }
  end

  defp failures(scope, application_ids) do
    for deployment <- Deployments.failed_lately(scope, application_ids) do
      application = deployment.application.name
      environment = deployment.environment.name

      %{
        id: "for-you-failure-#{deployment.id}",
        kind: :failure,
        label: "Failed deployment",
        what: "The deployment of #{application} failed in #{environment}",
        detail: "Failed #{Format.at(deployment.updated_at)}. It stays here until one succeeds.",
        to: ~p"/applications/#{application}/environments/#{environment}",
        action: "Open"
      }
    end
  end

  defp ending(scope, application_ids) do
    now = Ehos.Clock.current().utc_now()

    for environment <- Environments.ending_soon(scope, application_ids, now) do
      %{
        id: "for-you-ending-#{environment.id}",
        kind: :ending,
        label: "Ends soon",
        what:
          "The ephemeral environment #{environment.name} of #{environment.application.name} " <>
            "ends in #{time_left(DateTime.diff(environment.expires_at, now))}",
        detail: "It ends #{Format.at(environment.expires_at)}. Extend it to keep it.",
        to: ~p"/installation/environments/#{environment.name}",
        action: "Extend"
      }
    end
  end

  # The time left, rounded down: minutes under an hour, hours under 2 days, then days.
  defp time_left(seconds) when seconds >= 2 * 86_400, do: count(div(seconds, 86_400), "day")
  defp time_left(seconds) when seconds >= 3_600, do: count(div(seconds, 3_600), "hour")
  defp time_left(seconds), do: count(max(div(seconds, 60), 1), "minute")

  defp count(1, unit), do: "1 #{unit}"
  defp count(n, unit), do: "#{n} #{unit}s"

  defp promotions(scope) do
    for promotion <- Promotions.waiting(scope) do
      %{
        id: "for-you-promotion-#{promotion.id}",
        what: "Promote #{promotion.application.name} to #{promotion.environment.name}",
        detail:
          "Asked #{Format.at(promotion.inserted_at)}. " <>
            "Tried in #{promotion.candidate.environment.name}.",
        to: ~p"/applications/#{promotion.application.name}/promotions/#{promotion.id}"
      }
    end
  end

  defp service_sides(scope) do
    for side <- ServiceAgreements.for_approver(scope), side.application_side == :waiting do
      %{
        id: "for-you-service-#{side.environment.id}-#{side.application_id}-#{side.service_id}",
        what: "Let #{side.application} reach the hosts of #{side.service}",
        detail: "In #{side.environment.name}: #{Enum.join(side.hosts, ", ")}.",
        to: ~p"/promotions"
      }
    end
  end

  defp entry_sides(scope) do
    for placed <- TemplateEntries.service_entries_for_approver(scope),
        placed.listed.hosts != [] and placed.listed.application_side == :waiting do
      %{
        id: "for-you-entry-#{placed.listed.entry.id}",
        what: "Let the previews of #{placed.application} use #{placed.listed.service}",
        detail:
          "From the environment template #{placed.template.name}: " <>
            "#{Enum.join(placed.listed.hosts, ", ")}.",
        to: ~p"/promotions"
      }
    end
  end

  # The applications in which the person holds a role of their own, by name, with the roles and
  # where they hold them.
  defp your_applications(bindings, held, facts) do
    bindings
    |> Enum.group_by(& &1.binding.application.name)
    |> Enum.sort_by(fn {name, _held} -> name end)
    |> Enum.map(fn {name, [first | _] = listed} ->
      application = first.binding.application

      %{
        name: name,
        roles: listed |> Enum.map(& &1.binding.role) |> Enum.uniq() |> Enum.sort(),
        where: where(listed),
        facts: Format.facts(Map.fetch!(facts, application.id)),
        to:
          if(Authorize.permits?(held, EhosWeb.ApplicationLive.__authorize__(), application),
            do: ~p"/applications/#{name}"
          )
      }
    end)
  end

  defp own_bindings(scope) do
    scope
    |> RoleBindings.list_own_bindings()
    # A role the application's manifest no longer declares grants nothing (`gone?`).
    |> Enum.filter(
      &(&1.kind == :person and not is_nil(&1.binding.application_id) and not &1.gone?)
    )
  end

  # Each environment by name; a role held at the application holds in each of them.
  defp where(listed) do
    listed
    |> Enum.map(fn
      %{binding: %{environment: nil}} -> "every environment"
      %{binding: %{environment: environment}} -> environment.name
    end)
    |> Enum.uniq()
    |> Enum.sort_by(&{&1 != "every environment", &1})
  end
end
