-- pex: init 0349ac1d
-- Init made Vilkas the follower after SwapFollowers (2 s dismissal) returned. That call now returns
-- at once, so the rest waits in state "Swapping" until FollowerScript leaves "Dismissing".
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Swapping = rt.state(C, "Swapping")

	local function central(self) return rt.cast(self.CentralQuest, "CompanionsHousekeepingScript") end

	function C:Init()
		if self:GetState() == "Swapping" then return end
		local sack = world.ReferenceAlias.GetReference(self.FragmentSack)
		local cell = sack and world.ObjectReference.GetParentCell(sack)
		if cell then world.Cell.Reset(cell) end
		world.ReferenceAlias.ForceRefTo(self.FragmentSackQuestItem, sack)
		local actor = world.ReferenceAlias.GetReference(self.Vilkas)
		if actor then world.Actor.SetPlayerTeammate(actor, true, false) end
		self:GotoState("Swapping")
		rt.call(central(self), "SwapFollowers")
		self:OnTick()
	end

	function Swapping:OnTick()
		local c00 = central(self)
		if rt.call(c00.FollowerScript, "GetState") == "Dismissing" then return end
		self:GotoState("")
		local vilkas = world.ReferenceAlias.GetReference(self.Vilkas)
		rt.call(c00, "Shutup", vilkas)
		world.ReferenceAlias.ForceRefTo(c00.CurrentFollower, world.ReferenceAlias.GetReference(self.Vilkas))
		if vilkas then world.Actor.RemoveFromFaction(vilkas, self.IsGuardFaction) end
		rt.parent(self, "C05QuestScript", "Init")
	end
end
