local _, ns = ...
local module, kit = ns.module, ns.kit
if not module then
	return
end
local Questie = kit.QuestieDB

-- The "Wait for the breadcrumb" option: while a quest at a quest giver has a breadcrumb the character can
-- still take and hasn't, its Accept button is disabled (taking the quest ends the breadcrumb). The
-- breadcrumbs come from the compendium's catalog, which is read once QuestieDB is ready; until then
-- nothing is held back. Holding Shift accepts anyway. It only changes the button: a quest taken another way (an addon that accepts
-- quests itself, or one shared by a party member) is not stopped.

local blocked = false -- the button is disabled by this part

local function acceptButton()
	return _G.QuestFrameAcceptButton
end

local function openFor()
	if not (module.enabled and module.db.blockBreadcrumbs) or not ns.OpenBreadcrumbs then
		return nil
	end
	local frame = _G.QuestFrame
	if not (frame and frame:IsVisible() and _G.QuestFrameDetailPanel and _G.QuestFrameDetailPanel:IsVisible()) then
		return nil
	end
	local id = GetQuestID()
	if not ns.isID(id) then
		return nil
	end
	local open = ns.OpenBreadcrumbs(id)
	return open and #open > 0 and open or nil
end

local function names(open)
	local list = {}
	for i, crumb in ipairs(open) do
		list[i] = crumb.name
	end
	return table.concat(list, ", ")
end

local warned = false -- the chat line was shown for this dialog

local function apply()
	local button = acceptButton()
	if not button then
		return
	end
	local open = openFor()
	-- Holding Shift takes the quest anyway: the button is enabled while it is held.
	if open and not IsShiftKeyDown() then
		if not warned then
			warned = true
			module:Print(("|cffffd100Quest Chain|r: do the breadcrumb first: %s. Hold Shift to accept anyway."):format(names(open)))
		end
		blocked = true
		button:Disable()
	else
		if blocked then
			blocked = false
			button:Enable()
		end
		if not open then
			warned = false
		end
	end
end

local function onButtonEnter(button)
	local open = openFor()
	if not open then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:SetText("A breadcrumb is still available", 1, 0.82, 0)
	GameTooltip:AddLine("Do it first: " .. names(open), 1, 1, 1, true)
	GameTooltip:AddLine("Hold Shift to accept anyway.", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

local hooked = false
local function hook(owner)
	if hooked then
		return
	end
	local button = acceptButton()
	if not (button and _G.QuestFrameDetailPanel) then
		return
	end
	hooked = true
	owner:HookScript(_G.QuestFrameDetailPanel, "OnShow", apply)
	owner:HookScript(button, "OnEnter", onButtonEnter)
	owner:HookScript(button, "OnLeave", function()
		GameTooltip:Hide()
	end)
end

local function release()
	local button = acceptButton()
	if blocked and button then
		button:Enable()
	end
	blocked = false
	warned = false
end

ns.parts[#ns.parts + 1] = {
	enable = function(owner)
		hook(owner)
		owner:On("ADDON_LOADED", function()
			hook(owner)
		end)
		owner:On("QUEST_DETAIL", function()
			-- The panel is up on the next frame.
			C_Timer.After(0, apply)
		end)
		owner:On("QUEST_FINISHED", release)
		owner:On("MODIFIER_STATE_CHANGED", apply)
		-- The breadcrumbs are known once the quests are read.
		Questie.OnReady(function()
			if module.enabled and module.db.blockBreadcrumbs then
				ns.WithCatalog(apply)
			end
		end)
	end,
	disable = release,
	changed = function()
		if module.db.blockBreadcrumbs then
			ns.WithCatalog(apply)
		else
			release()
		end
	end,
}
