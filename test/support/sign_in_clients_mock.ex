# Ehos.SignIn.Clients reads its implementation at compile time (D-64: a release cannot be pointed at
# another), so the mock tests configure is defined with the code, not in test_helper.exs.
Mox.defmock(Ehos.SignIn.ClientsMock, for: Ehos.SignIn.Clients)
