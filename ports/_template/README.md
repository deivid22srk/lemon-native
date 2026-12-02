# Port template

Copie esta pasta para criar um port novo (ver `AGENTS.md`):

```bash
cp -r ports/_template ports/<novo-id>
```

Depois:

1. `port.toml` — preencha `id`, `name`, `entry_exe`, `native_lib`, `main_activity`,
   `expected_files` (nome + tamanho + sha256 do executável e libs), `gfx.api`, requisitos.
2. `port.zig` — implemente `validate/build/launch/clean` (interface `core/api`).
3. `recomp/` — parser PE + lifter x86 → IR → backend (pode reaproveitar padrões do
   port Madagascar, mas **sem importar** o port Madagascar; duplique o que precisar).
4. `runtime/` — shims Win32 que o jogo realmente importa.
5. `gfx/` — cola D3D → dxvk-native.
6. Registre o id em `build.zig` (array `port_names`).
7. Crie `docs/DECISIONS.md` e `PORT.md`.

**Não edite** outros ports nem o `core/` para acomodar este jogo.
