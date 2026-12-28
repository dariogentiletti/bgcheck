import sys
from lupa.lua51 import LuaRuntime
lua = LuaRuntime(unpack_returned_tuples=True)
import os; D = os.path.join(os.path.dirname(os.path.abspath(__file__)) if '__file__' in globals() and 'check_data' not in __file__ else HERE, '..', '')
lua.execute(r'''
date, time = os.date, os.time
tinsert = table.insert
UISpecialFrames = {}
SlashCmdList = {}
RAID_CLASS_COLORS = { WARRIOR = {r=0.78,g=0.61,b=0.43}, PRIEST = {r=1,g=1,b=1} }
BackdropTemplateMixin = {}
timers = {}
C_Timer = { After = function(t, fn) timers[#timers+1] = fn end }
tips = {}
local function widget(kind, name)
  local w = { _kind = kind, _shown = true, _scripts = {}, _text = nil }
  return setmetatable(w, { __index = function(t, k)
    if k == "SetText" then return function(self, v) self._text = tostring(v) end end
    if k == "GetText" then return function(self) return self._text end end
    if k == "Show" then return function(self) self._shown = true end end
    if k == "Hide" then return function(self) self._shown = false end end
    if k == "IsShown" then return function(self) return self._shown end end
    if k == "SetChecked" then return function(self, v) self._checked = v end end
    if k == "GetChecked" then return function(self) return self._checked end end
    if k == "SetWidth" then return function(self, v) self._w = v end end
    if k == "SetTextColor" then return function(self, r, g, b) self._color = string.format("%.1f,%.1f,%.1f", r, g, b) end end
    if k == "SetScript" or k == "HookScript" then return function(self, ev, fn) self._scripts[ev] = fn end end
    if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function() return widget(k) end end
    if k == "AddLine" then return function(self, a) tips[#tips+1] = tostring(a) end end
    if k == "AddDoubleLine" then return function(self, a, b) tips[#tips+1] = tostring(a) .. " = " .. tostring(b) end end
    return function() end
  end })
end
frames = {}
function CreateFrame(kind, name, parent, template)
  local f = widget(kind, name); f._template = template; frames[#frames+1] = f
  if name then _G[name] = f end
  return f
end
GameTooltip = widget("tt")
STAT = {}
local function add(name) STAT[#STAT+1] = { id = 900 + #STAT, name = name }; return 900 + #STAT - 1 end
ID = {}
for _, m in ipairs({"Warsong Gulch","Arathi Basin","Alterac Valley","Darkspear Islands"}) do
  for _, s in ipairs({" battles"," victories"," Killing Blows"," Honorable Kills"}) do ID[m..s] = add(m..s) end
  ID["Deaths in "..m] = add("Deaths in "..m)
end
for _, n in ipairs({"Warsong Gulch flags captured","Warsong Gulch flags returned","Arathi Basin bases assaulted","Arathi Basin bases defended",
  "Alterac Valley towers captured","Alterac Valley towers defended","Darkspear Islands flags captured","Darkspear Islands bases assaulted","Darkspear Islands bases defended",
  "Battlegrounds played","Battlegrounds won","Total Honorable Kills","Total damage done","Total healing done","Duels won","Duels lost","Health potions consumed","Healthstones used","Bandages used","Equipped epic items in item slots","Epic items acquired"}) do ID[n] = add(n) end
function GetStatisticsCategoryList() return {21, 153} end
function GetCategoryNumAchievements(c) return c == 153 and #STAT or 0 end
function GetAchievementInfo(c, i) if i then return STAT[i].id, STAT[i].name end return nil end
local function tbl(t) local o = {} for k, v in pairs(t) do o[assert(ID[k], k)] = tostring(v) end return o end
selfStats = tbl{ ["Warsong Gulch battles"]=40, ["Warsong Gulch victories"]=18, ["Warsong Gulch Killing Blows"]=150, ["Warsong Gulch Honorable Kills"]=1200, ["Deaths in Warsong Gulch"]=210,
  ["Warsong Gulch flags captured"]=2, ["Warsong Gulch flags returned"]=9, ["Battlegrounds played"]=40, ["Battlegrounds won"]=18, ["Total Honorable Kills"]=1500,
  ["Total damage done"]=5000000, ["Total healing done"]=100000, ["Duels won"]=5, ["Duels lost"]=7 }
otherStats = tbl{ ["Warsong Gulch battles"]="1,200", ["Warsong Gulch victories"]=800, ["Warsong Gulch Killing Blows"]=11000, ["Warsong Gulch Honorable Kills"]=48000, ["Deaths in Warsong Gulch"]=3600,
  ["Warsong Gulch flags captured"]=700, ["Warsong Gulch flags returned"]=300,
  ["Arathi Basin battles"]=300, ["Arathi Basin victories"]=100, ["Arathi Basin Killing Blows"]=900, ["Arathi Basin Honorable Kills"]=9000, ["Deaths in Arathi Basin"]=2100,
  ["Arathi Basin bases assaulted"]=30, ["Arathi Basin bases defended"]=80,
  ["Alterac Valley battles"]=6, ["Alterac Valley victories"]=2, ["Alterac Valley Killing Blows"]=10, ["Alterac Valley Honorable Kills"]=100, ["Deaths in Alterac Valley"]=9,
  ["Battlegrounds played"]=1550, ["Battlegrounds won"]=920, ["Total Honorable Kills"]=64000, ["Total damage done"]=90000000, ["Total healing done"]=1000000, ["Duels won"]=62, ["Duels lost"]=38, ["Health potions consumed"]=2400, ["Healthstones used"]=100, ["Bandages used"]=50, ["Equipped epic items in item slots"]=9, ["Epic items acquired"]=31 }
function GetStatistic(id) return selfStats[id] or "--" end
function GetComparisonStatistic(id) return otherStats[id] or "--" end
function SetAchievementComparisonUnit(u) compareUnit = u end
function ClearAchievementComparisonUnit() compareUnit = nil end
function UnitExists(u) return u == "player" or ((u == "target" or u == "mouseover") and hasTarget) end
function UnitIsPlayer(u) return true end
function UnitIsUnit(a, b) return a == b end
function UnitName(u) if u == "player" then return "Er", "Gnomo" end return "Foe", "Bar" end
function UnitClass(u) if u == "player" then return "Priest", "PRIEST" end return "Warrior", "WARRIOR" end
function UnitGUID(u) return u == "player" and "P-1" or "P-2" end
function GetNormalizedRealmName() return nil end
function GetRealmName() return "" end
function InCombatLockdown() return false end
function GetTime() return 100 end
function UnitFactionGroup(u) return u == "player" and "Alliance" or "Horde" end
function UnitRace(u) return u == "player" and "Gnome" or "Tauren", "x" end
function UnitLevel(u) return 60 end
PVP_RANK_11_0 = "Blood Guard"
function GetInstanceInfo() return curMap, "pvp", 0, "", 0, 0, false, 0 end
Constants = { TraitConsts = { INSPECT_TRAIT_CONFIG_ID = -1 } }
local function nodes(pts) local t, id = {}, 0
  for tab = 1, 3 do for col = 0, 3 do for row = 1, 4 do id = id + 1
    t[id] = { posX = 1020 + (tab - 1) * 4030 + col * 600, ranksPurchased = 0 } end end
    t[(tab - 1) * 16 + 1].ranksPurchased = pts[tab] end
  return t end
local cfg = { [-1] = nodes({ 31, 5, 15 }), [7] = nodes({ 0, 5, 46 }) }
C_ClassTalents = { GetActiveConfigID = function() return 7 end }
C_Traits = { GetConfigInfo = function(id) return cfg[id] and { treeIDs = { 1089 } } end,
  GetTreeNodes = function() local l = {} for i = 1, 48 do l[i] = i end return l end,
  GetNodeInfo = function(id, n) return cfg[id][n] end }
TooltipDataProcessor = { AddTooltipPostCall = function(t, fn) tipHook = fn end }
Enum = { TooltipDataType = { Unit = 2 } }
PVP_RANK_7_1 = "Sergeant"; PVP_RANK_11_1 = "Knight-Lieutenant"; PVP_RANK_10_1 = "Knight"
C_MajorFactions = { GetMajorFactionProgressionInfo = function(id) assert(id == 2800); return { renownLevel = 3 } end }
function CanInspect(u) return true end
function NotifyInspect(u) notified = u end
function GetInspectHonorData() return 1, 2, 3, 4, 5, 6, 7 end
menus = {}
openTags = {}; menuFrame = CreateFrame("Frame","MenuStub")
menuBg = { GetAtlas = function() return "common-dropdown-bg" end, SetPoint = function(_, p, x, y) menuBg.at = p .. x .. "," .. y end }
menuFrame.GetRegions = function() return menuBg end; menuFrame.GetFrameLevel = function() return 5 end
menuFrame.SetClampRectInsets = function(_, l, r, t, b) menuFrame.clamp = b end
Menu = { ModifyMenu = function(tag, fn) menus[tag] = fn end, GetOpenMenuTags = function() return openTags end,
  GetManager = function() return { GetOpenMenu = function() return openTags[1] and menuFrame end, CloseMenus = function() openTags = {} end } end }
UnitPopupManager = { OpenMenu = function(self, which, ctx) openTags = { "MENU_UNIT_" .. which } end }
function hooksecurefunc(t, k, fn) local old = t[k]; t[k] = function(...) old(...); fn(...) end end
UIParent = UIParent or CreateFrame('Frame','UIP'); UIParent.GetHeight = function() return 768 end; UIParent.GetEffectiveScale = function() return 1 end
function GetCursorPosition() return 500, 700 end
C_AddOns = { IsAddOnLoaded = function() return false end, LoadAddOn = function(n) loadedAddon = n end }
sentMessages = {}; lockdown = false
C_ChatInfo = { RegisterAddonMessagePrefix = function() end, InChatMessagingLockdown = function() return lockdown end,
  SendAddonMessage = function(p, m, c) assert(#m <= 255, "message too long"); sentMessages[#sentMessages + 1] = c .. " " .. m; return 0 end }
function IsInGuild() return true end function GetGuildInfo(u) return u == "nameplate1" and "Some Guild" or nil end
function GetCurrentRegion() return 3 end
-- scoreboard
local function sb(name, guid, faction, class, kb, hk, d, honor, dmg, heal, caps, rets)
  return { name = name, guid = guid, faction = faction, classToken = class, killingBlows = kb, honorableKills = hk, deaths = d,
    honorGained = honor, damageDone = dmg, healingDone = heal, stats = { { name = "Flag Captures", pvpStatValue = caps }, { name = "Flag Returns", pvpStatValue = rets } } } end
board = { sb("Er Gnomo", "P-1", 1, "PRIEST", 7, 30, 4, 900, 52000, 3000, 0, 1), sb("Foe Bar", "P-2", 1, "WARRIOR", 12, 40, 3, 1100, 90000, 0, 2, 0),
  sb("Enemy One", "P-3", 0, "ROGUE", 5, 20, 6, 500, 40000, 0, 0, 0), sb("Enemy Two", "P-4", 0, "MAGE", 9, 25, 2, 700, 70000, 0, 0, 0) }
board[3].honorLevel, board[4].honorLevel = 11, 0
Minimap = CreateFrame("Frame", "MinimapStub"); TargetFrame = CreateFrame("Frame","TF"); frames = {}
function GetBattlefieldInstanceRunTime() return 0 end
function GetInventoryItemLink(u, slot) if slot <= 6 then return "item:" .. slot end end
function GetItemInfo(link) local n = tonumber(link:match("%d+")); return (n <= 3 and "Premier Warlord's Thing " or "Plain ") .. n, link, n <= 2 and 4 or 3, 55 + n end
ForeverLevelingBiS_API = { GetTotals = function(line) return { worn = 412.3, best = 430.1 } end, GetSpecLines = function() return { { spec = "shadow" }, { spec = "shadowpvp" } } end }
C_PvP = { GetScoreInfo = function(i) return board[i] end }
function GetNumBattlefieldScores() return #board end
function IsInInstance() return curMap ~= nil, curMap and "pvp" or "none" end
''')
ns = lua.eval('{}')
load = lua.eval('function(src, name) return assert(loadstring(src, name)) end')
for f in ('Benchmarks.lua', 'BGCheck.lua'):
    load(open(D+f).read(), f)("BGCheck", ns)
lua.execute(r'''
local ev = frames[1]._scripts.OnEvent
ev(nil, "ADDON_LOADED", "BGCheck")
ev(nil, "PLAYER_LOGIN")
ev(nil, "PLAYER_ENTERING_WORLD")
for _, fn in ipairs(timers) do fn() end; timers = {}
local function run() local t = timers; timers = {}; for _, fn in ipairs(t) do fn() end end
BGCheckDB.met["P-4"] = { 0, 0, 5, 0 }    -- stored by player id by an older version
function teamTab()    -- reads the addon's own table through its functions
  local function find(fn, want, seen, d) if type(fn) ~= "function" or seen[fn] or d > 9 then return end; seen[fn] = true
    local i = 1; while true do local n, v = debug.getupvalue(fn, i); if not n then break end; if n == want and type(v) == "table" and v.Refresh then return v end
      local r = find(v, want, seen, d + 1); if r then return r end; i = i + 1 end end
  local T = find(SlashCmdList.BGCHECK, "Team", {}, 0); return T and T.tab, T
end
-- battleground 1: a win
curMap = "Warsong Gulch"
ev(nil, "PLAYER_ENTERING_WORLD"); run()
ev(nil, "PVP_MATCH_ACTIVE")
LOOT_ITEM_SELF, LOOT_ITEM_PUSHED_SELF = "You receive loot: %s.", "You receive item: %s."
ev(nil, "CHAT_MSG_LOOT", "Foe Bar receives item: |cffffffff|Hitem:20558::::|h[Warsong Gulch Mark of Honor]|h|rx3.")
ev(nil, "CHAT_MSG_LOOT", "You receive item: |cffffffff|Hitem:20558::::|h[Warsong Gulch Mark of Honor]|h|rx3.")
ev(nil, "CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:118::::|h[Minor Healing Potion]|h|r.")
ev(nil, "CHAT_MSG_LOOT", "Yourself Too receives loot: |cffffffff|Hitem:20558::::|h[Warsong Gulch Mark of Honor]|h|rx3.")
ev(nil, "UPDATE_BATTLEFIELD_SCORE")
ev(nil, "PVP_MATCH_COMPLETE", 1, 605)
curMap = nil
ev(nil, "PLAYER_ENTERING_WORLD"); run()
-- battleground 2: a loss, with different numbers
board[1].killingBlows, board[1].damageDone, board[1].deaths, board[1].honorGained = 3, 30000, 6, 400
curMap = "Warsong Gulch"
ev(nil, "PLAYER_ENTERING_WORLD"); run()
ev(nil, "PVP_MATCH_COMPLETE", 0, 300)
ev(nil, "UPDATE_BATTLEFIELD_SCORE")
for _ = 1, 12 do run() end
curMap = nil
ev(nil, "PLAYER_ENTERING_WORLD"); run()
print("results", BGCheckDB.matches[1].result, BGCheckDB.matches[2].result, "marks", BGCheckDB.matches[2].marks, BGCheckDB.matches[1].marks)
local e = BGCheckDB.met["Foe-Bar"]; assert(e[1] == 1 and e[2] == 1, "with record")
local e3 = BGCheckDB.met["Enemy-One"]; assert(e3[3] == 1 and e3[4] == 1, "against record")
local e4 = BGCheckDB.met["Enemy-Two"]; assert(e4[3] == 6 and e4[4] == 1 and not BGCheckDB.met["P-4"], "old record not moved to the name")
assert(BGCheckDB.names["Enemy One"]:sub(1, 1) == "b" and BGCheckDB.names["Foe Bar"], "names from the scoreboard")
assert(BGCheckDB.matches[1].found[2] == 1 and BGCheckDB.matches[1].found[4] == 2 and BGCheckDB.matches[1].found[3] == 0, "coverage of the match")
for _ = 1, 30 do run() end
local shared = table.concat(sentMessages, "\n")
assert(shared:find("INSTANCE_CHAT b:", 1, true) and shared:find("GUILD b:", 1, true) and shared:find("Enemy Two", 1, true), "names not passed on: " .. shared)
assert(#BGCheckDB.matches == 2 and BGCheckDB.matches[2].marks == 3, "matches")
do    -- the team window: your team first, enemies as soon as the game shows them
  local all = board; board = { all[1], all[2] }
  curMap = "Arathi Basin"; ev(nil, "PLAYER_ENTERING_WORLD"); run(); ev(nil, "UPDATE_BATTLEFIELD_SCORE"); run()
  local T = BGCheckTeamFrame; assert(T and T._shown, "team window did not open")
  assert(teamTab() == "mine", "should start on your team, is " .. tostring(teamTab()))
  board = all; ev(nil, "UPDATE_BATTLEFIELD_SCORE"); run(); assert(teamTab() == "enemy", "should show the enemies when they appear")
  local _, team = teamTab(); local rank, verdict = {}, {}
  for _, row in ipairs(team.rows) do if row.entry then rank[row.entry.name], verdict[row.entry.name] = row.cells.rank._text, row.cells.verdict._text end end
  assert(rank["Enemy One"] == "|TInterface\\PvPRankBadges\\PvPRank11:12:12|t 11" and rank["Enemy Two"] == "-" and verdict["Enemy One"] == "No data", "rank of enemies: " .. tostring(rank["Enemy One"]))
  curMap = nil; ev(nil, "PLAYER_ENTERING_WORLD"); run()
end
hasTarget = true
assert(next(menus)==nil, "menu still touched")
ev(nil,"PLAYER_TARGET_CHANGED")
assert(BGCheckTargetButton == nil, "icon still there")
UnitPopupManager:OpenMenu("PET", { unit = "pet" }); assert(not BGCheckMenuEntry or not BGCheckMenuEntry._shown, "shown for a pet")
UnitPopupManager:OpenMenu("FRIEND", { name = "Foe" }); assert(not BGCheckMenuEntry or not BGCheckMenuEntry._shown, "shown without a unit")
UnitPopupManager:OpenMenu("ENEMY_PLAYER", { unit = "target" }); assert(BGCheckMenuEntry._shown, "entry missing for enemy")
assert(menuBg.at == "BOTTOMRIGHT10,-23" and menuFrame.clamp == -20, "menu not stretched")
BGCheckMenuEntry._scripts.OnUpdate(BGCheckMenuEntry, 1); assert(BGCheckMenuEntry._shown, "entry vanished while open")
openTags = {}; BGCheckMenuEntry._scripts.OnUpdate(BGCheckMenuEntry, 1); assert(not BGCheckMenuEntry._shown, "entry stayed after close")
BGCheckMenuEntry._scripts.OnHide(BGCheckMenuEntry); assert(menuFrame.clamp == 0, "clamp not reset")
UnitPopupManager:OpenMenu("PLAYER", { unit = "target" }); compareUnit = nil
BGCheckMenuEntry._scripts.OnMouseDown(BGCheckMenuEntry, "LeftButton")
assert(compareUnit == "target" and not BGCheckMenuEntry._shown and #openTags == 0, "click failed")
print("menu ok")
-- enemies known only by name, from the optional data addon
assert(loadedAddon == "BGCheck_Data", "the data addon of the region was not asked for")
local function lists(age) return { us = { v = 2, date = "x", time = time(), data = { wr = "\nWrong Region|(`\n" } },
  eu = { v = 2, date = "2026-12-27", time = time() - age * 86400, data = {
  en = "\nEnemy One|(`!(#I?aSnta?5+?5a?mja5'%S:aSjI`I$#+&IcjI(\"#!!?5{<t`?\nEnemy Two|*`!!#I?5nt`5!!!!!!!!!p!\n",
  ["\195\134"] = "\nÆnemy Big|!`!/!{&`uS~\"D`~+$H~x++_`!!!!&\"!z~~-x'{!!}~~~!!!\n" } } } end
BGCheckPublicStats = lists(31); SlashCmdList.BGCHECK("enemy one"); assert(not (BGCheckDB.players["Enemy-One"] or {}).s, "lists older than 30 days were used")
do      -- a word at login when the lists get old
  local said, real, wait = {}, print, C_Timer.After
  print = function(...) said[#said + 1] = tostring((...)) end
  C_Timer.After = function(t, fn) if t == 15 then fn() end end
  for _, age in ipairs({ 31, 9, 3 }) do BGCheckPublicStats = lists(age); ev(nil, "PLAYER_LOGIN") end
  print, C_Timer.After = real, wait
  assert(#said == 2 and said[1]:find("too old to use") and said[2]:find("9 days old"), "age of the lists: " .. table.concat(said, "/"))
end
BGCheckPublicStats = lists(1)
SlashCmdList.BGCHECK("ænemy big")
SlashCmdList.BGCHECK("enemy one")
local r = BGCheckDB.players["Enemy-One"]
assert(r and r.s.wsg.w == 30 and r.s.av.o[2] == 2 and r.s.di.d == 40 and r.s.all.pg == 130 and r.s.dw == 30 and r.s.hk == 5000 and r.s.ab.o[2] == 4 and r.s.di.o[3] == 2 and r.s.pot == 90 and r.spec == "Combat" and r.rankNum == 7, "public record wrong")
assert(r.faction == "Alliance" and r.class == "ROGUE")
SlashCmdList.BGCHECK("Ænemy big")
local x = BGCheckDB.players["Ænemy-Big"]
assert(x and x.s.wsg.d == 700000 and x.s.wsg.hk == 99999 and x.s.all.g == 3005 and x.s.all.w == 2001 and x.s.dl == 2489 and x.s.hk == 123456 and x.s.pot == 2490 and x.s.band == 18690 and x.faction == "Horde" and not x.spec, "big numbers wrong")
BGCheckDB.players["Ænemy-Big"] = nil
local h = (function() SlashCmdList.BGCHECK("enemy two"); return BGCheckDB.players["Enemy-Two"] end)()
assert(h.spec == "Holy" and h.publicHealer == true and h.s.ab.g == 0 and h.s.wsg.w == 30 and h.s.all.g == 40, "healer record wrong")
BGCheckDB.players["Enemy-Two"] = nil
-- the newer of two readings counts: more battlegrounds means newer
local mine = { name = "Enemy One", class = "ROGUE", faction = "Alliance", t = time(), s = { all = { g = 100, pg = 100, w = 1, kb = 1, hk = 1, d = 1 }, wsg = { g = 1, w = 0, kb = 0, hk = 0, d = 0, o = {} }, epics = 9, dw = 1, dl = 1, hk = 5 } }
BGCheckDB.players["Enemy-One"] = mine; SlashCmdList.BGCHECK("enemy one")
assert(mine.s.all.g == 130 and mine.s.epics == 9 and mine.s.wsg.w == 30 and mine.t < time() - 3600, "older reading kept")
mine.s.all.g = 131; mine.s.wsg.w = 31; SlashCmdList.BGCHECK("enemy one"); assert(mine.s.wsg.w == 31, "newer reading overwritten")
BGCheckDB.players["Enemy-One"] = nil
-- mouseover in a fight: nobody can be read, the lists still answer; a name that is not loaded yet is nobody
do
  local name, combat = UnitName, InCombatLockdown
  UnitName = function(u) if u == "player" then return "Er", "Gnomo" end return "Enemy", "One" end
  InCombatLockdown = function() return true end
  tips = {}; tipHook(GameTooltip); assert(table.concat(tips, " "):find("BG"), "no tooltip from the lists")
  assert(not BGCheckDB.players["Enemy-One"], "a glance stored a record")
  UNKNOWNOBJECT = "Unknown"; UnitName = function(u) if u == "player" then return "Er", "Gnomo" end return "Unknown" end; InCombatLockdown = combat
  tips = {}; tipHook(GameTooltip); assert(#tips == 0 and not BGCheckDB.players["Unknown-"], "a player without a name")
  UnitName = name
end
-- names: around you, heard from others, not when already listed or switched off
ev(nil, "NAME_PLATE_UNIT_ADDED", "nameplate1"); assert(BGCheckDB.guilds["Some Guild"], "guild name not noted")
ev(nil, "CHAT_MSG_ADDON", "BGCHECK", "b:New Person;Enemy One;Bad|Name;One"); assert(BGCheckDB.names["New Person"] and not BGCheckDB.names["Bad|Name"] and not BGCheckDB.names["One"], "heard names")
ev(nil, "CHAT_MSG_CHANNEL", "WTS Not Me", "Trade Guy"); ev(nil, "CHAT_MSG_YELL", "help", "Loud-Person"); ev(nil, "CHAT_MSG_SAY", "hi", "Enemy One"); ev(nil, "CHAT_MSG_SAY", "hi", nil)
assert(BGCheckDB.names["Trade Guy"] and BGCheckDB.names["Loud Person"] and BGCheckDB.names["Enemy One"]:sub(1, 1) == "b" and not BGCheckDB.names["Not Me"], "names from the chat")
ev(nil, "CHAT_MSG_ADDON", "OTHER", "b:Not Ours"); assert(not BGCheckDB.names["Not Ours"])
SlashCmdList.BGCHECK("share"); ev(nil, "CHAT_MSG_ADDON", "BGCHECK", "b:Too Late"); assert(not BGCheckDB.names["Too Late"], "still collecting when off"); SlashCmdList.BGCHECK("share")
print("public ok")
ev(nil, "INSPECT_ACHIEVEMENT_READY", "P-2")
assert(notified == "target", "no inspect started for the rank")
ev(nil, "INSPECT_READY", "P-2")
ev(nil, "INSPECT_HONOR_UPDATE")
SlashCmdList.BGCHECK("ids")
local function dump(tag)
  print("== " .. tag)
  for _, f in ipairs(frames) do end
end
-- find widgets through the frame tree is not possible with stubs; expose via debug upvalue
local i = 1
while true do
  local n, v = debug.getupvalue(SlashCmdList.BGCHECK, i)
  if not n then break end
  if n == "UI" then UIX = v end
  i = i + 1
end
function show(tag)
  print("== " .. tag .. "  width=" .. tostring(UIX.frame._w))
  print("name:", UIX.name._text, "| who:", UIX.who._text, "| verdict:", UIX.verdict._text, UIX.verdict._color)
  for _, k in ipairs({"wsg","ab","av","di","all"}) do
    local r = UIX.rows[k]
    local t = { r.map._text }
    for _, c in ipairs({"w","l","pct","kb","hk","kd","obj"}) do t[#t+1] = r.cells[c]._text .. "[" .. tostring(r.cells[c]._color) .. "]" end
    t[#t+1] = r.role._text
    print(table.concat(t, " | "))
  end
  for _, k in ipairs({"rank","hk","duels","duelPct"}) do print(k, UIX.info[k].value._text) end
  for _, k in ipairs({"advice","impact","style","duel","maps","gear","pots"}) do print("  " .. k, UIX.ins[k].value._text, UIX.ins[k].value._color) end
  print("history:", UIX.history._text, "note shown:", UIX.compareNote._shown)
  print("status:", UIX.status._text)
end
for i = 1, 60 do local n, v = debug.getupvalue(SlashCmdList.BGCHECK, i); if n == "Recap" then RX = v elseif n == "Team" then TX = v end end
print("== recap:", RX.map._text, "|", RX.result._text)
for _, k in ipairs({"damage","healing","kb","hk","deaths","honor"}) do print("  " .. k, RX.rows[k].value._text, RX.rows[k].avg._text, RX.rows[k].trend._text) end
print("  role:", RX.role._text, "| place:", RX.place._text, "| marks:", RX.marks._text, "| streak:", RX.streak._text, "| note:", RX.note._text)
SlashCmdList.BGCHECK("recap")
show("target")
-- team overview inside a battleground
curMap = "Warsong Gulch"
ev(nil, "PLAYER_ENTERING_WORLD"); run()
ev(nil, "UPDATE_BATTLEFIELD_SCORE")
frames[1]._scripts.OnUpdate(nil, 2)
local function team(tag)
  print("== team " .. tag .. ":", TX.title._text, "| status:", TX.status._text, "| you row shown:", TX.youRow.frame._shown)
  print("   head:", TX.head.cells.met._text, TX.head.cells.metPct._text)
  for i = 1, 3 do local r = TX.rows[i]; if r.frame._shown then local t = { r.name._text }
    for _, k in ipairs({"verdict","g","pct","kb","hk","kd","obj","role","met","metPct"}) do t[#t+1] = tostring(r.cells[k]._text) end
    print("   " .. table.concat(t, " | ")) end end
end
team("enemy")
TX.tabs.mine._scripts.OnClick(); team("mine")

curMap = nil
ev(nil, "PLAYER_ENTERING_WORLD"); run()
-- panel follows the target while open
ev(nil, "PLAYER_TARGET_CHANGED")
hasTarget = false
SlashCmdList.BGCHECK("Foe Bar"); print("by name:", UIX.name._text, UIX.who._text)
SlashCmdList.BGCHECK("nobody here")
hasTarget = true
-- toggle vs you
UIX.compare._scripts.OnClick(UIX.compare)
show("vs you")
-- tooltips
tips = {}
for _, f in ipairs(frames) do if f.key == "wsg" then f._scripts.OnEnter(f) end end
for _, f in ipairs(frames) do if rawget(f, "roleKey") then f._scripts.OnEnter(f) end end
for _, f in ipairs(frames) do if f._scripts.OnEnter and rawget(f, "key") == nil and f._kind == "Frame" then f._scripts.OnEnter(f) end end
print(table.concat(tips, "\n"))
tips = {}
tipHook(GameTooltip)
curMap = "Warsong Gulch"; tipHook(GameTooltip); curMap = nil
print("== tooltip"); print(table.concat(tips, "\n"))
hasTarget = false
SlashCmdList.BGCHECK(""); SlashCmdList.BGCHECK("")
show("self")
for _, fn in ipairs(timers) do fn() end
print("done")
''')
