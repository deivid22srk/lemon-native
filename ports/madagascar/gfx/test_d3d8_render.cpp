// gfx/test_d3d8_render.cpp — prova de render pela API EXATA do Madagascar:
// d3d8!Direct3DCreate8 -> IDirect3D8::CreateDevice -> Clear/Present, sobre
// DXVK (dxvk-native 2.x) -> Vulkan -> janela SDL2. Em x86_64 usa o driver do
// sistema (lavapipe); no aarch64 usa o Turnip via VK_ICD_FILENAMES.
//
// Build: scripts/build-render-d3d8.sh
#include <SDL2/SDL.h>
#include <SDL2/SDL_vulkan.h>
#include <d3d8.h>
#include <cstdio>
#include <cmath>
#include <exception>

int main(int, char**) {
  try {
  if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_EVENTS) != 0) { printf("FAIL SDL_Init\n"); return 1; }
  SDL_Window* win = SDL_CreateWindow("Lemon Native - D3D8/DXVK/Vulkan",
      SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 960, 540,
      SDL_WINDOW_VULKAN | SDL_WINDOW_SHOWN);
  if (!win) { printf("FAIL SDL_CreateWindow: %s\n", SDL_GetError()); return 1; }

  IDirect3D8* d3d = Direct3DCreate8(D3D_SDK_VERSION);
  if (!d3d) { printf("FAIL Direct3DCreate8\n"); return 1; }
  printf("Direct3DCreate8 OK\n"); fflush(stdout);

  D3DPRESENT_PARAMETERS pp;
  ZeroMemory(&pp, sizeof(pp));
  pp.BackBufferWidth = 960;
  pp.BackBufferHeight = 540;
  pp.BackBufferFormat = D3DFMT_X8R8G8B8;
  pp.BackBufferCount = 1;
  pp.hDeviceWindow = (HWND)win;   // no modo SDL do DXVK, HWND == SDL_Window*
  pp.Windowed = TRUE;
  pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
  // D3D8 + DXVK: em modo janela SÓ D3DPRESENT_INTERVAL_DEFAULT é aceito
  // (ver d3d8_interface.cpp:133). D3DPRESENT_INTERVAL_IMMEDIATE (0x80000000)
  // provoca D3DERR_INVALIDCALL.
  pp.FullScreen_PresentationInterval = D3DPRESENT_INTERVAL_DEFAULT;

  IDirect3DDevice8* dev = nullptr;
  HRESULT hr = d3d->CreateDevice(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, (HWND)win,
      D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &dev);
  if (FAILED(hr) || !dev) { printf("FAIL CreateDevice hr=0x%lx\n", (unsigned long)hr); return 1; }
  printf("D3D8 device OK — renderizando (Ctrl-C p/ sair)\n"); fflush(stdout);

  bool run = true; int frame = 0;
  while (run) {
    SDL_Event e;
    while (SDL_PollEvent(&e)) if (e.type == SDL_QUIT) run = false;
    float t = frame * 0.02f;
    D3DCOLOR c = D3DCOLOR_RGBA((int)(127 + 120 * sinf(t)), (int)(127 + 120 * sinf(t + 2.1f)), (int)(127 + 120 * sinf(t + 4.2f)), 255);
    dev->Clear(0, nullptr, D3DCLEAR_TARGET, c, 1.0f, 0);
    dev->BeginScene();
    dev->EndScene();
    dev->Present(nullptr, nullptr, nullptr, nullptr);
    frame++;
  }
  } catch (const std::exception& e) {
    printf("DXVK ERROR: %s\n", e.what()); return 2;
  }
  return 0;
}
