-- Nexus Utility Public Edition
-- Minimal version - no local Stockfish, uses public free APIs only

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local Chess = ReplicatedStorage:WaitForChild("Chess", 10)
local Client = ReplicatedStorage:WaitForChild("ChessClient", 10)
if not Chess or not Client then return end
local Engine = require(Chess:WaitForChild("Engine"))
local Config = require(Chess:WaitForChild("Config"))
local Bot = require(Chess:WaitForChild("Bot"))
local App = require(Client:WaitForChild("App"))

local GENV = type(getgenv) == "function" and getgenv() or _G

local BRAND = "Nexus Utility"
local GOLD = Color3.fromRGB(244, 199, 123)
local TEAL = Color3.fromRGB(10, 200, 185)
local RED = Color3.fromRGB(229, 72, 77)
local DARK = Color3.fromRGB(16, 20, 27)

-- Public Stockfish APIs (no local bridge needed)
local STOCKFISH_PUBLIC_URL = "https://stockfish.online/api/s/v2.php?fen=%s&depth=%d"
local STOCKFISH_CLOUD_URL = "https://lichess.org/api/cloud-eval?fen=%s&multiPv=1"

-- Minimal config
local CFG = {
	DEPTH = 16,
	SECONDS = 0.8,
	CHILD_DEPTH = 7,
	CHILD_SECONDS = 0.03,
	RANK_BUDGET = 0.3,
	VK_SHIFT = 160,
	PROMO = { q = 5, r = 4, b = 3, n = 2 },
	ARROW_1 = Color3.fromRGB(106, 190, 90),
	ARROW_2 = Color3.fromRGB(96, 156, 240),
	ARROW_3 = Color3.fromRGB(240, 200, 70),
	DELAY_MIN = 0,
	DELAY_MAX = 20,
	DELAY_STEP = 0.5,
	MIN_THINK = 0.35,
	MAX_AUTO_FAILS = 6,
	DETECT_OPENING_PLY = 8,
	DETECT_MIN_MOVES = 6,
	CRIT_WINPROB = 0.06,
	WINPROB_SCALE = 400,
	INACC_CP = 40,
	OPP_BLEND = 0.5,
	OPP_SAMPLES = 5,
	OPP_MAX = 120,
	SELF_WINDOW = 12,
	SELF_MIN_MOVES = 6,
	SELF_MATCH_CAP = 0.65,
	SELF_MAX_LOSS_WP = 0.02,
	CONFIG_PATH = "NexusUtility/config_public.json",
	CONFIG_VERSION = 1,
}

-- Minimal presets
local PRESETS = {
	legit = { mode = "elo", elo = 1500, noise = 0.32, blunder = 0.06, delayMin = 5, delayMax = 10, seconds = 0.8, depth = 16 },
	rage = { mode = "best", elo = 1800, noise = 0, blunder = 0, delayMin = 0.5, delayMax = 1.5, seconds = 0.8, depth = 16 },
	max = { mode = "best", elo = 1800, noise = 0, blunder = 0, delayMin = 0.5, delayMax = 1.5, seconds = 3, depth = 24 },
}

-- Minimal time controls
local TIME_CONTROLS = {
	standard = { label = "Standard", maxSeconds = math.huge, maxDepth = math.huge, offSeconds = CFG.SECONDS, offDepth = CFG.DEPTH, rankMine = true, rankOpp = true, delayScale = 1, tick = 0.12 },
	blitz = { label = "Blitz", maxSeconds = 1, maxDepth = 20, offSeconds = 0.3, offDepth = 10, rankMine = false, rankOpp = true, delayScale = 0.3, tick = 0.1 },
	bullet = { label = "Bullet", maxSeconds = 0.35, maxDepth = 14, rankMine = false, rankOpp = false, delayScale = 0.1, tick = 0.06 },
}

local styleValues = { custom = true }
for name in pairs(PRESETS) do styleValues[name] = true end

-- Minimal schema
local SCHEMA = {
	SHOW_ARROW = { kind = "bool", default = true },
	HUMANIZE = { kind = "bool", default = true },
	DETECT = { kind = "bool", default = true },
	AUTOSAVE = { kind = "bool", default = true },
	SMART_TIMING = { kind = "bool", default = true },
	MATCH_OPP = { kind = "bool", default = true },
	SELF_CHECK = { kind = "bool", default = true },
	AUTO = { kind = "bool", default = false, action = true },
	MODE = { kind = "enum", default = "elo", values = { best = true, elo = true } },
	STYLE = { kind = "enum", default = "custom", values = styleValues },
	TIME_CONTROL = { kind = "enum", default = "standard", values = { standard = true, blitz = true, bullet = true } },
	BOT_COLOR = { kind = "enum", default = "white", values = { white = true, black = true } },
	ELO = { kind = "number", default = 1500, min = 400, max = 3200, step = 100 },
	NOISE = { kind = "number", default = 0.32, min = 0, max = 1 },
	BLUNDER = { kind = "number", default = 0.06, min = 0, max = 1 },
	DELAY_MIN = { kind = "number", default = 5, min = 0, max = 20, step = 0.5 },
	DELAY_MAX = { kind = "number", default = 10, min = 0, max = 20, step = 0.5 },
	ENGINE_SECONDS = { kind = "number", default = CFG.SECONDS, min = 0.5, max = 8 },
	ENGINE_DEPTH = { kind = "number", default = CFG.DEPTH, min = 12, max = 30 },
	BOT_NAME = { kind = "text", default = "jasper", maxLength = 64 },
}

local DEFAULTS = {}
for key, spec in pairs(SCHEMA) do DEFAULTS[key] = spec.default end

-- Helpers
local function isFiniteNumber(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function roundTo(v, step) return math.floor(v / step + 0.5) * step end
local function numLabel(v) return string.format("%g", v) end
local function sameMove(a, b) return type(a) == "string" and type(b) == "string" and string.lower(a) == string.lower(b) end
local function winProb(cp) return 1 / (1 + math.exp(-cp / CFG.WINPROB_SCALE)) end
local function normLabel(t)
	local s = string.lower(tostring(t or ""))
	s = string.gsub(s, "<[^>]+>", "")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	return s
end
local function normalizeDelay(lo, hi)
	lo = math.clamp(lo, CFG.DELAY_MIN, CFG.DELAY_MAX); hi = math.clamp(hi, CFG.DELAY_MIN, CFG.DELAY_MAX)
	if hi < lo then lo, hi = hi, lo end
	lo = roundTo(lo, CFG.DELAY_STEP); hi = roundTo(hi, CFG.DELAY_STEP)
	if hi - lo < CFG.DELAY_STEP then hi = lo + CFG.DELAY_STEP; if hi > CFG.DELAY_MAX then hi = CFG.DELAY_MAX; lo = hi - CFG.DELAY_STEP end end
	return lo, hi
end
local function first(v) if type(v) == "table" then return v[1] end return v end

-- Coerce
local function coerce(spec, v)
	local kind = spec.kind
	if kind == "bool" then if type(v) == "boolean" then return v end
	elseif kind == "enum" then if type(v) == "string" and spec.values[v] then return v end
	elseif kind == "number" then if isFiniteNumber(v) then if spec.step then v = roundTo(v, spec.step) end; return math.clamp(v, spec.min, spec.max) end
	elseif kind == "text" then if type(v) == "string" and v ~= "" and #v <= spec.maxLength then return v end end
	return nil
end
local function sanitizeConfig(raw)
	local out = {}
	for key in pairs(SCHEMA) do out[key] = DEFAULTS[key] end
	if type(raw) ~= "table" then return out end
	for key, spec in pairs(SCHEMA) do if not spec.action then local v = coerce(spec, raw[key]); if v ~= nil then out[key] = v end end end
	out.DELAY_MIN, out.DELAY_MAX = normalizeDelay(out.DELAY_MIN, out.DELAY_MAX)
	return out
end

-- Filesystem
local function fsFn(name)
	local f = GENV[name]; if type(f) == "function" then return f end
	if type(_G[name]) == "function" then return _G[name] end; return nil
end

-- Runtime
local RUNTIME = {}
for key, default in pairs(DEFAULTS) do RUNTIME[key] = default end
local cfgDirtyAt = nil
local function touchConfig() if RUNTIME.AUTOSAVE then cfgDirtyAt = os.clock() end end

-- State
local S = {
	ply = -1, sessionId = nil, best = nil, san = nil, score = 0, depth = 0, book = false,
	second = nil, third = nil, secondSan = nil, thirdSan = nil,
	legalCount = 0, humanMove = nil, turnStart = 0, delayBase = 0, gapWp = nil,
	turnPly = nil, turnSid = nil, lastPlyAt = 0, oppDelays = {}, oppMedian = nil, rankPending = false,
	busy = false, thinkAt = 0, retryAt = 0, status = "loading", drawn = {},
	activity = nil, paused = false, playGen = 0, analysisGen = 0,
	epoch = { auto = 0, puzzle = 0, game = 0, analysis = 0 },
	learnable = false, puzzleStage = "idle",
}
local D = { counted = 0, m1 = 0, cplSum = 0, cplCount = 0, critCounted = 0, critMatch1 = 0, pending = nil, log = {} }
local Own = { hits = {} }

local tornDown = false
local teardowns = {}
local handle = {}
GENV["NexusUtility_Public_" .. tostring(LocalPlayer.UserId)] = handle

handle.teardown = function()
	if tornDown then return end; tornDown = true
	S.activity = nil; S.paused = false; S.playGen += 1
	for i = #teardowns, 1, -1 do pcall(teardowns[i]) end; table.clear(teardowns)
end
local function cleanup(fn) table.insert(teardowns, fn) end

-- Arrows
local ARROW_KEYS = { "rc1", "rc2", "rc3" }
local function clearArrows()
	local board = App.board; if not board then return end
	for _, key in ipairs(ARROW_KEYS) do pcall(function() board:setArrow(key, nil); board:setTint(key, nil) end) end
	S.drawn = {}
end
local function drawArrow(key, uci, color, tint)
	if S.drawn[key] == uci then return end
	local board = App.board; if not board then return end
	local from = Engine.algToIndex64(uci:sub(1, 2)); local to = Engine.algToIndex64(uci:sub(3, 4))
	if not from or not to then return end
	pcall(function() board:setArrow(key, from, to, color, 0.12); if tint then board:setTint(key, to, color, 0.26) end end)
	S.drawn[key] = uci
end

-- Engine helpers
local function buildEngine(startFen, moves)
	local engine = Engine.new(startFen)
	for _, uci in ipairs(moves) do local mv = engine:moveFromUci(uci); if not mv then return nil end; engine:play(mv) end
	return engine
end
local function sanOf(engine, uci)
	if not engine or not uci then return nil end
	local want = string.lower(uci)
	for _, mv in engine:legalMoves() do local u = engine:moveToUci(mv); if u and string.lower(u) == want then return engine:moveToSan(mv) end end
	return nil
end

-- Public Stockfish (no local bridge)
local sfCache = {}
local function stockfishBest(fen, minDepth)
	if type(fen) ~= "string" then return nil end; minDepth = minDepth or 12
	local key = fen .. "|" .. tostring(minDepth); if sfCache[key] then return sfCache[key] end
	local encoded = HttpService:UrlEncode(fen)
	-- Try public stockfish.online first
	local ok, body = pcall(game.HttpGet, game, string.format(STOCKFISH_PUBLIC_URL, encoded, minDepth))
	if ok and type(body) == "string" then
		local okJ, data = pcall(function() return HttpService:JSONDecode(body) end)
		if okJ and type(data) == "table" and data.success == true then
			local best = type(data.bestmove) == "string" and string.match(data.bestmove, "bestmove%s+(%a%d%a%d%a?)") or nil
			if best then
				local score = (tonumber(data.evaluation) or 0) * 100
				local result = { best = best, score = score, depth = minDepth, source = "stockfish-public" }
				sfCache[key] = result; return result
			end
		end
	end
	-- Fallback to lichess cloud
	local ok2, body2 = pcall(game.HttpGet, game, string.format(STOCKFISH_CLOUD_URL, encoded))
	if ok2 and type(body2) == "string" then
		local okJ, data = pcall(function() return HttpService:JSONDecode(body2) end)
		if okJ and type(data) == "table" and type(data.pvs) == "table" and type(data.pvs[1]) == "table" then
			local pv = data.pvs[1]; local best = type(pv.moves) == "string" and string.match(pv.moves, "^(%a%d%a%d%a?)") or nil
			if best and (tonumber(data.depth) or 0) >= minDepth then
				local result = { best = best, score = tonumber(pv.cp) or 0, depth = tonumber(data.depth) or 0, source = "lichess-cloud" }
				sfCache[key] = result; return result
			end
		end
	end
	return nil
end

local function analyseBest(startFen, moves, seconds, depth)
	local eng = buildEngine(startFen, moves); local fen = eng and eng:getFen()
	if fen then local cloud = stockfishBest(fen, depth); if cloud then return cloud end end
	local ok, res = pcall(Bot.analyse, startFen, moves, seconds, depth); if ok and type(res) == "table" then return res end; return nil
end

-- Ranking
local function rankMoves(startFen, moves, wantSid, wantPly, bestUci, wantSession)
	local engine = buildEngine(startFen, moves); if not engine then return nil end
	local curFen = engine:getFen(); local moverSign = engine.side; local cand = {}
	for _, mv in engine:legalMoves() do
		local uci = engine:moveToUci(mv); local san = engine:moveToSan(mv); local pri = 1
		if bestUci and sameMove(uci, bestUci) then pri = 3 elseif string.find(san, "[x+#=]") then pri = 2 end
		cand[#cand + 1] = { uci = uci, san = san, pri = pri }
	end
	table.sort(cand, function(a, b) if a.pri ~= b.pri then return a.pri > b.pri end; return a.uci < b.uci end)
	local deadline = os.clock() + CFG.RANK_BUDGET; local scored = {}
	for i, c in ipairs(cand) do
		if i > 3 and os.clock() >= deadline then break end; task.wait()
		if not alive() then return nil end; local live = App.session; if not live or live.id ~= wantSid then return nil end
		if wantSession and live ~= wantSession then return nil end; if #live.ucis ~= wantPly then return nil end
		local child = Engine.new(curFen); local childMove = child:moveFromUci(c.uci)
		if childMove and pcall(function() child:play(childMove) end) then
			local okA, cres = pcall(Bot.analyse, child:getFen(), {}, CFG.CHILD_SECONDS, CFG.CHILD_DEPTH)
			if okA and type(cres) == "table" then table.insert(scored, { uci = c.uci, san = c.san, score = (tonumber(cres.score) or 0) * moverSign }) end
		end
	end
	table.sort(scored, function(a, b) return a.score > b.score end); return scored
end
local function pickAlternatives(ranked, best)
	local picks = {}; for _, r in ipairs(ranked) do if not sameMove(r.uci, best) then table.insert(picks, r); if #picks == 2 then break end end end; return picks[1], picks[2]
end
local function computeHumanMove(startFen, moves, best)
	if RUNTIME.MODE == "elo" then
		local ok, uci = pcall(Bot.think, startFen, table.clone(moves), { rating = RUNTIME.ELO, noise = RUNTIME.NOISE, blunder = RUNTIME.BLUNDER, time = math.min(0.6, effTc().maxSeconds), depth = math.min(14, effTc().maxDepth) })
		if ok and type(uci) == "string" then return uci end
	end; return best
end

-- Timing
local function effTc() return TIME_CONTROLS[RUNTIME.TIME_CONTROL] or TIME_CONTROLS.standard end
local function timingFactor()
	if not RUNTIME.SMART_TIMING or not S.best then return 1 end; if S.legalCount <= 1 then return 0.15 end; local f = 1
	if S.ply <= CFG.DETECT_OPENING_PLY then f = 0.5 end; if S.legalCount > 30 then f *= 1.2 end
	if S.gapWp then if S.gapWp >= 0.20 then f *= 0.5 elseif S.gapWp <= 0.01 then f *= 1.3 end end; return f
end
local function retime()
	local floorDelay = math.min(CFG.MIN_THINK, RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX) * effTc().delayScale
	S.thinkAt = S.turnStart + math.max(floorDelay, S.delayBase * timingFactor())
end
local function startTurnClock() S.turnStart = os.clock(); S.delayBase = sampleDelay(); S.thinkAt = S.turnStart + S.delayBase end
local function sampleDelay()
	local lo = math.min(RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX); local hi = math.max(RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX)
	local base = (hi - lo < 0.2) and lo or (lo + (math.random() + math.random()) * 0.5 * (hi - lo))
	if RUNTIME.MATCH_OPP and S.oppMedian then local target = math.clamp(S.oppMedian * (0.6 + 0.8 * math.random()), lo, CFG.DELAY_MAX); base = base * (1 - CFG.OPP_BLEND) + target * CFG.OPP_BLEND end
	return base * effTc().delayScale
end
local function noteOpponentDelay(d)
	if not isFiniteNumber(d) or d < 0.05 or d > CFG.OPP_MAX then return end; table.insert(S.oppDelays, d); while #S.oppDelays > CFG.OPP_SAMPLES do table.remove(S.oppDelays, 1) end
	local sorted = table.clone(S.oppDelays); table.sort(sorted); S.oppMedian = sorted[math.ceil(#sorted / 2)]
end

-- Move playing
local function normalizeUci(u)
	if type(u) ~= "string" then return nil end; u = string.lower((string.gsub(u, "%s", ""))); if not (string.match(u, "^%a%d%a%d$") or string.match(u, "^%a%d%a%d%a$")) then return nil end; return u
end
local function tapInput()
	if not RUNTIME.HUMANIZE then return end; if type(keyclick) ~= "function" then return end; if type(isrbxactive) == "function" and not isrbxactive() then return end; pcall(keyclick, CFG.VK_SHIFT)
end
local moveInflight = {}
local function playUci(uci, stillValid)
	uci = normalizeUci(uci); if not uci then return false, "bad uci format" end; if stillValid and not stillValid() then return false, "cancelled" end
	local session = App.session; if not session or session.over then return false, "no game" end; if not session:isMyTurn() then return false, "not your turn" end
	local vp = session.viewPly; if vp ~= nil and vp ~= #session.ucis then return false, "view moved" end
	local before = #session.ucis; local key = tostring(S.playGen) .. "|" .. tostring(session) .. "|" .. tostring(before); if moveInflight[key] then return false, "move in flight" end; moveInflight[key] = true
	local function release() moveInflight[key] = nil end
	local function moved() local live = App.session; if live ~= session or #live.ucis <= before then return false end; local pz = live.pz; if type(pz) == "table" and pz.live then return pz.busy == false end; return true end
	local function waitMoved(seconds) local t0 = os.clock(); while not moved() and os.clock() - t0 < seconds do task.wait(0.02) end end
	local moveWait = (type(session.pz) == "table" and session.pz.live) and math.max(0.6, 1.2) or 0.6; tapInput()
	if not alive() or (stillValid and not stillValid()) then release(); return false, "stale" end
	local from = Engine.algToIndex64(uci:sub(1, 2)); local to = Engine.algToIndex64(uci:sub(3, 4)); if not from or not to then release(); return false, "bad uci" end
	local promo = CFG.PROMO[uci:sub(5, 5)] or 0; local ok1 = pcall(App.onBoardMove, from, to, promo, nil); waitMoved(moveWait)
	if moved() then release(); return true, uci end; if ok1 then release(); return false, "move not reflected yet" end
	release(); return false, "move rejected"
end

-- Alive
local function alive() return not tornDown end

-- Notify (simple)
local function notify(title, content) S.status = tostring(title) .. ": " .. tostring(content) end

-- Autoplay
local playing = false
local autoFailures, failStreak = 0, 0
local function setAuto(on)
	RUNTIME.AUTO = on and true or false; S.epoch.auto += 1; if RUNTIME.AUTO then startTurnClock(); retime() else S.thinkAt = 0 end
	S.status = RUNTIME.AUTO and "autopilot on" or "autopilot off"
end
local function autopilotTick(session, ply)
	if S.paused or S.confirmMove then return end; if playing or not RUNTIME.AUTO or session.over or not session:isMyTurn() then return end
	if session.kind ~= "online" and session.kind ~= "bot" then return end
	local vp = session.viewPly; if vp ~= nil and vp ~= ply then return end; if S.busy then return end; if S.rankPending then return end
	local uci = S.humanMove; if type(uci) ~= "string" then return end; local wait = S.thinkAt - os.clock(); if wait > 0 then S.status = string.format("auto: playing in %.1fs", wait); return end
	S.playGen += 1; local token, gen = S.playGen, S.epoch.auto; playing = true
	task.spawn(function()
		local function stillValid() return token == S.playGen and gen == S.epoch.auto and alive() and RUNTIME.AUTO and App.session == session and not session.over and session:isMyTurn() end
		if not stillValid() then return end; local ok, info = playUci(uci, stillValid)
		if ok then autoFailures = 0; failStreak = 0; S.status = "auto played " .. tostring(info); return end
		if info == "cancelled" then return end; autoFailures += 1; failStreak += 1; S.thinkAt = os.clock() + 1.5; if autoFailures >= 3 then autoFailures = 0; S.ply = -1 end
		if failStreak >= CFG.MAX_AUTO_FAILS then failStreak = 0; S.thinkAt = os.clock() + 3 end
	end); if token == S.playGen then playing = false end
end

-- Detector
local analysisCache = {}
local pendingDetects = {}
local function resetDetector() D.counted = 0; D.m1 = 0; D.cplSum = 0; D.cplCount = 0; D.critCounted = 0; D.critMatch1 = 0; D.pending = nil; D.log = {}; Own.hits = {}; analysisCache = {}; pendingDetects = {} end
local function isBookPos(moves, ply) local ok, res = pcall(Bot.isBook, moves, ply); return ok and res == true end
local resolveCpl
local function finalizeDetect(pd, rec)
	if not RUNTIME.DETECT or not S.learnable then return end; local hit1 = sameMove(pd.played, rec.best); local hit3 = hit1 or sameMove(pd.played, rec.second) or sameMove(pd.played, rec.third)
	local kind = "normal"; if pd.newPly <= CFG.DETECT_OPENING_PLY then kind = "opening" elseif (rec.legalCount or 2) <= 1 then kind = "forced" elseif isBookPos(pd.ucis, pd.newPly - 1) then kind = "book" end
	local critical = (rec.gapWp or 0) >= CFG.CRIT_WINPROB; local entry = { ply = pd.newPly, san = pd.san, bestSan = rec.bestSan or rec.best, hit1 = hit1, hit3 = hit3, critical = critical, cpl = nil, kind = kind }
	table.insert(D.log, entry); while #D.log > 50 do table.remove(D.log, 1) end; if kind ~= "normal" then return end; D.counted += 1; if hit1 then D.m1 += 1 end
	if critical then D.critCounted += 1; if hit1 then D.critMatch1 += 1 end end; if math.abs(rec.score) < 29900 then D.pending = { ply = pd.newPly, prevScore = rec.score, oppSign = pd.oppSign, entry = entry }; local after = analysisCache[pd.newPly]; if after and after.score then resolveCpl(after.score, pd.newPly) end end
end
local function tryResolveDetect()
	for ply, pd in pairs(pendingDetects) do local rec = analysisCache[ply - 1]; if rec and rec.sid == pd.sid and rec.best and (rec.gapWp ~= nil or (rec.legalCount or 2) < 2) then pendingDetects[ply] = nil; finalizeDetect(pd, rec) elseif ply < S.ply - 8 then pendingDetects[ply] = nil end end
end
resolveCpl = function(newScore, newPly) local p = D.pending; if not p or p.ply ~= newPly then return end; D.pending = nil; if math.abs(newScore) >= 29900 then return end; local cpl = math.clamp((p.prevScore - newScore) * p.oppSign, 0, 2000); D.cplSum += cpl; D.cplCount += 1; if p.entry then p.entry.cpl = cpl end end
local function recordOwnMove(session, ply)
	if not S.learnable then return end; if ply <= CFG.DETECT_OPENING_PLY then return end; local rec = analysisCache[ply - 1]; if not rec or rec.sid ~= session.id or not rec.best or (rec.legalCount or 2) <= 1 then return end; if isBookPos(session.ucis, ply - 1) then return end
	table.insert(Own.hits, sameMove(session.ucis[ply], rec.best)); while #Own.hits > CFG.SELF_WINDOW do table.remove(Own.hits, 1) end
end
local function selfMatchRate() if #Own.hits < CFG.SELF_MIN_MOVES then return 0 end; local n = 0; for _, hit in ipairs(Own.hits) do if hit then n += 1 end end; return n / #Own.hits end
local function suspicion()
	local st = { percent = 0, verdict = "collecting data", match1 = 0, acpl = 0, critMatch = 0, conf = 0, counted = D.counted, critCounted = D.critCounted }; if D.counted < 1 then return st end
	st.match1 = D.m1 / D.counted; st.acpl = (D.cplCount > 0) and (D.cplSum / D.cplCount) or 50; st.critMatch = (D.critCounted > 0) and (D.critMatch1 / D.critCounted) or st.match1
	local matchScore = math.clamp((st.match1 - 0.45) / 0.45, 0, 1); local critScore = math.clamp((st.critMatch - 0.50) / 0.45, 0, 1); local acplScore = math.clamp((45 - st.acpl) / 45, 0, 1)
	local raw = (0.35 * matchScore + 0.35 * critScore + 0.30 * acplScore); st.conf = math.clamp((D.counted - CFG.DETECT_MIN_MOVES) / 14, 0, 1); st.percent = math.floor(raw * st.conf * 100 + 0.5)
	if D.counted < CFG.DETECT_MIN_MOVES then st.verdict = "collecting data" elseif st.percent < 25 then st.verdict = "looks clean" elseif st.percent < 50 then st.verdict = "inconclusive" elseif st.percent < 75 then st.verdict = "suspicious" else st.verdict = "likely cheating" end; return st
end

-- UI (same Sirius style, minimal tabs)
local ctl = {}; local shown = {}; local nexusWindow = nil; local nexusScreen = nil; local lastUiAt = 0
local function syncControl(name, value) local c = ctl[name]; if not c or type(c.Set) ~= "function" then return end; pcall(c.Set, c, value, true) end
local function markCustom() if RUNTIME.STYLE == "custom" then return end; RUNTIME.STYLE = "custom"; syncControl("style", "Custom") end
local function setFlag(key, on) on = on and true or false; if RUNTIME[key] == on then return false end; RUNTIME[key] = on; syncControl(key, on); touchConfig(); return true end
local function setOption(key, value, control, labelOf) if RUNTIME[key] == value then return end; RUNTIME[key] = value; markCustom(); syncControl(control, labelOf(value)); touchConfig() end

local function embed(title, description, color) local e = { title = title, description = description or "", color = color or DARK }; return e end
local function setShown(key, ctlName, value) if shown[key] == value then return end; shown[key] = value; local c = ctl[ctlName]; if c and type(c.Set) == "function" then pcall(c.Set, c, value) end end

local function evalText(score) local abs = math.abs(score); if abs >= 29900 then return string.format("M%d", math.max(1, math.floor((30000 - abs) / 100 + 0.5))) end; return string.format("%s%.2f", score >= 0 and "+" or "", score / 100) end
local function liveText(session, ply)
	local lines = {}; if session and session.myColor and not session.over then local moverWhite = (ply % 2 == 0); lines[#lines + 1] = (session:isMyTurn() and "Your turn" or "Opponent's turn") .. " - " .. (moverWhite and "White" or "Black") .. " to move" else lines[#lines + 1] = "No game running" end
	if session then if S.busy then lines[#lines + 1] = "Thinking..." elseif S.best then lines[#lines + 1] = S.book and "Opening book" or string.format("Eval %s  -  depth %s", evalText(S.score), tostring(S.depth)); lines[#lines + 1] = string.format("Best %s  (%s)", S.san or "?", S.best) else lines[#lines + 1] = "Waiting for the engine" end end; return table.concat(lines, "\n")
end
local function recentLines()
	if #D.log == 0 then return "No opponent moves recorded yet." end; local out = {}
	for i = #D.log, math.max(1, #D.log - 9), -1 do local e = D.log[i]; local tag; if e.kind ~= "normal" then tag = e.kind elseif e.hit1 then tag = "BEST" elseif e.cpl and e.cpl >= CFG.INACC_CP then tag = "INACC" elseif e.hit3 then tag = "top-3" else tag = "miss" end; out[#out + 1] = string.format("%d%s %s  %s", math.ceil(e.ply / 2), (e.ply % 2 == 1) and "." or "...", tostring(e.san), tag) end; return table.concat(out, "\n")
end

local function refreshLive(session, ply)
	local now = os.clock(); if now - lastUiAt < 0.5 then return end; lastUiAt = now
	setShown("live", "live", liveText(session, ply)); setShown("status", "status", tostring(S.status))
	local st = suspicion(); setShown("verdict", "verdict", string.format("%d%%  -  %s\n%d moves, %d critical", st.percent, st.verdict, st.counted, st.critCounted))
	setShown("stats", "stats", string.format("Top-1 match: %s\nCritical match: %s\nAvg loss (ACPL): %s", st.counted > 0 and string.format("%d%%", math.floor(st.match1 * 100 + 0.5)) or "-", st.critCounted > 0 and string.format("%d%%", math.floor(st.critMatch * 100 + 0.5)) or "-", D.cplCount > 0 and string.format("%.0f", st.acpl) or "-"))
	setShown("recent", "recent", recentLines())
	local wp = math.floor(winProb(S.score) * 100 + 0.5); if ctl.evalBar and type(ctl.evalBar.Set) == "function" then pcall(ctl.evalBar.Set, ctl.evalBar, wp) end
	if ctl.verdictBar and type(ctl.verdictBar.Set) == "function" then pcall(ctl.verdictBar.Set, ctl.verdictBar, st.percent) end
end

-- Hotkeys
local function onKey(input, processed)
	if processed or UserInputService:GetFocusedTextBox() then return end; local code = input.KeyCode
	if code == Enum.KeyCode.End then setAuto(not RUNTIME.AUTO)
	elseif code == Enum.KeyCode.Home then setFlag("SHOW_ARROW", not RUNTIME.SHOW_ARROW); if not RUNTIME.SHOW_ARROW then clearArrows() end
	elseif code == Enum.KeyCode.PageUp then if nexusScreen and nexusScreen.Parent then nexusScreen.Enabled = not nexusScreen.Enabled end
	elseif code == Enum.KeyCode.Insert then local session = App.session; if session then local ok, fen = pcall(function() return session.engine:getFen() end); if ok then pcall(function() setclipboard(fen .. "\n" .. table.concat(session.sans, " ")) end) end end end
end
local hotkeyConn = UserInputService.InputBegan:Connect(onKey); cleanup(function() hotkeyConn:Disconnect() end)

-- Config
local function saveConfig()
	local write = fsFn("writefile"); if not write then return false end; local snap = { version = CFG.CONFIG_VERSION }; for key in pairs(SCHEMA) do snap[key] = RUNTIME[key] end
	local ok = pcall(function() pcall(function() local isDir, makeDir = fsFn("isfolder"), fsFn("makefolder"); if isDir and makeDir and not isDir("NexusUtility") then makeDir("NexusUtility") end end); write(CFG.CONFIG_PATH, HttpService:JSONEncode(snap)) end); if ok then cfgDirtyAt = nil end; return ok
end
local function readConfigFile()
	local isfileF, readF = fsFn("isfile"), fsFn("readfile"); if not isfileF or not readF then return nil end; local okE, exists = pcall(isfileF, CFG.CONFIG_PATH); if not okE or not exists then return nil end
	local okR, text = pcall(readF, CFG.CONFIG_PATH); if not okR then return nil end; local okJ, raw = pcall(function() return HttpService:JSONDecode(text) end); if not okJ then return nil end; return sanitizeConfig(raw)
end
local savedConfig = readConfigFile(); if savedConfig then for k, v in pairs(savedConfig) do RUNTIME[k] = v end end

local function configTick() if not cfgDirtyAt or os.clock() - cfgDirtyAt < 1 then return end; saveConfig() end
cleanup(function() if cfgDirtyAt then saveConfig() end end)

-- Build UI
local function make(tab, kind, cfg) if not tab then return nil end; local ok, el = pcall(function() return tab["Create" .. kind](tab, cfg) end); if not ok then return nil end; return el end
local function addSwitch(tab, key, name, desc, onChange) ctl[key] = make(tab, "Toggle", { name = name, description = desc, value = RUNTIME[key], flag = "NexusPub_" .. key, callback = function(on) onChange(on and true or false) end }); syncControl(key, RUNTIME[key]) end

local function buildUi()
	local okHttp, src = pcall(game.HttpGet, game, "https://sirius.menu/gen2"); if not okHttp or type(src) ~= "string" or #src <= 100 then return false end
	if type(loadstring) ~= "function" then return false end; local okLoad, lib = pcall(function() return loadstring(src)() end); if not okLoad or type(lib) ~= "table" then return false end
	local okWin, window = pcall(function() return lib:CreateWindow({ name = "Nexus Utility Public", subtitle = "RoChess", sidebarLayout = true, theme = { AccentColor = Color3.fromRGB(255, 255, 255), AccentStroke = Color3.fromRGB(40, 40, 40), AccentGlow = 0.1, ContentColor = Color3.fromRGB(220, 220, 220), WindowColor = ColorSequence.new(Color3.fromRGB(12, 12, 12), Color3.fromRGB(8, 8, 8)), ShadowColor = Color3.fromRGB(6, 6, 6), ElementStroke = Color3.fromRGB(20, 20, 20) }, configuration = { autoSave = false, autoLoad = false } }) end)
	if not okWin or not window then return false end; nexusWindow = window; cleanup(function() pcall(function() if not window.unloaded then window:Unload() end end) end)
	local okG, sg = pcall(function() return window.screenGui end); if okG and typeof(sg) == "Instance" and sg:IsA("ScreenGui") then nexusScreen = sg end
	local function newTab(name) local ok, t = pcall(function() return window:CreateTab({ name = name }) end); return ok and t or nil end

	-- Play tab
	local tPlay = newTab("Play")
	make(tPlay, "Section", { name = "Live" }); ctl.live = make(tPlay, "Text", { name = "Analysis", text = "starting..." }); ctl.status = make(tPlay, "Text", { name = "Status", text = tostring(S.status) })
	make(tPlay, "Section", { name = "Autoplay" }); addSwitch(tPlay, "AUTO", "Autoplay", "Plays your move after the think delay", setAuto); addSwitch(tPlay, "SHOW_ARROW", "Show Arrows", "Draws the best and next moves on the board", function(on) setFlag("SHOW_ARROW", on); if not RUNTIME.SHOW_ARROW then clearArrows() end end)
	addSwitch(tPlay, "HUMANIZE", "Humanize Input", "Taps a key before each automatic move", function(on) setFlag("HUMANIZE", on) end); addSwitch(tPlay, "SMART_TIMING", "Smart Timing", "Quick on forced and obvious moves, slower on close ones", function(on) setFlag("SMART_TIMING", on); retime() end)
	make(tPlay, "Section", { name = "Mode" }); ctl.mode = make(tPlay, "Dropdown", { name = "Move Choice", options = { "Best move", "Human ELO" }, value = RUNTIME.MODE == "best" and "Best move" or "Human ELO", flag = "NexusPub_Mode", callback = function(v) setOption("MODE", first(v) == "Best move" and "best" or "elo", "mode", function(x) return x == "best" and "Best move" or "Human ELO" end) end })
	ctl.elo = make(tPlay, "Dropdown", { name = "ELO Rating", options = { "400", "600", "800", "1000", "1200", "1400", "1500", "1600", "1800", "2000", "2200", "2400", "2600", "2800", "3000", "3200" }, value = numLabel(RUNTIME.ELO), flag = "NexusPub_Elo", callback = function(v) local n = coerce(SCHEMA.ELO, tonumber(first(v))); if n then setOption("ELO", n, "elo", numLabel) end end })
	make(tPlay, "Section", { name = "Engine" }); ctl.engineSeconds = make(tPlay, "Input", { name = "Engine Time", value = numLabel(RUNTIME.ENGINE_SECONDS), flag = "NexusPub_EngineSeconds", callback = function(v) local n = coerce(SCHEMA.ENGINE_SECONDS, tonumber(v)); if n then setOption("ENGINE_SECONDS", n, "engineSeconds", numLabel) end end })
	ctl.engineDepth = make(tPlay, "Input", { name = "Engine Depth", value = numLabel(RUNTIME.ENGINE_DEPTH), flag = "NexusPub_EngineDepth", callback = function(v) local n = coerce(SCHEMA.ENGINE_DEPTH, tonumber(v)); if n then setOption("ENGINE_DEPTH", n, "engineDepth", numLabel) end end })
	make(tPlay, "Section", { name = "Actions" }); make(tPlay, "Button", { name = "Play Now", callback = function() local session = App.session; if not session then return end; if S.busy then return end; local uci = S.humanMove or S.best; if type(uci) ~= "string" then return end; S.playGen += 1; local token = S.playGen; playing = true; playUci(uci, function() return token == S.playGen and alive() end); if token == S.playGen then playing = false end end })
	make(tPlay, "Button", { name = "Copy FEN", callback = function() local session = App.session; if not session then return end; local ok, fen = pcall(function() return session.engine:getFen() end); if ok then pcall(function() setclipboard(fen) end) end end })
	make(tPlay, "Section", { name = "Live Metrics" }); ctl.evalBar = make(tPlay, "Progress", { name = "Eval", range = { 0, 100 }, value = 50, flag = "NexusPub_EvalBar" })

	-- Detector tab
	local tDet = newTab("Detector")
	make(tDet, "Section", { name = "Verdict" }); ctl.verdict = make(tDet, "Text", { name = "Suspicion", text = "0%  -  collecting data" }); ctl.stats = make(tDet, "Text", { name = "Stats", text = "-" })
	make(tDet, "Section", { name = "Controls" }); addSwitch(tDet, "DETECT", "Detector", "Scores the opponent's moves against the engine", function(on) setFlag("DETECT", on) end); make(tDet, "Button", { name = "Reset Detector", callback = resetDetector })
	make(tDet, "Section", { name = "Recent Opponent Moves" }); ctl.recent = make(tDet, "Text", { name = "Moves", text = "No opponent moves recorded yet." }); ctl.verdictBar = make(tDet, "Progress", { name = "Suspicion", range = { 0, 100 }, value = 0, flag = "NexusPub_VerdictBar" })

	-- Settings tab
	local tSet = newTab("Settings")
	make(tSet, "Section", { name = "Timing" }); ctl.minDelay = make(tSet, "Input", { name = "Minimum Delay (seconds)", value = numLabel(RUNTIME.DELAY_MIN), flag = "NexusPub_MinDelay", callback = function(v) local n = coerce(SCHEMA.DELAY_MIN, tonumber(v)); if n then RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX = normalizeDelay(n, RUNTIME.DELAY_MAX); touchConfig() end end })
	ctl.maxDelay = make(tSet, "Input", { name = "Maximum Delay (seconds)", value = numLabel(RUNTIME.DELAY_MAX), flag = "NexusPub_MaxDelay", callback = function(v) local n = coerce(SCHEMA.DELAY_MAX, tonumber(v)); if n then RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX = normalizeDelay(RUNTIME.DELAY_MIN, n); touchConfig() end end })
	addSwitch(tSet, "MATCH_OPP", "Match Opponent Speed", "Pulls your delay toward the opponent's usual reply time", function(on) setFlag("MATCH_OPP", on); markCustom() end)
	make(tSet, "Section", { name = "Blend In" }); addSwitch(tSet, "SELF_CHECK", "Self Check", "Plays a near-equal move in quiet positions when your engine match rate gets high", function(on) setFlag("SELF_CHECK", on) end)
	make(tSet, "Section", { name = "Style" }); ctl.style = make(tSet, "Dropdown", { name = "Play Style", options = { "Legit", "Rage", "Max", "Custom" }, value = "Custom", flag = "NexusPub_Style", callback = function(v) local name = string.lower(first(v)); if PRESETS[name] then local p = PRESETS[name]; RUNTIME.STYLE = name; RUNTIME.MODE = p.mode; RUNTIME.ELO = p.elo; RUNTIME.NOISE = p.noise; RUNTIME.BLUNDER = p.blunder; RUNTIME.DELAY_MIN = p.delayMin; RUNTIME.DELAY_MAX = p.delayMax; RUNTIME.ENGINE_SECONDS = p.seconds; RUNTIME.ENGINE_DEPTH = p.depth; RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX = normalizeDelay(RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX); S.ply = -1; touchConfig() end end })
	make(tSet, "Section", { name = "Time Control" }); ctl.timeControl = make(tSet, "Dropdown", { name = "Time Control", options = { "Standard", "Blitz", "Bullet" }, value = effTc().label, flag = "NexusPub_TimeControl", callback = function(v) local key = string.lower(first(v)); if TIME_CONTROLS[key] then RUNTIME.TIME_CONTROL = key; touchConfig() end end })
	make(tSet, "Section", { name = "Practice Bot" }); ctl.botName = make(tSet, "Input", { name = "Bot Name", value = RUNTIME.BOT_NAME, flag = "NexusPub_BotName", callback = function(v) RUNTIME.BOT_NAME = tostring(v); touchConfig() end }); ctl.botColor = make(tSet, "Dropdown", { name = "Bot Color", options = { "white", "black" }, value = RUNTIME.BOT_COLOR, flag = "NexusPub_BotColor", callback = function(v) RUNTIME.BOT_COLOR = first(v); touchConfig() end })
	make(tSet, "Button", { name = "Start Practice Game", callback = function() pcall(function() App.startBotGame(RUNTIME.BOT_NAME, RUNTIME.BOT_COLOR) end) end })
	make(tSet, "Section", { name = "Config" }); make(tSet, "Button", { name = "Save Config", callback = function() saveConfig() end }); make(tSet, "Button", { name = "Load Config", callback = function() local c = readConfigFile(); if c then for k, v in pairs(c) do RUNTIME[k] = v end end end })
	make(tSet, "Section", { name = "Window" }); make(tSet, "Button", { name = "Unload Nexus Utility", callback = function() handle.teardown() end })
	make(tSet, "Text", { name = "Hotkeys", text = "End  autoplay\nHome  arrows\nPgUp  hide / show window\nInsert  copy FEN" })

	S.status = "ready"; return true
end

-- Analysis
local seenPly, seenSid = -1, nil
local function turnOf(session) local ok, mine = pcall(function() return session:isMyTurn() end); if ok then return mine == true end; return false end
local function validAnalysisSession(s) if not s then return false end; local k = s.kind; return k == "online" or k == "bot" or k == "puzzle" or k == "rush" end
local function wantsAnalysis(myTurn, session) if not validAnalysisSession(session) then return false end; if myTurn then return true end; if not effTc().offSeconds then return false end; return RUNTIME.DETECT or RUNTIME.SHOW_ARROW end
local function searchLimits(myTurn) local profile = effTc(); local seconds, depth = math.min(RUNTIME.ENGINE_SECONDS, profile.maxSeconds), math.min(RUNTIME.ENGINE_DEPTH, profile.maxDepth); if not myTurn then seconds = math.min(seconds, profile.offSeconds or seconds); depth = math.min(depth, profile.offDepth or depth) end; return seconds, depth end
local function needRanking(myTurn, session) if not validAnalysisSession(session) then return false end; local profile = effTc(); if myTurn then return profile.rankMine and (RUNTIME.SHOW_ARROW or RUNTIME.SELF_CHECK) end; return profile.rankOpp and (RUNTIME.DETECT or RUNTIME.SHOW_ARROW) end

local function runAnalysis(session, startFen, moves, wantPly, wantSid, myTurn, gen)
	gen = gen or 0; local function isLive() local live = App.session; return live == session and #live.ucis == wantPly and live.id == wantSid end; local function current() return gen == S.analysisGen and alive() end
	local seconds, depth = searchLimits(myTurn); if not current() then return end; local res = analyseBest(startFen, moves, seconds, depth); if not current() then return end; S.busy = false
	if not res or not res.best then if isLive() then S.status = "engine failed"; S.retryAt = os.clock() + 1.5 else S.ply = -1 end; return end
	local score = tonumber(res.score) or 0; if not isFiniteNumber(score) then score = 0 end; local engine = buildEngine(startFen, moves); local san = engine and sanOf(engine, res.best) or nil
	if engine and not san then pcall(function() Bot.clearTT() end); S.analysisGen += 1; S.ply = -1; if isLive() then S.status = "engine returned an illegal best move" end; return end
	local legalCount = engine and #engine:legalMoves() or 0; local rec = analysisCache[wantPly] or {}; rec.best = res.best; rec.bestSan = san; rec.score = score; rec.legalCount = legalCount; rec.sid = wantSid; analysisCache[wantPly] = rec; tryResolveDetect()
	if not current() then return end; if not isLive() then S.ply = -1; return end; S.book = false; S.best = res.best; S.score = score; S.depth = tonumber(res.depth) or 0; S.san = san; S.legalCount = legalCount; S.retryAt = 0; S.status = "engine ready"; resolveCpl(score, wantPly)
	local humanMove = myTurn and computeHumanMove(startFen, moves, res.best) or res.best; if not current() then return end; if not isLive() then S.ply = -1; return end; S.humanMove = humanMove; retime()
	if not needRanking(myTurn, session) then return end; local selfCheck = myTurn and RUNTIME.SELF_CHECK; if selfCheck then S.rankPending = true end
	task.spawn(function()
		local okR, ranked = pcall(rankMoves, startFen, moves, wantSid, wantPly, res.best, session); if not current() then if selfCheck then S.rankPending = false end; return end; if not okR then ranked = nil end
		if ranked then local alt2, alt3 = pickAlternatives(ranked, res.best); local hasGap = ranked[1] ~= nil and ranked[2] ~= nil; local gapWp = hasGap and (winProb(ranked[1].score) - winProb(ranked[2].score)) or 0
			local r2 = analysisCache[wantPly]; if current() and isLive() and r2 and r2.sid == wantSid then r2.second = alt2 and alt2.uci or nil; r2.third = alt3 and alt3.uci or nil; r2.gapWp = gapWp; tryResolveDetect() end
			if current() and isLive() then S.second = alt2 and alt2.uci or nil; S.secondSan = alt2 and alt2.san or nil; S.third = alt3 and alt3.uci or nil; S.thirdSan = alt3 and alt3.san or nil; S.gapWp = hasGap and gapWp or nil
				if RUNTIME.SELF_CHECK and ranked[1] and sameMove(S.humanMove, res.best) and gapWp < CFG.CRIT_WINPROB and selfMatchRate() >= CFG.SELF_MATCH_CAP then local top = winProb(ranked[1].score); for _, r in ipairs(ranked) do if not sameMove(r.uci, res.best) and top - winProb(r.score) <= CFG.SELF_MAX_LOSS_WP then S.humanMove = r.uci; S.status = "self check: varied move"; break end end end
				if current() then retime() end end end; if selfCheck then S.rankPending = false end
	end)
end

-- Main loop
local function step()
	local session = App.session; local ply = session and #session.ucis or -1; local sid = session and session.id or nil; local now = os.clock()
	S.learnable = session ~= nil and session.kind == "online" and session.myColor ~= nil and not session.over
	local plyChanged = session ~= nil and (seenSid ~= sid or ply ~= seenPly); local advancedByOne = session ~= nil and seenSid == sid and ply == seenPly + 1; if session then seenPly, seenSid = ply, sid else seenPly, seenSid = -1, nil end
	local sidKey = session and (tostring(session) .. "|" .. tostring(sid) .. "|" .. tostring(session.kind)) or ""
	if session and sidKey ~= S.sessionId then S.sessionId = sidKey; S.analysisGen += 1; S.ply = -1; S.busy = false; S.rankPending = false; S.retryAt = 0; S.playGen += 1; playing = false; clearArrows(); resetDetector(); S.oppDelays = {}; S.oppMedian = nil; pcall(function() Bot.clearTT() end) end
	if plyChanged then if advancedByOne and session.myColor then local oppMoved = ((ply % 2 == 1) == (session.myColor == -1)); if oppMoved then if session.kind == "online" then noteOpponentDelay(now - S.lastPlyAt) end else recordOwnMove(session, ply) end end; S.lastPlyAt = now end
	if session and ply ~= S.ply then
		S.ply = ply; local turnId = tostring(session); if ply ~= S.turnPly or turnId ~= S.turnSid then S.turnPly = ply; S.turnSid = turnId; startTurnClock() end; S.best = nil; S.san = nil; S.second = nil; S.third = nil; S.secondSan = nil; S.thirdSan = nil; S.humanMove = nil; S.gapWp = nil; S.book = false; S.rankPending = false; clearArrows(); S.drawn = {}; clearArrows()
		local myTurn = turnOf(session); if session.over or session.kind == "idle" then S.status = "no game running" elseif not wantsAnalysis(myTurn, session) then S.status = "waiting for opponent" elseif not S.busy then local moves = table.clone(session.ucis); local startFen, wantPly, wantSid = session.startFen, ply, sid; S.analysisGen += 1; local gen = S.analysisGen; S.busy = true; task.spawn(function() local ok, err = pcall(runAnalysis, session, startFen, moves, wantPly, wantSid, myTurn, gen); if not ok and gen == S.analysisGen then S.busy = false; S.status = "analysis error: " .. tostring(err); S.retryAt = os.clock() + 2 end end) end
	end
	if session and not S.busy and not S.best and S.retryAt > 0 and os.clock() >= S.retryAt then S.retryAt = 0; S.ply = -1 end
	if session then
		local live = RUNTIME.SHOW_ARROW and session.viewPly == ply and not session.over and validAnalysisSession(session)
		if live then if S.best then drawArrow(ARROW_KEYS[1], S.best, CFG.ARROW_1, true) end; if S.second then drawArrow(ARROW_KEYS[2], S.second, CFG.ARROW_2, false) end; if S.third then drawArrow(ARROW_KEYS[3], S.third, CFG.ARROW_3, false) end elseif next(S.drawn) ~= nil then clearArrows() end
		local okT = pcall(autopilotTick, session, ply); if not okT then S.status = "autopilot error" end
	end
	configTick(); refreshLive(session, ply)
end

-- Init
S.status = "loading menu"; task.spawn(function() local ok = pcall(buildUi); if not ok then S.status = "menu error" end end)

task.spawn(function()
	while alive() do local ok, err = pcall(step); if not ok then S.status = "loop error: " .. tostring(err) end; task.wait(effTc().tick) end; handle.teardown()
end)

cleanup(clearArrows)
