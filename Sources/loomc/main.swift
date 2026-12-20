import LoomCommandLine

// Top-level code runs on the main thread; the command line drives AppKit hosts, so it runs as main-actor code.
MainActor.assumeIsolated {
    LoomCommandLine.main()
}
