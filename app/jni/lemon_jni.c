/* Ponte JNI: converte strings Java <-> C e chama o despachante Zig.
 * Compilada apenas para Android (ver build.zig). Cada lib de port a inclui.
 * Símbolos: Java_com_lemonnative_app_NativePort_nativeBuild / nativeLaunch.
 */
#include <jni.h>
#include <string.h>

/* Exportado pelo Zig (core/api + ports/<id>/port.zig). */
extern int lemon_jni_dispatch(int op, const char *id, const char *dir,
                              char *out, size_t out_len);

static jstring call_op(JNIEnv *env, jclass cls, jstring jid, jstring jdir, int op) {
    (void)cls;
    const char *id  = jid  ? (*env)->GetStringUTFChars(env, jid, 0)  : "";
    const char *dir = jdir ? (*env)->GetStringUTFChars(env, jdir, 0) : "";
    char out[1024];
    out[0] = '\0';
    int st = lemon_jni_dispatch(op, id, dir, out, sizeof(out));
    (void)st;
    jstring res = (*env)->NewStringUTF(env, out);
    if (jid && id[0])   (*env)->ReleaseStringUTFChars(env, jid, id);
    if (jdir && dir[0]) (*env)->ReleaseStringUTFChars(env, jdir, dir);
    return res;
}

JNIEXPORT jstring JNICALL
Java_com_lemonnative_app_NativePort_nativeBuild(JNIEnv *env, jclass cls, jstring jid, jstring jdir) {
    return call_op(env, cls, jid, jdir, 1);
}

JNIEXPORT void JNICALL
Java_com_lemonnative_app_NativePort_nativeLaunch(JNIEnv *env, jclass cls, jstring jid, jstring jdir) {
    (void)call_op(env, cls, jid, jdir, 2);
}
