defmodule Ehos.Builds.Stated do
  @moduledoc """
  What a run or a person states of a build (D-146): its form is checked, never its truth.

  Every field is optional:

    * `commit` and `ref`, a person's alone: a pipeline's commit and ref are GitHub's token's, and
      one stated beside them is refused rather than kept. Their form is D-129's
      (`Ehos.Deployments.Source.stated/2`): 40 or 64 lowercase hexadecimal characters; a ref name
      in printable ASCII.
    * `title`, the commit's first line, and `author`, its author's name: text normalised to NFC, of
      1 to 256 code points, with no control character (Unicode's `Cc`) and no bidirectional
      control (U+202A to U+202E, U+2066 to U+2069), so that one cannot read as another or as a
      label. A joiner, which an emoji or a Persian name rightly holds, is taken.
    * `committed_at`: an RFC 3339 time in UTC (`Z`), no later than the registration.
    * `pull_request`: `number`, a positive integer, `head`, a commit, and `title`, text as above.
    * `commits`: the commits before it, newest first, at most 100, each a `commit` and a `title`.

  A field outside its form is refused with the path of the value and its rule; a key not named
  here is refused too.
  """

  alias Ehos.Deployments.Source

  @max_text 256
  @max_commits 100
  @max_number 2_147_483_647
  @fields ~w(commit ref title author committed_at pull_request commits)
  @person_only ~w(commit ref)
  @max_keys 8

  @bidi ~r/[\x{202A}-\x{202E}\x{2066}-\x{2069}]/u
  @control ~r/\p{Cc}/u
  @utc ~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z\z/

  @type t :: %{optional(String.t()) => term()}
  @type reason :: {[String.t() | non_neg_integer()], String.t()}

  @doc "The most commits before a build that are stated."
  @spec max_commits() :: pos_integer()
  def max_commits, do: @max_commits

  @doc """
  Reads `fields`, stated by a pipeline (`by: :pipeline`) or a person (`by: :person`), at `now`:
  `{:ok, stated}` with each text normalised to NFC, or `{:error, reasons}`, each the path of the
  value and the rule it breaks.
  """
  @spec read(term(), :pipeline | :person, DateTime.t()) :: {:ok, t()} | {:error, [reason(), ...]}
  def read(nil, _by, _now), do: {:ok, %{}}

  # A mapping far past the fields a stated value names is refused before each key is read.
  def read(%{} = fields, _by, _now) when map_size(fields) > @max_keys,
    do: {:error, [{[], "must hold only #{Enum.join(@fields, ", ")}"}]}

  def read(%{} = fields, by, %DateTime{} = now) when by in [:pipeline, :person] do
    reasons =
      Enum.flat_map(fields, fn {key, value} -> field(key, value, by, now) end)

    if reasons == [], do: {:ok, normalised(fields)}, else: {:error, reasons}
  end

  def read(_fields, _by, _now), do: {:error, [{[], "must be a mapping of the stated fields"}]}

  defp field(key, _value, :pipeline, _now) when key in @person_only,
    do: [{[key], "is GitHub's token's for a pipeline, and is stated by a person alone"}]

  defp field("commit", value, _by, _now), do: commit(["commit"], value)

  defp field("ref", value, _by, _now) do
    case Source.stated(nil, value) do
      {:ok, _stated} when is_binary(value) -> []
      {:ok, _none} -> [{["ref"], "must be a ref"}]
      {:error, _field, rule} -> [{["ref"], rule}]
    end
  end

  defp field(key, value, _by, _now) when key in ~w(title author), do: text([key], value)
  defp field("committed_at", value, _by, now), do: time(["committed_at"], value, now)
  defp field("pull_request", value, _by, _now), do: pull_request(value)
  defp field("commits", value, _by, _now), do: commits(value)

  defp field(key, _value, _by, _now),
    do: [{[key], "is not a stated field: the fields are #{Enum.join(@fields, ", ")}"}]

  defp commit(path, value) do
    case Source.stated(value, nil) do
      {:ok, _stated} when is_binary(value) -> []
      {:ok, _none} -> [{path, "must be a commit"}]
      {:error, _field, rule} -> [{path, rule}]
    end
  end

  defp text(path, value) when is_binary(value) do
    cond do
      not String.valid?(value) ->
        [{path, "must be text in UTF-8"}]

      Regex.match?(@control, value) ->
        [{path, "must hold no control character"}]

      Regex.match?(@bidi, value) ->
        [{path, "must hold no bidirectional control (U+202A to U+202E, U+2066 to U+2069)"}]

      # Code points, as GitHub bounds a pull request's title, not graphemes.
      (value |> nfc() |> :unicode.characters_to_list() |> length()) not in 1..@max_text ->
        [{path, "must be 1 to #{@max_text} characters"}]

      true ->
        []
    end
  end

  defp text(path, _value), do: [{path, "must be text"}]

  defp time(path, value, now) when is_binary(value) do
    with true <- Regex.match?(@utc, value),
         {:ok, at, 0} <- DateTime.from_iso8601(value) do
      if DateTime.compare(at, now) == :gt,
        do: [{path, "must be no later than the build's registration"}],
        else: []
    else
      _not_one -> [{path, "must be an RFC 3339 time in UTC, as 2026-10-27T09:30:00Z"}]
    end
  end

  defp time(path, _value, _now), do: [{path, "must be an RFC 3339 time in UTC"}]

  defp pull_request(%{} = pull_request) when map_size(pull_request) > @max_keys,
    do: [{["pull_request"], "must hold only number, head and title"}]

  defp pull_request(%{} = pull_request) do
    Enum.flat_map(pull_request, fn
      {"number", number} when is_integer(number) and number in 1..@max_number -> []
      {"number", _number} -> [{["pull_request", "number"], "must be a positive integer"}]
      {"head", head} -> commit(["pull_request", "head"], head)
      {"title", title} -> text(["pull_request", "title"], title)
      {key, _value} -> [{["pull_request", key], "is not a field: number, head and title are"}]
    end)
  end

  defp pull_request(_value),
    do: [{["pull_request"], "must be a mapping of number, head and title"}]

  defp commits(commits) when is_list(commits) and length(commits) <= @max_commits do
    commits
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%{} = entry, index} when map_size(entry) > @max_keys ->
        [{["commits", index], "must hold only commit and title"}]

      {%{} = entry, index} ->
        missing =
          for key <- ~w(commit title),
              not is_map_key(entry, key),
              do: {["commits", index, key], "is required"}

        missing ++
          Enum.flat_map(entry, fn
            {"commit", commit} -> commit(["commits", index, "commit"], commit)
            {"title", title} -> text(["commits", index, "title"], title)
            {key, _value} -> [{["commits", index, key], "is not a field: commit and title are"}]
          end)

      {_entry, index} ->
        [{["commits", index], "must be a mapping of commit and title"}]
    end)
  end

  defp commits(commits) when is_list(commits),
    do: [{["commits"], "must list at most #{@max_commits} commits"}]

  defp commits(_commits), do: [{["commits"], "must be a list of commits"}]

  # Each text as kept: normalised to NFC, so two spellings of one name are one.
  defp normalised(fields) do
    Map.new(fields, fn
      {key, value} when key in ~w(title author) ->
        {key, nfc(value)}

      {"pull_request", pull_request} ->
        {"pull_request", Map.new(pull_request, &nfc_title/1)}

      {"commits", commits} ->
        {"commits", Enum.map(commits, &Map.new(&1, fn entry -> nfc_title(entry) end))}

      other ->
        other
    end)
  end

  defp nfc_title({"title", title}), do: {"title", nfc(title)}
  defp nfc_title(other), do: other

  defp nfc(text), do: :unicode.characters_to_nfc_binary(text)
end
