-- ASR Logs export: a stored run as one line of text to copy (Ctrl+C) and paste into the website's
-- Upload page, so nothing has to wait for the game to write SavedVariables.
--
-- The text is "ASRLOG1 " and the run as JSON, packed: the timeline's per-ability damage becomes a
-- row of numbers under one list of ability names (`abil`), each sample
-- [t, d, h, l, k, g, {values}, hp, hpm, tk, sh],
-- and each event [t, kind, name, text, banner, level]. The website unpacks it.

local EXPORT_TAG = "ASRLOG1 ";

-- ── JSON ─────────────────────────────────────────────────────────────────────────────────────

local function JsonString(s)
	s = string.gsub(tostring(s), '[%c"\\|]', function(c)
		if c == '"' then return '\\"'; end
		if c == "\\" then return "\\\\"; end
		if c == "\n" then return "\\n"; end
		-- "|" starts an escape sequence in an edit box: keep it out of the text
		return string.format("\\u%04x", string.byte(c));
	end);
	return '"' .. s .. '"';
end

local function JsonNumber(n)
	if n ~= n or n == math.huge or n == -math.huge then
		return "0";
	end
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%.0f", n); -- %d would overflow past 2^31 here
	end
	return string.format("%.2f", n);
end

local Json;
local function IsArray(t)
	return t[1] ~= nil or next(t) == nil;
end

Json = function(v, out)
	local kind = type(v);
	if kind == "table" then
		if IsArray(v) then
			table.insert(out, "[");
			for i = 1, table.getn(v) do
				if i > 1 then table.insert(out, ","); end
				Json(v[i], out);
			end
			table.insert(out, "]");
		else
			table.insert(out, "{");
			local first = true;
			for k, val in pairs(v) do
				local vk = type(val);
				if vk ~= "function" and vk ~= "userdata" then
					if not first then table.insert(out, ","); end
					first = false;
					table.insert(out, JsonString(k));
					table.insert(out, ":");
					Json(val, out);
				end
			end
			table.insert(out, "}");
		end
	elseif kind == "number" then
		table.insert(out, JsonNumber(v));
	elseif kind == "boolean" then
		table.insert(out, v and "true" or "false");
	elseif kind == "string" then
		table.insert(out, JsonString(v));
	else
		table.insert(out, "null");
	end
end

-- ── Packing a run ────────────────────────────────────────────────────────────────────────────

function ASRLogs_ExportText(rec)
	local abil, index = {}, {};
	local function Add(name)
		if name and not index[name] then
			table.insert(abil, name);
			index[name] = table.getn(abil);
		end
	end
	for i = 1, table.getn(rec.damage or {}) do
		Add(rec.damage[i].name);
	end
	for i = 1, table.getn(rec.samples or {}) do
		for name in pairs(rec.samples[i].a or {}) do
			Add(name);
		end
	end

	local samples = {};
	for i = 1, table.getn(rec.samples or {}) do
		local s = rec.samples[i];
		local values = {};
		for j = 1, table.getn(abil) do
			values[j] = (s.a and s.a[abil[j]]) or 0;
		end
		table.insert(samples, { s.t or 0, s.d or 0, s.h or 0, s.l or 0, s.k or 0, s.g or 0, values,
			s.hp or 0, s.hpm or 0, s.tk or 0, s.sh or 0 });
	end

	local events = {};
	for i = 1, table.getn(rec.events or {}) do
		local e = rec.events[i];
		table.insert(events, { e.t or 0, e.kind or "", e.name or "", e.text or "", e.banner or "", e.level or 0 });
	end

	local out = {};
	for k, v in pairs(rec) do
		if k ~= "samples" and k ~= "events" then
			out[k] = v;
		end
	end
	out.packed = 1;
	out.abil = abil;
	out.samples = samples;
	out.events = events;

	local parts = {};
	Json(out, parts);
	return EXPORT_TAG .. table.concat(parts);
end

-- ── The window ───────────────────────────────────────────────────────────────────────────────

local win, shown;

local function RunTitle(rec)
	local result = ({ victory = "Victory", dead = "Fallen", incomplete = "Incomplete" })[rec.result or ""] or (rec.result or "?");
	local secs = math.floor(tonumber(rec.duration) or 0);
	return string.format("%s — %s — %s — %d:%02d", rec.char or "?", rec.zname or rec.zone or "?",
		result, math.floor(secs / 60), math.fmod(secs, 60));
end

local function Fill()
	local runs = ASRLogsDB and ASRLogsDB.runs or {};
	local count = table.getn(runs);
	if count == 0 then
		win.title:SetText("ASR Logs — no runs stored yet");
		win.edit:SetText("");
		return;
	end
	if shown > count then shown = count; end
	if shown < 1 then shown = 1; end
	-- shown counts back from the newest
	local rec = runs[count - shown + 1];
	win.title:SetText(string.format("Run %d of %d: %s", shown, count, RunTitle(rec)));
	win.text = ASRLogs_ExportText(rec);
	win.edit:SetText(win.text);
	win.edit:SetCursorPosition(0);
	win.size:SetText(string.format("%.1f KB", string.len(win.text) / 1024));
	if shown < count then win.prev:Enable(); else win.prev:Disable(); end
	if shown > 1 then win.next:Enable(); else win.next:Disable(); end
	win.edit:SetFocus();
	win.edit:HighlightText();
end

local function Build()
	win = CreateFrame("Frame", "ASRLogsExportFrame", UIParent);
	win:SetWidth(600);
	win:SetHeight(370);
	win:SetPoint("CENTER");
	win:SetFrameStrata("DIALOG");
	win:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true, tileSize = 32, edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	});
	win:EnableMouse(true);
	win:SetMovable(true);
	win:RegisterForDrag("LeftButton");
	win:SetScript("OnDragStart", win.StartMoving);
	win:SetScript("OnDragStop", win.StopMovingOrSizing);
	table.insert(UISpecialFrames, "ASRLogsExportFrame");

	win.title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	win.title:SetPoint("TOPLEFT", 22, -20);
	win.title:SetPoint("TOPRIGHT", -40, -20);
	win.title:SetJustifyH("LEFT");

	local close = CreateFrame("Button", nil, win, "UIPanelCloseButton");
	close:SetPoint("TOPRIGHT", -6, -6);

	local hint = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	hint:SetPoint("TOPLEFT", 22, -40);
	hint:SetText("Press |cff8cd123Ctrl+C|r to copy the run, then paste it on the website's Upload page:");

	-- the website, in a box of its own so it can be copied too (links cannot be clicked in game)
	local site = ASRLOGS_WEBSITE or "asr-logs.azreborn.workers.dev";
	local url = CreateFrame("EditBox", nil, win, "InputBoxTemplate");
	url:SetWidth(300);
	url:SetHeight(20);
	url:SetPoint("TOPLEFT", 28, -56);
	url:SetAutoFocus(false);
	url:SetFontObject(ChatFontNormal);
	url:SetText(site);
	url:SetCursorPosition(0);
	url:SetScript("OnEditFocusGained", function(self) self:HighlightText(); end);
	url:SetScript("OnTextChanged", function(self, userInput)
		if userInput and self:GetText() ~= site then
			self:SetText(site);
			self:HighlightText();
		end
	end);
	url:SetScript("OnEscapePressed", function(self) self:ClearFocus(); end);
	local urlHint = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall");
	urlHint:SetPoint("LEFT", url, "RIGHT", 10, 0);
	urlHint:SetText("click, then Ctrl+C to copy the address");

	local scroll = CreateFrame("ScrollFrame", "ASRLogsExportScroll", win, "UIPanelScrollFrameTemplate");
	scroll:SetPoint("TOPLEFT", 22, -86);
	scroll:SetPoint("BOTTOMRIGHT", -42, 48);

	local edit = CreateFrame("EditBox", nil, scroll);
	edit:SetMultiLine(true);
	edit:SetMaxLetters(0);
	edit:SetAutoFocus(false);
	edit:SetFontObject(ChatFontSmall or ChatFontNormal);
	edit:SetWidth(530);
	edit:SetHeight(240);
	edit:SetScript("OnEscapePressed", function() win:Hide(); end);
	-- read only: typing puts the run back
	edit:SetScript("OnTextChanged", function(self, userInput)
		if userInput and win.text and self:GetText() ~= win.text then
			self:SetText(win.text);
			self:HighlightText();
		end
	end);
	edit:SetScript("OnEditFocusGained", function(self) self:HighlightText(); end);
	scroll:SetScrollChild(edit);
	win.edit = edit;

	local function Button(label, width, x, onClick)
		local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate");
		b:SetWidth(width);
		b:SetHeight(22);
		b:SetPoint("BOTTOMLEFT", x, 18);
		b:SetText(label);
		b:SetScript("OnClick", onClick);
		return b;
	end
	win.prev = Button("< Older", 90, 22, function() shown = shown + 1; Fill(); end);
	win.next = Button("Newer >", 90, 116, function() shown = shown - 1; Fill(); end);
	Button("Select all", 100, 210, function() edit:SetFocus(); edit:HighlightText(); end);

	win.size = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall");
	win.size:SetPoint("BOTTOMRIGHT", -24, 24);
end

-- Open the window on a stored run: 1 the newest, 2 the one before, ...
function ASRLogs_ShowExport(which)
	if not win then
		Build();
	end
	shown = tonumber(which) or 1;
	win:Show();
	Fill();
end
