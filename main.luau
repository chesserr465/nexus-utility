-- Nexus Utility Public Loader
-- Public repo. No secret. Visit worker. Create 24h key. Recreate after 20h.
-- Honest: access control, not "impossible to decode."

local WORKER = "https://rochessy-api.yespleaselet2.workers.dev"
local NEXUS = WORKER .. "/nexus"
local KEY_FILE = "NexusUtility/nexus_key.txt"

local HttpService = game:GetService("HttpService")
local GENV = type(getgenv) == "function" and getgenv() or _G

local function fsFn(name)
    local f = GENV[name]
    if type(f) == "function" then return f end
    if type(_G[name]) == "function" then return _G[name] end
    return nil
end

local function getSavedKey()
    local isfileF, readF = fsFn("isfile"), fsFn("readfile")
    if isfileF and readF and pcall(isfileF, KEY_FILE) then
        local ok, txt = pcall(readF, KEY_FILE)
        if ok and type(txt) == "string" then return string.match(txt, "^%s*(.-)%s*$") end
    end
    return ""
end

local function saveKey(k)
    local write = fsFn("writefile")
    if not write then return end
    pcall(function()
        local isDir, makeDir = fsFn("isfolder"), fsFn("makefolder")
        if isDir and makeDir and not isDir("NexusUtility") then makeDir("NexusUtility") end
        write(KEY_FILE, k)
    end)
end

local function warn(msg) warn("[Nexus Utility] " .. tostring(msg)) end
local function notify(msg)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Nexus Utility", Text = msg, Duration = 8 })
    end)
end

-- 1. visit worker
pcall(function() if setclipboard then setclipboard(NEXUS) end end)
notify("Visit " .. NEXUS .. " to create a 24h key. Recreate after 20h.")
warn("Visit " .. NEXUS .. " to create a 24h key. Recreate after 20h.")

-- 2. key
local key = GENV.NexusUtilityKey or getSavedKey()
if key == "" then
    -- no key yet. stop. public repo has no secret.
    notify("No key. Create one at " .. NEXUS)
    return
end

-- 3. validate
local valid = false
do
    local ok, body = pcall(game.HttpGet, game, WORKER .. "/nexus/lua?key=" .. HttpService:UrlEncode(key))
    if ok and type(body) == "string" and body ~= "" then
        -- /nexus/lua returns private source only after key check when configured.
        valid = true
        saveKey(key)
        local fn, err = loadstring(body)
        if fn then
            task.spawn(function() local okRun, runErr = xpcall(fn, function(m) return tostring(m) end); if not okRun then warn(runErr) end end)
            return
        else
            warn("Source load failed: " .. tostring(err))
        end
    end
end

if not valid then
    notify("Key invalid/expired. Visit " .. NEXUS)
    warn("Key invalid/expired. Visit " .. NEXUS)
    return
end
