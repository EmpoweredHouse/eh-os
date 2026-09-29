defmodule Ehos.Applications.Manifest do
  @moduledoc """
  An application manifest, `ehos.manifest/v1`: what an application offers, as capabilities and
  the roles made of them (D-32). The schema is published in `docs/manifest.md`.

  `parse/1` takes the document as submitted, validates it strictly, and returns its canonical form
  and digest (D-38):

  1. the lists that are sets of declarations are sorted by name, and so are the strings in a
     role's capabilities and a capability's principals;
  2. the result is serialised with RFC 8785;
  3. the digest is `sha256:` and the lowercase hex SHA-256 of those bytes.

  EHOS computes the digest itself and never takes one from the document.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.{Capability, Contract, Engine, Role, Strict}

  @type t :: %__MODULE__{}

  @schema "ehos.manifest/v1"
  @max_bytes 1_048_576
  @max_messages 50
  @max_message_length 256

  @primary_key false
  embedded_schema do
    field :schema, :string
    field :application, :string
    embeds_one :engine, Engine
    embeds_many :contracts, Contract
    embeds_many :capabilities, Capability
    embeds_many :roles, Role
  end

  @doc "The longest a capability's or role's name under `application`'s namespace may be (D-48)."
  @spec max_name(String.t()) :: pos_integer()
  def max_name(application), do: Strict.max_name(application)

  @doc "The largest document accepted, in bytes."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  The most reasons a refusal lists. A document can have hundreds of thousands, megabytes of text;
  the rest are counted in one more line.
  """
  @spec max_messages() :: pos_integer()
  def max_messages, do: @max_messages

  @doc """
  The longest a reason is, in code points. A reason can quote the document, whose strings can be
  as long as the document; a longer one is cut, and its last code point is `…`.
  """
  @spec max_message_length() :: pos_integer()
  def max_message_length, do: @max_message_length

  @doc """
  Parses and validates a submitted document.

  Returns the manifest with its canonical form (a map with string keys, and the RFC 8785 bytes)
  and its digest, or the reasons it is refused, each naming the field: the first
  `max_messages/0` in sorted order, and a last line saying how many more there are.
  """
  @spec parse(binary()) ::
          {:ok, %{manifest: t(), canonical: String.t(), digest: String.t()}}
          | {:error, [String.t()]}
  def parse(document) when byte_size(document) > @max_bytes do
    {:error, ["the manifest is #{byte_size(document)} bytes; at most #{@max_bytes} are accepted"]}
  end

  def parse(document) when is_binary(document) do
    with {:ok, params} <- decode(document),
         {:ok, manifest} <- params |> changeset() |> apply_action(:parse) |> or_messages() do
      canonical = manifest |> canonical_map() |> Jcs.encode()
      {:ok, %{manifest: manifest, canonical: canonical, digest: digest(canonical)}}
    end
  end

  defp decode(document) do
    case Jason.decode(document) do
      {:ok, params} when is_map(params) ->
        refuse_nul(params)

      {:ok, _other} ->
        {:error, ["the manifest must be a JSON object"]}

      # Jason quotes the token it stopped at, which can be thousands of characters.
      {:error, error} ->
        {:error, [shorten("the manifest is not JSON: #{Exception.message(error)}")]}
    end
  end

  # D-49: a manifest is read from its bytes, not from a request's parameters, so it is checked where
  # it enters. JSON is UTF-8, but `\u0000` decodes to a NUL, and a refusal's reasons quote a
  # manifest's own values: kept in the row's `jsonb`, a NUL would end the decision before its row.
  # So such a manifest is refused whole, by a reason that quotes nothing.
  defp refuse_nul(params) do
    # The decoder has refused bytes that are not UTF-8, so only a NUL is left to find.
    if Ehos.Text.all_storable?(params),
      do: {:ok, params},
      else: {:error, ["the manifest holds a NUL character (\\u0000), which EHOS cannot store"]}
  end

  @doc false
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(params) do
    params = as_the_schema_has_them(params)

    changeset =
      %__MODULE__{}
      |> cast(params, [:schema, :application])
      |> Strict.refuse_unknown(
        params,
        ~w(schema application engine contracts capabilities roles)
      )
      |> validate_required([:schema, :application])
      |> validate_inclusion(:schema, [@schema], message: "must be #{@schema}")
      |> validate_format(:application, ~r/\A[a-z]([-a-z0-9]*[a-z0-9])?\z/,
        message: "must be lowercase letters, digits and dashes, starting with a letter"
      )
      |> Strict.if_field_valid(
        :application,
        &validate_length(&1, :application, max: Strict.max_name())
      )
      |> validate_exclusion(:application, ["ehos"], message: "is the platform's own namespace")

    # The application's name is every capability's and role's namespace, so it is only passed on
    # once it is valid; otherwise each capability would repeat the same error.
    application =
      if Strict.field_valid?(changeset, :application), do: get_field(changeset, :application)

    changeset =
      changeset
      |> cast_embed(:engine, with: &Engine.changeset/2)
      |> cast_embed(:contracts, with: &Contract.changeset/2)
      |> cast_embed(:capabilities,
        required: true,
        required_message: "must declare at least one capability",
        with: &Capability.changeset(&1, &2, application)
      )

    # A set, because every role's capabilities are looked up in it: a list made a manifest of
    # thousands of capabilities and roles naming them cost seconds.
    declared =
      changeset
      |> get_field(:capabilities)
      |> Enum.map(& &1.name)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    changeset
    |> cast_embed(:roles,
      required: true,
      required_message: "must declare at least one role",
      with: &Role.changeset(&1, &2, application, declared)
    )
    |> validate_unique_names(:capabilities)
    |> validate_unique_names(:roles)
    |> validate_unique_names(:contracts)
  end

  # The schema's declarations are an array of objects, and its engine an object. Ecto also takes an
  # object whose keys are indexes for the array, and an empty list for the object, and it raises on
  # a list where one declaration should be. Each of those is made a value Ecto refuses as invalid.
  defp as_the_schema_has_them(params) do
    params
    |> Map.new(fn
      {field, items} when field in ~w(capabilities roles contracts) -> {field, array(items)}
      {"engine", engine} when is_list(engine) -> {"engine", :invalid}
      other -> other
    end)
  end

  defp array(items) when is_list(items), do: Enum.map(items, &not_a_list/1)
  defp array(items) when is_map(items), do: :invalid
  defp array(items), do: items

  defp not_a_list(item) when is_list(item), do: nil
  defp not_a_list(item), do: item

  defp validate_unique_names(changeset, field) do
    names = changeset |> get_field(field) |> Enum.map(& &1.name) |> Enum.reject(&is_nil/1)

    for {name, count} <- Enum.frequencies(names), count > 1, reduce: changeset do
      changeset -> add_error(changeset, field, "lists #{name} twice")
    end
  end

  defp or_messages({:ok, manifest}), do: {:ok, manifest}
  defp or_messages({:error, changeset}), do: {:error, messages(changeset)}

  # "capabilities[1].name: must be …", one line per error, in a stable order.
  defp messages(changeset) do
    changeset
    |> traverse_errors(&interpolate/1)
    |> flatten("")
    |> Enum.sort()
    |> at_most(@max_messages)
    |> Enum.map(&shorten/1)
  end

  # Only the error's own options are put in: a message can quote the document, and a name such as
  # "%{anything}" is text, not a key to look up.
  defp interpolate({message, []}), do: message

  defp interpolate({message, opts}) do
    values = Map.new(opts, fn {option, value} -> {Atom.to_string(option), value} end)
    Regex.replace(~r"%{(\w+)}", message, &option(values, &1, &2))
  end

  # A value that is not text, such as a type, stays a placeholder rather than raise.
  defp option(values, placeholder, key) do
    case Map.fetch(values, key) do
      {:ok, value} when is_binary(value) or is_number(value) or is_atom(value) -> to_string(value)
      _other -> placeholder
    end
  end

  defp at_most(messages, max) do
    case Enum.split(messages, max) do
      {listed, []} -> listed
      {listed, [_]} -> listed ++ ["and 1 more reason, not listed"]
      {listed, rest} -> listed ++ ["and #{length(rest)} more reasons, not listed"]
    end
  end

  # Cut by code points, as the audit record cuts what it keeps: one grapheme can hold any number of
  # them. A message quotes the decoded document or Jason's inspected token, so it is valid UTF-8;
  # were it not, the cut would stop at the first invalid byte.
  defp shorten(message) do
    if leading_bytes(message, @max_message_length, 0) == byte_size(message) do
      message
    else
      binary_part(message, 0, leading_bytes(message, @max_message_length - 1, 0)) <> "…"
    end
  end

  defp leading_bytes(<<char::utf8, rest::binary>>, left, bytes) when left > 0,
    do: leading_bytes(rest, left - 1, bytes + byte_size(<<char::utf8>>))

  defp leading_bytes(_rest, _left, bytes), do: bytes

  defp flatten(errors, prefix) when is_map(errors) do
    Enum.flat_map(errors, fn {field, value} -> flatten(value, join(prefix, field)) end)
  end

  defp flatten(errors, prefix) when is_list(errors) do
    if Enum.all?(errors, &is_binary/1) do
      Enum.map(errors, &if(prefix == "", do: &1, else: "#{prefix}: #{&1}"))
    else
      errors
      |> Enum.with_index()
      |> Enum.flat_map(fn {nested, index} -> flatten(nested, "#{prefix}[#{index}]") end)
    end
  end

  defp join(prefix, :fields), do: prefix
  defp join("", field), do: to_string(field)
  defp join(prefix, field), do: "#{prefix}.#{field}"

  @doc """
  The canonical form of a valid manifest before serialisation (D-38): string keys, absent optional
  fields left out, and every set of declarations sorted.
  """
  @spec canonical_map(t()) :: map()
  def canonical_map(%__MODULE__{} = manifest) do
    %{
      "schema" => manifest.schema,
      "application" => manifest.application,
      "capabilities" =>
        manifest.capabilities |> Enum.sort_by(& &1.name) |> Enum.map(&capability_map/1),
      "roles" => manifest.roles |> Enum.sort_by(& &1.name) |> Enum.map(&role_map/1)
    }
    |> put_present("engine", manifest.engine && Map.take(manifest.engine, [:name, :version]))
    |> put_present(
      "contracts",
      manifest.contracts |> Enum.sort_by(& &1.name) |> Enum.map(&contract_map/1)
    )
  end

  defp capability_map(capability) do
    %{
      "name" => capability.name,
      "command" => capability.command,
      "label" => capability.label,
      "principals" => Enum.sort(capability.principals)
    }
    |> put_present("process", capability.process)
  end

  defp role_map(role) do
    %{"name" => role.name, "label" => role.label, "capabilities" => Enum.sort(role.capabilities)}
  end

  defp contract_map(contract) do
    %{"name" => contract.name, "version" => contract.version, "digest" => contract.digest}
  end

  # An empty list or a missing value means the same as leaving the field out, so neither makes a
  # new version.
  defp put_present(map, _key, nil), do: map
  defp put_present(map, _key, []), do: map

  defp put_present(map, key, %{} = value),
    do: Map.put(map, key, Map.new(value, fn {k, v} -> {to_string(k), v} end))

  defp put_present(map, key, value), do: Map.put(map, key, value)

  @doc "The digest of a manifest's canonical bytes: `sha256:` and the lowercase hex SHA-256."
  @spec digest(String.t()) :: String.t()
  def digest(canonical) do
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, canonical), case: :lower)
  end
end
