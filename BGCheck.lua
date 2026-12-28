-- BG Check: a background check on battleground players. Is this player
-- worth inviting, and how do they play? Reads the lifetime Statistics the
-- game exposes for other players (the same data as Compare Achievements),
-- turns them into per-game numbers, rates them against the class references
-- in Benchmarks.lua, shows both teams of the battleground you are in, and
-- recaps each battleground you finish.

local ADDON, ns = ...
local MED = ns.MED or {}
local DUEL = ns.DUEL or { 43, 50, 57, 72 }

-- Objective thresholds are per game and mark roughly the top 15% of players
-- for that objective; Benchmarks.lua has the current ones.
local MAPS = {
	{ key = "wsg", short = "WSG", name = "Warsong Gulch", idP = 52, idW = 105, instance = 489, obj = {
		{ stat = "flags captured",  label = "Flags captured",  role = "Flag carrier", thr = 0.42 },
		{ stat = "flags returned",  label = "Flags returned",  role = "Defender",     thr = 0.61 } } },
	{ key = "ab", short = "AB", name = "Arathi Basin", idP = 55, idW = 51, instance = 529, obj = {
		{ stat = "bases assaulted", label = "Bases assaulted", role = "Base capper",  thr = 0.95 },
		{ stat = "bases defended",  label = "Bases defended",  role = "Defender",     thr = 0.13 } } },
	{ key = "av", short = "AV", name = "Alterac Valley", idP = 53, idW = 49, instance = 30, obj = {
		{ stat = "towers captured", label = "Towers captured", role = "Base capper",  thr = 0.23 },
		{ stat = "towers defended", label = "Towers defended", role = "Defender",     thr = 0.07 } } },
	{ key = "di", short = "DI", name = "Darkspear Islands", obj = {
		{ stat = "flags captured",  label = "Flags captured",  role = "Flag carrier", thr = 0.55 },
		{ stat = "bases assaulted", label = "Bases assaulted", role = "Base capper",  thr = 0.75 },
		{ stat = "bases defended",  label = "Bases defended",  role = "Defender",     thr = 0.10 } } },
}
local MAP_BY_KEY = {}
for _, m in ipairs(MAPS) do
	MAP_BY_KEY[m.key] = m
	for i, thr in ipairs(ns.ROLE and ns.ROLE[m.key] or {}) do
		if thr and m.obj[i] then m.obj[i].thr = thr end
	end
end
local TOTAL = { key = "all", name = "Total" }

-- Statistics outside the per-map set. id is the game's statistic ID, used
-- when the English name is not found (other client languages).
local GLOBAL = {
	played    = { name = "Battlegrounds played", id = 839 },
	won       = { name = "Battlegrounds won", id = 840 },
	hk        = { name = "Total Honorable Kills", id = 588 },
	dmg       = { name = "Total damage done" },
	heal      = { name = "Total healing done" },
	dw        = { find = { "duel", "won" }, id = 319 },
	dl        = { find = { "duel", "lost" }, id = 320 },
	pot       = { name = "Health potions consumed", id = 345 },
	stone     = { name = "Healthstones used" },
	band      = { name = "Bandages used", id = 344 },
	epicSlots = { name = "Equipped epic items in item slots" },
	epics     = { name = "Epic items acquired", id = 342 },
}
local RAID_END_BOSSES = { 1098, 63580, 63581 }    -- statistic IDs of the raids' last bosses

local MIN_GAMES_TOTAL = 20   -- below this the verdict is "New"
local MIN_GAMES_MAP = 10     -- below this a map row is not rated
local MIN_OBJ_COUNT = 3      -- objectives needed before a role is named
local PVP_SET_SIZE = 8       -- armor slots in the epic PvP set
local MIN_DUELS = 20         -- duels needed before the 1v1 line says anything
local STALE = 12 * 3600      -- seconds before a stored reading is refreshed on mouseover
local MAX_PLAYERS = 4000     -- stored players before the oldest are dropped

local GREEN = { 0.1, 1, 0.1 }
local RED = { 1, 0.1, 0.1 }
local WHITE = { 1, 1, 1 }
local GOLD = { 1, 0.82, 0 }
local GRAY = { 0.5, 0.5, 0.5 }
-- Colour codes for your own numbers in Compare mode
local MINE_BETTER, MINE_WORSE, MINE_EVEN = "ff1f9a1f", "ffb22222", "ff808080"

-- The three talent trees of each class, in the game's order, and which of
-- them heal.
local TREES = {
	WARRIOR = { "Arms", "Fury", "Protection" },
	PALADIN = { "Holy", "Protection", "Retribution" },
	HUNTER  = { "Beast Mastery", "Marksmanship", "Survival" },
	ROGUE   = { "Assassination", "Combat", "Subtlety" },
	PRIEST  = { "Discipline", "Holy", "Shadow" },
	SHAMAN  = { "Elemental", "Enhancement", "Restoration" },
	MAGE    = { "Arcane", "Fire", "Frost" },
	WARLOCK = { "Affliction", "Demonology", "Destruction" },
	DRUID   = { "Balance", "Feral", "Restoration" },
}
local HEAL_TREE = {
	PRIEST = { true, true, false }, PALADIN = { true, false, false },
	SHAMAN = { false, false, true }, DRUID = { false, false, true },
}

local db
local pending
local current       -- key of the player on screen
local myKey
local UI = {}
local Team, Recap = {}, {}    -- team overview and recap card, filled in further down

------------------------------------------------------------------------
-- Statistic IDs
------------------------------------------------------------------------

local resolved = false
local missing = {}
local raidIDs = {}

local function ValidID(id)
	if not id then return nil end
	local ok, rid = pcall(GetAchievementInfo, id)
	return ok and rid and id or nil
end

local function ResolveIDs()
	if resolved then return end
	resolved = true

	local byName, names = {}, {}
	local cats = GetStatisticsCategoryList and GetStatisticsCategoryList() or {}
	for _, cat in ipairs(cats) do
		local n = GetCategoryNumAchievements(cat) or 0
		for i = 1, n do
			local ok, id, name = pcall(GetAchievementInfo, cat, i)
			if ok and id and type(name) == "string" then
				local lower = name:lower()
				byName[lower] = id
				names[#names + 1] = lower
			end
		end
	end

	local function exact(name, id)
		local found = byName[name:lower()] or ValidID(id)
		if not found then missing[#missing + 1] = name end
		return found
	end
	local function containing(words, id)
		for _, n in ipairs(names) do
			local all = true
			for _, w in ipairs(words) do
				if not n:find(w, 1, true) then all = false break end
			end
			if all then return byName[n] end
		end
		local found = ValidID(id)
		if not found then missing[#missing + 1] = table.concat(words, " ") end
		return found
	end

	for _, m in ipairs(MAPS) do
		m.sP = exact(m.name .. " battles", m.idP)
		m.sW = exact(m.name .. " victories", m.idW)
		m.sD = exact("Deaths in " .. m.name)
		m.sKB = exact(m.name .. " Killing Blows")
		m.sHK = exact(m.name .. " Honorable Kills")
		for _, o in ipairs(m.obj) do
			o.id = exact(m.name .. " " .. o.stat)
		end
	end
	for _, g in pairs(GLOBAL) do
		if g.name then g.sid = exact(g.name, g.id) else g.sid = containing(g.find, g.id) end
	end
	for _, id in ipairs(RAID_END_BOSSES) do
		if ValidID(id) then raidIDs[#raidIDs + 1] = id end
	end
end

local function ParseNum(v)
	if type(v) == "number" then return v end
	if type(v) ~= "string" then return nil end
	local digits = v:gsub("%D", "")
	return tonumber(digits)
end

local function ReadStat(getter, id)
	if not id then return nil end
	local ok, v = pcall(function() return ParseNum(getter(id)) end)
	return ok and v or nil
end

-- Returns the stats table, or nil when the game returned nothing at all.
-- Per map and for "all": g games, w wins, d deaths, kb killing blows,
-- hk honorable kills, o objective counts, objN their sum. "all" also has
-- pg, the games the per-game numbers are divided by.
local function ReadAll(getter)
	local any = false
	local function rd(id)
		local v = ReadStat(getter, id)
		if v then any = true end
		return v
	end
	-- A statistic the client has but the player has no value for counts as 0.
	local function rdz(id)
		if not id then return nil end
		return rd(id) or 0
	end

	local s = {}
	local sum = { g = 0, w = 0, d = 0, kb = 0, hk = 0, objN = 0 }
	local has = {}
	for _, m in ipairs(MAPS) do
		local st = { g = rd(m.sP) or 0, w = rd(m.sW) or 0, o = {} }
		if st.w > st.g then st.g = st.w end
		st.d, st.kb, st.hk = rdz(m.sD), rdz(m.sKB), rdz(m.sHK)
		for i, o in ipairs(m.obj) do
			if o.id then
				st.o[i] = rd(o.id) or 0
				st.objN = (st.objN or 0) + st.o[i]
			end
		end
		s[m.key] = st
		sum.g, sum.w = sum.g + st.g, sum.w + st.w
		for _, f in ipairs({ "d", "kb", "hk", "objN" }) do
			if st[f] then
				sum[f] = sum[f] + st[f]
				has[f] = true
			end
		end
	end

	local tg, tw = rd(GLOBAL.played.sid), rd(GLOBAL.won.sid)
	if not tg or tg < sum.g then tg = sum.g end
	if not tw or tw < sum.w then tw = sum.w end
	s.all = {
		g = tg, w = tw, pg = sum.g,
		d = has.d and sum.d or nil,
		kb = has.kb and sum.kb or nil,
		hk = has.hk and sum.hk or nil,
		objN = has.objN and sum.objN or nil,
	}
	if s.all.pg >= MIN_GAMES_MAP and s.all.kb == 0 and s.all.hk == 0 then
		for _, m in ipairs(MAPS) do s[m.key].kb, s[m.key].hk, s[m.key].d = nil, nil, nil end
		s.all.kb, s.all.hk, s.all.d = nil, nil, nil
	end
	s.hk = rdz(GLOBAL.hk.sid)
	s.dw, s.dl = rdz(GLOBAL.dw.sid), rdz(GLOBAL.dl.sid)
	s.dmg, s.heal = rdz(GLOBAL.dmg.sid), rdz(GLOBAL.heal.sid)
	s.pot, s.stone, s.band = rdz(GLOBAL.pot.sid), rdz(GLOBAL.stone.sid), rdz(GLOBAL.band.sid)
	s.epicSlots, s.epics = rdz(GLOBAL.epicSlots.sid), rdz(GLOBAL.epics.sid)
	if #raidIDs > 0 then
		s.raid = 0
		for _, id in ipairs(raidIDs) do s.raid = s.raid + (rd(id) or 0) end
	end

	if not any then return nil end
	return s
end

------------------------------------------------------------------------
-- Formatting
------------------------------------------------------------------------

local function Int(v)
	if not v then return "-" end
	if BreakUpLargeNumbers then return BreakUpLargeNumbers(v) end
	return tostring(v)
end

local function Num(v)
	if not v then return "-" end
	if v >= 100 then return ("%d"):format(math.floor(v + 0.5)) end
	return ("%.1f"):format(v)
end

local function Small(v)
	if not v then return "-" end
	if v < 1 then return ("%.2f"):format(v) end
	return ("%.1f"):format(v)
end

local function Pct(v)
	if not v then return "-" end
	return ("%d%%"):format(math.floor(v + 0.5))
end

local function Colored(text, c)
	return ("|cff%02x%02x%02x%s|r"):format(math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), text)
end

-- Colour code for your value: better, worse or level with theirs.
local function Mine(theirs, mine, lowerIsBetter)
	if not theirs or not mine or theirs == mine then return MINE_EVEN end
	local better = mine > theirs
	if lowerIsBetter then better = not better end
	return better and MINE_BETTER or MINE_WORSE
end

local function WithMine(text, mineText, code)
	if not mineText then return text end
	return text .. " |c" .. (code or MINE_EVEN) .. "(" .. mineText .. ")|r"
end

local function Record(w, l)
	if w + l == 0 then return "-" end
	return ("%d - %d   %s"):format(w, l, Pct(w / (w + l) * 100))
end

------------------------------------------------------------------------
-- Derived numbers, roles, verdict
------------------------------------------------------------------------

local function Metrics(st)
	if not st then return nil end
	local m = { g = st.g, w = st.w, l = st.g - st.w }
	local pg = st.pg or st.g
	if st.g > 0 then m.win = st.w / st.g * 100 end
	if pg > 0 then
		if st.kb then m.kbg = st.kb / pg end
		if st.hk then m.hkg = st.hk / pg end
		if st.d then m.dg = st.d / pg end
		if st.kb and st.d then m.kd = st.kb / math.max(st.d, 1) end
		if st.objN then m.objg = st.objN / pg end
		if st.kb and st.hk and st.hk > 0 then m.fin = st.kb / st.hk * 100 end
	end
	return m
end

-- Who someone is compared with: "Horde|WARLOCK", healers "Horde|PRIEST+".
-- Win rates differ far too much between the factions (EU Horde win about 75%
-- of Arathi Basin, EU Alliance about 27%) to rate everyone against one median.
local function BaseKind(rec)
	local faction = rec.faction
	if faction ~= "Horde" and faction ~= "Alliance" then
		faction = UnitFactionGroup and UnitFactionGroup("player") or "Horde"
	end
	return faction .. "|" .. (rec.class or "ANY")
end

local IsHealer
local function Kind(rec)
	return BaseKind(rec) .. (IsHealer(rec) and "+" or "")
end

local benchCache = {}
local function Bench(kind)
	if benchCache[kind] then return benchCache[kind] end
	local faction, class, heals = kind:match("^(%a+)|(%a+)(%+?)$")
	local region = GetCurrentRegion and GetCurrentRegion() == 1 and "US" or "EU"
	local t = MED[region .. (faction or "")] or MED["EU" .. (faction or "")] or MED.EUHorde or {}
	local out = t[(class or "ANY") .. (heals or "")] or t[class or "ANY"] or t.ANY or {}
	benchCache[kind] = out
	return out
end

-- class is a Kind; key is a map key, "all", or a reference table made by MixRef.
local function Ref(class, key, metric)
	if type(key) == "table" then return key[metric] end
	local b = Bench(class)[key]
	return b and b[metric]
end

-- 2 top quarter, 1 above median, 0 below median, -1 bottom quarter.
local function Rate(class, key, metric, v, lowerIsBetter)
	local b = Ref(class, key, metric)
	if not b or not v then return nil end
	if lowerIsBetter then
		if v <= b[1] then return 2 elseif v <= b[2] then return 1 elseif v > b[3] then return -1 end
		return 0
	end
	if v >= b[3] then return 2 elseif v >= b[2] then return 1 elseif v < b[1] then return -1 end
	return 0
end

-- The reference for a player's totals, matched to the maps they play: Alterac
-- Valley gives about 20 honorable kills per game and Arathi Basin almost 50,
-- so one all-maps median would punish or flatter people for their map choice.
local function MixRef(s, class)
	local out, games = {}, 0
	for _, mp in ipairs(MAPS) do games = games + (s[mp.key] and s[mp.key].g or 0) end
	if games == 0 then return "all" end
	for _, metric in ipairs({ "kbg", "hkg", "dg", "kd", "win" }) do
		local sum, weight = { 0, 0, 0 }, 0
		for _, mp in ipairs(MAPS) do
			local g = s[mp.key] and s[mp.key].g or 0
			local b = Ref(class, mp.key, metric)
			if g > 0 and b then
				local w = g
				-- total kills per death is weighted by deaths, not by games
				if metric == "kd" then w = g * Ref(class, mp.key, "dg")[2] end
				for i = 1, 3 do sum[i] = sum[i] + w * b[i] end
				weight = weight + w
			end
		end
		if weight > 0 then out[metric] = { sum[1] / weight, sum[2] / weight, sum[3] / weight } end
	end
	-- share of kills that are killing blows, scaled to the same maps
	local fin, kb, hk = Ref(class, "all", "fin"), Ref(class, "all", "kbg"), Ref(class, "all", "hkg")
	if fin and kb and hk and out.kbg and out.hkg then
		local k = (out.kbg[2] / out.hkg[2]) / (kb[2] / hk[2])
		out.fin = { fin[1] * k, fin[2] * k, fin[3] * k }
	end
	return out
end

-- A healer by talents when they are known, else by lifetime healing against
-- lifetime damage; but not someone who kills like the damage dealers do.
local healerCache = setmetatable({}, { __mode = "k" })
function IsHealer(rec)
	local s = rec.s
	local heals = rec.class and HEAL_TREE[rec.class]
	if not heals or not s then return false end
	local c = healerCache[rec]
	if c and c[1] == s and c[2] == rec.specIndex and c[3] == rec.publicHealer and c[4] == (s.all and s.all.g) then return c[5] end
	local healer
	local m = Metrics(s.all)
	local r = m and m.g >= MIN_GAMES_TOTAL and Rate(BaseKind(rec), MixRef(s, BaseKind(rec)), "kbg", m.kbg)
	if rec.specIndex then
		healer = heals[rec.specIndex]
	elseif rec.publicHealer ~= nil then
		healer = rec.publicHealer
	elseif rec.public then
		healer = r == -1    -- spec unknown: hardly any kills is the best sign
	elseif s.heal and s.dmg then
		-- Lifetime damage includes levelling, so with very few kills a smaller
		-- share of healing is enough.
		healer = s.heal > s.dmg or (r == -1 and s.heal > s.dmg * 0.5)
	end
	healer = healer and not (r and r >= 1) or false
	healerCache[rec] = { s, rec.specIndex, rec.publicHealer, s.all and s.all.g, healer }
	return healer
end

-- What they do on a map: an objective role when one stands out, else
-- Fighter (kills above the class median), Support (a healer who is in the
-- fights) or Passive (bottom quarter for kills and for kill participation).
local function MapRole(m, st, class, healer)
	if not st or st.g < MIN_GAMES_MAP then
		return "N/A", ("%d of %d games"):format(st and st.g or 0, MIN_GAMES_MAP)
	end
	local best, bestRatio, bestIndex = nil, 1, nil
	for i, o in ipairs(m.obj) do
		local n = st.o and st.o[i]
		if n and n >= MIN_OBJ_COUNT then
			local ratio = (n / st.g) / o.thr
			if ratio >= bestRatio then best, bestRatio, bestIndex = o.role, ratio, i end
		end
	end
	if best then
		local o, n = m.obj[bestIndex], st.o[bestIndex]
		return best, ("%s %s per game"):format(o.label, Small(n / st.g))
	end
	local mt = Metrics(st)
	local rk = Rate(class, m.key, "kbg", mt.kbg)
	local rh = Rate(class, m.key, "hkg", mt.hkg)
	local bk, bh = Ref(class, m.key, "kbg"), Ref(class, m.key, "hkg")
	if healer then
		if rh and rh >= 1 then
			return "Support", "Healer, in the fights"
		end
		if rh == -1 then
			return "Passive", "Healer, rarely in the fights"
		end
	else
		if rk and rk >= 1 then
			return "Fighter", "Kills above median"
		end
		if rk == -1 and rh == -1 then
			return "Passive", "Few kills, rarely in the fights"
		end
	end
	return "N/A", "Nothing stands out"
end

local VERDICT_DPS = {
	{ "kbg", "KB/g" }, { "kd", "K/D" },
	{ "hkg", "HK/g" }, { "win", "Win %" },
}
local VERDICT_HEALER = {
	{ "hkg", "HK/g" }, { "dg", "Deaths/g", true }, { "win", "Win %" },
}

local VERDICT_TEXT = {
	Carry   = "Top of their class",
	Solid   = "Above their class",
	Average = "Middle of their class",
	Weak    = "Below their class",
	New     = "Too few games",
}

local function Verdict(s, class, healer, level)
	local m = Metrics(s.all)
	if not m or m.g < MIN_GAMES_TOTAL then
		return { text = "New", color = GRAY, lines = {}, desc = VERDICT_TEXT.New,
			why = ("%d of %d games"):format(m and m.g or 0, MIN_GAMES_TOTAL) }
	end
	local ref = MixRef(s, class)
	local list = healer and VERDICT_HEALER or VERDICT_DPS
	local points, count, above, top, lines = 0, 0, 0, 0, {}
	for _, item in ipairs(list) do
		local key, label, lower = item[1], item[2], item[3]
		local v = m[key]
		local r = Rate(class, ref, key, v, lower)
		if r then
			points, count = points + r, count + 1
			if r >= 1 then above = above + 1 end
			if r == 2 then top = top + 1 end
			local b = Ref(class, ref, key)
			lines[#lines + 1] = { label = label, value = v, median = b[2], rate = r }
		end
	end
	if count < 2 then
		return { text = "Unknown", color = GRAY, lines = {}, desc = "No kill data" }
	end
	local ratio = points / (2 * count)
	local v = { lines = lines, healer = healer }
	if ratio >= (healer and 0.83 or 0.87) then v.text, v.color = "Carry", GREEN
	elseif ratio >= 0.5 then v.text, v.color = "Solid", GOLD
	elseif ratio >= 0 then v.text, v.color = "Average", WHITE
	else v.text, v.color = "Weak", RED end
	v.desc = VERDICT_TEXT[v.text]
	if type(level) == "number" and level > 0 and level < 60 then
		v.note = "Rough: under level 60"
	elseif m.g < 40 then
		v.rough, v.note = ("%d games"):format(m.g), "Rough: few games"
	end
	return v
end

------------------------------------------------------------------------
-- Insights: what the numbers say about how they play
------------------------------------------------------------------------

local Insights, DuelPct
do    -- helpers below stay local to this block (Lua allows 200 locals per file)

-- Average rating of someone's own numbers (win rate left out), -1 to 2.
local function OwnScore(m, class, key, healer)
	local sum, n = 0, 0
	for _, k in ipairs(healer and { { "hkg" }, { "dg", true } } or { { "kbg" }, { "kd" }, { "hkg" } }) do
		local r = Rate(class, key, k[1], m[k[1]], k[2])
		if r then sum, n = sum + r, n + 1 end
	end
	return n > 0 and sum / n or nil
end

-- The objective role someone has in at least half of their battlegrounds.
-- Kills say little about a flag carrier or a defender.
local function ObjectiveRole(s, class, healer)
	local games, total = {}, 0
	for _, mp in ipairs(MAPS) do
		local st = s[mp.key]
		if st and st.g > 0 then
			total = total + st.g
			local role = MapRole(mp, st, class, healer)
			for _, o in ipairs(mp.obj) do
				if o.role == role then games[role] = (games[role] or 0) + st.g break end
			end
		end
	end
	local sum, best = 0, nil
	for role, g in pairs(games) do
		sum = sum + g
		if not best or g > games[best] or (g == games[best] and role < best) then best = role end
	end
	return total > 0 and sum / total >= 0.5 and best or nil
end

-- Own numbers against win rate: who drives wins and who is carried.
local function Impact(m, class, healer, s, ref)
	local avg = OwnScore(m, class, ref, healer)
	local rw = Rate(class, ref, "win", m.win)
	if not avg or not rw then return nil end
	local high, low = avg >= 1.3, avg <= 0
	local I = {}

	-- Maps they win far more than their class does while their own numbers
	-- there are low. Two such maps with 30+ games count as carried even when
	-- a bad map hides it in the total.
	local topMaps, topGames = {}, 0
	for _, mp in ipairs(MAPS) do
		local st = s[mp.key]
		if st and st.g >= MIN_GAMES_MAP then
			local mt = Metrics(st)
			local own = OwnScore(mt, class, mp.key, healer)
			if own and own <= 0 and Rate(class, mp.key, "win", mt.win) == 2 then
				topMaps[#topMaps + 1] = ("%s %s"):format(mp.short, Pct(mt.win))
				topGames = topGames + st.g
			end
		end
	end
	local objective = low and ObjectiveRole(s, class, healer)
	if objective then
		I.objective = objective
		if rw >= 1 then
			I.text, I.color = "Wins by objectives", GREEN
		else
			I.text, I.color = "Objectives, few wins", GOLD
		end
		I.why = "Mostly " .. objective:lower()
	elseif low and (rw == 2 or (rw >= 0 and #topMaps >= 2 and topGames >= 30)) then
		I.text, I.color = "Carried by teams", RED
		I.why = #topMaps > 0 and ("Low numbers, but wins: " .. table.concat(topMaps, ", ")) or "High win %, low numbers"
	elseif high and rw >= 1 then
		I.text, I.color = "Drives wins", GREEN
		I.why = "High win %, strong numbers"
	elseif high then
		I.text, I.color = "Better than win rate", GREEN
		I.why = "Strong numbers, low win %"
	elseif low and rw == 1 then
		I.text, I.color = "Wins on low numbers", GOLD
		I.why = "Good win %, low numbers"
	elseif low then
		I.text, I.color = "Struggles", RED
		I.why = "Low win %, low numbers"
	elseif rw == 2 then
		I.text, I.color = "Wins a lot", GREEN
		I.why = "High win %, average numbers"
	elseif rw == -1 then
		I.text, I.color = "Loses a lot", RED
		I.why = "Low win %, average numbers"
	else
		I.text, I.color = "Matches win rate", WHITE
		I.why = "Average win % and numbers"
	end
	return I
end

local STYLE_TEXT = {
	["Clean killer"] = "Kills a lot, rarely dies",
	["Brawler"]      = "Kills a lot, dies a lot",
	["Cautious"]     = "Few kills, rarely dies",
	["Feeds"]        = "Few kills, dies a lot",
	["Quiet"]        = "Few kills",
	["Balanced"]     = "Average kills and deaths",
	["Hard to kill"] = "Healer, rarely dies",
	["Easy target"]  = "Healer, dies a lot",
	["Steady"]       = "Healer, average deaths",
}

-- How they fight: kills against deaths, both compared with their class.
local function Style(m, class, healer, ref)
	local rk = Rate(class, ref, "kbg", m.kbg)
	local rd = Rate(class, ref, "dg", m.dg, true)    -- 2 = dies least
	local rh = Rate(class, ref, "hkg", m.hkg)
	if not rd then return nil end
	local main, color
	if healer then
		if rd == 2 then main, color = "Hard to kill", GREEN
		elseif rd == -1 then main, color = "Easy target", RED
		else main, color = "Steady", WHITE end
	else
		if not rk then return nil end
		if (rk >= 1 and rd == 2) or (rk == 2 and rd >= 1) then main, color = "Clean killer", GREEN
		elseif (rk >= 1 and rd == -1) or (rk == 2 and rd <= 0) then main, color = "Brawler", GOLD
		elseif rk <= 0 and rd == -1 then main, color = "Feeds", RED
		elseif (rk <= 0 and rd == 2) or (rk == -1 and rd == 1) then main, color = "Cautious", WHITE
		elseif rk == -1 then main, color = "Quiet", WHITE
		else main, color = "Balanced", WHITE end
	end

	local I = { main = main, text = main, color = color, why = STYLE_TEXT[main] }
	local bf = Ref(class, ref, "fin")
	if not healer and rh == -1 and rk >= 1 then
		I.tag = "Lone wolf"
		I.why = I.why .. "\nLone wolf: fights away from the team"
	elseif not healer and bf and m.fin and m.fin >= bf[3] and rk >= 1 then
		I.tag = "Finisher"
		I.why = I.why .. "\nFinisher: lands the last hit"
	end
	if I.tag then I.text = main .. ", " .. I.tag end
	return I
end

-- Duel record against players who duel regularly.
function DuelPct(s)
	if not s or not s.dw or not s.dl or s.dw + s.dl == 0 then return nil end
	return s.dw / (s.dw + s.dl) * 100
end

local function Duel(s)
	if not s.dw or not s.dl then return nil end
	local n, pct = s.dw + s.dl, DuelPct(s)
	local I = {}
	if n < MIN_DUELS then
		I.text, I.color = "Few duels", GRAY
		I.why = ("%d of %d duels"):format(n, MIN_DUELS)
		return I
	end
	if pct >= DUEL[4] then I.text, I.color, I.strong = "Elite 1v1", GREEN, true
	elseif pct >= DUEL[3] then I.text, I.color, I.strong = "Strong 1v1", GREEN, true
	elseif pct <= DUEL[1] then I.text, I.color = "Weak 1v1", RED
	else I.text, I.color = "Even 1v1", WHITE end
	I.why = ("%d - %d (%s)"):format(s.dw, s.dl, Pct(pct))
	return I
end

-- Average rating of a map's numbers against the class (-1 .. 2).
local function MapScore(st, class, key, healer)
	local mt = Metrics(st)
	local sum, n = 0, 0
	for _, item in ipairs(healer and VERDICT_HEALER or VERDICT_DPS) do
		local r = Rate(class, key, item[1], mt[item[1]], item[3])
		if r then sum, n = sum + r, n + 1 end
	end
	return n > 0 and sum / n or nil
end

-- Where their games are, and where they are strongest.
local function MapFit(s, class, healer)
	local total = s.all.pg or 0
	if total <= 0 then return nil end
	local top, topShare, best, bestWin = nil, 0, nil, nil
	local lines = {}
	for _, mp in ipairs(MAPS) do
		local st = s[mp.key]
		local share = st.g / total
		if share > topShare then top, topShare = mp, share end
		if st.g >= MIN_GAMES_MAP then
			local sc = MapScore(st, class, mp.key, healer)
			-- Among maps with strong numbers, the one they win most. A few
			-- even games are mixed in so a short streak does not decide it.
			if sc and sc >= 1 and st.g >= 15 then
				local win = ((st.w or 0) + 5) / (st.g + 10)
				if not bestWin or win > bestWin then best, bestWin = mp, win end
			end
		end
		lines[#lines + 1] = ("%s %s"):format(mp.short, Int(st.g))
	end
	local I = { color = WHITE, why = "Games: " .. table.concat(lines, ", ") }
	if topShare >= 0.8 then I.mostly = top end
	if best and best ~= I.mostly then I.best = best end
	if I.mostly and I.best then
		I.text = ("Mostly %s (%s), best on %s"):format(top.short, Pct(topShare * 100), I.best.short)
	elseif I.mostly then
		I.text = ("Mostly %s (%s)"):format(top.short, Pct(topShare * 100))
	elseif I.best then
		I.text = "Best on " .. I.best.short
	else
		I.text, I.color = "No standout map", GRAY
	end
	return I
end

-- PvP reward gear they are wearing now, read when they were last inspected,
-- and for your own character the share of your best gear that Forever
-- Leveling BiS works out.
local function Gear(rec)
	local g = rec.gear
	if not g and not rec.bisPct then return nil end
	local parts, why = {}, {}
	local I = { color = WHITE }
	if rec.bisPct then
		parts[#parts + 1] = Pct(rec.bisPct) .. " of best"
		why[#why + 1] = "Best: Forever Leveling BiS, " .. (rec.bisLine or "main spec")
	end
	if g and g.pvpEpicSet then
		local pvp = g.pvpEpicSet + g.pvpEpicOther + g.pvpBlue
		parts[#parts + 1] = ("PvP set %d/%d epic"):format(g.pvpEpicSet, PVP_SET_SIZE)
		if g.pvpBlue > 0 then parts[#parts + 1] = g.pvpBlue .. " blue" end
		if g.pvpEpicOther > 0 then parts[#parts + 1] = g.pvpEpicOther .. " other epic" end
		if g.pvpEpicSet >= 6 then I.color = GREEN elseif pvp == 0 then I.color = GRAY end
		why[#why + 1] = ("%d epic, %d rare, item level %d"):format(g.epics, g.rares, math.floor(g.ilvl + 0.5))
	end
	I.text, I.why = table.concat(parts, ", "), table.concat(why, "\n")
	if I.text == "" then return nil end
	return I
end

-- Health potions and healthstones per battleground played. The game counts
-- them over all content, so raiders and levellers look a bit thirstier.
local function Potions(s)
	if not s.pot or s.all.g < MIN_GAMES_MAP then return nil end
	return { color = WHITE, text = Small((s.pot + (s.stone or 0)) / s.all.g) .. " per game", why = "Includes other content" }
end

-- One line: how to treat an enemy, or whether to bring a friend.
local function EnemyAdvice(v, I, style)
	local strong1v1 = I.duel and I.duel.strong
	if I.healer then
		if style == "Hard to kill" then return "Healer who rarely dies: needs crowd control or several attackers.", RED end
		if style == "Easy target" then return "Healer who dies easily: focus first.", GREEN end
		return "Healer: focus early.", WHITE
	end
	if v.text == "Carry" or style == "Clean killer" then
		return strong1v1 and "Dangerous, and strong 1v1: never fight alone." or "Dangerous: bring help.", RED
	end
	if style == "Brawler" then
		return strong1v1 and "Kills a lot and strong 1v1, but dies often: focus with help." or "Kills a lot but dies often: worth focusing.", GOLD
	end
	if strong1v1 then return "Strong 1v1: don't fight alone.", GOLD end
	if style == "Feeds" then return "Dies a lot, low threat: easy kill.", GREEN end
	if v.text == "Solid" then return "Above average: respect.", WHITE end
	if I.impact and I.impact.objective then
		return ("Low kills, but plays objectives (%s): watch them."):format(I.impact.objective:lower()), GOLD
	end
	if v.text == "Weak" or style == "Cautious" or style == "Quiet" then
		return "Low threat: deal with others first.", WHITE
	end
	return "Average threat.", WHITE
end

local function InviteAdvice(v, I, m)
	local impact = I.impact and I.impact.text
	local best, mostly = I.maps and I.maps.best, I.maps and I.maps.mostly
	local where = best and (", best on " .. best.short) or ""
	local role = I.impact and I.impact.objective
	if role then
		if impact == "Wins by objectives" then return ("Objective player (%s): few kills, wins %s."):format(role:lower(), Pct(m.win)), GREEN end
		return ("Objective player (%s), but wins only %s."):format(role:lower(), Pct(m.win)), GOLD
	end
	if impact == "Carried by teams" then return "Likely carried: wins come from the team, own numbers are low.", RED end
	if impact == "Wins on low numbers" then
		return ("Wins (%s), but own numbers are low%s."):format(Pct(m.win), where), GOLD
	end
	if impact == "Better than win rate" then return "Underrated: better than the win rate shows" .. where .. ".", GREEN end
	if v.text == "Carry" then return "Strong pick" .. where .. ".", GREEN end
	if v.text == "Solid" then return "Good pick" .. where .. ".", GREEN end
	if v.text == "Weak" then return "Weak pick: low numbers and win rate" .. where .. ".", RED end
	if impact == "Wins a lot" then return "Decent pick: wins a lot with ordinary numbers" .. where .. ".", GREEN end
	if impact == "Loses a lot" then return "Decent own numbers, but loses a lot" .. where .. ".", GOLD end
	if impact == "Struggles" then return "Below average: not a first choice" .. where .. ".", GOLD end
	if best then return "Average pick" .. where .. ".", WHITE end
	if mostly then return ("Average pick, plays almost only %s."):format(mostly.short), WHITE end
	return "Average pick.", WHITE
end

local function Advice(rec, I)
	local v = I.verdict
	if not v then return nil end
	local A = {}
	if v.text == "New" or v.text == "Unknown" then
		A.text, A.color = v.text == "New" and "Too few battlegrounds to judge." or "No data to judge.", GRAY
		if I.duel and I.duel.strong then A.text, A.color = "Few battlegrounds, but strong 1v1.", GOLD end
		return A
	end
	if rec.hostile then
		A.text, A.color = EnemyAdvice(v, I, I.style and I.style.main)
	else
		A.text, A.color = InviteAdvice(v, I, Metrics(rec.s.all))
	end
	if v.rough then A.text = A.text .. " (" .. v.rough .. ")" end
	A.why = v.note
	return A
end

-- For your own character: where you stand out and what drags you down.
local SELF_LABEL = { kbg = "killing blows", kd = "kills per death", hkg = "being in the fights", win = "win rate", dg = "staying alive" }

local function SelfAdvice(rec, I)
	local v = I.verdict
	if not v then return nil end
	local A = { color = WHITE }
	if v.text == "New" or v.text == "Unknown" then
		A.text, A.color = "Too few battlegrounds to judge.", GRAY
		return A
	end
	local m = Metrics(rec.s.all)
	local keys = I.healer and { { "hkg" }, { "dg", true }, { "win" } } or { { "kbg" }, { "kd" }, { "hkg" }, { "dg", true }, { "win" } }
	local ref = MixRef(rec.s, Kind(rec))
	local best, bestRate, worst, worstRate
	for _, k in ipairs(keys) do
		local r = Rate(Kind(rec), ref, k[1], m[k[1]], k[2])
		if r then
			if not bestRate or r > bestRate then best, bestRate = k[1], r end
			if not worstRate or r < worstRate then worst, worstRate = k[1], r end
		end
	end
	if not best then return nil end
	if worstRate >= 1 then
		A.text, A.color = "Above your class on every number.", GREEN
	elseif bestRate <= 0 then
		A.text, A.color = "Below your class on every number" .. (worstRate < bestRate and (", most on " .. SELF_LABEL[worst]) or "") .. ".", RED
	else
		A.text = ("Strongest: %s. Work on: %s."):format(SELF_LABEL[best], SELF_LABEL[worst])
	end
	return A
end

function Insights(rec)
	local s, class = rec.s, Kind(rec)
	local I = { healer = IsHealer(rec) }
	I.verdict = Verdict(s, class, I.healer, rec.level)
	local m = Metrics(s.all)
	if m and m.g >= MIN_GAMES_TOTAL and I.verdict.text ~= "Unknown" then
		local ref = MixRef(s, class)
		I.impact = Impact(m, class, I.healer, s, ref)
		I.style = Style(m, class, I.healer, ref)
		I.maps = MapFit(s, class, I.healer)
	end
	I.pots = Potions(s)
	I.duel = Duel(s)
	I.gear = Gear(rec)
	I.advice = (rec.guid and rec.guid == UnitGUID("player")) and SelfAdvice(rec, I) or Advice(rec, I)
	return I
end

end

------------------------------------------------------------------------
-- Storage
------------------------------------------------------------------------

local function Realm()
	return GetNormalizedRealmName and GetNormalizedRealmName() or GetRealmName and GetRealmName() or ""
end

local function NameKey(name)
	if name:find("-", 1, true) then return name end
	local first, last = name:match("^(%S+) (.+)$")
	if first then return first .. "-" .. last end
	return name .. "-" .. Realm()
end

-- Forever runs the Midnight API, where some values in battlegrounds come back
-- "secret" and error on comparison. Plain() keeps only readable ones.
local function Plain(v)
	if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
	return v
end

local function UnitKey(unit)
	local name, realm = UnitName(unit)
	name, realm = Plain(name), Plain(realm)
	if not name or name == UNKNOWNOBJECT then return nil end    -- hidden, or not loaded yet
	-- Forever returns the last name as UnitName's second value.
	if realm and realm ~= "" then return name .. "-" .. realm, name .. " " .. realm end
	return NameKey(name), name
end

-- Players from the lists of public statistics: one addon per region, loaded
-- when it is first needed (BGCheck_Data for Europe), built from the Blizzard
-- API by tools/crawl.py and tools/pack.py. Forever hides enemies from addons
-- during a match but always gives their names on the scoreboard, so this is how
-- they are known.
local PublicRecord, PublicInfo, Freshest
do
	local REGIONS = { "us", "kr", "eu", "tw" }
	local ADDONS = { us = "BGCheck_Data_US", eu = "BGCheck_Data" }
	local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
	-- map, number of objectives; a map is played, won, KB, HK, deaths, objectives
	local LAYOUT = { { "wsg", 2 }, { "ab", 2 }, { "av", 2 }, { "di", 3 } }
	local MAX_AGE = 30 * 86400    -- Blizzard's data may not be shown when older
	local cache, asked = {}, false

	local function List()
		local region = REGIONS[GetCurrentRegion and GetCurrentRegion() or 0]
			or (GetCurrentRegionName and tostring(GetCurrentRegionName()):lower())
		if not region then return nil end
		if not asked then
			asked = true
			local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
			if load and ADDONS[region] then pcall(load, ADDONS[region]) end
		end
		local list = type(BGCheckPublicStats) == "table" and BGCheckPublicStats[region]
		if type(list) ~= "table" or list.v ~= 2 then return nil end
		if time() - (list.time or 0) > MAX_AGE then return nil, true end
		return list
	end

	-- Numbers are written with 90 characters: 0 to 59 takes one, more takes
	-- two to four. Zeros at the end of a line are left out.
	local DIGIT, digits = {}, 0
	for c = 33, 126 do
		if c ~= 91 and c ~= 92 and c ~= 93 and c ~= 124 then DIGIT[c], digits = digits, digits + 1 end
	end
	local line, pos
	local function Next()
		local d = DIGIT[line:byte(pos)] or 0
		pos = pos + 1
		return d
	end
	local function Num()
		local a = Next()
		if a < 60 then return a end
		local b = Next()
		if a < 87 then return 60 + (a - 60) * 90 + b end
		local c = Next()
		if a < 89 then return 2490 + (a - 87) * 8100 + b * 90 + c end
		return 18690 + b * 8100 + c * 90 + Next()
	end

	local function Parse(name, text, date)
		line, pos = text, 1
		local who = Num()
		local class = CLASSES[math.floor(who / 2) + 1]
		if not class then return nil end
		local rec = { name = name, class = class, faction = who % 2 == 1 and "Alliance" or "Horde", t = 0, d = date, public = true }
		rec.level = Num()
		rec.publicRank = Num()
		local tree = Num()
		if tree > 0 then
			rec.spec = TREES[class][tree]
			rec.publicHealer = HEAL_TREE[class] and HEAL_TREE[class][tree] or false
		end
		local st, all = {}, { w = 0, pg = 0, d = 0, kb = 0, hk = 0, objN = 0 }
		for _, l in ipairs(LAYOUT) do
			local m = { g = Num(), w = 0, kb = 0, hk = 0, d = 0, o = {}, objN = 0 }
			for i = 1, l[2] do m.o[i] = 0 end
			if m.g > 0 then
				for _, k in ipairs({ "w", "kb", "hk", "d" }) do m[k] = Num() end
				for i = 1, l[2] do
					m.o[i] = Num()
					m.objN = m.objN + m.o[i]
				end
			end
			st[l[1]] = m
			all.pg = all.pg + m.g
			for _, k in ipairs({ "w", "d", "kb", "hk", "objN" }) do all[k] = all[k] + m[k] end
		end
		all.g = all.pg + Num()
		all.w = all.w + Num()
		for _, k in ipairs({ "dw", "dl", "hk", "pot", "stone", "band" }) do st[k] = Num() end
		st.hk = math.max(st.hk, all.hk)
		st.all, rec.s = all, st
		return rec
	end

	-- Players are grouped by the first two bytes of their name, A to Z in
	-- lower case.
	local function Group(name)
		local a, b = name:byte(1, 2)
		local function low(c) return c and (c >= 65 and c <= 90 and c + 32 or c) end
		return b and string.char(low(a), low(b)) or string.char(low(a))
	end

	function PublicRecord(name)
		if type(name) ~= "string" or name == "" then return nil end
		name = name:gsub("%-", " ")
		if cache[name] == nil then
			local list = List()
			if not list then return nil end
			cache[name] = false
			local chunk = list.data[Group(name)]
			local stop = chunk and select(2, chunk:find("\n" .. name .. "|", 1, true))
			if stop then
				local ok, rec = pcall(Parse, name, chunk:match("[^\n]*", stop + 1), list.date)
				cache[name] = ok and rec or false
			end
		end
		return cache[name] or nil
	end

	-- The day of the lists, whether they are too old to be used, and their age in days.
	function PublicInfo()
		local list, old = List()
		return list and list.date, old, list and math.floor((time() - list.time) / 86400)
	end

	-- Lifetime totals only go up, so of two readings of a player the one with
	-- more battlegrounds is the newer. Gear, damage and healing are not in the
	-- lists and stay from when the player was last seen.
	function Freshest(key, name)
		local rec, public = db.players[key], PublicRecord(name)
		if not public then return rec end
		if not (rec and rec.s and rec.s.all) then return public end
		if public.s.all.g > (rec.s.all.g or 0) then
			local s = {}
			for k, v in pairs(rec.s) do s[k] = v end
			for k, v in pairs(public.s) do s[k] = v end
			rec.s, rec.t = s, math.min(rec.t or 0, time() - STALE - 1)    -- read again when in view
			rec.level = math.max(rec.level or 0, public.level or 0)
		end
		return rec
	end
end

-- Your results with and against a player: with won, lost; against won, lost.
-- Kept by name, because player ids cannot be read during a match; what was
-- stored by id before moves over.
local function MetWith(key, guid, create)
	local e, old = db.met[key], guid and db.met[guid]
	if old then
		if e then for i = 1, 4 do e[i] = e[i] + old[i] end else e = old end
		db.met[key], db.met[guid] = e, nil
	elseif not e and create then
		e = { 0, 0, 0, 0 }
		db.met[key] = e
	end
	return e
end

-- Names for the lists. Blizzard answers questions about a character but has
-- no list of them, so new players are found by their names: those on the
-- scoreboard and around you who are not in the lists yet, and the guilds of
-- people around you. They are kept for three weeks, passed on to BG Check
-- users in your group and guild, and reach the lists through the author.
-- Names only; "/bgc share" turns it off.
local NoteName, NoteUnit, ShareNames, HearNames, PruneNames
do
	local PREFIX = "BGCHECK"
	local MAX_NAMES, MAX_GUILDS, KEEP_DAYS = 5000, 3000, 21
	local GROUP = { b = "names", w = "names", g = "guilds" }
	local counts, sent, queue = { names = 0, guilds = 0 }, {}, {}

	local function Today() return math.floor(time() / 86400) end

	-- kind: b seen in a battleground, w around you, g a guild
	function NoteName(name, kind)
		if not db or db.share == false or type(name) ~= "string" then return end
		if #name < 2 or #name > 60 or name:find("[%c|;:]") then return end
		local store = db[GROUP[kind]]
		if kind ~= "g" then
			local first, last = name:match("^(%S+)[ %-](%S+)$")
			if not first or name:find("%d") then return end
			name = first .. " " .. last
			if PublicRecord(name) then return end
		end
		local old = store[name]
		if not old then
			local max = kind == "g" and MAX_GUILDS or MAX_NAMES
			if counts[GROUP[kind]] >= max then return end
			counts[GROUP[kind]] = counts[GROUP[kind]] + 1
		elseif kind == "w" and old:sub(1, 1) == "b" then
			kind = "b"
		end
		store[name] = kind .. Today()
	end

	function NoteUnit(unit)
		if not db or db.share == false or not Plain(UnitIsPlayer(unit)) then return end
		local first, last = UnitName(unit)
		first, last = Plain(first), Plain(last)
		if first and last and last ~= "" then NoteName(first .. " " .. last, "w") end
		local guild = GetGuildInfo and Plain((GetGuildInfo(unit)))
		if guild then NoteName(guild, "g") end
	end

	-- Forgets names that made it into the lists and old ones, a few at a time.
	function PruneNames()
		counts.names, counts.guilds = 0, 0
		local todo = {}
		for _, k in ipairs({ "names", "guilds" }) do
			for name, v in pairs(db[k]) do
				counts[k] = counts[k] + 1
				todo[#todo + 1] = { k, name, tonumber(v:sub(2)) or 0 }
			end
		end
		local i, today = 0, Today()
		local function step()
			for _ = 1, 150 do
				i = i + 1
				local t = todo[i]
				if not t then return end
				if today - t[3] > KEEP_DAYS or (t[1] == "names" and PublicRecord(t[2])) then
					db[t[1]][t[2]] = nil
					counts[t[1]] = counts[t[1]] - 1
				end
			end
			C_Timer.After(0.1, step)
		end
		step()
	end

	local function Send()
		local msg = table.remove(queue, 1)
		if not msg then return end
		if not (C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()) then
			local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg[1], msg[2])
			if ok and (result == 3 or result == 8) and not msg[3] then    -- too fast: once more, later
				msg[3] = true
				table.insert(queue, 1, msg)
				C_Timer.After(8, Send)
				return
			end
		end
		if queue[1] then C_Timer.After(1.5, Send) end
	end

	-- Passes names on that this channel has not had from you today, those from
	-- battlegrounds first.
	function ShareNames(channel)
		if not db or db.share == false or not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
		sent[channel] = sent[channel] or {}
		local idle = queue[1] == nil
		for _, part in ipairs({ { "b", 6 }, { "g", 3 }, { "w", 3 } }) do
			local kind, left, text = part[1], part[2], nil
			for name, v in pairs(db[GROUP[kind]]) do
				if v:sub(1, 1) == kind and not sent[channel][name] then
					if text and #text + #name > 230 then
						queue[#queue + 1] = { kind .. ":" .. text, channel }
						left, text = left - 1, nil
						if left == 0 then break end
					end
					sent[channel][name] = true
					text = text and text .. ";" .. name or name
				end
			end
			if text and left > 0 then queue[#queue + 1] = { kind .. ":" .. text, channel } end
		end
		if idle and queue[1] then C_Timer.After(1 + math.random() * 5, Send) end
	end

	function HearNames(prefix, text)
		if prefix ~= PREFIX then return end
		local kind, names = (Plain(text) or ""):match("^([bwg]):(.+)$")
		if not kind then return end
		for name in names:gmatch("[^;]+") do NoteName(name, kind) end
	end

	if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
end

-- The stored record of a player, created on first sight, with who they are.
local function Touch(unit, key, name)
	local rec = db.players[key]
	if not rec then
		rec = {}
		db.players[key] = rec
	end
	rec.name = name
	local className, class = UnitClass(unit)
	rec.class, rec.className = class or rec.class, className or rec.className
	rec.race = UnitRace and UnitRace(unit) or rec.race
	rec.guid = UnitGUID(unit) or rec.guid
	rec.level = UnitLevel and UnitLevel(unit) or rec.level
	local faction = UnitFactionGroup and UnitFactionGroup(unit)
	local mine = UnitFactionGroup and UnitFactionGroup("player")
	rec.faction = faction or rec.faction
	rec.hostile = (rec.faction ~= nil and mine ~= nil and rec.faction ~= mine) or false
	NoteUnit(unit)
	if not rec.specIndex then
		local public = PublicRecord(name)
		if public and public.class == rec.class then rec.spec, rec.publicHealer = public.spec, public.publicHealer end
	end
	return rec
end

local function Store(key, stats)
	local rec = db.players[key]
	if not rec then return end
	rec.s, rec.t, rec.public = stats, time(), nil
end

local function Prune()
	local keys = {}
	for key, rec in pairs(db.players) do keys[#keys + 1] = { key, rec.t or 0 } end
	if #keys <= MAX_PLAYERS then return end
	table.sort(keys, function(a, b) return a[2] < b[2] end)
	for i = 1, #keys - MAX_PLAYERS + 500 do db.players[keys[i][1]] = nil end
end

------------------------------------------------------------------------
-- PvP rank
------------------------------------------------------------------------

local MAX_RANK = 14
local PVP_RANK_FACTION = 2800    -- Forever keeps your own rank as this faction's renown level

local function RankName(num, faction)
	if not num or num <= 0 then return nil end
	return _G["PVP_RANK_" .. (4 + num) .. "_" .. (faction == "Alliance" and 1 or 0)]
end

local function ValidRank(v)
	if type(v) ~= "number" then return nil end
	if issecretvalue and issecretvalue(v) then return nil end
	if v < 0 or v > MAX_RANK then return nil end
	return math.floor(v)
end

local function OwnRank()
	local get = C_MajorFactions and C_MajorFactions.GetMajorFactionProgressionInfo
	if not get then return nil end
	local ok, info = pcall(get, PVP_RANK_FACTION)
	return ok and type(info) == "table" and ValidRank(info.renownLevel) or nil
end

-- Rank read from the title shown in front of a name ("Sergeant Foo").
local function RankFromTitle(unit)
	if not UnitPVPName then return nil end
	local full, name = UnitPVPName(unit), UnitName(unit)
	if type(full) ~= "string" or not name or full == name then return nil end
	local best, bestLen = nil, 0
	for num = 1, MAX_RANK do
		for f = 0, 1 do
			for _, suffix in ipairs({ "", "_FEMALE" }) do
				local title = _G["PVP_RANK_" .. (4 + num) .. "_" .. f .. suffix]
				if type(title) == "string" and #title > bestLen and full:sub(1, #title + 1) == title .. " " then
					best, bestLen = num, #title
				end
			end
		end
	end
	return best
end

local function ReadRank(unit)
	if UnitIsUnit(unit, "player") then
		local own = OwnRank()
		if own then return own end
	end
	if UnitPVPRank then
		local r = UnitPVPRank(unit)
		if type(r) == "number" and r > 4 then return ValidRank(r - 4) end
	end
	return RankFromTitle(unit)
end

local function SetRank(rec, num)
	rec.rankNum, rec.rankName = num, RankName(num, rec.faction)
end

local function NoteRank(rec, unit)
	local ok, num = pcall(ReadRank, unit)
	if ok and num then SetRank(rec, num) end
end

local function RankIcon(num, size)
	return ("|TInterface\\PvPRankBadges\\PvPRank%02d:%d:%d|t"):format(num, size, size)
end

-- Badge, rank name, level in parentheses: "[badge] Stone Guard (6)"
local function RankText(name, num)
	if not num then return "-" end
	if num == 0 then return "Unranked" end
	return ("%s %s (%d)"):format(RankIcon(num, 14), name or "Rank", num)
end

local function RankShort(num)
	if not num then return "-" end
	if num == 0 then return "Unranked" end
	return ("%s %d"):format(RankIcon(num, 12), num)
end

------------------------------------------------------------------------
-- Talent spec
------------------------------------------------------------------------

-- Points in the three classic trees of a talent config. Forever keeps them
-- in one trait tree whose nodes stand in three blocks of columns side by
-- side, so the blocks are found by the nodes' x positions.
local function TreePoints(configID)
	if type(configID) ~= "number" or not C_Traits then return nil end
	local getConfig, getNodes, getNode = C_Traits.GetConfigInfo, C_Traits.GetTreeNodes, C_Traits.GetNodeInfo
	if not (getConfig and getNodes and getNode) then return nil end
	local info = getConfig(configID)
	local treeIDs = type(info) == "table" and info.treeIDs
	if type(treeIDs) ~= "table" or #treeIDs == 0 then return nil end

	local trees = {}
	for i, treeID in ipairs(treeIDs) do
		local nodes, sum = {}, 0
		for _, nodeID in ipairs(getNodes(treeID) or {}) do
			local node = getNode(configID, nodeID)
			if type(node) == "table" then
				local ranks = node.ranksPurchased or node.activeRank or node.currentRank or 0
				sum = sum + ranks
				nodes[#nodes + 1] = { x = node.posX, ranks = ranks }
			end
		end
		trees[i] = { sum = sum, nodes = nodes }
	end
	if #trees == 3 then return { trees[1].sum, trees[2].sum, trees[3].sum } end
	if #trees ~= 1 then return nil end

	local seen, xs = {}, {}
	for _, n in ipairs(trees[1].nodes) do
		if type(n.x) ~= "number" then return nil end
		if not seen[n.x] then
			seen[n.x] = true
			xs[#xs + 1] = n.x
		end
	end
	table.sort(xs)
	if #xs < 3 then return nil end
	local gaps, sorted = {}, {}
	for i = 1, #xs - 1 do
		gaps[i] = xs[i + 1] - xs[i]
		sorted[i] = gaps[i]
	end
	table.sort(sorted)
	local n = #sorted
	local median = n % 2 == 1 and sorted[(n + 1) / 2] or (sorted[n / 2] + sorted[n / 2 + 1]) / 2
	local cuts = {}
	for i, gap in ipairs(gaps) do
		if gap > 2 * median then cuts[#cuts + 1] = (xs[i] + xs[i + 1]) / 2 end
	end
	if #cuts ~= 2 then return nil end
	local points = { 0, 0, 0 }
	for _, node in ipairs(trees[1].nodes) do
		local tab = node.x < cuts[1] and 1 or node.x < cuts[2] and 2 or 3
		points[tab] = points[tab] + node.ranks
	end
	return points
end

-- Stores the spec of rec from a talent config; true when it had points.
local function ReadSpec(rec, configID)
	local ok, points = pcall(TreePoints, configID)
	if not ok or not points then return false end
	local best, bestPoints = nil, 0
	for i = 1, 3 do
		if points[i] > bestPoints then best, bestPoints = i, points[i] end
	end
	if not best then return false end
	rec.trees, rec.specIndex = points, best
	rec.spec = rec.class and TREES[rec.class] and TREES[rec.class][best] or nil
	return true
end

local function OwnConfigID()
	local get = C_ClassTalents and C_ClassTalents.GetActiveConfigID
	local ok, id = pcall(function() return get and get() end)
	return ok and id or nil
end

local function InspectConfigID()
	local consts = Constants and Constants.TraitConsts
	local id = consts and consts.INSPECT_TRAIT_CONFIG_ID
	return type(id) == "number" and id or -1
end

------------------------------------------------------------------------
-- Worn gear
------------------------------------------------------------------------

local GEAR_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }    -- no shirt, no tabard
-- The eight armor slots of the epic PvP set: head, shoulders, chest, waist,
-- legs, feet, wrists, hands.
local PVP_SET_SLOTS = { [1] = true, [3] = true, [5] = true, [6] = true, [7] = true, [8] = true, [9] = true, [10] = true }
local PVP_PREFIX = "^Premier "    -- Forever's honor-vendor gear is named "Premier <rank>'s ..."

-- Reads what a unit wears (your own, or the inspected player's). Returns
-- false while any item is still loading.
local function ReadGear(rec, unit)
	if not GetInventoryItemLink then return true end
	local g = { n = 0, epics = 0, rares = 0, pvpEpicSet = 0, pvpEpicOther = 0, pvpBlue = 0, pvpNames = {} }
	local sum, loading = 0, false
	for _, slot in ipairs(GEAR_SLOTS) do
		local link = GetInventoryItemLink(unit, slot)
		if link then
			local name, _, quality, level = GetItemInfo(link)
			if GetDetailedItemLevelInfo then level = GetDetailedItemLevelInfo(link) or level end
			if name and quality and level then
				g.n, sum = g.n + 1, sum + level
				if quality >= 4 then g.epics = g.epics + 1 elseif quality == 3 then g.rares = g.rares + 1 end
				if name:find(PVP_PREFIX) then
					if quality >= 4 and PVP_SET_SLOTS[slot] then g.pvpEpicSet = g.pvpEpicSet + 1
					elseif quality >= 4 then g.pvpEpicOther = g.pvpEpicOther + 1
					else g.pvpBlue = g.pvpBlue + 1 end
					g.pvpNames[#g.pvpNames + 1] = name
				end
			else
				loading = true
			end
		end
	end
	if g.n == 0 then return not loading end
	g.ilvl = sum / g.n
	rec.gear = g
	return not loading
end

-- Your own gear as a share of your best-in-slot list, from Forever Leveling
-- BiS when it is installed. Its PvP spec line is used if you set one up.
local function ReadOwnBis(rec)
	local FLB = ForeverLevelingBiS_API
	if not FLB or not FLB.GetTotals then return end
	local line, label = nil, "main spec"
	if FLB.GetSpecLines then
		for i, l in ipairs(FLB.GetSpecLines() or {}) do
			if type(l.spec) == "string" and l.spec:find("pvp$") then line, label = i, "PvP weights" break end
		end
	end
	local t = FLB.GetTotals(line)
	if type(t) == "table" and t.worn and t.best and t.best > 0 then
		rec.bisPct, rec.bisLine = t.worn / t.best * 100, label
	end
end

------------------------------------------------------------------------
-- Which battleground you are in
------------------------------------------------------------------------

local function CurrentMapKey()
	local _, instanceType = IsInInstance()
	if instanceType ~= "pvp" then return nil end
	local name, _, _, _, _, _, _, id = GetInstanceInfo()
	local zone = GetRealZoneText and GetRealZoneText()
	for _, m in ipairs(MAPS) do
		if (id and m.instance == id) or name == m.name or zone == m.name then return m.key end
	end
	return nil
end

------------------------------------------------------------------------
-- Window (classic dialog look)
------------------------------------------------------------------------

local ROW_H = 16
local MAP_W, ROLE_W = 104, 78
local COLS = {
	{ k = "w",   t = "W",     w = 34, cw = 68 },
	{ k = "l",   t = "L",     w = 34, cw = 68 },
	{ k = "pct", t = "%",     w = 42, cw = 72 },
	{ k = "kb",  t = "KB/g*", w = 46, cw = 70 },   -- * coloured against the class median
	{ k = "hk",  t = "HK/g*", w = 46, cw = 72 },
	{ k = "kd",  t = "K/D*",  w = 42, cw = 66 },
	{ k = "obj", t = "Obj/g*", w = 48, cw = 74 },
}

local BG_ALPHA = 0.8    -- how solid the window background is (1 = fully opaque)

local BACKDROP_DIALOG = {
	bgFile = "Interface\\Buttons\\WHITE8X8",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
local BACKDROP_BOX = {
	bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 16,
	insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

local function NewBackdropFrame(name, parent, backdrop)
	local f = CreateFrame("Frame", name, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetBackdrop(backdrop)
	return f
end

local function NewBox(parent, h)
	local box = NewBackdropFrame(nil, parent, BACKDROP_BOX)
	box:SetHeight(h)
	box:SetBackdropColor(0, 0, 0, 0.4)
	box:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
	return box
end

local function NewText(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font)
	fs:SetJustifyH(justify or "LEFT")
	return fs
end

local function SetColor(fs, c)
	fs:SetTextColor(c[1], c[2], c[3])
end

local function NewRow(box, y, font, base)
	local row = { y = y, base = base, cells = {} }
	row.map = NewText(box, font, "LEFT")
	row.map:SetPoint("TOPLEFT", box, "TOPLEFT", 10, y)
	for _, c in ipairs(COLS) do
		row.cells[c.k] = NewText(box, font, "RIGHT")
	end
	row.role = NewText(box, font, "LEFT")
	UI.allRows[#UI.allRows + 1] = row
	return row
end

local HELP = {
	w   = { "Wins" },
	l   = { "Losses", "Includes draws" },
	pct = { "Win rate" },
	kb  = { "Killing blows per game", "Last hits" },
	hk  = { "Honorable kills per game", "Kills they took part in" },
	kd  = { "Killing blows per death" },
	obj = { "Objectives per game", "Flags, bases, towers" },
	role = { "Role on this map" },
	rank = { "PvP rank" },
	honor = { "Lifetime honorable kills" },
	duels = { "Duels fought" },
	duelPct = { "Duel win rate" },
}

local function HelpTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine(self.help[1], 1, 1, 1)
	if self.help[2] then GameTooltip:AddLine(self.help[2], 1, 0.82, 0) end
	GameTooltip:Show()
end

local function NewHelp(parent, region, help)
	local hit = CreateFrame("Frame", nil, parent)
	hit:SetPoint("TOPLEFT", region, "TOPLEFT", -4, 4)
	hit:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 4, -4)
	hit:EnableMouse(true)
	hit.help = help
	hit:SetScript("OnEnter", HelpTooltip)
	hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return hit
end

local function NewStripCell(box, label, help)
	local cell = {}
	cell.label = NewText(box, "GameFontNormalSmall", "CENTER")
	cell.label:SetText(label)
	NewHelp(box, cell.label, help)
	cell.value = NewText(box, "GameFontHighlightSmall", "CENTER")
	return cell
end

local function InsightTooltip(self)
	local I = UI.insights and UI.insights[self.key]
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	if I then
		GameTooltip:AddLine(I.text, I.color[1], I.color[2], I.color[3], true)
		if I.why and I.why ~= "" then GameTooltip:AddLine(I.why, 1, 0.82, 0) end
	else
		GameTooltip:AddLine(self.key == "gear" and "Needs inspect" or "Not enough data", 0.5, 0.5, 0.5)
	end
	GameTooltip:Show()
end

local function NewInsight(box, key, label)
	local cell = { key = key }
	cell.label = NewText(box, "GameFontNormalSmall", "LEFT")
	cell.label:SetText(label)
	cell.value = NewText(box, "GameFontHighlightSmall", "LEFT")
	cell.value:SetWordWrap(false)
	cell.hit = CreateFrame("Frame", nil, box)
	cell.hit:EnableMouse(true)
	cell.hit.key = key
	cell.hit:SetScript("OnEnter", InsightTooltip)
	cell.hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return cell
end

local function PlaceInsight(cell, box, x, y, w)
	cell.label:ClearAllPoints()
	cell.label:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
	cell.value:ClearAllPoints()
	cell.value:SetPoint("TOPLEFT", box, "TOPLEFT", x + 50, y)
	cell.value:SetWidth(w - 50)
	cell.hit:ClearAllPoints()
	cell.hit:SetPoint("TOPLEFT", box, "TOPLEFT", x - 2, y + 2)
	cell.hit:SetSize(w, ROW_H)
end

local function RowTooltip(self)
	local rec = current and db.players[current]
	local s = rec and rec.s
	local st = s and s[self.key]
	if not st then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(self.title, 1, 1, 1)
	GameTooltip:AddDoubleLine("Killing blows", Int(st.kb), 1, 0.82, 0, 1, 1, 1)
	GameTooltip:AddDoubleLine("Honorable kills", Int(st.hk), 1, 0.82, 0, 1, 1, 1)
	GameTooltip:AddDoubleLine("Deaths", Int(st.d), 1, 0.82, 0, 1, 1, 1)
	if self.map then
		for i, o in ipairs(self.map.obj) do
			GameTooltip:AddDoubleLine(o.label, Int(st.o and st.o[i]), 1, 0.82, 0, 1, 1, 1)
		end
	end
	local ref = self.key == "all" and MixRef(s, Kind(rec)) or self.key
	local kb, hk = Ref(Kind(rec), ref, "kbg"), Ref(Kind(rec), ref, "hkg")
	local kd, win = Ref(Kind(rec), ref, "kd"), Ref(Kind(rec), ref, "win")
	if kb and hk and kd and win then
		GameTooltip:AddLine(("Median: KB %s  HK %s  K/D %s  %s"):format(Num(kb[2]), Num(hk[2]), Num(kd[2]), Pct(win[2])), 0.5, 0.5, 0.5)
	end
	GameTooltip:Show()
end

local function RoleTooltip(self)
	local r = UI.roleWhy and UI.roleWhy[self.roleKey]
	if not r or not r[1] then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(r[1], 1, 1, 1)
	GameTooltip:AddLine(r[2] or "", 1, 0.82, 0, true)
	GameTooltip:Show()
end

local function VerdictTooltip(self)
	local v = UI.insights and UI.insights.verdict
	if not v then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:AddLine(v.text, v.color[1], v.color[2], v.color[3])
	GameTooltip:AddLine(v.desc, 1, 1, 1)
	if v.why then GameTooltip:AddLine(v.why, 1, 0.82, 0) end
	if v.note then GameTooltip:AddLine(v.note, 0.5, 0.5, 0.5) end
	for _, line in ipairs(v.lines) do
		local c = line.rate >= 1 and GREEN or RED
		local fmt = line.label == "Win %" and Pct or Num
		GameTooltip:AddDoubleLine(line.label, ("%s |cff808080/ %s|r"):format(fmt(line.value), fmt(line.median)), 1, 0.82, 0, c[1], c[2], c[3])
	end
	GameTooltip:Show()
end

local function Layout()
	local x = 10 + MAP_W
	local xs = {}
	for _, c in ipairs(COLS) do
		x = x + (db.vs and c.cw or c.w)
		xs[c.k] = x
	end
	local roleX = x + 12
	local boxW = roleX + ROLE_W + 6

	UI.frame:SetWidth(boxW + 24)
	UI.box:SetWidth(boxW)
	UI.box2:SetWidth(boxW)
	UI.box3:SetWidth(boxW)
	UI.rule:SetWidth(boxW - 20)

	for _, row in ipairs(UI.allRows) do
		for _, c in ipairs(COLS) do
			local fs = row.cells[c.k]
			fs:ClearAllPoints()
			fs:SetPoint("TOPRIGHT", UI.box, "TOPLEFT", xs[c.k], row.y)
		end
		row.role:ClearAllPoints()
		row.role:SetPoint("TOPLEFT", UI.box, "TOPLEFT", roleX, row.y)
	end

	local shares, x0 = { 0.34, 0.22, 0.22, 0.22 }, 0    -- the rank cell is the widest
	for i, cell in ipairs(UI.strip) do
		local cx = boxW * (x0 + shares[i] / 2)
		x0 = x0 + shares[i]
		cell.label:ClearAllPoints()
		cell.label:SetPoint("TOP", UI.box2, "TOPLEFT", cx, -8)
		cell.value:ClearAllPoints()
		cell.value:SetPoint("TOP", UI.box2, "TOPLEFT", cx, -23)
	end

	-- Insights: advice across the top, then two columns of three
	local half = boxW / 2
	PlaceInsight(UI.ins.advice, UI.box3, 10, -8, boxW - 20)
	for i, key in ipairs({ "impact", "style", "duel" }) do
		PlaceInsight(UI.ins[key], UI.box3, 10, -8 - ROW_H * i, half - 14)
	end
	for i, key in ipairs({ "maps", "gear", "pots" }) do
		PlaceInsight(UI.ins[key], UI.box3, half + 4, -8 - ROW_H * i, half - 14)
	end
end

local function Build()
	if UI.frame then return end

	local f = NewBackdropFrame("BGCheckFrame", UIParent, BACKDROP_DIALOG)
	f:SetBackdropColor(0, 0, 0, BG_ALPHA)
	f:SetSize(500, 392)
	f:SetPoint("CENTER")
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		-- Dragged while docked to the inspect window: remember where it was put.
		if UI.attached and InspectFrame then
			local left, top = self:GetLeft(), self:GetTop()
			local right, itop = InspectFrame:GetRight(), InspectFrame:GetTop()
			if left and top and right and itop then
				db.ax, db.ay = left - right, top - itop
				self:ClearAllPoints()
				self:SetPoint("TOPLEFT", InspectFrame, "TOPRIGHT", db.ax, db.ay)
			end
		end
	end)
	f:Hide()
	UI.frame = f

	local header = f:CreateTexture(nil, "ARTWORK")
	header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
	header:SetSize(256, 64)
	header:SetPoint("TOP", 0, 12)
	local title = NewText(f, "GameFontNormal", "CENTER")
	title:SetPoint("TOP", header, "TOP", 0, -14)
	title:SetText("BG Check")

	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)

	-- Portrait, top left: the character's face when they are in view, else
	-- their class icon
	UI.portrait = f:CreateTexture(nil, "ARTWORK")
	UI.portrait:SetSize(40, 40)
	UI.portrait:SetPoint("TOPLEFT", 20, -24)
	local ring = f:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	-- The border art keeps its ring in the top-left of the texture: on a
	-- minimap button a 20px icon sits at (7, -5) inside a 53px border. Same
	-- proportions here, scaled to the 40px portrait.
	ring:SetSize(106, 106)
	ring:SetPoint("TOPLEFT", UI.portrait, "TOPLEFT", -14, 10)
	UI.portraitRing = ring

	-- Name, then race, class and spec, then the verdict
	UI.name = NewText(f, "GameFontHighlight", "CENTER")
	UI.name:SetPoint("TOP", 0, -28)
	UI.who = NewText(f, "GameFontHighlightSmall", "CENTER")
	UI.who:SetPoint("TOP", 0, -44)
	UI.verdict = NewText(f, "GameFontNormal", "CENTER")
	UI.verdict:SetPoint("TOP", 0, -58)
	local vhit = CreateFrame("Frame", nil, f)
	vhit:SetSize(160, 16)
	vhit:SetPoint("TOP", 0, -57)
	vhit:EnableMouse(true)
	vhit:SetScript("OnEnter", VerdictTooltip)
	vhit:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- Compare: show your own numbers next to theirs
	local compare = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	compare:SetSize(76, 20)
	compare:SetPoint("TOPRIGHT", -18, -38)
	compare:SetText("Compare")
	compare:SetScript("OnClick", function()
		db.vs = not db.vs
		if PlaySound and SOUNDKIT then
			PlaySound(db.vs and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		end
		Layout()
		UI.Refresh()
	end)
	UI.compare = compare
	UI.compareNote = NewText(f, "GameFontDisableSmall", "RIGHT")
	UI.compareNote:SetPoint("RIGHT", compare, "LEFT", -6, 0)
	UI.compareNote:SetText("(Your stats)")

	-- Summary strip: rank, honor, duels
	local box2 = NewBox(f, 44)
	box2:SetPoint("TOP", 0, -78)
	UI.box2 = box2
	UI.info = {
		rank = NewStripCell(box2, "Rank", HELP.rank),
		hk = NewStripCell(box2, "Honorable kills", HELP.honor),
		duels = NewStripCell(box2, "Duels", HELP.duels),
		duelPct = NewStripCell(box2, "Duel win %", HELP.duelPct),
	}
	UI.strip = { UI.info.rank, UI.info.hk, UI.info.duels, UI.info.duelPct }

	-- Insights: what the numbers say about how they play
	local box3 = NewBox(f, ROW_H * 4 + 16)
	box3:SetPoint("TOP", box2, "BOTTOM", 0, -6)
	UI.box3 = box3
	UI.ins = {
		advice = NewInsight(box3, "advice", "Advice"),
		impact = NewInsight(box3, "impact", "Impact"),
		style = NewInsight(box3, "style", "Style"),
		duel = NewInsight(box3, "duel", "1v1"),
		maps = NewInsight(box3, "maps", "Maps"),
		gear = NewInsight(box3, "gear", "Gear"),
		pots = NewInsight(box3, "pots", "Potions"),
	}

	-- Map table
	UI.allRows = {}
	local box = NewBox(f, ROW_H * 6 + 22)
	box:SetPoint("TOP", box3, "BOTTOM", 0, -6)
	UI.box = box

	-- Marks the row of the battleground you are in
	UI.glow = box:CreateTexture(nil, "BACKGROUND")
	UI.glow:SetColorTexture(1, 0.82, 0, 0.15)
	UI.glow:Hide()

	local head = NewRow(box, -8, "GameFontNormalSmall", GOLD)
	head.map:SetText("Map")
	for _, c in ipairs(COLS) do head.cells[c.k]:SetText(c.t) end
	head.role:SetText("Role")

	UI.rows = {}
	for i, m in ipairs(MAPS) do
		local row = NewRow(box, -8 - ROW_H * i, "GameFontHighlightSmall", WHITE)
		row.map:SetText(m.name)
		UI.rows[m.key] = row
	end

	UI.rule = box:CreateTexture(nil, "ARTWORK")
	UI.rule:SetColorTexture(1, 0.82, 0, 0.35)
	UI.rule:SetHeight(1)
	UI.rule:SetPoint("TOPLEFT", 10, -8 - ROW_H * 5 + 2)

	local total = NewRow(box, -12 - ROW_H * 5, "GameFontNormalSmall", GOLD)
	total.map:SetText(TOTAL.name)
	UI.rows.all = total

	-- Hover help on the column names, raw totals on the rows
	for _, c in ipairs(COLS) do NewHelp(box, head.cells[c.k], HELP[c.k]) end
	NewHelp(box, head.role, HELP.role)

	local function NewHit(row, key, titleText, map)
		local hit = CreateFrame("Frame", nil, box)
		hit:SetPoint("TOPLEFT", box, "TOPLEFT", 6, row.y + 2)
		hit:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -6, row.y - ROW_H + 3)
		hit:EnableMouse(true)
		hit.key, hit.title, hit.map = key, titleText, map
		hit:SetScript("OnEnter", RowTooltip)
		hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	for _, m in ipairs(MAPS) do NewHit(UI.rows[m.key], m.key, m.name, m) end
	NewHit(total, "all", "All battlegrounds")

	-- Hovering a role says why; these sit above the row areas
	for _, m in ipairs(MAPS) do
		local role = UI.rows[m.key].role
		local hit = CreateFrame("Frame", nil, box)
		hit:SetPoint("TOPLEFT", role, "TOPLEFT", -4, 3)
		hit:SetPoint("BOTTOMRIGHT", role, "BOTTOMRIGHT", 4, -3)
		hit:SetFrameLevel((box:GetFrameLevel() or 0) + 5)
		hit:EnableMouse(true)
		hit.roleKey = m.key
		hit:SetScript("OnEnter", RoleTooltip)
		hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end

	-- Your own results in battlegrounds shared with this player
	UI.history = NewText(f, "GameFontHighlightSmall", "CENTER")
	UI.history:SetPoint("TOP", box, "BOTTOM", 0, -8)

	UI.footnote = NewText(f, "GameFontDisableSmall", "LEFT")
	UI.footnote:SetPoint("BOTTOMLEFT", 18, 16)
	UI.footnote:SetText("* |cff1aff1aGreen|r if above the class median, |cffff1a1ared|r if below")
	UI.status = NewText(f, "GameFontDisableSmall", "RIGHT")
	UI.status:SetPoint("BOTTOMRIGHT", -18, 16)

	Layout()
	tinsert(UISpecialFrames, "BGCheckFrame")
end

local function Put(row, k, text, mineText, rate, muted, mineCode)
	local fs = row.cells[k]
	fs:SetText(WithMine(text, mineText, mineCode))
	if muted then SetColor(fs, GRAY)
	elseif rate == nil then SetColor(fs, row.base)
	elseif rate >= 1 then SetColor(fs, GREEN)
	else SetColor(fs, RED) end
end

local function FillRow(row, key, st, mineSt, class, healer, role, ref)
	local m, mm = Metrics(st), Metrics(mineSt)
	if not m then
		for _, c in ipairs(COLS) do Put(row, c.k, "-") end
		row.role:SetText("")
		return
	end
	local rated = m.g >= (key == "all" and MIN_GAMES_TOTAL or MIN_GAMES_MAP)
	local function rate(metric, v, lower)
		if not rated then return nil end
		return Rate(class, ref or key, metric, v, lower)
	end
	Put(row, "w", Int(m.w), mm and Int(mm.w))
	Put(row, "l", Int(m.l), mm and Int(mm.l))
	-- Win rate is judged around 50%, not against the class median.
	Put(row, "pct", Pct(m.win), mm and Pct(mm.win), m.win and (m.win >= 50 and 1 or 0) or nil, nil, mm and Mine(m.win, mm.win))
	Put(row, "kb", Num(m.kbg), mm and Num(mm.kbg), not healer and rate("kbg", m.kbg) or nil, healer and rated, mm and Mine(m.kbg, mm.kbg))
	Put(row, "hk", Num(m.hkg), mm and Num(mm.hkg), rate("hkg", m.hkg), nil, mm and Mine(m.hkg, mm.hkg))
	Put(row, "kd", Num(m.kd), mm and Num(mm.kd), not healer and rate("kd", m.kd) or nil, healer and rated, mm and Mine(m.kd, mm.kd))
	Put(row, "obj", Small(m.objg), mm and Small(mm.objg), rate("objg", m.objg), nil, mm and Mine(m.objg, mm.objg))
	row.role:SetText(role or "N/A")
	SetColor(row.role, role and role ~= "N/A" and row.base or GRAY)
end

function UI.Refresh()
	if not UI.frame then return end
	local rec = current and db.players[current]
	local s = rec and rec.s
	local class = rec and rec.class
	local kind = rec and Kind(rec)

	local me = myKey and db.players[myKey]
	local isMe = current == myKey
	local mine = db.vs and not isMe and me and me.s or nil
	local I = s and Insights(rec) or nil
	UI.insights = I
	local healer = I and I.healer or false

	-- Who they are
	UI.name:SetText(rec and rec.name or "")
	local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if color then
		UI.name:SetTextColor(color.r, color.g, color.b)
	else
		UI.name:SetTextColor(1, 1, 1)
	end
	-- Portrait
	local shown = false
	if rec then
		local unit = UI.unit
		local live = unit and UnitExists(unit) and rec.guid and UnitGUID(unit) == rec.guid
		if live and SetPortraitTexture then
			UI.portrait:SetTexCoord(0, 1, 0, 1)
			SetPortraitTexture(UI.portrait, unit)
			shown = true
		else
			local coords = class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
			if coords then
				UI.portrait:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
				UI.portrait:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
				shown = true
			end
		end
	end
	if shown then
		UI.portrait:Show()
		UI.portraitRing:Show()
	else
		UI.portrait:Hide()
		UI.portraitRing:Hide()
	end

	local who = {}
	if rec then
		if rec.race then who[#who + 1] = rec.race end
		if rec.className then who[#who + 1] = rec.className end
		if rec.spec then who[#who + 1] = rec.spec end
	end
	UI.who:SetText(table.concat(who, " "))

	local v = I and I.verdict
	if v then
		UI.verdict:SetText(healer and (v.text .. "  |cff808080Healer|r") or v.text)
		SetColor(UI.verdict, v.color)
	else
		UI.verdict:SetText("")
	end

	-- Summary strip
	local myRank = me and me.rankNum
	UI.info.rank.value:SetText(WithMine(RankText(rec and rec.rankName, rec and rec.rankNum), mine and RankShort(myRank),
		Mine(rec and rec.rankNum or 0, myRank or 0)))
	UI.info.hk.value:SetText(WithMine(Int(s and s.hk), mine and Int(mine.hk), mine and Mine(s and s.hk, mine.hk)))
	local duels = s and s.dw and s.dl and (s.dw + s.dl) or nil
	local myDuels = mine and mine.dw and mine.dl and (mine.dw + mine.dl) or nil
	UI.info.duels.value:SetText(WithMine(Int(duels), mine and Int(myDuels)))
	UI.info.duelPct.value:SetText(WithMine(Pct(DuelPct(s)), mine and Pct(DuelPct(mine)), mine and Mine(DuelPct(s), DuelPct(mine))))

	-- Insights
	for key, cell in pairs(UI.ins) do
		local one = I and I[key]
		if one then
			cell.value:SetText(one.text)
			SetColor(cell.value, one.color)
		else
			cell.value:SetText("-")
			SetColor(cell.value, GRAY)
		end
	end

	-- Map table
	UI.roleWhy = {}
	for _, m in ipairs(MAPS) do
		local role, why
		if s then role, why = MapRole(m, s[m.key], kind, healer) end
		UI.roleWhy[m.key] = { role, why }
		FillRow(UI.rows[m.key], m.key, s and s[m.key], mine and mine[m.key], kind, healer, role)
	end
	FillRow(UI.rows.all, "all", s and s.all, mine and mine.all, kind, healer, "", s and MixRef(s, kind))    -- roles are per map only

	local here = CurrentMapKey()
	local row = here and UI.rows[here]
	if row then
		UI.glow:ClearAllPoints()
		UI.glow:SetPoint("TOPLEFT", UI.box, "TOPLEFT", 6, row.y + 2)
		UI.glow:SetPoint("BOTTOMRIGHT", UI.box, "TOPRIGHT", -6, row.y - ROW_H + 3)
		UI.glow:Show()
	else
		UI.glow:Hide()
	end

	if isMe or not rec then
		UI.history:SetText("")
	else
		local met = MetWith(current, rec.guid)
		UI.history:SetText(("|cffffd100With you|r  %s        |cffffd100Against you|r  %s"):format(
			met and Record(met[1], met[2]) or "-", met and Record(met[3], met[4]) or "-"))
	end

	if isMe or not (me and me.s) then
		UI.compare:Disable()
	else
		UI.compare:Enable()
	end
	if mine then
		UI.compare:LockHighlight()
		UI.compareNote:Show()
	else
		UI.compare:UnlockHighlight()
		UI.compareNote:Hide()
	end

	UI.status:SetText(UI.statusOverride or "")
end

-- Room for the tabs that stick out on the right of the inspect window.
local TAB_ROOM = 66

local function TabRoom()
	local room = TAB_ROOM
	pcall(function()
		local edge = InspectFrame:GetRight()
		for _, child in ipairs({ InspectFrame:GetChildren() }) do
			local right = child:IsShown() and child:GetRight()
			if right and right > edge and right - edge < 150 then room = math.max(room, right - edge + 10) end
		end
	end)
	return room
end

local function InspectOffset()
	-- Classic-art panels carry an empty margin on the right of the texture.
	if InspectFrame and (InspectFrame.NineSlice or InspectFrame.Inset) then return 0 end
	return -32
end

local function Open(key, attach)
	Build()
	current = key
	UI.statusOverride = nil

	local f = UI.frame
	if attach and InspectFrame then
		UI.attached = true
		f:ClearAllPoints()
		local x, room = db.ax or 0, TabRoom() + InspectOffset()
		-- keep a place you dragged it to, unless it would sit under the tabs
		if x > -200 and x < room then x = room end
		f:SetPoint("TOPLEFT", InspectFrame, "TOPRIGHT", x, db.ay or -12)
	elseif UI.attached then
		UI.attached = false
		f:ClearAllPoints()
		f:SetPoint("CENTER")
	end
	f:Show()
	UI.Refresh()
end

------------------------------------------------------------------------
-- Requests
------------------------------------------------------------------------

local function Comparing()
	return AchievementFrameComparison and AchievementFrameComparison:IsShown()
end

local function RecordSelf()
	ResolveIDs()
	local key, name = UnitKey("player")
	if not key then return nil end
	myKey = key
	local rec = Touch("player", key, name)
	NoteRank(rec, "player")
	ReadSpec(rec, OwnConfigID())
	pcall(ReadGear, rec, "player")
	pcall(ReadOwnBis, rec)
	local stats = ReadAll(GetStatistic)
	if stats then Store(key, stats) end
	return key
end

-- Asks the game for a player's statistics; the answer arrives as an event.
-- auto = started by a mouseover, so the window is left alone.
local function StartRead(unit, key, auto)
	local guid = UnitGUID(unit)
	pending = { guid = guid, key = key, auto = auto }
	if not Comparing() and ClearAchievementComparisonUnit then
		ClearAchievementComparisonUnit()
	end
	if not pcall(SetAchievementComparisonUnit, unit) then
		pending = nil
		return false
	end
	C_Timer.After(5, function()
		if pending and pending.guid == guid then
			pending = nil
			if current == key and not auto then
				local rec = db.players[key]
				UI.statusOverride = not (rec and rec.s) and "No data" or nil
				UI.Refresh()
			end
		end
	end)
	return true
end

-- Rank and talents of someone else come with an inspect: the game's own
-- window, or one started here.
local inspectWait

local function ExpectInspect(unit, key)
	inspectWait = { key = key, guid = UnitGUID(unit), t = GetTime(), unit = unit }
end

local function InspectFresh()
	return inspectWait and GetTime() - inspectWait.t <= 15
end

local function TrySpec(w, attempt)
	if inspectWait ~= w or w.specDone then return end
	local rec = db.players[w.key]
	if rec and ReadSpec(rec, InspectConfigID()) then
		w.specDone = true
		if current == w.key then UI.Refresh() end
	elseif attempt < 3 then
		C_Timer.After(0.7, function() TrySpec(w, attempt + 1) end)
	end
end

local function TryGear(w, attempt)
	if inspectWait ~= w or not w.unit then return end
	local rec = db.players[w.key]
	local ok, complete = pcall(function()
		if not UnitExists(w.unit) or UnitGUID(w.unit) ~= w.guid then return true end
		return ReadGear(rec, w.unit)
	end)
	if current == w.key then UI.Refresh() end
	if (not ok or not complete) and attempt < 4 then
		C_Timer.After(0.6, function() TryGear(w, attempt + 1) end)
	end
end

local function OnInspectData(guid)
	if not InspectFresh() then return end
	local w = inspectWait
	if guid and w.guid and guid ~= w.guid then return end
	if RequestInspectHonorData then pcall(RequestInspectHonorData) end
	TrySpec(w, 1)
	C_Timer.After(0.5, function() TryGear(w, 1) end)
end

local function OnInspectHonor()
	if not InspectFresh() or inspectWait.rankDone or not GetInspectHonorData then return end
	local w = inspectWait
	local ok, _, _, _, _, _, _, rank = pcall(GetInspectHonorData)
	rank = ok and ValidRank(rank) or nil
	if not rank then return end
	w.rankDone = true
	local rec = db.players[w.key]
	if rec then SetRank(rec, rank) end
	if current == w.key then UI.Refresh() end
end

local function Request(unit, attach)
	if not UnitExists(unit) or not UnitIsPlayer(unit) then return end
	local key, name = UnitKey(unit)
	if not key then return end
	ResolveIDs()

	UI.unit = unit
	if UnitIsUnit(unit, "player") then
		RecordSelf()
		Open(key, attach)
		if not db.players[key].s then
			UI.statusOverride = "No data"
			UI.Refresh()
		end
		return
	end

	if not myKey or not (db.players[myKey] and db.players[myKey].s) then RecordSelf() end
	local rec = Touch(unit, key, name)
	NoteRank(rec, unit)
	Open(key, attach)
	if attach then ExpectInspect(unit, key) end

	UI.statusOverride = "..."
	UI.Refresh()
	if not StartRead(unit, key, false) then
		UI.statusOverride = "No data"
		UI.Refresh()
		return
	end

	-- Opened without the inspect window: start an inspect for rank and spec.
	if not attach and NotifyInspect and CanInspect and not (InspectFrame and InspectFrame:IsShown()) then
		local ok, can = pcall(CanInspect, unit)
		if ok and can then
			ExpectInspect(unit, key)
			pcall(NotifyInspect, unit)
		end
	end
end

local function OnComparisonReady(guid)
	if not pending then return end
	if guid and pending.guid and guid ~= pending.guid then return end
	local p = pending
	pending = nil

	local stats = ReadAll(GetComparisonStatistic)
	if not Comparing() and ClearAchievementComparisonUnit then
		ClearAchievementComparisonUnit()
	end
	if stats then Store(p.key, stats) end
	if current == p.key then
		local rec = db.players[p.key]
		UI.statusOverride = not (rec and rec.s) and "No data" or nil
		UI.Refresh()
	end
	if stats and Team.Refresh then Team.Refresh() end
	-- A mouseover read: rebuild the tooltip so the summary appears.
	if p.auto and stats then
		pcall(function()
			if GameTooltip:IsShown() and UnitExists("mouseover") and UnitGUID("mouseover") == p.guid then
				GameTooltip:SetUnit("mouseover")
			end
		end)
	end
end

------------------------------------------------------------------------
-- Tooltip summary
------------------------------------------------------------------------

local lastAuto = 0

local function AutoRead(unit, key, name)
	if pending or InCombatLockdown() or Comparing() then return end
	local now = GetTime()
	if now - lastAuto < 1 then return end
	lastAuto = now
	ResolveIDs()
	Touch(unit, key, name)
	StartRead(unit, key, true)
end

local function WinText(m)
	if not m or not m.win then return Colored("-", GRAY) end
	return Colored(Pct(m.win), m.win >= 50 and GREEN or RED)
end

-- Two lines: verdict, style and overall win rate, then either the map you
-- are in or every map's win rate.
local function TipLines(tooltip)
	if db.tip == false then return end
	local unit = "mouseover"
	if not UnitExists(unit) then
		local _, shown = tooltip:GetUnit()
		unit = shown
	end
	if not unit or not UnitExists(unit) or not UnitIsPlayer(unit) then return end
	local key, name = UnitKey(unit)
	if not key then return end

	local rec = db.players[key]
	local fresh = rec and rec.s and rec.t and (time() - rec.t) < STALE
	if not fresh and not UnitIsUnit(unit, "player") then AutoRead(unit, key, name) end
	rec = Freshest(key, name)    -- from the lists at once, also in a fight or from afar
	if not (rec and rec.s) then return end

	local I = Insights(rec)
	local m = Metrics(rec.s.all)
	if not (I.verdict and m) then return end

	local left = "|cffffd100BG|r  " .. Colored(I.verdict.text, I.verdict.color)
	if I.style then left = left .. ", " .. I.style.main end
	tooltip:AddDoubleLine(left, ("%s of %s"):format(WinText(m), Int(m.g)), 1, 1, 1, 1, 1, 1)

	local here = CurrentMapKey()
	local st = here and rec.s[here]
	if st then
		local map, mm = MAP_BY_KEY[here], Metrics(st)
		local role = MapRole(map, st, Kind(rec), I.healer)
		local right = ("KB %s  K/D %s"):format(Num(mm.kbg), Num(mm.kd))
		if role ~= "N/A" then right = right .. "  " .. role end
		tooltip:AddDoubleLine(("|cffffd100%s|r  %s of %s"):format(map.short, WinText(mm), Int(mm.g)), right, 1, 1, 1, 1, 1, 1)
	else
		local parts = {}
		for _, map in ipairs(MAPS) do
			local mm = Metrics(rec.s[map.key])
			parts[#parts + 1] = ("|cffffd100%s|r %s"):format(map.short, WinText(mm))
		end
		tooltip:AddLine(table.concat(parts, "   "), 1, 1, 1)
	end
	tooltip:Show()
end

local function HookTooltip()
	local function onUnit(tooltip)
		if tooltip ~= GameTooltip or not db then return end
		pcall(TipLines, tooltip)
	end
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, onUnit)
	elseif GameTooltip and GameTooltip.HookScript then
		pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", onUnit)
	end
end

------------------------------------------------------------------------
-- Battleground session: scoreboard, results, your own match history
------------------------------------------------------------------------

local bg    -- the battleground you are in: { map, mapName, enteredAt, startedAt, marks, saved, record }

local function InBattleground()
	local _, instanceType = IsInInstance()
	return instanceType == "pvp"
end

local function ScoreboardOpen()
	for _, name in ipairs({ "PVPMatchScoreboard", "PVPMatchResults", "WorldStateScoreFrame" }) do
		local f = _G[name]
		if f and f.IsShown and f:IsShown() then return true end
	end
	return false
end

-- Asks for fresh scores. The game's scoreboard tabs also limit what addons
-- are given, so both teams are asked for unless the scoreboard is open.
local function AskScores()
	if not ScoreboardOpen() and SetBattlefieldScoreFaction then pcall(SetBattlefieldScoreFaction, -1) end
	if RequestBattlefieldScoreData then pcall(RequestBattlefieldScoreData) end
end

-- The scoreboard as plain rows; faction is 0 Horde, 1 Alliance.
local function ScoreRows()
	local rows = {}
	local n = Plain(GetNumBattlefieldScores and GetNumBattlefieldScores()) or 0
	for i = 1, n do
		local r
		if C_PvP and C_PvP.GetScoreInfo then
			local info = C_PvP.GetScoreInfo(i)
			if type(info) == "table" then
				r = {
					name = Plain(info.name), guid = Plain(info.guid), faction = Plain(info.faction), class = Plain(info.classToken),
					rank = ValidRank(info.honorLevel),    -- in Forever this is the PvP rank, and it is never hidden
					kb = Plain(info.killingBlows), hk = Plain(info.honorableKills), deaths = Plain(info.deaths),
					honor = Plain(info.honorGained), damage = Plain(info.damageDone), healing = Plain(info.healingDone),
					stats = {},
				}
				local stats = Plain(info.stats)
				if type(stats) == "table" then
					for j, st in ipairs(stats) do
						if type(st) == "table" then
							r.stats[j] = { name = Plain(st.name), value = Plain(st.pvpStatValue) }
						end
					end
				end
			end
		elseif GetBattlefieldScore then
			local name, kb, hk, deaths, honor, faction, _, _, _, class, damage, healing = GetBattlefieldScore(i)
			r = { name = name, faction = faction, class = class, kb = kb, hk = hk, deaths = deaths,
				honor = honor, damage = damage, healing = healing, stats = {} }
		end
		if r and type(r.name) == "string" and (r.faction == 0 or r.faction == 1) then
			rows[#rows + 1] = r
		end
	end
	return rows
end

-- Your own row and your side.
local function FindMe(rows)
	local first, last = UnitName("player")
	local full = (last and last ~= "") and (first .. " " .. last) or first
	local guid = UnitGUID("player")
	for _, r in ipairs(rows) do
		if (r.guid and r.guid == guid) or r.name == full or NameKey(r.name) == myKey then
			return r, r.faction
		end
	end
	return nil, (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and 0 or 1
end

local function Ordinal(n)
	if n == 1 then return "1st" elseif n == 2 then return "2nd" elseif n == 3 then return "3rd" end
	return n .. "th"
end

-- What you did in one match, from your scoreboard line.
local function MatchRole(mine, dmgRank, healRank)
	local caps, returns, assaults, defends = 0, 0, 0, 0
	for i, st in ipairs(mine.stats) do
		local name, v = (st.name or ""):lower(), st.value or 0
		if name:find("return", 1, true) then returns = returns + v
		elseif name:find("assault", 1, true) then assaults = assaults + v
		elseif name:find("defend", 1, true) then defends = defends + v
		elseif name:find("captur", 1, true) then caps = caps + v
		elseif name == "" and bg and bg.map == "wsg" then    -- unnamed columns: captures, then returns
			if i == 1 then caps = caps + v elseif i == 2 then returns = returns + v end
		end
	end
	if caps >= 1 then
		return "Flag carrier", ("%d flag capture%s."):format(caps, caps == 1 and "" or "s")
	elseif assaults >= 2 then
		return "Base capper", ("%d bases or towers assaulted."):format(assaults)
	elseif returns + defends >= 2 then
		return "Defender", ("%d flag returns and defends."):format(returns + defends)
	elseif (mine.healing or 0) > (mine.damage or 0) and healRank and healRank <= 3 then
		return "Healer", ("%s healing on your team."):format(Ordinal(healRank))
	elseif dmgRank and dmgRank <= 3 then
		return "Fighter", ("%s damage on your team."):format(Ordinal(dmgRank))
	end
	return "N/A", "No objectives and outside the top three for damage and healing."
end

local AVG_KEYS = { "damage", "healing", "kb", "hk", "deaths", "honor" }

-- Your averages over your last recorded games on a map.
local function MapAverages(map)
	local sum, n = {}, 0
	for _, r in ipairs(db.matches) do
		if r.map == map then
			n = n + 1
			for _, k in ipairs(AVG_KEYS) do sum[k] = (sum[k] or 0) + (r[k] or 0) end
			if n >= 50 then break end
		end
	end
	if n == 0 then return nil, 0 end
	for k, v in pairs(sum) do sum[k] = v / n end
	return sum, n
end

-- Kills and deaths have a lifetime average per map in the game's statistics;
-- damage, healing and honor do not, so those come from recorded games.
-- counted = the match itself, when the statistics already include it.
local function AddLifetime(avg, map, counted)
	local me = myKey and db.players[myKey]
	local st = me and me.s and me.s[map]
	if not st then return avg end
	local g = st.g - (counted and 1 or 0)
	if g < 1 then return avg end
	avg = avg or {}
	for key, field in pairs({ kb = "kb", hk = "hk", deaths = "d" }) do
		if st[field] then
			avg[key] = math.max(0, st[field] - (counted and counted[key] or 0)) / g
		end
	end
	return avg
end

-- Records the finished match: your results with and against everyone in it,
-- and your own line for the recap.
local function SaveMatch(winner, duration)
	if not bg or bg.saved then return end
	winner = Plain(winner)
	if winner == nil then return end
	local rows = ScoreRows()
	if #rows < 2 then return end
	local mine, side = FindMe(rows)
	bg.saved = true

	local result = "draw"
	if winner == 0 or winner == 1 then result = (winner == side) and "win" or "loss" end

	local team = {}
	local found = { 0, 0, 0, 0 }    -- in the lists and in total: your team, enemies
	for _, r in ipairs(rows) do
		if r.faction == side then team[#team + 1] = r end
		if r ~= mine then
			local at = r.faction == side and 1 or 3
			found[at + 1] = found[at + 1] + 1
			if PublicRecord(r.name) then found[at] = found[at] + 1 else NoteName(r.name, "b") end
		end
		if r ~= mine and result ~= "draw" then
			local e = MetWith(NameKey(r.name), r.guid, true)
			local won = result == "win"
			local idx = (r.faction == side) and (won and 1 or 2) or (won and 3 or 4)
			e[idx] = e[idx] + 1
		end
	end
	if not mine then return end

	duration = Plain(duration)
	if not duration and GetBattlefieldInstanceRunTime then
		local ms = Plain(GetBattlefieldInstanceRunTime())
		duration = ms and ms > 0 and ms / 1000 or nil
	end
	if not duration then duration = GetTime() - (bg.startedAt or bg.enteredAt) end

	local dmgRank, healRank = 1, 1
	for _, r in ipairs(team) do
		if (r.damage or 0) > (mine.damage or 0) then dmgRank = dmgRank + 1 end
		if (r.healing or 0) > (mine.healing or 0) then healRank = healRank + 1 end
	end

	local map = bg.map or "other"
	local rec = {
		t = time(), map = map, mapName = bg.mapName or "Battleground", result = result,
		sec = math.floor(duration + 0.5),
		damage = mine.damage or 0, healing = mine.healing or 0, kb = mine.kb or 0, hk = mine.hk or 0,
		deaths = mine.deaths or 0, honor = mine.honor or 0,
		dmgRank = dmgRank, healRank = healRank, team = #team, found = found,
	}
	rec.role, rec.roleWhy = MatchRole(mine, dmgRank, healRank)
	rec.avg, rec.avgGames = MapAverages(map)
	rec.avg = AddLifetime(rec.avg, map)    -- read when you entered, so without this match

	local st = db.streak[map]
	if not st then
		st = { cur = 0, best = 0 }
		db.streak[map] = st
	end
	rec.streakBefore = st.cur
	if result == "win" then
		st.cur = st.cur + 1
		if st.cur > st.best then st.best = st.cur end
	elseif result == "loss" then
		st.cur = 0
	end
	rec.streak, rec.streakBest = st.cur, st.best

	table.insert(db.matches, 1, rec)
	while #db.matches > 300 do table.remove(db.matches) end
	bg.record = rec
end

-- Marks of Honor arrive as loot when the match ends. The chat shows everyone's,
-- so only the lines that start like your own count ("You receive loot: ").
local OnLoot
do
	local MARK_ITEMS = { "item:20558:", "item:20559:", "item:20560:" }
	local mine

	local function Mine(msg)
		if not mine then
			mine = {}
			for _, key in ipairs({ "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF", "LOOT_ITEM_CREATED_SELF" }) do
				local start = type(_G[key]) == "string" and _G[key]:match("^(.-)%%")
				if start and start ~= "" then mine[#mine + 1] = start end
			end
			if #mine == 0 then mine[1] = "You " end
		end
		for _, start in ipairs(mine) do
			if msg:sub(1, #start) == start then return true end
		end
		return false
	end

	function OnLoot(msg)
		msg = Plain(msg)
		if not bg or type(msg) ~= "string" or not Mine(msg) then return end
		local isMark = msg:find("Mark of Honor", 1, true) ~= nil
		for _, id in ipairs(MARK_ITEMS) do
			if msg:find(id, 1, true) then isMark = true end
		end
		if isMark then
			bg.marks = bg.marks + (tonumber(msg:match("|h|rx(%d+)")) or 1)
		end
	end
end

------------------------------------------------------------------------
-- Recap card after a battleground
------------------------------------------------------------------------

do

local RECAP_ROWS = {
	{ "damage", "Damage" }, { "healing", "Healing" }, { "kb", "Killing blows" },
	{ "hk", "Honorable kills" }, { "deaths", "Deaths", true }, { "honor", "Honor" },
}
local ARROW_UP = "|TInterface\\Buttons\\Arrow-Up-Up:12:12:0:0:32:32:0:32:0:32:%d:%d:%d|t"
local ARROW_DOWN = "|TInterface\\Buttons\\Arrow-Down-Up:12:12:0:0:32:32:0:32:0:32:%d:%d:%d|t"

local function Clock(sec)
	return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end

-- Arrow and change against your average; green when you did better.
local function Trend(value, avg, lowerIsBetter)
	if not avg then return "|cff808080-|r" end
	if avg == 0 and value == 0 then return "|cff808080=|r" end
	local up = value > avg
	if value == avg then return "|cff808080=|r" end
	local better = up
	if lowerIsBetter then better = not up end
	local c = better and GREEN or RED
	local r, g, b = math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255)
	local change = avg > 0 and ("%+d%%"):format(math.floor((value - avg) / avg * 100 + 0.5)) or "new"
	return (up and ARROW_UP or ARROW_DOWN):format(r, g, b) .. " " .. Colored(change, c)
end

local function BuildRecap()
	if Recap.frame then return end
	local f = NewBackdropFrame("BGCheckRecapFrame", UIParent, BACKDROP_DIALOG)
	f:SetBackdropColor(0, 0, 0, BG_ALPHA)
	f:SetSize(380, 316)
	f:SetPoint("TOP", UIParent, "TOP", 0, -110)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	f:Hide()
	Recap.frame = f

	local header = f:CreateTexture(nil, "ARTWORK")
	header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
	header:SetSize(256, 64)
	header:SetPoint("TOP", 0, 12)
	local title = NewText(f, "GameFontNormal", "CENTER")
	title:SetPoint("TOP", header, "TOP", 0, -14)
	title:SetText("BG Check")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)

	Recap.map = NewText(f, "GameFontNormalLarge", "CENTER")
	Recap.map:SetPoint("TOP", 0, -30)
	Recap.result = NewText(f, "GameFontHighlight", "CENTER")
	Recap.result:SetPoint("TOP", 0, -50)

	local box = NewBox(f, ROW_H * 7 + 16)
	box:SetWidth(356)
	box:SetPoint("TOP", 0, -72)
	local function cell(x, y, font, justify, anchor)
		local fs = NewText(box, font, justify)
		fs:SetPoint(anchor, box, "TOPLEFT", x, y)
		return fs
	end
	cell(150, -8, "GameFontNormalSmall", "RIGHT", "TOPRIGHT"):SetText("This game")
	cell(240, -8, "GameFontNormalSmall", "RIGHT", "TOPRIGHT"):SetText("Your average")
	cell(346, -8, "GameFontNormalSmall", "RIGHT", "TOPRIGHT"):SetText("Change")
	Recap.rows = {}
	for i, def in ipairs(RECAP_ROWS) do
		local y = -8 - ROW_H * i
		local row = {}
		cell(10, y, "GameFontNormalSmall", "LEFT", "TOPLEFT"):SetText(def[2])
		row.value = cell(150, y, "GameFontHighlightSmall", "RIGHT", "TOPRIGHT")
		row.avg = cell(240, y, "GameFontHighlightSmall", "RIGHT", "TOPRIGHT")
		row.trend = cell(346, y, "GameFontHighlightSmall", "RIGHT", "TOPRIGHT")
		Recap.rows[def[1]] = row
	end

	local function line(y, label)
		local l = NewText(f, "GameFontNormalSmall", "LEFT")
		l:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 10, y)
		l:SetText(label)
		local v = NewText(f, "GameFontHighlightSmall", "LEFT")
		v:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 70, y)
		return v, l
	end
	Recap.role = line(-10, "Role")
	Recap.place = line(-26, "Placed")
	Recap.marks = line(-42, "Marks")
	Recap.streak = line(-58, "Streak")

	local hit = CreateFrame("Frame", nil, f)
	hit:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 6, -8)
	hit:SetSize(340, ROW_H)
	hit:EnableMouse(true)
	hit:SetScript("OnEnter", function(self)
		local rec = Recap.rec
		if not rec then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(rec.role, 1, 1, 1)
		GameTooltip:AddLine(rec.roleWhy or "", 1, 0.82, 0, true)
		GameTooltip:Show()
	end)
	hit:SetScript("OnLeave", function() GameTooltip:Hide() end)

	Recap.note = NewText(f, "GameFontDisableSmall", "CENTER")
	Recap.note:SetPoint("BOTTOM", 0, 16)
	tinsert(UISpecialFrames, "BGCheckRecapFrame")
end

function Recap.Show(rec)
	if not rec then return end
	BuildRecap()
	Recap.rec = rec
	if not (rec.avg and rec.avg.kb) then rec.avg = AddLifetime(rec.avg, rec.map, rec) end    -- saved by an older version
	Recap.map:SetText(rec.mapName)
	local word, c = "Draw", WHITE
	if rec.result == "win" then word, c = "Victory", GREEN elseif rec.result == "loss" then word, c = "Defeat", RED end
	Recap.result:SetText(Colored(word, c) .. "   " .. Clock(rec.sec or 0))

	for _, def in ipairs(RECAP_ROWS) do
		local key, row = def[1], Recap.rows[def[1]]
		local avg = rec.avg and rec.avg[key]
		row.value:SetText(Int(rec[key]))
		row.avg:SetText(avg and (avg < 100 and Num(avg) or Int(math.floor(avg + 0.5))) or "-")
		row.trend:SetText(Trend(rec[key] or 0, avg, def[3]))
	end

	Recap.role:SetText(rec.role or "N/A")
	Recap.place:SetText(("%s damage, %s healing of %d on your team"):format(Ordinal(rec.dmgRank or 1), Ordinal(rec.healRank or 1), rec.team or 0))
	Recap.marks:SetText(rec.marks and rec.marks > 0 and tostring(rec.marks) or "-")
	if rec.result == "win" then
		Recap.streak:SetText(Colored(("%s win in a row here"):format(Ordinal(rec.streak or 1)), GREEN) .. ("   (best %d)"):format(rec.streakBest or 1))
	elseif rec.result == "loss" and (rec.streakBefore or 0) > 0 then
		Recap.streak:SetText(Colored(("Streak of %d ended"):format(rec.streakBefore), RED) .. ("   (best %d)"):format(rec.streakBest or 0))
	else
		Recap.streak:SetText(("No streak   (best %d)"):format(rec.streakBest or 0))
	end

	if rec.avgGames and rec.avgGames > 0 then
		Recap.note:SetText("")
	else
		Recap.note:SetText("Damage, healing and honor averages start next game")
	end
	Recap.frame:Show()
end

end

------------------------------------------------------------------------
-- Team overview: both teams of the battleground you are in
------------------------------------------------------------------------

do

local TEAM_ROWS = 15
local TEAM_NAME_W = 132
local TEAM_COLS = {
	{ k = "rank",    t = "Rank",    w = 40, left = true },
	{ k = "verdict", t = "Verdict", w = 64, left = true },
	{ k = "g",       t = "Games",   w = 40 },
	{ k = "pct",     t = "Win %",   w = 44 },
	{ k = "kb",      t = "KB/g*",   w = 46 },
	{ k = "hk",      t = "HK/g*",   w = 46 },
	{ k = "kd",      t = "K/D*",    w = 42 },
	{ k = "obj",     t = "Obj/g*",  w = 50 },
	{ k = "role",    t = "Role",    w = 86, left = true },
	{ k = "met",     t = "",        w = 52 },
	{ k = "metPct",  t = "",        w = 58 },
}
local TEAM_HELP = {
	rank = HELP.rank,
	verdict = { "Verdict against their class" },
	g = { "Games on this map" },
	pct = HELP.pct, kb = HELP.kb, hk = HELP.hk, kd = HELP.kd, obj = HELP.obj, role = HELP.role,
}
local VERDICT_ORDER = { Carry = 4, Solid = 3, Average = 2, Weak = 1, New = 0 }

Team.tab = "enemy"
Team.offset = 0

-- The players of one side with their stored numbers for this map.
local function TeamList(side)
	local list = {}
	local roster = Team.roster or {}
	local mapKey = Team.map or "all"
	for _, r in ipairs(roster) do
		local isMine = r.faction == Team.side
		if not r.me and (side == "mine") == isMine then    -- your own line is pinned on top
			local key = NameKey(r.name)
			local rec = Freshest(key, r.name)
			local e = { name = r.name, class = r.class or (rec and rec.class), key = key, rec = rec,
				met = MetWith(key, r.guid or (rec and rec.guid)), order = -1, kbg = -1 }
			if rec and InBattleground() then rec.hostile = not isMine end    -- the roster knows the side
			if rec and r.rank then SetRank(rec, r.rank) end
			e.rank = r.rank or (rec and (rec.rankNum or rec.publicRank))
			if rec and rec.s then
				e.st = rec.s[mapKey] or rec.s.all
				e.m = Metrics(e.st)
				e.I = Insights(rec)
				e.role = ""
				if MAP_BY_KEY[mapKey] then
					e.role, e.roleWhy = MapRole(MAP_BY_KEY[mapKey], e.st, Kind(rec), e.I.healer)
				end
				e.order = e.I.verdict and VERDICT_ORDER[e.I.verdict.text] or -1
				e.kbg = e.m and e.m.kbg or -1
			end
			list[#list + 1] = e
		end
	end
	table.sort(list, function(a, b)
		if a.order ~= b.order then return a.order > b.order end
		if a.kbg ~= b.kbg then return a.kbg > b.kbg end
		if (a.rank or 0) ~= (b.rank or 0) then return (a.rank or 0) > (b.rank or 0) end
		return a.name < b.name
	end)
	return list
end

local function TeamCell(row, k, text, color)
	local fs = row.cells[k]
	fs:SetText(text)
	SetColor(fs, color or WHITE)
end

local function RateColor(rate)
	if rate == nil then return WHITE end
	return rate >= 1 and GREEN or RED
end

local function TeamFill(row, e, enemy)
	row.entry = e
	row.name:SetText(e.name)
	local cc = e.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[e.class]
	if cc then row.name:SetTextColor(cc.r, cc.g, cc.b) else row.name:SetTextColor(1, 1, 1) end

	local ranked = e.rank and e.rank > 0
	TeamCell(row, "rank", ranked and RankShort(e.rank) or "-", ranked and WHITE or GRAY)
	local mapKey = Team.map or "all"
	local m, I = e.m, e.I
	if not m then
		TeamCell(row, "verdict", enemy and "No data" or "Not loaded", GRAY)
		for _, k in ipairs({ "g", "pct", "kb", "hk", "kd", "obj", "role" }) do TeamCell(row, k, "-", GRAY) end
	else
		local v = I and I.verdict
		TeamCell(row, "verdict", v and v.text or "-", v and v.color or GRAY)
		local class, healer = Kind(e.rec), I and I.healer
		local rated = m.g >= (mapKey == "all" and MIN_GAMES_TOTAL or MIN_GAMES_MAP)
		local function rate(metric, value, lower)
			if not rated then return nil end
			return Rate(class, mapKey == "all" and MixRef(e.rec.s, class) or mapKey, metric, value, lower)
		end
		TeamCell(row, "g", Int(m.g))
		TeamCell(row, "pct", Pct(m.win), m.win and (m.win >= 50 and GREEN or RED) or GRAY)
		TeamCell(row, "kb", Num(m.kbg), healer and GRAY or RateColor(rate("kbg", m.kbg)))
		TeamCell(row, "hk", Num(m.hkg), RateColor(rate("hkg", m.hkg)))
		TeamCell(row, "kd", Num(m.kd), healer and GRAY or RateColor(rate("kd", m.kd)))
		TeamCell(row, "obj", Small(m.objg), RateColor(rate("objg", m.objg)))
		TeamCell(row, "role", e.role or "", (e.role and e.role ~= "N/A") and WHITE or GRAY)
	end

	-- Your history with them: games, then the win rate that matters.
	local met = e.met
	if e.you or not met then
		TeamCell(row, "met", "-", GRAY)
		TeamCell(row, "metPct", "-", GRAY)
	elseif enemy then
		local n = met[3] + met[4]
		TeamCell(row, "met", n > 0 and tostring(n) or "-", n > 0 and WHITE or GRAY)
		local theirs = n > 0 and met[4] / n * 100 or nil    -- games they beat you
		TeamCell(row, "metPct", Pct(theirs), theirs and (theirs >= 50 and RED or GREEN) or GRAY)
	else
		local n = met[1] + met[2]
		TeamCell(row, "met", n > 0 and tostring(n) or "-", n > 0 and WHITE or GRAY)
		local yours = n > 0 and met[1] / n * 100 or nil
		TeamCell(row, "metPct", Pct(yours), yours and (yours >= 50 and GREEN or RED) or GRAY)
	end
	row.frame:Show()
end

local function TeamRowTooltip(self)
	local e = self.row.entry
	if not e then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(e.name, 1, 1, 1)
	if e.I then
		local v = e.I.verdict
		if v then GameTooltip:AddLine(v.text .. (e.I.style and ", " .. e.I.style.main or ""), v.color[1], v.color[2], v.color[3]) end
		if e.I.advice and not e.you then GameTooltip:AddLine(e.I.advice.text, 1, 0.82, 0, true) end
	else
		GameTooltip:AddLine("No statistics", 0.5, 0.5, 0.5)
	end
	if e.met and not e.you then
		GameTooltip:AddLine(("With you %s   Against you %s"):format(Record(e.met[1], e.met[2]), Record(e.met[3], e.met[4])), 0.5, 0.5, 0.5)
	end
	
	GameTooltip:Show()
end

local function NewTeamRow(box, y, font)
	local row = { cells = {} }
	row.frame = CreateFrame("Button", nil, box)
	row.frame:SetPoint("TOPLEFT", box, "TOPLEFT", 6, y + 2)
	row.frame:SetPoint("BOTTOMRIGHT", box, "TOPRIGHT", -6, y - ROW_H + 3)
	row.frame.row = row
	row.name = NewText(row.frame, font, "LEFT")
	row.name:SetPoint("TOPLEFT", box, "TOPLEFT", 10, y)
	row.name:SetWidth(TEAM_NAME_W - 6)
	row.name:SetWordWrap(false)
	local x = 10 + TEAM_NAME_W
	for _, c in ipairs(TEAM_COLS) do
		local fs = NewText(row.frame, font, c.left and "LEFT" or "RIGHT")
		if c.left then
			fs:SetPoint("TOPLEFT", box, "TOPLEFT", x + 8, y)
			x = x + c.w
		else
			x = x + c.w
			fs:SetPoint("TOPRIGHT", box, "TOPLEFT", x, y)
		end
		row.cells[c.k] = fs
	end
	row.width = x + 10
	return row
end

local function BuildTeam()
	if Team.frame then return end
	local f = NewBackdropFrame("BGCheckTeamFrame", UIParent, BACKDROP_DIALOG)
	f:SetBackdropColor(0, 0, 0, BG_ALPHA)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(_, delta)
		Team.offset = math.max(0, Team.offset - delta)
		Team.Refresh()
	end)
	f:Hide()
	Team.frame = f

	local header = f:CreateTexture(nil, "ARTWORK")
	header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
	header:SetSize(256, 64)
	header:SetPoint("TOP", 0, 12)
	local title = NewText(f, "GameFontNormal", "CENTER")
	title:SetPoint("TOP", header, "TOP", 0, -14)
	title:SetText("BG Check")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)

	Team.title = NewText(f, "GameFontHighlight", "CENTER")
	Team.title:SetPoint("TOP", 0, -30)

	local boxH = ROW_H * (TEAM_ROWS + 2) + 22
	local box = NewBox(f, boxH)
	box:SetPoint("TOP", 0, -50)
	Team.box = box

	local head = NewTeamRow(box, -8, "GameFontNormalSmall")
	head.frame:EnableMouse(false)
	head.name:SetText("Player")
	SetColor(head.name, GOLD)
	for _, c in ipairs(TEAM_COLS) do
		head.cells[c.k]:SetText(c.t)
		if TEAM_HELP[c.k] then NewHelp(box, head.cells[c.k], TEAM_HELP[c.k]) end
	end
	Team.head = head
	Team.metHelp = NewHelp(box, head.cells.met, { "", "" })
	Team.metPctHelp = NewHelp(box, head.cells.metPct, { "", "" })

	-- Your own line, always on top
	Team.youRow = NewTeamRow(box, -8 - ROW_H, "GameFontNormalSmall")
	Team.youRow.frame:SetScript("OnEnter", TeamRowTooltip)
	Team.youRow.frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
	local rule = box:CreateTexture(nil, "ARTWORK")
	rule:SetColorTexture(1, 0.82, 0, 0.35)
	rule:SetHeight(1)
	rule:SetPoint("TOPLEFT", 10, -8 - ROW_H * 2 + 1)
	Team.rule = rule

	Team.rows = {}
	for i = 1, TEAM_ROWS do
		local row = NewTeamRow(box, -12 - ROW_H * (i + 1), "GameFontHighlightSmall")
		row.frame:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		row.frame:SetScript("OnEnter", TeamRowTooltip)
		row.frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row.frame:SetScript("OnClick", function(self)
			local e = self.row.entry
			if e and e.rec and e.rec.s then
				UI.unit = nil    -- opened from the list: no unit in view to take a face from
				Open(e.key, false)
			end
		end)
		Team.rows[i] = row
	end

	local boxW = head.width
	box:SetWidth(boxW)
	rule:SetWidth(boxW - 20)
	f:SetSize(boxW + 24, 50 + boxH + 62)

	-- Tabs, bottom left
	local function tab(key, text, x)
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(96, 22)
		b:SetPoint("BOTTOMLEFT", x, 16)
		b:SetText(text)
		b:SetScript("OnClick", function()
			Team.tab, Team.offset, Team.picked = key, 0, true
			if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
			Team.Refresh()
		end)
		return b
	end
	Team.tabs = { enemy = tab("enemy", "Enemy team", 18), mine = tab("mine", "Your team", 118) }


	Team.status = NewText(f, "GameFontDisableSmall", "CENTER")
	Team.status:SetPoint("BOTTOM", 0, 44)
	Team.foot = NewText(f, "GameFontDisableSmall", "CENTER")
	Team.foot:SetPoint("BOTTOM", 0, 22)
	Team.foot:SetText("* |cff1aff1aGreen|r above the class median, |cffff1a1ared|r below")
	tinsert(UISpecialFrames, "BGCheckTeamFrame")
end

-- Takes the roster from the scoreboard while you are in a battleground.
local function UpdateRoster()
	if not InBattleground() then return end
	local rows = ScoreRows()
	if #rows == 0 then return end
	local mine, side = FindMe(rows)
	if mine then mine.me = true end
	Team.roster, Team.side = rows, side
	for _, r in ipairs(rows) do NoteName(r.name, "b") end
	Team.map = bg and bg.map or CurrentMapKey()
	Team.mapName = bg and bg.mapName or "Battleground"
end

function Team.Refresh()
	if not (Team.frame and Team.frame:IsShown()) then return end
	UpdateRoster()
	if not Team.picked and Team.roster then    -- your team until the game shows the enemies
		local tab = "mine"
		for _, r in ipairs(Team.roster) do
			if r.faction ~= Team.side then tab = "enemy" break end
		end
		if tab ~= Team.tab then Team.tab, Team.offset = tab, 0 end
	end
	local enemy = Team.tab == "enemy"
	local list = TeamList(enemy and "enemy" or "mine")

	Team.title:SetText(("%s: %s"):format(Team.roster and Team.mapName or "No battleground", enemy and "enemy team" or "your team"))
	Team.head.cells.met:SetText(enemy and "Vs you" or "With you")
	Team.head.cells.metPct:SetText(enemy and "They won" or "You won")
	Team.metHelp.help = enemy and { "Games against you" }
		or { "Games on your team" }
	Team.metPctHelp.help = enemy and { "How often they beat you" }
		or { "How often you won together" }
	for key, b in pairs(Team.tabs) do
		if key == Team.tab then b:LockHighlight() else b:UnlockHighlight() end
	end

	-- Your own line
	local me = myKey and db.players[myKey]
	if me and me.s then
		local mapKey = Team.map or "all"
		local e = { name = me.name or "You", class = me.class, key = myKey, rec = me, you = true, rank = me.rankNum }
		e.st = me.s[mapKey] or me.s.all
		e.m, e.I = Metrics(e.st), Insights(me)
		e.role = ""
		if MAP_BY_KEY[mapKey] then e.role, e.roleWhy = MapRole(MAP_BY_KEY[mapKey], e.st, Kind(me), e.I.healer) end
		TeamFill(Team.youRow, e, enemy)
	else
		Team.youRow.frame:Hide()
	end

	local maxOffset = math.max(0, #list - TEAM_ROWS)
	if Team.offset > maxOffset then Team.offset = maxOffset end
	local loaded = 0
	for _, e in ipairs(list) do if e.m then loaded = loaded + 1 end end
	for i = 1, TEAM_ROWS do
		local e = list[i + Team.offset]
		if e then TeamFill(Team.rows[i], e, enemy) else
			Team.rows[i].entry = nil
			Team.rows[i].frame:Hide()
		end
	end

	if not Team.roster then
		Team.status:SetText("Both teams appear here when you are in a battleground.")
	else
		local text = ("%d of %d loaded"):format(loaded, #list)
		if #list > TEAM_ROWS then
			text = text .. (", showing %d-%d (scroll for more)"):format(Team.offset + 1, math.min(#list, Team.offset + TEAM_ROWS))
		end
		if enemy then
			local date, old = PublicInfo()
			if date then
				text = text .. ". Statistics from Blizzard, " .. date
			elseif old then
				text = text .. ". Update BG Check: the enemy statistics are too old"
			elseif loaded < #list then
				text = text .. ". No enemy statistics for your region yet"
			end
		elseif loaded < #list then
			text = text .. ". Players load when they are in view."
		end
		Team.status:SetText(text)
	end
end

function Team.Open()
	BuildTeam()
	Team.frame:Show()
	if InBattleground() then AskScores() end
	Team.Refresh()
end

function Team.Toggle()
	if Team.frame and Team.frame:IsShown() then Team.frame:Hide() else Team.Open() end
end

end

-- Reads one player at a time while you are in a battleground: your team
-- first, then enemies on nameplates, your target and mouseover.
local tried = {}
local loaderTime, scoreTime = 0, 0

local function LoadCandidate(unit)
	if not Plain(UnitExists(unit)) or not UnitIsPlayer(unit) or UnitIsUnit(unit, "player") then return false end
	local key, name = UnitKey(unit)
	if not key then return false end
	local rec = db.players[key]
	if rec and rec.s and rec.t and time() - rec.t < STALE then return false end
	if tried[key] and GetTime() - tried[key] < 60 then return false end
	tried[key] = GetTime()
	ResolveIDs()
	local touched = Touch(unit, key, name)
	NoteRank(touched, unit)
	return StartRead(unit, key, true)
end

local function LoadNext()
	if pending or Comparing() then return end
	for i = 1, 40 do
		local ok, started = pcall(LoadCandidate, "raid" .. i)
		if ok and started then return end
	end
	for i = 1, 40 do
		local ok, started = pcall(LoadCandidate, "nameplate" .. i)
		if ok and started then return end
	end
	for _, unit in ipairs({ "target", "mouseover", "focus" }) do
		local ok, started = pcall(LoadCandidate, unit)
		if ok and started then return end
	end
end

local function OnUpdate(_, elapsed)
	if not bg then return end
	loaderTime, scoreTime = loaderTime + elapsed, scoreTime + elapsed
	if loaderTime >= 1.2 then
		loaderTime = 0
		LoadNext()
	end
	if scoreTime >= 10 then
		scoreTime = 0
		if Team.frame and Team.frame:IsShown() then AskScores() end
	end
end

local function EnterBattleground()
	bg = { map = CurrentMapKey(), mapName = Plain((GetInstanceInfo())) or "Battleground", enteredAt = GetTime(), marks = 0 }
	Team.roster, Team.offset, Team.picked = nil, 0, false
	print("|cffffd100BG Check:|r type /bgc team to show the team overview.")
	if db.teamAuto ~= false then Team.Open() end
	AskScores()
end

local function LeaveBattleground()
	C_Timer.After(15, function() if IsInGuild and IsInGuild() then ShareNames("GUILD") end end)
	local rec = bg.record
	if rec then rec.marks = bg.marks end
	bg = nil
	if rec and db.recap ~= false then
		C_Timer.After(1.5, function() Recap.Show(rec) end)
	end
end

local function OnMatchComplete(winner, duration)
	if not bg then return end
	if Plain(winner) == nil and C_PvP and C_PvP.GetActiveMatchWinner then
		winner = C_PvP.GetActiveMatchWinner()
	end
	bg.winner, bg.duration = winner, duration
	AskScores()
	pcall(SaveMatch, winner, duration)
	C_Timer.After(2, function()
		if not bg then return end
		pcall(SaveMatch, winner, duration)
		ShareNames("INSTANCE_CHAT")
	end)
end

local function OnScoreUpdate()
	if bg and not bg.saved then
		local winner = bg.winner
		if Plain(winner) == nil and GetBattlefieldWinner then winner = GetBattlefieldWinner() end
		if Plain(winner) ~= nil then pcall(SaveMatch, winner, bg.duration) end
	end
	if Team.frame and Team.frame:IsShown() then pcall(Team.Refresh) end
end

------------------------------------------------------------------------
-- Minimap button
------------------------------------------------------------------------

local function PlaceMinimapButton(b)
	local angle = math.rad(db.minimapAngle or 215)
	local radius = (Minimap:GetWidth() or 140) / 2 + 10    -- just outside the map, whatever its size
	b:ClearAllPoints()
	b:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function BuildMinimapButton()
	if not Minimap or BGCheckMinimapButton then return end
	local b = CreateFrame("Button", "BGCheckMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local icon = b:CreateTexture(nil, "BACKGROUND")
	icon:SetTexture("Interface\\Icons\\INV_BannerPVP_02")
	icon:SetSize(20, 20)
	icon:SetPoint("TOPLEFT", 7, -5)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")

	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then Request("player", false) else Team.Toggle() end
	end)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
			PlaceMinimapButton(self)
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine("BG Check", 1, 1, 1)
		GameTooltip:AddLine("Left-click: team overview", 1, 0.82, 0)
		GameTooltip:AddLine("Right-click: your own record", 1, 0.82, 0)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	PlaceMinimapButton(b)
	if db.minimapHide then b:Hide() end
end

------------------------------------------------------------------------
-- Inspect window hook
------------------------------------------------------------------------

local hooked = false

local function HookInspect()
	if hooked or not InspectFrame then return end
	hooked = true
	InspectFrame:HookScript("OnShow", function(self)
		Request(self.unit or "target", true)
	end)
	InspectFrame:HookScript("OnHide", function()
		if UI.frame and UI.attached then UI.frame:Hide() end
	end)
	if InspectFrame:IsShown() then
		Request(InspectFrame.unit or "target", true)
	end
end

local function OnInspectReady()
	if not (InspectFrame and InspectFrame:IsShown()) then return end
	local unit = InspectFrame.unit or "target"
	if not UnitExists(unit) then return end
	local key = UnitKey(unit)
	if key and key ~= current then
		Request(unit, true)
	end
end

------------------------------------------------------------------------
-- "BG Check" on the right-click menu of a player (works for either faction)
------------------------------------------------------------------------
-- It reads as the last line of the list, but it is our own frame on top of it:
-- the menu background is stretched down by one row and our row sits there.
-- Never add a real element. Forever hides enemy names from addons, so with an
-- addon element inside, the game cannot read the width of the name in the
-- title and every line of the menu lands on the same spot.

local HookUnitMenu
do
	local PLAYER_MENUS = { SELF = true, PLAYER = true, ENEMY_PLAYER = true, PARTY = true, RAID_PLAYER = true }
	local ROW = 20
	-- Per menu background: its bottom right offset, then the inset of the rows.
	local STYLES = {
		["common-dropdown-bg"] = { 10, -3, 8, 15 },
		["common-dropdown-c-bg"] = { 17, -22, 3, 7 },
		["common-dropdown-classic-bg"] = { 3, -4, 16, 10 },
	}
	local entry, unit, tag, wait, owner
	local hooked = false

	local function MenuIsOpen()
		for _, open in ipairs(Menu.GetOpenMenuTags() or {}) do
			if open == tag then return true end
		end
		return false
	end

	local function Build()
		local b = CreateFrame("Button", "BGCheckMenuEntry", UIParent)
		b:SetHeight(ROW)
		b:SetFrameStrata("FULLSCREEN_DIALOG")
		b.back = b:CreateTexture(nil, "BACKGROUND")
		b.back:SetAllPoints()
		b.back:SetColorTexture(0, 0, 0, 0.9)
		local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		text:SetPoint("LEFT")
		text:SetText("BG Check")
		b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		b:SetScript("OnHide", function()
			if owner then pcall(owner.SetClampRectInsets, owner, 0, 0, 0, 0) end
			owner = nil
		end)
		-- On press, not release: pressing outside the menu closes it.
		b:SetScript("OnMouseDown", function(self, button)
			if button ~= "LeftButton" then return end
			local who = unit
			self:Hide()
			pcall(function() Menu.GetManager():CloseMenus() end)
			if who then Request(who, false) end
		end)
		b:SetScript("OnUpdate", function(self, elapsed)
			wait = wait - elapsed
			if wait > 0 then return end
			wait = 0.05
			local ok, open = pcall(MenuIsOpen)
			if not (ok and open) then self:Hide() end
		end)
		b:Hide()
		return b
	end

	-- Makes room for one more row; the game resets the background on close.
	local function Stretch(menu)
		for _, region in ipairs({ menu:GetRegions() }) do
			local style = region.GetAtlas and STYLES[region:GetAtlas() or ""]
			if style then
				region:SetPoint("BOTTOMRIGHT", style[1], style[2] - ROW)
				return style[3], style[4]
			end
		end
	end

	local function OnOpen(_, which, context)
		if entry then entry:Hide() end
		if not (PLAYER_MENUS[which] and context and context.unit) then return end
		local menu = Menu.GetManager():GetOpenMenu()
		if not menu then return end
		entry = entry or Build()
		unit, tag, wait = context.unit, "MENU_UNIT_" .. which, 0.05
		local ok, side, bottom = pcall(Stretch, menu)
		if not (ok and side) then side, bottom = nil, nil end
		entry.back:SetShown(not side)
		side, bottom = side or 0, bottom or 0
		entry:ClearAllPoints()
		entry:SetPoint("TOPLEFT", menu, "BOTTOMLEFT", side, bottom)
		entry:SetPoint("TOPRIGHT", menu, "BOTTOMRIGHT", -side, bottom)
		entry:SetFrameLevel(menu:GetFrameLevel() + 40)
		entry:Show()
		-- Keeps the extra row on screen when the menu opens near the bottom.
		owner = menu
		pcall(menu.SetClampRectInsets, menu, 0, 0, 0, -ROW)
	end

	function HookUnitMenu()
		if hooked or not (UnitPopupManager and UnitPopupManager.OpenMenu and Menu and Menu.GetOpenMenuTags) then return end
		hooked = true
		hooksecurefunc(UnitPopupManager, "OpenMenu", function(...) pcall(OnOpen, ...) end)
	end
end

------------------------------------------------------------------------
-- Events and slash command
------------------------------------------------------------------------

local function IsLoaded(name)
	if C_AddOns and C_AddOns.IsAddOnLoaded then return C_AddOns.IsAddOnLoaded(name) end
	return IsAddOnLoaded and IsAddOnLoaded(name)
end

-- Carries over what the addon stored under its old name, BGInspect.
local function Migrate()
	if db.migrated or type(BGInspectDB) ~= "table" then return end
	db.migrated = true
	if next(db.players) == nil and type(BGInspectDB.players) == "table" then db.players = BGInspectDB.players end
	if next(db.met) == nil and type(BGInspectDB.met) == "table" then db.met = BGInspectDB.met end
	for _, k in ipairs({ "vs", "ax", "ay", "tip" }) do
		if db[k] == nil then db[k] = BGInspectDB[k] end
	end
end

local events = CreateFrame("Frame")
for _, event in ipairs({
	"ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "INSPECT_ACHIEVEMENT_READY", "INSPECT_READY",
	"UPDATE_BATTLEFIELD_SCORE", "PVP_MATCH_COMPLETE", "PVP_MATCH_ACTIVE", "INSPECT_HONOR_UPDATE",
	"PLAYER_TARGET_CHANGED", "CHAT_MSG_LOOT", "NAME_PLATE_UNIT_ADDED", "CHAT_MSG_ADDON", "GROUP_JOINED",
	"CHAT_MSG_CHANNEL", "CHAT_MSG_YELL", "CHAT_MSG_SAY",
}) do
	pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnUpdate", OnUpdate)
events:SetScript("OnEvent", function(_, event, arg1, arg2)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON then
			BGCheckDB = BGCheckDB or {}
			db = BGCheckDB
			db.players = db.players or {}
			db.met = db.met or {}
			db.matches = db.matches or {}
			if (db.v or 0) < 3 then
				for _, rec in ipairs(db.matches) do rec.marks = nil end    -- counted the whole team's
				if UNKNOWNOBJECT then db.players[UNKNOWNOBJECT .. "-"], db.players[UNKNOWNOBJECT] = nil, nil end
			end
			db.v = 3
			db.streak = db.streak or {}
			db.names, db.guilds = db.names or {}, db.guilds or {}
			HookTooltip()
			if IsLoaded("Blizzard_InspectUI") then HookInspect() end
		elseif arg1 == "Blizzard_InspectUI" then
			HookInspect()
		end
	elseif event == "PLAYER_LOGIN" then
		Migrate()
		Prune()
		BuildMinimapButton()
		HookUnitMenu()
		db.tx, db.ty = nil, nil
		local _, old, days = PublicInfo()    -- loads the lists behind the loading screen, not in the middle of a fight
		if old or (days or 0) >= 7 then
			C_Timer.After(15, function()
				print(("|cffffd100BG Check:|r the player lists are %s. Update the addon for current numbers."):format(old and "too old to use" or days .. " days old"))
			end)
		end
		C_Timer.After(12, PruneNames)
		C_Timer.After(60, function() if IsInGuild and IsInGuild() then ShareNames("GUILD") end end)
	elseif event == "PLAYER_ENTERING_WORLD" then
		local inside = InBattleground()
		if inside and not bg then
			EnterBattleground()
		elseif not inside and bg then
			LeaveBattleground()
		end
		C_Timer.After(5, function() if db then RecordSelf() end end)
		if UI.frame and UI.frame:IsShown() then UI.Refresh() end
	elseif event == "INSPECT_ACHIEVEMENT_READY" then
		OnComparisonReady(arg1)
	elseif event == "INSPECT_READY" then
		HookInspect()
		OnInspectReady()
		OnInspectData(arg1)
	elseif event == "INSPECT_HONOR_UPDATE" then
		OnInspectHonor()
	elseif event == "PVP_MATCH_ACTIVE" then
		if bg then bg.startedAt = GetTime() end
	elseif event == "PVP_MATCH_COMPLETE" then
		OnMatchComplete(arg1, arg2)
	elseif event == "UPDATE_BATTLEFIELD_SCORE" then
		OnScoreUpdate()
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		pcall(NoteUnit, arg1)
	elseif event == "CHAT_MSG_CHANNEL" or event == "CHAT_MSG_YELL" or event == "CHAT_MSG_SAY" then
		pcall(NoteName, Plain(arg2), "w")    -- who writes in public, not what
	elseif event == "CHAT_MSG_ADDON" then
		pcall(HearNames, arg1, arg2)
	elseif event == "GROUP_JOINED" then
		C_Timer.After(20, function()
			if InBattleground() or not (IsInGroup and IsInGroup()) then return end
			ShareNames(IsInRaid and IsInRaid() and "RAID" or "PARTY")
		end)
	elseif event == "CHAT_MSG_LOOT" then
		OnLoot(arg1)
	elseif event == "PLAYER_TARGET_CHANGED" then
		-- The panel follows your target while it is open on its own.
		if UI.frame and UI.frame:IsShown() and not UI.attached then
			pcall(function()
				if UnitExists("target") and UnitIsPlayer("target") then Request("target", false) end
			end)
		end
	end
end)

-- /bgc <name>: the player by name. Read fresh when they are in view,
-- otherwise shown from what was stored the last time they were.
local function OpenByName(wanted)
	local function matches(key, name)
		return (name and name:lower() == wanted) or (key and key:lower() == wanted:gsub(" ", "-"))
	end
	local units = { "target", "mouseover", "focus" }
	for i = 1, 4 do units[#units + 1] = "party" .. i end
	for i = 1, 40 do units[#units + 1] = "raid" .. i end
	for i = 1, 40 do units[#units + 1] = "nameplate" .. i end
	for _, unit in ipairs(units) do
		local ok, found = pcall(function()
			if not UnitExists(unit) or not UnitIsPlayer(unit) then return false end
			return matches(UnitKey(unit))
		end)
		if ok and found then
			Request(unit, false)
			return
		end
	end
	for key, rec in pairs(db.players) do
		if matches(key, rec.name) then
			if rec.name then Freshest(key, rec.name) end
			UI.unit = nil
			Open(key, false)
			if not rec.s then
				UI.statusOverride = "No data"
				UI.Refresh()
			end
			return
		end
	end
	local public = PublicRecord((wanted:gsub("(%S+)", function(w) return w:sub(1, 1):upper() .. w:sub(2) end)))
	if public then
		local key = NameKey(public.name)
		db.players[key] = public
		if public.publicRank then SetRank(public, public.publicRank) end
		UI.unit = nil
		Open(key, false)
		return
	end
	print(("BG Check: nothing stored for \"%s\" yet. They have to be in view once (target, mouseover or the same battleground)."):format(wanted))
end

SLASH_BGCHECK1 = "/bgc"
SLASH_BGCHECK2 = "/bgcheck"
SLASH_BGCHECK3 = "/check"
SlashCmdList.BGCHECK = function(msg)
	msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if msg == "team" then
		Team.Toggle()
	elseif msg == "recap" then
		if db.matches[1] then Recap.Show(db.matches[1]) else print("BG Check: no battleground recorded yet.") end
	elseif msg == "tip" then
		db.tip = db.tip == false
		print("BG Check: tooltip summary " .. (db.tip and "on" or "off") .. ".")
	elseif msg == "minimap" then
		db.minimapHide = not db.minimapHide
		if BGCheckMinimapButton then
			if db.minimapHide then BGCheckMinimapButton:Hide() else BGCheckMinimapButton:Show() end
		end
	elseif msg == "share" then
		db.share = db.share == false
		print("BG Check: finding new players for the lists is " .. (db.share and "on" or "off") .. ".")
	elseif msg == "ids" then
		ResolveIDs()
		if #missing == 0 then
			print("BG Check: all statistics found.")
		else
			print("BG Check: statistics not found in this client:")
			for _, name in ipairs(missing) do print("  " .. name) end
		end
	elseif msg == "help" then
		print("BG Check: /bgc (panel for your target or yourself), /bgc <name>, /bgc team, /bgc recap, /bgc tip, /bgc minimap, /bgc share")
	elseif msg ~= "" then
		OpenByName(msg)
	elseif UI.frame and UI.frame:IsShown() and not UI.attached then
		UI.frame:Hide()
	elseif UnitExists("target") and UnitIsPlayer("target") then
		Request("target", false)
	else
		Request("player", false)
	end
end
