defimpl Ehos.Authority.Delegate, for: Ehos.DeploymentIdentities.DeploymentIdentity do
  use Boundary, classify_to: Ehos.DeploymentIdentities

  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Environments

  def application_id(%DeploymentIdentity{application_id: application_id}), do: application_id

  def acts_for(%DeploymentIdentity{on_behalf_of: on_behalf_of}), do: on_behalf_of

  # D-121: a pull request's credential reaches its own preview alone, by name.
  def environment_ids(%DeploymentIdentity{application_id: application_id, reaches: reaches}),
    do: Environments.ephemeral_ids(application_id, reaches)

  def reaches?(
        %DeploymentIdentity{application_id: application_id, reaches: reaches},
        environment_id
      ),
      do: Environments.ephemeral_id?(application_id, reaches, environment_id)
end
