defmodule Ehos.Builds.Source do
  @moduledoc """
  Where a deployment came from, shown beside its digest (D-129): never what is approved, pinned or
  compared, which stays the digest and the authority it carries. A build takes its token's fields
  from here too (D-146), so it sits in `Ehos.Builds`, below `Ehos.Deployments`, which uses it.

  Two kinds, told apart by `"kind"`, which only EHOS sets:

    * `"github_run"` — a deployment made with a pipeline's credential (D-110) keeps, from the
      exchange that issued that credential, the repository, ref, commit, event, run and attempt
      GitHub's token named. The exchange is found by the credential's `jti`, which it records;
      nothing the pipeline sends in its request is taken instead. It says which run's exchange
      issued the credential used, not what the image was built from.
    * `"stated"` — a person may state a commit and a ref. Their form is checked, never their truth:
      a commit is 40 or 64 lowercase hexadecimal characters; a ref follows git's rules for a ref
      name, in printable ASCII only, at most 255 bytes, so it cannot borrow a Unicode space or a
      look-alike letter to read as the other kind.

  A deployment with neither has none, and is shown by its digest alone.
  """

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @exchange "deployment_identity.exchange"
  @max_ref_bytes 255
  @github "https://github.com"

  @typedoc "A deployment's source, as kept on it and given by the API."
  @type t :: %{required(String.t()) => term()}

  @typedoc "What a person states, each part optional."
  @type stated :: %{optional(:commit) => String.t(), optional(:ref) => String.t()}

  @doc """
  The source of a deployment `scope` makes: a pipeline's, from the exchange that issued the
  credential `credential_jti` names; a person's, what they `stated`; otherwise nil.
  """
  @spec of(Scope.t() | nil, keyword()) :: t() | nil
  def of(%Scope{deployment_identity: %{id: identity}}, opts),
    do: exchanged(identity, Keyword.get(opts, :credential_jti))

  # Who stated it is kept with it: a promotion's production deployment, decided by another, keeps
  # the statement as its stater's.
  def of(%Scope{person: %{email: email}}, opts) do
    case Keyword.get(opts, :stated) do
      %{} = stated when map_size(stated) > 0 ->
        %{
          "kind" => "stated",
          "commit" => stated[:commit],
          "ref" => stated[:ref],
          "stated_by" => email
        }

      _none ->
        nil
    end
  end

  def of(_scope, _opts), do: nil

  # D-110: the exchange's record, allowed, that names this credential; its claims as GitHub signed
  # them and Ehos.DeploymentIdentities.Exchange checked them.
  defp exchanged(identity, jti) when is_binary(jti) do
    case exchange(identity, jti) do
      %{} = details -> run(details)
      nil -> nil
    end
  end

  defp exchanged(_identity, _none), do: nil

  @doc """
  What GitHub's token named, for a credential of `scope`'s deployment identity whose exchange
  recorded `credential_jti`: the exchange's details as `Ehos.DeploymentIdentities.Exchange` kept
  them, `repository_id` and `job_workflow_ref` among them; nil for any other scope or credential.
  A build takes its token's fields from it (D-146), as a deployment takes its source.
  """
  @spec token(Scope.t() | nil, String.t() | nil) :: map() | nil
  def token(%Scope{deployment_identity: %{id: identity}}, jti) when is_binary(jti),
    do: exchange(identity, jti)

  def token(_scope, _jti), do: nil

  defp exchange(identity, jti) do
    Repo.one(
      from e in Event,
        where:
          e.action == @exchange and e.outcome == :allowed and e.subject_id == ^identity and
            fragment("?->>'credential_jti' = ?", e.details, ^jti),
        order_by: [desc: e.occurred_at],
        limit: 1,
        select: e.details
    )
  end

  defp run(details) do
    %{
      "kind" => "github_run",
      "repository" => details["repository"],
      "ref" => details["ref"],
      "commit" => details["sha"],
      "event" => details["event_name"],
      "run_id" => details["run_id"],
      "run_attempt" => details["run_attempt"]
    }
  end

  @doc """
  What a person states, from the API's `commit` and `ref`, each optional: `{:ok, stated}`, empty
  when neither is given, or `{:error, field, rule}` for one outside its form.
  """
  @spec stated(term(), term()) :: {:ok, stated()} | {:error, String.t(), String.t()}
  def stated(commit, ref) do
    with {:ok, stated} <- part(%{}, :commit, commit, &commit?/1) do
      part(stated, :ref, ref, &ref?/1)
    end
  end

  defp part(stated, _key, nil, _valid?), do: {:ok, stated}

  defp part(stated, key, value, valid?) do
    if is_binary(value) and valid?.(value),
      do: {:ok, Map.put(stated, key, value)},
      else: {:error, Atom.to_string(key), rule(key)}
  end

  defp rule(:commit), do: "a commit is 40 or 64 lowercase hexadecimal characters"

  defp rule(:ref),
    do:
      "a ref follows git's rules for a ref name, in printable ASCII, at most " <>
        "#{@max_ref_bytes} bytes"

  @doc """
  GitHub's comparison of what `from` ran with what `to` runs, `/compare/<from>...<to>` (D-146):
  `{:ok, url}` when both are a `github_run` source naming a commit of the same repository, built
  from those two alone, each part encoded; otherwise `{:error, missing}`, the parts that lack it:
  `:from` or `:to` for a source that names no commit GitHub's token gave, `:repository` for two of
  different repositories. A stated source never makes a link.
  """
  @spec compare(t() | nil, t() | nil) :: {:ok, String.t()} | {:error, [:from | :to | :repository]}
  def compare(from, to) do
    case {token_commit(from), token_commit(to)} do
      {{:ok, repository, from}, {:ok, repository, to}} ->
        {:ok, "#{@github}/#{repository}/compare/#{from}...#{to}"}

      {{:ok, _from_repository, _from}, {:ok, _to_repository, _to}} ->
        {:error, [:repository]}

      {from, to} ->
        {:error, for({:error, part} <- [{from, :from}, {to, :to}], do: part)}
    end
  end

  # A repository and a commit as GitHub's token named them, the repository as its encoded path.
  defp token_commit(%{"kind" => "github_run", "repository" => repository, "commit" => commit})
       when is_binary(repository) and is_binary(commit) do
    with {:ok, path} <- repository_path(repository),
         true <- commit?(commit) do
      {:ok, path, commit}
    else
      _not_one -> :error
    end
  end

  defp token_commit(_source), do: :error

  # As EhosWeb.SourceComponents builds a commit's link: `owner/name`, each part encoded.
  defp repository_path(repository) do
    case String.split(repository, "/") do
      [owner, name] when owner != "" and name != "" ->
        {:ok,
         URI.encode(owner, &URI.char_unreserved?/1) <>
           "/" <> URI.encode(name, &URI.char_unreserved?/1)}

      _other ->
        :error
    end
  end

  defp commit?(value), do: value =~ ~r/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/

  # git check-ref-format, as far as a name's text goes, and printable ASCII but space.
  defp ref?(value) do
    byte_size(value) in 1..@max_ref_bytes and value =~ ~r/\A[\x21-\x7e]+\z/ and
      not String.contains?(value, ["..", "@{", "//", "~", "^", ":", "?", "*", "[", "\\"]) and
      value != "@" and not String.starts_with?(value, "/") and
      not String.ends_with?(value, ["/", "."]) and
      not Enum.any?(
        String.split(value, "/"),
        &(String.starts_with?(&1, ".") or String.ends_with?(&1, ".lock"))
      )
  end
end
