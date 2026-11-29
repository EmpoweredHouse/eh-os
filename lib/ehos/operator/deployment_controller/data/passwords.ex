defmodule Ehos.Operator.DeploymentController.Data.Passwords do
  @moduledoc """
  Writes a binding's two roles' passwords, whoever provides its database (D-55): each into
  `ehos-data`, which the operator never reads, where CloudNativePG or the provisioning Job takes
  it, and its copy into the environment's namespace, which holds the role's connection as `uri`
  and is how the operator knows the password again. On a database outside the installation the
  one in `ehos-data` is named after the resource, the application and the environment, so it is
  never that of a binding on another resource or of other names whose schema has the same name
  (D-198, D-202, `Binding.data_secret_name/3`).
  """

  import Ehos.Operator.DeploymentController.Objects, only: [deleted: 6, describe: 1]

  alias Ehos.Operator.{Binding, Kube}
  alias Ehos.Operator.DeploymentController.Objects

  @data Binding.data_namespace()
  # On a password's copy until the Secret in ehos-data is known to hold the same password.
  @pending "ehos.empowered.house/pending"

  @doc """
  Whether a password's copy is still pending: the Secret in `ehos-data` may not hold its password
  yet.
  """
  @spec pending?(map()) :: boolean()
  def pending?(copy), do: get_in(copy, ["metadata", "annotations", @pending]) == "true"

  @doc """
  Writes each of `binding`'s two roles' passwords (D-55): once into `ehos-data`, which the operator
  may not read, and its copy into the environment, which it may. The copy is the one it knows the
  password by: without it, a new password replaces both. Answers the uid of each copy, which
  changes when its password does.
  """
  @spec written(K8s.Conn.t(), Binding.t(), Binding.settings()) ::
          {:ok, %{Binding.role() => String.t()}} | Objects.error()
  def written(conn, binding, settings) do
    Enum.reduce_while([:owner, :app], {:ok, %{}}, fn role, {:ok, uids} ->
      case password(conn, binding, role, settings) do
        {:ok, uid} -> {:cont, {:ok, Map.put(uids, role, uid)}}
        error -> {:halt, error}
      end
    end)
  end

  defp password(conn, binding, role, settings) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} ->
        copy_found(conn, binding, role, copy, settings)

      {:error, :not_found} ->
        replaced(conn, binding, role, Binding.new_password(), settings)

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp copy_found(conn, binding, role, copy, settings) do
    with {:ok, password} <- known(copy), do: found(conn, binding, role, copy, password, settings)
  end

  # Anyone who writes in the environment writes the copy: only a password the operator could have
  # made is taken, and never said, since it goes on into ehos-data and into a request's body.
  defp known(%{"data" => %{"password" => encoded}}) do
    case Base.decode64(encoded) do
      {:ok, password} ->
        if password =~ ~r/\A[A-Za-z0-9_-]{43}\z/,
          do: {:ok, password},
          else:
            {:error, "PasswordNotWritten",
             "A password's copy holds no password the operator made."}

      :error ->
        {:error, "PasswordNotWritten", "A password's copy is not base64."}
    end
  end

  defp known(_copy), do: {:error, "PasswordNotWritten", "A password's copy holds no password."}

  defp found(conn, binding, role, copy, password, settings) do
    result =
      if pending?(copy),
        do: confirmed(conn, binding, role, copy, password, settings),
        else: kept(conn, binding, role, copy, password, settings)

    with :ok <- result, do: {:ok, get_in(copy, ["metadata", "uid"])}
  end

  # The copy is there and confirmed: the Secret in ehos-data holds its password, unless someone
  # deleted it, and a create that finds the name taken says so without reading it.
  defp kept(conn, binding, role, copy, password, settings) do
    case Kube.current().create(conn, Binding.password(binding, role, password, @data, settings)) do
      result when result in [:ok, {:error, :already_exists}] ->
        connection(conn, binding, role, copy, password, settings)

      {:error, reason} ->
        {:error, "PasswordNotWritten", describe(reason)}
    end
  end

  # D-56: the copy holds the role's connection, which the workload is given as DATABASE_URL. A copy
  # made before it did, or holding another, is given the one its password makes.
  defp connection(
         conn,
         binding,
         role,
         %{"metadata" => %{"name" => name}} = copy,
         password,
         settings
       ) do
    uri = Base.encode64(Binding.uri(binding, role, password, settings))

    if get_in(copy, ["data", "uri"]) == uri do
      :ok
    else
      case Kube.current().merge(conn, copy, %{"data" => %{"uri" => uri}}) do
        :ok -> :ok
        {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
      end
    end
  end

  # The copy first, marked pending, then what it holds once read back: a pass whose create finds the
  # copy made by another stops before ehos-data, and one that reads back a copy another pass made
  # since writes that copy's password, never its own, so ehos-data is only ever written from a copy.
  defp replaced(conn, binding, role, password, settings) do
    namespace = Binding.namespace(binding)
    name = Binding.secret_name(binding, role)

    copy =
      binding
      |> Binding.password(role, password, namespace, settings)
      |> put_in(["metadata", "annotations"], %{@pending => "true"})

    with :ok <- copied(conn, copy),
         {:ok, copy} <- read_back(conn, namespace, name),
         {:ok, password} <- known(copy) do
      found(conn, binding, role, copy, password, settings)
    end
  end

  defp copied(conn, %{"metadata" => %{"name" => name}} = copy) do
    case Kube.current().create(conn, copy) do
      :ok ->
        :ok

      {:error, :already_exists} ->
        {:error, "PasswordNotWritten", "#{name} is being written by another pass."}

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp read_back(conn, namespace, name) do
    case Kube.current().get(conn, "v1", "Secret", namespace, name) do
      {:ok, copy} -> {:ok, copy}
      {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  # A pending copy's password may not be the one ehos-data holds: a pass stopped, or a call timed
  # out, between writing the copy and writing ehos-data. Whatever ehos-data holds is replaced with
  # the copy's password, and only then is the copy confirmed. A pass that stops on the way leaves
  # it pending for the next, which writes the same password again, never a new one.
  defp confirmed(
         conn,
         binding,
         role,
         copy,
         password,
         settings
       ) do
    confirmation = %{
      "metadata" => %{"annotations" => %{@pending => nil}},
      "data" => %{"uri" => Base.encode64(Binding.uri(binding, role, password, settings))}
    }

    data_name = Binding.data_secret_name(binding, role, settings)

    with :ok <- deleted(conn, "v1", "Secret", @data, data_name, "PasswordNotWritten"),
         :ok <- created(conn, Binding.password(binding, role, password, @data, settings)) do
      copy_confirmed(conn, copy, confirmation)
    end
  end

  defp copy_confirmed(conn, %{"metadata" => %{"name" => name}} = copy, confirmation) do
    case Kube.current().merge(conn, copy, confirmation) do
      :ok -> :ok
      {:error, reason} -> {:error, "PasswordNotWritten", "#{name}: #{describe(reason)}"}
    end
  end

  defp created(conn, manifest) do
    case Kube.current().create(conn, manifest) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, "PasswordNotWritten", "#{manifest["metadata"]["name"]}: #{describe(reason)}"}
    end
  end
end
