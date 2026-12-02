# Runtime (shims Win32) — Madagascar

O `Game.exe` importa 168 funções (ver `IMPORTS.md`). O runtime implementa em Zig só o
que o jogo realmente usa, e **loga toda chamada ausente** (fallback do `DECISIONS.md` D9).

## Como funciona

1. **Loader** (`runtime/guest.zig`): mapeia o PE na região de 4 GiB, no `ImageBase`
   (`0x00400000`), e aplica relocations.
2. **IAT → stubs**: o runner (`tools/run_tool.zig`) preenche cada entrada da IAT com o
   endereço de um *stub*. Cada stub carrega o índice do import.
3. **Interpretador** (`recomp/interp.zig`) executa o código; quando o EIP cai num stub,
   chama `runtime/shim_dispatch.zig` com `DLL!Função`.
4. **Shim** lê os argumentos da pilha do guest, executa, escreve o resultado em `EAX`
   e informa **quantos argumentos** (stdcall) o chamador deve descartar.
5. **Convenção de chamada**: KERNEL32/USER32 são **stdcall** — o *callee* limpa os
   argumentos. `shim_dispatch.argCount()` dá a contagem; o runner ajusta `ESP` com
   `4 (retorno) + args*4`.

## Implementado até agora

- **Tempo**: `GetTickCount`, `timeGetTime`, `QueryPerformanceFrequency/Counter`.
- **Processo/módulo**: `GetModuleHandleA/W`, `GetCommandLineA/W`, `GetCurrentProcess[Id]`,
  `GetCurrentThread[Id]`, `GetVersion`, `GetVersionExA`, `GetSystemInfo`.
- **Heap**: `HeapCreate/Destroy/Alloc/Free`, `GetProcessHeap`, `VirtualAlloc/Free`,
  `GlobalAlloc/Free`, `LocalAlloc/Free` (bump allocator no heap do guest).
- **TLS**: `TlsAlloc/Free/GetValue/SetValue`.
- **String/locale**: `GetACP`, `GetCPInfo`, `GetLocaleInfoA`, `CompareString*`,
  `MultiByteToWideChar`, `WideCharToMultiByte`, `GetStringType*`, `Get(Current/System)DirectoryA`.
- **Sync/erros**: `InitializeCriticalSection` etc., `Interlocked*`, `Set/GetLastError`.
- **Diagnóstico**: `OutputDebugStringA` → log do Lemon.

## Pendente (próximo)

- **USER32**: janela/mensagens (`CreateWindowExA`, `PeekMessageA`, `DispatchMessageA`...).
- **d3d8 + binkw32 + DSOUND**: via `gfx/dxvk.zig` (D3D8→DXVK) e SDL (áudio).
- **Threads reais**: `CreateThread` (hoje stub); o jogo cria threads de áudio/render.

## Prova atual

`zig build run-game -- <Game.exe>` executa o EntryPoint do jogo, e o jogo **chama
imports reais** (ex.: `GetVersionExA`, `GetModuleHandleA`, `HeapCreate`) respondidos
pelos shims — sem pendências nessas chamadas.
