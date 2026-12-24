defmodule Ehos.Applications.EhosYaml do
  @moduledoc """
  Reads `ehos.yaml`, what a workload needs in order to run, as its developer states it (D-51), into
  the one internal model EHOS keeps of every version of it.

  EHOS owns the format. Each version is a JSON Schema in `priv/schemas/`, frozen once released,
  served at `/schemas/<version>.json` and explained in `docs/ehos-yaml.md`, with a parser into
  this model. `validate/1` reads a file:

  1. the YAML is read into JSON's data model, and whatever JSON cannot say is refused: an anchor
     or an alias, a tag, a directive, a duplicate key, a key that is not a string, a second
     document, a number such as `.inf`, a NUL, bytes that are not UTF-8. So is what only makes a
     parser work: nesting deeper than 16 levels, more than 256 of `[` and `{`, a list of more than
     256 entries, a file of more than 64 KiB, a file the parser has not read within a second;
  2. `schema` names the version, and a file without it is refused, never guessed at;
  3. that version's schema validates the document, required keys and what depends on what
     included, and the rules it cannot say are checked beside it;
  4. the document is read into this model, and defaults are applied here, never written into the
     file or a manifest.

  A refusal lists every reason with the path of the value it is about and the line it is on.

  `ehos.yaml/v1` to `ehos.yaml/v9` exist; v2 adds `sign_in`, v3 `needs.people`, v4
  `needs.database.seed` and `needs.secrets`, v5 `needs.egress`, v6 `needs.mail`, v7
  `needs.compute`, v8 `kind` and `needs.services`, and v9 makes `needs.people` a mapping. Each later
  version adds a schema, a parser and a conversion from the one before it, which changes no meaning: `converted/1` gives a document of an older version in the newest.
  """

  alias Ehos.Applications.EhosYaml.{
    Compute,
    Database,
    Egress,
    Health,
    Mail,
    Path,
    People,
    Secret,
    Serve,
    Service,
    SignIn,
    V1,
    V2,
    V3,
    V4,
    V5,
    V6,
    V7,
    V8,
    V9,
    Yaml
  }

  alias Ehos.Applications.Manifest.V2, as: ManifestV2

  @enforce_keys [:version, :health]
  defstruct [
    :version,
    :application,
    :database,
    :health,
    :sign_in,
    :people,
    :mail,
    :compute,
    kind: :application,
    serves: [],
    secrets: [],
    egress: [],
    services: []
  ]

  @typedoc """
  A file as EHOS reads it: the version it was written in, whether it is an application's or a
  utility service's (D-175), the application it names, if any, the database it needs, if any, what it serves, where it is probed, whether it signs people in,
  what it asks of the people (`:read` to v8, D-81; its parts from v9, D-259), the secrets it is given (D-99), the hosts
  outside the installation it reaches (D-135), the mail it asks to send (D-140), the CPU and
  memory it asks for (D-143), and the utility services it calls (D-175).
  """
  @type t :: %__MODULE__{
          version: String.t(),
          kind: :application | :service,
          application: String.t() | nil,
          database: Database.t() | nil,
          serves: [Serve.t()],
          health: Health.t(),
          sign_in: SignIn.t() | nil,
          people: :read | People.t() | nil,
          mail: Mail.t() | nil,
          compute: Compute.t() | nil,
          secrets: [Secret.t()],
          egress: [Egress.t()],
          services: [Service.t()]
        }

  @typedoc """
  One reason a file is refused: the path of the value it is about (`serves[1].port`, or `""` for
  the file as a whole), the line that value is on when it is known, and what is wrong with it.
  """
  @type error :: %{path: String.t(), line: pos_integer() | nil, message: String.t()}

  @versions %{
    "ehos.yaml/v1" => V1,
    "ehos.yaml/v2" => V2,
    "ehos.yaml/v3" => V3,
    "ehos.yaml/v4" => V4,
    "ehos.yaml/v5" => V5,
    "ehos.yaml/v6" => V6,
    "ehos.yaml/v7" => V7,
    "ehos.yaml/v8" => V8,
    "ehos.yaml/v9" => V9
  }
  @latest "ehos.yaml/v9"
  @max_bytes 65_536
  @max_errors 50
  @max_length 256

  @doc "The versions EHOS accepts, oldest first."
  @spec versions() :: [String.t()]
  def versions, do: @versions |> Map.keys() |> Enum.sort_by(&version_number/1)

  defp version_number("ehos.yaml/v" <> number), do: String.to_integer(number)

  @doc "The newest version, which a file in an older one is converted to."
  @spec latest() :: String.t()
  def latest, do: @latest

  @doc "The largest file read, in bytes."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  The JSON Schema of `version`, byte for byte as the release carries it in
  `priv/schemas/<version>.json`.
  """
  @spec schema_document(String.t()) :: {:ok, String.t()} | :error
  def schema_document(version) do
    with {:ok, module} <- Map.fetch(@versions, version), do: {:ok, module.document()}
  end

  @doc "The JSON Schema of `version`, decoded."
  @spec schema(String.t()) :: {:ok, map()} | :error
  def schema(version) do
    with {:ok, module} <- Map.fetch(@versions, version), do: {:ok, module.schema()}
  end

  @doc """
  Reads an `ehos.yaml` file.

  Returns the internal model, or every reason the file is refused, sorted by line, those with no line
  first: at most 50, then one more saying how many are not listed, each cut to
  256 code points.
  """
  @spec validate(binary()) :: {:ok, t()} | {:error, [error()]}
  def validate(text) when is_binary(text) do
    with {:ok, model, _data} <- validate_decoded(text), do: {:ok, model}
  end

  # The model, with the file as decoded, as it is written.
  defp validate_decoded(text) when byte_size(text) > @max_bytes do
    {:error,
     finish(
       [error([], "the file is #{byte_size(text)} bytes; at most #{@max_bytes} are read")],
       %{}
     )}
  end

  defp validate_decoded(text) do
    case Yaml.decode(text) do
      {:ok, data, lines} -> read_decoded(data, lines)
      {:error, errors} -> {:error, finish(errors, %{})}
    end
  end

  defp read_decoded(data, lines) do
    case dispatch(data) do
      {:ok, model} -> {:ok, model, data}
      {:error, errors} -> {:error, finish(errors, lines)}
    end
  end

  @doc """
  Reads a document already decoded into JSON's data model, such as the keys of `ehos.yaml` a
  manifest carries, with the version it names in `schema`.

  It is held first to the bounds a file's reader keeps, nesting at most 16 levels and no list of
  more than 256 entries, and to one a file needs no rule for, since its 64 KiB bound its keys: no
  mapping of more than 256 keys. A document past one of them is refused by that reason alone,
  where a file would be refused for each key. Every reason is returned, none left out: the
  manifest that carries the keys lists them among its own, and counts what it leaves out itself.
  """
  @spec read(term()) :: {:ok, t()} | {:error, [error()]}
  def read(data) do
    read = with :ok <- Yaml.within_bounds(data), do: dispatch(data)
    with {:error, errors} <- read, do: {:error, finish(errors, %{}, :all)}
  end

  @doc """
  `document`, an `ehos.yaml` decoded and of a version EHOS accepts, written in the newest one
  (D-51): converted one version at a time, each conversion changing no meaning. A document already
  in the newest version is returned as it is; anything else is `:error`.
  """
  @spec converted(term()) :: {:ok, map()} | :error
  def converted(%{"schema" => "ehos.yaml/v1"} = document), do: converted(V2.from_v1(document))
  def converted(%{"schema" => "ehos.yaml/v2"} = document), do: converted(V3.from_v2(document))
  def converted(%{"schema" => "ehos.yaml/v3"} = document), do: converted(V4.from_v3(document))
  def converted(%{"schema" => "ehos.yaml/v4"} = document), do: converted(V5.from_v4(document))
  def converted(%{"schema" => "ehos.yaml/v5"} = document), do: converted(V6.from_v5(document))
  def converted(%{"schema" => "ehos.yaml/v6"} = document), do: converted(V7.from_v6(document))
  def converted(%{"schema" => "ehos.yaml/v7"} = document), do: converted(V8.from_v7(document))
  def converted(%{"schema" => "ehos.yaml/v8"} = document), do: converted(V9.from_v8(document))
  def converted(%{"schema" => @latest} = document), do: {:ok, document}
  def converted(_document), do: :error

  @doc """
  The model as a JSON document with string keys: every key the version has, defaults applied, and
  `nil` for what the file does not ask for. It is what EHOS reads, not what the file says, so it
  is shown and never stored as the file.
  """
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = model) do
    %{
      "schema" => model.version,
      "application" => model.application,
      "needs" => needs(model),
      "serves" => Enum.map(model.serves, &Map.from_struct/1),
      "health" => Map.from_struct(model.health)
    }
    |> then(&if("sign_in" in keys(model.version), do: put_sign_in(&1, model.sign_in), else: &1))
    |> then(
      &if(kind?(model.version), do: Map.put(&1, "kind", Atom.to_string(model.kind)), else: &1)
    )
    |> stringify()
  end

  @doc "The top-level keys of `version`, from its schema; none for a version EHOS does not accept."
  @spec keys(String.t()) :: [String.t()]
  def keys(version) do
    case schema(version) do
      {:ok, schema} -> schema |> Map.fetch!("properties") |> Map.keys() |> Enum.sort()
      :error -> []
    end
  end

  # Every key the version's needs has, as the file gives it or nil: database as a mapping of the
  # keys the version's database has, people as its one value or, from v9, its parts, mail as its
  # level and reply domains, compute as the keys it names, secrets, egress and services as lists,
  # empty for none.
  defp needs(model) do
    for key <- need_keys(model.version), into: %{}, do: {key, need(key, model)}
  end

  defp need("database", model), do: model.database && database(model.database, model.version)
  defp need("people", model), do: model.people && people(model.people)
  defp need("mail", model), do: model.mail && mail(model.mail)
  defp need("compute", model), do: model.compute && Compute.to_map(model.compute)
  defp need("secrets", model), do: Enum.map(model.secrets, &Map.from_struct/1)
  defp need("egress", model), do: Enum.map(model.egress, &Map.from_struct/1)
  defp need("services", model), do: Enum.map(model.services, &Map.from_struct/1)

  defp people(:read), do: "read"

  defp people(%People{list: list, capabilities: capabilities}),
    do: %{
      "list" => Atom.to_string(list),
      "capabilities" => capabilities && Atom.to_string(capabilities)
    }

  defp mail(%Mail{level: level, reply_domains: domains}),
    do: %{"level" => Atom.to_string(level), "reply_domains" => domains}

  defp database(%Database{} = database, version) do
    keys = version |> database_keys() |> Enum.map(&String.to_existing_atom/1)
    database |> Map.from_struct() |> Map.take(keys)
  end

  @doc "Whether `version` has `needs.secrets` (D-99)."
  @spec needs_secrets?(String.t()) :: boolean()
  def needs_secrets?(version), do: "secrets" in need_keys(version)

  @doc "Whether `version` has `needs.egress` (D-135)."
  @spec needs_egress?(String.t()) :: boolean()
  def needs_egress?(version), do: "egress" in need_keys(version)

  @doc "Whether `version` has `needs.mail` (D-140)."
  @spec needs_mail?(String.t()) :: boolean()
  def needs_mail?(version), do: "mail" in need_keys(version)

  @doc "Whether `version` has `needs.compute` (D-143)."
  @spec needs_compute?(String.t()) :: boolean()
  def needs_compute?(version), do: "compute" in need_keys(version)

  @doc "Whether `version` has `needs.services` (D-175)."
  @spec needs_services?(String.t()) :: boolean()
  def needs_services?(version), do: "services" in need_keys(version)

  @doc "Whether `version` has `kind`, so a file of it may be a utility service's (D-175)."
  @spec kind?(String.t()) :: boolean()
  def kind?(version), do: "kind" in keys(version)

  @doc "Whether `version` has `needs.people` (D-81)."
  @spec needs_people?(String.t()) :: boolean()
  def needs_people?(version), do: "people" in need_keys(version)

  # The keys of the version's needs, and of its database, from its schema: read when asked, so
  # this module does not depend on its parsers when it compiles.
  defp need_keys(version), do: keys_at(version, ["properties", "needs", "properties"])

  defp database_keys(version) do
    keys_at(version, ~w(properties needs properties database properties))
  end

  defp keys_at(version, path) do
    case schema(version) do
      {:ok, schema} -> schema |> get_in(path) |> Map.keys()
      :error -> []
    end
  end

  # v2's sign_in: absent is nil, as for every key the file does not ask for.
  defp put_sign_in(map, nil), do: Map.put(map, "sign_in", nil)

  defp put_sign_in(map, %SignIn{} = sign_in),
    do: Map.put(map, "sign_in", Map.from_struct(sign_in))

  defp stringify(%{} = map),
    do: Map.new(map, fn {key, value} -> {to_string(key), stringify(value)} end)

  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(value), do: value

  @doc """
  The keys added when this file is extended into an application manifest, and where each value
  comes from (D-52): by `ehos_contract`'s generator for an application, and by the console's
  upload for a utility service, which adds `schema` and `ehos_yaml` alone (D-175). Neither changes
  a key of the file but `schema`, whose value it keeps as `ehos_yaml`; an `application` the file
  names is kept as well.
  """
  @spec manifest_additions(t()) :: [{String.t(), String.t()}]
  def manifest_additions(%__MODULE__{} = model) do
    manifest_version = manifest_version(model.version)

    [
      {"schema", "#{manifest_version}, in place of #{model.version}"},
      {"ehos_yaml", model.version}
    ] ++ offered(model)
  end

  # D-175: a utility service offers nothing and has no contract, so nothing comes from one.
  defp offered(%__MODULE__{kind: :service}), do: []

  defp offered(model) do
    if(model.application,
      do: [],
      else: [{"application", "from the contract, when the manifest is generated"}]
    ) ++
      [
        {"engine", "from the contracts: the library and version that run them"},
        {"contracts",
         "from the contracts, when the generator writes them: each one's id, version and digest"},
        {"offers", "from the contracts: the capabilities and roles they declare"}
      ]
  end

  @doc """
  The application manifest of a utility service, written from its `ehos.yaml` alone, as D-175 has
  `ehosctl` write it too: every key of the file as the file has it, `schema` named by the first
  manifest version that takes the file's version, and the file's version kept as `ehos_yaml`.
  Nothing is added for offers: a utility service offers nothing.

  Returns the manifest as JSON, or each reason the file is refused, `line N, path: reason`: the
  reasons `validate/1` gives, or that the file is an application's, whose manifest the generator
  writes from its contracts.
  """
  @spec service_manifest(binary()) :: {:ok, binary()} | {:error, [String.t()]}
  def service_manifest(text) when is_binary(text) do
    with {:ok, model, data} <- validated(text),
         :ok <- a_service(model) do
      {:ok,
       data
       |> Map.put("schema", manifest_version(model.version))
       |> Map.put("ehos_yaml", model.version)
       |> Jason.encode!()}
    end
  end

  defp validated(text) do
    case validate_decoded(text) do
      {:ok, model, data} -> {:ok, model, data}
      {:error, errors} -> {:error, Enum.map(errors, &said/1)}
    end
  end

  defp said(%{line: nil, path: "", message: message}), do: message
  defp said(%{line: nil, path: path, message: message}), do: "#{path}: #{message}"
  defp said(%{line: line, path: "", message: message}), do: "line #{line}: #{message}"
  defp said(%{line: line, path: path, message: message}), do: "line #{line}, #{path}: #{message}"

  defp a_service(%__MODULE__{kind: :service}), do: :ok

  defp a_service(%__MODULE__{}),
    do:
      {:error,
       [
         "the file is an application's, whose manifest ehos_contract writes from its " <>
           "contracts: upload that manifest, or say kind: service in a utility service's file"
       ]}

  # D-81: the oldest manifest version that takes the file's version, so an older file's stays v2.
  defp manifest_version(version),
    do: Enum.find(ManifestV2.schemas(), &(version in ManifestV2.ehos_yamls(&1)))

  defp dispatch(%{"schema" => version} = data) when is_map_key(@versions, version),
    do: Map.fetch!(@versions, version).read(data)

  defp dispatch(%{"schema" => version}) when is_binary(version) do
    {:error,
     [
       error(
         ["schema"],
         "#{version} is not a version EHOS accepts; it accepts #{Enum.join(versions(), ", ")}"
       )
     ]}
  end

  defp dispatch(%{"schema" => _other}),
    do: {:error, [error(["schema"], "must be a string naming a version, such as #{@latest}")]}

  defp dispatch(%{}) do
    {:error,
     [
       error(
         ["schema"],
         "is required: it names the version the file is written in, such as #{@latest}"
       )
     ]}
  end

  defp dispatch(_other), do: {:error, [error([], "the file must be a mapping of keys to values")]}

  # Each reason gets the line of its value or, for a key that is missing, of the nearest value
  # around it.
  defp finish(errors, lines, listed \\ @max_errors) do
    errors
    |> Enum.map(fn error ->
      %{
        path: error.path |> Path.to_string() |> Ehos.Text.cut(@max_length),
        line: error.line || line(lines, error.path),
        message: Ehos.Text.cut(error.message, @max_length)
      }
    end)
    |> Enum.uniq()
    |> Enum.sort_by(&{&1.line || 0, &1.path, &1.message})
    |> at_most(listed)
  end

  defp line(lines, path) do
    case Map.fetch(lines, path) do
      {:ok, line} -> line
      :error when path == [] -> nil
      :error -> line(lines, Enum.drop(path, -1))
    end
  end

  defp at_most(errors, :all), do: errors

  defp at_most(errors, max) do
    case Enum.split(errors, max) do
      {listed, []} -> listed
      {listed, rest} -> listed ++ [%{path: "", line: nil, message: more(length(rest))}]
    end
  end

  defp more(1), do: "and 1 more reason, not listed"
  defp more(count), do: "and #{count} more reasons, not listed"

  defp error(path, message), do: %{path: path, line: nil, message: message}
end
