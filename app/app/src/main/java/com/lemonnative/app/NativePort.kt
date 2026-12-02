package com.lemonnative.app

/**
 * Ponte JNI para a lib de um port: liblemon_<id>.so (buildada pelo Zig).
 * Se a lib não estiver presente, `available=false` e a UI degrada com aviso.
 */
class NativePort(private val id: String) {
    val available: Boolean = try {
        System.loadLibrary("lemon_$id"); true
    } catch (e: Throwable) { false }

    /** Bloqueia até o build terminar. Em produção rodar em thread de I/O. */
    fun build(gameDir: String, onProgress: (String, Int, String) -> Unit): String =
        if (available) nativeBuild(id, gameDir) else "lib indisponível"

    fun launch(gameDir: String) { if (available) nativeLaunch(id, gameDir) }

    private external fun nativeBuild(id: String, gameDir: String): String
    private external fun nativeLaunch(id: String, gameDir: String)
}
