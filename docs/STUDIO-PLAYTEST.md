# Playtest no Studio

No Command Bar em modo de edição, ative o atributo de Workspace:

```lua
workspace:SetAttribute("BloxPlaytestMode", true)
```

Para desativar:

```lua
workspace:SetAttribute("BloxPlaytestMode", false)
```

Durante Play, execute no contexto servidor da Command Bar. Alterações feitas durante Play são temporárias. Fora do Studio o servidor ignora o atributo.

O Zip-Hook usa recarga de 0,25 s. RPG7, FragM67, GrenadeLauncher e BidirectionalZipline usam 0,5 s e recuperam as cargas ao usar. A autorização, a mira, os slots e as demais validações continuam no servidor. Ao desativar, a recarga normal é recalculada desde o último uso. O HUD recebe os horários de liberação do servidor.

Para observar o Ram no servidor:

```lua
workspace:SetAttribute("VehicleRamDiagnostics", true)
-- Desativar
workspace:SetAttribute("VehicleRamDiagnostics", false)
```

Veículos parados sem contato não geram mensagens de Ram.

## Contratos de dano estrutural

RPG7 chama ApplyExplosion uma vez na posição da detonação, com raio 12, dano 130 e origem RPG. A granada comum ainda usa o caminho legado que percorre proxies e chama ApplyAuthoritativeDamage no centro de cada peça. Esse caminho pode repetir dano no mesmo membro e deslocar a escavação. A correção requer revisão do contrato de explosão fora deste escopo. DestructionService e o solver permanecem intactos.
