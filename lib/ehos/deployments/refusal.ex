defmodule Ehos.Deployments.Refusal do
  @moduledoc false

  alias Ehos.Deployments.Addresses

  # What a refusal says, from its reason, its details and what it was about: the application's
  # name and the environment's. The preview says it so, and an application's page from the record,
  # whose details are what Ehos.Deployments put there; anything else is said by its reason alone.
  @spec sentence(atom(), map(), map()) :: String.t()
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

  def sentence(:changed, _details, about),
    do: "the version in force in #{about["environment"]} changed after the preview"

  def sentence(:not_found, _details, about), do: "#{about["environment"]} was removed meanwhile"

  def sentence(:no_room, %{"room" => [_ | _] = reasons}, _about), do: Enum.join(reasons, "; ")

  def sentence(:not_its_environment, _details, about),
    do: "#{about["environment"]} is an ephemeral environment of another application"

  def sentence(reason, _details, _about), do: "refused: #{reason}"
end
