local _, ns = ...
local module = ns.module
if not module then
	return
end
local isID, questName, questState, getChain, relatedQuests = ns.isID, ns.questName, ns.questState, ns.getChain, ns.relatedQuests
local maxNames = 3

local function addNames(tooltip, label, ids)
	local names = {}
	for i = 1, math.min(#ids, maxNames) do
		local _, r, g, b = unpack(questState(ids[i]))
		names[i] = ("|cff%02x%02x%02x%s|r"):format(
			math.floor(r * 255),
			math.floor(g * 255),
			math.floor(b * 255),
			(questName(ids[i]))
		)
	end
	if #ids > maxNames then
		names[#names + 1] = ("|cffffffff+%d more|r"):format(#ids - maxNames)
	end
	tooltip:AddLine(("|cffffd100%s:|r %s"):format(label, table.concat(names, ", ")), 1, 1, 1, true)
end

-- The name of the quest's chain: the game's name for one of its quest lines, else the name of the chain's
-- first quest, as the compendium names chains. Nil when the quest isn't in a chain.
local function chainName(id, mapID)
	local native, data, read = getChain(id, mapID, true)
	if native and #(native.ids or {}) > 1 and type(native.name) == "string" and native.name ~= "" then
		return native.name
	end
	local ids = native and native.ids or data and data.ids
	if not ids and data and read then
		local ok, related = pcall(relatedQuests, id, read)
		if ok and related then
			ids = {}
			for _, entry in ipairs(related) do
				if type(entry) == "number" then
					ids[#ids + 1] = entry
				end
			end
		end
	end
	if ids and #ids > 1 then
		return (questName(ids[1]))
	end
end

-- Adds the chain's name, what the quest needs first, and its follow-ups when there are several, to a
-- tooltip. A single next or previous quest isn't listed: the chain line in the quest log and the chain
-- list show those. Returns true when it added something.
local function addChain(tooltip, id, mapID)
	local name = chainName(id, mapID)
	local _, data = getChain(id, mapID)
	local before, after, parent = data and data.before or {}, data and data.after or {}, data and data.parent
	local hasParent = isID(parent)
	local follows = #after > 1
	if not name and #before == 0 and not hasParent and not follows then
		return
	end

	tooltip:AddLine(" ")
	if name then
		tooltip:AddLine("|cffffd100Quest chain:|r " .. name, 1, 1, 1, true)
	end
	if #before > 0 then
		addNames(tooltip, data.requires, before)
	end
	if hasParent then
		addNames(tooltip, "Requires active", { parent })
	end
	if follows then
		addNames(tooltip, "Follow-ups", after)
	end
	return true
end

-- The stock quest log fires this after building its existing hover tooltip.
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("QuestMapLogTitleButton.OnEnter", function(_, button, id)
		if not module.enabled or not module.db.tooltips then
			return
		end
		if not isID(id) or not GameTooltip:IsOwned(button) then
			return
		end
		local mapID = WorldMapFrame and WorldMapFrame:GetMapID()
		if addChain(GameTooltip, id, mapID) then
			GameTooltip:Show()
		end
	end, {})
end

-- Forever++'s Quest Pins draw their tooltip in GameTooltip, owned by the pin, with the pin's quests in its
-- `info` (the first is the one in the title, and the one the summary is for). The plugin API has no hook
-- for that, so this reads the owner's `info.quests`, checked at each step: if Quest Pins change it, the
-- summary just doesn't show.
local addingToPin = false
local function onPinTooltip(tooltip)
	if addingToPin or not module.db.pinTooltips or tooltip:IsForbidden() then
		return
	end
	local owner = tooltip:GetOwner()
	local info = type(owner) == "table" and owner.info
	local quests = type(info) == "table" and info.quests
	if type(quests) ~= "table" or not isID(quests[1]) then
		return
	end
	addingToPin = true
	local ok, added = pcall(addChain, tooltip, quests[1], WorldMapFrame and WorldMapFrame:GetMapID())
	-- Showing it again fits the new lines, and calls this hook: stay guarded until it is done.
	if ok and added then
		tooltip:Show()
	end
	addingToPin = false
end

ns.addChain = addChain

ns.parts[#ns.parts + 1] = {
	enable = function(owner)
		owner:Hook(GameTooltip, "Show", onPinTooltip)
	end,
}
