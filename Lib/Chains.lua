local _, ns = ...
local module, kit = ns.module, ns.kit
if not module then
	return
end
-- The chains of quests (needs Data/Zones.lua): what QuestieDB links, what the game's own quest lines say, names and states.
local Questie = kit.QuestieDB
local maxSteps = 60
local chainIcon = "|TInterface\\AddOns\\ForeverPlusPlus_QuestChain\\Media\\Icon.tga:13:13:0:0|t"
local dungeonIcon = "|A:Dungeon:13:13:0:0|a"
local linksReady = false -- Questie's reverse links are built (see warmLinks)

local dungeonAreas = ns.dungeonAreas -- Data/Zones.lua

local function isID(id)
	return type(id) == "number" and not (issecretvalue and issecretvalue(id)) and id > 0
end

local function addID(list, id)
	if not isID(id) then
		return
	end
	for _, existing in ipairs(list) do
		if existing == id then
			return
		end
	end
	list[#list + 1] = id
end

-- QuestieDB only lists a quest's prerequisites, so the quests that follow one are found the other way
-- round, from an index the kit builds once from every quest. It reads a few thousand quests in one go,
-- so it is warmed out of combat a little after QuestieDB is ready, never on a hover.
local warmTimer = kit.Timer(module)

local function warmLinks()
	if linksReady or not module.enabled or not Questie.IsReady() then
		return
	end
	kit.AfterCombat(function()
		if linksReady or not module.enabled then
			return
		end
		if Questie.QuestsUnlockedBy(0) == nil then
			return
		end
		linksReady = true
		-- The lists that show chains draw again, now that the links are there.
		if ns.RefreshChainPanel then
			ns.RefreshChainPanel()
		end
		if ns.TagLogRows then
			ns.TagLogRows()
		end
	end)
end

local function onQuestieReady()
	warmTimer:Start(2, warmLinks)
end

-- The links of a quest the chain needs, read once.
local records = {}
local function record(questID)
	local known = records[questID]
	if known ~= nil then
		return known
	end
	local quest = Questie.Quest(questID)
	if not quest then
		return false
	end -- not cached: QuestieDB may not be ready
	known = {
		any = quest.prerequisites.any,
		all = quest.prerequisites.all,
		next = quest.next,
		children = quest.children,
		parent = quest.parent,
		area = quest.areaID,
		name = quest.name,
	}
	records[questID] = known
	return known
end

local function nativeChain(id, mapID)
	local api = C_QuestLine
	if not api or not api.GetQuestLineInfo or not api.GetQuestLineQuests then
		return
	end
	local info = api.GetQuestLineInfo(id, mapID)
	if not info and mapID then
		info = api.GetQuestLineInfo(id)
	end
	if not info or not isID(info.questLineID) then
		return
	end

	local ids = api.GetQuestLineQuests(info.questLineID)
	if type(ids) ~= "table" or #ids < 2 then
		return
	end
	local seen, step = {}, nil
	for index, questID in ipairs(ids) do
		if not isID(questID) or seen[questID] then
			return
		end
		seen[questID] = true
		if questID == id then
			step = index
		end
	end
	if step then
		return {
			step = step,
			total = #ids,
			previous = ids[step - 1],
			next = ids[step + 1],
			ids = ids,
			name = info.questLineName,
		}
	end
end

local function dbChain(id, needsCount, needsList)
	local index = linksReady
	local cache = {}
	local function read(questID)
		if cache[questID] ~= nil then
			return cache[questID]
		end
		local values = record(questID)
		if not values then
			cache[questID] = false
			return false
		end

		local single, group = values.any, values.all
		local previous = index and Questie.QuestsLeadingTo(questID)
		local row = {
			before = {},
			followUps = {},
			parent = values.parent,
			area = values.area,
			previous = previous and #previous > 0 and previous or nil,
		}
		-- Questie uses the group only if the single-prerequisite field is absent.
		local useSingle = #single > 0
		for _, before in ipairs(useSingle and single or group) do
			if before ~= questID then
				addID(row.before, before)
			end
		end
		row.requires = #row.before > 1 and (useSingle and "Requires any" or "Requires all") or "Requires"
		-- The short summary prefers the explicit link. Dungeon detection can also follow branches.
		local nextID = values.next
		local explicit = isID(nextID) and nextID ~= questID
		if explicit then
			addID(row.followUps, nextID)
		end
		for _, child in ipairs(values.children) do
			if child ~= questID then
				addID(row.followUps, child)
			end
		end
		for _, child in ipairs(index and Questie.QuestsUnlockedBy(questID) or {}) do
			addID(row.followUps, child)
		end
		row.after = explicit and { nextID } or row.followUps
		row.earlier = row.previous or row.before
		cache[questID] = row
		return row
	end

	local row = read(id)
	if not row or not needsCount or not index or (#row.earlier == 0 and #row.after == 0) then
		return row, read
	end

	-- Count a linear chain only if both ends of each link agree. Stop on a branch,
	-- a missing row, a loop or an active-parent requirement that changes the order.
	local visited, total = { [id] = true }, 1
	local function walk(direction, reverse, ordered)
		local currentID, current = id, row
		local distance = 0
		while true do
			local links = current[direction]
			if #links > 1 or isID(current.parent) then
				return
			end
			if #links == 0 then
				return distance
			end
			local otherID = links[1]
			if visited[otherID] or total >= maxSteps then
				return
			end
			local other = read(otherID)
			if not other or #other[reverse] ~= 1 or other[reverse][1] ~= currentID then
				return
			end
			visited[otherID] = true
			if ordered then
				ordered[#ordered + 1] = otherID
			end
			total = total + 1
			distance = distance + 1
			currentID, current = otherID, other
		end
	end

	local previousIDs, nextIDs = needsList and {}, needsList and {}
	local earlier = walk("earlier", "after", previousIDs)
	if earlier and walk("after", "earlier", nextIDs) then
		row.step, row.total = earlier + 1, total
		if needsList then
			local ids = {}
			for i = #previousIDs, 1, -1 do
				ids[#ids + 1] = previousIDs[i]
			end
			ids[#ids + 1] = id
			for _, nextID in ipairs(nextIDs) do
				ids[#ids + 1] = nextID
			end
			row.ids = ids
		end
	end
	return row, read
end

local function isDungeonQuest(id, area)
	local tag
	if C_QuestLog and C_QuestLog.GetQuestTagInfo then
		local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
		if ok and info then
			tag = info.tagID
		end
	end
	if tag == 81 or tag == 85 then
		return true
	end -- Dungeon or Heroic
	if tag == 41 or tag == 62 or tag == 88 or tag == 89 then
		return false
	end -- PvP or raid
	return dungeonAreas[area] == true
end

local function leadsToDungeon(id, native, read)
	local queue, seen = { id }, { [id] = true }
	local function enqueue(questID)
		if #queue < maxSteps and not seen[questID] then
			seen[questID] = true
			queue[#queue + 1] = questID
		end
	end

	if native then
		for i = native.step + 1, math.min(native.total, native.step + maxSteps - 1) do
			enqueue(native.ids[i])
		end
	end
	local i = 1
	while queue[i] do
		local questID = queue[i]
		local row = read and read(questID)
		if isDungeonQuest(questID, row and row.area) then
			return true
		end
		if row then
			for _, nextID in ipairs(row.followUps) do
				enqueue(nextID)
			end
		end
		i = i + 1
	end
	return false
end

local function questName(id)
	local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
	if (not title or title == "") and Questie.IsReady() then
		local known = record(id)
		title = known and known.name
	end
	if type(title) == "string" and title ~= "" then
		return title
	end
	return "Quest #" .. id, true
end

-- Icon and color per quest state, shared by the tooltips, the chain list and the compendium.
local states = {
	done = { "Interface\\RaidFrame\\ReadyCheck-Ready", 0.5, 0.75, 0.5 },
	ready = { "Interface\\GossipFrame\\ActiveQuestIcon", 1, 0.82, 0 },
	inlog = { "Interface\\GossipFrame\\IncompleteQuestIcon", 1, 0.82, 0 },
	open = { "Interface\\GossipFrame\\AvailableQuestIcon", 1, 1, 1 },
}

local function questState(id)
	local log = C_QuestLog
	if not log then
		return states.open
	end
	if log.IsQuestFlaggedCompleted and log.IsQuestFlaggedCompleted(id) then
		return states.done
	end
	if log.GetLogIndexForQuestID and log.GetLogIndexForQuestID(id) then
		return log.IsComplete and log.IsComplete(id) and states.ready or states.inlog
	end
	return states.open
end

-- Whether the quest, or a known later step, is a dungeon quest.
local function leadsToDungeonSafe(id, native, read)
	local ok, dungeon = pcall(leadsToDungeon, id, native, read)
	return ok and dungeon
end

local function getChain(id, mapID, needsList)
	local ok, result = pcall(nativeChain, id, mapID)
	---@type table?
	local native = ok and type(result) == "table" and result or nil
	---@type table?, function?
	local data, read
	if Questie.IsReady() then
		local dbOK, row, reader = pcall(dbChain, id, not native, needsList)
		if dbOK and type(row) == "table" then
			data, read = row, reader
		end
	end
	return native, data, read
end

local function relatedQuests(id, read)
	local seen = { [id] = true }
	local function collect(earlier)
		local queue = { id }
		local function enqueue(questID)
			if #queue < maxSteps and isID(questID) and not seen[questID] then
				seen[questID] = true
				queue[#queue + 1] = questID
			end
		end
		local i = 1
		while queue[i] do
			local row = read(queue[i])
			if row then
				if earlier then
					for _, previousID in ipairs(row.before) do
						enqueue(previousID)
					end
					for _, previousID in ipairs(row.previous or {}) do
						enqueue(previousID)
					end
					enqueue(row.parent)
				else
					for _, nextID in ipairs(row.followUps) do
						enqueue(nextID)
					end
				end
			end
			i = i + 1
		end
		return queue
	end

	local before, after = collect(true), collect(false)
	if #before == 1 and #after == 1 then
		return
	end
	local entries = {}
	if #before > 1 then
		entries[#entries + 1] = "Earlier quests"
		for i = #before, 2, -1 do
			entries[#entries + 1] = before[i]
		end
	end
	entries[#entries + 1] = id
	if #after > 1 then
		entries[#entries + 1] = "Follow-ups"
		for i = 2, #after do
			entries[#entries + 1] = after[i]
		end
	end
	return entries
end

ns.isID, ns.questName, ns.questState, ns.getChain, ns.relatedQuests = isID, questName, questState, getChain, relatedQuests
ns.leadsToDungeonSafe, ns.isDungeonQuest = leadsToDungeonSafe, isDungeonQuest
ns.chainIcon, ns.dungeonIcon = chainIcon, dungeonIcon

ns.parts[#ns.parts + 1] = {
	enable = function()
		Questie.OnReady(onQuestieReady)
	end,
	disable = function()
		Questie.Cancel(onQuestieReady)
	end,
}
