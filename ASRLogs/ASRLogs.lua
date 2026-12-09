-- ASR Logs: records every Azeroth Survivors Reborn run into ASRLogsDB (SavedVariables) for the
-- ASR Logs uploader to send to the website.
--
-- It listens to the server's addon lines through AzerothSurvivors' router (AZS.On), after the game
-- addon has parsed them into its globals:
--   AZSZONE   -> AZS_ZONE   (zone, zname, diff, dt, affixes, len, run, hub)
--   AZSRUN    -> AZS_RUN    (t, ph, lvl, kills, gold, endless, rift, hunt)   ~once a second
--   AZSBOSSES -> AZS_SCHEDULE ({ index, at, name, final, state = up|dead|... })
--   AZSMETER / AZSHEAL / AZSBOSSDMG / AZSGROUP -> AZS_METER, AZS_HEALING, AZS_BOSSMETER, AZS_PARTY
--   AZSSPELLS -> AZS_SPELLS, AZSGEAR -> AZS_GEAR, AZSDEATH -> AZS_DEATH, AZSEND -> AZS_END
--
-- SavedVariables are only written on /reload or logout: "/asrlogs save" reloads the UI so the
-- uploader sees a finished run straight away, and "/asrlogs auto on" does it by itself back in
-- the hub after each finished run. "/asrlogs export" copies a run without any reload.

local FORMAT = 1;          -- the shape of a run record; the website checks it
-- where runs are uploaded and looked at (also the .toc's X-Website)
ASRLOGS_WEBSITE = "asr-logs.azreborn.workers.dev";
local WEBSITE = ASRLOGS_WEBSITE;
local ABOUT = "records every run you play: damage by ability over time, boss fights, every pick and upgrade (with the card's rarity and bonuses), talents and gear, health, damage taken, stats and the death recap. Upload runs at |cff8cd123" .. WEBSITE .. "|r for run reports, comparisons, builds and rankings.";
-- How many runs are kept: the game reads and writes the whole file at every login and reload, so
-- a long list slows those down. The oldest go first (the website keeps what was uploaded).
local DEFAULT_KEEP, KEEP_MIN, KEEP_MAX = 10, 1, 30;
local SAMPLE_EVERY = 5;    -- run seconds between timeline samples
local MAX_EVENTS = 500;
local MAX_PICKS = 400;     -- ability, jewelry and armor picks and upgrades
local BOSS_METER_GRACE = 3; -- keep reading the boss meter this long after a boss leaves "up"

local cur;                 -- the run being recorded
local lastSampleAt = -999;
local bossStates = {};     -- AZS_SCHEDULE index -> last state seen
local openFights = {};     -- AZS_SCHEDULE index -> fight record while the boss is up
local lastFight, lastFightEnd;
local bannerBosses = {};   -- boss name -> run second, for bosses only the banners tell of (a rift's)
local MIN_INCOMPLETE = 30; -- an unfinished run shorter than this is a fragment (a /reload, a run left at once)
local savePending = false; -- a finished run the game has not written yet (auto-save, below)

local function Num(v) return tonumber(v) or 0; end
local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff8cd123ASR Logs|r: " .. msg); end
-- an on-screen line in the screen's upper middle, for where there is no chat (the hub)
local function Notice(text)
	if UIErrorsFrame then
		UIErrorsFrame:AddMessage("ASR Logs: " .. text, 0.55, 0.82, 0.14);
	end
end
local function RunTime() return (AZS_GetRunTime and AZS_GetRunTime()) or Num(AZS_RUN and AZS_RUN.t); end
local function Round(v, places) local m = 10 ^ (places or 0); return math.floor(v * m + 0.5) / m; end

local function RunId()
	if AZS_API_RunId then
		return AZS_API_RunId();
	end
	return AZS_ZONE and AZS_ZONE.run and tostring(AZS_ZONE.run) or nil;
end

local function Phase()
	if AZS_GetPhase then
		return AZS_GetPhase();
	end
	if AZS_ZONE and tonumber(AZS_ZONE.hub) == 1 then
		return nil;
	end
	return AZS_RUN and AZS_RUN.ph;
end

-- Each meter line's icon by name, as the game's own meter draws it: the line's icon spell (an
-- amulet's, a proc's) or its spell. AZS_METER drops the icon spell, so the raw lines fill this.
local iconByName = {};
local METER_FIELDS = { "name", "dmg", "dps", "share", "proc", "spell", "iconSpell" };
local function IconName(id)
	local _, _, tex = GetSpellInfo(tonumber(id) or 0);
	if not tex or tex == "" then
		return nil;
	end
	local name = string.gsub(tex, "^.*[\\/]", "");
	if string.lower(name) == "inv_misc_questionmark" then
		return nil;
	end
	return name;
end
local function NoteIcons(msg)
	if not AZS_List then
		return;
	end
	local list = AZS_List(msg or "", METER_FIELDS);
	for i = 1, table.getn(list) do
		local l = list[i];
		if l.name and not iconByName[l.name] then
			if tonumber(l.spell) == 0 and l.name == "Lifesteal" then
				iconByName[l.name] = "Spell_Shadow_LifeDrain02";
			else
				iconByName[l.name] = IconName(l.iconSpell) or IconName(l.spell);
			end
		end
	end
end

-- A meter's lines as { name, spell, dmg, icon } with the most first.
local function CopyMeter(lines)
	local out = {};
	for i = 1, table.getn(lines or {}) do
		local l = lines[i];
		table.insert(out, { name = l.name, spell = tonumber(l.spell), dmg = Num(l.dmg), icon = l.name and iconByName[l.name] });
	end
	table.sort(out, function(a, b) return a.dmg > b.dmg; end);
	return out;
end

local function MeterTotal(lines)
	local total = 0;
	for i = 1, table.getn(lines or {}) do
		total = total + Num(lines[i].dmg);
	end
	return total;
end

local function AddEvent(kind, fields)
	if not cur or table.getn(cur.events) >= MAX_EVENTS then
		return;
	end
	fields = fields or {};
	fields.t = Round(RunTime(), 1);
	fields.kind = kind;
	table.insert(cur.events, fields);
end

local function Mode()
	local r = AZS_RUN or {};
	if Num(r.endless) > 0 then return "endless"; end
	if Num(r.rift) > 0 then return "rift"; end
	if Num(r.hunt) > 0 then return "hunt"; end
	return "normal";
end

local function Talents(classToken)
	if not classToken then return nil; end
	local ok, value = pcall(GetCVar, "azsTalents" .. classToken);
	if ok and value and value ~= "" then
		return value;
	end
	return nil;
end

-- ── Recording ────────────────────────────────────────────────────────────────────────────────

-- The hero's stats (AZSSTATS, as the character window shows them), kept whenever one moves.
local STAT_KEYS = { "dmg", "crit", "critd", "cdr", "area", "tgt", "double", "echo", "red", "cap",
	"regen", "ls", "kh", "thorns", "spd", "pick", "gold", "lives" };
local MAX_STATS = 400;
local lastStats;
local crits = {};          -- AZSCRITS: each spell's biggest critical strike

local function SampleStats(t)
	local s = AZS_RUNSTATS;
	if not cur or not s or not next(s) then return; end
	local row, changed = { t = Round(t, 1) }, lastStats == nil;
	for _, key in ipairs(STAT_KEYS) do
		local v = tonumber(s[key]);
		if v then
			row[key] = v;
			if not lastStats or lastStats[key] ~= v then
				changed = true;
			end
		end
	end
	if not changed then return; end
	cur.stats = cur.stats or {};
	if table.getn(cur.stats) >= MAX_STATS then return; end
	table.insert(cur.stats, row);
	lastStats = row;
end

local function Sample(force)
	if not cur then return; end
	local t = RunTime();
	if not force and t - lastSampleAt < SAMPLE_EVERY then
		return;
	end
	lastSampleAt = t;
	local abilities = {};
	for i = 1, table.getn(AZS_METER or {}) do
		local l = AZS_METER[i];
		if l.name then
			abilities[l.name] = Num(l.dmg);
		end
	end
	local r = AZS_RUN or {};
	table.insert(cur.samples, {
		t = Round(t, 1),
		d = MeterTotal(AZS_METER),
		h = MeterTotal(AZS_HEALING),
		l = Num(r.lvl),
		k = Num(r.kills),
		g = Num(r.gold),
		a = abilities,
		-- health, its most, shield and the run's damage taken so far
		hp = Num(r.hp), hpm = Num(r.hpm), sh = Num(r.sh), tk = Num(r.taken),
	});
	SampleStats(t);
	if Num(r.lvl) > (cur.level or 0) then
		if cur.level and cur.level > 0 then
			AddEvent("level", { level = Num(r.lvl) });
		end
		cur.level = Num(r.lvl);
	end
end

-- ── Picks and upgrades ───────────────────────────────────────────────────────────────────────
-- Each AZSSPELLS / AZSGEAR / AZSARMOR line is compared with the one before: a new entry is a pick,
-- the same entry with a higher rank (amulet rank, stars, item level, rarity) an upgrade.

local seen = {};           -- kind -> { identity -> { level, row } }, the last line of each kind
local SaveKit, CardFor;

local function AddPick(p)
	if not cur then return; end
	cur.picks = cur.picks or {};
	if table.getn(cur.picks) >= MAX_PICKS then return; end
	p.t = Round(RunTime(), 1);
	table.insert(cur.picks, p);
end

local READERS = {
	spell = function()
		local out = {};
		for i = 1, table.getn(AZS_SPELLS or {}) do
			local s = AZS_SPELLS[i];
			if s.key and s.key ~= "" then
				out[s.key] = { level = Num(s.rank), pick = { kind = "spell", key = s.key, spell = tonumber(s.spell),
					name = (tonumber(s.spell) and GetSpellInfo(tonumber(s.spell))) or s.key, rank = Num(s.rank) } };
			end
		end
		return out;
	end,
	gear = function()
		local out = {};
		for i = 1, table.getn(AZS_GEAR or {}) do
			local g = AZS_GEAR[i];
			if g.name and g.name ~= "" then
				out[(g.slot or "") .. "|" .. g.name] = { level = Num(g.amount) * 10 + Num(g.rarity),
					pick = { kind = "gear", slot = g.slot, name = g.name, icon = g.icon, rarity = g.rarity,
						rank = Num(g.amount), text = g.text } };
			end
		end
		return out;
	end,
	armor = function()
		local out = {};
		for i = 1, table.getn(AZS_ARMOR or {}) do
			local a = AZS_ARMOR[i];
			if a.name and a.name ~= "" then
				out[(a.slot or "") .. "|" .. a.name] = { level = Num(a.stars) * 1000 + Num(a.ilvl) + Num(a.rarity) * 100000,
					pick = { kind = "armor", slot = a.slot, name = a.name, icon = a.icon, rarity = a.rarity,
						rank = Num(a.stars), ilvl = Num(a.ilvl) } };
			end
		end
		return out;
	end,
};

-- quiet: take the line as the starting point without logging it (a /reload in the middle of a run)
local function Track(kind, quiet)
	if not cur then return; end
	local now = READERS[kind]();
	-- an empty line is the end screen clearing it, not everything being dropped: keep the last one
	if not next(now) then
		return;
	end
	local before = seen[kind];
	seen[kind] = now;
	if kind ~= "spell" then
		SaveKit();
	end
	if quiet then
		return;
	end
	for id, entry in pairs(now) do
		local old = before and before[id];
		if not old then
			entry.pick.act = "new";
			CardFor(entry.pick);
			AddPick(entry.pick);
		elseif entry.level > old.level then
			entry.pick.act = "up";
			entry.pick.from = old.pick.rank;
			-- a ring's or amulet's stats before the upgrade ("Radius 67" before "Radius 91")
			if old.pick.text and old.pick.text ~= entry.pick.text then
				entry.pick.fromText = old.pick.text;
			end
			CardFor(entry.pick);
			AddPick(entry.pick);
		end
	end
end

local function TrackAll(quiet)
	seen = {};
	Track("spell", quiet);
	Track("gear", quiet);
	Track("armor", quiet);
end

-- ── Card hands (0.7+) ────────────────────────────────────────────────────────────────────────
-- Each hand the server deals (AZSCARDS: a level-up's spells or a chest's jewelry, parsed by the
-- game's Cards.lua into AZS_CARDS first) is kept with what became of it, read from the commands the
-- card screen sends (AZSCMD "pick 2", "reroll", "skip", "banish 1", "close"). A spell card's
-- `lines` are the server's "d12:30:42" (the bonus, then the spell's total before and after); a
-- jewelry card's `detail` the stats it moves, "name=before=after=way" joined by "^".

local MAX_HANDS = 300;
local hand, handSign;      -- the hand up now, until something is done with it
local chosen = {};         -- spell key or jewel name -> the card picked, until the pick shows up

local function HandSign(kind, cards)
	local parts = { kind or "" };
	for i = 1, table.getn(cards) do
		local c = cards[i];
		table.insert(parts, tostring(c.key or c.name) .. ":" .. tostring(c.r) .. ":" .. tostring(c.rank or ""));
	end
	return table.concat(parts, "/");
end

local function OnCards()
	if not cur then return; end
	local f = AZS_CARDS or {};
	local list = f.cards or {};
	if table.getn(list) == 0 then return; end
	local cards = {};
	for i = 1, table.getn(list) do
		local c = list[i];
		if f.kind == "jewel" then
			table.insert(cards, { mode = c.mode, r = Num(c.rarity), icon = c.icon, name = c.name,
				effect = c.effect, slot = c.slot, detail = c.detail });
		else
			table.insert(cards, { key = c.key, spell = tonumber(c.spell), rank = Num(c.rank), r = Num(c.rarity),
				new = Num(c.new), lines = c.lines });
		end
	end
	local sign = HandSign(f.kind, cards);
	-- the same hand dealt again (put away with Escape and opened, or sent twice) is the same hand
	if hand and handSign == sign and (not hand.act or hand.act == "close") then
		hand.act = nil;
		return;
	end
	cur.hands = cur.hands or {};
	if table.getn(cur.hands) >= MAX_HANDS then
		hand = nil;
		return;
	end
	hand = { t = Round(RunTime(), 1), kind = f.kind or "spell", src = f.src, lvl = tonumber(f.lvl),
		cards = cards };
	handSign = sign;
	table.insert(cur.hands, hand);
end

local function OnCommand(prefix, msg)
	if prefix ~= "AZSCMD" or not cur or not hand or type(msg) ~= "string" then return; end
	local act, n = string.match(msg, "^(%a+)%s*(%d*)$");
	if act == "pick" or act == "banish" then
		local i = tonumber(n);
		local card = i and hand.cards[i];
		if not card then return; end
		hand.act, hand.pick = act, i;
		if act == "pick" then
			chosen[card.key or card.name or ""] = card;
		end
	elseif act == "reroll" or act == "skip" or act == "close" then
		hand.act = act;
	end
end

-- the card a pick came from: its rarity and bonus lines on the pick
CardFor = function(pick)
	local id = pick.kind == "spell" and pick.key or pick.name;
	local card = id and chosen[id];
	if card then
		chosen[id] = nil;
		pick.cr = card.r;
		pick.lines = card.lines;
		pick.mode = card.mode;
		-- a jewelry card's stats it moves, "Radius=67=91=+" joined by "^"
		pick.detail = card.detail;
	end
end

-- The jewelry and armor worn, kept as last seen in the run (the end screen clears them).
SaveKit = function()
	if not cur then return; end
	if table.getn(AZS_GEAR or {}) > 0 then
		cur.gear = {};
		for i = 1, table.getn(AZS_GEAR) do
			local g = AZS_GEAR[i];
			table.insert(cur.gear, { slot = g.slot, rarity = g.rarity, name = g.name, text = g.text,
				bonus = g.bonus, amount = g.amount, icon = g.icon });
		end
	end
	if table.getn(AZS_ARMOR or {}) > 0 then
		cur.armor = {};
		for i = 1, table.getn(AZS_ARMOR) do
			local a = AZS_ARMOR[i];
			table.insert(cur.armor, { slot = a.slot, rarity = a.rarity, stars = a.stars, icon = a.icon,
				name = a.name, set = a.set, stats = a.stats, ilvl = a.ilvl, kind = a.kind });
		end
	end
end

local function Snapshot()
	if not cur then return; end
	local _, classToken = UnitClass("player");
	cur.damage = CopyMeter(AZS_METER);
	cur.healing = CopyMeter(AZS_HEALING);
	cur.party = {};
	for i = 1, table.getn(AZS_PARTY or {}) do
		local p = AZS_PARTY[i];
		table.insert(cur.party, { name = p.name, class = p.class, dmg = Num(p.dmg), dps = Num(p.dps),
			top = p.top, topdps = Num(p.topdps) });
	end
	cur.spells = {};
	for i = 1, table.getn(AZS_SPELLS or {}) do
		local s = AZS_SPELLS[i];
		table.insert(cur.spells, { key = s.key, spell = tonumber(s.spell), rank = Num(s.rank) });
	end
	SaveKit();
	-- damage taken by source (AZSTAKEN) and the biggest critical strikes (AZSCRITS)
	if table.getn(AZS_TAKEN or {}) > 0 then
		cur.taken = {};
		for i = 1, table.getn(AZS_TAKEN) do
			local l = AZS_TAKEN[i];
			table.insert(cur.taken, { source = l.source, dmg = Num(l.dmg) });
		end
	end
	if table.getn(crits) > 0 then
		cur.crits = {};
		for i = 1, table.getn(crits) do
			table.insert(cur.crits, { name = crits[i].name, spell = tonumber(crits[i].spell), best = Num(crits[i].best),
				icon = crits[i].name and iconByName[crits[i].name] });
		end
	end
	cur.talents = Talents(classToken) or cur.talents;
	cur.duration = Round(RunTime(), 1);
end

local function KeepLimit()
	local n = tonumber(ASRLogsDB and ASRLogsDB.keep) or DEFAULT_KEEP;
	return math.max(KEEP_MIN, math.min(KEEP_MAX, math.floor(n)));
end

local function RunName(rec)
	local secs = math.floor(tonumber(rec.duration) or 0);
	return string.format("%s %s %d:%02d", rec.zname or rec.zone or "run", rec.result or "", math.floor(secs / 60), math.fmod(secs, 60));
end

-- Drop the oldest runs past the limit, saying which went.
local function Trim()
	local runs = ASRLogsDB.runs or {};
	local dropped = {};
	while table.getn(runs) > KeepLimit() do
		table.insert(dropped, RunName(table.remove(runs, 1)));
	end
	if table.getn(dropped) > 0 then
		Print(string.format("keeping the newest %d runs: dropped %s. Runs you already uploaded are still on the website. |cff8cd123/asrlogs keep <1-30>|r changes the limit.",
			KeepLimit(), table.concat(dropped, ", ")));
		Notice(string.format("dropped %d old run(s) to keep the newest %d.", table.getn(dropped), KeepLimit()));
	end
end

-- Keep a run unless it is an unfinished fragment; returns whether it was kept. `noTrim`: at
-- logout, where nobody would see a run being dropped, the list may run one over until next time.
local function Store(rec, noTrim)
	ASRLogsDB.runs = ASRLogsDB.runs or {};
	local runs = ASRLogsDB.runs;
	local keep = rec.result ~= "incomplete" or (rec.zone ~= nil and (rec.duration or 0) >= MIN_INCOMPLETE);
	for i = 1, table.getn(runs) do
		if runs[i].key == rec.key then
			if keep then
				runs[i] = rec;
			else
				table.remove(runs, i);
			end
			return keep;
		end
	end
	if not keep then
		return false;
	end
	table.insert(runs, rec);
	if not noTrim then
		Trim();
	end
	return true;
end

local function CloseFights(t, killed)
	for index, fight in pairs(openFights) do
		fight.stop = Round(t, 1);
		fight.killed = killed or false;
		openFights[index] = nil;
	end
end

-- Finish the run; `result` comes from AZSEND, or "incomplete" when the run vanished without one.
local function Finish(result)
	if not cur then return; end
	Sample(true);
	Snapshot();
	CloseFights(RunTime(), false);
	local e = AZS_END or {};
	cur.result = result or e.result or "incomplete";
	cur.ended = time();
	cur.final = {
		t = Num(e.t), lvl = Num(e.lvl), kills = Num(e.kills), bosses = Num(e.bosses),
		gold = Num(e.gold), floor = e.floor and Num(e.floor) or nil,
	};
	if cur.final.t > 0 then
		cur.duration = cur.final.t;
	end
	if cur.result == "dead" and AZS_DEATH then
		cur.death = { hits = {}, sources = {} };
		for i = 1, table.getn(AZS_DEATH.hits or {}) do
			local h = AZS_DEATH.hits[i];
			table.insert(cur.death.hits, { at = h.at, from = h.from, spell = h.spell, amount = h.amount,
				absorbed = h.absorbed, health = h.health, max = h.max, over = h.over });
		end
		for i = 1, table.getn(AZS_DEATH.sources or {}) do
			local s = AZS_DEATH.sources[i];
			table.insert(cur.death.sources, { from = s.from, damage = s.damage, hits = s.hits, biggest = s.biggest });
		end
	end
	if Store(cur) then
		Print(string.format("recorded %s (%s, %s). Type |cff8cd123/asrlogs export|r to copy it for " .. WEBSITE .. ".",
			cur.zname or cur.zone or "run", cur.result, date("!%M:%S", cur.duration or 0)));
		if cur.result ~= "incomplete" then
			savePending = true;
			if ASRLogsDB.autoSave then
				Print("auto-save is on: your runs are written for the uploader once you are back in the hub.");
			end
		end
	end
	cur = nil;
	crits = {};
end

local function Start(id)
	if cur and cur.id ~= id then
		Finish("incomplete");
	end
	local z = AZS_ZONE or {};
	local name = UnitName("player");
	local _, classToken = UnitClass("player");
	local className = UnitClass("player");
	local started = time();
	-- The server's run ids ("azs:r1a2b3c4d") hold across a /reload; older servers' do not.
	local key = tostring(id) .. "|" .. tostring(name);
	if not string.find(tostring(id), "^azs:r%x+$") then
		key = key .. "|" .. started;
	end
	-- After a /reload in the middle of a run, carry on with the record kept at logout.
	for i = 1, table.getn(ASRLogsDB.runs or {}) do
		local rec = ASRLogsDB.runs[i];
		if rec.key == key then
			cur = rec;
			cur.result, cur.ended = nil, nil;
			cur.samples = cur.samples or {};
			cur.events = cur.events or {};
			cur.fights = cur.fights or {};
			cur.picks = cur.picks or {};
			TrackAll(true);
			lastSampleAt = -999;
			bossStates, openFights, lastFight, lastFightEnd, bannerBosses = {}, {}, nil, nil, {};
			lastStats = nil;
			hand, handSign, chosen = nil, nil, {};
			for j = 1, table.getn(AZS_SCHEDULE or {}) do
				bossStates[j] = AZS_SCHEDULE[j].state;
			end
			return;
		end
	end
	cur = {
		format = FORMAT,
		addon = GetAddOnMetadata and GetAddOnMetadata("ASRLogs", "Version") or "0.7.3",
		key = key,
		id = id,
		char = name,
		realm = GetRealmName and GetRealmName() or nil,
		class = classToken,
		className = className,
		zone = z.zone, zname = z.zname, diff = z.diff, dt = Num(z.dt),
		affixes = z.affixes, length = Num(z.len),
		mode = Mode(),
		started = started,
		startClock = Round(RunTime(), 1),
		level = 0,
		samples = {}, events = {}, fights = {}, picks = {},
		damage = {}, healing = {}, party = {}, spells = {}, gear = {},
	};
	lastSampleAt = -999;
	bossStates, openFights, lastFight, lastFightEnd, bannerBosses = {}, {}, nil, nil, {};
	lastStats = nil;
	hand, handSign, chosen = nil, nil, {};
	for i = 1, table.getn(AZS_SCHEDULE or {}) do
		bossStates[i] = AZS_SCHEDULE[i].state;
	end
	Sample(true);
	TrackAll(false);
end

-- ── The server's lines ───────────────────────────────────────────────────────────────────────

local function OnRun()
	local ph, id = Phase(), RunId();
	-- wait for the zone line: right after a /reload the clock comes before it, under a stand-in id
	local zoned = AZS_ZONE and AZS_ZONE.zone and tonumber(AZS_ZONE.hub) ~= 1;
	if ph and id and zoned and ph ~= "victory" and ph ~= "dead" and (not cur or cur.id ~= id) then
		Start(id);
	end
	if not cur then return; end
	cur.mode = Mode() ~= "normal" and Mode() or cur.mode;
	-- the zone line can come after the run's first clock line
	if not cur.zone and AZS_ZONE and AZS_ZONE.zone then
		cur.zone, cur.zname, cur.diff, cur.dt = AZS_ZONE.zone, AZS_ZONE.zname, AZS_ZONE.diff, Num(AZS_ZONE.dt);
		cur.affixes, cur.length = AZS_ZONE.affixes, Num(AZS_ZONE.len);
	end
	if ph == "playing" or ph == "choosing" then
		Sample(false);
	end
	-- the boss meter, while a fight is on and a moment after it
	local t = RunTime();
	for _, fight in pairs(openFights) do
		fight.dmg = CopyMeter(AZS_BOSSMETER);
	end
	if lastFight and lastFightEnd and t - lastFightEnd <= BOSS_METER_GRACE then
		lastFight.dmg = CopyMeter(AZS_BOSSMETER);
	end
end

local function OnBosses()
	if not cur then return; end
	local t = RunTime();
	for i = 1, table.getn(AZS_SCHEDULE or {}) do
		local b = AZS_SCHEDULE[i];
		local was = bossStates[i];
		if b.state ~= was then
			if b.state == "up" then
				local fight = { name = b.name, final = (Num(b.final) == 1), start = Round(t, 1), dmg = {} };
				table.insert(cur.fights, fight);
				openFights[i] = fight;
				AddEvent("boss", { name = b.name });
			elseif was == "up" then
				local fight = openFights[i];
				if fight then
					fight.stop = Round(t, 1);
					fight.killed = (b.state == "dead");
					fight.dmg = CopyMeter(AZS_BOSSMETER);
					openFights[i] = nil;
					lastFight, lastFightEnd = fight, t;
				end
				if b.state == "dead" then
					AddEvent("kill", { name = b.name });
				end
			end
			bossStates[i] = b.state;
		end
	end
end

local function Scheduled(name)
	for i = 1, table.getn(AZS_SCHEDULE or {}) do
		if AZS_SCHEDULE[i].name == name then
			return true;
		end
	end
	return false;
end

-- Bosses outside the schedule (a rift's) show only as banners: "boss" when one comes, "bossdead"
-- when it falls. A fight is kept once its kill is heard; the website works out its damage from the
-- timeline, as the boss meter follows the scheduled boss.
local function BannerBoss(banner)
	local name = banner.name;
	if not name or name == "" or Scheduled(name) then
		return;
	end
	local t = RunTime();
	if banner.kind == "boss" and not bannerBosses[name] then
		bannerBosses[name] = t;
	elseif banner.kind == "bossdead" and bannerBosses[name] then
		table.insert(cur.fights, { name = name, rift = true, start = Round(bannerBosses[name], 1),
			stop = Round(t, 1), killed = true, dmg = {} });
		bannerBosses[name] = nil;
		AddEvent("kill", { name = name });
	end
end

local function OnBanner(banner)
	if banner and cur then
		AddEvent("banner", { name = banner.name, text = banner.text, banner = banner.kind, boss = banner.boss or nil });
		BannerBoss(banner);
	end
end

local function OnEnd()
	if not cur then
		-- an end screen for a run heard of only now (a /reload at the very end)
		local id = RunId();
		if not id then return; end
		Start(id);
	end
	Finish(AZS_END and AZS_END.result);
end

-- ── Auto-save (opt in: /asrlogs auto on) ────────────────────────────────────────────────────
-- An addon cannot send anything over the network, and the game writes SavedVariables only on a
-- reload or logout. With auto-save on, a finished run is written by one UI reload once the hero is
-- back in the hub, so the ASR Logs Uploader sends it straight away. Never in a run or on its end
-- screen; at most once per finished run.

-- The hub has no chat window, so the countdown is a notice in the screen's upper middle (where the
-- game's own warnings go), with a Cancel button.

local AUTO_SAVE_DELAY = 6;    -- seconds in the hub before the reload: time to read the notice or cancel

local saveTimer = CreateFrame("Frame", "ASRLogsAutoSaveNotice", UIParent);
saveTimer:SetWidth(380);
saveTimer:SetHeight(58);
saveTimer:SetPoint("TOP", UIParent, "TOP", 0, -150);
saveTimer:SetFrameStrata("DIALOG");
saveTimer:SetBackdrop({
	bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 16,
	insets = { left = 4, right = 4, top = 4, bottom = 4 },
});
saveTimer:SetBackdropColor(0, 0, 0, 0.85);
saveTimer:SetBackdropBorderColor(0.55, 0.82, 0.14);
saveTimer:EnableMouse(true);
saveTimer:Hide();

saveTimer.text = saveTimer:CreateFontString(nil, "OVERLAY", "GameFontNormal");
saveTimer.text:SetPoint("TOPLEFT", 14, -12);
saveTimer.text:SetPoint("RIGHT", -100, 0);
saveTimer.text:SetJustifyH("LEFT");
saveTimer.sub = saveTimer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
saveTimer.sub:SetPoint("TOPLEFT", saveTimer.text, "BOTTOMLEFT", 0, -4);
saveTimer.sub:SetPoint("RIGHT", -100, 0);
saveTimer.sub:SetJustifyH("LEFT");
saveTimer.sub:SetText("The interface reloads once so the uploader can send your run.");

local cancel = CreateFrame("Button", nil, saveTimer, "UIPanelButtonTemplate");
cancel:SetWidth(80);
cancel:SetHeight(22);
cancel:SetPoint("RIGHT", -12, 0);
cancel:SetText("Cancel");
cancel:SetScript("OnClick", function()
	savePending = false;
	saveTimer:Hide();
	Notice("auto-save cancelled for this run. /asrlogs save writes it when you are ready.");
end);

local function ShowCountdown()
	saveTimer.text:SetText(string.format("|cff8cd123ASR Logs|r: saving your runs in %d...", math.max(1, math.ceil(saveTimer.left or 0))));
end

saveTimer:SetScript("OnUpdate", function(self, elapsed)
	self.left = (self.left or 0) - elapsed;
	if self.left > 0 then
		ShowCountdown();
		return;
	end
	self:Hide();
	-- still in the hub, still nothing recording, and not fighting
	if savePending and not cur and tonumber(AZS_ZONE and AZS_ZONE.hub) == 1 and not (UnitAffectingCombat and UnitAffectingCombat("player")) then
		savePending = false;
		ReloadUI();
	end
end);

local function AutoSaveSoon()
	if ASRLogsDB and ASRLogsDB.autoSave and savePending then
		saveTimer.left = AUTO_SAVE_DELAY;
		ShowCountdown();
		saveTimer:Show();
	end
end

local function OnZone()
	-- back in the hub, or a new run's zone, with the old run never ended
	if cur and (tonumber(AZS_ZONE and AZS_ZONE.hub) == 1 or RunId() ~= cur.id) then
		Finish("incomplete");
	end
	if tonumber(AZS_ZONE and AZS_ZONE.hub) == 1 then
		AutoSaveSoon();
	else
		saveTimer:Hide();
	end
end

-- ── Setup ────────────────────────────────────────────────────────────────────────────────────

local frame = CreateFrame("Frame");
frame:RegisterEvent("ADDON_LOADED");
frame:RegisterEvent("PLAYER_LOGOUT");
frame:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" and name == "ASRLogs" then
		ASRLogsDB = ASRLogsDB or {};
		ASRLogsDB.runs = ASRLogsDB.runs or {};
		ASRLogsDB.format = FORMAT;
		-- once, the first time the addon runs: what it does and where runs go
		if not ASRLogsDB.welcomed then
			ASRLogsDB.welcomed = true;
			Print(ABOUT);
			Print("After a run, type |cff8cd123/asrlogs export|r and paste the text on the website's Upload page. |cff8cd123/asrlogs|r opens the settings.");
		end
		-- once, for anyone who stored more runs than the limit under an older version: nothing is
		-- dropped now, only when the next run is stored, so there is time to upload them first
		local stored = table.getn(ASRLogsDB.runs);
		if stored > KeepLimit() and not ASRLogsDB.keepNoticed then
			ASRLogsDB.keepNoticed = true;
			Print(string.format("you have %d stored runs; ASR Logs now keeps the newest %d to keep loading fast. Upload any you still need (|cff8cd123/asrlogs export|r, or |cff8cd123/asrlogs save|r for the uploader) before your next run, when the oldest are dropped. |cff8cd123/asrlogs keep 30|r keeps more.",
				stored, KeepLimit()));
			Notice(string.format("%d stored runs: the oldest are dropped after your next run (keeping %d). Upload any you need first.", stored, KeepLimit()));
		end
		if AZS and AZS.On then
			AZS.On("AZSRUN", OnRun);
			AZS.On("AZSBOSSES", OnBosses);
			AZS.On("AZSEND", OnEnd);
			AZS.On("AZSZONE", OnZone);
			AZS.On("AZSSPELLS", function() Track("spell"); end);
			AZS.On("AZSGEAR", function() Track("gear"); end);
			AZS.On("AZSARMOR", function() Track("armor"); end);
			AZS.On("AZSCARDS", OnCards);
			-- the card screen's picks, rerolls and skips go to the server as AZSCMD lines
			if hooksecurefunc then
				hooksecurefunc("SendAddonMessage", OnCommand);
			end
			-- the raw meter lines, for each line's icon
			AZS.On("AZSMETER", NoteIcons);
			AZS.On("AZSHEAL", NoteIcons);
			AZS.On("AZSBOSSDMG", NoteIcons);
			AZS.On("AZSCRITS", function(msg)
				if AZS_List then
					crits = AZS_List(msg or "", { "name", "best", "spell" });
				end
			end);
		else
			Print("AzerothSurvivors is not loaded; nothing will be recorded.");
		end
		if AZS_RegisterBannerHandler then
			AZS_RegisterBannerHandler(OnBanner);
		end
	elseif event == "PLAYER_LOGOUT" then
		-- keep what there is of a run still going; the website marks it incomplete
		if cur then
			Sample(true);
			Snapshot();
			cur.result = "incomplete";
			Store(cur, true);
		end
	end
end);

-- ── Settings, shared by the commands and the settings window (Settings.lua) ─────────────────

local function SetAutoSave(on)
	ASRLogsDB.autoSave = on and true or false;
	if on then
		Print("auto-save |cff8cd123on|r. After each finished run, once you are back in the hub, the UI reloads once so the game writes your runs and the ASR Logs Uploader can send them. Keep the uploader running.");
		Notice("auto-save on. Back in the hub after a run, the UI reloads once for the uploader.");
		if savePending and not cur and tonumber(AZS_ZONE and AZS_ZONE.hub) == 1 then
			AutoSaveSoon();
		end
	else
		saveTimer:Hide();
		Print("auto-save off. Use /asrlogs export or /asrlogs save after a run.");
		Notice("auto-save off.");
	end
end

-- trimNow: drop the runs past the new limit straight away (the command). The settings slider
-- leaves them until the next run is stored, so dragging it can never delete anything by itself.
local function SetKeep(n, trimNow)
	ASRLogsDB.keep = math.max(KEEP_MIN, math.min(KEEP_MAX, math.floor(tonumber(n) or DEFAULT_KEEP)));
	if trimNow then
		Trim();
	end
	return KeepLimit();
end

local function ClearRuns()
	local n = table.getn(ASRLogsDB.runs or {});
	ASRLogsDB.runs = {};
	Print(string.format("forgot %d stored run(s). Runs you uploaded are still on the website.", n));
	Notice(string.format("forgot %d stored run(s).", n));
end

local function PrintHelp()
	Print(ABOUT);
	Print(string.format("%d of %d run(s) stored. %s Auto-save %s.", table.getn(ASRLogsDB.runs or {}), KeepLimit(),
		cur and ("Recording " .. (cur.zname or cur.zone or "a run") .. ".") or "Not recording.",
		ASRLogsDB.autoSave and "on" or "off"));
	Print("/asrlogs - settings window   /asrlogs help - these lines");
	Print("/asrlogs export - copy your latest run for the website (/asrlogs export 2 for the one before)");
	Print("/asrlogs save - write runs to disk for the uploader (reloads the UI)   /asrlogs clear - forget stored runs");
	Print("/asrlogs auto on|off - write finished runs for the uploader by itself, back in the hub");
	Print(string.format("/asrlogs keep <%d-%d> - how many runs to keep (now %d; fewer loads faster)", KEEP_MIN, KEEP_MAX, KeepLimit()));
end

-- What Settings.lua needs from here.
ASRLogs_API = {
	WEBSITE = WEBSITE, KEEP_MIN = KEEP_MIN, KEEP_MAX = KEEP_MAX, DEFAULT_KEEP = DEFAULT_KEEP,
	KeepLimit = KeepLimit, SetKeep = SetKeep, SetAutoSave = SetAutoSave, ClearRuns = ClearRuns,
	RunName = RunName,
	Recording = function() return cur; end,
	RunTime = RunTime,
};

SLASH_ASRLOGS1 = "/asrlogs";
SlashCmdList["ASRLOGS"] = function(msg)
	msg = string.lower(msg or "");
	local cmd, arg = string.match(msg, "^(%S*)%s*(.-)$");
	if cmd == "" then
		if ASRLogs_ShowSettings then
			ASRLogs_ShowSettings();
		else
			PrintHelp();
		end
	elseif cmd == "help" then
		PrintHelp();
	elseif cmd == "export" then
		ASRLogs_ShowExport(tonumber(arg) or 1);
	elseif cmd == "save" then
		ReloadUI();
	elseif cmd == "auto" then
		if arg == "on" or arg == "off" then
			SetAutoSave(arg == "on");
		else
			Print("auto-save is " .. (ASRLogsDB.autoSave and "|cff8cd123on|r" or "off") .. ". /asrlogs auto on  or  /asrlogs auto off");
			Notice("auto-save is " .. (ASRLogsDB.autoSave and "on" or "off") .. ".");
		end
	elseif cmd == "keep" then
		if tonumber(arg) then
			SetKeep(arg, true);
			Print(string.format("keeping the newest %d runs.", KeepLimit()));
			Notice(string.format("keeping the newest %d runs.", KeepLimit()));
		else
			Print(string.format("keeping the newest %d runs (%d stored). |cff8cd123/asrlogs keep <%d-%d>|r to change it.",
				KeepLimit(), table.getn(ASRLogsDB.runs or {}), KEEP_MIN, KEEP_MAX));
			Notice(string.format("keeping the newest %d runs.", KeepLimit()));
		end
	elseif cmd == "clear" then
		ClearRuns();
	else
		PrintHelp();
	end
	if ASRLogs_RefreshSettings then
		ASRLogs_RefreshSettings();
	end
end;
