defmodule Ehos.Dev.Server.Provider do
  @moduledoc """
  What `Ehos.Dev.Server` needs to know about the cloud an installation's server is on (D-83): its
  OpenTofu module, the module's variables and where their credentials come from, the server's
  resource address, and how the provider says it has no capacity and shows a new server's host
  keys. Everything else, the cloud-init document, the state, the tunnel and the install above
  it, is the same on every provider.

  The credentials stay where the provider's own tools keep them: `~/.oci/config` for Oracle, an
  AWS profile in `~/.aws`, and Google's Application Default Credentials. None is written to the
  installation's variables.
  """

  @providers %{"oci" => :oci, "aws" => :aws, "gcp" => :gcp}

  @typedoc "A provider an installation's server can be on."
  @type t :: :oci | :aws | :gcp

  @typedoc """
  Where `up` made an installation's server, as `installation.json` keeps it: the provider, what
  says which server it is (`identity/1`), and what the next command should use again, such as the
  profile. `nil` before the first apply.
  """
  @type place :: %{String.t() => term()} | nil

  @doc "The providers' names, as `--provider` takes them."
  @spec names() :: [String.t()]
  def names, do: @providers |> Map.keys() |> Enum.sort()

  @doc """
  The provider a name gives.

      iex> Ehos.Dev.Server.Provider.parse("aws")
      {:ok, :aws}
  """
  @spec parse(term()) :: {:ok, t()} | {:error, String.t()}
  def parse(name) do
    case Map.fetch(@providers, name) do
      {:ok, provider} ->
        {:ok, provider}

      :error ->
        {:error, "The provider is one of #{Enum.join(names(), ", ")}, not #{inspect(name)}"}
    end
  end

  @doc "The provider's name, as `parse/1` reads it."
  @spec name(t()) :: String.t()
  def name(provider), do: Atom.to_string(provider)

  @doc "The provider's OpenTofu module, from the repository's root."
  @spec module(t()) :: String.t()
  def module(provider), do: "deploy/tofu/#{name(provider)}"

  @doc "The server's resource address in the provider's module."
  @spec instance(t()) :: String.t()
  def instance(:oci), do: "oci_core_instance.server"
  def instance(:aws), do: "aws_instance.server"
  def instance(:gcp), do: "google_compute_instance.server"

  @doc """
  Where an operator compares the host keys `up` trusted on first contact: cloud-init writes their
  fingerprints to the instance's console output, which no one between the workstation and the
  server can change.
  """
  @spec console(t()) :: String.t()
  def console(:oci), do: "the console history of the instance in Oracle's console"

  def console(:aws),
    do: "the instance's system log in AWS's console (Actions, Monitor and troubleshoot)"

  def console(:gcp), do: "the serial port output of the instance in Google Cloud's console"

  @doc """
  What to try when the provider had no machine of that shape in that zone, or `""` when the output
  says nothing of the kind.
  """
  @spec capacity_hint(t(), String.t()) :: String.t()
  def capacity_hint(:oci, output) do
    if output =~ "Out of host capacity",
      do:
        "\nOracle has no Ampere capacity there now: run it again later, or, where the region " <>
          "has more than one availability domain, with another --availability-domain (from 0)",
      else: ""
  end

  def capacity_hint(provider, output) when provider in [:aws, :gcp] do
    if output =~ ~r/InsufficientInstanceCapacity|ZONE_RESOURCE_POOL_EXHAUSTED/,
      do:
        "\nThe provider has no machine of that type in that zone now: run it again later, or " <>
          "with another --availability-domain (from 0), which picks another of the region's zones",
      else: ""
  end

  @doc """
  The module's variables that depend on the provider, from `opts`, the installation's recorded
  `place`, the environment and the provider's own configuration, in that order. A first `up` that
  failed before anything was made recorded nothing, so it binds nothing.

  ## Options

    * `:oci_config` and `:oci_profile` — Oracle's configuration file and profile, which name the
      tenancy and region. Default to `~/.oci/config` and the recorded profile, or `DEFAULT`.
    * `:aws_profile` — the AWS profile, from `~/.aws`. Defaults to the recorded one, then
      `AWS_PROFILE`, then `default`. The account is pinned by its ID once known, whatever the
      profile (`aws_account_id`, the provider's `allowed_account_ids`).
    * `:gcp_project` — the GCP project. Defaults to the recorded one, then `GOOGLE_CLOUD_PROJECT`.
    * `:region` — on AWS and GCP. Defaults to the recorded one, then `eu-central-1` or
      `europe-west3` (D-83). On Oracle the region is the profile's.
    * `:env` — reads an environment variable, for tests. Defaults to `System.get_env/1`.
  """
  @spec variables(t(), keyword(), place()) :: {:ok, map()} | {:error, String.t()}
  def variables(provider, opts, nil), do: variables(provider, opts, %{})

  def variables(:oci, opts, place) do
    path = opts |> Keyword.get(:oci_config, "~/.oci/config") |> Path.expand()
    profile = opts[:oci_profile] || place["oci_profile"] || "DEFAULT"

    if opts[:region],
      do:
        {:error, "On Oracle the region is the profile's, in #{path}; --region is for AWS and GCP"},
      else: oci_variables(path, profile)
  end

  def variables(:aws, opts, place) do
    env = Keyword.get(opts, :env, &System.get_env/1)

    profile =
      opts[:aws_profile] || place["aws_profile"] || present(env.("AWS_PROFILE")) || "default"

    {:ok,
     %{
       region: opts[:region] || place["region"] || "eu-central-1",
       aws_profile: profile,
       aws_account_id: place["aws_account_id"] || ""
     }}
  end

  def variables(:gcp, opts, place) do
    env = Keyword.get(opts, :env, &System.get_env/1)

    case opts[:gcp_project] || place["project"] || present(env.("GOOGLE_CLOUD_PROJECT")) do
      nil ->
        {:error,
         "Name the GCP project with --gcp-project, and sign in with " <>
           "`gcloud auth application-default login` (D-83)"}

      project ->
        {:ok, %{project: project, region: opts[:region] || place["region"] || "europe-west3"}}
    end
  end

  # The path is the operator's own option or their home directory, in a Mix task they run.
  # sobelow_skip ["Traversal.FileModule"]
  defp oci_variables(path, profile) do
    case File.read(path) do
      {:ok, contents} ->
        with {:ok, oci} <- parse_oci_config(contents, profile),
             do: {:ok, %{tenancy_ocid: oci.tenancy, region: oci.region, oci_profile: profile}}

      {:error, _reason} ->
        {:error, "#{path} is missing. Create an API key in Oracle Cloud's console (D-77)"}
    end
  end

  @doc """
  What `installation.json` records from the module's variables: the provider, its `identity/1`,
  and the profile the next command uses again.
  """
  @spec place(t(), map()) :: %{String.t() => term()}
  def place(provider, vars) do
    vars = Map.new(vars, fn {key, value} -> {to_string(key), value} end)
    remembered = %{oci: ~w(oci_profile), aws: ~w(aws_profile), gcp: []}

    vars
    |> Map.take(identity(provider) ++ remembered[provider])
    |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.put("provider", name(provider))
  end

  @doc """
  What makes a server this one and not another: the account and the region. A plan with another
  of either would refresh the state against a place where nothing of the installation is, drop
  every resource from it and make them all again, leaving the first server running where no
  command reaches it. On AWS the account is its ID, recorded after the first apply: a profile is
  only a name for one.
  """
  @spec identity(t()) :: [String.t()]
  def identity(:oci), do: ~w(tenancy_ocid region)
  def identity(:aws), do: ~w(aws_account_id region)
  def identity(:gcp), do: ~w(project region)

  @doc """
  The recorded `place`'s identity that `vars` would change, as `"key old → new"`, or none. A key
  the place does not hold yet, such as an AWS account before the first apply, changes nothing.
  """
  @spec moved(t(), place(), map()) :: [String.t()]
  def moved(_provider, nil, _vars), do: []

  def moved(provider, place, vars) do
    asked = place(provider, vars)

    for key <- identity(provider),
        Map.has_key?(place, key),
        Map.has_key?(asked, key),
        place[key] != asked[key],
        do: "#{key} #{place[key]} → #{asked[key]}"
  end

  @doc """
  An output of the module `up` records in the place after an apply, as `{output, key}`: on AWS,
  the account the server was made in, which the provider is then pinned to.
  """
  @spec pinned_output(t()) :: {String.t(), String.t()} | nil
  def pinned_output(:aws), do: {"account_id", "aws_account_id"}
  def pinned_output(_provider), do: nil

  @doc """
  The environment OpenTofu runs in, beyond the operator's: on AWS, every credential an operator
  may have exported for something else (static keys, a profile, a web identity, a container's) is
  taken out, so the recorded profile is the only source, and the account ID it is pinned to the
  check (D-83).
  """
  @spec env(t()) :: [{String.t(), nil}]
  def env(:aws) do
    for name <-
          ~w(AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_SECURITY_TOKEN
             AWS_ACCESS_KEY AWS_SECRET_KEY AWS_PROFILE AWS_DEFAULT_PROFILE
             AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN AWS_ROLE_SESSION_NAME
             AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_CREDENTIALS_RELATIVE_URI
             AWS_CONTAINER_AUTHORIZATION_TOKEN),
        do: {name, nil}
  end

  def env(_provider), do: []

  defp present(""), do: nil
  defp present(value), do: value

  @doc """
  Reads the tenancy and the region of `profile` from the contents of an OCI configuration file.

      iex> Ehos.Dev.Server.Provider.parse_oci_config("[DEFAULT]\\nuser=u\\ntenancy=ocid1.tenancy.oc1..t\\nregion=eu-frankfurt-1\\n", "DEFAULT")
      {:ok, %{tenancy: "ocid1.tenancy.oc1..t", region: "eu-frankfurt-1"}}
  """
  @spec parse_oci_config(String.t(), String.t()) ::
          {:ok, %{tenancy: String.t(), region: String.t()}} | {:error, String.t()}
  def parse_oci_config(contents, profile) do
    {_section, sections} =
      contents
      |> String.split(~r/\R/)
      |> Enum.map(&String.trim/1)
      |> Enum.reduce({nil, %{}}, &config_line/2)

    # A profile inherits what it does not set from [DEFAULT], as the OCI SDKs read it.
    case Map.merge(Map.get(sections, "DEFAULT", %{}), Map.get(sections, profile, %{})) do
      %{"tenancy" => tenancy, "region" => region} when tenancy != "" and region != "" ->
        {:ok, %{tenancy: tenancy, region: region}}

      _other ->
        {:error, "~/.oci/config has no `tenancy` and `region` in its [#{profile}] profile"}
    end
  end

  defp config_line("[" <> rest, {_section, sections}),
    do: {String.trim_trailing(rest, "]"), sections}

  defp config_line(line, {section, sections}) when is_binary(section) do
    case String.split(line, "=", parts: 2) do
      [key, value] ->
        {key, value} = {String.trim(key), String.trim(value)}
        {section, Map.update(sections, section, %{key => value}, &Map.put(&1, key, value))}

      _other ->
        {section, sections}
    end
  end

  defp config_line(_line, acc), do: acc
end
