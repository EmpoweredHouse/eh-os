defmodule Ehos.Deployments.Preview do
  @moduledoc false

  # What deploying a manifest to an environment would do, for a person to confirm (D-52, D-53,
  # D-54): it decides nothing. Its callers name Ehos.Deployments.

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.{Checks, Deployment, Fit, Refusal}
  alias Ehos.Environments.Environment
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.Mail.Relay, as: MailRelay
  alias Ehos.Repo
  alias Ehos.SignIn.Agreements

  import Ecto.Query, only: [from: 2]

  @deploy "ehos.application.deploy"

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()
  @register "ehos.application.register"

  @spec preview(Scope.t() | nil, Environment.t(), binary()) ::
          {:ok, Ehos.Deployments.preview()}
          | {:error, :forbidden | :promotion_required}
          | {:error, [String.t()]}
  def preview(scope, %Environment{} = environment, document) when is_binary(document) do
    about = %{"environment" => environment.name}

    with :ok <- Checks.deploys_there(scope, environment, "deployment.preview"),
         :ok <- Checks.not_production(scope, environment, about, "deployment.preview"),
         {:ok, parsed} <- Checks.deployable(Manifest.parse(document)) do
      application = Applications.get_application_by_name(parsed.manifest.application)
      at = Checks.authority_scope(application, environment)

      if Authority.allowed?(Scope.principal(scope), @deploy, at) do
        {:ok, build(scope, environment, application, parsed, at)}
      else
        refuse(scope, environment, parsed, at)
      end
    end
  end

  defp refuse(scope, environment, parsed, at) do
    details = %{
      "application" => parsed.manifest.application,
      "environment" => environment.name,
      "digest" => parsed.digest
    }

    _ =
      Audit.refused(scope, "deployment.preview", :forbidden,
        capability: @deploy,
        scope: at,
        details: details
      )

    {:error, :forbidden}
  end

  defp build(scope, environment, application, parsed, at) do
    in_force = application && Applications.version_in_force(application, environment)
    authority = Applications.authority_change(in_force, parsed.authority_digest)
    from = in_force && ManifestVersion.authority(in_force)
    diff = Applications.diff(from, parsed.authority)
    register_needed = authority == "changed"
    register_held = Authority.allowed?(Scope.principal(scope), @register, at)
    runtime = parsed.manifest.runtime
    needs = Checks.needs(environment, parsed.manifest.application, runtime)
    {room, whose} = Fit.room(environment, application, runtime)

    %{
      application: parsed.manifest.application,
      known: application != nil,
      environment: environment,
      digest: parsed.digest,
      authority_digest: parsed.authority_digest,
      in_force: in_force && in_force.digest,
      authority: authority,
      diff: diff,
      described: Applications.described_diff(from, parsed.authority),
      register: %{needed: register_needed, held: register_held},
      needs: Enum.map(needs, &Map.delete(&1, :resolved)),
      egress:
        runtime.egress |> sorted_egress() |> Enum.map(&Map.from_struct/1) |> MailRelay.mark(),
      sign_in: sign_in(environment, application, runtime),
      people: people(environment, application, runtime),
      mail_in_force: application && MailAgreements.asked(application, environment),
      mail:
        runtime.mail &&
          %{Map.from_struct(runtime.mail) | reply_domains: Enum.sort(runtime.mail.reply_domains)},
      compute: runtime.compute && Map.from_struct(runtime.compute),
      room: %{fits: room == [], whose: whose},
      refusals:
        refusals(environment, application, parsed, needs, room) ++
          if(register_needed and not register_held,
            do: [
              "it puts another authority in force in #{environment.name}, which also needs " <>
                "#{@register} there"
            ],
            else: []
          )
    }
  end

  # Why the deployment would be refused, but for the authority it needs: its needs, its names, what
  # the environment keeps of the application, and its secrets.
  defp refusals(environment, application, parsed, needs, room) do
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime

    # What the decision would refuse the names or the data for, said as its record says it.
    about = %{"application" => name, "environment" => environment.name}

    # D-98: an ephemeral environment of another application refuses it, as the deployment would.
    owned =
      if Checks.its_own(environment, application) == :ok,
        do: [],
        else: [{:not_its_environment, %{}}]

    naming =
      for {reason, details} <-
            owned ++
              Checks.naming(environment, name, runtime) ++
              Checks.kept(environment, application, runtime),
          do: Refusal.sentence(reason, details, about)

    for(%{need: need, binding: {:refused, reason}} <- needs, do: "needs.#{need}: #{reason}") ++
      naming ++
      Checks.unresolved_secrets(application, environment, runtime) ++ room
  end

  @spec refusals(Environment.t(), Application.t(), Manifest.parsed()) :: [String.t()]
  def refusals(%Environment{} = environment, %Application{} = application, parsed) do
    needs = Checks.needs(environment, parsed.manifest.application, parsed.manifest.runtime)

    {room, _whose} = Fit.room(environment, application, parsed.manifest.runtime)
    refusals(environment, application, parsed, needs, room)
  end

  # D-70: what the deployment adds to sign-in, against the deployment in force there, which the
  # authority digest does not show: sign_in is not part of a manifest's authority.
  defp sign_in(_environment, _application, %EhosYaml{sign_in: nil}), do: nil

  defp sign_in(environment, application, %EhosYaml{sign_in: %EhosYaml.SignIn{applications: names}}) do
    before = application && Agreements.named(application, environment)
    agreed = if application, do: Agreements.agreed(application.id, environment.id), else: []

    %{
      adds: before == nil,
      applications:
        for name <- Enum.sort(names) do
          %{name: name, new: before == nil or name not in before, agreed: name in agreed}
        end
    }
  end

  # D-81: what the deployment asks of the people, against the deployment in force there, which the
  # authority digest does not show: needs.people is not part of a manifest's authority.
  defp people(environment, application, %EhosYaml{people: people}) do
    # An application EHOS does not know yet has no deployment there, so nothing reads.
    case {people, application != nil and reads_people?(environment, application)} do
      {:read, reads?} -> %{adds: not reads?}
      {nil, true} -> %{removes: true}
      {nil, _none} -> nil
    end
  end

  defp reads_people?(environment, application) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state in @in_force and fragment("?->>'people' = 'read'", d.spec)
    )
  end

  # D-135: the hosts are a set, shown in one order wherever they are, as the spec writes them.
  @spec sorted_egress([EhosYaml.Egress.t()]) :: [EhosYaml.Egress.t()]
  def sorted_egress(egress), do: Enum.sort_by(egress, &{&1.host, &1.port})
end
