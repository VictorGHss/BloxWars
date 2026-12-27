# Autoria de estruturas destrutíveis

Coloque cada prédio ou casa em um `Model` diretamente dentro de `Workspace.DestructibleBuildings` ou `Workspace.DestructibleHouses`. Separe o volume estrutural em peças ancoradas simples. O servidor usa caixas derivadas das dimensões dessas peças para colisão e destruição. Coloque a decoração sem função estrutural fora do modelo gerenciado.

| Elemento | Configure no Studio |
| --- | --- |
| Fundação | Use uma base explícita com `VoxelRole = "Foundation"` ou `IsFoundation = true`. Encoste as bases dos apoios dentro da projeção da fundação. O servidor protege a fundação contra dano estrutural e colisão de veículos. |
| Pilar | Use `VoxelRole = "Pillar"` ou o contêiner `Columns`. Faça o topo apoiar a laje por área, com uma face em contato ou um pilar contínuo passando pela laje. Os pilares ficam protegidos contra abalroamento. |
| Laje e cobertura | Use `VoxelRole = "Slab"` ou `Slabs`. Mantenha a espessura, o peso da fachada apoiada e os contatos coerentes com o desenho. |
| Parede | Use peças separadas em `Walls`. Em modelos com pilares, paredes passam sua própria carga para os apoios, mas o grafo não as usa para sustentar pilares ou lajes. Um contato apenas por aresta não é apoio. |

O grafo usa studs nas dimensões e unidades de jogo para peso e capacidade. A cor e o material visual não alteram a capacidade. Evite caixas sobrepostas representando a mesma peça, pois cada membro tem peso próprio. O limite de tolerância do contato é 0,35 stud. Após importar, valide a estabilidade intacta, o dano superficial, a perda de um apoio e a perda de apoios suficientes para colapsar. O atributo numérico positivo e finito `StructuralCapacity` permite definir a capacidade intacta de uma laje ou pilar específico. Sem o atributo, permanece o cálculo padrão a partir do volume ou peso próprio. Comece pela carga medida e pelo comportamento desejado na perda de apoio.

O perfil de teste nesta rodada é limitado à geometria salva de `TestBuilding_01` marcada como gerada, com seis pilares contínuos de `2.5 × 25.5 × 2.5` e laje intermediária de `36 × 1.5 × 24`. A capacidade é 130 por pilar e 460 para essa laje. A cobertura, as fundações, as casas e os modelos de autoria comum conservam os valores padrão, salvo atributo explícito.
