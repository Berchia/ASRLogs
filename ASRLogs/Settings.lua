-- ASR Logs settings window (/asrlogs): what the addon does and where runs go, auto-save, how many
-- runs to keep, the stored runs with a copy button each, and save / clear. Also a page in the
-- game's Interface Options that opens it.

local API = ASRLogs_API;
local GREEN, GREY = "|cff8cd123", "|cff8a99ab";
local RESULT = {
	victory = "|cff5fd17aVictory|r", dead = "|cfff0605dFallen|r",
	incomplete = "|cfff2b84bIncomplete|r", left = "|cfff2b84bLeft|r",
};
local ROWS, ROW_H = 6, 26;
local WIDTH, HEIGHT = 470, 566;

local win, updating;

local function Clock(secs)
	secs = math.floor(tonumber(secs) or 0);
	return string.format("%d:%02d", math.floor(secs / 60), math.fmod(secs, 60));
end

local function StoredRuns()
	return (ASRLogsDB and ASRLogsDB.runs) or {};
end

local function Header(text, y)
	local fs = win:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	fs:SetPoint("TOPLEFT", 18, y);
	fs:SetText(GREEN .. text .. "|r");
	local line = win:CreateTexture(nil, "ARTWORK");
	line:SetTexture(0.55, 0.82, 0.14, 0.25);
	line:SetHeight(1);
	line:SetPoint("LEFT", fs, "RIGHT", 8, 0);
	line:SetPoint("RIGHT", win, "RIGHT", -18, 0);
	return fs;
end

local function Small(text, x, y, width, template)
	local fs = win:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall");
	fs:SetPoint("TOPLEFT", x, y);
	fs:SetWidth(width or (WIDTH - x - 18));
	fs:SetJustifyH("LEFT");
	fs:SetText(text);
	return fs;
end

local function Tooltip(frame, title, text)
	frame:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(title, 1, 1, 1);
		GameTooltip:AddLine(text, nil, nil, nil, true);
		GameTooltip:Show();
	end);
	frame:SetScript("OnLeave", function() GameTooltip:Hide(); end);
end

local function Button(label, width)
	local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate");
	b:SetWidth(width);
	b:SetHeight(24);
	b:SetText(label);
	return b;
end

-- ── The stored runs list ─────────────────────────────────────────────────────────────────────

local function UpdateList()
	local runs = StoredRuns();
	local count = table.getn(runs);
	local offset = FauxScrollFrame_GetOffset and FauxScrollFrame_GetOffset(win.scroll) or 0;
	for i = 1, ROWS do
		local row = win.rows[i];
		local n = offset + i;          -- 1 the newest
		local rec = runs[count - n + 1];
		if rec then
			row.index:SetText(GREY .. n .. "|r");
			row.name:SetText(string.format("%s  %s", rec.zname or rec.zone or "Unknown", RESULT[rec.result or ""] or (rec.result or "")));
			row.detail:SetText(GREY .. string.format("%s%s", Clock(rec.duration),
				rec.started and ("  ·  " .. date("%d %b %H:%M", rec.started)) or "") .. "|r");
			row.which = n;
			row:Show();
		else
			row:Hide();
		end
	end
	if FauxScrollFrame_Update then
		FauxScrollFrame_Update(win.scroll, count, ROWS, ROW_H);
	end
	if count == 0 then win.empty:Show(); else win.empty:Hide(); end
end

-- ── Refresh everything from the saved settings ──────────────────────────────────────────────

local function Refresh()
	if not win or not win:IsShown() then return; end
	local runs = StoredRuns();
	local count, limit = table.getn(runs), API.KeepLimit();
	local cur = API.Recording();
	if cur then
		win.status:SetText(string.format("%sRecording|r %s  %s", GREEN, cur.zname or cur.zone or "a run", GREY .. Clock(API.RunTime()) .. "|r"));
	else
		win.status:SetText(GREY .. "Not recording right now|r");
	end
	win.count:SetText(string.format("%d of %d runs stored", count, limit));

	updating = true;
	win.auto:SetChecked(ASRLogsDB.autoSave and true or false);
	win.slider:SetValue(limit);
	updating = false;
	win.keepValue:SetText(string.format("%s%d|r run%s", GREEN, limit, limit == 1 and "" or "s"));
	if count > limit then
		win.keepWarn:SetText(string.format("|cfff2b84bThe %d oldest stored run%s will be dropped when your next run is stored. Upload any you still need first.|r",
			count - limit, count - limit == 1 and "" or "s"));
	else
		win.keepWarn:SetText(GREY .. "Fewer runs keep logins and reloads quick. Runs you uploaded stay on the website.|r");
	end

	UpdateList();
	if count > 0 then
		win.exportBtn:Enable();
		win.clearBtn:Enable();
	else
		win.exportBtn:Disable();
		win.clearBtn:Disable();
	end
end
ASRLogs_RefreshSettings = Refresh;

StaticPopupDialogs["ASRLOGS_CLEAR"] = {
	text = "Forget all %d stored ASR Logs runs?\n\nRuns you uploaded stay on the website. Runs you have not uploaded are lost.",
	button1 = "Forget them",
	button2 = CANCEL or "Cancel",
	OnAccept = function()
		API.ClearRuns();
		Refresh();
	end,
	timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
};

-- ── Building the window ─────────────────────────────────────────────────────────────────────

local function Build()
	win = CreateFrame("Frame", "ASRLogsSettingsFrame", UIParent);
	win:SetWidth(WIDTH);
	win:SetHeight(HEIGHT);
	win:SetPoint("CENTER");
	win:SetFrameStrata("DIALOG");
	win:SetToplevel(true);
	win:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true, tileSize = 32, edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	});
	win:SetBackdropColor(0.55, 0.55, 0.55, 1);
	win:EnableMouse(true);
	win:SetMovable(true);
	win:SetClampedToScreen(true);
	win:RegisterForDrag("LeftButton");
	win:SetScript("OnDragStart", win.StartMoving);
	win:SetScript("OnDragStop", win.StopMovingOrSizing);
	table.insert(UISpecialFrames, "ASRLogsSettingsFrame");

	-- header: a green band, the icon, the name and what it is for
	local band = win:CreateTexture(nil, "BORDER");
	band:SetTexture(0.55, 0.82, 0.14, 0.12);
	band:SetPoint("TOPLEFT", 12, -12);
	band:SetPoint("TOPRIGHT", -12, -12);
	band:SetHeight(58);
	local icon = win:CreateTexture(nil, "ARTWORK");
	icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09");
	icon:SetWidth(38);
	icon:SetHeight(38);
	icon:SetPoint("TOPLEFT", 22, -22);
	local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
	title:SetPoint("TOPLEFT", 70, -23);
	title:SetText(GREEN .. "ASR|r Logs");
	local version = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall");
	version:SetPoint("LEFT", title, "RIGHT", 8, -1);
	version:SetText("v" .. (GetAddOnMetadata and GetAddOnMetadata("ASRLogs", "Version") or "?"));
	Small("Records every run you play: damage, boss fights, picks, talents and gear, survival and stats.", 70, -43, WIDTH - 70 - 40);
	local close = CreateFrame("Button", nil, win, "UIPanelCloseButton");
	close:SetPoint("TOPRIGHT", -6, -6);

	-- the website, copyable
	Small("Upload and view runs at", 18, -82, 150, "GameFontNormalSmall");
	local url = CreateFrame("EditBox", nil, win, "InputBoxTemplate");
	url:SetWidth(250);
	url:SetHeight(20);
	url:SetPoint("TOPLEFT", 172, -77);
	url:SetAutoFocus(false);
	url:SetFontObject(ChatFontNormal);
	url:SetText(API.WEBSITE);
	url:SetCursorPosition(0);
	url:SetScript("OnEditFocusGained", function(self) self:HighlightText(); end);
	url:SetScript("OnTextChanged", function(self, userInput)
		if userInput and self:GetText() ~= API.WEBSITE then
			self:SetText(API.WEBSITE);
			self:HighlightText();
		end
	end);
	url:SetScript("OnEscapePressed", function(self) self:ClearFocus(); end);
	Tooltip(url, "Website", "Click, then Ctrl+C to copy the address (links can't be clicked in game).");

	-- status
	win.status = Small("", 18, -108, 280, "GameFontHighlight");
	win.count = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	win.count:SetPoint("TOPRIGHT", -20, -110);

	-- auto-save
	Header("Auto-save", -136);
	win.auto = CreateFrame("CheckButton", "ASRLogsAutoSaveCheck", win, "UICheckButtonTemplate");
	win.auto:SetPoint("TOPLEFT", 14, -152);
	local autoLabel = _G["ASRLogsAutoSaveCheckText"];
	if autoLabel then
		autoLabel:SetText("Save finished runs for the uploader automatically");
		autoLabel:SetFontObject(GameFontHighlight);
	end
	win.auto:SetScript("OnClick", function(self)
		if updating then return; end
		API.SetAutoSave(self:GetChecked() and true or false);
		Refresh();
	end);
	Small(GREY .. "Back in the hub after a run, a 6-second countdown (with Cancel) appears, then the interface reloads once so the game writes your runs. Keep the ASR Logs Uploader running on your PC to send them. Off unless you turn it on.|r", 44, -180, WIDTH - 44 - 24);

	-- runs to keep
	Header("Runs to keep", -228);
	win.slider = CreateFrame("Slider", "ASRLogsKeepSlider", win, "OptionsSliderTemplate");
	win.slider:SetWidth(300);
	win.slider:SetHeight(16);
	win.slider:SetPoint("TOPLEFT", 24, -256);
	win.slider:SetMinMaxValues(API.KEEP_MIN, API.KEEP_MAX);
	win.slider:SetValueStep(1);
	local low, high, label = _G["ASRLogsKeepSliderLow"], _G["ASRLogsKeepSliderHigh"], _G["ASRLogsKeepSliderText"];
	if low then low:SetText(tostring(API.KEEP_MIN)); end
	if high then high:SetText(tostring(API.KEEP_MAX)); end
	if label then label:SetText(""); end
	win.slider:SetScript("OnValueChanged", function(self, value)
		if updating then return; end
		API.SetKeep(math.floor(value + 0.5), false);
		Refresh();
	end);
	win.keepValue = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge");
	win.keepValue:SetPoint("LEFT", win.slider, "RIGHT", 22, 0);
	win.keepWarn = Small("", 24, -284, WIDTH - 24 - 24);

	-- stored runs
	Header("Stored runs", -320);
	win.rows = {};
	for i = 1, ROWS do
		local row = CreateFrame("Frame", nil, win);
		row:SetHeight(ROW_H);
		row:SetPoint("TOPLEFT", 16, -336 - (i - 1) * ROW_H);
		row:SetPoint("RIGHT", win, "RIGHT", -40, 0);
		if math.fmod(i, 2) == 0 then
			local stripe = row:CreateTexture(nil, "BACKGROUND");
			stripe:SetAllPoints();
			stripe:SetTexture(1, 1, 1, 0.03);
		end
		row.index = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
		row.index:SetPoint("LEFT", 6, 0);
		row.index:SetWidth(20);
		row.index:SetJustifyH("RIGHT");
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
		row.name:SetPoint("LEFT", 32, 0);
		row.name:SetWidth(200);
		row.name:SetJustifyH("LEFT");
		row.detail = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
		row.detail:SetPoint("LEFT", 236, 0);
		row.copy = CreateFrame("Button", nil, row, "UIPanelButtonTemplate");
		row.copy:SetWidth(56);
		row.copy:SetHeight(20);
		row.copy:SetPoint("RIGHT", -2, 0);
		row.copy:SetText("Copy");
		row.copy:SetScript("OnClick", function() ASRLogs_ShowExport(row.which); end);
		Tooltip(row.copy, "Copy this run", "Opens the export window on this run: Ctrl+C, then paste it on the website's Upload page.");
		win.rows[i] = row;
	end
	win.scroll = CreateFrame("ScrollFrame", "ASRLogsRunScroll", win, "FauxScrollFrameTemplate");
	win.scroll:SetPoint("TOPLEFT", 16, -336);
	win.scroll:SetPoint("BOTTOMRIGHT", win, "TOPRIGHT", -38, -336 - ROWS * ROW_H);
	win.scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, UpdateList);
	end);
	win.empty = Small(GREY .. "No runs stored yet. Play a run and it shows up here.|r", 40, -380, WIDTH - 80);

	-- the buttons along the bottom
	win.exportBtn = Button("Export latest", 120);
	win.exportBtn:SetPoint("BOTTOMLEFT", 18, 18);
	win.exportBtn:SetScript("OnClick", function() ASRLogs_ShowExport(1); end);
	Tooltip(win.exportBtn, "Export latest", "Copy your newest run to paste on the website. No reload needed.");
	local saveBtn = Button("Save now", 100);
	saveBtn:SetPoint("LEFT", win.exportBtn, "RIGHT", 8, 0);
	saveBtn:SetScript("OnClick", function() ReloadUI(); end);
	Tooltip(saveBtn, "Save now", "Reloads the interface so the game writes your runs to disk, for the uploader or a file upload. Same as /asrlogs save.");
	win.clearBtn = Button("Clear all...", 100);
	win.clearBtn:SetPoint("BOTTOMRIGHT", -18, 18);
	win.clearBtn:SetScript("OnClick", function()
		StaticPopup_Show("ASRLOGS_CLEAR", table.getn(StoredRuns()));
	end);
	Tooltip(win.clearBtn, "Clear all", "Forget every stored run. Asks first. Runs you uploaded stay on the website.");

	-- keep the status and the list current while open
	local acc = 0;
	win:SetScript("OnUpdate", function(_, elapsed)
		acc = acc + elapsed;
		if acc >= 1 then
			acc = 0;
			Refresh();
		end
	end);
	win:SetScript("OnShow", Refresh);
	-- a new frame starts out shown: hide it, so the first /asrlogs opens it rather than closing it
	win:Hide();
end

function ASRLogs_ShowSettings()
	if not win then
		Build();
	end
	if win:IsShown() then
		win:Hide();
	else
		win:Show();
		Refresh();
	end
end

-- ── A page in Interface Options > AddOns ─────────────────────────────────────────────────────

local panel = CreateFrame("Frame", "ASRLogsOptionsPanel", UIParent);
panel.name = "ASR Logs";
local ptitle = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge");
ptitle:SetPoint("TOPLEFT", 16, -16);
ptitle:SetText(GREEN .. "ASR|r Logs");
local ptext = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall");
ptext:SetPoint("TOPLEFT", ptitle, "BOTTOMLEFT", 0, -8);
ptext:SetWidth(380);
ptext:SetJustifyH("LEFT");
ptext:SetText("Records every run you play for " .. API.WEBSITE .. ". Auto-save, how many runs to keep and your stored runs are in the ASR Logs window (also /asrlogs).");
local popen = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate");
popen:SetWidth(180);
popen:SetHeight(24);
popen:SetPoint("TOPLEFT", ptext, "BOTTOMLEFT", 0, -12);
popen:SetText("Open ASR Logs settings");
popen:SetScript("OnClick", function()
	if InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then
		HideUIPanel(InterfaceOptionsFrame);
	end
	if not win or not win:IsShown() then
		ASRLogs_ShowSettings();
	end
end);
if InterfaceOptions_AddCategory then
	InterfaceOptions_AddCategory(panel);
end
