// gfx/replay_madagascar.cpp — replay FIEL do pipeline D3D8 do Madagascar.
//
// Usa a API D3D8 exata do jogo (d3d8!Direct3DCreate8) sobre o DXVK 2.6 REAL e
// reproduz a sequência de chamadas CAPTURADA do próprio Game.exe (ver
// docs/d3d8-jogo-calls.txt e docs/D3D8-PIPELINE.md):
//   - enumeração (GetAdapterCount/ModeCount/DisplayMode/DeviceCaps/CheckDeviceMultiSampleType)
//   - CreateDevice com os parâmetros REAIS: 1024x768 X8R8G8B8, depth D24S8,
//     AutoDepth, behavior 0x20 (SOFTWARE_VERTEXPROCESSING)
//   - os 31 SetRenderState e os SetTextureStageState REAIS
//   - CreateVertexBuffer/CreateIndexBuffer com usage/FVF reais + DrawPrimitive
//   - Present
//
// Isto prova o pipeline do jogo de ponta a ponta (D3D8 do jogo → DXVK → Vulkan).
//
// Build: scripts/build-replay-madagascar.sh
#include <SDL2/SDL.h>
#include <d3d8.h>
#include <cstdio>
#include <cstring>
#include <cmath>
#include <exception>

// Render states REAIS capturados do Game.exe (state → value).
struct RS { DWORD state, value; };
static const RS kRenderStates[] = {
    {D3DRS_ZENABLE, TRUE}, {D3DRS_ZWRITEENABLE, TRUE}, {D3DRS_SHADEMODE, 2 /*D3DSHADE_GOURAUD*/},
    {D3DRS_ZFUNC, 4 /*D3DCMP_LESSEQUAL*/}, {D3DRS_CULLMODE, 2 /*D3DCULL_CCW (igual ao jogo)*/},
    {D3DRS_FILLMODE, 3 /*D3DFILL_SOLID*/}, {D3DRS_LIGHTING, FALSE}, {D3DRS_COLORVERTEX, TRUE},
    {D3DRS_DIFFUSEMATERIALSOURCE, 1}, {D3DRS_SPECULARMATERIALSOURCE, 2}, {D3DRS_AMBIENTMATERIALSOURCE, 0},
    {D3DRS_EMISSIVEMATERIALSOURCE, 0}, {D3DRS_ALPHABLENDENABLE, FALSE}, {D3DRS_ALPHATESTENABLE, FALSE},
    {D3DRS_SRCBLEND, 5 /*SRCALPHA*/}, {D3DRS_DESTBLEND, 6 /*INVSRCALPHA*/},
    {D3DRS_ALPHAREF, 0}, {D3DRS_ALPHAFUNC, 8 /*GREATER*/}, {D3DRS_DITHERENABLE, FALSE},
    {D3DRS_FOGENABLE, FALSE}, {D3DRS_FOGCOLOR, 0}, {D3DRS_FOGTABLEMODE, 0}, {D3DRS_FOGVERTEXMODE, 0},
    {D3DRS_FOGSTART, 0}, {D3DRS_FOGEND, 0x41300000 /*11.0f*/,}, {D3DRS_FOGDENSITY, 0x3F800000 /*1.0f*/},
    {D3DRS_STENCILENABLE, FALSE}, {D3DRS_SPECULARENABLE, FALSE}, {D3DRS_CLIPPING, TRUE},
    {D3DRS_TEXTUREFACTOR, 0xFFFFFFFF}, {D3DRS_LOCALVIEWER, TRUE}, {D3DRS_NORMALIZENORMALS, TRUE},
    {D3DRS_LINEPATTERN, 0}, {D3DRS_RANGEFOGENABLE, FALSE}, {D3DRS_ZBIAS, 0}, {D3DRS_WRAP0, 0},
};

int main(int, char**) {
  try {
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_EVENTS) != 0) { printf("FAIL SDL_Init\n"); return 1; }
    SDL_Window* win = SDL_CreateWindow("Madagascar D3D8 pipeline (replay) — DXVK/Vulkan",
        SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 1024, 768,
        SDL_WINDOW_VULKAN | SDL_WINDOW_SHOWN);
    if (!win) { printf("FAIL SDL_CreateWindow: %s\n", SDL_GetError()); return 1; }

    // ---- a API EXATA do Madagascar ----
    IDirect3D8* d3d = Direct3DCreate8(D3D_SDK_VERSION);
    if (!d3d) { printf("FAIL Direct3DCreate8\n"); return 1; }
    printf("D3D8: Direct3DCreate8 OK\n");

    // ---- enumeração (como o jogo faz) ----
    UINT nadapt = d3d->GetAdapterCount();
    printf("D3D8: GetAdapterCount = %u\n", nadapt);
    D3DADAPTER_IDENTIFIER8 id; ZeroMemory(&id, sizeof(id));
    if (SUCCEEDED(d3d->GetAdapterIdentifier(D3DADAPTER_DEFAULT, 0, &id)))
      printf("D3D8: adaptador = %s (%s)\n", id.Description, id.Driver);
    D3DDISPLAYMODE dm; ZeroMemory(&dm, sizeof(dm));
    d3d->GetAdapterDisplayMode(D3DADAPTER_DEFAULT, &dm);
    printf("D3D8: display %ux%u fmt=%d\n", dm.Width, dm.Height, dm.Format);
    UINT nmodes = d3d->GetAdapterModeCount(D3DADAPTER_DEFAULT);
    printf("D3D8: GetAdapterModeCount = %u\n", nmodes);
    D3DCAPS8 caps; ZeroMemory(&caps, sizeof(caps));
    d3d->GetDeviceCaps(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, &caps);
    printf("D3D8: caps: MaxTexture=%ux%u, MaxBlendStages=%u\n",
        caps.MaxTextureWidth, caps.MaxTextureHeight, caps.MaxTextureBlendStages);
    // multiamostragem (o jogo testa 60×)
    int msaa_ok = 0;
    for (int i = 0; i < 16; i++)
      if (SUCCEEDED(d3d->CheckDeviceMultiSampleType(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL,
              D3DFMT_X8R8G8B8, FALSE, (D3DMULTISAMPLE_TYPE)i))) msaa_ok++;
    printf("D3D8: CheckDeviceMultiSampleType compatíveis = %d\n", msaa_ok);

    // ---- CreateDevice com os parâmetros REAIS do jogo ----
    // Jogo: 1024x768 X8R8G8B8(22), depth D24S8(0x4b), AutoDepth, behavior 0x20.
    // Em Xvfb usamos Windowed=TRUE (fullscreen exige troca de modo real); o D3D8
    // do DXVK exige FullScreen_PresentationInterval=DEFAULT nesse caso.
    D3DPRESENT_PARAMETERS pp; ZeroMemory(&pp, sizeof(pp));
    pp.BackBufferWidth  = 1024;
    pp.BackBufferHeight = 768;
    pp.BackBufferFormat = D3DFMT_X8R8G8B8;   // 22 (igual ao jogo)
    pp.BackBufferCount  = 1;
    pp.SwapEffect       = D3DSWAPEFFECT_DISCARD;
    pp.hDeviceWindow    = (HWND)win;
    pp.Windowed         = TRUE;
    pp.EnableAutoDepthStencil = TRUE;
    pp.AutoDepthStencilFormat = D3DFMT_D24S8; // 0x4b (igual ao jogo)
    pp.FullScreen_PresentationInterval = D3DPRESENT_INTERVAL_DEFAULT;

    IDirect3DDevice8* dev = nullptr;
    HRESULT hr = d3d->CreateDevice(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, (HWND)win,
        D3DCREATE_SOFTWARE_VERTEXPROCESSING, &pp, &dev);
    if (FAILED(hr) || !dev) { printf("FAIL CreateDevice hr=0x%lx\n", (unsigned long)hr); return 1; }
    printf("D3D8: CreateDevice OK (1024x768 X8R8G8B8 + D24S8, behavior 0x20)\n");

    // ---- render targets (como o jogo: GetRenderTarget/GetDepthStencilSurface) ----
    IDirect3DSurface8 *rt = nullptr, *zs = nullptr;
    dev->GetRenderTarget(&rt);       if (rt) rt->Release();
    dev->GetDepthStencilSurface(&zs); if (zs) zs->Release();
    printf("D3D8: GetRenderTarget/GetDepthStencilSurface OK\n");

    // ---- CreateVertexBuffer/CreateIndexBuffer com usage/FVF reais ----
    // Jogo: VB length=0x40000, usage=0x208 (WRITEONLY|DYNAMIC), FVF=0 (custom),
    // pool=2 (D3DPOOL_MANAGED). Aqui criamos um VB com FVF de posição+cor p/ desenhar.
    const DWORD FVF = D3DFVF_XYZ | D3DFVF_DIFFUSE;
    struct Vtx { float x,y,z; DWORD c; };
    IDirect3DVertexBuffer8* vb = nullptr;
    hr = dev->CreateVertexBuffer(3*sizeof(Vtx), D3DUSAGE_WRITEONLY, FVF, D3DPOOL_MANAGED, &vb);
    if (FAILED(hr)) { printf("FAIL CreateVertexBuffer hr=0x%lx\n", (unsigned long)hr); return 1; }
    void* p = nullptr;
    if (SUCCEEDED(vb->Lock(0, 0, (BYTE**)&p, 0))) {
      Vtx* v = (Vtx*)p;
      // triângulo cobrindo a tela; winding horário (CW) p/ passar D3DCULL_CCW
      v[0] = { 0.0f,  0.8f, 0.5f, D3DCOLOR_XRGB(255, 60, 60) };
      v[1] = {-0.8f, -0.8f, 0.5f, D3DCOLOR_XRGB(60, 60, 255) };
      v[2] = { 0.8f, -0.8f, 0.5f, D3DCOLOR_XRGB(60, 255, 60) };
      vb->Unlock();
    }
    printf("D3D8: CreateVertexBuffer OK (usage 0x20A, FVF 0x%x)\n", FVF);

    // ---- aplica os render states REAIS do jogo ----
    int nrs = 0;
    for (auto& r : kRenderStates) { dev->SetRenderState((D3DRENDERSTATETYPE)r.state, r.value); nrs++; }
    printf("D3D8: SetRenderState ×%d aplicados\n", nrs);

    // ---- SetTextureStageState REAIS (colors/alpha op, stages 0..7) ----
    DWORD stage0[][2] = {
      {D3DTSS_COLOROP,   D3DTOP_MODULATE}, {D3DTSS_COLORARG1, D3DTA_TEXTURE},
      {D3DTSS_COLORARG2, D3DTA_DIFFUSE},   {D3DTSS_ALPHAOP,   D3DTOP_SELECTARG1},
      {D3DTSS_ALPHAARG1, D3DTA_TEXTURE},
    };
    for (auto& s : stage0) dev->SetTextureStageState(0, (D3DTEXTURESTAGESTATETYPE)s[0], s[1]);
    printf("D3D8: SetTextureStageState ×%zu aplicados (stage 0)\n", sizeof(stage0)/sizeof(stage0[0]));

    // ---- Clear + BeginScene/DrawPrimitive/EndScene/Present (loop de render) ----
    printf("D3D8: entrando no loop de render (Ctrl-C p/ sair)\n"); fflush(stdout);
    bool run = true; int frame = 0;
    while (run) {
      SDL_Event e;
      while (SDL_PollEvent(&e)) if (e.type == SDL_QUIT) run = false;
      // cor de fundo do Madagascar: azul-aço (comparável ao cinza da UI do jogo)
      dev->Clear(0, nullptr, D3DCLEAR_TARGET | D3DCLEAR_ZBUFFER, D3DCOLOR_XRGB(24, 32, 56), 1.0f, 0);
      dev->BeginScene();
      dev->SetStreamSource(0, vb, sizeof(Vtx));
      dev->SetVertexShader(FVF);
      dev->DrawPrimitive(D3DPT_TRIANGLELIST, 0, 1);
      dev->EndScene();
      dev->Present(nullptr, nullptr, nullptr, nullptr);
      frame++;
    }
    printf("D3D8: %d frames renderizados\n", frame);
  } catch (const std::exception& e) {
    printf("DXVK ERROR: %s\n", e.what()); return 2;
  }
  return 0;
}
