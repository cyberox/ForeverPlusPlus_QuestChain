local _, ns = ...

-- The quest compendium: every quest QuestieDB knows, by zone. Zones are listed on the
-- left (grouped by continent, dungeons and the rest); the right shows the chosen zone's
-- quests, with chains grouped under their first quest. Open it with /questchain list.

local WIDTH, HEIGHT = 900, 580
local LIST_WIDTH = 270
local ROW = 18
local BATCH = 80 -- each quest is read whole through the kit, so fewer a frame than a field list

-- Zones by continent (Data/Zones.lua).
local EASTERN_KINGDOMS, KALIMDOR = ns.easternKingdoms, ns.kalimdor
local continentOf = {}
for _, id in ipairs(EASTERN_KINGDOMS) do
	continentOf[id] = "Eastern Kingdoms"
end
for _, id in ipairs(KALIMDOR) do
	continentOf[id] = "Kalimdor"
end
local GROUPS = { "Eastern Kingdoms", "Kalimdor", "Dungeons", "Other zones" }

local catalog = { info = {}, zones = {}, chainOf = {}, scanning = false, ready = false }
local focusQuest -- the quest to show and mark, when opened from the chain list
local frame
local selectedZone
local collapsed = {}
local searchText = ""

local module = ns.module
local Questie = ns.kit and ns.kit.QuestieDB
local function settings()
	return module.db -- mine, filterRace/Class/Profession/Level, hideDone, hideBreadcrumbs, hideRepeatable
end

--------------------------------------------------------------------------------
-- The catalog: read once, a few hundred quests at a time
--------------------------------------------------------------------------------

local function zoneName(zoneID)
	local map = _G.C_Map
	if map and map.GetAreaInfo then
		local getInfo = map.GetAreaInfo
		local ok, name = pcall(function()
			return getInfo(zoneID)
		end)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
	end
	return "Zone " .. zoneID
end

local function groupOf(zoneID)
	if continentOf[zoneID] then
		return continentOf[zoneID]
	end
	if ns.dungeonAreas and ns.dungeonAreas[zoneID] then
		return "Dungeons"
	end
	return "Other zones"
end

local function addUnique(list, id)
	for _, existing in ipairs(list) do
		if existing == id then
			return
		end
	end
	list[#list + 1] = id
end

-- Chains: quests joined by prerequisites or "next in chain", whichever way round.
local function buildChains()
	local info = catalog.info
	local before, after = {}, {}
	local function link(from, to)
		if info[from] and info[to] and from ~= to then
			before[to] = before[to] or {}
			after[from] = after[from] or {}
			addUnique(before[to], from)
			addUnique(after[from], to)
		end
	end
	for id, q in pairs(info) do
		if type(q.single) == "table" and #q.single > 0 then
			for _, pre in ipairs(q.single) do
				link(pre, id)
			end
		elseif type(q.group) == "table" then
			for _, pre in ipairs(q.group) do
				link(pre, id)
			end
		end
		if q.next and info[q.next] and not (info[q.next].single or info[q.next].group) then
			link(id, q.next)
		end
	end

	local ids = {}
	for id in pairs(info) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	local chainOf, chains = {}, {}
	for _, start in ipairs(ids) do
		if not chainOf[start] and (before[start] or after[start]) then
			local members, queue = {}, { start }
			chainOf[start] = true
			local i = 1
			while queue[i] do
				local id = queue[i]
				members[#members + 1] = id
				for _, list in ipairs({ before[id] or {}, after[id] or {} }) do
					for _, other in ipairs(list) do
						if not chainOf[other] then
							chainOf[other] = true
							queue[#queue + 1] = other
						end
					end
				end
				i = i + 1
			end
			-- Longest path from a start, so steps list in order.
			local depth, visiting = {}, {}
			local function depthOf(id)
				if depth[id] then
					return depth[id]
				end
				if visiting[id] then
					return 0
				end
				visiting[id] = true
				local d = 0
				for _, pre in ipairs(before[id] or {}) do
					d = math.max(d, depthOf(pre) + 1)
				end
				visiting[id] = nil
				depth[id] = d
				return d
			end
			for _, id in ipairs(members) do
				depthOf(id)
			end
			table.sort(members, function(a, b)
				if depth[a] ~= depth[b] then
					return depth[a] < depth[b]
				end
				return a < b
			end)
			local chain = { quests = members, name = info[members[1]].name, zone = info[members[1]].zone }
			for _, id in ipairs(members) do
				chainOf[id] = chain
			end
			chains[#chains + 1] = chain
		end
	end

	-- Each zone: its chains (listed in the zone of their first quest) and its single quests.
	local zones = {}
	local function zoneFor(id)
		local zone = zones[id]
		if not zone then
			zone = { id = id, name = zoneName(id), chains = {}, singles = {} }
			zones[id] = zone
		end
		return zone
	end
	for _, chain in ipairs(chains) do
		if chain.zone > 0 then
			table.insert(zoneFor(chain.zone).chains, chain)
		end
	end
	for _, id in ipairs(ids) do
		local q = info[id]
		if q.zone > 0 and chainOf[id] == nil then
			table.insert(zoneFor(q.zone).singles, id)
		end
	end
	local function byLevel(a, b)
		local qa, qb = info[a], info[b]
		if qa.level ~= qb.level then
			return qa.level < qb.level
		end
		return a < b
	end
	for _, zone in pairs(zones) do
		table.sort(zone.singles, byLevel)
		table.sort(zone.chains, function(a, b)
			return byLevel(a.quests[1], b.quests[1])
		end)
	end
	catalog.zones = zones
	catalog.chainOf = chainOf

	-- The breadcrumbs of each quest: the quests that lead on to it.
	local breadcrumbsOf = {}
	for _, id in ipairs(ids) do
		local target = info[id].breadcrumb
		if target and info[target] then
			breadcrumbsOf[target] = breadcrumbsOf[target] or {}
			table.insert(breadcrumbsOf[target], id)
		end
	end
	catalog.breadcrumbsOf = breadcrumbsOf
end

local waiting = {} -- callbacks of ns.WithCatalog, called when a scan ends

local function startScan(onDone)
	if catalog.ready then
		return
	end
	if catalog.scanning then
		-- Someone else started reading: join them.
		waiting[#waiting + 1] = function()
			onDone()
		end
		return
	end
	local function finish()
		onDone()
		local list = waiting
		waiting = {}
		for _, fn in ipairs(list) do
			pcall(fn, catalog)
		end
	end
	if not Questie.IsReady() then
		catalog.problem = Questie.Status() == "missing"
			and "QuestieDB is not installed, so there are no quests to list."
			or "QuestieDB is not loaded, so there are no quests to list."
		finish()
		return
	end
	local ids = Questie.Ids("Quest")
	if type(ids) ~= "table" or #ids == 0 then
		catalog.problem = "QuestieDB gave no quests."
		finish()
		return
	end
	catalog.scanning = true
	catalog.problem = nil
	local offset = 1
	local function tick()
		for i = offset, math.min(offset + BATCH - 1, #ids) do
			local id = ids[i]
			local quest = Questie.Quest(id)
			if quest and type(quest.name) == "string" and quest.name ~= "" then
				local name = quest.name
				catalog.info[id] = {
					id = id,
					name = name,
					lname = name:lower(),
					zone = quest.areaID or 0,
					level = quest.level or 0,
					reqLevel = quest.requiredLevel or 0,
					races = quest.races or 0,
					classes = quest.classes or 0,
					single = quest.prerequisites.any,
					group = quest.prerequisites.all,
					next = quest.next,
					skill = type(quest.requiredSkill) == "table" and quest.requiredSkill.id or nil, -- a profession it asks for
					breadcrumb = quest.breadcrumbFor, -- the quest it leads on to, for a breadcrumb
					repeatable = quest.repeatable and true or false,
				}
			end
		end
		offset = offset + BATCH
		if offset <= #ids then
			C_Timer.After(0, tick)
		else
			buildChains()
			catalog.scanning, catalog.ready = false, true
			finish()
		end
	end
	C_Timer.After(0, tick)
end

--------------------------------------------------------------------------------
-- Who can take a quest
--------------------------------------------------------------------------------

local function hasBit(mask, bit)
	return math.floor(mask / bit) % 2 == 1
end

local PROFESSIONS = ns.professionSkills -- Data/Zones.lua

local function hasProfession(skill)
	local api = _G.ForeverPlusPlusAPI and _G.ForeverPlusPlusAPI.v1
	if not (api and api.GetProfessionSkill) then
		return true
	end -- cannot tell: show it
	local ok, info = pcall(api.GetProfessionSkill, skill)
	return not ok or info ~= nil
end

-- Whether the character can take the quest, by the checks `db` turns on (filterLevel, filterProfession,
-- filterRace, filterClass).
local function canTake(q, db)
	-- Not before the level the quest becomes available at.
	if db.filterLevel and q.reqLevel > UnitLevel("player") then
		return false
	end
	if db.filterProfession and q.skill and PROFESSIONS[q.skill] and not hasProfession(q.skill) then
		return false
	end
	if db.filterRace and q.races ~= 0 then
		local _, _, raceID = UnitRace("player")
		local lib = _G.LibQuestieDB
		local byID = type(lib) == "table" and type(lib.Enum) == "table" and lib.Enum.raceMaskById
		local bit = type(byID) == "table" and byID[raceID] or 2 ^ ((raceID or 1) - 1)
		if not hasBit(q.races, bit) then
			return false
		end
	end
	if db.filterClass and q.classes ~= 0 then
		local _, _, classID = UnitClass("player")
		if not hasBit(q.classes, 2 ^ ((classID or 1) - 1)) then
			return false
		end
	end
	return true
end

-- The "Only quests for me" filter: the checks the module's options turn on.
local function playerAllows(q)
	if not settings().mine then
		return true
	end
	return canTake(q, settings())
end

local ALL_CHECKS = { filterLevel = true, filterProfession = true, filterRace = true, filterClass = true }

local function questVisible(q)
	if not playerAllows(q) then
		return false
	end
	if
		settings().hideDone
		and not q.repeatable
		and C_QuestLog
		and C_QuestLog.IsQuestFlaggedCompleted
		and C_QuestLog.IsQuestFlaggedCompleted(q.id)
	then
		return false
	end
	-- An optional quest that only leads on to another one.
	if settings().hideBreadcrumbs and q.breadcrumb then
		return false
	end
	if settings().hideRepeatable and q.repeatable then
		return false
	end
	if searchText ~= "" and not q.lname:find(searchText, 1, true) then
		return false
	end
	return true
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function newRow(list)
	local row = CreateFrame("Button", nil, list.child)
	row:SetHeight(ROW)
	row.hover = row:CreateTexture(nil, "HIGHLIGHT")
	row.hover:SetAllPoints()
	row.hover:SetColorTexture(1, 1, 1, 0.08)
	row.selected = row:CreateTexture(nil, "BACKGROUND")
	row.selected:SetAllPoints()
	row.selected:SetColorTexture(1, 0.82, 0, 0.14)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(13, 13)
	row.right = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	row.right:SetPoint("RIGHT", -4, 0)
	row.right:SetJustifyH("RIGHT")
	row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	return row
end

-- One scrolling list of rows; lay out with list:Fill(entries, setup).
local function newList(parent, wire)
	local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", -24, 4)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(1, 1)
	scroll:SetScrollChild(child)
	local list = { scroll = scroll, child = child, rows = {} }
	scroll:SetScript("OnSizeChanged", function(_, width)
		child:SetWidth(math.max(1, width))
	end)

	function list:Fill(entries, setup)
		local y = 0
		for i, entry in ipairs(entries) do
			local row = self.rows[i]
			if not row then
				row = newRow(self)
				wire(row)
				self.rows[i] = row
			end
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
			row:SetPoint("RIGHT", child, "RIGHT", 0, 0)
			row.entry = entry
			setup(row, entry)
			row:Show()
			y = y + ROW
		end
		for i = #entries + 1, #self.rows do
			self.rows[i]:Hide()
		end
		child:SetHeight(math.max(1, y))
		scroll:UpdateScrollChildRect()
	end
	return list
end

local function placeText(row, indent, iconShown)
	row.icon:SetShown(iconShown)
	row.icon:ClearAllPoints()
	row.icon:SetPoint("LEFT", indent + 2, 0)
	row.text:ClearAllPoints()
	row.text:SetPoint("LEFT", indent + (iconShown and 20 or 4), 0)
	row.text:SetPoint("RIGHT", row.right, "LEFT", -4, 0)
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local refreshZones, refreshQuests
local pendingFocus

local function completedIn(zone)
	local done, total = 0, 0
	local info = catalog.info
	local function count(id)
		local q = info[id]
		-- Repeatable quests have no lasting completed flag: they stay out of the counts.
		if q and not q.repeatable and playerAllows(q) then
			total = total + 1
			if C_QuestLog.IsQuestFlaggedCompleted(id) then
				done = done + 1
			end
		end
	end
	for _, chain in ipairs(zone.chains) do
		for _, id in ipairs(chain.quests) do
			count(id)
		end
	end
	for _, id in ipairs(zone.singles) do
		count(id)
	end
	return done, total
end

local function zoneMatches(zone)
	if searchText == "" then
		return true
	end
	if zone.name:lower():find(searchText, 1, true) then
		return true
	end
	local info = catalog.info
	for _, chain in ipairs(zone.chains) do
		for _, id in ipairs(chain.quests) do
			if info[id].lname:find(searchText, 1, true) then
				return true
			end
		end
	end
	for _, id in ipairs(zone.singles) do
		if info[id].lname:find(searchText, 1, true) then
			return true
		end
	end
	return false
end

local function zoneEntries()
	local byGroup = {}
	for _, zone in pairs(catalog.zones) do
		if (#zone.chains > 0 or #zone.singles > 0) and zoneMatches(zone) then
			local group = groupOf(zone.id)
			byGroup[group] = byGroup[group] or {}
			table.insert(byGroup[group], zone)
		end
	end
	local entries = {}
	for _, group in ipairs(GROUPS) do
		local zones = byGroup[group]
		if zones then
			table.sort(zones, function(a, b)
				return a.name < b.name
			end)
			table.insert(entries, { group = group, count = #zones })
			if not collapsed[group] or searchText ~= "" then
				for _, zone in ipairs(zones) do
					table.insert(entries, { zone = zone })
				end
			end
		end
	end
	return entries
end

local function setupZoneRow(row, entry)
	if entry.group then
		placeText(row, 2, false)
		row.text:SetFontObject("GameFontNormal")
		row.text:SetText(((collapsed[entry.group] and searchText == "") and "+ " or "- ") .. entry.group)
		row.text:SetTextColor(1, 0.82, 0)
		row.right:SetText(entry.count)
		row.selected:Hide()
	else
		placeText(row, 14, false)
		row.text:SetFontObject("GameFontHighlightSmall")
		row.text:SetText(entry.zone.name)
		row.text:SetTextColor(1, 1, 1)
		local done, total = completedIn(entry.zone)
		row.right:SetText(("%d/%d"):format(done, total))
		row.selected:SetShown(selectedZone == entry.zone.id)
	end
end

local function onZoneClick(row)
	local entry = row.entry
	if not entry then
		return
	end
	if entry.group then
		collapsed[entry.group] = not collapsed[entry.group] or nil
	else
		selectedZone = entry.zone.id
	end
	refreshZones()
	refreshQuests()
end

local function questEntries(zone)
	local info = catalog.info
	local entries = {}
	for _, chain in ipairs(zone.chains) do
		local shown = {}
		for i, id in ipairs(chain.quests) do
			if questVisible(info[id]) then
				shown[#shown + 1] = { id = id, step = i, total = #chain.quests }
			end
		end
		if #shown > 0 then
			table.insert(entries, { header = chain.name, count = #chain.quests, chain = true })
			for _, entry in ipairs(shown) do
				table.insert(entries, entry)
			end
		end
	end
	local singles = {}
	for _, id in ipairs(zone.singles) do
		if questVisible(info[id]) then
			singles[#singles + 1] = { id = id }
		end
	end
	if #singles > 0 then
		table.insert(entries, { header = "Other quests", count = #singles })
		for _, entry in ipairs(singles) do
			table.insert(entries, entry)
		end
	end
	return entries
end

local function setupQuestRow(row, entry)
	row.selected:SetShown(entry.id ~= nil and entry.id == focusQuest)
	if entry.header then
		placeText(row, 2, false)
		row.text:SetFontObject("GameFontNormal")
		row.text:SetText((entry.chain and (ns.chainIcon .. " ") or "") .. entry.header)
		row.text:SetTextColor(1, 0.82, 0)
		row.right:SetText(entry.chain and (entry.count .. " quests") or entry.count)
		row.selected:Hide()
	else
		local q = catalog.info[entry.id]
		placeText(row, entry.step and 14 or 6, true)
		row.text:SetFontObject("GameFontHighlightSmall")
		local texture, r, g, b = unpack(ns.questState(entry.id))
		if q.repeatable then
			-- The game's blue "?" for a repeatable quest.
			local atlas = "Recurringactivequesticon"
			if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
				row.icon:SetAtlas(atlas)
			else
				row.icon:SetTexture("Interface\\GossipFrame\\DailyActiveQuestIcon")
			end
		else
			row.icon:SetTexture(texture)
		end
		row.text:SetText((entry.step and (entry.step .. ". ") or "") .. q.name)
		-- Breadcrumb quests are grey until they are handed in, then green like any done quest; their icon
		-- still shows done, in the log or open.
		local done = C_QuestLog.IsQuestFlaggedCompleted(entry.id)
		if q.breadcrumb and not done then
			r, g, b = 0.6, 0.6, 0.6
		elseif q.repeatable then
			r, g, b = 0.45, 0.75, 1
		end
		row.text:SetTextColor(r, g, b)
		row.right:SetText(q.level > 0 and ("[" .. q.level .. "]") or "")
	end
end

local function onQuestEnter(row)
	local entry = row.entry
	if not entry or not entry.id then
		return
	end
	local q = catalog.info[entry.id]
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(q.name, 1, 1, 1)
	if q.level > 0 then
		GameTooltip:AddLine("Level " .. q.level, 0.78, 0.78, 0.78)
	end
	if q.reqLevel > 0 then
		local late = UnitLevel("player") < q.reqLevel
		GameTooltip:AddLine(
			"Requires level " .. q.reqLevel,
			late and 1 or 0.78,
			late and 0.3 or 0.78,
			late and 0.3 or 0.78
		)
	end
	if q.repeatable then
		GameTooltip:AddLine("Repeatable", 0.45, 0.75, 1)
	end
	if q.breadcrumb then
		GameTooltip:AddLine("Breadcrumb: optional, leads on to another quest", 0.6, 0.6, 0.6, true)
	end
	ns.addChain(GameTooltip, entry.id, nil)
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Shift-click to link in chat", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

local function onQuestClick(row)
	local entry = row.entry
	if not entry or not entry.id or not IsShiftKeyDown() then
		return
	end
	local q = catalog.info[entry.id]
	local link = ("|cffffff00|Hquest:%d:%d|h[%s]|h|r"):format(entry.id, q.level, q.name)
	if ChatEdit_InsertLink then
		ChatEdit_InsertLink(link)
	end
end

refreshZones = function()
	if not frame or not frame:IsShown() then
		return
	end
	if not catalog.ready then
		frame.status:SetText(catalog.problem or "Reading quests…")
		frame.status:Show()
		frame.zones:Fill({}, setupZoneRow)
		return
	end
	frame.status:Hide()
	frame.zones:Fill(zoneEntries(), setupZoneRow)
end

refreshQuests = function()
	if not frame or not frame:IsShown() then
		return
	end
	local zone = catalog.ready and selectedZone and catalog.zones[selectedZone]
	if not zone then
		frame.pageTitle:SetText("Quests")
		frame.pageNote:SetText(catalog.ready and "Pick a zone on the left." or "")
		frame.quests:Fill({}, setupQuestRow)
		return
	end
	local done, total = completedIn(zone)
	frame.pageTitle:SetText(zone.name)
	frame.pageNote:SetText(("%d of %d quests done"):format(done, total))
	frame.quests:Fill(questEntries(zone), setupQuestRow)
end

local function refreshAll()
	refreshZones()
	refreshQuests()
end

local function createWindow()
	frame = CreateFrame("Frame", "ForeverPlusPlus_QuestChainCompendium", UIParent, "ButtonFrameTemplate")
	ButtonFrameTemplate_HidePortrait(frame)
	ButtonFrameTemplate_HideButtonBar(frame)
	frame.Inset:Hide()
	frame:SetTitle("Quest Chain Compendium")
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetPoint("CENTER")
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	tinsert(UISpecialFrames, "ForeverPlusPlus_QuestChainCompendium")

	-- Header: search and the two filters.
	local search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	search:SetSize(LIST_WIDTH - 10, 22)
	search:SetPoint("TOPLEFT", 16, -34)
	search:SetAutoFocus(false)
	local token = 0
	search:HookScript("OnTextChanged", function(self)
		token = token + 1
		local mine = token
		C_Timer.After(0.25, function()
			if mine ~= token then
				return
			end
			searchText = self:GetText():lower()
			refreshAll()
		end)
	end)

	local function checkbox(label, key, anchor, x)
		local check = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
		check:SetSize(24, 24)
		check:SetPoint("LEFT", anchor, "RIGHT", x, 0)
		check.Text:SetFontObject("GameFontHighlightSmall")
		check.Text:SetText(label)
		check:SetChecked(settings()[key] and true or false)
		check:SetScript("OnClick", function(self)
			settings()[key] = self:GetChecked() and true or false
			refreshAll()
		end)
		return check
	end
	frame.search = search
	frame.mineCheck = checkbox("Only quests for me", "mine", search, 14)
	frame.doneCheck = checkbox("Hide completed", "hideDone", frame.mineCheck.Text, 16)
	frame.breadcrumbCheck = checkbox("Hide breadcrumbs", "hideBreadcrumbs", frame.doneCheck.Text, 16)
	frame.repeatCheck = checkbox("Hide repeatable", "hideRepeatable", frame.breadcrumbCheck.Text, 16)

	-- Left: zones.
	local left = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	left:SetPoint("TOPLEFT", 8, -64)
	left:SetPoint("BOTTOMLEFT", 8, 8)
	left:SetWidth(LIST_WIDTH)
	frame.zones = newList(left, function(row)
		row:SetScript("OnClick", onZoneClick)
	end)

	frame.status = left:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.status:SetPoint("TOPLEFT", 12, -14)
	frame.status:SetPoint("RIGHT", -12, 0)
	frame.status:SetJustifyH("LEFT")
	frame.status:SetWordWrap(true)

	-- Right: the zone's quests.
	local right = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 4, 0)
	right:SetPoint("BOTTOMRIGHT", -8, 8)
	frame.pageTitle = right:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	frame.pageTitle:SetPoint("TOPLEFT", 12, -10)
	frame.pageNote = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	frame.pageNote:SetPoint("TOPRIGHT", -14, -14)
	local body = CreateFrame("Frame", nil, right)
	body:SetPoint("TOPLEFT", 0, -34)
	body:SetPoint("BOTTOMRIGHT", 0, 0)
	frame.quests = newList(body, function(row)
		row:SetScript("OnEnter", onQuestEnter)
		row:SetScript("OnLeave", function()
			GameTooltip:Hide()
		end)
		row:SetScript("OnClick", onQuestClick)
	end)

	frame:SetScript("OnShow", function()
		startScan(function()
			-- Open on the zone the player is in.
			if not selectedZone then
				local map = _G.C_Map
				local mapID = map and map.GetBestMapForUnit and map.GetBestMapForUnit("player")
				local info = mapID and map.GetMapInfo and map.GetMapInfo(mapID)
				local name = info and info.name
				if name then
					for id, zone in pairs(catalog.zones) do
						if zone.name == name then
							selectedZone = id
							break
						end
					end
				end
			end
			if pendingFocus then
				local id = pendingFocus
				pendingFocus = nil
				ns.FocusQuest(id)
			else
				refreshAll()
			end
		end)
		refreshAll()
	end)
	frame:Hide()
	return frame
end

-- Quests turned in or taken while it is open update its marks.
function ns.EnableCompendium(owner)
	for _, event in ipairs({ "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "PLAYER_LEVEL_UP" }) do
		owner:On(event, function()
			if frame and frame:IsShown() and catalog.ready then
				refreshAll()
			end
		end)
	end
end

-- Calls fn(catalog) once the quests are read (reading them first, if nobody has). The catalog's `ready` is
-- false when they couldn't be, with `problem` saying why.
function ns.WithCatalog(fn)
	if catalog.ready then
		fn(catalog)
		return
	end
	waiting[#waiting + 1] = fn
	if not catalog.scanning then
		startScan(function() end)
	end
end

-- The breadcrumbs of a quest the character could take now and hasn't: { { id, name } }. Nil until the
-- quests are read.
function ns.OpenBreadcrumbs(questID)
	if not catalog.ready then
		return nil
	end
	local open = {}
	for _, id in ipairs(catalog.breadcrumbsOf[questID] or {}) do
		local q = catalog.info[id]
		if
			canTake(q, ALL_CHECKS)
			and not C_QuestLog.IsQuestFlaggedCompleted(id)
			and not C_QuestLog.GetLogIndexForQuestID(id)
		then
			open[#open + 1] = { id = id, name = q.name }
		end
	end
	return open
end

function ns.HideCompendium()
	if frame then
		frame:Hide()
	end
end

function ns.ToggleCompendium()
	if not module.enabled then
		return
	end
	if not frame then
		createWindow()
	end
	if frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
	end
end

-- Shows a quest in its zone, marked, with the list scrolled to it.
function ns.FocusQuest(id)
	local q = catalog.info[id]
	if not frame or not q then
		return
	end
	local chain = catalog.chainOf[id]
	local zoneID = type(chain) == "table" and chain.zone or q.zone
	local zone = catalog.zones[zoneID]
	if not zone then
		module:Print("|cffffd100Quest Chain|r: " .. q.name .. " is not listed in a zone.")
		return
	end
	focusQuest, selectedZone = id, zoneID
	searchText = ""
	frame.search:SetText("")

	local function indexOf()
		for i, entry in ipairs(questEntries(zone)) do
			if entry.id == id then
				return i
			end
		end
	end
	local index = indexOf()
	if not index then
		-- A filter hides it: show everything rather than nothing.
		local saved = settings()
		saved.mine, saved.hideDone, saved.hideBreadcrumbs, saved.hideRepeatable = false, false, false, false
		frame.mineCheck:SetChecked(false)
		frame.doneCheck:SetChecked(false)
		frame.breadcrumbCheck:SetChecked(false)
		frame.repeatCheck:SetChecked(false)
		index = indexOf()
	end
	refreshAll()
	if index then
		C_Timer.After(0, function()
			local scroll = frame.quests.scroll
			scroll:UpdateScrollChildRect()
			local range = scroll:GetVerticalScrollRange() or 0
			scroll:SetVerticalScroll(math.min(range, math.max(0, (index - 4) * ROW)))
		end)
	end
end

function ns.OpenCompendium(id)
	if not module.enabled then
		return
	end
	if not frame then
		createWindow()
	end
	if catalog.ready then
		frame:Show()
		ns.FocusQuest(id)
	else
		-- Applied once the quests have been read (see the window's OnShow).
		pendingFocus = id
		frame:Show()
	end
end

-- The addon compartment button (the list under the minimap's addon icon).
function _G.ForeverPlusPlus_QuestChain_OnAddonCompartmentClick()
	ns.ToggleCompendium()
end

function _G.ForeverPlusPlus_QuestChain_OnAddonCompartmentEnter(_, button)
	GameTooltip:SetOwner(button, "ANCHOR_LEFT")
	GameTooltip:SetText("Forever++ Quest Chain", 1, 1, 1)
	GameTooltip:AddLine(
		module.enabled and "Click: open the quest compendium" or "Turned off in Forever++",
		0.8,
		0.8,
		0.8
	)
	GameTooltip:Show()
end

function _G.ForeverPlusPlus_QuestChain_OnAddonCompartmentLeave()
	GameTooltip:Hide()
end

ns.parts[#ns.parts + 1] = { enable = ns.EnableCompendium, disable = ns.HideCompendium }
