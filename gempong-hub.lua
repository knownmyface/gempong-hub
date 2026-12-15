-- Gempong Hub v3.3 -- Anime Pixel Legends (PlaceId 127888232241302)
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
		"if e.APLAntiDCQueuedBoot then return end e.APLAntiDCQueuedBoot=true ",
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
local function loadBase(reason, forceOff)
	local url = BASE_URLS[CONFIG.BASE] or BASE_URLS.pixel
	setStatus("loading base " .. CONFIG.BASE .. " (" .. tostring(reason) .. ")")
	if CONFIG.BASE == "kero" then
		presetKeroConfig()
	elseif forceOff then
		forceOffPixelConfig()
	end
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
			log("Spam Sell box already in Auction tab, adopted")
			refresh()
			return
		end
		local ok, err = pcall(function()
			local box = tab:AddRightGroupbox("Spam Sell")
			local toggle = box:AddToggle("GempongSpamSell", {
				Text = "Spam Sell",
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
			hub.GempongSpam = { toggle = toggle, label = S.SpamLabel }
		end)
		if ok then
			injectedFor = hub
			cleanupSpamDuplicates()
			log("Spam Sell box added to Auction tab")
			refresh()
		elseif not injectErrLogged then
			injectErrLogged = true
			log("Spam Sell injection failed, retrying:", tostring(err))
		end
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
				injectSpamSell()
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
loadBase("first execute", true)
log("Gempong Hub ready. BASE =", CONFIG.BASE, "| anti-AFK interval =", CONFIG.AntiAfkInterval, "seconds")
