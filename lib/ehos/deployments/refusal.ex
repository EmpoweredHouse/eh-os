defmodule Ehos.Deployments.Refusal do
  @moduledoc false

  # What a refusal of Ehos.Deployments says: in a sentence, with its details, or in a summary
  # without them. Its callers name Ehos.Deployments.

  alias Ehos.Deployments.Addresses

  # The reasons a clause of sentence/3 below says, as the record keeps them: as text (#1284). A
  # clause added there is added here, or an application's page says its reason by its code.
  @said ~w(forbidden unbound name_too_long host_too_long name_taken object_taken database_kept
           schema_taken binding_moved changed not_found no_room not_its_environment
           secret_unresolved image_not_allowed)a
        |> Map.new(&{Atom.to_string(&1), &1})

  # What a refusal says, from its reason, its details and what it was about: the application's
  # name and the environment's. The preview says it so from the reason, and an application's page
  # from the record, from the reason as text, whose details are what Ehos.Deployments put there;
  # anything else is said by its reason alone.
  @spec sentence(atom() | String.t(), map(), map()) :: String.t()
  def sentence(reason, details, about) when is_map_key(@said, reason),
    do: sentence(@said[reason], details, about)

  def sentence(:forbidden, %{"needs" => capability}, %{"environment" => environment})
      when is_binary(capability),
      do: "it needs #{capability} in #{environment}"

  def sentence(:unbound, %{"needs" => [_ | _] = reasons}, _about), do: Enum.join(reasons, "; ")

  def sentence(:name_too_long, %{"name" => name}, _about),
    do: "the entry's name #{name} is longer than #{Addresses.max_label_length()} characters"

  def sentence(:host_too_long, %{"host" => host}, _about),
    do: "the address #{host} is longer than #{Addresses.max_host_length()} characters"

  def sentence(:name_taken, %{"names" => [_ | _] = names, "held_by" => other}, about),
    do: "#{Enum.join(names, ", ")} is #{other}'s in #{about["environment"]}"

  def sentence(:object_taken, %{"object" => name, "held_by" => other, "held_in" => there}, _),
    do: "the object #{name} is #{other}'s in #{there}"

  def sentence(:database_kept, _details, about),
    do: "#{about["application"]} used a database in #{about["environment"]}, which stays bound"

  def sentence(:schema_taken, %{"schema" => schema}, _about),
    do: "the schema #{schema} is another binding's"

  def sentence(:binding_moved, _details, _about),
    do: "the application's binding moved while the deployment was decided"

  def sentence(:changed, %{"assistant_document_changed" => true}, about),
    do: "the current assistant document in #{about["environment"]} changed after it was shown"

  # D-EI: a promotion's approval, bound to production's export document as its review compared.
  def sentence(:changed, %{"ei_export_document_changed" => true}, about),
    do:
      "what #{about["application"]} lets out to recipients in #{about["environment"]} changed " <>
        "after it was shown"

  def sentence(:changed, _details, about),
    do: "the current version in #{about["environment"]} changed after the preview"

  def sentence(:not_found, _details, about), do: "#{about["environment"]} was removed meanwhile"

  def sentence(:no_room, %{"room" => [_ | _] = reasons}, _about), do: Enum.join(reasons, "; ")

  # D-188: a utility service a preview copies declares it, and the service is named.
  def sentence(:secret_unresolved, %{"secrets" => [_ | _] = names, "service" => service}, about),
    do:
      "the utility service #{service}, which #{about["environment"]} gets a copy of, has no " <>
        "value there for #{Enum.join(names, ", ")}"

  def sentence(:secret_unresolved, %{"secrets" => [_ | _] = names}, about),
    do: "#{about["environment"]} has no value for #{Enum.join(names, ", ")}"

  # D-237: the prefixes the installation allowed when it refused, as the record keeps them.
  def sentence(:image_not_allowed, %{"allowed_prefixes" => [_ | _] = prefixes}, _about),
    do: "the installation runs only images under #{Enum.join(prefixes, ", ")}"

  # D-237: a pipeline's image, outside the path of the repository it runs in.
  def sentence(:image_not_allowed, %{"allowed_repository" => path}, _about),
    do: "the pipeline can deploy only images under #{path}, the path of its repository"

  def sentence(:not_its_environment, _details, about),
    do: "#{about["environment"]} is an ephemeral environment of another application"

  def sentence(reason, _details, _about), do: "refused: #{reason}"

  @summaries %{
    unbound: "the environment cannot bind what the manifest needs; its preview says why",
    database_kept: "the application used a database in the environment, which stays bound",
    name_taken: "an entry is named as another application's entry in the environment",
    name_too_long: "an entry's name, <application>-<entry>, would be longer than 63 characters",
    host_too_long: "a public entry's address would be longer than 253 characters",
    object_taken: "the deployment's object, <application>-<environment>, is another's",
    schema_taken: "the schema the application would get is another binding's",
    binding_moved: "the application's binding moved while the deployment was decided",
    changed:
      "the current version, assistant document or export document changed after it was shown",
    forbidden: "the deployment needs a capability the deployer does not hold there",
    not_found: "the environment was removed",
    invalid_image: "the image is not named by digest",
    image_not_allowed:
      "the installation does not run images under the prefix of the image; an operator adds a " <>
        "prefix with `ehosctl upgrade --allowed-image-prefix`",
    promotion_required:
      "production is reached only by promoting a candidate tried in an ephemeral environment",
    not_its_environment:
      "the environment is an ephemeral one that belongs to another application",
    secret_unresolved:
      "a secret the manifest, or a utility service the environment gets a copy of, declares has " <>
        "no value in the environment; the application's page says which",
    secrets_unavailable: "the secret store did not answer, and the manifest declares secrets",
    no_room:
      "the environment's quota has no room for what the deployment, and any utility service it " <>
        "copies, asks for; the application's page says why, and how to make room",
    build_not_found: "the application has no such build, or it was removed",
    repository_required:
      "builds of more than one repository match, so the request must name the repository"
  }

  @spec summary(Ehos.Deployments.refusal()) :: String.t()
  def summary(reason) when is_map_key(@summaries, reason), do: @summaries[reason]

  def summary({:image_not_allowed, path}),
    do: "the pipeline can deploy only images under #{path}, the path of its repository"

  def summary(reasons) when is_list(reasons), do: "the manifest is refused"
  def summary(%Ecto.Changeset{}), do: "the deployment could not be recorded"
  def summary(reason), do: "the deployment was refused (#{inspect(reason)})"
end
