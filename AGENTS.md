# AGENTS.md — guia para qualquer IA/dev no Lemon Native

## O que é
Launcher Android de ports de jogos de PC por **recompilação estática** (x86 → ARM64).
Cada jogo é um **port** independente. O app não embute jogos: o usuário aponta a pasta
dele e o build roda no aparelho.

## Regra de ouro (isolamento entre ports)
1. **Cada port vive inteiro em `ports/<id>/`.** `port.toml`, `recomp/`, `runtime/`,
   `gfx/`, `tests/`, `docs/`.
2. **Um port nunca importa nem depende de outro port.** Só de `core/`.
3. **Adicionar um port novo = criar `ports/<id>/` + registrar no catálogo.** Sem tocar
   no código de outro port.
4. **Cada port roda em processo Android próprio** (`android:process=":port_<id>"`), com
   sua Activity, para isolar símbolos/estado/crashes.
5. **Armazenamento separado:** `files/ports/<id>/{build,cache,saves,logs}`. Nenhum port
   lê/escreve a pasta de outro.
6. **Nomes de símbolos e libs levam prefixo do port:** `liblemon_<id>.so`,
   `lemon_<id>_*`.
7. **O launcher só fala com os ports pela interface `core/api`**, obtida via
   `lemon_port_api(ABI_VERSION)`. Nunca inclua headers/internals de um port no app.

## Como adicionar um port
```bash
cp -r ports/_template ports/<id>
# edite ports/<id>/port.toml (id, hashes esperados, gfx api, requisitos)
# implemente ports/<id>/port.zig (validate/build/launch/clean)
# registre <id> em build.zig (array port_names)
```
Não edite outros ports. Não edite `core/` para acomodar um jogo — se precisar de algo
compartilhável, proponha no core de forma genérica.

## Camadas
- `core/api` — ABI versionada (`port.zig`). Bumpar `ABI_VERSION` ao quebrar.
- `core/zig` — utilitários estáveis, genéricos (nada de jogo aqui).
- Port: `recomp/` (PE→IR→backend), `runtime/` (shims Win32), `gfx/` (DXVK).

## Stack
- **Zig** para todo o port (lifter, runtime, gráficos, áudio).
- **Kotlin + Jetpack Compose** para o shell Android, falando com Zig por JNI.
- **dxvk-native**, **SDL2/3**, decodificador x86 permissivo (ex.: Zydis, MIT).

## Regras de trabalho (para agentes)
1. Autonomia: decida, documente (`STATUS.md`, `ports/<id>/docs/DECISIONS.md`), avance.
2. **Evidência antes de afirmação:** screenshot, log ou teste. Nunca "deve funcionar".
3. Incremental: o repo compila a cada commit.
4. Não invente APIs/flags/pacotes: verifique no ambiente.
5. Nunca commite arquivos de jogo, tokens ou chaves. Ver `.gitignore`.
6. Nunca modifique a pasta original do jogo (somente leitura).
