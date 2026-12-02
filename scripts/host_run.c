/* host_run.c — carrega uma lib de port (liblemon_<id>.so) e chama a ABI:
 *   lemon_port_api(abi) -> validate(game_dir) -> build(game_dir)
 * Prova, fora do Android, que o launcher fala com o port só pela core/api.
 */
#include <dlfcn.h>
#include <stdio.h>
#include <stdint.h>

typedef struct {
    uint32_t abi_version;
    int (*validate)(const char *dir, void *out, char *buf, size_t n);
    int (*build)(const char *dir, void (*prog)(void*,const char*,uint8_t,const char*), void *ctx);
    int (*launch)(const char *dir);
    int (*clean)(void);
} PortApi;

struct Validation { int ok; uint32_t mismatch_count; };

static void progress(void *ctx, const char *stage, uint8_t pct, const char *msg) {
    (void)ctx;
    printf("   [%3u%%] %-8s %s\n", pct, stage, msg);
}

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "uso: %s <lib.so> <game_dir>\n", argv[0]); return 2; }
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
    PortApi *(*get_api)(uint32_t) = (PortApi *(*)(uint32_t))dlsym(h, "lemon_port_api");
    if (!get_api) { fprintf(stderr, "dlsym lemon_port_api: %s\n", dlerror()); return 1; }

    PortApi *api = get_api(1);
    if (!api) { fprintf(stderr, "ABI não suportada\n"); return 1; }
    printf("ABI v%u carregada de %s\n", api->abi_version, argv[1]);

    struct Validation v; char buf[512]; buf[0] = 0;
    int r = api->validate(argv[2], &v, buf, sizeof(buf));
    printf("validate -> status=%d ok=%d mismatches=%u %s\n", r, v.ok, v.mismatch_count, buf);

    printf("build:\n");
    r = api->build(argv[2], progress, NULL);
    printf("build -> status=%d\n", r);
    return r == 0 ? 0 : 1;
}
