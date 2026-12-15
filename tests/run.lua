local corePath = CORE or (arg and arg[1]) or "Core.lua"

local total, failures = 0, 0

local function check(name, condition)
  total = total + 1
  if condition then
    print("ok   " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name)
  end
end

local function encode(fields)
  local parts = {}
  for key, value in pairs(fields) do
    local encoded
    if type(value) == "number" then
      encoded = "n" .. value
    elseif type(value) == "boolean" then
      encoded = value and "b1" or "b0"
    else
      encoded = "s" .. value
    end
    parts[#parts + 1] = "s" .. key .. "~" .. encoded
  end
  return "t" .. table.concat(parts, "|")
end

local function newClient(options)
  options = options or {}
  local me = options.me or "Me"
  local ranks = { Boss = 0, Off = 2, Mem = 5, Me = options.meRank or 2 }
  local roster = { "Boss", "Off", "Mem", "Me" }
  local env = setmetatable({}, { __index = _G })
  local scripts, sent, chat = {}, {}, {}

  local function proxy()
    local object = {}
    setmetatable(object, {
      __index = function(_, key)
        if key == "SetScript" then
          return function(_, name, fn) if name == "OnEvent" then scripts.OnEvent = fn end end
        end
        if key == "IsShown" then return function() return false end end
        if key == "GetChildren" or key == "GetRegions" then return function() return end end
        return function() return proxy() end
      end,
    })
    return object
  end

  env.CreateFrame = function() return proxy() end
  env.UIParent, env.Minimap, env.GameTooltip = proxy(), proxy(), proxy()
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, message) chat[#chat + 1] = message end }
  env.IsInGuild = function() return true end
  env.GetNumGuildMembers = function() return #roster end
  env.GetGuildRosterInfo = function(index)
    local name = roster[index]
    return name .. "-Realm", "rank", ranks[name], 60, "Warrior"
  end
  env.GetGuildInfo = function() return "Guild", "rank", ranks[me] end
  env.UnitName = function() return me end
  env.time = function() return 1000 end
  env.GetTime = function() return 0 end
  env.GetAddOnMetadata = function() return options.version or "v0.6.1" end
  env.C_ChatInfo = {
    SendAddonMessage = function(_, message) sent[#sent + 1] = message end,
    RegisterAddonMessagePrefix = function() end,
  }
  env.SlashCmdList = {}
  env.GetNumGroupMembers = function() return 0 end
  env.IsInRaid = function() return false end
  env.date = os.date

  local chunk = assert(loadfile(corePath))
  setfenv(chunk, env)
  chunk()
  scripts.OnEvent(nil, "ADDON_LOADED", "ClanAODDKP")

  local client = {}
  function client.fire(text, sender, channel)
    scripts.OnEvent(nil, "CHAT_MSG_ADDON", "AODDKP", text, channel or "GUILD", sender)
  end
  function client.safeFire(text, sender, channel)
    return pcall(client.fire, text, sender, channel)
  end
  function client.op(fields) return "OP\t" .. encode(fields) end
  function client.slash(command) env.SlashCmdList.CLANAODDKP(command) end
  function client.points(name) return env.ClanAODDKPDB.points[name] end
  function client.config(key) return env.ClanAODDKPDB.config[key] end
  function client.db() return env.ClanAODDKPDB end
  function client.chat() return table.concat(chat, "\n") end
  function client.clearChat() chat = {} end
  function client.sent() return sent end
  return client
end

local counter = 0
local function id()
  counter = counter + 1
  return "op" .. counter
end

print("-- authorization")
do
  local c = newClient()

  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 50, reason = "x", actor = "Boss", rev = 5 }), "Mem-Realm")
  check("member forging a GM actor is rejected", c.points("Mem") == nil)

  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 50, reason = "x", actor = "Off", rev = 5 }), "Off-Realm")
  check("officer adjust is accepted", c.points("Mem") == 50)
  check("officer op advances the revision", c.db().revision >= 5)

  c.fire(c.op({ id = id(), kind = "signup", eventId = "E1", name = "Boss", status = "no", rev = 9999999 }), "Mem-Realm")
  check("member op cannot advance the revision", c.db().revision < 9999999)

  c.fire(c.op({ id = id(), kind = "roster", name = "Mem", core = true }), "Mem-Realm")
  check("member cannot set their own core flag", c.db().roster.Mem == nil or c.db().roster.Mem.core ~= true)

  c.fire(c.op({ id = id(), kind = "roster", name = "Mem", keys = "MC", benchPriority = 99, rank = "x" }), "Mem-Realm")
  check("member can set their own roster fields", c.db().roster.Mem.keys == "MC")
  check("roster whitelist blocks other fields", c.db().roster.Mem.benchPriority ~= 99)

  c.fire(c.op({ id = id(), kind = "roster", name = "Boss", keys = "evil" }), "Mem-Realm")
  check("member cannot edit another roster entry", c.db().roster.Boss == nil or c.db().roster.Boss.keys ~= "evil")

  c.fire(c.op({ id = id(), kind = "config", key = "cap", value = 9999 }), "Off-Realm")
  check("non-GM officer cannot set cap", c.config("cap") == 200)

  c.fire(c.op({ id = id(), kind = "config", key = "cap", value = 300 }), "Boss-Realm")
  check("GM can set cap", c.config("cap") == 300)

  c.fire(c.op({ id = id(), kind = "config", key = "cap", value = "abc" }), "Boss-Realm")
  check("config value of the wrong type is rejected", c.config("cap") == 300)

  c.fire(c.op({ id = id(), kind = "config", key = "syncEnabled", value = false }), "Boss-Realm")
  check("local-only config key cannot be set remotely", c.config("syncEnabled") == true)

  local duplicate = id()
  c.fire(c.op({ id = duplicate, kind = "adjust", name = "Mem", delta = 5, reason = "d" }), "Off-Realm")
  c.fire(c.op({ id = duplicate, kind = "adjust", name = "Mem", delta = 5, reason = "d" }), "Off-Realm")
  check("a repeated op id is applied once", c.points("Mem") == 55)

  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 500000, reason = "x" }), "Off-Realm")
  check("out of range delta is rejected", c.points("Mem") == 55)

  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 1, reason = "x" }), "Off-Realm", "PARTY")
  check("PARTY channel messages are ignored", c.points("Mem") == 55)
end

print("-- snapshots")
do
  local c = newClient()
  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 60, reason = "x" }), "Off-Realm")

  c.fire("SNAP\tpoints\t999\t1\t1\ttsMem~n1000", "Mem-Realm")
  check("member snapshot is rejected", c.points("Mem") == 60)

  c.fire("SNAP\tpoints\t999\t1\t1\ttsMem~n70|sFoo~n5", "Off-Realm")
  check("officer snapshot is applied", c.points("Mem") == 70 and c.points("Foo") == 5)

  c.fire("SNAP\thistory\t1000\t1\t1\ttsa~sb", "Off-Realm")
  check("unknown snapshot section is rejected", c.db().history.a == nil)

  c.fire("SNAP\tconfig\t1000\t1\t1\ttscap~n800|ssyncEnabled~b0|sminbid~n7", "Off-Realm")
  check("snapshot config applies allowed keys", c.config("minbid") == 7)
  check("snapshot config blocks GM-only keys from non-GM", c.config("cap") == 200)
  check("snapshot config blocks local-only keys", c.config("syncEnabled") == true)

  c.fire("SNAP\tpoints\t5000\t1\t1\ttsMem~n1|sBad|Name~n5|sNegative~n-5|sHuge~n99999", "Off-Realm")
  check("snapshot drops invalid point entries", c.points("Huge") == nil and c.points("Negative") == nil)
end

print("-- loot and bids")
do
  local c = newClient()
  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 100, reason = "x" }), "Off-Realm")

  c.fire("LOOT\tFake", "Mem-Realm")
  check("LOOT from a member is ignored", not c.chat():find("Bidding open: Fake", 1, true))

  c.fire("LOOT\tSword", "Off-Realm")
  check("LOOT from an officer opens bidding", c.chat():find("Bidding open: Sword", 1, true) ~= nil)

  c.fire("BID\tBoss\t900\tms", "Mem-Realm")
  c.fire("BID\tMem\t50\tms", "Mem-Realm")
  c.slash("awardloot")
  check("over-balance bid is dropped and valid bid wins", c.chat():find("Mem wins Sword for 50 DKP", 1, true) ~= nil)
  check("award deducts the winning bid", c.points("Mem") == 50)
end

print("-- malformed input")
do
  local c = newClient()
  local messages = {
    "OP\tt" .. "snested~tsa~tsb~tsc~tsd~tse~n1",
    "OP\t", "OP\ttn~n", "OP\tn5", "OPC\tabc\t0\t1\tx", "OPC\tabc\t1\t9999\tx",
    "OPC\t\tnil\tnil", "SNAP", "SNAP\tpoints", "BID", "BID\tMem\tnan\tms", "HELLO", "REQ", "LOOT",
  }
  local allSurvived = true
  for _, message in ipairs(messages) do
    if not c.safeFire(message, "Off-Realm") then
      allSurvived = false
      print("     crashed on: " .. message)
    end
  end
  check("malformed messages do not raise errors", allSurvived)
  check("sender without a realm is handled", c.safeFire("HELLO\t0.6.1\t0", "-bad"))
end

print("-- slash commands")
do
  local c = newClient()
  c.slash("set minbid 99999")
  check("out of range setting is rejected locally", c.config("minbid") == 5)
  c.slash("set minbid 9")
  check("valid setting is applied", c.config("minbid") == 9)
  c.slash("award Mem 5 test")
  check("officer can award points", c.points("Mem") == 5)
  c.slash("set cap 400")
  check("non-GM officer cannot change cap", c.config("cap") == 200)

  local member = newClient({ meRank = 5 })
  member.slash("award Mem 5 test")
  check("non-officer cannot award points", member.points("Mem") == nil)
end

print("-- sync replies")
do
  local c = newClient()
  c.fire(c.op({ id = id(), kind = "adjust", name = "Mem", delta = 10, reason = "x", rev = 3 }), "Off-Realm")
  local before = #c.sent()
  c.fire("HELLO\t0.6.1\t0", "Mem-Realm")
  local afterFirst = #c.sent()
  c.fire("HELLO\t0.6.1\t0", "Mem-Realm")
  check("officer replies to a behind client", afterFirst > before)
  check("replies to the same sender are throttled", #c.sent() == afterFirst)
end

print("-- version")
do
  local c = newClient({ version = "v0.6.1" })
  check("version is read from the toc without the v prefix", c.chat():find("v0.6.1 loaded", 1, true) ~= nil and not c.chat():find("vv0.6.1", 1, true))

  c.clearChat()
  c.fire("HELLO\t0.6.1\t0", "Mem-Realm")
  c.fire("HELLO\t0.6.0\t0", "Mem-Realm")
  c.fire("HELLO\tdev\t0", "Mem-Realm")
  c.fire("HELLO\tgarbage\t0", "Mem-Realm")
  check("same, older, dev and invalid versions give no notice", not c.chat():find("newer version", 1, true))

  c.fire("HELLO\t0.6.10\t0", "Mem-Realm")
  check("a numerically newer version gives a notice", c.chat():find("newer version (0.6.10)", 1, true) ~= nil)

  c.clearChat()
  c.fire("HELLO\t0.7.0\t0", "Off-Realm")
  check("the notice appears once per session", not c.chat():find("newer version", 1, true))

  local development = newClient({ version = "@project-version@" })
  check("unpackaged toc token falls back to dev", development.chat():find("vdev loaded", 1, true) ~= nil)

  development.clearChat()
  development.fire("HELLO\t9.9.9\t0", "Mem-Realm")
  check("dev builds never show the notice", not development.chat():find("newer version", 1, true))
end

print("-- window")
do
  local c = newClient()
  check("the window builds and opens without errors", pcall(c.slash, "show"))
  check("opening the loot tab does not raise errors", pcall(c.slash, "loot [Test Item]"))
end

print(string.format("\n%d checks, %d failed", total, failures))
if failures > 0 then
  error(failures .. " test(s) failed")
end
