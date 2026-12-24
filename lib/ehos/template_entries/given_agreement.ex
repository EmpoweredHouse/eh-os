defmodule Ehos.TemplateEntries.GivenAgreement do
  @moduledoc """
  The people agreement an ephemeral environment gets from its environment template's standing
  agreement for its application, when a person puts in force there a version that asks to read the
  people (D-161, rules 6 and 7).

  First a read without a lock, which only decides to do nothing: a deployment made through a
  deployment identity, one whose spec asks nothing of the people, an environment that is not an ephemeral one made with its template's entries, a template with no standing agreement for the
  application, or an environment where an agreement of the application is kept, given or
  withdrawn. None of these takes D-47's lock, which every sign-in and every deployment waits for.

  Then one transaction, which calls nothing outside the database:

  1. D-47's lock, before the setter's authority is read, so an unbinding of it either committed
     first and is seen, or waits until this commits; then the environment's row, `FOR UPDATE`,
     which a withdrawal takes shared, so a withdrawal either committed first and is seen, or waits.
  2. The same conditions, read again; the setter still holds `ehos.people.manage` at the whole
     platform and is not disabled.
  3. One row, agreed by the setter, with both parts of the template's agreement (D-259), which
     what the deployment asks bounds, and the template as its origin; and one row of the audit
     record naming the template and the setter; a setter who lost the authority is recorded as a
     refusal, and nothing is given.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template, TemplatePeopleAgreement}
  alias Ehos.People.{Agreement, Agreements, Parts}
  alias Ehos.Repo
  alias Ehos.TemplateEntries.Locks
  alias Ehos.Workloads

  @typedoc "What is read of the deployment, an `Ehos.Deployments.Deployment` that was decided."
  @type deployment :: %{
          :application_id => Ecto.UUID.t(),
          :environment_id => Ecto.UUID.t(),
          :deployed_through_id => Ecto.UUID.t() | nil,
          :spec => map() | nil,
          optional(atom()) => term()
        }

  @manage "ehos.people.manage"
  @action "people.agree_from_template"

  @doc """
  Gives the environment of `deployment` its template's standing people agreement for the
  application, as a decision of `scope`, the person who put `deployment` in force. Returns the
  agreement given, or nil when none is.
  """
  @spec people_agreement(Scope.t() | nil, deployment()) :: {:ok, Agreement.t() | nil}
  def people_agreement(scope, deployment) do
    if wanted?(scope, deployment),
      do: given(scope, deployment),
      else: {:ok, nil}
  end

  # A person: not an agent, which a scope can also carry, nor a deployment identity.
  defp wanted?(%Scope{person: %Person{}, deployment_identity: nil}, %{
         deployed_through_id: nil,
         spec: spec,
         application_id: application_id,
         environment_id: environment_id
       }) do
    Agreements.asked(spec) != nil and
      template_agrees?(application_id, environment_id) and
      not Agreements.any?(application_id, environment_id)
  end

  defp wanted?(_scope, _deployment), do: false

  defp template_agrees?(application_id, environment_id) do
    Repo.exists?(
      from e in Environment,
        join: t in TemplatePeopleAgreement,
        on: t.template_id == e.template_id and t.application_id == e.application_id,
        where:
          e.id == ^environment_id and e.application_id == ^application_id and
            e.type == :ephemeral and is_nil(e.removed_at) and e.template_entries
    )
  end

  defp given(scope, deployment) do
    Repo.transact(fn ->
      :ok = Locks.bindings_then_row()

      deployment.environment_id
      |> Environments.lock_current(:update)
      |> taking(scope, deployment)
    end)
  end

  # An ephemeral environment made before D-98 has neither an application nor a template.
  defp taking(
         %Environment{
           type: :ephemeral,
           application_id: application_id,
           template_id: template_id,
           template_entries: true
         } = environment,
         scope,
         %{application_id: application_id}
       )
       when is_binary(application_id) and is_binary(template_id) do
    standing = standing(template_id, application_id)

    if is_nil(standing) or Agreements.any?(application_id, environment.id),
      do: {:ok, nil},
      else: setter(scope, environment, standing)
  end

  defp taking(_environment, _scope, _deployment), do: {:ok, nil}

  defp standing(template_id, application_id),
    do:
      Repo.one(
        from t in TemplatePeopleAgreement,
          where: t.template_id == ^template_id and t.application_id == ^application_id,
          preload: [:template]
      )

  # D-161, rule 6: the setter's authority is read again, at the whole platform; held by a person who
  # is not disabled.
  defp setter(scope, environment, %TemplatePeopleAgreement{agreed_by_id: set_by_id} = standing) do
    holds? =
      Enum.any?(Accounts.people_holding(@manage, :platform), fn {person, _scopes} ->
        person.id == set_by_id
      end)

    agreed(holds?, scope, environment, standing)
  end

  defp agreed(true, scope, environment, %{template: template, agreed_by_id: set_by_id} = standing) do
    agreement =
      Agreements.give_from_template(environment, template.id, set_by_id, Parts.of(standing))

    _ =
      Audit.allowed!(scope, @action,
        capability: @manage,
        scope: {:application, environment.application_id, environment.id},
        subject_id: workload_id(environment),
        details: details(environment, standing)
      )

    {:ok, agreement}
  end

  defp agreed(false, scope, environment, standing) do
    _ =
      Audit.refused(scope, @action, :setter_lost_authority,
        capability: @manage,
        scope: {:application, environment.application_id, environment.id},
        details: details(environment, standing)
      )

    {:ok, nil}
  end

  # The workload the agreement is for, so its record shows it, as a people manager's agreement does.
  defp workload_id(environment) do
    case Workloads.get(environment.application_id, environment.id) do
      nil -> nil
      workload -> workload.id
    end
  end

  defp details(
         environment,
         %TemplatePeopleAgreement{template: %Template{} = template} = standing
       ) do
    %{application: application} = Repo.preload(environment, [:application])

    Map.merge(Parts.details(Parts.of(standing)), %{
      "application" => application.name,
      "environment" => environment.name,
      "template" => template.name,
      "template_id" => template.id,
      "set_by" => standing.agreed_by_id
    })
  end
end
