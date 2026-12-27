# R1.0-C · Movement and Gunplay Spike

Abra `.build/BloxWars-movement-gunplay-spike.rbxlx` em **Play**. Use **WASD**, **Shift** para sprint, **C/Ctrl** para agachar ou deslizar durante sprint e **Espaço** para saltar. **M1** dispara, **M2** mira, **R** recarrega. No gamepad, use os analógicos, **L3**, **B**, **A**, **RT**, **LT** e **X**. O alvo da direita fica atrás da cobertura.

**Implementação.** Um único controlador chama `Humanoid:Move`; o PlayerModule fornece a câmera em primeira pessoa. Input Action System mapeia as ações. O legado forneceu `InputFrame`, valores selecionados de `Tuning` e da configuração M4A1, além das proporções e posições do blockout procedural. `Types`, `StateReducer`, `MotorStep` e os três controllers foram inspecionados. Suas dependências de parkour, serviços e arsenal ficaram fora do spike. O recoil usa suavização exponencial sem dependência Spring.

**Rede.** Classic Network Ownership para o personagem neste ensaio. O servidor guarda munição e reserva, decide cadência e recarga, usa a cabeça como origem do raycast e calcula dano e obstrução. A direção vem do cliente e recebe validação básica. O ramo de impacto do servidor é o ponto para ligar o voxel na arena. Remotes nativos bastaram. ControllerManager ofereceria controladores separados de chão e ar, mas exigiria trocar o único motor. Server Authority exigiria um ensaio próprio da simulação e previsão com streaming. [ControllerManager](https://create.roblox.com/docs/reference/engine/classes/ControllerManager), [Server Authority](https://create.roblox.com/docs/projects/server-authority), [Input Action System](https://create.roblox.com/docs/input/input-action-system)

**Candidato externo.** Precision Framework MIT, Copyright 2026 Lukas Mikalainis, no commit `332fc64b8bdb6d52bff2ea1a316cf03fa1e2546d`. A estrutura Luau/Rojo é compatível com o pipeline. A compatibilidade com o controlador e o rifle do spike exigiria adaptação da pilha de movimento e combate, cujo arsenal de referência é pistola, sniper e faca. Nenhum código externo foi importado. [Código e licença](https://github.com/lukas-mikalainis/roblox-precision-framework/tree/332fc64b8bdb6d52bff2ea1a316cf03fa1e2546d)


## Resultado no Studio

- Teclado e mouse: sprint → slide → agachado → salto, com deslocamento lateral no ar. O slide começou a 35,1 studs/s de WalkSpeed comandada. ADS chegou a 58° de FOV. Disparo automático, retorno do recoil e recarga observados; 9 disparos consumiram 9 da reserva após recarregar.
- Dois clientes locais: ambos receberam dois disparos aceitos e o mesmo placar de dano. Alvo exposto 100 → 75, alvo coberto 100 → 100. O servidor rejeitou direção nula e disparos simultâneos acima da cadência. Recarga restaurou 30 no carregador e deixou 148 na reserva. O servidor observou o personagem sob ownership do jogador.
- Rojo 7.8.1, StyLua 2.7.0 e Selene 0.33.0 passaram. Evidência em `.build/MovementGunplay-runtime.json`.
- Pendentes: gamepad físico (nenhum conectado), jogabilidade sob latência, colisão de postura para brechas baixas, integração do impacto voxel e comparação jogável com Server Authority/ControllerManager.

**GO para integração experimental na R1.1.**
