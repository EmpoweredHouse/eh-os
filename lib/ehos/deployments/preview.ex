defmodule Ehos.Deployments.Preview do
  @moduledoc false

  # What deploying a manifest to an environment would do, for a person to confirm (D-52, D-53,
  # D-54): it decides nothing. Its callers name Ehos.Deployments.

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Assistants
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.{Checks, Fit, Reads, Refusal}
  alias Ehos.Environments.Environment
  alias Ehos.Mailer.Relay, as: MailRelay
  alias Ehos.People.Agreements, as: PeopleAgreements
  alias Ehos.People.Parts
  alias Ehos.Services.Agreements

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  @spec preview(Scope.t() | nil, Environment.t(), binary(), Ehos.Deployments.preview_opts()) ::
          {:ok, Ehos.Deployments.preview()}
          | {:error, :forbidden | :promotion_required}
          | {:error, [String.t()]}
  def preview(scope, %Environment{} = environment, document, opts \\ [])
      when is_binary(document) do
    about = %{"environment" => environment.name}

    with :ok <- Checks.deploys_there(scope, environment, "deployment.preview"),
         :ok <- Checks.not_production(scope, environment, about, "deployment.preview"),
         {:ok, parsed} <- Checks.deployable(Manifest.parse(document)) do
      application = Applications.get_application_by_name(parsed.manifest.application)
      at = Checks.authority_scope(application, environment)

      if Authority.allowed?(Scope.principal(scope), @deploy, at) do
        {:ok, build(scope, environment, application, parsed, at, opts)}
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

  defp build(scope, environment, application, parsed, at, opts) do
    in_force = application && Applications.version_in_force(application, environment)
    authority = Applications.authority_change(in_force, parsed.authority_digest)
    from = in_force && ManifestVersion.authority(in_force)

    # D-214 (#2259, #2466): read before what the document opens is compared, so a deployment
    # decided between the two reads is one decided after the deployment bound, and the
    # confirmation is refused when it carries another document.
    {in_force_deployment, assistant_in_force} =
      (application && Reads.assistant_in_force(application.id, environment.id)) || {nil, nil}

    {opened, assistant_refusals, assistant_read} =
      assistant(environment, application, parsed, opts[:assistant], opts[:assistant_document_id])

    diff = %{Applications.diff(from, parsed.authority) | capabilities_opened: opened}
    register_needed = Checks.registers?(authority, opened)
    register_held = Authority.allowed?(Scope.principal(scope), @register, at)
    runtime = parsed.manifest.runtime
    needs = Checks.needs(environment, parsed.manifest.application, runtime)
    {room, whose} = Fit.room(environment, application, runtime)

    %{
      application: parsed.manifest.application,
      known: application != nil,
      kind: Manifest.kind(parsed.manifest),
      environment: environment,
      digest: parsed.digest,
      authority_digest: parsed.authority_digest,
      in_force: in_force && in_force.digest,
      assistant_in_force: assistant_in_force,
      in_force_deployment: in_force_deployment,
      authority: authority,
      diff: diff,
      assistant_read: assistant_read,
      described: Applications.described_diff(from, parsed.authority),
      register: %{needed: register_needed, held: register_held},
      needs: Enum.map(needs, &Map.delete(&1, :resolved)),
      egress:
        runtime.egress
        |> Checks.sorted_egress()
        |> Enum.map(&Map.from_struct/1)
        |> MailRelay.mark(),
      sign_in_names: sign_in_names(runtime),
      people: people(environment, application, runtime),
      mail:
        runtime.mail &&
          %{Map.from_struct(runtime.mail) | reply_domains: Enum.sort(runtime.mail.reply_domains)},
      compute: runtime.compute && Map.from_struct(runtime.compute),
      # D-175: the utility services it asks for, by name; it reaches one only while a service
      # agreement for it holds there.
      services: Enum.map(runtime.services, & &1.name),
      # D-175: the hosts outside that it reaches through each utility service it starts to ask for.
      services_hosts:
        Agreements.hosts_started(environment, application, Enum.map(runtime.services, & &1.name)),
      room: %{fits: room == [], whose: whose},
      refusals:
        refusals(environment, application, parsed, needs, room) ++
          assistant_refusals ++ registers(environment, authority, opened, register_held)
    }
  end

  # D-52, D-214: why the deployment would also need ehos.application.register, as its decision
  # asks: for another authority, for what its assistant document opens, or for both.
  defp registers(_environment, _authority, _opened, true), do: []
  defp registers(_environment, "unchanged", [], false), do: []

  defp registers(environment, "changed", [], false),
    do: [
      "it changes the authority of the application in #{environment.name}, which also needs " <>
        "#{@register} there"
    ]

  defp registers(environment, "changed", opened, false),
    do: [
      "it changes the authority of the application in #{environment.name}, and opens " <>
        "capabilities to an assistant there (#{Enum.join(opened, ", ")}), which also " <>
        "needs #{@register} there"
    ]

  defp registers(environment, _unchanged, opened, false),
    do: [
      "it opens capabilities to an assistant in #{environment.name} " <>
        "(#{Enum.join(opened, ", ")}), which also needs #{@register} there"
    ]

  # D-214: what the assistant document opens that one that may be in force hides, read as the deployment
  # reads it, from its bytes or, for a build, as it was kept; one refused opens nothing, and its
  # reasons say why the deployment would be refused. The third element says whether there was one
  # to read.
  defp assistant(_environment, _application, _parsed, nil, nil), do: {[], [], false}

  defp assistant(environment, application, _parsed, nil, id),
    do: {Checks.assistant_opened(application, environment, Assistants.document(id)), [], true}

  defp assistant(environment, application, parsed, bytes, _document) do
    case Checks.read_assistant(parsed, bytes) do
      {:ok, kept} -> {Checks.assistant_opened(application, environment, kept.document), [], true}
      {:error, reasons} -> {[], reasons, true}
    end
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

    kind(application, parsed) ++
      services(environment, runtime) ++
      callers_served(environment, application, runtime) ++
      for(%{need: need, binding: {:refused, reason}} <- needs, do: "needs.#{need}: #{reason}") ++
      naming ++
      Checks.unresolved_secrets(application, environment, runtime) ++ room
  end

  # D-175: a manifest of the other kind than the one its name was registered as.
  defp kind(application, parsed) do
    case Applications.same_kind(application, parsed) do
      :ok -> []
      {:error, reasons} -> reasons
    end
  end

  # D-175: a utility service it asks for that has no active deployment in its production environment.
  defp services(environment, runtime) do
    case Checks.services_deployed(environment, runtime) do
      :ok -> []
      {:error, reasons} -> reasons
    end
  end

  # #1614: a utility service that would serve nothing while applications call it there.
  defp callers_served(environment, application, runtime) do
    case Checks.serves_its_callers(environment, application, runtime) do
      :ok -> []
      {:error, reasons} -> reasons
    end
  end

  @spec refusals(Environment.t(), Application.t(), Manifest.parsed()) :: [String.t()]
  def refusals(%Environment{} = environment, %Application{} = application, parsed) do
    needs = Checks.needs(environment, parsed.manifest.application, parsed.manifest.runtime)

    {room, _whose} = Fit.room(environment, application, parsed.manifest.runtime)
    refusals(environment, application, parsed, needs, room)
  end

  # D-70: the other applications the manifest's sign_in names, sorted, or nil when it declares
  # none; Ehos.Review says what each is to the deployments in force and to their agreements.
  defp sign_in_names(%EhosYaml{sign_in: nil}), do: nil

  defp sign_in_names(%EhosYaml{sign_in: %EhosYaml.SignIn{applications: names}}),
    do: Enum.sort(names)

  # D-81, D-259: what the deployment asks of the people, against the deployments in force there,
  # which the authority digest does not show: needs.people is not part of a manifest's authority.
  # An application EHOS does not know yet has no deployment there, so nothing asks or reads.
  defp people(_environment, nil, %EhosYaml{people: people}),
    do: people(people, %{asked: nil, read?: false})

  defp people(environment, application, %EhosYaml{people: people}) do
    people(people, %{
      asked: PeopleAgreements.asked(application.id, environment.id),
      read?: PeopleAgreements.asks_for_everyone?(application.id, environment.id)
    })
  end

  defp people(nil, %{asked: nil}), do: nil
  defp people(nil, _in_force), do: %{removes: true}

  defp people(people, in_force) do
    parts = Parts.of_needs(people)
    added = Parts.added(parts, in_force.asked)
    asks = parts |> Parts.to_map() |> Map.put(:added, added)

    # EHOS answers only `people: read` so far: a deployment that asks in parts stops what reads
    # now, and one that asks `read` over it adds the reading.
    case {people, in_force.read?} do
      {:read, reads?} -> Map.put(asks, :adds, added != [] or not reads?)
      {_in_parts, true} -> Map.put(asks, :removes, true)
      {_in_parts, false} -> Map.put(asks, :adds, added != [])
    end
  end
end
