package io.github.chownyourlife.noxray

/** NoDelay's Xray core, compiled into libxray.so by `tool/build_core.sh android` (android/xray/bridge.go). */
object Xray {
    /** Why the core isn't in this build, or null when libxray.so loaded. */
    val missing: String? = try {
        System.loadLibrary("xray")
        null
    } catch (e: UnsatisfiedLinkError) {
        "This build has no Xray core. Build it with tool/build_core.sh android, then build the app again."
    }

    /** Runs Xray with [config] (JSON), reading packets from the VPN interface [fd]. Returns null, or why it couldn't start. */
    @JvmStatic external fun start(config: String, assets: String, fd: Int): String?

    @JvmStatic external fun stop()

    /** Runs a delay-test config (local HTTP inbounds) as its own instance, beside the VPN's. Returns null, or why it couldn't start. */
    @JvmStatic external fun startTest(id: String, config: String, assets: String): String?

    @JvmStatic external fun stopTest(id: String)
}
