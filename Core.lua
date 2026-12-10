local _, ns = ...
-- Quest chains for Forever++, as a plugin (based on Quest Chain Lite). This file registers the module, its
-- options and its commands; the rest is in:
--   Data\Zones.lua       tables of game data: dungeon areas, zones by continent, professions
--   Lib\Chains.lua      the chains: QuestieDB links, the game's quest lines, names and states
--   Modules\Tooltips.lua   the chain lines in quest log and Quest Pins tooltips
--   Modules\ChainList.lua  the chain list beside quest giver dialogs
--   Modules\QuestLog.lua   the foldable chain line under the quests of the map's quest log
--   Modules\Breadcrumbs.lua the Accept button, while a breadcrumb is still available
--   Modules\Compendium.lua every quest by zone, in a window
-- Each part adds itself to ns.parts with the functions it needs (enable, disable, changed), which the module
-- calls: its events, hooks and timers stop while it is off.
local FPP = ForeverPlusPlusAPI and ForeverPlusPlusAPI.v1
if not FPP then
	return
end
local kit = FPP.GetPluginKit()
local Questie = kit.QuestieDB
ns.parts = {}

local module = FPP.RegisterModule(
	"ForeverPlusPlus_QuestChain",
	"Quest chain summaries in quest tooltips, a foldable chain line in the map's quest log, a list of the whole chain beside quest givers, and a "
		.. "compendium of every quest by zone. Chains beyond the game's own quest lines need QuestieDB.",
	{
		enabled = true,
		tooltips = true,
		pinTooltips = true,
		logTags = true,
		chainList = true,
		-- Whether the earlier quests of the chain list are unfolded.
		expanded = false,
		-- The compendium's filters, and what its "Only quests for me" checks.
		mine = true,
		filterRace = true,
		filterClass = true,
		filterProfession = true,
		filterLevel = true,
		blockBreadcrumbs = false,
		hideDone = false,
		hideBreadcrumbs = false,
		hideRepeatable = false,
	},
	"ForeverPlusPlus_QuestChain"
)
if not module then
	return
end
ns.module, ns.kit = module, kit
module.title = "Quest Chain"
module.category = "quests"
module.options = {
	{ key = "tooltips", name = "Tooltips", description = "Add the quest chain's name, what a quest needs first, and its follow-ups, to quest log tooltips." },
	{
		key = "pinTooltips",
		name = "Quest Pins tooltips",
		description = "Add the same lines to the tooltips of Forever++'s Quest Pins on the world map. Needs the Quest Pins module.",
	},
	{
		key = "logTags",
		name = "Show Quest Chains",
		description = "Add a foldable line with the quest chain (step 3 of 7) under the quests in the map's quest log. Also in the quest log's settings menu, under Show Quest Objectives.",
	},
	{
		key = "chainList",
		name = "Chain list",
		description = "Show the list of a quest's chain beside the dialog of a quest giver.",
	},
	{
		key = "blockBreadcrumbs",
		name = "Wait for the breadcrumb",
		description = "At a quest giver, disable Accept while a breadcrumb that leads to the quest is still available to your character. Needs QuestieDB.",
	},
	{
		key = "filterRace",
		name = "Race",
		section = "Compendium: Only quests for me",
		description = "Hide quests your character's race can't take.",
	},
	{
		key = "filterClass",
		name = "Class",
		section = "Compendium: Only quests for me",
		description = "Hide quests your character's class can't take.",
	},
	{
		key = "filterProfession",
		name = "Professions",
		section = "Compendium: Only quests for me",
		description = "Hide quests that need a profession your character hasn't learned.",
	},
	{
		key = "filterLevel",
		name = "Level",
		section = "Compendium: Only quests for me",
		description = "Hide quests that become available at a higher level than your character's.",
	},
}
module.actions = {
	{
		name = "Quest compendium",
		button = "Open",
		description = "Every quest QuestieDB knows, by zone.",
		fn = function()
			if ns.ToggleCompendium then
				ns.ToggleCompendium()
			end
		end,
	},
}
module.notice = {
	text = "QuestieDB is optional, but without it only the game's own quest lines get a chain line and a chain list, and the compendium is empty.",
	shown = function()
		return not Questie.IsReady()
	end,
}

local function each(method, ...)
	for _, part in ipairs(ns.parts) do
		if part[method] then
			part[method](...)
		end
	end
end

function module:OnEnable()
	each("enable", self)
end

function module:OnDisable()
	each("disable")
end

function module:OnOptionChanged()
	each("changed")
end

-- /questchain list opens the quest compendium (every quest by zone).
_G.SLASH_FPPQUESTCHAIN1 = "/questchain"
_G.SLASH_FPPQUESTCHAIN2 = "/qchain"
_G.SlashCmdList["FPPQUESTCHAIN"] = function(text)
	if not module.enabled then
		print("|cffffd100Quest Chain|r: turned off. Turn it on in the Forever++ settings, on the Modules page.")
		return
	end
	local wanted = strtrim(text or ""):lower()
	if wanted == "list" or wanted == "compendium" then
		if ns.ToggleCompendium then
			ns.ToggleCompendium()
		end
		return
	end
	print("|cffffd100Quest Chain|r commands:")
	print("  /questchain list: open the quest compendium (every quest by zone)")
end
