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
	SectorOrder = table.freeze({ "A", "B", "C", "D", "E" }),
}

return table.freeze(ConquestConfig)
