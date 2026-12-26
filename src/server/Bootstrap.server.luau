--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = Shared:WaitForChild("Net")
local Remotes = require(Net:WaitForChild("Remotes"))

type TroveLike = {
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type ServiceModule = {
	Init: (() -> ())?,
	Start: (() -> ())?,
	Shutdown: (() -> ())?,
}

local SERVICE_LOAD_ORDER: { string } = {
	"ProfileDataService",
	"MatchModeService",
	"SquadSpotService",
	"LoadoutPlusService",
	"CombatService",
	"DestructionService",
	"TerrainDigService",
	"FortificationService",
	"GadgetService",
	"ElectronicWarfareService",
	"VehicleService",
	"ScorestreakService",
	"ProgressionService",
}

local function collectOrderedModules(folder: Instance, preferredOrder: { string }): { ModuleScript }
	local ordered: { ModuleScript } = {}
	local seen: { [string]: boolean } = {}

	for _, name in ipairs(preferredOrder) do
		local child = folder:FindFirstChild(name)
		if child ~= nil and child:IsA("ModuleScript") then
			table.insert(ordered, child)
			seen[name] = true
		end
	end

	local extras: { ModuleScript } = {}
	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("ModuleScript") and not seen[child.Name] then
			table.insert(extras, child)
		end
	end
	table.sort(extras, function(a: ModuleScript, b: ModuleScript): boolean
		return a.Name < b.Name
	end)
	for _, extra in ipairs(extras) do
		table.insert(ordered, extra)
	end

	return ordered
end

local function createBootstrapTrove(): TroveLike
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return (newFn :: () -> TroveLike)()
				end
			end
		end
	end

	local cleanups: { () -> () } = {}
	local fallback = {} :: TroveLike

	function fallback:Add<T>(object: T, _cleanupMethod: string?): T
		if type(object) == "function" then
			table.insert(cleanups, object :: () -> ())
		end
		return object
	end

	function fallback:Destroy()
		for index = #cleanups, 1, -1 do
			cleanups[index]()
		end
		table.clear(cleanups)
	end

	return fallback
end

local function errorHandler(err: unknown): string
	return debug.traceback(tostring(err), 2)
end

local function bootstrapServer()
	Remotes.InitServer()

	local serverRoot = script.Parent
	local servicesFolder = serverRoot:FindFirstChild("Services")
	if servicesFolder == nil then
		warn("[ServerBootstrap] Pasta 'Services' não encontrada em ServerScriptService/Server.")
		return
	end

	local bootstrapTrove = createBootstrapTrove()
	local loadedServices: { { Name: string, Module: ServiceModule } } = {}

	-- Fase 1: Require + Init na ordem determinística (+ descoberta segura de módulos extras)
	for _, moduleScript in ipairs(collectOrderedModules(servicesFolder, SERVICE_LOAD_ORDER)) do
		local serviceName = moduleScript.Name
		local okRequire, requireResult = xpcall(function()
			return require(moduleScript)
		end, errorHandler)

		if not okRequire then
			warn(string.format("[ServerBootstrap] Falha ao carregar '%s':\n%s", serviceName, requireResult))
		elseif type(requireResult) == "table" then
			local service = requireResult :: ServiceModule
			local initOk = true

			if type(service.Init) == "function" then
				local initFn = service.Init
				local okInit, initErr = xpcall(function()
					initFn()
				end, errorHandler)
				if not okInit then
					initOk = false
					warn(string.format("[ServerBootstrap] Falha em %s.Init():\n%s", serviceName, initErr))
				end
			end

			if initOk then
				table.insert(loadedServices, { Name = serviceName, Module = service })
				if type(service.Shutdown) == "function" then
					local shutdownFn = service.Shutdown
					bootstrapTrove:Add(function()
						local okShutdown, shutdownErr = xpcall(function()
							shutdownFn()
						end, errorHandler)
						if not okShutdown then
							warn(
								string.format("[ServerBootstrap] Falha em %s.Shutdown():\n%s", serviceName, shutdownErr)
							)
						end
					end)
				end
			end
		end
	end

	-- Fase 2: Start na mesma ordem determinística
	for _, entry in ipairs(loadedServices) do
		local startFn = entry.Module.Start
		if type(startFn) == "function" then
			local okStart, startErr = xpcall(function()
				startFn()
			end, errorHandler)
			if not okStart then
				warn(string.format("[ServerBootstrap] Falha em %s.Start():\n%s", entry.Name, startErr))
			end
		end
	end

	game:BindToClose(function()
		bootstrapTrove:Destroy()
	end)

	print(string.format("[ServerBootstrap] Inicialização concluída (%d serviço(s) ativo(s)).", #loadedServices))
end

bootstrapServer()
