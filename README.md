# Lemon Native

**Launcher de ports de jogos de PC para Android, via recompilação estática x86 → ARM64.**

O usuário abre o app, escolhe o port, aponta a **pasta do jogo que já possui**, toca
em **Build** (a recompilação acontece *no próprio aparelho*) e depois em **Jogar**.
Gráficos via **DXVK + Vulkan (Turnip)**.

> Este repositório **não contém** executáveis, assets ou binários derivados de nenhum
> jogo. Os jogos vêm da cópia legal do usuário. Ver `NOTICE.md` e `.gitignore`.

## Estrutura

| Pasta | Papel |
|---|---|
| `app/` | Launcher Android (Kotlin + Compose): UI, seleção de pasta (SAF), fila de build. |
| `core/api/` | A **única** interface launcher↔port (ABI versionada). |
| `core/zig/` | Utilitários compartilhados estáveis (log, hash, fila, vmem, zip). |
| `ports/<id>/` | **Tudo** de um port, autocontido. Um port nunca importa outro. |
| `ports/_template/` | Esqueleto de um port novo. |
| `third_party/` | Dependências de terceiros (versão fixa + licença). |
| `scripts/` | Dev: Termux, X11, build, screenshots. |
| `.github/workflows/` | CI que compila o APK (matriz por port). |

## Começando

```bash
zig build test          # testa o core
zig build               # compila os ports → zig-out/lib/liblemon_<id>.so
```

Ver `AGENTS.md` para as regras de isolamento e como adicionar um port.
Estado atual do projeto: `STATUS.md`.
