local _, ns = ...
local module, kit = ns.module, ns.kit
if not module then
	return
end
local isID, questName, questState, getChain, relatedQuests, leadsToDungeonSafe, isDungeonQuest =
	ns.isID, ns.questName, ns.questState, ns.getChain, ns.relatedQuests, ns.leadsToDungeonSafe, ns.isDungeonQuest
local chainIcon, dungeonIcon = ns.chainIcon, ns.dungeonIcon
local refreshChainPanel

local panel, questGiverHooked
local requestedTitles = {}
local headerHeight = 42
local rowHeight = 16

local function createChainPanel(host)
	-- Same frame and backdrop as GameTooltip, so the panel matches the quest log hover.
	local frame = CreateFrame("Frame", nil, host, "TooltipBackdropTemplate")
	frame:Hide()
	frame:SetFrameLevel(host:GetFrameLevel() + 6)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true) -- the list does not let clicks through to the dialog

	frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -9)
	frame.title:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -9)
	frame.title:SetJustifyH("LEFT")
	frame.title:SetWordWrap(false)

	frame.progress = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	frame.progress:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -25)
	frame.progress:SetJustifyH("LEFT")

	local scroll = CreateFrame("ScrollFrame", "ForeverPlusPlus_QuestChainScroll", frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -headerHeight)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 8)
	frame.scroll, frame.bar = scroll, scroll.ScrollBar or _G.ForeverPlusPlus_QuestChainScrollScrollBar
	if frame.bar then
		frame.bar:Hide()
		frame.bar:SetScript("OnShow", frame.bar.Hide)
	end
	frame.body = CreateFrame("Frame", nil, scroll)
	frame.body:SetSize(1, 1)
	scroll:SetScrollChild(frame.body)
	frame.rows = {}
	return frame
end

-- Fixed to the right of the quest giver's dialog, level with its top, no gap.
local function positionChainPanel(frame, details)
	local scale = frame:GetEffectiveScale()
	local top, bottom = details:GetTop(), UIParent:GetBottom() or 0
	if not top then
		return
	end
	top = top * details:GetEffectiveScale() / scale
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", details, "TOPRIGHT", 0, 0)
	return 248, math.max(132, math.min(420, top - bottom * UIParent:GetEffectiveScale() / scale - 12))
end

local function getPanelRow(frame, i)
	if frame.rows[i] then
		return frame.rows[i]
	end
	local row = CreateFrame("Button", nil, frame.body)
	row:SetScript("OnClick", function(self)
		-- A quest opens in the compendium (Compendium.lua).
		if self.questID then
			if ns.OpenCompendium then
				ns.OpenCompendium(self.questID)
			end
			return
		end
		if not self.fold then
			return
		end
		panel.expanded = not panel.expanded
		module.db.expanded = panel.expanded
		refreshChainPanel()
	end)
	row:SetScript("OnEnter", function(self)
		if not self.questID then
			return
		end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Open in the compendium", 1, 0.82, 0)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	row.hover = row:CreateTexture(nil, "HIGHLIGHT")
	row.hover:SetAllPoints(row)
	row.hover:SetColorTexture(1, 1, 1, 0.08)
	row.highlight = row:CreateTexture(nil, "BACKGROUND")
	row.highlight:SetAllPoints(row)
	row.highlight:SetColorTexture(1, 0.82, 0, 0.12)
	row.bar = row:CreateTexture(nil, "ARTWORK")
	row.bar:SetPoint("TOPLEFT", 0, 0)
	row.bar:SetPoint("BOTTOMLEFT", 0, 0)
	row.bar:SetWidth(2)
	row.bar:SetColorTexture(1, 0.82, 0, 0.9)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(13, 13)
	row.icon:SetPoint("LEFT", 2, 0)
	row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.text:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
	row.text:SetPoint("RIGHT", row, "RIGHT", -2, 0)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	frame.rows[i] = row
	return row
end

local function hideChainPanel()
	if panel then
		panel:Hide()
		panel.questID = nil
	end
end

local function showChainPanel(host, id, chain, entries, read, isDungeon)
	panel = panel or createChainPanel(host)
	local reopening = panel.questID ~= id or panel:GetParent() ~= host
	if panel:GetParent() ~= host then
		panel:SetParent(host)
		panel:SetFrameLevel(host:GetFrameLevel() + 6)
	end
	panel:SetFrameStrata(host:GetFrameStrata())
	panel:SetFrameLevel(host:GetFrameLevel() + 6)
	local width, maxHeight = positionChainPanel(panel, host)
	if not width then
		hideChainPanel()
		return
	end
	local previousScroll = not reopening and panel.scroll:GetVerticalScroll() or 0
	panel.questID = id
	panel:SetWidth(width)
	local bodyWidth = width - 16
	panel.body:SetWidth(bodyWidth)
	local title = chain and chain.name
	panel.title:SetText(type(title) == "string" and title ~= "" and title or "Quest Chain")
	local progress = chain and ("Quest %d of %d"):format(chain.step, chain.total) or "Known links"
	panel.progress:SetText((isDungeon and dungeonIcon or chainIcon) .. " " .. progress)

	-- Earlier quests fold into one row above the opened quest. Click it to unfold.
	-- The fold row's state is remembered between quests and sessions.
	panel.expanded = module.db.expanded
	local selectedIndex, earlier = nil, 0
	for i, entry in ipairs(entries) do
		if entry == id then
			selectedIndex = i
			break
		end
		if type(entry) == "number" then
			earlier = earlier + 1
		end
	end
	if selectedIndex and earlier > 0 then
		local shown = { { count = earlier } }
		for i = panel.expanded and 1 or selectedIndex, #entries do
			shown[#shown + 1] = entries[i]
		end
		entries = shown
	end

	local offset, selectedTop, selectedBottom = 2, 0, 0
	for i, entry in ipairs(entries) do
		local row = getPanelRow(panel, i)
		local section = type(entry) == "string"
		local fold = type(entry) == "table"
		local selected = entry == id
		row.fold = fold
		row.questID = type(entry) == "number" and entry or nil
		row.hover:SetShown(fold or row.questID ~= nil)
		row:EnableMouse(fold or row.questID ~= nil)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", panel.body, "TOPLEFT", 0, -offset)
		row:SetSize(bodyWidth, rowHeight)
		row.highlight:SetShown(selected)
		row.bar:SetShown(selected)
		row.icon:SetShown(not section)
		row.text:ClearAllPoints()
		row.text:SetPoint("LEFT", section and row or row.icon, section and "LEFT" or "RIGHT", section and 2 or 5, 0)
		row.text:SetPoint("RIGHT", row, "RIGHT", -2, 0)
		if fold then
			row.icon:SetTexture(
				panel.expanded and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up"
			)
			row.text:SetText(("%d earlier quest%s"):format(entry.count, entry.count == 1 and "" or "s"))
			row.text:SetTextColor(0.7, 0.7, 0.7)
		elseif section then
			row.text:SetText(entry)
			row.text:SetTextColor(1, 0.82, 0)
		else
			local name, missing = questName(entry)
			if missing and not requestedTitles[entry] and C_QuestLog and C_QuestLog.RequestLoadQuestByID then
				requestedTitles[entry] = true
				pcall(C_QuestLog.RequestLoadQuestByID, entry)
			end
			local info = read and select(2, pcall(read, entry))
			local dungeon = isDungeonQuest(entry, type(info) == "table" and info.area or nil)
			local texture, r, g, b = unpack(questState(entry))
			row.icon:SetTexture(texture)
			row.text:SetText(dungeon and (dungeonIcon .. " " .. name) or name)
			row.text:SetTextColor(r, g, b)
		end
		row:Show()
		if selected then
			selectedTop, selectedBottom = offset, offset + rowHeight
		end
		offset = offset + rowHeight
	end
	for i = #entries + 1, #panel.rows do
		panel.rows[i]:Hide()
	end

	panel.scroll:Show()

	local bodyHeight = offset + 2
	local height = math.min(maxHeight, headerHeight + bodyHeight + 8)
	local viewport = height - headerHeight - 8
	panel.body:SetHeight(bodyHeight)
	panel:SetHeight(height)
	panel:Show()
	panel.scroll:UpdateScrollChildRect()
	if reopening and selectedBottom > viewport then
		previousScroll = math.max(0, selectedTop - math.floor(viewport / 3))
	end
	panel.scroll:SetVerticalScroll(math.min(previousScroll, math.max(0, bodyHeight - viewport)))
	-- Long lists scroll with the mouse wheel; there is no scroll bar.
	if panel.bar then
		panel.bar:Hide()
	end
end

local function isVisible(frame)
	return frame and frame:IsVisible()
end

local function viewedQuest()
	if
		isVisible(QuestFrame)
		and (isVisible(QuestFrameDetailPanel) or isVisible(QuestFrameProgressPanel) or isVisible(QuestFrameRewardPanel))
	then
		local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		return QuestFrame, GetQuestID(), mapID
	end
end

local function updateChainPanel()
	local host, id, mapID = viewedQuest()
	if not host or not module.enabled or not module.db.chainList or not isID(id) then
		hideChainPanel()
		return
	end
	local native, data, read = getChain(id, mapID, true)
	local chain = native or (data and data.ids and data)
	local entries = chain and chain.ids
	if not entries and data and read then
		local ok, related = pcall(relatedQuests, id, read)
		if ok then
			entries = related
		end
	end
	if entries then
		showChainPanel(host, id, chain, entries, read, leadsToDungeonSafe(id, native, read))
	else
		hideChainPanel()
	end
end

-- Runs once on the next frame however often it's called; nothing is queued while the module is off.
refreshChainPanel = kit.Coalesce(updateChainPanel, nil, module)

local function onPanelHostHidden(host)
	if panel and panel:GetParent() == host then
		hideChainPanel()
	end
	refreshChainPanel()
end

local function hookChainPanel()
	if not questGiverHooked and QuestFrame then
		questGiverHooked = true
		module:HookScript(QuestFrame, "OnShow", refreshChainPanel)
		module:HookScript(QuestFrame, "OnHide", onPanelHostHidden)
		refreshChainPanel()
	end
end

ns.RefreshChainPanel = refreshChainPanel

ns.parts[#ns.parts + 1] = {
	enable = function(owner)
		hookChainPanel()
		owner:On("ADDON_LOADED", function()
			hookChainPanel()
		end)
		owner:On("QUEST_DATA_LOAD_RESULT", function(_, questID, success)
			if success and requestedTitles[questID] then
				refreshChainPanel()
			end
		end)
		for _, event in ipairs({
			"QUEST_TURNED_IN",
			"QUEST_DETAIL",
			"QUEST_PROGRESS",
			"QUEST_COMPLETE",
			"QUEST_GREETING",
			"QUEST_FINISHED",
			"DISPLAY_SIZE_CHANGED",
			"UI_SCALE_CHANGED",
		}) do
			owner:On(event, refreshChainPanel)
		end
		refreshChainPanel()
	end,
	disable = hideChainPanel,
	changed = function()
		hideChainPanel()
		refreshChainPanel()
	end,
}
