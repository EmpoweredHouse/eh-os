defmodule Ehos.ImageEnvironmentTest do
  # D-242: a process of EHOS's image declares only the variables `image-environment.json` allows.
  # The chart's tests see only the names the values of their suites render, and the operator's
  # tests only the Jobs they build, so this reads the code instead: every literal name the chart's
  # templates of the image and the operator's builders of its pods and Jobs set, and the names the
  # admission policy allows. A name built from parts passes it; the review of such code is the guard.
  use ExUnit.Case, async: true

  alias Ehos.ImageEnvironment

  @moduletag evidence: "D-242"

  doctest ImageEnvironment

  @templates "deploy/charts/ehos/templates"
  @operator "lib/ehos/operator"

  # The operator's modules that build a pod or a Job of EHOS's image.
  @builders ~w(binding bus_proxy egress_proxy provision_job resource_check_job)

  # The words in capitals those modules hold that are not variables.
  @not_variables ~w(ALL TCP UDP)

  # The words in capitals the admission policy holds that are not variables.
  @policy_words ~w(CONNECT CREATE DELETE TCP UDP UPDATE)

  # The chart's tests that match a rendered name against the list, and how many times each does.
  @chart_tests %{
    "deploy/charts/ehos/tests/image_code_path_test.yaml" => 2,
    "deploy/charts/ehos/tests/upgrade_check_test.yaml" => 1
  }

  test "the file writes each name in capitals, and a prefix only as a name that ends in *" do
    names =
      ImageEnvironment.pod() ++
        Map.keys(ImageEnvironment.image() |> Map.merge(ImageEnvironment.release()))

    assert Enum.reject(names, &(&1 =~ ~r/\A[A-Z][A-Z0-9_]*\*?\z/)) == []
    assert Enum.filter(Map.keys(ImageEnvironment.image()), &String.ends_with?(&1, "*")) == []
    assert Enum.filter(Map.keys(ImageEnvironment.release()), &String.ends_with?(&1, "*")) == []

    for {name, pattern} <- ImageEnvironment.release(),
        do: assert({name, Regex.compile(pattern)} |> elem(1) |> elem(0) == :ok)
  end

  test "every name the chart or the operator sets on a container of the image is on the pod list" do
    assert Enum.reject(set_names(), &ImageEnvironment.pod?/1) == []
  end

  test "every name on the pod list is set by the chart or the operator" do
    set = set_names()
    exact = Enum.reject(ImageEnvironment.pod(), &String.ends_with?(&1, "*"))

    assert Enum.reject(exact, &(&1 in set)) == []
  end

  test "every name the admission policy allows a Job or the bus proxy is on the pod list" do
    policy = File.read!(Path.join(@templates, "operator-admission.yaml"))

    # A variable there is written `'NAME'`, `'NAME=value'`, `'NAME:secret/key'` or
    # `"NAME=%s"`; the other words in capitals are operations and protocols.
    names =
      Regex.scan(~r/["']([A-Z][A-Z0-9_]*)(?:[=:]|')/, policy, capture: :all_but_first)
      |> List.flatten()
      |> Enum.uniq()
      |> Kernel.--(@policy_words)

    assert "PGHOST" in names and "EHOS_BUS_PROXY_CONFIG" in names
    assert Enum.reject(names, &ImageEnvironment.pod?/1) == []
  end

  test "each module of the operator that builds a pod of the image is read" do
    builders =
      for file <- Path.wildcard(Path.join(@operator, "*.ex")),
          File.read!(file) =~ "settings.image",
          do: Path.basename(file, ".ex")

    assert Enum.sort(builders) == Enum.sort(@builders)
  end

  test "the chart's tests match a rendered name against the pattern the file gives" do
    for {file, count} <- @chart_tests do
      patterns =
        Regex.scan(~r{@\.name =~ /(\^\(.*?\)\$)/}, File.read!(file), capture: :all_but_first)
        |> List.flatten()

      assert patterns == List.duplicate(ImageEnvironment.pattern(), count), file
    end
  end

  # The literal names the chart's templates of the image and the operator's builders set.
  defp set_names do
    Enum.uniq(chart_names() ++ operator_names())
  end

  defp chart_names do
    for file <- image_templates(),
        [name] <-
          Regex.scan(~r/^\s*- name: ([A-Z][A-Z0-9_]*)\s*$/m, File.read!(file),
            capture: :all_but_first
          ),
        do: name
  end

  # Each template that runs the image, and the two that hold its variables for the others:
  # `_helpers.tpl` sets only the image's (the database's and the secrets' blocks).
  defp image_templates do
    runs_image =
      for file <- Path.wildcard(Path.join(@templates, "*.yaml")),
          Path.basename(file) != "operator-admission.yaml",
          File.read!(file) =~ ~s(include "ehos.image"),
          do: file

    runs_image ++
      [Path.join(@templates, "_governance_env.tpl"), Path.join(@templates, "_helpers.tpl")]
  end

  defp operator_names do
    for module <- @builders,
        [name] <-
          Regex.scan(~r/"([A-Z][A-Z0-9_]*)"/, File.read!(Path.join(@operator, module <> ".ex")),
            capture: :all_but_first
          ),
        name not in @not_variables,
        do: name
  end
end
