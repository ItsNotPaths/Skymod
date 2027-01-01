-- pex: fragment_7 8e263140
-- Fragment_7 finished taking on the questgiver after SwapFollowers (2 s dismissal) returned. That
-- call now returns at once, so the rest waits in state "Swapping" until the dismissal is over.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Swapping = rt.state(C, "Swapping")

	local function parent(self) return rt.cast(rt.cast(self, "CR14QuestScript").ParentQuest, "CompanionsHousekeepingScript") end

	function C:Fragment_7()
		if self:GetState() == "Swapping" then return end
		world.Quest.SetObjectiveDisplayed(self, 10, true)
		local actor = world.ReferenceAlias.GetReference(self.Alias_Questgiver)
		if actor then world.Actor.SetPlayerTeammate(actor, true, false) end
		self:GotoState("Swapping")
		rt.call(parent(self), "SwapFollowers")
		self:OnTick()
	end

	function Swapping:OnTick()
		if rt.call(parent(self).FollowerScript, "GetState") == "Dismissing" then return end
		self:GotoState("")
		local giver = world.ReferenceAlias.GetReference(self.Alias_Questgiver)
		if not giver then return end
		world.Actor.RemoveFromFaction(giver, self.IsGuardFaction)
		world.Actor.RemoveFromFaction(giver, self.PotentialFollowerFaction)
		world.Actor.EvaluatePackage(giver)
	end
end
