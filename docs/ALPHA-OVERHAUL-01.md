# Alpha Overhaul 01 · reboot/r1-foundation — builds em .build, alvo map-01.project.json

## A · d5660b9

Overhaul-A.rbxlx · networking, characters, animation-vfx, studio-mcp. Rojo/StyLua/Selene e Play solo. Rifle e marreta na RightHand, 6 tiros, recarga 30/144. Observador e entrada tardia em I. Segue B.

## B · 0a34b31

Overhaul-B.rbxlx · bloxwars-movement, physics, input. Rojo/StyLua/Selene passaram. Testar sprint, slide, dive e gamepad junto com C.

## C · 00aea5f

Overhaul-C.rbxlx · physics, bloxwars-movement. Rojo/StyLua/Selene e Play solo. Sprint 46 → slide 56,5 → sprint 46,1, dive → prone, gancho baixo Y 3,59 → 4,28 → 3,59. L3/B via bindings de teste F/Z, sem gamepad físico. Testar paredes e alturas. Segue D.

## D · ab275fa

Overhaul-D1.rbxlx · bloxwars-destruction, physics. Rojo/StyLua/Selene. G em Play D, 84,5 studs/s, detonação e limpeza. Verificar colapso com dano na Ilha em H. Segue E.

## E · 2736cb1

Overhaul-E.rbxlx · camera, animation-vfx, game-feel. Rojo/StyLua/Selene. UAL1/2 CC0, curvas in-place de quadris e joelhos, tronco e braços procedurais. Conferir ADS e poses em I. D em Play, marreta abriu parede e pilar NW, último impacto 8,96 ms, T restaurou munição e equipamento. Segue F.

## F · dc78e1a

Overhaul-F.rbxlx · npc-ai, characters. Rojo/StyLua/Selene e Play solo. Sete bots com mãos R15 e AK, 3 Alpha + 4 Bravo, deslocamento observado. Pendente combate prolongado. Segue G.

## G · 9be6d15 + b3ebf5e

Overhaul-G.rbxlx · audio, game-feel. Rojo/StyLua/Selene. Kenney Impact Sounds CC0 1.0, 130 OGG. Upload privado via Creator Dashboard, conta 2277065958. Em I, 10/10 aprovados e reproduzidos nos dois clientes (tempo e volume). IDs e fontes em `experiments/movement-gunplay/shared/SoundBank.luau`. Roblox rejeitou BW_Glass 91125658549780 e BW_Slide 89418050245771. Substituídos por BW_GlassLight e BW_SlideSnow, sem reenvio dos rejeitados. Segue H.

## H · 215f49c

Overhaul-H.rbxlx · building, bloxwars-destruction. Rojo/StyLua/Selene e Play solo. Colisores A–E 21/44/24/23/21, reset T restaurou 133. Latência simulada 50+50 ms, ping 103 ms. Granada rolou além do alvo. Segue I com ajuste e reteste.

## I · 87221c9

Overhaul-I2.rbxlx · studio-mcp, debugging, networking, animation-vfx, audio, bloxwars-movement, bloxwars-destruction. Rojo/StyLua/Selene. Server & Clients, 2 jogadores + 6 bots. Preparação de posições no servidor, ações por input. Entrada tardia confirmou marreta, pilar NW perdido e 132 colisores nos dois clientes. Ambos registraram sprint, slide, dive, prone, gancho e recarga. Bindings temporários simularam L3/B/LB/RB. ADS deitado com 6 disparos. Em 8 tracers por cliente, erro máximo nas extremidades < 0,000006 stud. Eliminação 100 → 0, ticket debitado e respawn com 1 rifle. Bot aliado manteve HP.

Granada, vidro e marreta em C. Gancho sobreviveu à remalhagem e soltou com AnchorDestroyed ao perder a face. Marreta abriu A/B/D/E. Na integração anterior, queda parcial da laje oeste preservou a leste. Vídeos e testes externos não realizados. Queda intermitente contra a fachada A em alta velocidade motivou I3.

## I3 · a247760 e I4 · 78e4452

BloxWars-CLOSED-ALPHA-02.rbxlx · physics, characters, debugging, studio-mcp. I2 concluiu 15 min e reset automático, 154 → 133 colisores, 500/500 tickets. I3 estabilizou o gancho, 11 repetições solo em A. I4 protegeu o observador contra articulações ausentes. Dois clientes registraram respawn do bot em 8 s e três manobras do gancho sem queda. Rojo, StyLua e Selene passaram. Há avisos do CoreGui no Studio. Segue playtest privado autorizado, console, arte complementar e carga 16v16. Ver [relatório, IDs e evidências](ALPHA-OVERHAUL-01-RELATORIO.md).
