# D-159, D-160: the mocks of what the tools run through EhosPlatform, and of the tools' own ways
# out, held to their callbacks' types.
Hammox.defmock(Ehos.Dev.CommandRunnerMock, for: EhosPlatform.CommandRunner)
Hammox.defmock(Ehos.Dev.ClockMock, for: EhosPlatform.Clock)
Hammox.defmock(Ehos.Dev.EnvironmentMock, for: Ehos.Dev.Environment)
Hammox.defmock(Ehos.Dev.PortProbeMock, for: Ehos.Dev.PortProbe)
Hammox.defmock(Ehos.Dev.LicensingPlaces.CompilerMock, for: Ehos.Dev.LicensingPlaces.Compiler)
Hammox.defmock(Ehos.Dev.LoopbackMock, for: EhosPlatform.K3d.Loopback)
