# Third-Party Notices & Open-Source Audit — BloxWars Movement

Este documento registra as fontes open-source pesquisadas, o status de licença verificado e quais referências foram efetivamente incorporadas ou adaptadas na branch `feat/oss-movement` (**BLOX-OSS-MOVEMENT-01**).

## 1. Fontes com Licença Permissiva Verificada (Aprovadas)

| Projeto | URL | Licença | Uso no BloxWars |
|---|---|---|---|
| **PhysicsCharacterController** (dthecoolest / datlass) | https://github.com/datlass/PhysicsCharacterController | **MIT License** — Copyright (c) 2022 dthecoolest | Referência arquitetural de Single-Writer com Mover Constraints (`ControllerManager` + `VectorForce` em espaço World no centro de massa) sem disputa de autoridade com o `Humanoid`. |
| **Hooksystem** (Ecliptorhizes) | https://github.com/Ecliptorhizes/Hooksystem | **MIT License** (Uncopylocked) | Referência de física de grappling hook por pêndulo real, tensão centrípeta, recolhimento (`reel`), slingshot lateral/reverso e conservação de momentum na soltura (`src/shared/Movement/OSSGrapplePendulum.luau`). |

### Texto da Licença MIT (aplicável às referências acima)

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

## 2. Fontes Pesquisadas e NÃO Incorporadas (Sem Licença Explícita ou Indisponíveis)

Código publicamente visível sem licença explícita não autoriza reutilização; portanto **nenhum código** das fontes abaixo foi copiado:

- `https://github.com/thezoMx/grappling-hook-roblox` — Repositório não encontrado/não indexado publicamente com licença verificável.
- `https://github.com/yahyio/roblox-grapple-system` — Repositório não encontrado/não indexado publicamente com licença verificável.
- `https://devforum.roblox.com/t/rope-swing-tech-demo-open-source-342025/3520031` — Post de comunidade sem arquivo `LICENSE` explícito verificado; usado apenas como referência conceitual.
- `https://devforum.roblox.com/t/movementhandler-crouch-sprint-slide-prone/1539379/` — Post de comunidade sem arquivo `LICENSE` explícito verificado; usado apenas como referência conceitual.
- `https://github.com/skyzwrl/grapple` — Projeto em `roblox-ts` sem licença MIT explicitamente confirmada na busca; não incorporado.

## 3. Decisão Arquitetural (Single-Writer)

Para evitar conflitos entre múltiplos controllers disputando o `HumanoidRootPart`, o protótipo OSS mantém o `ControllerManager` + `VectorForce` único (padrão Single-Writer de `PhysicsCharacterController`) e integra o solver de pêndulo/slingshot (`OSSGrapplePendulum.luau`) diretamente no `MotorStep`, com alternância em runtime via atributo `LocalPlayer:GetAttribute("UseOSSMovement")` (`true` = protótipo OSS; `false` = solver legado).
