defmodule Ehos.Accounts.SecondFactor.EncryptedBinary do
  @moduledoc """
  A binary column that `Ehos.Accounts.SecondFactor.Vault` encrypts as it is written and decrypts
  as it is read (D-257).

  A value that the vault's key does not decrypt, as in a database restored without its key,
  loads as the atom `:error`, not as a binary: cloak 1.1.4 does not refuse it. Whoever reads the
  field checks that it is a binary.
  """

  use Cloak.Ecto.Binary, vault: Ehos.Accounts.SecondFactor.Vault
end
