defmodule Ehos.Dev.Server.ProviderTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Server.Provider

  doctest Provider

  defp nothing_before(_key, default), do: default

  describe "parse_oci_config/2" do
    test "reads the profile asked for, inheriting from [DEFAULT], and says when it lacks one" do
      contents = "[DEFAULT]\ntenancy=t1\nregion=r1\n[other]\ntenancy = t2\n"

      assert {:ok, %{tenancy: "t1", region: "r1"}} =
               Provider.parse_oci_config(contents, "DEFAULT")

      assert {:ok, %{tenancy: "t2", region: "r1"}} = Provider.parse_oci_config(contents, "other")
      assert {:error, message} = Provider.parse_oci_config("[other]\ntenancy=t2\n", "other")
      assert message =~ "[other]"
    end
  end

  describe "variables/3" do
    test "on AWS: the option, then the profile used before, then AWS_PROFILE, then default" do
      env = fn "AWS_PROFILE" -> "from-env" end

      before = fn
        "aws_profile", _default -> "before"
        "region", _default -> "eu-west-1"
      end

      assert {:ok, %{aws_profile: "given", region: "us-east-1"}} =
               Provider.variables(
                 :aws,
                 [aws_profile: "given", region: "us-east-1", env: env],
                 before
               )

      # An AWS_PROFILE set later in a shell does not move the installation to another account.
      assert {:ok, %{aws_profile: "before", region: "eu-west-1"}} =
               Provider.variables(:aws, [env: env], before)

      assert {:ok, %{aws_profile: "from-env"}} =
               Provider.variables(:aws, [env: env], &nothing_before/2)

      assert {:ok, %{aws_profile: "default", region: "eu-central-1"}} =
               Provider.variables(:aws, [env: fn _name -> "" end], &nothing_before/2)
    end

    test "on GCP: a project is required, from the option, before, or GOOGLE_CLOUD_PROJECT" do
      assert {:error, message} =
               Provider.variables(:gcp, [env: fn _name -> nil end], &nothing_before/2)

      assert message =~ "--gcp-project" and message =~ "application-default login"

      env = fn "GOOGLE_CLOUD_PROJECT" -> "from-env" end

      assert {:ok, %{project: "from-env", region: "europe-west3"}} =
               Provider.variables(:gcp, [env: env], &nothing_before/2)

      assert {:ok, %{project: "given"}} =
               Provider.variables(:gcp, [gcp_project: "given", env: env], &nothing_before/2)
    end

    test "on Oracle: refuses --region, which is the profile's" do
      assert {:error, message} =
               Provider.variables(:oci, [region: "eu-amsterdam-1"], &nothing_before/2)

      assert message =~ "--region is for AWS and GCP"
    end

    test "on Oracle: says when the configuration file is missing" do
      assert {:error, message} =
               Provider.variables(
                 :oci,
                 [oci_config: "/nonexistent/oci-config"],
                 &nothing_before/2
               )

      assert message =~ "/nonexistent/oci-config is missing"
    end
  end

  test "each provider has its module, instance and console" do
    for name <- Provider.names() do
      {:ok, provider} = Provider.parse(name)
      assert Provider.name(provider) == name
      assert Provider.module(provider) == "deploy/tofu/#{name}"
      assert Provider.instance(provider) =~ ~r/\.server\z/
      assert Provider.console(provider) =~ "console"
    end
  end

  test "a capacity hint only for the provider's own words" do
    assert Provider.capacity_hint(:oci, "Out of host capacity") =~ "Ampere"
    assert Provider.capacity_hint(:gcp, "ZONE_RESOURCE_POOL_EXHAUSTED") =~ "zones"
    assert Provider.capacity_hint(:aws, "Out of host capacity") == ""
    assert Provider.capacity_hint(:oci, "InsufficientInstanceCapacity") == ""
  end

  test "the place is the provider, the account and the region, nothing else" do
    vars = %{
      aws_profile: "acme",
      region: "eu-central-1",
      ssh_from: ["192.0.2.1/32"],
      name: "trial"
    }

    assert Provider.place(:aws, vars) == %{
             "provider" => "aws",
             "aws_profile" => "acme",
             "region" => "eu-central-1"
           }
  end

  test "on AWS, static keys exported for something else are taken out of OpenTofu's environment" do
    assert {"AWS_ACCESS_KEY_ID", nil} in Provider.env(:aws)
    assert Provider.env(:gcp) == []
  end
end
