local _, ns = ...
local module = ns.module
if not module then
	return
end
local isID, questName, questState, getChain, relatedQuests, leadsToDungeonSafe =
	ns.isID, ns.questName, ns.questState, ns.getChain, ns.relatedQuests, ns.leadsToDungeonSafe
local chainIcon, dungeonIcon = ns.chainIcon, ns.dungeonIcon

-- The map's quest log: under each quest that is in a chain, a "Quest chain · step 3 of 7" line. Click it to
-- unfold the chain's steps (done ones grey, the one you are on in white), click it again to fold it. Runs
-- after the game has built its rows: the lines are ours, children of the row, and the row is made as
-- tall as they need. Only the list's own layout is run again, never the game's update.
local logOpen = {} -- [first quest of the chain] = true when unfolded
local LINE = 16

local function newLogLine(button)
	local line = CreateFrame("Button", nil, button)
	line:SetHeight(LINE)
	line.icon = line:CreateTexture(nil, "ARTWORK")
	line.icon:SetSize(13, 13)
	line.icon:SetPoint("LEFT", 0, 0)
	line.label = line:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	line.label:SetPoint("LEFT", line.icon, "RIGHT", 4, 0)
	line.label:SetPoint("RIGHT", line, "RIGHT", 0, 0)
	line.label:SetJustifyH("LEFT")
	line.label:SetWordWrap(false)
	local hl = line:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	line:RegisterForClicks("LeftButtonUp")
	return line
end

local function relayoutLog()
	local contents = QuestScrollFrame and QuestScrollFrame["Contents"]
	if contents and contents.Layout then
		contents:Layout()
	end
end

local function onLogLineClick(line)
	local entry = line.entry
	if entry.toggle then
		logOpen[entry.toggle] = not logOpen[entry.toggle] or nil
		local button = line:GetParent()
		if button.decorate then
			button.decorate(button)
		end
		relayoutLog()
	elseif entry.id then
		if C_QuestLog.GetLogIndexForQuestID(entry.id) and QuestMapFrame_OpenToQuestDetails then
			QuestMapFrame_OpenToQuestDetails(entry.id)
		elseif ns.OpenCompendium then
			ns.OpenCompendium(entry.id)
		end
	end
end

-- The steps of the quest's chain, in order, and which one it is: ids, index, and the chain's icon.
local function logChain(id, mapID)
	local native, data, read = getChain(id, mapID, true)
	local chain = native or (data and data.ids and data)
	local ids, step = chain and chain.ids, chain and chain.step
	if not ids and data and read then
		local ok, related = pcall(relatedQuests, id, read)
		if ok and related then
			ids = {}
			for _, entry in ipairs(related) do
				if type(entry) == "number" then
					ids[#ids + 1] = entry
				end
			end
			for i, entry in ipairs(ids) do
				if entry == id then
					step = i
				end
			end
		end
	end
	if not ids or #ids < 2 or not step then
		return
	end
	return ids, step, leadsToDungeonSafe(id, native, read) and dungeonIcon or chainIcon
end

local function decorateRow(button, mapID)
	-- The height the game gave the row: ours is taken off again, unless the game has made it anew.
	-- The height is read back as a float, so it is compared loosely, and the base is the one kept
	-- from last time (taking our extra off each time would drift when the two don't match exactly).
	local height = button:GetHeight()
	if button.chainFor == button.questID and button.chainSet and math.abs(height - button.chainSet) < 0.5 then
		height = button.chainBase
	end
	button.chainBase, button.chainFor, button.chainSet = nil, nil, nil
	for _, line in ipairs(button.chainLines or {}) do
		line:Hide()
	end

	local id = button.questID
	if not (module.enabled and module.db.logTags and isID(id)) then
		button:SetHeight(height)
		return
	end
	local ids, step, icon = logChain(id, mapID)
	if not ids then
		button:SetHeight(height)
		return
	end

	button.chainLines = button.chainLines or {}
	local key = ids[1]
	local count, y = 0, height
	local function add(entry, text, texture, atlas, r, g, b, indent)
		count = count + 1
		local line = button.chainLines[count]
		if not line then
			line = newLogLine(button)
			button.chainLines[count] = line
		end
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", button, "TOPLEFT", 31 + indent, -y)
		line:SetPoint("RIGHT", button, "RIGHT", -8, 0)
		if atlas then
			line.icon:SetAtlas(atlas)
		else
			line.icon:SetTexture(texture)
		end
		line.label:SetText(text)
		line.label:SetTextColor(r, g, b)
		line.entry = entry
		line:SetScript("OnClick", onLogLineClick)
		line:Show()
		y = y + LINE
	end

	local opened = logOpen[key] == true
	local text = ("%s Quest chain · step %d of %d"):format(icon, step, #ids)
	add(
		{ toggle = key },
		text,
		opened and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up",
		nil,
		1,
		0.82,
		0,
		0
	)
	if opened then
		for i, stepID in ipairs(ids) do
			local texture = unpack(questState(stepID))
			local r, g, b = 0.75, 0.65, 0.4
			if i < step then
				r, g, b = 0.55, 0.55, 0.55
			elseif i == step then
				r, g, b = 1, 1, 1
			end
			add({ id = stepID }, ("%d. %s"):format(i, questName(stepID)), texture, nil, r, g, b, 14)
		end
	end
	local extra = y - height + 2
	button.chainBase, button.chainFor, button.chainSet = height, id, height + extra
	button:SetHeight(height + extra)
end

local function tagLogRows()
	local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
	if not pool or not pool.EnumerateActive then
		return
	end
	local mapID = WorldMapFrame and WorldMapFrame:GetMapID()
	for button in pool:EnumerateActive() do
		button.decorate = function(self)
			decorateRow(self, WorldMapFrame and WorldMapFrame:GetMapID())
		end
		decorateRow(button, mapID)
	end
	relayoutLog()
end

ns.TagLogRows = tagLogRows

-- "Show Quest Chains" in the quest log's settings menu, under "Show Quest Objectives", and in the map's
-- filter menu when the game combines the two. It is the module's logTags option: the checkbox reads and
-- writes it, so the Modules page and the menu always agree. A menu can't be taken back, so the item is
-- only added while the module is on.
local function addToMenu(_, root)
	if not module.enabled then
		return
	end
	root:CreateCheckbox("Show Quest Chains", function()
		return module.db.logTags
	end, function()
		module.db.logTags = not module.db.logTags
		tagLogRows()
	end)
end

local menusAdded = false
local function addMenus()
	if menusAdded or not (Menu and Menu.ModifyMenu) then
		return
	end
	menusAdded = true
	Menu.ModifyMenu("MENU_QUEST_MAP_FRAME_SETTINGS", addToMenu)
	Menu.ModifyMenu("MENU_WORLD_MAP_TRACKING", function(owner, root)
		-- Only where the game puts "Show Quest Objectives" in this menu.
		local parent = owner and owner.GetParent and owner:GetParent()
		local ok, combined = pcall(function()
			return parent and parent.ShouldCombineMapAndQuestMenu and parent:ShouldCombineMapAndQuestMenu()
		end)
		if ok and combined then
			addToMenu(owner, root)
		end
	end)
end

ns.parts[#ns.parts + 1] = {
	enable = function(owner)
		addMenus()
		owner:Hook("QuestLogQuests_Update", tagLogRows)
		tagLogRows()
	end,
	disable = tagLogRows,
	changed = tagLogRows,
}
