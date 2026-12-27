# R1.0-B · DESTRUCTION-SPIKE-01

**GO CONDICIONAL para C, núcleo voxel.** C combinou recorte de 1 stud, travessia comprovada, colisores compactos e entrada tardia consistente. Condicionar a seleção à validação de perda de apoios sob carga e a uma bancada maior com os volumes de movimento previstos. B é a alternativa de menor custo por impacto. A teve o maior pico e variou na preservação da borda e na passagem da sonda.

| Studio local, 17 impactos por candidato | A · Rubble Chip | B · Painéis | C · Voxel |
| --- | --- | --- | --- |
| Primeiro impacto na parede / maior tempo da série | 36,56 / 36,56 ms | 0,045 / 0,25 ms | 0,165 / 1,43 ms |
| Colisores intactos / pico / fim | 7 / 42 / 28 | 50 / 50 / 26 | 7 / 23 / 20 |
| Instâncias da estrutura + detritos, intactas / pico / fim | 14 / 53 / 35 | 57 / 57 / 32 | 21 / 37 / 34 |
| Máximo de peças geradas em um impacto | 40 | 0 | 9 |
| Frame time p95 antes → após o primeiro impacto, Play solo | 17,74 → 18,25 ms | 17,89 → 17,87 ms | 18,31 → 18,18 ms |
| Dano, janela e borda | Remoção progressiva e recorte irregular, com fragmentos suspensos. Vão livre. A borda distante variou. | Dano acumulado e recortes retangulares de até 4 × 2,5 studs. Vão e borda preservados. | Dano acumulado e recortes em degraus de 1 stud. Vão e borda preservados. |
| Colisão, travessia e integração com movimento | Avatar atravessou. A sonda de 2,4 × 5,2 studs variou entre rodadas. Exige calibrar colisões dos meshes. | Sonda livre no sexto impacto na parede e avatar atravessou. A colisão usa a própria peça modular. | Sonda livre no sétimo impacto na parede e avatar atravessou. A colisão usa as mesmas caixas que representam a ocupação. |
| Âncora e apoio | Âncora continuou ativa. Os seis impactos no pilar geraram 16 fragmentos no primeiro e removeram zero. Plataforma permaneceu. | Âncora invalidada no segundo impacto no ponto. Plataforma saiu no segundo impacto na base. | Âncora invalidada no segundo impacto no ponto. Plataforma permaneceu após os três impactos na base. |
| Replicação e reset | Dois clientes coincidiram com servidor. Reset conferiu com zero detritos. | Dois clientes coincidiram com servidor. Reset conferiu. | Entrada tardia recebeu o dano. Dois clientes coincidiram com servidor. Reset conferiu. |

**Condições.** Studio 0.751.0.7511605, Windows 11 Pro, i5-10400, GeForce GT 1030 e 23,9 GiB de RAM. Tempos de impacto e contagens da sessão com dois clientes locais. O segundo entrou após o dano em C. Streaming desativado. A série usa quatro impactos na parte baixa da parede, quatro um pouco acima e três em cada ponto restante. O tempo inclui a espera do GeometryService em A. Os sete impactos seguintes de A na parede ficaram entre 0,32 e 0,66 ms. Frame time de janelas de um segundo em sessão solo, cerca de 60 amostras por janela; a janela posterior também inclui impactos seguintes. A cadência da sessão de dois clientes limitou a comparação de frame time nessa sessão.

O avatar do C parou em Z = −1,56 com a parede íntegra e chegou a Z = +5,23 pela brecha. A bancada testa a face de montagem da âncora com um raio curto e usa três raios na base do pilar para a regra simplificada da plataforma. Detritos de A são replicados, sem colisão e com expiração. Permanecem pendentes perda de apoios sob carga, latência, streaming, cena maior, volumes definitivos de movimento e entrada tardia em A e B.

## Reproduzir

1. Abra `.build/BloxWars-destruction-spike-01.rbxlx`, pressione **Play**, escolha A, B ou C e clique em **Rodar série**. Atravesse a parede com o avatar, confira o marcador de âncora e clique em **Reset**.
2. Para replicação, use **Server & Clients** no mesmo place e compare as mensagens `[DESTRUCTION-CLIENT]` no Output. Procure a mesma revisão e `matches=true` nos clientes. Para entrada tardia, adicione outro cliente após a série. [Modos de teste no Roblox Studio](https://create.roblox.com/docs/studio/testing-modes)

## Proveniência e verificações

- Fundação `3da8e733a231f850a3191f9080b82edd887f3cbf` em `reboot/r1-foundation`. Projeto Rojo isolado da fundação.
- Rubble MIT, Copyright 2026 debugasync, fixado em `299951ec0c3bedb8b565d3cc666fc5e1ccdc88db`, com LICENSE. Adaptações para aguardar a fratura no servidor, organizar fragmentos por membro, desativar a colisão dos detritos e limpar o estado no reset. GeometryService é experimental neste ensaio. [Rubble no commit auditado](https://github.com/debugasync/Rubble/tree/299951ec0c3bedb8b565d3cc666fc5e1ccdc88db), [GeometryService](https://create.roblox.com/docs/reference/engine/classes/GeometryService)
- Legado interno `61c5ea722282ba8cdac16f00d0067494562a18b8`. Reutilizados `GridCodec`, `GreedyBoxes`, `Carve` e `Types`. `SupportGraph` modela conectividade e carga. `StructuralCapacity` resolve capacidades por papel ou atributos. `StructuralDebris` usa VoxBreaker para efeitos. `DestructionService` integra a destruição ao ciclo de vida, à rede e à configuração do legado. Esses quatro foram inspecionados e ficaram fora da bancada.
- Vex traz grade, meshing e pooling. VoxBreaker traz voxelização e PartCache. Ambos foram inspecionados, têm licença MIT nos commits verificados e ficaram fora do place. [Vex 7d3d25d](https://github.com/qrisquinn/Vex-2.0/tree/7d3d25d7b1502ce0e843b64fcb06fc6265eea3d4), [VoxBreaker 271839f](https://github.com/Bartokens/VoxBreaker/tree/271839f1b9356536be471347390a7f82a133a55c)
- **Rojo 7.8.1**, **StyLua 2.7.0** e **Selene 0.33.0** passaram. `GreedyBoxes.RunRegressionTest()` retornou `true` no Studio.
- Evidência bruta em `.build/DestructionSpike-runtime.json`. SHA-256 do place `32e9f93386e49c8a598b6f0335532816b02ca72c9f06f1825836833eae1178e0`.

