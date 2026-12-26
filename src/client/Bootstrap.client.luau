--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = Shared:WaitForChild("Net")
local Remotes = require(Net:WaitForChild("Remotes"))

type TroveLike = {
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type ControllerModule = {
	Init: (() -> ())?,
	Start: (() -> ())?,
	Destroy: (() -> ())?,
}

local CONTROLLER_LOAD_ORDER: { string } = {
	"MovementController",
	"CameraRecoilController",
	"WeaponClientController",
	"PlusMenuController",
	"GadgetClientController",
	"VehicleClientController",
	"DestructionVFXController",
	"HUDController",
}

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

local function bootstrapClient()
	Remotes.GetFolder()

	local clientRoot = script.Parent
	local controllersFolder = clientRoot:FindFirstChild("Controllers")
	if controllersFolder == nil then
		print("[ClientBootstrap] Rede pronta. Nenhum controller registrado ainda (Sprint 0).")
		return
	end

	local bootstrapTrove = createBootstrapTrove()
	local loadedControllers: { { Name: string, Module: ControllerModule } } = {}

	-- Fase 1: Require + Init na ordem determinística
	for _, controllerName in ipairs(CONTROLLER_LOAD_ORDER) do
		local moduleScript = controllersFolder:FindFirstChild(controllerName)
		if moduleScript ~= nil and moduleScript:IsA("ModuleScript") then
			local okRequire, requireResult = xpcall(function()
				return require(moduleScript)
			end, errorHandler)

			if not okRequire then
				warn(string.format("[ClientBootstrap] Falha ao carregar '%s':\n%s", controllerName, requireResult))
			elseif type(requireResult) == "table" then
				local controller = requireResult :: ControllerModule
				local initOk = true

				if type(controller.Init) == "function" then
					local initFn = controller.Init
					local okInit, initErr = xpcall(function()
						initFn()
					end, errorHandler)
					if not okInit then
						initOk = false
						warn(string.format("[ClientBootstrap] Falha em %s.Init():\n%s", controllerName, initErr))
					end
				end

				if initOk then
					table.insert(loadedControllers, { Name = controllerName, Module = controller })
					if type(controller.Destroy) == "function" then
						local destroyFn = controller.Destroy
						bootstrapTrove:Add(function()
							destroyFn()
						end)
					end
				end
			end
		end
	end

	-- Fase 2: Start na mesma ordem determinística
	for _, entry in ipairs(loadedControllers) do
		local startFn = entry.Module.Start
		if type(startFn) == "function" then
			local okStart, startErr = xpcall(function()
				startFn()
			end, errorHandler)
			if not okStart then
				warn(string.format("[ClientBootstrap] Falha em %s.Start():\n%s", entry.Name, startErr))
			end
		end
	end

	print(string.format("[ClientBootstrap] Inicialização concluída (%d controller(s) ativo(s)).", #loadedControllers))
end

bootstrapClient()
