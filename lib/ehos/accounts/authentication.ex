defmodule Ehos.Accounts.Authentication do
  @moduledoc """
  A person's proof that they signed in just now (D-257): who they are, the factors they gave and
  when. Only a new sign-in takes it: `Ehos.Accounts.authenticated/2` makes it once a check of the
  factors passed, and `Ehos.Accounts.generate_person_session_token/3` starts a session from it. A
  reissue of a session takes the live session instead, and needs none.
  """

  alias Ehos.Accounts.{Factors, Person}

  @enforce_keys [:person, :factors, :at]
  defstruct [:person, :factors, :at]

  @type t :: %__MODULE__{person: Person.t(), factors: Factors.t(), at: DateTime.t()}
end
