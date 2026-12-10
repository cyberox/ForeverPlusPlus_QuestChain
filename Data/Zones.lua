local _, ns = ...
-- Tables of game data the addon looks things up in: which areas are dungeons, which zones are on which
-- continent, and which skill lines are professions.
if not ns.module then
	return
end

-- QuestieDB AreaTable IDs for confirmed dungeon areas. Used for future quests
-- whose tags the client may not have cached. Mixed areas such as Spire need a tag.
local dungeonAreas = {
	[209] = true,
	[491] = true,
	[717] = true,
	[718] = true,
	[719] = true,
	[721] = true,
	[722] = true,
	[796] = true,
	[978] = true,
	[1176] = true,
	[1337] = true,
	[1417] = true,
	[1477] = true,
	[1517] = true,
	[1581] = true,
	[1584] = true,
	[1585] = true,
	[1717] = true,
	[2017] = true,
	[2057] = true,
	[2100] = true,
	[2437] = true,
	[2557] = true,
	[10029] = true,
	[16544] = true,
	[16558] = true,
	[16559] = true,
	[16560] = true, -- City of Dalaran
	[16611] = true,
	[16612] = true,
	[16614] = true,
	[16615] = true,
	[16617] = true, -- Ruins of Lordaeron
	[16732] = true,
	[16877] = true,
	[16878] = true,
	[16879] = true,
	[16880] = true, -- Excavation Site
	[16919] = true,
	[17803] = true, -- Hall of Thanes and Blackrock Depths
}

-- Zones by continent (AreaTable IDs); cities count as zones.
local EASTERN_KINGDOMS = {
	1,
	3,
	4,
	8,
	10,
	11,
	12,
	25,
	28,
	33,
	36,
	38,
	40,
	41,
	44,
	45,
	46,
	47,
	51,
	85,
	130,
	139,
	267,
	1497,
	1519,
	1537,
	2257,
}

local KALIMDOR = {
	14,
	15,
	16,
	17,
	141,
	148,
	215,
	331,
	357,
	361,
	400,
	405,
	406,
	440,
	490,
	493,
	618,
	1377,
	1637,
	1638,
	1657,
}

-- The skill lines of the professions (QuestieDB's requiredSkill also holds riding, weapons and the like,
-- which this does not hide).
local PROFESSIONS = {
	[164] = true,
	[165] = true,
	[171] = true,
	[182] = true,
	[185] = true,
	[186] = true,
	[197] = true,
	[202] = true,
	[333] = true,
	[356] = true,
	[393] = true,
	[129] = true,
	[633] = true,
	[755] = true,
	[773] = true,
	[794] = true,
}

ns.dungeonAreas, ns.easternKingdoms, ns.kalimdor, ns.professionSkills = dungeonAreas, EASTERN_KINGDOMS, KALIMDOR, PROFESSIONS
