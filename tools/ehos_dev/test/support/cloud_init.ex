defmodule Ehos.Dev.CloudInit do
  @moduledoc """
  A new server's first-boot document, `deploy/tofu/cloud-init/k3s.yaml.tftpl`, rendered for a test by
  OpenTofu's own `templatefile()`, the function every module renders it with.
  """

  import ExUnit.Assertions, only: [flunk: 1]

  @doc "The paths of the files that make a server write its own lines for EHOS (D-245)."
  @spec server_logs_paths() :: [Path.t()]
  def server_logs_paths,
    do: ~w(/etc/tmpfiles.d/ehos.conf /etc/rsyslog.d/40-ehos.conf /etc/logrotate.d/ehos)

  @doc "The files the document writes, by path."
  @spec files(Path.t()) :: %{Path.t() => String.t()}
  def files(tmp_dir), do: Map.new(document(tmp_dir)["write_files"], &{&1["path"], &1["content"]})

  @doc "The document as cloud-init reads it, for a server of any provider but Oracle."
  @spec document(Path.t()) :: map()
  def document(tmp_dir) do
    %{
      k3s_version: "v1.2.3+k3s4",
      k3s_install_sha256: String.duplicate("0", 64),
      provisioning_key_from_metadata: false
    }
    |> render(tmp_dir)
    |> YamlElixir.read_from_string!()
  end

  @doc """
  The document's text for `vars`. It needs OpenTofu, which `mix check` needs as well.

  `tofu console` reads its expression from standard input, which `System.cmd/3` cannot write, so a
  shell hands it over. The directory holds no configuration, so nothing has to be initialised. The
  values are the test's own constants, written into HCL strings as they are. The document comes back
  base64-encoded, so the console's quoting of a long string need not be parsed.
  """
  @spec render(%{atom() => String.t() | boolean()}, Path.t()) :: String.t()
  def render(vars, tmp_dir) do
    arguments = Enum.map_join(vars, ", ", &hcl_argument/1)
    expression = ~s[base64encode(templatefile("k3s.yaml.tftpl", {#{arguments}}))]

    {output, status} =
      System.cmd(
        "sh",
        [
          "-c",
          ~s(printf '%s\\n' "$1" | tofu -chdir="$2" console -no-color),
          "sh",
          expression,
          Ehos.Dev.path("deploy/tofu/cloud-init")
        ],
        # Nothing in the developer's environment changes what `tofu` runs or prints.
        env: [
          {"TF_DATA_DIR", tmp_dir},
          {"TF_IN_AUTOMATION", "1"},
          {"TF_LOG", nil},
          {"TF_LOG_CORE", nil},
          {"TF_LOG_PROVIDER", nil},
          {"TF_CLI_ARGS", nil},
          {"TF_CLI_ARGS_console", nil}
        ],
        stderr_to_stdout: true
      )

    case {status, output |> String.trim() |> String.trim("\"") |> Base.decode64()} do
      {0, {:ok, document}} ->
        document

      # 127: not on the PATH; 126: an asdf shim with no OpenTofu installed.
      {not_installed, _} when not_installed in [126, 127] ->
        flunk("`tofu` is not installed. Run `asdf install` in this directory:\n#{output}")

      _ ->
        flunk("`tofu console` exited with #{status} and printed:\n#{output}")
    end
  end

  # A boolean goes into HCL as it is, so that `%{ if }` reads it; anything else as a string.
  defp hcl_argument({name, value}) when is_boolean(value), do: "#{name} = #{value}"
  defp hcl_argument({name, value}), do: ~s(#{name} = "#{value}")
end
