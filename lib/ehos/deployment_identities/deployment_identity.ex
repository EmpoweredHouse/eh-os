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
  # A column's length, in bytes, so it holds in code points too.
  @max_bytes 255
  # PostgreSQL's bigint, which GitHub's ids fit.
  @max_id 9_223_372_036_854_775_807

  # GitHub's rules for an owner's login and a repository's name.
  @repository ~r/\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})\/[A-Za-z0-9._-]{1,100}\z/
  # A ref under refs/<namespace>/, its namespace named (heads, tags, pull…) so a warning can see
  # what it accepts, and each later segment a name git allows or `*`, one whole segment.
  @name "[^/\\x00-\\x20\\x7f~^:?*\\[\\\\]+"
  @ref Regex.compile!("\\Arefs/#{@name}(?:/(?:\\*|#{@name}))+\\z")
  # A workflow is a file in .github/workflows.
  @workflow ~r/\A\.github\/workflows\/[A-Za-z0-9._-]+\.ya?ml\z/
  # Control and formatting characters, bidirectional overrides among them, line and paragraph
  # separators, private use, and characters a font may draw as nothing, such as a variation
  # selector (D-220), any of which would let one name read as another.
  @invisible ~r/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}\p{DI}]/u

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
    # The person a credential of the identity acts for, set when a call is admitted, never stored.
    field :on_behalf_of, :any, virtual: true

    # D-121: the one ephemeral environment a pull request's credential reaches, by name, set when a
    # call is admitted from the credential; nil for a credential of any other ref.
    field :reaches, :string, virtual: true

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc "Whether `name` is a repository's name as GitHub writes one, `owner/name`."
  @spec repository_name?(term()) :: boolean()
  def repository_name?(name), do: is_binary(name) and name =~ @repository

  @doc """
  A changeset that makes a trust from what its setter gave: `repository`, `repository_owner_id`,
  `repository_id`, `refs`, `environments`, `ref_protected` and `workflow`. Its id, application and
  creator are set by the caller, never cast. An environment is named once, whatever its case in
  ASCII, as GitHub compares them.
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
    |> defaulted(:environments, [])
    |> defaulted(:ref_protected, false)
    |> update_change(:refs, &tidy(&1, fn ref -> ref end))
    |> update_change(:environments, &tidy(&1, fn name -> String.downcase(name, :ascii) end))
    |> update_change(:workflow, &blank_to_nil/1)
    |> validate_required([:repository, :repository_owner_id, :repository_id, :refs])
    |> validate_format(:repository, @repository, message: "must be owner/name, as on GitHub")
    |> validate_number(:repository_owner_id, greater_than: 0, less_than_or_equal_to: @max_id)
    |> validate_number(:repository_id, greater_than: 0, less_than_or_equal_to: @max_id)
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
    |> validate_length(:workflow, max: @max_bytes, count: :bytes)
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
  repository's setting must stay off when it accepts pull requests, that a tag is anyone's to
  push when the trust does not require a protected ref, and that a branch or a tag beside pull
  requests, unprotected, gives a pull request's author the reach D-121 keeps from their pull
  request. A ref names its namespace (`heads`,
  `tags`, `pull`), so its first segment says which it accepts.
  """
  @spec warnings(t() | Ecto.Changeset.t()) :: [:pull_requests | :tags | :branches]
  def warnings(%Ecto.Changeset{} = changeset) do
    refs = get_field(changeset, :refs)

    warnings(%__MODULE__{
      refs: if(is_list(refs), do: Enum.filter(refs, &is_binary/1), else: []),
      ref_protected: get_field(changeset, :ref_protected) == true
    })
  end

  def warnings(%__MODULE__{refs: refs, ref_protected: protected}) do
    namespaces = Enum.map(refs || [], &namespace/1)

    [
      "pull" in namespaces && :pull_requests,
      (not protected and "tags" in namespaces) && :tags,
      # D-121: a pull request's run reaches its own preview alone, but a branch's or a tag's run
      # reaches them all, and an author who can push one it accepts can run there instead.
      (not protected and "pull" in namespaces and
         Enum.any?(namespaces, &(&1 in ["heads", "tags"]))) && :branches
    ]
    |> Enum.filter(& &1)
  end

  defp namespace("refs/" <> rest), do: rest |> String.split("/", parts: 2) |> hd()
  defp namespace(_ref), do: nil

  # An explicit null for a field the table cannot hold empty means its default.
  defp defaulted(changeset, field, default) do
    if is_nil(get_field(changeset, field)),
      do: put_change(changeset, field, default),
      else: changeset
  end

  defp tidy(values, key) when is_list(values) do
    values
    |> Enum.map(fn value -> if is_binary(value), do: String.trim(value), else: value end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq_by(fn value -> if is_binary(value), do: key.(value), else: value end)
  end

  defp tidy(values, _key), do: values

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(value), do: value

  defp validate_each(changeset, field, error) do
    validate_change(changeset, field, fn ^field, values ->
      case Enum.find_value(values, &each_error(&1, error)) do
        nil -> []
        message -> [{field, message}]
      end
    end)
  end

  defp each_error(value, error) when is_binary(value), do: error.(value)
  defp each_error(_value, _error), do: "must each be text"

  defp ref_error(ref) do
    cond do
      byte_size(ref) > @max_bytes ->
        "each must be at most #{@max_bytes} bytes"

      Regex.match?(@invisible, ref) ->
        "must not hold a control or format character, or one a font may draw as nothing"

      String.contains?(ref, "..") or not Regex.match?(@ref, ref) ->
        "#{ref} is not a ref"

      true ->
        nil
    end
  end

  defp environment_error(name) do
    cond do
      byte_size(name) > @max_bytes ->
        "each must be at most #{@max_bytes} bytes"

      Regex.match?(@invisible, name) ->
        "must not hold a control or format character, or one a font may draw as nothing"

      true ->
        nil
    end
  end
end
