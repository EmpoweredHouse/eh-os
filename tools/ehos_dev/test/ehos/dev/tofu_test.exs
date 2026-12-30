defmodule Ehos.Dev.TofuTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CloudInit
  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Tofu

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @tofu Ehos.Dev.path("deploy/tofu")

  # D-264: the API server's audit log: its policy, its file and the most it keeps.
  @audit_flags [
    "audit-policy-file=/etc/rancher/k3s/ehos-audit-policy.yaml",
    "audit-log-path=/var/log/ehos-apiserver/audit.log",
    "audit-log-maxsize=10",
    "audit-log-maxbackup=24",
    "audit-log-maxage=8"
  ]
  @oci Ehos.Dev.path("deploy/tofu/oci")

  test "finds each root module under deploy/tofu, the shared cloud-init document aside" do
    assert Tofu.root_modules(@tofu) ==
             [
               Ehos.Dev.path("deploy/tofu/aws"),
               Ehos.Dev.path("deploy/tofu/gcp"),
               @oci,
               Ehos.Dev.path("deploy/tofu/ovh")
             ]
  end

  test "checks the formatting, then initialises, validates and tests each module with the lock file read only",
       %{tmp_dir: tmp_dir} do
    modules = Tofu.root_modules(@tofu)
    mock_fmt_reported()
    mock_init_validate_and_test_reported(3 * length(modules))

    assert Tofu.check(runner: CommandRunnerMock, build: tmp_dir) == [
             {:ok, "tofu fmt", "#{@tofu} is formatted"}
             | Enum.map(
                 modules,
                 &{:ok, "tofu validate #{&1}", "#{&1} is valid and its tests pass"}
               )
           ]

    assert_received {:fmt, ["fmt", "-check", "-recursive", "-diff", "-no-color", @tofu]}

    assert_received {:tofu, ["-chdir=" <> @oci, "init" | init], env}
    assert "-backend=false" in init and "-lockfile=readonly" in init
    assert env["TF_PLUGIN_CACHE_DIR"] == Path.join(tmp_dir, "tofu-plugin-cache")
    assert String.starts_with?(env["TF_DATA_DIR"], tmp_dir)

    assert_received {:tofu, ["-chdir=" <> @oci, "validate", "-no-color"], _env}
    assert_received {:tofu, ["-chdir=" <> @oci, "test", "-no-color"], _env}
  end

  test "says what a module's tests found", %{tmp_dir: tmp_dir} do
    modules = Tofu.root_modules(@tofu)
    mock_fmt({"", 0})
    mock_test_failing(3 * length(modules))

    assert Tofu.check(runner: CommandRunnerMock, build: tmp_dir) == [
             {:ok, "tofu fmt", "#{@tofu} is formatted"}
             | Enum.map(
                 modules,
                 &{:error, "tofu validate #{&1}",
                  "`tofu test` exited with 1:\nFailure! 0 passed, 1 failed."}
               )
           ]
  end

  # #1487: the modules refuse what `ehosctl server allow --address` refuses, so a block wider than
  # /16 cannot reach a provider's firewall by running a module directly.
  test "every module tests that it refuses an SSH block wider than /16" do
    for module <- Tofu.root_modules(@tofu) do
      test_file = Path.join(module, "tests/ssh_from.tftest.hcl")
      assert File.exists?(test_file), "#{module} has no tests/ssh_from.tftest.hcl"
      assert File.read!(test_file) =~ ~r/expect_failures\s*=\s*\[var\.ssh_from\]/
    end
  end

  # Oracle's provider cannot be mocked for a whole plan, so its module tests the refusal alone:
  # every module holds the same rule, and the other modules' tests show that it admits a /16.
  test "every module holds the same rule for ssh_from, and three show it admits a /16" do
    for provider <- ["aws", "gcp", "ovh"] do
      tests = File.read!(Path.join([@tofu, provider, "tests/ssh_from.tftest.hcl"]))
      assert tests =~ ~s(run "admits_a_block_of_16_or_narrower"), "#{provider} admits no /16"
    end

    rules =
      for module <- Tofu.root_modules(@tofu) do
        variables = File.read!(Path.join(module, "variables.tf"))
        [rule] = Regex.run(~r/variable "ssh_from" \{.*?\n\}/s, variables)
        rule
      end

    assert [_rule] = Enum.uniq(rules)
  end

  test "says how to format and what validation found", %{tmp_dir: tmp_dir} do
    modules = Tofu.root_modules(@tofu)
    mock_fmt({"main.tf\n", 3})
    mock_validate_failing(2 * length(modules))

    assert Tofu.check(runner: CommandRunnerMock, build: tmp_dir) == [
             {:error, "tofu fmt", "run `tofu fmt -recursive #{@tofu}`:\nmain.tf\n"}
             | Enum.map(
                 modules,
                 &{:error, "tofu validate #{&1}",
                  "`tofu validate` exited with 1:\nError: Unsupported argument"}
               )
           ]
  end

  test "says how to install OpenTofu when it is missing", %{tmp_dir: tmp_dir} do
    mock_tofu_missing()
    missing = "`tofu` is not installed. Run `asdf install` in this directory"

    assert Tofu.check(runner: CommandRunnerMock, build: tmp_dir) == [
             {:error, "tofu fmt", missing}
             | Enum.map(Tofu.root_modules(@tofu), &{:error, "tofu validate #{&1}", missing})
           ]
  end

  # Every module installs one k3s, with the same pinned install script: a version bumped in one
  # alone would install another k3s there, or fail its checksum at boot. That it is the local
  # cluster's is Ehos.Dev.PinsTest's.
  test "every module pins one k3s, with one install script's checksum" do
    defaults =
      for module <- Tofu.root_modules(@tofu) do
        for name <- ["k3s_version", "k3s_install_sha256"], do: default!(module, name)
      end

    assert [[_version, _sha256]] = Enum.uniq(defaults)
  end

  # D-124: the address a server is reached at, and leaves from, outlives the server, so a server
  # made again keeps the console's host and what outside the installation admits by address. Each
  # module's `public_ip` is an address resource of its own, never the instance's: an Elastic IP,
  # a static address, or a reserved one beside an instance that takes no ephemeral one.
  test "every module's address is a resource of its own that outlives the server" do
    outlives = %{
      "aws" => "aws_eip.server.public_ip",
      "gcp" => "google_compute_address.server.address",
      "oci" => "oci_core_public_ip.server.ip_address",
      "ovh" => "openstack_networking_floatingip_v2.server.address"
    }

    for module <- Tofu.root_modules(@tofu) do
      provider = Path.basename(module)
      outputs = File.read!(Path.join(module, "outputs.tf"))

      assert [_, value] = Regex.run(~r/output "public_ip" \{.*?\n  value\s*=\s*(\S+)/s, outputs),
             "#{module}/outputs.tf has no public_ip"

      assert value == Map.fetch!(outlives, provider), "#{module}'s public_ip is #{value}"
    end

    main = File.read!(Ehos.Dev.path("deploy/tofu/oci/main.tf"))
    assert main =~ ~r/resource "oci_core_public_ip" "server" \{[^}]*lifetime\s*=\s*"RESERVED"/s
    assert main =~ ~r/assign_public_ip\s*=\s*false/
    refute main =~ ~r/assign_public_ip\s*=\s*true/

    # D-127: on OVHcloud the floating IP is bound to the server's port, a resource of its own that a
    # server made again is attached to, never to the instance.
    ovh = File.read!(Ehos.Dev.path("deploy/tofu/ovh/main.tf"))

    assert ovh =~
             ~r/resource "openstack_networking_floatingip_associate_v2" "server" \{[^}]*port_id\s*=\s*openstack_networking_port_v2\.server\.id/s

    assert ovh =~ ~r/network \{\s*port\s*=\s*openstack_networking_port_v2\.server\.id/
  end

  # A mistake in the first-boot document shows only on the next server made from nothing, as a
  # first boot in `status: error` (#261). So the document is rendered by OpenTofu's own
  # templatefile(), the function every module renders it with, and each command is parsed by dash,
  # the `sh` of the servers' Ubuntu and of CI. It needs OpenTofu, which `mix check` needs as well.
  test "the first-boot document renders to cloud-config whose commands parse as shell and install the pinned k3s",
       %{tmp_dir: tmp_dir} do
    version = "v1.2.3+k3s4"
    sha256 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    document =
      CloudInit.render(
        %{
          k3s_version: version,
          k3s_install_sha256: sha256,
          provisioning_key_from_metadata: false
        },
        tmp_dir
      )

    assert "#cloud-config\n" <> _ = document

    assert %{"write_files" => files, "runcmd" => [_ | _] = commands} =
             YamlElixir.read_from_string!(document)

    # cloud-init's YAML 1.1 reads an unquoted 0600 as a number; a quoted mode reaches it as written.
    assert [%{"permissions" => "0600", "content" => k3s_config}] =
             Enum.filter(files, &(&1["path"] == "/etc/rancher/k3s/config.yaml"))

    # D-117 (#823): k3s's Traefik is not installed; the installer installs EHOS's own. D-148: nor
    # k3s 1.37's Gateway API CRDs, installed the same way. D-241: the scheduler leaves 1Gi to k3s
    # and the system, and the kubelet evicts pods when less than 100Mi is available.
    # The admission plugin has the server take a new pod after that, and the threshold for ended pods
    # bounds what repeated evictions leave.
    assert %{
             "secrets-encryption" => true,
             "write-kubeconfig-mode" => "0600",
             "disable" => ["traefik", "gateway-api-crd"],
             "kubelet-arg" => [
               "system-reserved=memory=1Gi",
               "eviction-hard=memory.available<100Mi,imagefs.available<5%,nodefs.available<5%"
             ],
             "kube-apiserver-arg" => [
               "enable-admission-plugins=NodeRestriction,PodTolerationRestriction" | audit
             ],
             "kube-controller-manager-arg" => ["terminated-pod-gc-threshold=200"]
           } = YamlElixir.read_from_string!(k3s_config)

    assert audit == @audit_flags

    scripts = Enum.flat_map(commands, &shell_script/1)
    shell = posix_shell()

    for script <- scripts do
      {output, status} = System.cmd(shell, ["-n", "-c", script], stderr_to_stdout: true)
      assert status == 0, "`#{shell} -n` refused a command:\n#{output}"
    end

    assert [install] = Enum.filter(scripts, &String.contains?(&1, "k3s-install.sh"))
    assert "set -eu; " <> _ = install
    assert install =~ "'https://raw.githubusercontent.com/k3s-io/k3s/v1.2.3%2Bk3s4/install.sh'"
    assert install =~ "echo '#{sha256}  /root/k3s-install.sh' | sha256sum -c -;"
    assert install =~ "INSTALL_K3S_VERSION='#{version}' "

    # D-245: the server's own lines have their directory, and rsyslog its rule, before k3s starts a
    # pod whose mount would make the directory root's, where rsyslog writes nothing. D-264: the API
    # server's file is there too, or the API server makes one that its root alone reads.
    assert String.starts_with?(
             install,
             "set -eu; systemd-tmpfiles --create /etc/tmpfiles.d/ehos.conf; " <>
               "systemctl restart rsyslog; curl "
           )

    # The script runs only once its checksum has been checked.
    {check, _} = :binary.match(install, "sha256sum -c -")
    {run, _} = :binary.match(install, "sh /root/k3s-install.sh")
    assert check < run, "k3s-install.sh runs before its checksum is checked"
  end

  # D-208: on Oracle Cloud, the document also installs the script and the timer that add a new
  # provisioning key from the instance's metadata; on the other providers it does not. The script
  # is parsed by dash, as the commands are.
  test "the first-boot document installs the provisioning key's timer on Oracle Cloud alone",
       %{tmp_dir: tmp_dir} do
    vars = %{k3s_version: "v1.2.3+k3s4", k3s_install_sha256: String.duplicate("0", 64)}

    oracle =
      vars
      |> Map.put(:provisioning_key_from_metadata, true)
      |> CloudInit.render(tmp_dir)
      |> YamlElixir.read_from_string!()

    other =
      vars
      |> Map.put(:provisioning_key_from_metadata, false)
      |> CloudInit.render(tmp_dir)
      |> YamlElixir.read_from_string!()

    paths = fn document -> Enum.map(document["write_files"], & &1["path"]) end

    assert paths.(oracle) == [
             "/etc/rancher/k3s/config.yaml",
             "/etc/rancher/k3s/ehos-audit-policy.yaml",
             "/etc/tmpfiles.d/ehos.conf",
             "/etc/rsyslog.d/40-ehos.conf",
             "/etc/logrotate.d/ehos",
             "/usr/local/sbin/ehos-provisioning-key",
             "/etc/systemd/system/ehos-provisioning-key.service",
             "/etc/systemd/system/ehos-provisioning-key.timer"
           ]

    assert paths.(other) == [
             "/etc/rancher/k3s/config.yaml",
             "/etc/rancher/k3s/ehos-audit-policy.yaml",
             "/etc/tmpfiles.d/ehos.conf",
             "/etc/rsyslog.d/40-ehos.conf",
             "/etc/logrotate.d/ehos"
           ]

    assert ["systemctl", "enable", "--now", "ehos-provisioning-key.timer"] in oracle["runcmd"]

    refute Enum.any?(
             other["runcmd"],
             &(&1 == ["systemctl", "enable", "--now", "ehos-provisioning-key.timer"])
           )

    [script] =
      for %{"path" => "/usr/local/sbin/ehos-provisioning-key", "content" => content} <-
            oracle["write_files"],
          do: content

    assert "#!/bin/sh\nset -euf\n" <> _ = script
    shell = posix_shell()
    {output, status} = System.cmd(shell, ["-n", "-c", script], stderr_to_stdout: true)
    assert status == 0, "`#{shell} -n` refused the script:\n#{output}"
  end

  # D-245: cloud-init runs once, so a server that runs gets the files of its own lines by hand, from
  # the guide. Both must write the same files, or the two kinds of server send different lines.
  @tag evidence: "D-245"
  test "the guide gives a server that runs the same files for its own logs", %{tmp_dir: tmp_dir} do
    guide = File.read!(Ehos.Dev.path("docs/INSTALLING.md"))

    in_guide =
      ~r/^ *sudo tee (\S+) >\/dev\/null <<'EOF'\n(.*?)^ *EOF$/ms
      |> Regex.scan(guide, capture: :all_but_first)
      |> Map.new(fn [path, content] -> {path, unindent(content)} end)

    files = CloudInit.files(tmp_dir)

    for path <- ["/etc/rancher/k3s/ehos-audit-policy.yaml" | CloudInit.server_logs_paths()] do
      assert in_guide[path] == files[path], "docs/INSTALLING.md writes another #{path}"
    end

    # D-264: a drop-in, so k3s's own configuration, and D-241's flags in it, stay as they are.
    assert YamlElixir.read_from_string!(
             in_guide["/etc/rancher/k3s/config.yaml.d/ehos-audit.yaml"]
           ) ==
             %{"kube-apiserver-arg+" => @audit_flags}
  end

  # D-264: what the local and CI cluster records is what a server records, or the Cluster tests show
  # nothing about a server.
  @tag evidence: "D-264"
  test "the local cluster's API server has a server's audit policy and flags", %{tmp_dir: tmp_dir} do
    # ehos_platform's definition of the local cluster (D-268), whose audit policy is its
    # priv/k3d/audit-policy.yaml.
    k3d = EhosPlatform.K3d.Cluster.config(Ehos.Dev.Cluster.cluster())
    files = Map.new(k3d["files"], &{&1["destination"], &1["source"]})

    assert files["/etc/rancher/k3s/ehos-audit-policy.yaml"] ==
             CloudInit.files(tmp_dir)["/etc/rancher/k3s/ehos-audit-policy.yaml"]

    # A file the API server makes itself is readable by its root alone.
    assert files["/var/log/ehos-apiserver/audit.log"] == "\n"

    assert for(
             %{"arg" => "--kube-apiserver-arg=" <> flag} <- k3d["options"]["k3s"]["extraArgs"],
             do: flag
           ) == @audit_flags
  end

  # D-264: a body would hold a Secret's value.
  @tag evidence: "D-264"
  test "the audit policy records no request's or answer's body", %{tmp_dir: tmp_dir} do
    policy =
      YamlElixir.read_from_string!(
        CloudInit.files(tmp_dir)["/etc/rancher/k3s/ehos-audit-policy.yaml"]
      )

    assert policy["rules"] |> Enum.map(& &1["level"]) |> Enum.uniq() |> Enum.sort() ==
             ["Metadata", "None"]

    # Not the answer to a change of a Secret either, which can quote the value it refuses.
    assert %{
             "omitStages" => ["ResponseComplete", "Panic"],
             "verbs" => ["create", "update", "patch"],
             "resources" => [%{"group" => "", "resources" => ["secrets", "secrets/*"]}]
           } = hd(policy["rules"])
  end

  # AWS refuses a server whose first-boot document is over 16 KB, before base64.
  test "the first-boot document stays under AWS's limit", %{tmp_dir: tmp_dir} do
    document =
      CloudInit.render(
        %{
          k3s_version: "v1.2.3+k3s4",
          k3s_install_sha256: String.duplicate("0", 64),
          provisioning_key_from_metadata: false
        },
        tmp_dir
      )

    assert byte_size(document) < 16_384
  end

  # A step's block is indented in the guide's list, which Markdown takes off when it is shown.
  defp unindent(content) do
    [indent] = Regex.run(~r/\A */, content)
    String.replace(content, ~r/^#{indent}/m, "")
  end

  # cloud-init runs a string item with `sh -c`, and a list as the program and its arguments, which
  # holds no shell to parse unless the program is a shell. A shell item in any other form fails, so
  # it is not skipped unread.
  defp shell_script(command) when is_binary(command), do: [command]

  defp shell_script([program | arguments]) do
    case {Path.basename(program) in ~w(sh dash bash), arguments} do
      {false, _} -> []
      {true, ["-c", script]} -> [script]
      {true, _} -> flunk("a shell item this test cannot read: #{inspect([program | arguments])}")
    end
  end

  # dash where it is installed, as on Ubuntu; otherwise the system's `sh`, which on macOS is bash in
  # POSIX mode and accepts some constructs dash refuses.
  defp posix_shell, do: if(System.find_executable("dash"), do: "dash", else: "sh")

  defp mock_fmt(answer), do: expect(CommandRunnerMock, :run, fn "tofu", _args -> answer end)

  defp mock_fmt_reported do
    test_pid = self()

    expect(CommandRunnerMock, :run, fn "tofu", args ->
      send(test_pid, {:fmt, args})
      {"", 0}
    end)
  end

  defp mock_init_validate_and_test_reported(times) do
    test_pid = self()

    expect(CommandRunnerMock, :run_env, times, fn "tofu", args, env ->
      send(test_pid, {:tofu, args, Map.new(env)})
      {"", 0}
    end)
  end

  defp mock_validate_failing(times) do
    expect(CommandRunnerMock, :run_env, times, fn
      "tofu", ["-chdir=" <> _, "init" | _], _env -> {"", 0}
      "tofu", ["-chdir=" <> _, "validate" | _], _env -> {"Error: Unsupported argument", 1}
    end)
  end

  defp mock_test_failing(times) do
    expect(CommandRunnerMock, :run_env, times, fn
      "tofu", ["-chdir=" <> _, "test" | _], _env -> {"Failure! 0 passed, 1 failed.", 1}
      "tofu", ["-chdir=" <> _, _step | _], _env -> {"", 0}
    end)
  end

  defp mock_tofu_missing do
    stub(CommandRunnerMock, :run, fn "tofu", _args -> {:error, :not_found} end)
    stub(CommandRunnerMock, :run_env, fn "tofu", _args, _env -> {:error, :not_found} end)
  end

  # The default of the variable `name` in a root module's variables.tf.
  defp default!(module, name) do
    variables = File.read!(Path.join(module, "variables.tf"))

    case Regex.run(~r/variable "#{name}" \{.*?\n  default\s*=\s*"([^"]+)"/s, variables) do
      [_, value] -> value
      nil -> flunk("#{module}/variables.tf has no default for #{name}")
    end
  end
end
