# Third-Party Notices ÔÇö BloxWars

Este documento registra bibliotecas open-source avaliadas e integradas para destrui├º├úo voxel no BloxWars (`BLOX-OSS-DESTRUCTION-01`).

## Integrado

### VoxBreaker (`Bartokens/VoxBreaker`)
- **Reposit├│rio:** https://github.com/Bartokens/VoxBreaker
- **Commit upstream:** `271839f1b9356536be471347390a7f82a133a55c` (2025-12-13)
- **Licen├ºa:** MIT (`src/shared/ThirdParty/VoxBreaker/LICENSE`)
- **Arquivos vendorizados:**
  - `src/shared/ThirdParty/VoxBreaker/init.luau` (de `VoxBreaker.lua`)
  - `src/shared/ThirdParty/VoxBreaker/PartCache.luau` (de `PartCache.lua`)
  - `src/shared/ThirdParty/VoxBreaker/Table.luau` (de `PartCacheTable.lua`)
  - `src/shared/ThirdParty/VoxBreaker/LICENSE`
- **Motivo da escolha:** licen├ºa MIT expl├¡cita, zero depend├¬ncias externas, `PartCache` embutido para pooling de fragmentos, integra├º├úo direta com Rojo e API simples de hitbox voxel (`CreateHitbox` / `VoxelizePart`).
- **Altera├º├Áes locais:** nenhuma altera├º├úo funcional nos arquivos vendorizados; apenas renomea├º├úo para conven├º├úo Rojo (`.luau`, `init.luau`, `Table.luau`). O m├│dulo ├® acionado via adaptador altern├ível em `src/server/Services/DestructionService.luau` (`SetEngineMode("VoxBreaker" | "Legacy")`).

## Avaliados e N├úo Integrados

### Vex-2.0 (`qrisquinn/Vex-2.0`)
- **Reposit├│rio:** https://github.com/qrisquinn/Vex-2.0
- **Commit upstream:** `7d3d25d7b1502ce0e843b64fcb06fc6265eea3d4` (2025-10-19)
- **Licen├ºa:** MIT
- **Motivo:** alternativa vi├ível e bem documentada, mantida como segunda op├º├úo caso `VoxBreaker` apresente gargalo em stress test 32 jogadores.

### Shatterbox (`azavier-a/Shatterbox`)
- **Reposit├│rio:** https://github.com/azavier-a/Shatterbox
- **Licen├ºa:** **Nenhuma licen├ºa detectada** (`license: null` na API do GitHub).
- **Motivo da rejei├º├úo:** risco legal de redistribui├º├úo sem permiss├úo expl├¡cita.

### VoxelDestruct / VoxDestruct
- **Origem:** recursos da comunidade no Roblox DevForum.
- **Motivo da rejei├º├úo:** sem reposit├│rio Git p├║blico com licen├ºa MIT verificada para pinagem de commit no pipeline Rojo.

---

# Third-Party Notices & Open-Source Audit ÔÇö BloxWars Movement

Este documento registra as fontes open-source pesquisadas, o status de licen├ºa verificado e quais refer├¬ncias foram efetivamente incorporadas ou adaptadas na branch `feat/oss-movement` (**BLOX-OSS-MOVEMENT-01**).

## 1. Fontes com Licen├ºa Permissiva Verificada (Aprovadas)

| Projeto | URL | Licen├ºa | Uso no BloxWars |
|---|---|---|---|
| **PhysicsCharacterController** (dthecoolest / datlass) | https://github.com/datlass/PhysicsCharacterController | **MIT License** ÔÇö Copyright (c) 2022 dthecoolest | Refer├¬ncia arquitetural de Single-Writer com Mover Constraints (`ControllerManager` + `VectorForce` em espa├ºo World no centro de massa) sem disputa de autoridade com o `Humanoid`. |
| **Hooksystem** (Ecliptorhizes) | https://github.com/Ecliptorhizes/Hooksystem | **MIT License** (Uncopylocked) | Refer├¬ncia de f├¡sica de grappling hook por p├¬ndulo real, tens├úo centr├¡peta, recolhimento (`reel`), slingshot lateral/reverso e conserva├º├úo de momentum na soltura (`src/shared/Movement/OSSGrapplePendulum.luau`). |

### Texto da Licen├ºa MIT (aplic├ível ├ás refer├¬ncias acima)

```text
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 2. Fontes Pesquisadas e N├âO Incorporadas (Sem Licen├ºa Expl├¡cita ou Indispon├¡veis)

C├│digo publicamente vis├¡vel sem licen├ºa expl├¡cita n├úo autoriza reutiliza├º├úo; portanto **nenhum c├│digo** das fontes abaixo foi copiado:

- `https://github.com/thezoMx/grappling-hook-roblox` ÔÇö Reposit├│rio n├úo encontrado/n├úo indexado publicamente com licen├ºa verific├ível.
- `https://github.com/yahyio/roblox-grapple-system` ÔÇö Reposit├│rio n├úo encontrado/n├úo indexado publicamente com licen├ºa verific├ível.
- `https://devforum.roblox.com/t/rope-swing-tech-demo-open-source-342025/3520031` ÔÇö Post de comunidade sem arquivo `LICENSE` expl├¡cito verificado; usado apenas como refer├¬ncia conceitual.
- `https://devforum.roblox.com/t/movementhandler-crouch-sprint-slide-prone/1539379/` ÔÇö Post de comunidade sem arquivo `LICENSE` expl├¡cito verificado; usado apenas como refer├¬ncia conceitual.
- `https://github.com/skyzwrl/grapple` ÔÇö Projeto em `roblox-ts` sem licen├ºa MIT explicitamente confirmada na busca; n├úo incorporado.

## 3. Decis├úo Arquitetural (Single-Writer)

Para evitar conflitos entre m├║ltiplos controllers disputando o `HumanoidRootPart`, o prot├│tipo OSS mant├®m o `ControllerManager` + `VectorForce` ├║nico (padr├úo Single-Writer de `PhysicsCharacterController`) e integra o solver de p├¬ndulo/slingshot (`OSSGrapplePendulum.luau`) diretamente no `MotorStep`, com altern├óncia em runtime via atributo `LocalPlayer:GetAttribute("UseOSSMovement")` (`true` = prot├│tipo OSS; `false` = solver legado).
