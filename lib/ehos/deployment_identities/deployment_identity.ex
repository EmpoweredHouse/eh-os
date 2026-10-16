defmodule Ehos.DeploymentIdentities.DeploymentIdentity do
  @moduledoc """
  An application's trust of GitHub Actions in one repository, and the principal a pipeline there
  deploys as (D-110): one row, whose id is its principal's (D-37).

  The repository is named by GitHub's immutable `repository_owner_id` and `repository_id`, with
  `owner/name` kept for display. A token is accepted when its ref matches one of `refs`, and, when
  they are set, its environment is one of `environments`, its ref is protected, and its workflow is
  `workflow`: each of those only narrows. A trust is never edited and never deleted; removing it
  sets `removed_at`, and the principal stays for the record.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Application

  @type t :: %__MODULE__{}

  @max_refs 20
  @max_environments 20
  @max_length 255

  # GitHub's rules for an owner's login and a repository's name.
  @repository ~r/\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})\/[A-Za-z0-9._-]{1,100}\z/
  # A ref under refs/, each segment a name git allows or `*`, which matches one whole segment.
  @segment "(?:\\*|[^/\\x00-\\x20\\x7f~^:?*\\[\\\\]+)"
  @ref Regex.compile!("\\Arefs(?:/#{@segment})+\\z")
  # A workflow is a file in .github/workflows.
  @workflow ~r/\A\.github\/workflows\/[A-Za-z0-9._-]+\.ya?ml\z/

  # D-37: the id is its principal's, set by Ehos.DeploymentIdentities when both are inserted.
  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id
  schema "deployment_identities" do
    belongs_to :application, Application
    field :repository_owner_id, :integer
    field :repository_id, :integer
    field :repository, :string
    field :refs, {:array, :string}
    field :environments, {:array, :string}, default: []
    field :ref_protected, :boolean, default: false
    field :workflow, :string
    field :created_by_id, :binary_id
    field :removed_at, :utc_datetime
    field :removed_by_id, :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "The most refs, and the most environments, a trust may name."
  @spec limits() :: %{refs: pos_integer(), environments: pos_integer(), length: pos_integer()}
  def limits, do: %{refs: @max_refs, environments: @max_environments, length: @max_length}

  @doc """
  A changeset that makes a trust from what its setter gave: `repository`, `repository_owner_id`,
  `repository_id`, `refs`, `environments`, `ref_protected` and `workflow`. Its id, application and
  creator are set by the caller, never cast.
  """
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(identity, attrs) do
    identity
    |> cast(attrs, [
      :repository,
      :repository_owner_id,
      :repository_id,
      :refs,
      :environments,
      :ref_protected,
      :workflow
    ])
    |> update_change(:refs, &tidy/1)
    |> update_change(:environments, &tidy/1)
    |> update_change(:workflow, &blank_to_nil/1)
    |> validate_required([:repository, :repository_owner_id, :repository_id, :refs])
    |> validate_format(:repository, @repository, message: "must be owner/name, as on GitHub")
    |> validate_number(:repository_owner_id, greater_than: 0)
    |> validate_number(:repository_id, greater_than: 0)
    |> validate_length(:refs,
      min: 1,
      max: @max_refs,
      message: "must name between 1 and #{@max_refs} refs"
    )
    |> validate_each(:refs, &ref_error/1)
    |> validate_length(:environments,
      max: @max_environments,
      message: "must name at most #{@max_environments} environments"
    )
    |> validate_each(:environments, &environment_error/1)
    |> validate_format(:workflow, @workflow,
      message: "must be a file in .github/workflows, ending in .yml or .yaml"
    )
    |> unique_constraint(:repository_id,
      name: :deployment_identities_in_force_index,
      message: "is already trusted for this application"
    )
  end

  @doc """
  What a console shows beside a trust before it is set or while it holds (D-110): that a
  repository's setting must stay off when it accepts pull requests, and that a tag is anyone's to
  push when the trust does not require a protected ref.
  """
  @spec warnings(t() | Ecto.Changeset.t()) :: [:pull_requests | :tags]
  def warnings(%Ecto.Changeset{} = changeset) do
    warnings(%__MODULE__{
      refs: get_field(changeset, :refs) || [],
      ref_protected: get_field(changeset, :ref_protected) || false
    })
  end

  def warnings(%__MODULE__{refs: refs, ref_protected: protected}) do
    refs = refs || []

    [
      Enum.any?(refs, &String.starts_with?(&1, "refs/pull/")) && :pull_requests,
      (not protected and Enum.any?(refs, &String.starts_with?(&1, "refs/tags/"))) && :tags
    ]
    |> Enum.filter(& &1)
  end

  defp tidy(values) when is_list(values) do
    values
    |> Enum.map(fn value -> if is_binary(value), do: String.trim(value), else: value end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp tidy(values), do: values

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(value), do: value

  defp validate_each(changeset, field, error) do
    validate_change(changeset, field, fn ^field, values ->
      case Enum.find_value(values, error) do
        nil -> []
        message -> [{field, message}]
      end
    end)
  end

  defp ref_error(ref) do
    cond do
      String.length(ref) > @max_length -> "each must be at most #{@max_length} characters"
      String.contains?(ref, "..") or not Regex.match?(@ref, ref) -> "#{ref} is not a ref"
      true -> nil
    end
  end

  defp environment_error(name) do
    cond do
      String.length(name) > @max_length -> "each must be at most #{@max_length} characters"
      String.match?(name, ~r/[\x00-\x1f\x7f]/) -> "must not hold control characters"
      true -> nil
    end
  end
end
