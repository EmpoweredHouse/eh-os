defmodule Ehos.Applications.Manifest do
  @moduledoc """
  An application manifest: what an application offers, as capabilities and the roles made of them
  (D-32), and, from `ehos.manifest/v2` on, what its workload needs, what it serves and where it is
  probed. The schemas are published in `docs/manifest.md`.

  This module is `ehos.manifest/v1`, and reads every version. `parse/1` takes the document as
  submitted, validates it strictly as the version its `schema` names (v2 in
  `Ehos.Applications.Manifest.V2`), and returns its canonical form and two digests (D-38):

  1. the lists that are sets of declarations are sorted by name, and so are the strings in a
     role's capabilities and grant rule and a capability's principals. In v2 they are under
     `offers`, `serves` is sorted by name too, `needs.egress` by host and port,
     `needs.mail.reply_domains` by name, `offers.publishes` and `needs.subscribes` by name, with a
     publication's fields by name and a subscription's consumers sorted, and `migrate` keeps its
     order, since it is a command and its arguments;
  2. the result is serialised with RFC 8785;
  3. the manifest digest is `sha256:` and the lowercase hex SHA-256 of those bytes;
  4. the authority digest is the same of the authority form (`authority_form/1`), which is built
     the same way from every version, so a v1 and a v2 that offer the same have the same one.

  EHOS computes the digests itself and never takes one from the document.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.Egress
  alias Ehos.Applications.Manifest.{Capability, Contract, Engine, Offers, Role, Strict, V2}

  @type t :: %__MODULE__{}

  @schema "ehos.manifest/v1"
  @v2_schemas V2.schemas()
  @versions [@schema | @v2_schemas]
  @newest @versions
          |> List.last()
          |> String.replace_prefix("ehos.manifest/v", "")
          |> String.to_integer()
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

  @doc """
  Whether `role` is a name a manifest of `application` may declare for a role: in its namespace,
  in the form `Ehos.Applications.Manifest.Role` holds a role to, and no longer than `max_name/1`.
  """
  @spec role_name?(term(), String.t()) :: boolean()
  def role_name?(role, application) when is_binary(role),
    do:
      role =~ Role.name_format(application) and
        String.length(role) <= max_name(application)

  def role_name?(_role, _application), do: false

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

  @doc "The versions EHOS accepts, oldest first."
  @spec versions() :: [String.t()]
  def versions, do: @versions

  @typedoc """
  A valid manifest: the document as read, its canonical bytes and their digest, and its authority
  form and that form's digest (D-52).
  """
  @type parsed :: %{
          manifest: t() | V2.t(),
          canonical: String.t(),
          digest: String.t(),
          authority: map(),
          authority_digest: String.t()
        }

  @doc """
  Parses and validates a submitted document.

  Returns the manifest with its canonical form (the RFC 8785 bytes) and its digest, and its
  authority form and that form's digest, or the reasons it is refused, each naming the field: the
  first `max_messages/0` in sorted order, and a last line saying how many more there are.
  """
  @spec parse(binary()) :: {:ok, parsed()} | {:error, [String.t()]}
  def parse(document) when byte_size(document) > @max_bytes do
    {:error, ["the manifest is #{byte_size(document)} bytes; at most #{@max_bytes} are accepted"]}
  end

  def parse(document) when is_binary(document) do
    with {:ok, params} <- decode(document),
         :ok <- bounded(params),
         {:ok, manifest} <- validate(params) do
      canonical_map = canonical_map(manifest)
      canonical = Jcs.encode(canonical_map)
      authority = authority_form(canonical_map)

      {:ok,
       %{
         manifest: manifest,
         canonical: canonical,
         digest: digest(canonical),
         authority: authority,
         authority_digest: authority_digest(authority)
       }}
    end
  end

  # `ehos.yaml`'s keys and `needs.subscribes` are held to bounds of their own as they are read.
  defp bounded(params) do
    case Strict.beyond_bounds(params, ~w(engine contracts capabilities roles offers)) do
      nil -> :ok
      reason -> {:error, [shorten(reason)]}
    end
  end

  # A document that names no version EHOS accepts is validated as v1, the first, so that every
  # other reason it is refused for is listed too.
  defp validate(%{"schema" => schema} = params) when schema in @v2_schemas do
    changeset = V2.changeset(params)

    case {apply_action(changeset, :parse), V2.read_runtime(params), V2.read_subscribes(params)} do
      {{:ok, manifest}, {:ok, runtime}, {:ok, subscribes}} ->
        {:ok, manifest |> V2.put_runtime(params, runtime) |> V2.put_subscribes(subscribes)}

      {applied, runtime, subscribes} ->
        {:error, finish(reasons(applied) ++ reasons(runtime) ++ reasons(subscribes, "needs"))}
    end
  end

  defp validate(params) do
    case params |> changeset() |> apply_action(:parse) do
      {:ok, manifest} -> {:ok, manifest}
      {:error, changeset} -> {:error, finish(reasons({:error, changeset}))}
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
    params =
      Strict.as_the_schema_has_them(params,
        arrays: ~w(capabilities roles contracts),
        objects: ~w(engine)
      )

    changeset =
      %__MODULE__{}
      |> cast(params, [:schema, :application])
      |> Strict.refuse_unknown(
        params,
        ~w(schema application engine contracts capabilities roles),
        @schema
      )
      |> validate_required([:schema, :application])
      |> validate_inclusion(:schema, @versions,
        message: "must be #{Enum.join(@versions, " or ")}"
      )
      |> Strict.validate_application()

    application = Strict.valid_application(changeset)

    changeset
    |> cast_embed(:engine, with: &Engine.changeset(&1, &2, @schema))
    |> cast_embed(:contracts, with: &Contract.changeset(&1, &2, @schema))
    |> Offers.cast_declarations(application, @schema)
    |> Strict.validate_unique_names(:contracts)
  end

  # "capabilities[1].name: must be …", one line per error. A changeset that is valid, and
  # `ehos.yaml`'s keys read without a reason, give none.
  defp reasons({:ok, _valid}), do: []
  defp reasons({:error, reasons}) when is_list(reasons), do: reasons

  defp reasons({:error, %Ecto.Changeset{}} = refused), do: reasons(refused, "")

  # D-41: `needs.subscribes` is read apart from the rest of the manifest, and its reasons are
  # under `needs`.
  defp reasons({:ok, _valid}, _prefix), do: []

  defp reasons({:error, %Ecto.Changeset{} = changeset}, prefix) do
    changeset
    |> traverse_errors(&interpolate/1)
    |> flatten(prefix)
  end

  # In a stable order, at most `max_messages/0` of them, each cut.
  defp finish(reasons) do
    reasons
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

  # A message quotes the decoded document or Jason's inspected token, so it is valid UTF-8.
  defp shorten(message), do: Ehos.Text.cut(message, @max_message_length)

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

  defp join(prefix, :__unknown__), do: prefix
  defp join("", field), do: to_string(field)
  defp join(prefix, field), do: "#{prefix}.#{field}"

  @doc """
  The canonical form of a valid manifest before serialisation (D-38, D-52): string keys, absent
  optional fields left out, and every set of declarations sorted. `ehos.yaml`'s keys in v2 are
  kept as written, but for `serves`, sorted by name, `needs.egress`, a set, sorted by host and port
  (D-135), `needs.mail.reply_domains`, a set, sorted (D-140), and an empty `needs` or `serves`,
  left out.
  `sign_in` is kept even when empty, since its presence is what signs people in (D-69); its
  `applications`, a set, are sorted, and an empty list left out.
  """
  @spec canonical_map(t() | V2.t()) :: map()
  def canonical_map(%V2{} = manifest) do
    %{
      "schema" => manifest.schema,
      "ehos_yaml" => manifest.ehos_yaml,
      "application" => manifest.application,
      "health" => manifest.health
    }
    |> put_present("offers", offers_map(manifest.offers))
    |> put_present("kind", manifest.kind)
    |> put_present("engine", manifest.engine && Map.take(manifest.engine, [:name, :version]))
    |> put_present(
      "contracts",
      manifest.contracts |> Enum.sort_by(& &1.name) |> Enum.map(&contract_map/1)
    )
    |> put_present(
      "needs",
      manifest.needs |> sort_egress() |> sort_reply_domains() |> put_subscribes(manifest)
    )
    |> put_present("serves", manifest.serves && Enum.sort_by(manifest.serves, & &1["name"]))
    |> put_sign_in(manifest.sign_in)
  end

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

  # D-175: a utility service offers nothing, and its `offers`, left out or empty, is left out, so
  # both make one version. An application's offers are never empty.
  defp offers_map(nil), do: nil

  defp offers_map(offers) do
    %{}
    |> put_present(
      "capabilities",
      offers.capabilities |> Enum.sort_by(& &1.name) |> Enum.map(&capability_map/1)
    )
    |> put_present("roles", offers.roles |> Enum.sort_by(& &1.name) |> Enum.map(&role_map/1))
    |> put_present(
      "publishes",
      offers.publishes |> Enum.sort_by(& &1.name) |> Enum.map(&publication_map/1)
    )
  end

  # D-41: a publication's fields and the fields that make two deliveries one fact are sets, so
  # their order makes no new version; an empty `idempotent_on` is left out.
  defp publication_map(publication) do
    %{
      "name" => publication.name,
      "fields" =>
        publication.fields
        |> Enum.sort_by(& &1.name)
        |> Enum.map(&%{"name" => &1.name, "type" => &1.type})
    }
    |> put_present(
      "idempotent_on",
      publication.idempotent_on && Enum.sort(publication.idempotent_on)
    )
  end

  # D-41: the subscriptions as read, sorted, each with its consumers sorted, in place of what the
  # document wrote; none is no key, so a v10 that subscribes to nothing has the digest of one that
  # leaves it out.
  defp put_subscribes(nil, _manifest), do: nil

  defp put_subscribes(needs, %V2{subscribes: []}), do: Map.delete(needs, "subscribes")

  defp put_subscribes(needs, %V2{subscribes: subscribes}) do
    Map.put(
      needs,
      "subscribes",
      subscribes
      |> Enum.sort_by(& &1.name)
      |> Enum.map(&%{"name" => &1.name, "consumers" => Enum.sort(&1.consumers)})
    )
  end

  # D-135: the hosts are a set, each host and port once, so their order makes no new version. An
  # entry is kept as written, a port left out included; it sorts as the port it means.
  defp sort_egress(%{"egress" => [_ | _] = egress} = needs),
    do: %{needs | "egress" => Enum.sort_by(egress, &{&1["host"], egress_port(&1)})}

  defp sort_egress(needs), do: needs

  # D-140: the reply domains are a set, each once, so their order makes no new version either.
  defp sort_reply_domains(%{"mail" => %{"reply_domains" => [_ | _] = domains} = mail} = needs),
    do: %{needs | "mail" => %{mail | "reply_domains" => Enum.sort(domains)}}

  defp sort_reply_domains(needs), do: needs

  # D-69: `sign_in: {}` means something, so it is not left out as an empty object is.
  defp put_sign_in(map, nil), do: map

  defp put_sign_in(map, %{} = sign_in) do
    case Enum.sort(Map.get(sign_in, "applications", [])) do
      [] -> Map.put(map, "sign_in", %{})
      applications -> Map.put(map, "sign_in", %{"applications" => applications})
    end
  end

  # Only the declaration a capability has is written, so a manifest of commands keeps the digest it
  # had before queries and recordings could be offered (D-73).
  defp capability_map(capability) do
    %{
      "name" => capability.name,
      "label" => capability.label,
      "principals" => Enum.sort(capability.principals)
    }
    |> put_present("command", capability.command)
    |> put_present("query", capability.query)
    |> put_present("record", capability.record)
    |> put_present("process", capability.process)
  end

  # D-112: a grant rule is written only when it names a role, so a manifest without one keeps the
  # digest it had before roles could carry one.
  defp role_map(role) do
    %{"name" => role.name, "label" => role.label, "capabilities" => Enum.sort(role.capabilities)}
    |> put_present("may_grant", role.may_grant && Enum.sort(role.may_grant))
  end

  defp contract_map(contract) do
    %{"name" => contract.name, "version" => contract.version, "digest" => contract.digest}
  end

  # An empty list or object, or a missing value, means the same as leaving the field out, so none
  # makes a new version.
  defp put_present(map, _key, nil), do: map
  defp put_present(map, _key, []), do: map
  defp put_present(map, _key, empty) when empty == %{}, do: map

  defp put_present(map, key, %{} = value),
    do: Map.put(map, key, Map.new(value, fn {k, v} -> {to_string(k), v} end))

  defp put_present(map, key, value), do: Map.put(map, key, value)

  @doc """
  The authority form of a manifest in its canonical form, of any version: everything it says about
  authority, and nothing else (D-52). It holds `application`, `capabilities` and `roles` at its top
  level, each role with its grant rule when it has one (D-112), v2's taken out of `offers`, from
  v10 `publishes`, each publication whole, left out when there is none (D-41), and, under `needs`,
  the keys of v2's `needs` marked as authority (`V2.authority_needs/0`), left out when there are
  none; `subscribes` by the names alone. Under `needs` they cannot take
  the place of the offers, whatever they are named. `engine` is not in it, nor, since D-76,
  `contracts` or a capability's `process`: they grant nothing, and no review shows them, so a change
  to them alone must not ask for `ehos.application.register`.
  A utility service's manifest offers nothing, so its `capabilities` and `roles` are empty lists,
  still written, and every reader of the form finds both (D-175).

  Its lists are sorted because the canonical form's are, so it is built from a canonical form: a
  version's stored document, or `canonical_map/1`'s. A version newer than this EHOS reads, which a
  newer release stored while EHOS is upgraded, raises `Ehos.Applications.Manifest.NewerVersion`,
  answered with 503 (#895).
  """
  @spec authority_form(map()) :: map()
  def authority_form(%{"schema" => schema} = canonical) when schema in @v2_schemas do
    offers = offers(canonical)

    authority(canonical, offers)
    |> put_present("publishes", offers["publishes"])
    |> put_present("needs", authority_needs(canonical["needs"] || %{}))
  end

  def authority_form(%{"schema" => @schema} = canonical), do: authority(canonical, canonical)

  # A version later than any this release reads was stored by a newer one, while EHOS is
  # upgraded: what it grants is not this release's to say (#895). Anything else is no version.
  def authority_form(%{"schema" => "ehos.manifest/v" <> number = schema}) do
    if number =~ ~r/\A[1-9][0-9]{0,3}\z/ and String.to_integer(number) > @newest,
      do: raise(__MODULE__.NewerVersion, schema: schema),
      else: raise(FunctionClauseError, module: __MODULE__, function: :authority_form, arity: 1)
  end

  # D-175: a utility service's canonical form has no offers, and its authority form offers
  # nothing. Any other canonical form without them is not one EHOS wrote, and raises.
  defp offers(%{"offers" => offers}), do: offers
  defp offers(%{"kind" => "service"}), do: %{"capabilities" => [], "roles" => []}

  # An empty one says nothing, so `egress: []` and no egress are one authority; a host's port is
  # written as the one it means, so a port left out and 443 are one authority too (D-135).
  defp authority_needs(needs) do
    for key <- V2.authority_needs(),
        value = needs[key],
        value not in [nil, [], %{}],
        into: %{},
        do: {key, authority_need(key, value)}
  end

  defp authority_need("egress", egress),
    do: Enum.map(egress, &%{"host" => &1["host"], "port" => egress_port(&1)})

  # D-41: a subscription is granted by its name; its consumers grant nothing, as decided with
  # Stage 17's plan (#1907).
  defp authority_need("subscribes", subscribes), do: Enum.map(subscribes, & &1["name"])

  # A port written 443.0 is 443, so every reader of the form gets an integer.
  defp egress_port(entry), do: entry |> Map.get("port", Egress.default_port()) |> trunc()

  # One builder for every version, so that a v1 and a v2 that offer the same keep one digest.
  defp authority(canonical, offers) do
    %{
      "application" => Map.fetch!(canonical, "application"),
      "capabilities" => offers |> Map.fetch!("capabilities") |> Enum.map(&authority_capability/1),
      "roles" => Map.fetch!(offers, "roles")
    }
  end

  # D-76: a capability's `process` names the business process of its contract, and grants nothing.
  defp authority_capability(capability), do: Map.delete(capability, "process")

  @doc """
  What kind of workload a valid manifest is (D-175): `:service` when its `ehos.yaml` says
  `kind: service`, and `:application` otherwise, as every manifest before `ehos.manifest/v9` is.
  """
  @spec kind(t() | V2.t()) :: :application | :service
  def kind(%V2{runtime: %EhosYaml{kind: kind}}), do: kind
  def kind(%__MODULE__{}), do: :application

  @doc "The authority digest of an authority form (`authority_form/1`): the digest of its RFC 8785 bytes."
  @spec authority_digest(map()) :: String.t()
  def authority_digest(authority), do: authority |> Jcs.encode() |> digest()

  @doc "The digest of a manifest's canonical bytes: `sha256:` and the lowercase hex SHA-256."
  @spec digest(String.t()) :: String.t()
  def digest(canonical) do
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, canonical), case: :lower)
  end
end
