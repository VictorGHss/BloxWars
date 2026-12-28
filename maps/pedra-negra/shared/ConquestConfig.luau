--!strict

-- Parâmetros experimentais centralizados do modo Conquista MVP (MODE-01)
local ConquestConfig = {
	StartingTickets = 500,
	MatchDuration = 15 * 60, -- 15 minutos
	RespawnDelay = 8, -- 8 segundos
	CaptureTime = 10, -- 10 segundos para capturar ponto neutro sozinho
	CaptureRadius = 28, -- raio de captura ao redor do marcador Objective_A..E
	TicketBleedInterval = 3.0, -- intervalo de bleed territorial
	TicketLossPerKill = 1,
	IntermissionSeconds = 8, -- pausa automática antes de reiniciar partida
	FriendlyFire = false,
	BotsPerTeamTarget = 4, -- meta de combatentes (jogadores reais + bots) por equipe
	BotThinkInterval = 0.35, -- atualização escalonada de IA
	BotRepathInterval = 3.5, -- recálculo de rota limitado
	BotDetectionRange = 140,
	BotReaction = 0.72,
	BotBurstSize = 3,
	BotPause = 1.15,
	BotFireInterval = 0.32,
	BotDamage = 13,
	BotSpread = 0.125,
	SectorOrder = table.freeze({ "A", "B", "C", "D", "E" }),
}

return table.freeze(ConquestConfig)
