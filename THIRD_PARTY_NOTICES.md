# Third-Party Notices — BloxWars

Este documento registra bibliotecas open-source avaliadas e integradas para destruição voxel no BloxWars (`BLOX-OSS-DESTRUCTION-01`).

## Integrado

### VoxBreaker (`Bartokens/VoxBreaker`)
- **Repositório:** https://github.com/Bartokens/VoxBreaker
- **Commit upstream:** `271839f1b9356536be471347390a7f82a133a55c` (2025-12-13)
- **Licença:** MIT (`src/shared/ThirdParty/VoxBreaker/LICENSE`)
- **Arquivos vendorizados:**
  - `src/shared/ThirdParty/VoxBreaker/init.luau` (de `VoxBreaker.lua`)
  - `src/shared/ThirdParty/VoxBreaker/PartCache.luau` (de `PartCache.lua`)
  - `src/shared/ThirdParty/VoxBreaker/Table.luau` (de `PartCacheTable.lua`)
  - `src/shared/ThirdParty/VoxBreaker/LICENSE`
- **Motivo da escolha:** licença MIT explícita, zero dependências externas, `PartCache` embutido para pooling de fragmentos, integração direta com Rojo e API simples de hitbox voxel (`CreateHitbox` / `VoxelizePart`).
- **Alterações locais:** nenhuma alteração funcional nos arquivos vendorizados; apenas renomeação para convenção Rojo (`.luau`, `init.luau`, `Table.luau`). O módulo é acionado via adaptador alternável em `src/server/Services/DestructionService.luau` (`SetEngineMode("VoxBreaker" | "Legacy")`).

## Avaliados e Não Integrados

### Vex-2.0 (`qrisquinn/Vex-2.0`)
- **Repositório:** https://github.com/qrisquinn/Vex-2.0
- **Commit upstream:** `7d3d25d7b1502ce0e843b64fcb06fc6265eea3d4` (2025-10-19)
- **Licença:** MIT
- **Motivo:** alternativa viável e bem documentada, mantida como segunda opção caso `VoxBreaker` apresente gargalo em stress test 32 jogadores.

### Shatterbox (`azavier-a/Shatterbox`)
- **Repositório:** https://github.com/azavier-a/Shatterbox
- **Licença:** **Nenhuma licença detectada** (`license: null` na API do GitHub).
- **Motivo da rejeição:** risco legal de redistribuição sem permissão explícita.

### VoxelDestruct / VoxDestruct
- **Origem:** recursos da comunidade no Roblox DevForum.
- **Motivo da rejeição:** sem repositório Git público com licença MIT verificada para pinagem de commit no pipeline Rojo.
