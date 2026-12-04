-- Zaibeocuto x Traianimeirl HUB | Unified Build v5.53 (Raw Sea Timer Text + Hydra + Auto SeaMonster & Island/Bar Radar)
local function _vn(s)
	return (string.gsub(s, "~(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end))
end
local WEAPON_NONE_TEXT = _vn("None (Tay kh~C3~B4ng)")
local RAID_STATUS_FMT = _vn("[RAID:%s] %s%s | V:%d\nM~E1~BB~A5c ti~C3~AAu: %s | Qu~C3~A1i: %d (#%d) | W:%d L:%d\n[%s] %s | %s (M1:%d Sk:%d)\nHaki: Buso %s | Ken: %s")
local BOSS_STATUS_FMT = _vn("[BOSS] %s%s | Gi~E1~BA~BFt: %d\nM~E1~BB~A5c ti~C3~AAu: %s (%.1f) | S~E1~BB~91ng: %d\nTimer: Sea %s | Evt %s%s\n[%s] %s | %s (M1:%d Sk:%d)\nHaki: Buso %s | Ken: %s")
local BOSS_WAIT_TEXT = _vn("Ch~E1~BB~9D Boss xu~E1~BA~A5t hi~E1~BB~87n...")

local env = (type(getgenv) == "function" and getgenv()) or _G
if type(env.StopNavController) == "function" then
	pcall(env.StopNavController)
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")
local Lighting = game:GetService("Lighting")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")

local VirtualInputManager = nil
pcall(function()
	VirtualInputManager = game:GetService("VirtualInputManager")
end)

local VirtualUser = nil
pcall(function()
	VirtualUser = game:GetService("VirtualUser")
end)

local function cleanupOldGui()
	local containers = { CoreGui }
	if type(gethui) == "function" then
		local ok, h = pcall(gethui)
		if ok and typeof(h) == "Instance" then
			table.insert(containers, h)
		end
	end
	local lp = Players.LocalPlayer
	if lp and lp:FindFirstChild("PlayerGui") then
		table.insert(containers, lp.PlayerGui)
	end
	for _, parent in ipairs(containers) do
		pcall(function()
			for _, child in ipairs(parent:GetChildren()) do
				if child.Name == "NavControllerGui" then
					child:Destroy()
				end
			end
		end)
	end
end
cleanupOldGui()

-- ============================================================================
-- MODULE 1: RemoteResolver
-- ============================================================================
local RemoteResolver = {
	Cache = {},
}

function RemoteResolver.Get(dotPath)
	local cached = RemoteResolver.Cache[dotPath]
	if cached and cached.Parent then
		return cached
	end
	local current = ReplicatedStorage
	for segment in string.gmatch(dotPath, "[^%.]+") do
		current = current and current:FindFirstChild(segment)
		if not current then
			return nil
		end
	end
	RemoteResolver.Cache[dotPath] = current
	return current
end

-- ============================================================================
-- MODULE 2: ActionDispatcher (Leak-Free InFlight + Mouse/Cam AimLock + Hybrid)
-- ============================================================================
local ActionDispatcher = {
	Config = {
		NormalCooldown = 0.14,
		FastCooldown = 0.09,
		SkillCooldown = 0.65,
		AbilityKeys = { "Z", "X", "C", "V" },
		M1PerSkill = 5,
		WeaponMode = "Auto", -- "Auto" | "Melee" | "Sword" | "Fruit"
		MaxM1InFlight = 12,
		InvokeTimeout = 1.2,
		SkillKeyHybrid = true,
		SkillKeyHoldDuration = 0.10,
		SwordTips = { "sword", "weapon", "katana", "blade", "scythe", "trident", "spear", "axe", "hammer", "dagger", "cutlass", "staff", "gun", "rifle", "bow" },
		FruitTips = { "fruit", "devil", "blox", "ability", "power", "df" },
		MeleeTips = { "melee", "combat", "fighting", "style", "martial", "fist", "karate", "leg" },
	},
	State = {
		SkillBusy = false,
		PauseM1Until = 0,
		LockTargetUntil = 0,
		AimTargetPart = nil,
		AimLockUntil = 0,
		MouseHooked = false,
		LastFired = 0,
		LastSkillFired = 0,
		M1Count = 0,
		AbilityIndex = 1,
		M1InFlight = 0,
		SkillInFlight = 0,
		TotalCalls = 0,
		TotalErrors = 0,
		LastAction = "READY",
		DetectedWeapon = "None",
		DetectedPrefix = "FS",
		ActiveTool = nil,
		LastEquippedKind = nil,
		PendingSwapEquip = nil,
		LastSwapAt = 0,
		ToolCache = setmetatable({}, { __mode = "k" }),
		WeaponFormatCache = {},
		SkillSlotCache = {},
		LastSkillSlotScan = -10,
		WatcherConns = {},
		Destroyed = false,
	},
}

env.ActionDispatcherAimState = env.ActionDispatcherAimState or {
	AimTargetPart = nil,
	AimLockUntil = 0,
	Destroyed = false,
}

function ActionDispatcher.SyncSharedAimState()
	local shared = env.ActionDispatcherAimState
	if shared then
		shared.AimTargetPart = ActionDispatcher.State.AimTargetPart
		shared.AimLockUntil = ActionDispatcher.State.AimLockUntil
		shared.Destroyed = ActionDispatcher.State.Destroyed
	end
end

function ActionDispatcher.ClearAimLock()
	ActionDispatcher.State.AimTargetPart = nil
	ActionDispatcher.State.AimLockUntil = 0
	ActionDispatcher.SyncSharedAimState()
end

function ActionDispatcher.InitMouseAimHook(player)
	if env.NavControllerMouseHookInstalled then
		ActionDispatcher.State.MouseHooked = true
		return true
	end
	if type(hookmetamethod) ~= "function" or type(checkcaller) ~= "function" then
		return false
	end
	local mouse = player and player:GetMouse()
	if not mouse then
		return false
	end

	local ok = pcall(function()
		local oldIndex
		oldIndex = hookmetamethod(game, "__index", function(self, key)
			if self == mouse and not checkcaller() then
				local shared = env.ActionDispatcherAimState
				if shared and not shared.Destroyed and os.clock() < (shared.AimLockUntil or 0) then
					local part = shared.AimTargetPart
					if part and part.Parent then
						if key == "Hit" then
							return CFrame.new(part.Position)
						elseif key == "Target" then
							return part
						elseif key == "UnitRay" then
							local cam = workspace.CurrentCamera
							local camPos = cam and cam.CFrame.Position or (part.Position + Vector3.new(0, 10, 0))
							local dir = part.Position - camPos
							if dir.Magnitude > 0.001 then
								return Ray.new(camPos, dir.Unit)
							end
						end
					end
				end
			end
			return oldIndex(self, key)
		end)
	end)

	if ok then
		env.NavControllerMouseHookInstalled = true
		ActionDispatcher.State.MouseHooked = true
		return true
	end
	return false
end

local KIND_TO_PREFIX = {
	Melee = "FS",
	Sword = "SW",
	Fruit = "DF",
}

local FALLBACK_KEYS_BY_KIND = {
	Sword = { "Z", "X" },
	Melee = { "Z", "X", "C", "V" },
	Fruit = { "Z", "X", "C", "V" },
}

local KEYCODE_MAP = {
	Z = Enum.KeyCode.Z,
	X = Enum.KeyCode.X,
	C = Enum.KeyCode.C,
	V = Enum.KeyCode.V,
}

local function trimStr(s)
	return string.gsub(tostring(s or ""), "^%s*(.-)%s*$", "%1")
end

local function normalizeKey(s)
	return string.lower(string.gsub(tostring(s or ""), "[%s_%-%p]+", ""))
end

local function matchesAny(text, patterns)
	for _, pattern in ipairs(patterns) do
		if string.find(text, pattern, 1, true) then
			return true
		end
	end
	return false
end

local function kindFromTagString(raw)
	local low = string.lower(tostring(raw or ""))
	if low == "" then
		return nil
	end
	if string.find(low, "^df_") or low == "df" or matchesAny(low, ActionDispatcher.Config.FruitTips) then
		return "Fruit"
	end
	if string.find(low, "^sw_") or low == "sw" or matchesAny(low, ActionDispatcher.Config.SwordTips) then
		return "Sword"
	end
	if string.find(low, "^fs_") or low == "fs" or matchesAny(low, ActionDispatcher.Config.MeleeTips) then
		return "Melee"
	end
	return nil
end

function ActionDispatcher.ReadPlayerWeaponStats(player)
	local info = {
		Sword = nil,
		Fruit = nil,
		Melee = nil,
	}
	if not player then
		return info
	end

	local function inspectValue(name, val)
		if type(val) ~= "string" then
			return
		end
		local cleaned = trimStr(val)
		if cleaned == "" or string.lower(cleaned) == "none" then
			return
		end
		local lowName = string.lower(name)
		if string.find(lowName, "sword", 1, true) or string.find(lowName, "weapon", 1, true) then
			info.Sword = cleaned
		elseif string.find(lowName, "fruit", 1, true) or lowName == "df" or string.find(lowName, "dfname", 1, true) or string.find(lowName, "devilfruit", 1, true) then
			info.Fruit = cleaned
		elseif string.find(lowName, "fight", 1, true) or string.find(lowName, "melee", 1, true) or string.find(lowName, "style", 1, true) or lowName == "fs" or string.find(lowName, "fsname", 1, true) then
			info.Melee = cleaned
		end
	end

	for attrName, val in pairs(player:GetAttributes()) do
		inspectValue(attrName, val)
	end

	local folders = {}
	for _, fname in ipairs({ "PlayerStats", "Data", "Stats" }) do
		local f = player:FindFirstChild(fname)
		if f then
			table.insert(folders, f)
		end
	end
	for _, folder in ipairs(folders) do
		if folder then
			for _, desc in ipairs(folder:GetDescendants()) do
				if desc:IsA("StringValue") then
					inspectValue(desc.Name, desc.Value)
				end
			end
		end
	end

	return info
end

function ActionDispatcher.InspectToolMetadata(tool)
	for attrName, val in pairs(tool:GetAttributes()) do
		if type(val) == "string" then
			local upperVal = string.upper(val)
			local explicitPrefix = string.match(upperVal, "^(FS|SW|DF)_")
			if explicitPrefix then
				local kind = (explicitPrefix == "DF" and "Fruit") or (explicitPrefix == "SW" and "Sword") or "Melee"
				return kind, explicitPrefix
			end
			local lowAttr = string.lower(attrName)
			if string.find(lowAttr, "type", 1, true) or string.find(lowAttr, "kind", 1, true) or string.find(lowAttr, "class", 1, true) or string.find(lowAttr, "cat", 1, true) then
				local k = kindFromTagString(val)
				if k then
					return k, KIND_TO_PREFIX[k]
				end
			end
		end
	end

	for _, desc in ipairs(tool:GetDescendants()) do
		local upperName = string.upper(desc.Name)
		local namePrefix = string.match(upperName, "^(FS|SW|DF)_")
		if namePrefix then
			local kind = (namePrefix == "DF" and "Fruit") or (namePrefix == "SW" and "Sword") or "Melee"
			return kind, namePrefix
		end
		if desc:IsA("StringValue") then
			local valStr = tostring(desc.Value or "")
			local valPrefix = string.match(string.upper(valStr), "^(FS|SW|DF)_")
			if valPrefix then
				local kind = (valPrefix == "DF" and "Fruit") or (valPrefix == "SW" and "Sword") or "Melee"
				return kind, valPrefix
			end
			local lowName = string.lower(desc.Name)
			if string.find(lowName, "type", 1, true) or string.find(lowName, "kind", 1, true) or string.find(lowName, "cat", 1, true) or string.find(lowName, "class", 1, true) then
				local k = kindFromTagString(valStr)
				if k then
					return k, KIND_TO_PREFIX[k]
				end
			end
		end
	end

	return nil, nil
end

function ActionDispatcher.ClassifyTool(tool, player)
	if not tool or not tool:IsA("Tool") then
		return "Melee", "FS"
	end

	local cached = ActionDispatcher.State.ToolCache[tool]
	if cached then
		return cached.Kind, cached.Prefix
	end

	local kind, prefix = nil, nil

	if player then
		local stats = ActionDispatcher.ReadPlayerWeaponStats(player)
		local toolKey = normalizeKey(tool.Name)
		if stats.Sword and normalizeKey(stats.Sword) == toolKey then
			kind, prefix = "Sword", "SW"
		elseif stats.Fruit and normalizeKey(stats.Fruit) == toolKey then
			kind, prefix = "Fruit", "DF"
		elseif stats.Melee and normalizeKey(stats.Melee) == toolKey then
			kind, prefix = "Melee", "FS"
		end
	end

	if not kind then
		kind, prefix = ActionDispatcher.InspectToolMetadata(tool)
	end

	if not kind then
		local tip = string.lower(tool.ToolTip or "")
		local name = string.lower(tool.Name or "")
		local fromTip = kindFromTagString(tip)
		if fromTip then
			kind = fromTip
		elseif matchesAny(name, { "fruit", "love", "flame", "ice", "light", "magma", "dough", "dragon", "phoenix", "quake", "dark", "rumble", "buddha", "venom", "shadow", "control", "spirit", "leopard", "kitsune", "gate", "snow", "gravity", "op", "toy", "magnet", "gas", "sand", "smoke", "bomb", "spike", "spin", "paw", "string", "gold", "soul", "giraffe", "wolf", "allosaurus", "spinosaurus", "brachiosaurus", "mammoth" }) then
			kind = "Fruit"
		elseif matchesAny(name, { "sword", "katana", "cutlass", "pipe", "bisento", "trident", "pole", "saber", "yami", "muramasa", "shark", "blade", "scythe", "anchor", "spear", "dagger", "axe", "hammer", "staff", "wand", "kioru", "authentic", "acroscythe", "longaevus", "phoenixblade", "nightblade", "hellsword", "soulcane", "jitte", "yoru", "shisui", "wando", "saddi", "rengoku", "tushita", "yama", "cdk", "ttk", "enma" }) then
			kind = "Sword"
		elseif matchesAny(name, { "combat", "leg", "karate", "electro", "claw", "cyborg", "step", "boxing", "kung", "fist", "brawler", "talon", "dragonclaw", "waterstyle", "darkleg" }) then
			kind = "Melee"
		else
			local handle = tool:FindFirstChild("Handle")
			if handle and handle:IsA("BasePart") and handle.Transparency < 1 then
				kind = "Sword"
			else
				kind = "Melee"
			end
		end
		prefix = KIND_TO_PREFIX[kind] or "FS"
	end

	ActionDispatcher.State.ToolCache[tool] = {
		Kind = kind,
		Prefix = prefix,
	}
	return kind, prefix
end

function ActionDispatcher.InvalidateCache()
	table.clear(ActionDispatcher.State.ToolCache)
end

function ActionDispatcher.GetAllTools(player, character)
	local list = {}
	local seen = {}
	local equipped = character and character:FindFirstChildOfClass("Tool")
	if equipped then
		seen[equipped] = true
		table.insert(list, equipped)
	end
	local backpack = player and player:FindFirstChild("Backpack")
	if backpack then
		for _, item in ipairs(backpack:GetChildren()) do
			if item:IsA("Tool") and not seen[item] then
				seen[item] = true
				table.insert(list, item)
			end
		end
	end
	return list
end

function ActionDispatcher.FindToolByKind(player, character, desiredKind)
	for _, tool in ipairs(ActionDispatcher.GetAllTools(player, character)) do
		local kind = ActionDispatcher.ClassifyTool(tool, player)
		if kind == desiredKind then
			return tool
		end
	end
	return nil
end

function ActionDispatcher.SyncActiveWeaponInfo(player, character)
	local state = ActionDispatcher.State
	local tool = character and character:FindFirstChildOfClass("Tool")
	if tool then
		local kind, prefix = ActionDispatcher.ClassifyTool(tool, player)
		state.ActiveTool = tool
		state.LastEquippedKind = kind
		state.DetectedWeapon = tool.Name
		state.DetectedPrefix = prefix
		return tool, kind, prefix
	end
	state.ActiveTool = nil
	state.DetectedWeapon = WEAPON_NONE_TEXT
	state.DetectedPrefix = "FS"
	return nil, "Melee", "FS"
end

function ActionDispatcher.EnsureEquipped(player, character)
	if not player or not character then
		return nil
	end
	local hum = character:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return nil
	end

	local state = ActionDispatcher.State
	local mode = ActionDispatcher.Config.WeaponMode
	local equipped = character:FindFirstChildOfClass("Tool")

	if mode == "Auto" then
		if equipped then
			ActionDispatcher.SyncActiveWeaponInfo(player, character)
			state.PendingSwapEquip = nil
			return equipped
		end

		local swapTool = state.PendingSwapEquip
		if swapTool and swapTool.Parent == player:FindFirstChild("Backpack") then
			pcall(hum.EquipTool, hum, swapTool)
			state.PendingSwapEquip = nil
			return character:FindFirstChildOfClass("Tool") or swapTool
		end

		if state.LastEquippedKind and (os.clock() - state.LastSwapAt) <= 4 then
			local replacement = ActionDispatcher.FindToolByKind(player, character, state.LastEquippedKind)
			if replacement then
				pcall(hum.EquipTool, hum, replacement)
				return character:FindFirstChildOfClass("Tool") or replacement
			end
		end

		ActionDispatcher.SyncActiveWeaponInfo(player, character)
		return nil
	end

	if equipped then
		local curKind = ActionDispatcher.ClassifyTool(equipped, player)
		if curKind == mode then
			ActionDispatcher.SyncActiveWeaponInfo(player, character)
			return equipped
		end
	end

	local targetTool = ActionDispatcher.FindToolByKind(player, character, mode)
	if targetTool and targetTool.Parent ~= character then
		pcall(hum.EquipTool, hum, targetTool)
		ActionDispatcher.SyncActiveWeaponInfo(player, character)
		return targetTool
	end

	ActionDispatcher.SyncActiveWeaponInfo(player, character)
	return equipped
end

function ActionDispatcher.BindInventoryWatcher(player)
	ActionDispatcher.ClearWatchers()
	if not player then
		return
	end

	local state = ActionDispatcher.State
	local function track(conn)
		table.insert(state.WatcherConns, conn)
	end

	local function onToolChangedInBackpack(child, added)
		if not child or not child:IsA("Tool") then
			return
		end
		ActionDispatcher.InvalidateCache()
		if added then
			local kind = ActionDispatcher.ClassifyTool(child, player)
			state.LastSwapAt = os.clock()
			local char = player.Character
			local curEquipped = char and char:FindFirstChildOfClass("Tool")
			if not curEquipped and (state.LastEquippedKind == kind or ActionDispatcher.Config.WeaponMode == kind) then
				state.PendingSwapEquip = child
			elseif ActionDispatcher.Config.WeaponMode == "Auto" and not curEquipped and (os.clock() - state.LastSwapAt) < 1.5 then
				state.PendingSwapEquip = child
			end
		end
		ActionDispatcher.SyncActiveWeaponInfo(player, player.Character)
	end

	local function bindBackpack(bp)
		if not bp then
			return
		end
		track(bp.ChildAdded:Connect(function(c) onToolChangedInBackpack(c, true) end))
		track(bp.ChildRemoved:Connect(function(c) onToolChangedInBackpack(c, false) end))
	end

	local function bindCharacter(char)
		if not char then
			return
		end
		ActionDispatcher.InvalidateCache()
		track(char.ChildAdded:Connect(function(c)
			if c:IsA("Tool") then
				ActionDispatcher.InvalidateCache()
				ActionDispatcher.SyncActiveWeaponInfo(player, char)
			end
		end))
		track(char.ChildRemoved:Connect(function(c)
			if c:IsA("Tool") then
				local oldKind = ActionDispatcher.State.ToolCache[c] and ActionDispatcher.State.ToolCache[c].Kind or state.LastEquippedKind
				if oldKind then
					state.LastEquippedKind = oldKind
				end
				state.LastSwapAt = os.clock()
				ActionDispatcher.SyncActiveWeaponInfo(player, char)
			end
		end))
		ActionDispatcher.SyncActiveWeaponInfo(player, char)
	end

	local function bindStatFolder(folder)
		if not folder then
			return
		end
		for _, desc in ipairs(folder:GetDescendants()) do
			if desc:IsA("StringValue") then
				track(desc.Changed:Connect(function()
					ActionDispatcher.InvalidateCache()
					state.LastSwapAt = os.clock()
					ActionDispatcher.SyncActiveWeaponInfo(player, player.Character)
				end))
			end
		end
		track(folder.DescendantAdded:Connect(function(desc)
			if desc:IsA("StringValue") then
				ActionDispatcher.InvalidateCache()
				track(desc.Changed:Connect(function()
					ActionDispatcher.InvalidateCache()
					state.LastSwapAt = os.clock()
					ActionDispatcher.SyncActiveWeaponInfo(player, player.Character)
				end))
			end
		end))
	end

	bindBackpack(player:FindFirstChild("Backpack"))
	bindCharacter(player.Character)
	bindStatFolder(player:FindFirstChild("PlayerStats"))
	bindStatFolder(player:FindFirstChild("Data"))

	track(player.ChildAdded:Connect(function(child)
		if child.Name == "Backpack" then
			bindBackpack(child)
		elseif child.Name == "PlayerStats" or child.Name == "Data" then
			bindStatFolder(child)
		end
	end))
	track(player.CharacterAdded:Connect(function(newChar)
		bindCharacter(newChar)
	end))
end

function ActionDispatcher.ClearWatchers()
	for _, conn in ipairs(ActionDispatcher.State.WatcherConns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(ActionDispatcher.State.WatcherConns)
end

function ActionDispatcher.BuildActionCandidates(player, character, suffix)
	suffix = tostring(suffix)
	local tool = character and character:FindFirstChildOfClass("Tool")
	if not tool then
		return {
			{ Action = "FS_None_" .. suffix, CacheKey = nil, Format = "raw" },
		}
	end

	local rawName = trimStr(tool.Name)
	local noSpaceName = string.gsub(rawName, "%s+", "")
	local kind, prefix = ActionDispatcher.ClassifyTool(tool, player)
	if kind == "Melee" and (string.lower(noSpaceName) == "combat" or string.lower(noSpaceName) == "none" or rawName == "") then
		return {
			{ Action = "FS_None_" .. suffix, CacheKey = nil, Format = "raw" },
		}
	end

	local rawAction = prefix .. "_" .. rawName .. "_" .. suffix
	if rawName == noSpaceName then
		return {
			{ Action = rawAction, CacheKey = nil, Format = "raw" },
		}
	end

	local noSpaceAction = prefix .. "_" .. noSpaceName .. "_" .. suffix
	local cacheKey = prefix .. ":" .. rawName
	local learned = ActionDispatcher.State.WeaponFormatCache[cacheKey]
	if learned == "raw" then
		return {
			{ Action = rawAction, CacheKey = cacheKey, Format = "raw" },
		}
	elseif learned == "nospace" then
		return {
			{ Action = noSpaceAction, CacheKey = cacheKey, Format = "nospace" },
		}
	end

	return {
		{ Action = rawAction, CacheKey = cacheKey, Format = "raw" },
		{ Action = noSpaceAction, CacheKey = cacheKey, Format = "nospace" },
	}
end

function ActionDispatcher.BuildActionString(player, character, suffix)
	local candidates = ActionDispatcher.BuildActionCandidates(player, character, suffix)
	return candidates[1] and candidates[1].Action or ("FS_None_" .. tostring(suffix))
end

local function isGuiChainVisible(obj)
	local cur = obj
	while cur do
		if cur:IsA("ScreenGui") then
			return cur.Enabled
		end
		if cur:IsA("GuiObject") and not cur.Visible then
			return false
		end
		cur = cur.Parent
	end
	return false
end

local function isSkillSlotOnCooldown(slotObj)
	for _, attrName in ipairs({ "Cooldown", "OnCooldown", "Cooling", "Locked", "Disabled" }) do
		local val = slotObj:GetAttribute(attrName)
		if val == true or (type(val) == "number" and val > 0) then
			return true
		end
	end

	for _, desc in ipairs(slotObj:GetDescendants()) do
		if desc:IsA("GuiObject") and desc.Visible then
			local lowName = string.lower(desc.Name)
			if string.find(lowName, "cooldown", 1, true)
				or string.find(lowName, "cd", 1, true)
				or string.find(lowName, "overlay", 1, true)
				or string.find(lowName, "lock", 1, true)
			then
				if desc.Size.Y.Scale > 0.08 or desc.Size.X.Scale > 0.08 or desc.BackgroundTransparency < 0.85 then
					return true
				end
			end
			if desc:IsA("TextLabel") then
				local txt = trimStr(desc.Text)
				if string.match(txt, "^%d+%.?%d*s?$") then
					local num = tonumber(string.match(txt, "^(%d+%.?%d*)"))
					if num and num > 0 then
						return true
					end
				end
			end
		elseif (desc:IsA("NumberValue") or desc:IsA("IntValue")) then
			local lowName = string.lower(desc.Name)
			if string.find(lowName, "cooldown", 1, true) or lowName == "cd" then
				if desc.Value > 0 then
					return true
				end
			end
		elseif desc:IsA("BoolValue") then
			local lowName = string.lower(desc.Name)
			if (string.find(lowName, "cooldown", 1, true) or string.find(lowName, "lock", 1, true)) and desc.Value then
				return true
			end
		end
	end

	return false
end

function ActionDispatcher.GetReadyAbilityKeys(player, character)
	local tool = character and character:FindFirstChildOfClass("Tool")
	local kind = ActionDispatcher.ClassifyTool(tool, player)
	local fallback = FALLBACK_KEYS_BY_KIND[kind] or ActionDispatcher.Config.AbilityKeys

	local pGui = player and player:FindFirstChild("PlayerGui")
	if not pGui then
		return fallback
	end

	local state = ActionDispatcher.State
	local now = os.clock()
	local cache = state.SkillSlotCache
	local hasValidCache = false
	for k, slotObj in pairs(cache) do
		if slotObj and slotObj.Parent and isGuiChainVisible(slotObj) then
			hasValidCache = true
		else
			cache[k] = nil
		end
	end

	if not hasValidCache and (now - (state.LastSkillSlotScan or -10)) >= 6.0 then
		state.LastSkillSlotScan = now
		local allowedSet = { Z = true, X = true, C = true, V = true }

		local function walkVisibleGui(obj)
			for _, child in ipairs(obj:GetChildren()) do
				if child:IsA("GuiObject") and child.Visible then
					local matchedKey = nil
					local targetSlot = child
					local objKey = string.upper(trimStr(child.Name))
					if allowedSet[objKey] then
						matchedKey = objKey
					else
						local prefixMatch = string.match(objKey, "^SKILL([ZXCV])$") or string.match(objKey, "^KEY([ZXCV])$")
						if prefixMatch then
							matchedKey = prefixMatch
						end
					end

					if not matchedKey and (child:IsA("TextLabel") or child:IsA("TextButton")) then
						local txtKey = string.upper(trimStr(child.Text))
						if allowedSet[txtKey] then
							local container = child.Parent
							if container and container:IsA("GuiObject") and container.AbsoluteSize.X >= 24 and container.AbsoluteSize.X <= 140 then
								matchedKey = txtKey
								targetSlot = container
							end
						end
					end

					if matchedKey and not cache[matchedKey] then
						cache[matchedKey] = targetSlot
						hasValidCache = true
					end
					walkVisibleGui(child)
				end
			end
		end

		for _, gui in ipairs(pGui:GetChildren()) do
			if gui:IsA("ScreenGui") and gui.Name ~= "NavControllerGui" and gui.Enabled then
				local gLow = string.lower(gui.Name)
				local isSkillGui = string.find(gLow, "skill", 1, true) ~= nil
					or string.find(gLow, "ability", 1, true) ~= nil
					or string.find(gLow, "combat", 1, true) ~= nil
					or string.find(gLow, "main", 1, true) ~= nil
					or string.find(gLow, "hud", 1, true) ~= nil
				if isSkillGui then
					walkVisibleGui(gui)
				end
			end
		end
	end

	if hasValidCache then
		local readyList = {}
		for _, key in ipairs(ActionDispatcher.Config.AbilityKeys) do
			local slotObj = cache[key]
			if slotObj and slotObj.Parent and not isSkillSlotOnCooldown(slotObj) then
				table.insert(readyList, key)
			end
		end
		return readyList
	end

	return fallback
end

function ActionDispatcher.SendHybridKey(key, targetPart)
	if not ActionDispatcher.Config.SkillKeyHybrid then
		return false
	end
	local keyCode = KEYCODE_MAP[string.upper(tostring(key))]
	if not keyCode then
		return false
	end

	local holdDur = ActionDispatcher.Config.SkillKeyHoldDuration or 0.10
	local useCamFallback = not ActionDispatcher.State.MouseHooked

	task.spawn(function()
		local cam = workspace.CurrentCamera
		local savedCamType = nil
		local savedCamCf = nil
		local camConn = nil

		if useCamFallback and cam and targetPart and targetPart.Parent then
			savedCamType = cam.CameraType
			savedCamCf = cam.CFrame
			pcall(function()
				cam.CameraType = Enum.CameraType.Scriptable
			end)
			camConn = RunService.RenderStepped:Connect(function()
				if targetPart and targetPart.Parent and os.clock() < ActionDispatcher.State.AimLockUntil then
					local cPos = cam.CFrame.Position
					if (targetPart.Position - cPos).Magnitude > 0.05 then
						cam.CFrame = CFrame.lookAt(cPos, targetPart.Position)
					end
				end
			end)
		end

		if VirtualInputManager then
			pcall(function()
				VirtualInputManager:SendKeyEvent(true, keyCode, false, game)
				task.wait(holdDur)
				VirtualInputManager:SendKeyEvent(false, keyCode, false, game)
			end)
		else
			task.wait(holdDur)
		end

		if useCamFallback then
			local remain = ActionDispatcher.State.AimLockUntil - os.clock()
			if remain > 0 and remain < 0.25 then
				task.wait(remain)
			end
			if camConn then
				camConn:Disconnect()
			end
			if cam and savedCamType then
				pcall(function()
					cam.CameraType = savedCamType
					if savedCamCf then
						cam.CFrame = savedCamCf
					end
				end)
			end
		end
	end)

	return VirtualInputManager ~= nil
end

function ActionDispatcher.BuildAimCFrame(originPos, targetPos)
	local tPos = (typeof(targetPos) == "Vector3") and targetPos or Vector3.new(0, 0, 0)
	if typeof(originPos) == "Vector3" then
		local delta = tPos - originPos
		if delta.Magnitude > 0.05 then
			local dir = delta.Unit
			if math.abs(dir.Y) > 0.99 then
				return CFrame.new(tPos)
			end
			return CFrame.lookAt(tPos, tPos + dir)
		end
	end
	return CFrame.new(tPos)
end

-- Leak-free M1 Remote invocation with 1.2s auto-release timeout
function ActionDispatcher.InvokeM1Remote(actionStr, payload, cacheKey, formatTag)
	local state = ActionDispatcher.State
	if state.Destroyed or state.M1InFlight >= ActionDispatcher.Config.MaxM1InFlight then
		return false
	end
	local remote = RemoteResolver.Get("Chest.Remotes.Functions.SkillAction")
	if not remote or not remote:IsA("RemoteFunction") then
		return false
	end

	state.M1InFlight = state.M1InFlight + 1
	local released = false
	local function releaseSlot()
		if not released then
			released = true
			state.M1InFlight = math.max(0, state.M1InFlight - 1)
		end
	end

	task.delay(ActionDispatcher.Config.InvokeTimeout, releaseSlot)

	task.spawn(function()
		local ok, res = pcall(remote.InvokeServer, remote, actionStr, payload)
		state.TotalCalls = state.TotalCalls + 1
		if not ok then
			state.TotalErrors = state.TotalErrors + 1
		elseif cacheKey and formatTag and res ~= nil and res ~= false and not state.WeaponFormatCache[cacheKey] then
			state.WeaponFormatCache[cacheKey] = formatTag
		end
		releaseSlot()
	end)

	return true
end

-- Leak-free Skill Remote invocation with 1.2s auto-release timeout
function ActionDispatcher.InvokeSkillPriorityRemote(actionStr, payload, cacheKey, formatTag)
	local state = ActionDispatcher.State
	if state.Destroyed then
		return false
	end
	local remote = RemoteResolver.Get("Chest.Remotes.Functions.SkillAction")
	if not remote or not remote:IsA("RemoteFunction") then
		return false
	end

	state.SkillInFlight = state.SkillInFlight + 1
	local released = false
	local function releaseSlot()
		if not released then
			released = true
			state.SkillInFlight = math.max(0, state.SkillInFlight - 1)
		end
	end

	task.delay(ActionDispatcher.Config.InvokeTimeout, releaseSlot)

	task.spawn(function()
		local ok, res = pcall(remote.InvokeServer, remote, actionStr, payload)
		state.TotalCalls = state.TotalCalls + 1
		if not ok then
			state.TotalErrors = state.TotalErrors + 1
		elseif cacheKey and formatTag and res ~= nil and res ~= false and not state.WeaponFormatCache[cacheKey] then
			state.WeaponFormatCache[cacheKey] = formatTag
		end
		releaseSlot()
	end)

	return true
end

function ActionDispatcher.FireSkill(player, character, key, targetPosition, originPosition, targetRoot)
	local state = ActionDispatcher.State
	if state.Destroyed or state.SkillBusy then
		return false
	end

	local validTargetRoot = (typeof(targetRoot) == "Instance" and targetRoot:IsA("BasePart") and targetRoot.Parent ~= nil) and targetRoot or nil
	local targetPos = (validTargetRoot and validTargetRoot.Position)
		or ((typeof(targetPosition) == "Vector3") and targetPosition)
		or Vector3.new(0, 0, 0)
	local rootPos = (typeof(originPosition) == "Vector3") and originPosition or targetPos
	local mouseHitCf = ActionDispatcher.BuildAimCFrame(rootPos, targetPos)

	-- Set AimLock state BEFORE firing remote or sending virtual keys
	local now = os.clock()
	state.AimTargetPart = validTargetRoot
	state.AimLockUntil = now + 0.30
	ActionDispatcher.SyncSharedAimState()

	local candidates = ActionDispatcher.BuildActionCandidates(player, character, key)
	local actionStr = candidates[1] and candidates[1].Action or ("FS_None_" .. tostring(key))
	local payload = {
		Type = key,
		MouseHit = mouseHitCf,
		Hit = CFrame.new(targetPos),
		Pos = targetPos,
		Target = validTargetRoot,
	}

	local remoteSent = false
	for _, cand in ipairs(candidates) do
		if ActionDispatcher.InvokeSkillPriorityRemote(cand.Action, payload, cand.CacheKey, cand.Format) then
			remoteSent = true
		end
	end
	local keySent = ActionDispatcher.SendHybridKey(key, validTargetRoot)

	if not remoteSent and not keySent then
		ActionDispatcher.ClearAimLock()
		return false
	end

	state.SkillBusy = true
	state.PauseM1Until = now + 0.22
	state.LockTargetUntil = now + 0.30
	state.LastSkillFired = now
	state.LastAction = "[SKILL] " .. actionStr

	task.delay(0.16, function()
		state.SkillBusy = false
	end)
	return true
end

function ActionDispatcher.StepAction(player, character, targetPosition, enableM1, cycleAbilities, fastAttack, originPosition, targetRoot)
	local state = ActionDispatcher.State
	local config = ActionDispatcher.Config
	local now = os.clock()

	local activeTool = ActionDispatcher.EnsureEquipped(player, character)
	ActionDispatcher.SyncActiveWeaponInfo(player, character)

	local validTargetRoot = (typeof(targetRoot) == "Instance" and targetRoot:IsA("BasePart") and targetRoot.Parent ~= nil) and targetRoot or nil
	local hitPos = (validTargetRoot and validTargetRoot.Position)
		or ((typeof(targetPosition) == "Vector3") and targetPosition)
		or Vector3.new(0, 0, 0)

	local readyForSkill = cycleAbilities
		and (not state.SkillBusy)
		and ((now - state.LastSkillFired) >= config.SkillCooldown)
		and ((not enableM1) or (state.M1Count >= config.M1PerSkill))

	if readyForSkill then
		local readyKeys = ActionDispatcher.GetReadyAbilityKeys(player, character)
		if #readyKeys > 0 then
			if state.AbilityIndex > #readyKeys then
				state.AbilityIndex = 1
			end
			local key = readyKeys[state.AbilityIndex]
			if ActionDispatcher.FireSkill(player, character, key, hitPos, originPosition, validTargetRoot) then
				state.AbilityIndex = (state.AbilityIndex % #readyKeys) + 1
				state.M1Count = 0
				return true
			end
		end
	end

	if now < state.PauseM1Until then
		return false
	end

	local cd = fastAttack and config.FastCooldown or config.NormalCooldown
	if not enableM1 or (now - state.LastFired) < cd then
		return false
	end

	local candidates = ActionDispatcher.BuildActionCandidates(player, character, "M1")
	local m1Str = candidates[1] and candidates[1].Action or "FS_None_M1"
	local aimCf = ActionDispatcher.BuildAimCFrame(originPosition, hitPos)

	if activeTool and activeTool:IsA("Tool") then
		pcall(activeTool.Activate, activeTool)
	end

	local m1Payload = {
		Type = "M1",
		MouseHit = aimCf,
		Hit = CFrame.new(hitPos),
		Pos = hitPos,
		Target = validTargetRoot,
	}

	local sent = false
	for _, cand in ipairs(candidates) do
		if ActionDispatcher.InvokeM1Remote(cand.Action, m1Payload, cand.CacheKey, cand.Format) then
			sent = true
		end
	end

	if sent or activeTool then
		state.LastFired = now
		state.LastAction = (fastAttack and "[FAST] " or "") .. m1Str
		state.M1Count = state.M1Count + 1
		return true
	end

	return false
end

-- ============================================================================
-- MODULE 3: HitboxExpander
-- ============================================================================
local HitboxExpander = {
	OriginalSizes = setmetatable({}, { __mode = "k" }),
	OriginalTransparencies = setmetatable({}, { __mode = "k" }),
	LastApplyAt = 0,
}

function HitboxExpander.RestoreAll()
	for rootPart, origSize in pairs(HitboxExpander.OriginalSizes) do
		if rootPart and rootPart.Parent then
			pcall(function()
				rootPart.Size = origSize
				rootPart.Transparency = HitboxExpander.OriginalTransparencies[rootPart] or 1
			end)
		end
		HitboxExpander.OriginalSizes[rootPart] = nil
		HitboxExpander.OriginalTransparencies[rootPart] = nil
	end
end

function HitboxExpander.Apply(mobList, expandHitbox, hitboxSize)
	if not expandHitbox then
		HitboxExpander.RestoreAll()
		return
	end
	if #mobList == 0 then
		return
	end
	local now = os.clock()
	if (now - (HitboxExpander.LastApplyAt or 0)) < 0.25 then
		return
	end
	HitboxExpander.LastApplyAt = now

	for _, entry in ipairs(mobList) do
		local model = entry.Model
		local mRoot = entry.Root or (model and model:FindFirstChild("HumanoidRootPart"))
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		local isAlive = (hum and hum.Health > 0) or (not hum and entry.Alive == true)
		if mRoot and mRoot.Parent and isAlive then
			if not HitboxExpander.OriginalSizes[mRoot] then
				HitboxExpander.OriginalSizes[mRoot] = mRoot.Size
				HitboxExpander.OriginalTransparencies[mRoot] = mRoot.Transparency
			end
			local orig = HitboxExpander.OriginalSizes[mRoot]
			local sz = Vector3.new(
				math.max(hitboxSize, orig.X),
				math.max(hitboxSize, orig.Y),
				math.max(hitboxSize, orig.Z)
			)
			if mRoot.Size ~= sz then
				mRoot.Size = sz
				mRoot.CanCollide = false
				mRoot.Transparency = 0.72
			end
		end
	end
end

-- ============================================================================
-- MODULE 4: StatusSync (v5.49 - Live Ken ON/OFF Status + Force Ken After Dodge Increased)
-- ============================================================================
local KEN_TXT_FORCING = _vn("OFF (~C3~89p b~E1~BA~ADt...)")
local KEN_TXT_WAIT_DODGE = _vn("OFF (Ch~E1~BB~9D h~E1~BB~93i n~C3~A9)")
local KEN_TXT_ENABLING = _vn("OFF (~C4~90ang b~E1~BA~ADt...)")
local KEN_TXT_MANUAL_ON = _vn("ON (Th~E1~BB~A7 c~C3~B4ng)")
local VN_DODGE_NE = _vn("n~C3~A9")
local VN_DODGE_TANG = _vn("t~C4~83ng")
local VN_DODGE_HOI = _vn("h~E1~BB~93i")

local StatusSync = {
	Config = {
		AuraInterval = 1.0,
		AllocateInterval = 0.45,
		AmountPerCall = 10,
		PointKeyPatterns = { "availablepoint", "skillpoint", "statpoint", "point" },
	},
	Active = true,
	AutoKenEnabled = false,
	InvokingStat = false,
	InvokingBuso = false,
	InvokingKen = false,
	InvokingKenSince = 0,
	BusoCharLocked = nil,
	KenIsActive = false,
	KenConfirmedLive = false,
	KenBroken = false,
	KenBrokenAt = 0,
	KenForceUntil = 0,
	KenForceAttempts = 0,
	LastDodgeSignalAt = 0,
	LastKenSuccessAt = 0,
	KenActiveChar = nil,
	KenFiredThisLife = false,
	KenBlindAttempts = 0,
	KenTrackedEffect = nil,
	KenEffectBaseTint = nil,
	KenTrackedGui = nil,
	KenTrackedLabel = nil,
	KenTrackedObj = nil,
	KenTrackedAttr = nil,
	KenTracksHighlights = false,
	KenDodgeWatcherBound = false,
	KenRetryAfter = 0,
	LastBusoFire = 0,
	LastKenFire = 0,
	LastEventInfo = "Stats ready",
}

local function isTruthyAuraVal(val)
	if val == true then
		return true
	end
	if type(val) == "number" then
		return val > 0
	end
	if type(val) == "string" then
		local low = string.lower(val)
		return low ~= "" and low ~= "false" and low ~= "0" and low ~= "off" and low ~= "none"
	end
	return false
end

local function isAuraChildActive(obj)
	if not obj then
		return false
	end
	if obj:IsA("ValueBase") then
		return isTruthyAuraVal(obj.Value)
	end
	if obj:IsA("Highlight") or obj:IsA("ParticleEmitter") or obj:IsA("Beam") or obj:IsA("Trail") or obj:IsA("PointLight") then
		return obj.Enabled == true
	end
	if obj:IsA("BasePart") or obj:IsA("Model") or obj:IsA("Folder") or obj:IsA("SpecialMesh") or obj:IsA("SurfaceAppearance") then
		return true
	end
	return false
end

local BUSO_ATTR_NAMES = { "Haki", "Buso", "Armament", "BusoHaki", "ArmamentHaki", "HakiActive", "BusoActive", "ArmamentActive", "BusoOn", "HakiOn" }
local BUSO_LIMB_NAMES = { "RightHand", "LeftHand", "RightLowerArm", "LeftLowerArm", "Right Arm", "Left Arm", "HumanoidRootPart" }
local KEN_DIRECT_ATTR_NAMES = { "KenOpen", "KenActive", "KenOn", "ObservationActive", "ObservationOn", "InstinctActive" }

function StatusSync.IsBusoActive(player, char)
	if not char or not char.Parent then
		return false
	end

	for _, name in ipairs(BUSO_ATTR_NAMES) do
		if isTruthyAuraVal(char:GetAttribute(name)) then
			return true
		end
	end
	for attrName, val in pairs(char:GetAttributes()) do
		if isTruthyAuraVal(val) then
			local low = string.lower(attrName)
			if low == "haki" or string.find(low, "buso", 1, true) or string.find(low, "armament", 1, true) then
				return true
			end
		end
	end

	local containers = { char, char:FindFirstChild("Services") }
	for _, container in ipairs(containers) do
		if container then
			for _, name in ipairs(BUSO_ATTR_NAMES) do
				local obj = container:FindFirstChild(name)
				if obj and isAuraChildActive(obj) then
					return true
				end
			end
			for _, child in ipairs(container:GetChildren()) do
				local low = string.lower(child.Name)
				if (low == "haki" or string.find(low, "buso", 1, true) or string.find(low, "armament", 1, true)) and isAuraChildActive(child) then
					return true
				end
			end
		end
	end

	for _, limbName in ipairs(BUSO_LIMB_NAMES) do
		local limb = char:FindFirstChild(limbName)
		if limb then
			for _, sub in ipairs(limb:GetChildren()) do
				local low = string.lower(sub.Name)
				if (string.find(low, "haki", 1, true) or string.find(low, "buso", 1, true) or string.find(low, "armament", 1, true)) and isAuraChildActive(sub) then
					return true
				end
			end
		end
	end

	return false
end

local KEN_KEY_BLACKLIST = {
	hasken = true,
	hasobservation = true,
	hasinstinct = true,
	kenunlocked = true,
	kenlevel = true,
	kenexp = true,
	kenmax = true,
	maxdodge = true,
	maxdodges = true,
}

local function isStrictKenIdentifier(rawName)
	local low = string.lower(tostring(rawName or ""))
	if low == "" or KEN_KEY_BLACKLIST[low] then
		return false
	end
	if string.find(low, "unlock", 1, true) or string.find(low, "level", 1, true) or string.find(low, "exp", 1, true) or string.find(low, "max", 1, true) then
		return false
	end
	return low == "ken"
		or low == "kenopen"
		or low == "kenon"
		or low == "kenactive"
		or low == "kendodge"
		or low == "kendodges"
		or low == "dodge"
		or low == "dodges"
		or string.sub(low, 1, 3) == "ken"
		or string.find(low, "observ", 1, true) ~= nil
		or string.find(low, "instinct", 1, true) ~= nil
end

local function isKenGuiOrAncestor(inst, stopAt)
	local cur = inst
	local depth = 0
	while cur and cur ~= stopAt and depth < 5 do
		local low = string.lower(tostring(cur.Name or ""))
		if isStrictKenIdentifier(low) or string.find(low, "vignette", 1, true) or string.find(low, "vision", 1, true) then
			return true
		end
		cur = cur.Parent
		depth = depth + 1
	end
	return false
end

local function isTintChanged(c1, c2)
	if not c1 or not c2 then
		return false
	end
	return math.abs(c1.R - c2.R) > 0.03 or math.abs(c1.G - c2.G) > 0.03 or math.abs(c1.B - c2.B) > 0.03
end

local function countActiveHighlights(char)
	local n = 0
	local roots = {}
	for _, rname in ipairs({ "Monster", "MOB" }) do
		local r = workspace:FindFirstChild(rname)
		if r then
			table.insert(roots, r)
		end
	end
	for _, container in ipairs(roots) do
		if container then
			for _, desc in ipairs(container:GetDescendants()) do
				if desc:IsA("Highlight") and desc.Enabled then
					n = n + 1
				end
			end
		end
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		local pChar = plr.Character
		if pChar and pChar ~= char then
			for _, child in ipairs(pChar:GetChildren()) do
				if child:IsA("Highlight") and child.Enabled then
					n = n + 1
				end
			end
		end
	end
	return n
end

local function isDodgeTextActive(txt)
	local s = tostring(txt or "")
	if s == "" or #s > 40 then
		return false
	end
	local cur, max = string.match(s, "(%d+)%s*/%s*(%d+)")
	if cur and max then
		return (tonumber(cur) or 0) > 0
	end
	local low = string.lower(s)
	if string.find(low, "ken", 1, true) or string.find(low, "dodge", 1, true) or string.find(low, "observ", 1, true) then
		local num = tonumber(string.match(low, "(%d+)"))
		if num then
			return num > 0
		end
		return true
	end
	return false
end

local function captureKenSnapshot(player, char)
	local snap = {
		Effects = {},
		EffectTints = {},
		Values = {},
		CharAttrs = {},
		PlayerAttrs = {},
		GuiVis = {},
		GuiTexts = {},
		HighlightCount = countActiveHighlights(char),
	}
	local cam = workspace.CurrentCamera
	for _, parent in ipairs({ Lighting, cam }) do
		if parent then
			for _, fx in ipairs(parent:GetChildren()) do
				if fx:IsA("PostEffect") then
					snap.Effects[fx] = fx.Enabled == true
					if fx:IsA("ColorCorrectionEffect") then
						snap.EffectTints[fx] = fx.TintColor
					end
				end
			end
		end
	end
	if char then
		for k, v in pairs(char:GetAttributes()) do
			if isStrictKenIdentifier(k) then
				snap.CharAttrs[k] = v
			end
		end
	end
	if player then
		for k, v in pairs(player:GetAttributes()) do
			if isStrictKenIdentifier(k) then
				snap.PlayerAttrs[k] = v
			end
		end
	end
	local folders = {}
	if char then
		table.insert(folders, char)
		local sv = char:FindFirstChild("Services")
		if sv then table.insert(folders, sv) end
	end
	if player then
		for _, fname in ipairs({ "PlayerStats", "Data", "Stats" }) do
			local f = player:FindFirstChild(fname)
			if f then table.insert(folders, f) end
		end
	end
	for _, folder in ipairs(folders) do
		if folder then
			for _, desc in ipairs(folder:GetDescendants()) do
				if desc:IsA("ValueBase") and isStrictKenIdentifier(desc.Name) then
					snap.Values[desc] = desc.Value
				end
			end
		end
	end
	local pGui = player and player:FindFirstChild("PlayerGui")
	if pGui then
		for _, gui in ipairs(pGui:GetChildren()) do
			if gui:IsA("ScreenGui") and gui.Name ~= "NavControllerGui" then
				if isStrictKenIdentifier(gui.Name) then
					snap.GuiVis[gui] = gui.Enabled == true
				end
				for _, desc in ipairs(gui:GetDescendants()) do
					if desc:IsA("GuiObject") then
						local isKenNamed = isKenGuiOrAncestor(desc, gui)
						if isKenNamed then
							snap.GuiVis[desc] = desc.Visible == true
						end
						if desc:IsA("TextLabel") and desc.Visible and #desc.Text > 0 and #desc.Text <= 40 then
							if isKenNamed or isDodgeTextActive(desc.Text) then
								snap.GuiTexts[desc] = desc.Text
							end
						end
					end
				end
			end
		end
	end
	return snap
end

local function detectKenDelta(player, char, snap)
	local cam = workspace.CurrentCamera
	for _, parent in ipairs({ Lighting, cam }) do
		if parent then
			for _, fx in ipairs(parent:GetChildren()) do
				if fx:IsA("PostEffect") then
					if fx.Enabled and not snap.Effects[fx] then
						StatusSync.KenTrackedEffect = fx
						StatusSync.KenEffectBaseTint = nil
						return true
					end
					if fx:IsA("ColorCorrectionEffect") and fx.Enabled and snap.EffectTints[fx] and isTintChanged(fx.TintColor, snap.EffectTints[fx]) then
						StatusSync.KenTrackedEffect = fx
						StatusSync.KenEffectBaseTint = snap.EffectTints[fx]
						return true
					end
				end
			end
		end
	end
	if char then
		for k, v in pairs(char:GetAttributes()) do
			if isStrictKenIdentifier(k) and isTruthyAuraVal(v) and not isTruthyAuraVal(snap.CharAttrs[k]) then
				StatusSync.KenTrackedObj = char
				StatusSync.KenTrackedAttr = k
				return true
			end
		end
	end
	if player then
		for k, v in pairs(player:GetAttributes()) do
			if isStrictKenIdentifier(k) and isTruthyAuraVal(v) and not isTruthyAuraVal(snap.PlayerAttrs[k]) then
				StatusSync.KenTrackedObj = player
				StatusSync.KenTrackedAttr = k
				return true
			end
		end
	end
	local folders = {}
	if char then
		table.insert(folders, char)
		local sv = char:FindFirstChild("Services")
		if sv then table.insert(folders, sv) end
	end
	if player then
		for _, fname in ipairs({ "PlayerStats", "Data", "Stats" }) do
			local f = player:FindFirstChild(fname)
			if f then table.insert(folders, f) end
		end
	end
	for _, folder in ipairs(folders) do
		if folder then
			for _, desc in ipairs(folder:GetDescendants()) do
				if desc:IsA("ValueBase") and isStrictKenIdentifier(desc.Name) then
					local prev = snap.Values[desc]
					if isTruthyAuraVal(desc.Value) and not isTruthyAuraVal(prev) then
						StatusSync.KenTrackedObj = desc
						StatusSync.KenTrackedAttr = nil
						return true
					end
				end
			end
		end
	end
	local pGui = player and player:FindFirstChild("PlayerGui")
	if pGui then
		for _, gui in ipairs(pGui:GetChildren()) do
			if gui:IsA("ScreenGui") and gui.Name ~= "NavControllerGui" and gui.Enabled then
				if snap.GuiVis[gui] == false and isStrictKenIdentifier(gui.Name) then
					StatusSync.KenTrackedGui = gui
					return true
				end
				for _, desc in ipairs(gui:GetDescendants()) do
					if desc:IsA("GuiObject") and desc.Visible then
						if snap.GuiVis[desc] == false and isKenGuiOrAncestor(desc, gui) then
							StatusSync.KenTrackedGui = desc
							return true
						elseif desc:IsA("TextLabel") then
							local prevTxt = snap.GuiTexts[desc]
							if prevTxt ~= nil and desc.Text ~= prevTxt and isDodgeTextActive(desc.Text) then
								StatusSync.KenTrackedLabel = desc
								return true
							end
						end
					end
				end
			end
		end
	end
	if countActiveHighlights(char) > (snap.HighlightCount or 0) then
		StatusSync.KenTracksHighlights = true
		return true
	end
	return false
end

function StatusSync.IsKenConfirmedOn(player, char)
	if not char or not char.Parent then
		return false
	end

	for _, name in ipairs(KEN_DIRECT_ATTR_NAMES) do
		if isTruthyAuraVal(char:GetAttribute(name)) or (player and isTruthyAuraVal(player:GetAttribute(name))) then
			return true
		end
	end
	local directContainers = { char, char:FindFirstChild("Services") }
	for _, container in ipairs(directContainers) do
		if container then
			for _, name in ipairs(KEN_DIRECT_ATTR_NAMES) do
				local obj = container:FindFirstChild(name)
				if obj and obj:IsA("BoolValue") and obj.Value == true then
					StatusSync.KenTrackedObj = obj
					StatusSync.KenTrackedAttr = nil
					return true
				end
			end
			local kenBool = container:FindFirstChild("Ken")
			if kenBool and kenBool:IsA("BoolValue") and kenBool.Value == true then
				StatusSync.KenTrackedObj = kenBool
				StatusSync.KenTrackedAttr = nil
				return true
			end
		end
	end

	local fx = StatusSync.KenTrackedEffect
	if fx and fx.Parent and fx:IsA("PostEffect") then
		if StatusSync.KenEffectBaseTint and fx:IsA("ColorCorrectionEffect") then
			if fx.Enabled and isTintChanged(fx.TintColor, StatusSync.KenEffectBaseTint) then
				return true
			end
		elseif fx.Enabled then
			return true
		end
	end

	local guiObj = StatusSync.KenTrackedGui
	if guiObj and guiObj.Parent then
		if guiObj:IsA("ScreenGui") and guiObj.Enabled then
			return true
		elseif guiObj:IsA("GuiObject") and guiObj.Visible then
			local cur = guiObj.Parent
			local chainOk = true
			while cur and cur ~= player do
				if cur:IsA("ScreenGui") and not cur.Enabled then
					chainOk = false
					break
				elseif cur:IsA("GuiObject") and not cur.Visible then
					chainOk = false
					break
				end
				cur = cur.Parent
			end
			if chainOk then
				return true
			end
		end
	end

	local lbl = StatusSync.KenTrackedLabel
	if lbl and lbl.Parent and lbl:IsA("TextLabel") and lbl.Visible and isDodgeTextActive(lbl.Text) then
		return true
	end

	local obj = StatusSync.KenTrackedObj
	if obj and obj.Parent then
		if StatusSync.KenTrackedAttr then
			if isTruthyAuraVal(obj:GetAttribute(StatusSync.KenTrackedAttr)) then
				return true
			end
		elseif obj:IsA("ValueBase") and isTruthyAuraVal(obj.Value) then
			return true
		end
	end

	if StatusSync.KenTracksHighlights and countActiveHighlights(char) > 0 then
		return true
	end

	local cam = workspace.CurrentCamera
	for _, parent in ipairs({ Lighting, cam }) do
		if parent then
			for _, inst in ipairs(parent:GetChildren()) do
				if inst:IsA("PostEffect") and inst.Enabled then
					local low = string.lower(inst.Name)
					if low == "ken" or string.sub(low, 1, 3) == "ken" or string.find(low, "observ", 1, true) or string.find(low, "instinct", 1, true) then
						StatusSync.KenTrackedEffect = inst
						return true
					end
				end
			end
		end
	end

	return false
end

function StatusSync.IsKenFastCheck(player, char)
	if not char or not char.Parent then
		return false
	end
	for _, name in ipairs(KEN_DIRECT_ATTR_NAMES) do
		if isTruthyAuraVal(char:GetAttribute(name)) or (player and isTruthyAuraVal(player:GetAttribute(name))) then
			return true
		end
	end
	local fx = StatusSync.KenTrackedEffect
	if fx and fx.Parent and fx:IsA("PostEffect") then
		if StatusSync.KenEffectBaseTint and fx:IsA("ColorCorrectionEffect") then
			if fx.Enabled and isTintChanged(fx.TintColor, StatusSync.KenEffectBaseTint) then
				return true
			end
		elseif fx.Enabled then
			return true
		end
	end
	local obj = StatusSync.KenTrackedObj
	if obj and obj.Parent then
		if StatusSync.KenTrackedAttr then
			if isTruthyAuraVal(obj:GetAttribute(StatusSync.KenTrackedAttr)) then
				return true
			end
		elseif obj:IsA("ValueBase") and isTruthyAuraVal(obj.Value) then
			return true
		end
	end
	local guiObj = StatusSync.KenTrackedGui
	if guiObj and guiObj.Parent then
		if guiObj:IsA("ScreenGui") and guiObj.Enabled then
			return true
		elseif guiObj:IsA("GuiObject") and guiObj.Visible then
			return true
		end
	end
	local lbl = StatusSync.KenTrackedLabel
	if lbl and lbl.Parent and lbl:IsA("TextLabel") and lbl.Visible and isDodgeTextActive(lbl.Text) then
		return true
	end
	return StatusSync.KenConfirmedLive == true
end

function StatusSync.GetBusoStatusText(player, config)
	local char = player and player.Character
	if char and StatusSync.IsBusoActive(player, char) then
		return "ON"
	end
	if not config or not config.AutoAuraA then
		return "OFF"
	end
	if StatusSync.BusoCharLocked == char and char ~= nil then
		return "ON"
	end
	return "OFF"
end

function StatusSync.GetKenStatusText(player, config)
	local char = player and player.Character
	local isOn = StatusSync.IsKenFastCheck(player, char)
	if not config or not config.AutoAuraB then
		return isOn and KEN_TXT_MANUAL_ON or "OFF"
	end
	if isOn then
		return "ON"
	end
	local now = os.clock()
	if now < (StatusSync.KenForceUntil or 0) then
		return KEN_TXT_FORCING
	end
	if StatusSync.KenBroken then
		return KEN_TXT_WAIT_DODGE
	end
	if StatusSync.InvokingKen then
		return KEN_TXT_ENABLING
	end
	if StatusSync.KenIsActive and StatusSync.KenActiveChar == char then
		return "ON"
	end
	return "OFF"
end

function StatusSync.ResetAuraLocks(which)
	if not which or which == "Buso" then
		StatusSync.BusoCharLocked = nil
	end
	if not which or which == "Ken" then
		StatusSync.KenIsActive = false
		StatusSync.KenConfirmedLive = false
		StatusSync.KenBroken = false
		StatusSync.KenBrokenAt = 0
		StatusSync.KenForceUntil = 0
		StatusSync.KenForceAttempts = 0
		StatusSync.LastKenSuccessAt = 0
		StatusSync.KenActiveChar = nil
		StatusSync.KenFiredThisLife = false
		StatusSync.KenBlindAttempts = 0
		StatusSync.KenTrackedEffect = nil
		StatusSync.KenEffectBaseTint = nil
		StatusSync.KenTrackedGui = nil
		StatusSync.KenTrackedLabel = nil
		StatusSync.KenTrackedObj = nil
		StatusSync.KenTrackedAttr = nil
		StatusSync.KenTracksHighlights = false
		StatusSync.KenRetryAfter = 0
		StatusSync.LastKenFire = 0
	end
end

function StatusSync.SyncAurasStep(player, config)
	if not StatusSync.Active or not player then
		return
	end
	local char = player.Character
	if not char or not char.Parent then
		return
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end

	local now = os.clock()

	if config.AutoAuraA and not StatusSync.InvokingBuso then
		if StatusSync.IsBusoActive(player, char) then
			StatusSync.BusoCharLocked = nil
		elseif StatusSync.BusoCharLocked ~= char and (now - StatusSync.LastBusoFire) >= 1.5 then
			local armEv = RemoteResolver.Get("Chest.Remotes.Events.Armament")
			if armEv and armEv:IsA("RemoteEvent") then
				StatusSync.InvokingBuso = true
				StatusSync.LastBusoFire = now
				task.spawn(function()
					pcall(armEv.FireServer, armEv, true)
					task.wait(0.65)
					if StatusSync.Active and player.Character == char then
						if StatusSync.IsBusoActive(player, char) then
							StatusSync.BusoCharLocked = nil
						else
							StatusSync.BusoCharLocked = char
						end
					end
					StatusSync.InvokingBuso = false
				end)
			end
		end
	end

	if StatusSync.InvokingKen and (now - (StatusSync.InvokingKenSince or 0)) >= 3.0 then
		StatusSync.InvokingKen = false
	end

	StatusSync.AutoKenEnabled = config.AutoAuraB == true
	local confirmedNow = StatusSync.IsKenConfirmedOn(player, char)
	StatusSync.KenConfirmedLive = confirmedNow

	if config.AutoAuraB and not StatusSync.InvokingKen then
		if StatusSync.KenActiveChar ~= char then
			StatusSync.KenActiveChar = char
			StatusSync.KenIsActive = false
			StatusSync.KenBroken = false
			StatusSync.KenBrokenAt = 0
			StatusSync.KenForceUntil = 0
			StatusSync.KenForceAttempts = 0
			StatusSync.LastKenSuccessAt = 0
			StatusSync.KenFiredThisLife = false
			StatusSync.KenBlindAttempts = 0
			StatusSync.KenRetryAfter = 0
		end

		if confirmedNow then
			StatusSync.KenIsActive = true
			StatusSync.KenBroken = false
			StatusSync.KenForceUntil = 0
			StatusSync.KenForceAttempts = 0
			StatusSync.KenFiredThisLife = true
			StatusSync.KenBlindAttempts = 0
			StatusSync.KenRetryAfter = 0
		else
			local hasSensor = (StatusSync.KenTrackedEffect ~= nil)
				or (StatusSync.KenTrackedGui ~= nil)
				or (StatusSync.KenTrackedLabel ~= nil)
				or (StatusSync.KenTrackedObj ~= nil)
				or StatusSync.KenTracksHighlights

			local inForceWindow = now < (StatusSync.KenForceUntil or 0)

			if StatusSync.KenIsActive and not inForceWindow then
				-- Ken just broke (0 dodges): wait for "Dodge increased" (or 10s safety fallback)
				StatusSync.KenIsActive = false
				StatusSync.KenBroken = true
				StatusSync.KenBrokenAt = now
				StatusSync.KenFiredThisLife = false
				StatusSync.KenBlindAttempts = 0
				StatusSync.KenRetryAfter = now + 10.0
			end

			local canFire = inForceWindow or (not StatusSync.KenFiredThisLife) or hasSensor or StatusSync.KenBroken
			local minGap = inForceWindow and 1.2 or 1.5
			if canFire and now >= (StatusSync.KenRetryAfter or 0) and (now - StatusSync.LastKenFire) >= minGap then
				local kenFn = RemoteResolver.Get("Chest.Remotes.Functions.KenEvent")
				if kenFn and kenFn:IsA("RemoteFunction") then
					StatusSync.InvokingKen = true
					StatusSync.InvokingKenSince = now
					StatusSync.LastKenFire = now
					local snap = captureKenSnapshot(player, char)
					task.spawn(function()
						local ok, res = pcall(kenFn.InvokeServer, kenFn, true)
						local sensorMatched = false
						if ok then
							StatusSync.KenFiredThisLife = true
							for _, delayStep in ipairs({ 0.15, 0.25, 0.40 }) do
								task.wait(delayStep)
								if not StatusSync.Active or player.Character ~= char then
									break
								end
								if detectKenDelta(player, char, snap) or StatusSync.IsKenConfirmedOn(player, char) then
									sensorMatched = true
									break
								end
							end
						end

						if StatusSync.Active and player.Character == char then
							local resPositive = ok and (res == true or (type(res) == "number" and res > 0))
							if sensorMatched or resPositive then
								StatusSync.KenIsActive = true
								StatusSync.KenConfirmedLive = sensorMatched or StatusSync.IsKenConfirmedOn(player, char)
								StatusSync.KenBroken = false
								StatusSync.KenForceUntil = 0
								StatusSync.KenForceAttempts = 0
								StatusSync.KenBlindAttempts = 0
								StatusSync.LastKenSuccessAt = os.clock()
								StatusSync.KenRetryAfter = 0
							elseif ok then
								StatusSync.KenConfirmedLive = false
								if os.clock() < (StatusSync.KenForceUntil or 0) then
									StatusSync.KenForceAttempts = (StatusSync.KenForceAttempts or 0) + 1
									StatusSync.KenFiredThisLife = false
									if StatusSync.KenForceAttempts < 5 then
										StatusSync.KenRetryAfter = os.clock() + 1.5
									else
										StatusSync.KenForceUntil = 0
										StatusSync.KenRetryAfter = os.clock() + 4.5
									end
								else
									StatusSync.KenBlindAttempts = (StatusSync.KenBlindAttempts or 0) + 1
									local backoff = (StatusSync.KenBlindAttempts >= 3) and 6.0 or 3.0
									StatusSync.KenRetryAfter = os.clock() + backoff
								end
							else
								StatusSync.KenConfirmedLive = false
								StatusSync.KenFiredThisLife = false
								StatusSync.KenRetryAfter = os.clock() + 2.0
							end
						end
						StatusSync.InvokingKen = false
					end)
				end
			end
		end
	end
end

function StatusSync.GetAvailablePoints(player)
	for attrName, val in pairs(player:GetAttributes()) do
		if type(val) == "number" and val > 0 and string.find(string.lower(attrName), "point", 1, true) then
			return val, attrName
		end
	end
	for _, desc in ipairs(player:GetDescendants()) do
		if (desc:IsA("IntValue") or desc:IsA("NumberValue")) and desc.Value > 0 then
			local low = string.lower(desc.Name)
			for _, pat in ipairs(StatusSync.Config.PointKeyPatterns) do
				if string.find(low, pat, 1, true) then
					return desc.Value, desc.Name
				end
			end
		end
	end
	return 0, nil
end

function StatusSync.GetStatsRemote(player)
	local pGui = player:FindFirstChild("PlayerGui")
	local mainGui = pGui and pGui:FindFirstChild("MainGui")
	local starterFrame = mainGui and mainGui:FindFirstChild("StarterFrame")
	local statsFrame = starterFrame and starterFrame:FindFirstChild("StatsFrame")
	local remoteEvent = statsFrame and statsFrame:FindFirstChild("RemoteEvent")
	if remoteEvent and remoteEvent:IsA("RemoteEvent") then
		return remoteEvent
	end
	return nil
end

function StatusSync.BindDodgeWatcher(player, config)
	if StatusSync.KenDodgeWatcherBound or not player then
		return
	end
	StatusSync.KenDodgeWatcherBound = true

	local function isDodgeIncreaseMessage(rawText)
		local low = string.lower(tostring(rawText or ""))
		if low == "" or #low > 90 then
			return false
		end
		if string.find(low, "dodge", 1, true) then
			if string.find(low, "increas", 1, true)
				or string.find(low, "recover", 1, true)
				or string.find(low, "restor", 1, true)
				or string.find(low, "regen", 1, true)
				or string.find(low, "+1", 1, true)
				or string.find(low, "ready", 1, true)
			then
				return true
			end
		end
		if string.find(low, VN_DODGE_NE, 1, true) then
			if string.find(low, VN_DODGE_TANG, 1, true)
				or string.find(low, VN_DODGE_HOI, 1, true)
				or string.find(low, "+1", 1, true)
			then
				return true
			end
		end
		return false
	end

	local function onDodgeSignalText(rawText)
		if not StatusSync.Active or not config.AutoAuraB then
			return
		end
		if not isDodgeIncreaseMessage(rawText) then
			return
		end
		local now = os.clock()
		if (now - (StatusSync.LastDodgeSignalAt or 0)) < 0.8 then
			return
		end
		StatusSync.LastDodgeSignalAt = now

		local char = player.Character
		if not char or not char.Parent then
			return
		end
		-- Never toggle OFF if Ken is genuinely confirmed ON right now or was just confirmed ON < 2s ago
		if StatusSync.IsKenConfirmedOn(player, char) then
			StatusSync.KenIsActive = true
			StatusSync.KenConfirmedLive = true
			StatusSync.KenBroken = false
			StatusSync.KenForceUntil = 0
			return
		end
		if (now - (StatusSync.LastKenSuccessAt or 0)) < 2.0 then
			return
		end

		-- Ken is OFF when "Dodge increased" appeared -> enter mandatory enforcement window until Ken is truly ON
		StatusSync.KenIsActive = false
		StatusSync.KenConfirmedLive = false
		StatusSync.KenBroken = true
		StatusSync.KenFiredThisLife = false
		StatusSync.KenBlindAttempts = 0
		StatusSync.KenForceAttempts = 0
		StatusSync.KenForceUntil = now + 14.0
		StatusSync.KenRetryAfter = now + 0.25
		task.delay(0.30, function()
			if StatusSync.Active and config.AutoAuraB then
				StatusSync.SyncAurasStep(player, config)
			end
		end)
	end

	local function hookTextObj(obj)
		if obj:IsA("TextLabel") or obj:IsA("TextButton") then
			if obj.Visible and obj.Text ~= "" then
				onDodgeSignalText(obj.Text)
			end
			obj:GetPropertyChangedSignal("Text"):Connect(function()
				if obj.Visible then
					onDodgeSignalText(obj.Text)
				end
			end)
			obj:GetPropertyChangedSignal("Visible"):Connect(function()
				if obj.Visible and obj.Text ~= "" then
					onDodgeSignalText(obj.Text)
				end
			end)
		end
	end

	task.spawn(function()
		local pGui = player:FindFirstChild("PlayerGui") or player:WaitForChild("PlayerGui", 5)
		if not pGui or not StatusSync.Active then
			return
		end
		for _, desc in ipairs(pGui:GetDescendants()) do
			if not desc:IsDescendantOf(CoreGui) then
				hookTextObj(desc)
			end
		end
		pGui.DescendantAdded:Connect(function(desc)
			if StatusSync.Active then
				hookTextObj(desc)
			end
		end)
	end)
end

function StatusSync.StartLoops(player, config)
	StatusSync.Active = true
	StatusSync.ResetAuraLocks()
	StatusSync.BindDodgeWatcher(player, config)

	task.spawn(function()
		while StatusSync.Active do
			task.wait(StatusSync.Config.AuraInterval)
			if not StatusSync.Active then
				break
			end
			StatusSync.SyncAurasStep(player, config)
		end
	end)

	task.spawn(function()
		while StatusSync.Active do
			task.wait(StatusSync.Config.AllocateInterval)
			if not StatusSync.Active then
				break
			end
			if config.AutoAllocate and config.SelectedStat and not StatusSync.InvokingStat then
				local pts, keyName = StatusSync.GetAvailablePoints(player)
				if pts <= 0 then
					StatusSync.LastEventInfo = "Stats no points"
				else
					local amt = math.min(pts, StatusSync.Config.AmountPerCall)
					local statsEv = StatusSync.GetStatsRemote(player)
					if statsEv then
						pcall(statsEv.FireServer, statsEv, config.SelectedStat, amt)
						StatusSync.LastEventInfo = string.format("+%d %s [%s]", amt, config.SelectedStat, tostring(keyName))
					else
						local upgradeFn = RemoteResolver.Get("Chest.Remotes.Functions.Upgrade")
						if upgradeFn and upgradeFn:IsA("RemoteFunction") then
							StatusSync.InvokingStat = true
							task.spawn(function()
								pcall(upgradeFn.InvokeServer, upgradeFn, config.SelectedStat, amt)
								StatusSync.LastEventInfo = string.format("+%d %s (Fn)", amt, config.SelectedStat)
								StatusSync.InvokingStat = false
							end)
						end
					end
				end
			end
		end
	end)
end

-- ============================================================================
-- MODULE 5: TeleportManager
-- ============================================================================
local TeleportManager = {
	Config = {
		Speed = 480,
		LongRangeSpeed = 1050,
		LongRangeThreshold = 60,
		ArrivalThreshold = 6,
	},
	State = {
		Active = false,
		Destination = nil,
		Label = "Idle",
		IsResume = false,
		LastPrepareAt = 0,
	},
}

local function notifyTeleportPrepare(pos)
	local prep = RemoteResolver.Get("Chest.Remotes.TeleportPrepare")
	if not prep then
		return
	end
	if prep:IsA("RemoteEvent") then
		pcall(prep.FireServer, prep, pos)
	elseif prep:IsA("RemoteFunction") then
		task.spawn(pcall, prep.InvokeServer, prep, pos)
	end
end

function TeleportManager.InstantToCFrame(root, cf, label)
	if not root or typeof(cf) ~= "CFrame" then
		return false
	end
	local hum = root.Parent and root.Parent:FindFirstChildOfClass("Humanoid")
	if hum and hum.Sit then
		hum.Sit = false
	end
	notifyTeleportPrepare(cf.Position)
	TeleportManager.Cancel()
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.CFrame = cf
	TeleportManager.State.Label = label or "Arrived"
	return true
end

function TeleportManager.ToCFrame(cf, label, isResume)
	if TeleportManager.State.Active and TeleportManager.State.Destination == cf then
		return
	end
	notifyTeleportPrepare(cf.Position)
	TeleportManager.State.Destination = cf
	TeleportManager.State.Active = true
	TeleportManager.State.Label = label or "Target"
	TeleportManager.State.IsResume = isResume == true
end

function TeleportManager.Cancel()
	TeleportManager.State.Active = false
	TeleportManager.State.Destination = nil
	TeleportManager.State.Label = "Idle"
	TeleportManager.State.IsResume = false
end

function TeleportManager.Update(dt, root)
	local state = TeleportManager.State
	if not state.Active or not state.Destination or not root then
		return false
	end

	local hum = root.Parent and root.Parent:FindFirstChildOfClass("Humanoid")
	if hum and hum.Sit then
		hum.Sit = false
	end

	local targetPos = state.Destination.Position
	local delta = targetPos - root.Position
	local dist = delta.Magnitude

	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero

	if dist <= TeleportManager.Config.ArrivalThreshold then
		root.CFrame = state.Destination
		state.Active = false
		state.Destination = nil
		state.Label = "Arrived"
		state.IsResume = false
		return false
	end

	local now = os.clock()
	if dist > 180 and (now - (state.LastPrepareAt or 0)) >= 0.75 then
		state.LastPrepareAt = now
		notifyTeleportPrepare(targetPos)
	end

	local activeSpeed = (dist > TeleportManager.Config.LongRangeThreshold)
		and TeleportManager.Config.LongRangeSpeed
		or TeleportManager.Config.Speed
	local step = math.min(dist, activeSpeed * math.min(dt, 0.05))
	local nextPos = root.Position + delta.Unit * step
	root.CFrame = CFrame.new(nextPos) * state.Destination.Rotation
	return true
end

-- ============================================================================
-- MODULE 6: QuestManager (v5.23 - Zero-Lag Cache + Boss Fallback + Auto NPC Travel)
-- ============================================================================
local QuestManager = {
	State = {
		Loaded = false,
		Records = {},
		LastLoad = 0,
		LastKnownLevel = 1,
		CachedLevelObj = nil,
		LastLevelCheck = -10,
		Stage = "Idle",
		CurrentQuest = nil,
		LastTakenQuest = nil,
		TargetMobName = nil,
		ActiveBoardLevel = nil,
		ActiveIsBoss = false,
		NextTakeAt = 0,
		NextAbandonAt = 0,
		LastStepAt = -10,
		LastStepBlock = false,
		LastDismissAt = -10,
		Taking = false,
		RemoteFails = {},
		Blacklist = {},
		SelectedNpcIndex = 1,
		CachedNpcs = {},
		LastNpcScan = 0,
		CachedGui = {
			QuestFrame = nil,
			Board = nil,
			QuestName = nil,
			QuestCount = nil,
		},
	},
}

function QuestManager.GetPlayerLevel(player)
	local state = QuestManager.State
	local now = os.clock()
	if state.LastKnownLevel > 1 and (now - state.LastLevelCheck) < 1.0 then
		return state.LastKnownLevel
	end
	state.LastLevelCheck = now

	local cachedObj = state.CachedLevelObj
	if cachedObj and cachedObj.Parent then
		local num = tonumber(cachedObj.Value)
		if num and num >= state.LastKnownLevel then
			state.LastKnownLevel = num
		end
		if state.LastKnownLevel > 1 then
			return state.LastKnownLevel
		end
	end

	local bestLvl = 0
	local bestObj = nil
	local statFolders = {}
	for _, fname in ipairs({ "PlayerStats", "leaderstats", "Data" }) do
		local f = player:FindFirstChild(fname)
		if f then table.insert(statFolders, f) end
	end
	for _, folder in ipairs(statFolders) do
		if folder then
			for _, desc in ipairs(folder:GetDescendants()) do
				if desc:IsA("ValueBase") then
					local low = string.lower(desc.Name)
					if low == "level" or low == "lvl" then
						local num = tonumber(desc.Value)
						if num and num > bestLvl then
							bestLvl = num
							bestObj = desc
						end
					end
				end
			end
		end
	end

	for attr, val in pairs(player:GetAttributes()) do
		local low = string.lower(attr)
		if (low == "level" or low == "lvl") and type(val) == "number" and val > bestLvl then
			bestLvl = val
		end
	end

	if bestLvl <= 0 then
		for _, child in ipairs(player:GetChildren()) do
			if not child:IsA("Backpack") and not child:IsA("PlayerGui") and not child:IsA("StarterGear") then
				if child:IsA("ValueBase") then
					local low = string.lower(child.Name)
					if low == "level" or low == "lvl" then
						local num = tonumber(child.Value)
						if num and num > bestLvl then
							bestLvl = num
							bestObj = child
						end
					end
				end
				for _, desc in ipairs(child:GetDescendants()) do
					if desc:IsA("ValueBase") then
						local low = string.lower(desc.Name)
						if low == "level" or low == "lvl" then
							local num = tonumber(desc.Value)
							if num and num > bestLvl then
								bestLvl = num
								bestObj = desc
							end
						end
					end
				end
			end
		end
	end

	if bestObj then
		state.CachedLevelObj = bestObj
	end
	if bestLvl >= state.LastKnownLevel then
		state.LastKnownLevel = bestLvl
	end
	return state.LastKnownLevel
end

local function isNonMobQuest(questName, mobName)
	local qLow = string.lower(tostring(questName or ""))
	local mLow = string.lower(tostring(mobName or ""))
	if qLow == "" or mLow == "" then
		return true
	end
	if string.find(qLow, "find ", 1, true)
		or string.find(qLow, "deliver", 1, true)
		or string.find(qLow, "collect", 1, true)
		or string.find(qLow, "daily", 1, true)
	then
		return true
	end
	return false
end

function QuestManager.LoadFromModule()
	local now = os.clock()
	if QuestManager.State.Loaded and (now - QuestManager.State.LastLoad) < 60 and #QuestManager.State.Records > 0 then
		return QuestManager.State.Records
	end
	QuestManager.State.LastLoad = now

	local modInst = RemoteResolver.Get("Chest.Modules.QuestManager")
	if not modInst or not modInst:IsA("ModuleScript") then
		return QuestManager.State.Records
	end

	local ok, data = pcall(require, modInst)
	if not ok or type(data) ~= "table" then
		return QuestManager.State.Records
	end

	local parsed = {}
	for key, entry in pairs(data) do
		if type(entry) == "table" then
			local qName = (type(entry.Name) == "string" and entry.Name) or (type(key) == "string" and key) or nil
			local mobName = type(entry.Mob) == "string" and entry.Mob or nil
			local reqLvl = tonumber(entry.Level)
			local isDaily = entry.DailyQuest == true
			local isOneTime = entry.OneTimeQuest == true
			local isSpecial = entry.SpecialQuest == true
			local amt = tonumber(entry.Ammount) or tonumber(entry.Amount) or 1
			local isBoss = (amt <= 1) or (entry.Boss == true)

			if qName and mobName and reqLvl and not isDaily and not isOneTime and not isSpecial and not isNonMobQuest(qName, mobName) then
				local qPos = nil
				if typeof(entry.CFrame) == "CFrame" then
					qPos = entry.CFrame.Position
				elseif typeof(entry.Position) == "Vector3" then
					qPos = entry.Position
				end
				table.insert(parsed, {
					QuestName = qName,
					MobName = mobName,
					Level = reqLvl,
					Amount = amt,
					IsBoss = isBoss,
					Position = qPos,
				})
			end
		end
	end

	table.sort(parsed, function(a, b)
		if a.Level == b.Level then
			if a.IsBoss ~= b.IsBoss then
				return not a.IsBoss
			end
			return a.QuestName < b.QuestName
		end
		return a.Level < b.Level
	end)

	QuestManager.State.Records = parsed
	QuestManager.State.Loaded = true
	return parsed
end

function QuestManager.SelectBestQuest(playerLevel)
	local records = QuestManager.LoadFromModule()
	local now = os.clock()
	local best = nil

	for _, rec in ipairs(records) do
		if rec.Level <= playerLevel then
			local blockedUntil = QuestManager.State.Blacklist[rec.QuestName]
			if not blockedUntil or now >= blockedUntil then
				best = rec
			end
		else
			break
		end
	end

	return best
end

function QuestManager.GetNpcCFrame(npc)
	if not npc then
		return nil
	end
	if npc.Root and npc.Root.Parent then
		return npc.Root.CFrame
	end
	if npc.Model and npc.Model.Parent then
		local ok, cf = pcall(npc.Model.GetPivot, npc.Model)
		if ok and typeof(cf) == "CFrame" and cf.Position.Magnitude > 5 then
			return cf
		end
	end
	return npc.CachedCFrame
end

function QuestManager.ScanNpcs()
	local now = os.clock()
	if #QuestManager.State.CachedNpcs > 0 and (now - QuestManager.State.LastNpcScan) < 25 then
		return QuestManager.State.CachedNpcs
	end
	QuestManager.State.LastNpcScan = now

	local list = {}
	local seenNames = {}
	local function checkNpcObj(obj)
		if obj:IsA("Model") then
			local low = string.lower(obj.Name)
			local isIgnored = string.find(low, "daily", 1, true) ~= nil or string.find(low, "find", 1, true) ~= nil
			local isQuest = (not isIgnored) and (string.find(low, "quest", 1, true) ~= nil)
			if isQuest and not seenNames[obj.Name] then
				local rootPart = obj:FindFirstChild("HumanoidRootPart") or obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart")
				local cf = rootPart and rootPart.CFrame or nil
				if not cf then
					local ok, piv = pcall(obj.GetPivot, obj)
					if ok and typeof(piv) == "CFrame" and piv.Position.Magnitude > 5 then
						cf = piv
					end
				end
				if cf then
					seenNames[obj.Name] = true
					local lvlMin = tonumber(obj:GetAttribute("LevelMin")) or tonumber(obj:GetAttribute("Level")) or tonumber(string.match(obj.Name, "(%d+)")) or 0
					local lvlMax = tonumber(obj:GetAttribute("LevelMax")) or 99999
					table.insert(list, {
						Model = obj,
						Name = obj.Name,
						Root = rootPart,
						CachedCFrame = cf,
						Level = lvlMin,
						LevelMax = lvlMax,
					})
				end
			end
		end
	end

	local containers = {}
	local wsNpc = workspace:FindFirstChild("AllNPC")
	if wsNpc then table.insert(containers, wsNpc) end
	local rsAllNpc = ReplicatedStorage:FindFirstChild("AllNPC")
	if rsAllNpc then table.insert(containers, rsAllNpc) end
	local rsNpc = ReplicatedStorage:FindFirstChild("NPC")
	if rsNpc then table.insert(containers, rsNpc) end
	local scannedAny = false
	for _, container in ipairs(containers) do
		if container then
			scannedAny = true
			for _, obj in ipairs(container:GetChildren()) do
				checkNpcObj(obj)
				if obj:IsA("Folder") then
					for _, sub in ipairs(obj:GetChildren()) do
						checkNpcObj(sub)
					end
				end
			end
		end
	end
	if not scannedAny then
		for _, obj in ipairs(workspace:GetChildren()) do
			checkNpcObj(obj)
		end
	end

	table.sort(list, function(a, b)
		return a.Level < b.Level
	end)
	QuestManager.State.CachedNpcs = list
	return list
end

function QuestManager.FindNpcForQuest(questRec, playerLevel)
	local list = QuestManager.ScanNpcs()
	if #list == 0 then
		return nil
	end
	local targetLvl = (questRec and questRec.Level) or playerLevel or 0
	local bestNpc = nil
	local bestDiff = math.huge
	for _, npc in ipairs(list) do
		local cf = QuestManager.GetNpcCFrame(npc)
		if cf and npc.Level > 0 then
			local diff = math.abs(npc.Level - targetLvl)
			if npc.Level <= targetLvl and targetLvl <= npc.LevelMax and diff <= 75 then
				if diff < bestDiff then
					bestDiff = diff
					bestNpc = npc
				end
			end
		end
	end
	if not bestNpc then
		for _, npc in ipairs(list) do
			local cf = QuestManager.GetNpcCFrame(npc)
			if cf and npc.Level > 0 then
				local diff = math.abs(npc.Level - targetLvl)
				if diff <= 75 and diff < bestDiff then
					bestDiff = diff
					bestNpc = npc
				end
			end
		end
	end
	return bestNpc
end

function QuestManager.DismissNpcDialogue(player, force)
	local now = os.clock()
	if not force and (now - QuestManager.State.LastDismissAt) < 2.5 then
		return
	end
	QuestManager.State.LastDismissAt = now

	local pGui = player:FindFirstChild("PlayerGui")
	if not pGui then
		return
	end
	for _, gui in ipairs(pGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name ~= "NavControllerGui" and gui.Enabled then
			local lowName = string.lower(gui.Name)
			if string.find(lowName, "dialogue", 1, true) or string.find(lowName, "dialog", 1, true) or string.find(lowName, "npc", 1, true) then
				gui.Enabled = false
			else
				for _, child in ipairs(gui:GetChildren()) do
					if child:IsA("GuiObject") and child.Visible and child.Name ~= "QuestFrame" and child.Name ~= "QuestBoard" then
						local dLow = string.lower(child.Name)
						if string.find(dLow, "dialogue", 1, true) or string.find(dLow, "dialog", 1, true) or string.find(dLow, "questgiver", 1, true) then
							child.Visible = false
						end
					end
				end
			end
		end
	end
end

function QuestManager.HasActiveQuestGui(player)
	local cache = QuestManager.State.CachedGui
	local questFrame = cache.QuestFrame
	if not questFrame or not questFrame.Parent then
		local pGui = player:FindFirstChild("PlayerGui")
		local mainGui = pGui and pGui:FindFirstChild("MainGui")
		questFrame = mainGui and mainGui:FindFirstChild("QuestFrame")
		cache.QuestFrame = questFrame
		cache.Board = nil
		cache.QuestName = nil
		cache.QuestCount = nil
	end
	if not questFrame or not questFrame:IsA("GuiObject") then
		return false, nil, nil, nil
	end

	local board = cache.Board
	if not board or not board.Parent then
		board = questFrame:FindFirstChild("QuestBoard", true)
		cache.Board = board
		local textFrame = board and board:FindFirstChild("TextFrame")
		cache.QuestName = textFrame and textFrame:FindFirstChild("QuestName")
		cache.QuestCount = textFrame and textFrame:FindFirstChild("QuestCount")
	end

	local visible = questFrame.Visible and (board == nil or board.Visible)
	if not visible then
		return false, nil, nil, nil
	end

	local qNameLbl = cache.QuestName
	local qCountLbl = cache.QuestCount
	local nameText = (qNameLbl and qNameLbl:IsA("TextLabel") and qNameLbl.Text) or ""
	local countText = (qCountLbl and qCountLbl:IsA("TextLabel") and qCountLbl.Text) or ""

	if nameText == "" or nameText == "????" or string.find(countText, "?", 1, true) then
		return false, nil, nil, nil
	end

	local curNum, maxNum = string.match(countText, "(%d+)%s*/%s*(%d+)")
	if curNum and maxNum and tonumber(curNum) >= tonumber(maxNum) then
		return false, nil, nil, nil
	end

	local boardLvl = tonumber(string.match(nameText, "%[%D*(%d+)%D*%]"))
	if not boardLvl and board then
		for _, sub in ipairs(board:GetDescendants()) do
			if sub:IsA("TextLabel") and sub.Visible then
				local found = tonumber(string.match(sub.Text, "%[%D*(%d+)%D*%]")) or tonumber(string.match(sub.Text, "[Ll][Vv]%.?%s*(%d+)"))
				if found then
					boardLvl = found
					break
				end
			end
		end
	end

	return true, nameText, boardLvl, tonumber(maxNum)
end

function QuestManager.AbandonActiveQuest(player)
	local now = os.clock()
	if now < QuestManager.State.NextAbandonAt then
		return
	end
	QuestManager.State.NextAbandonAt = now + 1.2
	QuestManager.State.Stage = "AbandonOldQuest"

	task.spawn(function()
		local qRemote = RemoteResolver.Get("Chest.Remotes.Functions.Quest")
		if qRemote and qRemote:IsA("RemoteFunction") then
			pcall(qRemote.InvokeServer, qRemote, "abandon")
			pcall(qRemote.InvokeServer, qRemote, "cancel")
		end

		local pGui = player:FindFirstChild("PlayerGui")
		local mainGui = pGui and pGui:FindFirstChild("MainGui")
		local questFrame = mainGui and mainGui:FindFirstChild("QuestFrame")
		local board = questFrame and questFrame:FindFirstChild("QuestBoard", true)
		if board then
			for _, desc in ipairs(board:GetDescendants()) do
				if desc:IsA("TextButton") or desc:IsA("ImageButton") then
					local low = string.lower(desc.Name)
					local txt = desc:IsA("TextButton") and string.upper(string.gsub(desc.Text, "%s+", "")) or ""
					if txt == "X" or string.find(low, "close", 1, true) or string.find(low, "cancel", 1, true) or string.find(low, "abandon", 1, true) then
						if type(firesignal) == "function" then
							pcall(firesignal, desc.Activated)
							pcall(firesignal, desc.MouseButton1Click)
						end
					end
				end
			end
		end
	end)
end

function QuestManager.MatchQuestFromBoardText(boardText, boardLvl, maxCount)
	local cleanBoard = string.lower(string.gsub(tostring(boardText or ""), "%s*%[.-%]", ""))
	cleanBoard = string.gsub(cleanBoard, "^%s*(.-)%s*$", "%1")
	local records = QuestManager.LoadFromModule()

	if cleanBoard ~= "" then
		local normBoard = normalizeKey(cleanBoard)
		for _, rec in ipairs(records) do
			local cleanMob = string.lower(string.gsub(rec.MobName, "%s*%[.-%]", ""))
			cleanMob = string.gsub(cleanMob, "^%s*(.-)%s*$", "%1")
			local cleanQ = string.lower(string.gsub(rec.QuestName, "%s*%[.-%]", ""))
			cleanQ = string.gsub(cleanQ, "^%s*(.-)%s*$", "%1")
			if cleanMob == cleanBoard
				or cleanQ == cleanBoard
				or (normBoard ~= "" and (normalizeKey(cleanMob) == normBoard or normalizeKey(cleanQ) == normBoard))
			then
				return rec
			end
		end
	end

	local lastTaken = QuestManager.State.LastTakenQuest
	if lastTaken and boardLvl then
		local lastMobLvl = tonumber(string.match(tostring(lastTaken.MobName or ""), "%[%D*(%d+)%D*%]"))
		if lastTaken.Level == boardLvl or lastMobLvl == boardLvl then
			if not maxCount or lastTaken.Amount == maxCount then
				return lastTaken
			end
		end
	end

	if boardLvl then
		local fallback = nil
		for _, rec in ipairs(records) do
			local recMobLvl = tonumber(string.match(tostring(rec.MobName or ""), "%[%D*(%d+)%D*%]"))
			if rec.Level == boardLvl or recMobLvl == boardLvl then
				if maxCount and rec.Amount == maxCount then
					return rec
				end
				fallback = fallback or rec
			end
		end
		if fallback then
			return fallback
		end
	end

	return nil
end

function QuestManager.TriggerTakeAsync(player, candidate)
	if QuestManager.State.Taking then
		return
	end
	local now = os.clock()
	if now < QuestManager.State.NextTakeAt then
		return
	end
	QuestManager.State.NextTakeAt = now + 0.5
	QuestManager.State.Taking = true
	QuestManager.State.Stage = "RemoteTakeQuest"

	task.spawn(function()
		local qRemote = RemoteResolver.Get("Chest.Remotes.Functions.Quest")
		if qRemote and qRemote:IsA("RemoteFunction") then
			pcall(qRemote.InvokeServer, qRemote, "take", candidate.QuestName)
		end

		task.wait(0.18)
		QuestManager.DismissNpcDialogue(player, true)
		local active = QuestManager.HasActiveQuestGui(player)
		if active then
			QuestManager.State.CurrentQuest = candidate
			QuestManager.State.LastTakenQuest = candidate
			QuestManager.State.TargetMobName = candidate.MobName
			QuestManager.State.ActiveIsBoss = candidate.IsBoss == true
			QuestManager.State.RemoteFails[candidate.QuestName] = 0
			QuestManager.State.Stage = "QuestReady"
		else
			local fails = (QuestManager.State.RemoteFails[candidate.QuestName] or 0) + 1
			QuestManager.State.RemoteFails[candidate.QuestName] = fails
			if fails >= 2 then
				QuestManager.State.Blacklist[candidate.QuestName] = os.clock() + 20
				QuestManager.State.RemoteFails[candidate.QuestName] = 0
			end
			QuestManager.State.Stage = "RetryTake"
		end
		QuestManager.State.Taking = false
	end)
end

function QuestManager.Step(player, root, autoAbandonOutdated, nav)
	local state = QuestManager.State
	local now = os.clock()
	if (now - state.LastStepAt) < 0.25 then
		return state.LastStepBlock, state.TargetMobName
	end
	state.LastStepAt = now

	local level = QuestManager.GetPlayerLevel(player)
	QuestManager.DismissNpcDialogue(player, false)

	local bestCandidate = QuestManager.SelectBestQuest(level)
	local hasActive, activeBoardText, boardLvl, maxCount = QuestManager.HasActiveQuestGui(player)

	if hasActive then
		local matched = QuestManager.MatchQuestFromBoardText(activeBoardText, boardLvl, maxCount)
		local activeLvl = (matched and matched.Level) or boardLvl
		local activeIsBoss = (matched and matched.IsBoss) or (maxCount == 1)
		state.ActiveIsBoss = activeIsBoss
		state.ActiveBoardLevel = boardLvl or (matched and tonumber(string.match(tostring(matched.MobName or ""), "%[%D*(%d+)%D*%]"))) or activeLvl

		local isOutdated = false
		if autoAbandonOutdated and bestCandidate and activeLvl then
			if activeLvl < bestCandidate.Level then
				isOutdated = true
			end
		elseif autoAbandonOutdated and bestCandidate and not matched and maxCount == 1 and (not boardLvl or boardLvl < bestCandidate.Level) then
			isOutdated = true
		end

		if isOutdated then
			state.CurrentQuest = nil
			state.ActiveIsBoss = false
			state.TargetMobName = bestCandidate and bestCandidate.MobName or nil
			QuestManager.AbandonActiveQuest(player)
			state.LastStepBlock = false
			return false, state.TargetMobName
		end

		state.CurrentQuest = matched
		if matched then
			state.TargetMobName = matched.MobName
		else
			state.TargetMobName = string.gsub(tostring(activeBoardText or ""), "%s*%[.-%]", "")
		end
		state.LastStepBlock = false
		return false, state.TargetMobName
	else
		state.CurrentQuest = nil
		state.ActiveIsBoss = false
		state.ActiveBoardLevel = bestCandidate and (tonumber(string.match(tostring(bestCandidate.MobName or ""), "%[%D*(%d+)%D*%]")) or bestCandidate.Level) or nil
		state.TargetMobName = bestCandidate and bestCandidate.MobName or nil
	end

	if not bestCandidate then
		table.clear(state.Blacklist)
		bestCandidate = QuestManager.SelectBestQuest(level)
		state.TargetMobName = bestCandidate and bestCandidate.MobName or nil
	end
	if not bestCandidate then
		state.Stage = "WaitQuest (Lv." .. tostring(level) .. ")"
		state.LastStepBlock = true
		return true, nil
	end

	QuestManager.TriggerTakeAsync(player, bestCandidate)
	state.LastStepBlock = false
	return false, bestCandidate.MobName
end

-- ============================================================================
-- MODULE 7: RaidController (v5.42 - Safe High Ranged Combat + Low-HP <30%/50% Retreat + Configurable Safe Height)
-- ============================================================================
local DEFAULT_RAID_PORTAL_CFRAME = CFrame.new(10964, 133, 1257)
local RAID_DIFFICULTIES = { "Easy", "Normal", "Hard" }

local RaidController = {
	Config = {
		Enabled = false,
		Difficulty = "Normal",
		VoteInterval = 0.8,
		SafeLeechMode = false,
		SafeHeight = 80,
		LowHpRetreatPercent = 0.30,
		LowHpRecoverPercent = 0.50,
		ArenaRadius = 2500,
		ArenaMinY = 2500,
		LobbyArrivalDist = 8,
		HopInterval = 0.25,
	},
	State = {
		Status = "IDLE",
		InArena = false,
		LowHpRetreating = false,
		CompletedCount = 0,
		FailedCount = 0,
		CurrentTarget = nil,
		CurrentTargetName = "none",
		HitCurrentTarget = false,
		ArenaMobCount = 0,
		HopIndex = 1,
		HopTimer = 0,
		LastArenaAnchor = nil,
		CachedArenaFolder = nil,
		CachedArenaMobs = {},
		LastArenaScan = 0,
		LastBroadScan = 0,
		LobbyCooldownUntil = 0,
		ForcePortalUntil = 0,
		LastWinScan = 0,
		NextTpAt = 0,
		NextVoteAt = 0,
		Voting = false,
		VotingStartedAt = 0,
		VoteCount = 0,
		DiedThisRun = false,
		SawEnemiesThisRun = false,
	},
}

local VICTORY_PATTERNS = {
	"victory",
	"raid complete",
	"raid cleared",
	"raid finished",
	"dungeon complete",
	"dungeon cleared",
	"dungeon finished",
	"you win",
	"you won",
	"congratulation",
	"all waves cleared",
	"all waves completed",
	"teleporting back",
	"teleporting in",
	"teleport in",
	"returning to",
	"back to lobby",
	"back to island",
	"leaving in",
	"leave in",
}

local function isGuiVisible(obj)
	local current = obj
	while current do
		if current:IsA("ScreenGui") then
			return current.Enabled
		end
		if current:IsA("GuiObject") and not current.Visible then
			return false
		end
		current = current.Parent
	end
	return false
end

function RaidController.IsInDungeonArena(root)
	if not root then
		return false
	end
	return root.Position.Y >= RaidController.Config.ArenaMinY
end

function RaidController.GetLobbyTarget()
	return DEFAULT_RAID_PORTAL_CFRAME, "Portal (10964,133,1257)"
end

function RaidController.TryVoteDifficulty()
	local state = RaidController.State
	local cfg = RaidController.Config
	local now = os.clock()

	if now < state.NextVoteAt then
		return false
	end
	if state.Voting and (now - state.VotingStartedAt) < 2.5 then
		return false
	end

	local remote = RemoteResolver.Get("Chest.Remotes.Functions.SelectDungeon")
	if not remote or not remote:IsA("RemoteFunction") then
		return false
	end

	state.Voting = true
	state.VotingStartedAt = now
	state.NextVoteAt = now + cfg.VoteInterval
	local diff = tostring(cfg.Difficulty or "Normal")

	task.spawn(function()
		local ok = pcall(remote.InvokeServer, remote, diff)
		if ok then
			state.VoteCount = state.VoteCount + 1
		end
		state.Voting = false
	end)

	return true
end

function RaidController.DetectRaidComplete(player)
	local pGui = player and player:FindFirstChild("PlayerGui")
	if not pGui then
		return false, nil
	end

	local function scanVisible(parent)
		for _, child in ipairs(parent:GetChildren()) do
			if child:IsA("GuiObject") and child.Visible then
				if child:IsA("TextLabel") or child:IsA("TextButton") then
					local rawText = tostring(child.Text or "")
					if rawText ~= "" and #rawText <= 120 then
						local low = string.lower(rawText)
						local isMidWave = (string.find(low, "wave%s*%d+") ~= nil or string.find(low, "floor%s*%d+") ~= nil)
							and string.find(low, "all wave", 1, true) == nil
							and string.find(low, "final", 1, true) == nil
						if not isMidWave then
							for _, pat in ipairs(VICTORY_PATTERNS) do
								if string.find(low, pat, 1, true) then
									return true, pat
								end
							end
						end
					end
				end
				local hit, pat = scanVisible(child)
				if hit then
					return true, pat
				end
			end
		end
		return false, nil
	end

	for _, gui in ipairs(pGui:GetChildren()) do
		if gui:IsA("ScreenGui") and gui.Name ~= "NavControllerGui" and gui.Enabled then
			local hit, pat = scanVisible(gui)
			if hit then
				return true, pat
			end
		end
	end

	return false, nil
end

local IGNORED_WORKSPACE_FOLDERS = {
	map = true,
	effects = true,
	effect = true,
	ignore = true,
	sea = true,
	islands = true,
	island = true,
	allnpc = true,
	lighting = true,
}

-- Full Arena Mob Collector (Throttled + Fast Folder Scan, Zero 60 FPS GetDescendants)
function RaidController.GetArenaMobs(nav, root)
	if not root then
		return {}
	end
	local cfg = RaidController.Config
	local state = RaidController.State
	local now = os.clock()

	if (now - (state.LastArenaScan or 0)) < 0.16 and state.CachedArenaMobs then
		local alive = {}
		for _, entry in ipairs(state.CachedArenaMobs) do
			if nav:IsValidNpc(entry.Model) then
				local mRoot = entry.Model.HumanoidRootPart
				entry.Pos = mRoot.Position
				entry.Dist = (mRoot.Position - root.Position).Magnitude
				table.insert(alive, entry)
			end
		end
		if #alive > 0 then
			state.CachedArenaMobs = alive
			return alive
		end
	end
	state.LastArenaScan = now

	local list = {}
	local seen = {}
	local minMobY = cfg.ArenaMinY - 150

	local function tryAdd(model)
		if seen[model] or not nav:IsValidNpc(model) then
			return
		end
		seen[model] = true
		local mRoot = model.HumanoidRootPart
		if mRoot.Position.Y >= minMobY then
			local dist = (mRoot.Position - root.Position).Magnitude
			local horizDist = Vector3.new(mRoot.Position.X - root.Position.X, 0, mRoot.Position.Z - root.Position.Z).Magnitude
			if dist <= cfg.ArenaRadius or horizDist <= cfg.ArenaRadius then
				table.insert(list, {
					Model = model,
					Dist = dist,
					Pos = mRoot.Position,
					Id = model:GetDebugId(),
				})
			end
		end
	end

	local function scanContainerShallow(container)
		if not container or not container.Parent then
			return
		end
		for _, obj in ipairs(container:GetChildren()) do
			if obj:IsA("Model") then
				tryAdd(obj)
			elseif obj:IsA("Folder") then
				for _, sub in ipairs(obj:GetChildren()) do
					if sub:IsA("Model") then
						tryAdd(sub)
					end
				end
			end
		end
	end

	local monsterRoot = workspace:FindFirstChild("Monster")
	if monsterRoot then
		scanContainerShallow(monsterRoot)
	end

	local folder = nav.Config.WorkspaceFolder
	if not folder or not folder.Parent then
		folder = nav:GetDefaultFolder()
		nav.Config.WorkspaceFolder = folder
	end
	if folder and folder.Parent and (not monsterRoot or not folder:IsDescendantOf(monsterRoot)) then
		scanContainerShallow(folder)
	end

	if #list == 0 and state.CachedArenaFolder and state.CachedArenaFolder.Parent then
		scanContainerShallow(state.CachedArenaFolder)
	end

	if #list == 0 then
		if (now - state.LastBroadScan) >= 0.7 then
			state.LastBroadScan = now
			for _, obj in ipairs(workspace:GetChildren()) do
				if obj ~= monsterRoot and not IGNORED_WORKSPACE_FOLDERS[string.lower(obj.Name)] then
					if obj:IsA("Model") then
						tryAdd(obj)
					elseif obj:IsA("Folder") then
						local before = #list
						scanContainerShallow(obj)
						if #list > before then
							state.CachedArenaFolder = obj
						end
					end
				end
			end
		end
	end

	table.sort(list, function(a, b)
		return a.Id < b.Id
	end)

	state.CachedArenaMobs = list
	return list
end

function RaidController.Step(nav, dt, character, root)
	local state = RaidController.State
	local cfg = RaidController.Config
	local hum = character and character:FindFirstChildOfClass("Humanoid")

	if not hum or hum.Health <= 0 then
		if state.InArena and not state.DiedThisRun then
			state.DiedThisRun = true
			state.FailedCount = state.FailedCount + 1
		end
		TeleportManager.Cancel()
		HitboxExpander.RestoreAll()
		state.LowHpRetreating = false
		state.Status = "DEAD (Waiting End)"
		state.CurrentTarget = nil
		state.CurrentTargetName = "none"
		state.HitCurrentTarget = false
		state.ArenaMobCount = 0
		return
	end

	if hum.Sit then
		hum.Sit = false
	end

	local inArena = RaidController.IsInDungeonArena(root)

	if not state.InArena and inArena then
		state.LowHpRetreating = false
		state.NextVoteAt = 0
		state.Voting = false
		state.ForcePortalUntil = 0
		state.CurrentTarget = nil
		state.HitCurrentTarget = false
		state.HopIndex = 1
		state.HopTimer = 0
	end

	if state.InArena and not inArena then
		local won = (not state.DiedThisRun and state.SawEnemiesThisRun)
		if won then
			state.CompletedCount = state.CompletedCount + 1
		end
		state.InArena = false
		state.LowHpRetreating = false
		state.DiedThisRun = false
		state.SawEnemiesThisRun = false
		state.LastArenaAnchor = nil
		state.CachedArenaFolder = nil
		state.CurrentTarget = nil
		state.HitCurrentTarget = false
		state.HopIndex = 1
		state.HopTimer = 0
		state.NextTpAt = 0
		state.NextVoteAt = 0
		state.VoteCount = 0
		state.LobbyCooldownUntil = os.clock() + 0.25
		HitboxExpander.RestoreAll()
		nav:RestoreCollisions()
		state.Status = won and "WIN -> PORTAL" or "LOBBY -> PORTAL"
		return
	end
	state.InArena = inArena

	if not inArena then
		state.LowHpRetreating = false
		state.CurrentTarget = nil
		state.CurrentTargetName = "none"
		state.HitCurrentTarget = false
		state.ArenaMobCount = 0
		HitboxExpander.RestoreAll()

		if os.clock() < state.LobbyCooldownUntil then
			nav:RestoreCollisions()
			state.Status = "LOBBY (Wait Reset)"
			return
		end

		local lobbyCf, lobbyLabel = RaidController.GetLobbyTarget()
		local distToLobby = (lobbyCf.Position - root.Position).Magnitude
		if distToLobby > cfg.LobbyArrivalDist then
			state.Status = "INSTANT TP -> " .. lobbyLabel
			local now = os.clock()
			local tpCd = (now < state.ForcePortalUntil) and 0.08 or 0.3
			if now >= state.NextTpAt then
				state.NextTpAt = now + tpCd
				TeleportManager.InstantToCFrame(root, lobbyCf, lobbyLabel)
			end
			return
		else
			nav:RestoreCollisions()
			if root.Position.Y < (lobbyCf.Position.Y - 4) then
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
				root.CFrame = lobbyCf
			end

			RaidController.TryVoteDifficulty()
			state.Status = "PORTAL (Vote: " .. cfg.Difficulty .. ")"
		end
		return
	end

	if TeleportManager.State.Active then
		TeleportManager.Cancel()
	end

	local maxHp = hum.MaxHealth
	local hpRatio = (maxHp > 0) and (hum.Health / maxHp) or 1
	local retreatThreshold = cfg.LowHpRetreatPercent or 0.30
	local recoverThreshold = cfg.LowHpRecoverPercent or 0.50
	if hpRatio <= retreatThreshold then
		if not state.LowHpRetreating then
			state.LowHpRetreating = true
			ActionDispatcher.ClearAimLock()
		end
	elseif state.LowHpRetreating and hpRatio >= recoverThreshold then
		state.LowHpRetreating = false
	end

	local safeY = math.clamp(tonumber(cfg.SafeHeight) or 80, 40, 200)
	local isSafeHover = cfg.SafeLeechMode or state.LowHpRetreating

	local mobs = RaidController.GetArenaMobs(nav, root)
	state.ArenaMobCount = #mobs

	if #mobs > 0 then
		local now = os.clock()
		state.SawEnemiesThisRun = true

		local hoverY = isSafeHover and safeY or nav.Config.HeightOffset

		local isCastingSkill = ActionDispatcher.State.SkillBusy
			or (now < ActionDispatcher.State.AimLockUntil)
			or (now < ActionDispatcher.State.LockTargetUntil)
		local targetLocked = isCastingSkill
			and state.CurrentTarget ~= nil
			and nav:IsValidNpc(state.CurrentTarget)

		local chosen = nil
		if targetLocked then
			chosen = state.CurrentTarget
			for idx, entry in ipairs(mobs) do
				if entry.Model == chosen then
					state.HopIndex = idx
					break
				end
			end
		else
			if #mobs == 1 then
				state.HopIndex = 1
				state.HopTimer = 0
			else
				if state.HopIndex > #mobs then
					state.HopIndex = 1
					state.HopTimer = 0
					state.HitCurrentTarget = false
				end

				local currentSlotModel = mobs[state.HopIndex].Model
				local currentDiedOrChanged = (state.CurrentTarget ~= nil and state.CurrentTarget ~= currentSlotModel)
					or (state.CurrentTarget ~= nil and not nav:IsValidNpc(state.CurrentTarget))

				if currentDiedOrChanged then
					state.HopTimer = 0
					state.HitCurrentTarget = false
				else
					state.HopTimer = state.HopTimer + dt
					local readyToAdvance = (state.HopTimer >= cfg.HopInterval)
						and (state.HitCurrentTarget or state.HopTimer >= 0.35)

					if readyToAdvance then
						state.HopTimer = 0
						state.HopIndex = (state.HopIndex % #mobs) + 1
						state.HitCurrentTarget = false
					end
				end
			end
			chosen = mobs[state.HopIndex].Model
		end

		if chosen ~= state.CurrentTarget then
			state.CurrentTarget = chosen
			state.HitCurrentTarget = false
		end

		local tRoot = chosen.HumanoidRootPart
		state.CurrentTargetName = chosen.Name
		state.LastArenaAnchor = tRoot.Position

		HitboxExpander.Apply(mobs, true, nav.Config.HitboxSize)

		local hoverPos
		if isSafeHover then
			local maxMobY = tRoot.Position.Y
			for _, entry in ipairs(mobs) do
				if entry.Pos and entry.Pos.Y > maxMobY then
					maxMobY = entry.Pos.Y
				end
			end
			hoverPos = Vector3.new(tRoot.Position.X, maxMobY + safeY, tRoot.Position.Z)
		else
			hoverPos = tRoot.Position + Vector3.new(0, hoverY, 0)
		end

		local goal
		if isCastingSkill and (tRoot.Position - hoverPos).Magnitude > 0.05 then
			goal = CFrame.lookAt(hoverPos, tRoot.Position)
		else
			goal = CFrame.new(hoverPos) * CFrame.Angles(math.rad(-90), 0, 0)
		end

		local distToGoal = (goal.Position - root.Position).Magnitude
		local snapDist = isSafeHover and 12 or 35
		if distToGoal > snapDist or (isSafeHover and root.Position.Y < (hoverPos.Y - 6)) then
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			root.CFrame = goal
		else
			local alpha = 1 - (1 - math.clamp(nav.Config.SmoothAlpha, 0.01, 1)) ^ (dt * 60)
			root.CFrame = root.CFrame:Lerp(goal, math.clamp(alpha, 0, 1))
		end

		local dist = (tRoot.Position - root.Position).Magnitude
		local expectedHoverDist = (hoverPos - tRoot.Position).Magnitude
		local attackReach = math.max(nav.Config.AttackRange, expectedHoverDist + 24)
		nav.State.Distance = dist
		nav.State.CandidateCount = #mobs
		nav.State.HopIndex = state.HopIndex

		if state.LowHpRetreating and not cfg.SafeLeechMode then
			state.Status = string.format("LOW HP %d%% -> SAFE ATK (%d)", math.floor(hpRatio * 100 + 0.5), safeY)
		elseif cfg.SafeLeechMode then
			state.Status = isCastingSkill
				and ("SAFE AIM-LOCK (" .. tostring(safeY) .. ")")
				or ("SAFE ATK (" .. tostring(safeY) .. ")")
		else
			if isCastingSkill then
				state.Status = "COMBAT (Skill AIM-LOCK)"
			elseif not state.HitCurrentTarget and #mobs > 1 then
				state.Status = "COMBAT (Hit->Hop)"
			else
				state.Status = "COMBAT (Instant TP)"
			end
		end

		if dist <= attackReach then
			local fired = ActionDispatcher.StepAction(
				nav.LocalPlayer,
				character,
				tRoot.Position,
				true,
				nav.Config.CycleAbilities,
				true,
				root.Position,
				tRoot
			)
			if fired then
				state.HitCurrentTarget = true
			end
		end
	else
		HitboxExpander.RestoreAll()
		state.CurrentTarget = nil
		state.CurrentTargetName = "none"
		state.HitCurrentTarget = false
		nav.State.CandidateCount = 0
		nav.State.Distance = 0

		if not state.SawEnemiesThisRun then
			RaidController.TryVoteDifficulty()
			state.Status = "ARENA (Voting: " .. cfg.Difficulty .. ")"
		else
			local shouldEarlyExit = false
			local now = os.clock()
			if (now - state.LastWinScan) >= 0.6 then
				state.LastWinScan = now
				if RaidController.DetectRaidComplete(nav.LocalPlayer) then
					shouldEarlyExit = true
				end
			end

			if shouldEarlyExit then
				state.CompletedCount = state.CompletedCount + 1
				state.InArena = false
				state.LowHpRetreating = false
				state.DiedThisRun = false
				state.SawEnemiesThisRun = false
				state.LastArenaAnchor = nil
				state.CachedArenaFolder = nil
				state.CurrentTarget = nil
				state.HitCurrentTarget = false
				state.HopIndex = 1
				state.HopTimer = 0
				state.VoteCount = 0
				state.NextVoteAt = 0
				state.NextTpAt = 0
				state.LobbyCooldownUntil = 0
				state.ForcePortalUntil = os.clock() + 12
				HitboxExpander.RestoreAll()
				nav:RestoreCollisions()

				local lobbyCf, lobbyLabel = RaidController.GetLobbyTarget()
				TeleportManager.InstantToCFrame(root, lobbyCf, lobbyLabel)
				state.Status = "WIN -> INSTANT PORTAL"
				return
			end

			state.Status = state.LowHpRetreating
				and string.format("HEAL WAIT %d%% (Safe %d)", math.floor(hpRatio * 100 + 0.5), safeY)
				or "WAITING_WAVE / FLOOR"
		end

		if not state.LastArenaAnchor then
			state.LastArenaAnchor = root.Position
		end

		local safeGoal = CFrame.new(state.LastArenaAnchor)
			* CFrame.new(0, safeY, 0)
			* CFrame.Angles(math.rad(-90), 0, 0)
		local distToSafe = (safeGoal.Position - root.Position).Magnitude
		if distToSafe > 35 then
			local step = math.min(distToSafe, TeleportManager.Config.Speed * math.min(dt, 0.1))
			root.CFrame = CFrame.new(root.Position + (safeGoal.Position - root.Position).Unit * step) * safeGoal.Rotation
		elseif distToSafe > 1.5 then
			local alpha = 1 - (1 - math.clamp(nav.Config.SmoothAlpha, 0.01, 1)) ^ (dt * 60)
			root.CFrame = root.CFrame:Lerp(safeGoal, math.clamp(alpha, 0, 1))
		else
			root.CFrame = safeGoal
		end
	end
end

-- ============================================================================
-- MODULE 7.2: BossController (v5.53 - Raw Sea Timer + Hydra + Auto SeaMonster & Bar Radar)
-- ============================================================================
local BOSS_TARGETS = {
	{ Name = "Depth King", Keys = { "depthking", "ancientturtle" } },
	{ Name = "Drakenfyr, the Inferno King", Keys = { "drakenfyrtheinfernoking", "drakenfyr", "infernoking", "3rddragon", "thirddragon", "draken" } },
	{ Name = "Abyssal Tyrant", Keys = { "abyssaltyrant", "tyrant" } },
	{ Name = "Chaos Kraken", Keys = { "chaoskraken", "krakententacle", "tentacle", "kraken" } },
	{ Name = "Deepsea Crusher", Keys = { "deepseacrusher", "deepseacrab", "giantcrab", "seacrab", "crusher" } },
	{ Name = "Serpent", Keys = { "serpent", "seaking", "seabeast" } },
	{ Name = "Hydra", Keys = { "hydra" } },
	{ Name = "Jack o' Lantern", Keys = { "jackolantern", "jackolatern", "jacklantern", "misterpumpkin" } },
	{ Name = "Chaos Crab", Keys = { "chaoscrab" } },
}

local BOSS_NAME_EXCLUDE = {
	"forger",
	"summon",
	"lore",
	"quest",
	"codex",
	"test",
	"dummy",
	"fortress",
	"voyager",
	"mask",
	"galleon",
	"smasher",
	"fang",
	"scepter",
	"hydrahead",
	"puzzle",
	"picture",
	"board",
}

local BOSS_IGNORED_FOLDERS = {
	map = true,
	effects = true,
	effect = true,
	ignore = true,
	islands = true,
	island = true,
	allnpc = true,
	npc = true,
	playercharacters = true,
	lighting = true,
	terrain = true,
	camera = true,
}

local HOP_VISITED_FILE = "ZxT_VisitedServers_v1.json"
local HOP_RESUME_FILE = "ZxT_BossHopState_v1.json"
local HOP_DEFAULT_RELOAD_URL = "https://raw.githubusercontent.com/anhmeke29-glitch/Script-ZxT/refs/heads/main/ZxT_HUB_obf.lua"

local BossController = {
	Config = {
		Enabled = false,
		AutoServerHop = false,
		HoldSoonMinutes = 5,
		HopWaitSec = 7,
		PostKillGraceSec = 5,
		HitboxSize = 30,
		Selected = {
			["Depth King"] = true,
			["Drakenfyr, the Inferno King"] = true,
			["Abyssal Tyrant"] = true,
			["Chaos Kraken"] = true,
			["Deepsea Crusher"] = true,
			["Serpent"] = true,
			["Hydra"] = true,
			["Jack o' Lantern"] = true,
			["Chaos Crab"] = false,
		},
	},
	State = {
		Status = "IDLE",
		CurrentTarget = nil,
		CurrentTargetName = "none",
		CurrentTargetRoot = nil,
		CurrentTargetWasInWorkspace = false,
		LiveCount = 0,
		KilledCount = 0,
		LiveMap = {},
		LastScanAt = -10,
		LastBroadScanAt = -10,
		LastPickerAutoScan = -10,
		CachedBosses = {},
		AllLiveModels = {},
		DiscoveredContainers = {},
		LastBossPos = nil,
		SafeSeaHoverPos = nil,
		LastPrepareAt = 0,
		RefreshPickerFn = nil,
		NoBossSince = 0,
		MidWaitScanned = false,
		PreHopScanned = false,
		HoldZeroSince = 0,
		LastTimerReadAt = -10,
		CachedTimerInfo = nil,
		SeaTimerAttrName = nil,
		PostKillWaitUntil = 0,
		Hopping = false,
		HopStartedAt = 0,
		NextHopRetryAt = 0,
		LastHopJobId = nil,
		QueuedTeleport = false,
		VisitedJobs = {},
		VisitedLoaded = false,
	},
}

function BossController.GetSelectedCount()
	local n = 0
	for _, def in ipairs(BOSS_TARGETS) do
		if BossController.Config.Selected[def.Name] then
			n = n + 1
		end
	end
	return n
end

local REGION_SHORT_MAP = {
	["united states"] = "US",
	["singapore"] = "SG",
	["germany"] = "DE",
	["united kingdom"] = "UK",
	["japan"] = "JP",
	["netherlands"] = "NL",
	["france"] = "FR",
	["australia"] = "AU",
	["india"] = "IN",
	["brazil"] = "BR",
	["hong kong"] = "HK",
	["south korea"] = "KR",
	["canada"] = "CA",
}

local function parseTimerSeconds(raw)
	if type(raw) == "number" then
		return math.max(0, math.floor(raw))
	end
	if type(raw) ~= "string" then
		return nil
	end
	local h, m, s = string.match(raw, "(%d+)%s*:%s*(%d+)%s*:%s*(%d+)")
	if h and m and s then
		return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)
	end
	local m2, s2 = string.match(raw, "(%d+)%s*:%s*(%d+)")
	if m2 and s2 then
		return tonumber(m2) * 60 + tonumber(s2)
	end
	return nil
end

local function formatCompactTimer(sec)
	if type(sec) ~= "number" then
		return "--:--"
	end
	sec = math.max(0, math.floor(sec))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	if h > 0 then
		return string.format("%02d:%02d:%02d", h, m, s)
	end
	return string.format("%02d:%02d", m, s)
end

local function readShortServerRegion()
	local regObj = ReplicatedStorage:FindFirstChild("ServerRegion")
	if not regObj or not regObj:IsA("ValueBase") then
		return ""
	end
	local raw = tostring(regObj.Value or "")
	local cleaned = trimStr(string.gsub(raw, "^[Rr]egion%s*:%s*", ""))
	if cleaned == "" then
		return ""
	end
	local short = REGION_SHORT_MAP[string.lower(cleaned)]
	if short then
		return " [" .. short .. "]"
	end
	if #cleaned > 10 then
		cleaned = string.sub(cleaned, 1, 10)
	end
	return " [" .. cleaned .. "]"
end

function BossController.ReadBossTimers(force)
	local st = BossController.State
	local now = os.clock()
	if not force and st.CachedTimerInfo and (now - (st.LastTimerReadAt or -10)) < 0.25 then
		return st.CachedTimerInfo
	end
	st.LastTimerReadAt = now

	local seaRaw = nil
	if st.SeaTimerAttrName then
		seaRaw = ReplicatedStorage:GetAttribute(st.SeaTimerAttrName)
	end
	if seaRaw == nil or seaRaw == "" then
		seaRaw = ReplicatedStorage:GetAttribute("ThirdSeaMonsterSpawnText")
		if seaRaw ~= nil and seaRaw ~= "" then
			st.SeaTimerAttrName = "ThirdSeaMonsterSpawnText"
		else
			for k, v in pairs(ReplicatedStorage:GetAttributes()) do
				local low = string.lower(tostring(k))
				if (string.find(low, "seamonster", 1, true) or string.find(low, "seaboss", 1, true))
					and string.find(low, "spawn", 1, true)
				then
					st.SeaTimerAttrName = k
					seaRaw = v
					break
				end
			end
		end
	end

	local eventRaw = nil
	local tlObj = ReplicatedStorage:FindFirstChild("TimeLeft")
	if tlObj and tlObj:IsA("ValueBase") then
		eventRaw = tlObj.Value
	end

	local seaSec = parseTimerSeconds(seaRaw)
	local eventSec = parseTimerSeconds(eventRaw)

	local function formatTimerOrRaw(sec, raw)
		if type(sec) == "number" then
			return formatCompactTimer(sec), (sec == 0)
		end
		if type(raw) == "string" then
			local cleaned = trimStr(raw)
			if cleaned ~= "" then
				if #cleaned > 20 then
					cleaned = string.sub(cleaned, 1, 20)
				end
				return cleaned, true
			end
		end
		return "--:--", false
	end

	local seaText, seaSpawned = formatTimerOrRaw(seaSec, seaRaw)
	local eventText, eventSpawned = formatTimerOrRaw(eventSec, eventRaw)

	local info = {
		SeaSec = seaSec,
		SeaText = seaText,
		SeaIsSpawned = seaSpawned,
		EventSec = eventSec,
		EventText = eventText,
		EventIsSpawned = eventSpawned,
		RegionTag = readShortServerRegion(),
	}
	st.CachedTimerInfo = info
	return info
end

function BossController.MatchBossDef(modelName)
	local clean = string.gsub(tostring(modelName or ""), "%s*%[.-%]", "")
	local norm = normalizeKey(clean)
	if norm == "" then
		return nil
	end
	for _, ex in ipairs(BOSS_NAME_EXCLUDE) do
		if string.find(norm, ex, 1, true) then
			return nil
		end
	end
	for _, def in ipairs(BOSS_TARGETS) do
		for _, key in ipairs(def.Keys) do
			if norm == key or string.find(norm, key, 1, true) then
				return def
			end
		end
	end
	return nil
end

function BossController.InspectBossModel(nav, model)
	if not model or not model.Parent or not model:IsA("Model") then
		return false, nil, nil, false
	end
	if model == nav.LocalPlayer.Character or Players:GetPlayerFromCharacter(model) then
		return false, nil, nil, false
	end

	local inWorkspace = model:IsDescendantOf(workspace)
	local chestFolder = ReplicatedStorage:FindFirstChild("Chest")
	if not inWorkspace and chestFolder and model:IsDescendantOf(chestFolder) then
		return false, nil, nil, false
	end

	local hum = model:FindFirstChildOfClass("Humanoid") or model:FindFirstChildWhichIsA("Humanoid", true)
	if hum then
		if hum.Health <= 0 then
			return false, nil, nil, inWorkspace
		end
	else
		local hpAttr = model:GetAttribute("Health") or model:GetAttribute("HP")
		if type(hpAttr) == "number" and hpAttr <= 0 then
			return false, nil, nil, inWorkspace
		end
		local hpObj = model:FindFirstChild("Health") or model:FindFirstChild("HP")
		if hpObj and (hpObj:IsA("NumberValue") or hpObj:IsA("IntValue")) and hpObj.Value <= 0 then
			return false, nil, nil, inWorkspace
		end
	end

	local bRoot = model:FindFirstChild("HumanoidRootPart")
		or model.PrimaryPart
		or model:FindFirstChild("HumanoidRootPart", true)
		or model:FindFirstChild("UpperTorso")
		or model:FindFirstChild("Torso")
		or model:FindFirstChild("Head")
		or model:FindFirstChild("RootPart")
		or model:FindFirstChild("Root")
		or model:FindFirstChild("Hitbox")
		or model:FindFirstChildWhichIsA("BasePart")
		or model:FindFirstChildWhichIsA("BasePart", true)

	local minMag = inWorkspace and 5 or 25

	if bRoot and bRoot:IsA("BasePart") and bRoot.Position.Magnitude > minMag then
		if inWorkspace then
			return true, bRoot, bRoot.Position, true
		else
			return true, nil, bRoot.Position, false
		end
	end

	local ok, piv = pcall(model.GetPivot, model)
	if ok and typeof(piv) == "CFrame" and piv.Position.Magnitude > minMag then
		return true, nil, piv.Position, inWorkspace
	end

	local okBox, boxCf = pcall(model.GetBoundingBox, model)
	if okBox and typeof(boxCf) == "CFrame" and boxCf.Position.Magnitude > minMag then
		return true, nil, boxCf.Position, inWorkspace
	end

	return false, nil, nil, inWorkspace
end

function BossController.NeedsHover()
	local st = BossController.State
	return (st.CurrentTarget ~= nil) or (st.SafeSeaHoverPos ~= nil)
end

function BossController.CheckIsOverWater(pos, character)
	if not pos then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = character and { character } or {}
	local ok, res = pcall(workspace.Raycast, workspace, pos + Vector3.new(0, 6, 0), Vector3.new(0, -140, 0), params)
	if not ok or not res then
		return true
	end
	if res.Material == Enum.Material.Water then
		return true
	end
	return false
end

function BossController.ScanBosses(nav, root, forceRefresh)
	local state = BossController.State
	local now = os.clock()
	if not forceRefresh and (now - state.LastScanAt) < 0.35 then
		local stillAlive = {}
		for _, entry in ipairs(state.CachedBosses) do
			if entry.Def.AutoSea or BossController.Config.Selected[entry.Def.Name] then
				local okAlive, bRoot, bPos, inWs = BossController.InspectBossModel(nav, entry.Model)
				if okAlive and bPos then
					entry.Root = bRoot
					entry.Pos = bPos
					entry.InWorkspace = inWs
					entry.Dist = root and (bPos - root.Position).Magnitude or 0
					table.insert(stillAlive, entry)
				end
			end
		end
		state.CachedBosses = stillAlive
		state.LiveCount = #stillAlive
		return stillAlive
	end

	state.LastScanAt = now
	local liveMap = {}
	local found = {}
	local allLive = {}
	local seen = {}

	local function matchModelDef(model)
		local def = BossController.MatchBossDef(model.Name)
		if def then
			return def
		end
		local hum = model:FindFirstChildOfClass("Humanoid") or model:FindFirstChildWhichIsA("Humanoid", true)
		if hum and type(hum.DisplayName) == "string" and hum.DisplayName ~= "" then
			def = BossController.MatchBossDef(hum.DisplayName)
			if def then
				return def
			end
		end
		local dispAttr = model:GetAttribute("DisplayName") or model:GetAttribute("BossName") or model:GetAttribute("MobName")
		if type(dispAttr) == "string" and dispAttr ~= "" then
			def = BossController.MatchBossDef(dispAttr)
			if def then
				return def
			end
		end
		if hum then
			local head = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
			if head then
				local bb = head:FindFirstChildOfClass("BillboardGui")
				if bb then
					for _, sub in ipairs(bb:GetDescendants()) do
						if sub:IsA("TextLabel") and sub.Text ~= "" then
							def = BossController.MatchBossDef(sub.Text)
							if def then
								return def
							end
						end
					end
				end
			end
		end
		return nil
	end

	local function rememberContainer(model)
		local cur = model.Parent
		while cur and cur.Parent and cur.Parent ~= workspace and cur.Parent ~= ReplicatedStorage do
			cur = cur.Parent
		end
		if cur and (cur.Parent == workspace or cur.Parent == ReplicatedStorage) then
			state.DiscoveredContainers[cur] = true
		end
	end

	local seaMonsterFolder = workspace:FindFirstChild("SeaMonster")
	local ghostMonsterFolder = workspace:FindFirstChild("GhostMonster")

	local function isInsideSeaFolder(inst)
		return (seaMonsterFolder ~= nil and inst:IsDescendantOf(seaMonsterFolder))
			or (ghostMonsterFolder ~= nil and inst:IsDescendantOf(ghostMonsterFolder))
	end

	local function tryModel(model, forceSeaFallback)
		if seen[model] or not model:IsA("Model") then
			return false
		end
		seen[model] = true
		local def = matchModelDef(model)
		local isAutoSea = false
		if not def then
			if (forceSeaFallback or isInsideSeaFolder(model)) then
				-- Any alive combat model spawned inside SeaMonster / GhostMonster is a Sea Boss
				local hasHum = (model:FindFirstChildOfClass("Humanoid") ~= nil) or (model:FindFirstChildWhichIsA("Humanoid", true) ~= nil)
				local hasHp = (model:GetAttribute("Health") ~= nil) or (model:FindFirstChild("Health") ~= nil) or (model:FindFirstChild("HP") ~= nil)
				if hasHum or hasHp then
					-- Check if SeaMonster model is Crab -> map to Deepsea Crusher if not Chaos Crab
					local normM = normalizeKey(model.Name)
					if string.find(normM, "crab", 1, true) and not string.find(normM, "chaos", 1, true) then
						def = BOSS_TARGETS[5]
					else
						def = { Name = model.Name, AutoSea = true }
						isAutoSea = true
					end
				end
			end
		end
		if not def then
			return false
		end
		local okAlive, bRoot, bPos, inWs = BossController.InspectBossModel(nav, model)
		if okAlive and bPos then
			rememberContainer(model)
			liveMap[def.Name] = true
			local dist = root and (bPos - root.Position).Magnitude or 0
			local entry = {
				Model = model,
				Def = def,
				Root = bRoot,
				Pos = bPos,
				Dist = dist,
				InWorkspace = inWs,
				Alive = true,
			}
			table.insert(allLive, entry)
			if (isAutoSea and BossController.GetSelectedCount() > 0) or BossController.Config.Selected[def.Name] then
				table.insert(found, entry)
			end
		end
		return true
	end

	local function scanContainer(container, depth, forceSeaFallback)
		if not container or not container.Parent or depth > 5 then
			return
		end
		for _, obj in ipairs(container:GetChildren()) do
			if obj:IsA("Model") then
				local matched = tryModel(obj, forceSeaFallback)
				if not matched and depth < 5 and not Players:GetPlayerFromCharacter(obj) and not obj:FindFirstChildOfClass("Humanoid") then
					scanContainer(obj, depth + 1, forceSeaFallback)
				end
			elseif obj:IsA("Folder") then
				local low = string.lower(obj.Name)
				if not BOSS_IGNORED_FOLDERS[low] then
					scanContainer(obj, depth + 1, forceSeaFallback)
				end
			end
		end
	end

	local bossFolders = {}
	local function addScanFolder(inst)
		if inst and inst.Parent then
			table.insert(bossFolders, inst)
		end
	end

	local monsterRoot = workspace:FindFirstChild("Monster")
	if monsterRoot then
		addScanFolder(monsterRoot:FindFirstChild("Boss"))
		addScanFolder(monsterRoot:FindFirstChild("Mon"))
		addScanFolder(monsterRoot)
	end
	for _, wName in ipairs({
		"MOB", "SeaMonster", "GhostMonster", "Boss", "Bosses",
		"WorldBoss", "RaidBoss", "EventBoss", "SeaBoss",
		"Events", "SeaEvents", "Sea", "Halloween",
		"Characters", "Enemies", "Entities", "NPCs",
	}) do
		addScanFolder(workspace:FindFirstChild(wName))
	end
	addScanFolder(nav.Config.WorkspaceFolder)

	-- Distance-culled live bosses in ReplicatedStorage (never ReplicatedStorage.Chest or NPC)
	for _, rName in ipairs({
		"MOB", "Monster", "SeaMonster", "GhostMonster", "Boss",
		"Bosses", "WorldBoss", "EventBoss", "SeaBoss", "SeaEvents",
	}) do
		addScanFolder(ReplicatedStorage:FindFirstChild(rName))
	end
	for container in pairs(state.DiscoveredContainers) do
		if container and container.Parent then
			table.insert(bossFolders, container)
		else
			state.DiscoveredContainers[container] = nil
		end
	end

	local scannedFolders = {}
	for _, folder in ipairs(bossFolders) do
		if folder and folder.Parent and not scannedFolders[folder] then
			scannedFolders[folder] = true
			scanContainer(folder, 1)
		end
	end

	local didBroadScan = false
	if forceRefresh or (now - state.LastBroadScanAt) >= 1.2 then
		didBroadScan = true
		state.LastBroadScanAt = now
		for _, obj in ipairs(workspace:GetChildren()) do
			if not scannedFolders[obj] then
				local low = string.lower(obj.Name)
				if not BOSS_IGNORED_FOLDERS[low] then
					if obj:IsA("Model") then
						local matched = tryModel(obj)
						if not matched and not Players:GetPlayerFromCharacter(obj) and not obj:FindFirstChildOfClass("Humanoid") then
							scanContainer(obj, 2)
						end
					elseif obj:IsA("Folder") then
						scanContainer(obj, 2)
					end
				end
			end
		end
		-- Lightweight depth 1-2 check inside Workspace.Island / Islands for event bosses spawned on temporary islands
		for _, iName in ipairs({ "Island", "Islands" }) do
			local iFolder = workspace:FindFirstChild(iName)
			if iFolder then
				for _, child in ipairs(iFolder:GetChildren()) do
					if child:IsA("Model") then
						if not tryModel(child) then
							for _, sub in ipairs(child:GetChildren()) do
								if sub:IsA("Model") then
									tryModel(sub)
								end
							end
						end
					elseif child:IsA("Folder") then
						for _, sub in ipairs(child:GetChildren()) do
							if sub:IsA("Model") then
								tryModel(sub)
							end
						end
					end
				end
			end
		end
	end

	-- Preserve previously discovered live bosses between broad-scan ticks so they never flicker out
	if not didBroadScan and state.AllLiveModels then
		for _, prevEntry in ipairs(state.AllLiveModels) do
			if prevEntry.Model and not seen[prevEntry.Model] then
				tryModel(prevEntry.Model)
			end
		end
	end

	-- Prefer real Workspace models over ReplicatedStorage streamed-out copies if the same boss appears in both
	local wsDefs = {}
	for _, entry in ipairs(found) do
		if entry.InWorkspace then
			wsDefs[entry.Def.Name] = true
		end
	end
	if next(wsDefs) ~= nil then
		local deduped = {}
		for _, entry in ipairs(found) do
			if entry.InWorkspace or not wsDefs[entry.Def.Name] then
				table.insert(deduped, entry)
			end
		end
		found = deduped
	end

	table.sort(found, function(a, b)
		if a.InWorkspace ~= b.InWorkspace then
			return a.InWorkspace == true
		end
		return a.Dist < b.Dist
	end)

	state.AllLiveModels = allLive
	state.LiveMap = liveMap
	state.CachedBosses = found
	state.LiveCount = #found
	return found
end

function BossController.LoadVisitedJobs()
	local st = BossController.State
	if st.VisitedLoaded then
		return st.VisitedJobs
	end
	st.VisitedLoaded = true
	local now = os.time()
	local visited = {}

	if type(isfile) == "function" and type(readfile) == "function" then
		local ok, raw = pcall(function()
			if isfile(HOP_VISITED_FILE) then
				return readfile(HOP_VISITED_FILE)
			end
			return nil
		end)
		if ok and type(raw) == "string" and #raw > 2 then
			local dok, parsed = pcall(HttpService.JSONDecode, HttpService, raw)
			if dok and type(parsed) == "table" and parsed.PlaceId == game.PlaceId and type(parsed.Visited) == "table" then
				for jobId, ts in pairs(parsed.Visited) do
					if type(jobId) == "string" and type(ts) == "number" and (now - ts) < 1200 then
						visited[jobId] = ts
					end
				end
			end
		end
	end

	if type(game.JobId) == "string" and game.JobId ~= "" then
		visited[game.JobId] = now
	end
	st.VisitedJobs = visited
	return visited
end

function BossController.SaveVisitedJobs()
	local visited = BossController.LoadVisitedJobs()
	local now = os.time()
	local pruned = {}
	local count = 0
	for jobId, ts in pairs(visited) do
		if type(ts) == "number" and (now - ts) < 1200 then
			pruned[jobId] = ts
			count = count + 1
		end
	end
	if count > 45 then
		pruned = {}
		if type(game.JobId) == "string" and game.JobId ~= "" then
			pruned[game.JobId] = now
		end
	end
	BossController.State.VisitedJobs = pruned

	if type(writefile) == "function" then
		pcall(function()
			local encoded = HttpService:JSONEncode({
				PlaceId = game.PlaceId,
				Visited = pruned,
			})
			writefile(HOP_VISITED_FILE, encoded)
		end)
	end
end

function BossController.MarkJobVisited(jobId)
	if type(jobId) ~= "string" or jobId == "" then
		return
	end
	local visited = BossController.LoadVisitedJobs()
	visited[jobId] = os.time()
	BossController.SaveVisitedJobs()
end

function BossController.SaveHopResume(nav)
	if type(writefile) ~= "function" then
		return
	end
	local selectedCopy = {}
	for _, def in ipairs(BOSS_TARGETS) do
		selectedCopy[def.Name] = BossController.Config.Selected[def.Name] == true
	end
	pcall(function()
		local payload = {
			PlaceId = game.PlaceId,
			SavedAt = os.time(),
			AutoBoss = true,
			AutoServerHop = BossController.Config.AutoServerHop == true,
			HoldSoonMinutes = BossController.Config.HoldSoonMinutes,
			Selected = selectedCopy,
			CycleAbilities = nav.Config.CycleAbilities == true,
			AutoAuraA = nav.Config.AutoAuraA == true,
			AutoAuraB = nav.Config.AutoAuraB == true,
			AutoAllocate = nav.Config.AutoAllocate == true,
			SelectedStat = nav.Config.SelectedStat,
			WeaponMode = ActionDispatcher.Config.WeaponMode,
			FastCooldown = ActionDispatcher.Config.FastCooldown,
			FastMode = FastModeController.Enabled == true,
		}
		writefile(HOP_RESUME_FILE, HttpService:JSONEncode(payload))
	end)
end

function BossController.ClearHopResume()
	if type(delfile) == "function" and type(isfile) == "function" then
		pcall(function()
			if isfile(HOP_RESUME_FILE) then
				delfile(HOP_RESUME_FILE)
			end
		end)
	elseif type(writefile) == "function" then
		pcall(writefile, HOP_RESUME_FILE, "{}")
	end
end

function BossController.TryResumeAfterHop(nav)
	if type(isfile) ~= "function" or type(readfile) ~= "function" then
		return false
	end
	local ok, raw = pcall(function()
		if isfile(HOP_RESUME_FILE) then
			return readfile(HOP_RESUME_FILE)
		end
		return nil
	end)
	if not ok or type(raw) ~= "string" or #raw < 10 then
		return false
	end

	local dok, saved = pcall(HttpService.JSONDecode, HttpService, raw)
	if not dok or type(saved) ~= "table" or saved.AutoBoss ~= true then
		return false
	end
	if saved.PlaceId ~= game.PlaceId then
		return false
	end
	if type(saved.SavedAt) ~= "number" or (os.time() - saved.SavedAt) > 150 then
		BossController.ClearHopResume()
		return false
	end

	if type(saved.Selected) == "table" then
		for _, def in ipairs(BOSS_TARGETS) do
			if saved.Selected[def.Name] ~= nil then
				BossController.Config.Selected[def.Name] = saved.Selected[def.Name] == true
			end
		end
	end
	BossController.Config.AutoServerHop = saved.AutoServerHop == true
	if type(saved.HoldSoonMinutes) == "number" then
		BossController.Config.HoldSoonMinutes = math.floor(math.clamp(saved.HoldSoonMinutes, 0, 20) + 0.5)
	end
	nav.Config.CycleAbilities = saved.CycleAbilities == true
	nav.Config.AutoAuraA = saved.AutoAuraA == true
	nav.Config.AutoAuraB = saved.AutoAuraB == true
	nav.Config.AutoAllocate = saved.AutoAllocate == true
	if type(saved.SelectedStat) == "string" and table.find(nav.StatOptions, saved.SelectedStat) then
		nav.Config.SelectedStat = saved.SelectedStat
	end
	if type(saved.WeaponMode) == "string" and table.find(nav.WeaponModes, saved.WeaponMode) then
		ActionDispatcher.Config.WeaponMode = saved.WeaponMode
		ActionDispatcher.InvalidateCache()
	end
	if type(saved.FastCooldown) == "number" then
		ActionDispatcher.Config.FastCooldown = math.clamp(saved.FastCooldown, 0.05, 0.25)
	end
	if saved.FastMode == true then
		FastModeController.SetEnabled(true, false)
	end

	BossController.MarkJobVisited(game.JobId)
	nav:SetAutoBoss(true)
	BossController.State.PostKillWaitUntil = os.clock() + 2.5

	for _, refreshFn in pairs(nav.State.RefreshFns) do
		pcall(refreshFn)
	end
	if BossController.State.RefreshPickerFn then
		pcall(BossController.State.RefreshPickerFn)
	end
	if nav.Config.AutoAuraA or nav.Config.AutoAuraB then
		task.delay(1.5, function()
			if not nav.State.Stopped then
				StatusSync.SyncAurasStep(nav.LocalPlayer, nav.Config)
			end
		end)
	end
	return true
end

function BossController.QueueReloadOnTeleport()
	if BossController.State.QueuedTeleport then
		return
	end
	local qot = (type(queue_on_teleport) == "function" and queue_on_teleport)
		or (type(queueonteleport) == "function" and queueonteleport)
		or (type(syn) == "table" and type(syn.queue_on_teleport) == "function" and syn.queue_on_teleport)
		or (type(fluxus) == "table" and type(fluxus.queue_on_teleport) == "function" and fluxus.queue_on_teleport)
	if not qot then
		return
	end

	local reloadUrl = (type(env.ZxT_ReloadUrl) == "string" and env.ZxT_ReloadUrl ~= "")
		and env.ZxT_ReloadUrl
		or HOP_DEFAULT_RELOAD_URL
	local snippet = string.format(
		'task.wait(2); loadstring(game:HttpGet(%q .. "?hop=" .. tostring(os.time())))()',
		reloadUrl
	)
	local ok = pcall(qot, snippet)
	if ok then
		BossController.State.QueuedTeleport = true
	end
end

local function httpGetJson(url)
	local ok, body = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and type(body) == "string" and #body > 2 then
		local dok, parsed = pcall(HttpService.JSONDecode, HttpService, body)
		if dok and type(parsed) == "table" then
			return parsed
		end
	end

	local reqFn = (type(request) == "function" and request)
		or (type(http_request) == "function" and http_request)
		or (type(syn) == "table" and type(syn.request) == "function" and syn.request)
	if reqFn then
		local rok, res = pcall(reqFn, { Url = url, Method = "GET" })
		if rok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 2 then
			local dok, parsed = pcall(HttpService.JSONDecode, HttpService, res.Body)
			if dok and type(parsed) == "table" then
				return parsed
			end
		end
	end
	return nil
end

function BossController.FetchHopCandidate()
	local visited = BossController.LoadVisitedJobs()
	local preferred = {}
	local fallbackOpen = {}
	local revisitedFallback = {}

	local function queryOrder(sortOrder, maxPages)
		local cursor = nil
		for _ = 1, maxPages do
			local url = string.format(
				"https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100%s",
				game.PlaceId,
				sortOrder,
				cursor and ("&cursor=" .. HttpService:UrlEncode(cursor)) or ""
			)
			local data = httpGetJson(url)
			if not data or type(data.data) ~= "table" then
				break
			end
			for _, srv in ipairs(data.data) do
				local sid = type(srv) == "table" and srv.id or nil
				local playing = tonumber(srv.playing) or 0
				local maxP = tonumber(srv.maxPlayers) or 0
				if type(sid) == "string" and sid ~= "" and sid ~= game.JobId and maxP > 0 and playing >= 1 and playing < maxP then
					if not visited[sid] then
						if (maxP - playing) >= 2 then
							table.insert(preferred, sid)
						else
							table.insert(fallbackOpen, sid)
						end
					else
						table.insert(revisitedFallback, sid)
					end
				end
			end
			if #preferred >= 6 then
				break
			end
			cursor = type(data.nextPageCursor) == "string" and data.nextPageCursor ~= "" and data.nextPageCursor or nil
			if not cursor then
				break
			end
		end
	end

	queryOrder("Asc", 3)
	if #preferred == 0 and #fallbackOpen == 0 then
		queryOrder("Desc", 1)
	end

	local pool = (#preferred > 0 and preferred) or (#fallbackOpen > 0 and fallbackOpen) or nil
	if not pool and #revisitedFallback > 0 then
		BossController.State.VisitedJobs = {}
		BossController.MarkJobVisited(game.JobId)
		pool = revisitedFallback
	end

	if pool and #pool > 0 then
		local maxPick = math.min(#pool, 8)
		return pool[math.random(1, maxPick)]
	end
	return nil
end

function BossController.TriggerServerHop(nav)
	local state = BossController.State
	if state.Hopping or nav.State.Stopped or not BossController.Config.Enabled or not BossController.Config.AutoServerHop then
		return
	end
	local now = os.clock()
	if now < state.NextHopRetryAt then
		return
	end

	state.Hopping = true
	state.HopStartedAt = now
	state.Status = "HOP: FINDING SERVER..."

	task.spawn(function()
		BossController.MarkJobVisited(game.JobId)
		BossController.SaveHopResume(nav)
		BossController.QueueReloadOnTeleport()

		local targetJob = BossController.FetchHopCandidate()
		if nav.State.Stopped or not BossController.Config.Enabled or not BossController.Config.AutoServerHop then
			state.Hopping = false
			return
		end

		if targetJob then
			state.LastHopJobId = targetJob
			BossController.MarkJobVisited(targetJob)
			state.Status = "HOPPING SERVER..."
			local ok = pcall(function()
				TeleportService:TeleportToPlaceInstance(game.PlaceId, targetJob, nav.LocalPlayer)
			end)
			if not ok then
				state.Hopping = false
				state.NextHopRetryAt = os.clock() + 4.0
				state.Status = "HOP ERROR -> RETRY"
				return
			end
		else
			state.Status = "HOP: NO SERVER (RETRY)"
			state.Hopping = false
			state.NextHopRetryAt = os.clock() + 6.0
			return
		end

		local tokenTime = state.HopStartedAt
		task.delay(14, function()
			if state.Hopping and state.HopStartedAt == tokenTime and not nav.State.Stopped then
				state.Hopping = false
				state.NextHopRetryAt = os.clock() + 3.0
				state.Status = "HOP TIMEOUT -> RETRY"
			end
		end)
	end)
end

function BossController.Step(nav, dt, character, root)
	local state = BossController.State
	local cfg = BossController.Config
	local hum = character and character:FindFirstChildOfClass("Humanoid")

	if not hum or hum.Health <= 0 then
		TeleportManager.Cancel()
		HitboxExpander.RestoreAll()
		state.Status = "DEAD (Respawning)"
		state.CurrentTarget = nil
		state.CurrentTargetRoot = nil
		state.CurrentTargetWasInWorkspace = false
		state.SafeSeaHoverPos = nil
		return
	end

	if hum.Sit then
		hum.Sit = false
	end

	local prevModel = state.CurrentTarget
	local bosses = BossController.ScanBosses(nav, root, false)
	local chosen = nil

	if prevModel then
		for _, entry in ipairs(bosses) do
			if entry.Model == prevModel then
				chosen = entry
				break
			end
		end
		if not chosen then
			local stillAlive = BossController.InspectBossModel(nav, prevModel)
			if not stillAlive and state.CurrentTargetWasInWorkspace then
				state.KilledCount = state.KilledCount + 1
				state.PostKillWaitUntil = os.clock() + cfg.PostKillGraceSec
				state.NoBossSince = 0
				state.MidWaitScanned = false
				state.PreHopScanned = false
				if state.LastBossPos and BossController.CheckIsOverWater(state.LastBossPos, character) then
					state.SafeSeaHoverPos = Vector3.new(state.LastBossPos.X, math.max(state.LastBossPos.Y + 24, 48), state.LastBossPos.Z)
				else
					state.SafeSeaHoverPos = nil
				end
			end
		end
	end

	if not chosen and #bosses > 0 then
		chosen = bosses[1]
	end

	if chosen then
		local now = os.clock()
		state.NoBossSince = 0
		state.MidWaitScanned = false
		state.PreHopScanned = false
		state.HoldZeroSince = 0
		state.CurrentTarget = chosen.Model
		state.CurrentTargetName = chosen.Model.Name
		state.CurrentTargetRoot = chosen.Root
		state.CurrentTargetWasInWorkspace = (chosen.InWorkspace == true)
		state.LastBossPos = chosen.Pos
		state.SafeSeaHoverPos = nil

		local isCastingSkill = ActionDispatcher.State.SkillBusy
			or (now < ActionDispatcher.State.AimLockUntil)
			or (now < ActionDispatcher.State.LockTargetUntil)

		if chosen.Root and chosen.Root.Parent then
			local tRoot = chosen.Root
			local origSz = HitboxExpander.OriginalSizes[tRoot] or tRoot.Size
			local hoverY = math.clamp(origSz.Y * 0.5 + 8, nav.Config.HeightOffset, 22)
			local attackReach = math.max(nav.Config.AttackRange, hoverY + 20)

			HitboxExpander.Apply({ chosen }, true, cfg.HitboxSize)

			local hoverPos = tRoot.Position + Vector3.new(0, hoverY, 0)
			local goal
			if isCastingSkill and (tRoot.Position - hoverPos).Magnitude > 0.05 then
				goal = CFrame.lookAt(hoverPos, tRoot.Position)
			else
				goal = CFrame.new(hoverPos) * CFrame.Angles(math.rad(-90), 0, 0)
			end

			local distToGoal = (goal.Position - root.Position).Magnitude
			if distToGoal > 35 then
				if (now - (state.LastPrepareAt or 0)) >= 0.35 then
					state.LastPrepareAt = now
					TeleportManager.InstantToCFrame(root, goal, chosen.Model.Name)
				else
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
					root.CFrame = goal
				end
			else
				local alpha = 1 - (1 - math.clamp(nav.Config.SmoothAlpha, 0.01, 1)) ^ (dt * 60)
				root.CFrame = root.CFrame:Lerp(goal, math.clamp(alpha, 0, 1))
			end

			local dist = (tRoot.Position - root.Position).Magnitude
			nav.State.Distance = dist
			nav.State.CandidateCount = #bosses

			if isCastingSkill then
				state.Status = "Skill AIM-LOCK"
			elseif distToGoal > 35 then
				state.Status = "InstantTP->Boss"
			else
				state.Status = "Attack Boss"
			end

			if dist <= attackReach then
				ActionDispatcher.StepAction(
					nav.LocalPlayer,
					character,
					tRoot.Position,
					true,
					nav.Config.CycleAbilities,
					true,
					root.Position,
					tRoot
				)
			end
		else
			local goalPos = chosen.Pos + Vector3.new(0, 26, 0)
			local goal = CFrame.new(goalPos) * CFrame.Angles(math.rad(-90), 0, 0)
			local distToGoal = (goalPos - root.Position).Magnitude
			if distToGoal > 35 then
				if (now - (state.LastPrepareAt or 0)) >= 0.35 then
					state.LastPrepareAt = now
					TeleportManager.InstantToCFrame(root, goal, chosen.Model.Name)
				else
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
					root.CFrame = goal
				end
			else
				root.AssemblyLinearVelocity = Vector3.zero
				root.AssemblyAngularVelocity = Vector3.zero
				root.CFrame = goal
			end
			nav.State.Distance = (chosen.Pos - root.Position).Magnitude
			nav.State.CandidateCount = #bosses
			state.Status = "InstantTP->StreamBoss"
		end
	else
		HitboxExpander.RestoreAll()
		state.CurrentTarget = nil
		state.CurrentTargetName = BOSS_WAIT_TEXT
		state.CurrentTargetRoot = nil
		state.CurrentTargetWasInWorkspace = false
		nav.State.Distance = 0
		nav.State.CandidateCount = 0

		if state.SafeSeaHoverPos then
			local safeGoal = CFrame.new(state.SafeSeaHoverPos) * CFrame.Angles(math.rad(-90), 0, 0)
			local distToSafe = (safeGoal.Position - root.Position).Magnitude
			if distToSafe > 35 then
				local now = os.clock()
				if (now - (state.LastPrepareAt or 0)) >= 0.45 then
					state.LastPrepareAt = now
					TeleportManager.InstantToCFrame(root, safeGoal, "SafeSeaAir")
				else
					root.AssemblyLinearVelocity = Vector3.zero
					root.AssemblyAngularVelocity = Vector3.zero
					root.CFrame = safeGoal
				end
			else
				local alpha = 1 - (1 - math.clamp(nav.Config.SmoothAlpha, 0.01, 1)) ^ (dt * 60)
				root.CFrame = root.CFrame:Lerp(safeGoal, math.clamp(alpha, 0, 1))
			end
		else
			if next(nav.State.CollisionCache) ~= nil or nav.State.HoverBV ~= nil then
				nav:RestoreCollisions()
			end
		end

		local selCount = BossController.GetSelectedCount()
		if cfg.AutoServerHop and selCount > 0 then
			local now = os.clock()
			if state.Hopping then
				return
			end
			if now < state.PostKillWaitUntil then
				local remainGrace = math.max(1, math.ceil(state.PostKillWaitUntil - now))
				state.Status = "DROP WAIT (" .. tostring(remainGrace) .. "s)"
				return
			end
			if now < state.NextHopRetryAt then
				local remainRetry = math.max(1, math.ceil(state.NextHopRetryAt - now))
				state.Status = "HOP RETRY (" .. tostring(remainRetry) .. "s)"
				return
			end

			local holdMin = tonumber(cfg.HoldSoonMinutes) or 0
			if holdMin > 0 then
				local holdSec = holdMin * 60
				local tInfo = BossController.ReadBossTimers(false)
				local bestPosSec, bestPosTag, bestPosText = nil, nil, nil
				local zeroTag = nil

				if type(tInfo.SeaSec) == "number" and tInfo.SeaSec > 0 and tInfo.SeaSec <= holdSec then
					bestPosSec = tInfo.SeaSec
					bestPosTag = "Sea"
					bestPosText = tInfo.SeaText
				elseif tInfo.SeaIsSpawned then
					zeroTag = "Sea"
				end
				if type(tInfo.EventSec) == "number" and tInfo.EventSec > 0 and tInfo.EventSec <= holdSec then
					if not bestPosSec or tInfo.EventSec < bestPosSec then
						bestPosSec = tInfo.EventSec
						bestPosTag = "Evt"
						bestPosText = tInfo.EventText
					end
				elseif tInfo.EventIsSpawned and not zeroTag then
					zeroTag = "Evt"
				end

				if bestPosSec then
					state.NoBossSince = 0
					state.MidWaitScanned = false
					state.PreHopScanned = false
					state.HoldZeroSince = 0
					state.Status = string.format("HOLD SV (%s %s)", bestPosTag, bestPosText)
					return
				elseif zeroTag then
					if (state.HoldZeroSince or 0) == 0 then
						state.HoldZeroSince = now
					end
					if (now - state.HoldZeroSince) < 20 then
						state.NoBossSince = 0
						state.MidWaitScanned = false
						state.PreHopScanned = false
						state.Status = string.format("HOLD SV (%s SPAWN)", zeroTag)
						return
					end
				else
					state.HoldZeroSince = 0
				end
			else
				state.HoldZeroSince = 0
			end

			if state.NoBossSince == 0 then
				local initRecheck = BossController.ScanBosses(nav, root, true)
				if #initRecheck > 0 then
					return
				end
				state.NoBossSince = now
				state.MidWaitScanned = false
				state.PreHopScanned = false
			end
			local elapsed = now - state.NoBossSince
			if not state.MidWaitScanned and elapsed >= (cfg.HopWaitSec * 0.5) then
				state.MidWaitScanned = true
				local recheck = BossController.ScanBosses(nav, root, true)
				if #recheck > 0 then
					state.NoBossSince = 0
					return
				end
			end
			if elapsed >= cfg.HopWaitSec then
				if not state.PreHopScanned then
					state.PreHopScanned = true
					local finalRecheck = BossController.ScanBosses(nav, root, true)
					if #finalRecheck > 0 then
						state.NoBossSince = 0
						return
					end
				end
				BossController.TriggerServerHop(nav)
			else
				local remain = math.max(1, math.ceil(cfg.HopWaitSec - elapsed))
				state.Status = "NO BOSS -> HOP " .. tostring(remain) .. "s"
			end
		elseif state.SafeSeaHoverPos then
			state.Status = "WAIT SPAWN (Safe Air)"
		else
			state.Status = "WAIT SPAWN (" .. tostring(selCount) .. "/" .. tostring(#BOSS_TARGETS) .. ")"
		end
	end
end

-- ============================================================================
-- MODULE 7.5: FastModeController (v5.33 - FPS Boost / Low GFX, Reversible)
-- ============================================================================
local FastModeController = {
	Enabled = false,
	RunToken = 0,
	WorkspaceConn = nil,
	LightingConn = nil,
	SavedLighting = nil,
	SavedTerrain = nil,
	SavedQuality = nil,
	SavedEnabled = setmetatable({}, { __mode = "k" }),
	SavedVisible = setmetatable({}, { __mode = "k" }),
	SavedTransparency = setmetatable({}, { __mode = "k" }),
	SavedMaterial = setmetatable({}, { __mode = "k" }),
	SavedCastShadow = setmetatable({}, { __mode = "k" }),
	SavedReflectance = setmetatable({}, { __mode = "k" }),
	SavedAtmos = setmetatable({}, { __mode = "k" }),
}

local function isProtectedHakiVisual(inst)
	local lp = Players.LocalPlayer
	local char = lp and lp.Character
	if not char or not inst:IsDescendantOf(char) then
		return false
	end
	local low = string.lower(inst.Name)
	return string.find(low, "haki", 1, true) ~= nil
		or string.find(low, "buso", 1, true) ~= nil
		or string.find(low, "armament", 1, true) ~= nil
		or low == "ken"
		or string.sub(low, 1, 3) == "ken"
		or string.find(low, "observ", 1, true) ~= nil
end

local function isProtectedKenLighting(inst)
	if inst.Parent ~= Lighting then
		return false
	end
	local low = string.lower(inst.Name)
	return low == "ken"
		or string.sub(low, 1, 3) == "ken"
		or string.find(low, "observ", 1, true) ~= nil
		or string.find(low, "instinct", 1, true) ~= nil
		or string.find(low, "vision", 1, true) ~= nil
end

function FastModeController.ApplyToInstance(inst)
	if not inst or not inst.Parent then
		return
	end

	if inst:IsA("ParticleEmitter")
		or inst:IsA("Trail")
		or inst:IsA("Beam")
		or inst:IsA("Fire")
		or inst:IsA("Smoke")
		or inst:IsA("Sparkles")
		or inst:IsA("PointLight")
		or inst:IsA("SpotLight")
		or inst:IsA("SurfaceLight")
		or inst:IsA("Highlight")
	then
		if isProtectedHakiVisual(inst) or (inst:IsA("Highlight") and StatusSync.AutoKenEnabled) then
			return
		end
		if inst.Enabled then
			if FastModeController.SavedEnabled[inst] == nil then
				FastModeController.SavedEnabled[inst] = true
			end
			pcall(function() inst.Enabled = false end)
		end
		return
	end

	if inst:IsA("Explosion") then
		if inst.Visible then
			if FastModeController.SavedVisible[inst] == nil then
				FastModeController.SavedVisible[inst] = true
			end
			pcall(function() inst.Visible = false end)
		end
		return
	end

	if inst:IsA("PostEffect") or inst:IsA("Clouds") then
		if isProtectedKenLighting(inst) or inst == StatusSync.KenTrackedEffect then
			return
		end
		if inst.Enabled then
			if FastModeController.SavedEnabled[inst] == nil then
				FastModeController.SavedEnabled[inst] = true
			end
			pcall(function() inst.Enabled = false end)
		end
		return
	end

	if inst:IsA("Atmosphere") then
		if not FastModeController.SavedAtmos[inst] then
			FastModeController.SavedAtmos[inst] = {
				Density = inst.Density,
				Haze = inst.Haze,
				Glare = inst.Glare,
			}
		end
		pcall(function()
			inst.Density = 0
			inst.Haze = 0
			inst.Glare = 0
		end)
		return
	end

	if inst:IsA("Decal") or inst:IsA("Texture") then
		local lp = Players.LocalPlayer
		local char = lp and lp.Character
		if char and inst:IsDescendantOf(char) then
			return
		end
		if inst.Transparency < 1 then
			if FastModeController.SavedTransparency[inst] == nil then
				FastModeController.SavedTransparency[inst] = inst.Transparency
			end
			pcall(function() inst.Transparency = 1 end)
		end
		return
	end

	if inst:IsA("BasePart") and not inst:IsA("Terrain") then
		if inst.CastShadow then
			if FastModeController.SavedCastShadow[inst] == nil then
				FastModeController.SavedCastShadow[inst] = true
			end
			pcall(function() inst.CastShadow = false end)
		end
		if inst.Material ~= Enum.Material.SmoothPlastic then
			if FastModeController.SavedMaterial[inst] == nil then
				FastModeController.SavedMaterial[inst] = inst.Material
			end
			pcall(function() inst.Material = Enum.Material.SmoothPlastic end)
		end
		if inst.Reflectance ~= 0 then
			if FastModeController.SavedReflectance[inst] == nil then
				FastModeController.SavedReflectance[inst] = inst.Reflectance
			end
			pcall(function() inst.Reflectance = 0 end)
		end
	end
end

function FastModeController.DisconnectListeners()
	if FastModeController.WorkspaceConn then
		pcall(function() FastModeController.WorkspaceConn:Disconnect() end)
		FastModeController.WorkspaceConn = nil
	end
	if FastModeController.LightingConn then
		pcall(function() FastModeController.LightingConn:Disconnect() end)
		FastModeController.LightingConn = nil
	end
end

function FastModeController.SetEnabled(enable, immediate)
	local want = enable == true
	if FastModeController.Enabled == want then
		return
	end
	FastModeController.Enabled = want
	FastModeController.RunToken = FastModeController.RunToken + 1
	local token = FastModeController.RunToken
	FastModeController.DisconnectListeners()

	if want then
		if not FastModeController.SavedLighting then
			local savedL = {}
			pcall(function() savedL.GlobalShadows = Lighting.GlobalShadows end)
			pcall(function() savedL.FogEnd = Lighting.FogEnd end)
			pcall(function() savedL.EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale end)
			pcall(function() savedL.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale end)
			pcall(function() savedL.ShadowSoftness = Lighting.ShadowSoftness end)
			FastModeController.SavedLighting = savedL
		end
		pcall(function() Lighting.GlobalShadows = false end)
		pcall(function() Lighting.FogEnd = 9e9 end)
		pcall(function() Lighting.EnvironmentDiffuseScale = 0 end)
		pcall(function() Lighting.EnvironmentSpecularScale = 0 end)
		pcall(function() Lighting.ShadowSoftness = 0 end)

		local terrain = workspace:FindFirstChildOfClass("Terrain")
		if terrain then
			if not FastModeController.SavedTerrain then
				local savedT = {}
				pcall(function() savedT.WaterWaveSize = terrain.WaterWaveSize end)
				pcall(function() savedT.WaterWaveSpeed = terrain.WaterWaveSpeed end)
				pcall(function() savedT.WaterReflectance = terrain.WaterReflectance end)
				pcall(function() savedT.WaterTransparency = terrain.WaterTransparency end)
				FastModeController.SavedTerrain = savedT
			end
			pcall(function()
				terrain.WaterWaveSize = 0
				terrain.WaterWaveSpeed = 0
				terrain.WaterReflectance = 0
				terrain.WaterTransparency = 0
			end)
		end

		pcall(function()
			local renderSettings = settings().Rendering
			if renderSettings then
				if FastModeController.SavedQuality == nil then
					FastModeController.SavedQuality = renderSettings.QualityLevel
				end
				renderSettings.QualityLevel = Enum.QualityLevel.Level01
			end
		end)

		for _, child in ipairs(Lighting:GetChildren()) do
			FastModeController.ApplyToInstance(child)
		end

		FastModeController.LightingConn = Lighting.ChildAdded:Connect(function(child)
			if FastModeController.Enabled then
				FastModeController.ApplyToInstance(child)
			end
		end)
		FastModeController.WorkspaceConn = workspace.DescendantAdded:Connect(function(desc)
			if FastModeController.Enabled then
				FastModeController.ApplyToInstance(desc)
			end
		end)

		task.spawn(function()
			local list = workspace:GetDescendants()
			local count = 0
			for _, desc in ipairs(list) do
				if FastModeController.RunToken ~= token or not FastModeController.Enabled then
					return
				end
				FastModeController.ApplyToInstance(desc)
				count = count + 1
				if count >= 400 then
					count = 0
					task.wait()
				end
			end
		end)
	else
		local savedL = FastModeController.SavedLighting
		if savedL then
			pcall(function() if savedL.GlobalShadows ~= nil then Lighting.GlobalShadows = savedL.GlobalShadows end end)
			pcall(function() if savedL.FogEnd ~= nil then Lighting.FogEnd = savedL.FogEnd end end)
			pcall(function() if savedL.EnvironmentDiffuseScale ~= nil then Lighting.EnvironmentDiffuseScale = savedL.EnvironmentDiffuseScale end end)
			pcall(function() if savedL.EnvironmentSpecularScale ~= nil then Lighting.EnvironmentSpecularScale = savedL.EnvironmentSpecularScale end end)
			pcall(function() if savedL.ShadowSoftness ~= nil then Lighting.ShadowSoftness = savedL.ShadowSoftness end end)
			FastModeController.SavedLighting = nil
		end

		local terrain = workspace:FindFirstChildOfClass("Terrain")
		local savedT = FastModeController.SavedTerrain
		if terrain and savedT then
			pcall(function()
				if savedT.WaterWaveSize ~= nil then terrain.WaterWaveSize = savedT.WaterWaveSize end
				if savedT.WaterWaveSpeed ~= nil then terrain.WaterWaveSpeed = savedT.WaterWaveSpeed end
				if savedT.WaterReflectance ~= nil then terrain.WaterReflectance = savedT.WaterReflectance end
				if savedT.WaterTransparency ~= nil then terrain.WaterTransparency = savedT.WaterTransparency end
			end)
			FastModeController.SavedTerrain = nil
		end

		if FastModeController.SavedQuality ~= nil then
			local prevQ = FastModeController.SavedQuality
			FastModeController.SavedQuality = nil
			pcall(function()
				local renderSettings = settings().Rendering
				if renderSettings then
					renderSettings.QualityLevel = prevQ
				end
			end)
		end

		local function restoreTables()
			local step = 0
			local function bump()
				if immediate then
					return false
				end
				step = step + 1
				if step >= 500 then
					step = 0
					task.wait()
					return FastModeController.RunToken ~= token or FastModeController.Enabled
				end
				return false
			end

			for inst, val in pairs(FastModeController.SavedEnabled) do
				if inst and inst.Parent then pcall(function() inst.Enabled = val end) end
				FastModeController.SavedEnabled[inst] = nil
				if bump() then return end
			end
			for inst, val in pairs(FastModeController.SavedVisible) do
				if inst and inst.Parent then pcall(function() inst.Visible = val end) end
				FastModeController.SavedVisible[inst] = nil
				if bump() then return end
			end
			for inst, val in pairs(FastModeController.SavedAtmos) do
				if inst and inst.Parent then
					pcall(function()
						inst.Density = val.Density
						inst.Haze = val.Haze
						inst.Glare = val.Glare
					end)
				end
				FastModeController.SavedAtmos[inst] = nil
				if bump() then return end
			end
			for inst, val in pairs(FastModeController.SavedTransparency) do
				if inst and inst.Parent then pcall(function() inst.Transparency = val end) end
				FastModeController.SavedTransparency[inst] = nil
				if bump() then return end
			end
			for inst, val in pairs(FastModeController.SavedCastShadow) do
				if inst and inst.Parent then pcall(function() inst.CastShadow = val end) end
				FastModeController.SavedCastShadow[inst] = nil
				if bump() then return end
			end
			for inst, val in pairs(FastModeController.SavedMaterial) do
				if inst and inst.Parent then pcall(function() inst.Material = val end) end
				FastModeController.SavedMaterial[inst] = nil
				if bump() then return end
			end
			for inst, val in pairs(FastModeController.SavedReflectance) do
				if inst and inst.Parent then pcall(function() inst.Reflectance = val end) end
				FastModeController.SavedReflectance[inst] = nil
				if bump() then return end
			end
		end

		if immediate then
			restoreTables()
		else
			task.spawn(restoreTables)
		end
	end
end

-- ============================================================================
-- MODULE 7.8: SettingsManager (v5.40 - Persistent Auto-Save & Auto-Load Config)
-- ============================================================================
local SETTINGS_FILE = "ZxT_HubSettings_v1.json"

local SettingsManager = {
	Loading = false,
	PendingFastMode = false,
}

local NON_PERSIST_TOGGLES = {
	AutoRaid = true,
	AutoBoss = true,
	AutoQuestFarm = true,
	Enabled = true,
}

local function roundDec(val, decimals)
	local f = 10 ^ decimals
	return math.floor(val * f + 0.5) / f
end

function SettingsManager.Save(nav)
	if SettingsManager.Loading or not nav then
		return false
	end
	if type(writefile) ~= "function" then
		return false
	end

	local bossSel = {}
	for _, def in ipairs(BOSS_TARGETS) do
		bossSel[def.Name] = BossController.Config.Selected[def.Name] == true
	end

	local payload = {
		Version = 553,
		RaidDifficulty = RaidController.Config.Difficulty,
		RaidSafeMode = RaidController.Config.SafeLeechMode == true,
		RaidSafeHeight = RaidController.Config.SafeHeight,
		RaidHopInterval = RaidController.Config.HopInterval,
		RaidArenaMinY = RaidController.Config.ArenaMinY,
		BossSelected = bossSel,
		BossAutoHop = BossController.Config.AutoServerHop == true,
		BossHoldSoonMin = BossController.Config.HoldSoonMinutes,
		CycleAbilities = nav.Config.CycleAbilities == true,
		WeaponMode = ActionDispatcher.Config.WeaponMode,
		FastCooldown = ActionDispatcher.Config.FastCooldown,
		MobHopInterval = nav.Config.HopInterval,
		AutoAuraA = nav.Config.AutoAuraA == true,
		AutoAuraB = nav.Config.AutoAuraB == true,
		AutoAllocate = nav.Config.AutoAllocate == true,
		SelectedStat = nav.Config.SelectedStat,
		FastMode = FastModeController.Enabled == true,
	}

	local ok = pcall(function()
		writefile(SETTINGS_FILE, HttpService:JSONEncode(payload))
	end)
	return ok
end

function SettingsManager.Load(nav)
	if not nav or type(isfile) ~= "function" or type(readfile) ~= "function" then
		return false
	end

	local ok, raw = pcall(function()
		if isfile(SETTINGS_FILE) then
			return readfile(SETTINGS_FILE)
		end
		return nil
	end)
	if not ok or type(raw) ~= "string" or #raw < 2 then
		return false
	end

	local dok, data = pcall(HttpService.JSONDecode, HttpService, raw)
	if not dok or type(data) ~= "table" then
		return false
	end

	SettingsManager.Loading = true
	pcall(function()
		if type(data.RaidDifficulty) == "string" and table.find(RAID_DIFFICULTIES, data.RaidDifficulty) then
			RaidController.Config.Difficulty = data.RaidDifficulty
		end
		if type(data.RaidSafeMode) == "boolean" then
			RaidController.Config.SafeLeechMode = data.RaidSafeMode
		end
		if type(data.RaidSafeHeight) == "number" then
			RaidController.Config.SafeHeight = roundDec(math.clamp(data.RaidSafeHeight, 40, 200), 0)
		end
		if type(data.RaidHopInterval) == "number" then
			RaidController.Config.HopInterval = roundDec(math.clamp(data.RaidHopInterval, 0.05, 1.5), 2)
		end
		if type(data.RaidArenaMinY) == "number" then
			RaidController.Config.ArenaMinY = roundDec(math.clamp(data.RaidArenaMinY, 500, 10000), 0)
		end

		if type(data.BossSelected) == "table" then
			for _, def in ipairs(BOSS_TARGETS) do
				if type(data.BossSelected[def.Name]) == "boolean" then
					BossController.Config.Selected[def.Name] = data.BossSelected[def.Name]
				end
			end
		end
		if type(data.BossAutoHop) == "boolean" then
			BossController.Config.AutoServerHop = data.BossAutoHop
		end
		if type(data.BossHoldSoonMin) == "number" then
			BossController.Config.HoldSoonMinutes = roundDec(math.clamp(data.BossHoldSoonMin, 0, 20), 0)
		end

		if type(data.CycleAbilities) == "boolean" then
			nav.Config.CycleAbilities = data.CycleAbilities
		end
		if type(data.WeaponMode) == "string" and table.find(nav.WeaponModes, data.WeaponMode) then
			ActionDispatcher.Config.WeaponMode = data.WeaponMode
			ActionDispatcher.InvalidateCache()
		end
		if type(data.FastCooldown) == "number" then
			ActionDispatcher.Config.FastCooldown = roundDec(math.clamp(data.FastCooldown, 0.05, 0.25), 2)
		end
		if type(data.MobHopInterval) == "number" then
			nav.Config.HopInterval = roundDec(math.clamp(data.MobHopInterval, 0.05, 2.0), 2)
		end

		if type(data.AutoAuraA) == "boolean" then
			nav.Config.AutoAuraA = data.AutoAuraA
		end
		if type(data.AutoAuraB) == "boolean" then
			nav.Config.AutoAuraB = data.AutoAuraB
		end
		if type(data.AutoAllocate) == "boolean" then
			nav.Config.AutoAllocate = data.AutoAllocate
		end
		if type(data.SelectedStat) == "string" and table.find(nav.StatOptions, data.SelectedStat) then
			nav.Config.SelectedStat = data.SelectedStat
		end
		SettingsManager.PendingFastMode = (data.FastMode == true)
	end)
	SettingsManager.Loading = false
	return true
end

-- ============================================================================
-- MODULE 8: NavController
-- ============================================================================
local MINI_ICON_ASSET = "" --  trng  dng nh GitHub; in rbxassetid://... nu dng nh Roblox
local MINI_ICON_URL = "https://raw.githubusercontent.com/anhmeke29-glitch/Script-ZxT/main/ZxT_MiniIcon.jpg"
local MINI_ICON_FILE = "ZxT_MiniIcon_v1.jpg"
local LED_SPEED = 140 -- Tc  xoay c nh (/giy)
local LED_STEP = 0.03 -- Nhp cp nht c nh (~33 FPS) cho nh my

local NavController = {
	Config = {
		Enabled = false,
		AutoQuestFarm = false,
		HopInterval = 0.45,
		CycleAbilities = false,
		HitboxSize = 26,
		AutoAuraA = false,
		AutoAuraB = false,
		AutoAllocate = false,
		SelectedStat = "Melee",
		HeightOffset = 8.5,
		SafeHoverOffset = 22,
		HopRadius = 180,
		MaxSearchRadius = 2500,
		SmoothAlpha = 0.45,
		AttackRange = 32,
		WorkspaceFolderName = "Monster.Mon",
		WorkspaceFolder = nil,
		StatusInterval = 0.35,
	},
	State = {
		Connections = {},
		Gui = nil,
		Panel = nil,
		Content = nil,
		StatusLabel = nil,
		Target = nil,
		HitCurrentTarget = false,
		HopIndex = 1,
		HopTimer = 0,
		CandidateCount = 0,
		Distance = 0,
		StatusTimer = 0,
		LastMobPos = nil,
		LastMobName = "",
		LastFarmCFrame = nil,
		LastInstantPrepareAt = 0,
		SpawnPointCache = {},
		LastFarmLabel = "Last Spot",
		CollisionCache = setmetatable({}, { __mode = "k" }),
		CharacterParts = {},
		CharPartConns = {},
		CachedMobs = {},
		CachedMobQuery = "",
		LastMobScan = -10,
		NoMobSince = 0,
		TravelMobKey = "",
		LastNpcSeekAt = -10,
		Stopped = false,
		RefreshFns = {},
		LedGradients = {},
		LedAngle = 0,
		LedTimer = 0,
		LastAntiAfkPulse = 0,
	},
	StatOptions = { "Melee", "Defense", "Sword", "Fruit" },
	WeaponModes = { "Auto", "Melee", "Sword", "Fruit" },
	WeaponModeLabels = {
		Auto = _vn("T~E1~BB~B1 nh~E1~BA~ADn (~C4~90ang c~E1~BA~A7m / ~C4~90~E1~BB~95i kho)"),
		Melee = _vn("T~E1~BB~B1 c~E1~BA~A7m: V~C3~B5 (Melee)"),
		Sword = _vn("T~E1~BB~B1 c~E1~BA~A7m: Ki~E1~BA~BFm (Sword)"),
		Fruit = _vn("T~E1~BB~B1 c~E1~BA~A7m: Tr~C3~A1i (Fruit)"),
	},
	UI = {},
}

NavController.LocalPlayer = Players.LocalPlayer

function NavController:Connect(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(self.State.Connections, connection)
	return connection
end

function NavController:ResolveFolder(path)
	local current = workspace
	for segment in string.gmatch(path, "[^%.]+") do
		if segment ~= "workspace" and segment ~= "Workspace" then
			current = current and current:FindFirstChild(segment)
		end
		if not current then
			return nil
		end
	end
	return current
end

function NavController:GetDefaultFolder()
	local mon = self:ResolveFolder("Monster.Mon")
	if mon then
		self.Config.WorkspaceFolderName = "Monster.Mon"
		return mon
	end
	local monster = self:ResolveFolder("Monster")
	if monster then
		self.Config.WorkspaceFolderName = "Monster"
		return monster
	end
	return self:ResolveFolder(self.Config.WorkspaceFolderName)
end

function NavController:GetCharacterRoot()
	local character = self.LocalPlayer.Character
	if not character then
		return nil, nil
	end
	return character, character:FindFirstChild("HumanoidRootPart")
end

function NavController:IsValidNpc(model)
	if not model or not model:IsA("Model") or model == self.LocalPlayer.Character then
		return false
	end
	if Players:GetPlayerFromCharacter(model) then
		return false
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or not root:IsA("BasePart") then
		return false
	end
	return humanoid.Health > 0
end

local function stripLevelTag(name)
	return string.gsub(string.gsub(tostring(name or ""), "%s*%[.-%]", ""), "^%s*(.-)%s*$", "%1")
end

local function extractLevelTag(name)
	local num = string.match(tostring(name or ""), "%[%D*(%d+)%D*%]")
	return tonumber(num)
end

function NavController:CollectMonsterModels()
	local models = {}
	local seen = {}
	local function addFolders(container, depth)
		if not container or not container.Parent or depth > 3 then
			return
		end
		for _, obj in ipairs(container:GetChildren()) do
			if obj:IsA("Model") then
				if not seen[obj] then
					seen[obj] = true
					table.insert(models, obj)
				end
			elseif obj:IsA("Folder") then
				addFolders(obj, depth + 1)
			end
		end
	end

	local folder = self.Config.WorkspaceFolder
	if not folder or not folder.Parent then
		folder = self:GetDefaultFolder()
		self.Config.WorkspaceFolder = folder
	end
	local monsterRoot = workspace:FindFirstChild("Monster")
	if monsterRoot then
		addFolders(monsterRoot, 1)
	end
	local mobRoot = workspace:FindFirstChild("MOB")
	if mobRoot and mobRoot ~= monsterRoot then
		addFolders(mobRoot, 1)
	end
	if folder and folder.Parent and (not monsterRoot or not folder:IsDescendantOf(monsterRoot)) and (not mobRoot or not folder:IsDescendantOf(mobRoot)) then
		addFolders(folder, 1)
	end
	return models
end

function NavController:HasLiveMob(mobName)
	local cleanTarget = string.lower(stripLevelTag(mobName))
	local normTarget = normalizeKey(cleanTarget)
	if cleanTarget == "" then
		return false
	end
	local models = self:CollectMonsterModels()
	for _, model in ipairs(models) do
		if self:IsValidNpc(model) then
			local mClean = string.lower(stripLevelTag(model.Name))
			if mClean == cleanTarget or (normTarget ~= "" and normalizeKey(mClean) == normTarget) then
				return true
			end
		end
	end
	return false
end

function NavController:GetMatchingMobs(mobName, forceRefresh)
	local _, root = self:GetCharacterRoot()
	if not root then
		return {}
	end

	local cleanTarget = string.lower(stripLevelTag(mobName))
	local normTarget = normalizeKey(cleanTarget)
	local exactLower = string.lower(tostring(mobName or ""))

	if self.Config.AutoQuestFarm and cleanTarget == "" and exactLower == "" then
		return {}
	end

	local state = self.State
	local now = os.clock()
	local queryKey = (self.Config.AutoQuestFarm and "Q:" or "F:") .. exactLower
	local scanCooldown = (#state.CachedMobs == 0) and 0.25 or 0.18

	if not forceRefresh and state.CachedMobQuery == queryKey and (now - state.LastMobScan) < scanCooldown then
		if #state.CachedMobs == 0 then
			return state.CachedMobs
		end
		local alive = {}
		for _, entry in ipairs(state.CachedMobs) do
			if self:IsValidNpc(entry.Model) then
				entry.Dist = (entry.Model.HumanoidRootPart.Position - root.Position).Magnitude
				table.insert(alive, entry)
			end
		end
		state.CachedMobs = alive
		if #alive > 0 then
			return alive
		end
	end

	state.LastMobScan = now
	state.CachedMobQuery = queryKey

	local playerLvl = QuestManager.GetPlayerLevel(self.LocalPlayer)
	local maxAllowedLvl = playerLvl + 60
	local exactList = {}
	local models = self:CollectMonsterModels()

	for _, model in ipairs(models) do
		if self:IsValidNpc(model) then
			local mLow = string.lower(model.Name)
			local mClean = string.lower(stripLevelTag(model.Name))
			local hum = model:FindFirstChildOfClass("Humanoid")
			local dClean = (hum and type(hum.DisplayName) == "string" and hum.DisplayName ~= "")
				and string.lower(stripLevelTag(hum.DisplayName))
				or ""
			local mobLvl = extractLevelTag(model.Name) or extractLevelTag(dClean) or tonumber(model:GetAttribute("Level"))

			local levelOk = (not self.Config.AutoQuestFarm) or (cleanTarget ~= "") or (mobLvl == nil) or (mobLvl <= maxAllowedLvl)

			if levelOk then
				local isExact = (exactLower ~= "" and mLow == exactLower)
					or (cleanTarget ~= "" and (mClean == cleanTarget or dClean == cleanTarget))
					or (normTarget ~= "" and (normalizeKey(mClean) == normTarget or (dClean ~= "" and normalizeKey(dClean) == normTarget)))
					or (not self.Config.AutoQuestFarm and exactLower == "" and cleanTarget == "")

				if isExact then
					local dist = (model.HumanoidRootPart.Position - root.Position).Magnitude
					if self.Config.AutoQuestFarm or dist <= self.Config.MaxSearchRadius then
						table.insert(exactList, { Model = model, Dist = dist })
					end
				end
			end
		end
	end

	if #exactList == 0 and self.Config.AutoQuestFarm then
		local targetLvl = extractLevelTag(mobName) or QuestManager.State.ActiveBoardLevel
		if targetLvl then
			local wantBoss = QuestManager.State.ActiveIsBoss == true
			local lvlFallback = {}
			for _, model in ipairs(models) do
				if self:IsValidNpc(model) then
					local mobLvl = extractLevelTag(model.Name) or tonumber(model:GetAttribute("Level"))
					if mobLvl == targetLvl then
						local pName = model.Parent and string.lower(model.Parent.Name) or ""
						local isBossFolder = (pName == "boss" or pName == "mob")
						local dist = (model.HumanoidRootPart.Position - root.Position).Magnitude
						if (wantBoss and isBossFolder) or (not wantBoss and not isBossFolder) then
							table.insert(exactList, { Model = model, Dist = dist })
						elseif not wantBoss then
							table.insert(lvlFallback, { Model = model, Dist = dist })
						end
					end
				end
			end
			if #exactList == 0 and #lvlFallback > 0 then
				exactList = lvlFallback
			end
		end
	end

	table.sort(exactList, function(a, b)
		if math.abs(a.Dist - b.Dist) < 2 then
			return a.Model:GetDebugId() < b.Model:GetDebugId()
		end
		return a.Dist < b.Dist
	end)

	state.CachedMobs = exactList
	return exactList
end

local SEA3_MOB_COORDS = {
	["deep diver"] = Vector3.new(1530, 36, 925),
	["fugitive"] = Vector3.new(2839, 36, 1115),
	["deep one villager"] = Vector3.new(3400, 204, 880),
	["fishman guardian"] = Vector3.new(1780, 36, 295),
	["the deep one"] = Vector3.new(2930, 36, 85),
	["fishman king's guard"] = Vector3.new(1943, 36, -251),
	["jungle gorilla"] = Vector3.new(4301, 46, 9286),
	["windclaw"] = Vector3.new(703, 749, -17526),
	["wilderness gorilla"] = Vector3.new(4785, 46, 10104),
	["jungle ape"] = Vector3.new(5527, 46, 9760),
	["cyborg gorilla"] = Vector3.new(5877, 46, 9377),
	["ocean gladiator"] = Vector3.new(-116, 45, -9150),
	["ripcurrent raider"] = Vector3.new(-727, 15, -8676),
	["gravestorm"] = Vector3.new(1103, 781, -17458),
	["tidal warrior"] = Vector3.new(-70, 86, -8251),
	["deepfire combatant"] = Vector3.new(-5075, 23, -51),
	["electro abyss warrior"] = Vector3.new(-5146, 23, 1065),
	["inferno diver"] = Vector3.new(-5906, 23, 440),
	["tempest tidebreaker"] = Vector3.new(-7406, 43, 504),
	["abyssal swordsman"] = Vector3.new(-8250, 179, 234),
	["rogue prisoner"] = Vector3.new(11006, 78, 230),
	["prisoner buccaneer"] = Vector3.new(11821, 79, 398),
	["prisoner of gravity"] = Vector3.new(12297, 79, 955),
	["obsidian seeker"] = Vector3.new(-7635, 102, 11648),
	["dark warden"] = Vector3.new(20012, 14402, 19759),
	["vaelyric"] = Vector3.new(1310, 948, -17901),
	["forgotten delver"] = Vector3.new(-8667, 99, 10623),
	["blackreach scout"] = Vector3.new(-8482, 51, 12556),
	["nightbound explorer"] = Vector3.new(-8556, 99, 11326),
	["ruinstep nomad"] = Vector3.new(-8816, 50, 13226),
	["ancient wayfarer"] = Vector3.new(-9132, 49, 11791),
	["depths voyager"] = Vector3.new(-9925, 51, 12205),
	["allosaurus"] = Vector3.new(-10549, 134, 12148),
	["spinosaurus"] = Vector3.new(-10612, 119, 10424),
}

function NavController:FindStreamedOutMobCFrame(mobName)
	local cleanTarget = string.lower(stripLevelTag(mobName))
	local normTarget = normalizeKey(cleanTarget)
	local targetLvl = extractLevelTag(mobName) or QuestManager.State.ActiveBoardLevel
	if cleanTarget == "" and not targetLvl then
		return nil, nil
	end

	local function checkModel(model)
		if not model or not model:IsA("Model") or model == self.LocalPlayer.Character then
			return nil
		end
		local mClean = string.lower(stripLevelTag(model.Name))
		local mobLvl = extractLevelTag(model.Name) or tonumber(model:GetAttribute("Level"))
		local matched = (cleanTarget ~= "" and (mClean == cleanTarget or (normTarget ~= "" and normalizeKey(mClean) == normTarget)))
			or (cleanTarget == "" and targetLvl ~= nil and mobLvl == targetLvl)
		if not matched then
			return nil
		end
		local hrp = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
		if hrp and hrp:IsA("BasePart") then
			return CFrame.new(hrp.Position)
		end
		local ok, cf = pcall(model.GetPivot, model)
		if ok and typeof(cf) == "CFrame" and cf.Position.Magnitude > 5 then
			return CFrame.new(cf.Position)
		end
		return nil
	end

	-- 1. Qut Model qui  xa trong workspace.Monster / workspace.MOB (k c khi HumanoidRootPart cha stream ti)
	for _, model in ipairs(self:CollectMonsterModels()) do
		local cf = checkModel(model)
		if cf then
			return cf, model.Name
		end
	end

	-- 2. Qut trong ReplicatedStorage.MOB / ReplicatedStorage.Monster (nu game ct qui  xa vo ReplicatedStorage)
	local rsContainers = {}
	for _, rName in ipairs({ "MOB", "Monster" }) do
		local r = ReplicatedStorage:FindFirstChild(rName)
		if r then table.insert(rsContainers, r) end
	end
	for _, container in ipairs(rsContainers) do
		if container then
			for _, obj in ipairs(container:GetChildren()) do
				if obj:IsA("Model") then
					local cf = checkModel(obj)
					if cf then
						return cf, obj.Name
					end
				elseif obj:IsA("Folder") then
					for _, sub in ipairs(obj:GetChildren()) do
						if sub:IsA("Model") then
							local cf = checkModel(sub)
							if cf then
								return cf, sub.Name
							end
						end
					end
				end
			end
		end
	end

	return nil, nil
end

function NavController:FindMobWaitCFrame(mobName, questRec, playerLevel)
	local cleanTarget = string.lower(stripLevelTag(mobName))
	local normTarget = normalizeKey(cleanTarget)

	-- 1. u tin c ta  tht ca Model qui  xa (k c cha ti xong HumanoidRootPart)
	local farCf, farName = self:FindStreamedOutMobCFrame(mobName)
	if farCf then
		if cleanTarget ~= "" then
			self.State.SpawnPointCache[cleanTarget] = farCf
		end
		return farCf, farName or mobName
	end

	-- 2. Ta   lu trong phin hoc bng ta  chun Sea 3
	if cleanTarget ~= "" then
		local cached = self.State.SpawnPointCache[cleanTarget]
		if cached and typeof(cached) == "CFrame" then
			return cached, mobName
		end

		local sea3Pos = SEA3_MOB_COORDS[cleanTarget]
		if not sea3Pos and normTarget ~= "" then
			for k, v in pairs(SEA3_MOB_COORDS) do
				if normalizeKey(k) == normTarget then
					sea3Pos = v
					break
				end
			end
		end
		if sea3Pos then
			local cf = CFrame.new(sea3Pos)
			self.State.SpawnPointCache[cleanTarget] = cf
			return cf, mobName
		end
	end

	-- 3. Ta  trc tip trong QuestManager module (nu c)
	if questRec and typeof(questRec.Position) == "Vector3" and questRec.Position.Magnitude > 5 then
		return CFrame.new(questRec.Position), mobName
	end

	-- 4. Qut cc th mc im Spawn trong workspace
	if cleanTarget ~= "" then
		local spawnFolders = {}
		for _, sName in ipairs({ "MobSpawn", "MobSpawns", "Spawns", "MonsterSpawn", "MonsterSpawns", "EnemySpawns" }) do
			local sf = workspace:FindFirstChild(sName)
			if sf then table.insert(spawnFolders, sf) end
		end
		for _, folder in ipairs(spawnFolders) do
			if folder then
				for _, obj in ipairs(folder:GetChildren()) do
					local oClean = string.lower(stripLevelTag(obj.Name))
					if oClean == cleanTarget or (normTarget ~= "" and normalizeKey(oClean) == normTarget) then
						local part = obj:IsA("BasePart") and obj or (obj:IsA("Model") and (obj:FindFirstChild("HumanoidRootPart") or obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart")))
						if part then
							local cf = CFrame.new(part.Position)
							self.State.SpawnPointCache[cleanTarget] = cf
							return cf, obj.Name
						end
					end
				end
			end
		end
	end

	-- 5. Uu tien NPC Quest dung sat muc cap (<= 25 cap) de tranh roi nham ve dao cu
	local targetLvl = extractLevelTag(mobName)
		or (questRec and questRec.Level)
		or QuestManager.State.ActiveBoardLevel
		or playerLevel
	local npc = QuestManager.FindNpcForQuest(questRec, playerLevel)
	local npcCf = QuestManager.GetNpcCFrame(npc)
	if npc and npcCf and targetLvl and math.abs(npc.Level - targetLvl) <= 25 then
		return CFrame.new(npcCf.Position), npc.Name
	end

	-- 6. Fallback theo dao cua nhiem vu cung muc cap (giai quyet moi Boss 4375+ khong co trong bang toa do)
	if targetLvl then
		local records = QuestManager.LoadFromModule()
		local bestLowerPos, bestLowerDiff, bestLowerName = nil, math.huge, nil
		local bestAnyPos, bestAnyDiff, bestAnyName = nil, math.huge, nil
		for _, rec in ipairs(records) do
			local rClean = string.lower(stripLevelTag(rec.MobName))
			local rNorm = normalizeKey(rClean)
			local rPos = nil
			local cachedRec = rClean ~= "" and self.State.SpawnPointCache[rClean] or nil
			if cachedRec and typeof(cachedRec) == "CFrame" then
				rPos = cachedRec.Position
			elseif rClean ~= "" then
				rPos = SEA3_MOB_COORDS[rClean]
				if not rPos and rNorm ~= "" then
					for k, v in pairs(SEA3_MOB_COORDS) do
						if normalizeKey(k) == rNorm then
							rPos = v
							break
						end
					end
				end
			end
			if rPos and rPos.Y <= 2000 then
				local diff = math.abs(rec.Level - targetLvl)
				if rec.Level <= targetLvl and diff <= 75 and diff < bestLowerDiff then
					bestLowerDiff = diff
					bestLowerPos = rPos
					bestLowerName = rec.MobName
				end
				if diff <= 75 and diff < bestAnyDiff then
					bestAnyDiff = diff
					bestAnyPos = rPos
					bestAnyName = rec.MobName
				end
			end
		end
		local chosenPos = bestLowerPos or bestAnyPos
		local chosenName = bestLowerName or bestAnyName
		if chosenPos then
			return CFrame.new(chosenPos), (chosenName or mobName or "Island")
		end
	end

	-- 7. Fallback cuoi cung: bay toi NPC Quest dung muc cap (chi nhan neu lech <= 75 cap)
	if npcCf then
		return CFrame.new(npcCf.Position), npc.Name
	end
	return nil, nil
end

function NavController:DoesModelMatchQuest(model, desiredMobName)
	if not self:IsValidNpc(model) then
		return false
	end
	if not self.Config.AutoQuestFarm then
		return true
	end
	local cleanTarget = string.lower(stripLevelTag(desiredMobName))
	local normTarget = normalizeKey(cleanTarget)
	local targetLvl = extractLevelTag(desiredMobName) or QuestManager.State.ActiveBoardLevel
	if cleanTarget == "" and not targetLvl then
		return false
	end

	local mClean = string.lower(stripLevelTag(model.Name))
	local hum = model:FindFirstChildOfClass("Humanoid")
	local dClean = (hum and type(hum.DisplayName) == "string" and hum.DisplayName ~= "")
		and string.lower(stripLevelTag(hum.DisplayName))
		or ""

	if cleanTarget ~= "" then
		if mClean == cleanTarget or dClean == cleanTarget then
			return true
		end
		if normTarget ~= "" and (normalizeKey(mClean) == normTarget or (dClean ~= "" and normalizeKey(dClean) == normTarget)) then
			return true
		end
	end

	if targetLvl then
		local mobLvl = extractLevelTag(model.Name) or tonumber(model:GetAttribute("Level"))
		if mobLvl == targetLvl then
			local wantBoss = QuestManager.State.ActiveIsBoss == true
			local pName = model.Parent and string.lower(model.Parent.Name) or ""
			local isBossFolder = (pName == "boss" or pName == "mob")
			if (wantBoss and isBossFolder) or (not wantBoss) then
				return true
			end
		end
	end

	return false
end

function NavController:SelectHopTarget(mobName, advanceHop)
	local list = self:GetMatchingMobs(mobName)
	self.State.CandidateCount = #list
	if #list == 0 then
		return nil, 0, list
	end

	if #list == 1 then
		self.State.HopIndex = 1
		return list[1].Model, list[1].Dist, list
	end

	local anchorPos = list[1].Model.HumanoidRootPart.Position
	local localGroup = {}
	for _, entry in ipairs(list) do
		if (entry.Model.HumanoidRootPart.Position - anchorPos).Magnitude <= self.Config.HopRadius then
			table.insert(localGroup, entry)
		end
	end
	if #localGroup == 0 then
		localGroup = list
	end

	if advanceHop then
		self.State.HopIndex = (self.State.HopIndex % #localGroup) + 1
	elseif self.State.HopIndex > #localGroup then
		self.State.HopIndex = 1
	end

	local chosen = localGroup[self.State.HopIndex]
	return chosen.Model, chosen.Dist, list
end

function NavController:SetHoverStabilizer(root, active)
	if not active then
		local bv = self.State.HoverBV
		if bv and bv.Parent then
			pcall(bv.Destroy, bv)
		end
		self.State.HoverBV = nil
		if root then
			local stray = root:FindFirstChild("ZxT_HoverHold")
			if stray then
				pcall(stray.Destroy, stray)
			end
		end
		return
	end

	if not root or not root.Parent then
		return
	end
	local bv = self.State.HoverBV
	if not bv or bv.Parent ~= root then
		if bv and bv.Parent then
			pcall(bv.Destroy, bv)
		end
		local existing = root:FindFirstChild("ZxT_HoverHold")
		if existing and existing:IsA("BodyVelocity") then
			bv = existing
		else
			bv = Instance.new("BodyVelocity")
			bv.Name = "ZxT_HoverHold"
			bv.MaxForce = Vector3.new(100000, 100000, 100000)
			bv.P = 12500
			bv.Velocity = Vector3.zero
			bv.Parent = root
		end
		self.State.HoverBV = bv
	end
	bv.Velocity = Vector3.zero
end

function NavController:RestoreCollisions()
	local _, root = self:GetCharacterRoot()
	self:SetHoverStabilizer(root, false)
	for part, original in pairs(self.State.CollisionCache) do
		if part and part.Parent then
			part.CanCollide = original
		end
		self.State.CollisionCache[part] = nil
	end
end

function NavController:SetAutoBoss(value)
	BossController.Config.Enabled = value
	if value then
		if RaidController.Config.Enabled then
			self:SetAutoRaid(false)
			if self.State.RefreshFns.AutoRaid then
				self.State.RefreshFns.AutoRaid()
			end
		end
		if self.Config.AutoQuestFarm then
			self:SetAutoQuestFarm(false)
			if self.State.RefreshFns.AutoQuestFarm then
				self.State.RefreshFns.AutoQuestFarm()
			end
		end
		if self.Config.Enabled then
			self:SetEnabled(false)
			if self.State.RefreshFns.Enabled then
				self.State.RefreshFns.Enabled()
			end
		end
		BossController.State.Status = "SCANNING"
		BossController.State.CurrentTarget = nil
		BossController.State.CurrentTargetName = BOSS_WAIT_TEXT
		BossController.State.CurrentTargetRoot = nil
		BossController.State.LastScanAt = -10
		BossController.State.LastBroadScanAt = -10
		BossController.State.SafeSeaHoverPos = nil
		BossController.State.NoBossSince = 0
		BossController.State.MidWaitScanned = false
		BossController.State.PreHopScanned = false
		BossController.State.HoldZeroSince = 0
		BossController.State.CurrentTargetWasInWorkspace = false
		BossController.State.Hopping = false
		BossController.State.NextHopRetryAt = 0
	else
		BossController.State.Status = "IDLE"
		BossController.State.CurrentTarget = nil
		BossController.State.CurrentTargetName = "none"
		BossController.State.CurrentTargetRoot = nil
		BossController.State.SafeSeaHoverPos = nil
		BossController.State.NoBossSince = 0
		BossController.State.MidWaitScanned = false
		BossController.State.PreHopScanned = false
		BossController.State.HoldZeroSince = 0
		BossController.State.CurrentTargetWasInWorkspace = false
		BossController.State.Hopping = false
		BossController.ClearHopResume()
		ActionDispatcher.ClearAimLock()
		TeleportManager.Cancel()
		HitboxExpander.RestoreAll()
		self:RestoreCollisions()
	end
end

function NavController:SetAutoRaid(value)
	RaidController.Config.Enabled = value
	if value then
		if BossController.Config.Enabled then
			self:SetAutoBoss(false)
			if self.State.RefreshFns.AutoBoss then
				self.State.RefreshFns.AutoBoss()
			end
		end
		if self.Config.AutoQuestFarm then
			self:SetAutoQuestFarm(false)
			if self.State.RefreshFns.AutoQuestFarm then
				self.State.RefreshFns.AutoQuestFarm()
			end
		end
		if self.Config.Enabled then
			self:SetEnabled(false)
			if self.State.RefreshFns.Enabled then
				self.State.RefreshFns.Enabled()
			end
		end
		RaidController.State.Status = "LOBBY_SEEK"
		RaidController.State.InArena = false
		RaidController.State.LowHpRetreating = false
		RaidController.State.DiedThisRun = false
		RaidController.State.SawEnemiesThisRun = false
		RaidController.State.LastArenaAnchor = nil
		RaidController.State.CachedArenaFolder = nil
		RaidController.State.CurrentTarget = nil
		RaidController.State.HitCurrentTarget = false
		RaidController.State.LobbyCooldownUntil = 0
		RaidController.State.ForcePortalUntil = 0
		RaidController.State.NextTpAt = 0
		RaidController.State.NextVoteAt = 0
		RaidController.State.Voting = false
		RaidController.State.VoteCount = 0
		RaidController.State.HopIndex = 1
		RaidController.State.HopTimer = 0
	else
		RaidController.State.Status = "IDLE"
		RaidController.State.InArena = false
		RaidController.State.LowHpRetreating = false
		RaidController.State.LastArenaAnchor = nil
		RaidController.State.CachedArenaFolder = nil
		RaidController.State.CurrentTarget = nil
		RaidController.State.HitCurrentTarget = false
		RaidController.State.ForcePortalUntil = 0
		RaidController.State.NextVoteAt = 0
		RaidController.State.Voting = false
		RaidController.State.VoteCount = 0
		RaidController.State.NextTpAt = 0
		ActionDispatcher.ClearAimLock()
		TeleportManager.Cancel()
		HitboxExpander.RestoreAll()
		self:RestoreCollisions()
	end
end

function NavController:SetAutoQuestFarm(value)
	self.Config.AutoQuestFarm = value
	if value then
		if BossController.Config.Enabled then
			self:SetAutoBoss(false)
			if self.State.RefreshFns.AutoBoss then
				self.State.RefreshFns.AutoBoss()
			end
		end
		if RaidController.Config.Enabled then
			self:SetAutoRaid(false)
			if self.State.RefreshFns.AutoRaid then
				self.State.RefreshFns.AutoRaid()
			end
		end
		self.Config.Enabled = true
		table.clear(QuestManager.State.Blacklist)
		table.clear(QuestManager.State.RemoteFails)
		QuestManager.State.NextTakeAt = 0
		QuestManager.State.LastStepAt = -10
		self.State.Target = nil
		self.State.HitCurrentTarget = false
		self.State.LastMobPos = nil
		self.State.LastMobName = ""
		self.State.LastFarmCFrame = nil
		self.State.TravelMobKey = ""
		self.State.CachedMobs = {}
		self.State.CachedMobQuery = ""
		self.State.NoMobSince = 0
		self.State.LastNpcSeekAt = -10
		self.State.LastMobScan = -10
		TeleportManager.Cancel()
		QuestManager.LoadFromModule()
		if self.State.RefreshFns.Enabled then
			self.State.RefreshFns.Enabled()
		end
	else
		QuestManager.State.Stage = "Idle"
		self.State.Target = nil
		self.State.HitCurrentTarget = false
		self.State.LastMobPos = nil
		self.State.LastMobName = ""
		self.State.LastFarmCFrame = nil
		ActionDispatcher.ClearAimLock()
		HitboxExpander.RestoreAll()
		TeleportManager.Cancel()
	end
end

function NavController:SetEnabled(value)
	self.Config.Enabled = value
	if value then
		if BossController.Config.Enabled then
			self:SetAutoBoss(false)
			if self.State.RefreshFns.AutoBoss then
				self.State.RefreshFns.AutoBoss()
			end
		end
		if RaidController.Config.Enabled then
			self:SetAutoRaid(false)
			if self.State.RefreshFns.AutoRaid then
				self.State.RefreshFns.AutoRaid()
			end
		end

	else
		ActionDispatcher.ClearAimLock()
		TeleportManager.Cancel()
		HitboxExpander.RestoreAll()
		self:RestoreCollisions()
		self.State.Target = nil
		self.State.HitCurrentTarget = false
		self.State.Distance = 0
		self.State.LastMobPos = nil
		self.State.LastMobName = ""
		self.State.LastFarmCFrame = nil
	end
end

function NavController:UpdateStatus()
	local label = self.State.StatusLabel
	if not label then
		return
	end
	local state = self.State
	local act = ActionDispatcher.State
	ActionDispatcher.SyncActiveWeaponInfo(self.LocalPlayer, self.LocalPlayer.Character)

	local now = os.clock()
	local isLocked = act.SkillBusy or (now < act.AimLockUntil) or (now < act.LockTargetUntil)
	local lockTag = isLocked and " [AIM-LOCK]" or ""

	local busoTxt = StatusSync.GetBusoStatusText(self.LocalPlayer, self.Config)
	local kenTxt = StatusSync.GetKenStatusText(self.LocalPlayer, self.Config)

	if RaidController.Config.Enabled then
		local rState = RaidController.State
		label.Text = string.format(
			RAID_STATUS_FMT,
			RaidController.Config.Difficulty,
			rState.Status,
			lockTag,
			rState.VoteCount,
			rState.CurrentTargetName,
			rState.ArenaMobCount,
			rState.HopIndex,
			rState.CompletedCount,
			rState.FailedCount,
			act.DetectedPrefix,
			act.DetectedWeapon,
			act.LastAction,
			act.M1InFlight,
			act.SkillInFlight,
			busoTxt,
			kenTxt
		)
		return
	end

	if BossController.State.RefreshPickerFn then
		BossController.State.RefreshPickerFn()
	end

	local tInfo = BossController.ReadBossTimers(false)

	if BossController.Config.Enabled then
		local bState = BossController.State
		label.Text = string.format(
			BOSS_STATUS_FMT,
			bState.Status,
			lockTag,
			bState.KilledCount,
			bState.CurrentTargetName,
			state.Distance,
			bState.LiveCount,
			tInfo.SeaText,
			tInfo.EventText,
			tInfo.RegionTag,
			act.DetectedPrefix,
			act.DetectedWeapon,
			act.LastAction,
			act.M1InFlight,
			act.SkillInFlight,
			busoTxt,
			kenTxt
		)
		return
	end

	local targetName = state.Target and state.Target.Name or "none"
	local stageText = TeleportManager.State.Active and ("TP -> " .. TeleportManager.State.Label) or QuestManager.State.Stage
	local qName = QuestManager.State.TargetMobName or (QuestManager.State.CurrentQuest and QuestManager.State.CurrentQuest.QuestName) or "-"
	label.Text = string.format(
		"Stage: %s%s | Target: %s (%.1f)\nWant: %s (Lv.%d) | Mobs: %d (#%d)\nBoss Timer: Sea %s | Evt %s%s\n[%s] %s | %s (M1:%d Sk:%d)\nHaki: Buso %s | Ken: %s",
		stageText,
		lockTag,
		targetName,
		state.Distance,
		qName,
		QuestManager.State.LastKnownLevel,
		state.CandidateCount,
		state.HopIndex,
		tInfo.SeaText,
		tInfo.EventText,
		tInfo.RegionTag,
		act.DetectedPrefix,
		act.DetectedWeapon,
		act.LastAction,
		act.M1InFlight,
		act.SkillInFlight,
		busoTxt,
		kenTxt
	)
end

-- ============================================================================
-- UI HELPERS (Vietnamese NotoSans Font + Safe Truncate)
-- ============================================================================
local NotoFontCache = {}
local VN_FONT_FAMILIES = {
	"rbxasset://fonts/families/NotoSans.json",
	"rbxasset://fonts/families/Roboto.json",
	"rbxasset://fonts/families/BuilderSans.json",
}

function NavController.UI.ApplyFont(guiObj, weightName)
	if not guiObj then
		return
	end
	local wName = weightName or "Regular"
	local fontWeight = Enum.FontWeight.Regular

	if wName == "Bold" then
		fontWeight = Enum.FontWeight.Bold
		pcall(function() guiObj.Font = Enum.Font.ArialBold end)
	elseif wName == "Semibold" or wName == "Medium" then
		fontWeight = Enum.FontWeight.SemiBold
		pcall(function() guiObj.Font = Enum.Font.Roboto end)
	else
		pcall(function() guiObj.Font = Enum.Font.Roboto end)
	end

	local face = NotoFontCache[wName]
	if face == nil then
		local resolved = false
		if Font ~= nil then
			for _, fam in ipairs(VN_FONT_FAMILIES) do
				local ok, created = pcall(function()
					return Font.new(fam, fontWeight, Enum.FontStyle.Normal)
				end)
				if ok and created then
					local applied = pcall(function()
						guiObj.FontFace = created
					end)
					if applied then
						resolved = created
						break
					end
				end
			end
		end
		NotoFontCache[wName] = resolved
		face = resolved
	elseif face then
		pcall(function()
			guiObj.FontFace = face
		end)
	end
end

function NavController.UI.New(className, properties, parent)
	local instance = Instance.new(className)
	for key, value in pairs(properties) do
		instance[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

function NavController.UI.Button(text, size, color, parent, weightName)
	local button = NavController.UI.New("TextButton", {
		Size = size,
		BackgroundColor3 = color or Color3.fromRGB(45, 45, 55),
		BorderSizePixel = 0,
		Text = text,
		TextColor3 = Color3.fromRGB(235, 235, 240),
		TextSize = 12,
		TextTruncate = Enum.TextTruncate.AtEnd,
		AutoButtonColor = true,
	}, parent)
	NavController.UI.ApplyFont(button, weightName or "Semibold")
	NavController.UI.New("UICorner", { CornerRadius = UDim.new(0, 6) }, button)
	NavController.UI.New("UIPadding", {
		PaddingLeft = UDim.new(0, 6),
		PaddingRight = UDim.new(0, 6),
	}, button)
	return button
end

function NavController:MountGui(gui)
	local mounted = false
	if type(gethui) == "function" then
		local ok, container = pcall(gethui)
		if ok and typeof(container) == "Instance" then
			local parentOk = pcall(function()
				gui.Parent = container
			end)
			mounted = parentOk and gui.Parent == container
		end
	end
	if not mounted then
		local ok = pcall(function()
			gui.Parent = CoreGui
		end)
		mounted = ok and gui.Parent == CoreGui
	end
	if not mounted then
		gui.Parent = self.LocalPlayer:WaitForChild("PlayerGui")
	end
end

function NavController:MakeDraggable(handle, panel)
	local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
	self:Connect(handle.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = panel.Position
			handle:SetAttribute("WasDragged", false)
			local endedConn
			endedConn = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
					if endedConn then
						endedConn:Disconnect()
					end
				end
			end)
		end
	end)
	self:Connect(handle.InputChanged, function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			dragInput = input
		end
	end)
	self:Connect(UserInputService.InputChanged, function(input)
		if dragging and input == dragInput and dragStart then
			local delta = input.Position - dragStart
			if delta.Magnitude > 6 then
				handle:SetAttribute("WasDragged", true)
			end
			panel.Position = UDim2.new(
				startPos.X.Scale,
				startPos.X.Offset + delta.X,
				startPos.Y.Scale,
				startPos.Y.Offset + delta.Y
			)
		end
	end)
end

function NavController:AddToggle(parent, text, order, id, getter, setter, activeColor)
	local button = self.UI.Button(text, UDim2.new(1, 0, 0, 34), nil, parent, "Semibold")
	button.LayoutOrder = order
	local onColor = activeColor or Color3.fromRGB(40, 120, 70)
	local function refresh()
		local on = getter()
		button.Text = text .. ": " .. (on and "ON" or "OFF")
		button.BackgroundColor3 = on and onColor or Color3.fromRGB(45, 45, 55)
	end
	if id then
		self.State.RefreshFns[id] = refresh
	end
	self:Connect(button.Activated, function()
		setter(not getter())
		refresh()
		if not (id and NON_PERSIST_TOGGLES[id]) then
			SettingsManager.Save(self)
		end
	end)
	refresh()
	return button
end

function NavController:AddStepper(parent, text, order, key, step, minValue, maxValue, decimals, targetTable)
	local row = self.UI.New("Frame", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = Color3.fromRGB(32, 32, 40),
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, parent)
	self.UI.New("UICorner", { CornerRadius = UDim.new(0, 6) }, row)

	local titleLbl = self.UI.New("TextLabel", {
		Size = UDim2.new(1, -142, 1, 0),
		Position = UDim2.fromOffset(8, 0),
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = Color3.fromRGB(200, 200, 210),
		TextSize = 12,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
	self.UI.ApplyFont(titleLbl, "Regular")

	local minus = self.UI.Button("-", UDim2.fromOffset(34, 28), nil, row, "Bold")
	minus.AnchorPoint = Vector2.new(1, 0.5)
	minus.Position = UDim2.new(1, -96, 0.5, 0)

	local valueLabel = self.UI.New("TextLabel", {
		Size = UDim2.fromOffset(50, 28),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -44, 0.5, 0),
		BackgroundTransparency = 1,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextSize = 13,
	}, row)
	self.UI.ApplyFont(valueLabel, "Bold")

	local plus = self.UI.Button("+", UDim2.fromOffset(34, 28), nil, row, "Bold")
	plus.AnchorPoint = Vector2.new(1, 0.5)
	plus.Position = UDim2.new(1, -6, 0.5, 0)

	local tbl = targetTable or self.Config
	local function refresh()
		valueLabel.Text = string.format("%." .. decimals .. "f", tbl[key])
	end
	self.State.RefreshFns["Step_" .. tostring(order) .. "_" .. tostring(key)] = refresh
	local function adjust(direction)
		local factor = 10 ^ decimals
		local value = math.clamp(tbl[key] + step * direction, minValue, maxValue)
		tbl[key] = math.floor(value * factor + 0.5) / factor
		refresh()
		SettingsManager.Save(self)
	end

	self:Connect(minus.Activated, function() adjust(-1) end)
	self:Connect(plus.Activated, function() adjust(1) end)
	refresh()
	return row
end

function NavController:ResolveMiniIcon()
	if type(MINI_ICON_ASSET) == "string" and MINI_ICON_ASSET ~= "" then
		if string.find(MINI_ICON_ASSET, "rbxassetid://", 1, true) then
			return MINI_ICON_ASSET
		end
		return "rbxassetid://" .. string.gsub(MINI_ICON_ASSET, "%D+", "")
	end

	if type(MINI_ICON_URL) ~= "string" or MINI_ICON_URL == "" then
		return nil
	end

	local getAsset = (type(getcustomasset) == "function" and getcustomasset)
		or (type(getsynasset) == "function" and getsynasset)
	if not getAsset or type(writefile) ~= "function" or type(isfile) ~= "function" then
		return nil
	end

	local ok, result = pcall(function()
		if not isfile(MINI_ICON_FILE) then
			local data = game:HttpGet(MINI_ICON_URL)
			if type(data) ~= "string" or #data < 100 then
				return nil
			end
			writefile(MINI_ICON_FILE, data)
		end
		return getAsset(MINI_ICON_FILE)
	end)

	if ok and type(result) == "string" and result ~= "" then
		return result
	end
	return nil
end

function NavController:AttachLedBorder(target, thickness)
	if not target then
		return nil
	end
	local oldStroke = target:FindFirstChildOfClass("UIStroke")
	if oldStroke then
		oldStroke:Destroy()
	end

	local stroke = self.UI.New("UIStroke", {
		Color = Color3.fromRGB(255, 255, 255),
		Thickness = thickness or 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, target)

	local grad = self.UI.New("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 25, 45)),
			ColorSequenceKeypoint.new(0.42, Color3.fromRGB(255, 55, 75)),
			ColorSequenceKeypoint.new(0.50, Color3.fromRGB(220, 240, 255)),
			ColorSequenceKeypoint.new(0.58, Color3.fromRGB(15, 165, 255)),
			ColorSequenceKeypoint.new(1.00, Color3.fromRGB(0, 120, 255)),
		}),
		Rotation = 0,
	}, stroke)

	table.insert(self.State.LedGradients, {
		Target = target,
		Gradient = grad,
	})
	return stroke
end

function NavController:BuildUI()
	local state = self.State
	local gui = self.UI.New("ScreenGui", {
		Name = "NavControllerGui",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 999,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	state.Gui = gui

	local miniBtn = self.UI.New("ImageButton", {
		Name = "MiniBtn",
		Size = UDim2.fromOffset(50, 50),
		Position = UDim2.fromOffset(14, 140),
		BackgroundColor3 = Color3.fromRGB(12, 12, 16),
		BorderSizePixel = 0,
		ClipsDescendants = false,
		Image = "",
		ScaleType = Enum.ScaleType.Crop,
		AutoButtonColor = true,
		Visible = false,
	}, gui)
	self.UI.New("UICorner", { CornerRadius = UDim.new(0, 12) }, miniBtn)
	self:AttachLedBorder(miniBtn, 2.5)

	local fallbackText = self.UI.New("TextLabel", {
		Name = "FallbackText",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "ZxT",
		TextColor3 = Color3.fromRGB(255, 255, 255),
		TextSize = 13,
		Font = Enum.Font.SourceSansBold,
	}, miniBtn)

	task.spawn(function()
		local asset = self:ResolveMiniIcon()
		if asset and miniBtn and miniBtn.Parent then
			miniBtn.Image = asset
			fallbackText.Visible = false
		end
	end)

	local panel = self.UI.New("Frame", {
		Name = "Panel",
		Size = UDim2.fromOffset(315, 450),
		Position = UDim2.fromOffset(20, 75),
		BackgroundColor3 = Color3.fromRGB(20, 20, 26),
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, gui)
	self.UI.New("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	self:AttachLedBorder(panel, 1.8)
	state.Panel = panel

	local titleBar = self.UI.New("Frame", {
		Name = "TitleBar",
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundColor3 = Color3.fromRGB(14, 14, 18),
		BorderSizePixel = 0,
	}, panel)

	local titleLbl = self.UI.New("TextLabel", {
		Size = UDim2.new(1, -85, 1, 0),
		Position = UDim2.fromOffset(10, 0),
		BackgroundTransparency = 1,
		Text = "ZAIBEOCUTO x TRAIANIMEIRL v5.53",
		TextColor3 = Color3.fromRGB(235, 180, 50),
		TextSize = 12,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, titleBar)
	self.UI.ApplyFont(titleLbl, "Bold")

	local minBtn = self.UI.Button("-", UDim2.fromOffset(30, 26), Color3.fromRGB(60, 60, 75), titleBar, "Bold")
	minBtn.AnchorPoint = Vector2.new(1, 0.5)
	minBtn.Position = UDim2.new(1, -40, 0.5, 0)

	local closeBtn = self.UI.Button("X", UDim2.fromOffset(30, 26), Color3.fromRGB(150, 45, 45), titleBar, "Bold")
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.new(1, -6, 0.5, 0)

	state.StatusLabel = self.UI.New("TextLabel", {
		Name = "Status",
		Size = UDim2.new(1, -16, 0, 86),
		Position = UDim2.fromOffset(8, 40),
		BackgroundColor3 = Color3.fromRGB(12, 12, 16),
		BorderSizePixel = 0,
		Text = "",
		TextColor3 = Color3.fromRGB(150, 230, 170),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
	}, panel)
	self.UI.ApplyFont(state.StatusLabel, "Regular")
	self.UI.New("UICorner", { CornerRadius = UDim.new(0, 6) }, state.StatusLabel)
	self.UI.New("UIPadding", {
		PaddingTop = UDim.new(0, 5),
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 8),
	}, state.StatusLabel)

	local content = self.UI.New("ScrollingFrame", {
		Name = "Content",
		Size = UDim2.new(1, 0, 1, -130),
		Position = UDim2.fromOffset(0, 130),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, panel)
	state.Content = content

	self.UI.New("UIPadding", {
		PaddingTop = UDim.new(0, 4),
		PaddingBottom = UDim.new(0, 8),
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 10),
	}, content)
	self.UI.New("UIListLayout", {
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, content)

	-- KHU VUC AUTO RAID / DUNGEON (All-in-One)
	self:AddToggle(content, "AUTO RAID / DUNGEON", 1, "AutoRaid",
		function() return RaidController.Config.Enabled end,
		function(v) self:SetAutoRaid(v) end,
		Color3.fromRGB(145, 75, 35)
	)

	local diffBox = self.UI.New("Frame", {
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = Color3.fromRGB(28, 28, 36),
		BorderSizePixel = 0,
		LayoutOrder = 2,
	}, content)
	self.UI.New("UICorner", { CornerRadius = UDim.new(0, 6) }, diffBox)

	local diffTitle = self.UI.New("TextLabel", {
		Size = UDim2.new(1, -16, 0, 18),
		Position = UDim2.fromOffset(8, 3),
		BackgroundTransparency = 1,
		Text = _vn("Ch~E1~BB~8Dn ~C4~91~E1~BB~99 kh~C3~B3 Raid: ") .. RaidController.Config.Difficulty,
		TextColor3 = Color3.fromRGB(220, 220, 235),
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, diffBox)
	self.UI.ApplyFont(diffTitle, "Semibold")

	local diffRow = self.UI.New("Frame", {
		Size = UDim2.new(1, -12, 0, 28),
		Position = UDim2.fromOffset(6, 23),
		BackgroundTransparency = 1,
	}, diffBox)
	self.UI.New("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, diffRow)

	local diffButtons = {}
	local function refreshDiffButtons()
		diffTitle.Text = _vn("Ch~E1~BB~8Dn ~C4~91~E1~BB~99 kh~C3~B3 Raid: ") .. RaidController.Config.Difficulty
		for _, entry in ipairs(diffButtons) do
			local selected = (RaidController.Config.Difficulty == entry.Diff)
			entry.Btn.BackgroundColor3 = selected and Color3.fromRGB(115, 65, 165) or Color3.fromRGB(40, 40, 52)
			entry.Btn.TextColor3 = selected and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(185, 185, 200)
		end
	end

	self.State.RefreshFns.RaidDifficulty = refreshDiffButtons
	for idx, diffName in ipairs(RAID_DIFFICULTIES) do
		local btn = self.UI.Button(diffName, UDim2.new(0.32, 0, 1, 0), Color3.fromRGB(40, 40, 52), diffRow, "Bold")
		btn.LayoutOrder = idx
		table.insert(diffButtons, { Diff = diffName, Btn = btn })
		self:Connect(btn.Activated, function()
			RaidController.Config.Difficulty = diffName
			RaidController.State.NextVoteAt = 0
			RaidController.State.Voting = false
			refreshDiffButtons()
			SettingsManager.Save(self)
		end)
	end
	refreshDiffButtons()

	self:AddToggle(content, _vn("Raid Safe Mode (Bay cao ~C4~91~C3~A1nh t~E1~BB~AB xa)"), 3, "RaidSafeMode",
		function() return RaidController.Config.SafeLeechMode end,
		function(v)
			RaidController.Config.SafeLeechMode = v
		end
	)
	self:AddStepper(content, _vn("~C4~90~E1~BB~99 cao Raid Safe"), 4, "SafeHeight", 5, 40, 200, 0, RaidController.Config)
	self:AddStepper(content, _vn("Nh~E1~BB~8Bp ~C4~91~E1~BA~A3o Raid (s)"), 5, "HopInterval", 0.05, 0.05, 1.5, 2, RaidController.Config)
	self:AddStepper(content, _vn("Ng~C6~B0~E1~BB~A1ng Y Raid"), 6, "ArenaMinY", 500, 500, 10000, 0, RaidController.Config)

	-- KHU VUC AUTO FARM BOSS (7 Boss Sea/World/Event)
	self:AddToggle(content, "AUTO FARM BOSS", 7, "AutoBoss",
		function() return BossController.Config.Enabled end,
		function(v) self:SetAutoBoss(v) end,
		Color3.fromRGB(165, 45, 65)
	)

	local bossPickerOpen = false
	local bossPickerBtn = self.UI.Button(
		_vn("Ch~E1~BB~8Dn Boss: ") .. string.format(_vn("T~E1~BA~A5t c~E1~BA~A3 (%d/%d)"), #BOSS_TARGETS, #BOSS_TARGETS) .. " [v]",
		UDim2.new(1, 0, 0, 34),
		Color3.fromRGB(70, 42, 65),
		content
	)
	bossPickerBtn.LayoutOrder = 8

	local bossListFrame = self.UI.New("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(26, 24, 34),
		BorderSizePixel = 0,
		LayoutOrder = 9,
		Visible = false,
	}, content)
	self.UI.New("UICorner", { CornerRadius = UDim.new(0, 6) }, bossListFrame)
	self.UI.New("UIPadding", {
		PaddingTop = UDim.new(0, 5),
		PaddingBottom = UDim.new(0, 5),
		PaddingLeft = UDim.new(0, 5),
		PaddingRight = UDim.new(0, 5),
	}, bossListFrame)
	self.UI.New("UIListLayout", {
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, bossListFrame)

	local bossAllBtn = self.UI.Button(_vn("B~E1~BB~8F ch~E1~BB~8Dn t~E1~BA~A5t c~E1~BA~A3"), UDim2.new(1, 0, 0, 28), Color3.fromRGB(55, 60, 88), bossListFrame, "Bold")
	bossAllBtn.LayoutOrder = 1

	local bossRowBtns = {}
	local function refreshBossPickerUI()
		local selCount = BossController.GetSelectedCount()
		local singleName = nil
		if selCount == 1 then
			for _, def in ipairs(BOSS_TARGETS) do
				if BossController.Config.Selected[def.Name] then
					singleName = def.Name
					break
				end
			end
		end
		local summary
		if selCount == #BOSS_TARGETS then
			summary = string.format(_vn("T~E1~BA~A5t c~E1~BA~A3 (%d/%d)"), #BOSS_TARGETS, #BOSS_TARGETS)
		elseif selCount == 0 then
			summary = _vn("Ch~C6~B0a ch~E1~BB~8Dn Boss")
		elseif singleName then
			summary = singleName
		else
			summary = string.format(_vn("~C4~90~C3~A3 ch~E1~BB~8Dn %d/%d"), selCount, #BOSS_TARGETS)
		end
		bossPickerBtn.Text = _vn("Ch~E1~BB~8Dn Boss: ") .. summary .. (bossPickerOpen and " [^]" or " [v]")
		bossAllBtn.Text = (selCount == #BOSS_TARGETS) and _vn("B~E1~BB~8F ch~E1~BB~8Dn t~E1~BA~A5t c~E1~BA~A3") or string.format(_vn("Ch~E1~BB~8Dn t~E1~BA~A5t c~E1~BA~A3 %d Boss"), #BOSS_TARGETS)

		if not bossPickerOpen then
			return
		end
		if not BossController.Config.Enabled then
			local now = os.clock()
			if (now - (BossController.State.LastPickerAutoScan or -10)) >= 1.5 then
				BossController.State.LastPickerAutoScan = now
				local _, root = self:GetCharacterRoot()
				BossController.ScanBosses(self, root, true)
			end
		end
		for _, entry in ipairs(bossRowBtns) do
			local on = BossController.Config.Selected[entry.Name] == true
			local live = BossController.State.LiveMap[entry.Name] == true
			local liveTag = live and " [LIVE]" or ""
			entry.Btn.Text = (on and "[ON] " or "[OFF] ") .. entry.Name .. liveTag
			if on and live then
				entry.Btn.BackgroundColor3 = Color3.fromRGB(45, 135, 80)
			elseif on then
				entry.Btn.BackgroundColor3 = Color3.fromRGB(130, 48, 68)
			else
				entry.Btn.BackgroundColor3 = Color3.fromRGB(42, 42, 52)
			end
		end
	end
	BossController.State.RefreshPickerFn = refreshBossPickerUI

	self:Connect(bossPickerBtn.Activated, function()
		bossPickerOpen = not bossPickerOpen
		bossListFrame.Visible = bossPickerOpen
		if bossPickerOpen then
			local _, root = self:GetCharacterRoot()
			BossController.ScanBosses(self, root, true)
		end
		refreshBossPickerUI()
	end)

	self:Connect(bossAllBtn.Activated, function()
		local allOn = (BossController.GetSelectedCount() == #BOSS_TARGETS)
		for _, def in ipairs(BOSS_TARGETS) do
			BossController.Config.Selected[def.Name] = not allOn
		end
		BossController.State.LastScanAt = -10
		refreshBossPickerUI()
		SettingsManager.Save(self)
	end)

	for idx, def in ipairs(BOSS_TARGETS) do
		local rowBtn = self.UI.Button("[ON] " .. def.Name, UDim2.new(1, 0, 0, 28), Color3.fromRGB(130, 48, 68), bossListFrame, "Semibold")
		rowBtn.LayoutOrder = idx + 1
		rowBtn.TextXAlignment = Enum.TextXAlignment.Left
		table.insert(bossRowBtns, { Name = def.Name, Btn = rowBtn })
		self:Connect(rowBtn.Activated, function()
			BossController.Config.Selected[def.Name] = not BossController.Config.Selected[def.Name]
			BossController.State.LastScanAt = -10
			refreshBossPickerUI()
			SettingsManager.Save(self)
		end)
	end
	refreshBossPickerUI()

	self:AddToggle(content, _vn("Auto Server Hop (~C4~90~E1~BB~95i SV t~C3~ACm Boss)"), 10, "BossAutoHop",
		function() return BossController.Config.AutoServerHop end,
		function(v)
			BossController.Config.AutoServerHop = v
			BossController.State.NoBossSince = 0
			BossController.State.MidWaitScanned = false
			BossController.State.PreHopScanned = false
			BossController.State.HoldZeroSince = 0
			BossController.State.NextHopRetryAt = 0
			if not v then
				BossController.State.Hopping = false
				BossController.ClearHopResume()
			end
		end,
		Color3.fromRGB(185, 110, 30)
	)
	self:AddStepper(content, _vn("Gi~E1~BB~AF SV n~E1~BA~BFu Boss s~E1~BA~AFp ra (ph~C3~BAt)"), 11, "HoldSoonMinutes", 1, 0, 20, 0, BossController.Config)

	-- KHU VUC AUTO QUEST & FARM (Sieu gon - Tich hop ngam Fast M1 + Hitbox + Keo Aggro)
	self:AddToggle(content, "AUTO QUEST + FARM", 12, "AutoQuestFarm",
		function() return self.Config.AutoQuestFarm end,
		function(v) self:SetAutoQuestFarm(v) end
	)
	self:AddToggle(content, "Auto Farm (Top Hover)", 13, "Enabled",
		function() return self.Config.Enabled end,
		function(v) self:SetEnabled(v) end
	)
	self:AddToggle(content, "Auto Skill (Z/X/C/V)", 14, "CycleAbilities",
		function() return self.Config.CycleAbilities end,
		function(v) self.Config.CycleAbilities = v end
	)

	local weaponModeBtn = self.UI.Button(
		_vn("V~C5~A9 kh~C3~AD: ") .. self.WeaponModeLabels[ActionDispatcher.Config.WeaponMode],
		UDim2.new(1, 0, 0, 34),
		Color3.fromRGB(55, 65, 95),
		content
	)
	weaponModeBtn.LayoutOrder = 15
	self.State.RefreshFns.WeaponMode = function()
		weaponModeBtn.Text = _vn("V~C5~A9 kh~C3~AD: ") .. self.WeaponModeLabels[ActionDispatcher.Config.WeaponMode]
	end
	self:Connect(weaponModeBtn.Activated, function()
		local idx = table.find(self.WeaponModes, ActionDispatcher.Config.WeaponMode) or 1
		local nextMode = self.WeaponModes[(idx % #self.WeaponModes) + 1]
		ActionDispatcher.Config.WeaponMode = nextMode
		ActionDispatcher.InvalidateCache()
		ActionDispatcher.EnsureEquipped(self.LocalPlayer, self.LocalPlayer.Character)
		weaponModeBtn.Text = _vn("V~C5~A9 kh~C3~AD: ") .. self.WeaponModeLabels[nextMode]
		SettingsManager.Save(self)
	end)

	self:AddStepper(content, _vn("T~E1~BB~91c ~C4~91~E1~BB~99 ~C4~91~C3~A1nh (s)"), 16, "FastCooldown", 0.01, 0.05, 0.25, 2, ActionDispatcher.Config)
	self:AddStepper(content, _vn("Nh~E1~BB~8Bp ~C4~91~E1~BA~A3o qu~C3~A1i (s)"), 17, "HopInterval", 0.05, 0.05, 2.0, 2)

	-- KHU VUC HAKI, STATS & HIEU NANG
	self:AddToggle(content, "Auto Buso Haki", 18, "AutoAuraA",
		function() return self.Config.AutoAuraA end,
		function(v)
			self.Config.AutoAuraA = v
			StatusSync.ResetAuraLocks("Buso")
			if v then
				StatusSync.SyncAurasStep(self.LocalPlayer, self.Config)
			end
		end
	)
	self:AddToggle(content, "Auto Ken Haki", 19, "AutoAuraB",
		function() return self.Config.AutoAuraB end,
		function(v)
			self.Config.AutoAuraB = v
			StatusSync.AutoKenEnabled = (v == true)
			StatusSync.ResetAuraLocks("Ken")
			if v then
				StatusSync.SyncAurasStep(self.LocalPlayer, self.Config)
			end
		end
	)
	self:AddToggle(content, "Auto Stats +10", 20, "AutoAllocate",
		function() return self.Config.AutoAllocate end,
		function(v) self.Config.AutoAllocate = v end
	)

	local statBtn = self.UI.Button(_vn("Ch~E1~BB~89 s~E1~BB~91 c~E1~BB~99ng: ") .. self.Config.SelectedStat, UDim2.new(1, 0, 0, 34), nil, content)
	statBtn.LayoutOrder = 21
	self.State.RefreshFns.SelectedStat = function()
		statBtn.Text = _vn("Ch~E1~BB~89 s~E1~BB~91 c~E1~BB~99ng: ") .. self.Config.SelectedStat
	end
	self:Connect(statBtn.Activated, function()
		local idx = table.find(self.StatOptions, self.Config.SelectedStat) or 1
		self.Config.SelectedStat = self.StatOptions[(idx % #self.StatOptions) + 1]
		statBtn.Text = _vn("Ch~E1~BB~89 s~E1~BB~91 c~E1~BB~99ng: ") .. self.Config.SelectedStat
		SettingsManager.Save(self)
	end)

	self:AddToggle(content, _vn("Fast Mode (Gi~E1~BA~A3m lag / T~E1~BA~AFt hi~E1~BB~87u ~E1~BB~A9ng)"), 22, "FastMode",
		function() return FastModeController.Enabled end,
		function(v) FastModeController.SetEnabled(v, false) end,
		Color3.fromRGB(35, 115, 130)
	)

	self:Connect(minBtn.Activated, function()
		panel.Visible = false
		miniBtn.Visible = true
	end)
	self:Connect(miniBtn.Activated, function()
		if miniBtn:GetAttribute("WasDragged") == true then
			miniBtn:SetAttribute("WasDragged", false)
			return
		end
		miniBtn.Visible = false
		panel.Visible = true
	end)
	self:Connect(closeBtn.Activated, function()
		self:Stop()
	end)

	self:MakeDraggable(titleBar, panel)
	self:MakeDraggable(miniBtn, miniBtn)
	self:MountGui(gui)
end

function NavController:OnHeartbeat(dt)
	local state = self.State
	local config = self.Config
	if state.Stopped then
		return
	end

	if #state.LedGradients > 0 then
		state.LedTimer = state.LedTimer + dt
		if state.LedTimer >= LED_STEP then
			state.LedAngle = (state.LedAngle + state.LedTimer * LED_SPEED) % 360
			state.LedTimer = 0
			for _, item in ipairs(state.LedGradients) do
				if item.Target and item.Target.Parent and item.Target.Visible and item.Gradient and item.Gradient.Parent then
					item.Gradient.Rotation = state.LedAngle
				end
			end
		end
	end

	state.StatusTimer = state.StatusTimer + dt
	if state.StatusTimer >= config.StatusInterval then
		state.StatusTimer = 0
		self:UpdateStatus()
	end

	local character, root = self:GetCharacterRoot()
	if not character or not root then
		return
	end

	local hum = character:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		if TeleportManager.State.Active then
			TeleportManager.Cancel()
		end
		if RaidController.Config.Enabled then
			RaidController.Step(self, dt, character, root)
		elseif BossController.Config.Enabled then
			BossController.Step(self, dt, character, root)
		end
		return
	end

	if RaidController.Config.Enabled and RaidController.IsInDungeonArena(root) and TeleportManager.State.Active then
		TeleportManager.Cancel()
	end

	if TeleportManager.Update(dt, root) then
		if config.AutoQuestFarm and not TeleportManager.State.IsResume then
			local _, liveMobName = QuestManager.Step(self.LocalPlayer, root, true, self)
			local liveClean = string.lower(stripLevelTag(liveMobName))
			if state.TravelMobKey ~= "" and liveClean ~= "" and liveClean ~= state.TravelMobKey then
				state.TravelMobKey = ""
				TeleportManager.Cancel()
			elseif liveMobName then
				local foundDuringTp = self:GetMatchingMobs(liveMobName)
				if #foundDuringTp > 0 then
					state.TravelMobKey = ""
					TeleportManager.Cancel()
				else
					return
				end
			else
				return
			end
		else
			return
		end
	end

	if RaidController.Config.Enabled then
		RaidController.Step(self, dt, character, root)
		return
	end

	if BossController.Config.Enabled then
		BossController.Step(self, dt, character, root)
		return
	end

	local desiredMobName = nil
	if config.AutoQuestFarm then
		local blockCombat, mobName = QuestManager.Step(self.LocalPlayer, root, true, self)
		desiredMobName = mobName
		if blockCombat then
			return
		end
	end

	if not config.Enabled then
		return
	end

	local now = os.clock()
	local attackReach = math.max(config.AttackRange, config.HeightOffset + 18)
	if config.AutoQuestFarm and state.Target and not self:DoesModelMatchQuest(state.Target, desiredMobName) then
		state.Target = nil
		state.HitCurrentTarget = false
		state.Distance = 0
		ActionDispatcher.ClearAimLock()
	end

	local isCastingSkill = ActionDispatcher.State.SkillBusy
		or (now < ActionDispatcher.State.AimLockUntil)
		or (now < ActionDispatcher.State.LockTargetUntil)
	local targetLocked = isCastingSkill
		and state.Target ~= nil
		and self:IsValidNpc(state.Target)

	local allMatching = nil
	if targetLocked then
		allMatching = self:GetMatchingMobs(desiredMobName)
		state.CandidateCount = #allMatching
		state.Distance = (state.Target.HumanoidRootPart.Position - root.Position).Magnitude
	else
		state.HopTimer = state.HopTimer + dt
		local canAdvance = (state.HopTimer >= config.HopInterval)
			and (state.Distance <= attackReach)
			and (state.HitCurrentTarget or state.HopTimer >= 0.35)

		local prevTarget = state.Target
		if canAdvance or not state.Target or not self:IsValidNpc(state.Target) then
			if canAdvance then
				state.HopTimer = 0
			end
			state.Target, state.Distance, allMatching = self:SelectHopTarget(desiredMobName, canAdvance)
			if state.Target ~= prevTarget then
				state.HitCurrentTarget = false
			end
		else
			allMatching = self:GetMatchingMobs(desiredMobName)
			state.CandidateCount = #allMatching
		end
	end

	local target = state.Target
	if target and self:IsValidNpc(target) then
		state.NoMobSince = 0
		local targetRoot = target.HumanoidRootPart
		local cleanName = string.lower(stripLevelTag(target.Name))
		state.LastMobPos = targetRoot.Position
		state.LastMobName = cleanName
		if cleanName ~= "" then
			state.SpawnPointCache[cleanName] = CFrame.new(targetRoot.Position)
		end

		if allMatching then
			HitboxExpander.Apply(allMatching, true, config.HitboxSize)
		end

		local hoverPos = targetRoot.Position + Vector3.new(0, config.HeightOffset, 0)
		local goal
		if isCastingSkill and (targetRoot.Position - hoverPos).Magnitude > 0.05 then
			goal = CFrame.lookAt(hoverPos, targetRoot.Position)
		else
			goal = CFrame.new(hoverPos) * CFrame.Angles(math.rad(-90), 0, 0)
		end

		state.LastFarmCFrame = goal
		state.LastFarmLabel = stripLevelTag(target.Name)

		local distToGoal = (goal.Position - root.Position).Magnitude
		if distToGoal > 35 then
			if distToGoal > 180 and (now - (state.LastInstantPrepareAt or 0)) >= 0.75 then
				state.LastInstantPrepareAt = now
				notifyTeleportPrepare(goal.Position)
			end
			local flySpeed = (distToGoal > TeleportManager.Config.LongRangeThreshold)
				and TeleportManager.Config.LongRangeSpeed
				or TeleportManager.Config.Speed
			local step = math.min(distToGoal, flySpeed * math.min(dt, 0.05))
			root.CFrame = CFrame.new(root.Position + (goal.Position - root.Position).Unit * step) * goal.Rotation
		else
			local alpha = 1 - (1 - math.clamp(config.SmoothAlpha, 0.01, 1)) ^ (dt * 60)
			root.CFrame = root.CFrame:Lerp(goal, math.clamp(alpha, 0, 1))
		end

		state.Distance = (targetRoot.Position - root.Position).Magnitude

		if isCastingSkill then
			QuestManager.State.Stage = "SkillAimLock"
		elseif distToGoal > 35 then
			QuestManager.State.Stage = "FastFly->Mob"
		else
			QuestManager.State.Stage = "HopAttack"
		end

		if state.Distance <= attackReach then
			local fired = ActionDispatcher.StepAction(
				self.LocalPlayer,
				character,
				targetRoot.Position,
				true,
				config.CycleAbilities,
				true,
				root.Position,
				targetRoot
			)
			if fired then
				state.HitCurrentTarget = true
			end
		end
	else
		state.Distance = 0
		state.HitCurrentTarget = false
		if state.NoMobSince == 0 then
			state.NoMobSince = now
		end

		local desiredClean = string.lower(stripLevelTag(desiredMobName))
		if config.AutoQuestFarm and desiredClean ~= "" and state.LastMobName ~= desiredClean then
			state.LastMobPos = nil
			state.LastMobName = ""
			state.LastFarmCFrame = nil
			state.LastNpcSeekAt = -10
		end

		if config.AutoQuestFarm and not state.LastMobPos then
			if (now - state.LastNpcSeekAt) >= 1.5 and not TeleportManager.State.Active then
				state.LastNpcSeekAt = now
				local waitCf, waitLabel = self:FindMobWaitCFrame(desiredMobName, QuestManager.State.CurrentQuest, QuestManager.State.LastKnownLevel)
				if waitCf then
					state.LastMobPos = waitCf.Position
					state.LastMobName = desiredClean
					local hoverCf = CFrame.new(waitCf.Position + Vector3.new(0, config.SafeHoverOffset, 0)) * CFrame.Angles(math.rad(-90), 0, 0)
					state.LastFarmCFrame = hoverCf
					state.LastFarmLabel = waitLabel or "Spawn"
					if (hoverCf.Position - root.Position).Magnitude > 60 then
						state.TravelMobKey = desiredClean
						QuestManager.State.Stage = "FastFly->Island"
						TeleportManager.ToCFrame(hoverCf, waitLabel or "Spawn", false)
						return
					end
				end
			end
		end

		if config.AutoQuestFarm then
			QuestManager.State.Stage = "HoverWaitRespawn"
		end

		if state.LastMobPos then
			local safeGoal = CFrame.new(state.LastMobPos)
				* CFrame.new(0, config.SafeHoverOffset, 0)
				* CFrame.Angles(math.rad(-90), 0, 0)
			local distToSafe = (safeGoal.Position - root.Position).Magnitude
			if distToSafe > 35 then
				local flySpeed = (distToSafe > TeleportManager.Config.LongRangeThreshold)
					and TeleportManager.Config.LongRangeSpeed
					or TeleportManager.Config.Speed
				local step = math.min(distToSafe, flySpeed * math.min(dt, 0.05))
				root.CFrame = CFrame.new(root.Position + (safeGoal.Position - root.Position).Unit * step) * safeGoal.Rotation
			else
				local alpha = 1 - (1 - math.clamp(config.SmoothAlpha, 0.01, 1)) ^ (dt * 60)
				root.CFrame = root.CFrame:Lerp(safeGoal, math.clamp(alpha, 0, 1))
			end
		end
	end
end

function NavController:BindCharacterParts(character)
	for _, conn in ipairs(self.State.CharPartConns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(self.State.CharPartConns)
	table.clear(self.State.CharacterParts)
	if not character then
		return
	end

	for _, desc in ipairs(character:GetDescendants()) do
		if desc:IsA("BasePart") then
			table.insert(self.State.CharacterParts, desc)
		end
	end
	table.insert(self.State.CharPartConns, character.DescendantAdded:Connect(function(desc)
		if desc:IsA("BasePart") then
			table.insert(self.State.CharacterParts, desc)
		end
	end))
	table.insert(self.State.CharPartConns, character.DescendantRemoving:Connect(function(desc)
		if desc:IsA("BasePart") then
			local idx = table.find(self.State.CharacterParts, desc)
			if idx then
				table.remove(self.State.CharacterParts, idx)
			end
		end
	end))
end

function NavController:OnStepped()
	if self.State.Stopped then
		return
	end

	local needNoclip = self.Config.Enabled
		or self.Config.AutoQuestFarm
		or TeleportManager.State.Active
		or (RaidController.Config.Enabled and RaidController.State.InArena)
		or (BossController.Config.Enabled and BossController.NeedsHover())

	if not needNoclip then
		if next(self.State.CollisionCache) ~= nil or self.State.HoverBV ~= nil then
			self:RestoreCollisions()
		end
		return
	end

	local character, root = self:GetCharacterRoot()
	if not character then
		return
	end

	if #self.State.CharacterParts == 0 then
		self:BindCharacterParts(character)
	end

	local cache = self.State.CollisionCache
	for _, part in ipairs(self.State.CharacterParts) do
		if part and part.Parent then
			if cache[part] == nil then
				cache[part] = part.CanCollide
			end
			if part.CanCollide then
				part.CanCollide = false
			end
		end
	end

	if root then
		self:SetHoverStabilizer(root, true)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end
end

function NavController:Stop()
	local state = self.State
	if state.Stopped then
		return
	end
	state.Stopped = true

	self.Config.Enabled = false
	self.Config.AutoQuestFarm = false
	RaidController.Config.Enabled = false
	BossController.Config.Enabled = false
	BossController.Config.AutoServerHop = false
	BossController.State.Hopping = false
	BossController.State.RefreshPickerFn = nil
	self.Config.CycleAbilities = false
	self.Config.AutoAuraA = false
	self.Config.AutoAuraB = false
	self.Config.AutoAllocate = false

	ActionDispatcher.State.Destroyed = true
	ActionDispatcher.ClearAimLock()
	ActionDispatcher.ClearWatchers()
	StatusSync.Active = false
	TeleportManager.Cancel()
	HitboxExpander.RestoreAll()
	FastModeController.SetEnabled(false, true)

	for _, connection in ipairs(state.Connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	table.clear(state.Connections)

	for _, conn in ipairs(state.CharPartConns) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(state.CharPartConns)
	table.clear(state.CharacterParts)
	self:RestoreCollisions()
	table.clear(self.State.LedGradients)

	if state.Gui then
		pcall(function()
			state.Gui:Destroy()
		end)
		state.Gui = nil
	end

	if env.StopNavController == self.StopFn then
		env.StopNavController = nil
	end
end

function NavController:PulseAntiAFK()
	if self.State.Stopped then
		return
	end
	self.State.LastAntiAfkPulse = os.clock()
	if VirtualUser then
		local ok = pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
		if ok then
			return
		end
		pcall(function()
			local cam = workspace.CurrentCamera
			local cf = cam and cam.CFrame or CFrame.new()
			VirtualUser:Button2Down(Vector2.new(0, 0), cf)
			task.wait(0.05)
			VirtualUser:Button2Up(Vector2.new(0, 0), cf)
		end)
	elseif VirtualInputManager then
		pcall(function()
			VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.RightShift, false, game)
			task.wait(0.05)
			VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.RightShift, false, game)
		end)
	end
end

function NavController:InitAntiAFK()
	local lp = self.LocalPlayer
	if not lp then
		return
	end

	if type(getconnections) == "function" then
		pcall(function()
			for _, conn in ipairs(getconnections(lp.Idled)) do
				if conn and type(conn.Disable) == "function" then
					pcall(conn.Disable, conn)
				end
			end
		end)
	end

	self:Connect(lp.Idled, function()
		if not self.State.Stopped then
			self:PulseAntiAFK()
		end
	end)

	self:PulseAntiAFK()

	task.spawn(function()
		while not self.State.Stopped do
			task.wait(60)
			if self.State.Stopped then
				break
			end
			if (os.clock() - (self.State.LastAntiAfkPulse or 0)) >= 240 then
				self:PulseAntiAFK()
			end
		end
	end)
end

function NavController:Start()
	self.StopFn = function()
		self:Stop()
	end
	env.StopNavController = self.StopFn

	self.Config.WorkspaceFolder = self:GetDefaultFolder()
	QuestManager.LoadFromModule()
	SettingsManager.Load(self)
	ActionDispatcher.InitMouseAimHook(self.LocalPlayer)
	ActionDispatcher.BindInventoryWatcher(self.LocalPlayer)
	StatusSync.AutoKenEnabled = (self.Config.AutoAuraB == true)
	StatusSync.StartLoops(self.LocalPlayer, self.Config)
	self:InitAntiAFK()
	self:BuildUI()
	if SettingsManager.PendingFastMode then
		SettingsManager.PendingFastMode = false
		FastModeController.SetEnabled(true, false)
		if self.State.RefreshFns.FastMode then
			self.State.RefreshFns.FastMode()
		end
	end
	if self.Config.AutoAuraA or self.Config.AutoAuraB then
		task.delay(1.2, function()
			if not self.State.Stopped then
				StatusSync.SyncAurasStep(self.LocalPlayer, self.Config)
			end
		end)
	end
	if self.LocalPlayer and self.LocalPlayer.Character then
		self:BindCharacterParts(self.LocalPlayer.Character)
	end

	self:Connect(RunService.Heartbeat, function(dt)
		self:OnHeartbeat(dt)
	end)
	self:Connect(RunService.Stepped, function()
		self:OnStepped()
	end)
	self:Connect(self.LocalPlayer.CharacterAdded, function(newChar)
		table.clear(self.State.CollisionCache)
		self:BindCharacterParts(newChar)
		self.State.Target = nil
		self.State.HitCurrentTarget = false
		ActionDispatcher.ClearAimLock()
		StatusSync.ResetAuraLocks()
		if self.Config.AutoAuraA or self.Config.AutoAuraB then
			task.spawn(function()
				newChar:WaitForChild("HumanoidRootPart", 5)
				task.wait(1.8)
				if not self.State.Stopped and self.LocalPlayer.Character == newChar then
					StatusSync.SyncAurasStep(self.LocalPlayer, self.Config)
				end
			end)
		end

		if RaidController.Config.Enabled then
			TeleportManager.Cancel()
			RaidController.State.LowHpRetreating = false
			RaidController.State.LastArenaAnchor = nil
			RaidController.State.CurrentTarget = nil
			RaidController.State.HitCurrentTarget = false
			return
		end

		if BossController.Config.Enabled then
			TeleportManager.Cancel()
			BossController.State.CurrentTarget = nil
			BossController.State.CurrentTargetRoot = nil
			BossController.State.SafeSeaHoverPos = nil
			BossController.State.LastScanAt = -10
			return
		end

		if (self.Config.Enabled or self.Config.AutoQuestFarm) and self.State.LastFarmCFrame then
			task.spawn(function()
				local newRoot = newChar:WaitForChild("HumanoidRootPart", 5)
				if newRoot and not self.State.Stopped and (self.Config.Enabled or self.Config.AutoQuestFarm) and not RaidController.Config.Enabled and self.State.LastFarmCFrame then
					QuestManager.State.Stage = "ResumeFarm"
					TeleportManager.ToCFrame(self.State.LastFarmCFrame, self.State.LastFarmLabel, true)
				end
			end)
		end
	end)
	self:Connect(TeleportService.TeleportInitFailed, function(player)
		if player == self.LocalPlayer and BossController.State.Hopping then
			if BossController.State.LastHopJobId then
				BossController.MarkJobVisited(BossController.State.LastHopJobId)
			end
			BossController.State.Hopping = false
			BossController.State.NextHopRetryAt = os.clock() + 3.0
			BossController.State.Status = "HOP FAILED -> RETRY"
		end
	end)

	if self.State.Gui then
		self:Connect(self.State.Gui.Destroying, function()
			self:Stop()
		end)
	end

	BossController.TryResumeAfterHop(self)
	self:UpdateStatus()
end

local ok, err = pcall(function()
	NavController:Start()
end)
if not ok then
	warn("[NavController] Boot error:", err)
end
