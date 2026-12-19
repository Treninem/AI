# Disposable Main-ready to private fixture pointer

The optional existing Windows Main fixture now allocates a fresh protected
pointer directory beside its separately isolated Main profile via the already
held external workspace. fixture-current is a test-only name; no production
pointer or prior root is used or modified. The test reuses the existing held
external lease and retained verified stage ownership. The pointer previous
record is bound to the fixture's previously authenticated bridge digest;
the target record binds generation, signed manifest and exact executable.

Run in disposable Windows CI only:

    pwsh -NoLogo -NoProfile -File tests/windows_generation_signed_admission_smoke.ps1 -Native -ActualInert -GodotConsole <pinned console> -DisposableMain

Cases 1 and 2 require the actual held peer's no/wrong-grant denial and
exit 78, then exact unchanged previous pointer. Case 3 receives the real
authenticated Main-ready, closes the exact child Job, and checks that stale
live-process evidence cannot replace the previous pointer. Case 0 receives
real authenticated Main-ready, then checks stale compare and interruption
after flushing the temporary file both leave the previous pointer exactly
intact. It then uses that exact still-live peer's Main-ready for a private
same-volume write-through compare/replace and exact readback. The fixture
closes the Job and performs inverse compare/replace under the same retained
lease, verifying the previous record again. The deliberate interruption
leaves an orphan test file; the selector never reads it, and fixture cleanup
removes the entire disposable workspace. This is not a power-loss test.

No GDScript capability, compiled product flag, stable signer, user profile,
installed-app switch, ExternalInertOnly change or production active pointer
is added. The exact normal Windows runner still must prove the new CAS under
native NTFS. Portable -CompileDisposableMainFixtureOnly exercises only
compilation and exact byte/file-identity comparator controls.
