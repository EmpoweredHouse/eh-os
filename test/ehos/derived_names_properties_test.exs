defmodule Ehos.DerivedNamesPropertiesTest do
  # The names EHOS derives from an application's and an environment's names (D-55, D-63): the
  # namespace, the schema and its roles, an entry's name, its host and the deployment's object.
  # Each must be a name Kubernetes or PostgreSQL takes, and the governance plane and the operator
  # must derive the same one, for any pair of names the governance plane accepts.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Ehos.Deployments.Addresses
  alias Ehos.Environments.Environment
  alias Ehos.Operator.{Binding, Workload}
  alias Ehos.Resources

  @moduletag evidence: "D-55"

  @dns_label ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/

  describe "the names EHOS accepts" do
    property "an application's is a DNS label of at most 63 that starts with a letter" do
      check all(name <- application_name()) do
        assert Ehos.Cluster.application_name?(name)
      end

      check all(name <- application_name(64..100)) do
        refute Ehos.Cluster.application_name?(name)
        assert Ehos.Cluster.application_name_shape?(name)
      end
    end

    property "an environment's is a DNS label of at most 54" do
      check all(name <- environment_name()) do
        assert valid_environment?(name)
      end

      check all(name <- environment_name(55..80)) do
        refute valid_environment?(name)
      end
    end
  end

  describe "an environment's namespace" do
    property "is a DNS label of at most 63, for any environment's name" do
      check all(name <- environment_name()) do
        namespace = Ehos.Cluster.environment_namespace(name)

        assert namespace == "ehos-env-" <> name
        assert namespace =~ @dns_label
        assert String.length(namespace) <= 63
      end
    end
  end

  describe "a schema" do
    property "is ehos_<application>_<environment>, with - as _, and its length follows" do
      check all(application <- application_name(), environment <- environment_name()) do
        schema = Resources.schema_name(application, environment)

        assert schema == String.replace("ehos_#{application}_#{environment}", "-", "_")

        assert String.length(schema) ==
                 6 + String.length(application) + String.length(environment)
      end
    end

    property "that fits is one the operator takes, and its roles are PostgreSQL identifiers" do
      check all(
              {application, environment} <- names_within(Resources.max_schema_length() - 6),
              schema = Resources.schema_name(application, environment)
            ) do
        assert Binding.from_deployment(deployment(application, environment, schema)) ==
                 {:ok,
                  %Binding{
                    application: application,
                    environment: environment,
                    resource: "shared",
                    schema: schema,
                    reclaim: false
                  }}

        for role <- [:owner, :app] do
          name =
            Binding.role_name(
              %Binding{
                application: application,
                environment: environment,
                resource: "shared",
                schema: schema
              },
              role
            )

          assert byte_size(name) <= 63
        end
      end
    end

    property "that does not fit is one the operator refuses" do
      check all(
              {application, environment} <- names_beyond(Resources.max_schema_length() - 6),
              schema = Resources.schema_name(application, environment)
            ) do
        assert Binding.from_deployment(deployment(application, environment, schema)) ==
                 {:error,
                  "The deployment's data binding names no valid resource, or a schema that is not " <>
                    "ehos_<application>_<environment>."}
      end
    end
  end

  describe "an entry's name and host" do
    property "the governance plane and the operator give an entry the same host" do
      check all(
              application <- application_name(),
              environment <- environment_name(),
              entry <- entry_name(),
              domain <- domain()
            ) do
        host = Addresses.host(application, entry, %{name: environment}, domain)

        assert host == Workload.host(application, environment, %{name: entry}, domain)
        assert host == "#{Ehos.Cluster.entry_name(application, entry)}.#{environment}.#{domain}"
      end
    end

    property "an entry's name is a DNS label, the application's own for web" do
      check all(application <- application_name(), entry <- entry_name()) do
        name = Ehos.Cluster.entry_name(application, entry)

        assert name =~ @dns_label
        assert name == if(entry == "web", do: application, else: "#{application}-#{entry}")
      end
    end

    property "a host whose entry's name fits is a host name whose every label fits" do
      check all(
              entry <- entry_name(),
              application <-
                application_name(1..(Addresses.max_label_length() - 1 - String.length(entry))),
              environment <- environment_name(),
              domain <- domain()
            ) do
        host = Addresses.host(application, entry, %{name: environment}, domain)

        assert String.length(host) <= Addresses.max_host_length()
        assert Enum.all?(String.split(host, "."), &(String.length(&1) in 1..63))
      end
    end
  end

  describe "a deployment's object" do
    property "is <application>-<environment>, a DNS subdomain of at most 253" do
      check all(application <- application_name(), environment <- environment_name()) do
        name = Ehos.Deployments.Cluster.name(application, environment)

        assert name == "#{application}-#{environment}"
        assert name =~ @dns_label
        assert String.length(name) <= 253
      end
    end
  end

  defp valid_environment?(name),
    do: Environment.create_changeset(%Environment{}, %{name: name, type: :ephemeral}).valid?

  defp deployment(application, environment, schema) do
    %{
      "spec" => %{
        "application" => application,
        "environment" => environment,
        "data" => %{"resource" => "shared", "schema" => schema}
      }
    }
  end

  # An application's and an environment's names whose lengths together are at most `room`.
  defp names_within(room) do
    gen all(
          application <- application_name(1..(room - 1)),
          environment <- environment_name(1..min(room - String.length(application), 54))
        ) do
      {application, environment}
    end
  end

  # An application's and an environment's names whose lengths together are more than `room`.
  defp names_beyond(room) do
    gen all(
          application <- application_name(1..63),
          environment <- environment_name(max(room + 1 - String.length(application), 1)..54)
        ) do
      {application, environment}
    end
  end

  # A DNS label of `lengths` that starts with a letter: `^[a-z]([-a-z0-9]*[a-z0-9])?$`.
  defp application_name(lengths \\ 1..63), do: label(?a..?z, lengths)

  # A DNS label of `lengths`: `^[a-z0-9]([-a-z0-9]*[a-z0-9])?$`.
  defp environment_name(lengths \\ 1..54), do: label(Enum.concat(?a..?z, ?0..?9), lengths)

  # An entry of `serves`: `^[a-z](-?[a-z0-9])*$`, at most 15, `web` among them.
  defp entry_name do
    one_of([
      constant("web"),
      gen all(
            first <- string(?a..?z, length: 1),
            rest <- list_of(entry_part(), max_length: 7),
            name = first <> Enum.join(rest),
            String.length(name) <= 15
          ) do
        name
      end
    ])
  end

  defp entry_part do
    gen all(dash <- member_of(["", "-"]), char <- string(Enum.concat(?a..?z, ?0..?9), length: 1)) do
      dash <> char
    end
  end

  defp label(first, lengths) do
    middle = [?- | Enum.concat(?a..?z, ?0..?9)]
    last = Enum.concat(?a..?z, ?0..?9)

    gen all(
          length <- integer(lengths),
          head <- string(first, length: 1),
          inner <- string(middle, length: max(length - 2, 0)),
          tail <- string(last, length: min(length - 1, 1))
        ) do
      head <> inner <> tail
    end
  end

  defp domain do
    gen all(
          labels <-
            list_of(label(Enum.concat(?a..?z, ?0..?9), 1..20), min_length: 1, max_length: 4)
        ) do
      Enum.join(labels, ".")
    end
  end
end
