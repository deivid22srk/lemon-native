// gfx/test_d3d9_render.cpp — prova de render do Lemon Native.
// Roda a MESMA pilha que o Madagascar vai usar: D3D9 -> DXVK (dxvk-native) ->
// Vulkan -> janela SDL2. Em x86_64 (dev) usa o driver do sistema (lavapipe);
// no aarch64 (aparelho) usa o Turnip via VK_ICD_FILENAMES.
//
// Derivado do exemplo `tests/native/test_native_d3d9.cpp` do DXVK (licença zlib).
// Build: scripts/build-render-test.sh
#include <SDL2/SDL.h>
#include <SDL2/SDL_vulkan.h>
#include <d3d9.h>
#include <cstdio>
#include <cstring>
#include <cmath>
#include <array>
#include "shaders.h"

struct App {
  SDL_Window* win;
  IDirect3D9Ex* d3d = nullptr;
  IDirect3DDevice9Ex* dev = nullptr;
  IDirect3DVertexShader9* vs = nullptr;
  IDirect3DPixelShader9* ps = nullptr;
  IDirect3DVertexBuffer9* vb = nullptr;
  IDirect3DVertexDeclaration9* decl = nullptr;
  int W = 960, H = 540;
  int frame = 0;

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
        D3DCREATE_HARDWARE_VERTEXPROCESSING, &p, nullptr, &dev))) { printf("FAIL CreateDeviceEx\n"); return false; }

    if (FAILED(dev->CreateVertexShader(reinterpret_cast<const DWORD*>(g_vertexShaderCode.data()), &vs))) { printf("FAIL CreateVS\n"); return false; }
    dev->SetVertexShader(vs);
    if (FAILED(dev->CreatePixelShader(reinterpret_cast<const DWORD*>(g_pixelShaderCode.data()), &ps))) { printf("FAIL CreatePS\n"); return false; }
    dev->SetPixelShader(ps);

    float verts[9] = { 0.0f, 0.7f, 0.0f,  0.7f, -0.6f, 0.0f,  -0.7f, -0.6f, 0.0f };
    if (FAILED(dev->CreateVertexBuffer(sizeof(verts), 0, 0, D3DPOOL_DEFAULT, &vb, nullptr))) { printf("FAIL CreateVB\n"); return false; }
    void* data = nullptr;
    if (FAILED(vb->Lock(0, 0, &data, 0))) { printf("FAIL VB Lock\n"); return false; }
    memcpy(data, verts, sizeof(verts));
    vb->Unlock();
    dev->SetStreamSource(0, vb, 0, 3 * sizeof(float));

    D3DVERTEXELEMENT9 elems[2];
    elems[0] = { 0, 0, D3DDECLTYPE_FLOAT3, D3DDECLMETHOD_DEFAULT, D3DDECLUSAGE_POSITION, 0 };
    elems[1] = D3DDECL_END();
    if (FAILED(dev->CreateVertexDeclaration(elems, &decl))) { printf("FAIL CreateDecl\n"); return false; }
    dev->SetVertexDeclaration(decl);
    return true;
  }

  void frame_once() {
    dev->BeginScene();
    float t = frame * 0.02f;
    // Clear animado (muda a cada frame) + triângulo desenhado com shader.
    D3DCOLOR c = D3DCOLOR_RGBA((int)(60 + 40 * sinf(t)), 20, (int)(60 + 40 * sinf(t + 2.1f)), 255);
    dev->Clear(0, nullptr, D3DCLEAR_TARGET, c, 1.0f, 0);
    dev->DrawPrimitive(D3DPT_TRIANGLELIST, 0, 1);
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
  printf("D3D9 device + VS/PS + VB OK — renderizando (Ctrl-C p/ sair)\n"); fflush(stdout);
  bool run = true;
  while (run) {
    SDL_Event e;
    while (SDL_PollEvent(&e)) if (e.type == SDL_QUIT) run = false;
    app.frame_once();
  }
  return 0;
}
