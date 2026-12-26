# Sincronizar BloxWars com o Studio

Use a worktree BloxWars que contem a versao desejada. Execute os comandos abaixo a partir da raiz dessa worktree. O servidor Rojo precisa ser iniciado nessa worktree. Uma sessão Play já aberta conserva os módulos carregados anteriormente.

## Preparar e validar

No PowerShell:

```powershell
$root = git rev-parse --show-toplevel
Set-Location -LiteralPath $root
git status --short --branch
git rev-parse HEAD
& .\tools\Start-BloxBuild.ps1 -PrepareOnly
```

O script usa Rojo e Wally do Rokit em `%USERPROFILE%\.rokit\bin`, ou do PATH. Instala as dependências em `.build/deps`, compara o lock de staging com o original e valida o sourcemap e o lugar XML. O arquivo `wally.lock` original permanece intacto. A pasta `.build` é ignorada pelo Git.

## Conectar

Pare o Play/Test no Studio. Desconecte qualquer sessão Rojo anterior no plugin. Inicie o servidor:

```powershell
$root = git rev-parse --show-toplevel
Set-Location -LiteralPath $root
& .\tools\Start-BloxBuild.ps1 -Port 34873
```

No plugin Rojo, conecte a `127.0.0.1`, porta `34873`. Revise a sincronização antes de aplicar alterações ao lugar aberto. Não conecte a um servidor antigo na porta 34872. Se a porta estiver ocupada, identifique o processo com `Get-NetTCPConnection -LocalPort 34873 -State Listen | Select-Object OwningProcess` e `Get-CimInstance Win32_Process -Filter "ProcessId = <PID>" | Select-Object CommandLine`. O script não encerra servidores de terceiros.

Inicie Play novamente. O Output deve mostrar `[Build][Server]` e `[Build][Client]` com o mesmo SHA, branch e dirty. O HUD no Studio mostra a mesma identidade no canto inferior direito. Compare com o terminal e com `git rev-parse HEAD`. `dirty=true` indica alterações locais incluídas, inclusive arquivos ainda não rastreados. O servidor atualiza a identidade quando HEAD, branch ou dirty mudam. Reinicie Play após mudanças para evitar módulos já carregados em cache.

Para verificar a API no contexto **servidor** da Command Bar durante Play:

```lua
local service = require(game.ServerScriptService.Server.Services.DestructionService)
print(typeof(service.SetDebugLogging))
```

O resultado esperado é `function`. Se a identidade divergir ou a função estiver ausente, pare Play, confira o PID/porta e reconecte ao servidor correto. Não publique a experiência para testar. Use Ctrl+C no terminal para parar apenas o Rojo iniciado pelo script.
