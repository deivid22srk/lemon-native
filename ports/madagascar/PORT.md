# Madagascar — notas técnicas do port

> Última atualização: 2026-12-02
> Analista: agente Lemon Native
> **Nada neste repositório contém código/assets originais do jogo.** Todo o
> reconhecimento abaixo foi feito em modo leitura sobre a cópia local do usuário.

## 1. Identificação da edição

Fonte analisada:

```
Madagascar_Win_Files_EN/Game Files/
```

| Campo | Valor |
|---|---|
| Título | **Madagascar** (o jogo de PC, 2005) |
| Publicadora (strings do exe) | `Activision` |
| Chave de registro gravada pelo exe | `Activision\Madagascar`, `Activision\Madagascar\Save`, `Activision\Madagascar\Screen shots` |
| Desenvolvedor provável | **Beenox** (string `Beenox-Quit Game` no binário; versão PC do jogo de 2005) |
| Distribuição da cópia | rip "VACE" via `setup.bat` + `v-arc.exe` (arquivos `data.uha`/`data2.uha` já extraídos) |
| Tamanho total | ~552 MB, 94 arquivos |
| Idioma | `..._EN` (inglês); há pastas de streams/imagens com cultura (`US`) |
| Empacotador/proteção de mídia | **Nenhum detectado.** Ver §7. |

> ⚠️ **Ressalva ao usuário:** a cópia traz `README.txt` de `oldgamesdownload.com`
> ("We work very hard to provide you with these downloads") e `setup.bat` de rip
> "VACE". Esses grupos não são reedição oficial/licenciada. Ver o aviso de
> segurança enviado ao usuário. O pipeline do Lemon Native é 100% neutro: ele
> apenas recompila *a cópia que o usuário já possui*. Nenhum arquivo do jogo é
> redistribuído.

## 2. Layout dos arquivos (relevante para o port)

```
Game Files/
├── Launcher.exe          # 4.8 MB  — launcher/instalador (NÃO é o jogo)
├── setup.bat             # desempacotador VACE (já rodado)
├── Game/
│   ├── Game.exe          # 2.34 MB — EXECUTÁVEL REAL DO JOGO
│   ├── binkw32.dll       # 331 KB  — Bink Video (áudio+cutscenes)
│   ├── Data/             # mdgdict.bnx, StringId.bin, dsstdfx.bin, Fonts/, Images/
│   ├── Images/           # UI (Circle/Cross/Square/Triangle/MousePointer .png), US/
│   ├── Levels/           # 17 × *.stream (global, title, map, banquet, battle, ...)
│   └── Streams/          # Music/*.rws (streams de áudio), US/
└── Sound/                # UI_*.wav
```

- **Arquivo de entrada do port:** `Game/Game.exe`.
- Assets em `*.stream` (formato interno da engine) + `.rws` (streams de áudio).
- `Launcher.exe` é GDI32/COMCTL32 (instalador clássico) — **fora do escopo**; o port
  aponta direto para `Game.exe`.

## 3. Formato do executável

`Game/Game.exe`:

| Propriedade | Valor |
|---|---|
| Formato | **PE32, i386 (x86 32-bit)**, `pei-i386` |
| ImageBase | `0x00400000` |
| Entry point | `0x0055a0b2` (RVA `0x15a0b2`) |
| Subsystem | Windows GUI (2) |
| Sections | `.text`, `_rwcseg`, `.rdata`, `.data`, `_rwdseg`, `.data1`, `.rsrc`, `.reloc` |
| Relocations | **Sim** (`HAS_RELOC`), `.reloc` 107 KB — o PE é relocável (bom para carregar fora da ImageBase) |
| Compilador | Visual C++ (CRT: `Microsoft Visual C++ Runtime Library`) |
| Debug directory | Presente mas vazio |
| TLS | Diretório TLS citado, mas imports usados são `TlsAlloc/Free/GetValue/SetValue` do KERNEL32 |

As seções `_rwcseg`/`_rwdseg` são a assinatura da engine **RW** (ver §5).

## 4. Imports (define os shims do runtime)

`Game.exe` importa 8 DLLs:

```
d3d8.dll     -> Direct3D 8   (Direct3DCreate8)
WINMM.dll    -> multimedia/timing
binkw32.dll  -> Bink Video   (_BinkOpenDirectSound@4, ...)
KERNEL32.dll -> heap, arquivos, threads, TLS
USER32.dll   -> janela/mensagens
ADVAPI32.dll -> registro, etc.
ole32.dll    -> COM base
DSOUND.dll   -> DirectSound (áudio)
dinput8.dll  -> DirectInput8Create, e monta "<dir>\dinput8.dll" (carregada dinamicamente)
```

Também há `GetProcAddress/LoadLibrary` dinâmico e `ChangeDisplaySettingsA`/
`EnumDisplaySettingsA` (resolução de tela).

`Launcher.exe` (fora de escopo) usa GDI32/WINSPOOL/COMCTL32/SHLWAPI/OLEAUT32.

## 5. Engine e gráficos

- **Assinatura RenderWare (RW)**: seções `_rwcseg`/`_rwdseg`, strings
  `LEVELS\GLOBAL.STREAM`, `LEVELS\%s`, `*.rws`. O Madagascar de PC (Beenox 2005)
  usa uma **engine RW (RenderWare) com front-end D3D8**.
- **API gráfica: Direct3D 8** (`d3d8.dll!Direct3DCreate8` — único entry point de
  renderização importado).
  - Decisão de camada: D3D8 → **DXVK tem suporte a D3D8 nativo** (backend d3d8 do
    DXVK moderno, ex-`d8vk`). Não será necessário escrever wrapper próprio de
    imediato; validar no spike §6.7/§4.
- **Áudio:** DirectSound (`DSOUND.dll`) + Bink (`binkw32.dll`, `_BinkOpenDirectSound@4`)
  + streams `Streams/Music/*.rws` + `Sound/UI_*.wav`.
- **Vídeo/cutscenes:** **Bink Video** (`binkw32.dll`). Decodificação de Bink é
  proprietária; estratégia em §6.5/DECISIONS.
- **Input:** DirectInput8 (import estático) + carregamento dinâmico de `dinput8.dll`;
  strings de gamepad (`Settings\Controls\Gamepads\PadID%d`, `Player%d\%s1/2`).
- **Saves:** grava em `Activision\Madagascar\Save` (**registro + Documents**, não na
  pasta do jogo) → o shim de registro/`SHGetFolderPath` precisa redirecionar para
  `files/ports/madagascar/saves`.

## 6. Características de CPU/ABI (a validar no lifter)

- x86 32-bit; provável uso intenso de **x87** (FPU) e **SSE/SSE2**.
- **flags** de EFLAGS usadas por código compilado por MSVC → avaliar lazy flags.
- **SEH** (MSVC) — pode aparecer; tratar como pendência.
- Chamadas indiretas/vtables/jump tables: exigem tabela `guest addr → host fn`.
- Threads: provavelmente áudio + render.

*(Confirmar mix real de instruções decodificando `.text` no marco M3.)*

## 7. Proteção / empacotamento

- Não há `UPX`/`ASPack`/`Themida`/`VMProtect`/`SecuROM`/`SafeDisc`/`StarForce`
  detectado no `Game.exe` (o hit de "UPX" em `strings` é falso positivo — trecho de
  dados, o binário não é packeado: seções legíveis e `.reloc` intacto).
- **Portanto o port pode prosseguir.** Se durante o lifter aparecer região
  auto-modificável ou checksum anti-tamper, parar e reportar (§2 do briefing).

## 8. Hashes de validação (para o `port.toml`)

| Arquivo | Tamanho | SHA-256 |
|---|---|---|
| `Game/Game.exe` | 2 342 912 | `a8dcfe45da2a9145528845a863101611074896f2453a4cc16a360397f7ecda28` |
| `Game/binkw32.dll` | 338 944 | `c6c06e2d21f2179f0b7fbe829a4b17a7b371440d2c679253ec86b64d421185bd` |
| `Launcher.exe` | 5 038 080 | `0ffa8eb539bde2a48f0f730280394d96d721b1a2588bbb20b14d4da66481473e` |

## 9. Próximos passos

1. Decodificar `.text` (cobertura de opcodes x87/SSE) — insumo do lifter (M3).
2. Confirmar suporte D3D8 no dxvk-native e caminho de build aarch64 (spike, §6.7).
3. Definir tratamento de Bink Video (DECISIONS).
