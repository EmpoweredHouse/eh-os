defmodule Ehos.ImageEnvironmentTest do
  # D-243: a process of EHOS's image declares only the variables `image-environment.json` allows.
  # The chart's tests see only the names the values of their suites render, and the operator's
  # tests only the Jobs they build, so this reads the code instead: every literal name the chart's
  # templates of the image and the operator's builders of its pods and Jobs set, and the names the
  # admission policy allows. A name built from parts passes it; the review of such code is the guard.
  use ExUnit.Case, async: true

  alias Ehos.ImageEnvironment

  @moduletag evidence: "D-243"

  doctest ImageEnvironment

  @templates "deploy/charts/ehos/templates"
  @operator "lib/ehos/operator"

  # The operator's modules that build a pod or a Job of EHOS's image.
  @builders ~w(binding bus_proxy egress_proxy provision_job resource_check_job)

  # The operator's modules whose code names an image but builds no pod of EHOS's: the settings,
  # which hold EHOS's image for the builders; a rollout, which reads the image of a Deployment it
  # watches; and a workload, which runs the application's image. Each with the number of reads it
  # holds today, so a read added to one, such as `settings.image` in a workload's pod, is looked
  # at: it moves the module to the builders, or its number here, with why. A change that removes
  # one read and adds another keeps the number, and is left to the review.
  @not_builders %{"environment" => 3, "rollout" => 5, "workload" => 6}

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

    assert Enum.reject(ImageEnvironment.release(), fn {_name, pattern} ->
             match?({:ok, _}, Regex.compile(pattern)) and pattern =~ ~r/\A\^.*\$\z/
           end) == []
  end

  test "every name the chart or the operator sets on a container of the image is on the pod list" do
    assert Enum.reject(set_names(), &ImageEnvironment.pod?/1) == []
  end

  test "the chart's templates of the image write no entry in a form the scan cannot read" do
    assert Enum.flat_map(image_templates(), &unread_entries/1) == []
  end

  test "the operator's builders write no sigil the scan cannot read" do
    assert Enum.flat_map(@builders, &unread_sigils(Path.join(@operator, &1 <> ".ex"))) == []
  end

  describe "the scan of a template" do
    test "reads a name in each form YAML gives it" do
      template = """
      env:
        - name: PLAIN
        - name: "DOUBLE"
        - name: 'SINGLE'
        - name: COMMENTED # why
        - value: x
          name: SECOND_KEY
        - {value: x, name: FLOW}
      metadata:
        name: {{ $name }}
        name: ehos-governance
      """

      assert template_names(template) ==
               ~w(PLAIN DOUBLE SINGLE COMMENTED SECOND_KEY FLOW)
    end

    test "reads a name in lower or mixed case where its entry holds a value" do
      template = """
      env:
        - name: http_proxy
          value: http://proxy
        - name: "Mixed_Case"
          valueFrom:
            secretKeyRef: {name: s, key: k}
        - value: x
          name: ld_preload
        - name: commented_out
          # a comment between the keys

          value: x
        - valueFrom:
            secretKeyRef:
              name: a-secret
              key: k
          name: value_from_first
        - name: behind_an_action
      {{- if .Values.proxy }}
          value: x
      {{- end }}
        - name: no_value
        - name: http-proxy.dotted
          value: x
      containers:
        - name: governance
          image: ehos
      ports:
        - name: http
          containerPort: 4000
      """

      assert template_names(template) ==
               ~w(http_proxy Mixed_Case ld_preload commented_out value_from_first behind_an_action
                    no_value http-proxy.dotted)
    end

    test "refuses an entry in flow form, whose name it reads only in part" do
      assert unread_entries({"t.yaml", "env:\n  - {name: \"A\", value: x}\n"}) == [
               "t.yaml writes an entry the scan does not read: - {name: \"A\", value: x}"
             ]
    end

    test "refuses a name under a quoted key, a spaced key, a block scalar or a tag" do
      template = """
      - "name": QUOTED_KEY
      - 'name': SINGLE_KEY
      - name : SPACED
      - name: >-
          BLOCK
      - name: |
          PIPE
      - name: !!str TAGGED
      - name: {{ $variable }}
        value: x
      - name: ehos-governance
        image: ehos
      """

      assert unread_entries({"t.yaml", template}) ==
               Enum.map(
                 [
                   ~s(- "name": QUOTED_KEY),
                   "- 'name': SINGLE_KEY",
                   "- name : SPACED",
                   "- name: >-",
                   "- name: |",
                   "- name: !!str TAGGED",
                   "- name: {{ $variable }}"
                 ],
                 &"t.yaml writes an entry the scan does not read: #{&1}"
               )
    end
  end

  describe "the scan of a builder" do
    test "reads a name in a string, a word list or a sigil" do
      code = ~S"""
      %{"name" => "QUOTED"}
      for name <- ~w(WORD_ONE WORD_TWO), do: name
      ~s(SIGIL)
      "ALL"
      """

      assert Enum.sort(builder_names(code)) == ~w(QUOTED SIGIL WORD_ONE WORD_TWO)
    end

    test "refuses a sigil with a delimiter the scan does not read" do
      code = ~S"""
      ~w(READ)
      ~s[FOO]
      ~S{BAR}
      ~W<A B>
      ~r/x/
      """

      assert unread_sigils({"b.ex", code}) ==
               Enum.map(~w(~s[ ~S{ ~W<), &"b.ex writes a sigil the scan does not read: #{&1}")
    end

    test "finds a module that reads an image however it reads it" do
      for code <- [
            "settings.image",
            "%{image: image} = settings",
            "settings[:image]",
            "Map.fetch!(settings, :image)",
            "def job(%Environment{image: image} = settings), do: image",
            "get_in(settings, [Access.key(:image)])",
            "Map.take(settings, ~w(image pull_credential)a)",
            ~S"Map.take(settings, ~w(image #{key})a)"
          ],
          do: assert(reads_image?(code), code)

      refute reads_image?(~s(%{"image" => "ehos", "name" => image_name}))
      refute reads_image?("image = image(spec)\n%{\"image\" => image}")
      refute reads_image?("~w(image pull_credential)")
      refute reads_image?("~w(name pull_credential)a")
    end
  end

  test "every name on the pod list is set by the chart or the operator" do
    set = set_names()
    exact = Enum.reject(ImageEnvironment.pod(), &String.ends_with?(&1, "*"))

    assert Enum.reject(exact, &(&1 in set)) == []
  end

  test "every name the admission policy allows a Job or the bus proxy is on the pod list" do
    names = policy_names(File.read!(Path.join(@templates, "operator-admission.yaml")))

    assert "PGHOST" in names and "EHOS_BUS_PROXY_CONFIG" in names
    assert Enum.reject(names, &ImageEnvironment.pod?/1) == []
  end

  test "the scan of the admission policy reads a name in lower or mixed case" do
    policy = """
    # a comment's 's: is no name
    variable.name in ['EHOS_ROLE', 'http_proxy', 'http-proxy'] &&
    variable.name == 'Mixed_Case' &&
    ['https_proxy=%s', 'Ld_Preload:secret/key', 'no.proxy=x'] &&
    request.userInfo.username == 'system:serviceaccount:kube-system:job-controller' &&
    request.operation == 'CREATE'
    """

    assert Enum.sort(policy_names(policy)) ==
             Enum.sort(
               ~w(EHOS_ROLE http_proxy http-proxy Mixed_Case https_proxy Ld_Preload no.proxy)
             )
  end

  test "each module of the operator that reads an image is a builder of the image, or says why not" do
    reads =
      for file <- Path.wildcard(Path.join(@operator, "**/*.ex")),
          count = image_reads(File.read!(file)),
          count > 0,
          into: %{},
          do: {file |> Path.relative_to(@operator) |> Path.rootname(), count}

    assert Enum.sort(Map.keys(reads) -- Map.keys(@not_builders)) == Enum.sort(@builders)
    assert Map.take(reads, Map.keys(@not_builders)) == @not_builders
  end

  test "the chart's tests match a rendered name against the pattern the file gives" do
    for {file, count} <- @chart_tests do
      patterns =
        Regex.scan(~r{@\.name =~ /(\^\(.*?\)\$)/}, File.read!(file), capture: :all_but_first)
        |> List.flatten()

      assert patterns == List.duplicate(ImageEnvironment.pattern(), count), file
    end
  end

  # A variable in the admission policy is written `'NAME'`, `'NAME=value'`, `'NAME:secret/key'`
  # or `"NAME=%s"`; the other words in capitals are operations and protocols. A name in any case
  # is read in a value (`'name=…'`, `'name:…'`, save a user's `system:serviceaccount:…`) and where
  # the policy compares `variable.name` with it, the two places where it names a variable.
  defp policy_names(policy) do
    code = String.replace(policy, ~r/^\s*#.*$/m, "")
    capitals = ~r/["']([A-Z][A-Z0-9_]*)(?:[=:]|')/
    in_value = ~r/["']([\w.-]+)(?:=|:(?!serviceaccount:))/
    compared = ~r/variable\.name\s*(?:==\s*|in\s*\[)([^\]&|)]*)/

    compared_names =
      for [list] <- Regex.scan(compared, code, capture: :all_but_first),
          [name] <- Regex.scan(~r/["']([^"']+)["']/, list, capture: :all_but_first),
          do: name

    [capitals, in_value]
    |> Enum.flat_map(&Regex.scan(&1, code, capture: :all_but_first))
    |> List.flatten()
    |> Kernel.++(compared_names)
    |> Enum.uniq()
    |> Kernel.--(@policy_words)
  end

  # The literal names the chart's templates of the image and the operator's builders set.
  defp set_names do
    Enum.uniq(chart_names() ++ operator_names())
  end

  defp chart_names do
    Enum.flat_map(image_templates(), &(&1 |> File.read!() |> template_names()))
  end

  # A `name:` key whose value is a word in capitals, quoted or not, first in its entry or not:
  # in a template of the image only a variable's name is one. A name in any case is read too
  # where its entry holds `value` or `valueFrom` beside it, which only a variable's entry does
  # there, so a name Kubernetes accepts in lower case is held to the list as well.
  defp template_names(template) do
    capitals = ~r/(?:^|[{,\s])name:\s*["']?([A-Z][A-Z0-9_]*)["']?\s*(?:[,}#]|$)/m

    capitals
    |> Regex.scan(template, capture: :all_but_first)
    |> List.flatten()
    |> Kernel.++(entry_names(template))
    |> Enum.uniq()
  end

  # Each list entry is its dash's line and the lines below it indented further, blank lines,
  # comments and template actions among them; its own keys are those at the column of its first
  # key, so a key of a `valueFrom` below it is not one of them. In a template of the image, an
  # entry whose own keys are `name` and at most `value` and `valueFrom` is a variable's: its name
  # is read as written, in any case and with any character Kubernetes accepts, and a name the
  # scan cannot read, such as a template action, is refused by `unread_entries/1`.
  defp entry_names(template) do
    for {:name, name} <- variable_entries(template), do: name
  end

  defp variable_entries(template) do
    lines = String.split(template, "\n")

    for {line, index} <- Enum.with_index(lines),
        [_, {0, dash_column}, {key_column, _}] <-
          [Regex.run(~r/^( *)-\s+(\S)/, line, return: :index)],
        first = String.duplicate(" ", key_column) <> String.slice(line, key_column..-1//1),
        keys =
          entry_keys([first | entry_lines(Enum.drop(lines, index + 1), dash_column)], key_column),
        Map.has_key?(keys, "name"),
        keys |> Map.keys() |> Enum.all?(&(&1 in ~w(name value valueFrom))) do
      case Regex.run(~r/\A(["']?)([^"'\s#{}]+)\1\s*(?:#.*)?\z/, keys["name"]) do
        [_, _, name] -> {:name, name}
        nil -> {:unread, String.trim(line)}
      end
    end
  end

  defp entry_lines(lines, dash_column) do
    Enum.take_while(lines, fn line ->
      String.trim(line) == "" or String.trim_leading(line) =~ ~r/\A(#|\{\{)/ or
        indent(line) > dash_column
    end)
  end

  defp entry_keys(block, key_column) do
    for line <- block,
        indent(line) == key_column,
        [_, key, value] <- [Regex.run(~r/\A\s*([A-Za-z]+):\s*(.*?)\s*\z/, line)],
        into: %{},
        do: {key, value}
  end

  defp indent(line), do: byte_size(line) - byte_size(String.trim_leading(line, " "))

  # An entry in flow form (`- {name: …}`, not a template action `- {{ … }}`) may hold a name the
  # scan reads only in part, and a `name` key that is quoted or spaced, or whose value is a block
  # scalar or carries a tag, holds one it does not read at all.
  defp unread_entries({path, template}) do
    flow = ~r/^\s*-\s*\{(?!\{).*$/m
    key = ~r/^\s*(?:-\s*)?(?:["']name["']\s*:|name\s+:|name:\s*[>|!]).*$/m

    unread =
      for(
        [line] <- Regex.scan(flow, template) ++ Regex.scan(key, template),
        do: String.trim(line)
      ) ++
        for({:unread, line} <- variable_entries(template), do: line)

    for line <- Enum.uniq(unread), do: "#{path} writes an entry the scan does not read: #{line}"
  end

  defp unread_entries(path), do: unread_entries({path, File.read!(path)})

  # `builder_names/1` reads `~s` and `~w` in parentheses alone.
  defp unread_sigils({path, code}) do
    for [sigil] <- Regex.scan(~r/~[sSwW][^(a-z]/, code),
        do: "#{path} writes a sigil the scan does not read: #{sigil}"
  end

  defp unread_sigils(path), do: unread_sigils({path, File.read!(path)})

  # A builder reads EHOS's image from the operator's settings, and a read of the field by its
  # name (`settings.image`, `%{image: image}` in a match or a function's head, `settings[:image]`,
  # `Map.fetch!(settings, :image)`, `~w(image …)a`) leaves the atom `:image`, or the word in an
  # atom sigil, in the module's code. So the code is parsed, not matched as text. A read that does
  # not name the field (an atom built from a string, `Map.values/1`, the image passed in as an
  # argument) is not seen: the review is the guard for those, as for a variable's name built from
  # parts.
  defp reads_image?(code), do: image_reads(code) > 0

  defp image_reads(code) do
    {_ast, count} =
      code
      |> Code.string_to_quoted!()
      |> Macro.prewalk(0, fn node, count -> {node, count + image_read(node)} end)

    count
  end

  defp image_read(:image), do: 1

  defp image_read({sigil, _, [{:<<>>, _, parts}, modifiers]})
       when sigil in [:sigil_w, :sigil_W] do
    words = for part <- parts, is_binary(part), word <- String.split(part), do: word
    if ?a in modifiers and "image" in words, do: 1, else: 0
  end

  defp image_read(_node), do: 0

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
    Enum.flat_map(
      @builders,
      &(Path.join(@operator, &1 <> ".ex") |> File.read!() |> builder_names())
    )
  end

  # A word in capitals in a string, a `~w` word list or an `~s` sigil, save the ones that are not
  # variables.
  defp builder_names(code) do
    strings =
      Regex.scan(~r/"([A-Z][A-Z0-9_]*)"|~s\(([A-Z][A-Z0-9_]*)\)/, code, capture: :all_but_first)

    words =
      for [list] <- Regex.scan(~r/~[wW]\(([^)]*)\)/, code, capture: :all_but_first),
          word <- String.split(list),
          word =~ ~r/\A[A-Z][A-Z0-9_]*\z/,
          do: [word]

    (strings ++ words)
    |> List.flatten()
    |> Enum.reject(&(&1 == "" or &1 in @not_variables))
  end
end
