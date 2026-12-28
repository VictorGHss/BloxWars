# BloxWars · ALPHA-OVERHAUL-01 · Relatório de entrega

**Veredito** — Closed Alpha 02 jogável em Studio. Candidata a playtest privado, sem republicação. A experiência disponível no Roblox continua na versão anterior.

- Diretório `D:\Codigos\Projetos\BloxWars-reboot` · branch `reboot/r1-foundation`
- Base `d8ae49faa853ea99916246fb7f126bd8dc1f97b8` · código final `78e44525a2853574bbca3a58620e0966438b5252`. O commit seguinte registra esta entrega.
- Build local `.build/BloxWars-CLOSED-ALPHA-02.rbxlx` · SHA-256 `96466D872C3CFEEA630ECB00B14250004D9A87A31F94D605A12D89274D14AEDD`
- Reprodução a partir do Rojo com `rojo build map-01.project.json -o .build/BloxWars-CLOSED-ALPHA-02.rbxlx`. Os artefatos de teste ficam locais. AGENTS.md e as 19 skills foram preservados fora dos commits.

## Escopo e validação

Todas as fases têm implementação e verificação estática. A tabela diferencia os testes realizados. A partida completa ocorreu em I2, antes dos dois ajustes locais de apresentação e movimento. I4 recebeu regressão dirigida com dois clientes. As posições iniciais de alguns cenários foram preparadas no servidor. As ações usaram os controles do jogo.

| Fase e commit | Entrega | Evidência e limites |
|---|---|---|
| A · d5660b9 | Separação 1P/3P, Motor6D, AK-12 e marreta na mão, tracer a partir do cano, estados replicados | Dois clientes. Observador registrou corrida, agachamento, slide, dive, prone, gancho, disparo, recarga e marreta em rodadas de integração. Entrada tardia preservou equipamento e destruição. |
| B · 0a34b31 | Sprint multidirecional, inércia, cancelamento, dive balístico e transições de postura | Solo, sprint 46 → slide 56,5 → sprint 46,1 studs/s. Dois clientes registraram slide → sprint → dive → prone. Bindings temporários em teclado exercitaram ações de L3/B/LB/RB. Analógico físico pendente. |
| C · 00aea5f, a247760 | Tensão da corda, tração, controle tangencial, impulso inicial, varredura de colisão e estabilização vertical | Em C, a âncora permaneceu após remalhagem e foi invalidada por explosão com AnchorDestroyed. Testes em A, B e C. Frente à parede A, o corpo tombava até Y 0,48. Após ajuste, 11 tentativas solo e 3 multiplayer sem queda, mínimo aproximado de 3,57. Não cobre toda combinação de parede, altura e latência. |
| D · ab275fa | Granada física do servidor, arrasto de contato, explosão, dano por material, conectividade, seção e carga dos apoios | Pilar NW perdeu suporte com 89% do volume e 25% de seção. Segundo apoio removido por marreta derrubou apenas a laje oeste em solo. Em dupla, 132 colisores e mesmo dano nos dois clientes após granada. Cobertura e curva de dano ainda precisam de ensaios controlados. |
| E · 2736cb1, 87221c9 | Recoil na câmera, ADS, IK dos braços, poses e curvas de pernas in-place de oito clipes UAL1/2 CC0 | Dois clientes. Oito tracers por cliente com erro máximo de 0,000006 stud nas extremidades em relação ao cano visual e ao impacto do servidor. ADS deitado com seis tiros. Tronco, mãos e ações especiais ainda usam poses procedurais. Sem IDs de animação inventados. |
| F · dc78e1a, 78e4452 | Bots R15, dificuldade em ConquestConfig, reação, rajadas, recarga, cobertura, navegação e substituição por humanos | Sete bots em solo, seis com dois jogadores. I2 revelou falha ao ler uma articulação incompleta. I4 ignora rigs incompletos e mortos. Ambos os clientes viram Bravo-5 morrer, sair e voltar após 8,0 s com vida completa. |
| G · 9be6d15, b3ebf5e | Banco de áudio Rojo, impactos, passos, corrida, slide, aterrissagem, explosão e colapso espaciais | Dez efeitos privados aprovados e reproduzidos nos dois clientes em I2. Houve avanço de tempo e volume de reprodução positivo. Vidro, slide, terreno e pouso também acionados em jogo. |
| H · 215f49c | Ilha preservada, correção de planos sobrepostos, alturas e objetivos, ModularBuildingKit, edifícios voxel nos cinco setores | Marreta abriu A/B/D/E. Volumes das fachadas em studs³ passaram de 336 para 328, 828 para 822, 504 para 496 e 300 para 294. C teve vidro, pilares e lajes testados. Integração visual parcial. ModernCityKit, UrbanKit_Catalog, DowntownCity_Selected e mapas ambientCG não foram incorporados à build. Revisão visual de flickering em outras GPUs pendente. |
| I · 87221c9, a247760, 78e4452 | Integração, ajuste da granada, réplica dos braços, equilíbrio no gancho e proteção no respawn | Rojo, StyLua e Selene passaram. Analisador de tipos Luau indisponível. Conquista completa em I2 e regressão direcionada em I3/I4. |

## Conquista e desempenho

- I2 terminou pelo relógio em 291 Alpha × 298 Bravo. A rodada seguinte voltou automaticamente a 900 s, 500 tickets por equipe, cinco setores neutros, seis bots e 133 colisores em vez dos 154 fragmentados. Vidro e pilar restaurados. Jogadores com 100 HP, um rifle, 30 munições no carregador e duas granadas.
- Observados captura, contestação, gasto de tickets, eliminação, respawn e bot aliado sem perda de HP no ensaio de tiro. A latência simulada de 50 ms por sentido produziu 103 ms de ping em solo na fase H.
- I2, amostras de 90 Heartbeats por processo. P95 inicial de 18,0 ms no servidor e 18,6/18,7 ms nos clientes. Perto do fim, 32,3–32,5 ms. Memória por processo de 1.795 a 1.883 MB, 3.325–3.453 instâncias no Workspace. Stats de envio/recepção entre 0,42 e 1,35 KB/s nas amostras. Sem extrapolação para 32 jogadores. Impactos estruturais medidos em cenários específicos de 3,49 a 8,96 ms.
- Output do servidor sem erro observado em I2. O Studio registrou Player:Move sem personagem, erro de ChatScript em rodada anterior e, em um cliente I4, CreatorType inválido em CoreGui/TopBar. O HUD do jogo funcionou. O erro de Observer de I2 não reapareceu na janela de observação da morte e respawn em I4. O Studio já estava fechado na conferência final, sem nova coleta de logs.

## Áudio privado

Kenney Impact Sounds, licença CC0 1.0. Originais do ZIP preservados. Arquivos conferidos contra o acervo. Upload privado via Creator Dashboard para viteykk, proprietário 2277065958 do universo 10795900143. Open Cloud confirmou a moderação. IDs persistidos em `experiments/movement-gunplay/shared/SoundBank.luau`. Sem compras, distribuição pública na Toolbox ou publicação do place 112913720665623.

| Categoria | AssetID aprovado | Arquivo em Audio/ |
|---|---|---|
| Vidro | 115374114968567 | impactGlass_light_004.ogg |
| Madeira | 105343959550694 | impactWood_medium_000.ogg |
| Tijolo | 81721962111746 | impactMining_000.ogg |
| Terra | 76250632169408 | impactSoft_heavy_000.ogg |
| Personagem | 97382843169050 | impactPunch_medium_000.ogg |
| Passo concreto | 137784792576000 | footstep_concrete_000.ogg |
| Passo madeira | 139164554526319 | footstep_wood_000.ogg |
| Passo terra | 82414590980029 | footstep_grass_000.ogg |
| Aterrissagem | 129237161835545 | impactSoft_medium_000.ogg |
| Slide | 123273422718747 | footstep_snow_000.ogg |

Dos 12 envios, BW_Glass 91125658549780 e BW_Slide 89418050245771 foram rejeitados e ficaram fora do banco. As alternativas usam outras gravações. Concreto reforçado usa o áudio de concreto com pitch reduzido. Fragmentação e colapso compartilham uma gravação com tratamento distinto. Rifle, recarga, concreto, metal e explosão reutilizam o inventário anterior.

## Evidências e próxima ação

Em `.build/`, Alpha02-I2.json contém telemetria e logs da partida, Alpha02-I3.json contém o reteste solo, ADS_C.jpg e FinalGrip.jpg mostram a integração I2. Os resultados I4 estão descritos neste relatório. Nenhum desses arquivos locais é necessário ao runtime.

A Central deve organizar um playtest privado autorizado da candidata em PC e console, conferir acesso aos sons fora do Studio, validar direção analógica, coberturas, flickering, poses em avatares variados e desempenho sob carga. O teste 16v16 permanece pendente. A publicação exige autorização própria.
