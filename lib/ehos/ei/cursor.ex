defmodule Ehos.Ei.Cursor do
  @moduledoc """
  The cursor the `ei` role gives as a page's `next`: the read it continues, encrypted and signed
  under the cursor key every replica shares (`Ehos.Ei.Keys`), with `Plug.Crypto.encrypt/4`. So a
  recipient can send it back to any replica and read neither what it holds nor change it.

  It names the recipient, its pseudonym generation, the environment, the application, the view,
  the kind of read and the view's format, which the next page must have again; the first page's
  `readAt` and whether the read is by changes, which every page of one read keeps; and the
  application's own cursor, which the role sends back to the application as it came. It lasts
  24 hours, and a page read with it does not use it up.

  Pure, but for the clock the signature's age is read against.
  """

  @salt "ehos-ei-cursor"
  @max_age 86_400
  # The role's API description bounds a cursor a recipient sends back (`Cursor`).
  @max_bytes 8_192

  @typedoc "What a cursor holds."
  @type t :: %{
          recipient: String.t(),
          generation: pos_integer(),
          environment: String.t(),
          application: String.t(),
          view: String.t(),
          kind: String.t(),
          format: String.t(),
          read_at: String.t() | nil,
          changes: boolean(),
          cursor: String.t()
        }

  @doc """
  `cursor` sealed under `key`, or `:too_long` when the sealed cursor would be longer than a
  recipient may send back, #{@max_bytes} bytes.
  """
  @spec seal(binary(), t()) :: {:ok, String.t()} | :too_long
  def seal(key, %{} = cursor) do
    sealed = Plug.Crypto.encrypt(key, @salt, cursor)
    if byte_size(sealed) <= @max_bytes, do: {:ok, sealed}, else: :too_long
  end

  @doc """
  What `sealed` holds, or `:invalid` when it is not a cursor sealed under `key`, was sealed more
  than 24 hours ago, or is longer than #{@max_bytes} bytes.
  """
  @spec unseal(binary(), String.t()) :: {:ok, t()} | :invalid
  def unseal(key, sealed) when is_binary(sealed) and byte_size(sealed) in 1..@max_bytes do
    case Plug.Crypto.decrypt(key, @salt, sealed, max_age: @max_age) do
      {:ok, %{recipient: _, cursor: _} = cursor} -> {:ok, cursor}
      _expired_or_not_ours -> :invalid
    end
  end

  def unseal(_key, _sealed), do: :invalid
end
