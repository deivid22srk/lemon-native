// spi Kepler? no. SPIKE 6.7-2: carregar código gerado em runtime.
// Parte A: dlopen de um .so escrito em disco (fora do binário).
// Parte B: mmap PROT_EXEC anônimo (coberto no spike1).
// Build: cc -shared -fPIC -o /tmp/spike_gen.so spike2_gen.c
//        cc -o /tmp/spike2 spike2_dlopen.c -ldl && /tmp/spike2
#include <stdio.h>
#include <dlfcn.h>

int main(void) {
    void *h = dlopen("/tmp/spike_gen.so", RTLD_NOW | RTLD_LOCAL);
    if (!h) { printf("FAIL dlopen: %s\n", dlerror()); return 1; }
    printf("PASS dlopen /tmp/spike_gen.so @ %p\n", h);
    int (*add)(int,int) = (int(*)(int,int))dlsym(h, "spike_add");
    if (!add) { printf("FAIL dlsym: %s\n", dlerror()); return 1; }
    printf("PASS dlsym spike_add; 20+22=%d\n", add(20,22));
    return 0;
}
