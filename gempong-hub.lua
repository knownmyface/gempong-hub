-- Gempong Hub v3.4 TRIAL -- Anime Pixel Legends (PlaceId 127888232241302)
-- Anti-DC wrapper on top of tfooio/pixel-hub (audited GitHub script, loaded via
-- its official loader; auction/raid/gear/claim features come from that script).
-- Our layer only adds: anti-AFK poke, auto-rejoin, watchdog, GH button.
-- No webhook, no data sent out, no key system from us.
--
-- v2 (user request 2026-12-15):
--   * Branding: GEMPONG HUB, pixel font like the hub title.
--   * On execute ALL hub features start OFF, only Anti-AFK is on. No presets.
--     Turn on what you want in the hub yourself; the hub auto-saves config and
--     your values (caps, difficulty, selections) autoload next time. Toggle
--     states are forced OFF again on every manual execute. After an AFK rejoin
--     the queued payload reloads the hub with your saved toggles, so farming
--     resumes by itself.
--   * Protective options stay as saved: Skip Upgraded Gear, Use Free Pull,
--     Black Screen, Reduce Battle Effects, Block Duel/Trade Requests.
--   * Auto Equip Best Team (best team + best gear) is in the TEAM tab:
--     turn on Auto Update + Auto Equip Best Team there.
--   * UI text in English.
--   * v3: one small draggable GH button replaces dashboard + pill. Tap =
--     open/close hub menu, long-press = toggle anti-AFK, green/red dot =
--     anti-AFK state, position saved. Hub menu itself is untouched; the
--     hub's lightning launcher button in the left menu is hidden.
--   * SPAM SELL lives in the hub Auction tab (own small box under Auto
--     Sell, native hub style, listed/tries line under the toggle): races
--     auction list calls every 0.2 s until the listing posts, instead of
--     hub Auto Sell backoffs. Uses Auction tab item/price config; keep
--     hub Auto Sell OFF. Always OFF on execute (not saved).
--   * After a rejoin the queued payload resumes anti-AFK + hub silently:
--     no marker pill, and it hides the lightning launcher too, so nothing
--     sticks to the screen before you execute. Execute once to get the
--     GH button + Spam Sell box back.
--   * v3.4 trial (additions only, nothing above changed): Counter Team
--     Builder (Team tab), Spam Smart Sell + Profit Tracker (Auction),
--     Daily One-Tap (Auto tab). All start OFF on execute, not saved.

local CONFIG = {
	BASE = "pixel", -- "pixel" or "kero"
	AntiAfk = true,
	AntiAfkInterval = 60, -- seconds. Roblox idle kick ~20 min, game AFK rejoin ~18 min.
	AutoRejoin = true, -- backup if kicked/disconnected anyway
	Watchdog = true, -- reload base if its UI/script disappears (max 3x per session)
	LowFpsCap = 0, -- 0 = do not touch. Set 30 to save battery (hub also has FPS Cap
	-- + Black Screen in Settings > Misc, that is the native path)
	KeroPresetCap = 400000, -- BASE kero only, only when no config exists yet
}

local PLACE_ID = 127888232241302
local BASE_URLS = {
	pixel = "https://raw.githubusercontent.com/tfooio/pixel-hub/main/loader.lua",
	kero = "https://raw.githubusercontent.com/KeroTwT/Kero-Hub/main/Auto%20Bid",
}

local function log(...)
	print("[DEBUG-gempong]", ...)
end

if game.PlaceId ~= PLACE_ID then
	log("PlaceId is not Anime Pixel Legends (" .. tostring(game.PlaceId) .. "), stopping.")
	return
end
if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
	task.wait(0.2)
	LocalPlayer = Players.LocalPlayer
end

local env = (type(getgenv) == "function" and getgenv()) or _G
if env.APLAntiDC and env.APLAntiDC.Destroy then
	pcall(env.APLAntiDC.Destroy)
end

local S = {
	Running = true,
	AntiAfkOn = CONFIG.AntiAfk == true,
	Connections = {},
	Reloads = 0,
	LastRejoin = 0,
	BaseLoadedAt = 0,
	Status = "loading",
	StartedAt = os.clock(),
	DcCount = 0,
	RejoinCount = 0,
	SpamSellOn = false,
	SpamListed = 0,
	SpamTries = 0,
	SpamLastMsg = "",
	SmartUndercut = 5,
	SmartMsg = "",
	CounterAutoOn = false,
	CounterMsg = "pick a boss, tap build",
	DailyOn = false,
	DailyMsg = "off",
	GuildAutoOn = false,
	GuildMsg = "off",
	ProfitStartGems = nil,
	ProfitFees = 0,
	FlipOn = false,
	FlipCap = 300000,
	FlipRarity = "Any gear",
	ConfigRestored = false,
	FlipMsg = "off",
	RelistOn = false,
	BagMsg = "",
	BagWorth = nil,
	KrampusOn = false,
	KrampusDiff = 1,
	KrampusRuns = 0,
	KrampusWins = 0,
	KrampusBusy = false,
}
env.APLAntiDC = S

local function setStatus(text)
	S.Status = text
	log(text)
	if S.RefreshUi then
		pcall(S.RefreshUi)
	end
end

-- ===== Anti idle/AFK kick =====
-- Fakta dari decompile client 2026-12-12: AfkDue di Shared.Defs,
-- rejoinAt=1080, backupAt=1110, dihitung client dari input terakhir
-- (InputBegan/InputChanged). Naikkan ambangnya + input asli berkala
-- supaya Roblox idle kick 20 menit juga tidak kena.
local function raiseAfkThresholds()
	local ok, defs = pcall(function()
		return require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Defs"))
	end)
	if ok and type(defs) == "table" and type(defs.Afk) == "table" then
		if defs.Afk.rejoinAt ~= 86400 then
			log("original Afk thresholds rejoinAt =", defs.Afk.rejoinAt, "backupAt =", defs.Afk.backupAt)
		end
		defs.Afk.rejoinAt = 86400
		defs.Afk.backupAt = 86400
		return true
	end
	return false
end
raiseAfkThresholds()

local pokeFlip = false
local function pokeVirtualUser()
	-- Tiga lapis, semuanya tanpa klik tombol game dan tanpa gerakin karakter:
	-- 1) VirtualUser klik kanan di tengah layar (reset idle Roblox),
	-- 2) gerak mouse asli bolak-balik 2px (input activity buat AFK game),
	-- 3) fallback Button2Down/Up kalau ClickButton2 gagal.
	pokeFlip = not pokeFlip
	local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(838, 387)
	local center = Vector2.new(math.floor(vp.X / 2), math.floor(vp.Y / 2))
	local poked = false
	local ok, vu = pcall(game.GetService, game, "VirtualUser")
	if ok and vu then
		poked = pcall(function()
			vu:CaptureController()
			vu:ClickButton2(center)
		end)
		if not poked then
			poked = pcall(function()
				vu:Button2Down(center, workspace.CurrentCamera.CFrame)
				task.wait(0.05)
				vu:Button2Up(center, workspace.CurrentCamera.CFrame)
			end)
		end
	end
	pcall(function()
		local vim = game:GetService("VirtualInputManager")
		local dx = pokeFlip and 2 or -2
		vim:SendMouseMoveEvent(center.X + dx, center.Y, game)
		task.wait(0.05)
		vim:SendMouseMoveEvent(center.X, center.Y, game)
	end)
	return poked
end

local function connect(signal, fn)
	local ok, conn = pcall(function()
		return signal:Connect(fn)
	end)
	if ok and conn then
		table.insert(S.Connections, conn)
	end
	return ok
end

-- Idled = sinyal resmi Roblox sebelum idle kick. Poke langsung saat itu juga.
connect(LocalPlayer.Idled, function()
	if S.Running and S.AntiAfkOn then
		log("Idled detected, VirtualUser poke:", pokeVirtualUser())
	end
end)

-- Poke berkala jauh di bawah batas idle, jadi Idled mestinya tidak pernah bunyi.
task.spawn(function()
	while S.Running do
		task.wait(CONFIG.AntiAfkInterval)
		if S.Running and S.AntiAfkOn then
			raiseAfkThresholds()
			pokeVirtualUser()
		end
	end
end)

-- ===== queue_on_teleport: habis rejoin/teleport, anti-AFK + base jalan lagi sendiri =====
local function queuePayload()
	local url = BASE_URLS[CONFIG.BASE] or BASE_URLS.pixel
	-- Payload ringkas: anti-AFK berkala + load base yang sama. Config fitur tetap
	-- dari config tersimpan script aslinya (pixel autoload / Kero config.json).
	local body = table.concat({
		"local e=(type(getgenv)=='function' and getgenv()) or _G ",
		"e.APLAntiDCQueuedBoot=nil ",
		-- habis rejoin: tidak ada pill nempel; payload sembunyiin tombol
		-- petir hub juga, jadi layar bersih sebelum execute manual
		"task.spawn(function() while true do pcall(function() ",
		"local pg=game:GetService('Players').LocalPlayer:FindFirstChildOfClass('PlayerGui') ",
		"local hud=pg and pg:FindFirstChild('RollBrawl') and pg.RollBrawl:FindFirstChild('HUD') ",
		"if hud then for _,d in ipairs(hud:GetDescendants()) do ",
		"if d.Name=='Tab_pixelhub' and d:IsA('GuiObject') and d.Visible then d.Visible=false d.Active=false end end end end) ",
		"task.wait(0.5) end end) ",
		"pcall(function() local d=require(game:GetService('ReplicatedStorage'):WaitForChild('Shared'):WaitForChild('Defs')) ",
		"d.Afk.rejoinAt=86400 d.Afk.backupAt=86400 end) ",
		"task.spawn(function() local flip=false while true do task.wait(" .. tostring(CONFIG.AntiAfkInterval) .. ") ",
		"flip=not flip pcall(function() local cam=workspace.CurrentCamera ",
		"local vp=cam and cam.ViewportSize or Vector2.new(838,387) ",
		"local ctr=Vector2.new(math.floor(vp.X/2),math.floor(vp.Y/2)) ",
		"local vu=game:GetService('VirtualUser') vu:CaptureController() vu:ClickButton2(ctr) ",
		"local vim=game:GetService('VirtualInputManager') ",
		"vim:SendMouseMoveEvent(ctr.X+(flip and 2 or -2),ctr.Y,game) end) end end) ",
		"local q=queue_on_teleport or (syn and syn.queue_on_teleport) ",
		"if q and e.APLAntiDCPayload then pcall(q,e.APLAntiDCPayload) end ",
		"pcall(function() local c=game:GetService('ReplicatedStorage'):FindFirstChild('Client') "
			.. "if c then for _,n in ipairs({'StoryUI','BossRushUI','RaidUI','SecretUI','ElemRushUI','DungeonUI','GuildUI'}) do "
			.. "if not c:FindFirstChild(n) then local m=Instance.new('ModuleScript') m.Name=n m.Parent=c end end end end) ",
		string.format("loadstring(game:HttpGet(%q))()", url),
	})
	env.APLAntiDCPayload = body
	local qot = queue_on_teleport or (syn and syn.queue_on_teleport) or queueontp
	if type(qot) == "function" then
		local ok = pcall(qot, body)
		log("queue_on_teleport:", ok)
		return ok
	end
	log("queue_on_teleport not available in this executor")
	return false
end

-- ===== Preset cap Kero (cuma BASE kero, cuma kalau config belum pernah ada) =====
local function presetKeroConfig()
	if type(isfile) ~= "function" or type(writefile) ~= "function" then
		return
	end
	local folder, path = "Kero_APL_AutoBid", "Kero_APL_AutoBid/config.json"
	local ok, exists = pcall(isfile, path)
	if ok and exists then
		log("Kero config already exists, not overwritten (your UI cap is used)")
		return
	end
	pcall(function()
		if type(isfolder) == "function" and not isfolder(folder) then
			makefolder(folder)
		end
		writefile(path, HttpService:JSONEncode({
			Items = {},
			GemLimit = tostring(CONFIG.KeroPresetCap),
			ItemLimit = "0",
			AutoBuyNow = false,
			AutoClaimMail = false,
			SnipeSeconds = "0",
			AutoOffSuccess = "0",
		}))
	end)
	log("Kero preset config written: GemLimit " .. tostring(CONFIG.KeroPresetCap) .. " (pick items in the UI, toggles OFF)")
end

-- ===== Force all hub features OFF on execute (only Anti-AFK stays on) =====
-- Native UI saves options to Pixel Hub/Config/<username>/ui.json and restores
-- them on load. Before the hub loads we set every automation toggle to false
-- in that file, so nothing runs by itself. Saved values (caps, difficulty,
-- selections, codes) are left untouched and autoload as before. Protective
-- options (Skip Upgraded Gear, Use Free Pull, Black Screen, Reduce Battle
-- Effects, Block Duel/Trade Requests) keep their saved state.
local FORCE_OFF_TOGGLES = {
	"AdvisorAuto", "AdvisorEquip", -- Team tab (auto equip best team + gear)
	"AuctionBuyOn", "AuctionSellOn", "AuctionMailOn",
	"ClaimOn", "ClaimPull",
	"CrestOn", "ElemOn",
	"GearUpOn", "GearSalvageOn",
	"PetEquipOn", "PetExtrasOn", "PetFuseOn", "PetHatchOn",
	"RaidOn", "RushOn", "StarUpOn", "SummonOn",
	"TavernOn", "TavernReroll", "FoodOn", "FoodReplace",
	"WbOn",
	"KeepAuto", "KeepRaidAuto", "KeepRushAuto", "KeepSecretAuto",
}

local function forceOffPixelConfig()
	if type(isfile) ~= "function" or type(writefile) ~= "function" then
		log("force-off skipped: executor has no file functions")
		return
	end
	local folder = "Pixel Hub/Config/" .. LocalPlayer.Name
	local path = folder .. "/ui.json"
	local ok, err = pcall(function()
		if type(isfolder) == "function" and type(makefolder) == "function" then
			for _, p in ipairs({ "Pixel Hub", "Pixel Hub/Config", folder }) do
				if not isfolder(p) then
					makefolder(p)
				end
			end
		end
		local saved = {}
		if isfile(path) then
			local decodeOk, data = pcall(function()
				return HttpService:JSONDecode(readfile(path))
			end)
			if decodeOk and type(data) == "table" then
				saved = data
			end
		end
		for _, key in ipairs(FORCE_OFF_TOGGLES) do
			saved[key] = false
		end
		saved.MiscAntiAfk = true -- the one thing that stays on
		saved.KeepStory = "Off" -- story auto off too, pick it yourself in the hub
		writefile(path, HttpService:JSONEncode(saved))
	end)
	if ok then
		log("all hub features forced OFF for this execute (Anti-AFK on, saved values kept)")
	else
		log("force-off failed, base still loads:", tostring(err))
	end
end

-- ===== Branding: rename hub title to GEMPONG HUB, borrow its pixel font =====
local function brandHub()
	for _ = 1, 60 do
		local done = false
		pcall(function()
			local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
			local win = pg and pg:FindFirstChild("PixelHubWindow", true)
			if not win then
				return
			end
			for _, d in ipairs(win:GetDescendants()) do
				if (d:IsA("TextLabel") or d:IsA("TextButton"))
					and (d.Text == "PIXEL HUB" or d.Text == "GEMPONG HUB") then
					d.Text = "GEMPONG HUB"
					if S.GhButton then
						S.GhButton.FontFace = d.FontFace
					end
					done = true
					break
				end
			end
		end)
		if done then
			log("hub title is GEMPONG HUB, pixel font applied to GH button")
			return
		end
		task.wait(0.5)
	end
	log("hub title label not found, rename skipped")
end

-- ===== Load base =====
-- Game update renamed some Client UI modules; pixel-hub's activity
-- module WaitForChilds each missing one for 10s, stalling the whole
-- loader (UI included) for up to ~70s. Local placeholders make those
-- waits return instantly; the hub logs them missing and moves on.
local function patchClientModules()
	pcall(function()
		local client = game:GetService("ReplicatedStorage"):FindFirstChild("Client")
		if not client then return end
		for _, name in ipairs({ "StoryUI", "BossRushUI", "RaidUI", "SecretUI",
			"ElemRushUI", "DungeonUI", "GuildUI" }) do
			if not client:FindFirstChild(name) then
				local stub = Instance.new("ModuleScript")
				stub.Name = name
				stub.Parent = client
			end
		end
	end)
end

local function loadBase(reason, forceOff)
	local url = BASE_URLS[CONFIG.BASE] or BASE_URLS.pixel
	setStatus("loading base " .. CONFIG.BASE .. " (" .. tostring(reason) .. ")")
	if CONFIG.BASE == "kero" then
		presetKeroConfig()
	elseif forceOff then
		forceOffPixelConfig()
	end
	patchClientModules()
	local ok, err = pcall(function()
		local src = game:HttpGet(url)
		assert(type(src) == "string" and #src > 0, "HttpGet empty")
		local fn = loadstring(src)
		assert(fn, "loadstring failed to compile")
		fn()
	end)
	S.BaseLoadedAt = os.clock()
	if ok then
		setStatus("base " .. CONFIG.BASE .. " running, anti-AFK " .. (S.AntiAfkOn and "ON" or "OFF"))
		task.spawn(brandHub)
	else
		setStatus("base failed to load: " .. tostring(err))
	end
	return ok
end

-- ===== Auto rejoin kalau tetap kena kick/disconnect =====
local function rejoin(reason)
	if not CONFIG.AutoRejoin or not S.Running then
		return
	end
	if os.clock() - S.LastRejoin < 60 then
		return
	end
	S.LastRejoin = os.clock()
	S.DcCount = S.DcCount + 1
	S.RejoinCount = S.RejoinCount + 1
	setStatus("rejoin (" .. tostring(reason) .. ")")
	queuePayload()
	task.wait(3)
	pcall(function()
		TeleportService:Teleport(PLACE_ID, LocalPlayer)
	end)
end

pcall(function()
	local guiService = game:GetService("GuiService")
	connect(guiService.ErrorMessageChanged, function(msg)
		local m = tostring(msg):lower()
		if m:find("disconnect", 1, true) or m:find("kicked", 1, true) or m:find("idle", 1, true) then
			task.spawn(rejoin, msg)
		end
	end)
end)
pcall(function()
	connect(TeleportService.TeleportInitFailed, function(_, _, errMsg)
		log("teleport gagal:", tostring(errMsg))
	end)
end)

-- ===== Watchdog: base hilang = reload, dibatasi biar tidak loop =====
task.spawn(function()
	task.wait(90) -- grace period load pertama
	while S.Running do
		task.wait(30)
		local alive = (CONFIG.BASE == "kero" and env.KeroAPLAutoBid ~= nil)
			or (CONFIG.BASE ~= "kero" and env.PixelHub ~= nil)
		if CONFIG.Watchdog and S.Running and not alive and S.Reloads < 3 and os.clock() - S.BaseLoadedAt > 180 then
			S.Reloads = S.Reloads + 1
			log("watchdog: base not detected, reload #" .. S.Reloads)
			loadBase("watchdog", false)
		end
	end
end)

-- ===== FPS cap opsional =====
if CONFIG.LowFpsCap and CONFIG.LowFpsCap > 0 and type(setfpscap) == "function" then
	pcall(setfpscap, CONFIG.LowFpsCap)
	log("fps cap", CONFIG.LowFpsCap)
end

-- ===== Spam Sell: race the auction house until the listing posts =====
-- Hub Auto Sell backs off hard (house-full race 0.5 s, throttle 3 s, other
-- refusals skip the piece 5 min, Net breaker pauses 30 s after 5 failures),
-- and its server-message texts were never verified live. This loop instead
-- retries the list call every 0.2 s until the server accepts, logging the
-- exact reply text. Item/price/hours come from the hub Auction tab config
-- (choose() is the hub's own picker), so set those first and leave hub
-- Auto Sell OFF while this is on.
local spamRS = game:GetService("ReplicatedStorage")
local spamAuctionMod = nil
local spamRemote = nil
local function spamShared(fn, ...)
	if setthreadidentity then pcall(setthreadidentity, 2) end
	local ok, a, b = pcall(fn, ...)
	if setthreadidentity then pcall(setthreadidentity, 8) end
	if ok then return a, b end
	return nil, tostring(a)
end
local function spamAuction()
	if spamAuctionMod then return spamAuctionMod end
	local ok, mod = pcall(function()
		return spamRS:WaitForChild("Shared"):WaitForChild("Auction")
	end)
	if not ok or not mod then return nil end
	local loaded = spamShared(require, mod)
	if type(loaded) == "table" then spamAuctionMod = loaded end
	return spamAuctionMod
end
local function spamConfig()
	-- Live hub options first, ui.json as fallback.
	local opts = nil
	pcall(function() opts = env.PixelHub.UI.Library.Options end)
	local function val(id)
		local o = opts and opts[id]
		if o and o.Value ~= nil then return o.Value end
		return nil
	end
	local price = tonumber(val("AuctionSellPrice"))
	local buyout = tonumber(val("AuctionSellBuyout"))
	local hours = tonumber(val("AuctionSellHours"))
	if price == nil or buyout == nil or hours == nil then
		pcall(function()
			local path = "Pixel Hub/Config/" .. LocalPlayer.Name .. "/ui.json"
			if type(isfile) == "function" and isfile(path) then
				local data = HttpService:JSONDecode(readfile(path))
				if type(data) == "table" then
					price = price or tonumber(data.AuctionSellPrice)
					buyout = buyout or tonumber(data.AuctionSellBuyout)
					hours = hours or tonumber(data.AuctionSellHours)
				end
			end
		end)
	end
	return math.floor(price or 0), math.floor(buyout or 0), hours or 1
end

local function spamSellLoop()
	local lastLoggedMsg = nil
	local sameErr = 0
	while S.Running do
		if not S.SpamSellOn then
			task.wait(0.5)
			continue
		end
		local hub = env.PixelHub
		local p = hub and hub.Game and hub.Game.profile
		local choose = hub and hub.Auction and hub.Auction.choose
		local Auction = spamAuction()
		if not p or not choose or not Auction then
			S.SpamLastMsg = "waiting for hub/profile"
			task.wait(2)
			continue
		end
		if (tonumber(p.level) or 0) < (Auction.MinLevel or 50) then
			S.SpamLastMsg = "opens at level " .. (Auction.MinLevel or 50)
			task.wait(5)
			continue
		end
		local out = type(p.ah) == "table" and type(p.ah.out) == "table" and p.ah.out or {}
		local used = 0
		for _ in out do used += 1 end
		local slots = spamShared(Auction.Slots, p) or 1
		if used >= slots then
			S.SpamLastMsg = "slot busy (" .. used .. "/" .. slots .. ")"
			task.wait(3)
			continue
		end
		local now = hub.Game.now and hub.Game.now() or os.time()
		local cd = (type(p.ah) == "table" and tonumber(p.ah.cd) or 0) - math.floor(now)
		if cd > 0 then
			S.SpamLastMsg = "cooldown " .. cd .. "s"
			task.wait(math.clamp(cd, 0.5, 5))
			continue
		end
		local okChoose, ref, it = pcall(choose, p)
		if not okChoose then
			S.SpamLastMsg = "choose error"
			task.wait(5)
			continue
		end
		if not ref then
			S.SpamLastMsg = tostring(it or "nothing to sell")
			task.wait(5)
			continue
		end
		local startCfg, buyoutCfg, hours = spamConfig()
		if smartPriceFor then
			local sp = smartPriceFor(it)
			if sp then startCfg, buyoutCfg = sp, sp end
		end
		local price, perr = spamShared(Auction.Start, it, startCfg)
		if not price then
			S.SpamLastMsg = tostring(perr or "bad start price (set it in hub Auction tab)")
			task.wait(5)
			continue
		end
		local buyNow, berr = spamShared(Auction.BuyNow, price, buyoutCfg)
		if buyNow == nil then
			S.SpamLastMsg = tostring(berr or "bad buy now price")
			task.wait(5)
			continue
		end
		local fee = spamShared(Auction.Fee, price, it) or 0
		if (p.gems or 0) < fee then
			S.SpamLastMsg = "need " .. fee .. " gems for the fee"
			task.wait(5)
			continue
		end
		if not spamRemote then
			spamRemote = spamRS:WaitForChild("Remotes"):WaitForChild("Auction")
		end
		S.SpamTries += 1
		local ok, res = pcall(function()
			return spamRemote:InvokeServer("list", ref, { p = price, h = hours, b = buyNow or nil })
		end)
		if ok and type(res) == "table" and res.ok then
			S.SpamListed += 1
			S.ProfitFees += (tonumber(res.fee) or fee or 0)
			sameErr = 0
			local name = spamShared(Auction.Name, it) or tostring(ref.id)
			S.SpamLastMsg = "listed " .. name
			log("spam sell: listed", name, "from", price, "fee", res.fee or fee, "| tries", S.SpamTries)
			if S.RefreshUi then pcall(S.RefreshUi) end
			task.wait(0.5)
			continue
		end
		local msg = not ok and tostring(res) or type(res) == "table" and tostring(res.msg) or "no result"
		S.SpamLastMsg = #msg > 48 and (msg:sub(1, 45) .. "...") or msg
		if msg ~= lastLoggedMsg then
			lastLoggedMsg = msg
			sameErr = 0
			log("spam sell: server reply:", msg)
		else
			sameErr += 1
		end
		-- House-full / throttle replies: keep racing at full speed.
		-- Any other repeated refusal: still retry, just gentler.
		local racing = msg:find("full", 1, true) or msg:find("Wait a moment", 1, true)
			or msg:find("One thing at a time", 1, true)
		if racing or sameErr < 30 then
			task.wait(0.2)
		else
			task.wait(2)
		end
	end
end


-- ===== Gempong features v3.4 (additions only) =====
-- Counter Team Builder, Spam Smart Sell pricing, Profit Tracker, Daily.
-- Everything is defensive: any missing game data shows on the label
-- instead of erroring, and every toggle starts OFF / not saved.
local gMods = {}
local function gMod(name)
	if gMods[name] then return gMods[name] end
	local ok, mod = pcall(function()
		return spamRS:WaitForChild("Shared"):WaitForChild(name)
	end)
	if not ok or not mod then return nil end
	local loaded = spamShared(require, mod)
	if type(loaded) == "table" then gMods[name] = loaded end
	return gMods[name]
end
local function gProfile()
	local hub = env.PixelHub
	return hub, hub and hub.Game and hub.Game.profile
end


-- ---- Gempong config file: undercut + counter boss pick ----
-- Hub options already autoload from the hub's own ui.json. This file only
-- holds Gempong settings. Toggles are NOT saved: they start OFF on
-- execute, same rule as the rest of the hub.
local GCFG_PATH = "GempongHub/config.json"
local gcfg = { undercut = 5, counterBoss = "Any boss (first with wins)", toggles = {}, flipCap = 300000, flipRarity = "Any gear" }
local function gcfgSave()
	pcall(function()
		if type(makefolder) == "function" and type(isfolder) == "function"
			and not isfolder("GempongHub") then
			makefolder("GempongHub")
		end
		if type(writefile) == "function" then
			writefile(GCFG_PATH, HttpService:JSONEncode(gcfg))
		end
	end)
end
local function gcfgLoad()
	pcall(function()
		if type(isfile) == "function" and isfile(GCFG_PATH) then
			local data = HttpService:JSONDecode(readfile(GCFG_PATH))
			if type(data) == "table" then
				if tonumber(data.undercut) then gcfg.undercut = tonumber(data.undercut) end
				if type(data.counterBoss) == "string" then gcfg.counterBoss = data.counterBoss end
				if type(data.toggles) == "table" then gcfg.toggles = data.toggles end
				if tonumber(data.flipCap) then gcfg.flipCap = tonumber(data.flipCap) end
				if type(data.flipRarity) == "string" then gcfg.flipRarity = data.flipRarity end
			end
		end
	end)
	S.SmartUndercut = gcfg.undercut
	S.FlipCap = gcfg.flipCap or 300000
	S.FlipRarity = gcfg.flipRarity or "Any gear"
end
gcfgLoad()

-- ---- Spam Smart Sell pricing: median buy-now of same-name listings ----
local smartCache = {} -- name -> {at=clock, price=nil|number, comps=n}
function smartPriceFor(it)
	local Auction = spamAuction()
	if not Auction then return nil end
	local name = spamShared(Auction.Name, it)
	if not name then return nil end
	local hit = smartCache[name]
	if hit and os.clock() - hit.at < 90 then
		if hit.price then
			S.SmartMsg = name .. " median " .. hit.median .. " (" .. hit.comps .. " comps) -> " .. hit.price
			return hit.price
		end
		S.SmartMsg = name .. ": only " .. hit.comps .. " comps, manual price"
		return nil
	end
	if not spamRemote then
		spamRemote = spamRS:WaitForChild("Remotes"):WaitForChild("Auction")
	end
	local prices = {}
	local queries = { name, name:match("^%S+") }
	for _, q in ipairs(queries) do
		if #prices > 0 then break end
		for page = 1, 3 do
			local ok, res = pcall(function()
				return spamRemote:InvokeServer("browse", { cat = "all", sort = "low", page = page, q = q })
			end)
			if not ok or type(res) ~= "table" or type(res.list) ~= "table" then break end
			for _, l in ipairs(res.list) do
				local bo = tonumber(l.bo)
				if bo and bo > 0 and spamShared(Auction.Name, l.g) == name then
					prices[#prices + 1] = bo
				end
			end
			if page >= (tonumber(res.pages) or 1) then break end
		end
	end
	table.sort(prices)
	local entry = { at = os.clock(), comps = #prices }
	if #prices >= 3 then
		local mid = prices[math.floor((#prices + 1) / 2)]
		entry.median = mid
		entry.price = math.max(1, math.floor(mid * (1 - (S.SmartUndercut or 5) / 100)))
		S.SmartMsg = name .. " median " .. mid .. " (" .. #prices .. " comps) -> " .. entry.price
		log("smart price:", S.SmartMsg)
	else
		S.SmartMsg = name .. ": only " .. #prices .. " comps, manual price"
	end
	smartCache[name] = entry
	return entry.price
end

local function medianForName(name)
	local hit = smartCache[name]
	if hit and os.clock() - hit.at < 90 then return hit.median, hit.comps end
	local Auction = spamAuction()
	if not Auction then return nil, 0 end
	if not spamRemote then
		spamRemote = spamRS:WaitForChild("Remotes"):WaitForChild("Auction")
	end
	local prices = {}
	local queries = { name, name:match("^%S+") }
	for _, q in ipairs(queries) do
		if #prices > 0 then break end
		for page = 1, 3 do
			local ok, res = pcall(function()
				return spamRemote:InvokeServer("browse", { cat = "all", sort = "low", page = page, q = q })
			end)
			if not ok or type(res) ~= "table" or type(res.list) ~= "table" then break end
			for _, l in ipairs(res.list) do
				local bo = tonumber(l.bo)
				if bo and bo > 0 and spamShared(Auction.Name, l.g) == name then
					prices[#prices + 1] = bo
				end
			end
			if page >= (tonumber(res.pages) or 1) then break end
		end
	end
	table.sort(prices)
	local entry = { at = os.clock(), comps = #prices }
	if #prices >= 3 then
		entry.median = prices[math.floor((#prices + 1) / 2)]
		entry.price = math.max(1, math.floor(entry.median * (1 - (S.SmartUndercut or 5) / 100)))
	end
	smartCache[name] = entry
	return entry.median, entry.comps
end

-- ---- Flip Sniper: buy-now far below market median = mislist, grab it ----
-- Bid listings are ignored on purpose; only instant buy-now counts.
local flipBusy = false
local function flipScan()
	if flipBusy or not S.FlipOn then return end
	flipBusy = true
	local ok, err = pcall(function()
		local hub = env.PixelHub
		local Auction = spamAuction()
		if not hub or not Auction then return end
		local p = hub.Game and hub.Game.profile
		if not p then return end
		if not spamRemote then
			spamRemote = spamRS:WaitForChild("Remotes"):WaitForChild("Auction")
		end
		local lookups = 0
		for page = 1, 3 do
			if not S.FlipOn then break end
			local okB, res = pcall(function()
				return spamRemote:InvokeServer("browse", { cat = "all", sort = "low", page = page, q = "" })
			end)
			if not okB or type(res) ~= "table" or type(res.list) ~= "table" then break end
			for _, l in ipairs(res.list) do
				local bo = tonumber(l.bo)
				local rarOk = true
				if S.FlipRarity and S.FlipRarity ~= "Any gear" then
					rarOk = false
					pcall(function()
						local Meta = gMod("Meta")
						local want = S.FlipRarity:gsub("%+$", "")
						if Meta and type(Meta.GearRarities) == "table"
							and type(l.g) == "table" and tonumber(l.g.r) then
							for r, info in ipairs(Meta.GearRarities) do
								if info and info.name == want and l.g.r >= r then
									rarOk = true
								end
							end
						end
					end)
				end
				if rarOk and bo and bo > 0 and bo <= (S.FlipCap or 300000) and lookups < 6 then
					local name = spamShared(Auction.Name, l.g)
					if name then
						if not smartCache[name] then lookups += 1 end
						local median, comps = medianForName(name)
						if median and comps >= 3 and bo <= median * 0.5
							and (p.gems or 0) > bo then
							local okBuy, r = pcall(function()
								return spamRemote:InvokeServer("buynow", l.id, bo)
							end)
							if okBuy and type(r) == "table" and r.ok then
								S.FlipMsg = "sniped " .. name .. " for " .. bo
									.. " (median " .. median .. ") " .. os.date("%H:%M")
								log("FLIP SNIPER:", S.FlipMsg)
							else
								S.FlipMsg = "missed " .. name .. " at " .. bo
								log("flip sniper missed:", name, bo,
									type(r) == "table" and tostring(r.msg) or tostring(r))
							end
						end
					end
				end
			end
			if page >= (tonumber(res.pages) or 1) then break end
			task.wait(0.5)
		end
		if S.FlipMsg == "off" or S.FlipMsg == "scanning" then
			S.FlipMsg = "scanning - cap " .. tostring(S.FlipCap)
		end
	end)
	if not ok then log("ERROR flip sniper:", err) end
	flipBusy = false
end
task.spawn(function()
	while S.Running do
		if S.FlipOn then flipScan() end
		task.wait(20)
	end
end)

-- ---- Auto Relist: claim mail, then Spam Smart Sell lists it back ----
local relistBusy = false
local function relistCycle()
	if relistBusy then return end
	relistBusy = true
	pcall(function()
		if not spamRemote then
			spamRemote = spamRS:WaitForChild("Remotes"):WaitForChild("Auction")
		end
		local ok, res = pcall(function()
			return spamRemote:InvokeServer("claim", "all")
		end)
		if ok and type(res) == "table" then
			log("auto relist: claimed mail", tostring(res.n), "items")
		end
		S.SpamSellOn = true
		if S.SpamToggle and S.SpamToggle.SetValue then
			pcall(function() S.SpamToggle:SetValue(true) end)
		end
	end)
	relistBusy = false
end
task.spawn(function()
	while S.Running do
		if S.RelistOn then relistCycle() end
		task.wait(300)
	end
end)

-- ---- Gear Worth: estimated bag value from auction medians ----
local bagBusy = false
local function bagWorthScan()
	if bagBusy then return end
	bagBusy = true
	local ok, err = pcall(function()
		local hub = env.PixelHub
		local Auction = spamAuction()
		if not hub or not Auction then return end
		local p = hub.Game and hub.Game.profile
		if not p or type(p.gear) ~= "table" then return end
		local Meta = gMod("Meta")
		local floor = Auction.MinGearRarity or 5
		local counts, lookups, totalPieces = {}, 0, 0
		for _, g in pairs(p.gear) do
			if (g.r or 0) >= floor then
				totalPieces += 1
				local name = Meta and spamShared(Meta.GearName, g)
					or spamShared(Auction.Name, g)
				if name then counts[tostring(name)] = (counts[tostring(name)] or 0) + 1 end
			end
		end
		local total, priced = 0, 0
		for name, n in pairs(counts) do
			if lookups < 12 or smartCache[name] then
				if not smartCache[name] then lookups += 1 end
				local median = medianForName(name)
				if median then
					total += median * n
					priced += n
				end
			end
		end
		S.BagWorth = total
		S.BagMsg = "bag ~" .. total .. " gems (" .. priced .. "/" .. totalPieces .. " priced)"
		log("gear worth:", S.BagMsg)
		if S.RefreshUi then pcall(S.RefreshUi) end
	end)
	if not ok then log("ERROR gear worth:", err) end
	bagBusy = false
end
-- auto-estimate once after execute, when the profile is ready
task.spawn(function()
	for _ = 1, 30 do
		task.wait(2)
		local hub = env.PixelHub
		if hub and hub.Game and hub.Game.profile then break end
	end
	bagWorthScan()
end)

-- ---- Counter Team Builder ----
local powerCache, powerCacheAt = {}, 0
local function unitPower(p, key)
	if os.clock() - powerCacheAt > 120 then powerCache, powerCacheAt = {}, os.clock() end
	if powerCache[key] == nil then
		local Meta = gMod("Meta")
		powerCache[key] = (Meta and spamShared(function()
			return Meta.Power(Meta.FighterStats(p, key, nil, {}, nil))
		end)) or 0
	end
	return powerCache[key]
end
local function bossList()
	local ER = gMod("ElemRush")
	if not ER or type(ER.List) ~= "table" or type(ER.Bosses) ~= "table" then return nil end
	local out = {}
	for _, key in ipairs(ER.List) do
		local b = ER.Bosses[key]
		if b and b.name then out[#out + 1] = { key = key, name = b.name } end
	end
	return #out > 0 and out or nil
end
-- Best counter team for one boss: group owned units by element, test each
-- element's top 4 against the game's own TeamOk check, keep the strongest
-- passing group. No counter table needed, the game itself judges.
local function buildCounter(p, bossKey)
	local ER, Elements = gMod("ElemRush"), gMod("Elements")
	if not ER or not Elements then return nil, "game data not ready" end
	local byEl = {}
	for key in pairs(p.owned or {}) do
		local el = spamShared(Elements.Of, key)
		if el then
			byEl[el] = byEl[el] or {}
			table.insert(byEl[el], key)
		end
	end
	local best, bestPower = nil, -1
	for el, keys in pairs(byEl) do
		table.sort(keys, function(a, b) return unitPower(p, a) > unitPower(p, b) end)
		if #keys >= 4 then
			local team = { keys[1], keys[2], keys[3], keys[4] }
			local ok = spamShared(ER.TeamOk, p, bossKey, Elements, team)
			if ok then
				local pw = 0
				for _, k in ipairs(team) do pw += unitPower(p, k) end
				if pw > bestPower then best, bestPower = team, pw end
			end
		end
	end
	if best then return best end
	return nil, "no full counter team owned for this boss"
end
local function pieceScore(g)
	local EquipM = gMod("Equip")
	return (g.r or 0) * 1e6 + (g.l or 0) * 1000
		+ (EquipM and spamShared(EquipM.Quality, g) or 0) * 100
end
local counterBusy = false
local function equipCounter(bossKey, bossName)
	if counterBusy then return end
	counterBusy = true
	local ok, err = pcall(function()
		local hub, p = gProfile()
		if not hub or not p then S.CounterMsg = "waiting for hub/profile" return end
		local team, why = buildCounter(p, bossKey)
		if not team then S.CounterMsg = why or "cannot build" return end
		-- best gear per unit: same type as currently worn in that slot
		-- first, else best unused piece; server rejects wrong types safely
		local used = {}
		for _, key in ipairs(team) do
			for slot = 1, 2 do
				local curId = (p.equip and p.equip[key] or {})[slot]
				local curType = curId and p.gear and p.gear[curId] and p.gear[curId].t
				local pick, top = nil, -1
				for id, g in pairs(p.gear or {}) do
					if not used[id] and (not curType or g.t == curType) then
						local sc = pieceScore(g) + (id == curId and 0.5 or 0)
						if sc > top then pick, top = id, sc end
					end
				end
				if pick then
					used[pick] = true
					if pick ~= curId then
						local res = hub.Net.call("Gear", "equip", key, slot, pick)
						if not res then
							hub.Net.call("Gear", "unequip", key, 3 - slot)
							hub.Net.call("Gear", "equip", key, slot, pick)
						end
					end
				end
			end
		end
		local cur = p.team or {}
		local same = #cur == #team
		if same then
			for i, k in ipairs(team) do if cur[i] ~= k then same = false break end end
		end
		if not same then hub.Net.fire("SetTeam", team) end
		task.wait(1.5)
		local _, p2 = gProfile()
		local now = (p2 and p2.team) or {}
		local match = 0
		for i, k in ipairs(team) do if now[i] == k then match += 1 end end
		S.CounterMsg = match == #team
			and ("counter team on for " .. bossName)
			or ("equipped " .. match .. "/" .. #team .. " for " .. bossName .. " (retry if in a run)")
		log("counter team:", S.CounterMsg, table.concat(team, ","))
	end)
	if not ok then
		S.CounterMsg = "counter error, see log"
		log("ERROR counter team:", err)
	end
	counterBusy = false
end
-- Auto Counter: while Elemental Rush auto is on, swap to the counter team
-- of the first boss that still has wins and rejects the current team.
local function counterWatcher()
	local lastSwap = 0
	while S.Running do
		task.wait(5)
		if S.CounterAutoOn and os.clock() - lastSwap > 20 then
			pcall(function()
				local hub, p = gProfile()
				local ER, Elements = gMod("ElemRush"), gMod("Elements")
				if not hub or not p or not ER or not Elements then return end
				if hub.Activity and hub.Activity.inRun and hub.Activity.inRun() then return end
				for _, b in ipairs(bossList() or {}) do
					local left = spamShared(ER.WinsLeft, p, b.key, p.day) or 0
					if left > 0 then
						local okTeam = spamShared(ER.TeamOk, p, b.key, Elements, p.team or {})
						if not okTeam then
							lastSwap = os.clock()
							equipCounter(b.key, b.name)
						end
						break -- only the first boss with wins matters
					end
				end
			end)
		end
	end
end


-- ---- Auto Guild: click CHECK-IN / CLAIM in the guild window ----
-- Guild state is not in the profile and the remote verbs are not exposed
-- in client constants, so this drives the game's own guild UI buttons
-- (same clicks as tapping manually). Cycle: open guild menu, click any
-- visible CHECK / CLAIM button inside the guild window, close it.
-- Skips while in a run. Runs on enable, then every 15 minutes.
local function clickGuiButton(btn)
	local ok = false
	if type(firesignal) == "function" then
		ok = pcall(firesignal, btn.MouseButton1Click)
	end
	if not ok then
		pcall(function()
			local vim = game:GetService("VirtualInputManager")
			local pos = btn.AbsolutePosition + btn.AbsoluteSize / 2
			vim:SendMouseButtonEvent(pos.X, pos.Y, 0, true, game, 0)
			task.wait(0.05)
			vim:SendMouseButtonEvent(pos.X, pos.Y, 0, false, game, 0)
			ok = true
		end)
	end
	return ok
end
local function findButtons(root, words)
	local found = {}
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("GuiButton") and d.Visible and d.AbsoluteSize.X > 10
			and not d:FindFirstAncestor("PixelHubWindow") then
			local texts = { (d.Name or ""):upper() }
			if d:IsA("TextButton") then
				texts[#texts + 1] = (d.Text or ""):upper()
			end
			for _, c in ipairs(d:GetDescendants()) do
				if c:IsA("TextLabel") or c:IsA("TextButton") then
					texts[#texts + 1] = (c.Text or ""):upper()
				end
			end
			for _, w in ipairs(words) do
				local hit = false
				for _, t in ipairs(texts) do
					if t:find(w, 1, true) then hit = true break end
				end
				if hit then
					found[#found + 1] = d
					break
				end
			end
		end
	end
	return found
end
local function guildWindow()
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then return nil end
	for _, d in ipairs(pg:GetDescendants()) do
		if d:IsA("GuiObject") and d.Visible
			and d.Name:lower():find("guild", 1, true)
			and d.AbsoluteSize.X > 200 and d.AbsoluteSize.Y > 150 then
			return d
		end
	end
	return nil
end
local guildBusy = false
local function guildCycle()
	if guildBusy then return end
	guildBusy = true
	local ok, err = pcall(function()
		local hub = env.PixelHub
		if hub and hub.Activity and hub.Activity.inRun and hub.Activity.inRun() then
			S.GuildMsg = "in a run, will retry"
			return
		end
		local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if not pg then S.GuildMsg = "no PlayerGui" return end
		-- window frame name is unknown, so do not gate on detecting it:
		-- open via menu if no check/claim button is visible yet, then
		-- click whatever CHECK / CLAIM buttons exist outside the hub
		if #findButtons(pg, { "CHECK", "CLAIM" }) == 0 then
			local menu = findButtons(pg, { "GUILD" })
			if #menu == 0 then
				S.GuildMsg = "guild menu button not found"
				return
			end
			clickGuiButton(menu[1])
			task.wait(2)
		end
		local clicked = {}
		for _ = 1, 4 do
			local btns = findButtons(pg, { "CHECK", "CLAIM" })
			local fresh = 0
			for _, b in ipairs(btns) do
				local key = b:GetFullName()
				if not clicked[key] then
					clicked[key] = true
					fresh += 1
					if clickGuiButton(b) then
						log("auto guild: clicked", b.Name)
					end
					task.wait(0.8)
				end
			end
			if fresh == 0 then break end
			task.wait(1)
		end
		local n = 0
		for _ in pairs(clicked) do n += 1 end
		S.GuildMsg = n > 0 and ("clicked " .. n .. " guild button(s) "
			.. os.date("%H:%M")) or "nothing to claim " .. os.date("%H:%M")
		local closers = findButtons(pg, { "CLOSE" })
		if #closers > 0 then clickGuiButton(closers[1]) end
	end)
	if not ok then
		S.GuildMsg = "guild error, see log"
		log("ERROR auto guild:", err)
	end
	guildBusy = false
end
local function guildWatcher()
	local last = 0
	while S.Running do
		task.wait(5)
		if S.GuildAutoOn and os.clock() - last > 900 then
			last = os.clock()
			guildCycle()
		end
	end
end

-- ---- Daily One-Tap: orchestrate hub dailies, restore toggles on off ----
local DAILY_TOGGLES = { "ClaimOn", "AuctionMailOn", "ElemOn", "RushOn", "RaidOn" }
local dailyPrev = nil
local function setHubToggle(id, v)
	local hub = env.PixelHub
	local t = hub and hub.UI and hub.UI.Library and hub.UI.Library.Toggles
		and hub.UI.Library.Toggles[id]
	if t and t.SetValue then pcall(function() t:SetValue(v) end) return true end
	return false
end
local function hubToggleValue(id)
	local hub = env.PixelHub
	local t = hub and hub.UI and hub.UI.Library and hub.UI.Library.Toggles
		and hub.UI.Library.Toggles[id]
	return t and t.Value == true
end
local function dailySet(on)
	if on then
		dailyPrev = {}
		for _, id in ipairs(DAILY_TOGGLES) do
			dailyPrev[id] = hubToggleValue(id)
			setHubToggle(id, true)
		end
		S.GuildAutoOn = true
		if S.GuildAutoToggle and S.GuildAutoToggle.SetValue then
			pcall(function() S.GuildAutoToggle:SetValue(true, true) end)
		end
		task.spawn(guildCycle)
		S.DailyMsg = "dailies running"
		log("daily one-tap on: claim/mail/elem/rush/raid (counter stays off)")
	else
		if dailyPrev then
			for _, id in ipairs(DAILY_TOGGLES) do
				if not dailyPrev[id] then setHubToggle(id, false) end
			end
			dailyPrev = nil
		end
		S.DailyMsg = "off"
		log("daily one-tap off, toggles restored")
	end
end
local function dailyWatcher()
	while S.Running do
		task.wait(5)
		if S.DailyOn then
			pcall(function()
				local _, p = gProfile()
				local ER = gMod("ElemRush")
				local winsLeft = "?"
				if p and ER then
					local total = 0
					for _, b in ipairs(bossList() or {}) do
						total += spamShared(ER.WinsLeft, p, b.key, p.day) or 0
					end
					winsLeft = tostring(total)
				end
				S.DailyMsg = "elem wins left " .. winsLeft
					.. " - raid " .. (hubToggleValue("RaidOn") and "on" or "off")
					.. " - rush " .. (hubToggleValue("RushOn") and "on" or "off")
					.. " - claim/mail on"
			end)
		end
	end
end

-- ---- Profit Tracker: session gems delta + spam-sell fees ----
local function profitWatcher()
	while S.Running do
		task.wait(2)
		pcall(function()
			local _, p = gProfile()
			if p and type(p.gems) == "number" then
				if S.ProfitStartGems == nil then S.ProfitStartGems = p.gems end
				if S.ProfitLabel then
					local d = p.gems - S.ProfitStartGems
					S.ProfitLabel:SetText(string.format(
						"gems %s%d this session - listed %d - fees %d",
						d >= 0 and "+" or "", d, S.SpamListed, S.ProfitFees))
				end
			end
		end)
	end
end

-- ===== Dashboard anti-DC: horizontal, minimize + drag (touch HP) =====
-- Ukuran 540x114 di viewport HP landscape ~838x387: melebar ke samping, bukan
-- manjang ke atas. Jangkar awal kiri-atas (12,10) di bawah top bar, jadi header
-- + tombol minimize selalu kelihatan dan terjangkau. Tidak ada frame
-- layar-penuh: yang Active cuma tombol beneran (drag header, minimize,
-- toggle, pill), semua frame/label dekoratif Active = false.
local function buildUi()
	local parent = nil
	if type(gethui) == "function" then
		local ok, hui = pcall(gethui)
		if ok and hui then
			parent = hui
		end
	end
	if not parent then
		parent = LocalPlayer:WaitForChild("PlayerGui", 10)
	end
	if not parent then
		return
	end
	pcall(function()
		for _, child in ipairs(parent:GetChildren()) do
			if child.Name == "APLAntiDC" or child.Name == "AplAntiDcPill" then
				child:Destroy()
			end
		end
	end)

	local UserInputService = game:GetService("UserInputService")
	local camera = workspace.CurrentCamera

	local GOLD = Color3.fromRGB(212, 175, 55)
	local GOLD_SOFT = Color3.fromRGB(255, 220, 130)
	local INK = Color3.fromRGB(12, 12, 16)
	local GREEN = Color3.fromRGB(46, 160, 90)
	local RED = Color3.fromRGB(178, 62, 62)

	local gui = Instance.new("ScreenGui")
	gui.Name = "APLAntiDC"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 10
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = parent

	local function corner(obj, radius)
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, radius)
		c.Parent = obj
	end
	local function stroke(obj, color, transparency)
		local s = Instance.new("UIStroke")
		s.Color = color
		s.Thickness = 1
		s.Transparency = transparency
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.Parent = obj
	end

	local function viewport()
		if camera then
			return camera.ViewportSize
		end
		return Vector2.new(838, 387)
	end
	local function clampToScreen(frame)
		local vp = viewport()
		local w = frame.AbsoluteSize.X
		local h = frame.AbsoluteSize.Y
		if w <= 0 then
			w = frame.Size.X.Offset
		end
		if h <= 0 then
			h = frame.Size.Y.Offset
		end
		local maxX = math.max(4, vp.X - w - 4)
		local maxY = math.max(4, vp.Y - h - 48)
		local x = math.clamp(frame.Position.X.Offset, 4, maxX)
		local y = math.clamp(frame.Position.Y.Offset, 4, maxY)
		frame.Position = UDim2.fromOffset(x, y)
	end

	-- Drag manual (touch + mouse). Tap = gerak kecil + cepat, long-press =
	-- gerak kecil + ditahan, drag = gerak jauh. Tiga-tiganya beda aksi.
	local function makeDraggable(handle, target, onTap, onLongPress, onDragEnd)
		local dragging = false
		local dragInput = nil
		local startPos = nil
		local startOffset = nil
		local startClock = 0
		connect(handle.InputBegan, function(input)
			if input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1 then
				dragging = true
				dragInput = input
				startPos = input.Position
				startOffset = Vector2.new(target.Position.X.Offset, target.Position.Y.Offset)
				startClock = os.clock()
			end
		end)
		connect(UserInputService.InputChanged, function(input)
			if dragging and input == dragInput and startPos and startOffset then
				local delta = input.Position - startPos
				target.Position = UDim2.fromOffset(startOffset.X + delta.X, startOffset.Y + delta.Y)
				clampToScreen(target)
			end
		end)
		connect(UserInputService.InputEnded, function(input)
			if dragging and input == dragInput then
				local moved = startPos and (input.Position - startPos).Magnitude or 0
				local held = os.clock() - startClock
				dragging = false
				dragInput = nil
				clampToScreen(target)
				if moved < 7 then
						if held >= 0.75 and onLongPress then
						onLongPress()
					elseif onTap then
						onTap()
					end
				elseif onDragEnd then
					onDragEnd()
				end
			end
		end)
	end

	-- Satu tombol kecil GH: tap buka/tutup menu hub, tahan lama toggle
	-- anti-AFK, drag buat pindah (posisi kesimpen). Titik hijau/merah =
	-- anti-AFK nyala/mati. Menu hub-nya sendiri tidak diubah sama sekali.
	local ghBtn = Instance.new("TextButton")
	ghBtn.Name = "GhButton"
	ghBtn.BackgroundColor3 = INK
	ghBtn.BackgroundTransparency = 0.06
	ghBtn.BorderSizePixel = 0
	ghBtn.Active = true
	ghBtn.AutoButtonColor = false
	ghBtn.Font = Enum.Font.Arcade -- pixel font until the hub title font is borrowed
	ghBtn.Text = "GH"
	ghBtn.TextSize = 20
	ghBtn.TextColor3 = GOLD_SOFT
	ghBtn.ZIndex = 5
	ghBtn.Size = UDim2.fromOffset(54, 54)
	ghBtn.Parent = gui
	local bagLbl = Instance.new("TextLabel")
	bagLbl.Name = "BagWorthLabel"
	bagLbl.BackgroundTransparency = 1
	bagLbl.Font = Enum.Font.Arcade
	bagLbl.TextSize = 9
	bagLbl.TextColor3 = GOLD_SOFT
	bagLbl.TextStrokeTransparency = 0.4
	bagLbl.Text = ""
	bagLbl.Size = UDim2.fromOffset(110, 12)
	bagLbl.Position = UDim2.fromOffset(-28, 56)
	bagLbl.ZIndex = 5
	bagLbl.Active = false
	bagLbl.Parent = ghBtn
	S.BagMiniLabel = bagLbl
	corner(ghBtn, 14)
	stroke(ghBtn, GOLD, 0.3)

	local dot = Instance.new("Frame")
	dot.Name = "AfkDot"
	dot.BackgroundColor3 = GREEN
	dot.BorderSizePixel = 0
	dot.Active = false
	dot.ZIndex = 6
	dot.AnchorPoint = Vector2.new(1, 1)
	dot.Position = UDim2.new(1, -5, 1, -5)
	dot.Size = UDim2.fromOffset(10, 10)
	dot.Parent = ghBtn
	corner(dot, 5)
	stroke(dot, INK, 0)

	local POS_PATH = "GempongHub/gh-pos.txt"
	local function loadPos()
		if type(isfile) == "function" and type(readfile) == "function" and isfile(POS_PATH) then
			local ok, data = pcall(readfile, POS_PATH)
			if ok and type(data) == "string" then
				local x, y = data:match("(-?%d+)%s*,%s*(-?%d+)")
				if x and y then
					return tonumber(x), tonumber(y)
				end
			end
		end
		return nil
	end
	local function savePos()
		pcall(function()
			if type(isfolder) == "function" and type(makefolder) == "function"
				and not isfolder("GempongHub") then
				makefolder("GempongHub")
			end
			if type(writefile) == "function" then
				writefile(POS_PATH, string.format("%d,%d",
					math.floor(ghBtn.Position.X.Offset),
					math.floor(ghBtn.Position.Y.Offset)))
			end
		end)
	end
	local savedX, savedY = loadPos()
	if savedX and savedY then
		ghBtn.Position = UDim2.fromOffset(savedX, savedY)
	else
		local vp = viewport()
		ghBtn.Position = UDim2.fromOffset(math.max(4, vp.X - 66), 96)
	end
	clampToScreen(ghBtn)

	local function refresh()
		dot.BackgroundColor3 = S.AntiAfkOn and GREEN or RED
		if S.BagMiniLabel then
			S.BagMiniLabel.Text = S.BagWorth and ("bag ~" .. S.BagWorth) or ""
		end
		if S.SpamLabel and S.SpamLabel.SetText then
			local msg = S.SpamLastMsg or ""
			if #msg > 42 then
				msg = msg:sub(1, 42) .. "..."
			end
			local text = "listed " .. S.SpamListed .. " - tries " .. S.SpamTries
			if msg ~= "" then
				text = text .. " - " .. msg
			end
			pcall(function()
				S.SpamLabel:SetText(text)
			end)
		end
	end
	S.RefreshUi = refresh
	S.GhButton = ghBtn

	local function toggleHub()
		local done = false
		pcall(function()
			local hub = env.PixelHub
			if hub and hub.UI and hub.UI.Library and hub.UI.Library.Toggle then
				hub.UI.Library:Toggle()
				done = true
			end
		end)
		if not done then
			pcall(function()
				local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
				local win = pg and pg:FindFirstChild("PixelHubWindow", true)
				if win and win:IsA("GuiObject") then
					win.Visible = not win.Visible
					done = true
				end
			end)
		end
		if not done then
			pcall(function()
				local vim = game:GetService("VirtualInputManager")
				vim:SendKeyEvent(true, Enum.KeyCode.P, false, game)
				task.wait(0.05)
				vim:SendKeyEvent(false, Enum.KeyCode.P, false, game)
			end)
		end
		log("GH tapped, hub window toggled")
	end

	makeDraggable(ghBtn, ghBtn, toggleHub, function()
		S.AntiAfkOn = not S.AntiAfkOn
		refresh()
		setStatus("anti-AFK " .. (S.AntiAfkOn and "ON" or "OFF") .. " (GH long-press)")
	end, savePos)

	-- SPAM SELL box di tab Auction hub, gaya native hub, di bawah Auto Sell.
	-- Menu hub lain tidak disentuh. Toggle tidak kesimpen (NoSave), jadi
	-- selalu OFF pas execute. Inject sekali per instance hub; kalau hub
	-- reload, box dibuat lagi dan state toggle disamakan.
	local injectedFor = nil
	local injectErrLogged = false
	-- Re-execute pas hub masih jalan (loader hub ngabaikan re-run < 20 dtk)
	-- dulu bikin box Spam Sell dobel. Sekarang box ditandai di tabel hub,
	-- wrapper berikutnya adopt box yang sama, dan duplikat lama dibersihin
	-- (yang dipertahankan box terakhir, sesuai registrasi toggle hub).
	local function cleanupSpamDuplicates()
		pcall(function()
			local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
			local win = pg and pg:FindFirstChild("PixelHubWindow", true)
			if not win then
				return
			end
			local cards = {}
			for _, d in ipairs(win:GetDescendants()) do
				if d:IsA("GuiObject")
					and d:FindFirstChildOfClass("UIListLayout")
					and d:FindFirstChildOfClass("UIPadding") then
					for _, c in ipairs(d:GetChildren()) do
						if c:IsA("TextLabel") and c.Text == "SPAM SELL" then
							table.insert(cards, d)
							break
						end
					end
				end
			end
			for i = 1, #cards - 1 do
				cards[i]:Destroy()
			end
			if #cards > 1 then
				log("removed", #cards - 1, "duplicate Spam Sell box(es)")
			end
		end)
	end
	local function injectSpamSell()
		local hub = env.PixelHub
		if not hub or injectedFor == hub then
			return
		end
		local tab = nil
		pcall(function()
			tab = hub.UI.Tabs.Auction
		end)
		if not tab then
			return
		end
		if hub.GempongSpam and hub.GempongSpam.toggle then
			S.SpamToggle = hub.GempongSpam.toggle
			S.SpamLabel = hub.GempongSpam.label
			S.SmartLabel = hub.GempongSpam.smartLabel
			if S.SpamToggle.OnChanged then
				pcall(function()
					S.SpamToggle:OnChanged(function(v)
						S.SpamSellOn = v == true
						if S.SpamSellOn then
							S.SpamTries = 0
						end
						refresh()
					end)
				end)
			end
			if S.SpamToggle.SetValue then
				pcall(function()
					S.SpamToggle:SetValue(S.SpamSellOn, true)
				end)
			end
			injectedFor = hub
			cleanupSpamDuplicates()
			log("Spam Smart Sell box already in Auction tab, adopted")
			refresh()
			return
		end
		local ok, err = pcall(function()
			local box = tab:AddRightGroupbox("Spam Smart Sell")
			local toggle = box:AddToggle("GempongSpamSell", {
				Text = "Spam Smart Sell",
				Default = false,
				NoSave = true,
				Callback = function(v)
					S.SpamSellOn = v == true
					if S.SpamSellOn then
						S.SpamTries = 0
						log("SPAM SELL on: racing list calls until posted (hub Auto Sell must stay OFF)")
					else
						log("SPAM SELL off")
					end
					refresh()
				end,
			})
			S.SpamToggle = toggle
			if toggle and toggle.SetValue then
				pcall(function()
					toggle:SetValue(S.SpamSellOn, true)
				end)
			end
			S.SpamLabel = box:AddLabel("listed 0 - tries 0")
			local dd = box:AddDropdown("GempongUndercut", {
				Text = "Undercut vs median",
				Values = { "0%", "3%", "5%", "10%", "15%" },
				Default = tostring(gcfg.undercut) .. "%",
				NoSave = true,
			})
			if dd and dd.OnChanged then
				dd:OnChanged(function(v)
					S.SmartUndercut = tonumber((tostring(v):gsub("%%", ""))) or 5
					gcfg.undercut = S.SmartUndercut
					gcfgSave()
					smartCache = {}
				end)
			end
			S.SmartLabel = box:AddLabel("smart price: median of same item")
			hub.GempongSpam = { toggle = toggle, label = S.SpamLabel, box = box, dd = dd, smartLabel = S.SmartLabel }
		end)
		if ok then
			injectedFor = hub
			cleanupSpamDuplicates()
			log("Spam Smart Sell box added to Auction tab")
			refresh()
		elseif not injectErrLogged then
			injectErrLogged = true
			log("Spam Smart Sell injection failed, retrying:", tostring(err))
		end
	end



	-- Gempong feature boxes (v3.4): same adoption pattern as Spam Sell,
	-- marker on the hub table so re-execute never duplicates a box.
	local function adoptOrCreate(marker, tabName, side, title, build)
		local hub = env.PixelHub
		if not hub then return end
		local tab = nil
		pcall(function()
			tab = tabName == "Gempong" and hub.GempongTab or hub.UI.Tabs[tabName]
		end)
		if not tab then return end
		if hub[marker] then
			if hub[marker].rebind then pcall(hub[marker].rebind) end
			return
		end
		local ok, err = pcall(function()
			local box = side == "left" and tab:AddLeftGroupbox(title)
				or tab:AddRightGroupbox(title)
			hub[marker] = build(box) or {}
		end)
		if ok then
			log(title .. " box added to " .. tabName .. " tab")
		else
			log(title .. " injection failed, retrying:", tostring(err))
		end
	end
	-- Pixelmas: Krampus is a limited boss outside the raid rotation list,
	-- so the hub's Auto Raid dropdown never offers it. Same create/start/
	-- back flow the hub raid module uses, boss key "krampus".
	local function krampusStart()
		if not S.KrampusOn or S.KrampusBusy then return end
		setHubToggle("RaidOn", false)
		S.KrampusBusy = true
		task.spawn(function()
			local hub = env.PixelHub
			if hub and hub.Net then
				local res, msg = hub.Net.call("Raid", "create", S.KrampusDiff, "krampus")
				if not res then
					log("krampus create refused:", tostring(msg))
					if S.KrampusLabel then
						pcall(function() S.KrampusLabel:SetText("refused: " .. tostring(msg)) end)
					end
				elseif hub.Net.call("Raid", "start") then
					log("krampus started, diff", S.KrampusDiff)
					if S.KrampusLabel then
						pcall(function()
							S.KrampusLabel:SetText(string.format("%d runs, %d won", S.KrampusRuns, S.KrampusWins))
						end)
					end
				else
					hub.Net.call("Raid", "leave")
					log("krampus start refused, lobby left")
				end
			end
			S.KrampusBusy = false
		end)
	end
	pcall(function()
		local battle = game:GetService("ReplicatedStorage")
			:WaitForChild("Remotes"):WaitForChild("Battle")
		connect(battle.OnClientEvent, function(ev, payload)
			if not S.KrampusOn then return end
			if ev == "rvoffer" then
				local me = LocalPlayer.UserId
				if type(payload) == "table" and payload.op == "offer" and payload.raid
					and (payload.leader == nil or payload.leader == me) then
					task.spawn(function()
						local hub = env.PixelHub
						if hub and hub.Net then hub.Net.call("Revive", "again") end
					end)
				end
				return
			end
			if ev ~= "raidend" then return end
			S.KrampusRuns = S.KrampusRuns + 1
			if type(payload) == "table" and payload.result == "win" then
				S.KrampusWins = S.KrampusWins + 1
			end
			task.spawn(function()
				local hub = env.PixelHub
				if hub and hub.Net then hub.Net.call("Raid", "back") end
				task.wait(1)
				krampusStart()
			end)
		end)
	end)

	local function injectGempongFeatures()
		local hub = env.PixelHub
		if hub and not hub.GempongBoxesV4 then
			-- earlier executes put these in long columns / an extra tab
			-- whose button falls below the fixed tab list; recreate them
			-- in the short Settings columns
			hub.GempongBoxesV4 = true
			hub.GempongProfit, hub.GempongDaily = nil, nil
			hub.GempongGuild, hub.GempongConfig = nil, nil
		end
		-- Profit Tracker (Settings tab, right column)
		adoptOrCreate("GempongProfit", "Settings", "right", "Profit Tracker", function(box)
			S.ProfitLabel = box:AddLabel("gems +0 this session - listed 0 - fees 0")
			box:AddButton("Reset Session", function()
				local _, p = gProfile()
				S.ProfitStartGems = p and p.gems or nil
				S.ProfitFees = 0
				S.SpamListed = 0
			end)
			return {}
		end)
		adoptOrCreate("GempongFlip", "Auction", "left", "Flip Sniper", function(box)
			pcall(function() box.Body.LayoutOrder = -10 end)
			local toggle = box:AddToggle("GempongFlipOn", {
				Text = "Flip Sniper (buy-now mislists)",
				Default = false,
				NoSave = true,
				Callback = function(v)
					S.FlipOn = v == true
					S.FlipMsg = S.FlipOn and "scanning" or "off"
					if S.FlipOn then task.spawn(flipScan) end
				end,
			})
			local rarValues = { "Any gear" }
			pcall(function()
				local Meta = gMod("Meta")
				local Auction = spamAuction()
				local floor = (Auction and Auction.MinGearRarity) or 5
				if Meta and type(Meta.GearRarities) == "table" then
					for r = floor, #Meta.GearRarities do
						local info = Meta.GearRarities[r]
						if info and info.name then
							rarValues[#rarValues + 1] = info.name .. "+"
						end
					end
				end
			end)
			local rarDd = box:AddDropdown("GempongFlipRarity", {
				Text = "Gear rarity (buy-now)",
				Values = rarValues,
				Default = S.FlipRarity or "Any gear",
				NoSave = true,
			})
			if rarDd and rarDd.OnChanged then
				pcall(function()
					rarDd:OnChanged(function(v)
						S.FlipRarity = v
						gcfg.flipRarity = v
						gcfgSave()
					end)
				end)
			end
			local cap = box:AddInput("GempongFlipCap", {
				Text = "Max buy price (gems)",
				Default = "300000",
				Numeric = true,
				NoSave = true,
			})
			if cap and cap.OnChanged then
				pcall(function()
					cap:OnChanged(function(v)
						S.FlipCap = tonumber(v) or 300000
						gcfg.flipCap = S.FlipCap
						gcfgSave()
					end)
				end)
			end
			S.FlipToggle = toggle
			local label = box:AddLabel("buys buy-now at <=50% of median")
			S.FlipLabel = label
			local relist = box:AddToggle("GempongRelistOn", {
				Text = "Auto Relist (claim mail + sell)",
				Default = false,
				NoSave = true,
				Callback = function(v)
					S.RelistOn = v == true
					if S.RelistOn then task.spawn(relistCycle) end
				end,
			})
			S.RelistToggle = relist
			return {
				toggle = toggle,
				rebind = function()
					S.FlipToggle = toggle
					S.RelistToggle = relist
					if toggle.OnChanged then
						toggle:OnChanged(function(v)
							S.FlipOn = v == true
							if S.FlipOn then task.spawn(flipScan) end
						end)
					end
					if relist.OnChanged then
						relist:OnChanged(function(v)
							S.RelistOn = v == true
							if S.RelistOn then task.spawn(relistCycle) end
						end)
					end
					S.FlipLabel = label
				end,
			}
		end)
		adoptOrCreate("GempongBag", "Settings", "right", "Gear Worth", function(box)
			local label = box:AddLabel("estimating bag value...")
			S.BagLabel = label
			box:AddButton("Rescan Bag Value", function()
				task.spawn(bagWorthScan)
			end)
			return {
				rebind = function() S.BagLabel = label end,
			}
		end)
		adoptOrCreate("GempongPixelmas", "Auto", "right", "Pixelmas", function(box)
			local dd = box:AddDropdown("GempongKrampusDiff", {
				Text = "Krampus Difficulty",
				Values = { "NORMAL", "NIGHTMARE", "ABYSS" },
				Default = "NORMAL",
				NoSave = true,
			})
			if dd and dd.OnChanged then
				pcall(function()
					dd:OnChanged(function(v)
						S.KrampusDiff = ({ NORMAL = 1, NIGHTMARE = 2, ABYSS = 3 })[v] or 1
					end)
				end)
			end
			local toggle = box:AddToggle("GempongKrampusOn", {
				Text = "Auto Krampus Raid",
				Default = false,
				NoSave = true,
				Callback = function(v)
					S.KrampusOn = v == true
					if S.KrampusOn then krampusStart() end
				end,
			})
			local label = box:AddLabel("off")
			S.KrampusLabel = label
			return {
				toggle = toggle,
				rebind = function()
					S.KrampusLabel = label
					if toggle.OnChanged then
						toggle:OnChanged(function(v)
							S.KrampusOn = v == true
							if S.KrampusOn then krampusStart() end
						end)
					end
					if not S.KrampusForcedOff then
						S.KrampusForcedOff = true
						S.KrampusOn = false
						if toggle.SetValue then toggle:SetValue(false, true) end
					end
				end,
			}
		end)
		-- Counter Team (Team tab)
		local bosses = bossList()
		if bosses then
			adoptOrCreate("GempongCounter", "Team", "right", "Counter Team", function(box)
				local names = { "Any boss (first with wins)" }
				local keyOf = {}
				for _, b in ipairs(bosses) do
					names[#names + 1] = b.name
					keyOf[b.name] = b.key
				end
				local dd = box:AddDropdown("GempongCounterBoss", {
					Text = "Boss",
					Values = names,
					Default = keyOf[gcfg.counterBoss] and gcfg.counterBoss or names[1],
					NoSave = true,
				})
				if dd and dd.OnChanged then
					dd:OnChanged(function(v)
						gcfg.counterBoss = tostring(v)
						gcfgSave()
					end)
				end
				box:AddButton("Build + Equip Counter Team", function()
					task.spawn(function()
						local _, p = gProfile()
						local ER = gMod("ElemRush")
						local key, name = keyOf[dd.Value], dd.Value
						if not key and p and ER then
							for _, b in ipairs(bosses) do
								if (spamShared(ER.WinsLeft, p, b.key, p.day) or 0) > 0 then
									key, name = b.key, b.name
									break
								end
							end
							if not key then key, name = bosses[1].key, bosses[1].name end
						end
						if key then equipCounter(key, name) end
					end)
				end)
				local auto = box:AddToggle("GempongCounterAuto", {
					Text = "Auto Counter (Elemental Rush)",
					Default = false,
					NoSave = true,
					Callback = function(v) S.CounterAutoOn = v == true end,
				})
				S.CounterAutoToggle = auto
				S.CounterLabel = box:AddLabel(S.CounterMsg)
				return { rebind = function()
					S.CounterAutoToggle = auto
					if auto.OnChanged then
						auto:OnChanged(function(v) S.CounterAutoOn = v == true end)
					end
					if not S.CounterForcedOff then
					S.CounterForcedOff = true
					S.CounterAutoOn = false
					if auto.SetValue then auto:SetValue(false, true) end
				end
				end }
			end)
		end
		-- Daily One-Tap (Gempong tab)
		adoptOrCreate("GempongDaily", "Auto", "left", "Daily One-Tap", function(box)
			pcall(function() box.Body.LayoutOrder = -10 end)
			local toggle = box:AddToggle("GempongDailyOn", {
				Text = "Daily One-Tap",
				Default = false,
				NoSave = true,
				Callback = function(v)
					S.DailyOn = v == true
					dailySet(S.DailyOn)
				end,
			})
			S.DailyToggle = toggle
			S.DailyLabel = box:AddLabel("claim + mail + elem + rush + raid")
			return { rebind = function()
				if toggle.OnChanged then
					toggle:OnChanged(function(v)
						S.DailyOn = v == true
						dailySet(S.DailyOn)
					end)
				end
				if toggle.SetValue then toggle:SetValue(S.DailyOn, true) end
			end }
		end)


		-- Auto Guild (Gempong tab)
		adoptOrCreate("GempongGuild", "Auto", "left", "Auto Guild", function(box)
			pcall(function() box.Body.LayoutOrder = -9 end)
			local toggle = box:AddToggle("GempongGuildAuto", {
				Text = "Auto Guild Check-in + Claim",
				Default = false,
				NoSave = true,
				Callback = function(v)
					S.GuildAutoOn = v == true
					if S.GuildAutoOn then task.spawn(guildCycle) end
				end,
			})
			S.GuildAutoToggle = toggle
			S.GuildToggle = toggle
			S.GuildLabel = box:AddLabel("opens guild, clicks check-in/claim")
			box:AddButton("Run Guild Now", function()
				task.spawn(guildCycle)
			end)
			return { rebind = function()
				S.GuildAutoToggle = toggle
				if toggle.OnChanged then
					toggle:OnChanged(function(v)
						S.GuildAutoOn = v == true
						if S.GuildAutoOn then task.spawn(guildCycle) end
					end)
				end
				if toggle.SetValue then toggle:SetValue(S.GuildAutoOn, true) end
			end }
		end)
		-- Gempong Config (Gempong tab): export / import
		adoptOrCreate("GempongConfig", "Settings", "right", "Gempong Config", function(box)
			local line = box:AddLabel("config autoloads; saved toggles stick")
			box:AddButton("Export Config (copy)", function()
				local ok = pcall(function()
					if type(setclipboard) == "function" then
						setclipboard(HttpService:JSONEncode(gcfg))
					else
						error("no clipboard")
					end
				end)
				line:SetText(ok and "config copied, paste it anywhere"
					or "clipboard not available in this executor")
			end)
			local input = box:AddInput("GempongImport", {
				Text = "Paste config JSON",
				Default = "",
				NoSave = true,
			})
			box:AddButton("Import Config", function()
				local ok, data = pcall(function()
					return HttpService:JSONDecode(input.Value or "")
				end)
				if ok and type(data) == "table" then
					if tonumber(data.undercut) then
						gcfg.undercut = tonumber(data.undercut)
						S.SmartUndercut = gcfg.undercut
						smartCache = {}
					end
					if type(data.counterBoss) == "string" then
						gcfg.counterBoss = data.counterBoss
					end
					if type(data.toggles) == "table" then gcfg.toggles = data.toggles end
					if tonumber(data.flipCap) then
						gcfg.flipCap = tonumber(data.flipCap)
						S.FlipCap = gcfg.flipCap
					end
					if type(data.flipRarity) == "string" then
						gcfg.flipRarity = data.flipRarity
						S.FlipRarity = data.flipRarity
					end
					gcfgSave()
					S.ConfigRestored = false
					line:SetText("imported + saved, toggles applied")
				else
					line:SetText("import failed: not valid config JSON")
				end
			end)
			return {}
		end)
		-- saved config sticks: restore toggles once after boxes exist,
		-- then keep the file in sync with every change
		pcall(function()
			if not S.ConfigRestored then
				S.ConfigRestored = true
				local t = gcfg.toggles or {}
				local function restore(toggle, on)
					if on and toggle and toggle.SetValue then
						pcall(function() toggle:SetValue(true) end)
					end
				end
				restore(S.FlipToggle, t.flip)
				restore(S.RelistToggle, t.relist)
				restore(S.DailyToggle, t.daily)
				restore(S.GuildToggle, t.guild)
				restore(S.SpamToggle, t.spam)
				if t.flip or t.daily or t.guild or t.spam or t.relist then
					log("config restored: saved toggles back on")
				end
			else
				local t = {
					flip = S.FlipOn, relist = S.RelistOn, daily = S.DailyOn,
					guild = S.GuildAutoOn, spam = S.SpamSellOn,
				}
				local changed = false
				for k, v in pairs(t) do
					if (gcfg.toggles or {})[k] ~= v then changed = true end
				end
				if changed then
					gcfg.toggles = t
					gcfgSave()
				end
			end
		end)
		-- live labels
		pcall(function()
			if S.SmartLabel and S.SmartMsg ~= "" then S.SmartLabel:SetText(S.SmartMsg) end
			if S.CounterLabel then S.CounterLabel:SetText(S.CounterMsg) end
			if S.DailyLabel and S.DailyOn then S.DailyLabel:SetText(S.DailyMsg) end
			if S.GuildLabel and S.GuildAutoOn then S.GuildLabel:SetText(S.GuildMsg) end
			if S.FlipLabel then S.FlipLabel:SetText(S.FlipMsg) end
			if S.BagLabel and S.BagMsg ~= "" then S.BagLabel:SetText(S.BagMsg) end
		end)
	end

	-- Watcher: sembunyiin tombol petir bawaan hub (Tab_pixelhub) tiap
	-- 0,25 dtk, dicari rekursif di HUD biar ketemu walau menu digambar
	-- ulang game. Hub cuma bikin ulang tombolnya kalau dihapus, jadi
	-- disembunyiin saja cukup dan tidak kedip-kedip. Inject Spam Sell
	-- box + refresh dot/label tiap 1 dtk.
	task.spawn(function()
		local tick = 0
		local hideLogged = false
		while S.Running and gui.Parent do
			local hid = false
			pcall(function()
				local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
				local hud = pg and pg:FindFirstChild("RollBrawl")
					and pg.RollBrawl:FindFirstChild("HUD")
				if hud then
					for _, d in ipairs(hud:GetDescendants()) do
						if d.Name == "Tab_pixelhub" and d:IsA("GuiObject") and d.Visible then
							d.Visible = false
							d.Active = false
							hid = true
						end
					end
				end
			end)
			if hid and not hideLogged then
				hideLogged = true
				log("lightning launcher button hidden")
			end
			tick += 1
			if tick % 4 == 0 then
				local okS, errS = pcall(injectSpamSell)
				if not okS then log("spam inject error:", tostring(errS)) end
				local okF, errF = pcall(injectGempongFeatures)
				if not okF then log("features inject error:", tostring(errF)) end
				pcall(refresh)
			end
			task.wait(0.25)
		end
	end)


	if camera then
		connect(camera:GetPropertyChangedSignal("ViewportSize"), function()
			clampToScreen(ghBtn)
		end)
	end
	refresh()

	S.Gui = gui
end

pcall(buildUi)

function S.Destroy()
	S.Running = false
	for _, conn in ipairs(S.Connections) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	if S.Gui then
		pcall(function()
			S.Gui:Destroy()
		end)
	end
end

queuePayload()
pokeVirtualUser()
task.spawn(spamSellLoop)
task.spawn(counterWatcher)
task.spawn(dailyWatcher)
task.spawn(profitWatcher)
task.spawn(guildWatcher)
loadBase("first execute", true)
log("Gempong Hub ready. BASE =", CONFIG.BASE, "| anti-AFK interval =", CONFIG.AntiAfkInterval, "seconds")
