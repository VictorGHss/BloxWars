# R1.0-B2 · GO para integração experimental na arena R1.1

No spike, restava uma faixa contínua de 4 × 1 studs da base até a laje. A plataforma permaneceu corretamente naquela rodada. Uma sonda limitada à base poderia aceitar um pé isolado depois de um corte mais alto.

Na bancada de dois pavimentos, os dois apoios são explícitos. `SupportGraph.AnalyzeMember` verifica se há uma componente voxel contínua entre a base e o topo de cada pilar. Sem caminho de apoio, a bancada remove laje e paredes superiores. Ocupação, dano e meshing do voxel foram preservados.

| Executado no Studio | Resultado |
| --- | --- |
| Série de 23 impactos | 2 → 1 → 0 apoios. A laje ficou após o corte leste e saiu com o segundo pavimento no terceiro impacto do corte oeste. |
| Âncora e travessia | Âncora inválida no segundo impacto. Sonda livre no sétimo impacto na parede. Em Play solo, avatar de Z −1,57 intacto a +5,17 após a brecha. |
| Dois clientes e reset | Ambos coincidiram com o servidor na montagem, após o colapso e no reset. Assinatura, âncora, bloqueio da passagem e os dois apoios foram restaurados. |
| Impacto e colisores | Primeiro 0,20 ms, máximo 2,95 ms. Colisores 15 → 41 de pico → 39 após colapso → 15 no reset. Até 12 peças geradas em um impacto. |
| Frame time em Play solo | p95 de 18,12 → 18,18 ms, 60 quadros por janela antes e depois do primeiro impacto. |

Studio 0.751.0.7511605, i5-10400, GT 1030 e 23,9 GiB de RAM. Sessões locais, streaming desativado. Rojo 7.8.1, StyLua 2.7.0 e Selene 0.33.0 passaram.

Abra `.build/BloxWars-voxel-validation.rbxlx` em Play e clique em **Rodar série**. Para repetir apenas o colapso, use **Cortar leste** três vezes, depois **Cortar oeste** três vezes. **Reset** recompõe os dois pavimentos. Evidência em `.build/VoxelValidation-runtime.json`.

Pendentes para a arena: sobrecarga e redistribuição de peso, queda dos remanescentes dos pilares, escala, volumes de movimento e entrada tardia neste place. O colapso experimental remove o pavimento sem simular a queda.

