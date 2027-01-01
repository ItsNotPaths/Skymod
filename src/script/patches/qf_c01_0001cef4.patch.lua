-- pex: fragment_13 ccc4d848
-- Fragment_13 made Aela the follower after SwapFollowers (2 s dismissal) returned. That call now
-- returns at once, so the rest waits in state "Swapping" until FollowerScript leaves "Dismissing".
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Swapping = rt.state(C, "Swapping")

	local function central(self) return rt.cast(rt.cast(self, "C03QuestScript").CentralQuest, "CompanionsHousekeepingScript") end

	function C:Fragment_13()
		if self:GetState() == "Swapping" then return end
		local c03 = rt.cast(self, "C03QuestScript")
		self:PostRampageHandling(c03)
		if not world.Quest.IsObjectiveCompleted(self, 20) then world.Quest.SetObjectiveCompleted(self, 20) end
		if c03.CheckedInWithAela then world.Quest.SetObjectiveCompleted(self, 25) else world.Quest.SetObjectiveFailed(self, 25) end
		world.Quest.SetObjectiveDisplayed(self, 30)
		world.Scene.Stop(self.AelaPostTransformScene)
		local actor = world.ReferenceAlias.GetReference(self.Alias_Aela)
		if actor then world.Actor.SetPlayerTeammate(actor, true, false) end
		self:GotoState("Swapping")
		rt.call(central(self), "SwapFollowers")
		self:OnTick()
	end

	function Swapping:OnTick()
		local c00 = central(self)
		if rt.call(c00.FollowerScript, "GetState") == "Dismissing" then return end
		self:GotoState("")
		local aela = world.ReferenceAlias.GetReference(self.Alias_Aela)
		rt.call(c00, "Shutup", aela)
		world.ReferenceAlias.ForceRefTo(c00.CurrentFollower, world.ReferenceAlias.GetReference(self.Alias_Aela))
		if not aela then return end
		world.Actor.RemoveFromFaction(aela, self.IsGuardFaction)
		world.Actor.EvaluatePackage(aela)
	end
end
