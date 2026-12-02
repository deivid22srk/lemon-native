// gfx/test_d3d9_render.cpp — prova de render do Lemon Native.
// Roda a MESMA pilha que o Madagascar vai usar: D3D9 -> DXVK (dxvk-native) ->
// Vulkan -> janela SDL2. Em x86_64 (dev) usa o driver do sistema (lavapipe);
// no aarch64 (aparelho) usa o Turnip via VK_ICD_FILENAMES.
//
// Derivado do exemplo `tests/native/test_native_d3d9.cpp` do DXVK (licença zlib).
// Build: ver scripts/build-render-test.sh
#include <SDL2/SDL.h>
#include <SDL2/SDL_vulkan.h>
#include <d3d9.h>
#include <cstdio>
#include <cstring>
#include <cmath>
#include <array>

// Toca um tom senoidal simples e cicla a cor de fundo (prova de frames vivos).
struct App {
  SDL_Window* win;
  IDirect3D9Ex* d3d = nullptr;
  IDirect3DDevice9Ex* dev = nullptr;
  int W = 960, H = 540, frame = 0;

  bool init() {
    if (FAILED(Direct3DCreate9Ex(D3D_SDK_VERSION, &d3d))) { printf("FAIL Direct3DCreate9Ex\n"); return false; }
    D3DPRESENT_PARAMETERS p{};
    p.BackBufferFormat = D3DFMT_X8R8G8B8;
    p.BackBufferWidth = W; p.BackBufferHeight = H;
    p.BackBufferCount = 1;
    p.hDeviceWindow = win;            // no modo SDL2 do DXVK, HWND == SDL_Window*
    p.Windowed = TRUE;
    p.SwapEffect = D3DSWAPEFFECT_DISCARD;
    p.PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE;
    if (FAILED(d3d->CreateDeviceEx(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, win,
        D3DCREATE_HARDWARE_VERTEXPROCESSING, &p, nullptr, &dev))) {
      printf("FAIL CreateDeviceEx\n"); return false;
    }
    return true;
  }

  void frame_once() {
    dev->BeginScene();
    // cor animada => frames distintos
    float t = frame * 0.02f;
    D3DCOLOR c = D3DCOLOR_RGBA((int)(127+120*sinf(t)), (int)(127+120*sinf(t+2.1f)), (int)(127+120*sinf(t+4.2f)), 255);
    dev->Clear(0, nullptr, D3DCLEAR_TARGET, c, 1.0f, 0);
    dev->EndScene();
    dev->PresentEx(nullptr, nullptr, nullptr, nullptr, 0);
    frame++;
  }
};

int main(int, char**) {
  if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_EVENTS) != 0) { printf("FAIL SDL_Init\n"); return 1; }
  SDL_Window* w = SDL_CreateWindow("Lemon Native - D3D9/DXVK/Vulkan",
      SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 960, 540,
      SDL_WINDOW_VULKAN | SDL_WINDOW_SHOWN);
  if (!w) { printf("FAIL SDL_CreateWindow: %s\n", SDL_GetError()); return 1; }
  App app{w};
  if (!app.init()) return 1;
  printf("D3D9 device OK — renderizando (Ctrl-C p/ sair)\n"); fflush(stdout);
  bool run = true;
  while (run) {
    SDL_Event e;
    while (SDL_PollEvent(&e)) if (e.type == SDL_QUIT) run = false;
    app.frame_once();
  }
  return 0;
}
